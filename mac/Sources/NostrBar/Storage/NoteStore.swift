import Foundation

struct PendingNote: Codable, Equatable, Identifiable {
    let event: NostrEvent
    let destinations: [URL]
    var id: String { event.id }
    var author: String {
        guard let data = Data(hexString: event.pubkey) else { return event.pubkey }
        return (try? Bech32.encode(hrp: "npub", data: Array(data))) ?? event.pubkey
    }

    func canResend(as key: String?, relays: [URL]) -> Bool {
        key == event.pubkey && !destinations.isEmpty &&
        Set(destinations).isSubset(of: Set(relays)) && event.kind == 1 &&
        NostrEventFactory.internallyValid(event)
    }
}

/// One atomic replacement moves a draft into recovery. An unconfirmed event is
/// never replayed on startup. Only signed public events and draft text live here.
@MainActor
final class NoteStore {
    struct State: Codable, Equatable {
        var draft = ""
        var cursor = 0
        var pending: [PendingNote] = []
    }

    enum Failure: Error { case unreadable, duplicate }
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: AppConstants.bundleIdentifier)
            .appending(path: "notes-v1.json")
    }

    private let file: URL?
    private var legacy: Preferences?
    private(set) var state: State
    private(set) var unreadable = false

    init(file: URL?, legacy: Preferences) {
        self.file = file
        self.legacy = file == nil ? nil : legacy
        state = State(draft: legacy.draftText, cursor: legacy.draftCursor)
        guard let file else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            self.legacy = nil
        } catch CocoaError.fileReadNoSuchFile {
            // Migrate on the first successful write, preserving the old draft until then.
        } catch {
            unreadable = true
        }
    }

    func saveDraft(_ text: String, cursor: Int) throws {
        var next = state
        next.draft = text
        next.cursor = max(0, min(cursor, text.utf16.count))
        try commit(next)
    }

    func enqueue(_ note: PendingNote) throws {
        guard !state.pending.contains(where: { $0.id == note.id }) else { throw Failure.duplicate }
        var next = state
        next.pending.append(note)
        next.draft = ""
        next.cursor = 0
        try commit(next)
    }

    func remove(_ id: String) throws {
        var next = state
        next.pending.removeAll { $0.id == id }
        try commit(next)
    }

    private func commit(_ next: State) throws {
        guard !unreadable else { throw Failure.unreadable }
        guard next != state else { return }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        }
        state = next
        legacy?.clearDraft()
        legacy = nil
    }
}
