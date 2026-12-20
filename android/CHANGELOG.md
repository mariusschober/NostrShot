# Nostr Shot for Android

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
