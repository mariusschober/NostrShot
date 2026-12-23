import AppKit
import os
import Testing

@testable import NostrBar

/// Accepts every note at once.
private final class AcceptingRelay: RelayTransport {
    private let open: @Sendable () -> Void
    private let posts: OSAllocatedUnfairLock<[String]>
    private let answers = AsyncStream<Data>.makeStream()

    init(open: @escaping @Sendable () -> Void, posts: OSAllocatedUnfairLock<[String]>) {
        self.open = open
        self.posts = posts
    }

    func start() { open() }
    func cancel() { answers.continuation.finish() }
    func ping(completion: @escaping @Sendable (Bool) -> Void) { completion(true) }
    func send(_ message: String) async throws {
        posts.withLock { $0.append(message) }
        let fields = try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [Any]
        guard let event = fields?.last as? [String: Any], let id = event["id"] as? String else { throw CancellationError() }
        answers.continuation.yield(try JSONSerialization.data(withJSONObject: ["OK", id, true, ""]))
    }
    func receive() async throws -> Data {
        for await data in answers.stream { return data }
        throw CancellationError()
    }
}

/// The real composer with a throwaway key and relays in memory. Its pane opens directly above
/// the desktop, behind every other window, and never takes the keyboard.
@MainActor
@Suite(.serialized)
struct ComposerTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var file: URL { folder.appending(path: "notes.json") }
    private let key = Data(repeating: 11, count: 32)
    private let relay = URL(string: "wss://example.test")!
    private let lock = TestLock()
    private let posts = OSAllocatedUnfairLock(initialState: [String]())

    init() { _ = NSApplication.shared }

    private func makeServices(asking: Bool = false, resting: Bool = false,
                              grace: Duration = .seconds(45)) async throws -> AppServices {
        var preferences = Preferences(defaults: PassingDefaults())
        preferences.playSound = false
        preferences.relayURLs = [relay]
        let manager = KeyManager(keychain: MemoryKeychain(), lock: lock)
        try await manager.importKey(hexEncode(key))
        if asking { try await manager.setAsksPerson(true) }
        let pool = RelayPool(resting: resting) { [posts] _, open, _ in AcceptingRelay(open: open, posts: posts) }
        let services = AppServices(preferences: preferences, keyManager: manager, relayPool: pool, file: file, relayGrace: grace)
        await services.reloadAccount()
        return services
    }

    private func waitFor(_ condition: () async -> Bool) async throws {
        let until = ContinuousClock.now + .seconds(2)
        while await !condition(), ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await condition())
    }

    private func finish(_ services: AppServices) async {
        await services.relayPool.shutdownAll()
        try? FileManager.default.removeItem(at: folder)
    }

    private var savedFile: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    // MARK: The pane

    @Test func theFirstLineStaysOnTopWhileThePaneGrowsAndShrinks() async throws {
        let services = try await makeServices()
        let composer = ComposerController(services: services)
        composer.panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        composer.panel.orderFrontRegardless()
        defer { composer.hide() }
        try await waitFor { (composer.editor?.bounds.height ?? 0) > 0 }
        let editor = try #require(composer.editor), scroll = try #require(editor.enclosingScrollView)
        let compact = AppConstants.composerSize.height

        for (text, isTall) in [("Short", false), (Array(repeating: "line", count: 9).joined(separator: "\n"), true),
                               ("Short again", false), ("", false), (Array(repeating: "line", count: 60).joined(separator: "\n"), true),
                               ("One line", false)] {
            composer.text = text
            try await waitFor { editor.string == text && (composer.panel.frame.height > compact) == isTall }
            try await Task.sleep(for: .milliseconds(60))
            #expect(scroll.contentView.bounds.minY >= 0)
            if composer.panel.frame.height < ComposerGeometry.maximumHeight {
                #expect(scroll.contentView.bounds.minY == 0, "\(text.prefix(12))")
                #expect(editor.frame.height == scroll.contentSize.height, "Nothing to scroll: \(text.prefix(12))")
            }
            #expect(editor.textContainerOrigin.y == ComposerGeometry.textTop)
        }
        await finish(services)
    }

    @Test func inkIsBlackOrWhiteUnderEveryAppearance() throws {
        for (name, isLight) in [(NSAppearance.Name.aqua, true), (.vibrantLight, true), (.darkAqua, false), (.vibrantDark, false)] {
            var white: CGFloat = 0.5
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                white = ShotStyle.ink.usingColorSpace(.deviceGray)?.whiteComponent ?? 0.5
            }
            #expect(isLight ? white < 0.15 : white > 0.95, "\(name.rawValue): \(white)")
        }
    }

    @Test func aKeyIsShownWholeAndWithoutHyphens() throws {
        let nsec = try Keys.nsec(from: key)
        let lines = KeyText.lines(nsec).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.joined() == nsec)
        #expect(!KeyText.lines(nsec).contains("-"))
    }

    // MARK: Private keys

    @Test func aPastedKeyNeverReachesTheDiskOrARelay() async throws {
        let services = try await makeServices()
        let composer = ComposerController(services: services)
        let nsec = try Keys.nsec(from: key)
        for secret in [nsec, nsec.uppercased(), hexEncode(key)] {
            composer.userTyped("My notes " + secret + " end")
            composer.flushDraftSave()
            #expect(composer.phase == .keyInText)
            #expect(services.notes.state.draft == "My notes  end")
            #expect(!savedFile.localizedCaseInsensitiveContains(secret))

            composer.publish()
            #expect(composer.phase == .keyInText)
            #expect(composer.text.contains(secret))
            #expect(!services.signing && services.notes.state.pending.isEmpty)

            composer.removeKeyFromText()
            #expect(composer.phase == .idle)
            #expect(composer.text == "My notes  end")
            #expect(composer.panel.undoManager?.canUndo != true)
        }
        #expect(posts.withLock { $0.isEmpty })

        // The rest of the draft can be posted as usual.
        composer.publish()
        try await waitFor { services.lastPublishedEvent != nil }
        #expect(services.lastPublishedEvent?.content == "My notes  end")
        await finish(services)
    }

    @Test func removingTheKeyByHandAlsoClearsTheWarning() async throws {
        let services = try await makeServices()
        let composer = ComposerController(services: services)
        composer.userTyped(try Keys.nsec(from: key))
        composer.flushDraftSave()
        #expect(composer.phase == .keyInText)
        composer.userTyped("clean")
        composer.flushDraftSave()
        #expect(composer.phase == .idle)
        #expect(services.notes.state.draft == "clean")
        await finish(services)
    }

    @Test func askingComesBeforeEveryPostAndANoKeepsTheDraft() async throws {
        let services = try await makeServices(asking: true)
        let composer = ComposerController(services: services)
        let asked = lock.questions.count
        lock.set(declines: true)
        composer.text = "Ask me first"
        composer.publish()
        try await waitFor { !services.signing }
        #expect(composer.phase == .message("Not posted. Your draft is still here."))
        #expect(composer.text == "Ask me first")
        #expect(posts.withLock { $0.isEmpty })
        #expect(services.notes.state.pending.isEmpty)

        lock.set()
        composer.publish()
        try await waitFor { services.lastPublishedEvent != nil }
        #expect(composer.text.isEmpty)
        #expect(posts.withLock { $0.count } == 1)
        #expect(lock.questions.count == asked + 2)
        await finish(services)
    }

    @Test func aKeyThatDoesNotOpenIsExplainedAndTheDraftStays() async throws {
        let services = try await makeServices()
        let composer = ComposerController(services: services)
        lock.set(refuses: true)
        composer.text = "From a new Mac"
        composer.publish()
        try await waitFor { !services.keyOpens && !services.signing }
        #expect(composer.phase == .message("Your key didn’t open. Your draft is still here."))
        #expect(composer.text == "From a new Mac")
        #expect(posts.withLock { $0.isEmpty })

        lock.set()
        composer.publish()
        try await waitFor { services.lastPublishedEvent != nil }
        #expect(services.keyOpens)
        #expect(posts.withLock { $0.count } == 1)
        await finish(services)
    }

    @Test func onlyThisAccountCanReadDraftsAndImages() async throws {
        let services = try await makeServices()
        let composer = ComposerController(services: services)
        composer.text = "private thought"
        composer.attach([.data(try ImagePreparationTests().fixture(width: 40, height: 30, type: .png))])
        try await waitFor { !composer.preparing && composer.images.count == 1 }
        composer.flushDraftSave()
        func permissions(_ item: URL) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: item.path)[.posixPermissions] as? Int
        }
        let image = try #require(composer.images.first), files = services.notes.files
        for item in [file, files.file(image), files.preview(image)] { #expect(try permissions(item) == 0o600) }
        for item in [folder, files.folder] { #expect(try permissions(item) == 0o700) }

        // Files from an earlier version are closed at the next launch.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        #expect(NoteStore(file: file, legacy: services.preferences).state.draft == "private thought")
        #expect(try permissions(file) == 0o600)
        #expect(try permissions(folder) == 0o700)
        await finish(services)
    }

    // MARK: Relays

    @Test func relaysConnectForTheComposerAndLeaveAfterwards() async throws {
        let services = try await makeServices(resting: true, grace: .milliseconds(80))
        func state() async -> RelayState? { await services.relayPool.statusSnapshot().first?.state }
        try await Task.sleep(for: .milliseconds(60))
        #expect(await state() == .disconnected)

        services.useRelays(for: .composer, true)
        try await waitFor { await state() == .connected }
        try await waitFor { services.relayLights.levels(for: [relay]) == [1] }

        // Reopening within the grace period keeps the connection.
        services.useRelays(for: .composer, false)
        try await Task.sleep(for: .milliseconds(30))
        services.useRelays(for: .composer, true)
        try await Task.sleep(for: .milliseconds(120))
        #expect(await state() == .connected)

        services.useRelays(for: .composer, false)
        try await waitFor { await state() == .disconnected }
        try await waitFor { services.relayLights.levels(for: [relay]) == [0] }
        await finish(services)
    }

    @Test func aFlightShowsEachRelaysAnswer() {
        let relays = ["wss://one.test", "wss://two.test/Inbox", "wss://three.test"].compactMap(URL.init(string:))
        let flight = Flight(relays: relays)
        #expect(flight.levels == [0, 0, 0])
        flight.answer(from: relays[1], .accepted(""))
        flight.answer(from: relays[0], .rejected("blocked"))
        #expect(flight.levels == [0, 1, 0])
        #expect(!flight.isSettled)
        flight.answer(from: URL(string: "wss://stranger.test")!, .accepted(""))
        #expect(flight.accepted == 1)
        flight.answer(from: relays[2], .unreachable)
        #expect(flight.isSettled)
        #expect(flight.lights == [.refused, .accepted, .silent])
        flight.stage = .posted
        #expect(flight.summary == "1 of 3 relays")
    }

    @Test func manyRelaysShareTwelveLights() {
        #expect(RelayLights.share([1, 0, 1]) == [1, 0, 1])
        let many = RelayLights.share((0..<24).map { $0.isMultiple(of: 2) ? 1 : 0 })
        #expect(many == Array(repeating: 0.5, count: 12))
        #expect(RelayLights.share(Array(repeating: 1, count: 31)) == Array(repeating: 1, count: 12))
    }
}
