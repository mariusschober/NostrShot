import Foundation

/// Drafts, unsent notes and attached images are readable by this account only.
enum PrivateFile {
    static func write(_ data: Data, to file: URL) throws {
        try makeFolder(file.deletingLastPathComponent())
        try data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static func makeFolder(_ folder: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: folder.path) { return }
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Closes files and folders that an earlier version left open to other accounts.
    static func restrict(_ items: [URL], permissions: Int) {
        for item in items {
            guard let current = try? FileManager.default.attributesOfItem(atPath: item.path)[.posixPermissions] as? Int,
                  current & 0o077 != 0 else { continue }
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: item.path)
        }
    }
}
