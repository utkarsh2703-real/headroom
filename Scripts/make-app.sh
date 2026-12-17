#!/bin/bash
# Builds and signs dist/Headroom.app with Hardened Runtime. Usage: make-app.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
app="dist/Headroom.app"

swift build -c release --product Headroom
binary="$(swift build -c release --show-bin-path)/Headroom"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Headroom"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

if [ -n "${HEADROOM_CODE_REQUIREMENT:-}" ]; then
  plutil -replace HeadroomCodeRequirement -string "$HEADROOM_CODE_REQUIREMENT" "$app/Contents/Info.plist"
fi

sign_identity="${HEADROOM_SIGN_IDENTITY:-}"
if [ -z "$sign_identity" ]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Headroom Local Signing"'; then
    sign_identity="Headroom Local Signing"
  else
    sign_identity="-"
  fi
fi

if [ "$sign_identity" = "-" ]; then
  codesign --force --options runtime --sign - "$app"
else
  # Local self-signed certificates cannot use Apple's timestamp server.
  codesign --force --options runtime --timestamp=none --sign "$sign_identity" "$app"
fi

requirement=$(/usr/libexec/PlistBuddy -c "Print :HeadroomCodeRequirement" "$app/Contents/Info.plist")
codesign --verify --strict -R "=${requirement}" "$app"
echo "Built and signed $app ($version) with identity: $sign_identity"
