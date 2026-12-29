import CryptoKit
import Foundation
import Security

/// The device-only Keychain item holds a random encryption key, never an
/// account token or file contents. The key is unavailable while locked.
enum DraftKey {
    enum Failure: Error {
        case unavailable
        // Keep the status, never the query, account, key or SecItem result.
        case keychain(OSStatus)
    }

    static func load(create: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "GaiaCode") + ".editor-drafts",
            kSecAttrAccount as String: "v1",
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false
        ]
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        if status == errSecSuccess { throw Failure.keychain(errSecDecode) }
        guard status == errSecItemNotFound, create else { throw Failure.keychain(status) }
        let key = SymmetricKey(size: .bits256)
        var insert = query
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        insert[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(insert as CFDictionary, nil)
        if added == errSecDuplicateItem { return try load(create: false) }
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        return key
    }
}
