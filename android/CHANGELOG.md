# Nostr Shot for Android

## [2.0.0] - 2026-12-23

### Added

- One shot, many lights. When you publish, the night opens out of the button and one light flies out for each of your relays. It shines as soon as that relay has your note.
- **Ask before each post** with your fingerprint, face or PIN.
- **Back up your key** at any time, after you confirm that it’s you.
- Add the widget and the Quick Settings tile from Settings.
- Landscape, and a layout for small phones and large type.

### Changed

- A new icon and a new look for every page.
- All your relays get the note. Before, Shot stopped sending once the first relay had accepted it.
- The widget starts as a bar that asks “What’s on your mind?”. It still resizes from a single icon to a card.
- Messages say what happened and what you can do.

### Fixed

- Photos that blossom.nostr.build optimizes can be posted. This fix came with 1.4.2, which was only on GitHub.

### Security

- Shot keeps private keys out of posts and drafts. It now also recognizes `ncryptsec1…` and your own key in hexadecimal, and takes the key out with one tap.
- A passing Android Keystore problem can no longer be mistaken for a lost key. A new key is read back and checked before it replaces an old one.
- Shot asks only the signer you chose who you are. No other app can answer in its place.
- A copied key is hidden in the clipboard preview and removed after a minute, or when you return.
- Publish and the pages that show a key ignore taps that come through another app’s window.

Your key, draft, relays and settings stay when you update from 1.4.1 or 1.4.2.

## [1.4.2] - 2026-12-20

### Fixed

- Photos optimized by blossom.nostr.build can now be posted using your account’s blossom.band link. Shot checks that the server links the optimized copy to the file you uploaded.
- Notes use the public file’s hash, size and dimensions. Retrying after a relay failure reuses the upload.
- Upload errors now distinguish a refused upload, a connection problem and a response that Shot could not verify.

## [1.4.1] - 2026-12-20

### Added

- Choose an HTTPS Blossom server in Settings. A custom port, base path and separate public media domain are supported.
- See the upload destination beside your attachment before publishing.
- If the custom upload fails, retry it or choose blossom.nostr.build for this post only. Switching requires a fresh upload authorization and leaves your saved server unchanged.

### Changed

- After a verified upload, a note retry in the same editor keeps the original media URL even if you change servers.
- Shot verifies the returned file hash, size and public URL against the configured server and optional CDN.

## [1.4.0]

### Added

- Take a photo, record a video or pick one file from your gallery. Launch the camera directly from home screen widgets.
- Choose Original, Adaptive or Efficient quality for photos and videos. Set a default or change one attachment.
- Review prepared media before publishing. Shot removes source location and camera tags in every quality mode.
