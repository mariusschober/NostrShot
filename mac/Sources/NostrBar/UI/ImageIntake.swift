import AppKit
import UniformTypeIdentifiers

@MainActor
enum ImageIntake {
    static let types: [UTType] = [.png, .jpeg, .heic, .heif, .tiff]
    static let pasteTypes: [NSPasteboard.PasteboardType] = [
        .png, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier),
        .init(UTType.heif.identifier), .tiff
    ]

    static func canRead(_ board: NSPasteboard) -> Bool {
        board.availableType(from: [.fileURL] + pasteTypes) != nil
    }

    /// Prefer file URLs from Finder over the tiny icon representation it may
    /// also offer. A copied link is ordinary text, never an implicit download.
    static func inputs(_ board: NSPasteboard) -> [ImageInput] {
        if board.availableType(from: [.fileURL]) != nil {
            let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            return urls.map(ImageInput.file)
        }
        guard let format = board.availableType(from: pasteTypes),
              let data = board.data(forType: format) else { return [] }
        return [.data(data)]
    }
}
