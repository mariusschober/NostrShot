import Foundation
import Combine

@MainActor
final class AppServices: ObservableObject {
    var preferences: Preferences
    let keyManager: KeyManager
    let relayPool: RelayPool
    let networkMonitor = NetworkMonitor()
    let notes: NoteStore
    let uploader: any ImageUploading
    @Published var blossomServer: URL?
    @Published var imagePosts: [ImagePost]
    @Published var uploading: Set<UUID> = []
    var uploadFailures: [UUID: String] = [:]
    var changingIdentityBlocked: Bool { signing || !sending.isEmpty || !uploading.isEmpty }
    @Published var account: KeyManager.Account = .loading
    @Published var replacingKey = false
    @Published var relays: [URL]
    @Published var sending = Set<String>()
    @Published var signing = false
    @Published var recoveryError: String?
    @Published var unconfirmed: [PendingNote]
    var openSettings: (() -> Void)?
    var onStatusChanged: (() -> Void)?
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
         relayPool: RelayPool = RelayPool(), file: URL? = NoteStore.defaultURL,
         uploader: any ImageUploading = BlossomClient()) {
        self.preferences = preferences
        self.keyManager = keyManager
        self.relayPool = relayPool
        notes = NoteStore(file: file, legacy: preferences)
        self.uploader = uploader
        blossomServer = preferences.blossomServer
        imagePosts = notes.state.uploads ?? []
        unconfirmed = notes.state.pending
        relays = preferences.relayURLs
        if notes.unreadable { recoveryError = "Can’t read saved notes. Original file preserved." }
    }

    func reloadAccount() async {
        account = .loading
        account = await keyManager.loadStoredIdentity()
        reconcile()
        onStatusChanged?()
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

    func saveDraft(_ text: String, cursor: Int) {
        do {
            try notes.saveDraft(text, cursor: cursor)
            if recoveryError != nil { recoveryError = nil; onStatusChanged?() }
        } catch {
            recoveryError = "Draft couldn’t be saved. Copy it before quitting."
            onStatusChanged?()
        }
    }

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

    func resend(_ note: PendingNote) {
        guard unconfirmed.contains(note), !replacingKey, outcomes[note.id] != "Accepted",
              note.canResend(as: account.publicKey, relays: relays) else { return }
        deliver(note)
    }

    func deliver(_ note: PendingNote) {
        guard sending.insert(note.id).inserted else { return }
        unconfirmed = notes.state.pending
        outcomes[note.id] = nil
        onStatusChanged?()
        Task { [self] in
            await reconciliation?.value
            guard note.event.pubkey == account.publicKey, !replacingKey,
                  Set(note.destinations).isSubset(of: Set(relays)), networkMonitor.isSatisfied else {
                finishFailure(note, message: "Not sent")
                return
            }
            let progress = await relayPool.publish(note.event, to: note.destinations) { [weak self] update in
                Task { @MainActor in
                    self?.report(note, progress: update)
                }
            }
            report(note, progress: progress)
            if progress.accepted == 0 {
                finishFailure(note, message: progress.rejected == progress.total
                              ? "Rejected by all relays" : "Delivery unconfirmed")
            } else {
                sending.remove(note.id)
                onStatusChanged?()
            }
        }
    }

    private func report(_ note: PendingNote, progress: DeliveryProgress) {
        guard sending.contains(note.id), progress.accepted > 0 else { return }
        if unconfirmed.contains(note), outcomes[note.id] != "Accepted" {
            latestAccepted = note.id
            lastPublishedEvent = note.event
            remove(note)
            if unconfirmed.contains(note) { outcomes[note.id] = "Accepted" }
            AppSound.play(.success, enabled: preferences.playSound)
        }
        if latestAccepted == note.id {
            receipt = "\(note.author.prefix(10))…\(note.author.suffix(4)) · \(progress.accepted)/\(progress.total) accepted"
        }
    }

    private func finishFailure(_ note: PendingNote, message: String) {
        sending.remove(note.id)
        outcomes[note.id] = message
        AppSound.play(.failure, enabled: preferences.playSound)
        onStatusChanged?()
    }
}
