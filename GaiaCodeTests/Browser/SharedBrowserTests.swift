#if DEBUG
import GaiaSDK
import XCTest
@testable import GaiaCode

private actor SharedBrowserStub: SharedBrowserService {
    private var site = FixtureSharedBrowser()
    private var current = 0
    private var attempts = [CodeBrowserAction]()
    private var failures: [Int]
    private let failedRediscovery: Int?
    private var counts = (lists: 0, closes: 0, reads: 0)
    private var listening = false

    init(failures: [Int] = [], failedRediscovery: Int? = nil) {
        self.failures = failures
        self.failedRediscovery = failedRediscovery
    }

    private func command<T: Decodable>(_ op: String, target: String = "files") throws -> T {
        let object = try site.reply(["op": op, "id": "lab", "targetId": target, "version": current])
        if let version = object["version"] as? Int { current = version }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func list() throws -> CodeBrowserDiscovery {
        counts.lists += 1
        if counts.lists > 1, let failedRediscovery {
            throw NetworkError.apiError(statusCode: failedRediscovery, message: nil, code: nil)
        }
        return try command("list")
    }

    func replacePage() throws {
        let _: CodeBrowserSession = try command("newTab")
    }

    func open(target: CodeBrowserTarget, address _: String?, viewport _: CodeBrowserViewport) throws -> CodeBrowserSession {
        try command("open", target: target.id)
    }

    func read(_: CodeBrowserSession) async throws -> CodeBrowserSession {
        counts.reads += 1
        listening = true
        defer { listening = false }
        try await Task.sleep(for: .seconds(30))
        return try command("read")
    }

    func perform(
        _ action: CodeBrowserAction, in _: CodeBrowserSession, target _: CodeBrowserTarget?
    ) throws -> CodeBrowserSession {
        XCTAssertFalse(listening)
        attempts.append(action)
        if !failures.isEmpty {
            let status = failures.removeFirst()
            if status == 409 {
                let _: CodeBrowserSession = try command("release")
            } else if status == 410 {
                let _: [String: Bool] = try command("close")
            }
            throw NetworkError.httpError(statusCode: status, message: nil)
        }
        let operation: String
        switch action {
        case .release: operation = "release"
        case .takeover: operation = "takeover"
        default: operation = "click"
        }
        return try command(operation)
    }

    func close(_: CodeBrowserSession) throws {
        counts.closes += 1
        let _: [String: Bool] = try command("close")
    }

    func check(lists: Int, actions: Int, stops: Int, reads: Int = 0) {
        XCTAssertEqual(counts.lists, lists)
        XCTAssertEqual(attempts.count, actions)
        XCTAssertEqual(counts.closes, stops)
        XCTAssertEqual(counts.reads, reads)
    }
}

@MainActor
final class SharedBrowserTests: XCTestCase {
    private let model = SharedBrowserModel()

    func testChromeListingRequiresAnExactExtensionID() {
        let id = String(repeating: "abcdefghijklmnop", count: 2)
        let store = FixtureServer(host: "chromewebstore.google.com")
        XCTAssertEqual(ChromeSetup.listing(for: id)?.absoluteString, "\(store.origin)/detail/\(id)")
        let invalid: [String?] = [nil, "", "unpacked", String(id.dropFirst()), id + "a", id.uppercased(),
                                  String(repeating: "q", count: 32), id + "\n", "\(FixtureServer().origin)/\(id)"]
        for candidate in invalid {
            XCTAssertNil(ChromeSetup.listing(for: candidate))
        }
    }

    private func complete() async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while model.busy && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertFalse(model.busy)
    }

    private func opened(_ stub: SharedBrowserStub) async throws {
        model.show(stub, workspaceReady: true)
        try await complete()
        XCTAssertTrue(model.canOpen)
        model.open()
        try await complete()
        XCTAssertNotNil(model.image)
        XCTAssertTrue(model.permits("release"))
    }

    func testControlConflictRefetchesAndDoesNotRetryTheInput() async throws {
        let stub = SharedBrowserStub(failures: [409])
        try await opened(stub)
        model.input = "example"
        model.perform(.input(.text(model.input)))
        try await complete()
        XCTAssertTrue(model.input.isEmpty)
        XCTAssertFalse(model.permits("click"))
        XCTAssertTrue(model.permits("takeover"))
        XCTAssertNotNil(model.notice)
        await stub.check(lists: 2, actions: 1, stops: 0)
        model.perform(.takeover)
        try await complete()
        XCTAssertTrue(model.permits("click"))
        XCTAssertNil(model.notice)
        model.stop()
        try await complete()
        XCTAssertNil(model.image)
        XCTAssertTrue(model.canOpen)
        await stub.check(lists: 2, actions: 2, stops: 1)
    }

    func testHidingIsNotStoppingAndEndedSessionReturnsToTargets() async throws {
        let stub = SharedBrowserStub(failures: [410])
        try await opened(stub)
        model.hide()
        XCTAssertNil(model.session)
        XCTAssertNil(model.image)
        model.show(stub, workspaceReady: true)
        try await complete()
        XCTAssertNotNil(model.session)
        model.perform(.click(x: 4, y: 9))
        try await complete()
        XCTAssertNil(model.session)
        XCTAssertTrue(model.canOpen)
        await stub.check(lists: 3, actions: 1, stops: 0)
    }

    func testReselectingAndRefreshingKeepTheEditedDestinationWithoutOpeningIt() async throws {
        let stub = SharedBrowserStub()
        model.show(stub, workspaceReady: true)
        try await complete()
        let workspace = try XCTUnwrap(model.target)
        model.address = "docs/demo.html"
        model.select(workspace)
        XCTAssertEqual(model.address, "docs/demo.html")
        model.reload()
        try await complete()
        XCTAssertEqual(model.target, workspace)
        XCTAssertEqual(model.address, "docs/demo.html")
        XCTAssertTrue(model.canOpen)
        XCTAssertNil(model.session)
        await stub.check(lists: 2, actions: 0, stops: 0)
    }

    func testStoppingChromeRemovesSpentShareUntilNextDiscovery() async throws {
        let stub = SharedBrowserStub()
        model.show(stub, workspaceReady: false)
        try await complete()
        let chrome = try XCTUnwrap(model.targets.first { $0.kind == "chrome" })
        model.select(chrome)
        model.open()
        try await complete()
        XCTAssertEqual(model.session?.kind, "chrome")

        model.stop()
        try await complete()
        XCTAssertNil(model.session)
        XCTAssertNil(model.image)
        XCTAssertFalse(model.targets.contains(chrome))
        XCTAssertEqual(model.target?.kind, "private")
        XCTAssertTrue(model.canOpen)
        model.select(chrome)
        XCTAssertEqual(model.target?.kind, "private")

        model.reload()
        try await complete()
        XCTAssertTrue(model.targets.contains(chrome))
        await stub.check(lists: 2, actions: 0, stops: 1)
    }

    func testInterruptedTransportRequiresRefreshWithoutReplaying() async throws {
        let stub = SharedBrowserStub(failures: [503])
        try await opened(stub)
        model.perform(.click(x: 4, y: 9))
        try await complete()
        XCTAssertTrue(model.stale)
        XCTAssertFalse(model.permits("click"))
        model.reload()
        try await complete()
        XCTAssertFalse(model.stale)
        await stub.check(lists: 2, actions: 1, stops: 0)
        model.hide()
    }

    func testActionCancelsAndJoinsInFlightRead() async throws {
        let stub = SharedBrowserStub()
        try await opened(stub)
        try await Task.sleep(for: .milliseconds(1650))
        model.giveControl(on: try XCTUnwrap(model.currentPage))
        try await complete()
        XCTAssertTrue(model.permits("takeover"))
        await stub.check(lists: 1, actions: 1, stops: 0, reads: 1)
        model.hide()
    }

    func testDeniedRediscoveryClearsPixelsControlsAndDraft() async throws {
        for (first, denial) in [(409, 403), (404, 401), (410, 403), (409, 401)] {
            let stub = SharedBrowserStub(failures: [first], failedRediscovery: denial)
            try await opened(stub)
            model.zoomIn()
            model.input = "unsubmitted text"
            model.perform(.click(x: 4, y: 9))
            try await complete()
            XCTAssertTrue(model.stale)
            XCTAssertNil(model.image)
            XCTAssertNil(model.session)
            XCTAssertNil(model.currentPage)
            XCTAssertTrue(model.address.isEmpty)
            XCTAssertTrue(model.input.isEmpty)
            XCTAssertTrue(model.targets.isEmpty)
            XCTAssertEqual(model.zoom, 1)
            XCTAssertTrue(model.issue?.contains("permissions") == true)
            await stub.check(lists: 2, actions: 1, stops: 0)
        }
    }

    func testChangingTabsInvalidatesPreviousHandoff() async throws {
        let stub = SharedBrowserStub()
        try await opened(stub)
        let original = try XCTUnwrap(model.currentPage)
        model.input = "for the first tab"
        try await stub.replacePage()
        model.reload()
        try await complete()
        XCTAssertTrue(model.input.isEmpty)
        XCTAssertNotEqual(original, model.currentPage)
        model.giveControl(on: original)
        try await complete()
        await stub.check(lists: 2, actions: 0, stops: 0)
        model.giveControl(on: try XCTUnwrap(model.currentPage))
        try await complete()
        XCTAssertTrue(model.permits("takeover"))
        await stub.check(lists: 2, actions: 1, stops: 0)
        model.hide()
    }

    func testChromeHandoffNamesOnlyTheSharedTabsAndExpiresWhenMembershipChanges() throws {
        var fixture = FixtureSharedBrowser()
        var object = try fixture.reply(["op": "open", "targetId": "chrome"])
        func session() throws -> CodeBrowserSession {
            try JSONDecoder().decode(CodeBrowserSession.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let group = try session()
        XCTAssertEqual(group.tabs.count, 2)
        XCTAssertTrue(group.allows("selectTab"))
        XCTAssertFalse(group.allows("closeTab"))
        XCTAssertFalse(group.allows("newTab"))
        let approved = BrowserPageIdentity(group)
        XCTAssertTrue(approved.sharingNotice.contains("2 selected Chrome tabs"))

        object["tabs"] = [["id": "one", "title": "Calendar", "active": true]] as [[String: Any]]
        let single = BrowserPageIdentity(try session())
        XCTAssertNotEqual(approved, single)
        XCTAssertTrue(single.sharingNotice.contains("This Chrome tab"))
        XCTAssertTrue(single.sharingNotice.contains("until you stop sharing"))
    }

    func testWorkspaceNeedsReviewStateAndSnapshotToOpenButNotToKeepViewing() async throws {
        func task(_ state: String, hasReview: Bool) throws -> CodeSession {
            var object: [String: Any] = [
                "id": "demo", "title": "Tasks", "model": "demo", "branch": "demo", "host": "QA",
                "repository": "Demo", "updatedAt": "2026-12-26T00:00:00Z", "version": 2, "state": state,
            ]
            if hasReview {
                object["review"] = ["revision": "abc", "diff": "", "truncated": false, "checks": []] as [String: Any]
            }
            return try JSONDecoder().decode(CodeSession.self, from: JSONSerialization.data(withJSONObject: object))
        }
        XCTAssertFalse(try task("review", hasReview: false).browserWorkspaceReady)
        XCTAssertFalse(try task("running", hasReview: true).browserWorkspaceReady)
        let ready = try task("review", hasReview: true)
        XCTAssertTrue(ready.browserWorkspaceReady)

        let stub = SharedBrowserStub()
        model.show(stub, workspaceReady: false)
        try await complete()
        let workspace = try XCTUnwrap(model.targets.first { $0.kind == "workspace" })
        XCTAssertFalse(model.available(workspace))
        XCTAssertEqual(model.target?.kind, "private")
        XCTAssertTrue(model.canOpen)
        model.workspaceReady = ready.browserWorkspaceReady
        model.select(workspace)
        model.workspaceReady = false
        model.open()
        XCTAssertFalse(model.canOpen)
        XCTAssertFalse(model.busy)
        model.workspaceReady = true
        model.open()
        try await complete()
        model.workspaceReady = false
        XCTAssertNotNil(model.image)
        XCTAssertTrue(model.permits("close"))
        model.hide()
    }

    func testLocalZoomAndPanKeepClicksInTheHostCoordinateSpace() {
        let viewport = CodeBrowserViewport(width: 1200, height: 600)
        let size = CGSize(width: 400, height: 700)
        let frame = BrowserFrame(viewport: viewport, size: size)
        XCTAssertNil(frame.point(CGPoint(x: 20, y: 10)))
        let center = CGPoint(x: 200, y: 350)
        XCTAssertEqual(frame.point(center)?.x, 600)
        XCTAssertEqual(frame.scroll(at: center, translation: CGSize(width: 0, height: -40)),
                       .scroll(x: 600, y: 300, deltaX: 0, deltaY: 120))

        model.zoomIn()
        let panned = BrowserFrame(viewport: viewport, size: size, zoom: model.zoom,
                                  pan: CGSize(width: -400, height: 650))
        model.pan(to: panned, size: size)
        XCTAssertEqual(model.pan, CGSize(width: -200, height: 0))
        XCTAssertEqual(panned.point(center)?.x, 900)
        XCTAssertEqual(panned.point(center)?.y, 300)
        model.setZoom(10)
        XCTAssertEqual(model.zoom, 4)
        model.hide()
        XCTAssertEqual(model.zoom, 1)
        XCTAssertEqual(model.pan, .zero)
    }
}
#endif
