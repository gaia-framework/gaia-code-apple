import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testSteerRequiresActiveAttemptAndBothGrantsEvenWithOpenQueue() throws {
        let model = CodingTurnModel()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", controls: .init(steerable: true))
        model.draft = "Check DST"
        for inactive in [try session("running", attempt: "a"), try session("running", controls: .init(steerable: true)),
                         try session("stopping", attempt: "a", controls: .init(steerable: true)),
                         try session("review", attempt: "a", controls: .init(steerable: true)),
                         try session("running", attempt: "a", controls: .init(steerable: false)),
                         try session("running", attempt: "a", controls: .init(steerable: true, approval: true))] {
            XCTAssertNil(model.begin(inactive, catalog: catalog, hasEdits: false, steer: true))
        }
        XCTAssertNil(model.begin(active, catalog: try grants(), hasEdits: false, steer: true))
        XCTAssertNil(model.begin(active, catalog: try grants(target: "other", steering: true), hasEdits: false, steer: true))
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: true, steer: true))
        model.draft = String(repeating: "🙂", count: 2001)
        XCTAssertFalse(model.canSteer(active, catalog: catalog, hasEdits: false))
    }

    func testSteerRechecksPermissionAndBlocksDeniedSnapshot() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", controls: .init(steerable: true))
        model.draft = "Check DST"
        let revoked = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        await model.submit(revoked, using: api, catalog: try grants())
        XCTAssertTrue(api.calls.isEmpty)
        let request = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        api.result = .failure(NetworkError.httpError(statusCode: 403, message: nil))
        await model.submit(request, using: api, catalog: catalog)
        XCTAssertEqual(model.draft, "Check DST")
        XCTAssertNil(model.retry)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        let newer = try session("running", version: 2, attempt: "a", controls: .init(steerable: true))
        model.reconcile(newer, catalog: catalog)
        XCTAssertTrue(model.canSteer(newer, catalog: catalog, hasEdits: false))
    }

    func testSteerNeverChangesSelectedQueueSettingsOrConsumesItsSlot() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", controls: .init(steerable: true))
        model.choose("deep", for: active, catalog: catalog)
        model.draft = " Check DST "
        let request = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        XCTAssertFalse(request.queued)
        XCTAssertNil(request.model)
        XCTAssertNil(request.effort)
        XCTAssertNil(request.permissions)
        XCTAssertFalse(request.debug)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false))
        let updated = try session("running", version: 2, attempt: "a", controls: .init(steerable: true, guidance: request.id))
        api.result = .success(updated)
        await model.submit(request, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.map(\.route), ["steer"])
        XCTAssertEqual(api.calls.first?.prompt, "Check DST")
        XCTAssertEqual(model.choice, "deep")
        XCTAssertTrue(model.draft.isEmpty)
        model.draft = "Next"
        XCTAssertTrue(try XCTUnwrap(model.begin(updated, catalog: catalog, hasEdits: false)).queued)
    }

    func testSteerWithFullQueueKeepsDraftOnConflictAndReconcilesLostReceipt() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", controls: .init(pending: "Next", steerable: true))
        XCTAssertEqual(model.insert(.reusePrompt("Check DST"), from: active, into: active, catalog: catalog), .inserted)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false))
        let first = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        api.result = .failure(NetworkError.httpError(statusCode: 409, message: nil))
        await model.submit(first, using: api, catalog: catalog)
        XCTAssertEqual(model.draft, "Check DST")
        XCTAssertTrue(model.failure?.contains("Not delivered") == true)
        XCTAssertNil(model.retry)
        let second = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        api.result = .failure(URLError(.timedOut))
        await model.submit(second, using: api, catalog: catalog)
        let newer = try session("running", version: 2, attempt: "b", controls: .init(steerable: true))
        XCTAssertFalse(model.canRetry(newer, catalog: catalog, hasEdits: false))
        let retry = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, replay: true))
        XCTAssertEqual(retry.id, second.id)
        await model.submit(retry, using: api, catalog: catalog)
        model.reconcile(try session(version: 3, controls: .init(guidance: first.id)), catalog: catalog)
        XCTAssertEqual(model.draft, "Check DST")
        model.reconcile(try session(version: 4, controls: .init(guidance: second.id)), catalog: catalog)
        XCTAssertNil(model.retry)
        XCTAssertNil(model.failure)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertEqual(api.calls.map(\.route), ["steer", "steer", "steer"])
    }
}
