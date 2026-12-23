# Nostr Shot for Android

[**Install from Zapstore**](https://zapstore.dev/apps/com.nostrpost.app) · [Project home](../README.md) · [Release notes](CHANGELOG.md) · [Privacy and security](SECURITY.md) · [Build and test](#build-and-test)

Nostr Shot opens into a public note. Write a few words, add one photo or video if you like, and tap **Publish**. The night opens out of the button and a light shines for each relay that has your note. There’s no feed, profile setup or background posting queue.

<p align="center">
  <img src="../docs/android/cover.png" alt="Nostr Shot for Android. Think it. Shoot it. It lands on every relay you choose." width="100%">
</p>

<p align="center">
  <img src="../docs/android/photo.jpg" alt="Review the prepared attachment, file size and destination" width="30%">&nbsp;
  <img src="../docs/android/shot.jpg" alt="Published: one light for each of the four relays that have the note" width="30%">&nbsp;
  <img src="../docs/android/settings.jpg" alt="Settings: ask before each post, back up your key and choose your relays" width="30%">
</p>

> [!NOTE]
> This guide describes **version 2.0**. Zapstore and GitHub Releases still offer **version 1.4** until 2.0 is published there. Updating keeps your key, drafts and settings.

## First post

1. On Android 9 or later, open Nostr Shot and choose a signing method below.
2. Check the abbreviated public key in the editor. Tap the gear to review the full identity and relay list.
3. Write a note or attach a file. Check the upload host beside the attachment, then tap **Publish**. Approve any prompts in your signer.
4. Each light is one of your relays. Tap **Copy link** to share the public note, or just wait and you’re back where you came from. If delivery fails, the draft stays available.

## Choose a signing method

- **Create a new identity** generates a key on your phone. Save it in your password manager before you go on. Removing the key or uninstalling the app can permanently remove access to that identity.
- **Import a private key** accepts an nsec or 64 hexadecimal characters. Check the public name before you confirm.
- **External signer** keeps your private key in a separate NIP-55 app such as [Amber](https://github.com/greenart7c3/Amber). Grant permission for text notes or review individual signing requests. Settings can request a test signature without publishing it.

A key on your phone is encrypted with a second key inside Android Keystore. **Settings → Ask before each post** asks for your fingerprint, face or PIN every time. **Back up your key** shows it again after the same question. Read [SECURITY.md](SECURITY.md) for the trust model.

## Quick entry

**Settings → Even faster** puts the widget on your home screen and the tile into Quick Settings, if your launcher and Android version offer that. You can also add both the usual way.

The widget starts as a bar that asks “What’s on your mind?”. Resize it from a single icon up to a card. The launcher sees whether a draft exists, never the text or the account. Tap anywhere on the widget to write over the current screen.

The shortcut and the Quick Settings tile open the same editor. The diagonal arrows expand to the full app. Close keeps the draft on this device. Publish requires a tap in the editor and a relay acknowledgement before showing success. The full editor offers link copying after posting.

## Photos and video

Tap the gallery, camera or video icon in either editor. You can also add the one-cell **Take photo** and **Record video** widgets. They open the system camera. Accept the capture, review the attachment and tap **Publish**. The caption is optional. Any text already in the draft becomes the caption. Tap the thumbnail for a larger preview or playback. The × removes the file from the draft.

One file per post. Preparation runs locally while you type. Tap the quality and size pill to change just this post. **Settings → Photos and videos → Quality** controls future attachments. Every change starts from the source. The Publish button waits for the selected export.

| Mode | Photos | Video |
| --- | --- | --- |
| Original | Full resolution, JPEG 95 | Retains encoded picture and audio |
| Adaptive (default) | 1600 px, 1920 px for tall portraits, JPEG 82 | Targets 1080p at 6 Mbps |
| Efficient | 1280 px, 1440 px for portraits, JPEG 76 | Targets 720p at 2 Mbps |

Photo sizes refer to the longest side. Small images are never enlarged. PNGs and very tall screenshots get extra resolution. Sharp text on light or dark backgrounds gets higher JPEG quality. All photos are oriented, flattened onto white and rebuilt from pixels. Original refers to resolution, not a byte-for-byte copy. Very large photos may require a smaller mode on memory-constrained phones.

Video uses MP4 with H.264 or HEVC and optional mono or stereo AAC-LC. When the source bitrate is within 20% of target or lower, Shot skips transcoding to avoid quality loss. Higher bitrates use the hardware H.264 encoder when available. The final file can exceed the target dimensions if transcoding is skipped. A failed encoder falls back to a sanitized source-quality export with a notice. All modes apply metadata removal. Prepared files are limited to 150 MiB. Shot never uploads a raw input when cleaning fails.

### Choose a Blossom server

Open **Settings → Photos and videos → Media server → Change**. Enter your HTTPS server address and tap **Save**. You can include a port and base path, such as `https://media.example.com:8443/blossom`. Shot adds `/upload` if needed. If your server returns links on a different domain, choose **Use a separate CDN** and enter its HTTPS origin. Your note relays stay the same.

The default is [blossom.nostr.build](https://blossom.nostr.build). It may optimize your file again, even if you chose **Original**, and serve it from a public link that includes your Nostr public key under `blossom.band`. Shot uses the size and hash of the public copy in the note.

If a custom upload fails, **Retry** tries your server again. **Use blossom.nostr.build for this post** authorizes a second upload and continues publishing once, leaving your saved server unchanged. The first server may already have the file. To switch back permanently, tap **Use default server** in the server editor and save.

**Publish makes the file public** on the server shown next to the attachment. With an external signer, expect separate requests to authorize the upload and sign the note. The file may remain public even if you cancel signing the note, the network fails or no relay accepts it. Removing the attachment cannot retract an upload. Retrying in the same editor after upload reuses its URL.

The draft text survives a restart. Attachments are temporary and can be lost when Android clears the cache or stops the app. Keep your own copy of anything important. The camera app may keep a separate original. Removing metadata does not obscure faces, signs, location clues, screen contents or voices.

## Writing and delivery

The editor opens focused, with the current public identity, public visibility and relay count visible. It saves one draft locally after 300 ms of inactivity, on pause and before signing. A private key in the text blocks publishing and never reaches the saved draft. Shot recognizes `nsec1…`, `ncryptsec1…` and your own key in hexadecimal, and **Take the key out** removes it. It can’t recognize every kind of secret. Drafts are stored in app-private preferences without additional encryption.

Your note goes to all your relays at once. The first matching acknowledgement, or the answer that a relay already has the note, confirms delivery to at least one of them. The others still get it, and their lights come on as they answer. **Copy link** copies an HTTPS link to the public note. Opening the link contacts njump.me. Only a default relay that acknowledged the note can be included as a hint. Custom endpoints are omitted. The confirmation closes automatically after a short delay, extended by Android accessibility settings.

On failure, the draft stays available. Retrying an unchanged note with the same identity reuses the signed event in memory, including its original timestamp. After process death the draft survives but that retry cache is gone. Check for an existing note before resending after an uncertain delivery. Text shared during successful delivery becomes the next draft. After failure it is appended for review.

## Relays

Relays receive the signed note, including links to any uploaded media. To add one, open **Settings → Relays** and enter its secure WebSocket address. The default list is below.

- `wss://relay.damus.io`
- `wss://nos.lol`
- `wss://relay.nostr.band`
- `wss://relay.primal.net`

**Settings → Relays** shows the latest result for each relay. A debug build also accepts cleartext WebSockets for local tests. Resetting the list requires confirmation. Changing identity preserves relays and the draft.

## Troubleshooting

| What happened | What to do |
| --- | --- |
| The camera opened but nothing was posted | Accept the capture, review it in Shot and tap **Publish**. The widgets only open the camera. |
| A custom upload could not be verified | Check the HTTPS base address and any separate CDN domain. The first server may already have the file. Choose the backup only if a second public copy is acceptable. |
| The upload succeeded but delivery timed out | Check your public profile. If necessary, retry the unchanged draft in the same editor to reuse the uploaded URL and signed event. |
| The signer asks twice | The first approval authorizes a file upload. The second signs the public note. Text-only notes need only the note signature. |
| Android reports a conflicting package | Check the signing certificate. A debug installation and a public release can use different keys. Back up your identity before considering removal. Uninstalling erases app data. |

## Verify an Android release

The Android package is `com.nostrpost.app`. The production signing certificate has this SHA-256 fingerprint.

```text
9430783871c244240bcbac3232a3385c381203a8a6a007ec61bcb4843b7c5f2a
```

With Android SDK Build Tools on your path, run `apksigner verify --print-certs Nostr-Shot-2.0.0.apk` and compare the **certificate SHA-256 digest** above. The file hash changes with each release. Earlier development builds used a different certificate.

## Build and test

Use the included Gradle wrapper, JDK 17 or 21 and Android SDK 36. Run from the repository root.

```sh
cd android
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug :app:assembleRelease
```

The debug APK is written to `app/build/outputs/apk/debug/app-debug.apk`. Use a separate test device or emulator with a disposable identity. The release task produces an unsigned, R8-optimized APK. Tests use synthetic keys and simulated relays. To inspect Compose renders, set `NOSTR_SCREENSHOTS` to an existing writable directory before running the debug unit tests.

On a handset, check sharing, rotation, large type, offline retry, keyboard visibility, Back, the widgets and Quick Settings. Video conversion needs a real phone, because emulators have no hardware encoder. Use a test relay for delivery tests. Verify the destination before sending any media.

[Architecture](ARCHITECTURE.md) · [Release signing and Zapstore](PUBLISHING.md) · [Mac guide](../mac/README.md)
