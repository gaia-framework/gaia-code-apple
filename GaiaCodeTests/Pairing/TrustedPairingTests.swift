import CryptoKit
import GaiaSDK
import XCTest
@testable import GaiaCode

final class TrustedPairingTests: XCTestCase {
    private let endpoint: URL = {
        var address = URLComponents()
        address.scheme = "https"
        address.host = "fixture.invalid"
        address.path = ["", "api", "v1"].joined(separator: "/")
        return address.url!
    }()
    private let id = String(repeating: "a", count: 64)

    private final class Memory: TrustedPairingStore.Items, @unchecked Sendable {
        private let lock = NSLock()
        private var data: Data?
        private var locked = false
        func setLocked(_ value: Bool) { lock.withLock { locked = value } }
        func read() throws -> Data? {
            try lock.withLock {
                guard !locked else { throw TrustedPairingStore.Failure.locked }
                return data
            }
        }
        func replace(_ data: Data?) throws {
            try lock.withLock {
                guard !locked else { throw TrustedPairingStore.Failure.locked }
                self.data = data
            }
        }
    }

    private func enrollment() throws -> CodeDeviceEnrollment {
        let object = ["id": id, "expiresAt": "2099-01-01T00:00:00Z", "verificationCode": "000123"]
        return try JSONDecoder().decode(CodeDeviceEnrollment.self, from: JSONEncoder().encode(object))
    }

    func testLockedReadAndStaleForgetCannotRemoveAnotherDevice() async throws {
        let items = Memory()
        let store = TrustedPairingStore(items: items)
        let saved = try await store.register(endpoint: endpoint, label: "QA", key: .init(), enrollment: enrollment())
        let identity = try await store.identity(saved)
        items.setLocked(true)
        do { _ = try await identity.removal(); XCTFail("Signed while locked") }
        catch { guard case TrustedPairingStore.Failure.locked = error else { throw error } }
        items.setLocked(false)
        do { try await store.forget(id: "old"); XCTFail("Removed a replacement") }
        catch { guard case TrustedPairingStore.Failure.replaced = error else { throw error } }
        let restored = try await store.current()
        XCTAssertEqual(restored?.pending?.verificationCode, "000123")
        let approved = try await store.approved(id: id)
        XCTAssertNil(approved.pending)
        try await store.forget(id: id)
        do { _ = try await identity.removal(); XCTFail("Stale handle signed after logout") }
        catch { guard case TrustedPairingStore.Failure.missing = error else { throw error } }
        let pending = try await store.pendingRemovals()
        XCTAssertEqual(pending.first?.id, id)
        let state = try XCTUnwrap(items.read())
        let text = String(decoding: state, as: UTF8.self)
        XCTAssertFalse(text.contains("representation"))
        XCTAssertFalse(text.contains("verificationCode"))
        try await store.delivered(XCTUnwrap(pending.first))
        XCTAssertNil(try items.read())
    }

    func testSigningKeyAndDeviceOnlyKeychainSurviveStoreRecreation() async throws {
        let items = TrustedPairingStore.Keychain(service: "org.gaiaframework.CodePilot.qa.\(UUID().uuidString)")
        defer { try? items.replace(nil) }
        let key = try TrustedPairingStore.SigningKey()
        let first = TrustedPairingStore(items: items)
        _ = try await first.register(endpoint: endpoint, label: "Fixture", key: key, enrollment: enrollment())
        _ = try await first.approved(id: id)
        let selection = TrustedPairingStore.Selection(task: "task", authority: Data([1]), target: nil, draft: "Unsent")
        try await first.remember(selection, id: id)
        let next = TrustedPairingStore(items: items)
        let saved = try await next.current()
        XCTAssertEqual(saved?.selection, selection)
        let identity = try await next.identity(XCTUnwrap(saved))
        let removal = try await identity.removal()
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(removal)) as? [String: String]
        let text = try XCTUnwrap(encoded?["signature"]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/") + "=="
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: XCTUnwrap(Data(base64Encoded: text)))
        let publicKey = try P256.Signing.PublicKey(x963Representation: key.publicKey)
        XCTAssertTrue(publicKey.isValidSignature(signature, for: Data("GAIA-Code-forget-v1.\(id).offline".utf8)))
        try await next.forget(id: id, revoked: true)
        XCTAssertNil(try items.read())
    }
}
