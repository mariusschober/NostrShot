#!/bin/bash
# Builds Nostr Shot.app from the SwiftPM release build output.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
NAME=$(sed -n 's/.*static let productName = "\([^"]*\)".*/\1/p' Sources/NostrBar/AppConstants.swift)
test -n "$NAME"
EXEC=NostrShot
PRODUCT=NostrBar
BUILD_FLAGS=(-c "$CONFIG")
# SwiftPM stamps the oldest supported macOS into the binary as its SDK. macOS would
# then draw windows and controls the way they looked in that version.
SDK=$(xcrun --sdk macosx --show-sdk-version)
BUILD_FLAGS+=(-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK")
if [[ "${SWIFTPM_DISABLE_SANDBOX:-}" == 1 ]]; then BUILD_FLAGS+=(--disable-sandbox); fi
VERSION=$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' Sources/NostrBar/AppConstants.swift)

swift build "${BUILD_FLAGS[@]}" --disable-automatic-resolution
BIN="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
SHORTCUTS="KeyboardShortcuts_KeyboardShortcuts.bundle"
test -d "$BIN/$SHORTCUTS" || { echo "Missing $BIN/$SHORTCUTS" >&2; exit 1; }

APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# SwiftPM's Bundle.module resolves the recorder's strings here on installed Macs.
ditto "$BIN/$SHORTCUTS" "$APP/Contents/Resources/$SHORTCUTS"

# The layered icon needs Xcode's compiler. Without Xcode the flat one is used.
# After changing the mark, run scripts/make_icon.sh.
if xcrun --find actool >/dev/null 2>&1 && scripts/compile_icon.sh build/icon >/dev/null; then
    cp build/icon/Assets.car build/icon/AppIcon.icns "$APP/Contents/Resources/"
else
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$EXEC</string>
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
	<string>8</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIconName</key>
	<string>AppIcon</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>MIT License</string>
	<key>NSMicrophoneUsageDescription</key>
	<string>$NAME uses the microphone only when you dictate a note.</string>
	<key>NSSpeechRecognitionUsageDescription</key>
	<string>Dictation runs entirely on this Mac. Your speech never leaves it.</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST

REVISION=$(git rev-parse --verify HEAD || echo unknown)
if [ -n "$(git status --porcelain -- Sources Resources Package.swift Package.resolved scripts)" ]; then REVISION="$REVISION-dirty"; fi
SOURCE_HASH=$(find Sources Resources scripts -type f -print | LC_ALL=C sort | while read -r path; do shasum -a 256 "$path"; done | shasum -a 256 | cut -d' ' -f1)
plutil -insert NostrShotRevision -string "$REVISION" "$APP/Contents/Info.plist"
plutil -insert NostrShotSourceSHA256 -string "$SOURCE_HASH" "$APP/Contents/Info.plist"
plutil -insert NostrShotToolchain -string "$(swift --version | head -1)" "$APP/Contents/Info.plist"
cp "$BIN/$PRODUCT" "$APP/Contents/MacOS/$EXEC"
# Strip debug symbols and local symbols: saves ~200K __LINKEDIT resident and
# keep the matching symbol archive outside the distribution.
UUID=$(dwarfdump --uuid "$BIN/$PRODUCT" | awk 'NR==1 {print $2}')
SYMBOLS="build/symbols/$UUID"
mkdir -p "$SYMBOLS"
if [ -d "$BIN/$PRODUCT.dSYM" ]; then
    ditto "$BIN/$PRODUCT.dSYM" "$SYMBOLS/$EXEC.dSYM"
else
    dsymutil "$BIN/$PRODUCT" -o "$SYMBOLS/$EXEC.dSYM"
fi
dwarfdump --uuid "$SYMBOLS/$EXEC.dSYM" | grep -q "$UUID"
strip -x -S "$APP/Contents/MacOS/$EXEC" 2>/dev/null || true
# The Hardened Runtime keeps other programs from loading code into this one and
# reading the private key through it. Never build without it.
codesign --force --options runtime --entitlements Resources/NostrShot.entitlements \
    --sign "${NOSTRBAR_SIGN_IDENTITY:--}" "$APP"
codesign --verify --deep --strict "$APP"
SIGNATURE=$(codesign --display --verbose=4 "$APP" 2>&1)
[[ "$SIGNATURE" == *"flags="*"runtime"* ]] || { echo "Hardened Runtime is missing" >&2; exit 1; }

echo "Built $APP"
