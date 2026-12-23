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
        var denied: Set<String> = []
        var reads = 0
    }
    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    init(_ items: [String: Data] = [:]) { contents.withLock { $0.items = items } }

    var items: [String: Data] { contents.withLock { $0.items } }
    var reads: Int { contents.withLock { $0.reads } }
    func refuseWrites(_ refuse: Bool = true) { contents.withLock { $0.refusesWrites = refuse } }
    /// macOS can refuse to delete an item that another build of the app created.
    func keep(_ account: String) { contents.withLock { _ = $0.keeps.insert(account) } }

    /// The person pressed “Deny” when macOS asked about this item.
    func deny(_ account: String) { contents.withLock { _ = $0.denied.insert(account) } }

    func get(_ account: String) throws -> Data? {
        try contents.withLock {
            $0.reads += 1
            if $0.denied.contains(account), $0.items[account] != nil {
                throw KeychainStore.KeychainError.unhandled(errSecAuthFailed)
            }
            return $0.items[account]
        }
    }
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
    private struct Behaviour {
        var available = true, corrupts = false, declines = false, refuses = false
        var questions: [String] = []
        var meanwhile: (@Sendable () async -> Void)?
    }
    private let behaviour = OSAllocatedUnfairLock(initialState: Behaviour())
    /// Each number is another Mac.
    private let mac: UInt8

    init(mac: UInt8 = 1) { self.mac = mac }

    var isAvailable: Bool { behaviour.withLock { $0.available } }
    var questions: [String] { behaviour.withLock { $0.questions } }
    func set(available: Bool = true, corrupts: Bool = false, declines: Bool = false, refuses: Bool = false) {
        behaviour.withLock { $0.available = available; $0.corrupts = corrupts; $0.declines = declines; $0.refuses = refuses }
    }
    /// Happens while the next question is on screen.
    func meanwhile(_ action: @escaping @Sendable () async -> Void) { behaviour.withLock { $0.meanwhile = action } }

    func recognizes(_ sealed: SealedKey) -> Bool { sealed.stamp == Data([mac]) }

    func seal(_ key: Data, author: String, asksPerson: Bool) throws -> SealedKey {
        let corrupts = behaviour.withLock { $0.corrupts }
        return SealedKey(author: author, asksPerson: asksPerson, lock: Data([1]), stamp: Data([mac]), encapsulated: Data([2]),
                         box: Data(key.map { $0 ^ (corrupts ? 0x5B : 0x5A) }))
    }

    func open(_ sealed: SealedKey, approval: Approval?) throws -> SecretBytes {
        if !recognizes(sealed) || behaviour.withLock({ $0.refuses }) { throw Refused() }
        if sealed.asksPerson, approval == nil { throw Refused() }
        return SecretBytes(Data(sealed.box.map { $0 ^ 0x5A }))
    }

    func approve(_ reason: String) async throws -> Approval {
        let (declines, meanwhile) = behaviour.withLock {
            $0.questions.append(reason)
            defer { $0.meanwhile = nil }
            return ($0.declines, $0.meanwhile)
        }
        await meanwhile?()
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
        #expect(lock.recognizes(box))
        #expect(!EnclaveLock(mac: "another Mac").recognizes(box))
        // Each seal uses a new enclave key.
        #expect(try lock.seal(key, author: author, asksPerson: false).lock != box.lock)

        let otherAuthor = Keys.derivePublicKeyHex(from: Data(repeating: 9, count: 32))!
        let renamed = SealedKey(author: otherAuthor, asksPerson: false, lock: box.lock, stamp: box.stamp, encapsulated: box.encapsulated, box: box.box)
        #expect(throws: (any Error).self) { try lock.open(renamed, approval: nil) }
        let relaxed = SealedKey(author: author, asksPerson: true, lock: box.lock, stamp: box.stamp, encapsulated: box.encapsulated, box: box.box)
        #expect(throws: (any Error).self) { try lock.open(relaxed, approval: nil) }
        var bytes = box.box
        bytes[bytes.startIndex] ^= 1
        let altered = SealedKey(author: author, asksPerson: false, lock: box.lock, stamp: box.stamp, encapsulated: box.encapsulated, box: bytes)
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
        await #expect(throws: KeyManager.KeyFailure.leftover(raw)) { try await manager.sealStoredKey() }
        // The sealed copy is in use and the old one stays visible after a relaunch.
        #expect(await manager.protection == .enclave)
        let relaunched = KeyManager(keychain: keychain, lock: TestLock())
        await relaunched.loadStoredIdentity()
        #expect(await relaunched.readableCopyRemains)
        await #expect(throws: KeyManager.KeyFailure.leftover(raw)) { try await relaunched.removeKey() }
    }

    @Test func aDamagedSealedCopyNeverHidesAWorkingKey() async throws {
        let keychain = MemoryKeychain([raw: key, sealed: Data("damaged".utf8)])
        let manager = KeyManager(keychain: keychain, lock: TestLock())
        #expect(await manager.loadStoredIdentity().publicKey == author)
        let alone = KeyManager(keychain: MemoryKeychain([sealed: Data("damaged".utf8)]), lock: TestLock())
        #expect(await alone.loadStoredIdentity() == .unreadable)
    }

    // MARK: Only complete keys from this Mac reach the Secure Enclave

    /// CryptoKit stops the whole app when it gets a damaged handle. Never try this with the
    /// real Secure Enclave: this one only writes down what would have reached it.
    @Test func damageNeverReachesTheSecureEnclave() async throws {
        struct Simulated: Error {}
        let arrived = OSAllocatedUnfairLock(initialState: 0)
        let handle = Data((0..<284).map { UInt8(truncatingIfNeeded: $0 * 7) })
        let watch: @Sendable (Data, LAContext?) throws -> EnclaveLock.EnclaveKey = { data, _ in
            #expect(data == handle)
            arrived.withLock { $0 += 1 }
            throw Simulated()
        }
        let lock = EnclaveLock(mac: "this Mac", load: watch)
        let point = Data(repeating: 4, count: 65)
        let whole = SealedKey(author: author, asksPerson: false, lock: handle, stamp: lock.stamp(lock: handle, encapsulated: point),
                              encapsulated: point, box: Data(repeating: 5, count: 48))
        let stored = try JSONEncoder().encode(whole)

        /// How often a stored item gets to the Secure Enclave when the app wants to post.
        func visits(_ item: Data, with lock: EnclaveLock) async -> Int {
            let before = arrived.withLock { $0 }
            let manager = KeyManager(keychain: MemoryKeychain([sealed: item]), lock: lock)
            _ = await manager.loadStoredIdentity()
            _ = try? await manager.signNote(content: "never sent")
            return arrived.withLock { $0 } - before
        }

        #expect(await visits(stored, with: lock) == 1)
        #expect(await visits(stored, with: EnclaveLock(mac: "another Mac", load: watch)) == 0)
        #expect(await visits(stored, with: EnclaveLock(mac: nil, load: watch)) == 0)
        for length in 0..<stored.count { #expect(await visits(stored.prefix(length), with: lock) == 0) }
        var harmless = 0
        for index in stored.indices {
            for bit in 0..<8 {
                var damaged = stored
                damaged[index] ^= UInt8(1 << bit)
                guard await visits(damaged, with: lock) > 0 else { continue }
                // Only a change outside the Secure Enclave's own data may get this far.
                let read = try JSONDecoder().decode(SealedKey.self, from: damaged)
                #expect(read.lock == handle && read.encapsulated == point)
                harmless += 1
            }
        }
        #expect(harmless > 0)
    }

    @Test func aNewMacExplainsTheSealedKeyAndTakesTheBackup() async throws {
        let keychain = MemoryKeychain()
        try await KeyManager(keychain: keychain, lock: TestLock(mac: 1)).importKey(hexEncode(key))
        let lock = TestLock(mac: 2)
        let moved = KeyManager(keychain: keychain, lock: lock)
        #expect(await moved.loadStoredIdentity().publicKey == author)
        #expect(await !moved.opensHere)
        await #expect(throws: KeyManager.KeyFailure.cannotOpen) { try await moved.signNote(content: "hello") }
        // Nobody is asked for a fingerprint in vain.
        await #expect(throws: KeyManager.KeyFailure.cannotOpen) { try await moved.backup() }
        await #expect(throws: KeyManager.KeyFailure.cannotOpen) { try await moved.setAsksPerson(true) }
        #expect(lock.questions.isEmpty)

        try await moved.importKey(hexEncode(key))
        #expect(await moved.opensHere)
        #expect(try await moved.signNote(content: "hello").pubkey == author)
    }

    @Test func aSealedKeyFromAnotherMacNeverHidesAWorkingOne() async throws {
        let keychain = MemoryKeychain()
        try await KeyManager(keychain: keychain, lock: TestLock(mac: 1)).importKey(hexEncode(key))
        try keychain.set(key, account: raw)
        let moved = KeyManager(keychain: keychain, lock: TestLock(mac: 2))
        await moved.loadStoredIdentity()
        #expect(await moved.protection == .keychain)
        #expect(try await moved.signNote(content: "still me").pubkey == author)
        try await moved.sealStoredKey()
        #expect(await moved.protection == .enclave)
        #expect(Set(keychain.items.keys) == [sealed])
    }

    @Test func aRefusalIsRememberedUntilTheKeyOpensAgain() async throws {
        let lock = TestLock()
        let manager = KeyManager(keychain: MemoryKeychain(), lock: lock)
        try await manager.importKey(hexEncode(key))
        lock.set(refuses: true)
        await #expect(throws: KeyManager.KeyFailure.cannotOpen) { try await manager.signNote(content: "no") }
        #expect(await !manager.opensHere)
        lock.set()
        #expect(try await manager.signNote(content: "yes").pubkey == author)
        #expect(await manager.opensHere)
    }

    // MARK: Never delete a key without knowing whose it is

    @Test func anotherIdentityIsNeverMistakenForAnOldCopy() async throws {
        // Version 1.3.1 can't read a sealed key. Whoever goes back to it and adds another key has two.
        let keychain = MemoryKeychain()
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        try await manager.importKey(hexEncode(key))
        let second = Data(hexString: other)!
        let npub = try Keys.identity(from: second).npub
        try keychain.set(second, account: raw)
        #expect(await manager.readableCopyRemains)
        await #expect(throws: KeyManager.KeyFailure.otherIdentity(npub: npub)) { try await manager.removeReadableCopy() }
        // When sealing fails, a new key would need the place where the second one is.
        lock.set(corrupts: true)
        let before = keychain.items
        await #expect(throws: KeyManager.ImportError.self) { try await manager.importKey(String(repeating: "cd", count: 32)) }
        #expect(keychain.items == before)
        lock.set()
        try await manager.importKey(String(repeating: "cd", count: 32))
        #expect(keychain.items[raw] == second)
        // Removing the key in use brings up the other one.
        try await manager.removeKey()
        #expect(keychain.items == [raw: second])
        #expect(await manager.loadStoredIdentity().npub == npub)
        try await manager.removeKey()
        #expect(keychain.items.isEmpty)
    }

    @Test func anOldCopyGoesOnlyWhileTheSealedOneOpens() async throws {
        let keychain = MemoryKeychain()
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        try await manager.importKey(hexEncode(key))
        try await manager.setAsksPerson(true)
        try keychain.set(key, account: raw)
        lock.set(refuses: true)
        await #expect(throws: KeyManager.KeyFailure.cannotOpen) { try await manager.removeReadableCopy() }
        #expect(keychain.items[raw] == key)
        lock.set()
        try await manager.removeReadableCopy()
        #expect(Set(keychain.items.keys) == [sealed])
    }

    @Test func aKeyThatMacOSWontShowIsNeverDeleted() async throws {
        let old = MemoryKeychain([raw: key])
        old.deny(raw)
        let manager = KeyManager(keychain: old, lock: TestLock())
        #expect(await manager.loadStoredIdentity() == .denied)
        try await manager.importKey(other)
        #expect(old.items[raw] == key)
        await #expect(throws: KeyManager.KeyFailure.leftover(raw)) { try await manager.removeReadableCopy() }
        #expect(old.items[raw] == key)

        let vault = MemoryKeychain()
        try await KeyManager(keychain: vault, lock: TestLock()).importKey(hexEncode(key))
        vault.deny(sealed)
        let before = vault.items
        let locked = KeyManager(keychain: vault, lock: TestLock())
        #expect(await locked.loadStoredIdentity() == .denied)
        await #expect(throws: KeyManager.ImportError.self) { try await locked.importKey(other) }
        #expect(vault.items == before)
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

    @Test func anUnsealedKeyIsSealedAndAsksInOneStep() async throws {
        let keychain = MemoryKeychain([raw: key])
        let lock = TestLock()
        let manager = KeyManager(keychain: keychain, lock: lock)
        await manager.loadStoredIdentity()

        lock.set(declines: true)
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.sealStoredKey(asksPerson: true) }
        lock.set(corrupts: true)
        await #expect(throws: KeyManager.KeyFailure.verification) { try await manager.sealStoredKey(asksPerson: true) }
        #expect(keychain.items == [raw: key])
        #expect(await manager.protection == .keychain)

        lock.set()
        try await manager.sealStoredKey(asksPerson: true)
        #expect(Set(keychain.items.keys) == [sealed])
        #expect(await manager.protection == .enclaveAndPerson)
        #expect(lock.questions.count == 3)
        await #expect(throws: KeyManager.KeyFailure.declined) { try await manager.signNote(content: "no approval") }
        let approval = try #require(try await manager.approvePost())
        #expect(try await manager.signNote(content: "approved", approval: approval).pubkey == author)
        approval.end()
    }

    @Test func aKeyThatChangesDuringTheQuestionIsLeftAlone() async throws {
        let successor = Keys.derivePublicKeyHex(from: Data(hexString: other)!)
        for startsSealed in [false, true] {
            let keychain = MemoryKeychain(startsSealed ? [:] : [raw: key])
            let lock = TestLock()
            let manager = KeyManager(keychain: keychain, lock: lock)
            if startsSealed { try await manager.importKey(hexEncode(key)) } else { await manager.loadStoredIdentity() }
            lock.meanwhile { [other] in _ = try? await manager.importKey(other) }
            await #expect(throws: (any Error).self) {
                if startsSealed { try await manager.setAsksPerson(true) } else { try await manager.sealStoredKey(asksPerson: true) }
            }
            #expect(await manager.protection == .enclave)
            #expect(try await manager.signNote(content: "the new one").pubkey == successor)
            #expect(Set(keychain.items.keys) == [sealed])
        }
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
