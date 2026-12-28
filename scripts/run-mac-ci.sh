#!/usr/bin/env bash
# Starts the checks of a branch in the private repository mac-ci and waits for the result.
# Called by .github/workflows/ci.yml. See docs/ci-runner.md.
#
# Environment:
#   GH_TOKEN    token that may read and write the Actions of mac-ci, nothing else
#   BRANCH      branch to test
#   SHA         commit at the tip of BRANCH
#   REQUEST_ID  unique ID of this request
set -euo pipefail

: "${GH_TOKEN:?secret MAC_CI_TOKEN is not set}" "${BRANCH:?}" "${SHA:?}" "${REQUEST_ID:?}"
repository="JtheGunner/mac-ci"

# Without --ref, gh looks up the default branch, which the token may not read.
gh workflow run run.yaml --repo "$repository" --ref main \
  -f project=clipknot -f branch="$BRANCH" -f sha="$SHA" -f request_id="$REQUEST_ID"

# A single failed request to the API must not end the search or the wait.
run_id=""
for _ in $(seq 1 24); do
  sleep 5
  run_id="$(gh run list --repo "$repository" --workflow run.yaml --limit 30 \
    --json databaseId,displayTitle \
    --jq "map(select(.displayTitle | endswith(\" $REQUEST_ID\")))[0].databaseId // empty" || true)"
  [[ -z "$run_id" ]] || break
done
if [[ -z "$run_id" ]]; then
  echo "::error::mac-ci did not start a run."
  exit 1
fi
echo "Waiting for https://github.com/$repository/actions/runs/$run_id"

# The timeout of the job limits the wait.
result=""
until [[ "$result" == completed* ]]; do
  sleep 15
  result="$(gh run view "$run_id" --repo "$repository" --json status,conclusion \
    --jq '"\(.status) \(.conclusion)"' || true)"
done
echo "Result: $result"
[[ "$result" == "completed success" ]]
