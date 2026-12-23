import Foundation
import Combine

@MainActor
final class AppServices: ObservableObject {
    var preferences: Preferences
    let keyManager: KeyManager
    let relayPool: RelayPool
    let relayLights = RelayLights()
    let networkMonitor = NetworkMonitor()
    let notes: NoteStore
    let uploader: any ImageUploading
    @Published var blossomServer: URL?
    @Published var imagePosts: [ImagePost]
    @Published var uploading: Set<UUID> = [] { didSet { updateRelays() } }
    var uploadFailures: [UUID: String] = [:]
    var changingIdentityBlocked: Bool { signing || !sending.isEmpty || !uploading.isEmpty }
    @Published var account: KeyManager.Account = .loading
    @Published private(set) var protection: KeyProtection?
    @Published private(set) var readableCopyRemains = false
    /// False when this Mac can't open the key, for example after a move from another Mac.
    @Published private(set) var keyOpens = true
    @Published var replacingKey = false
    @Published var relays: [URL]
    @Published var sending = Set<String>() { didSet { updateRelays() } }
    @Published var signing = false
    @Published var recoveryError: String?
    @Published var unconfirmed: [PendingNote]
    var openSettings: ((SettingsTab) -> Void)?
    var onStatusChanged: (() -> Void)?
    /// A post left the composer, or the person tried one again.
    var onFlight: ((Flight) -> Void)?
    var lastPublishedEvent: NostrEvent?
    private(set) var receipt: String?
    var outcomes: [String: String] = [:]
    func resetReceipt() {
        lastPublishedEvent = nil
        receipt = nil
        latestAccepted = nil
    }

    private var latestAccepted: String?
    private var reconciliation: Task<Void, Never>?

    init(preferences: Preferences = Preferences(), keyManager: KeyManager = KeyManager(),
         relayPool: RelayPool = RelayPool(resting: true), file: URL? = NoteStore.defaultURL,
         uploader: any ImageUploading = BlossomClient(), relayGrace: Duration = .seconds(45)) {
        self.preferences = preferences
        self.keyManager = keyManager
        self.relayPool = relayPool
        self.relayGrace = relayGrace
        notes = NoteStore(file: file, legacy: preferences)
        self.uploader = uploader
        blossomServer = preferences.blossomServer
        imagePosts = notes.state.uploads ?? []
        unconfirmed = notes.state.pending
        relays = preferences.relayURLs
        if notes.unreadable { recoveryError = "Can’t read saved notes. Original file preserved." }
        relayLights.follow(relayPool)
    }

    func reloadAccount() async {
        // An account that is already on screen stays there. Settings would otherwise collapse for a moment.
        if account.publicKey == nil { account = .loading }
        account = await keyManager.loadStoredIdentity()
        await refreshProtection()
        reconcile()
        onStatusChanged?()
    }

    func refreshProtection() async {
        protection = await keyManager.protection
        readableCopyRemains = await keyManager.readableCopyRemains
        keyOpens = await keyManager.opensHere
    }

    func reconcile() {
        let previous = reconciliation
        let urls = account.publicKey == nil ? [] : relays
        reconciliation = Task { [relayPool] in
            await previous?.value
            await relayPool.setRelays(urls)
        }
    }

    func setDestinations(_ urls: [URL]) {
        preferences.relayURLs = urls
        relays = preferences.relayURLs
        reconcile()
        onStatusChanged?()
    }

    // MARK: - Relays on demand

    /// Relays stay open while one of these is on screen or a post is on its way.
    enum RelayUse { case composer, settings }

    private let relayGrace: Duration
    private var relayUses = Set<RelayUse>()
    private var relaysNeeded = false
    private var restTask: Task<Void, Never>?

    func useRelays(for use: RelayUse, _ active: Bool) {
        if active { relayUses.insert(use) } else { relayUses.remove(use) }
        updateRelays()
    }

    /// Opening a relay takes a moment, so it starts with the composer, long
    /// before the first word is finished. A little later than the last use, all
    /// connections close and the app does nothing at all.
    private func updateRelays() {
        let needed = !relayUses.isEmpty || !sending.isEmpty || !uploading.isEmpty
        guard needed != relaysNeeded else { return }
        relaysNeeded = needed
        restTask?.cancel()
        let ready = reconciliation
        restTask = Task { [relayPool, relayGrace] in
            if needed {
                await ready?.value
                guard !Task.isCancelled else { return }
                await relayPool.wake()
            } else {
                try? await Task.sleep(for: relayGrace)
                guard !Task.isCancelled else { return }
                await relayPool.rest()
            }
        }
    }

    // MARK: - Drafts

    func saveDraft(_ text: String, cursor: Int) {
        do {
            try notes.saveDraft(text, cursor: cursor)
            if recoveryError != nil { recoveryError = nil; onStatusChanged?() }
        } catch {
            recoveryError = "Draft couldn’t be saved. Copy it before quitting."
            onStatusChanged?()
        }
    }

    // MARK: - Delivery

    func discard(_ note: PendingNote) {
        guard !sending.contains(note.id) else { return }
        remove(note)
    }

    private func remove(_ note: PendingNote) {
        do {
            try notes.remove(note.id)
            unconfirmed = notes.state.pending
            outcomes[note.id] = nil
        } catch {
            recoveryError = "Couldn’t update saved notes. Check disk access."
        }
        onStatusChanged?()
    }

    /// A post is waiting for the person, not for a relay.
    var hasUnsent: Bool {
        unconfirmed.contains { !sending.contains($0.id) } || imagePosts.contains { !uploading.contains($0.id) }
    }

    func canResend(_ note: PendingNote) -> Bool {
        unconfirmed.contains(note) && !replacingKey && outcomes[note.id] != "Accepted"
            && note.canResend(as: account.publicKey, relays: relays)
    }

    func resend(_ note: PendingNote) {
        guard canResend(note) else { return }
        deliver(note)
    }

    func deliver(_ note: PendingNote, flight started: Flight? = nil) {
        guard sending.insert(note.id).inserted else { return }
        unconfirmed = notes.state.pending
        outcomes[note.id] = nil
        let flight = started ?? Flight(relays: note.destinations)
        flight.send(note)
        if started == nil { onFlight?(flight) }
        onStatusChanged?()
        Task { [self] in
            await reconciliation?.value
            guard note.event.pubkey == account.publicKey, !replacingKey,
                  Set(note.destinations).isSubset(of: Set(relays)), networkMonitor.isSatisfied else {
                finishFailure(note, message: networkMonitor.isSatisfied ? "Not sent" : "You’re offline", flight: flight)
                return
            }
            let progress = await relayPool.publish(note.event, to: note.destinations, onResult: { url, result in
                Task { @MainActor in flight.answer(from: url, result) }
            }) { [weak self] update in
                Task { @MainActor in
                    self?.report(note, progress: update, flight: flight)
                }
            }
            report(note, progress: progress, flight: flight)
            if progress.accepted == 0 {
                finishFailure(note, message: progress.rejected == progress.total
                              ? "Rejected by all relays" : "Delivery unconfirmed", flight: flight)
            } else {
                sending.remove(note.id)
                onStatusChanged?()
            }
        }
    }

    private func report(_ note: PendingNote, progress: DeliveryProgress, flight: Flight) {
        guard sending.contains(note.id), progress.accepted > 0 else { return }
        if unconfirmed.contains(note), outcomes[note.id] != "Accepted" {
            latestAccepted = note.id
            lastPublishedEvent = note.event
            remove(note)
            if unconfirmed.contains(note) { outcomes[note.id] = "Accepted" }
            flight.stage = .posted
            AppSound.play(.success, enabled: preferences.playSound)
        }
        if latestAccepted == note.id {
            receipt = "\(note.author.prefix(10))…\(note.author.suffix(4)) · \(progress.accepted)/\(progress.total) accepted"
        }
    }

    private func finishFailure(_ note: PendingNote, message: String, flight: Flight) {
        sending.remove(note.id)
        outcomes[note.id] = message
        flight.stage = .failed(message)
        AppSound.play(.failure, enabled: preferences.playSound)
        onStatusChanged?()
    }
}
