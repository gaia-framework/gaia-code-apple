import CryptoKit
import Foundation
import GaiaSDK
import Security

/// Only signing material and installation-bound recovery state live here. Never save a bearer.
actor TrustedPairingStore {
    enum Failure: Error, Equatable {
        case locked, missing, replaced, invalid, unavailable
    }

    struct Selection: Codable, Equatable, Sendable {
        let task: String
        let authority: Data
        let target: Data?
        var draft = ""
    }

    struct Saved: Sendable {
        let endpoint: URL
        let id: String
        let label: String
        let pending: CodeDeviceEnrollment?
        let selection: Selection?
    }

    private struct Registration: Codable, Sendable {
        let endpoint: URL
        let id: String
        let label: String
        let key: SigningKey
        let removal: CodeDeviceRemoval
        var pending: CodeDeviceEnrollment?
        var selection: Selection?

        var metadata: Saved {
            Saved(endpoint: endpoint, id: id, label: label, pending: pending, selection: selection)
        }
    }

    private struct Vault: Codable {
        var device: Registration?
        var removals: [CodeDeviceRemoval] = []
    }

    struct SigningKey: Codable, Sendable {
        private let enclave: Bool
        private let representation: Data
        let publicKey: Data

        init() throws {
            enclave = SecureEnclave.isAvailable
            if enclave {
                guard let access = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil
                ) else { throw Failure.unavailable }
                let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
                representation = key.dataRepresentation
                publicKey = key.publicKey.x963Representation
            } else {
                let key = P256.Signing.PrivateKey()
                representation = key.rawRepresentation
                publicKey = key.publicKey.x963Representation
            }
        }

        func signature(_ value: Data) throws -> Data {
            if enclave {
                let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: representation)
                return try key.signature(for: value).rawRepresentation
            }
            let key = try P256.Signing.PrivateKey(rawRepresentation: representation)
            return try key.signature(for: value).rawRepresentation
        }
    }

    protocol Items: Sendable {
        func read() throws -> Data?
        func replace(_ data: Data?) throws
    }

    struct Keychain: Items {
        var service = (Bundle.main.bundleIdentifier ?? "GaiaCode") + ".trusted-code-device"
        private var query: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: "v1",
                kSecAttrService as String: service,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrSynchronizable as String: false
            ]
        }

        func read() throws -> Data? {
            var request = query
            request[kSecReturnData as String] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &value)
            if status == errSecItemNotFound { return nil }
            try check(status)
            guard let data = value as? Data else { throw Failure.invalid }
            return data
        }

        func replace(_ data: Data?) throws {
            guard let data else {
                let status = SecItemDelete(query as CFDictionary)
                if status != errSecItemNotFound { try check(status) }
                return
            }
            let fields: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
            if status == errSecItemNotFound {
                try check(SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil))
            } else {
                try check(status)
            }
        }

        private func check(_ status: OSStatus) throws {
            switch status {
            case errSecSuccess: return
            case errSecNotAvailable, errSecInteractionNotAllowed, errSecAuthFailed: throw Failure.locked
            case errSecDecode: throw Failure.invalid
            default: throw Failure.unavailable
            }
        }
    }

    private let items: any Items
    init(items: any Items = Keychain()) { self.items = items }

    private func load() throws -> Vault {
        guard let data = try items.read() else { return Vault() }
        do { return try JSONDecoder().decode(Vault.self, from: data) }
        catch { throw Failure.invalid }
    }

    private func commit(_ vault: Vault) throws {
        let empty = vault.device == nil && vault.removals.isEmpty
        try items.replace(empty ? nil : JSONEncoder().encode(vault))
    }

    func current() throws -> Saved? { try load().device?.metadata }

    func register(endpoint: URL, label: String, key: SigningKey, enrollment: CodeDeviceEnrollment) async throws -> Saved {
        let device = try CodeDevice(endpoint: endpoint, id: enrollment.id) { try key.signature($0) }
        let removal = try await device.removal()
        try Task.checkCancellation()
        var vault = try load()
        guard vault.device == nil else { throw Failure.replaced }
        let registration = Registration(endpoint: endpoint, id: enrollment.id, label: label,
                                        key: key, removal: removal, pending: enrollment)
        vault.device = registration
        try commit(vault)
        return registration.metadata
    }

    func identity(_ saved: Saved) throws -> CodeDevice {
        try CodeDevice(endpoint: saved.endpoint, id: saved.id) { [self] value in
            try await sign(value, for: saved)
        }
    }

    private func sign(_ value: Data, for saved: Saved) throws -> Data {
        guard let device = try load().device, device.id == saved.id,
              device.endpoint == saved.endpoint else { throw Failure.missing }
        do { return try device.key.signature(value) }
        catch let error as NSError where error.code == Int(errSecInteractionNotAllowed)
            || error.code == Int(errSecNotAvailable) { throw Failure.locked }
        catch { throw Failure.unavailable }
    }

    func approved(id: String) throws -> Saved {
        var vault = try load()
        guard var device = vault.device, device.id == id else { throw Failure.replaced }
        if device.pending != nil {
            device.pending = nil
            vault.device = device
            try commit(vault)
        }
        return device.metadata
    }

    func remember(_ selection: Selection?, id: String) throws {
        var vault = try load()
        guard let device = vault.device, device.id == id, device.pending == nil else { throw Failure.replaced }
        guard device.selection != selection else { return }
        vault.device?.selection = selection
        try commit(vault)
    }

    /// Replace the key and last task with a revocation-only proof in one Keychain operation.
    func forget(id: String, revoked: Bool = false) throws {
        var vault = try load()
        guard let device = vault.device, device.id == id else { throw Failure.replaced }
        vault.device = nil
        if !revoked { vault.removals.append(device.removal) }
        try commit(vault)
    }

    func pendingRemovals() throws -> [CodeDeviceRemoval] { try load().removals }

    func delivered(_ entry: CodeDeviceRemoval) throws {
        var vault = try load()
        vault.removals.removeAll { $0.id == entry.id && $0.endpoint == entry.endpoint }
        try commit(vault)
    }
}
