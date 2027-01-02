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

source scripts/test-processes.sh

run_counted() { run "$1" ClipKnotCoreTests 1 --no-parallel --filter "\\.$1/"; }
export -f run_counted

# The suites that take longest. They start first, so that none of them runs alone at the end. A name
# that no longer exists does no harm.
slowest='FlavourVettingTests
SecretDetectorFormTests
SnippetKnownMistakeTests
SnippetLanguageDetectorTests
SnippetLanguageMixtureTests
SnippetPHPFragmentTests
SnippetShapeTerminationTests'
slowest_first() {
  grep -xF "$slowest" <<< "$1" || true
  grep -vxF "$slowest" <<< "$1" || true
}

failed=0
suites=("$@")
if [[ ${#suites[@]} -eq 0 ]]; then
  names="$(counted_suites)"
  while read -r suite; do suites+=("$suite"); done < <(slowest_first "$names")
  [[ ${#suites[@]} -eq "$(wc -l <<< "$names")" ]] || {
    echo "error: not every suite with counted work is in the list" >&2
    exit 1
  }
  counted="$(IFS='|'; echo "${suites[*]}")"
  # "elsewhere" makes WorkMeter fail a test that uses it here, where nothing would be enforced.
  start_ui_tests elsewhere
  start ClipKnotCoreTests ClipKnotCoreTests elsewhere --filter '^ClipKnotCoreTests\.' \
    --skip "\\.($counted)/"
  start ClipKnotCommandLineTests ClipKnotCommandLineTests elsewhere \
    --filter '^ClipKnotCommandLineTests\.'
  start ClipKnotWireTests ClipKnotWireTests elsewhere --filter '^ClipKnotWireTests\.'
  require_every_test || failed=1
fi
printf '%s\n' "${suites[@]}" |
  xargs -P "${JOBS:-$(sysctl -n hw.ncpu)}" -I{} bash -c 'set -euo pipefail; run_counted "$1"' _ {} ||
  failed=1
wait_for_all || failed=1
[[ $failed -eq 0 ]] || { echo "error: release tests failed" >&2; exit 1; }
echo "Release tests passed (${#suites[@]} suites with counted work)."
