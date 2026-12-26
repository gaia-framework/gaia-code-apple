import XCTest

@MainActor
final class QuestionSheetUITests: XCTestCase {
    private let app = XCUIApplication()

    private func press(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        #if os(macOS)
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        #else
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        button.tap()
        #endif
    }

    private func capture(_ name: String) {
        #if os(macOS)
        let image = XCTAttachment(screenshot: app.sheets.firstMatch.screenshot())
        #else
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #endif
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func launch(_ flags: [String] = []) {
        continueAfterFailure = false
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running", "--fixture-question"] + flags
        app.launch()
        #if os(macOS)
        XCTAssertTrue(app.buttons["turn.stop"].waitForExistence(timeout: 8))
        let banner = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        banner.name = "QuestionBanner"
        banner.lifetime = .keepAlways
        add(banner)
        #endif
        press(app.buttons["code.question"])
        XCTAssertTrue(app.buttons["code.question.send"].waitForExistence(timeout: 5))
    }

    func testClosingDoesNotSendOrSkipSelection() {
        launch()
        let send = app.buttons["code.question.send"]
        let close = app.buttons["code.question.close"]
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(close.isHittable)
        capture("Empty")
        press(app.buttons["Local time"])
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        #if os(iOS)
        XCTAssertEqual(close.frame.midY, send.frame.midY, accuracy: 4)
        XCTAssertLessThan(send.frame.maxY, app.buttons["Local time"].frame.minY)
        #endif
        capture("Selected")
        press(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        press(app.buttons["code.question"])
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        press(send)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }

    func testFreeReplyPreservesTextAcrossDismissal() {
        launch(["--fixture-free-reply"])
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        XCTAssertFalse(app.buttons["Local time"].exists)
        press(field)
        field.typeText("Local time")
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        capture("FreeReply")
        let close = app.buttons["code.question.close"]
        press(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        press(app.buttons["code.question"])
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "Local time")
        #if os(macOS)
        app.typeKey(.return, modifierFlags: .command)
        #else
        press(send)
        #endif
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }

    func testSkipWithDraftRequiresConfirmation() {
        launch(["--fixture-skip"])
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        press(field)
        field.typeText("Check Friday")
        let skip = app.buttons["code.question.skip"]
        #if os(iOS)
        if !skip.isHittable { app.swipeUp() }
        #endif
        press(skip)
        let confirm = app.buttons["code.question.discard"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("SkipConfirmation")
        press(confirm)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }

    #if os(iOS)
    func testKeyboardAndReplySurviveRotation() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        launch()
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        press(field)
        field.typeText("Local time")
        device.orientation = .landscapeLeft
        XCTAssertEqual(field.value as? String, "Local time")
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(app.buttons["code.question.close"].isHittable)
        capture("LandscapeReply")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            XCTAssertLessThan(field.frame.midY, keyboard.frame.minY)
            XCTAssertGreaterThan(field.frame.midY, send.frame.maxY)
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            press(app.buttons["code.question.hideKeyboard"])
            XCTAssertTrue(app.buttons["Local time"].waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, "Local time")
        }
        press(send)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }

    func testQuestionAtAccessibilitySize() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        press(app.buttons["Local time"])
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.isEnabled)
        capture("LargerText")
        press(send)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }
    #endif
}
