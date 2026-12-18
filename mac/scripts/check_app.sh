#!/bin/bash
# Run in a logged-in Mac session, with other NostrBar instances closed.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/NostrBar.app}"
codesign --verify --deep --strict "$APP"
test -f "$APP/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle/Contents/Resources/en.lproj/Localizable.strings"
"$APP/Contents/MacOS/NostrBar" --smoke-settings | tee /dev/stderr | grep -Fxq 'Settings opened twice with three shortcut recorders'
