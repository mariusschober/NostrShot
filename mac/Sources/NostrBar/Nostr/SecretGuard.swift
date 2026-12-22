import Foundation

/// Stops a private key from ending up in a public note or in the saved draft.
enum SecretGuard {
    /// Finds `nsec1…` and `ncryptsec1…` keys, and the raw hex form of this account's own key.
    /// Other 64-digit hex strings are ordinary event ids and stay untouched.
    static func keyRange(in text: String, owner: String?) -> Range<String.Index>? {
        if let range = bech32Key(in: text) { return range }
        guard let owner else { return nil }
        for run in hexRuns(in: text) {
            guard let data = Data(hexString: String(text[run])) else { continue }
            if Keys.derivePublicKeyHex(from: data) == owner { return run }
        }
        return nil
    }

    static func containsKey(_ text: String, owner: String?) -> Bool {
        keyRange(in: text, owner: owner) != nil
    }

    /// The text with every key taken out, so the rest of a draft can still be saved.
    static func redacted(_ text: String, owner: String?) -> String {
        var clean = text
        while let range = keyRange(in: clean, owner: owner) { clean.removeSubrange(range) }
        return clean
    }

    private static let bech32Digits = Set("023456789acdefghjklmnpqrstuvwxyzACDEFGHJKLMNPQRSTUVWXYZ".utf8)

    private static func bech32Key(in text: String) -> Range<String.Index>? {
        for (prefix, digits) in [("nsec1", 58), ("ncryptsec1", 100)] {
            var start = text.startIndex
            while let hit = text.range(of: prefix, options: .caseInsensitive, range: start..<text.endIndex) {
                var end = hit.upperBound
                while end < text.endIndex, let digit = text[end].utf8.first, text[end].utf8.count == 1,
                      bech32Digits.contains(digit) { end = text.index(after: end) }
                if text.distance(from: hit.upperBound, to: end) >= digits { return hit.lowerBound..<end }
                start = hit.upperBound
            }
        }
        return nil
    }

    /// Runs of exactly 64 hex digits.
    private static func hexRuns(in text: String) -> [Range<String.Index>] {
        let bytes = text.utf8
        guard bytes.count >= 64 else { return [] }
        var runs: [Range<String.Index>] = []
        var start: String.Index?
        var length = 0
        var index = bytes.startIndex
        while true {
            let isHex = index < bytes.endIndex && (bytes[index] >= 0x30 && bytes[index] <= 0x39
                || bytes[index] | 0x20 >= 0x61 && bytes[index] | 0x20 <= 0x66)
            if isHex {
                if start == nil { start = index }
                length += 1
            } else {
                if let first = start, length == 64 { runs.append(first..<index) }
                start = nil
                length = 0
            }
            if index == bytes.endIndex { return runs }
            index = bytes.index(after: index)
        }
    }
}
