#!/usr/bin/env bash
# Runs the checks of CI side by side and prints one result per check. Use it to run all of
# them on one machine; the jobs of ci.yml run one or two each. See docs/ci-runner.md.
#
# Usage: ./scripts/ci-checks.sh [compiler] [lint] [debug] [release] [bundle]   (default: all)
set -euo pipefail
cd "$(dirname "$0")/.."

checks=("$@")
[[ ${#checks[@]} -gt 0 ]] || checks=(compiler lint debug release bundle)

# Each build has its own directory: SwiftPM locks the one it works in, and the builds differ in
# their flags.
run_check() {
  case "$1" in
    compiler) ./scripts/check-compiler.sh ;;
    lint) ./scripts/test-ci-workflow.sh && ./scripts/lint.sh ;;
    debug) ./scripts/test-debug.sh ;;
    release) SCRATCH_PATH=.build/release-tests ./scripts/test-release.sh ;;
    bundle) SCRATCH_PATH=.build/bundle CODESIGN_IDENTITY=- REQUIRE_APP_INTENTS=1 ./scripts/bundle-app.sh ;;
    *) echo "error: unknown check $1" >&2; return 2 ;;
  esac
}

# All builds need the same packages. Fetch them once, before the builds start side by side.
swift package resolve > /dev/null

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
pids=()
for check in "${checks[@]}"; do
  (
    started=$SECONDS
    status=0
    # In a process of its own: "set -e" has no effect in a function whose status is checked.
    (set -euo pipefail; run_check "$check") > "$logs/$check" 2>&1 < /dev/null &
    wait $! || status=$?
    build="$(grep -oE 'Build complete! .*' "$logs/$check" | head -1 || true)"
    echo "$check: exit $status after $((SECONDS - started)) s${build:+, $build}"
    exit "$status"
  ) &
  pids+=($!)
done

failed=0
for index in "${!checks[@]}"; do
  wait "${pids[$index]}" && continue
  failed=1
  log="$logs/${checks[$index]}"
  echo "::group::Failed: ${checks[$index]}"
  grep -E 'recorded an issue|failed after|error:|Fatal|: exit [1-9]' "$log" | cut -c1-500 | head -60 || true
  grep -vE '(started\.|passed after)' "$log" | tail -100 | cut -c1-500 || true
  echo "::endgroup::"
done
exit "$failed"
