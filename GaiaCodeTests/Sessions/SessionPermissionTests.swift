import GaiaSDK
import XCTest
@testable import GaiaCode

final class SessionPermissionTests: XCTestCase {
    private func catalog(owner: String = "one", target: String = "docs", editing: Bool = true,
                         sideChat: Bool = true) throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":true,"canReview":true,"interactive":true,"sideChat":\(sideChat),
             "draftScope":"\(owner)","targets":[{"id":"\(target)","name":"Docs","branch":"main",
             "host":"QA","interactive":\(editing)}]}
            """.utf8))
    }

    private func session(id: String = "qa", target: String? = "docs", state: String = "review") throws -> CodeSession {
        let targetJSON = target.map { "\"\($0)\"" } ?? "null"
        return try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"\(id)","targetId":\(targetJSON),"title":"Documentation","repository":"Docs","branch":"main",
             "host":"QA","model":"fixture","state":"\(state)","version":1,"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"one","diff":"+Text","truncated":false,"checks":[]}}
            """.utf8))
    }

    private func sidebarPage(_ ids: [String], version: Int = 2, next: String? = nil) throws -> CodeSessionsClient.Page {
        let rows: [[String: Any]] = ids.map { id in
            ["id": id, "targetId": "docs", "title": "Done", "repository": "Docs", "branch": "main",
             "host": "QA", "model": "fixture", "state": "review", "version": version, "updatedAt": "2026-01-01T00:00:01Z"]
        }
        var page: [String: Any] = ["sessions": rows]
        page["next"] = next
        return try JSONDecoder().decode(CodeSessionsClient.Page.self, from: JSONSerialization.data(withJSONObject: page))
    }

    @MainActor
    func testRememberedDraftRequiresSameAuthorityTargetAndFreshAccess() throws {
        let original = SessionBrowserViewModel()
        original.catalog = try catalog()
        let item = try session()
        original.show(item)
        original.panes.coding.draft = "Ready for review"
        let saved = try XCTUnwrap(original.rememberedSelection)
        let next = SessionBrowserViewModel()
        next.catalog = try catalog(owner: "another")
        XCTAssertFalse(next.restore(saved, item: item))
        XCTAssertNil(next.selected)
        next.catalog = try catalog()
        XCTAssertFalse(next.restore(saved, item: try session(target: "removed")))
        XCTAssertNil(next.selected)
        XCTAssertTrue(next.restore(saved, item: item))
        XCTAssertEqual(next.selected, item.id)
        XCTAssertEqual(next.panes.coding.draft, "Ready for review")
        XCTAssertNil(next.panes.coding.retry)
        XCTAssertFalse(next.panes.coding.busy)
        next.expire()
        XCTAssertNil(next.rememberedSelection)
    }

    @MainActor
    func testSidebarPollUpdatesOtherSessionsWithoutResettingPagesOrDrafts() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session(state: "running"))
        browser.nextPage = "keep"
        browser.panes.coding.draft = "Unsent"
        XCTAssertNil(browser.sidebarRefresh)
        browser.items.append(try session(id: "second", state: "queued"))
        browser.items.append(try session(id: "third", state: "running"))
        XCTAssertEqual(browser.sidebarRefresh, browser.generation)
        var requests = [String?]()
        await browser.refreshSidebar { cursor in
            requests.append(cursor)
            if cursor == nil { return try self.sidebarPage(["qa", "second"], next: "older") }
            return try self.sidebarPage(["unloaded", "third"], next: "not needed")
        }
        XCTAssertEqual(requests, [nil, "older"])
        XCTAssertEqual(browser.items.map(\.id), ["qa", "second", "third"])
        XCTAssertEqual(browser.items.map(\.state), ["running", "review", "review"])
        XCTAssertEqual(browser.nextPage, "keep")
        XCTAssertEqual(browser.panes.coding.draft, "Unsent")
        XCTAssertNil(browser.sidebarRefresh)
    }

    @MainActor
    func testSidebarPollRechecksSelectionVersionAndAuthority() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.items = try ["first", "second"].map { try session(id: $0, state: "running") }
        await browser.refreshSidebar { _ in
            browser.selected = "first"
            return try self.sidebarPage(["first", "second"], version: 1)
        }
        XCTAssertEqual(browser.items.map(\.state), ["running", "running"])
        await browser.refreshSidebar { _ in
            browser.selected = "second"
            return try self.sidebarPage(["first", "second"])
        }
        XCTAssertEqual(browser.items.map(\.state), ["running", "running"])
        await browser.refreshSidebar { _ in
            browser.catalog = try self.catalog(owner: "other")
            browser.items = [try self.session(id: "first", state: "running")]
            return try self.sidebarPage(["first"])
        }
        XCTAssertEqual(browser.items.first?.state, "running")
    }

    @MainActor
    func testSidebarPollDiscardsObsoleteErrorsAndHonorsAccessLoss() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.items = [try session(state: "running")]
        await browser.refreshSidebar { _ in
            browser.generation = UUID()
            throw NetworkError.httpError(statusCode: 401, message: nil)
        }
        XCTAssertFalse(browser.renewalRequired)
        await browser.refreshSidebar { _ in throw CancellationError() }
        XCTAssertFalse(browser.sidebarStale)
        await browser.refreshSidebar { _ in throw NetworkError.invalidResponse }
        XCTAssertTrue(browser.sidebarStale)
        XCTAssertEqual(browser.items.count, 1)
        await browser.refreshSidebar { _ in throw NetworkError.httpError(statusCode: 401, message: nil) }
        XCTAssertTrue(browser.renewalRequired)
        XCTAssertTrue(browser.items.isEmpty)
        XCTAssertNil(browser.sidebarRefresh)
    }

    @MainActor
    func testSwitchingDuringDetailRefreshKeepsTheNewSelectionAndDraft() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        let first = try session(id: "first")
        let second = try session(id: "second")
        browser.show(first)
        let page = try JSONDecoder().decode(CodeSessionsClient.Page.self, from: Data(#"{"sessions":[],"next":"older"}"#.utf8))
        var requested = [String]()
        let refreshed = try await browser.refreshPage(page, generation: browser.generation) { id in
            requested.append(id)
            if id == first.id {
                browser.show(second)
                browser.panes.coding.draft = "Keep this draft"
                return first
            }
            return second
        }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(requested, ["first", "second"])
        XCTAssertEqual(browser.selected, second.id)
        XCTAssertEqual(browser.items.map(\.id), [second.id])
        XCTAssertEqual(browser.nextPage, "older")
        browser.selected = nil
        browser.selected = second.id
        XCTAssertEqual(browser.panes.coding.draft, "Keep this draft")
    }

    @MainActor
    func testObsoleteDetailCannotDeselectOrInvalidateCurrentFilesButDenialCan() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        let task = try session()
        browser.show(task)
        let files = browser.panes.files
        files.open("README.md")
        browser.panes.coding.draft = "Unsent"
        let page = try JSONDecoder().decode(CodeSessionsClient.Page.self, from: Data(#"{"sessions":[]}"#.utf8))
        let stale = try await browser.refreshPage(page, generation: browser.generation) { _ in
            browser.generation = UUID()
            throw NetworkError.httpError(statusCode: 403, message: nil)
        }
        XCTAssertFalse(stale)
        XCTAssertFalse(files.writes.invalidated)
        XCTAssertEqual(browser.selected, task.id)
        let current = try await browser.refreshPage(page, generation: browser.generation) { _ in
            throw NetworkError.httpError(statusCode: 403, message: nil)
        }
        XCTAssertTrue(current)
        XCTAssertTrue(files.writes.invalidated)
        XCTAssertNil(browser.selected)
        XCTAssertTrue(browser.items.isEmpty)
        browser.show(task)
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
    }

    @MainActor
    func testReturningToRunningSessionRestoresUnsentQuestion() throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session(state: "running"))
        XCTAssertEqual(browser.panes.tab, .history)
        browser.panes.select(.side)
        browser.panes.discussion.draft = "Check the time"
        browser.selected = nil
        browser.selected = "qa"
        XCTAssertEqual(browser.panes.tab, .side)
        XCTAssertEqual(browser.panes.discussion.draft, "Check the time")
    }

    @MainActor
    func testRevocationClearsOpenPathBeforePageReturnsAndRegrantUsesFreshFiles() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session())
        let previous = browser.panes.files
        previous.open("docs/README.md")
        // Only the capabilities request completes. The session page may fail.
        XCTAssertTrue(try browser.refreshAccess(catalog(editing: false), generation: browser.generation))
        XCTAssertEqual(browser.selected, "qa")
        XCTAssertEqual(browser.items.map(\.id), ["qa"])
        XCTAssertTrue(previous.writes.invalidated)
        XCTAssertTrue(previous.paths.isEmpty)
        XCTAssertNil(browser.panes.files.selected)
        XCTAssertTrue(try browser.refreshAccess(catalog(), generation: browser.generation))
        let granted = browser.panes.files
        XCTAssertFalse(granted === previous)
        granted.open("fresh.md")
        XCTAssertEqual(granted.selected, "fresh.md")
    }

    @MainActor
    func testObsoleteGrantResponseCannotReplaceCurrentWorkspace() async throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session())
        let files = browser.panes.files
        files.open("current.md")
        let old = browser.generation
        browser.generation = UUID()
        XCTAssertFalse(try browser.refreshAccess(catalog(owner: "other"), generation: old))
        XCTAssertTrue(browser.panes.files === files)
        XCTAssertEqual(files.selected, "current.md")
        XCTAssertTrue(try browser.refreshAccess(catalog(owner: "other"), generation: browser.generation))
        XCTAssertTrue(files.writes.invalidated)
        XCTAssertTrue(browser.panes.files.paths.isEmpty)
    }

    @MainActor
    func testScopeChangeClearsSelectionAndCachedDraftsBeforeFetchingPage() throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        let previous = try session(id: "previous")
        let current = try session()
        browser.show(previous)
        browser.panes.discussion.draft = "Previous question"
        browser.show(current)
        browser.panes.coding.draft = "Current task"
        browser.nextPage = "old cursor"
        browser.filter = "private search"
        browser.creating = true
        XCTAssertTrue(try browser.refreshAccess(catalog(owner: "other"), generation: browser.generation))
        XCTAssertNil(browser.selected)
        XCTAssertTrue(browser.items.isEmpty)
        XCTAssertNil(browser.nextPage)
        XCTAssertTrue(browser.filter.isEmpty)
        XCTAssertFalse(browser.creating)
        // The new authority can reuse both task IDs and the same target.
        browser.show(current)
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
        browser.show(previous)
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
    }

    @MainActor
    func testRemovedTargetClearsActiveReviewWithoutDroppingLegacyOrReviewOnlyRows() throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog(target: "café")
        let revoked = try session(target: "café")
        browser.items = [try session(id: "legacy", target: nil), try session(id: "shared", target: "other")]
        browser.show(revoked)
        browser.panes.discussion.draft = "Private"
        let files = browser.panes.files
        files.open("README.md")
        XCTAssertTrue(try browser.refreshAccess(catalog(target: "cafe\u{301}"), generation: browser.generation))
        XCTAssertTrue(files.writes.invalidated)
        XCTAssertNil(browser.selected)
        XCTAssertEqual(browser.items.map(\.id), ["legacy", "shared"])
        browser.selected = "shared"
        XCTAssertTrue(try browser.refreshAccess(catalog(target: "café"), generation: browser.generation))
        XCTAssertEqual(browser.selected, "shared")
        browser.show(revoked)
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
    }

    @MainActor
    func testReopenResumesOnlyAnUnfinishedDiscussion() throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session())
        browser.panes.select(.side)
        browser.panes.discussion.draft = "Which check ran?"
        browser.selected = nil
        browser.selected = "qa"
        XCTAssertEqual(browser.panes.tab, .side)
        XCTAssertEqual(browser.panes.discussion.draft, "Which check ran?")
        browser.panes.select(.changes)
        browser.selected = nil
        browser.selected = "qa"
        XCTAssertEqual(browser.panes.tab, .history)
        XCTAssertEqual(browser.panes.discussion.draft, "Which check ran?")
        browser.panes.select(.side)
        browser.selected = nil
        browser.catalog = try catalog(sideChat: false)
        browser.selected = "qa"
        XCTAssertEqual(browser.panes.tab, .history)
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
    }

    @MainActor
    func testSeparateComposerDraftsSurviveBackButNeverRegrantOrExpiry() throws {
        let browser = SessionBrowserViewModel()
        browser.catalog = try catalog()
        browser.show(try session())
        browser.panes.select(.history)
        browser.panes.coding.draft = "Run the tests"
        browser.panes.discussion.draft = "What is covered?"
        browser.selected = nil
        browser.selected = "other"
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
        browser.selected = "qa"
        XCTAssertEqual(browser.panes.tab, .history)
        XCTAssertEqual(browser.panes.coding.draft, "Run the tests")
        XCTAssertEqual(browser.panes.discussion.draft, "What is covered?")
        browser.selected = nil
        browser.catalog = try catalog(target: "other")
        browser.catalog = try catalog()
        browser.selected = "qa"
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
        XCTAssertTrue(browser.panes.discussion.draft.isEmpty)
        browser.panes.coding.draft = "Private"
        browser.selected = nil
        browser.expire()
        browser.catalog = try catalog()
        browser.show(try session())
        XCTAssertTrue(browser.panes.coding.draft.isEmpty)
    }

    func testTargetPermissionUsesExactBytesAndIsIndependentOfCheckState() throws {
        let access = try catalog(target: "café")
        XCTAssertTrue(access.allowsDocumentTarget(try session(target: "café", state: "running")))
        XCTAssertFalse(access.allowsDocumentTarget(try session(target: "cafe\u{301}")))
        XCTAssertFalse(access.allowsDocumentTarget(try session(target: "other")))
    }
}
