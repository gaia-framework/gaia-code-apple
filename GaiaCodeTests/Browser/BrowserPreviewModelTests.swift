import GaiaSDK
import XCTest
@testable import GaiaCode

private actor BrowserFixture: BrowserPreviewClient {
    enum Scenario {
        case dedicated, shared, legacy, noAdapter, otherDebugger, reused, paused, starting
        case otherOwner, changedTask, staleShell, lostInput, expired, shortIdle, replaced, lostStart, readConflict
        case sharedUnsupported, activeUnsupported, reusedBeforeClose, failedStart, lostResize
    }

    enum Hold { case open, read, stop }
    private var hold: Hold?
    private var waiting: CheckedContinuation<Void, Never>?

    func pause(_ operation: Hold) { hold = operation }
    func release() {
        waiting?.resume()
        waiting = nil
    }

    private func suspendIfNeeded(_ operation: Hold) async {
        guard operation == hold else { return }
        hold = nil
        await withCheckedContinuation { waiting = $0 }
    }

    func waitForReceipt(_ condition: (isolated BrowserFixture) -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(2)
        while !condition(self) && .now < end { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(self))
    }

    var suspended: Bool { waiting != nil }

    let scenario: Scenario
    private var sequence = 7
    private var state: String?
    private var runtime = "browser"
    private var path = "index.html"
    private var viewport = CodeBrowserViewport(width: 390, height: 640)
    private var inFlight = 0
    private(set) var peak = 0
    private(set) var opens = 0
    private(set) var reads = 0
    private(set) var closes = 0
    private(set) var actions = [CodeDebugger.Action]()

    init(_ scenario: Scenario) {
        self.scenario = scenario
        switch scenario {
        case .otherDebugger, .replaced, .activeUnsupported: runtime = "node"; state = "running"; path = "app.js"
        case .reused: state = "running"; path = "other.html"
        case .paused: state = "paused"
        default: break
        }
    }

    static func catalog(_ owner: String = "owner") throws -> CodeCapabilities {
        try JSONDecoder().decode(CodeCapabilities.self, from: Data("""
            {"enabled":true,"version":1,"canCreate":false,"canReview":true,"interactive":true,
             "draftScope":"\(owner)","targets":[{"id":"app","name":"Demo","branch":"main","host":"QA","shell":true}]}
            """.utf8))
    }

    static func session(_ revision: String = "tree") throws -> CodeSession {
        try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"task","targetId":"app","title":"Demo","repository":"Demo","branch":"main",
             "host":"QA","model":"fixture","state":"review","version":1,"updatedAt":"2026-01-01T00:00:00Z",
             "review":{"revision":"\(revision)","diff":"","truncated":false,"checks":[]}}
            """.utf8))
    }

    func capabilities() async throws -> CodeCapabilities {
        try Self.catalog(scenario == .otherOwner ? "other" : "owner")
    }

    func detail(id: String) async throws -> CodeSession {
        try Self.session(scenario == .changedTask ? "next" : "tree")
    }

    func freshness(of session: CodeSession) async throws -> CodeSessionsClient.Freshness { .current }

    private func shell() throws -> CodeShell {
        let legacy = scenario == .legacy
        let revision = scenario == .staleShell ? "previous" : "tree"
        let features = legacy ? #""browser""# : #""browser","browserViewport","browserInput""#
        let unsupported = [.noAdapter, .sharedUnsupported, .activeUnsupported].contains(scenario)
        let adapter = unsupported ? "" : """
            {"id":"browser","label":"Browser","extensions":[".html"],"modes":["run"],"features":[\(features)]}
            """
        let dimensions = legacy ? "" : """
            ,"browserInput":true,"viewportWidth":\(viewport.width),"viewportHeight":\(viewport.height)
            """
        let debugger = state.map { value in
            """
            ,"debug":{"path":"\(path)","runtime":"\(runtime)","state":"\(value)","output":"",
                      "breakpoints":[],"frames":[],"variables":[],"screenshot":"fixture"\(dimensions)}
            """
        } ?? ""
        let idle = scenario == .shortIdle ? #","idleTimeoutSeconds":2"# : ""
        return try JSONDecoder().decode(CodeShell.self, from: Data("""
            {"id":"lease","revision":"\(revision)","sequence":\(sequence),"dap":true,"output":"",
             "debugOnly":\(scenario != .shared && scenario != .sharedUnsupported),"adapters":[\(adapter)]\(debugger)\(idle)}
            """.utf8))
    }

    func openShell(in session: CodeSession, capabilities: CodeCapabilities, debugOnly: Bool) async throws -> CodeShell {
        XCTAssertTrue(debugOnly)
        opens += 1
        await suspendIfNeeded(.open)
        try Task.checkCancellation()
        return try shell()
    }

    func readShell(_ lease: CodeShell, sessionID: String) async throws -> CodeShell {
        reads += 1
        await suspendIfNeeded(.read)
        try Task.checkCancellation()
        if scenario == .reusedBeforeClose && state == "ended" {
            runtime = "node"; state = "running"; path = "another.js"; sequence += 1
        }
        if scenario == .expired { throw NetworkError.httpError(statusCode: 410, message: nil) }
        if scenario == .replaced { sequence += 1; path = "next.js" }
        if scenario == .readConflict { throw NetworkError.httpError(statusCode: 409, message: nil) }
        if state == "starting" { state = "running" }
        return try shell()
    }

    func debug(_ action: CodeDebugger.Action, in lease: CodeShell, sessionID: String) async throws -> CodeShell {
        XCTAssertEqual(lease.sequence, sequence)
        XCTAssertTrue(action.allowed(in: lease))
        inFlight += 1
        peak = max(inFlight, peak)
        defer { inFlight -= 1 }
        try await Task.sleep(for: .milliseconds(5))
        sequence += 1
        actions.append(action)
        switch action {
        case .startBrowser(let entry, let size):
            state = scenario == .starting ? "starting" : "running"
            if scenario == .failedStart { state = "error" }
            runtime = "browser"
            path = entry
            viewport = size ?? .legacy
            if scenario == .lostStart { throw URLError(.networkConnectionLost) }
        case .stop:
            state = "ended"
            await suspendIfNeeded(.stop)
            try Task.checkCancellation()
        case .resume: state = "running"
        case .browserInput(.resize) where scenario == .lostResize:
            throw URLError(.networkConnectionLost)
        case .browserInput(.resize(let size)): viewport = size
        case .browserInput(.text) where scenario == .lostInput:
            throw URLError(.networkConnectionLost)
        default: break
        }
        return try shell()
    }

    func closeShell(_ lease: CodeShell, sessionID: String) async throws {
        try Task.checkCancellation()
        XCTAssertEqual(lease.sequence, sequence)
        XCTAssertTrue(lease.debugOnly == true)
        XCTAssertNotEqual(lease.debug?.state.active, true)
        closes += 1
    }
}

@MainActor
final class BrowserPreviewModelTests: XCTestCase {
    private let phone = CodeBrowserViewport(width: 390, height: 640)

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    private func run(_ model: BrowserPreviewModel, _ fixture: BrowserFixture) throws {
        model.run(path: "index.html", workspace: fixture, session: try BrowserFixture.session(),
                  catalog: try BrowserFixture.catalog(), viewport: phone)
    }

    private func open(_ scenario: BrowserFixture.Scenario) async throws -> (BrowserPreviewModel, BrowserFixture) {
        let fixture = BrowserFixture(scenario)
        let model = BrowserPreviewModel()
        try run(model, fixture)
        try await waitUntil { !model.busy }
        return (model, fixture)
    }

    func testOnlyCurrentAuthorizedSavedEntryCanStart() async throws {
        for scenario in [BrowserFixture.Scenario.otherOwner, .changedTask, .staleShell, .noAdapter] {
            let (model, fixture) = try await open(scenario)
            XCTAssertTrue(model.requiresRun)
            XCTAssertNotNil(model.problem)
            let actions = await fixture.actions
            XCTAssertTrue(actions.isEmpty)
            let opens = await fixture.opens
            let opened = scenario == .staleShell || scenario == .noAdapter
            XCTAssertEqual(opens, opened ? 1 : 0)
            let closes = await fixture.closes
            XCTAssertEqual(closes, opened ? 1 : 0)
            XCTAssertFalse(model.canStop)
            XCTAssertNil(model.lease)
        }
    }

    func testFailedOpenReleasesOnlyAnIdleDedicatedLease() async throws {
        for scenario in [BrowserFixture.Scenario.sharedUnsupported, .activeUnsupported, .failedStart] {
            let (model, fixture) = try await open(scenario)
            XCTAssertTrue(model.requiresRun)
            XCTAssertNotNil(model.problem)
            XCTAssertNil(model.lease)
            let closes = await fixture.closes
            let actions = await fixture.actions
            XCTAssertEqual(closes, scenario == .failedStart ? 1 : 0)
            XCTAssertFalse(actions.contains(.stop))
        }
    }

    func testHideDuringOpenCannotRunEvenAfterRapidReturn() async throws {
        let model = BrowserPreviewModel()
        let fixture = BrowserFixture(.dedicated)
        await fixture.pause(.open)
        try run(model, fixture)
        try await fixture.waitForReceipt { $0.suspended }
        model.setVisible(false)
        model.setVisible(true)
        await fixture.release()
        try await waitUntil { !model.busy }
        XCTAssertTrue(model.requiresRun)
        let closes = await fixture.closes
        let actions = await fixture.actions
        XCTAssertEqual(closes, 1)
        XCTAssertTrue(actions.isEmpty)
    }

    func testAbandonedOpenReleasesOnlyItsOwnGuestAndCannotTouchTheNextRun() async throws {
        let model = BrowserPreviewModel()
        let old = BrowserFixture(.dedicated)
        await old.pause(.open)
        try run(model, old)
        try await old.waitForReceipt { $0.suspended }
        model.invalidate()
        let next = BrowserFixture(.reused)
        try run(model, next)
        await old.release()
        try await old.waitForReceipt { $0.closes == 1 }
        try await waitUntil { !model.busy }
        let oldActions = await old.actions
        let newCloses = await next.closes
        XCTAssertTrue(oldActions.isEmpty)
        XCTAssertEqual(newCloses, 0)
        XCTAssertEqual(model.snapshot?.path, "other.html")
        XCTAssertTrue(model.canInput)
    }

    func testHideDuringReplacementCancelsTheLaunchIntent() async throws {
        let (model, fixture) = try await open(.otherDebugger)
        await fixture.pause(.read)
        model.confirmReplacement()
        try await fixture.waitForReceipt { $0.suspended }
        model.setVisible(false)
        model.setVisible(true)
        await fixture.release()
        try await waitUntil { !model.busy }
        let actions = await fixture.actions
        let closes = await fixture.closes
        XCTAssertTrue(actions.isEmpty)
        XCTAssertEqual(closes, 0)
        XCTAssertTrue(model.requiresRun)
    }

    func testStopReceiptCanFinishCleanupAfterInvalidation() async throws {
        let (model, fixture) = try await open(.dedicated)
        await fixture.pause(.stop)
        model.stop()
        try await fixture.waitForReceipt { $0.suspended }
        model.invalidate()
        await fixture.release()
        try await fixture.waitForReceipt { $0.closes == 1 }
        XCTAssertFalse(model.didStop)
        XCTAssertNil(model.lease)
    }

    func testStopCannotReleaseAGuestTakenOverByAnotherDebugger() async throws {
        let (model, fixture) = try await open(.reusedBeforeClose)
        model.stop()
        try await waitUntil { !model.busy }
        let closes = await fixture.closes
        XCTAssertEqual(closes, 0)
        XCTAssertNotNil(model.problem)
        XCTAssertFalse(model.canStop)
    }

    func testReplaceRequiresConfirmationAndReusesOriginalLease() async throws {
        for confirm in [false, true] {
            let (model, fixture) = try await open(.otherDebugger)
            XCTAssertTrue(model.needsConfirmation)
            XCTAssertFalse(model.canStop)
            if confirm { model.confirmReplacement() } else { model.cancelReplacement() }
            try await waitUntil { !model.busy }
            let actions = await fixture.actions
            let opens = await fixture.opens
            XCTAssertEqual(opens, 1)
            XCTAssertEqual(actions, confirm ? [.stop, .startBrowser(path: "index.html", viewport: phone)] : [])
            XCTAssertEqual(model.canInput, confirm)
        }
    }

    func testConfirmationCannotStopADifferentDebugger() async throws {
        let (model, fixture) = try await open(.replaced)
        XCTAssertTrue(model.needsConfirmation)
        model.confirmReplacement()
        try await waitUntil { !model.busy }
        XCTAssertTrue(model.requiresRun)
        XCTAssertFalse(model.canStop)
        let actions = await fixture.actions
        XCTAssertTrue(actions.isEmpty)
    }

    func testAttachedBrowserAndTerminalOwnership() async throws {
        for scenario in [BrowserFixture.Scenario.shared, .dedicated, .reused] {
            let (model, fixture) = try await open(scenario)
            XCTAssertTrue(model.canStop)
            if scenario == .reused {
                XCTAssertEqual(model.snapshot?.path, "other.html")
                XCTAssertNotNil(model.notice)
            }
            model.stop()
            try await waitUntil { model.didStop }
            let actions = await fixture.actions
            let closes = await fixture.closes
            XCTAssertEqual(actions.first, scenario == .reused ? .capture : .startBrowser(path: "index.html", viewport: phone))
            XCTAssertEqual(actions.last, .stop)
            XCTAssertEqual(closes, scenario == .shared ? 0 : 1)
            XCTAssertNil(model.lease)
        }
    }

    func testQueuedInputIsOrderedAndScrollIsCoalesced() async throws {
        let (model, fixture) = try await open(.dedicated)
        let first = String(repeating: "a", count: 1023)
        let last = "👋🏽日"
        XCTAssertFalse(model.input(.text(first + "\n")))
        XCTAssertTrue(model.input(.text(first + last)))
        XCTAssertTrue(model.input(.key("Enter")))
        for _ in 0..<20 { XCTAssertTrue(model.input(.scroll(x: 11, y: 22, deltaX: 0, deltaY: 100))) }
        for operation in [CodeBrowserInput.back, .forward, .reload] { XCTAssertTrue(model.input(operation)) }
        try await waitUntil { !model.busy }
        let peak = await fixture.peak
        let actions = await fixture.actions
        XCTAssertEqual(peak, 1)
        XCTAssertEqual(actions, [
            .startBrowser(path: "index.html", viewport: phone),
            .browserInput(.text(first)), .browserInput(.text(last)), .browserInput(.key("Enter")),
            .browserInput(.scroll(x: 11, y: 22, deltaX: 0, deltaY: 1200)),
            .browserInput(.back), .browserInput(.forward), .browserInput(.reload), .capture
        ])
    }

    func testResizeOnlyLatestSuppressesStaleClicksAndPreservesKeys() async throws {
        let (model, fixture) = try await open(.dedicated)
        let landscape = CodeBrowserViewport(width: 710, height: 320)
        model.resize(CodeBrowserViewport(width: 450, height: 480))
        model.resize(landscape)
        XCTAssertFalse(model.canClick)
        model.click(x: 10, y: 20)
        XCTAssertTrue(model.input(.key("Tab")))
        try await waitUntil { !model.resizing && !model.busy }
        XCTAssertEqual(model.snapshot?.viewport, landscape)
        model.click(x: 709, y: 319)
        try await waitUntil { !model.busy }
        let actions = await fixture.actions
        XCTAssertEqual(actions.filter { $0 != .capture }, [
            .startBrowser(path: "index.html", viewport: phone), .browserInput(.key("Tab")),
            .browserInput(.resize(landscape)), .click(x: 709, y: 319)
        ])
    }

    func testLegacyHostCanClickButCannotResizeOrType() async throws {
        let (model, fixture) = try await open(.legacy)
        model.resize(CodeBrowserViewport(width: 683, height: 323))
        XCTAssertFalse(model.resizing)
        XCTAssertFalse(model.input(.key("Enter")))
        model.click(x: 1280, y: 0)
        model.click(x: 1279, y: 719)
        try await waitUntil { !model.busy }
        let actions = await fixture.actions
        XCTAssertEqual(actions, [.startBrowser(path: "index.html"), .click(x: 1279, y: 719), .capture])
    }

    func testUncertainInputReadsAndCapturesWithoutRepeatingOrSubmittingTail() async throws {
        let (model, fixture) = try await open(.lostInput)
        XCTAssertTrue(model.input(.text("test")))
        XCTAssertTrue(model.input(.key("Enter")))
        try await waitUntil { !model.busy }
        let actions = await fixture.actions
        let reads = await fixture.reads
        XCTAssertEqual(actions, [.startBrowser(path: "index.html", viewport: phone), .browserInput(.text("test")), .capture])
        XCTAssertEqual(reads, 1)
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(model.canInput)
    }

    func testRecoveryKeepsLatestLayoutWithoutReplayingUncertainInput() async throws {
        let (model, fixture) = try await open(.lostInput)
        let landscape = CodeBrowserViewport(width: 710, height: 315)
        XCTAssertTrue(model.input(.text("once")))
        model.resize(landscape)
        try await waitUntil { !model.busy && !model.resizing }

        let actions = await fixture.actions
        XCTAssertEqual(actions.filter { $0 != .capture }, [
            .startBrowser(path: "index.html", viewport: phone),
            .browserInput(.text("once")), .browserInput(.resize(landscape))
        ])
        XCTAssertEqual(model.snapshot?.viewport, landscape)
        XCTAssertTrue(model.canClick)
    }

    func testUnconfirmedResizeDoesNotLoopOrInventViewportDimensions() async throws {
        let (model, fixture) = try await open(.lostResize)
        model.resize(.legacy)
        try await waitUntil { !model.busy && !model.resizing }
        let actions = await fixture.actions
        XCTAssertEqual(actions, [
            .startBrowser(path: "index.html", viewport: phone), .browserInput(.resize(.legacy)), .capture
        ])
        XCTAssertEqual(model.snapshot?.viewport, phone)
        XCTAssertTrue(model.canClick)
    }

    func testUnconfirmedStartReattachesWithoutRunningAgain() async throws {
        let (model, fixture) = try await open(.lostStart)
        XCTAssertTrue(model.canClick)
        let reads = await fixture.reads
        let actions = await fixture.actions
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(actions, [.startBrowser(path: "index.html", viewport: phone), .capture])
    }

    func testStopDiscardsQueuedInputAndPendingResize() async throws {
        let (model, fixture) = try await open(.dedicated)
        model.resize(.legacy)
        XCTAssertTrue(model.input(.key("Enter")))
        model.stop()
        XCTAssertFalse(model.input(.key("Tab")))
        try await waitUntil { model.didStop }
        XCTAssertFalse(model.resizing)
        let actions = await fixture.actions
        XCTAssertEqual(actions, [.startBrowser(path: "index.html", viewport: phone), .stop])
    }

    func testPausedBrowserResumesOnlyOnRequest() async throws {
        let (model, _) = try await open(.paused)
        XCTAssertFalse(model.canInput || model.canClick)
        XCTAssertTrue(model.canResume)
        model.resume()
        try await waitUntil { !model.busy }
        XCTAssertTrue(model.canInput && model.canClick)
    }

    func testStartingGuestSuspendsAndRestoresWithoutANewRun() async throws {
        let (model, fixture) = try await open(.starting)
        XCTAssertTrue(model.starting)
        model.setVisible(false)
        try await Task.sleep(for: .milliseconds(600))
        let hidden = await fixture.reads
        XCTAssertEqual(hidden, 0)
        model.setVisible(true)
        try await waitUntil { !model.busy }
        let opens = await fixture.opens
        let reads = await fixture.reads
        XCTAssertEqual(opens, 1)
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(model.canInput)
    }

    func testExpiryNeverRestartsOrKeepsAFrame() async throws {
        try await verifyExpiry(.expired)
        try await verifyExpiry(.readConflict)
    }

    private func verifyExpiry(_ scenario: BrowserFixture.Scenario) async throws {
        let (model, fixture) = try await open(scenario)
        model.setVisible(false)
        model.setVisible(true)
        try await waitUntil { !model.busy }
        XCTAssertTrue(model.requiresRun)
        XCTAssertNil(model.snapshot)
        model.retry()
        model.live = true
        model.setVisible(false)
        model.setVisible(true)
        XCTAssertFalse(model.busy)
        let opens = await fixture.opens
        XCTAssertEqual(opens, 1)
    }

    func testVisibleIdleReadDoesNotCaptureOrRunAgain() async throws {
        let (model, fixture) = try await open(.shortIdle)
        XCTAssertFalse(model.live)
        try await Task.sleep(for: .milliseconds(1300))
        model.invalidate()
        let actions = await fixture.actions
        let reads = await fixture.reads
        XCTAssertEqual(actions, [.startBrowser(path: "index.html", viewport: phone)])
        XCTAssertGreaterThanOrEqual(reads, 1)
        XCTAssertFalse(model.canClick || model.canInput)
        XCTAssertNil(model.lease)
    }
}
