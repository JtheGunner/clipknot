#!/usr/bin/env python3
"""Runs a command and shows its output at once. When it takes too long, prints where every thread of
it is and ends it.

    run-with-watchdog.py SECONDS COMMAND [ARGUMENT ...]
"""
import os
import pty
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time


def descendants(root):
    """The processes below `root` as (pid, command)."""
    listing = subprocess.run(
        ["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True).stdout
    children = {}
    for line in listing.splitlines():
        pid, parent, command = line.split(None, 2)
        children.setdefault(int(parent), []).append((int(pid), command))
    found, open_ = [], [root]
    while open_:
        for child in children.get(open_.pop(), []):
            found.append(child)
            open_.append(child[0])
    return found


def pasteboard_server():
    """The process every pasteboard call waits for."""
    found = subprocess.run(["pgrep", "-x", "pboard"], capture_output=True, text=True).stdout
    return [(int(pid), "pboard") for pid in found.split()]


def show_log():
    """What the pasteboard server logged lately. The tests use made-up values only."""
    subprocess.run(
        "sudo -n log show --last 6m --info --debug --style compact"
        " --predicate 'process == \"pboard\"' | tail -150 | cut -c1-300",
        shell=True, timeout=120)


def show_stacks(root):
    for pid, command in pasteboard_server() + descendants(root):
        print(f"\n===== {pid} {command[:200]}", flush=True)
        # The test process is the last one; the others only wait for it.
        if not shutil.which("sample") or "swift-test" in command.split()[0]:
            continue
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "sample.txt")
            try:
                # As root: the test process of the toolchain may refuse others.
                subprocess.run(
                    ["sudo", "-n", "sample", str(pid), "5", "-mayDie", "-file", path], timeout=60)
                with open(path, errors="replace") as file:
                    print(file.read(), flush=True)
            except (OSError, subprocess.SubprocessError) as error:
                print(f"No stacks: {error}", flush=True)


def main():
    limit, command = float(sys.argv[1]), sys.argv[2:]
    # With a terminal the test process does not keep its output back.
    pid, terminal = pty.fork()
    if pid == 0:
        # But nothing may wait for somebody to type.
        os.dup2(os.open(os.devnull, os.O_RDONLY), 0)
        os.execvp(command[0], command)
    end = time.monotonic() + limit
    while True:
        rest = end - time.monotonic()
        if rest <= 0:
            print(f"\n::error::No end after {limit:.0f} seconds: {' '.join(command)}", flush=True)
            processes = [child for child, _ in descendants(pid)] + [pid]
            try:
                show_stacks(pid)
                show_log()
            finally:
                for process in processes:
                    try:
                        os.kill(process, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
            sys.exit(124)
        if not select.select([terminal], [], [], min(rest, 1))[0]:
            continue
        try:
            data = os.read(terminal, 65536)
        except OSError:  # Linux says so when the other end is closed.
            data = b""
        if not data:
            break
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
    status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    sys.exit(status if status >= 0 else 128 - status)


main()
