#!/usr/bin/env bash
# Puts the license texts the app shows under Settings → About into a resources directory. The license
# of SQLCipher requires its notice in every binary distribution; it comes from the checkout of the
# version that is linked. Fails if a text is missing or empty.
#
#   ./scripts/bundle-licenses.sh <resources directory> <SwiftPM checkouts directory>
set -euo pipefail

resources="${1:?usage: bundle-licenses.sh <resources directory> <checkouts directory>}"
checkouts="${2:?usage: bundle-licenses.sh <resources directory> <checkouts directory>}"
repository="$(cd "$(dirname "$0")/.." && pwd)"

mkdir -p "$resources/Licenses"

# copy_license <source> <file name in the bundle>
copy_license() {
  if [[ ! -s "$1" ]]; then
    echo "The license text $1 is missing or empty." >&2
    exit 1
  fi
  # Not cp: SwiftPM checks its dependencies out read-only, and the copy would keep that mode.
  install -m 644 "$1" "$resources/Licenses/$2"
}

copy_license "$repository/LICENSE" ClipKnot.txt
copy_license "$checkouts/SQLCipher.swift/LICENSE.md" SQLCipher.txt
