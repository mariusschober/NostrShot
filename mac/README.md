# NostrBar for Mac

Press **⌃⌥N**, type a note and press **⌘Return** to publish. Click the menu-bar bubble for the composer or right-click it for settings, delivery status and recovery. No feed or Dock window.

| Default | Action |
|---|---|
| ⌃⌥N | Open the composer on the active screen |
| ⌃⌥⇧N | Insert the selected text from the frontmost app at the saved caret or selection |
| ⌃⌥D | Start or stop on-device dictation |
| ⌘Return | Sign and publish to the configured relays |
| Esc | Stop dictation and keep the draft |

## Editing a capture

Use **⌘A** to select all, then type to replace. **⌘X**, **⌘C** and **⌘V** use the Mac clipboard. **⌘Z** undoes an edit and **⇧⌘Z** redoes it. Each capture or dictation session is a single undo step. Return inserts a line break. The panel grows with the note and scrolls once it reaches its height limit.

Reopening the composer restores the selection during the same app session. A capture from another app inserts after a hidden selection so the previous text survives. Publishing clears the undo history for that draft.

Change the three global shortcuts in Settings. Selection capture uses Accessibility permission. Dictation requires microphone and speech permission and stops when the composer loses focus.

## First use

Enter an nsec or 64-character hexadecimal private key and review the public identity before saving. NostrBar signs locally with the key held in macOS Keychain. Keep your own secure backup. A replacement changes the author for future posts, including the open draft. If Keychain access is denied, unlock it or approve access and choose **Retry Access** in Settings.

Settings lists the actual relay destinations. Removing the last disables publishing until you add a relay or explicitly restore defaults. WSS paths are case sensitive. Addresses with credentials, query strings or fragments are rejected.

## Delivery and recovery

NostrBar saves the signed event and original relay list locally before clearing the editor. The first affirmative relay response confirms acceptance by that relay. Open the menu to see the author, acceptance count and last accepted note link. A timeout leaves delivery uncertain.

Select an unconfirmed note in the menu to inspect its contents, author and destinations. You can copy its text, discard its local copy or explicitly resend the same event. Resending requires its original account and all original destinations. Added destinations never receive that retry. Restarting never automatically sends a recovered note.

The current draft, caret and pending signed events are stored as plaintext in a user-private directory at `~/Library/Application Support/com.nostrbar.app/notes-v1.json`. Treat this file as sensitive. The first successful state change migrates the old UserDefaults draft. Editing is saved after 200 ms of inactivity and flushed on dismissal, quit and publish. A sudden process loss while typing can lose the last unsaved edits. Relay preferences remain in UserDefaults.

## Build and verification

Use macOS 14+ and a Swift 6.1+ toolchain. Run from `mac/` with other NostrBar instances closed for the packaged UI check.

```sh
swift test -c release --disable-automatic-resolution --skip LiveRelayIntegrationTests
./scripts/build_app.sh
./scripts/check_app.sh
open build/NostrBar.app
```

Unit tests use simulated relay transports, speech fixtures and disposable Keychain entries. The packaged check opens Settings twice via its menu action and checks that all three shortcut controls load. It then measures focus on repeated opens. A separate opt-in live test publishes a real public event and is excluded above.

The build embeds pinned shortcut resources, the Git revision, source digest and toolchain. Keep the matching dSYM from `build/symbols/<UUID>/`. Local signing defaults to ad hoc. Set `NOSTRBAR_SIGN_IDENTITY` to an authorized signing certificate for consistent identity across builds. The DMG script packages the app. Broad distribution requires separate signing and notarization.

See [the review](RED_TEAM.md) for the original failure analysis and [architecture](ARCHITECTURE.md) for the current design.
