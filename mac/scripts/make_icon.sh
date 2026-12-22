#!/bin/bash
# Redraws the app icon from Sources/NostrBar/UI/ShotMark.swift. Run it after
# changing the mark, then commit both results. Needs Xcode 26 or later.
#
#   Resources/AppIcon.icon   layered source, compiled into the app by build_app.sh
#   Resources/AppIcon.icns   flat fallback for building without Xcode
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/icon Resources
cat Sources/NostrBar/UI/ShotMark.swift scripts/make_icon.swift > build/icon/RenderShot.swift
swiftc -O build/icon/RenderShot.swift -o build/icon/render
build/icon/render Resources/AppIcon.icon
scripts/compile_icon.sh build/icon
cp build/icon/AppIcon.icns Resources/AppIcon.icns
echo "Updated Resources/AppIcon.icon and Resources/AppIcon.icns"
