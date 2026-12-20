#!/bin/bash
# Packages build/Nostr Shot.app into a drag-to-Applications disk image.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build_app.sh

STAGING="build/dmg-staging"
rm -rf "$STAGING" build/Nostr-Shot.dmg
mkdir -p "$STAGING"
cp -R "build/Nostr Shot.app" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

hdiutil create \
    -volname "Nostr Shot" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "build/Nostr-Shot.dmg"

rm -rf "$STAGING"
echo "Packaged build/Nostr-Shot.dmg"
