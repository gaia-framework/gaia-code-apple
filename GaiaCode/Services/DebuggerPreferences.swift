import CryptoKit
import Foundation
import Security

/// Only launch fields are retained. No screenshot, condition, variable, watch,
/// pairing code, command, or other program data enters this record.
actor DebuggerPreferences {
    static let shared = DebuggerPreferences()

    struct Scope: Sendable {
        let account: String

        init?(server: String, authority: String?, session: String) {
            guard !server.isEmpty, let authority, !authority.isEmpty, !session.isEmpty,
                let context = try? JSONEncoder().encode([server, authority, session])
            else { return nil }
            account = Data(SHA256.hash(data: context)).base64EncodedString()
        }
    }

    private func query(_ scope: Scope) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "GaiaCode") + ".debug-launch",
            kSecAttrAccount as String: scope.account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
        ]
    }

    func load(_ scope: Scope) throws -> DebuggerDraft? {
        var request = query(scope)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw DraftKey.Failure.unavailable }
        return try JSONDecoder().decode(DebuggerDraft.self, from: data)
    }

    func save(_ draft: DebuggerDraft?, in scope: Scope) throws {
        let request = query(scope)
        guard let draft else {
            let status = SecItemDelete(request as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw DraftKey.Failure.unavailable }
            return
        }
        let data = try JSONEncoder().encode(draft)
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data,
        ]
        let result = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if result == errSecItemNotFound {
            let insert = request.merging(fields) { _, new in new }
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw DraftKey.Failure.unavailable }
        } else if result != errSecSuccess {
            throw DraftKey.Failure.unavailable
        }
    }
}
