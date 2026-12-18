#!/bin/bash
# Builds NostrBar.app from the SwiftPM release build output.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
NAME=NostrBar
VERSION=$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' Sources/NostrBar/AppConstants.swift)

swift build -c "$CONFIG" --disable-automatic-resolution
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
SHORTCUTS="KeyboardShortcuts_KeyboardShortcuts.bundle"
test -d "$BIN/$SHORTCUTS" || { echo "Missing $BIN/$SHORTCUTS" >&2; exit 1; }

APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# SwiftPM's Bundle.module resolves the recorder's strings here on installed Macs.
ditto "$BIN/$SHORTCUTS" "$APP/Contents/Resources/$SHORTCUTS"

# Generate the app icon if missing.
if [ ! -f build/AppIcon.icns ]; then
    swift scripts/make_icon.swift build/icon.iconset >/dev/null
    iconutil -c icns build/icon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$NAME</string>
	<key>CFBundleIdentifier</key>
	<string>com.nostrbar.app</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$NAME</string>
	<key>CFBundleDisplayName</key>
	<string>$NAME</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>5</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>MIT License</string>
	<key>NSMicrophoneUsageDescription</key>
	<string>NostrBar uses the microphone only when you dictate a note.</string>
	<key>NSSpeechRecognitionUsageDescription</key>
	<string>Dictation runs entirely on this Mac; your speech never leaves it.</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST

REVISION=$(git rev-parse --verify HEAD || echo unknown)
if [ -n "$(git status --porcelain -- Sources Package.swift Package.resolved scripts)" ]; then REVISION="$REVISION-dirty"; fi
SOURCE_HASH=$(find Sources scripts -type f -print | LC_ALL=C sort | while read -r path; do shasum -a 256 "$path"; done | shasum -a 256 | cut -d' ' -f1)
plutil -insert NostrBarRevision -string "$REVISION" "$APP/Contents/Info.plist"
plutil -insert NostrBarSourceSHA256 -string "$SOURCE_HASH" "$APP/Contents/Info.plist"
plutil -insert NostrBarToolchain -string "$(swift --version | head -1)" "$APP/Contents/Info.plist"
cp "$BIN/$NAME" "$APP/Contents/MacOS/$NAME"
# Strip debug symbols and local symbols: saves ~200K __LINKEDIT resident and
# keep the matching symbol archive outside the distribution.
UUID=$(dwarfdump --uuid "$BIN/$NAME" | awk 'NR==1 {print $2}')
SYMBOLS="build/symbols/$UUID"
mkdir -p "$SYMBOLS"
if [ -d "$BIN/$NAME.dSYM" ]; then
    ditto "$BIN/$NAME.dSYM" "$SYMBOLS/$NAME.dSYM"
else
    dsymutil "$BIN/$NAME" -o "$SYMBOLS/$NAME.dSYM"
fi
dwarfdump --uuid "$SYMBOLS/$NAME.dSYM" | grep -q "$UUID"
strip -x -S "$APP/Contents/MacOS/$NAME" 2>/dev/null || true
codesign --force --sign "${NOSTRBAR_SIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP"

echo "Built $APP"
