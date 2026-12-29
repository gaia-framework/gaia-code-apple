import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testPermissionDraftBoundToTargetAndVersionAndNeverGrantedByQueue() async throws {
        let catalog = try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
        {"enabled":true,"version":1,"canCreate":true,"canReview":true,"interactive":true,
         "sessionPermissions":true,"targets":[{"id":"app","name":"Calendar","branch":"main","host":"QA",
         "agentDebug":true,"autoApproveTools":["code_workspace"]}]}
        """.utf8))
        let task = try session()
        let running = try session("running", version: 2, attempt: "one")
        let grant = CodeSession.Permissions(debug: true, autoApprove: true)
        let model = CodingTurnModel()
        model.draft = "Check the calendar"
        XCTAssertFalse(model.permissions(task, catalog).active)
        model.setDebug(true, session: task, catalog: catalog)
        model.select(grant, session: task, catalog: catalog)
        XCTAssertFalse(model.debugEnabled(task, catalog))
        XCTAssertEqual(model.permissions(task, catalog), grant)
        XCTAssertFalse(model.permissions(try session(version: 2), catalog).active)
        XCTAssertFalse(model.permissions(try session(target: "docs"), catalog).active)
        model.clearUnsubmittedPermissions()
        XCTAssertFalse(model.permissions(task, catalog).active)
        model.select(grant, session: task, catalog: catalog)
        let request = try XCTUnwrap(model.begin(task, catalog: catalog, hasEdits: false))
        XCTAssertEqual(request.permissions, grant)
        XCTAssertFalse(request.debug)
        let api = TurnFixture()
        api.result = .success(running)
        await model.submit(request, using: api, catalog: catalog)
        XCTAssertEqual(api.turns.first?.permissions, grant)
        XCTAssertEqual(api.turns.first?.allowDebug, false)
        model.draft = "Check time zones"
        model.select(grant, session: running, catalog: catalog)
        let next = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        XCTAssertTrue(next.queued)
        XCTAssertFalse(next.debug)
        XCTAssertNil(next.permissions)
    }

    func testDebugConsentResetsWithChoiceVersionOrRevokedAccess() throws {
        let model = CodingTurnModel()
        let catalog = try grants()
        let review = try session()
        model.setDebug(true, session: review, catalog: catalog)
        XCTAssertTrue(model.debugEnabled(review, catalog))
        model.choose("deep", for: review, catalog: catalog)
        XCTAssertFalse(model.debugEnabled(review, catalog))
        model.setDebug(true, session: review, catalog: catalog)
        model.reconcile(review, catalog: try grants(debug: false))
        XCTAssertFalse(model.debugEnabled(review, catalog))
        model.setDebug(true, session: review, catalog: catalog)
        model.reconcile(try session(version: 2), catalog: catalog)
        XCTAssertFalse(model.debugEnabled(review, catalog))
    }

    func testUnconfirmedDebugTurnCannotReplayAgainstNewVersion() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let review = try session()
        let newer = try session(version: 2)
        model.draft = "Reproduce the bug"
        model.setDebug(true, session: review, catalog: catalog)
        let first = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
        await model.submit(first, using: api, catalog: catalog)
        model.reconcile(newer, catalog: catalog)
        XCTAssertNil(model.begin(newer, catalog: catalog, hasEdits: false, replay: true))
        model.forgetRetry()
        let replacement = try XCTUnwrap(model.begin(newer, catalog: catalog, hasEdits: false))
        XCTAssertFalse(replacement.debug)
        XCTAssertNotEqual(replacement.id, first.id)
        XCTAssertEqual(replacement.prompt, first.prompt)
    }

    func testLeavingSessionRevokesDebugRetryWithoutSilentlyResubmitting() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let review = try session()
        model.draft = "Check the process"
        model.setDebug(true, session: review, catalog: catalog)
        let first = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
        await model.submit(first, using: api, catalog: catalog)
        XCTAssertTrue(model.canRetry(review, catalog: catalog, hasEdits: false))
        model.clearDebug()
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false, replay: true))
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
        XCTAssertEqual(api.calls.count, 1)
        model.forgetRetry()
        let replacement = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
        XCTAssertFalse(replacement.debug)
        XCTAssertEqual(replacement.prompt, first.prompt)
    }

    func testConfirmedRequestCannotClearDifferentBytesTypedAfterBegin() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        model.draft = "café"
        let request = try XCTUnwrap(model.begin(try session(), catalog: catalog, hasEdits: false))
        model.draft = "cafe\u{301}"
        api.result = .success(try session("running", version: 2, attempt: "first"))
        await model.submit(request, using: api, catalog: catalog)
        XCTAssertEqual(Data(model.draft.utf8), Data("cafe\u{301}".utf8))
    }

    func testEqualLookingSessionAndTargetCannotInheritConsentReceiptOrRetry() async throws {
        let original = try session(target: "café", id: "café")
        let catalog = try grants(target: "café")
        let consent = CodingTurnModel()
        consent.setDebug(true, session: original, catalog: catalog)
        XCTAssertTrue(consent.debugEnabled(original, catalog))
        XCTAssertFalse(consent.debugEnabled(try session(target: "café", id: "cafe\u{301}"), catalog))
        XCTAssertFalse(consent.debugEnabled(try session(target: "cafe\u{301}", id: "café"),
                                            try grants(target: "cafe\u{301}")))
        for changed in [try session(version: 2, target: "café", id: "cafe\u{301}"),
                        try session(version: 2, target: "cafe\u{301}", id: "café")] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            model.draft = "Update dates"
            let request = try XCTUnwrap(model.begin(original, catalog: catalog, hasEdits: false))
            api.result = .success(changed)
            await model.submit(request, using: api, catalog: catalog)
            XCTAssertNil(model.receipt)
            XCTAssertEqual(model.draft, "Update dates")
            XCTAssertTrue(model.canRetry(original, catalog: catalog, hasEdits: false))
            let other = try grants(target: XCTUnwrap(changed.targetId))
            XCTAssertFalse(model.canRetry(changed, catalog: other, hasEdits: false))
        }
    }

    func testDebugRequestIsNotDeliveredIfConsentChangesBeforeDispatch() async throws {
        let catalog = try grants()
        let review = try session()
        for changed in [try session(version: 2), try session(model: "deep"), try session(id: "other")] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            model.draft = "Trace the failing test"
            model.setDebug(true, session: review, catalog: catalog)
            let request = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
            XCTAssertTrue(request.debug)
            model.reconcile(changed, catalog: catalog)
            await model.submit(request, using: api, catalog: catalog)
            XCTAssertTrue(api.calls.isEmpty)
            XCTAssertFalse(model.busy || model.debugEnabled(review, catalog))
            XCTAssertNotNil(model.failure)
            XCTAssertEqual(model.draft, request.prompt)
        }
    }

    func testDebugGrantIsRecheckedAtDelivery() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let review = try session()
        model.draft = "Run the debugger"
        model.setDebug(true, session: review, catalog: catalog)
        let request = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
        await model.submit(request, using: api, catalog: try grants(debug: false))
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertFalse(model.debugEnabled(review, catalog))
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.retry)
        XCTAssertEqual(model.draft, request.prompt)
    }
}
