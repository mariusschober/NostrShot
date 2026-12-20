#!/bin/bash
# Run in a logged-in Mac session, with other Nostr Shot instances closed.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Nostr Shot.app}"
codesign --verify --deep --strict "$APP"
test -f "$APP/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle/Contents/Resources/en.lproj/Localizable.strings"
"$APP/Contents/MacOS/NostrShot" --smoke-settings | tee build/check-shot.log | grep -Fxq 'Settings opened twice with three shortcut recorders'
