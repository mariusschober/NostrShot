# Nostr Shot for Mac

[**Install from source**](#install-from-source) · [First use](#first-use) · [Your key](#your-key) · [Updating](#updating) · [Project home](../README.md)

**Version 2** seals your private key to this Mac, can create a new identity for you, and shows every relay as a light. The composer, receipt and settings use Liquid Glass on macOS 26 and later.

Press **⌃⌥N**, type a note and press **⌘Return**. Your post leaves the composer as a bundle of lights, lands in the menu bar, and a small receipt shows which relays have it. The app you were working in stays active the whole time and gets the keyboard back. There’s no feed and no Dock icon.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../docs/mac/composer-dark.webp">
    <img src="../docs/mac/composer-light.webp" width="820" alt="The composer with a draft, buttons for images, dictation and settings, a light for each of four relays, and the Publish button.">
  </picture>
</p>

Click the menu bar icon to write. Right-click it for settings, delivery status and recovery.

| Default | Action |
|---|---|
| ⌃⌥N | Open the composer on the active screen |
| ⌃⌥⇧N | Insert the selected text from the app in front at the saved caret or selection |
| ⌃⌥D | Start or stop on-device dictation |
| ⌘O | Choose one or more images |
| ⌘V | Paste a screenshot, image, Finder selection or text |
| ⌘Return | Sign and publish to your relays |
| Esc or ⌘W | Close and keep the draft |
| ⌘, | Settings |

## Install from source

Nostr Shot runs on **macOS 14 or later**. The Mac app is currently available as source code. The APK on GitHub Releases is for Android.

Install [Xcode 26 or later](https://developer.apple.com/xcode/), open it once to finish setup, then run these commands in Terminal. If you already have the repository, start in its `mac` folder and run only the last two commands.

```sh
git clone https://github.com/mariusschober/NostrShot.git
cd NostrShot/mac
./scripts/build_app.sh
open build
```

Quit any running copy of NostrBar or Nostr Shot. In the Finder window that opens, drag **Nostr Shot.app** to **Applications** and open it there. Its icon in the menu bar is a small fan of lights.

The script builds for the architecture of your Mac and signs the app locally. You don’t need an Apple Developer Program membership. A local signature changes with every build, so macOS may ask after an update whether Nostr Shot may use its Keychain item. Choose **Always Allow**. To keep one signature across builds, set `NOSTRBAR_SIGN_IDENTITY` to a signing certificate you own.

## First use

The first start takes you through two or three steps.

<p align="center">
  <img src="../docs/mac/welcome.webp" width="820" alt="The first start: create a new identity or enter a key you have, then save the new key in your password manager.">
</p>

- **Create a New Identity** makes a key on this Mac. Save it in your password manager before you go on. There is no account behind it, and nobody can reset it.
- **I Already Have a Key** accepts an `nsec1…` or a 64-character hexadecimal key. You see the public name that belongs to it before anything is stored.

Then press **⌃⌥N** in any app.

## Your key

Whoever has your private key is you on Nostr. This is how Nostr Shot looks after it:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../docs/mac/key-dark.webp">
    <img src="../docs/mac/key-light.webp" width="560" alt="Settings, You: the public name, the private key sealed to this Mac, and the switch Ask before every post.">
  </picture>
</p>

- **Sealed to this Mac.** New keys are encrypted to a second key that can’t leave the Secure Enclave, and only then stored in your login Keychain. A copied disk, a Time Machine backup or another Mac can’t open it. Keep your own backup for the same reason.
- **Opened only to sign.** Nostr Shot remembers your public key. For each post it opens the private key, signs, checks the signature and overwrites the key in memory.
- **Never in a post.** The composer recognizes `nsec1…`, `ncryptsec1…` and your own key in hexadecimal. It refuses to publish, leaves the key out of the saved draft and offers to remove it. The signer checks again.
- **Closed to other programs.** The Hardened Runtime stops other programs from loading their code into Nostr Shot. `./scripts/check_injection.sh` proves it for your build.

**Settings → You** has the rest:

- **Ask before every post** adds Touch ID or your Mac password. It needs a sealed key and offers to seal yours if it isn’t. One confirmation covers a post and its images. Sealing protects a stolen disk or backup. This switch also protects you from other software on your Mac, because the key then can’t be used without you.
- **Back Up Key…** shows the key after you confirm that it’s you. A copied key stays off your other devices and leaves the clipboard after a minute.
- **Replace…** and **Remove…** change the author of future posts. Notes you already published stay on the relays.

Macs without a Secure Enclave keep the key in the login Keychain. Settings says so.

**Moving to a new Mac?** A sealed key doesn’t move with Migration Assistant or Time Machine, and that is the point of sealing it. Nostr Shot tells you so. Choose **Replace…** and paste the key from your backup.

If macOS denies access to the Keychain, your key stays where it is. Unlock the Keychain or allow access, then choose **Try Again** in Settings.

## Updating

Quit the running copy, build, and replace the app in **Applications**. Your key, drafts, relays and shortcuts stay.

**From 1.3.1 or earlier:** your key keeps working where it is, and Nostr Shot doesn’t move it without you. To seal it, make a backup, open **Settings → You** and choose **Seal…** or turn on **Ask before every post**. The old copy is deleted only after the sealed one has been opened and compared. Earlier versions can’t read a sealed key. If you go back to one and add a different key there, Nostr Shot 2 keeps both: it posts with the sealed key and never deletes the other as an “old copy”.

**From NostrBar:** quit NostrBar first. Both names use the same bundle identifier, Keychain service, preferences and draft directory. If you launch at login, check the selected app in Login Items afterwards.

## Editing a capture

Use **⌘A** to select all, then type to replace. **⌘X**, **⌘C** and **⌘V** use the Mac clipboard. **⌘Z** undoes an edit and **⇧⌘Z** redoes it. Each capture or dictation session is a single undo step. Return inserts a line break. The composer grows with the note and scrolls once it reaches its height limit.

Reopening the composer restores the selection during the same app session. A capture from another app inserts after a hidden selection so the previous text survives. Publishing clears the undo history for that draft.

Change the three global shortcuts in **Settings → General**. Selection capture uses Accessibility permission. Dictation requires microphone and speech permission and stops when the composer loses focus.

## Image posts

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../docs/mac/photos-dark.webp">
    <img src="../docs/mac/photos-light.webp" width="700" alt="The composer with a caption, two photos and the name of the server they go to.">
  </picture>
</p>

Paste, drop into the composer, click the picture button or press **⌘O**. Add up to eight distinct still images, optionally type a caption, and press **⌘Return**. Use the × on a thumbnail to remove it. Nostr Shot accepts PNG, JPEG, HEIC, HEIF and TIFF up to 50 MiB and 100 megapixels per input. It applies orientation, strips source metadata including GPS, and prepares PNG or JPEG files locally with a maximum long edge of 2560 pixels and maximum size of 20 MiB.

**Settings → Relays → Images are stored on** controls where the public files are uploaded. The default is [nostr.build](https://blossom.nostr.build/). To self-host, enter the HTTPS base URL of your Blossom server and click **Save**. Ports and path prefixes are supported, for example `https://media.example.com:8443/blossom`. The app appends `/upload`. Use a valid TLS certificate. **Reset** selects the public default. The separate WSS relay list controls delivery of the note. There is no automatic backup host.

The default server can optimize an image and serve it from a link containing your public key under `blossom.band`. Shot checks that the server’s response identifies your original upload and uses the public copy’s hash, size, format and available dimensions in the note. Custom servers must preserve the prepared file’s bytes.

Review the host shown in the composer before publishing. Until Publish, images stay local. Once an upload starts, files may become public even if delivery fails. Nostr Shot never requests removal of an uploaded file. If an upload is interrupted, right-click the menu-bar icon and choose **Unsent image post → Restore Draft** when your current draft is empty. Review your active account, host and relays before publishing again. Already uploaded images may be submitted again on this explicit retry.

## Delivery and recovery

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../docs/mac/relays-dark.webp">
    <img src="../docs/mac/relays-light.webp" width="560" alt="Settings, Relays: four connected relays, each with its own light, and the server for images.">
  </picture>
</p>

**Settings → Relays** lists where your posts go. Each relay is a light in the composer’s fan: faint until it is connected, bright once it is. Removing the last relay disables publishing until you add one or choose **Use the Standard Relays**. WSS paths are case sensitive. Addresses with credentials, query strings or fragments are rejected.

Nostr Shot connects while you write, while the relay settings are open and while a post is on its way. It disconnects 45 seconds after that and then does nothing until you need it again.

Text posts are signed before the editor clears. Image posts first save a local upload record with the caption, image references, author, server and destinations. When all uploads succeed, Nostr Shot signs a kind-1 note with the URLs and [NIP-92 metadata](https://github.com/nostr-protocol/nips/blob/master/92.md). It saves that event before releasing the local image copies. A relay retry reuses this signed note without uploading again.

The receipt below the menu bar counts the relays that confirmed your post. **Copy Link** gives you the address of the note. The receipt leaves by itself when all is well and stays when something needs you or while you point at it. One relay’s confirmation proves delivery to that relay. A timeout leaves delivery uncertain.

Select an unconfirmed note in the menu to inspect its contents, author and destinations. You can copy its text, discard its local copy or resend the same event. Resending requires its original account and all original destinations. Added destinations never receive that retry. Restarting never sends a recovered note by itself.

The current draft, caret and pending signed events are stored in `~/Library/Application Support/com.nostrbar.app/notes-v1.json`, prepared images in the `Images` folder next to it. Both are unencrypted and readable only by your Mac account. Editing is saved after 200 ms of inactivity and flushed on dismissal, quit and publish. A sudden process loss while typing can lose the last unsaved edits.

## Build and verification

Build with Xcode 26 or later. Run these commands from `mac/`.

```sh
swift test -c release --disable-automatic-resolution --skip LiveRelayIntegrationTests
./scripts/build_app.sh
./scripts/check_injection.sh
./scripts/check_app.sh
```

Unit tests use simulated relays, speech fixtures, a simulated Secure Enclave and disposable Keychain entries. On a Mac that has one, two tests also use the real Secure Enclave. A separate opt-in live test publishes a real public event and is excluded above.

`check_injection.sh` offers a harmless library to the finished app and to an unprotected copy. Only the copy may load it.

`check_app.sh` uses the finished app like a person: menu, composer, editing, image picker, pasted image and Settings. It also proves that the app in front stays active, and times opening and typing. It takes the keyboard for about ten seconds. The copy it checks has its own bundle identifier, so a running Nostr Shot, your key and your notes stay out of it. The timings exclude display refresh and relay delivery.

`gallery.sh <folder>` photographs every page with sample content, light and dark, while you keep working.

For a metadata-only [BUD-06](https://github.com/hzrd149/blossom/blob/master/buds/06.md) probe against the public default, run `NOSTRBAR_PREFLIGHT=1 swift test -c release --filter BlossomPreflightTests`. This sends a signed HEAD request with a disposable identity and a random digest. A successful preflight cannot establish that a real upload will succeed.

The build embeds pinned shortcut resources, the Git revision, source digest and toolchain. Keep the matching dSYM from `build/symbols/<UUID>/`.

See the [security review](RED_TEAM.md) for what was attacked and fixed, and the [architecture](ARCHITECTURE.md) for the current design.

## Distributing a Mac download

For maintainers, `./scripts/make_dmg.sh` builds a local disk image. It rebuilds the app, so any manual signature on a previous build is replaced. Setting `NOSTRBAR_SIGN_IDENTITY` alone does not prepare a public release.

1. Use a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) with its private key in Keychain. Verify the identity with `security find-identity -v -p codesigning`. This certificate is separate from the key used to sign Nostr notes.
2. Build and test the release on each advertised architecture. `build_app.sh` always enables the Hardened Runtime and the [Audio Input entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input) for dictation. A public release also needs a secure timestamp. Verify the app with `codesign --verify --deep --strict` before packaging it.
3. Package that exact signed app with an Applications shortcut in a read-only DMG. Sign the DMG with Developer ID Application and a secure timestamp. Submit it to [Apple for notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) using `xcrun notarytool` and a local Keychain profile. Keep credentials out of the repository.
4. After Apple accepts it, staple and validate the ticket with `xcrun stapler`. Test a downloaded copy on a clean Mac with Gatekeeper enabled, including first launch, dictation and Keychain access. Publish the verified DMG and its SHA-256 checksum on GitHub Releases and update the project’s download link.
