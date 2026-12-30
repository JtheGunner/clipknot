#!/usr/bin/env bash
# The debug run of CI: every test in the debug configuration, with assertions and the debug checks of
# the standard library. Unlike a plain ./scripts/test.sh it lets the compiler optimize, because the
# tests with large texts otherwise take most of the time of a CI run. Takes the arguments of
# "swift test".
set -euo pipefail
cd "$(dirname "$0")/.."

exec ./scripts/test.sh -Xswiftc -O -Xswiftc -assert-config -Xswiftc Debug "$@"
