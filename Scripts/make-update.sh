#!/bin/bash
# Zips and signs dist/Headroom.app for the in-app updater. Usage: make-update.sh <version>
# Reads the Ed25519 signing key from the login Keychain and passes it on stdin, never in the environment.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
zip="dist/Headroom-${version}.zip"

rm -f "$zip" "${zip}.sig"
ditto -c -k --keepParent dist/Headroom.app "$zip"
security find-generic-password -s "Headroom update key" -w | swift Scripts/sign-update.swift "$zip" dist/Headroom.app/Contents/Info.plist
