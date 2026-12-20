# Nostr Shot for Mac

[**Install from source**](#install-from-source) · [First use](#first-use) · [Upgrading](#upgrading-from-nostrbar) · [Project home](../README.md)

**Version 1.3.1** fixes photo uploads when the default Blossom server optimizes the image. It includes the redesigned menu bar icon and composer from 1.3.0. Liquid Glass controls are available on macOS 26 and later.

Press **⌃⌥N**, type a note and press **⌘Return** to publish. Click the menu-bar plane for the composer or right-click it for settings, delivery status and recovery. No feed or Dock window.

| Default | Action |
|---|---|
| ⌃⌥N | Open the composer on the active screen |
| ⌃⌥⇧N | Insert the selected text from the frontmost app at the saved caret or selection |
| ⌃⌥D | Start or stop on-device dictation |
| ⌘O | Choose one or more images |
| ⌘V | Paste a screenshot, image, Finder selection or text |
| ⌘Return | Sign and publish to the configured relays |
| Esc | Stop dictation and keep the draft |

## Install from source

Nostr Shot runs on **macOS 14 or later**. The Mac app is currently available as source code. The APK on GitHub Releases is for Android.

Install [Xcode 26 or later](https://developer.apple.com/xcode/), open it once to finish setup, then run these commands in Terminal. If you already have the repository, start in its `mac` folder and run only the last two commands.

```sh
git clone https://github.com/mariusschober/NostrShot.git
cd NostrShot/mac
./scripts/build_app.sh
open build
```

Quit any running copy of NostrBar or Nostr Shot. In the Finder window that opens, drag **Nostr Shot.app** to **Applications** and open it there. Look for the paper plane in the menu bar. Right-click it to open **Settings**, [set up your Nostr identity](#first-use), then press **Control–Option–N** to write.

The script builds for the architecture of your Mac and signs the app locally. You can build and run it without an Apple Developer Program membership.

## Editing a capture

Use **⌘A** to select all, then type to replace. **⌘X**, **⌘C** and **⌘V** use the Mac clipboard. **⌘Z** undoes an edit and **⇧⌘Z** redoes it. Each capture or dictation session is a single undo step. Return inserts a line break. The panel grows with the note and scrolls once it reaches its height limit.

Reopening the composer restores the selection during the same app session. A capture from another app inserts after a hidden selection so the previous text survives. Publishing clears the undo history for that draft.

Change the three global shortcuts in Settings. Selection capture uses Accessibility permission. Dictation requires microphone and speech permission and stops when the composer loses focus.

## Upgrading from NostrBar

Quit NostrBar before opening Nostr Shot. Both versions use the same bundle identifier, Keychain service, preferences and draft directory. macOS may ask you to approve Keychain access for a locally signed build. If you launch at login, check the selected app in Login Items after moving the new app into Applications.

## First use

Enter an nsec or 64-character hexadecimal private key and review the public identity before saving. Nostr Shot signs locally with the key held in macOS Keychain. Keep your own secure backup. A replacement changes the author for future posts, including the open draft. If Keychain access is denied, unlock it or approve access and choose **Retry Access** in Settings.

Settings lists the actual relay destinations. Removing the last disables publishing until you add a relay or explicitly restore defaults. WSS paths are case sensitive. Addresses with credentials, query strings or fragments are rejected.

## Image posts

Paste, drop into the composer, click the photo button or press **⌘O**. Add up to eight distinct still images, optionally type a caption, and press **⌘Return**. Use the × on a thumbnail to remove it. Nostr Shot accepts PNG, JPEG, HEIC, HEIF and TIFF up to 50 MiB and 100 megapixels per input. It applies orientation, strips source metadata including GPS, and prepares PNG or JPEG files locally with a maximum long edge of 2560 pixels and maximum size of 20 MiB.

**Settings → Image hosting · Blossom** controls where the public files are uploaded. The default is [nostr.build](https://blossom.nostr.build/). To self-host, enter the HTTPS base URL of your Blossom server and click **Save**. Ports and path prefixes are supported, for example `https://media.example.com:8443/blossom`. The app appends `/upload`. Use a valid TLS certificate. **Reset** selects the public default. The separate WSS relay list controls delivery of the note. There is no automatic backup host.

The default server can optimize an image and serve it from a link containing your public key under `blossom.band`. Shot checks that the server’s response identifies your original upload and uses the public copy’s hash, size, format and available dimensions in the note. Custom servers must preserve the prepared file’s bytes.

Review the host shown in the composer before publishing. Until Publish, images stay local. Once an upload starts, files may become public even if delivery fails. Nostr Shot never requests removal of an uploaded file. If an upload is interrupted, right-click the menu-bar icon and choose **Unsent image post → Restore Draft** when your current draft is empty. Review your active account, host and relays before publishing again. Already uploaded images may be submitted again on this explicit retry.

## Delivery and recovery

Text posts are signed before the editor clears. Image posts first save a local upload record with the caption, image references, author, server and destinations. Prepared files and thumbnails live under `~/Library/Application Support/com.nostrbar.app/Images/`. When all uploads succeed, Nostr Shot signs a kind-1 note with the URLs and [NIP-92 metadata](https://github.com/nostr-protocol/nips/blob/master/92.md). It saves that event before releasing the local image copies. A relay retry reuses this signed note without uploading again. The first affirmative relay response confirms acceptance by that relay. Open the menu to see the author, acceptance count and last accepted note link. A timeout leaves delivery uncertain.

Select an unconfirmed note in the menu to inspect its contents, author and destinations. You can copy its text, discard its local copy or explicitly resend the same event. Resending requires its original account and all original destinations. Added destinations never receive that retry. Restarting never automatically sends a recovered note.

The current draft, caret and pending signed events are stored as plaintext in a user-private directory at `~/Library/Application Support/com.nostrbar.app/notes-v1.json`. Treat this file as sensitive. The first successful state change migrates the old UserDefaults draft. Editing is saved after 200 ms of inactivity and flushed on dismissal, quit and publish. A sudden process loss while typing can lose the last unsaved edits. Relay preferences remain in UserDefaults.

## Build and verification

Nostr Shot runs on macOS 14 and later. Build with Xcode 26 or later for the macOS 26 SDK. Run these commands from `mac/` with other Nostr Shot instances closed for the packaged UI check.

```sh
swift test -c release --disable-automatic-resolution --skip LiveRelayIntegrationTests
./scripts/build_app.sh
./scripts/check_app.sh
open "build/Nostr Shot.app"
```

Unit tests use simulated relay transports, speech fixtures and disposable Keychain entries. The packaged check opens Settings twice via its menu action and checks that all three shortcut controls load. It then times the first open and five reopens through keyboard focus. A 64-edit sample measures insertion and synchronous layout in a preloaded editor. These local timings exclude app launch, display refresh and relay delivery. A separate opt-in live test publishes a real public event and is excluded above.

The image smoke check uses an isolated clipboard and generated pixels. For a metadata-only [BUD-06](https://github.com/hzrd149/blossom/blob/master/buds/06.md) probe against the public default, run `NOSTRBAR_PREFLIGHT=1 swift test -c release --filter BlossomPreflightTests`. This sends a signed HEAD request with a disposable identity and a random digest. A successful preflight cannot establish that a real upload will succeed.

The build embeds pinned shortcut resources, the Git revision, source digest and toolchain. Keep the matching dSYM from `build/symbols/<UUID>/`. Local signing defaults to ad hoc. Set `NOSTRBAR_SIGN_IDENTITY` to an authorized signing certificate for consistent identity across builds.

See [the review](RED_TEAM.md) for the original failure analysis and [architecture](ARCHITECTURE.md) for the current design.

## Distributing a Mac download

For maintainers, `./scripts/make_dmg.sh` builds a local disk image. It rebuilds the app, so any manual signature on a previous build is replaced. Setting `NOSTRBAR_SIGN_IDENTITY` alone does not prepare a public release.

1. Use a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) with its private key in Keychain. Verify the identity with `security find-identity -v -p codesigning`. This certificate is separate from the key used to sign Nostr notes.
2. Build and test the release on each advertised architecture. Sign the app with Hardened Runtime, a secure timestamp and the [Audio Input entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input) for dictation. Verify the app with `codesign --verify --deep --strict` before packaging it.
3. Package that exact signed app with an Applications shortcut in a read-only DMG. Sign the DMG with Developer ID Application and a secure timestamp. Submit it to [Apple for notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) using `xcrun notarytool` and a local Keychain profile. Keep credentials out of the repository.
4. After Apple accepts it, staple and validate the ticket with `xcrun stapler`. Test a downloaded copy on a clean Mac with Gatekeeper enabled, including first launch, dictation and Keychain access. Publish the verified DMG and its SHA-256 checksum on GitHub Releases and update the project’s download link.
