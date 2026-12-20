# Nostr Shot for Mac

## Goal

Minimize **time from intention to published Nostr event**. Every choice below serves that: the app stays resident, relay connections stay warm, the composer appears instantly with focus, and publishing is one keystroke.

## Shape

```text
Sources/NostrBar/
├── Main.swift                  entry point (NSApplication, accessory policy)
├── AppDelegate.swift           lifecycle, wiring, network monitoring
├── AppServices.swift           shared instances (preferences, keys, relays)
├── AppConstants.swift          product name/bundle/defaults — rename here
├── Nostr/
│   ├── Bech32.swift            bech32 (NIP-19 encoding substrate)
│   ├── Keys.swift              nsec/hex parsing, pubkey derivation
│   ├── NostrEvent.swift        canonical NIP-01 serialization, ID, signing
│   ├── RelayMessages.swift     ["OK"]/["NOTICE"] parsing
│   ├── RelayConnection.swift   one WebSocket + reconnect/backoff per relay
│   └── RelayPool.swift         concurrent publish, first-OK-wins
├── Storage/
│   ├── KeychainStore.swift     generic-password wrapper
│   ├── KeyManager.swift        identity load/import/sign (actor)
│   └── Preferences.swift       relays and sound defaults, legacy draft migration
└── UI/
    ├── MenuBarController.swift status item + menu
    ├── ComposerController.swift panel lifecycle, publish pipeline
    ├── ComposerPanel.swift      NSPanel (floating, joins all spaces)
    ├── ComposerView.swift       SwiftUI chrome (footer, background)
    ├── ShotMark.swift           vector shared by the app icon, menu bar and Publish button
    ├── ShotStyle.swift          glass, color and accessibility treatments
    ├── ComposerTextView.swift   AppKit NSTextView bridge (the editor)
    ├── SettingsView.swift       account / shortcut / relays / general
    ├── SetupView.swift          first-run key import
    └── WindowControllers.swift small NSWindow hosts
```

## Decisions

### Custom thin protocol layer (Approach B) + one crypto dependency
The app needs a sliver of Nostr: kind-1 events, `["EVENT"]`, `["OK"]`, bech32 keys. A full SDK would pull far more surface than the product uses. The protocol layer is ~400 auditable lines. Cryptography is **not** hand-rolled: `swift-secp256k1` (P256K product) provides BIP-340 Schnorr via libsecp256k1, verified in our tests against official BIP-340 vectors. It is the only actively maintained Swift secp256k1 package (the older GreenAddress/bitmark/Sjors packages are gone).

### SwiftPM + bundle script instead of .xcodeproj
Everything is buildable and testable from the CLI (`swift build`, `swift test`); `scripts/build_app.sh` assembles and ad-hoc-signs `build/Nostr Shot.app` with `LSUIElement`. A hand-maintained pbxproj would add fragility without benefit at this size.

### Manual canonical serialization
NIP-01 requires specific escaping (`\n`, `\"`, `\\`, `\r`, `\t`, `\b`, `\f`) and **verbatim** UTF-8 for everything else. `JSONSerialization` escapes non-ASCII (`\uXXXX`), which would change event IDs. `NostrEventFactory.escape` implements exactly the spec.

### Signing signs the raw event id
BIP-340 Schnorr signs the 32-byte event id itself (not a re-hash). Caught by tests against official vectors after an initial double-hash bug.

### Relay model
One RelayConnection actor owns each relay and tags callbacks with a socket generation. Live status snapshots flow through AsyncStream. A 60-second keepalive and wake probes replace unresponsive sockets. Each caller gets a deadline covering opening, sending and acknowledgment. Duplicate in-flight IDs share one transmission. The pool reports progress on each response and only targets original destinations still configured.

### Editor ownership
The native editor owns typing and selection. Its callback updates the draft synchronously. SwiftUI refreshes when Publish changes availability or when an external edit such as dictation, capture or restoration needs to reach the editor. TextKit measurement is invalidated on text or viewport changes. One task tracks the latest 200 ms autosave deadline per burst. Dismissal, quit and publish flush the draft.

### Optimistic close with guaranteed restoration
The composer flushes unpersisted text and asks KeyManager to sign. NoteStore atomically replaces the draft with the signed event and its destinations before the panel closes. The first acceptance removes that pending event. An interrupted or unconfirmed event stays separate from every newer draft. Recovery requires user action. The menu exposes the last acceptance, review and explicit retry.

### On-device dictation
A dedicated shortcut (⌃⌥D) opens the composer listening: Apple's `SFSpeechRecognizer` with `requiresOnDeviceRecognition` streams the transcript into the editor. The same key stops, ⌘↩ stops-and-publishes, Esc stops-and-closes. The microphone button also starts and stops dictation. Permissions are requested on first use. The NVIDIA ASR models (Canary/Nemotron) were assessed and deferred: they are NeMo/PyTorch models with no native Swift runtime — a CoreML conversion project — while Apple's stack is native, private, streaming, and free of app-size cost.

### Selection capture
⌃⌥⇧N reads the frontmost app's selected text via the Accessibility API (`kAXSelectedTextAttribute`) *before* activating Nostr Shot, then opens the composer pre-filled. This is the only feature requiring the Accessibility permission; the first press triggers Apple's standard grant dialog.

### Feel
The panel opens and closes without a transition. The menu-bar plane changes to `exclamationmark.circle.fill` when all relays disconnect. Event-driven updates require no polling. The menu can copy an accepted note’s NIP-19 link. Success and failure tones use synthesized PCM.

### Keychain at launch is asynchronous
Keychain validation of an ad-hoc-re-signed binary can take seconds. The composer therefore opens synchronously on the hotkey (inside the user-interaction window macOS grants focus in), while identity loads in a background task. Signing happens at publish time; if no identity exists then, the setup window opens.

### AppKit where it matters, SwiftUI where it's cheaper
The borderless floating `NSPanel` joins all spaces and supports full screen. A launch-time layout pass prepares the hidden editor without activating the app. Reopening retains the native text view, selection and undo stack. A local event monitor handles ⌘Return and Escape. macOS 26 and later use Liquid Glass controls. Earlier versions use standard materials. The backdrop respects Reduce Transparency and pressed-state motion respects Reduce Motion.

### Global shortcut
`KeyboardShortcuts` (Sindre Sorhus) — Carbon `RegisterEventHotKey` under the hood: global, no Accessibility permission, sandbox-compatible, negligible idle cost, ships a native recorder for Settings.

## Testing

`swift test` covers: bech32 + NIP-19 vectors, key parsing/derivation, canonical serialization, event id vs independent SHA-256, BIP-340 signature vectors, sign→verify round trips, relay message codec, relay URL normalization, draft semantics, Keychain round-trips, KeyManager import/relaunch. The live relay publish test is env-gated: `NOSTRBAR_LIVE=1 swift test --filter LiveRelayIntegrationTests`.

## Development hooks

`NOSTRBAR_DEBUG_COMPOSER=1 "build/Nostr Shot.app/Contents/MacOS/NostrShot"` opens the composer at launch (used for automated UI inspection; harmless in production).

## Image delivery in 1.2

The editor passes local files and pasted image bytes through the same serial ImageIO preparation queue. Re-encoding oriented pixels removes original metadata. Each attachment gets its own random local filename. Only references and dimensions enter the draft journal, so text editing never rewrites image data. Startup reconciles the private image directory against successfully decoded draft and upload records.

Publish atomically moves the current draft into an image post before clearing the editor. ImageDelivery uploads at most two images per post at once and reconstructs the original order. BlossomClient sends raw bytes with short-lived kind-24242 authorization scoped to the file hash and, for DNS hosts, the server domain. Only the configured HTTPS server receives the upload. Redirects are refused. Returned URLs must include the public file hash. Custom servers must return the original hash and size. For the default service, links must use nostr.build, its subdomains or the author’s exact `<npub>.blossom.band` host over HTTPS on port 443. If the hash changes, Shot checks the NIP-94 original hash (`ox`) against the upload, then compares the public hash (`x`), URL, media type and size with the descriptor. This relies on the server’s report and avoids downloading the image again. Missing public dimensions are omitted from the note. Only after every file succeeds does KeyManager sign the kind-1 note with imeta tags. One atomic transition moves the finished event into the existing relay outbox, preserving any new draft. The app removes local image files after this transition or explicit draft removal. It never issues a remote deletion request.

An interrupted upload stays recoverable from the menu. A restart does not trigger an upload. Restoring to an empty editor gives the user a chance to change the destination, account, images or text before publishing again. Server preferences are local to the Mac. No private server is built into the application.
