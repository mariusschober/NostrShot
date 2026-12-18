import Foundation

/// User preferences persisted in UserDefaults. Never holds secret material.
struct Preferences {
    static let relaysKey = "relayURLs"
    static let draftKey = "draftText"
    static let draftCursorKey = "draftCursor"
    static let playSoundKey = "playSound"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Relays

    var relayURLs: [URL] {
        get {
            let strings = hasStoredRelays ? defaults.stringArray(forKey: Self.relaysKey) ?? [] : AppConstants.defaultRelays
            var seen = Set<URL>()
            return strings.compactMap(RelayURLNormalizer.normalize).filter { seen.insert($0).inserted }
        }
        set {
            let strings = newValue.map(\.absoluteString)
            defaults.set(strings, forKey: Self.relaysKey)
        }
    }

    /// True once the user has customized (or explicitly reset) relays.
    var hasStoredRelays: Bool {
        defaults.object(forKey: Self.relaysKey) != nil
    }

    static let blossomKey = "blossomServer"
    var blossomServer: URL? {
        get {
            guard defaults.object(forKey: Self.blossomKey) != nil else { return BlossomClient.defaultServerURL }
            return BlossomClient.serverURL(defaults.string(forKey: Self.blossomKey) ?? "")
        }
        set {
            if let newValue { defaults.set(newValue.absoluteString, forKey: Self.blossomKey) }
            else { defaults.removeObject(forKey: Self.blossomKey) }
        }
    }

    // MARK: - Draft

    var draftText: String {
        get { defaults.string(forKey: Self.draftKey) ?? "" }
        set { defaults.set(newValue, forKey: Self.draftKey) }
    }

    func clearDraft() {
        defaults.removeObject(forKey: Self.draftKey)
        defaults.removeObject(forKey: Self.draftCursorKey)
    }

    // MARK: - Cursor

    /// Saved caret location for the draft; restored when the composer reopens.
    var draftCursor: Int {
        get { defaults.integer(forKey: Self.draftCursorKey) }
        set { defaults.set(newValue, forKey: Self.draftCursorKey) }
    }

    // MARK: - Sound

    var playSound: Bool {
        get { defaults.object(forKey: Self.playSoundKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.playSoundKey) }
    }
}
