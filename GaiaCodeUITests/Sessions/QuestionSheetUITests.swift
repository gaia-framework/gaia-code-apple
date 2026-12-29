import XCTest

@MainActor
final class QuestionSheetUITests: XCTestCase {
    private let app = XCUIApplication()

    private func press(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        #if os(macOS)
        if app.state != .runningForeground { app.activate() }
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
        let ready = flags.contains("--fixture-question-group") ? "code.questions.next" : "code.question.send"
        XCTAssertTrue(app.buttons[ready].waitForExistence(timeout: 5))
    }

    func testGroupPreservesEachDraftAndRecoversAfterLostSubmissionReceipt() {
        launch(["--fixture-question-group", "--fixture-lost-answer", "--fixture-approval"])
        press(app.buttons["Local time"])
        capture("GroupFirst")
        press(app.buttons["code.questions.next"])
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Team")
        #if os(iOS)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.2)).tap()
        #else
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.2)).click()
        // AppKit can select the full voice draft when the field gains focus.
        // Move to the end explicitly before testing an appended edit.
        field.typeKey(.rightArrow, modifierFlags: .command)
        #endif
        field.typeText(" calendar")
        capture("GroupTyped")
        press(app.buttons["code.question.close"])
        XCTAssertTrue(app.buttons["code.question.close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["code.approval"].exists)
        press(app.buttons["code.question"])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Team calendar")
        press(app.buttons["code.questions.previous"])
        XCTAssertTrue(app.buttons["Local time"].isSelected)
        press(app.buttons["code.questions.review"])
        let submit = app.buttons["code.questions.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled)
        capture("GroupIncomplete")
        let unanswered = app.buttons["code.questions.unanswered"]
        XCTAssertTrue(unanswered.label.contains("3"))
        press(unanswered)
        let skip = app.buttons["code.question.skip"]
        press(skip)
        press(skip)
        press(skip)
        press(app.buttons["code.questions.review"])
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        let edited = app.buttons["code.questions.edit.1"]
        XCTAssertTrue(edited.label.contains("Team calendar"))
        XCTAssertTrue(edited.label.contains("Voice draft differs · “Team”"))
        XCTAssertFalse(app.buttons["code.questions.edit.0"].label.contains("Voice draft differs"))
        capture("GroupReview")
        press(submit)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["code.approval"].exists)
    }

    #if os(iOS)
    func testGroupDraftSurvivesRelaunchAndRestoresSpokenReply() {
        app.launchEnvironment["GAIA_EDITOR_TEST_SCOPE"] = UUID().uuidString
        launch(["--fixture-question-group"])
        press(app.buttons["Local time"])
        press(app.buttons["code.questions.next"])
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Team")
        press(app.buttons["code.question.skip"])
        press(app.buttons["code.question.close"])
        XCTAssertTrue(app.buttons["code.question.close"].waitForNonExistence(timeout: 5))
        app.terminate()
        launch(["--fixture-question-group"])
        XCTAssertTrue(app.buttons["Undo skip"].waitForExistence(timeout: 6)
                      || app.buttons["code.question.skip"].label == "Undo skip")
        capture("GroupRestored")
        press(app.buttons["code.questions.voice"])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Team")
        press(app.buttons["code.questions.previous"])
        XCTAssertTrue(app.buttons["Local time"].isSelected)
    }
    #endif

    func testClosingDoesNotSendOrSkipSelection() {
        launch()
        let send = app.buttons["code.question.send"]
        let close = app.buttons["code.question.close"]
        XCTAssertFalse(send.isEnabled)
        #if os(macOS)
        if app.state != .runningForeground { app.activate() }
        #endif
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 8))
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
    func testKeyboardAndReplySurviveRotation() async throws {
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
        let keyboard = app.keyboards.firstMatch
        // The toolbar becomes hittable before the rotation and keyboard
        // insets finish updating. Assert the settled position of the editor.
        if keyboard.exists {
            for _ in 0..<25 {
                if field.frame.midY < keyboard.frame.minY && field.frame.midY > send.frame.maxY { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        capture("LandscapeReply")
        if keyboard.exists {
            XCTAssertLessThan(field.frame.midY, keyboard.frame.minY)
            XCTAssertGreaterThan(field.frame.midY, send.frame.maxY)
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertFalse(app.buttons["Local time"].exists)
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
