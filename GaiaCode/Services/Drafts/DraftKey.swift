import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Confined to EditorDraftStore. Reuse the authentication context across
/// checkpoints, never an unwrapped key that would outlive a device lock.
final class DraftKey {
    enum Failure: Error {
        case unavailable
        // Keep the status, never the query, account, key or SecItem result.
        case keychain(OSStatus)
    }

    enum Account: String { case legacy = "v1", protected = "v2" }

    protocol Items: Sendable {
        func read(_ account: Account, context: LAContext) throws -> SymmetricKey?
        func insert(_ key: SymmetricKey, context: LAContext) throws
        func removeLegacy() throws
    }

    private let items: any Items
    private var context = LAContext()
    private var checkedLegacy = false

    init(items: any Items = Keychain()) {
        self.items = items
    }

    func load(create: Bool, allowInteraction: Bool) throws -> SymmetricKey {
        context.localizedReason = "Unlock encrypted editor drafts on this device."
        context.interactionNotAllowed = !allowInteraction
        do {
            return try loadProtected(create: create)
        } catch {
            // Canceled or expired contexts must not prevent an explicit retry.
            context.invalidate()
            context = LAContext()
            throw error
        }
    }

    private func loadProtected(create: Bool) throws -> SymmetricKey {
        if let key = try items.read(.protected, context: context) {
            if !checkedLegacy {
                // Resume an interrupted upgrade only after authenticated readback.
                try finishMigration(from: items.read(.legacy, context: context), to: key)
            }
            return key
        }
        guard !context.interactionNotAllowed else { throw Failure.keychain(errSecInteractionNotAllowed) }
        let legacy = try items.read(.legacy, context: context)
        guard create || legacy != nil else { throw Failure.keychain(errSecItemNotFound) }
        try Task.checkCancellation()
        try items.insert(legacy ?? SymmetricKey(size: .bits256), context: context)
        // Access control is add-only. Never remove v1 or use even a freshly
        // generated key until the protected item has actually been unlocked.
        guard let key = try items.read(.protected, context: context) else { throw Failure.keychain(errSecDecode) }
        try finishMigration(from: legacy, to: key)
        return key
    }

    private func finishMigration(from legacy: SymmetricKey?, to key: SymmetricKey) throws {
        if let legacy {
            guard key == legacy else { throw Failure.keychain(errSecDecode) }
            try items.removeLegacy()
        }
        checkedLegacy = true
    }

    struct Keychain: Items {
        var service = (Bundle.main.bundleIdentifier ?? "GaiaCode") + ".editor-drafts"

        private func query(_ account: Account) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account.rawValue,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrSynchronizable as String: false
            ]
        }

        func read(_ account: Account, context: LAContext) throws -> SymmetricKey? {
            var request = query(account)
            request[kSecUseAuthenticationContext as String] = context
            request[kSecReturnData as String] = true
            var item: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else { throw Failure.keychain(status) }
            guard let bytes = item as? Data, bytes.count == 32 else { throw Failure.keychain(errSecDecode) }
            return SymmetricKey(data: bytes)
        }

        func insert(_ key: SymmetricKey, context: LAContext) throws {
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil
            ) else { throw Failure.unavailable }
            var insert = query(.protected)
            insert[kSecAttrAccessControl as String] = access
            insert[kSecUseAuthenticationContext as String] = context
            insert[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            let status = SecItemAdd(insert as CFDictionary, nil)
            // A concurrent creator won. The caller reads back the actual key.
            guard status == errSecSuccess || status == errSecDuplicateItem else { throw Failure.keychain(status) }
        }

        func removeLegacy() throws {
            let status = SecItemDelete(query(.legacy) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
        }
    }
}
