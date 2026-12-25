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
    func testLineNumbersWhileEditingAndDismissingKeyboard() {
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        let app = launchEditor()
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        editor.tap()
        let sample = "let start = 9\nlet end = 17\nlet hours = end - start"
        editor.typeText(sample)
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 10))
        let done = app.buttons["Done"].firstMatch
        // A hardware keyboard may suppress the input accessory entirely.
        let showsAccessory = done.waitForExistence(timeout: 5)
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        if showsAccessory {
            capture("Editing with keyboard")
            device.orientation = .landscapeLeft
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            #if targetEnvironment(simulator)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            #else
            let shot = XCTAttachment(screenshot: app.screenshot())
            #endif
            shot.name = "Editing landscape"
            shot.lifetime = .keepAlways
            add(shot)
            let availableHeight = editor.frame.height
            device.orientation = .portrait
            XCTAssertGreaterThan(availableHeight, 30, "The editor should have room for code above the keyboard")
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        } else {
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Expected Done with the software keyboard")
        }
        XCTAssertEqual(editor.value as? String, sample)
        capture("Editing without software keyboard")
        app.buttons["editor.save"].tap()
        XCTAssertTrue(app.staticTexts["editor.receipt"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 10))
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
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 10))
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(editor.value as? String, "recovered draft")
        app.buttons["editor.save"].tap()
        let receipt = app.staticTexts["editor.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 12))
        XCTAssertEqual(receipt.label, "recovered draft")
        app.terminate()
        app.launch()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["editor.protected"].firstMatch.exists)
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
