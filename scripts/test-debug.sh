#!/usr/bin/env bash
# The debug run of CI: every test in the debug configuration, with assertions and the debug checks of
# the standard library, in several processes side by side. Unlike ./scripts/test.sh it lets the
# compiler optimize, because the tests with large texts otherwise take most of the time of a CI run.
# Needs a full Xcode.
#
#   SCRATCH_PATH  build directory (default: .build)
#   SKIP_BUILD    set it to use the build that is there
#   LOG_DIR       keep the output of every process in this directory
set -euo pipefail
cd "$(dirname "$0")/.."

flags=(--scratch-path "${SCRATCH_PATH:-.build}"
  -Xswiftc -O -Xswiftc -assert-config -Xswiftc Debug)
[[ -n "${SKIP_BUILD:-}" ]] || swift build --build-tests "${flags[@]}"

source scripts/test-processes.sh

# Nothing is counted here, so WorkMeter tests only check the result of the code.
texts='^ClipKnotCoreTests\.(Snippet|Secret)'
start_ui_tests ""
start CoreTexts ClipKnotCoreTests "" --filter "$texts"
start ClipKnotCoreTests ClipKnotCoreTests "" --filter '^ClipKnotCoreTests\.' --skip "$texts"
start ClipKnotCommandLineTests ClipKnotCommandLineTests "" --filter '^ClipKnotCommandLineTests\.'
start ClipKnotWireTests ClipKnotWireTests "" --filter '^ClipKnotWireTests\.'
failed=0
require_every_target || failed=1
wait_for_all || failed=1
[[ $failed -eq 0 ]] || { echo "error: debug tests failed" >&2; exit 1; }
echo "Debug tests passed."
