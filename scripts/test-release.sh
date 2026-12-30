#!/usr/bin/env bash
# Runs every test in an optimized build and enforces the limits on counted work.
#
# The counters behind WorkMeter belong to the whole process. So every suite that uses them gets a
# process of its own and runs its tests one after the other; all other tests run in parallel. The
# processes run side by side, because the counts do not depend on how busy the machine is.
# See "Counted work" in docs/ci-runner.md.
#
# Usage: ./scripts/test-release.sh [suite ...]   (default: all tests)
#
# Environment:
#   SCRATCH_PATH  build directory (default .build/release-tests)
#   SKIP_BUILD    non-empty: use the build that is there
#   LOG_DIR       keep the full output of every process there
#   JOBS          processes at a time (default: number of processors)
set -euo pipefail
cd "$(dirname "$0")/.."

flags=(-c release --scratch-path "${SCRATCH_PATH:-.build/release-tests}"
  -Xswiftc -enable-testing -Xswiftc -profile-generate -Xswiftc -profile-coverage-mapping)
if [[ -z "${SKIP_BUILD:-}" ]]; then
  swift build --build-tests "${flags[@]}"
fi

# Every type with a test in it, in every file that uses WorkMeter.
counted_suites() {
  grep -rlE 'WorkMeter\.' Tests --include='*.swift' | sort | xargs awk '
    FNR == 1 { name = "" }
    /^[^\/ ].*(struct|class|enum|actor|extension) / {
      for (i = 1; i < NF; i++) if ($i ~ /^(struct|class|enum|actor|extension)$/) name = $(i + 1)
      sub(/[:{<].*/, "", name)
    }
    /@Test/ && name != "" && !seen[name]++ { print name }'
}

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
run_counted() { run "$1" ClipKnotCoreTests 1 --no-parallel --filter "\\.$1/"; }
export -f run run_counted bundle_of
export helper platform products logs

failed=0
pids=()
suites=("$@")
if [[ ${#suites[@]} -eq 0 ]]; then
  while read -r suite; do suites+=("$suite"); done < <(counted_suites)
  counted="$(IFS='|'; echo "${suites[*]}")"
  # "elsewhere" makes WorkMeter fail a test that uses it here, where nothing would be enforced.
  run ClipKnotUITests ClipKnotUITests elsewhere --filter '^ClipKnotUITests\.' & pids+=($!)
  run ClipKnotCoreTests ClipKnotCoreTests elsewhere --filter '^ClipKnotCoreTests\.' \
    --skip "\\.($counted)/" & pids+=($!)
  run ClipKnotCommandLineTests ClipKnotCommandLineTests elsewhere \
    --filter '^ClipKnotCommandLineTests\.' & pids+=($!)
  run ClipKnotWireTests ClipKnotWireTests elsewhere --filter '^ClipKnotWireTests\.' & pids+=($!)
fi
printf '%s\n' "${suites[@]}" |
  xargs -P "${JOBS:-$(sysctl -n hw.ncpu)}" -I{} bash -c 'set -euo pipefail; run_counted "$1"' _ {} ||
  failed=1
for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid" || failed=1; done
[[ $failed -eq 0 ]] || { echo "error: release tests failed" >&2; exit 1; }
echo "Release tests passed (${#suites[@]} suites with counted work)."
