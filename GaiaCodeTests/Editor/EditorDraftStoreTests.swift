import CryptoKit
import Security
import os
import GaiaSDK
import XCTest
@testable import GaiaCode

final class EditorDraftStoreTests: XCTestCase {
    private func scope(server: String = FixtureServer().origin, authority: String = "account-a",
                       id: String = "session", target: String = "example", path: String = "README") throws -> EditorDraftScope {
        try fixture(server: server, authority: authority, id: id, target: target, path: path).scope
    }

    func fixture(server: String = FixtureServer().origin, authority: String = "account-a",
                 id: String = "session", target: String = "example", path: String = "README") throws
        -> (scope: EditorDraftScope, session: CodeSession, file: CodeFile) {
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
        let scope = try XCTUnwrap(EditorDraftScope(server: server, access: catalog, session: task, file: file))
        return (scope, task, file)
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
        let items = DraftKey.Keychain(service: "gaia-draft-test-" + testID)
        defer {
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: items.service,
                kSecUseDataProtectionKeychain as String: true
            ] as CFDictionary)
        }
        let store = EditorDraftStore(directory: directory, items: items)
        try await store.prepareForEditing()
        try await store.replace(context, previous: nil, with: draft)
        let reopened = EditorDraftStore(directory: directory, items: items)
        let restored = try await reopened.read(context, allowInteraction: true)
        XCTAssertEqual(restored?.text, draft.text)
        try await reopened.replace(context, previous: draft.id, with: nil)
        let removed = try await reopened.read(context)
        XCTAssertNil(removed)

        let profile = try XCTUnwrap(DebuggerPreferences.Scope(
            server: FixtureServer().origin, authority: "qa", session: testID))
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
        for other in try [scope(server: FixtureServer(host: "another.test").origin), scope(authority: "account-b"),
                          scope(id: "other"), scope(target: "other"), scope(path: "other")] {
            let hidden = try await reopened.read(other)
            XCTAssertNil(hidden)
        }
        do {
            try await reopened.replace(context, previous: nil, with: nil)
            XCTFail("A second window must not discard the original draft")
        } catch EditorDraftStore.Failure.conflict {
            let preserved = try await reopened.read(context)
            XCTAssertEqual(preserved?.id, draft.id)
        }
        try await reopened.replace(context, previous: draft.id, with: nil)
        let removed = try await reopened.read(context)
        XCTAssertNil(removed)
    }
    @MainActor
    func testSwitchDuringDebounceThenReopenAndDiscardOnlyOneDocument() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        let a = try fixture(path: "a/README.md")
        let b = try fixture(path: "b/README.md")
        let first = FileEditorViewModel(snapshot: a.session, file: a.file)
        let second = FileEditorViewModel(snapshot: b.session, file: b.file)
        let draftA = EditorDraftViewModel(scope: a.scope, store: store)
        let draftB = EditorDraftViewModel(scope: b.scope, store: store)
        await draftA.restore(into: first)
        await draftB.restore(into: second)
        first.text = "interim"
        draftA.checkpoint(first)
        second.text = "B 👩‍💻\r\n"
        draftB.checkpoint(second)
        first.text = "# Latest\r\ne\u{301}"
        draftA.checkpoint(first)
        XCTAssertFalse(draftA.saved)
        let keptB = await draftB.flush(second)
        let keptA = await draftA.flush(first)
        XCTAssertTrue(keptA && keptB && draftA.saved && draftB.saved)
        let originalB = try await store.read(b.scope)
        let confirmed = await draftB.flush(second)
        XCTAssertTrue(confirmed)
        let reopened = EditorDraftStore(directory: dir, key: { _ in key })
        let copy = FileEditorViewModel(snapshot: a.session, file: a.file)
        let restoredA = EditorDraftViewModel(scope: a.scope, store: reopened)
        await restoredA.restore(into: copy)
        XCTAssertEqual(Array(copy.text.utf8), Array(first.text.utf8))
        copy.text = "discard immediately"
        restoredA.checkpoint(copy)
        let removed = await restoredA.remove()
        XCTAssertTrue(removed)
        XCTAssertFalse(restoredA.pendingWrite)
        let cleared = try await reopened.read(a.scope)
        let retained = try await reopened.read(b.scope)
        XCTAssertNil(cleared)
        XCTAssertEqual(retained?.id, originalB?.id)
        XCTAssertEqual(retained?.text, second.text)
    }

    @MainActor
    func testStaleWindowCannotClaimOrDeleteAnotherWindowsDraft() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        let f = try fixture()
        let editor = FileEditorViewModel(snapshot: f.session, file: f.file)
        let local = EditorDraftViewModel(scope: f.scope, store: store)
        await local.restore(into: editor)
        editor.text = "mine"
        let kept = await local.flush(editor)
        XCTAssertTrue(kept)
        let previous = try await store.read(f.scope)
        let other = EditorDraft(id: UUID(), review: "one", revision: "first", text: "other")
        try await store.replace(f.scope, previous: previous?.id, with: other)
        let stale = await local.flush(editor)
        XCTAssertFalse(stale || local.saved)
        XCTAssertEqual(local.issue, .conflict)
        XCTAssertFalse(local.canRetry)
        let discarded = await local.remove()
        XCTAssertFalse(discarded)
        await local.retry(editor)
        let retained = try await store.read(f.scope)
        XCTAssertEqual(retained?.id, other.id)
        XCTAssertEqual(editor.text, "mine")
        try await store.replace(f.scope, previous: other.id, with: nil)
        await local.retry(editor)
        XCTAssertEqual(local.issue, .missingDraft)
        XCTAssertFalse(local.canRetry)
        let missing = try await store.read(f.scope)
        XCTAssertNil(missing)
    }

    @MainActor
    func testLockedRestoreKeepsBothCopiesThenExplicitAdoptionAndCleanupRetry() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let status = OSAllocatedUnfairLock(initialState: errSecSuccess)
        let store = EditorDraftStore(directory: dir) { _ in
            let value = status.withLock { $0 }
            guard value == errSecSuccess else { throw DraftKey.Failure.keychain(value) }
            return key
        }
        let f = try fixture()
        let old = EditorDraft(id: UUID(), review: "older", revision: "first", text: "protected")
        try await store.replace(f.scope, previous: nil, with: old)
        let editor = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        status.withLock { $0 = errSecInteractionNotAllowed }
        await draft.restore(into: editor)
        XCTAssertEqual(draft.issue, .locked)
        XCTAssertEqual(draft.keychainStatus, errSecInteractionNotAllowed)
        editor.text = "started while locked"
        status.withLock { $0 = errSecMissingEntitlement }
        await draft.retry(editor)
        XCTAssertEqual(draft.issue, .missingEntitlement)
        status.withLock { $0 = errSecSuccess }
        await draft.retry(editor)
        XCTAssertEqual(editor.text, "started while locked")
        XCTAssertEqual(draft.older?.id, old.id)
        draft.useOlderDraft(in: editor)
        let protected = await draft.flush(editor)
        XCTAssertTrue(protected)
        let updated = try await store.read(f.scope)
        XCTAssertEqual(updated?.text, old.text)
        XCTAssertEqual(updated?.review, "one")
        status.withLock { $0 = errSecInteractionNotAllowed }
        let removed = await draft.remove()
        XCTAssertFalse(removed)
        XCTAssertEqual(draft.issue, .locked)
        status.withLock { $0 = errSecSuccess }
        let retried = await draft.remove()
        XCTAssertTrue(retried)
        let cleared = try await store.read(f.scope)
        XCTAssertNil(cleared)
    }

    @MainActor
    func testRetryAfterUnlockRequiresReviewBeforeSupersedingSameRevisionDraft() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let locked = OSAllocatedUnfairLock(initialState: false)
        let store = EditorDraftStore(directory: dir) { _ in
            if locked.withLock({ $0 }) { throw DraftKey.Failure.keychain(errSecInteractionNotAllowed) }
            return key
        }
        let f = try fixture()
        let protected = EditorDraft(id: UUID(), review: "one", revision: "first", text: "from another launch")
        try await store.replace(f.scope, previous: nil, with: protected)
        let editor = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        locked.withLock { $0 = true }
        await draft.restore(into: editor)
        editor.text = "typed before unlock"
        locked.withLock { $0 = false }
        let removed = await draft.remove()
        XCTAssertFalse(removed)
        await draft.retry(editor)
        XCTAssertEqual(draft.older?.id, protected.id)
        XCTAssertEqual(editor.text, "typed before unlock")
        let unconfirmed = await draft.flush(editor)
        XCTAssertFalse(unconfirmed)
        draft.keepCurrentEdits(in: editor)
        let kept = await draft.flush(editor)
        XCTAssertTrue(kept)
        let result = try await store.read(f.scope)
        XCTAssertEqual(result?.text, editor.text)
        XCTAssertNil(draft.older)
    }

    @MainActor
    func testMissingKeyAndCorruptStorageNeverReplaceProtectedData() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let f = try fixture()
        let old = EditorDraft(id: UUID(), review: "one", revision: "first", text: "protected")
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        try await store.replace(f.scope, previous: nil, with: old)
        let missing = EditorDraftStore(directory: dir) { create in
            XCTAssertFalse(create, "Never create a replacement key while a protected record exists")
            throw DraftKey.Failure.keychain(errSecItemNotFound)
        }
        let other = try fixture(path: "another")
        let editor = FileEditorViewModel(snapshot: other.session, file: other.file)
        let local = EditorDraftViewModel(scope: other.scope, store: missing)
        await local.restore(into: editor)
        editor.text = "new"
        let kept = await local.flush(editor)
        XCTAssertFalse(kept)
        XCTAssertEqual(local.issue, .missingKey)
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: url)
        let truncated = Data(bytes.prefix(7))
        try truncated.write(to: url, options: .atomic)
        let model = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        await draft.restore(into: model)
        XCTAssertEqual(draft.issue, .corrupt)
        let discarded = await draft.remove()
        XCTAssertFalse(discarded)
        XCTAssertEqual(try Data(contentsOf: url), truncated)
        try bytes.write(to: url, options: .atomic)
        await draft.retry(model)
        XCTAssertTrue(draft.saved)
        XCTAssertEqual(model.text, old.text)
        draft.invalidate()
        XCTAssertNil(draft.scope)
        XCTAssertNil(draft.older)
        XCTAssertFalse(draft.saved || draft.ready)
        let stale = await draft.flush(model)
        XCTAssertFalse(stale)
        let retained = try await store.read(f.scope)
        XCTAssertEqual(retained?.id, old.id)
    }

    @MainActor
    func testInFlightCheckpointCannotRestoreDiscardedOrExpiredData() async throws {
        for expire in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let key = SymmetricKey(size: .bits256)
            let lookup = expectation(description: "First draft write reached the protected key")
            let release = DispatchSemaphore(value: 0)
            let first = OSAllocatedUnfairLock(initialState: true)
            let store = EditorDraftStore(directory: dir) { _ in
                if first.withLock({ value in defer { value = false }; return value }) {
                    lookup.fulfill()
                    guard release.wait(timeout: .now() + 5) == .success else { throw DraftKey.Failure.unavailable }
                }
                return key
            }
            let f = try fixture()
            let editor = FileEditorViewModel(snapshot: f.session, file: f.file)
            let draft = EditorDraftViewModel(scope: f.scope, store: store)
            await draft.restore(into: editor)
            editor.text = "interim"
            draft.checkpoint(editor, immediately: true)
            await fulfillment(of: [lookup], timeout: 4)
            XCTAssertFalse(draft.saved)
            if expire {
                draft.invalidate()
                release.signal()
                draft.checkpoint(editor, immediately: true)
            } else {
                editor.text = "latest"
                draft.checkpoint(editor, immediately: true)
                release.signal()
                let kept = await draft.flush(editor)
                XCTAssertTrue(kept)
                let latest = try await store.read(f.scope)
                XCTAssertEqual(latest?.text, editor.text)
                let removed = await draft.remove()
                XCTAssertTrue(removed)
            }
            let cleared = try await store.read(f.scope)
            XCTAssertNil(cleared)
            XCTAssertFalse(draft.saved || draft.pendingWrite)
        }
    }

    @MainActor
    func testVersionOneRecordRestoresWithoutMigrationOrRewrite() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = SymmetricKey(size: .bits256)
        let f = try fixture()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let context = try encoder.encode(f.scope)
        let filename = SHA256.hash(data: context).map { String(format: "%02x", $0) }.joined()
        let url = dir.appending(path: filename)
        let legacy = Data(#"{"id":"DA9724B6-F5CD-4983-8BBF-F95B82259F48","review":"one","revision":"first","text":"legacy"}"#.utf8)
        let bytes = try XCTUnwrap(AES.GCM.seal(legacy, using: key, authenticating: context).combined)
        try bytes.write(to: url, options: .atomic)
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        let editor = FileEditorViewModel(snapshot: f.session, file: f.file)
        let draft = EditorDraftViewModel(scope: f.scope, store: store)
        await draft.restore(into: editor)
        XCTAssertEqual(editor.text, "legacy")
        let protected = await draft.flush(editor)
        XCTAssertTrue(protected)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testExactUnicodeAndCasePathsAcrossManyDocuments() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let store = EditorDraftStore(directory: dir, key: { _ in key })
        let paths = ["café", "cafe\u{301}", "Alpha", "alpha"] + (0..<96).map { "\($0)/README.md" }
        for (index, path) in paths.enumerated() {
            let draft = EditorDraft(id: UUID(), review: "one", revision: "first", text: String(index))
            try await store.replace(scope(path: path), previous: nil, with: draft)
        }
        let reopened = EditorDraftStore(directory: dir, key: { _ in key })
        for (index, path) in paths.enumerated() {
            let restored = try await reopened.read(scope(path: path))
            XCTAssertEqual(restored?.text, String(index))
        }
    }
}
