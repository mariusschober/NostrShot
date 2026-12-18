import Foundation
import Testing

@testable import NostrBar

struct DraftInsertionTests {
    @Test func revisingSpeechReplacesOnlyTheInsertion() {
        let prefix = "👩🏽‍💻 start "
        let suffix = " end 🧭"
        let offset = prefix.utf16.count
        var insertion = DraftInsertion(text: prefix + suffix, selection: NSRange(location: offset, length: 0))

        #expect(insertion.update("some words") == prefix + "some words" + suffix)
        #expect(insertion.update("🗣️ revised") == prefix + "🗣️ revised" + suffix)
        #expect(insertion.caret == offset + "🗣️ revised".utf16.count)
    }

    @Test func capturedTextReplacesOnlyTheSelection() {
        let draft = "before 🖋️ after"
        var insertion = DraftInsertion(text: draft, selection: (draft as NSString).range(of: "🖋️"))

        #expect(insertion.update("") == draft)
        #expect(insertion.update("quotation") == "before quotation after")
        #expect(insertion.caret == "before quotation".utf16.count)
    }

    @Test func staleSelectionNeverSplitsACharacter() {
        var insertion = DraftInsertion(text: "🧭", selection: NSRange(location: 1, length: 1))

        #expect(insertion.update(" north") == "🧭 north")
        #expect(insertion.caret == "🧭 north".utf16.count)
    }
}
