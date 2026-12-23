#!/bin/bash
# Releases the Android app: builds and signs it, puts it on GitHub and signs the new Zapstore listing.
# Run it from a terminal on the computer that has the release key. apksigner reads the keystore password itself.
# Nothing is public before you type the version number. If it stops halfway, run it again.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
repo=mariusschober/NostrShot
certificate=9430783871c244240bcbac3232a3385c381203a8a6a007ec61bcb4843b7c5f2a
store=android/.signing/release.p12

jdk=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
[[ -n "${JAVA_HOME:-}" || ! -d $jdk ]] || export JAVA_HOME=$jdk
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
export PATH="$HOME/.local/bin:$ANDROID_HOME/build-tools/36.0.0:${JAVA_HOME:-/usr}/bin:$PATH"
die() { printf '%s\n' "$@" >&2; exit 1; }
for tool in java apksigner zipalign aapt gh zsp; do
    command -v "$tool" >/dev/null || die "Missing $tool"
done
gh auth status -h github.com >/dev/null 2>&1 || die "Sign in to GitHub first with: gh auth login"

field() { sed -nE "s/^ *$1 = \"?([^\"]+)\"?\$/\\1/p" android/app/build.gradle.kts; }
version=$(field versionName)
code=$(field versionCode)
tag=v$version
name=Nostr-Shot-$version.apk
[[ $version =~ ^[0-9]+(\.[0-9]+)+$ && $code =~ ^[0-9]+$ ]] || die "Can't read the version from build.gradle.kts."

# Signs the APK, asks, and puts it on GitHub.
release() {
    [[ -s $store && ! -L $store && ! -L android/.signing && ! -L android/dist ]] || die "Missing release key. Restore android/.signing/release.p12 from its backup."
    git diff --quiet HEAD -- android docs/android zapstore.yaml || die "Commit your changes first."
    local commit
    commit=$(git rev-parse HEAD)
    [[ $(git ls-remote "https://github.com/$repo" refs/heads/main | cut -f1) == "$commit" ]] || die "Switch to main and pull first. A release is built from the newest commit on GitHub."

    echo "Building Nostr Shot $version ($code) from commit ${commit:0:7}. This takes a minute or two."
    (cd android && ./gradlew -q :app:assembleRelease)
    local apk=android/app/build/outputs/apk/release/app-release-unsigned.apk badging
    badging=$(aapt dump badging "$apk")
    [[ $badging == "package: name='com.nostrpost.app' versionCode='$code' versionName='$version' "* && $badging == *"'arm64-v8a'"* && $badging != *application-debuggable* ]] || die "Unexpected package, version, ABI or build type."

    mkdir -p android/dist
    work=$(mktemp -d android/dist/.release.XXXXXXXX)
    trap 'rm -rf "$work"' EXIT
    zipalign -P 16 -f 4 "$apk" "$work/aligned.apk"
    echo "Enter the password of the Android release keystore. It isn't shown while you type."
    apksigner sign --ks "$store" --ks-key-alias nostr-shot --out "$work/$name" "$work/aligned.apk" 2> "$work/error" ||
        die "$(head -n 2 "$work/error")" "Not signed. If the password was wrong, run this again."
    zipalign -c -P 16 4 "$work/$name"
    [[ $(apksigner verify --print-certs "$work/$name" | awk '/^Signer #1 certificate SHA-256 digest:/ {print $NF}') == "$certificate" ]] || die "Unexpected signing certificate."
    mv "$work/$name" "android/dist/$name"
    local hash
    hash=$(shasum -a 256 "android/dist/$name" | cut -d' ' -f1)

    # What's new comes from this version's section of the changelog.
    local news
    news=$(awk -v heading="## [$version]" 'index($0, "## [") == 1 { on = index($0, heading) == 1; next } on' android/CHANGELOG.md)
    [[ $news == *[![:space:]]* ]] || die "The changelog has no section for $version."
    cat > "$work/notes.md" <<NOTES
![Nostr Shot for Android](https://raw.githubusercontent.com/$repo/$commit/docs/android/cover.png)
$news

## Install

Download **$name** below, or update in [Zapstore](https://zapstore.dev/apps/com.nostrpost.app) once it shows $version. A development build signed with a different key can't update in place. Back up your identity before you remove any installation.

## Verify

- Package \`com.nostrpost.app\` · version code \`$code\` · Android 9 or later
- APK SHA-256 \`$hash\`
- Signing certificate SHA-256 \`$certificate\`
NOTES

    printf '%s\n' "" "Nostr Shot $version ($code) is signed. The signature and the certificate are right." \
        "To try this exact file on a phone first, press Return now. It is android/dist/$name"
    local answer
    read -r -p "To publish it on GitHub and Zapstore for everyone, type $version: " answer
    [[ $answer == "$version" ]] || { echo "Stopped. Nothing is public."; exit 0; }
    gh release create "$tag" "android/dist/$name" --repo "$repo" --target "$commit" --latest \
        --title "Nostr Shot $version for Android" --notes-file "$work/notes.md"
}

case $(gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft 2>/dev/null || echo none) in
    false) echo "GitHub already has Nostr Shot $version. Going on with Zapstore." ;;
    none) release ;;
    *) die "GitHub has an unfinished draft of $version. Delete the draft there, then run this again." ;;
esac

# GitHub shows a new release to everyone after up to a minute.
for (( try = 0; try < 24; try++ )); do
    curl -fsS "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null | grep -q "\"tag_name\": *\"$tag\"" && break
    sleep 5
done
commit=$(gh api "repos/$repo/commits/$tag" --jq .sha)

# This publishes the version right away. Without it, Zapstore would find the version on its next visit to GitHub,
# but keep the old icon, text and pictures. Those carry the owner's Nostr signature.
printf '%s\n' "" "Now the Zapstore listing. Open Amber, or the signer you use, and keep it open." \
    "It gets about ten requests, most of them for the pictures, and each one waits 30 seconds." \
    "Let the signer remember your answer, so that it doesn't ask for every picture."
read -r -p "Press Return when it is open. "
zsp publish --skip-preview --release-filter "^${tag//./\\.}\$" --commit "$commit" zapstore.yaml ||
    die "The listing is not signed yet. The reason is above." \
        "GitHub has $version, and Zapstore picks it up on its next visit." \
        "The new icon, text and pictures need your signature. Run this again for that."
echo "Done. Zapstore shows it in a few minutes: https://zapstore.dev/apps/com.nostrpost.app"
