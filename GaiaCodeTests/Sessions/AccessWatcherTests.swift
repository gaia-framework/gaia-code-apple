import Foundation
import GaiaSDK
import Observation
import XCTest
@testable import GaiaCode

@MainActor
private final class SlowAccess: SessionAccess {
    var isTrusted = false
    var hasRenewalInput = false
    var expiration: Date? = Date().addingTimeInterval(0.2)
    var renewalDate: Date? = .distantPast
    var started = false

    func renewIfDue() async throws {
        started = true
        try await Task.sleep(for: .seconds(10))
    }
}

final class AccessWatcherTests: XCTestCase {
    @MainActor
    func testTrustedRunningTaskAndVisibleWindowCannotRenewWithoutInput() async throws {
        let model = SessionBrowserViewModel()
        let task = try JSONDecoder().decode(CodeSession.self, from: Data("""
            {"id":"qa","targetId":"docs","title":"Task","repository":"Docs","branch":"main",
             "host":"QA","model":"fixture","state":"running","version":1,"updatedAt":"2026-01-01T00:00:00Z"}
            """.utf8))
        model.show(task)
        XCTAssertTrue(model.activeTask)
        model.recordInteraction(now: Date().addingTimeInterval(-600))
        let access = SlowAccess()
        access.isTrusted = true
        await model.watchAccess(access)
        XCTAssertFalse(access.started)
        XCTAssertTrue(model.renewalRequired)
        XCTAssertNil(model.selected)
    }

    @MainActor
    func testTrustedRenewalRespondsToInputButNotAPoll() async throws {
        let model = SessionBrowserViewModel()
        let access = SlowAccess()
        access.isTrusted = true
        access.expiration = Date().addingTimeInterval(5)
        let before = model.accessTimer
        let waiting = Task { await model.watchAccess(access) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(access.started)
        access.hasRenewalInput = true
        model.recordInteraction()
        XCTAssertNotEqual(model.accessTimer, before)
        waiting.cancel()
        let watcher = Task { await model.watchAccess(access) }
        defer { watcher.cancel() }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(access.started)
    }

    @MainActor
    func testAutomaticRetriesDoNotCountAsInteraction() {
        let pairing = TrustedPairing()
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        XCTAssertFalse(pairing.recentlyInteracted(now: now))
        pairing.noteForegroundInteraction(now: now)
        XCTAssertTrue(pairing.recentlyInteracted(now: now.addingTimeInterval(1)))
        XCTAssertFalse(pairing.recentlyInteracted(now: now.addingTimeInterval(31)))
    }

    @MainActor
    func testUnconfirmedRenewalCannotKeepWorkspaceOpenPastExpiry() async {
        let model = SessionBrowserViewModel()
        model.selected = "sample"
        let access = SlowAccess()
        let expired = expectation(description: "Access ended while awaiting renewal")
        withObservationTracking {
            _ = model.renewalRequired
        } onChange: {
            expired.fulfill()
        }
        let watcher = Task { await model.watchAccess(access) }
        defer { watcher.cancel() }
        await fulfillment(of: [expired], timeout: 3)
        XCTAssertTrue(access.started)
        XCTAssertTrue(model.renewalRequired)
        XCTAssertNil(model.selected)
    }
}
