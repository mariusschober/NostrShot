# Publishing Nostr Shot for Android

[Android guide](README.md) · [Zapstore listing](../zapstore.yaml) · [Zapstore publishing guide](https://zapstore.dev/help/publish)

The public package is `com.nostrpost.app`. The Android signing certificate controls which APKs can update an installed copy. Separately, a Nostr signer approves the Zapstore listing and its ownership claim. Keep the two credentials separate.

## Prepare a release

1. Check the version name and increment the version code in [app/build.gradle.kts](app/build.gradle.kts). Update the [changelog](CHANGELOG.md). Check the [listing text](../zapstore.yaml) and [screenshots](../docs/android/).
2. Use a clean, reviewed checkout. Install JDK 17 or 21, Android SDK 36 with Build Tools 36.0.0, and [zsp](https://zapstore.dev/developers). Check the downloaded binary against the published checksum.
3. From the repository root, run the checks and build the unsigned APK.

```sh
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleRelease)
```

## Sign and publish

For an **existing app**, restore its original keystore at `android/.signing/release.p12` and the saved certificate fingerprint at `android/.signing/certificate.sha256`. Compare the certificate against the previous public release. Run the following in a terminal from the repository root.

```sh
./android/scripts/zapstore.sh
```

Only for an **initial release with no existing production key**, append `--init`. This creates an encrypted PKCS#12 keystore with alias `nostr-shot`. Choose a unique password. Save it in a password manager and keep a separate secure backup of the keystore and fingerprint. The files are ignored by Git. Never commit them or attach them to a release. Losing the key can prevent future updates.

The script verifies the package, build type, ARM64 support, APK alignment and signature, then starts the interactive Zapstore wizard. The signed file is `android/dist/nostr-shot.apk`. This workflow uses a local APK and requires no GitHub Actions.

- Accept the local APK offered by the wizard. Verify the app ID, version, certificate and repository.
- For a first claim, supply the keystore path printed by the script. Enter its password locally. Choose your Nostr signer, review the publisher identity and approve the claim on your signer.
- Review the listing and authorize publication. Keep private keys, signer connection strings and passwords out of Git, logs and support requests.
- Check the catalog with `zsp check --json` from the repository root. A pending submission still needs catalog verification. Confirm the listed version code and certificate before announcing availability.

If interrupted after signing, run `zsp` from the project root to resume. Never use a debug keystore for public distribution. A locally installed build with a different certificate cannot be upgraded directly by the public APK. Preserve the existing installation until any locally stored identity and drafts are backed up.
