<p align="center">
  <img src="docs/mac/icon.png" width="96" alt="">
</p>

<h1 align="center">Nostr Shot</h1>

<p align="center">
  <strong>Post to Nostr from your Mac’s menu bar or your Android home screen.</strong><br>
  Write a note, add a photo and publish without opening a feed.
</p>

<p align="center">
  <a href="mac/README.md#install-from-source"><strong>Mac · Build from source</strong></a> &nbsp; · &nbsp;
  <a href="https://zapstore.dev/apps/com.nostrpost.app"><strong>Android · Zapstore</strong></a> &nbsp; · &nbsp;
  <a href="https://github.com/mariusschober/NostrShot/releases/download/v1.4.2/Nostr-Shot-1.4.2.apk">Download APK</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/mac/composer-dark.png">
    <img src="docs/mac/composer-light.png" width="560" alt="The Mac composer with a draft, image and dictation controls, four public relays and the Publish shortcut.">
  </picture>
</p>

| | Mac · 1.3.1 | Android · 1.4.2 |
| --- | --- | --- |
| **Get started** | [Build with Xcode 26+](mac/README.md#install-from-source) · Runs on macOS 14+ | [Zapstore](https://zapstore.dev/apps/com.nostrpost.app) or [GitHub Releases](https://github.com/mariusschober/NostrShot/releases/tag/v1.4.2) · Android 9+ |
| **Open** | Press **⌃⌥N** in any app | Tap a widget or the Quick Settings tile |
| **Attach** | Paste, drop or choose up to eight images | Take or choose one photo or video |
| **Sign notes** | Local key in macOS Keychain | External signer such as Amber or a local key |
| **Publish** | Press **⌘Return** | Tap **Publish** |

## Mac

Select a quote in your browser and press **⌃⌥⇧N** to bring it into a draft. Add your thoughts, paste a screenshot with **⌘V**, then press **⌘Return** to publish. For on-device dictation, **⌃⌥D** starts and stops recording. **Esc** keeps your draft for later.

Nostr Shot lives in the menu bar. Click the paper plane to write, or right-click it to check delivery and manage relays. The composer uses Liquid Glass on macOS 26 and a translucent design on earlier systems.

**Available as source code.** There’s no prebuilt Mac download yet. The [Mac installation guide](mac/README.md#install-from-source) takes you from a fresh checkout to the menu bar.

[Keyboard shortcuts](mac/README.md) · [Upgrade from NostrBar](mac/README.md#upgrading-from-nostrbar) · [Image hosting](mac/README.md#image-posts) · [Recover a post](mac/README.md#delivery-and-recovery)

## Android

Put **Take photo** or **Record video** on your home screen. Tap the widget, capture the moment and review the file size and destination. Add a caption if you want one, then tap **Publish**.

<p align="center">
  <img src="docs/android/text.jpg" alt="Write a text note in light mode" width="30%">&nbsp;
  <img src="docs/android/photo.jpg" alt="Review a photo, its size and its public destination" width="30%">&nbsp;
  <img src="docs/android/server.jpg" alt="Set media quality and a custom Blossom server" width="30%">
</p>

**Adaptive** balances detail and upload size. Choose **Original** or **Efficient** for a single attachment without changing your default. If your own media server fails, you can retry there or choose the built-in server for that post.

[Android setup](android/README.md#first-post) · [Photos and video](android/README.md#photos-and-video) · [Choose a server](android/README.md#choose-a-blossom-server) · [Release notes](android/CHANGELOG.md)

## Before you publish

- **Keep a backup of your private key.** Your key controls your Nostr identity. A signer uses it to authorize your posts. Never put it in a bug report.
- **Drafts stay on your device.** Closing the composer saves the text. On Android, reattach media if the app restarts.
- **Files can become public before the note does.** Both apps prepare media locally and strip GPS metadata. Faces, landmarks and voices can still identify people. Your Blossom server may keep an upload even if signing or delivery fails.
- **Relays distribute your notes.** You choose which relays receive them. One relay’s acceptance confirms delivery there. After a timeout, check your profile before posting again.

## Development

[Mac](mac/) uses Swift, AppKit and SwiftUI. The app builds as **Nostr Shot.app** and retains the original Swift package name, `NostrBar`. [Android](android/) uses Kotlin, Compose and RemoteViews.

[Mac build and tests](mac/README.md#build-and-verification) · [Mac architecture](mac/ARCHITECTURE.md) · [Android build and tests](android/README.md#build-and-test) · [Android architecture](android/ARCHITECTURE.md) · [Android security](android/SECURITY.md)

[Report a bug](https://github.com/mariusschober/NostrShot/issues/new) with the app version, device, OS and steps to reproduce. Leave out drafts and private server addresses.

## License

The Android and Mac apps, documentation and original assets are available under the [MIT License](LICENSE). Copyright © 2026 Marius Schober. Third-party components, including the Gradle Wrapper, retain their own licenses.
