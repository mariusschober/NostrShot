# Android security and privacy

[User guide](README.md) · [Architecture](ARCHITECTURE.md) · [Release signing](PUBLISHING.md)

## Choose where your key lives

**External signer.** With a NIP-55 app such as Amber, the signer keeps the private key and controls approval. Review the identity and requested permissions. An unavailable signer or rejected request cannot silently switch the account to local signing.

**Local signer.** The app stores the private key encrypted in `files/nostr_secret.enc`. Android Keystore holds the 256-bit AES wrapping key. The app requests StrongBox when available and reports the protection level in Settings. AES-GCM uses a fresh 12-byte IV and a 128-bit tag. Loading the stored secret **never** creates or deletes the wrapping key. Recovery requires your independent backup.

Local signing does not require an additional authentication prompt. Someone with access to the unlocked app can publish. Signing briefly exposes the decrypted private key in app memory. Mutable buffers are cleared after use, but immutable strings and clipboard history can persist.

The app disables Android backup (`android:allowBackup="false"`) and excludes its data from cloud backup and device transfer. **Back up your key independently before removing a local identity or uninstalling the app.** Changing accounts retains the draft and server preferences. Review the author and destinations before sending.

## What leaves the device

| Action | Data and destination |
| --- | --- |
| Write or close a draft | Text stays in app-private DataStore without separate encryption. The widget can expose whether a draft exists. |
| Ask an external signer | The signer receives the event to approve. A media upload and the note use separate events. |
| Upload media | The chosen Blossom server receives the prepared bytes, signed upload authorization and network connection details. It can associate your public key, IP address and upload time. |
| Publish a note | Configured relays receive the signed public note, including any public file URL and media attributes. Others can copy or redistribute it. |
| Open a copied note link | The browser contacts njump.me. The link omits custom relay hints. |

Import and identity creation use Android’s secure-window flag. Screenshots of the normal composer are possible. The editor blocks nsec-shaped strings from new draft writes and publication. A raw hexadecimal key can resemble a public identifier. Never paste secrets into a draft.

## Photos and video

Shot asks for network access and network state. The system handles camera capture and picking a single file. Shot requests no broad storage, camera, microphone or location permissions. A temporary grant lets the camera write one output URI. The camera app may keep an original.

Photos are rebuilt from pixels. Video is remuxed into fresh tracks, dropping source container tags, GPS tracks, cover art, subtitles and SEI messages. The MP4 writer’s timestamps and metadata boxes are scrubbed. These steps apply to every quality mode. Faces, landmarks, screen contents, voices and information embedded in the signal can still identify people.

The original capture can remain in private cache while quality changes are possible. Removal, cancellation, initial preparation failure, verified upload or ViewModel disposal releases it. Launch cleanup prunes stale cache files after 24 hours.

## What the app verifies

- Signatures must match the requested public key, exact `created_at` timestamp, kind, ordered tags and content. Shot recomputes the event ID and verifies the signature. A text note, a media note and an upload authorization have different tag requirements.
- A kind 24242 authorization covers the file hash, hostname and expiration. It goes to the upload server only. HTTPS redirects are disabled. The public URL must contain the returned SHA-256. Custom servers must report the size and SHA-256 of the prepared bytes.
- The built-in service can optimize media. If the hash changes, Shot requires a NIP-94 original hash (`ox`) matching the upload and checks the public hash (`x`), byte count, media type and URL against the rest of the response. This relies on the service’s report. Shot does not download the file again to compare bytes.
- The public URL must use the configured HTTPS origin or an explicitly allowed CDN origin. The built-in service also permits nostr.build, its subdomains and the exact `<uploader-npub>.blossom.band` host on HTTPS port 443. A separate CDN receives no upload token from Shot.
- The backup host requires an explicit tap and a fresh authorization. Both servers may retain copies if the first response was lost. Cancelling a note or removing the attachment cannot retract an upload.
- Release builds require secure WebSocket relays. An acknowledgement attests only to the responding relay’s acceptance. Long-term storage and distribution are outside the app’s control.

## Verification and reports

The [test suite](README.md#build-and-test) covers signing, backup exclusions, synthetic media, destination checks, relay responses and draft recovery. Hardware-backed key storage and third-party signer behavior need real-device checks. Use disposable identities for reproduction. Never include a private key, keystore, unpublished draft or private relay credentials in a report.
