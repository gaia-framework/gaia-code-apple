import Foundation
import GaiaSDK
import XCTest
@testable import GaiaCode

/// Let a request finish out of order, even when its caller was cancelled.
@MainActor
private final class DiscussionFixture: SideDiscussionClient {
    var reply = "First answer"
    var fail = false
    var holdNext = false
    var reads = 0
    var asks: [(question: String, id: UUID)] = []
    private var pending: CheckedContinuation<Void, Never>?

    func discussion(id _: String) async throws -> CodeDiscussion {
        reads += 1
        return try await response(to: "History")
    }

    func ask(id _: String, question: String, requestId: UUID) async throws -> CodeDiscussion {
        asks.append((question, requestId))
        return try await response(to: question)
    }

    private func response(to question: String) async throws -> CodeDiscussion {
        let answer = reply
        let failed = fail
        if holdNext {
            holdNext = false
            await withCheckedContinuation { pending = $0 }
        }
        if failed { throw URLError(.networkConnectionLost) }
        let data = try JSONEncoder().encode(["messages": [["question": question, "answer": answer]]])
        return try JSONDecoder().decode(CodeDiscussion.self, from: data)
    }

    func waitForRequest() async throws {
        let end = ContinuousClock.now + .seconds(2)
        while pending == nil && .now < end { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(pending)
    }

    func complete() {
        pending?.resume()
        pending = nil
    }
}

@MainActor
final class SideDiscussionViewModelTests: XCTestCase {
    func testSendTrimsQuestionAndClearsOnlyAnUnchangedDraft() async {
        let api = DiscussionFixture()
        let model = SideDiscussionViewModel()
        model.draft = "  \n\t"
        XCTAssertFalse(model.canAsk)
        await model.ask(api, id: "one")
        XCTAssertTrue(api.asks.isEmpty)
        model.draft = "  Why this change?\n"
        XCTAssertTrue(model.canAsk)
        await model.ask(api, id: "one")
        XCTAssertEqual(api.asks.map { $0.question }, ["Why this change?"])
        XCTAssertTrue(model.draft.isEmpty)
        XCTAssertFalse(model.busy || model.sending || model.canAsk)
    }

    func testLaterEditsSurviveEvenIfQuestionLooksIdentical() async throws {
        for edit in ["Next question", "  café\n", "cafe\u{301}", "café"] {
            let api = DiscussionFixture()
            let model = SideDiscussionViewModel()
            model.draft = "café"
            api.holdNext = true
            let sending = Task { await model.ask(api, id: "one") }
            try await api.waitForRequest()
            XCTAssertTrue(model.draft.isEmpty)
            XCTAssertEqual(model.pendingQuestion, "café")
            model.draft = edit
            XCTAssertTrue(model.busy && model.sending)
            XCTAssertFalse(model.canAsk)
            await model.ask(api, id: "one")
            await model.reload(api, id: "one")
            api.complete()
            await sending.value
            XCTAssertEqual(api.asks.count, 1)
            XCTAssertEqual(api.reads, 0)
            XCTAssertEqual(model.messages.first?.answer, "First answer")
            XCTAssertEqual(Data(model.draft.utf8), Data(edit.utf8))
            XCTAssertTrue(model.canAsk)
        }
    }

    func testFailedSendRetainsDraftAndReusesKeyThroughRefreshOnlyUntilConfirmed() async throws {
        let api = DiscussionFixture()
        let model = SideDiscussionViewModel()
        model.draft = "Question"
        api.fail = true
        await model.ask(api, id: "one")
        XCTAssertNotNil(model.failure)
        XCTAssertEqual(model.draft, "Question")
        XCTAssertTrue(model.canAsk)
        let key = try XCTUnwrap(api.asks.first?.id)
        api.fail = false
        await model.reload(api, id: "one")
        model.draft = "  Question\n"
        await model.ask(api, id: "one")
        XCTAssertEqual(api.asks.last?.id, key)
        XCTAssertNil(model.failure)
        model.draft = "Question"
        await model.ask(api, id: "one")
        XCTAssertEqual(api.asks.count, 3)
        XCTAssertNotEqual(api.asks.last?.id, key)
    }

    func testFailedSendDoesNotRestoreOldTextOverNextQuestionOrReuseItsKey() async throws {
        let api = DiscussionFixture()
        let model = SideDiscussionViewModel()
        model.draft = "First"
        api.fail = true
        api.holdNext = true
        let sending = Task { await model.ask(api, id: "one") }
        try await api.waitForRequest()
        model.draft = "Second"
        api.complete()
        await sending.value
        XCTAssertNotNil(model.failure)
        XCTAssertEqual(model.draft, "Second")
        XCTAssertEqual(model.unconfirmedDraft, "First")
        XCTAssertNil(model.pendingQuestion)
        api.fail = false
        await model.ask(api, id: "one")
        XCTAssertEqual(api.asks.map { $0.question }, ["First", "Second"])
        XCTAssertNotEqual(api.asks.first?.id, api.asks.last?.id)
        model.draft = "Third"
        model.appendUnconfirmedDraft()
        XCTAssertEqual(model.draft, "Third\n\nFirst")
        XCTAssertNil(model.unconfirmedDraft)
    }

    func testTabReentrySupersedesCancelledReadBeforeItReturns() async throws {
        let api = DiscussionFixture()
        let model = SideDiscussionViewModel()
        api.holdNext = true
        let previous = Task { await model.reload(api, id: "one") }
        try await api.waitForRequest()
        previous.cancel()
        api.reply = "Latest"
        await model.reload(api, id: "one")
        XCTAssertEqual(api.reads, 2)
        XCTAssertFalse(model.busy)
        api.complete()
        await previous.value
        XCTAssertEqual(model.messages.first?.answer, "Latest")
        XCTAssertNil(model.failure)
    }

    func testLateRefreshCannotReplaceANewerAnswerOrFailure() async throws {
        for failed in [true, false] {
            let api = DiscussionFixture()
            let model = SideDiscussionViewModel()
            model.draft = "Question"
            api.holdNext = true
            let earlier = Task { await model.reload(api, id: "one") }
            try await api.waitForRequest()
            XCTAssertFalse(model.canAsk)
            api.reply = "Reply"
            api.fail = failed
            await model.ask(api, id: "one")
            api.complete()
            await earlier.value
            XCTAssertEqual(model.messages.first?.answer, failed ? nil : "Reply")
            XCTAssertEqual(model.failure != nil, failed)
            XCTAssertFalse(model.busy)
        }
    }
}
