#!/bin/bash
# Proves that another program cannot load code into Nostr Shot. Code inside the
# process could read the private key without macOS asking anyone.
#
# The same harmless library is offered to the app as built and to a copy signed
# without the Hardened Runtime. Only the copy may load it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Nostr Shot.app}"
WORK=build/check/injection
mkdir -p "$WORK"
cat > "$WORK/marker.c" <<'C'
#include <stdio.h>
__attribute__((constructor)) static void loaded(void) { puts("LOADED"); fflush(stdout); }
C
xcrun clang -dynamiclib "$WORK/marker.c" -o "$WORK/marker.dylib"
codesign --force --sign - "$WORK/marker.dylib" 2>/dev/null
cp "$APP/Contents/MacOS/NostrShot" "$WORK/unprotected"
codesign --force --sign - "$WORK/unprotected" 2>/dev/null

offer() { DYLD_INSERT_LIBRARIES="$PWD/$WORK/marker.dylib" "$1" --version; }
CONTROL=$(offer "$WORK/unprotected")
RESULT=$(offer "$APP/Contents/MacOS/NostrShot")
[[ "$CONTROL" == *LOADED* ]] || { echo "The control did not load the library, so this check proves nothing." >&2; exit 1; }
[[ "$RESULT" != *LOADED* ]] || { echo "Foreign code was loaded into the app." >&2; exit 1; }
echo "Passed: foreign code is refused (version $RESULT)"
