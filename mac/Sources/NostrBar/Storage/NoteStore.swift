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
/// never replayed on startup. Image bytes stay out of frequent draft writes.
@MainActor
final class NoteStore {
    struct State: Codable, Equatable {
        var draft = ""
        var cursor = 0
        var pending: [PendingNote] = []
        // Optional for compatibility with the original 1.1 draft format.
        var images: [LocalImage]?
        var uploads: [ImagePost]?
    }

    enum Failure: Error { case unreadable, duplicate }
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: AppConstants.bundleIdentifier)
            .appending(path: "notes-v1.json")
    }

    let files: ImageFiles
    private let file: URL?
    private var legacy: Preferences?
    private(set) var state: State
    private(set) var unreadable = false

    init(file: URL?, legacy: Preferences) {
        self.file = file
        let root = file?.deletingLastPathComponent() ?? URL.temporaryDirectory.appending(path: UUID().uuidString)
        files = ImageFiles(folder: root.appending(path: "Images"))
        self.legacy = file == nil ? nil : legacy
        state = State(draft: legacy.draftText, cursor: legacy.draftCursor)
        guard let file else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
            self.legacy = nil
            let referenced = (state.images ?? []) + (state.uploads ?? []).flatMap(\.images)
            files.cleanOrphans(keeping: Set(referenced.map(\.id)))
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

    func setImages(_ images: [LocalImage]) throws {
        var next = state
        next.images = images.isEmpty ? nil : images
        try commit(next)
    }

    func stage(_ post: ImagePost) throws {
        guard !post.images.isEmpty, state.images == post.images else { throw Failure.unreadable }
        var next = state
        next.images = nil
        next.draft = ""
        next.cursor = 0
        next.uploads = (next.uploads ?? []) + [post]
        try commit(next)
    }

    // Convert an upload into the ordinary signed outbox in one transaction.
    // Never touch the next draft the user may already be writing.
    func finish(_ post: ImagePost, signed: PendingNote? = nil, restore: Bool = false) throws {
        guard state.uploads?.contains(post) == true else { throw Failure.unreadable }
        var next = state
        if let signed {
            guard !state.pending.contains(where: { $0.id == signed.id }) else { throw Failure.duplicate }
            next.pending.append(signed)
        } else if restore {
            guard next.draft.isEmpty, next.images == nil else { throw Failure.duplicate }
            next.draft = post.caption
            next.cursor = post.caption.utf16.count
            next.images = post.images
        }
        next.uploads?.removeAll { $0.id == post.id }
        try commit(next)
        if !restore { files.remove(post.images) }
    }

    func enqueue(_ note: PendingNote) throws {
        guard state.images == nil else { throw Failure.unreadable }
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
