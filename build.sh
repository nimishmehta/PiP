#!/bin/zsh
# Builds PiP.app into ./build (universal: Apple silicon + Intel).
# Usage: ./build.sh [--run]
# Set SIGN_ID to a "Developer ID Application: …" identity for a distributable build;
# without it the app is ad-hoc signed for local use.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-1.1}"
BUILD_NUMBER="${BUILD_NUMBER:-2}"
APP=build/PiP.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

pids=()
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 \
    -target "$arch-apple-macos13.0" \
    -framework AppKit -framework WebKit \
    Sources/*.swift -lsqlite3 -o "build/obj/PiP-$arch" &
  pids+=($!)
done
for pid in $pids; do wait $pid; done   # stops here if either build failed
lipo -create build/obj/PiP-arm64 build/obj/PiP-x86_64 -output "$APP/Contents/MacOS/PiP"

[[ -f Assets/AppIcon.icns ]] || python3 Assets/make_icon.py
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PiP</string>
  <key>CFBundleDisplayName</key><string>PiP</string>
  <key>CFBundleIdentifier</key><string>local.pip.floating</string>
  <key>CFBundleExecutable</key><string>PiP</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSUIElement</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
PLIST

if [[ -n "${SIGN_ID:-}" ]]; then
  # Hardened runtime + secure timestamp are required for notarization
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"

if [[ "${1:-}" == "--run" ]]; then open "$APP"; fi
