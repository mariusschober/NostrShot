#!/bin/bash
# Compiles Resources/AppIcon.icon into <folder>/Assets.car and AppIcon.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"
# actool passes its paths to a background service with its own working folder,
# so every path must be absolute.
OUT=$(cd "$1" && pwd)
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$OUT" --app-icon AppIcon --include-all-app-icons \
    --output-partial-info-plist "$OUT/icon.plist" --platform macosx --target-device mac \
    --minimum-deployment-target 14.0 --development-region en --enable-on-demand-resources NO \
    --errors --warnings --output-format human-readable-text || { echo "actool could not compile the icon" >&2; exit 1; }
test -s "$OUT/Assets.car"
test -s "$OUT/AppIcon.icns"
