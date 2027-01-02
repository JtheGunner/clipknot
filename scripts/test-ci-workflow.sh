#!/usr/bin/env bash
# Runs the steps of ci.yml that choose the runner and decide the required check, with every case
# they have to handle. It takes the code from the workflow file, so it tests what CI runs. It also
# checks the script that leaves out the macOS jobs, with a stand-in for "gh", and the keychain script
# of the test jobs, with a stand-in for "security".
set -euo pipefail
cd "$(dirname "$0")/.."

github="macos-15 /Applications/Xcode_16.4.app"
namespace="namespace-profile-macos-sequoia-arm64 /Applications/Xcode_16.4.app"
bitrise="bitrise-runner-macos-sequoia-arm64 /Applications/Xcode-16.4.0.app"
repository="JtheGunner/clipknot"
failures=0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Writes the code of the only inline "run" step of a job to a file. Steps that only start a script
# of this repository do not count.
extract_step() {
  ruby -ryaml -e '
    steps = YAML.load_file(".github/workflows/ci.yml")["jobs"][ARGV[0]]["steps"]
      .select { |s| s["run"] && !s["run"].start_with?("./scripts/") }
    abort "error: job #{ARGV[0]} needs exactly one inline run step" unless steps.size == 1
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
expect_runner "started by hand, Bitrise" "$bitrise" true false workflow_dispatch "" ""
expect_runner "started by hand, both off" "$github" false false workflow_dispatch "" ""
expect_runner "another event" "$github" true true schedule "" ""
expect_runner "fork" "$github" true true pull_request someone/clipknot someone
expect_runner "deleted fork" "$github" true true pull_request "" someone
expect_runner "Dependabot" "$github" true true pull_request "$repository" "dependabot[bot]"

# expect_check <case> <passed|failed> <route> <test-debug> <test-release> <lint-bundle> [macos]
# The last argument is what route decided about the macOS jobs, "true" if it is missing.
expect_check() {
  local needs result=failed
  needs="$(jq -n --arg route "$3" --arg debug "$4" --arg release "$5" --arg lint "$6" \
    --arg macos "${7-true}" '
    {route: $route, "test-debug": $debug, "test-release": $release, "lint-bundle": $lint}
    | map_values({result: ., outputs: {}}) | .route.outputs.macos = $macos')"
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

expect_check "macOS jobs left out" passed success skipped skipped skipped false
expect_check "left out, but route failed" failed failure skipped skipped skipped false
expect_check "left out, but no decision" failed success skipped skipped skipped ""
for result in success failure cancelled abandoned; do
  expect_check "left out, but one job: $result" failed success skipped "$result" skipped false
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

# The script compares the commit of the run with its parents.
expect "route checks out the parents of the commit" "2" "$(ruby -ryaml -e '
  steps = YAML.load_file(".github/workflows/ci.yml")["jobs"]["route"]["steps"]
  print steps.find { |step| step["uses"].to_s.start_with?("actions/checkout@") }.dig("with", "fetch-depth")')"

# shellcheck disable=SC2016 # The expression belongs to GitHub, not to the shell.
expect "every macOS job runs unless route leaves it out" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  print %w[test-debug test-release lint-bundle].reject { |name|
    jobs[name]["if"] == "needs.route.outputs.macos == \x27true\x27" }.join(" ")')"

# A job that is missing there could fail on the pull request and be left out on main.
expect "ci-scope.sh asks for the check of every job it can leave out" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  script = File.read("scripts/ci-scope.sh")
  left_out = jobs.keys.select { |name| jobs[name]["if"].to_s.include?("needs.route.outputs.macos") }
  print left_out.reject { |name| script.include?("\"#{name}\"") }.join(" ")')"

# The signing keys must not reach the machines of another provider.
expect "the release stays on GitHub-hosted runners" "macos-15" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/release.yml")["jobs"]
  print jobs.values.map { |job| job["runs-on"] }.uniq.join(" ")')"

# shellcheck disable=SC2016 # The expressions belong to GitHub, not to the shell.
expect "route passes on what its step chose" \
  '${{ steps.route.outputs.runner }} ${{ steps.route.outputs.developer-dir }} ${{ steps.scope.outputs.macos }}' "$(ruby -ryaml -e '
  outputs = YAML.load_file(".github/workflows/ci.yml")["jobs"]["route"]["outputs"]
  print outputs.values_at("runner", "developer-dir", "macos").join(" ")')"

expect "the test jobs prepare the keychain before the tests" "" "$(ruby -ryaml -e '
  jobs = YAML.load_file(".github/workflows/ci.yml")["jobs"]
  wrong = { "test-debug" => "./scripts/test-debug.sh", "test-release" => "./scripts/test-release.sh" }.reject do |name, test|
    runs = jobs[name]["steps"].map { |step| step["run"] }
    keychain = runs.index("./scripts/ci-keychain.sh")
    keychain && runs.index(test) && keychain < runs.index(test)
  end
  print wrong.keys.join(" ")')"

# The stand-in answers each request with a file, and fails if there is none.
mkdir "$work/bin"
cat > "$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == api && "$3" == --jq ]] || exit 2
name="${2#repos/JtheGunner/clipknot/}"
jq -r "$4" "$ANSWERS/$(tr '/?' '__' <<< "${name%%\?*}").json"
EOF
chmod +x "$work/bin/gh"

answers="$work/answers"
repo="$work/repo"
answer() { cat > "$answers/$(tr '/' '_' <<< "$1").json"; }
# git without the settings of the person who runs this
git_in_repo() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$repo" -c user.name=test \
    -c user.email=test@example.com "$@"
}
# A repository with main and a pull request that changes the given files. Its checkout is what CI
# checks out: the merge of the two, which also stands for the new commit on main. The answers of
# GitHub allow leaving out the macOS jobs. Each case then changes one thing.
# changed_files <file ...>: an argument old=>new is a renamed file, and -file a deleted one.
changed_files() {
  local change file
  rm -rf "$answers" "$repo"
  mkdir -p "$answers" "$repo"
  git_in_repo init -q -b main
  for change in kept "$@"; do
    case "$change" in
      *"=>"*) file="${change%%=>*}" ;;
      -*) file="${change#-}" ;;
      kept) file=kept ;;
      *) continue ;;
    esac
    mkdir -p "$repo/$(dirname "$file")"
    echo "the same text in both places" > "$repo/$file"
  done
  git_in_repo add -A -f
  git_in_repo commit -q -m main
  before="$(git_in_repo rev-parse HEAD)"
  git_in_repo switch -q -c change
  for change in "$@"; do
    case "$change" in
      *"=>"*)
        mkdir -p "$repo/$(dirname "${change#*=>}")"
        git_in_repo mv "${change%%=>*}" "${change#*=>}"
        ;;
      -*) git_in_repo rm -q "${change#-}" ;;
      *)
        mkdir -p "$repo/$(dirname "$change")"
        echo new > "$repo/$change"
        ;;
    esac
  done
  git_in_repo add -A -f
  git_in_repo commit -q --allow-empty -m change
  head="$(git_in_repo rev-parse HEAD)"
  git_in_repo switch -q main
  git_in_repo merge -q --no-ff -m merge change
  commit="$(git_in_repo rev-parse HEAD)"
  pulls="commits/$commit/pulls"
  checks="commits/$head/check-runs"

  answer "$pulls" <<< "[{\"number\": 7, \"merged_at\": \"2027-01-01T00:00:00Z\",
    \"merge_commit_sha\": \"$commit\", \"base\": {\"ref\": \"main\"}, \"head\": {\"sha\": \"$head\"}}]"
  answer "commits/$head/pulls" <<< '[{"number": 7}]'
  answer issues/7/events <<< '[{"event": "head_ref_force_pushed"}, {"event": "merged"}]'
  answer "compare/$before...$head" <<< '{"behind_by": 0}'
  answer "git/commits/$commit" <<< '{"tree": {"sha": "same"}}'
  answer "git/commits/$head" <<< '{"tree": {"sha": "same"}}'
  answer "$checks" <<< '{"check_runs": [
    {"name": "test-debug", "conclusion": "success", "app": {"slug": "github-actions"}},
    {"name": "test-release", "conclusion": "success", "app": {"slug": "github-actions"}},
    {"name": "lint-bundle", "conclusion": "success", "app": {"slug": "github-actions"}},
    {"name": "test-portable", "conclusion": "success", "app": {"slug": "github-actions"}}]}'
}
# change_answer <request> <jq filter>
change_answer() {
  local file
  file="$answers/$(tr '/' '_' <<< "$1").json"
  jq "$2" "$file" > "$work/changed"
  mv "$work/changed" "$file"
}
# expect_scope <case> <macos> <event> [target branch of the pull request] [ref]
expect_scope() {
  local script="$PWD/scripts/ci-scope.sh"
  : > "$work/output"
  : > "$work/summary"
  (
    cd "$repo"
    PATH="$work/bin:$PATH" ANSWERS="$answers" RETRY_DELAY=0 EVENT_NAME="$3" REPOSITORY="$repository" \
      REF="${5-refs/heads/main}" BASE_REF="${4-main}" HEAD_COMMIT="$head" BEFORE="$before" \
      COMMIT="$commit" GITHUB_OUTPUT="$work/output" GITHUB_STEP_SUMMARY="$work/summary" "$script"
  ) > /dev/null 2>&1 || echo failed >> "$work/output"
  expect "$1" "$([[ "$2" == failed ]] || echo macos=)$2" "$(paste -sd ' ' "$work/output")"
  # Only a run that leaves something out has a reason to tell.
  expect "$1, summary" "$([[ "$2" != false ]] || echo told)" "$([[ ! -s "$work/summary" ]] || echo told)"
}

# Without answers, only the files can be the reason.
changed_files README.md docs/plans/a.md docs/e2e-steps.tsv .gitignore .github/FUNDING.yml -docs/b.md
rm "${answers:?}"/*
expect_scope "documentation, pull request" false pull_request
# Its check stays valid when the target changes to main, where more than documentation can be new.
expect_scope "documentation, pull request to another branch" true pull_request next
expect_scope "documentation, pull request without a target" true pull_request ""
expect_scope "documentation, main" false push
expect_scope "documentation, started by hand" true workflow_dispatch
# The result would count for a pull request with the same commit, which needs the test of its merge.
expect_scope "started by hand on another branch" failed workflow_dispatch "" refs/heads/change
expect_scope "documentation, another event" true schedule
# The files have to belong to the commit of this run.
tested=$commit tip=$head old=$before
commit=$head
expect_scope "another commit is checked out, pull request" true pull_request
expect_scope "another commit is checked out, main" true push
commit=$tested head=$old
expect_scope "merge of another pull request commit" true pull_request
head=$tip before=$tip
expect_scope "main had another commit before" true push
for file in Sources/a.swift Sources/a.md eval/README.md scripts/lint.sh .github/workflows/ci.yml \
  Package.swift docsx/a.md a.md/b.swift LICENSE LICENSE.swift xLICENSE $'Sources/a\nREADME.md' -Sources/b.swift \
  "Sources/a.swift=>docs/a.md" "docs/a.md=>Sources/a.swift"; do
  changed_files README.md "$file"
  rm "${answers:?}"/*
  expect_scope "documentation and $file, pull request" true pull_request
  expect_scope "documentation and $file, main" true push
done
changed_files
rm "${answers:?}"/*
expect_scope "no file, pull request" true pull_request
expect_scope "no file, main" true push
# A checkout without the history cannot tell what changed.
changed_files README.md
rm "${answers:?}"/*
git_in_repo switch -q --orphan single
git_in_repo commit -q --allow-empty -m single
commit="$(git_in_repo rev-parse HEAD)"
expect_scope "no history, pull request" true pull_request
expect_scope "no history, main" true push

changed_files Sources/a.swift
expect_scope "tested pull request, main" false push
expect_scope "code, pull request" true pull_request
expect_scope "tested pull request, started by hand" true workflow_dispatch
cp -R "$answers" "$work/all-answers"
all_answers() { rm -rf "$answers"; cp -R "$work/all-answers" "$answers"; }
# expect_untested <case> <request> <jq filter>
expect_untested() {
  all_answers
  change_answer "$2" "$3"
  expect_scope "$1" true push
}
expect_untested "no pull request" "$pulls" '[]'
expect_untested "two pull requests" "$pulls" '. + .'
expect_untested "pull request not merged" "$pulls" '.[0].merged_at = null'
expect_untested "another merge commit" "$pulls" '.[0].merge_commit_sha = "other"'
expect_untested "merged to another branch" "$pulls" '.[0].base.ref = "next"'
expect_untested "commit in a second pull request" "commits/$head/pulls" '. + [{"number": 8}]'
expect_untested "commit in another pull request" "commits/$head/pulls" '.[0].number = 8'
expect_untested "target branch changed" issues/7/events '. + [{"event": "base_ref_changed"}]'
expect_untested "target branch changed by GitHub" issues/7/events \
  '. + [{"event": "automatic_base_change_succeeded"}]'
expect_untested "a full page of events" issues/7/events '[range(100) | {event: "labeled"}]'
expect_untested "pull request behind main" "compare/$before...$head" '.behind_by = 1'
expect_untested "another content" "git/commits/$head" '.tree.sha = "other"'
expect_untested "no tree" "git/commits/$head" 'del(.tree)'
for job in 0 1 2 3; do
  expect_untested "check $job missing" "$checks" "del(.check_runs[$job])"
  expect_untested "check $job skipped" "$checks" ".check_runs[$job].conclusion = \"skipped\""
  expect_untested "check $job failed" "$checks" ".check_runs[$job].conclusion = \"failure\""
  expect_untested "check $job running" "$checks" ".check_runs[$job].conclusion = null"
  expect_untested "check $job of another app" "$checks" ".check_runs[$job].app.slug = \"other\""
done
expect_untested "one of two runs failed" "$checks" \
  '.check_runs += [.check_runs[0] | .conclusion = "failure"]'
expect_untested "a full page of checks" "$checks" \
  '.check_runs += [range(96) | {name: "other", conclusion: "success", app: {slug: "other"}}]'
for request in "$pulls" "commits/$head/pulls" issues/7/events "compare/$before...$head" \
  "git/commits/$commit" "git/commits/$head" "$checks"; do
  all_answers
  rm "$answers/$(tr '/' '_' <<< "$request").json"
  expect_scope "no answer for $request" true push
done

# The stand-in only writes down its arguments, so no real keychain is touched.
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
