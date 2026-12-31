import Foundation
import GaiaSDK
import XCTest
@testable import GaiaCode

@MainActor
final class ConversationWindowTests: XCTestCase {
    private func page(_ start: Int, _ total: Int) -> [String: Any] {
        let turns = (start..<min(start + 40, total)).map { ["prompt": "Question \($0)", "summary": "Answer \($0)"] }
        return ["history": turns, "historyStart": start, "historyTotal": total]
    }

    private func snapshot(_ total: Int, start: Int? = nil, update: ((inout [[String: String]]) -> Void)? = nil) throws -> CodeSession {
        var fields = page(start ?? max(0, total - 40), total)
        if let update {
            var turns = try XCTUnwrap(fields["history"] as? [[String: String]])
            update(&turns)
            fields["history"] = turns
        }
        fields.merge(["id": "calendar", "title": "Calendar", "repository": "calendar", "branch": "main",
                      "host": "QA", "model": "Standard", "state": "review", "version": 8,
                      "updatedAt": "2026-01-01T00:00:00Z"]) { _, value in value }
        return try JSONDecoder().decode(CodeSession.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testPublicationMessageAppearsOnceAndNewerStatusesStayVisible() throws {
        let message = "Opened draft PR #1 on GitHub. Opened one related PR."
        func pullRequest(_ repository: String, _ id: Int) -> String {
            "https://github.com/example/\(repository)/pull/\(id)"
        }
        let url = pullRequest("watch", 1)
        let childURL = pullRequest("alerts", 2)
        let links = "- [example/watch #1](\(url))\n- [example/alerts #2](\(childURL))"
        func repeats(_ summary: String, state: String = "review") throws -> Bool {
            let fields: [String: Any] = [
                "id": "calendar", "title": "Calendar", "repository": "calendar", "branch": "main",
                "host": "QA", "model": "Standard", "state": state, "version": 8,
                "updatedAt": "2026-01-01T00:00:00Z", "history": [["summary": summary]],
                "github": true, "pullRequest": url, "relatedTasks": [[
                    "id": "alerts", "targetId": "alerts", "repository": "alerts", "host": "QA",
                    "branch": "main", "version": 3, "state": "review", "needsInput": false, "pullRequest": childURL
                ]]
            ]
            let item = try JSONDecoder().decode(CodeSession.self, from: JSONSerialization.data(withJSONObject: fields))
            return SessionHistory.repeatsMessage(message, in: item, latest: item.history?.last)
        }
        XCTAssertTrue(try repeats(message))
        XCTAssertTrue(try repeats("\(message)\n\n\(links)"))
        XCTAssertTrue(try repeats("Tests passed.\n\n\(message)\n\n\(links)"))
        XCTAssertFalse(try repeats("Earlier status: \(message)\n\n\(links)"))
        XCTAssertFalse(try repeats("\(message)\n\n\(links)\nNeeds changes."))
        XCTAssertFalse(try repeats("\(message)\n\n- [other](https://github.com/example/other/pull/1)"))
        XCTAssertFalse(try repeats("\(message)\n\n\(links)", state: "failed"))
    }

    func testStopBadgeStaysUnlessTheLatestMessageStatesTheOutcome() throws {
        func showsOutcome(_ summary: String, message: String? = nil) throws -> Bool {
            var fields: [String: Any] = [
                "id": "calendar", "title": "Calendar", "repository": "calendar", "branch": "main",
                "host": "QA", "model": "Standard", "state": "stopped", "version": 8,
                "updatedAt": "2026-01-01T00:00:00Z", "history": [["summary": summary]]
            ]
            fields["message"] = message
            let data = try JSONSerialization.data(withJSONObject: fields)
            let item = try JSONDecoder().decode(CodeSession.self, from: data)
            return SessionHistory.showsOutcome(item, latest: item.history?.last)
        }
        XCTAssertFalse(try showsOutcome(""))
        XCTAssertFalse(try showsOutcome("The calendar service stopped."))
        XCTAssertTrue(try showsOutcome("Task stopped."))
        XCTAssertTrue(try showsOutcome("", message: "Stopped"))
    }

    func testEveryTurnInOneHundredThousandCanBeVisitedWithThreeResidentPages() async throws {
        let total = 100_000
        let session = try snapshot(total)
        let window = ConversationWindow()
        var cursor = total - 40
        var reads = 0
        let start = ContinuousClock.now
        while cursor > 0 {
            await window.move(.older, in: session) { before, from in
                reads += 1
                XCTAssertNil(from)
                XCTAssertEqual(before, cursor)
                let data = try JSONSerialization.data(withJSONObject: self.page(cursor - 40, total))
                return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
            }
            let page = window.visible(in: session)
            cursor -= 40
            XCTAssertEqual(page.start, cursor)
            XCTAssertEqual(page.turns.first?.prompt, "Question \(cursor)")
            XCTAssertEqual(page.turns.last?.summary, "Answer \(page.end - 1)")
            XCTAssertEqual(window.jump?.turn, cursor + 40)
            XCTAssertLessThanOrEqual(page.turns.count, 120)
            if window.failedDirection != nil { return XCTFail("Unexpected load failure") }
        }
        XCTAssertEqual(reads, 2499)
        var last = window.visible(in: session).end
        while last < total {
            await window.move(.newer, in: session) { before, start in
                reads += 1
                XCTAssertNil(before)
                XCTAssertEqual(start, last)
                let data = try JSONSerialization.data(withJSONObject: self.page(last, total))
                return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
            }
            let page = window.visible(in: session)
            XCTAssertEqual(window.jump?.turn, last - 1)
            XCTAssertEqual(window.jump?.alignTop, false)
            last += 40
            XCTAssertEqual(page.end, last)
            XCTAssertEqual(page.turns.first?.prompt, "Question \(last - 120)")
            XCTAssertEqual(page.turns.last?.summary, "Answer \(last - 1)")
            XCTAssertLessThanOrEqual(page.turns.count, 120)
            if window.failedDirection != nil { return XCTFail("Unexpected load failure") }
        }

        print("100,000 turns in both directions, \(reads) API reads, 120-turn bound, \(start.duration(to: .now))")
        // The last 40 turns are already available on the live session.
        XCTAssertEqual(reads, 2499 + 2496)
        XCTAssertEqual(window.visible(in: session).turns.last?.summary, "Answer 99999")

        // Reading an older row retains it when new turns arrive. A reader
        // pinned to the bottom resumes with the same page as a fresh open.
        let updated = try snapshot(total + 1)
        XCTAssertEqual(window.visible(in: updated).start, total - 120)
        window.latest()
        XCTAssertEqual(window.visible(in: updated).turns.last?.summary, "Answer 100000")
    }

    func testLiveUpdatesDoNotJumpFromAnOlderPageWhileLoadingItsNeighbor() {
        let older = ConversationWindow.Jump(turn: 40, alignTop: true)
        let latest = TimelineUpdate(revision: 1, jump: nil, atLatestPage: true)
        let arrived = TimelineUpdate(revision: 2, jump: older, atLatestPage: false)
        let browsing = TimelineUpdate(revision: 3, jump: older, atLatestPage: false)
        XCTAssertFalse(arrived.shouldFollow(from: latest))
        XCTAssertFalse(browsing.shouldFollow(from: arrived))
        // A full window that just lost its live tail should still follow it.
        let full = TimelineUpdate(revision: 2, jump: older, atLatestPage: true)
        XCTAssertTrue(browsing.shouldFollow(from: full))
        let update = TimelineUpdate(revision: 3, jump: older, atLatestPage: true)
        XCTAssertTrue(update.shouldFollow(from: full))
    }

    func testPageFailureCancellationAndLiveTail() async throws {
        let session = try snapshot(100_001)
        let window = ConversationWindow()
        await window.move(.older, in: session) { _, _ in throw URLError(.timedOut) }
        XCTAssertEqual(window.failedDirection, .older)
        XCTAssertEqual(window.visible(in: session).start, 99_961)
        await window.move(.older, in: session) { _, _ in
            window.cancel()
            let data = try JSONSerialization.data(withJSONObject: self.page(99_921, 100_001))
            return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
        }
        XCTAssertNil(window.failedDirection)
        XCTAssertEqual(window.visible(in: session).start, 99_961)
        await window.move(.older, in: session) { before, _ in
            XCTAssertEqual(before, 99_961)
            let data = try JSONSerialization.data(withJSONObject: self.page(99_921, 100_001))
            return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
        }
        let next = try snapshot(100_002)
        XCTAssertEqual(window.visible(in: next).start, 99_921)
        XCTAssertEqual(window.visible(in: next).turns.last?.summary, "Answer 100001")
        window.latest()
        XCTAssertEqual(window.visible(in: next).start, 99_962)
    }

    func testFullWindowRefreshesOverlappingAnswerWhenNewTurnArrives() async throws {
        let session = try snapshot(160)
        let window = ConversationWindow()
        for start in [80, 40] {
            await window.move(.older, in: session) { _, _ in
                let data = try JSONSerialization.data(withJSONObject: self.page(start, 160))
                return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
            }
        }
        let next = try snapshot(161) { turns in turns[38]["summary"] = "Finished" }
        let page = window.visible(in: next)
        XCTAssertEqual(page.start, 40)
        XCTAssertEqual(page.end, 160)
        XCTAssertEqual(page.turns.last?.summary, "Finished")
        window.latest()
        XCTAssertEqual(window.visible(in: next).turns.last?.prompt, "Question 160")
    }

    func testPartialSnapshotDoesNotHideNewerPagesOrLoseFailedDirection() async throws {
        let session = try snapshot(95, start: 0)
        let window = ConversationWindow()
        await window.move(.newer, in: session) { _, _ in throw URLError(.timedOut) }
        XCTAssertEqual(window.failedDirection, .newer)
        await window.move(.newer, in: session) { _, start in
            XCTAssertEqual(start, 40)
            let data = try JSONSerialization.data(withJSONObject: self.page(40, 95))
            return try JSONDecoder().decode(CodeSession.HistoryPage.self, from: data)
        }
        XCTAssertNil(window.failure)
        XCTAssertEqual(window.visible(in: session).turns.last?.prompt, "Question 79")
    }

    func testTabsDeduplicateRetainFilesAndRemoveRevokedTools() async {
        let files = SessionFiles()
        files.select(.files)
        files.open("README.md")
        files.select(.checks)
        files.select(.terminal)
        files.select(.checks)
        XCTAssertEqual(files.tools, [.changes, .files, .checks, .terminal])
        XCTAssertEqual(files.tabs, [FilePath("README.md")])
        files.reconcileTools([.changes, .checks])
        XCTAssertEqual(files.tools, [.changes, .checks])
        files.closeTool(.checks)
        XCTAssertEqual(files.selection, .tool(.changes))
        files.closeTool(.changes)
        XCTAssertEqual(files.selection, .file(FilePath("README.md")))
        files.close("README.md")
        XCTAssertEqual(files.selection, .tool(.changes))
        XCTAssertEqual(files.openTabs.count, 1)
    }
}
