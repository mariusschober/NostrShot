# Android architecture

[User guide](README.md) · [Security model](SECURITY.md) · [Release guide](PUBLISHING.md)

## Entry points and state

[MainActivity](app/src/main/java/com/nostrpost/app/MainActivity.kt) routes a launcher start, plain-text share, widget, Quick Settings tile or camera shortcut into a single task. The quick editor uses a native Android text field in a translucent window. It defers Compose until expansion or setup. No overlay permission is needed. The full app covers what is behind it, so the home screen can stop drawing, and it follows the phone’s rotation.

[ComposerViewModel](app/src/main/java/com/nostrpost/app/composer/ComposerViewModel.kt) owns the draft, attachment, signer request and retry state. Both editors share this model. DataStore loads the draft, identity, relays, media host and the unlock setting in one snapshot. Writes are serialized, debounced for 300 ms and flushed on pause and before signing. Shared text arriving during delivery stays separate until the outcome is known.

The resizable widget chooses a RemoteViews layout for the space the launcher provides. Updates occur on placement, resizing and transitions between empty and nonempty drafts. The photo and video widgets open the camera via distinct immutable intents. No widget publishes a note directly.

## Signatures and delivery

1. For a text note, construct a kind 1 event. For an attachment, prepare and upload the file first, then include its public URL and NIP-92 media attributes in the note.
2. [SignerRepository](app/src/main/java/com/nostrpost/app/signing/SignerRepository.kt) uses the selected local or NIP-55 signer. Setup asks one chosen signer, by package, for the public key and for permission to sign text notes and upload passes (kinds 1 and 24242). Without the package, any app could answer in the signer’s place. The external path first tries remembered approval via the signer’s content provider. When interactive approval is needed it launches a package-targeted intent. An explicit rejection stops the operation.
3. [EventVerifier](app/src/main/java/com/nostrpost/app/nostr/EventVerifier.kt) compares the signed fields against the request, recomputes the canonical event ID and verifies the Schnorr signature. The app uses the ACINQ secp256k1 Android library with a JVM binding for tests.
4. [RelayPublisher](app/src/main/java/com/nostrpost/app/nostr/RelayPublisher.kt) sends the same signed event over concurrent OkHttp WebSockets. Each attempt has an eight-second deadline. The person is done with the first matching acknowledgement, and the other relays continue in a scope that outlives the screen. If none accepts, a matching duplicate response also counts as delivery. If the person cancels before any relay has the note, nothing more is sent. There are no background subscriptions or persistent publishing jobs.

An uncertain delivery leaves the draft and signed event available. An unchanged retry with the same account can reuse the event ID. The event cache is in memory. A new process restores draft text only.

## Keys

[AndroidKeystoreSecretStore](app/src/main/java/com/nostrpost/app/security/AndroidKeystoreSecretStore.kt) encrypts a local key with a wrapping key in Android Keystore. A new file replaces the old one only after it was read back, opened and compared with the key that belongs in it. Only a definite answer from Android counts as a lost key. Every other error keeps the file and lets the person try again.

[SecretGuard](app/src/main/java/com/nostrpost/app/nostr/SecretGuard.kt) looks for private keys in the text before it is saved, and again before anything is signed. [DeviceOwner](app/src/main/java/com/nostrpost/app/security/DeviceOwner.kt) opens the system’s own unlock screen for **Ask before each post**, a backup or a change of that setting. [SecretClip](app/src/main/java/com/nostrpost/app/security/SecretClip.kt) takes a copied key off the clipboard again.

## The moment of posting

[ShotMark](app/src/main/java/com/nostrpost/app/ui/ShotMark.kt) holds the numbers of the mark, the same as on the Mac. [Shot](app/src/main/java/com/nostrpost/app/composer/Shot.kt) is one Android view for both editors: the night opens from the Publish button, one light flies for each relay, and each shines with that relay’s answer. An upload fills a ring around the point first. The view draws only while something moves. With animations turned off in Android, it shows each state without movement.

## Media pipeline

The system picker returns a URI. Camera captures use a temporary URI grant for an app-private output file. The full composer handles review. Changing quality cancels unfinished work and starts again from the retained input. A failed replacement leaves the previous usable export intact.

[MediaQuality](app/src/main/java/com/nostrpost/app/media/MediaQuality.kt) chooses dimensions, JPEG quality and video targets. [MediaPrep](app/src/main/java/com/nostrpost/app/media/MediaPrep.kt) rebuilds photos and filters audio and video tracks. Higher bitrate videos can pass through Media3 first. The uploader receives only the final prepared file. The app hashes the exact bytes it sends.

[BlossomServer](app/src/main/java/com/nostrpost/app/media/BlossomServer.kt) models one HTTPS upload base and an optional public CDN origin. DataStore saves them together, independently of relays. The composer checks the selection before signing and again before upload. A kind 24242 authorization binds the file hash, hostname and a five-minute expiry. [Blossom](app/src/main/java/com/nostrpost/app/media/Blossom.kt) checks the response before the note can be signed. Custom servers must return the original file hash and size. For an optimized file from the default server, NIP-94 must link the upload to the public copy as described in [Security](SECURITY.md#what-the-app-verifies). Shot retains the public URL, hash, byte count and optional dimensions together for NIP-92 and retries.

A failed custom upload can be retried on the built-in server only after the user chooses it. This requires a fresh authorization. A verified upload stays pinned to its URL across note retries, even when the saved server changes. Text-only notes never contact a media host.
