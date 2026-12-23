import Foundation
import LocalAuthentication
import Security

/// Stores and uses the Nostr identity.
///
/// Only the public half stays in memory. The private key is read, opened, used
/// and overwritten for each signature, and is never logged.
actor KeyManager {
    enum ImportError: Error {
        case invalidKey(String)
        case keychainFailure
    }

    enum KeyFailure: LocalizedError, Equatable {
        /// The person declined Touch ID or the password prompt. Nothing changed.
        case declined
        case unavailable
        /// A stored key did not survive its own check. The earlier copy is untouched.
        case verification
        /// macOS kept this Keychain item, or won't say whose key it is.
        case leftover(String)
        /// The unsealed item belongs to someone else, so it was not deleted.
        case otherIdentity(npub: String)
        /// The sealed key is damaged, comes from another Mac, or the Secure Enclave refused it.
        case cannotOpen

        /// For the receipt of an image post.
        var errorDescription: String? { self == .cannotOpen ? "Your key didn’t open" : nil }
    }

    /// A fresh identity. It exists only here until the person has saved the key.
    struct NewIdentity: Sendable {
        let npub: String
        let nsec: String
    }

    enum Account: Equatable, Sendable {
        case loading, missing, denied, locked, unreadable
        case ready(npub: String, hex: String)

        var publicKey: String? {
            if case .ready(_, let hex) = self { return hex }
            return nil
        }

        var npub: String? {
            if case .ready(let npub, _) = self { return npub }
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

    private struct Owner {
        let hex: String
        let npub: String
        var protection: KeyProtection
        /// False for a key that is damaged or was sealed on another Mac.
        var opens = true
        /// The Secure Enclave didn't open the key the last time, although it looks right.
        var refused = false
    }

    private let keychain: any IdentityStore
    private let lock: any KeyLock
    private var owner: Owner?

    init(keychain: any IdentityStore = KeychainStore(service: AppConstants.keychainService),
         lock: any KeyLock = EnclaveLock()) {
        self.keychain = keychain
        self.lock = lock
    }

    var hasIdentity: Bool { owner != nil }
    var protection: KeyProtection? { owner?.protection }
    /// Older Intel Macs have no Secure Enclave.
    nonisolated var canSeal: Bool { lock.isAvailable }

    /// False when probably only a backup helps, because this Mac can't open the key.
    var opensHere: Bool { owner.map { $0.opens && !$0.refused } ?? true }

    /// True when the key in use is sealed but an older unsealed one is still here.
    var readableCopyRemains: Bool {
        owner?.protection.isSealed == true && (try? keychain.contains(AppConstants.keychainAccount)) != false
    }

    // MARK: - Loading

    /// Finds the stored identity. A sealed key is recognised by its public half,
    /// so launching never asks for Touch ID.
    @discardableResult
    func loadStoredIdentity() -> Account {
        do {
            if owner == nil { owner = try storedOwner() }
            guard let owner else { return .missing }
            return .ready(npub: owner.npub, hex: owner.hex)
        } catch KeychainStore.KeychainError.unhandled(let status) {
            switch status {
            case errSecAuthFailed, errSecUserCanceled: return .denied
            case errSecInteractionNotAllowed, errSecNotAvailable: return .locked
            default: return .unreadable
            }
        } catch { return .unreadable }
    }

    private func storedOwner() throws -> Owner? {
        if let sealed = try sealedKey() {
            let opens = lock.recognizes(sealed)
            // A key from another Mac must not hide one that works here.
            if try opens || !keychain.contains(AppConstants.keychainAccount) {
                guard let bytes = Data(hexString: sealed.author), bytes.count == 32 else { throw KeyFailure.verification }
                return Owner(hex: sealed.author, npub: try Bech32.encode(hrp: "npub", data: Array(bytes)),
                             protection: sealed.asksPerson ? .enclaveAndPerson : .enclave, opens: opens)
            }
        }
        return try unsealedOwner()
    }

    /// Whose key the unsealed item is. Reading it is the only way to know.
    private func unsealedOwner() throws -> Owner? {
        guard let data = try keychain.get(AppConstants.keychainAccount) else { return nil }
        let identity = try Keys.identity(from: data)
        return Owner(hex: identity.publicKeyHex, npub: identity.npub, protection: .keychain)
    }

    private func sealedKey() throws -> SealedKey? {
        guard let data = try keychain.get(AppConstants.sealedKeyAccount) else { return nil }
        if let sealed = try? JSONDecoder().decode(SealedKey.self, from: data) { return sealed }
        // A damaged sealed copy must not hide a key that still works.
        guard try keychain.contains(AppConstants.keychainAccount) else { throw KeyFailure.verification }
        return nil
    }

    // MARK: - Adding and replacing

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

    /// Makes a new identity without storing it. Store it with `importKey` once it is backed up.
    func create() throws -> NewIdentity {
        let identity = try Keys.generateIdentity()
        return NewIdentity(npub: identity.npub, nsec: try Keys.nsec(from: identity.privateKey))
    }

    /// Stores a key the person holds elsewhere, sealed to this Mac when possible.
    @discardableResult
    func importKey(_ input: String) throws -> String {
        let identity = try validated(input)
        let replaced = owner?.hex
        do {
            if lock.isAvailable, (try? store(identity, asksPerson: false, approval: nil)) != nil {
                try? removeUnsealed(of: [replaced, identity.publicKeyHex])
            } else {
                try storeUnsealed(identity)
            }
        } catch {
            throw ImportError.keychainFailure
        }
        return identity.npub
    }

    /// Writes a sealed copy and proves that it opens before anything relies on it.
    /// On any failure the previous sealed value is put back.
    private func store(_ identity: NostrIdentity, asksPerson: Bool, approval: Approval?) throws {
        let previous = try keychain.get(AppConstants.sealedKeyAccount)
        let sealed = try lock.seal(identity.privateKey, author: identity.publicKeyHex, asksPerson: asksPerson)
        do {
            try keychain.set(JSONEncoder().encode(sealed), account: AppConstants.sealedKeyAccount)
            guard let written = try sealedKey(), written == sealed,
                  try lock.open(written, approval: approval).withData({ Keys.derivePublicKeyHex(from: $0) })
                    == identity.publicKeyHex else { throw KeyFailure.verification }
        } catch {
            if let previous { try? keychain.set(previous, account: AppConstants.sealedKeyAccount) }
            else { keychain.remove(AppConstants.sealedKeyAccount) }
            throw error
        }
        owner = Owner(hex: identity.publicKeyHex, npub: identity.npub,
                      protection: asksPerson ? .enclaveAndPerson : .enclave)
    }

    private func storeUnsealed(_ identity: NostrIdentity) throws {
        // Both places change below, so first make sure that nobody else's key is in them.
        let previous = try keychain.get(AppConstants.keychainAccount)
        _ = try keychain.get(AppConstants.sealedKeyAccount)
        if let found = try? unsealedOwner(), ![owner?.hex, identity.publicKeyHex].contains(found.hex) {
            throw KeyFailure.otherIdentity(npub: found.npub)
        }
        do {
            try keychain.set(identity.privateKey, account: AppConstants.keychainAccount)
            guard try keychain.get(AppConstants.keychainAccount) == identity.privateKey else { throw KeyFailure.verification }
        } catch {
            if let previous { try? keychain.set(previous, account: AppConstants.keychainAccount) }
            else { keychain.remove(AppConstants.keychainAccount) }
            throw error
        }
        keychain.remove(AppConstants.sealedKeyAccount)
        owner = Owner(hex: identity.publicKeyHex, npub: identity.npub, protection: .keychain)
    }

    // MARK: - Protecting, backing up and removing

    /// The key in use, if this Mac can open it. Checked before asking the person for anything.
    private func usable() throws -> Owner {
        guard let owner else { throw KeyFailure.unavailable }
        guard owner.opens else { throw KeyFailure.cannotOpen }
        return owner
    }

    /// Moves a key from an earlier version into the Secure Enclave's care. If it is to ask before
    /// every post, the person confirms first, so that declining leaves everything as it was. The
    /// unsealed copy goes only after the sealed one has been opened and compared.
    func sealStoredKey(asksPerson: Bool = false) async throws {
        guard lock.isAvailable else { throw KeyFailure.unavailable }
        guard let owner, owner.protection == .keychain else { return }
        let approval = asksPerson ? try await permission("seal your key and ask before every post") : nil
        defer { approval?.end() }
        try open(owner, approval: nil).withData { data in
            let identity = try Keys.identity(from: data)
            // Another key can take this one's place while the question is open.
            guard self.owner?.protection == .keychain, identity.publicKeyHex == owner.hex else { throw KeyFailure.verification }
            try store(identity, asksPerson: asksPerson, approval: approval)
        }
        try removeUnsealed(of: [owner.hex])
    }

    /// Deletes the unsealed copy of the key in use, once the sealed one has been opened and compared.
    func removeReadableCopy() async throws {
        let owner = try usable()
        guard owner.protection.isSealed else { throw KeyFailure.unavailable }
        let approval = owner.protection.asksPerson ? try await permission("delete an older copy of your key") : nil
        defer { approval?.end() }
        guard try open(owner, approval: approval).withData({ Keys.derivePublicKeyHex(from: $0) }) == owner.hex
        else { throw KeyFailure.verification }
        try removeUnsealed(of: [owner.hex])
    }

    /// Deletes the unsealed item if it is one of these authors. Anyone else's key stays,
    /// because it may be the only copy. So does a key that macOS won't let us read.
    private func removeUnsealed(of authors: [String?]) throws {
        let account = AppConstants.keychainAccount
        guard try keychain.contains(account) else { return }
        guard let found = try? unsealedOwner() else { throw KeyFailure.leftover(account) }
        guard authors.contains(found.hex) else { throw KeyFailure.otherIdentity(npub: found.npub) }
        keychain.remove(account)
        guard try !keychain.contains(account) else { throw KeyFailure.leftover(account) }
    }

    /// Turns the Touch ID question before each post on or off. Both ways need the person.
    func setAsksPerson(_ asks: Bool) async throws {
        let owner = try usable()
        guard owner.protection.isSealed else { throw KeyFailure.unavailable }
        guard owner.protection.asksPerson != asks else { return }
        let approval = try await permission(asks ? "ask before every post" : "stop asking before every post")
        defer { approval.end() }
        try open(owner, approval: approval).withData { data in
            try store(Keys.identity(from: data), asksPerson: asks, approval: approval)
        }
    }

    /// Returns the `nsec1…` backup after the person confirms. Never logged or stored.
    func backup() async throws -> String {
        let owner = try usable()
        let approval = try await permission("show your private key")
        defer { approval.end() }
        return try open(owner, approval: approval).withData { try Keys.nsec(from: $0) }
    }

    /// Deletes every copy of the key in use, then checks that they are gone. An unsealed
    /// key of someone else stays and is the one in use from now on.
    func removeKey() throws {
        guard let removed = owner else { throw KeyFailure.unavailable }
        keychain.remove(AppConstants.sealedKeyAccount)
        owner = nil
        guard try !keychain.contains(AppConstants.sealedKeyAccount) else {
            throw KeyFailure.leftover(AppConstants.sealedKeyAccount)
        }
        do { try removeUnsealed(of: [removed.hex]) } catch KeyFailure.otherIdentity {}
    }

    /// Asks before replacing or removing a key that is set to ask. Other keys pass.
    func confirmChange(_ reason: String) async throws {
        guard owner?.protection.asksPerson == true else { return }
        try await permission(reason).end()
    }

    private func permission(_ reason: String) async throws -> Approval {
        do { return try await lock.approve(reason) } catch { throw KeyFailure.declined }
    }

    // MARK: - Signing

    /// Asks once for a whole post. Returns nil when this key does not ask.
    func approvePost() async throws -> Approval? {
        if owner == nil { loadStoredIdentity() }
        guard owner?.protection.asksPerson == true else { return nil }
        _ = try usable()
        return try await permission("post as you")
    }

    /// Builds and signs a fresh kind-1 note. Loads the stored identity on demand
    /// so the composer never waits on Keychain at open time.
    func signNote(content: String, approval: Approval? = nil, now: Date = Date()) throws -> NostrEvent {
        try withIdentity(approval: approval) { try NostrEventFactory.signedNote(content: content, identity: $0, now: now) }
    }

    func signImageNote(content: String, images: [ImageAttachment], uploads: [UploadedImage], author: String,
                       approval: Approval? = nil) throws -> NostrEvent {
        try withIdentity(author: author, approval: approval) {
            try NostrEventFactory.signedImageNote(content: content, images: images, uploads: uploads, identity: $0)
        }
    }

    func signBlossomUpload(sha256: String, host: String?, author: String, approval: Approval? = nil,
                           now: Date = Date()) throws -> NostrEvent {
        let expiration = Int(now.timeIntervalSince1970) + 300
        var tags = [["t", "upload"], ["x", sha256], ["expiration", String(expiration)]]
        if let host { tags.append(["server", host]) }
        return try withIdentity(author: author, approval: approval) {
            try NostrEventFactory.signedEvent(
                kind: 24_242, content: "Upload image", tags: tags, identity: $0, now: now.addingTimeInterval(-1)
            )
        }
    }

    /// Opens the key, signs, checks the signature and forgets the key.
    private func withIdentity(author: String? = nil, approval: Approval?,
                              _ sign: (NostrIdentity) throws -> NostrEvent) throws -> NostrEvent {
        if owner == nil { loadStoredIdentity() }
        guard let owner else { throw KeyError.derivationFailed }
        if let author, author != owner.hex { throw EventError.authorChanged }
        return try open(owner, approval: approval).withData { data in
            let identity = try Keys.identity(from: data)
            guard identity.publicKeyHex == owner.hex else { throw EventError.authorChanged }
            // The last line of defence: no public note may ever carry a private key.
            let event = try sign(identity)
            guard !SecretGuard.containsKey(event.content, owner: owner.hex) else { throw EventError.privateKeyInText }
            // A faulty signature can reveal the key that made it. Never let one out.
            guard NostrEventFactory.internallyValid(event) else { throw EventError.signingFailed }
            return event
        }
    }

    private func open(_ owner: Owner, approval: Approval?) throws -> SecretBytes {
        if owner.protection.isSealed {
            guard let sealed = try sealedKey(), sealed.author == owner.hex else { throw EventError.authorChanged }
            // Without an approval, macOS would ask on its own, out of nowhere.
            guard !sealed.asksPerson || approval != nil else { throw KeyFailure.declined }
            do {
                let key = try lock.open(sealed, approval: approval)
                self.owner?.refused = false
                return key
            } catch {
                // An approval can run out during a long upload. That says nothing about the key.
                self.owner?.refused = !sealed.asksPerson
                throw KeyFailure.cannotOpen
            }
        }
        guard var data = try keychain.get(AppConstants.keychainAccount) else { throw KeyFailure.unavailable }
        defer { data.resetBytes(in: data.startIndex..<data.endIndex) }
        return SecretBytes(data)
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
