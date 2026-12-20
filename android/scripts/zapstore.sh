#!/bin/bash
# Run from a terminal. The keystore password is read locally by the signing tools.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
export PATH="$HOME/.local/bin:$PATH"
if [[ -z "${JAVA_HOME:-}" && -d /opt/homebrew/opt/openjdk@21 ]]; then
    export JAVA_HOME=/opt/homebrew/opt/openjdk@21
fi
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
export PATH="$sdk/build-tools/36.0.0:${JAVA_HOME:-/usr}/bin:$PATH"
die() { printf '%s\n' "$*" >&2; exit 1; }
for tool in keytool apksigner zipalign aapt zsp; do
    command -v "$tool" >/dev/null || die "Missing $tool"
done
case "${1:-}" in
    --init|"") ;;
    *) die "Use --init only for a first release, or omit it to reuse the existing key." ;;
esac
apk=android/app/build/outputs/apk/release/app-release-unsigned.apk
keys=android/.signing
store="$keys/release.p12"
dest=android/dist/nostr-shot.apk
[[ -s $apk && -s zapstore.yaml ]] || die "Build the release APK first and check zapstore.yaml."
[[ ! -L $keys && ! -L $store && ! -L android/dist ]] || die "Refusing a symlink in the release path."
badging=$(aapt dump badging "$apk")
[[ $badging == "package: name='com.nostrpost.app' "* && $badging == *"'arm64-v8a'"* && $badging != *application-debuggable* ]] || die "Unexpected package, ABI or build type."
printf '%s\n' "${badging%%$'\n'*}"
mkdir -p "$keys" android/dist
chmod 700 "$keys"
if [[ ! -e $store ]]; then
    [[ ${1:-} == --init && ! -e $dest && ! -e $keys/certificate.sha256 ]] || die "Missing release key. Restore the original backup before updating."
    echo "Choose a unique password for the first Android release and save it in your password manager."
    keytool -genkeypair -storetype PKCS12 -keystore "$store" -alias nostr-shot \
        -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 18263 -dname "CN=Nostr Shot Android"
fi
chmod 600 "$store"
work=$(mktemp -d android/dist/.sign.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
zipalign -P 16 -f 4 "$apk" "$work/aligned.apk"
apksigner sign --ks "$store" --ks-key-alias nostr-shot --out "$work/signed.apk" "$work/aligned.apk"
zipalign -c -P 16 4 "$work/signed.apk"
cert() {
    apksigner verify --print-certs "$1" | awk '/^Signer #1 certificate SHA-256 digest:/ {print $NF}'
}
digest=$(cert "$work/signed.apk")
[[ ${#digest} == 64 ]] || die "Could not verify the APK certificate."
if [[ -e $keys/certificate.sha256 ]]; then
    [[ $(cat "$keys/certificate.sha256") == "$digest" ]] || die "Unexpected signing certificate."
fi
if [[ -e $dest ]]; then
    [[ $(cert "$dest") == "$digest" ]] || die "The previous APK has a different signing certificate."
fi
printf '%s\n' "$digest" > "$keys/certificate.sha256"
mv "$work/signed.apk" "$dest"
echo "Verified release signing certificate SHA-256  $digest"
echo "Keep a secure backup of this keystore and its password before publishing."
echo "Accept the default APK in Zapstore. When asked for the signing keystore, enter"
echo "$PWD/$store"
zsp
