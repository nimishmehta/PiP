#!/bin/zsh
# Builds, signs (Developer ID), packages as a DMG, notarizes and staples PiP.
#
# One-time setup — store notarization credentials in your keychain:
#   xcrun notarytool store-credentials PiP-notary --apple-id <you@example.com> --team-id QFH65RZ2JG
#   (it prompts for an app-specific password from https://account.apple.com)
#
# Usage: ./release.sh            # VERSION=1.3 ./release.sh to bump
set -euo pipefail
cd "$(dirname "$0")"

export SIGN_ID="${SIGN_ID:-Developer ID Application: Nimish Mehta (QFH65RZ2JG)}"
PROFILE="${NOTARY_PROFILE:-PiP-notary}"
export VERSION="${VERSION:-1.2}"
DMG="dist/PiP-$VERSION.dmg"

./build.sh

# --- DMG with drag-to-Applications layout --------------------------------------
mkdir -p dist
rm -f "$DMG"
STAGE=$(mktemp -d)
cp -R build/PiP.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "PiP" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
echo "Packaged $DMG"

# --- Notarize + staple ---------------------------------------------------------
if [[ "${SKIP_NOTARIZE:-}" == "1" ]]; then echo "Skipping notarization"; exit 0; fi
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
echo "✅ Notarized: $DMG"
