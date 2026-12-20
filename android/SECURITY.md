# SECURITY.md — Nostr Shot

## Model

Preferred: **external NIP-55 signer** (Amber, etc.). App never receives private key. Local encrypted storage is fallback.

> Local signing necessarily has a larger attack surface than using a dedicated external signer.

## External signer

- Detect via `nostrsigner:` queries.
- Setup requests `sign_event` kind 1. Media publication also needs a kind 24242 upload authorization for the selected file.
- Try `ContentResolver` background if remembered; fallback to `Intent`.
- Verify returned event against the exact `UnsignedEvent` sent: kind==1, content byte-exact, empty tags, exact `created_at`, pubkey, id == sha256(canonical), Schnorr `verifySchnorr`; the `result` signature must match `event.sig`. Any change is rejected, not just logged.
- Reject on `rejected==true`, missing fields, verification fail.
- Handle signer uninstalled → "Signer unavailable", do not silently fallback.

## Local secret handling

- Import: `nsec1` (Bech32 hrp nsec, 32 bytes) or hex 64 chars, parsed directly into a `ByteArray` (no extra hex String), validated, pubkey derived via `secp256k1.pubkeyCreate` (x-only), encrypted, then the byte buffer is zeroed in `finally`. The full npub must be confirmed before saving.
- The Clipboard is cleared after a successful import only when it still contains the imported key; unrelated clipboard content is never touched. JVM `String` input cannot be securely zeroed — this is a bounded best-effort improvement, not a guarantee.
- Keystore: `ALIAS nostr_wrap_key`, `AES/GCM/NoPadding`, 256-bit, `RANDOMIZED_REQUIRED`, `USER_AUTH_REQUIRED false`. StrongBox attempted if `FEATURE_STRONGBOX_KEYSTORE`, otherwise Android Keystore with the available protection level.
- Reading a secret **never** creates or deletes the wrapping key. If the key is missing/invalidated or the ciphertext fails authentication, a typed `SecretUnavailableException` asks the user to re-import; only an explicit Remove Key deletes the alias. Writes go to a temp file, `fsync`, then atomic rename.
- Ciphertext: `files/nostr_secret.enc` = `iv(12) || ciphertext+tag`. Private file, `MODE_PRIVATE`.
- Decrypt only for signing, `fill(0)` after, not in ViewModel/Compose/savedState.
- Protection level exposed via `KeyInfo` (StrongBox / Hardware-backed / Software) in Settings.

## Backup

`android:allowBackup="false"`. Nothing (secret, draft, relays) leaves the device through Android backup or device transfer. Keystore wrapping keys do not migrate and the ciphertext would be unusable after restore; the user must keep their nsec independently.

## Screenshot / clipboard / logs

- FLAG_SECURE covers key import and identity creation. The composer can be captured in screenshots. Draft text is private to the app but stored without additional encryption. A pattern check blocks nsec-shaped strings from new draft writes and publishing. Raw hexadecimal secrets are indistinguishable from many public identifiers.
- A generated identity is retained in memory across rotation. The byte and character buffers are wiped on discard or completion. Android text and clipboard APIs can retain immutable strings.
- Public links omit custom relay endpoints. The composer does not log the draft, event identifier, public key or relay list.

## Permissions

- INTERNET for WebSockets and ACCESS_NETWORK_STATE for offline detection.
- `queries` for `nostrsigner` scheme (not runtime).

## Threat model

| Threat | Expected |
|---|---|
| Attacker reads app data dir | Cannot recover key without Keystore (hardware-bound). |
| Cloud backup / device transfer | Disabled entirely (`allowBackup=false`); restore requires re-import. |
| Malicious signer returns altered event | Event verification catches (id/sig/content mismatch). |
| Relay receives forged event | Already verified locally before send. |
| Logs collected | No private key. |
| Screenshot during import | Blocked by FLAG_SECURE. |
| Device stolen unlocked — external mode | Security depends on signer policy. |
| Device stolen unlocked — local mode | Keystore without user-auth allows signing while unlocked; future could add biometric per-sign (not in V1 fast mode). |
| Process compromised during local sign | Exposure window minimized (decrypt → sign → clear). |

Inherent limitation: locally signing app must expose plaintext secp256k1 secret to process briefly because Keystore cannot do Schnorr.

## Dependency review

- `androidx.*` (Compose, RemoteViews, DataStore, lifecycle) — UI persistence.
- Kotlin coroutines for asynchronous work and platform JSON APIs for signer messages.
- `okhttp:4.12.0` — WebSocket.
- `fr.acinq.secp256k1:secp256k1-kmp:0.24.0` (+ jni) — BIP340, 16 KB-aligned native library for Android 15+.
- Platform MessageDigest for SHA-256.

## Verification

Run the debug test suite for intent policy, key lifecycle, signing vectors, exact event verification, backup exclusions, relay cancellation, UI state and draft recovery. Hardware Keystore, real signer integration and USB handset behavior require separate device checks.

## Reporting

File issues at project repo; do not include private keys in reports. Use test keys (`nsec1a3ttk...` hex `ec56bb...` **TEST KEY — NO VALUE**).


## Media boundary

Camera apps receive a temporary grant to one output URI under the private captures cache. The picker supplies a single URI. No camera, microphone, location or broad storage permission is requested. The temporary camera grant is revoked on return. A private capture can remain in cache while attached so a quality change can start from the original. It is deleted on removal, capture cancellation, initial preparation failure, verified upload or ViewModel disposal. Stale cache files are pruned on launch after 24 hours.

Images are rebuilt from pixels. Every video, including any intermediate Media3 hardware export, is remuxed into fresh tracks, discarding source container tags, GPS tracks, cover art, subtitles and SEI messages. The MP4 writer’s timestamps and metadata boxes are scrubbed in place. Media3 platform diagnostics are disabled. The visible scene and audio can still identify people and places. No protection is claimed against steganography, fingerprints or identifiers encoded into the content itself.

The HTTPS PUT goes to the selected Blossom server with a short-lived authorization scoped to its hostname and the prepared file hash. A failed custom upload requires an explicit tap and a fresh authorization before the default server can receive the file. Both servers may retain copies. The host can see the author, IP address, upload time and media. The note includes the returned URL and file attributes. Redirects are disabled. The response must match the prepared size and SHA-256, with a matching hash in the HTTPS URL on the configured origin or an explicitly allowed CDN origin. The built-in service also permits nostr.build and its subdomains on HTTPS port 443. CDN links never receive the upload token from Shot. No upload authorization is broadcast to a relay.
