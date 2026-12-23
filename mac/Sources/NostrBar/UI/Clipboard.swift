import AppKit

@MainActor
enum Clipboard {
    /// Clipboard managers that follow nspasteboard.org skip items marked like this.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Copies a private key for a password manager. It stays on this Mac, is
    /// hidden from clipboard histories and disappears after a minute.
    static func copySecret(_ text: String, for lifetime: Duration = .seconds(60), on board: NSPasteboard = .general) {
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
        board.setString("", forType: concealed)
        let copy = board.changeCount
        Task {
            try? await Task.sleep(for: lifetime)
            clear(ifStill: copy, on: board)
        }
    }

    /// Empties the clipboard unless something else was copied since. Never reads it.
    static func clear(ifStill copy: Int?, on board: NSPasteboard = .general) {
        guard let copy, board.changeCount == copy else { return }
        board.clearContents()
    }
}
