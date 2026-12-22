import Foundation

/// A random local name keeps cleanup independent of duplicate uploads or drafts.
/// Filenames, original paths and EXIF never enter the note store.
struct LocalImage: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let image: ImageAttachment
}

struct ImagePost: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let caption: String
    let images: [LocalImage]
    let author: String
    let server: URL
    let destinations: [URL]
    let created: Date
}

struct ImageFiles: Sendable {
    let folder: URL

    func file(_ item: LocalImage) -> URL {
        folder.appending(path: item.id.uuidString + ".blob")
    }

    func preview(_ item: LocalImage) -> URL {
        folder.appending(path: item.id.uuidString + ".thumb")
    }

    func store(_ prepared: PreparedImage) throws -> LocalImage {
        let local = LocalImage(id: UUID(), image: prepared.attachment)
        do {
            try PrivateFile.write(prepared.data, to: file(local))
            try PrivateFile.write(prepared.thumbnail, to: preview(local))
            return local
        } catch {
            remove([local])
            throw error
        }
    }

    func remove(_ items: [LocalImage]) {
        for item in items {
            try? FileManager.default.removeItem(at: file(item))
            try? FileManager.default.removeItem(at: preview(item))
        }
    }

    // Only delete app-created names from the private attachment directory.
    // Called at startup after successfully loading the journal, before imports.
    func cleanOrphans(keeping ids: Set<UUID>) {
        guard let paths = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return }
        for path in paths where ["blob", "thumb"].contains(path.pathExtension) {
            guard let id = UUID(uuidString: path.deletingPathExtension().lastPathComponent), !ids.contains(id) else { continue }
            try? FileManager.default.removeItem(at: path)
        }
    }
}
