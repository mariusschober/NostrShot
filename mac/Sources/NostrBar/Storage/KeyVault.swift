import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// How the stored private key is protected on this Mac.
enum KeyProtection: Equatable, Sendable {
    /// Readable by this app from the login Keychain, as in versions up to 1.3.1.
    case keychain
    /// Also encrypted to a key that cannot leave this Mac's Secure Enclave.
    case enclave
    /// The Secure Enclave opens it only after Touch ID or the Mac password.
    case enclaveAndPerson

    var isSealed: Bool { self != .keychain }
    var asksPerson: Bool { self == .enclaveAndPerson }
}

/// Key bytes that exist for one operation and are then overwritten.
final class SecretBytes {
    private let buffer: UnsafeMutableRawBufferPointer

    init(_ data: Data) {
        buffer = .allocate(byteCount: data.count, alignment: 16)
        if let base = buffer.baseAddress { mlock(base, buffer.count) }
        data.copyBytes(to: buffer)
    }

    /// Lends the bytes without another copy. The value must not outlive the closure.
    func withData<T>(_ body: (Data) throws -> T) rethrows -> T {
        guard let base = buffer.baseAddress else { return try body(Data()) }
        return try withExtendedLifetime(self) {
            try body(Data(bytesNoCopy: base, count: buffer.count, deallocator: .none))
        }
    }

    deinit {
        if let base = buffer.baseAddress {
            memset_s(base, buffer.count, 0, buffer.count)
            munlock(base, buffer.count)
        }
        buffer.deallocate()
    }
}

/// One permission from the person at the Mac. It covers a single post, including
/// its image uploads, and ends with it.
final class Approval: @unchecked Sendable {
    let context: LAContext
    init(_ context: LAContext) { self.context = context }
    func end() { context.invalidate() }
    deinit { context.invalidate() }
}

/// The Keychain value from version 2.0 on. Without this Mac's Secure Enclave it is noise.
struct SealedKey: Codable, Equatable, Sendable {
    var version = 2
    /// X-only public key in hex. Known without opening the box.
    let author: String
    let asksPerson: Bool
    /// Handle to the Secure Enclave key. Useless on any other Mac.
    let lock: Data
    /// Shows that the next step is safe: made on this Mac, and complete.
    let stamp: Data
    let encapsulated: Data
    let box: Data

    /// Binds the readable fields to the encrypted key, so neither can be swapped.
    static func context(author: String, asksPerson: Bool) -> Data {
        Data("nostr-shot/2/\(author)/\(asksPerson)".utf8)
    }
}

/// Encrypts a private key so that only this Mac can open it again.
protocol KeyLock: Sendable {
    var isAvailable: Bool { get }
    func seal(_ key: Data, author: String, asksPerson: Bool) throws -> SealedKey
    /// Whether this Mac made the sealed key and it is still complete. Never asks the person.
    func recognizes(_ sealed: SealedKey) -> Bool
    func open(_ sealed: SealedKey, approval: Approval?) throws -> SecretBytes
    /// Asks the person at the Mac. Throws when they decline.
    func approve(_ reason: String) async throws -> Approval
}

struct EnclaveLock: KeyLock {
    enum Failure: Error { case accessControl, malformed }

    private static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    private static let info = Data("Nostr Shot private key".utf8)

    /// The hardware's own number. Only a digest that contains it is ever stored.
    static let thisMac: String? = {
        var id = [UInt8](repeating: 0, count: 16)
        var patience = timespec(tv_sec: 1, tv_nsec: 0)
        return gethostuuid(&id, &patience) == 0 ? hexEncode(id) : nil
    }()

    typealias EnclaveKey = SecureEnclave.P256.KeyAgreement.PrivateKey

    private let mac: String?
    /// The only door through which stored data reaches the Secure Enclave. Tests watch it.
    private let load: @Sendable (Data, LAContext?) throws -> EnclaveKey

    init(mac: String? = Self.thisMac,
         load: @escaping @Sendable (Data, LAContext?) throws -> EnclaveKey = {
             try EnclaveKey(dataRepresentation: $0, authenticationContext: $1)
         }) {
        self.mac = mac
        self.load = load
    }

    var isAvailable: Bool { SecureEnclave.isAvailable && mac != nil }

    /// Covers everything the Secure Enclave gets to see. This finds damage and keys from another
    /// Mac. It is no protection against an attacker. The encryption is.
    func stamp(lock: Data, encapsulated: Data) -> Data {
        Data(SHA256.hash(data: Data("nostr-shot/2/\(mac ?? "")/\(lock.count)/".utf8) + lock + encapsulated))
    }

    /// CryptoKit stops the whole app when it gets a damaged handle, so nothing else may ever pass.
    func recognizes(_ sealed: SealedKey) -> Bool {
        mac != nil && sealed.stamp == stamp(lock: sealed.lock, encapsulated: sealed.encapsulated)
    }

    private static func access(asksPerson: Bool) throws -> SecAccessControl {
        let flags: SecAccessControlCreateFlags = asksPerson ? [.privateKeyUsage, .userPresence] : [.privateKeyUsage]
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, nil
        ) else { throw Failure.accessControl }
        return access
    }

    func seal(_ key: Data, author: String, asksPerson: Bool) throws -> SealedKey {
        let lock = try EnclaveKey(accessControl: Self.access(asksPerson: asksPerson))
        var sender = try HPKE.Sender(recipientKey: lock.publicKey, ciphersuite: Self.suite, info: Self.info)
        let box = try sender.seal(key, authenticating: SealedKey.context(author: author, asksPerson: asksPerson))
        let handle = lock.dataRepresentation, encapsulated = sender.encapsulatedKey
        return SealedKey(author: author, asksPerson: asksPerson, lock: handle,
                         stamp: stamp(lock: handle, encapsulated: encapsulated), encapsulated: encapsulated, box: box)
    }

    func open(_ sealed: SealedKey, approval: Approval?) throws -> SecretBytes {
        guard sealed.version == 2, recognizes(sealed) else { throw Failure.malformed }
        let lock = try load(sealed.lock, approval?.context)
        var recipient = try HPKE.Recipient(
            privateKey: lock, ciphersuite: Self.suite, info: Self.info, encapsulatedKey: sealed.encapsulated
        )
        var key = try recipient.open(
            sealed.box, authenticating: SealedKey.context(author: sealed.author, asksPerson: sealed.asksPerson)
        )
        defer { key.resetBytes(in: key.startIndex..<key.endIndex) }
        return SecretBytes(key)
    }

    func approve(_ reason: String) async throws -> Approval {
        let context = LAContext()
        if isAvailable {
            try await context.evaluateAccessControl(
                Self.access(asksPerson: true), operation: .useKeyKeyExchange, localizedReason: reason
            )
        } else {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        }
        return Approval(context)
    }
}
