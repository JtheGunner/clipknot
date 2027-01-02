#!/usr/bin/env bash
# Decides for the job "route" of ci.yml whether a run needs the macOS jobs. It leaves them out in two
# cases:
#
#   - The pull request to main or the push to main changes documentation only.
#   - The push to main is a merged pull request whose checks passed on exactly this content.
#
# Everything else runs them, also a question that GitHub does not answer. See docs/ci-runner.md.
#
# Environment: EVENT_NAME, REPOSITORY, PULL_REQUEST (number) and BASE_REF (its target branch), BEFORE
# and COMMIT (the push), GH_TOKEN, RETRY_DELAY (seconds, default 5)
set -euo pipefail

# Nothing that the macOS jobs run reads these files.
documentation='\\A([^/]+\\.md|docs/.+|LICENSE|\\.gitignore|\\.github/FUNDING\\.yml)\\z'

ask() { gh api "repos/$REPOSITORY/$1" --jq "$2"; }

# documentation_only <request> <jq filter for its list of files>
# A page holds 100 files at most. A full one can be incomplete, so it does not count.
documentation_only() {
  local answer
  answer="$(ask "$1?per_page=100" "$2 | length > 0 and length < 100 and
    all(.[]; (.filename, .previous_filename // .filename) | test(\"$documentation\"))")" || return 1
  [[ "$answer" == true ]]
}

# Prints the number and the last commit of the pull request that became COMMIT. GitHub can need a
# moment to link the two.
merged_pull_request() {
  local found _
  for _ in 1 2 3; do
    found="$(ask "commits/$COMMIT/pulls" "map(select(.merged_at != null and .base.ref == \"main\"
      and .merge_commit_sha == \"$COMMIT\")) | if length == 1
      then \"\\(.[0].number) \\(.[0].head.sha)\" else \"\" end")" ||
      return 1
    [[ -z "$found" ]] || { echo "$found"; return; }
    sleep "${RETRY_DELAY:-5}"
  done
  return 1
}

# The checks of a pull request run on its merge with main. That is the content of its last commit only
# if this commit already contains main. With another target branch, they ran on a merge with that one.
tested_by_pull_request() {
  local found number head same_target behind tree head_tree passed
  found="$(merged_pull_request)" || return 1
  read -r number head <<< "$found"
  same_target="$(ask "issues/$number/events?per_page=100" 'length < 100 and
    all(.[]; .event != "base_ref_changed" and .event != "automatic_base_change_succeeded")')" || return 1
  [[ "$same_target" == true ]] || return 1
  behind="$(ask "compare/$BEFORE...$head" .behind_by)" || return 1
  [[ "$behind" == 0 ]] || return 1
  tree="$(ask "git/commits/$COMMIT" '.tree.sha // ""')" || return 1
  head_tree="$(ask "git/commits/$head" '.tree.sha // ""')" || return 1
  [[ -n "$tree" && "$tree" == "$head_tree" ]] || return 1
  # shellcheck disable=SC2016 # The variables belong to jq, not to the shell.
  passed="$(ask "commits/$head/check-runs?per_page=100" '
    [.check_runs[] | select(.app.slug == "github-actions")] as $runs
    | (.check_runs | length < 100) and all("test-debug", "test-release", "lint-bundle"; . as $name
      | [$runs[] | select(.name == $name)] | length > 0 and all(.[]; .conclusion == "success"))')" ||
    return 1
  [[ "$passed" == true ]]
}

reason=""
case "$EVENT_NAME" in
  pull_request)
    # The check belongs to the commit and stays valid when the target changes, so only main counts.
    if [[ "$BASE_REF" == main ]] && documentation_only "pulls/$PULL_REQUEST/files" .; then
      reason="This pull request changes documentation only."
    fi
    ;;
  push)
    if documentation_only "compare/$BEFORE...$COMMIT" 'if .status == "ahead" then .files else [] end'; then
      reason="This push changes documentation only."
    elif tested_by_pull_request; then
      reason="The checks of the merged pull request passed on exactly this content."
    fi
    ;;
esac

if [[ -n "$reason" ]]; then
  echo "macos=false" >> "$GITHUB_OUTPUT"
  echo "The macOS jobs are left out. $reason" | tee -a "$GITHUB_STEP_SUMMARY"
else
  echo "macos=true" >> "$GITHUB_OUTPUT"
  echo "The macOS jobs run."
fi
