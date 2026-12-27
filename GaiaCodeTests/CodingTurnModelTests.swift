import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

@MainActor
private final class TurnFixture: CodingTurnClient {
    var result: Result<CodeSession, Error> = .failure(URLError(.networkConnectionLost))
    var latest: CodeSession?
    var reads = [String]()
    var files = [[String]]()
    var onStop: (() -> Void)?
    var calls: [(route: String, session: CodeSession, prompt: String?, model: String?, debug: Bool, id: UUID)] = []

    func turn(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
              capabilities: CodeCapabilities?,
              allowDebug: Bool, permissions: CodeSession.Permissions?, requestId: UUID,
              attachments: [CodeAttachmentFile]) async throws -> CodeSession {
        files.append(attachments.map(\.id))
        calls.append(("turn", session, prompt, model, allowDebug, requestId))
        return try result.get()
    }

    func queue(_ session: CodeSession, prompt: String, model: String?, reasoningEffort: CodeReasoning?,
               capabilities: CodeCapabilities, requestId: UUID,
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

    func steer(_ session: CodeSession, prompt: String, capabilities: CodeCapabilities,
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
    private func grants(create: Bool = true, debug: Bool = true, switching: Bool = true,
                        target: String = "app", steering: Bool = false) throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":\(create),"canReview":true,"interactive":true,
             "models":["swift","deep"],"turnModels":\(switching),"steering":\(steering),
             "mediaInputs":{"swift":["image"]},
             "targets":[{"id":"\(target)","name":"Calendar","branch":"main","host":"QA","agentDebug":\(debug)}]}
            """.utf8))
    }

    private func session(_ state: String = "review", version: Int = 1, attempt: String? = nil,
                         pending: String? = nil, target: String = "app", model: String = "swift",
                         id: String = "task", steerable: Bool? = nil, approval: Bool = false,
                         guidance: UUID? = nil) throws -> CodeSession {
        var row: [String: Any] = [
            "id": id, "targetId": target, "title": "Fix dates", "repository": "Calendar", "branch": "main",
            "host": "QA", "state": state, "version": version, "model": model, "updatedAt": "2026-01-01T00:00:00Z"
        ]
        row["attempt"] = attempt
        row["queuedPrompt"] = pending
        row["steerable"] = steerable
        if approval {
            row["approval"] = ["id": "approval", "summary": "Allow tool?", "tools": [],
                               "createdAt": "2026-01-01T00:00:00Z"] as [String: Any]
        }
        if let guidance {
            row["steering"] = [["id": guidance.uuidString, "prompt": "Check DST",
                                "status": "applied", "at": "2026-01-01T00:00:01Z"]]
        }
        if pending != nil { row["queuedModel"] = "swift" }
        return try JSONDecoder().decode(CodeSession.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func testAttachmentOnlyDraftSurvivesNavigationButNeverRegrant() throws {
        let browser = SessionBrowserViewModel()
        let task = try session()
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        browser.catalog = try grants()
        browser.show(task)
        try browser.panes.coding.media.append([chart], kinds: [.image])

        browser.selected = nil
        browser.selected = "other"
        XCTAssertTrue(browser.panes.coding.media.ids.isEmpty)
        browser.selected = task.id
        XCTAssertEqual(browser.panes.coding.media.ids, [chart.id])

        browser.selected = nil
        browser.catalog = try grants(target: "other")
        browser.catalog = try grants()
        browser.show(task)
        XCTAssertTrue(browser.panes.coding.media.ids.isEmpty)
    }

    func testQueueRetryReusesAttachmentsWithoutSteeringOrDiscardingTheDraft() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", steerable: true)
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        model.draft = "Explain this chart."
        try model.media.append([chart], kinds: [.image])

        model.choose("deep", for: active, catalog: catalog)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false))
        model.choose("swift", for: active, catalog: catalog)
        XCTAssertFalse(model.canSteer(active, catalog: catalog, hasEdits: false))
        let first = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false))
        await model.submit(first, using: api, catalog: catalog)

        XCTAssertEqual(model.media.ids, [chart.id])
        XCTAssertEqual(model.draft, "Explain this chart.")
        let retry = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, replay: true))
        api.result = .success(try session("running", version: 2, attempt: "a", pending: first.prompt))
        await model.submit(retry, using: api, catalog: catalog)

        XCTAssertEqual(api.calls.map(\.route), ["queue", "queue"])
        XCTAssertEqual(api.calls.map(\.id), [first.id, first.id])
        XCTAssertEqual(api.files, [[chart.id], [chart.id]])
        XCTAssertFalse(model.media.occupied)
        XCTAssertTrue(model.draft.isEmpty)
    }

    func testRemovingAnAttachmentBeforeDeliveryPreventsSendingIt() async throws {
        let model = CodingTurnModel()
        let api = TurnFixture()
        let catalog = try grants()
        let session = try session()
        let chart = try CodeAttachmentFile(name: "Chart.png", mimeType: "image/png", data: Data([1]))
        model.draft = "Explain this chart."
        try model.media.append([chart], kinds: [.image])
        let request = try XCTUnwrap(model.begin(session, catalog: catalog, hasEdits: false))

        model.media.clear()
        await model.submit(request, using: api, catalog: catalog)

        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(model.draft, "Explain this chart.")
        XCTAssertNotNil(model.failure)
    }

    func testSteerRequiresActiveAttemptAndBothGrantsEvenWithOpenQueue() throws {
        let model = CodingTurnModel(), catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", steerable: true)
        model.draft = "Check DST"
        for inactive in [try session("running", attempt: "a"), try session("running", steerable: true),
                         try session("stopping", attempt: "a", steerable: true),
                         try session("review", attempt: "a", steerable: true),
                         try session("running", attempt: "a", steerable: false),
                         try session("running", attempt: "a", steerable: true, approval: true)] {
            XCTAssertNil(model.begin(inactive, catalog: catalog, hasEdits: false, steer: true))
        }
        XCTAssertNil(model.begin(active, catalog: try grants(), hasEdits: false, steer: true))
        XCTAssertNil(model.begin(active, catalog: try grants(target: "other", steering: true), hasEdits: false, steer: true))
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: true, steer: true))
        model.draft = String(repeating: "🙂", count: 2001)
        XCTAssertFalse(model.canSteer(active, catalog: catalog, hasEdits: false))
    }

    func testSteerRechecksPermissionAndBlocksDeniedSnapshot() async throws {
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", steerable: true)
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
        let newer = try session("running", version: 2, attempt: "a", steerable: true)
        model.reconcile(newer, catalog: catalog)
        XCTAssertTrue(model.canSteer(newer, catalog: catalog, hasEdits: false))
    }

    func testSteerNeverChangesSelectedQueueSettingsOrConsumesItsSlot() async throws {
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", steerable: true)
        model.choose("deep", for: active, catalog: catalog)
        model.draft = " Check DST "
        let request = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, steer: true))
        XCTAssertFalse(request.queued)
        XCTAssertNil(request.model)
        XCTAssertNil(request.effort)
        XCTAssertNil(request.permissions)
        XCTAssertFalse(request.debug)
        XCTAssertNil(model.begin(active, catalog: catalog, hasEdits: false))
        let updated = try session("running", version: 2, attempt: "a", steerable: true, guidance: request.id)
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants(steering: true)
        let active = try session("running", attempt: "a", pending: "Next", steerable: true)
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
        let newer = try session("running", version: 2, attempt: "b", steerable: true)
        XCTAssertFalse(model.canRetry(newer, catalog: catalog, hasEdits: false))
        let retry = try XCTUnwrap(model.begin(active, catalog: catalog, hasEdits: false, replay: true))
        XCTAssertEqual(retry.id, second.id)
        await model.submit(retry, using: api, catalog: catalog)
        model.reconcile(try session(version: 3, guidance: first.id), catalog: catalog)
        XCTAssertEqual(model.draft, "Check DST")
        model.reconcile(try session(version: 4, guidance: second.id), catalog: catalog)
        XCTAssertNil(model.retry)
        XCTAssertNil(model.failure)
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertEqual(api.calls.map(\.route), ["steer", "steer", "steer"])
    }

    func testTranscriptInsertionKeepsDraftAndSelectionWhenTooLongOrUnavailable() throws {
        let model = CodingTurnModel(), task = try session(), catalog = try grants()
        let notes = String(repeating: "x", count: CodingTurnModel.limit - 3)
        model.draft = notes
        XCTAssertEqual(model.insertTranscript("📆", from: task, into: task, catalog: catalog), .inserted)
        let insertion = try XCTUnwrap(model.historyInsertion)
        XCTAssertEqual(model.draft, notes + "\n📆")
        XCTAssertEqual(model.length, CodingTurnModel.limit)
        XCTAssertEqual(model.insertTranscript("A", from: task, into: task, catalog: catalog), .tooLong)
        let full = try session("running", attempt: "a", pending: "Already queued")
        XCTAssertEqual(model.insertTranscript("A", from: task, into: full, catalog: catalog), .unavailable)
        let other = try session(id: "other")
        XCTAssertEqual(model.insertTranscript("A", from: task, into: other, catalog: catalog), .unavailable)
        XCTAssertEqual(model.historyInsertion, insertion)
        XCTAssertEqual(model.draft, notes + "\n📆")
    }

    func testDraftReusePreservesRawTextAndQuotesEveryReplyLineWithoutSending() throws {
        let model = CodingTurnModel(), task = try session(), catalog = try grants()
        model.draft = " \n\t"
        let prompt = "  Original\r\n*instruction* 🔎 "
        XCTAssertEqual(model.insert(.reusePrompt(prompt), from: task, into: task, catalog: catalog), .inserted)
        XCTAssertEqual(model.draft, prompt)
        let first = try XCTUnwrap(model.historyInsertion)
        let reply = "One\r\n\r\n  **Two**\rThree\n"
        XCTAssertEqual(model.insert(.quoteReply(reply), from: task, into: task, catalog: catalog), .inserted)
        XCTAssertEqual(model.draft, prompt + "\n\n> One\n> \n>   **Two**\n> Three\n> \n\n")
        XCTAssertNotEqual(model.historyInsertion, first)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.retry)
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.canSend(task, catalog: catalog, hasEdits: false))
        XCTAssertFalse(model.canSend(task, catalog: catalog, hasEdits: true))
    }

    func testInsertionCountsUTF16IncludingQuoteAndSeparatorAndNeverTruncates() throws {
        let model = CodingTurnModel(), task = try session(), catalog = try grants()
        model.draft = String(repeating: "📆", count: 1996)
        let previous = model.draft
        XCTAssertEqual(model.insert(.quoteReply("abc"), from: task, into: task, catalog: catalog), .tooLong)
        XCTAssertEqual(model.draft, previous)
        XCTAssertNil(model.historyInsertion)
        XCTAssertEqual(model.insert(.quoteReply("📆"), from: task, into: task, catalog: catalog), .inserted)
        XCTAssertEqual(model.draft.utf16.count, CodingTurnModel.limit)
        let insertion = model.historyInsertion
        XCTAssertEqual(model.insert(.reusePrompt("x"), from: task, into: task, catalog: catalog), .tooLong)
        XCTAssertEqual(model.draft, previous + "\n\n> 📆\n\n")
        XCTAssertEqual(model.historyInsertion, insertion)
    }

    func testHistoryRequiresSameTaskAndAnEditableOpenQueue() async throws {
        let model = CodingTurnModel(), task = try session(), catalog = try grants()
        let action = CodeTurnView.DraftAction.reusePrompt("Run tests")
        let running = try session("running", version: 2, attempt: "first")
        let full = try session("running", version: 3, attempt: "first", pending: "Queued")
        model.draft = "Keep this"
        for destination in [try session(id: "another"), try session(target: "elsewhere"), full, try session("stopping")] {
            XCTAssertEqual(model.insert(action, from: task, into: destination, catalog: catalog), .unavailable)
        }
        XCTAssertEqual(model.insert(action, from: task, into: task, catalog: try grants(create: false)), .unavailable)
        XCTAssertEqual(model.draft, "Keep this")
        XCTAssertEqual(model.insert(action, from: task, into: running, catalog: catalog), .inserted)
        let request = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        XCTAssertTrue(request.queued)
        XCTAssertEqual(model.insert(action, from: running, into: running, catalog: catalog), .unavailable)
        await model.submit(request, using: TurnFixture(), catalog: catalog)
        XCTAssertNotNil(model.retry)
        XCTAssertEqual(model.insert(action, from: running, into: running, catalog: catalog), .unavailable)
        XCTAssertEqual(model.draft, "Keep this\n\nRun tests")
    }

    func testMenuTitlesDistinguishProviderAliases() {
        let sol = "openai/gpt-6.2-sol"
        let flash = "google/gemini-3.5-flash"
        let titles = CodeModelTitles().titles(for: [sol, flash])
        XCTAssertEqual(titles[sol], "GPT-6.2 Sol")
        XCTAssertEqual(titles[flash], "Gemini 3.5 Flash")
        let alias = "other/gpt-6.2-sol"
        let aliases = CodeModelTitles().titles(for: [sol, alias, sol])
        XCTAssertEqual(aliases[sol], sol)
        XCTAssertEqual(aliases[alias], alias)
    }

    func testLargeCatalogKeepsAllDistinctProviderChoices() {
        let models = (0..<5000).map { "provider-\($0)/gpt-6.2-sol" }
        let titles = CodeModelTitles().titles(for: models)
        XCTAssertEqual(titles.count, models.count)
        XCTAssertTrue(models.allSatisfy { titles[$0] == $0 })
    }

    func testSwitchModelsAndQueueOneFollowUpWithoutSharingDebugConsent() async throws {
        let api = TurnFixture(), model = CodingTurnModel()
        let catalog = try grants(), review = try session()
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
        let full = try session("running", version: 3, attempt: "first", pending: model.draft, model: "deep")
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
        let api = TurnFixture(), model = CodingTurnModel()
        let catalog = try grants(), original = try session("running", version: 3, attempt: "first")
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
        let catalog = try grants(), review = try session()
        for error in [NetworkError.httpError(statusCode: 409, message: nil),
                      .apiError(statusCode: 409, message: nil, code: nil),
                      .httpError(statusCode: 403, message: nil), .missingBearerToken] {
            let api = TurnFixture(), model = CodingTurnModel()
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
        let catalog = try grants(), review = try session()
        for explicit in [false, true] {
            let model = CodingTurnModel(), api = TurnFixture()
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
        let catalog = try grants(), review = try session()
        let model = CodingTurnModel()
        model.draft = "Update calendar"
        for item in [review, try session("running", attempt: "first")] {
            XCTAssertNil(model.begin(item, catalog: try grants(create: false), hasEdits: false))
            XCTAssertNil(model.begin(item, catalog: try grants(target: "other"), hasEdits: false))
            XCTAssertNil(model.begin(item, catalog: catalog, hasEdits: true))
        }
        for item in [try session("running"), try session("stopping"), try session(version: 0),
                     try session(pending: "Already scheduled")] {
            XCTAssertNil(model.begin(item, catalog: catalog, hasEdits: false))
        }
        XCTAssertFalse(CodingTurnModel.allowed(try session(target: "café"), try grants(target: "cafe\u{301}")))
        model.choose("deep", for: review, catalog: catalog)
        XCTAssertNil(model.begin(review, catalog: try grants(switching: false), hasEdits: false))
        XCTAssertEqual(model.draft, "Update calendar")
    }

    func testPromptLimitCountsTrimmedUTF16Units() throws {
        let model = CodingTurnModel(), review = try session(), catalog = try grants()
        model.draft = "\n\t "
        XCTAssertFalse(model.canSend(review, catalog: catalog, hasEdits: false))
        model.draft = " " + String(repeating: "📅", count: 2_000) + "\n"
        XCTAssertEqual(model.length, 4_000)
        XCTAssertTrue(model.canSend(review, catalog: catalog, hasEdits: false))
        model.draft = model.prompt + "!"
        XCTAssertNil(model.begin(review, catalog: catalog, hasEdits: false))
    }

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
        model.draft = "Check time zones"
        model.select(grant, session: running, catalog: catalog)
        let next = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false))
        XCTAssertTrue(next.queued)
        XCTAssertFalse(next.debug)
        XCTAssertNil(next.permissions)
    }

    func testDebugConsentResetsWithChoiceVersionOrRevokedAccess() throws {
        let model = CodingTurnModel(), catalog = try grants(), review = try session()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
        let review = try session(), newer = try session(version: 2)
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants(), review = try session()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
            let model = CodingTurnModel(), api = TurnFixture()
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
        let catalog = try grants(), review = try session()
        for changed in [try session(version: 2), try session(model: "deep"), try session(id: "other")] {
            let model = CodingTurnModel(), api = TurnFixture()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants(), review = try session()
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

    func testStopRejectsStaleUnrelatedOrStillRunningReceipts() async throws {
        let catalog = try grants(target: "café")
        let running = try session("running", version: 3, attempt: "one", target: "café")
        for invalid in [try session("stopping", version: 3, attempt: "one", target: "café"),
                        try session("running", version: 4, attempt: "one", target: "café"),
                        try session("stopping", version: 4, attempt: "two", target: "café"),
                        try session("stopped", version: 4, attempt: "one", target: "cafe\u{301}"),
                        try session("stopped", version: 4, attempt: "one", target: "café", id: "other")] {
            let model = CodingTurnModel(), api = TurnFixture()
            api.result = .success(invalid)
            await model.stop(running, using: api, catalog: catalog)
            XCTAssertEqual(api.calls.count, 1)
            XCTAssertNil(model.receipt)
            XCTAssertNotNil(model.failure)
            XCTAssertFalse(model.busy)
        }
    }

    func testStopWarningIgnoresStaleOrUnidentifiedUpdates() async throws {
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
        let running = try session("running", version: 3, attempt: "first", pending: "Next")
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
        let running = try session("running", version: 3, attempt: "one", pending: "Next")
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
        let model = CodingTurnModel(), api = TurnFixture(), catalog = try grants()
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
            try session("running", version: 4, attempt: "café", pending: "Other work"),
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
