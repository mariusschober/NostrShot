#!/bin/bash
# Photographs every surface of the app with sample content.
# usage: scripts/gallery.sh <folder> [composer receipt settings welcome shot guide light dark]
# NOSTRBAR_BACKDROP=<folder with light.jpg and dark.jpg> puts your own picture behind the glass.
#
# It works behind a large window that is open anyway, so you can keep using the
# Mac. The debug build it starts has its own bundle id and never sees your key.
set -euo pipefail
FOLDER="$(mkdir -p "$1" && cd "$1" && pwd)"
shift
cd "$(dirname "$0")/.."
APP="build/check/Nostr Shot Gallery.app"
FLAGS=(--disable-automatic-resolution -Xlinker -platform_version -Xlinker macos -Xlinker 14.0
       -Xlinker "$(xcrun --sdk macosx --show-sdk-version)")
swift build "${FLAGS[@]}"
mkdir -p build/check
ditto "build/Nostr Shot.app" "$APP"
cp "$(swift build "${FLAGS[@]}" --show-bin-path)/NostrBar" "$APP/Contents/MacOS/NostrShot"
plutil -replace CFBundleIdentifier -string com.nostrbar.app.smoketest "$APP/Contents/Info.plist"
codesign --force --options runtime --entitlements Resources/NostrShot.entitlements --sign - "$APP"
STATUS=0
NOSTRBAR_GALLERY="$FOLDER" "$APP/Contents/MacOS/NostrShot" --gallery "$@" || STATUS=$?
cat build/check/check.log
exit "$STATUS"
