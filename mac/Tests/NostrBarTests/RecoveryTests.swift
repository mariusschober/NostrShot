import AppKit
import Combine
import Security
import Testing
import os
@testable import NostrBar

private struct TestIdentity: IdentityStore {
    var status: OSStatus = errSecSuccess
    var value: Data? = Data(repeating: 3, count: 32)
    func get(_ account: String) throws -> Data? {
        guard status == errSecSuccess else { throw KeychainStore.KeychainError.unhandled(status) }
        return value
    }
    func set(_ data: Data, account: String) throws { throw KeychainStore.KeychainError.unhandled(errSecAuthFailed) }
    func remove(_ account: String) {}
}

private final class ReplyRelay: RelayTransport {
    let open: @Sendable () -> Void
    let history: OSAllocatedUnfairLock<[String]>
    let accept: Bool
    let channel = AsyncStream<Data>.makeStream()
    init(open: @escaping @Sendable () -> Void, history: OSAllocatedUnfairLock<[String]>, accept: Bool) {
        self.open = open
        self.history = history
        self.accept = accept
    }
    func start() { open() }
    func cancel() { channel.continuation.finish() }
    func send(_ message: String) async throws {
        history.withLock { $0.append(message) }
        let fields = try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [Any]
        guard let event = fields?[1] as? [String: Any], let id = event["id"] as? String else { throw CancellationError() }
        if event["content"] as? String == "first" { try await Task.sleep(for: .milliseconds(90)) }
        channel.continuation.yield(try JSONSerialization.data(withJSONObject: ["OK", id, accept, ""]))
    }
    func receive() async throws -> Data {
        for await data in channel.stream { return data }
        throw CancellationError()
    }
    func ping(completion: @escaping @Sendable (Bool) -> Void) { completion(true) }
}

@MainActor
@Suite(.serialized)
struct RecoveryTests {
    private let relay = URL(string: "wss://example.test/Case")!
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "notes.json")
    private let preferences = Preferences(defaults: PassingDefaults())
    private let history = OSAllocatedUnfairLock(initialState: [String]())

    private func service(accept: Bool, uploader: any ImageUploading = BlossomClient()) async -> AppServices {
        var prefs = preferences
        prefs.playSound = false
        prefs.relayURLs = [relay]
        let pool = RelayPool { [history] _, open, _ in ReplyRelay(open: open, history: history, accept: accept) }
        let services = AppServices(preferences: prefs, keyManager: KeyManager(keychain: TestIdentity()),
                                   relayPool: pool, file: file, uploader: uploader)
        await services.reloadAccount()
        return services
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let until = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    @Test func keyReadFailuresAndPreviewAreNonDestructive() async throws {
        for (status, account) in [(errSecAuthFailed, KeyManager.Account.denied), (errSecUserCanceled, .denied),
                                  (errSecInteractionNotAllowed, .locked), (errSecDecode, .unreadable)] {
            let manager = KeyManager(keychain: TestIdentity(status: status))
            #expect(await manager.loadStoredIdentity() == account)
        }
        let missing = KeyManager(keychain: TestIdentity(value: nil))
        #expect(await missing.loadStoredIdentity() == .missing)
        let damaged = KeyManager(keychain: TestIdentity(value: Data([1])))
        #expect(await damaged.loadStoredIdentity() == .unreadable)
        let manager = KeyManager(keychain: TestIdentity())
        let before = await manager.loadStoredIdentity()
        let input = String(repeating: "fa", count: 32)
        #expect(try await manager.preview(input).hasPrefix("npub1"))
        #expect(await manager.loadStoredIdentity() == before)
        await #expect(throws: KeyManager.ImportError.self) { try await manager.importKey(input) }
        #expect(await manager.loadStoredIdentity() == before)
    }

    @Test func migrationCrashRecoveryAndExplicitRetry() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var prefs = preferences
        prefs.draftText = "migrated"
        prefs.draftCursor = 3
        let first = await service(accept: false)
        #expect(first.notes.state.draft == "migrated")
        #expect(first.notes.state.cursor == 3)
        let event = try await first.keyManager.signNote(content: "migrated")
        let note = PendingNote(event: event, destinations: [relay])
        try first.notes.enqueue(note)
        #expect(prefs.draftText.isEmpty)
        #expect(throws: NoteStore.Failure.self) { try first.notes.enqueue(note) }
        let fresh = await service(accept: true)
        #expect(fresh.notes.state.draft.isEmpty)
        #expect(fresh.unconfirmed == [note])
        #expect(history.withLock { $0.isEmpty })
        #expect(!note.canResend(as: "other", relays: [relay]))
        #expect(!note.canResend(as: event.pubkey, relays: []))
        var changed = event
        changed.content = "other"
        #expect(!PendingNote(event: changed, destinations: [relay]).canResend(as: event.pubkey, relays: [relay]))
        fresh.setDestinations([])
        fresh.resend(note)
        #expect(fresh.sending.isEmpty)
        fresh.setDestinations([relay, URL(string: "wss://elsewhere.test")!])
        fresh.saveDraft("new", cursor: 1)
        fresh.resend(note)
        fresh.resend(note)
        try await waitFor { fresh.sending.isEmpty }
        #expect(history.withLock { $0 } == [NostrEventFactory.relayMessage(event)])
        #expect(fresh.receipt?.contains("1/1 accepted") == true)
        #expect(fresh.lastPublishedEvent == event)
        let recovered = NoteStore(file: file, legacy: prefs)
        #expect(recovered.state.pending.isEmpty)
        #expect(recovered.state.draft == "new")
        await first.relayPool.shutdownAll()
        await fresh.relayPool.shutdownAll()
    }

    @Test func protectsUnreadableFile() throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = Data("invalid".utf8)
        try damaged.write(to: file)
        let store = NoteStore(file: file, legacy: preferences)
        #expect(store.unreadable)
        #expect(throws: NoteStore.Failure.self) { try store.saveDraft("overwrite", cursor: 0) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func typingRefreshesPublishOnlyOnStateChangesAndSavesTheLatestDraft() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let services = await service(accept: true)
        let controller = ComposerController(services: services)
        let updates = OSAllocatedUnfairLock(initialState: 0)
        let subscription = controller.objectWillChange.sink { _ in updates.withLock { $0 += 1 } }
        defer { subscription.cancel() }

        controller.userTyped("  \n")
        #expect(!controller.hasBody)
        controller.userTyped("  ✈️")
        #expect(controller.hasBody)
        for length in 1...64 { controller.userTyped(String(repeating: "a", count: length)) }
        #expect(updates.withLock { $0 } == 1)
        try await waitFor { services.notes.state.draft == String(repeating: "a", count: 64) }
        controller.userTyped("  ")
        #expect(!controller.hasBody)
        controller.text = "Restored"
        controller.text = "Replacement"
        #expect(updates.withLock { $0 } == 4)
        controller.hide()
        #expect(services.notes.state.draft == "Replacement")
        await services.relayPool.shutdownAll()
    }

    @Test func reverseFailuresKeepNewestDraftAndMenuAccurate() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let services = await service(accept: false)
        let controller = ComposerController(services: services)
        services.setDestinations([])
        controller.text = "blocked"
        controller.publish()
        #expect(controller.text == "blocked")
        #expect(!services.signing)
        services.setDestinations([relay])
        for body in ["first", "second"] {
            controller.text = body
            controller.publish()
            try await waitFor { !services.signing }
            #expect(controller.text.isEmpty)
        }
        controller.text = "new thought"
        controller.flushDraftSave()
        try await waitFor { services.sending.isEmpty }
        #expect(services.unconfirmed.map(\.event.content) == ["first", "second"])
        #expect(controller.text == "new thought")
        #expect(services.outcomes.values.allSatisfy { $0 == "Rejected by all relays" })
        let menu = NSMenu()
        let bar = MenuBarController(services: services)
        bar.menuWillOpen(menu)
        #expect(menu.item(withTitle: "Copy Last Note Link")?.isEnabled == false)
        services.lastPublishedEvent = try #require(services.unconfirmed.first?.event)
        bar.menuWillOpen(menu)
        #expect(menu.item(withTitle: "Copy Last Note Link")?.isEnabled == true)
        services.discard(try #require(services.unconfirmed.first))
        #expect(services.unconfirmed.map(\.event.content) == ["second"])
        #expect(NoteStore(file: file, legacy: preferences).state.draft == "new thought")
        await services.relayPool.shutdownAll()
    }

    @Test func speechRetryAndDismissalNeverSendTheDraft() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let services = await service(accept: true)
        final class Probe {
            var attempts = 0
            var ends = 0
            var emit: (@MainActor (DictationController.Event) -> Void)?
        }
        let probe = Probe()
        let speech = DictationController(backend: .init(
            requestSpeech: { true },
            requestMicrophone: { probe.attempts += 1; return probe.attempts > 1 },
            capture: { callback in
                probe.emit = callback
                return { probe.ends += 1 }
            }
        ))
        let controller = ComposerController(services: services, dictation: speech)
        controller.text = "before after"
        controller.showOrFocus()
        controller.selectionChanged(NSRange(location: 7, length: 0))
        controller.startDictation()
        try await waitFor { !controller.isListening }
        guard case .speechError = controller.phase else { Issue.record("Expected speech error"); return }
        #expect(controller.text == "before after")
        controller.selectionChanged(NSRange(location: 7, length: 0))
        controller.startDictation()
        try await waitFor { speech.isListening }
        probe.emit?(.partial("middle "))
        #expect(controller.text == "before middle after")
        controller.hide()
        probe.emit?(.final("late"))
        #expect(probe.ends == 1)
        #expect(!controller.isListening)
        #expect(history.withLock { $0.isEmpty })
        #expect(services.notes.state.pending.isEmpty)
        #expect(services.notes.state.draft == "before middle after")
        controller.showOrFocus()
        try await waitFor { controller.editor?.string == "before middle after" }
        let historyManager = try #require(controller.editor?.undoManager)
        historyManager.undo()
        #expect(controller.text == "before after")
        historyManager.redo()
        #expect(controller.text == "before middle after")
        controller.hide()
        await services.relayPool.shutdownAll()
    }

    @Test func privateClipboardAndHiddenCapturePreserveTheDraft() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let services = await service(accept: true)
        let composer = ComposerController(services: services)
        composer.showOrFocus()
        defer { composer.hide() }
        try await waitFor { (composer.editor?.bounds.width ?? 0) > 0 }
        let editor = try #require(composer.editor)
        let clip = NSPasteboard.withUniqueName()
        defer { clip.releaseGlobally() }
        let sample = "Keep this 🧭\nAnd this"
        clip.setString(sample, forType: .string)
        #expect(editor.readSelection(from: clip, type: .string))
        #expect(composer.text == sample)
        editor.selectAll(nil)
        try #require(editor.selectedRange() == NSRange(location: 0, length: sample.utf16.count))
        clip.clearContents()
        #expect(editor.writeSelection(to: clip, types: editor.writablePasteboardTypes))
        #expect(clip.string(forType: .string) == sample)
        composer.hide()
        composer.showOrFocus(prefill: " + capture")
        #expect(composer.text == sample + " + capture")
        await services.relayPool.shutdownAll()
    }

    @Test func publishCommitsBeforeSendingAndConfirmsWithoutWaitingForRealRelays() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let services = await service(accept: true)
        let controller = ComposerController(services: services)
        controller.text = "timing sample"
        let start = ContinuousClock.now
        controller.publish()
        let afterCommit = NoteStore(file: file, legacy: preferences)
        #expect(afterCommit.state.draft == "timing sample")
        try await waitFor { services.lastPublishedEvent != nil }
        print("Publish to simulated acceptance, including observation interval:", start.duration(to: .now))
        #expect(controller.text.isEmpty)
        #expect(services.notes.state.pending.isEmpty)
        #expect(services.lastPublishedEvent?.content == "timing sample")
        #expect(history.withLock { $0.count } == 1)
        await services.relayPool.shutdownAll()
    }
}

private actor ImageHostFixture: ImageUploading {
    var requests: [(URL, String)] = []
    let fail: Bool
    init(fail: Bool = false) { self.fail = fail }

    func upload(_ image: ImageAttachment, file: URL, server: URL, author: String, keys: KeyManager,
                approval: Approval?) async throws -> UploadedImage {
        guard try Data(contentsOf: file).count == image.byteCount else { throw BlossomError.imageChanged }
        requests.append((server, image.sha256))
        if image.width == 80 { try await Task.sleep(for: .milliseconds(90)) }
        if fail { throw BlossomError.uploadRejected(413) }
        return UploadedImage(original: image, url: server.appending(path: image.sha256 + ".png"))
    }
}

extension RecoveryTests {
    @Test func imageOnlyAndCaptionedPostsSurviveConcurrentEditing() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let host = ImageHostFixture()
        let services = await service(accept: true, uploader: host)
        let custom = try #require(BlossomClient.serverURL("https://images.example.test:8443/media"))
        services.configureBlossom(custom)
        #expect(preferences.blossomServer == custom)
        let composer = ComposerController(services: services)
        let inputs = try [80, 120].map { ImageInput.data(try ImagePreparationTests().fixture(width: $0, height: 60, type: .png)) }
        composer.attach(inputs)
        composer.publish()
        #expect(services.uploading.isEmpty)
        try await waitFor { !composer.preparing }
        #expect(await host.requests.isEmpty)
        let items = composer.images
        try #require(items.count == 2)
        composer.publish()
        #expect(composer.images.isEmpty)
        #expect(services.imagePosts.count == 1)
        services.configureBlossom(BlossomClient.defaultServerURL)
        #expect(services.blossomServer == custom)
        composer.text = "a separate thought"
        composer.flushDraftSave()
        try await waitFor { services.uploading.isEmpty && services.sending.isEmpty }
        let first = try #require(services.lastPublishedEvent)
        let urls = items.map { custom.appending(path: $0.image.sha256 + ".png").absoluteString }
        #expect(first.content == urls.joined(separator: "\n"))
        #expect(first.tags.map { $0[1] } == urls.map { "url " + $0 })
        #expect(NostrEventFactory.internallyValid(first))
        #expect(services.notes.state.draft == "a separate thought")
        #expect(services.imagePosts.isEmpty)
        #expect(items.allSatisfy { !FileManager.default.fileExists(atPath: services.notes.files.file($0).path) })
        #expect(await host.requests.map { $0.0 } == [custom, custom])
        composer.attach([inputs[1]])
        try await waitFor { !composer.preparing }
        composer.publish()
        try await waitFor { services.uploading.isEmpty && services.sending.isEmpty }
        #expect(services.lastPublishedEvent?.content == "a separate thought\n\n" + urls[1])
        #expect(history.withLock { $0.count } == 2)
        await services.relayPool.shutdownAll()
    }

    @Test func uploadFailureRestoresOnlyOnRequestAndNeverSendsTextAlone() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let host = ImageHostFixture(fail: true)
        let services = await service(accept: false, uploader: host)
        let composer = ComposerController(services: services)
        composer.text = "my caption"
        let bytes = try ImagePreparationTests().fixture(width: 80, height: 60, type: .png)
        composer.attach([.data(bytes), .data(bytes)])
        try await waitFor { !composer.preparing }
        try #require(composer.images.count == 1)
        composer.publish()
        try await waitFor { services.uploading.isEmpty }
        let post = try #require(services.imagePosts.first)
        #expect(services.uploadFailures[post.id]?.contains("413") == true)
        #expect(history.withLock { $0.isEmpty })
        let restarted = await service(accept: true, uploader: host)
        #expect(restarted.imagePosts == [post])
        #expect(await host.requests.count == 1)
        let editor = ComposerController(services: restarted)
        editor.text = "newer"
        editor.recover(post, discard: false)
        #expect(editor.text == "newer")
        #expect(restarted.imagePosts.count == 1)
        editor.text = ""
        editor.recover(post, discard: false)
        #expect(editor.text == "my caption")
        #expect(editor.images == post.images)
        #expect(restarted.imagePosts.isEmpty)
        editor.hide()
        let image = try #require(post.images.first)
        editor.removeImage(image)
        #expect(!FileManager.default.fileExists(atPath: restarted.notes.files.file(image).path))
        #expect(await host.requests.count == 1)
        #expect(history.withLock { $0.isEmpty })
        await services.relayPool.shutdownAll()
        await restarted.relayPool.shutdownAll()
    }

    @Test func oldDraftAndImageFilesRoundTripWithoutOriginals() async throws {
        _ = NSApplication.shared
        let folder = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"draft":"prior text","cursor":3,"pending":[]}"#.utf8).write(to: file)
        let host = ImageHostFixture()
        let services = await service(accept: true, uploader: host)
        let composer = ComposerController(services: services)
        #expect(composer.text == "prior text")
        let original = folder.appending(path: "source.png")
        try ImagePreparationTests().fixture(width: 100, height: 60, type: .png).write(to: original)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([original as NSURL])
        composer.attach(ImageIntake.inputs(board))
        try await waitFor { !composer.preparing }
        try FileManager.default.removeItem(at: original)
        let draft = NoteStore(file: file, legacy: preferences)
        let item = try #require(draft.state.images?.first)
        #expect(draft.state.draft == "prior text")
        #expect(try Data(contentsOf: draft.files.file(item)).count == item.image.byteCount)
        #expect(NSImage(contentsOf: draft.files.preview(item)) != nil)
        #expect(await host.requests.isEmpty)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("source.png"))
        await services.relayPool.shutdownAll()
    }

    @Test func relayRetryDoesNotUploadAgain() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let host = ImageHostFixture()
        let services = await service(accept: false, uploader: host)
        let composer = ComposerController(services: services)
        composer.attach([.data(try ImagePreparationTests().fixture(width: 34, height: 60, type: .png))])
        try await waitFor { !composer.preparing }
        composer.publish()
        try await waitFor { services.uploading.isEmpty && services.sending.isEmpty }
        let failed = try #require(services.unconfirmed.first)
        let retry = await service(accept: true, uploader: host)
        retry.resend(failed)
        try await waitFor { retry.sending.isEmpty }
        #expect(retry.lastPublishedEvent == failed.event)
        #expect(await host.requests.count == 1)
        #expect(history.withLock { $0.count } == 2)
        await services.relayPool.shutdownAll()
        await retry.relayPool.shutdownAll()
    }
}
