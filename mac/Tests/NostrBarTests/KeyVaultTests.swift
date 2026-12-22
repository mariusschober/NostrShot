import Foundation
import LocalAuthentication
import os
import Testing

@testable import NostrBar

/// A Keychain in memory, with failures on request.
final class MemoryKeychain: IdentityStore {
    struct Failure: Error {}
    private struct Contents {
        var items: [String: Data] = [:]
        var refusesWrites = false
        var keeps: Set<String> = []
        var reads = 0
    }
    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    init(_ items: [String: Data] = [:]) { contents.withLock { $0.items = items } }

    var items: [String: Data] { contents.withLock { $0.items } }
    var reads: Int { contents.withLock { $0.reads } }
    func refuseWrites(_ refuse: Bool = true) { contents.withLock { $0.refusesWrites = refuse } }
    /// macOS can refuse to delete an item that another build of the app created.
    func keep(_ account: String) { contents.withLock { _ = $0.keeps.insert(account) } }

    func get(_ account: String) throws -> Data? { contents.withLock { $0.reads += 1; return $0.items[account] } }
    func set(_ data: Data, account: String) throws {
        try contents.withLock {
            if $0.refusesWrites { throw Failure() }
            $0.items[account] = data
        }
    }
    func remove(_ account: String) { contents.withLock { if !$0.keeps.contains(account) { $0.items[account] = nil } } }
    func contains(_ account: String) throws -> Bool { contents.withLock { $0.items[account] != nil } }
}

/// Stands in for the Secure Enclave and the Touch ID prompt.
final class TestLock: KeyLock {
    struct Refused: Error {}
    private struct Behaviour { var available = true; var corrupts = false; var declines = false; var questions: [String] = [] }
    private let behaviour = OSAllocatedUnfairLock(initialState: Behaviour())

    var isAvailable: Bool { behaviour.withLock { $0.available } }
    var questions: [String] { behaviour.withLock { $0.questions } }
    func set(available: Bool = true, corrupts: Bool = false, declines: Bool = false) {
        behaviour.withLock { $0.available = available; $0.corrupts = corrupts; $0.declines = declines }
    }

    func seal(_ key: Data, author: String, asksPerson: Bool) throws -> SealedKey {
        let corrupts = behaviour.withLock { $0.corrupts }
        return SealedKey(author: author, asksPerson: asksPerson, lock: Data([1]), encapsulated: Data([2]),
                         box: Data(key.map { $0 ^ (corrupts ? 0x5B : 0x5A) }))
    }

    func open(_ sealed: SealedKey, approval: Approval?) throws -> SecretBytes {
        if sealed.asksPerson, approval == nil { throw Refused() }
        return SecretBytes(Data(sealed.box.map { $0 ^ 0x5A }))
    }

    func approve(_ reason: String) async throws -> Approval {
        let declines = behaviour.withLock { $0.questions.append(reason); return $0.declines }
        if declines { throw Refused() }
        return Approval(LAContext())
    }
}

struct KeyVaultTests {
    private let raw = AppConstants.keychainAccount
    private let sealed = AppConstants.sealedKeyAccount
    private let key = Data(repeating: 7, count: 32)
    private let other = String(repeating: "ab", count: 32)
    private var author: String { Keys.derivePublicKeyHex(from: key)! }

    // MARK: Real hardware

    @Test(.enabled(if: SecureEnclaveAvailability.isAvailable))
    func enclaveOpensOnlyWhatItSealed() throws {
        let lock = EnclaveLock()
        let box = try lock.seal(key, author: author, asksPerson: false)
        #expect(try lock.open(box, approval: nil).withData { $0 == key })
        #expect(box.box != key)
        #expect(try !JSONEncoder().encode(box).contains(key))
        // Each seal uses a new enclave key.
        #expect(try lock.seal(key, author: author, asksPerson: false).lock != box.lock)

        let otherAuthor = Keys.derivePublicKeyHex(from: Data(repeating: 9, count: 32))!
        let renamed = SealedKey(author: otherAuthor, asksPerson: false, lock: box.lock, encapsulated: box.encapsulated, box: box.box)
        #expect(throws: (any Error).self) { try lock.open(renamed, approval: nil) }
        let relaxed = SealedKey(author: author, asksPerson: true, lock: box.lock, encapsulated: box.encapsulated, box: box.box)
        #expect(throws: (any Error).self) { try lock.open(relaxed, approval: nil) }
        var bytes = box.box
        bytes[bytes.startIndex] ^= 1
        let altered = SealedKey(author: author, asksPerson: false, lock: box.lock, encapsulated: box.encapsulated, box: bytes)
        #expect(throws: (any Error).self) { try lock.open(altered, approval: nil) }
    }

    @Test(.enabled(if: SecureEnclaveAvailability.isAvailable))
    func signsWithTheRealEnclave() async throws {
        let keychain = MemoryKeychain()
        let manager = KeyManager(keychain: keychain)
        let npub = try await manager.importKey(hexEncode(key))
        #expect(await manager.protection == .enclave)
        #expect(keychain.items[raw] == nil)
        let relaunched = KeyManager(keychain: keychain)
        #expect(await relaunched.loadStoredIdentity() == .ready(npub: npub, hex: author))
        let start = ContinuousClock.now
        let event = try await relaunched.signNote(content: "sealed")
        print("Open, sign, verify and forget:", start.duration(to: .now))
        #expect(event.pubkey == author)
        #expect(NostrEventFactory.internallyValid(event))
    }

    // MARK: Updating from 1.3.1

    @Test func anUpdateKeepsTheStoredKeyWorkingAndUntouched() async throws {
        let keychain = MemoryKeychain([raw: key])
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        #expect(await manager.loadStoredIdentity().publicKey == author)
        #expect(await manager.protection == .keychain)
        #expect(try await manager.signNote(content: "still me").pubkey == author)
        #expect(keychain.items == [raw: key])
    }

    @Test func sealingRemovesTheReadableCopyOnlyAfterTheSealedOneOpens() async throws {
        let keychain = MemoryKeychain([raw: key])
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        await manager.loadStoredIdentity()

        lock.set(corrupts: true)
        await #expect(throws: KeyManager.KeyFailure.verification) { try await manager.sealStoredKey() }
        #expect(keychain.items == [raw: key])
        #expect(await manager.protection == .keychain)
        #expect(try await manager.signNote(content: "unchanged").pubkey == author)

        lock.set()
        try await manager.sealStoredKey()
        #expect(keychain.items[raw] == nil)
        #expect(keychain.items[sealed] != nil)
        #expect(await manager.protection == .enclave)
        #expect(await !manager.readableCopyRemains)
        #expect(try await manager.signNote(content: "sealed").pubkey == author)
    }

    @Test func aFailedWriteLeavesTheOldKeyInPlace() async throws {
        let keychain = MemoryKeychain([raw: key])
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        await manager.loadStoredIdentity()
        keychain.refuseWrites()
        await #expect(throws: (any Error).self) { try await manager.sealStoredKey() }
        await #expect(throws: KeyManager.ImportError.self) { try await manager.importKey(other) }
        #expect(keychain.items == [raw: key])
        #expect(try await manager.signNote(content: "unchanged").pubkey == author)
    }

    @Test func reportsAReadableCopyThatMacOSKeeps() async throws {
        let keychain = MemoryKeychain([raw: key])
        keychain.keep(raw)
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        await manager.loadStoredIdentity()
        await #expect(throws: KeyManager.KeyFailure.leftover) { try await manager.sealStoredKey() }
        // The sealed copy is in use and the old one stays visible after a relaunch.
        #expect(await manager.protection == .enclave)
        let relaunched = KeyManager(keychain: keychain, lock: TestLock())
        await relaunched.loadStoredIdentity()
        #expect(await relaunched.readableCopyRemains)
        await #expect(throws: KeyManager.KeyFailure.leftover) { try await relaunched.removeKey() }
    }

    @Test func aDamagedSealedCopyNeverHidesAWorkingKey() async throws {
        let keychain = MemoryKeychain([raw: key, sealed: Data("damaged".utf8)])
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        #expect(await manager.loadStoredIdentity().publicKey == author)
        let alone = KeyManager(keychain: MemoryKeychain([sealed: Data("damaged".utf8)]), lock: TestLock())
        #expect(await alone.loadStoredIdentity() == .unreadable)
    }

    // MARK: Adding, replacing, removing

    @Test func importsSealedAndFallsBackWithoutAnEnclave() async throws {
        let keychain = MemoryKeychain()
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        try await manager.importKey(other)
        #expect(Set(keychain.items.keys) == [sealed])

        let lock = TestLock()
        lock.set(available: false)
        let plain = MemoryKeychain()
        let older = KeyManager(keychain: plain, lock: lock)
        try await older.importKey(other)
        #expect(plain.items == [raw: Data(hexString: other)!])
        await #expect(throws: KeyManager.KeyFailure.unavailable) { try await older.sealStoredKey() }
        await #expect(throws: KeyManager.KeyFailure.unavailable) { try await older.setAsksPerson(true) }
    }

    @Test func replacingAndRemovingLeaveNothingBehind() async throws {
        let keychain = MemoryKeychain([raw: key])
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        await manager.loadStoredIdentity()
        try await manager.importKey(other)
        #expect(Set(keychain.items.keys) == [sealed])
        #expect(try await manager.signNote(content: "new").pubkey == Keys.derivePublicKeyHex(from: Data(hexString: other)!))
        try await manager.removeKey()
        #expect(keychain.items.isEmpty)
        #expect(await manager.loadStoredIdentity() == .missing)
        await #expect(throws: (any Error).self) { try await manager.signNote(content: "gone") }
    }

    @Test func aNewIdentityIsStoredOnlyWhenThePersonKeepsIt() async throws {
        let keychain = MemoryKeychain()
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        let fresh = try await manager.create()
        #expect(keychain.items.isEmpty)
        #expect(await !manager.hasIdentity)
        #expect(try await manager.importKey(fresh.nsec) == fresh.npub)
        #expect(try await manager.backup() == fresh.nsec)
    }

    // MARK: Asking the person

    @Test func asksOncePerPostAndNeverAtLaunch() async throws {
        let keychain = MemoryKeychain()
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        try await manager.importKey(hexEncode(key))
        #expect(try await manager.approvePost() == nil)
        #expect(lock.questions.isEmpty)

        try await manager.setAsksPerson(true)
        #expect(await manager.protection == .enclaveAndPerson)
        #expect(lock.questions.count == 1)

        let relaunched = KeyManager(keychain: keychain, lock: lock)
        #expect(await relaunched.loadStoredIdentity().publicKey == author)
        #expect(lock.questions.count == 1)
        await #expect(throws: (any Error).self) { try await relaunched.signNote(content: "no approval") }
        let approval = try #require(try await relaunched.approvePost())
        #expect(try await relaunched.signNote(content: "approved", approval: approval).pubkey == author)
        #expect(try await relaunched.signBlossomUpload(sha256: String(repeating: "a", count: 64), host: nil, author: author,
                                                       approval: approval).kind == 24_242)
        #expect(lock.questions.count == 2)
        approval.end()
    }

    @Test func decliningChangesNothing() async throws {
        let keychain = MemoryKeychain()
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        try await manager.importKey(hexEncode(key))
        try await manager.setAsksPerson(true)
        let before = keychain.items
        lock.set(declines: true)
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.approvePost() }
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.backup() }
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.setAsksPerson(false) }
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.confirmChange("remove your key") }
        #expect(keychain.items == before)
        #expect(await manager.protection == .enclaveAndPerson)
    }

    // MARK: Never publish a private key

    @Test func refusesToSignTextThatContainsAKey() async throws {
        let manager = KeyManager(keychain: MemoryKeychain([raw: key]), lock: TestLock())
        await manager.loadStoredIdentity()
        let foreign = try Keys.nsec(from: Data(hexString: other)!)
        for text in ["my key is \(try Keys.nsec(from: key))", foreign, foreign.uppercased(), "(\(hexEncode(key)))",
                     hexEncode(key).uppercased()] {
            await #expect(throws: EventError.privateKeyInText) { try await manager.signNote(content: text) }
        }
        let harmless = "npub1xyz, event \(other), nsec1short and \(author)"
        #expect(try await manager.signNote(content: harmless).content == harmless)
    }

    @Test func findsAndRemovesKeysFromADraft() throws {
        let nsec = try Keys.nsec(from: key)
        let text = "before \(nsec) after \(hexEncode(key)) 🧭"
        #expect(SecretGuard.containsKey(text, owner: author))
        #expect(SecretGuard.redacted(text, owner: author) == "before  after  🧭")
        #expect(SecretGuard.redacted("plain 🧭", owner: author) == "plain 🧭")
        #expect(!SecretGuard.containsKey(hexEncode(key), owner: nil))
        #expect(!SecretGuard.containsKey(hexEncode(key) + "a", owner: author))
        let encrypted = "ncryptsec1" + String(repeating: "q", count: 150)
        #expect(SecretGuard.redacted("a \(encrypted) b", owner: nil) == "a  b")
    }

    @Test func secretBytesLendTheKeyWithoutChangingIt() {
        let bytes = SecretBytes(key)
        #expect(bytes.withData { $0 == key })
        #expect(bytes.withData { $0.count } == 32)
        #expect(SecretBytes(Data()).withData { $0.isEmpty })
    }
}

enum SecureEnclaveAvailability {
    static var isAvailable: Bool { EnclaveLock().isAvailable }
}
