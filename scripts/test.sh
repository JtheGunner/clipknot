#!/usr/bin/env bash
# Runs the test suite. With only the Command Line Tools installed (no Xcode),
# the swift-testing macro plugin is not on the default search path, so add it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The release run of CI. It needs a build that counts work and one process per counted suite;
# a plain "swift test" would run these tests without enforcing their limits.
arguments="$*"
if [[ "${arguments% --no-parallel}" == "-c release -Xswiftc -enable-testing" ]]; then
  exec ./scripts/test-release.sh
fi

plugin_dir="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
flags=()
if [[ -d "$plugin_dir" ]] && ! xcode-select -p | grep -q "Xcode"; then
  flags+=(-Xswiftc -plugin-path -Xswiftc "$plugin_dir")
fi

exec swift test ${flags[@]+"${flags[@]}"} "$@"
