# Security reviews of Nostr Shot for Mac

[Guide](README.md#your-key) · [Architecture](ARCHITECTURE.md#keys)

## Version 2.0.0 • review of 1.3.1 with the private key as the target

Reviewed in December 2026 on macOS 27.3.1, on an M1 Pro. All attacks used disposable keys and a copy of the app with its own Keychain item. Nobody’s real key was read.

| Risk | What was possible in 1.3.1 | Now | Proof |
|---|---|---|---|
| **High** | Any program running as you could start Nostr Shot with its own library inside (`DYLD_INSERT_LIBRARIES`) and read the private key. macOS trusts the app, so it asked nobody. The same program was refused when it tried by itself. | Every build has the Hardened Runtime, and the build script fails without it. | `scripts/check_injection.sh` offers a library to the app and to an unprotected copy. Only the copy loads it. |
| **High** | A private key pasted into the composer could be saved in the draft and published. Nobody can take back a published key. | The composer and the signer both refuse `nsec1…`, `ncryptsec1…` and your own key in hexadecimal. The key never reaches the draft file. | `KeyVaultTests`, `ComposerTests` |
| Medium | Only your Mac password stood between a copied disk or backup and the key. The setting “this device only” [has no effect](https://developer.apple.com/documentation/security/ksecattraccessible) in the login Keychain, so backups contained the item. | New keys are sealed by the Secure Enclave. Keys from earlier versions are sealed when you choose it. | Tests with the real Secure Enclave: it opens only what it sealed, and refuses altered or renamed boxes. |
| Medium | Nothing asked you before the key was used. Software that got through to it could post as you. | Optional: Touch ID or your password before every post, enforced by the Secure Enclave. | `KeyVaultTests` with a simulated person. See the limits below. |
| Medium | The key stayed in memory for as long as the app ran. | It is opened for one signature and then overwritten. | Code review. A test can’t look into released memory. |
| Medium | A key pasted during setup stayed on the clipboard. | It is cleared once the key is stored. A key copied for a backup expires after a minute, stays off your other devices and is marked as confidential for clipboard managers. | `ClipboardTests` |
| Low | Other accounts on the same Mac could read drafts, unsent notes and prepared images. | Readable by your account only. Older files are closed at launch. | `ComposerTests` |
| Low | A faulty signature would have been sent. In theory it can reveal the key. | Every signature is verified before it leaves the signer. | `EventTests` for the verification, code review for its place in the signer. |

### Found in the new code before the release

| Risk | What could have happened | Now | Proof |
|---|---|---|---|
| Medium | A second identity could be deleted as an “older copy”: after sealing a key, going back to 1.3.1, adding a different key there and updating again. | The app reads an unsealed key and deletes it only if it is the one being sealed, replaced or removed. A key that macOS won’t show stays. | `KeyVaultTests` |
| Medium | A damaged stored key could reach the Secure Enclave. CryptoKit then stops the whole app, at every attempt to post. | A digest of the Enclave’s handle is compared first. | `KeyVaultTests` changes every bit of a stored key, with a simulated Enclave. |
| Low | On a new Mac, a sealed key failed without an explanation. | The composer and Settings say what happened and how to get back to posting. | `KeyVaultTests`, `ComposerTests` |

### What this does not protect against

- Software that runs under your account can still watch your screen or keyboard, or replace the app itself. **Ask before every post** is the strongest setting, because the hardware then needs you for every use of the key. Read the prompt before you confirm.
- Sealing is not a backup. If this Mac is lost, only your own copy of the key helps.
- Swift and AppKit make copies that an app can’t control, for example while a key is typed into a field. The app overwrites its own.
- A local build is signed ad hoc. macOS sees each build as a new app and asks again for the Keychain item. A signing certificate avoids that.
- The tests simulate Touch ID and the password prompt. Real prompts, a second Mac and an Intel Mac were not part of this review.

# Earlier review • NostrBar 1.0.0 to 1.1.0

Baseline `cf28e9652dc8eb7bbd85008163071820cd781998` matched GitHub HEAD and main. The working tree under mac was clean. The installed binary identifies itself as 1.0.0 (1). Its precise source revision is unknown.

## Settings crash • fixed in the local 1.0.1 (2) package

Both Dec 18 crash reports (21:50:58 and 21:51:29) on macOS 27.2.1 show main-thread SIGTRAP with the same NostrBar frame at image offset 186404, immediately after the assertion call at 0x10002d820. Disassembly identifies KeyboardShortcuts/resource_bundle_accessor.swift, the missing bundle name, and a fallback inside the author's build tree. RecorderCocoa initializes localized text when Settings appears. The installed Resources held only AppIcon.icns. The original packaging script copied the executable and icon alone. A working development build could mask this defect.

The build now requires the pinned dependency resources, copies them into Contents/Resources before signing, and verifies the signature. Swift 6.4.4's generated accessor checks application resources. The packaged window opened twice with three recorder views each time, without the old fallback path. This exercises the real Settings controller in isolation. It skips menu interaction, account loading and relay connections. It does not evaluate visual layout, shortcut changes or login-item permissions.

Repeat from mac on a graphical Mac with NostrBar closed. Require the exact success message because a second instance can exit successfully without running the check.

```sh
set -eo pipefail
./scripts/build_app.sh
build/NostrBar.app/Contents/MacOS/NostrBar --smoke-settings | grep -Fx 'Settings opened twice with three shortcut recorders'
```

## Next release • protect authorship and destination

These are source findings and proposed acceptance checks. No unintended posts, recordings or lost notes were observed. Paths below are relative to Sources/NostrBar.

| Priority | Failure path | Change and proof |
|---|---|---|
| P0 | UI/ComposerController.swift assigns a dictation failure to the shared failed phase. UI/ComposerView.swift wires Retry to publish() with the default keyboard action. A user trying to restart speech can send existing text. | Give dictation and delivery separate errors. Deny microphone with a draft present, click Retry and press Return. Assert zero signing and relay calls. Reserve publishing for explicit Publish or ⌘↩. |
| P0 | UI/SettingsView.swift removes the final destination. Storage/Preferences.swift writes the four defaults instead. AppDelegate re-reads those defaults while the editor lists zero. Tests even require this fallback. | Persist an explicit empty list, disable sending and offer Restore Defaults. Verify no relay receives anything after final removal or relaunch. Distinguish an absent preference from an empty one. Previously overwritten choices cannot be inferred. |
| P0 | UI/ComposerController.swift hides on focus loss without stopping speech. UI/Dictation.swift can start after Escape while permission is pending. Recognition errors and final results do not end capture. | Tie each session to a visible composer, cancel on dismissal and ignore late callbacks. Test permission delay, app switch, device loss, recognition completion and rapid restart. Verify the input tap and recording indicator both stop. |
| P1 | Selection capture and every partial transcript replace the entire draft. DraftRestore combines a failed post with newer writing, then Retry sends both. | Insert at selection, restrict speech updates to their own range and keep failed notes independently retriable. Test an existing draft, a new thought and two failures in reverse order. |
| P1 | ComposerController.publish clears disk before signing. Pending notes live in RAM. Quit or crash can erase the only copy. A timeout can also mean accepted with a lost response. | Save a recoverable pending record before clearing the editor. Bind it to author, signed event and intended destinations. Recover as unconfirmed, with explicit resend of the same event. Interrupt before send and after send, then restart. Never silently publish after account changes. |
| P1 | Storage/KeychainStore.get maps every read error to nil. KeyManager treats it as no identity. UI/SetupView imports before showing the derived account, and Cancel remains live during the write. | Separate missing, denied, locked and unreadable states. Offer retry for access failures. Show the derived public identity before replacing, block cancellation during commit and test denied access with a disposable store. |

## Delivery, usability and release engineering

1. **Bound relay work.** Nostr/RelayConnection.swift registers pending after awaiting send. An early OK can be ignored. Concurrent identical IDs can overwrite a continuation. The connection timeout cancels a task waiting on an uncancellable continuation, so the task group can outlive its deadline. Register before sending, coalesce identical in-flight IDs, expire individual waiters and cover the whole operation with one deadline. Use a local fake transport to force immediate OK, duplicate IDs, stalled opening and disconnect. Every caller must complete once.
2. **Make status truthful.** Settings reads a snapshot on appearance and after edits. An immediate refresh can beat asynchronous reconciliation. Subscribe while open, show connecting, connected and disconnected as accessible text and distinguish rejection from no response. Put login errors by the toggle. Test wake and network changes with the window open.
3. **Keep the composer fast.** Preserve instant dismissal, then expose a quiet menu receipt with author, accepted count and a working Copy Last Note Link action. MenuBarController reads a flag updated only on a selection-permission path. Derive availability at menu open, account for AppKit automatic validation and test before and after acceptance. Replace the hard-coded dictation shortcut in ComposerView with the configured binding. Use a readable Publish button for mouse and VoiceOver users.
4. **Fix rapid reopen.** The 90 ms close completion can hide a newly reopened panel, including immediate offline failure recovery. Invalidate stale animation completions. Test offline publish and immediate reopen with Reduce Motion on and off.
5. **Preserve relay addresses.** Nostr/RelayPool.swift lowercases paths and strips queries silently. Preserve case-sensitive paths, reject unsupported components explicitly and avoid displaying credentials. RelayConnection logs arbitrary NOTICE text publicly. Remove that payload. Verify mixed-case paths round trip and synthetic notices stay out of public logs.
6. **Test shipped behavior.** Tests/NostrBarTests/DraftTests.swift checks preferences without executing the publish path. Add deterministic controller tests for the failures above and run the packaged smoke check on a clean Mac. Stamp revision and toolchain into future builds and retain matching symbols. Use stable signing before broad distribution. Measure idle footprint, shortcut-to-editable latency and time to first acknowledgment before further optimization. The commit's memory claim was not remeasured.

Keep the one-action composer. The most useful product change is an explicit distinction between drafting, awaiting confirmation, accepted by a relay and needing recovery. Keep detail in the menu so the normal typing path stays quiet.

## 1.1.0 follow-up • installed locally

The previous sections describe the 1.0.0 baseline. Version 1.1.0 (3) implements the findings above. See README for the revised interaction and recovery model. The release uses immediate dismissal after local persistence and event-driven status updates. It keeps ad-hoc signing for this Mac and supports an explicitly selected signing identity for subsequent builds.

- 62 distinct non-live tests passed across the release suite and affected reruns. An initial stale UTF-16 selection failure was corrected by checking composed character boundaries. A controller test verified retrying denied speech did not deliver the draft. A separate publish check observed simulated acceptance in about 20 ms including polling and a disk read.
- The packaged menu action opened Settings twice with three recorders. The installed copy repeated the check. Visual inspection of the isolated Settings and composer renders caught and verified a fix for the misplaced placeholder. The installed action-to-editable samples were 36.68 ms on first open after Settings and 1.17–1.73 ms across five warm opens. These exclude global shortcut dispatch, process launch and real network time.
- The installed executable SHA-256 was `4df838ea87f5738d6e5b6de8d26abae0b6349a462b11d3d2c1f8c28864a187ee`. Its complete package matched the candidate, passed strict signature verification and launched normally. The prior 1.0.0 ZIP was expanded, compared recursively and signature-checked before replacement.
- No live public posting, physical microphone, permission changes, user-key signing, clean second Mac, login-item mutation, long-duration resource profile or notarization was tested. The release evidence covers this Mac. The simulated transport and speech tests cannot establish actual network speed or microphone behavior.
