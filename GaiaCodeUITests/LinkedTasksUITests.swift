#if os(iOS)
import XCTest

final class LinkedTasksUITests: XCTestCase {
    @MainActor
    func testReopenResumeOneAndForget() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-linked", "--saved-checks"]
        app.launch()
        let reopen = app.buttons["Open last check pair"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 15))
        reopen.tap()
        let resume = app.buttons["Resume pending checks (1)"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        XCTAssertTrue(app.staticTexts["Request accepted. Refresh to see progress."].waitForExistence(timeout: 5))
        XCTAssertFalse(resume.exists)
        app.buttons["Forget pair"].tap()
        XCTAssertTrue(reopen.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCompareAndPrepareExplicitHandoff() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-linked"]
        app.launch()
        let chooser = app.buttons["linked.selector.1"]
        XCTAssertTrue(chooser.waitForExistence(timeout: 15))
        chooser.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Reminders'")).firstMatch.tap()
        let prepare = app.buttons["linked.handoff.one"]
        XCTAssertTrue(prepare.waitForExistence(timeout: 8))
        prepare.tap()
        let send = app.buttons["Send handoff"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        app.buttons["linked.model"].tap()
        app.buttons["Fast"].tap()
        app.buttons["Insert summary from Reminders"].tap()
        XCTAssertTrue(send.isEnabled)
        let instructions = app.textViews["Instructions"]
        XCTAssertEqual(instructions.value as? String, "Check the date format.")
        let bottom = instructions.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8))
        bottom.tap()
        instructions.typeText(" Also check UTC.")
        XCTAssertTrue((instructions.value as? String)?.contains("Also check UTC.") == true)
        send.tap()
        XCTAssertTrue(app.staticTexts["Request accepted. Refresh to see progress."].waitForExistence(timeout: 5))
    }
}
#endif
