import Foundation
import Security

/// Loads, stores, and uses the Nostr identity. The private key lives in the
/// Keychain at rest and in memory only while the app runs. It is never logged.
actor KeyManager {
    enum ImportError: Error {
        case invalidKey(String)
        case keychainFailure
    }

    enum Account: Equatable, Sendable {
        case loading, missing, denied, locked, unreadable
        case ready(npub: String, hex: String)

        var publicKey: String? {
            if case .ready(_, let hex) = self { return hex }
            return nil
        }

        var label: String {
            switch self {
            case .loading: "Opening Keychain…"
            case .missing: "No account"
            case .denied: "Keychain access denied"
            case .locked: "Keychain locked or unavailable"
            case .unreadable: "Couldn’t read the stored key"
            case .ready(let npub, _): "\(npub.prefix(12))…\(npub.suffix(6))"
            }
        }
    }

    private let keychain: any IdentityStore
    private var identity: NostrIdentity?

    init(keychain: any IdentityStore = KeychainStore(service: AppConstants.keychainService)) {
        self.keychain = keychain
    }

    /// Loads a stored identity if one exists.
    @discardableResult
    func loadStoredIdentity() -> Account {
        do {
            if identity == nil {
                guard let data = try keychain.get(AppConstants.keychainAccount) else { return .missing }
                identity = try Keys.identity(from: data)
            }
            guard let identity else { return .unreadable }
            return .ready(npub: identity.npub, hex: identity.publicKeyHex)
        } catch KeychainStore.KeychainError.unhandled(let status) {
            switch status {
            case errSecAuthFailed, errSecUserCanceled: return .denied
            case errSecInteractionNotAllowed, errSecNotAvailable: return .locked
            default: return .unreadable
            }
        } catch { return .unreadable }
    }

    var hasIdentity: Bool {
        identity != nil
    }

    /// Previews a key without storing it (`nsec…` or hex). Returns the derived npub.
    func preview(_ input: String) throws -> String {
        try validated(input).npub
    }

    private func validated(_ input: String) throws -> NostrIdentity {
        let data: Data
        do {
            data = try Keys.parsePrivateKey(input)
        } catch let error as KeyError {
            throw ImportError.invalidKey(describe(error))
        } catch {
            throw ImportError.invalidKey("Couldn't read this key.")
        }
        guard let newIdentity = try? Keys.identity(from: data) else {
            throw ImportError.invalidKey("This key can't be used.")
        }
        return newIdentity
    }

    @discardableResult
    func importKey(_ input: String) throws -> String {
        let newIdentity = try validated(input)
        do {
            try keychain.set(newIdentity.privateKey, account: AppConstants.keychainAccount)
        } catch {
            throw ImportError.keychainFailure
        }
        identity = newIdentity
        return newIdentity.npub
    }

    func removeKey() {
        keychain.remove(AppConstants.keychainAccount)
        identity = nil
    }

    /// Builds and signs a fresh kind-1 note. Loads the stored identity on demand
    /// so the composer never waits on Keychain at open time.
    func signNote(content: String, now: Date = Date()) throws -> NostrEvent {
        try NostrEventFactory.signedNote(content: content, identity: signingIdentity(), now: now)
    }

    func signImageNote(content: String, images: [ImageAttachment], uploads: [UploadedImage], author: String) throws -> NostrEvent {
        try NostrEventFactory.signedImageNote(
            content: content, images: images, uploads: uploads, identity: signingIdentity(author: author)
        )
    }

    func signBlossomUpload(sha256: String, host: String?, author: String, now: Date = Date()) throws -> NostrEvent {
        let expiration = Int(now.timeIntervalSince1970) + 300
        var tags = [["t", "upload"], ["x", sha256], ["expiration", String(expiration)]]
        if let host { tags.append(["server", host]) }
        return try NostrEventFactory.signedEvent(
            kind: 24_242,
            content: "Upload image",
            tags: tags,
            identity: signingIdentity(author: author),
            now: now.addingTimeInterval(-1)
        )
    }

    private func signingIdentity(author: String? = nil) throws -> NostrIdentity {
        if identity == nil {
            loadStoredIdentity()
        }
        guard let identity else { throw KeyError.derivationFailed }
        if let author, author != identity.publicKeyHex { throw EventError.authorChanged }
        return identity
    }

    private func describe(_ error: KeyError) -> String {
        switch error {
        case .empty: "Paste your private key first."
        case .invalidNsec: "That doesn't look like an nsec key."
        case .invalidHex, .invalidLength: "A private key is nsec1… or 64 hex characters."
        case .invalidScalar, .derivationFailed: "This key can't be used."
        }
    }
}
