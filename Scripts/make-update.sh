#!/bin/bash
# Zips and signs dist/Headroom.app for the in-app updater. Usage: make-update.sh <version>
# Reads the Ed25519 signing key from HEADROOM_UPDATE_KEY or the login Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
zip="dist/Headroom-${version}.zip"

if [ -z "${HEADROOM_UPDATE_KEY:-}" ]; then
  HEADROOM_UPDATE_KEY="$(security find-generic-password -s "Headroom update key" -w)"
  export HEADROOM_UPDATE_KEY
fi

rm -f "$zip" "${zip}.sig"
ditto -c -k --keepParent dist/Headroom.app "$zip"
swift Scripts/sign-update.swift "$zip" dist/Headroom.app/Contents/Info.plist
