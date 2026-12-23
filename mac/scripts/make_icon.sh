#!/bin/bash
# Redraws the app icon from Sources/NostrBar/UI/ShotMark.swift. Run it after
# changing the mark, then commit the results. Needs Xcode 26 or later.
#
#   Resources/AppIcon.icon   layered source, compiled into the app by build_app.sh
#   Resources/AppIcon.icns   flat fallback for building without Xcode
#   ../docs/mac/icon.png     the picture in the guides
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/icon Resources
cat Sources/NostrBar/UI/ShotMark.swift scripts/make_icon.swift > build/icon/RenderShot.swift
swiftc -O build/icon/RenderShot.swift -o build/icon/render
build/icon/render Resources/AppIcon.icon
scripts/compile_icon.sh build/icon
cp build/icon/AppIcon.icns Resources/AppIcon.icns
sips -s format png -z 256 256 Resources/AppIcon.icns --out ../docs/mac/icon.png >/dev/null
echo "Updated Resources/AppIcon.icon, Resources/AppIcon.icns and docs/mac/icon.png"
