import GaiaSDK
import XCTest
@testable import GaiaCode

final class SessionPermissionTests: XCTestCase {
    private func catalog(owner: String = "one", target: String = "docs", editing: Bool = true) throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":true,"canReview":true,"interactive":true,
             "draftScope":"\(owner)","targets":[{"id":"\(target)","name":"Docs","branch":"main",
             "host":"QA","interactive":\(editing)}]}
            """.utf8))
    }

    private func session(target: String = "docs", state: String = "review") throws -> CodeSession {
        try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"qa","targetId":"\(target)","title":"Documentation","repository":"Docs","branch":"main",
             "host":"QA","model":"fixture","state":"\(state)","version":1,"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"one","diff":"+Text","truncated":false,"checks":[]}}
            """.utf8))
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

    func testTargetPermissionUsesExactBytesAndIsIndependentOfCheckState() throws {
        let access = try catalog(target: "café")
        XCTAssertTrue(access.allowsDocumentTarget(try session(target: "café", state: "running")))
        XCTAssertFalse(access.allowsDocumentTarget(try session(target: "cafe\u{301}")))
        XCTAssertFalse(access.allowsDocumentTarget(try session(target: "other")))
    }
}
