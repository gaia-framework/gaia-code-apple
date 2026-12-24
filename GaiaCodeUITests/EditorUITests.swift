#if os(iOS)
import XCTest

final class EditorUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Keep recovery state across launches in this test only. An interrupted
    /// test may leave a protected draft in the same application container.
    @MainActor
    private func launchEditor() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-editor"]
        app.launchEnvironment["GAIA_EDITOR_TEST_SCOPE"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    func testDraftSurvivesBackgroundAndSavesOnce() throws {
        let app = launchEditor()
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        let save = app.buttons["editor.save"]
        XCTAssertFalse(save.isEnabled)
        editor.tap()
        editor.typeText("let answer = 42")
        XCTAssertTrue(save.isEnabled)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        // A background transition does not prove that the OS suspended the process.
        app.activate()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, "let answer = 42")
        save.tap()
        let receipt = app.staticTexts["editor.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertEqual(receipt.label, "let answer = 42")
    }

    @MainActor
    func testProtectedDraftSurvivesObservedSuspension() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Suspension qualification requires a physical device.")
        #else
        let app = launchEditor()
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        let text = "suspension draft"
        editor.tap()
        editor.typeText(text)
        XCTAssertTrue(app.staticTexts["editor.protected"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        let suspended = app.wait(for: .runningBackgroundSuspended, timeout: 90)
        // Foreground and clean up even if iOS kept the app runnable. Termination
        // has a separate recovery test and cannot count as suspension.
        let terminated = app.state == .notRunning
        app.activate()
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertEqual(editor.value as? String, text)
        app.buttons["editor.save"].tap()
        let receipt = app.staticTexts["editor.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 10))
        XCTAssertEqual(receipt.label, text)
        try XCTSkipUnless(suspended && !terminated, "No confirmed suspension and resume. Retry without a debugger.")
        #endif
    }

    @MainActor
    func testProtectedDraftSurvivesTerminationAndIsClearedAfterSave() {
        let app = launchEditor()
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
