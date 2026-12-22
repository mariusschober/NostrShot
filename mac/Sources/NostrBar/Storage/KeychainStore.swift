import Foundation
import Security

/// Thin wrapper over generic-password Keychain items.
protocol IdentityStore: Sendable {
    func get(_ account: String) throws -> Data?
    func set(_ data: Data, account: String) throws
    func remove(_ account: String)
    /// Whether an item exists. Never reads the secret, so macOS never asks.
    func contains(_ account: String) throws -> Bool
}

extension IdentityStore {
    func contains(_ account: String) throws -> Bool { try get(account) != nil }
}

struct KeychainStore: IdentityStore {
    enum KeychainError: Error {
        case unhandled(OSStatus)
    }

    let service: String

    func set(_ data: Data, account: String) throws {
        var query = baseQuery(account: account)
        let attributesToUpdate: [String: Any] = [kSecValueData as String: data]

        var status = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData as String] = data
            query[kSecAttrLabel as String] = "\(AppConstants.productName) private key"
            // Never offer this item to iCloud Keychain.
            query[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.unhandled(status) }
    }

    func get(_ account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unhandled(status) }
        guard let data = result as? Data else { throw KeychainError.unhandled(errSecDecode) }
        return data
    }

    func contains(_ account: String) throws -> Bool {
        let status = SecItemCopyMatching(baseQuery(account: account) as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw KeychainError.unhandled(status) }
        return true
    }

    func remove(_ account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
    }
}
