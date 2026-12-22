#!/bin/bash
# Copies the built app under a separate bundle id, so that checks never touch
# the owner's shortcuts, preferences, Keychain or a running Nostr Shot.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/check/Nostr Shot Check.app"
mkdir -p build/check
ditto "build/Nostr Shot.app" "$APP"
plutil -replace CFBundleIdentifier -string com.nostrbar.app.smoketest "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string "Nostr Shot Check" "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Nostr Shot Check" "$APP/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/NostrShot.entitlements --sign - "$APP"
echo "$PWD/$APP"
