# Nostr Shot for Android

Nostr Shot publishes kind 1 text notes. Open the app, type and tap **Publish**. Use the launcher shortcut, Quick Settings tile or home screen widget to return to the same draft. Sharing text from another app adds it to the draft for review. Only a tap on Publish or Retry can start signing.

## Quick entry

Add Nostr Shot to the home screen and resize it. The launcher chooses the layout from the space it offers. The smallest size is a single Shot icon. Wider sizes show a Write pill, a writing prompt or a card with draft status. The launcher sees whether a draft exists, never the text or the account. Tap anywhere on the widget to open the focused editor over the current screen.

The shortcut and Quick Settings tile open the same editor. The diagonal arrows expand to the full app. Close keeps the draft on this device. Publish requires a tap in the editor and a relay acknowledgement before showing success. The full editor offers link copying after posting.

## Choose a signing method

- **External signer** keeps your private key in a separate NIP-55 app such as [Amber](https://github.com/greenart7c3/Amber). Grant permission for text notes or review individual signing requests. Settings can request a test signature without publishing it.
- **Import a private key** accepts an nsec or 64 hexadecimal characters. Verify the full public identifier before confirming.
- **Create a new identity** generates a local key. Reveal it and keep an independent backup before continuing. Removing a local key or uninstalling the app can permanently remove access to that identity.

Local keys are encrypted with an Android Keystore wrapping key. Local signing does not prompt for authentication on each post. Read [SECURITY.md](SECURITY.md) for the trust model.

## Writing and delivery

The editor opens focused, with the current public identity, public visibility and relay count visible. It saves one draft locally after 300 ms of inactivity, on pause and before signing. An nsec-shaped string blocks saving and publishing. This check cannot identify every kind of secret. Drafts are stored in app-private preferences without additional encryption.

A matching relay acknowledgement or explicit duplicate response confirms delivery to at least one relay. Other attempts are cancelled. **Copy link** copies an HTTPS link to the public note. Opening the link contacts njump.me. Only a default relay that acknowledged the note can be included as a hint. Custom endpoints are omitted. The confirmation closes automatically after a short delay, extended by Android accessibility settings.

On failure, the draft stays available. Retrying an unchanged note with the same identity reuses the signed event in memory, including its original timestamp. After process death the draft survives but that retry cache is gone. Check for an existing note before resending after an uncertain delivery. Text shared during successful delivery becomes the next draft. After failure it is appended for review.

## Relays

- `wss://relay.damus.io`
- `wss://nos.lol`
- `wss://relay.nostr.band`
- `wss://relay.primal.net`


Settings accepts secure WebSocket URLs and shows recent per-relay outcomes. A debug build also accepts cleartext WebSockets for local tests. Resetting the list requires confirmation. Changing identity preserves relays and the draft.

## Build and test

Use JDK 17, Android SDK 36 and the included Gradle wrapper. Run from the Android directory.

    ./gradlew testDebugUnitTest lintDebug assembleDebug assembleRelease

The debug APK is written to app/build/outputs/apk/debug/app-debug.apk. The release build uses R8 and produces an unsigned APK. Tests use synthetic keys and simulated relays. To inspect Compose renders, set NOSTR_SCREENSHOTS to an existing writable directory before running the debug unit tests.

On a test handset, verify the signing certificate before replacing any installed build. Never uninstall an existing local identity to resolve a certificate mismatch. Check key backup first. Exercise share, rotation, offline retry, keyboard visibility, Back, widget and tile. Use an isolated test identity and a local test relay for delivery tests.

See [ARCHITECTURE.md](ARCHITECTURE.md) for implementation details. CONTEXT.md and PLAN.md are historical development notes.
