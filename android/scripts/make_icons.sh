#!/bin/bash
# Redraws the Android icons from the mark that both apps share
# (mac/Sources/NostrBar/UI/ShotMark.swift). Run it on a Mac after changing the
# mark, then commit the six files it writes. ShotMark.kt needs the same change;
# a unit test fails until it has it.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/icons
cat ../mac/Sources/NostrBar/UI/ShotMark.swift scripts/make_icons.swift > build/icons/MakeIcons.swift
swiftc -O build/icons/MakeIcons.swift -o build/icons/make
build/icons/make app/src/main/res/drawable ../docs/android/icon.png
