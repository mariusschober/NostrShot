#!/bin/bash
# Checks the finished app in use: menu, composer, editing, images and Settings.
#
# Run it in a logged-in Mac session and leave the keyboard alone for ten seconds.
# It checks a copy with its own bundle id, so your key, your notes and a running
# Nostr Shot stay out of it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/Nostr Shot.app"
codesign --verify --deep --strict "$APP"
test -f "$APP/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle/Contents/Resources/en.lproj/Localizable.strings"
COPY=$(./scripts/make_check_app.sh 2>/dev/null | tail -1)
rm -f build/check/check.log
open -g -W "$COPY" --args --check-picker
cat build/check/check.log
tail -1 build/check/check.log | grep -Fxq 'Passed: the composer opens and stays after Settings was open'
