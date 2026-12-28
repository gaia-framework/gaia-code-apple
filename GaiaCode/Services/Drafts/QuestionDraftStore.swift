import CryptoKit
import Foundation
import GaiaCodeReview
import GaiaSDK
import Security

/// Owns this pairing's local question drafts. Each Keychain item is bound to
/// a deployment, authority, session and group. No text goes into UserDefaults.
actor QuestionDraftStore {
    private struct Scope: Hashable, Sendable {
        let service: String
        let account: String

        init?(server: String, authority: String?, session: String, group: String) {
            guard !server.isEmpty, let authority, !authority.isEmpty,
                  !session.isEmpty, !group.isEmpty else { return nil }
            service = QuestionDraftStore.service(server, authority)
            account = QuestionDraftStore.digest([session, group])
        }

        var query: [String: Any] {
            var fields = QuestionDraftStore.query(service)
            fields[kSecAttrAccount as String] = account
            return fields
        }
    }

    private static func digest(_ components: [String]) -> String {
        let context = components.map { "\($0.utf8.count):\($0)" }.joined()
        return Data(SHA256.hash(data: Data(context.utf8))).base64EncodedString()
    }

    private static func service(_ server: String, _ authority: String) -> String {
        let prefix = Bundle.main.bundleIdentifier ?? "GaiaCode"
        return prefix + ".question-drafts." + digest([server, authority])
    }

    private static func query(_ service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false
        ]
    }

    private var disconnected = false
    private var active = Set<Scope>()

    nonisolated func storage(server: String, catalog: CodeCapabilities, session: CodeSession) -> CodeQuestionDraftStorage? {
        guard catalog.available, catalog.groupedQuestions == true, let question = session.question, question.validGroup,
              let scope = Scope(server: server, authority: catalog.draftScope, session: session.id, group: question.id)
        else { return nil }
        return CodeQuestionDraftStorage(
            read: { try await self.read(scope) },
            write: { try await self.write($0, in: scope) },
            clear: { await self.remove(scope) }
        )
    }

    private func read(_ scope: Scope) throws -> Data? {
        try Task.checkCancellation()
        guard !disconnected else { return nil }
        active.insert(scope)
        var request = scope.query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw DraftKey.Failure.unavailable }
        return data
    }

    private func write(_ data: Data, in scope: Scope) throws {
        try Task.checkCancellation()
        guard !disconnected, active.contains(scope) else { return }
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        let request = scope.query
        let result = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if result == errSecItemNotFound {
            let insert = request.merging(fields) { _, new in new }
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw DraftKey.Failure.unavailable }
        } else if result != errSecSuccess {
            throw DraftKey.Failure.unavailable
        }
    }

    private func remove(_ scope: Scope) {
        // A disappearing sheet can flush after a server-side voice submission.
        active.remove(scope)
        SecItemDelete(scope.query as CFDictionary)
    }

    func completed(server: String, authority: String?, session: String, group: String) {
        if let scope = Scope(server: server, authority: authority, session: session, group: group) {
            remove(scope)
        }
    }

    func disconnect(server: String, authority: String?) {
        disconnected = true
        active.removeAll()
        guard !server.isEmpty, let authority, !authority.isEmpty else { return }
        SecItemDelete(Self.query(Self.service(server, authority)) as CFDictionary)
    }
}
