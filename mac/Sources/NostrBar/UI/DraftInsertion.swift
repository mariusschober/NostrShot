import Foundation

/// Replaces a UTF-16 selection against the original draft so revised speech
/// hypotheses replace only the previous insertion.
struct DraftInsertion {
    private let text: String
    private let selection: NSRange
    private(set) var caret: Int

    init(text: String, selection: NSRange) {
        self.text = text
        let end = text.utf16.count
        let location = min(max(selection.location, 0), end)
        let length = min(max(selection.length, 0), end - location)
        let bounded = NSRange(location: location, length: length)
        // If a stale selection splits a character, preserve the draft and append.
        let source = text as NSString
        func boundary(_ index: Int) -> Bool {
            index == end || source.rangeOfComposedCharacterSequence(at: index).location == index
        }
        self.selection = boundary(location) && boundary(location + length)
            ? bounded : NSRange(location: end, length: 0)
        caret = self.selection.location
    }

    mutating func update(_ transcript: String) -> String {
        caret = selection.location + transcript.utf16.count
        guard !transcript.isEmpty else { return text }
        return (text as NSString).replacingCharacters(in: selection, with: transcript)
    }
}
