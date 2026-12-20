<p align="center">
  <img src="docs/android/cover.png" width="100%" alt="Nostr Shot — Catch a thought. Post it. The Android composer in dark and light mode.">
</p>

<p align="center">
  <strong>Write a public Nostr note without opening a feed.</strong><br>
  Start on your Android home screen or from your Mac’s menu bar.
</p>

<p align="center">
  <a href="https://zapstore.dev/apps/com.nostrpost.app"><strong>Get it on Zapstore</strong></a> &nbsp; · &nbsp;
  <a href="android/README.md"><strong>Android guide</strong></a> &nbsp; · &nbsp;
  <a href="mac/README.md"><strong>Mac guide</strong></a> &nbsp; · &nbsp;
  <a href="android/CHANGELOG.md">What’s new</a> &nbsp; · &nbsp;
  <a href="android/SECURITY.md">Android privacy</a>
</p>

## Get started

| | Android 9+ | macOS 14+ |
| --- | --- | --- |
| **Open** | Tap the widget or Quick Settings tile | Press **⌃⌥N** from any app |
| **Capture** | Type, share text, take a photo or record a video | Type, dictate, capture a selection or paste up to eight images |
| **Sign** | Use an external signer such as Amber or a local key | Use a local key stored in Keychain |
| **Publish** | Tap **Publish** | Press **⌘Return** |
| **Build** | [Android build instructions](android/README.md#build-and-test) | [Mac build instructions](mac/README.md#build-and-verification) |

**New to Nostr?** Your keys identify you. A signer approves posts for that identity. Relays distribute your notes, and a Blossom server hosts the files you attach. You can choose your own relays and media server. Keep an independent backup of your private key.

## From camera to note

Add **Take photo** or **Record video** to your Android home screen. Tap the widget, capture the moment, then review the file and its destination. Write a caption if you want one. Only you start publication.

<p align="center">
  <img src="docs/android/setup.jpg" alt="Choose Amber or a local identity" width="30%">&nbsp;
  <img src="docs/android/photo.jpg" alt="Review a photo, its size and its public destination before publishing" width="30%">&nbsp;
  <img src="docs/android/server.jpg" alt="Select a default quality and a custom Blossom server in Settings" width="30%">
</p>

**Android 1.4.2** fixes photo uploads when the default server optimizes the image and returns a link on `blossom.band`. [See the release notes](android/CHANGELOG.md).

You can [use your own Blossom server](android/README.md#choose-a-blossom-server). If it fails, retry there or choose the built-in server for that post. Your preference stays in place. [Adaptive quality](android/README.md#photos-and-video) balances detail and size. Switch to Original or Efficient for a single attachment.

## On your Mac

**Mac 1.3.1** supports images optimized by the default Blossom server. Click the plane in the menu bar or press **⌃⌥N** to open the composer, **⌘O** to attach images, and **⌘Return** to publish. The composer prepares its editor after launch and keeps your place when you reopen a draft. It uses Liquid Glass on macOS 26 and later, with a translucent fallback on earlier versions.

[Build Nostr Shot for Mac](mac/README.md#build-and-verification) · [Upgrade from NostrBar](mac/README.md#upgrading-from-nostrbar) · [Keyboard shortcuts](mac/README.md)

## Before you publish

- **Drafts stay on the device.** Closing the composer keeps the text. On Android, reattach media if the app restarts.
- **Files can become public before the note does.** Shot prepares media locally and removes location metadata. Faces, landmarks and voices can still identify people. An upload can survive a cancelled signature or failed relay delivery.
- **One relay can confirm delivery.** Acceptance by a relay doesn’t guarantee that every reader has seen the note. After a timeout, check your profile before starting a new post.

## Inside the project

[Android](android/) uses Kotlin, Compose and RemoteViews. The [Mac app](mac/) uses Swift, AppKit and SwiftUI. The Mac build produces **Nostr Shot.app**. The Swift package retains its original name, `NostrBar`.

[Android architecture](android/ARCHITECTURE.md) · [Mac architecture](mac/ARCHITECTURE.md) · [Report a bug](https://github.com/mariusschober/NostrShot/issues/new)

For bug reports, include the app version, device, OS and steps to reproduce. Leave out private keys, drafts and private server addresses.

## License

Nostr Shot’s Android and macOS apps, documentation, and original assets are available under the [MIT License](LICENSE). Copyright © 2026 Marius Schober.

Third-party components, including the Gradle Wrapper, retain their own licenses.
