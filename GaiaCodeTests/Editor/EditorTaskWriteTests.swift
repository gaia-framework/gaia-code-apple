import CryptoKit
import GaiaSDK
import XCTest
@testable import GaiaCode

private actor TaskEditingFixture: FileEditing {
    enum Fault { case changedOwner, changedTarget, renamed, missing, staleBody, conflict, lostAfterCommit }
    private var fault: Fault?
    private var version = 1
    private var bodies: [String: String] = [:]
    private var revisions: [String: Int] = [:]
    private var inFlight = 0
    private(set) var peak = 0
    private(set) var attempts: [Int] = []

    func simulate(_ fault: Fault?) { self.fault = fault }

    func advance(changing path: String? = nil) {
        version += 1
        if let path {
            bodies[path] = "another window"
            revisions[path] = version
        }
    }

    func capabilities() async throws -> CodeCapabilities {
        let owner = fault == .changedOwner ? "other" : "owner"
        return try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":false,"canReview":true,"interactive":true,
             "draftScope":"\(owner)","targets":[{"id":"app","name":"Example","branch":"main","host":"QA"}]}
            """.utf8))
    }

    func detail(id _: String) async throws -> CodeSession {
        let target = fault == .changedTarget ? "other" : "app"
        return try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"task","targetId":"\(target)","title":"Edit","repository":"Example","branch":"main",
             "host":"QA","model":"fixture","state":"review","version":\(version),"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"review-\(version)","diff":"+Test","truncated":false,"checks":[]}}
            """.utf8))
    }

    func file(id _: String, path: String) async throws -> CodeFile {
        if fault == .missing { throw NetworkError.httpError(statusCode: 404, message: nil) }
        let result = [
            "path": fault == .renamed ? path.decomposedStringWithCanonicalMapping : path,
            "content": fault == .staleBody ? "cafe\u{301}" : bodies[path] ?? "café",
            "revision": "file-\(revisions[path] ?? 1)",
        ]
        return try JSONDecoder().decode(CodeFile.self, from: JSONEncoder().encode(result))
    }

    func save(_ file: CodeFile, content: String, in session: CodeSession,
              capabilities _: CodeCapabilities, requestId _: UUID) async throws -> CodeSession {
        attempts.append(session.version)
        inFlight += 1
        peak = max(peak, inFlight)
        defer { inFlight -= 1 }
        // Permit another actor call between the check and receipt.
        try await Task.sleep(for: .milliseconds(10))
        guard fault != .conflict, session.version == version,
              file.revision == "file-\(revisions[file.path] ?? 1)" else {
            throw NetworkError.httpError(statusCode: 409, message: nil)
        }
        version += 1
        bodies[file.path] = content
        revisions[file.path] = version
        if fault == .lostAfterCommit { throw URLError(.networkConnectionLost) }
        return try await detail(id: session.id)
    }
}

@MainActor
final class EditorTaskWriteTests: XCTestCase {
    private func open(_ fixture: TaskEditingFixture, _ writes: EditorTaskWrites, path: String = "Résumé.md")
        async throws -> (FileEditorViewModel, EditorDraftScope) {
        let catalog = try await fixture.capabilities()
        let session = try await fixture.detail(id: "task")
        let version = try await writes.open(using: fixture, server: "test", catalog: catalog, session: session, path: path)
        let editor = FileEditorViewModel(snapshot: version.session, file: version.file, writes: writes)
        editor.text = "my \(path)\r\n🍎"
        return (editor, try XCTUnwrap(version.scope))
    }

    func testRecheckDrainsLatestLocalEditWithoutSavingToTask() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        let store = EditorDraftStore(directory: directory, key: { _ in key })
        let fixture = TaskEditingFixture()
        let writes = EditorTaskWrites()
        let version = try await writes.open(using: fixture, server: "test",
                                            catalog: fixture.capabilities(), session: fixture.detail(id: "task"),
                                            path: "A.md")
        let document = WorkingDocument(version, writes: writes, store: store)
        await document.draft.restore(into: document.model)
        document.model.text = "pending"
        document.draft.checkpoint(document.model)
        document.model.text = "latest\r\n🍎"
        document.draft.checkpoint(document.model)
        await fixture.advance(changing: "A.md")
        let matched = await document.reconcile(using: fixture)
        XCTAssertFalse(matched)
        XCTAssertNotNil(document.model.comparison)
        XCTAssertTrue(document.draft.saved)
        XCTAssertFalse(document.draft.pendingWrite)
        let saved = try await store.read(XCTUnwrap(version.scope))
        XCTAssertEqual(saved?.text, document.model.text)
        XCTAssertEqual(saved?.review, "review-1")
        let attempts = await fixture.attempts
        XCTAssertTrue(attempts.isEmpty)
    }

    func testConcurrentSiblingSavesFollowOnlyConfirmedReceipts() async throws {
        let fixture = TaskEditingFixture()
        let writes = EditorTaskWrites()
        let (a, scopeA) = try await open(fixture, writes, path: "A/index.md")
        let (b, scopeB) = try await open(fixture, writes, path: "B/index.md")
        let (c, scopeC) = try await open(fixture, writes, path: "C/index.md")
        let bytes = Data(c.text.utf8)
        async let one = a.save(using: fixture, scope: scopeA)
        async let two = b.save(using: fixture, scope: scopeB)
        let results = await [one, two]
        XCTAssertEqual(results, [true, true])
        XCTAssertFalse(a.dirty || b.dirty)
        XCTAssertEqual(writes.receipt?.version, 3)
        XCTAssertEqual(c.snapshot.version, 1)
        XCTAssertEqual(c.file.revision, "file-1")
        XCTAssertEqual(Data(c.text.utf8), bytes)
        let saved = await c.save(using: fixture, scope: scopeC)
        XCTAssertTrue(saved)
        XCTAssertEqual(c.receipt?.version, 4)
        let peak = await fixture.peak
        let attempts = await fixture.attempts
        XCTAssertEqual(peak, 1)
        XCTAssertEqual(attempts, [1, 2, 3])
    }

    func testExternalAdvanceRequiresExplicitReviewEvenWhenFileUnchanged() async throws {
        for changed in [true, false] {
            let fixture = TaskEditingFixture()
            let writes = EditorTaskWrites()
            let (editor, scope) = try await open(fixture, writes)
            let bytes = Data(editor.text.utf8)
            await fixture.advance(changing: changed ? scope.path : nil)
            let automatic = await editor.save(using: fixture, scope: scope)
            XCTAssertFalse(automatic)
            XCTAssertEqual(editor.comparison?.file.content, changed ? "another window" : "café")
            XCTAssertTrue(editor.adoptLatest())
            XCTAssertEqual(Data(editor.text.utf8), bytes)
            XCTAssertEqual(editor.snapshot.version, 2)
            XCTAssertTrue(editor.dirty)
            let saved = await editor.save(using: fixture, scope: scope)
            let attempts = await fixture.attempts
            XCTAssertTrue(saved)
            XCTAssertEqual(attempts, [2])
        }
    }

    func testChangedSiblingCannotRideAValidReceipt() async throws {
        let fixture = TaskEditingFixture()
        let writes = EditorTaskWrites()
        let (a, scopeA) = try await open(fixture, writes, path: "A.md")
        let (b, scopeB) = try await open(fixture, writes, path: "B.md")
        let saved = await a.save(using: fixture, scope: scopeA)
        XCTAssertTrue(saved)
        // The server's digest and normalized Unicode still match, but bytes do not.
        await fixture.simulate(.staleBody)
        let changed = await b.save(using: fixture, scope: scopeB)
        XCTAssertFalse(changed)
        XCTAssertNotNil(b.comparison)
        XCTAssertTrue(b.dirty)
        let attempts = await fixture.attempts
        XCTAssertEqual(attempts, [1])
    }

    func testLostReceiptReconcilesWithoutResending() async throws {
        let fixture = TaskEditingFixture()
        let (editor, scope) = try await open(fixture, EditorTaskWrites())
        await fixture.simulate(.lostAfterCommit)
        let first = await editor.save(using: fixture, scope: scope)
        let second = await editor.save(using: fixture, scope: scope)
        XCTAssertFalse(first || second)
        XCTAssertTrue(editor.needsRefresh)
        let resolved = await editor.reconcile(using: fixture, scope: scope)
        XCTAssertTrue(resolved)
        XCTAssertFalse(editor.dirty)
        XCTAssertEqual(editor.file.revision, "file-2")
        let repeated = await editor.save(using: fixture, scope: scope)
        let attempts = await fixture.attempts
        XCTAssertFalse(repeated)
        XCTAssertEqual(attempts, [1])
    }

    func testConflictReconciliationCannotAuthorizeLaterExternalEdits() async throws {
        let fixture = TaskEditingFixture()
        let (editor, scope) = try await open(fixture, EditorTaskWrites())
        await fixture.simulate(.conflict)
        let saved = await editor.save(using: fixture, scope: scope)
        XCTAssertFalse(saved)
        await fixture.simulate(nil)
        let resolved = await editor.reconcile(using: fixture, scope: scope)
        XCTAssertFalse(resolved)
        XCTAssertTrue(editor.adoptLatest())
        await fixture.advance(changing: scope.path)
        let stale = await editor.save(using: fixture, scope: scope)
        XCTAssertFalse(stale)
        XCTAssertEqual(editor.comparison?.session.version, 2)
        let attempts = await fixture.attempts
        XCTAssertEqual(attempts, [1])
    }

    func testRevokedVersusUnavailableAndExactUnicodePath() async throws {
        for fault in [TaskEditingFixture.Fault.changedOwner, .changedTarget, .missing, .renamed] {
            let fixture = TaskEditingFixture()
            let (editor, scope) = try await open(fixture, EditorTaskWrites())
            await fixture.simulate(fault)
            let result = await editor.save(using: fixture, scope: scope)
            XCTAssertFalse(result)
            XCTAssertEqual(editor.accessLost, fault == .changedOwner || fault == .changedTarget)
            XCTAssertTrue(editor.needsRefresh)
            XCTAssertNil(editor.comparison)
            let attempts = await fixture.attempts
            XCTAssertTrue(attempts.isEmpty)
        }
    }

    func testMatchingExternalEditsStillNeedExplicitReview() async throws {
        let fixture = TaskEditingFixture()
        let (editor, scope) = try await open(fixture, EditorTaskWrites())
        editor.text = "another window"
        await fixture.advance(changing: scope.path)
        let matched = await editor.reconcile(using: fixture, scope: scope)
        XCTAssertFalse(matched)
        XCTAssertTrue(editor.adoptLatest())
        XCTAssertFalse(editor.dirty)
        let attempts = await fixture.attempts
        XCTAssertTrue(attempts.isEmpty)
    }

    func testDifferentDeploymentAndSiblingScopeBlockWrites() async throws {
        for otherServer in [true, false] {
            let fixture = TaskEditingFixture()
            let writes = EditorTaskWrites()
            let (editor, scope) = try await open(fixture, writes)
            let catalog = try await fixture.capabilities()
            let file = try await fixture.file(id: "task", path: otherServer ? scope.path : "sibling.md")
            let invalid = try XCTUnwrap(EditorDraftScope(server: otherServer ? "different" : scope.server,
                access: catalog, session: editor.snapshot, file: file))
            let saved = await editor.save(using: fixture, scope: invalid)
            XCTAssertFalse(saved)
            XCTAssertTrue(editor.accessLost)
            let attempts = await fixture.attempts
            XCTAssertTrue(attempts.isEmpty)
        }
    }

    func testOtherAuthorityCannotReopenAndInvalidationBlocksFurtherWrites() async throws {
        let fixture = TaskEditingFixture()
        let writes = EditorTaskWrites()
        let (editor, scope) = try await open(fixture, writes)
        await fixture.simulate(.changedOwner)
        do {
            _ = try await open(fixture, writes)
            XCTFail("A new grant must create a separate window scope")
        } catch {
            XCTAssertTrue(EditorTaskWrites.denied(error))
        }
        writes.invalidate()
        editor.purge()
        XCTAssertEqual(editor.text, "")
        XCTAssertNil(editor.comparison)
        let result = await editor.save(using: fixture, scope: scope)
        XCTAssertFalse(result)
        let attempts = await fixture.attempts
        XCTAssertTrue(attempts.isEmpty)
    }
}
