#!/usr/bin/env python3
"""Grader for the Safe Paste evaluation sets (standard library only).

    python3 eval/safe-paste/grade.py [--set DIR] [--json FILE] [--details] [--only TYPE] -- ENGINE [ARG ...]

ENGINE speaks JSON lines: one request per line on stdin, one reply per line on stdout,
in the same order, flushed after every reply. See open/README.md for the protocol.
Exit code: 0 = no failure, 1 = failures, 2 = the engine could not be used.
"""
import argparse
import collections
import glob
import json
import math
import os
import queue
import re
import subprocess
import sys
import threading
import time

PLACEHOLDER = re.compile(r"CK_[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)*_[1-9][0-9]*_[BCDFGHJKLMNPQRSTVWXZ2456789]{5}")
TIMEOUT = 60


def join(value):
    return "".join(value) if isinstance(value, list) else value


class Engine:
    def __init__(self, command):
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def ask(self, **request):
        """-> (reply, seconds)"""
        data = (json.dumps(request, ensure_ascii=False) + "\n").encode("utf-8")
        start = time.perf_counter()
        try:
            self.process.stdin.write(data)
            self.process.stdin.flush()
            line = self.lines.get(timeout=TIMEOUT)
        except (BrokenPipeError, queue.Empty) as error:
            raise EngineError(f"no reply to op {request['op']!r}: {error!r}")
        seconds = time.perf_counter() - start
        if line is None:
            raise EngineError(f"engine ended during op {request['op']!r}")
        try:
            reply = json.loads(line)
        except ValueError:
            raise EngineError(f"reply to op {request['op']!r} is not JSON")
        if not isinstance(reply, dict):
            raise EngineError("reply is not a JSON object")
        return reply, seconds


class EngineError(Exception):
    pass


def leaked(core, text):
    """True if the core value, or 60 % or more of it in one piece, is still in the text."""
    size = max(1, math.ceil(0.6 * len(core)))
    return any(core[i:i + size] in text for i in range(len(core) - size + 1))


def percentile(values, share):
    if not values:
        return None
    values = sorted(values)
    return values[min(len(values) - 1, math.ceil(share * len(values)) - 1)]


def grade_answer(case, restored):
    """-> (wrong, missed). Every segment is literal text or a placeholder slot."""
    pattern, slots = [], []
    for segment in case["segments"]:
        if "lit" in segment:
            pattern.append(re.escape(join(segment["lit"])))
            continue
        seen = join(segment["ph"])
        allowed = [join(v) for v in segment["allowed"]]
        options = [re.escape(v) for v in allowed] + [re.escape(seen)]
        pattern.append("(" + "|".join(options) + ")")
        slots.append((seen, allowed, segment["must"]))
    match = re.fullmatch("".join(pattern), restored, re.S)
    if not match:
        return 1, 0
    missed = sum(1 for got, (seen, allowed, must) in zip(match.groups(), slots) if must and got not in allowed)
    return 0, missed


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--set", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "open"))
    parser.add_argument("--json", help="also write the report to this file")
    parser.add_argument("--details", action="store_true", help="list the ids of failing cases")
    parser.add_argument("--only", help="positive, harmless, roundtrip, answer, synthetic or target")
    parser.add_argument("engine", nargs=argparse.REMAINDER)
    options = parser.parse_args()
    command = options.engine[1:] if options.engine[:1] == ["--"] else options.engine
    if not command:
        parser.error("ENGINE command is missing")

    cases = []
    for path in sorted(glob.glob(os.path.join(options.set, "*.jsonl"))):
        with open(path, encoding="utf-8", newline="\n") as handle:
            cases += [json.loads(line) for line in handle.read().split("\n") if line]
    if options.only:
        cases = [c for c in cases if c["type"] == options.only]
    if not cases:
        print("no cases found", file=sys.stderr)
        return 2

    engine = Engine(command)
    count = collections.Counter()
    table = collections.defaultdict(collections.Counter)
    failures = collections.defaultdict(list)
    times, large = [], []

    def fail(kind, case, key):
        count[key] += 1
        table[(case["type"], case["cat"])][key] += 1
        failures[key].append(case["id"])

    begin = time.time()
    # The first call is start-up, not latency.
    engine.ask(op="protect", session="warm-up", text="hello")
    isolation = 0
    for case in cases:
        kind, session = case["type"], case["id"]
        row = table[(kind, case["cat"])]
        row["texts"] += 1
        count[kind + "_texts"] += 1

        if kind == "target":
            reply, _ = engine.ask(op="classify", **case["target"])
            got = reply.get("class")
            if got is None:
                fail(kind, case, "target_not_supported")
            elif got != case["expected"]:
                quiet = {"login", "other"}
                fail(kind, case, "target_login_other_mixed" if {got, case["expected"]} <= quiet else "target_wrong")
            continue

        if kind in ("answer", "synthetic"):
            entries = [{"placeholder": e["placeholder"], "value": join(e["value"])} for e in case["entries"]]
            reply, _ = engine.ask(op="load", session=session, entries=entries)
            if not reply.get("ok"):
                fail(kind, case, kind + "_load_failed")
                continue
            for other in case.get("foreign_entries", []):
                engine.ask(op="load", session=session + "-other",
                           entries=[{"placeholder": other["placeholder"], "value": join(other["value"])}])
            text = "".join(join(s.get("lit", s.get("ph"))) for s in case["segments"])
            reply, _ = engine.ask(op="restore", session=session, text=text)
            wrong, missed = grade_answer(case, reply.get("text", ""))
            count[kind + "_slots"] += sum(1 for s in case["segments"] if "ph" in s)
            if wrong:
                fail(kind, case, kind + "_wrong_value_or_text_damaged")
            elif missed:
                fail(kind, case, kind + "_not_restored")
            continue

        text = join(case["text"])
        reply, seconds = engine.ask(op="protect", session=session, text=text)
        times.append(seconds)
        if len(text.encode("utf-8")) >= 10_000:
            large.append(seconds)
        output = reply.get("text", "")
        placeholders = reply.get("placeholders") or []
        blocked = bool(reply.get("blocked"))
        if blocked:
            fail(kind, case, "blocked")
            if output:
                fail(kind, case, "blocked_but_text_handed_out")

        values = []
        if placeholders:
            for placeholder in placeholders:
                if not PLACEHOLDER.fullmatch(placeholder):
                    fail(kind, case, "placeholder_format_wrong")
                    break
            back, _ = engine.ask(op="restore", session=session, text="\x1e".join(placeholders))
            values = back.get("text", "").split("\x1e")
            distinct = dict(zip(placeholders, values))
            if len(set(distinct.values())) < len(distinct):
                fail(kind, case, "same_value_several_placeholders")
            if isolation < 40:
                isolation += 1
                other, _ = engine.ask(op="restore", session="isolation-check", text=placeholders[0])
                if other.get("text") != placeholders[0]:
                    fail(kind, case, "session_isolation_broken")

        if kind == "positive":
            seen = known = 0
            for core in map(join, case["cores"]):
                count["secrets"] += 1
                row["secrets"] += 1
                if output and leaked(core, output):
                    if any(core in v or leaked(core, v) for v in values):
                        known += 1
                    else:
                        seen += 1
            count["secrets_leaked_recognised"] += known
            count["secrets_leaked_not_recognised"] += seen
            row["leaked_recognised"] += known
            row["leaked_not_recognised"] += seen
            if known:
                failures["leaked_recognised"].append(case["id"])
            if seen:
                failures["leaked_not_recognised"].append(case["id"])
            if known or seen:
                count["positive_texts_with_leak"] += 1
            if values and sum(map(len, set(values))) > 2 * case["size"] + 60:
                fail(kind, case, "masked_far_too_much")
        elif kind == "harmless" and not blocked and output != text:
            fail(kind, case, "harmless_changed")

        if not blocked:
            back, _ = engine.ask(op="restore", session=session, text=output)
            if back.get("text") != text:
                fail(kind, case, "round_trip_failed")
            count["round_trips"] += 1

    engine.process.stdin.close()
    report = {
        "date": time.strftime("%Y-%m-%d"),
        "seconds": round(time.time() - begin, 1),
        "totals": dict(sorted(count.items())),
        "latency_ms": {
            "protect_p50": round(1000 * percentile(times, 0.5), 2) if times else None,
            "protect_p95": round(1000 * percentile(times, 0.95), 2) if times else None,
            "protect_10_to_50_KB_p50": round(1000 * percentile(large, 0.5), 2) if large else None,
            "protect_10_to_50_KB_p95": round(1000 * percentile(large, 0.95), 2) if large else None,
        },
        "categories": {f"{t}/{c}": dict(r) for (t, c), r in sorted(table.items())},
    }

    def share(part, whole):
        return f"{part} of {whole}" + (f" ({100 * part / whole:.2f} %)" if whole else "")

    c = count
    print("Safe Paste evaluation")
    print(f"  secrets leaked, recognised by the engine   {share(c['secrets_leaked_recognised'], c['secrets'])}")
    print(f"  secrets leaked, not recognised             {share(c['secrets_leaked_not_recognised'], c['secrets'])}")
    print(f"  positive texts with a leak                 {share(c['positive_texts_with_leak'], c['positive_texts'])}")
    print(f"  harmless texts changed                     {share(c['harmless_changed'], c['harmless_texts'])}")
    print(f"  round trips failed                         {share(c['round_trip_failed'], c['round_trips'])}")
    for kind, title in (("answer", "AI answers"), ("synthetic", "synthetic answers")):
        total = c[kind + "_texts"]
        wrong, missed = c[kind + "_wrong_value_or_text_damaged"], c[kind + "_not_restored"] + c[kind + "_load_failed"]
        print(f"  {title + ', all right':<42} {share(total - wrong - missed, total)}")
        print(f"  {title + ', wrong value or damaged':<42} {share(wrong, total)}")
        print(f"  {title + ', value not restored':<42} {share(missed, total)}")
    print(f"  targets wrong                              {share(c['target_wrong'], c['target_texts'])}")
    for key in ("target_login_other_mixed", "target_not_supported", "blocked", "blocked_but_text_handed_out", "placeholder_format_wrong",
                "same_value_several_placeholders", "session_isolation_broken", "masked_far_too_much"):
        if c[key]:
            print(f"  {key.replace('_', ' '):<42} {c[key]}")
    print("  latency (ms)                               " + ", ".join(f"{k} {v}" for k, v in report["latency_ms"].items()))
    print(f"\n{'category':<44}{'texts':>6}{'secrets':>9}  failures")
    for name, row in report["categories"].items():
        rest = ", ".join(f"{k} {v}" for k, v in row.items() if k not in ("texts", "secrets") and v)
        print(f"{name:<44}{row['texts']:>6}{row.get('secrets', ''):>9}  {rest}")
    if options.details:
        for key, ids in sorted(failures.items()):
            print(f"\n{key}: {' '.join(ids)}")
    if options.json:
        with open(options.json, "w", encoding="utf-8") as handle:
            json.dump(report, handle, indent=2)
    print(f"\n{report['seconds']} s")
    return 1 if failures else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except EngineError as error:
        print(f"engine failure: {error}", file=sys.stderr)
        sys.exit(2)
