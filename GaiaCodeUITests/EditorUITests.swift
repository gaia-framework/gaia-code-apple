#if os(iOS)
import XCTest

final class EditorUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testDraftSurvivesBackgroundAndSavesOnce() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-editor"]
        app.launch()
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let save = app.buttons["editor.save"]
        XCTAssertFalse(save.isEnabled)
        editor.tap()
        editor.typeText("let answer = 42")
        XCTAssertTrue(save.isEnabled)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        let suspended = app.wait(for: .runningBackgroundSuspended, timeout: 12)
        print("Observed OS suspension: \(suspended)")
        app.activate()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, "let answer = 42")
        save.tap()
        let receipt = app.staticTexts["editor.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertEqual(receipt.label, "let answer = 42")
    }

    @MainActor
    func testProtectedDraftSurvivesTerminationAndIsClearedAfterSave() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-editor"]
        app.launch()
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        editor.tap()
        editor.typeText("recovered draft")
        XCTAssertTrue(app.staticTexts["editor.protected"].waitForExistence(timeout: 10))
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        XCTAssertTrue(app.staticTexts["editor.protected"].waitForExistence(timeout: 20))
        XCTAssertEqual(editor.value as? String, "recovered draft")
        app.buttons["editor.save"].tap()
        let receipt = app.staticTexts["editor.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 12))
        XCTAssertEqual(receipt.label, "recovered draft")
        app.terminate()
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        XCTAssertFalse(app.staticTexts["editor.protected"].exists)
    }

    @MainActor
    func testPairingCanBeCancelledWithoutConnecting() {
        let app = XCUIApplication()
        app.launch()
        let pair = app.buttons["Pair with GAIA"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 10))
        pair.tap()
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Connect"].isEnabled)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 5))
    }
}
#endif
