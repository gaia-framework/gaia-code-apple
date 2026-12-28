import Foundation
import Observation
import XCTest
@testable import GaiaCode

@MainActor
private final class SlowAccess: SessionAccess {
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
