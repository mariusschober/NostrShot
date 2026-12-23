import Foundation
import KeyboardShortcuts

/// Central product constants. Rename the app by editing this file and
/// re-running scripts/build_app.sh.
enum AppConstants {
    static let productName = "Nostr Shot"
    static let bundleIdentifier = "com.nostrbar.app"
    static let loggingSubsystem = "app.nostrbar"
    static let version = "2.0.1"
    static let sourceCode = URL(string: "https://github.com/mariusschober/NostrShot")!

    /// Keychain service name for the private key item.
    static let keychainService = bundleIdentifier
    static let keychainAccount = "nostr-private-key"
    /// From 2.0 on: the same key, sealed to this Mac's Secure Enclave.
    static let sealedKeyAccount = "nostr-sealed-key"

    /// Default relays (general purpose, currently operating, geographically diverse).
    /// Users can override in Settings.
    static let defaultRelays: [String] = [
        "wss://relay.damus.io",
        "wss://nos.lol",
        "wss://relay.primal.net",
        "wss://offchain.pub",
    ]
}

extension KeyboardShortcuts.Name {
    static let newPost = Self("newPost", initial: .init(.n, modifiers: [.control, .option]))
    static let captureSelection = Self("captureSelection", initial: .init(.n, modifiers: [.control, .option, .shift]))
    static let startDictation = Self("startDictation", initial: .init(.d, modifiers: [.control, .option]))
}
