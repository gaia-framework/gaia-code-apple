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

    private func launch(_ flags: [String] = [], running: Bool = true) {
        continueAfterFailure = false
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-question"] + flags
        if running { app.launchArguments.append("--fixture-running") }
        app.launch()
        #if os(macOS)
        // A previous UI test can close the last scene before quitting.
        if !app.windows.firstMatch.waitForExistence(timeout: 3) {
            app.typeKey("n", modifierFlags: .command)
        }
        if running { XCTAssertTrue(app.buttons["turn.stop"].waitForExistence(timeout: 8)) }
        XCTAssertTrue(app.buttons["code.question"].waitForExistence(timeout: 8))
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
        #if os(iOS)
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 2) { field.tap() }
        if keyboard.waitForExistence(timeout: 3) {
            let previous = app.buttons["code.questions.previous"]
            let next = app.buttons["code.questions.next"]
            XCTAssertTrue(previous.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertLessThanOrEqual(max(previous.frame.maxY, next.frame.maxY), keyboard.frame.minY + 1)
            XCTAssertLessThanOrEqual(field.frame.maxY, previous.frame.minY)
            capture("GroupKeyboard")
        }
        #endif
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
        let custom = app.buttons["code.question.custom"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertLessThan(close.frame.maxY, app.buttons["Local time"].frame.minY)
        XCTAssertLessThanOrEqual(app.buttons["Local time"].frame.maxY, custom.frame.minY)
        assertReplyLayout(custom, send: send)
        #endif
        capture("Selected")
        press(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        press(app.buttons["code.question"])
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        press(send)
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
    }

    func testSubmittedReplyIsReadableInActivity() {
        launch(running: false)
        press(app.buttons["Local time"])
        press(app.buttons["code.question.send"])
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 6))
        let prompt = app.staticTexts["Question: Which time zone should the calendar use?"]
        let answer = app.staticTexts["You: Local time"]
        let work = app.buttons["code.run.work"]
        XCTAssertFalse(prompt.exists || answer.exists)
        press(work)
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        // Accessibility frames include padding around selectable text.
        let before = app.staticTexts["Read Calendar/WeekView.swift"].firstMatch
        let after = app.staticTexts["Testing meetings that cross midnight."].firstMatch
        let time = app.staticTexts["code.question.resolvedAt"].firstMatch
        XCTAssertLessThan(before.frame.midY, time.frame.midY)
        XCTAssertLessThan(time.frame.midY, prompt.frame.midY)
        XCTAssertLessThan(prompt.frame.midY, answer.frame.midY)
        XCTAssertLessThan(answer.frame.midY, after.frame.midY)
        XCTAssertEqual(prompt.frame.minX, answer.frame.minX, accuracy: 2)
        XCTAssertLessThanOrEqual(answer.frame.minY - prompt.frame.maxY, 12)
        let result = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        result.name = "Clarification"
        result.lifetime = .keepAlways
        add(result)
        press(work)
        XCTAssertTrue(answer.waitForNonExistence(timeout: 5))
        XCTAssertFalse(prompt.exists || after.exists)
    }

    func testFreeReplyPreservesTextAcrossDismissal() {
        launch(["--fixture-free-reply"])
        let field = app.descendants(matching: .any)["code.question.answer"].firstMatch
        XCTAssertFalse(app.buttons["Local time"].exists)
        #if os(iOS)
        XCTAssertEqual(app.staticTexts["code.question.note"].label,
                       "If the task finishes first, your reply starts a follow-up.")
        #endif
        press(field)
        field.typeText("Local time")
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        assertReplyLayout(field, send: send)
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

    private func assertReplyLayout(_ field: XCUIElement, send: XCUIElement) {
        let note = app.staticTexts["code.question.note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertLessThanOrEqual(field.frame.maxX, send.frame.minX + 1)
        XCTAssertLessThan(field.frame.minY, send.frame.maxY)
        XCTAssertGreaterThan(field.frame.maxY, send.frame.minY)
        XCTAssertGreaterThanOrEqual(note.frame.minY, max(field.frame.maxY, send.frame.maxY) - 1)
    }

    func testRefreshChecksStatusWithoutResubmitting() {
        // A running session polls for updates and can resolve the lost receipt
        // before the test reaches Refresh. Use a completed task to exercise it.
        launch(["--fixture-lost-answer-status"], running: false)
        press(app.buttons["Local time"])
        let send = app.buttons["code.question.send"]
        press(send)
        let refresh = app.buttons["code.question.refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 8))
        XCTAssertFalse(send.exists)
        capture("RefreshQuestion")
        #if os(iOS)
        XCTAssertTrue(refresh.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(refresh.label, "Refresh question")
        XCTAssertGreaterThanOrEqual(refresh.frame.width, 44)
        XCTAssertGreaterThanOrEqual(refresh.frame.height, 44)
        // Tap the hit area beyond the visible circular background.
        refresh.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        #else
        press(refresh)
        #endif
        XCTAssertTrue(refresh.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["code.question"].exists)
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
        // While the run is live its work is expanded. A skip must not echo the discarded draft.
        let skipped = app.staticTexts["Skipped"].firstMatch
        XCTAssertTrue(skipped.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["You: Check Friday"].exists)
        press(app.buttons["code.run.work"])
        XCTAssertTrue(skipped.waitForNonExistence(timeout: 5))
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
        // Wait for rotation and keyboard insets to settle before checking both controls.
        if keyboard.exists {
            for _ in 0..<25 {
                if max(field.frame.maxY, send.frame.maxY) <= keyboard.frame.minY + 1 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        assertReplyLayout(field, send: send)
        capture("LandscapeReply")
        if keyboard.exists {
            XCTAssertLessThanOrEqual(max(field.frame.maxY, send.frame.maxY), keyboard.frame.minY + 1)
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
