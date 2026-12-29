import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

@MainActor
final class TurnFixture: CodingTurnClient {
    var result: Result<CodeSession, Error> = .failure(URLError(.networkConnectionLost))
    var latest: CodeSession?
    var reads = [String]()
    var files = [[String]]()
    var onStop: (() -> Void)?
    var calls: [(route: String, session: CodeSession, prompt: String?, model: String?, debug: Bool, id: UUID)] = []
    var turns: [CodingTurnOptions] = []

    func turn(_ session: CodeSession, prompt: String, options: CodingTurnOptions,
              capabilities _: CodeCapabilities, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession {
        files.append(attachments.map(\.id))
        turns.append(options)
        calls.append(("turn", session, prompt, options.model, options.allowDebug, requestId))
        return try result.get()
    }

    func queue(_ session: CodeSession, prompt: String, model: String?, reasoningEffort _: CodeReasoning?,
               capabilities _: CodeCapabilities, requestId: UUID,
               attachments: [CodeAttachmentFile]) async throws -> CodeSession {
        files.append(attachments.map(\.id))
        calls.append(("queue", session, prompt, model, false, requestId))
        return try result.get()
    }

    func stop(_ session: CodeSession, requestId: UUID) async throws -> CodeSession {
        calls.append(("stop", session, nil, nil, false, requestId))
        onStop?()
        return try result.get()
    }

    func steer(_ session: CodeSession, prompt: String, capabilities _: CodeCapabilities,
               requestId: UUID) async throws -> CodeSession {
        calls.append(("steer", session, prompt, nil, false, requestId))
        return try result.get()
    }

    func detail(id: String) async throws -> CodeSession {
        reads.append(id)
        guard let latest else { throw URLError(.networkConnectionLost) }
        return latest
    }
}

@MainActor
final class CodingTurnModelTests: XCTestCase {
    func grants(create: Bool = true, debug: Bool = true, switching: Bool = true,
                        target: String = "app", steering: Bool = false) throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":\(create),"canReview":true,"interactive":true,
             "models":["swift","deep"],"turnModels":\(switching),"steering":\(steering),
             "mediaInputs":{"swift":["image"]},
             "targets":[{"id":"\(target)","name":"Calendar","branch":"main","host":"QA","agentDebug":\(debug)}]}
            """.utf8))
    }

    struct SessionControls {
        var pending: String?
        var steerable: Bool?
        var approval = false
        var guidance: UUID?
    }

    func session(_ state: String = "review", version: Int = 1, attempt: String? = nil,
                 target: String = "app", model: String = "swift", id: String = "task",
                 controls: SessionControls = .init()) throws -> CodeSession {
        var row: [String: Any] = [
            "id": id, "targetId": target, "title": "Fix dates", "repository": "Calendar", "branch": "main",
            "host": "QA", "state": state, "version": version, "model": model, "updatedAt": "2026-01-01T00:00:00Z"
        ]
        row["attempt"] = attempt
        row["queuedPrompt"] = controls.pending
        row["steerable"] = controls.steerable
        if controls.approval {
            row["approval"] = ["id": "approval", "summary": "Allow tool?", "tools": [],
                               "createdAt": "2026-01-01T00:00:00Z"] as [String: Any]
        }
        if let guidance = controls.guidance {
            row["steering"] = [["id": guidance.uuidString, "prompt": "Check DST",
                                "status": "applied", "at": "2026-01-01T00:00:01Z"]]
        }
        if controls.pending != nil { row["queuedModel"] = "swift" }
        return try JSONDecoder().decode(CodeSession.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func testSwitchModelsAndQueueOneFollowUpWithoutSharingDebugConsent() async throws {
        let api = TurnFixture()
        let model = CodingTurnModel()
        let catalog = try grants()
        let review = try session()
        let running = try session("running", version: 2, attempt: "first", model: "deep")
        model.draft = "  Fix Friday\n"
        model.choose("deep", for: review, catalog: catalog)
        model.setDebug(true, session: review, catalog: catalog)
        let first = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
        XCTAssertTrue(model.busy)
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
        model.choose("swift", for: review, catalog: catalog)
        XCTAssertEqual(model.choice, "deep")
        api.result = .success(running)
        await model.submit(first, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.first?.prompt, "Fix Friday")
        XCTAssertEqual(api.calls.first?.debug, true)
        XCTAssertEqual(model.receipt?.model, "deep")
        XCTAssertNil(model.choice)
        XCTAssertFalse(model.busy || model.debugEnabled(review, catalog))
        XCTAssertTrue(model.draft.isEmpty)

        model.draft = "Run checks"
        model.choose("swift", for: running, catalog: catalog)
        model.setDebug(true, session: running, catalog: catalog)
        let next = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        XCTAssertTrue(next.queued)
        XCTAssertFalse(next.debug)
        let full = try session("running", version: 3, attempt: "first", model: "deep", controls: .init(pending: model.draft))
        api.result = .success(full)
        await model.submit(next, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.map { $0.route }, ["turn", "queue"])
        XCTAssertEqual(api.calls.compactMap { $0.model }, ["deep", "swift"])
        XCTAssertNotEqual(first.id, next.id)
        XCTAssertEqual(model.receipt?.queuedPrompt, "Run checks")
        XCTAssertEqual(model.receipt?.queuedModel, "swift")
        model.draft = "A third task"
        XCTAssertNil(model.begin(full, catalog: catalog, hasEdits: false))
        // The review and running snapshots may still be visible while the pane applies the receipt.
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
        XCTAssertNil(model.begin(running, catalog: catalog, hasEdits: false))
        await model.stop(running, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.count, 2)
        XCTAssertEqual(model.draft, "A third task")
    }

    func testLostQueueReplyReplaysOriginalAttemptAfterTaskAdvances() async throws {
        let api = TurnFixture()
        let model = CodingTurnModel()
        let catalog = try grants()
        let original = try session("running", version: 3, attempt: "first")
        model.draft = "Add a test"
        model.choose("deep", for: original, catalog: catalog)
        let first = try XCTUnwrap(model.begin(original, catalog: catalog, hasEdits: false))
        await model.submit(first, using: api, catalog: catalog)
        XCTAssertEqual(model.retry?.id, first.id)
        XCTAssertEqual(model.draft, "Add a test")
        XCTAssertNotNil(model.failure)
        let newer = try session(version: 7)
        model.reconcile(newer, catalog: catalog)
        XCTAssertNil(model.begin(newer, catalog: catalog, hasEdits: false))
        XCTAssertFalse(model.canRetry(newer, catalog: catalog, hasEdits: true))
        XCTAssertFalse(model.canRetry(newer, catalog: try grants(create: false), hasEdits: false))
        XCTAssertFalse(model.canRetry(newer, catalog: try grants(switching: false), hasEdits: false))
        let retry = try XCTUnwrap(model.begin(newer, catalog: catalog, hasEdits: false, replay: true))
        api.result = .success(try session("running", version: 8, attempt: "second"))
        // A delayed duplicate must not consume the explicit retry, even with the same wire ID.
        await model.submit(first, using: api, catalog: catalog)
        XCTAssertTrue(model.busy)
        XCTAssertEqual(api.calls.count, 1)
        await model.submit(retry, using: api, catalog: catalog)
        await model.submit(retry, using: api, catalog: catalog)
        XCTAssertEqual(api.calls.count, 2)
        for call in api.calls {
            XCTAssertEqual(call.route, "queue")
            XCTAssertEqual(call.session.attempt, "first")
            XCTAssertEqual(call.session.version, 3)
            XCTAssertEqual(call.id, first.id)
            XCTAssertEqual(call.prompt, "Add a test")
            XCTAssertEqual(call.model, "deep")
        }
        XCTAssertEqual(model.receipt?.attempt, "second")
        XCTAssertNil(model.retry)
        XCTAssertNil(model.failure)
        XCTAssertTrue(model.draft.isEmpty)
    }

    func testConflictOrAccessLossPreservesDraftAndBlocksOldSnapshot() async throws {
        let catalog = try grants()
        let review = try session()
        for error in [NetworkError.httpError(statusCode: 409, message: nil),
                      .apiError(statusCode: 409, message: nil, code: nil),
                      .httpError(statusCode: 403, message: nil), .missingBearerToken] {
            let api = TurnFixture()
            let model = CodingTurnModel()
            model.draft = "  Fix dates\n"
            model.setDebug(true, session: review, catalog: catalog)
            let request = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
            api.result = .failure(error)
            await model.submit(request, using: api, catalog: catalog)
            model.reconcile(review, catalog: catalog)
            model.choose("deep", for: review, catalog: catalog)
            XCTAssertEqual(model.draft, "  Fix dates\n")
            XCTAssertNotNil(model.failure)
            XCTAssertNil(model.retry)
            XCTAssertFalse(model.debugEnabled(review, catalog))
            XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
            let fresh = try session(version: 2)
            model.reconcile(fresh, catalog: catalog)
            XCTAssertNil(model.failure)
            XCTAssertTrue(model.canSend(fresh, catalog: catalog, hasEdits: false))
        }
    }

    func testModelDenialRequiresADifferentAllowedModelAtSameVersion() async throws {
        let catalog = try grants()
        let review = try session()
        for explicit in [false, true] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            model.draft = "Make the change"
            if explicit { model.choose("deep", for: review, catalog: catalog) }
            model.setDebug(true, session: review, catalog: catalog)
            let first = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
            api.result = .failure(NetworkError.apiError(statusCode: 403, message: "Model unavailable", code: nil))
            await model.submit(first, using: api, catalog: catalog)
            model.reconcile(review, catalog: catalog)
            model.choose(first.model, for: review, catalog: catalog)
            model.choose("unknown", for: review, catalog: catalog)
            let alternative: String? = explicit ? nil : "deep"
            model.choose(alternative, for: review, catalog: try grants(create: false))
            XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
            XCTAssertNotNil(model.failure)
            model.choose(alternative, for: review, catalog: catalog)
            XCTAssertNil(model.failure)
            let next = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false))
            XCTAssertEqual(next.model, alternative)
            XCTAssertNotEqual(next.id, first.id)
            XCTAssertFalse(next.debug)
            XCTAssertEqual(next.prompt, first.prompt)
        }
    }

    func testUnavailableRouteGrantModelOrLocalEditsBlockSubmission() throws {
        let catalog = try grants()
        let review = try session()
        let model = CodingTurnModel()
        model.draft = "Update calendar"
        for item in [review, try session("running", attempt: "first")] {
            XCTAssertNil(model.begin(item, catalog: try grants(create: false), hasEdits: false))
            XCTAssertNil(model.begin(item, catalog: try grants(target: "other"), hasEdits: false))
            XCTAssertNil(model.begin(item, catalog: catalog, hasEdits: true))
        }
        for item in [try session("running"), try session("stopping"), try session(version: 0),
                     try session(controls: .init(pending: "Already scheduled"))] {
            XCTAssertNil(model.begin(item, catalog: catalog, hasEdits: false))
        }
        XCTAssertFalse(CodingTurnModel.allowed(try session(target: "café"), try grants(target: "cafe\u{301}")))
        model.choose("deep", for: review, catalog: catalog)
        XCTAssertNil(model.begin(review, catalog: try grants(switching: false), hasEdits: false))
        XCTAssertEqual(model.draft, "Update calendar")
    }

    func testPromptLimitCountsTrimmedUTF16Units() throws {
        let model = CodingTurnModel()
        let review = try session()
        let catalog = try grants()
        model.draft = "\n\t "
        XCTAssertFalse(model.canSend(review, catalog: catalog, hasEdits: false))
        model.draft = " " + String(repeating: "📅", count: 2_000) + "\n"
        XCTAssertEqual(model.length, 4_000)
        XCTAssertTrue(model.canSend(review, catalog: catalog, hasEdits: false))
        model.draft = model.prompt + "!"
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
    }

}
