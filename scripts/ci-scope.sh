#!/usr/bin/env bash
# Decides for the job "route" of ci.yml whether a run needs the macOS jobs. It leaves them out in two
# cases:
#
#   - The pull request to main or the push to main changes documentation only.
#   - The push to main is a merged pull request whose checks passed on exactly this content.
#
# Everything else runs them, also a question that GitHub does not answer. See docs/ci-runner.md.
#
# It needs a checkout of the commit of the run with its parents (fetch-depth: 2).
#
# Environment: EVENT_NAME, REPOSITORY, COMMIT (the commit of the run), REF (its branch), BASE_REF and
# HEAD_COMMIT (target branch and last commit of the pull request), BEFORE (main before the push),
# GH_TOKEN, RETRY_DELAY (seconds, default 5)
set -euo pipefail

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

ask() { gh api "repos/$REPOSITORY/$1" --jq "$2"; }

# is_commit <revision> <expected commit>
is_commit() { [[ -n "$2" && "$(git rev-parse --verify --quiet "$1^{commit}")" == "$2" ]]; }

# What the checked out commit changes in main. The list comes from the commit and not from GitHub,
# because the pull request there can have another commit or target by now. Nothing that the macOS jobs
# run reads the files that count as documentation.
documentation_only() {
  local file
  is_commit HEAD "$COMMIT" || return 1
  # A renamed file counts with both names.
  git diff --name-only --no-renames -z HEAD^1 HEAD -- > "$work/files" || return 1
  [[ -s "$work/files" ]] || return 1
  while IFS= read -r -d '' file; do
    case "$file" in
      docs/* | .gitignore | .github/FUNDING.yml) ;;
      */*) return 1 ;;
      *.md) ;;
      *) return 1 ;;
    esac
  done < "$work/files"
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
# if this commit already contains main. With another target branch, or for another pull request with the
# same commit, they ran on another merge.
tested_by_pull_request() {
  local found number head only same_target behind tree head_tree passed
  found="$(merged_pull_request)" || return 1
  read -r number head <<< "$found"
  only="$(ask "commits/$head/pulls" "length == 1 and .[0].number == $number")" || return 1
  [[ "$only" == true ]] || return 1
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
    | (.check_runs | length < 100) and all("test-debug", "test-release", "lint-bundle", "test-portable"; . as $name
      | [$runs[] | select(.name == $name)] | length > 0 and all(.[]; .conclusion == "success"))')" ||
    return 1
  [[ "$passed" == true ]]
}

reason=""
case "$EVENT_NAME" in
  pull_request)
    # The check belongs to the commit and stays valid when the target changes, so only main counts.
    if [[ "$BASE_REF" == main ]] && is_commit HEAD^2 "$HEAD_COMMIT" && documentation_only; then
      reason="This pull request changes documentation only."
    fi
    ;;
  push)
    if is_commit HEAD^1 "$BEFORE" && documentation_only; then
      reason="This push changes documentation only."
    elif tested_by_pull_request; then
      reason="The checks of the merged pull request passed on exactly this content."
    fi
    ;;
  workflow_dispatch)
    # The result would also count for a pull request with this commit, without a test of its merge.
    [[ "$REF" == refs/heads/main ]] || {
      echo "error: start this workflow by hand on main only, not on $REF" >&2
      exit 1
    }
    ;;
esac

if [[ -n "$reason" ]]; then
  echo "macos=false" >> "$GITHUB_OUTPUT"
  echo "The macOS jobs are left out. $reason" | tee -a "$GITHUB_STEP_SUMMARY"
else
  echo "macos=true" >> "$GITHUB_OUTPUT"
  echo "The macOS jobs run."
fi
