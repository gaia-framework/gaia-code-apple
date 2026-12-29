import GaiaSDK
import Observation
import SwiftUI
import XCTest
@testable import GaiaCode

final class GutterAnchorTests: XCTestCase {
    func testForwardAndReverseScrollingAcrossLogicalLines() {
        let text = "one\r\n\n🍏\rthree\u{2028}four\nlast" as NSString
        var anchor = GutterAnchor()
        for (start, expected) in [(0, 1), (0, 1), (5, 2), (6, 3), (20, 6), (15, 5), (15, 5), (9, 4), (0, 1)] {
            XCTAssertEqual(anchor.line(at: start, in: text), expected)
        }
    }
}

private actor EditingFixture: FileEditing {
    enum Fault { case changedTask, changedFile, revoked, offline, conflict, lostReceipt }
    var fault: Fault?
    private(set) var writes: [String] = []

    func simulate(_ fault: Fault?) { self.fault = fault }

    func capabilities() async throws -> CodeCapabilities {
        switch fault {
        case .revoked: throw NetworkError.httpError(statusCode: 401, message: nil)
        case .offline: throw URLError(.notConnectedToInternet)
        default: break
        }
        return try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":true,"canReview":true,"interactive":true,"targets":[]}
            """.utf8))
    }

    func detail(id _: String) async throws -> CodeSession {
        try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"qa","title":"Edit","repository":"Example","branch":"main","host":"QA",
             "model":"fixture","state":"review","version":\(fault == .changedTask ? 2 : 1),
             "updatedAt":"2026-01-01T00:00:00Z","review":{"revision":"one","diff":"+Test","truncated":false,"checks":[]}}
            """.utf8))
    }

    func file(id _: String, path _: String) async throws -> CodeFile {
        let revision = fault == .changedFile ? "new" : "original"
        return try JSONDecoder().decode(CodeFile.self, from: Data("""
            {"path":"test.txt","revision":"\(revision)","content":"initial"}
            """.utf8))
    }

    func save(_: CodeFile, content: String, in session: CodeSession,
              capabilities _: CodeCapabilities, requestId _: UUID) async throws -> CodeSession {
        writes.append(content)
        if fault == .lostReceipt { throw URLError(.networkConnectionLost) }
        if fault == .conflict { throw NetworkError.httpError(statusCode: 409, message: nil) }
        return session
    }
}

final class FileEditorTests: XCTestCase {
    @MainActor
    private func editor(_ fixture: EditingFixture) async throws -> FileEditorViewModel {
        let state = try await fixture.detail(id: "qa")
        let file = try await fixture.file(id: state.id, path: "test.txt")
        let model = FileEditorViewModel(snapshot: state, file: file)
        XCTAssertFalse(model.dirty)
        model.text = "unsaved"
        XCTAssertTrue(model.dirty)
        return model
    }

    @MainActor
    func testFurtherEditsDoNotInvalidateObserversOfDirtyState() async throws {
        let model = try await editor(EditingFixture())
        withObservationTracking {
            XCTAssertTrue(model.dirty)
        } onChange: {
            XCTFail("The file was already dirty.")
        }
        model.text.append(" more")
        XCTAssertTrue(model.dirty)
    }

    @MainActor
    func testDirtyTracksExactBytesAcrossUndoReceiptAndReadback() async throws {
        let fixture = EditingFixture()
        let model = try await editor(fixture)
        model.text = model.file.content
        XCTAssertFalse(model.dirty)

        model.text = "caf\u{e9}"
        let saved = await model.save(using: fixture)
        XCTAssertTrue(saved)
        XCTAssertFalse(model.dirty)
        model.text = "cafe\u{301}"
        XCTAssertTrue(model.dirty)
        model.text = "caf\u{e9}"
        XCTAssertFalse(model.dirty)

        model.text = model.file.content
        XCTAssertTrue(model.dirty)
        await fixture.simulate(.changedFile)
        let matched = await model.reconcile(using: fixture)
        XCTAssertTrue(matched)
        XCTAssertFalse(model.dirty)
    }

    @MainActor
    func testChangeOrRevocationBlocksWriteAndKeepsDraft() async throws {
        for fault in [EditingFixture.Fault.changedTask, .changedFile, .revoked] {
            let fixture = EditingFixture()
            let model = try await editor(fixture)
            await fixture.simulate(fault)
            let saved = await model.save(using: fixture)
            let writes = await fixture.writes
            XCTAssertFalse(saved)
            XCTAssertTrue(model.needsRefresh)
            XCTAssertEqual(model.text, "unsaved")
            XCTAssertTrue(writes.isEmpty)
        }
    }

    @MainActor
    func testOfflineVerificationCanRetryBeforeAnyWrite() async throws {
        let fixture = EditingFixture()
        let model = try await editor(fixture)
        await fixture.simulate(.offline)
        let offline = await model.save(using: fixture)
        XCTAssertFalse(offline)
        XCTAssertFalse(model.needsRefresh)
        await fixture.simulate(nil)
        let saved = await model.save(using: fixture)
        let writes = await fixture.writes
        XCTAssertTrue(saved)
        XCTAssertEqual(writes, ["unsaved"])
    }

    @MainActor
    func testConflictOrLostReceiptPreventsSecondWrite() async throws {
        for fault in [EditingFixture.Fault.conflict, .lostReceipt] {
            let fixture = EditingFixture()
            let model = try await editor(fixture)
            await fixture.simulate(fault)
            let first = await model.save(using: fixture)
            let second = await model.save(using: fixture)
            let writes = await fixture.writes
            XCTAssertFalse(first || second)
            XCTAssertEqual(writes, ["unsaved"])
            XCTAssertEqual(model.text, "unsaved")
            XCTAssertTrue(model.needsRefresh)
        }
    }

    @MainActor
    func testExistingEditorBindingLocksDuringRestoreAndCleanupAndAfterExpiry() async throws {
        let model = try await editor(EditingFixture())
        let draft = EditorDraftViewModel(scope: nil)
        var finishing = false
        let input = FileEditorInput(model: model, draft: draft,
            finishing: Binding(get: { finishing }, set: { finishing = $0 }))
        // Hold the original binding to exercise callbacks from an older view update.
        let text = input.text
        text.wrappedValue = "during restore"
        XCTAssertEqual(model.text, "unsaved")
        await draft.restore(into: model)
        text.wrappedValue = "saved text"
        XCTAssertEqual(model.text, "saved text")
        finishing = true
        text.wrappedValue = "late native input"
        XCTAssertEqual(text.wrappedValue, "saved text")
        finishing = false
        text.wrappedValue = "after retry"
        model.expire()
        text.wrappedValue = "too late"
        XCTAssertEqual(text.wrappedValue, "after retry")
    }

    @MainActor
    func testExpiredDraftNeverWrites() async throws {
        let fixture = EditingFixture()
        let model = try await editor(fixture)
        model.expire()
        let saved = await model.save(using: fixture)
        let writes = await fixture.writes
        XCTAssertFalse(saved)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(model.text, "unsaved")
    }
}
