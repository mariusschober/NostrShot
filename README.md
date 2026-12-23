<p align="center">
  <img src="docs/mac/icon.png" width="96" alt="">
</p>

<h1 align="center">Nostr Shot</h1>

<p align="center">
  <strong>Post to Nostr from your Mac’s menu bar or your Android home screen.</strong><br>
  Write a note, add a photo and publish without opening a feed.<br>
  One shot, and a light for every relay that has it.
</p>

<p align="center">
  <a href="mac/README.md#install-from-source"><strong>Mac · Build from source</strong></a> &nbsp; · &nbsp;
  <a href="https://zapstore.dev/apps/com.nostrpost.app"><strong>Android · Zapstore</strong></a> &nbsp; · &nbsp;
  <a href="https://github.com/mariusschober/NostrShot/releases/latest">Android · APK</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/mac/composer-dark.webp">
    <img src="docs/mac/composer-light.webp" width="820" alt="The Mac composer with a draft, buttons for images, dictation and settings, a light for each of four relays, and the Publish button.">
  </picture>
</p>

| | Mac | Android |
| --- | --- | --- |
| **Get started** | [Build with Xcode 26+](mac/README.md#install-from-source) · Runs on macOS 14+ | [Zapstore](https://zapstore.dev/apps/com.nostrpost.app) or [GitHub Releases](https://github.com/mariusschober/NostrShot/releases/latest) · Android 9+ |
| **Open** | Press **⌃⌥N** in any app | Tap a widget or the Quick Settings tile |
| **Attach** | Paste, drop or choose up to eight images | Take or choose one photo or video |
| **Your key** | Sealed by the Secure Enclave. Touch ID before each post if you like. | Encrypted on your phone, or in an external signer such as Amber. Fingerprint before each post if you like. |
| **Publish** | Press **⌘Return** | Tap **Publish** |

## Mac

Select a quote in your browser and press **⌃⌥⇧N** to bring it into a draft. Add your thoughts, paste a screenshot with **⌘V**, then press **⌘Return** to publish. For on-device dictation, **⌃⌥D** starts and stops recording. **Esc** keeps your draft for later.

Nostr Shot lives in the menu bar. Click its small fan of lights to write, or right-click it to check delivery and change settings. The composer floats above the app you’re in and never takes its place. When you publish, your post flies into the menu bar and a small receipt counts the relays that have it.

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/mac/composer-dark.webp">
    <img src="docs/mac/shot.webp" width="820" alt="A post leaves the composer as four lights, flies into the menu bar and turns into a receipt that counts the relays.">
  </picture>
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/mac/key-dark.webp">
        <img src="docs/mac/key-light.webp" width="100%" alt="Settings, You: the public name, the private key sealed to this Mac, and the switch Ask before every post.">
      </picture>
      <br><strong>Your key stays yours.</strong> It is sealed to this Mac by the Secure Enclave and opened only to sign.
      <br><br>
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/mac/photos-dark.webp">
        <img src="docs/mac/photos-light.webp" width="100%" alt="The composer with a caption, two photos and the name of the server they go to.">
      </picture>
      <br><strong>Up to eight images.</strong> You see where they go before you publish.
    </td>
    <td width="50%" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/mac/relays-dark.webp">
        <img src="docs/mac/relays-light.webp" width="100%" alt="Settings, Relays: four connected relays, each with its own light, and the server for images.">
      </picture>
      <br><strong>You choose the relays.</strong> Each one is a light, here and in every post.
    </td>
  </tr>
</table>

It uses Liquid Glass on macOS 26 and later, and a translucent design on earlier systems. While you’re not writing, it holds no connections and does nothing.

**Available as source code.** There’s no prebuilt Mac download yet. The [Mac installation guide](mac/README.md#install-from-source) takes you from a fresh checkout to the menu bar.

[Keyboard shortcuts](mac/README.md) · [Update from an older version](mac/README.md#updating) · [Image hosting](mac/README.md#image-posts) · [Recover a post](mac/README.md#delivery-and-recovery)

## Android

> [!NOTE]
> The pictures and guides show **version 2.0**. Zapstore and GitHub Releases still offer **version 1.4** until 2.0 is published there. Your key, drafts and settings stay when you update.

Put “What’s on your mind?” on your home screen and one tap has you writing. **Take photo** and **Record video** go there too: capture the moment, review the file size and destination, add a caption if you want one, then tap **Publish**.

<p align="center">
  <img src="docs/android/widget.jpg" alt="The home screen with the widget that asks what’s on your mind" width="23%">&nbsp;
  <img src="docs/android/text.jpg" alt="Write a text note" width="23%">&nbsp;
  <img src="docs/android/photo.jpg" alt="Review a photo, its size and its public destination" width="23%">&nbsp;
  <img src="docs/android/shot.jpg" alt="Published: one light for each of the four relays that have the note" width="23%">
</p>

**Adaptive** balances detail and upload size. Choose **Original** or **Efficient** for a single attachment without changing your default. If your own media server fails, you can retry there or choose the built-in server for that post.

[Android setup](android/README.md#first-post) · [Photos and video](android/README.md#photos-and-video) · [Choose a server](android/README.md#choose-a-blossom-server) · [Release notes](android/CHANGELOG.md)

## Before you publish

- **Keep a backup of your private key.** Whoever has it is you on Nostr, and nobody can reset it. Both apps refuse to publish it by accident. Never put it in a bug report.
- **Drafts stay on your device.** Closing the composer saves the text. On Android, reattach media if the app restarts.
- **Files can become public before the note does.** Both apps prepare media locally and strip GPS metadata. Faces, landmarks and voices can still identify people. Your Blossom server may keep an upload even if signing or delivery fails.
- **Relays distribute your notes.** You choose which relays receive them. A light confirms delivery to that relay. After a timeout, check your profile before posting again.

## Development

[Mac](mac/) uses Swift, AppKit and SwiftUI. The app builds as **Nostr Shot.app** and retains the original Swift package name, `NostrBar`. [Android](android/) uses Kotlin, Compose and RemoteViews.

[Mac build and tests](mac/README.md#build-and-verification) · [Mac architecture](mac/ARCHITECTURE.md) · [Mac security review](mac/RED_TEAM.md) · [Android build and tests](android/README.md#build-and-test) · [Android architecture](android/ARCHITECTURE.md) · [Android security](android/SECURITY.md)

[Report a bug](https://github.com/mariusschober/NostrShot/issues/new) with the app version, device, OS and steps to reproduce. Leave out drafts and private server addresses.

## License

The Android and Mac apps, documentation and original assets are available under the [MIT License](LICENSE). Copyright © 2026 Marius Schober. Third-party components, including the Gradle Wrapper, retain their own licenses.
