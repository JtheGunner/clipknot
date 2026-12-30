#!/usr/bin/env bash
# Gives the tests of a CI job an unlocked keychain of its own. On the machines of Namespace the login
# keychain is locked, and every test that stores a key fails there with error -25308.
#
# It changes the default keychain of the user, so it refuses to run outside GitHub Actions.
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != "true" ]]; then
  echo "error: this script replaces the default keychain and is for CI only." >&2
  exit 1
fi

keychain="${RUNNER_TEMP:?}/tests.keychain-db"
password="$(openssl rand -hex 16)"
security create-keychain -p "$password" "$keychain"
# Without options, the keychain does not lock itself again.
security set-keychain-settings "$keychain"
security unlock-keychain -p "$password" "$keychain"
# Only this keychain: a search that reaches the locked one fails as well.
security list-keychains -d user -s "$keychain"
security default-keychain -d user -s "$keychain"
