# Runs parts of the test suite in processes of their own. Sourced by test-debug.sh and
# test-release.sh after they have set `flags`, the flags of "swift build". See docs/ci-runner.md.
#
#   LOG_DIR   keep the output of every process in this directory
# shellcheck shell=bash disable=SC2154

developer="$(xcode-select -p)"
helper="$developer/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
[[ -x "$helper" ]] || {
  echo "error: this run needs a full Xcode, and xcode-select points to $developer." >&2
  exit 1
}
platform="$developer/Platforms/MacOSX.platform/Developer"
export LLVM_PROFILE_FILE=/dev/null

products="$(swift build "${flags[@]}" --show-bin-path)"
# Newer versions of SwiftPM write one bundle per test target, older ones one bundle for all.
bundle_of() {
  local bundle
  for bundle in "$1" ClipKnotPackageTests; do
    bundle="$products/$bundle.xctest/Contents/MacOS/$bundle"
    [[ ! -x "$bundle" ]] || { echo "$bundle"; return; }
  done
  echo "No test bundle for $1 in $products." >&2
  return 1
}

logs="${LOG_DIR:-}"
if [[ -n "$logs" ]]; then
  mkdir -p "$logs"
else
  logs="$(mktemp -d)"
  trap 'rm -rf "$logs"' EXIT
fi

# run <name> <target> <CLIPKNOT_COUNT_WORK> <argument ...>
run() {
  local name="$1" target="$2" count="$3" log="$logs/$1.log" started=$SECONDS status=0 bundle
  shift 3
  bundle="$(bundle_of "$target")"
  # Random hash seeds would change the number of collisions, and so the counts.
  [[ "$count" != 1 ]] || export SWIFT_DETERMINISTIC_HASHING=1
  # macOS removes the DYLD variables when a system program such as xargs starts, so set them here.
  DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks" DYLD_LIBRARY_PATH="$platform/usr/lib" \
    CLIPKNOT_COUNT_WORK="$count" "$helper" --test-bundle-path "$bundle" "$bundle" \
    --testing-library swift-testing "$@" > "$log" 2>&1 < /dev/null || status=$?
  # A filter that matches nothing would pass without checking anything.
  if [[ $status -eq 0 ]] && ! grep -qE 'Test run with [1-9][0-9]* tests? .*passed' "$log"; then
    status=1
  fi
  echo "$name: exit $status after $((SECONDS - started)) s," \
    "$(grep -oE 'Test run with [0-9]+ tests?' "$log" | tail -1)"
  [[ $status -eq 0 ]] || {
    grep -E 'recorded an issue|failed after|error:|Fatal' "$log" | cut -c1-600 | head -40 || true
    grep -vE '(started|passed after)' "$log" | tail -40 | cut -c1-600 || true
  }
  return "$status"
}
export -f run bundle_of
export helper platform products logs

# start <name> <target> <CLIPKNOT_COUNT_WORK> <argument ...>: like run, but in the background.
pids=()
started_targets=()
start() { run "$@" & pids+=($!); started_targets+=("$2"); }

# Fails if there are tests that nothing has started: a test target of Package.swift without a process,
# or tests written with XCTest, which the processes do not run. Call it after the last start of a run
# of all tests.
require_every_test() {
  local names name missing=0
  if grep -rnE '^[^/]*import (class )?XCTest' Tests >&2; then
    echo "error: these tests use XCTest and would not run, write them with Swift Testing" >&2
    missing=1
  fi
  names="$(tr -d '\n' < Package.swift | grep -oE '\.testTarget\( *name: *"[^"]+"' | cut -d'"' -f2)"
  if [[ "$(grep -c . <<< "$names")" -ne "$(grep -c '\.testTarget(' Package.swift)" ]]; then
    echo "error: cannot read the names of all test targets in Package.swift" >&2
    return 1
  fi
  for name in $names; do
    [[ " ${started_targets[*]} " == *" $name "* ]] && continue
    echo "error: no process runs the tests of $name, start one in this script" >&2
    missing=1
  done
  return "$missing"
}

# These tests wait for windows most of the time, and one after the other: they need the focus. Every
# test that the first three filters do not name runs in the last process.
start_ui_tests() {
  local count="$1" focus='^ClipKnotUITests\.KeyboardFocusTests/'
  local toolbar="${focus}ToolbarSearchWindowTests/" areas='commandFSearchesTheShownAreaOnly'
  start ToolbarSearchInAreas ClipKnotUITests "$count" --filter "$toolbar$areas"
  start ToolbarSearch ClipKnotUITests "$count" --filter "$toolbar" --skip "$toolbar$areas"
  start KeyboardFocus ClipKnotUITests "$count" --filter "$focus" --skip "$toolbar"
  start ClipKnotUITests ClipKnotUITests "$count" --filter '^ClipKnotUITests\.' --skip "$focus"
}

# Waits for everything that was started and fails if one process did.
wait_for_all() {
  local pid failed=0
  for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid" || failed=1; done
  return "$failed"
}
