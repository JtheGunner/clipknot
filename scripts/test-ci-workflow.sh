#!/usr/bin/env bash
# Runs the steps of ci.yml that choose the runner and decide the required check, with every case
# they have to handle. It takes the code from the workflow file, so it tests what CI runs. It also
# checks the keychain script of the test jobs, with a stand-in for "security".
set -euo pipefail
cd "$(dirname "$0")/.."

github="macos-15 /Applications/Xcode_16.4.app"
namespace="namespace-profile-macos-sequoia-arm64 /Applications/Xcode_16.4.app"
bitrise="bitrise-runner-macos-sequoia-arm64 /Applications/Xcode-16.4.0.app"
repository="JtheGunner/clipknot"
failures=0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Writes the code of the only "run" step of a job to a file.
extract_step() {
  ruby -ryaml -e '
    steps = YAML.load_file(".github/workflows/ci.yml")["jobs"][ARGV[0]]["steps"].select { |s| s["run"] }
    abort "error: job #{ARGV[0]} needs exactly one run step" unless steps.size == 1
    print steps[0]["run"]' "$1" > "$work/$1.sh"
}
extract_step route
extract_step build-test

expect() {
  local name="$1" expected="$2" actual="$3"
  [[ "$actual" == "$expected" ]] && return
  echo "FAILED: $name: expected '$expected', got '$actual'" >&2
  failures=$((failures + 1))
}

# expect_runner <case> <runner and Xcode> <USE_BITRISE> <USE_NAMESPACE> <event> <head repository> <author>
expect_runner() {
  : > "$work/output"
  USE_BITRISE="$3" USE_NAMESPACE="$4" EVENT_NAME="$5" HEAD_REPOSITORY="$6" AUTHOR="$7" \
    REPOSITORY="$repository" GITHUB_OUTPUT="$work/output" bash -eo pipefail "$work/route.sh" > /dev/null
  expect "$1" "runner=${2% *} developer-dir=${2#* }/Contents/Developer" "$(paste -sd ' ' "$work/output")"
}

expect_runner "own pull request, Namespace" "$namespace" "" true pull_request "$repository" JtheGunner
expect_runner "own pull request, Bitrise" "$bitrise" true "" pull_request "$repository" JtheGunner
expect_runner "own pull request, both" "$bitrise" true true pull_request "$repository" JtheGunner
expect_runner "own pull request, Bitrise off" "$namespace" false true pull_request "$repository" JtheGunner
expect_runner "own pull request, both off" "$github" false false pull_request "$repository" JtheGunner
expect_runner "own pull request, no variable set" "$github" "" "" pull_request "$repository" JtheGunner
expect_runner "push to main, Bitrise" "$bitrise" true false push "" ""
expect_runner "push to main, Namespace" "$namespace" false true push "" ""
expect_runner "push to main, both" "$bitrise" true true push "" ""
expect_runner "push to main, both off" "$github" false false push "" ""
expect_runner "push to main, no variable set" "$github" "" "" push "" ""
expect_runner "another event" "$github" true true workflow_dispatch "" ""
expect_runner "fork" "$github" true true pull_request someone/clipknot someone
expect_runner "deleted fork" "$github" true true pull_request "" someone
expect_runner "Dependabot" "$github" true true pull_request "$repository" "dependabot[bot]"

# expect_check <case> <passed|failed> <route> <test-debug> <test-release> <lint-bundle>
expect_check() {
  local needs result=failed
  needs="$(jq -n --arg route "$3" --arg debug "$4" --arg release "$5" --arg lint "$6" '
    {route: $route, "test-debug": $debug, "test-release": $release, "lint-bundle": $lint}
    | map_values({result: ., outputs: {}})')"
  NEEDS="$needs" bash -eo pipefail "$work/build-test.sh" > /dev/null 2>&1 && result=passed
  expect "$1" "$2" "$result"
}

expect_check "all jobs passed" passed success success success success
for result in failure cancelled skipped abandoned; do
  expect_check "route: $result" failed "$result" success success success
  expect_check "test-debug: $result" failed success "$result" success success
  expect_check "test-release: $result" failed success success "$result" success
  expect_check "lint-bundle: $result" failed success success success "$result"
done

# A job that build-test does not wait for could fail without blocking a merge.
expect "build-test waits for every other job" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  print (jobs.keys - ["build-test"] - jobs["build-test"]["needs"]).join(" ")')"
# shellcheck disable=SC2016 # The expression belongs to GitHub, not to the shell.
expect "every macOS job uses the chosen runner and its Xcode" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  macos = jobs.keys.reject { |name| jobs[name]["runs-on"] == "ubuntu-latest" }
  wrong = (macos | %w[test-debug test-release lint-bundle]).reject do |name|
    jobs[name]["runs-on"] == "${{ needs.route.outputs.runner }}" && Array(jobs[name]["needs"]) == ["route"] &&
      jobs[name].dig("env", "DEVELOPER_DIR") == "${{ needs.route.outputs.developer-dir }}"
  end
  print wrong.join(" ")')"

# The signing keys must not reach the machines of another provider.
expect "the release stays on GitHub-hosted runners" "macos-15" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/release.yml")["jobs"]
  print jobs.values.map { |job| job["runs-on"] }.uniq.join(" ")')"

# shellcheck disable=SC2016 # The expressions belong to GitHub, not to the shell.
expect "route passes on what its step chose" \
  '${{ steps.route.outputs.runner }} ${{ steps.route.outputs.developer-dir }}' "$(ruby -ryaml -e '
  outputs = YAML.load_file(".github/workflows/ci.yml")["jobs"]["route"]["outputs"]
  print outputs.values_at("runner", "developer-dir").join(" ")')"

expect "the test jobs prepare the keychain before the tests" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  wrong = { "test-debug" => "./scripts/test-debug.sh", "test-release" => "./scripts/test-release.sh" }.reject do |name, test|
    runs = jobs[name]["steps"].map { |step| step["run"] }
    keychain = runs.index("./scripts/ci-keychain.sh")
    keychain && runs.index(test) && keychain < runs.index(test)
  end
  print wrong.keys.join(" ")')"

# The stand-in only writes down its arguments, so no real keychain is touched.
mkdir "$work/bin"
# shellcheck disable=SC2016 # The argument belongs to the stand-in.
printf '#!/bin/sh\necho "$1" >> "%s/security-calls"\n' "$work" > "$work/bin/security"
chmod +x "$work/bin/security"
# expect_keychain <case> <passed|failed> <GITHUB_ACTIONS> <expected calls>
expect_keychain() {
  local result=failed
  : > "$work/security-calls"
  PATH="$work/bin:$PATH" GITHUB_ACTIONS="$3" RUNNER_TEMP="$work" ./scripts/ci-keychain.sh \
    > /dev/null 2>&1 && result=passed
  expect "$1" "$2" "$result"
  expect "$1, calls" "$4" "$(paste -sd ' ' "$work/security-calls")"
}
expect_keychain "keychain outside CI" failed "" ""
expect_keychain "keychain in CI" passed true \
  "create-keychain set-keychain-settings unlock-keychain list-keychains default-keychain"

[[ "$failures" -eq 0 ]] || exit 1
echo "The CI workflow handles every case."
