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

gh workflow run run.yaml --repo "$repository" \
  -f project=clipknot -f branch="$BRANCH" -f sha="$SHA" -f request_id="$REQUEST_ID"

run_id=""
for _ in $(seq 1 24); do
  sleep 5
  run_id="$(gh run list --repo "$repository" --workflow run.yaml --limit 30 \
    --json databaseId,displayTitle \
    --jq "map(select(.displayTitle | endswith(\" $REQUEST_ID\")))[0].databaseId // empty")"
  [[ -z "$run_id" ]] || break
done
if [[ -z "$run_id" ]]; then
  echo "::error::mac-ci did not start a run."
  exit 1
fi
echo "Waiting for https://github.com/$repository/actions/runs/$run_id"

# A failed request to the API must not end the wait; the timeout of the job limits it.
status=""
until [[ "$status" == completed ]]; do
  sleep 15
  status="$(gh run view "$run_id" --repo "$repository" --json status --jq .status || true)"
done
conclusion="$(gh run view "$run_id" --repo "$repository" --json conclusion --jq .conclusion)"
echo "Result: $conclusion"
[[ "$conclusion" == success ]]
