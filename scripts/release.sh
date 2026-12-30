#!/usr/bin/env bash
# Builds a distributable build/ClipKnot-<version>.zip with one command.
#
#   VERSION=1.0.0 CODESIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE=clipknot-notary ./scripts/release.sh
#
# NOTARY_PROFILE names a keychain profile created once with
#   xcrun notarytool store-credentials <name> --apple-id <id> --team-id <team>
# Without a Developer ID the zip is signed with the local identity or ad hoc, and Gatekeeper will
# warn on other Macs (see "Installation" in the README).
# Without NOTARY_PROFILE the app is signed but not notarised.
# SKIP_TESTS=1 skips the test run, for a caller that has tested the commit already (the release workflow).
# It needs Xcode: without the App Intents metadata of the Shortcuts actions the build fails.
# VERSION must be X.Y.Z with minor and patch up to 99. The build number (CFBundleVersion) is computed
# from it: major * 10000 + minor * 100 + patch, so 0.7.0 is 700. A BUILD_NUMBER from the environment
# is not used. See docs/releasing.md.
# Next to the zip it writes build/ClipKnot-<version>.zip.sha256 (the checksum the Homebrew cask needs).
set -euo pipefail

cd "$(dirname "$0")/.."
export VERSION="${VERSION:?set VERSION, e.g. VERSION=1.0.0}"
if [[ ! "$VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "VERSION must be X.Y.Z, but it is \"$VERSION\"." >&2
  exit 1
fi
# 10# reads digits with a leading zero as decimal, not as octal.
major=$((10#${BASH_REMATCH[1]}))
minor=$((10#${BASH_REMATCH[2]}))
patch=$((10#${BASH_REMATCH[3]}))
if ((minor > 99 || patch > 99)); then
  echo "Minor and patch of VERSION can be 99 at most (it is $VERSION), or the build number would not rise with the version." >&2
  exit 1
fi
export BUILD_NUMBER=$((major * 10000 + minor * 100 + patch))
identity="${CODESIGN_IDENTITY:--}"
app="build/ClipKnot.app"
zip="build/ClipKnot-$VERSION.zip"
checksum="$zip.sha256"

if [[ -z "${SKIP_TESTS:-}" ]]; then
  ./scripts/test.sh -c release -Xswiftc -enable-testing
fi
# A release without the Shortcuts actions is a broken release.
APP_INTENTS=1 REQUIRE_APP_INTENTS=1 ./scripts/bundle-app.sh
if ! bundled_number="$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")"; then
  bundled_number=""
fi
if [[ "$bundled_number" != "$BUILD_NUMBER" ]]; then
  echo "The build number of $app is \"$bundled_number\" instead of $BUILD_NUMBER." >&2
  exit 1
fi
codesign --verify --deep --strict "$app"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ "$identity" != Developer\ ID\ Application:* ]]; then
    echo "Notarisation needs CODESIGN_IDENTITY (a Developer ID certificate)." >&2
    exit 1
  fi
  submit="build/ClipKnot-notarize.zip"
  ditto -c -k --keepParent "$app" "$submit"
  xcrun notarytool submit "$submit" --keychain-profile "$NOTARY_PROFILE" --wait
  rm -f "$submit"
  xcrun stapler staple "$app"
  spctl --assess --type execute --verbose "$app"
fi

rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
(cd build && shasum -a 256 "$(basename "$zip")") > "$checksum"
echo "Built $zip (build number $BUILD_NUMBER)"
echo "SHA-256: $(cut -d' ' -f1 "$checksum")"
