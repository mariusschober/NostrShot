# Nostr Shot for Mac

[Guide](README.md) · [Security review](RED_TEAM.md)

## Goal

Minimize **time from intention to published Nostr event**, and use nothing in between. The app stays resident, the composer appears at once with the keyboard, publishing is one keystroke, and an idle Nostr Shot has no connections, no timers and nothing to draw.

One idea carries the design: you are a point, and your post leaves as many independent lights, one for each relay. The icon, the menu bar, the relay fan in the composer, the Publish button, the flight of a post, the receipt and Settings all show that same picture.

## Shape

```text
Sources/NostrBar/
├── Main.swift                   entry point (NSApplication, accessory policy)
├── AppDelegate.swift            lifecycle and wiring, from shortcut to flight to receipt
├── AppServices.swift            shared state, relays on demand, delivery
├── AppConstants.swift           name, bundle id, version, defaults
├── Flight.swift                 one post on its way, and which relays are lit
├── ImageDelivery.swift          uploads, then the note that links them
├── PackagedChecks.swift         self-check of the finished app
├── PackagedGallery.swift        simulated identity and relays; photographs every page (debug builds)
├── Nostr/
│   ├── Bech32, Keys, Nip19      NIP-19 encoding, key parsing and derivation
│   ├── NostrEvent.swift         canonical NIP-01 serialization, id, signing, verification
│   ├── SecretGuard.swift        finds private keys in text
│   ├── RelayConnection.swift    actor for one relay: socket, backoff, answers
│   ├── RelayPool.swift          concurrent publishing, waking and resting
│   ├── RelayMessages.swift      ["OK"] and ["NOTICE"] parsing
│   └── Blossom.swift            image uploads
├── Storage/
│   ├── KeyVault.swift           Secure Enclave sealing, short-lived key bytes, approval
│   ├── KeyManager.swift         actor: load, import, seal, back up, remove, sign
│   ├── KeychainStore.swift      generic-password wrapper
│   ├── NoteStore.swift          draft and unsent notes in one atomic file
│   ├── PrivateFile.swift        files only this account can read
│   └── ImageDraft, ImageAttachment, Preferences, NetworkMonitor
└── UI/
    ├── ShotMark.swift           the mark, defined once for everything that shows it
    ├── ShotStyle.swift          glass, colors and buttons
    ├── LightsView.swift         the living mark: one light for each relay
    ├── Shot.swift               the flight from Publish to the menu bar
    ├── Receipt.swift            each relay’s answer, below the menu bar
    ├── ComposerPanel.swift      the floating pane
    ├── ComposerController.swift opening, drafts, publishing
    ├── ComposerView.swift       the line of controls below your words
    ├── ComposerTextView.swift   native NSTextView editor
    ├── Focus.swift              borrows the focus for Settings and gives it back
    ├── Clipboard.swift          copies that expire
    └── MenuBarController, SettingsView, SetupView, WindowControllers, Dictation,
        SelectionCapture, EditingMenu, ImageIntake, DraftInsertion, Sound
```

## Keys

### One private key, opened for one signature
`KeyManager` is an actor and keeps only the public half. Every signature reads the stored key, opens it into locked memory (`SecretBytes`), signs, verifies the result and overwrites the bytes. Opening, signing, verifying and forgetting take about 15 ms on an M1 Pro.

### Sealing with the Secure Enclave
Nostr uses secp256k1, and the Secure Enclave only knows P-256. It can’t hold a Nostr key, but it can hold the key to a box around it. `EnclaveLock` creates a P-256 key that never leaves the Enclave and encrypts the Nostr key to it (HPKE with AES-256-GCM). The box authenticates the public key and the protection level, so neither can be swapped. The Keychain stores the box.

Next to the box is a stamp, a digest of the Enclave’s handle and this Mac’s hardware number. It is compared before the handle goes anywhere, because CryptoKit stops the whole app when it gets a damaged one. A key that was damaged or sealed on another Mac therefore ends in a sentence in Settings and not in a crash. `EnclaveLock` has one door to the Enclave, and `damageNeverReachesTheSecureEnclave` changes every bit of a stored key to see that only the complete original gets there. Test this only with the simulated Enclave.

With **Ask before every post**, the Enclave key itself requires the person (`.userPresence`). One `Approval` covers a post and its uploads, then becomes invalid. It is a rule of the hardware, not an `if` in the app. For a key that isn’t sealed yet, the switch offers to seal it. The person confirms first and the key is then sealed in one step, so declining changes nothing.

### Nothing moves without proof
`KeyManager.store` writes a sealed copy, reads it back, opens it and compares the public key. Only then does anything rely on it. On any failure the previous value returns. A key from 1.3.1 or earlier stays where it is until the person chooses to seal it, because a sealed key no longer moves to a new Mac with Time Machine. A sealed copy that is damaged or comes from another Mac never hides an older key that still works.

The app deletes an unsealed key only after it has read it and seen that it is the one being sealed, replaced or removed. Another identity, or a key that macOS won’t show, stays where it is.

### Two guards against a published key
The composer looks for `nsec1…`, `ncryptsec1…` and the account’s own key in hexadecimal while you type. The signer looks again before anything is signed. Other 64-digit strings are ordinary event ids and pass.

## Publishing

### Thin protocol layer and one crypto dependency
The app needs a sliver of Nostr. A full SDK would bring far more surface than it uses, so the protocol layer stays small enough to audit. Cryptography is not hand-rolled: `swift-secp256k1` (P256K) provides BIP-340 Schnorr signatures via libsecp256k1, tested here against the official vectors.

### Manual canonical serialization
NIP-01 requires specific escaping (`\n`, `\"`, `\\`, `\r`, `\t`, `\b`, `\f`) and **verbatim** UTF-8 for everything else. `JSONSerialization` escapes non-ASCII (`\uXXXX`), which would change event IDs. `NostrEventFactory.escape` implements exactly the spec.

### Signing signs the raw event id
BIP-340 Schnorr signs the 32-byte event id itself (not a re-hash). Caught by tests against official vectors after an initial double-hash bug.

### Relays on demand
Nostr Shot 1.x held a connection to every relay all day. Now `AppServices.useRelays` wakes the pool when the composer or the relay settings open or a post is on its way, and lets it rest 45 seconds after the last use. Opening the composer starts the connections, so they are ready long before the first sentence is finished.

One `RelayConnection` actor owns each relay and tags callbacks with a socket generation, so a late callback can’t touch a newer socket. Each publish has one deadline for opening, sending and the answer. Every configured relay gets the note, and each answer reaches the receipt on its own. Duplicate in-flight ids share one transmission. A retry only goes to original destinations that are still configured.

### Close at once, lose nothing
The composer saves unsaved text and asks `KeyManager` to sign. `NoteStore` replaces the draft with the signed event and its destinations in one atomic write, and only then does the pane close. The first acceptance removes the pending event. An interrupted or unconfirmed event stays separate from every newer draft and is sent again only by the person, as the exact same signed event.

## Feel

### The keyboard without the focus
The composer is a borderless, non-activating `NSPanel`. It takes the keyboard while the app you came from stays active, as Spotlight does. The shortcut path is synchronous: nothing waits for the Keychain or the network. A layout pass at launch prepares the hidden editor. Settings, dialogs and the image picker need an active app. They borrow the focus through `Focus` and hand it back.

### Light that costs nothing
`LightsView` draws each light once into a small image. After that only Core Animation moves and fades those images, in the window server. A relay that connects changes one opacity. `Shot` is a transparent window that exists only during the flight and ignores the pointer. When it lands, nothing is left running. `RelayLights` is separate from `AppServices`, so a connecting relay never redraws the text you are writing.

### Liquid Glass
On macOS 26 and later the panes are `NSGlassEffectView`, and before that `NSVisualEffectView`. SwiftPM stamps the oldest supported macOS into a binary as its SDK, and macOS would then draw windows the way they looked in that version. `build_app.sh` passes the real SDK version to the linker. Reduce Transparency gets an opaque background, Reduce Motion gets fades instead of flight.

### One mark
`ShotMark` defines the mark with a few numbers. The menu bar, the lights, the flight and `make_icon.swift` draw from it. `scripts/make_icon.sh` writes the layered icon for Icon Composer, the flat fallback and the vector files for Android. A test on each side compares the numbers.

### Editor ownership
The native editor owns typing and selection. Its callback updates the draft synchronously. SwiftUI refreshes when Publish changes availability or when an external edit such as dictation, capture or restoration needs to reach the editor. TextKit measurement is invalidated on text or viewport changes. One task tracks the latest 200 ms autosave deadline per burst. Dismissal, quit and publish flush the draft.

### On-device dictation
**⌃⌥D** opens the composer listening. `SFSpeechRecognizer` runs with `requiresOnDeviceRecognition`, so speech never leaves the Mac. The lights follow your voice. The same shortcut stops, ⌘↩ stops and publishes, Esc stops and closes. Permissions are requested on first use.

### Selection capture
**⌃⌥⇧N** reads the selected text of the app in front through the Accessibility API and opens the composer with it. This is the only feature that needs the Accessibility permission. The first use shows the system’s dialog.

### Global shortcuts
`KeyboardShortcuts` by Sindre Sorhus registers them with the system. That needs no Accessibility permission and costs nothing while idle.

## Images

The editor passes local files and pasted image bytes through the same serial ImageIO preparation queue. Re-encoding oriented pixels removes original metadata. Each attachment gets its own random local filename. Only references and dimensions enter the draft journal, so text editing never rewrites image data. Startup reconciles the private image directory against successfully decoded draft and upload records.

Publish atomically moves the current draft into an image post before clearing the editor. ImageDelivery uploads at most two images per post at once and reconstructs the original order. BlossomClient sends raw bytes with short-lived kind-24242 authorization scoped to the file hash and, for DNS hosts, the server domain. Only the configured HTTPS server receives the upload. Redirects are refused. Returned URLs must include the public file hash. Custom servers must return the original hash and size. For the default service, links must use nostr.build, its subdomains or the author’s exact `<npub>.blossom.band` host over HTTPS on port 443. If the hash changes, Shot checks the NIP-94 original hash (`ox`) against the upload, then compares the public hash (`x`), URL, media type and size with the descriptor. This relies on the server’s report and avoids downloading the image again. Missing public dimensions are omitted from the note. Only after every file succeeds does KeyManager sign the kind-1 note with imeta tags. One atomic transition moves the finished event into the existing relay outbox, preserving any new draft. The app removes local image files after this transition or explicit draft removal. It never issues a remote deletion request.

An interrupted upload stays recoverable from the menu. A restart does not trigger an upload. Restoring to an empty editor gives the user a chance to change the destination, account, images or text before publishing again. Server preferences are local to the Mac. No private server is built into the application.

## Building and testing

The project is a Swift package without an Xcode project. `scripts/build_app.sh` assembles and signs `build/Nostr Shot.app`, always with the Hardened Runtime. The [guide](README.md#build-and-verification) lists the checks.

Tests replace the relays, the Keychain, the Secure Enclave and the clock where needed, and never open the item that holds your key. The checks of the finished app run under a separate bundle identifier with a simulated identity and simulated relays.

`NOSTRBAR_LIVE=1 swift test --filter LiveRelayIntegrationTests` publishes a real public note with a disposable key. `NOSTRBAR_DEBUG_COMPOSER=1` opens the composer at launch.
