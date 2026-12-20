# Nostr Shot for Android

Nostr Shot publishes kind 1 notes with optional photos or videos. Open the app, type and tap **Publish**. Use the launcher shortcut, Quick Settings tile or home screen widget to return to the same draft. Sharing text from another app adds it to the draft for review. Signing a post starts when you tap Publish, Retry or the one-post backup action.

## Quick entry

Add Nostr Shot to the home screen and resize it. The launcher chooses the layout from the space it offers. The smallest size is a single Shot icon. Wider sizes show a Write pill, a writing prompt or a card with draft status. The launcher sees whether a draft exists, never the text or the account. Tap anywhere on the widget to open the focused editor over the current screen.

The shortcut and Quick Settings tile open the same editor. The diagonal arrows expand to the full app. Close keeps the draft on this device. Publish requires a tap in the editor and a relay acknowledgement before showing success. The full editor offers link copying after posting.

## Photos and video

Tap the gallery, camera or video icon in either editor. You can also add the one-cell **Take photo** and **Record video** widgets. They open the system camera. Accept the capture, review the attachment and tap **Publish**. The caption is optional. Any text already in the draft becomes the caption. Tap the thumbnail for a larger preview or playback. The × removes the file from the draft.

One file per post. Preparation runs locally while you type. Tap the quality and size pill to change just this post. Settings → Default media quality controls future attachments. Every change starts from the source. The Publish button waits for the selected export.

| Mode | Photos | Video |
| --- | --- | --- |
| Original | Full resolution, JPEG 95 | Retains encoded picture and audio |
| Adaptive (default) | 1600 px, 1920 px for tall portraits, JPEG 82 | Targets 1080p at 6 Mbps |
| Efficient | 1280 px, 1440 px for portraits, JPEG 76 | Targets 720p at 2 Mbps |

Photo sizes refer to the longest side. Small images are never enlarged. PNGs and very tall screenshots get extra resolution. Sharp text on light or dark backgrounds gets higher JPEG quality. All photos are oriented, flattened onto white and rebuilt from pixels. Original refers to resolution, not a byte-for-byte copy. Very large photos may require a smaller mode on memory-constrained phones.

Video uses MP4 with H.264 or HEVC and optional mono or stereo AAC-LC. When the source bitrate is within 20% of target or lower, Shot skips transcoding to avoid quality loss. Higher bitrates use the hardware H.264 encoder when available. The final file can exceed the target dimensions if transcoding is skipped. A failed encoder falls back to a sanitized source-quality export with a notice. All modes apply metadata removal. Prepared files are limited to 150 MiB. Shot never uploads a raw input when cleaning fails.

### Choose a Blossom server

Open **Settings → Blossom server → Change**. Enter your HTTPS server address and tap **Save**. You can include a port and base path, such as `https://media.example.com:8443/blossom`. Shot adds `/upload` if needed. If your server returns links on a different domain, choose **Use a separate CDN** and enter its HTTPS origin. Your note relays stay the same.

The default is [blossom.nostr.build](https://blossom.nostr.build). If a custom upload fails, **Retry** tries your server again. **Use blossom.nostr.build for this post** authorizes a second upload and continues publishing once, leaving your saved server unchanged. The first server may already have the file. To switch back permanently, tap **Use default server** in the server editor and save.

**Publish makes the file public** on the server shown next to the attachment. With an external signer, expect separate requests to authorize the upload and sign the note. The file may remain public even if you cancel signing the note, the network fails or no relay accepts it. Removing the attachment cannot retract an upload. Retrying in the same editor after upload reuses its URL.

The draft text survives a restart. Attachments are temporary and can be lost when Android clears the cache or stops the app. Keep your own copy of anything important. The camera app may keep a separate original. Removing metadata does not obscure faces, signs, location clues, screen contents or voices.

## Choose a signing method

- **External signer** keeps your private key in a separate NIP-55 app such as [Amber](https://github.com/greenart7c3/Amber). Grant permission for text notes or review individual signing requests. Settings can request a test signature without publishing it.
- **Import a private key** accepts an nsec or 64 hexadecimal characters. Verify the full public identifier before confirming.
- **Create a new identity** generates a local key. Reveal it and keep an independent backup before continuing. Removing a local key or uninstalling the app can permanently remove access to that identity.

Local keys are encrypted with an Android Keystore wrapping key. Local signing does not prompt for authentication on each post. Read [SECURITY.md](SECURITY.md) for the trust model.

## Writing and delivery

The editor opens focused, with the current public identity, public visibility and relay count visible. It saves one draft locally after 300 ms of inactivity, on pause and before signing. An nsec-shaped string blocks saving and publishing. This check cannot identify every kind of secret. Drafts are stored in app-private preferences without additional encryption.

A matching relay acknowledgement or explicit duplicate response confirms delivery to at least one relay. Other attempts are cancelled. **Copy link** copies an HTTPS link to the public note. Opening the link contacts njump.me. Only a default relay that acknowledged the note can be included as a hint. Custom endpoints are omitted. The confirmation closes automatically after a short delay, extended by Android accessibility settings.

On failure, the draft stays available. Retrying an unchanged note with the same identity reuses the signed event in memory, including its original timestamp. After process death the draft survives but that retry cache is gone. Check for an existing note before resending after an uncertain delivery. Text shared during successful delivery becomes the next draft. After failure it is appended for review.

## Relays

- `wss://relay.damus.io`
- `wss://nos.lol`
- `wss://relay.nostr.band`
- `wss://relay.primal.net`


Settings accepts secure WebSocket URLs and shows recent per-relay outcomes. A debug build also accepts cleartext WebSockets for local tests. Resetting the list requires confirmation. Changing identity preserves relays and the draft.

## Build and test

Use JDK 17, Android SDK 36 and the included Gradle wrapper. Run from the Android directory.

    ./gradlew testDebugUnitTest lintDebug assembleDebug assembleRelease

The debug APK is written to app/build/outputs/apk/debug/app-debug.apk. The release build uses R8 and produces an unsigned APK. Tests use synthetic keys and simulated relays. To inspect Compose renders, set NOSTR_SCREENSHOTS to an existing writable directory before running the debug unit tests.

On a test handset, verify the signing certificate before replacing any installed build. Never uninstall an existing local identity to resolve a certificate mismatch. Check key backup first. Exercise share, rotation, offline retry, keyboard visibility, Back, widget and tile. Use an isolated test identity and a local test relay for delivery tests.

See [ARCHITECTURE.md](ARCHITECTURE.md) for implementation details. CONTEXT.md and PLAN.md are historical development notes.
