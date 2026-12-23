# Publishing Nostr Shot for Android

[Android guide](README.md) · [Zapstore listing](../zapstore.yaml) · [Zapstore publishing guide](https://zapstore.dev/help/publish)

A release goes from your computer to [GitHub Releases](https://github.com/mariusschober/NostrShot/releases), and from there to [Zapstore](https://zapstore.dev/apps/com.nostrpost.app). It needs two separate credentials.

- **The Android release key** decides which APKs can update an installed copy of `com.nostrpost.app`. It stays on your computer.
- **Your Nostr signer**, such as Amber, signs the Zapstore listing.

## Prepare a release

1. Raise the version name and the version code in [app/build.gradle.kts](app/build.gradle.kts). Add a section for the version to the [changelog](CHANGELOG.md). It becomes the release notes on GitHub and Zapstore. Check the [listing text](../zapstore.yaml) and the [pictures](../docs/android/).
2. Install JDK 17 or 21, Android SDK 36 with Build Tools 36.0.0, the [GitHub CLI](https://cli.github.com) and [zsp](https://zapstore.dev/developers). Check the downloaded zsp binary against the published checksum. Sign in to GitHub with `gh auth login`.
3. Run the checks from the repository root, and try photos and video on a real phone.

```sh
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)
```

4. Merge everything into `main`.

## Release it

On the computer that has the release key, switch to `main`, pull, and run this from the repository root.

```sh
./android/scripts/release.sh
```

1. The script builds the APK from the newest commit on GitHub and checks the package, version, ARM64 support and alignment.
2. It asks for the keystore password, signs the APK and compares the certificate with the [public fingerprint](README.md#verify-an-android-release).
3. It asks you to type the version number. Nothing is public before that. Press Return instead to stop and try `android/dist/Nostr-Shot-<version>.apk` on a phone first.
4. It creates the GitHub release with the APK, the release notes and the checksums.
5. It sends the Zapstore listing to your signer. Open the signer before you go on, because each request waits only 30 seconds.

If it stops halfway, run it again. Once GitHub has the version, the script goes straight to the listing.

## What Zapstore takes from where

- **New versions** come from GitHub Releases. Step 5 publishes a version right away. Zapstore also visits GitHub by itself and adds new versions to the claimed listing. It reads [zapstore.yaml](../zapstore.yaml) for that, so the file must name the repository and never an APK on your computer.
- **The icon, text and pictures** carry the owner’s Nostr signature, so they change only with step 5. The signer connection is `SIGN_WITH` in `.env`, which Git ignores.
- **The claim** ties the signing certificate to the owner’s Nostr key. It is valid until 19 December 2028. Run `zsp` to renew it.

Check the result with `zsp check --json zapstore.yaml`. Confirm the listed version code before you announce a release.

## Keep the release key safe

The keystore is `android/.signing/release.p12` with the alias `nostr-shot`. Git ignores it. Keep a backup of the file, and its password in your password manager. Without them nobody can update the installed apps. Never commit the keystore, attach it to a release or hand it to a build service. Keep passwords, private keys and signer connection strings out of logs and support requests.

Never publish a build signed with a debug key. A debug build has a different certificate, so a public release can’t update it in place. To move a phone from a debug build to the release, use **Settings → Back up your key** first, remove the debug build, install the release and import the key.
