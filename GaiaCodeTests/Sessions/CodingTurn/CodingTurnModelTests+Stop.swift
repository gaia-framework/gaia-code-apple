import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testStopRejectsStaleUnrelatedOrStillRunningReceipts() async throws {
        let catalog = try grants(target: "café")
        let running = try session("running", version: 3, attempt: "one", target: "café")
        for invalid in [try session("stopping", version: 3, attempt: "one", target: "café"),
                        try session("running", version: 4, attempt: "one", target: "café"),
                        try session("stopping", version: 4, attempt: "two", target: "café"),
                        try session("stopped", version: 4, attempt: "one", target: "cafe\u{301}"),
                        try session("stopped", version: 4, attempt: "one", target: "café", id: "other")] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            api.result = .success(invalid)
            await model.stop(running, using: api, catalog: catalog)
            XCTAssertEqual(api.calls.count, 1)
            XCTAssertNil(model.receipt)
            XCTAssertNotNil(model.failure)
            XCTAssertFalse(model.busy)
        }
    }

    func testStopWarningIgnoresStaleOrUnidentifiedUpdates() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "first")
        model.draft = "Preserve this"
        await model.stop(running, using: api, catalog: catalog)
        for unrelated in [try session("stopped", version: 3, attempt: "first"),
                          try session("running", version: 4, attempt: "first"),
                          try session("stopped", version: 4, attempt: " "),
                          try session("stopped", version: 4, attempt: "first", target: "other"),
                          try session("stopped", version: 4, attempt: "first", id: "other")] {
            model.reconcile(unrelated, catalog: catalog)
            XCTAssertNotNil(model.failure)
        }
        model.reconcile(try session("stopped", version: 4, attempt: "first"), catalog: catalog)
        XCTAssertNil(model.failure)
        XCTAssertNil(model.receipt)
        XCTAssertEqual(model.draft, "Preserve this")
    }

    func testStopAndRefreshDoNotReplaceQueueRetryExplanation() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "first")
        model.draft = "Check the date"
        let queued = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        await model.submit(queued, using: api, catalog: catalog)
        let message = try XCTUnwrap(model.failure)
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertNotNil(model.stopFailure)
        XCTAssertEqual(model.submissionFailure, message)
        model.reconcile(try session("stopped", version: 4, attempt: "first"), catalog: catalog)
        XCTAssertNil(model.stopFailure)
        XCTAssertEqual(model.failure, message)
        XCTAssertEqual(model.retry?.id, queued.id)
    }

    func testStopWarningReplacesOldDenialAndEndsWithANewTurn() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "first")
        model.draft = "Check the date"
        let queued = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        api.result = .failure(NetworkError.httpError(statusCode: 403, message: "Model unavailable"))
        await model.submit(queued, using: api, catalog: catalog)
        XCTAssertNil(model.retry)
        api.result = .failure(URLError(.timedOut))
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertNotNil(model.stopFailure)
        XCTAssertEqual(model.failure, model.stopFailure)
        let finished = try session(version: 4)
        model.reconcile(finished, catalog: catalog)
        let next = try XCTUnwrap(model.begin(finished, catalog: catalog, hasEdits: false))
        api.result = .success(try session("running", version: 5, attempt: "second"))
        await model.submit(next, using: api, catalog: catalog)
        XCTAssertEqual(model.receipt?.attempt, "second")
        XCTAssertNil(model.failure)
    }

    func testStopRetryMayReturnANewerAttemptWithoutStoppingIt() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "one")
        await model.stop(running, using: api, catalog: catalog)
        api.result = .success(try session("running", version: 7, attempt: "two"))
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.compactMap { $0.session.attempt }, ["one", "one"])
        XCTAssertEqual(api.calls.first?.id, api.calls.last?.id)
        XCTAssertEqual(model.receipt?.attempt, "two")
        XCTAssertNil(model.failure)
    }

    func testUnconfirmedStopReusesKeyAndRetainsDraft() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "first", controls: .init(pending: "Next"))
        model.draft = "Keep my draft"
        await model.stop(try session(), using: api, catalog: catalog)
        await model.stop(running, using: api, catalog: try grants(create: false))
        XCTAssertTrue(api.calls.isEmpty)
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertNotNil(model.failure)
        XCTAssertFalse(model.busy)
        api.result = .success(try session("stopping", version: 4, attempt: "first"))
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.map { $0.route }, ["stop", "stop"])
        XCTAssertEqual(api.calls.first?.id, api.calls.last?.id)
        XCTAssertEqual(api.calls.last?.session.attempt, "first")
        XCTAssertEqual(model.receipt?.state, "stopping")
        XCTAssertNil(model.failure)
        XCTAssertEqual(model.draft, "Keep my draft")
    }

    func testLostStopReplyRecoversByReadingOnceWithoutResending() async throws {
        let running = try session("running", version: 3, attempt: "one", controls: .init(pending: "Next"))
        let catalog = try grants()
        for state in ["stopping", "stopped", "review", "failed"] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            model.draft = "Keep me"
            api.latest = try session(state, version: 5, attempt: "one")
            await model.stop(running, using: api, catalog: catalog)

            XCTAssertEqual(model.receipt?.state, state)
            XCTAssertNil(model.failure)
            XCTAssertEqual(api.calls.map(\.route), ["stop"])
            XCTAssertEqual(api.reads, ["task"])
            XCTAssertFalse(model.stopping)
            XCTAssertEqual(model.draft, "Keep me")
        }
    }

    func testDelayedStopObservationAndRetryPreserveTheNextRun() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let running = try session("running", version: 3, attempt: "one")
        api.latest = try session("running", version: 4, attempt: "one")
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertNotNil(model.stopFailure)

        model.reconcile(try session("stopped", version: 3, attempt: "one"), catalog: catalog)
        model.reconcile(try session("stopped", version: 5, attempt: "one", id: "other"), catalog: catalog)
        XCTAssertNotNil(model.stopFailure)
        model.reconcile(try session("stopped", version: 5, attempt: "one"), catalog: catalog)
        XCTAssertNil(model.stopFailure)

        api.latest = try session("running", version: 8, attempt: "next")
        let newer = try session("running", version: 6, attempt: "newer")
        await model.stop(newer, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.map(\.session.attempt), ["one", "newer"])
        XCTAssertEqual(model.receipt?.attempt, "next")
        XCTAssertEqual(model.receipt?.state, "running")
        XCTAssertNil(model.failure)
    }

    func testPollCanSettleStopWhileTheResponseIsInFlight() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let stopped = try session("stopped", version: 5, attempt: "one")
        api.onStop = {
            XCTAssertTrue(model.stopping)
            model.reconcile(stopped, catalog: catalog)
        }

        await model.stop(try session("running", version: 3, attempt: "one"), using: api, catalog: catalog)
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.busy)
        XCTAssertTrue(api.reads.isEmpty)
        XCTAssertEqual(api.calls.count, 1)
    }

    func testStopConfirmationExpiresForANewAttemptOrQueuedWork() throws {
        let running = try session("running", version: 2, attempt: "café")
        XCTAssertTrue(try session("running", version: 4, attempt: "café").permitsStopConfirmed(for: running))

        for changed in [
            try session("running", version: 4, attempt: "cafe\u{301}"),
            try session("running", version: 4, attempt: "café", controls: .init(pending: "Other work")),
            try session("running", version: 4, attempt: "café", target: "other"),
            try session("stopping", version: 4, attempt: "café")
        ] {
            XCTAssertFalse(changed.permitsStopConfirmed(for: running))
        }

        let older = try session("running", version: 2)
        XCTAssertTrue(older.permitsStopConfirmed(for: older))
        XCTAssertFalse(try session("running", version: 3).permitsStopConfirmed(for: older))
    }
}
