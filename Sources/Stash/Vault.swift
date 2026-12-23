import CryptoKit
import Foundation
import Security

/// AES-GCM encryption for everything Stash writes to disk.
struct Vault: Sendable {
    let key: SymmetricKey

    func seal(_ data: Data) throws -> Data {
        // `combined` is only nil for non-default nonce sizes, which we never use.
        try AES.GCM.seal(data, using: key).combined!
    }

    func open(_ data: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}

struct KeychainError: Error {
    let status: OSStatus
}

/// Keeps the encryption key in the login keychain.
enum KeychainKey {
    /// Returns the stored key, creating one only when none exists. Any other failure
    /// (locked keychain, access denied) throws, so an existing key is never replaced.
    static func loadOrCreate(service: String = "dev.local.stash") throws -> SymmetricKey {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "history-key",
        ]
        var query = base
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }

        let key = SymmetricKey(size: .bits256)
        var attributes = base
        attributes[kSecAttrLabel as String] = "Stash history key"
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        return key
    }
}
