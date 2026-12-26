import CryptoKit
#if os(macOS)
import Security
#endif
import GaiaSDK
import XCTest
@testable import GaiaCode

final class EditorDraftStoreTests: XCTestCase {
    private func scope(server: String = "https://example.test", authority: String = "account-a",
                       id: String = "session", target: String = "example", path: String = "README") throws -> EditorDraftScope {
        let decoder = JSONDecoder()
        let catalog = try decoder.decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":true,"canReview":true,"interactive":true,
             "draftScope":"\(authority)","targets":[{"id":"\(target)","name":"Demo","branch":"main","host":"QA"}]}
            """.utf8))
        let file = try decoder.decode(CodeFile.self, from: Data("""
            {"path":"\(path)","content":"hello","revision":"first"}
            """.utf8))
        let task = try decoder.decode(CodeSession.self, from: Data("""
            {"id":"\(id)","targetId":"\(target)","title":"Demo","repository":"Demo","branch":"main","host":"QA",
             "model":"fixture","state":"review","version":1,"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"one","diff":"+Test","truncated":false,"checks":[]}}
            """.utf8))
        return try XCTUnwrap(EditorDraftScope(server: server, access: catalog, session: task, file: file))
    }

    #if os(macOS)
    func testSignedMacProtectsDraftsAndDebuggerPreferences() async throws {
        let task = try XCTUnwrap(SecTaskCreateFromSelf(nil))
        func entitlement(_ name: String) -> Any? {
            SecTaskCopyValueForEntitlement(task, name as CFString, nil)
        }
        guard entitlement("com.apple.developer.team-identifier") != nil else {
            throw XCTSkip("Run with development signing to exercise the macOS Data Protection Keychain.")
        }
        let appID = try XCTUnwrap(entitlement("com.apple.application-identifier") as? String)
        XCTAssertEqual(entitlement("keychain-access-groups") as? [String], [appID])
        let testID = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: testID)
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = try scope(id: testID)
        let draft = EditorDraft(id: UUID(), review: "one", revision: "first", text: "Mac draft fixture")
        try await EditorDraftStore(directory: directory).replace(context, previous: nil, with: draft)
        let reopened = EditorDraftStore(directory: directory)
        let restored = try await reopened.read(context)
        XCTAssertEqual(restored?.text, draft.text)
        try await reopened.replace(context, previous: draft.id, with: nil)
        let removed = try await reopened.read(context)
        XCTAssertNil(removed)

        let profile = try XCTUnwrap(DebuggerPreferences.Scope(
            server: "https://example.test", authority: "qa", session: testID))
        var launch = DebuggerDraft()
        launch.path = "src/example.js"
        let preferences = DebuggerPreferences()
        try await preferences.save(launch, in: profile)
        do {
            launch.breakpoints = "3"
            try await preferences.save(launch, in: profile)
            let saved = try await DebuggerPreferences().load(profile)
            XCTAssertEqual(saved, launch)
        } catch {
            try? await preferences.save(nil, in: profile)
            throw error
        }
        try await preferences.save(nil, in: profile)
        let deleted = try await preferences.load(profile)
        XCTAssertNil(deleted)
    }
    #endif

    func testEncryptedStorageIsolationAndRemoval() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        let context = try scope()
        let draft = EditorDraft(id: UUID(), review: "one", revision: "first", text: "only in the draft")
        try await store.replace(context, previous: nil, with: draft)
        let bytes = try Data(contentsOf: XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir,
            includingPropertiesForKeys: nil).first))
        XCTAssertNil(bytes.range(of: Data(draft.text.utf8)))
        let reopened = EditorDraftStore(directory: dir, key: { _ in key })
        let recovered = try await reopened.read(context)
        XCTAssertEqual(recovered?.text, draft.text)
        for other in try [scope(server: "https://another.test"), scope(authority: "account-b"),
                          scope(id: "other"), scope(target: "other"), scope(path: "other")] {
            let hidden = try await reopened.read(other)
            XCTAssertNil(hidden)
        }
        do {
            try await reopened.replace(context, previous: nil, with: nil)
            XCTFail("A second window must not discard the original draft")
        } catch EditorDraftStore.Failure.conflict {}
        try await reopened.replace(context, previous: draft.id, with: nil)
        let removed = try await reopened.read(context)
        XCTAssertNil(removed)
    }
}
