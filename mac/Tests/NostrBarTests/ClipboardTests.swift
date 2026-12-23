import AppKit
import Testing
@testable import NostrBar

/// These use a clipboard of their own. The one you copy with stays untouched.
@MainActor
@Suite(.serialized) struct ClipboardTests {
    private let board = NSPasteboard(name: .init("nostrshot.tests.\(UUID().uuidString)"))
    private let secret = "nsec1" + String(repeating: "q", count: 58)

    private func cleared(within limit: Duration = .seconds(5)) async -> Bool {
        let end = ContinuousClock.now + limit
        while board.string(forType: .string) != nil, .now < end { try? await Task.sleep(for: .milliseconds(10)) }
        return board.string(forType: .string) == nil
    }

    @Test func aCopiedKeyIsMarkedAsSecretAndExpires() async {
        defer { board.releaseGlobally() }
        Clipboard.copySecret(secret, for: .milliseconds(80), on: board)
        #expect(board.string(forType: .string) == secret)
        #expect(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
        #expect(await cleared())
    }

    @Test func whatYouCopyLaterStays() async {
        defer { board.releaseGlobally() }
        Clipboard.copySecret(secret, for: .milliseconds(80), on: board)
        board.clearContents()
        board.setString("A new thought", forType: .string)
        #expect(await !cleared(within: .milliseconds(400)))
        #expect(board.string(forType: .string) == "A new thought")
    }

    @Test func anImportedKeyLeavesTheClipboardOnlyIfItIsStillThere() {
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString(secret, forType: .string)
        let pasted = board.changeCount
        Clipboard.clear(ifStill: nil, on: board)
        #expect(board.string(forType: .string) == secret)
        Clipboard.clear(ifStill: pasted, on: board)
        #expect(board.string(forType: .string) == nil)
        board.setString("Something else", forType: .string)
        board.clearContents()
        board.setString("Something newer", forType: .string)
        Clipboard.clear(ifStill: pasted, on: board)
        #expect(board.string(forType: .string) == "Something newer")
    }
}
