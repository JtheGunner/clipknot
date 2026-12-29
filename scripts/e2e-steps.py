#!/usr/bin/env python3
"""Checks that every step of docs/manual-e2e-checklist.md is classified in docs/e2e-steps.tsv.

  ./scripts/e2e-steps.py            check; exits with 1 and names every step that is missing,
                                    changed, duplicated, or classified without a basis
  ./scripts/e2e-steps.py summary    print the totals and the steps left for a person

A step is found by a hash of its text. Whoever changes the text has to look at the classification
again; the check prints the new hash. See docs/e2e-robot.md.
"""

import csv
import hashlib
import re
import signal
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CHECKLIST = ROOT / "docs/manual-e2e-checklist.md"
TABLE = ROOT / "docs/e2e-steps.tsv"
COLUMNS = [
    "id", "text_hash", "verdict", "confidence", "environment", "variants", "macos",
    "step", "basis", "outdated",
]
ALLOWED = {
    "verdict": {"auto", "hand"},
    "confidence": {"high", "low", "-"},
    "environment": {"sandbox", "sandbox-ax", "testuser", "release"},
    "variants": {"all", "lang", "look", "once"},
}
TARGET_PERCENT = 70


def checklist_steps(text):
    """The (section, hash, text) of every checkbox, in the order of the checklist."""
    section = None
    steps = []
    for line in text.splitlines():
        if heading := re.match(r"## (\d+[a-z]?\d*)\. ", line):
            section = heading.group(1)
        elif line.startswith("## "):
            section = None
        elif box := re.match(r"\s*- \[[ xX]\] (.*)", line):
            body = " ".join(box.group(1).split())
            steps.append((section, hashlib.sha256(body.encode()).hexdigest()[:10], body))
    return steps


def table_rows(text):
    reader = csv.DictReader(text.splitlines(), delimiter="\t", quoting=csv.QUOTE_NONE)
    if reader.fieldnames != COLUMNS:
        raise SystemExit(f"{TABLE.name}: expected the columns {', '.join(COLUMNS)}")
    return list(reader)


def problems(steps, rows):
    found = []
    by_hash = {row["text_hash"]: row for row in rows}
    step_hashes = {step_hash for _, step_hash, _ in steps}
    for name, values in (
        ("id", [row["id"] for row in rows]),
        ("text_hash", [row["text_hash"] for row in rows]),
        ("checklist text", [step_hash for _, step_hash, _ in steps]),
    ):
        found += [f"{name} used twice: {v}" for v, n in Counter(values).items() if n > 1]
    for section, step_hash, body in steps:
        row = by_hash.get(step_hash)
        if section is None:
            found.append(f"step outside a numbered section: {body[:70]}")
        elif row is None:
            found.append(f"not classified: section {section}, hash {step_hash}: {body[:70]}")
        elif not re.fullmatch(re.escape(section) + r"-[1-9]\d*", row["id"]):
            found.append(f"{row['id']}: the step is in section {section}")
    for row in rows:
        if row["text_hash"] not in step_hashes:
            found.append(f"{row['id']}: no step has this text any more ({row['step']})")
        if None in row or None in row.values():
            found.append(f"{row['id']}: wrong number of columns")
            continue
        for column, allowed in ALLOWED.items():
            if row[column] not in allowed:
                found.append(f"{row['id']}: {column} is '{row[column]}'")
        if not re.fullmatch(r"any|\d+(\.\d+)?\+", row["macos"]):
            found.append(f"{row['id']}: macos is '{row['macos']}', not 'any' or like '15.4+'")
        if (row["verdict"] == "hand") != (row["confidence"] == "-"):
            found.append(f"{row['id']}: only an automatic step has a confidence")
        for column in ("step", "basis"):
            if not row[column].strip():
                found.append(f"{row['id']}: {column} is empty")
    return found


def print_summary(rows):
    count = Counter((row["verdict"], row["confidence"]) for row in rows)
    high, low, hand = count["auto", "high"], count["auto", "low"], count["hand", "-"]
    total = len(rows)
    needed = -(-total * TARGET_PERCENT // 100)
    print(f"{total} steps")
    print(f"  automatic: {high + low} ({(high + low) / total:.1%}), {needed} needed")
    print(f"    confidence high: {high}")
    print(f"    confidence low:  {low}")
    print(f"  by hand:   {hand}")
    for column in ("environment", "variants"):
        values = Counter(row[column] for row in rows if row["verdict"] == "auto")
        print(f"  automatic by {column}: " + ", ".join(f"{k} {v}" for k, v in values.most_common()))
    print("\nLeft for a person:")
    for row in rows:
        if row["verdict"] == "hand":
            print(f"  {row['id']:6} {row['step']}: {row['basis']}")
    print("\nOutdated wording in the checklist:")
    for row in rows:
        if row["outdated"]:
            print(f"  {row['id']:6} {row['outdated']}")


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command not in ("check", "summary") or len(sys.argv) > 2:
        print(f"usage: {sys.argv[0]} [check | summary]", file=sys.stderr)
        return 2
    steps = checklist_steps(CHECKLIST.read_text(encoding="utf-8"))
    rows = table_rows(TABLE.read_text(encoding="utf-8"))
    found = problems(steps, rows)
    for problem in found:
        print(problem, file=sys.stderr)
    if found:
        return 1
    if command == "summary":
        print_summary(rows)
    else:
        print(f"All {len(steps)} steps are classified.")
    return 0


if __name__ == "__main__":
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)  # quiet end when piped into head
    sys.exit(main())
