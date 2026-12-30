#!/usr/bin/env bash
# Fails when the Swift compiler is not the one in .swift-version. CI runs this first: an image with
# another Xcode would otherwise change which code compiles, without any change in this repository.
set -euo pipefail
cd "$(dirname "$0")/.."

expected="$(tr -d '[:space:]' < .swift-version)"
actual="$(swift --version 2>/dev/null | sed -nE 's/.*Apple Swift version ([0-9.]+).*/\1/p')"
if [[ "$actual" != "$expected" ]]; then
  echo "error: CI needs Swift $expected (.swift-version), but this is ${actual:-unknown}." >&2
  exit 1
fi
echo "Swift $actual"
