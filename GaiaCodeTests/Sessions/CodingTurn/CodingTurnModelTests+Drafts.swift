import Foundation
@testable import GaiaCodeReview
import GaiaSDK
import XCTest
@testable import GaiaCode

extension CodingTurnModelTests {
    func testOnlyDirectComposerTurnsKeepTheirOriginOnExplicitRetry() async throws {
        let catalog = try grants()
        let review = try session()
        for direct in [true, false] {
            let model = CodingTurnModel()
            let api = TurnFixture()
            model.draft = "How are the checks?"
            let initial = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false, directComposer: direct))
            await model.submit(initial, using: api, catalog: catalog)
            let replay = try XCTUnwrap(model.begin(review, catalog: catalog, hasEdits: false,
                                                   replay: true, directComposer: true))
            await model.submit(replay, using: api, catalog: catalog)
            XCTAssertEqual(api.turns.map(\.directComposer), [direct, direct])
            XCTAssertEqual(initial.id, replay.id)
        }
        let model = CodingTurnModel()
        model.draft = "Later"
        let running = try session("running", attempt: "work")
        let queued = try XCTUnwrap(model.begin(running, catalog: catalog, hasEdits: false, directComposer: true))
        XCTAssertTrue(queued.queued)
        XCTAssertFalse(queued.directComposer)
    }

    func testTranscriptInsertionKeepsDraftAndSelectionWhenTooLongOrUnavailable() throws {
        let model = CodingTurnModel()
        let task = try session()
        let catalog = try grants()
        let notes = String(repeating: "x", count: CodingTurnModel.limit - 3)
        model.draft = notes
        XCTAssertEqual(model.insertTranscript("📆", from: task, into: task, catalog: catalog), .inserted)
        let insertion = try XCTUnwrap(model.historyInsertion)
        XCTAssertEqual(model.draft, notes + "\n📆")
        XCTAssertEqual(model.length, CodingTurnModel.limit)
        XCTAssertEqual(model.insertTranscript("A", from: task, into: task, catalog: catalog), .tooLong)
        let full = try session("running", attempt: "a", controls: .init(pending: "Already queued"))
        XCTAssertEqual(model.insertTranscript("A", from: task, into: full, catalog: catalog), .unavailable)
        let other = try session(id: "other")
        XCTAssertEqual(model.insertTranscript("A", from: task, into: other, catalog: catalog), .unavailable)
        XCTAssertEqual(model.historyInsertion, insertion)
        XCTAssertEqual(model.draft, notes + "\n📆")
    }

    func testDraftReusePreservesRawTextAndQuotesEveryReplyLineWithoutSending() throws {
        let model = CodingTurnModel()
        let task = try session()
        let catalog = try grants()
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
        let model = CodingTurnModel()
        let task = try session()
        let catalog = try grants()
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
        let model = CodingTurnModel()
        let task = try session()
        let catalog = try grants()
        let action = CodeTurnView.DraftAction.reusePrompt("Run tests")
        let running = try session("running", version: 2, attempt: "first")
        let full = try session("running", version: 3, attempt: "first", controls: .init(pending: "Queued"))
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
}
