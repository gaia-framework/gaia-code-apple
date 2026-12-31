#if os(iOS)
import XCTest

extension ConversationUITests {
    func testApproveOnceAfterReview() {
        checkApproval(reject: false)
    }

    func testRejectedProposalRefreshesAfterLostReply() {
        checkApproval(reject: true)
    }

    private func checkApproval(reject: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-effort", "--fixture-approval"]
        if reject { app.launchArguments += ["--fixture-reject", "--fixture-lost-approval"] }
        app.launch()
        let card = app.buttons["code.approval"]
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["code.question"].exists)
        capture(app, "ApprovalCard")
        card.tap()
        XCTAssertTrue(app.staticTexts["swift build"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["swift test --filter CalendarTests"].exists)
        capture(app, "Approval")
        app.buttons[reject ? "code.approval.reject" : "code.approval.approve"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["turn.stop"].waitForExistence(timeout: 6))
    }

    func testLongPromptInLandscapeWithKeyboard() {
        exerciseLongQuestion(largeText: false)
    }

    func testLongPromptWithAccessibilityText() {
        exerciseLongQuestion(largeText: true)
    }

    private func exerciseLongQuestion(largeText: Bool) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-question", "--fixture-long-question", "--fixture-approval"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        }
        app.launch()
        let question = app.buttons["code.question"]
        let approval = app.buttons["code.approval"]
        XCTAssertTrue(question.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertTrue(approval.isHittable)
        let ending = "Please also cover daylight saving changes."
        XCTAssertTrue(question.label.hasSuffix(ending))
        capture(app, largeText ? "LargePending" : "LongPending")
        if largeText {
            // Start in the text so an iPad dock gesture cannot replace the app.
            let from = question.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
            capture(app, "PendingEnd")
        }
        XCTAssertTrue(question.isHittable)
        question.tap()
        let prompt = app.staticTexts["code.question.prompt"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 6))
        XCTAssertTrue(prompt.label.hasSuffix(ending))
        XCTAssertGreaterThan(prompt.frame.height, 60)
        capture(app, largeText ? "LargePrompt" : "LongPrompt")

        let field = app.descendants(matching: .any).matching(identifier: "code.question.answer").firstMatch
        let scroll = app.scrollViews.containing(.staticText, identifier: "code.question.prompt").firstMatch
        let skip = app.buttons["code.question.skip"]
        for _ in 0..<10 where !skip.isHittable { scroll.swipeUp(velocity: .slow) }
        XCTAssertTrue(skip.isHittable)
        XCTAssertTrue(field.isHittable)
        capture(app, largeText ? "LargeChoices" : "LongChoices")
        let send = app.buttons["code.question.send"]
        if largeText {
            app.buttons["Local time"].tap()
            XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            capture(app, "AnswerOption")
        } else {
            XCUIDevice.shared.orientation = .landscapeLeft
            let close = app.buttons["code.question.close"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 6))
            // Rotation should retain the reader’s position, while the start
            // of the prompt remains reachable above the choices.
            for _ in 0..<6 where prompt.frame.minY < close.frame.midY {
                scroll.swipeDown(velocity: .slow)
            }
            XCTAssertGreaterThanOrEqual(prompt.frame.minY, close.frame.midY)
            capture(app, "LongLandscape")
            for _ in 0..<6 where !field.isHittable { scroll.swipeUp(velocity: .slow) }
            XCTAssertTrue(field.isHittable)
            field.tap()
            field.typeText("Local time")
            XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            XCTAssertEqual(field.value as? String, "Local time")
            XCTAssertTrue(prompt.label.hasSuffix(ending))
            capture(app, "LongReply")
            if app.buttons["code.question.hideKeyboard"].exists {
                app.buttons["code.question.hideKeyboard"].tap()
                XCTAssertEqual(field.value as? String, "Local time")
                XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 4))
                XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 4))
                capture(app, "LongReplyAfterHidingKeyboard")
            }
        }
        XCTAssertTrue(send.isHittable)
        send.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 8))
        XCTAssertTrue(approval.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testQuestionDraftSurvivesConcurrentApproval() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-approval", "--fixture-question", "--fixture-effort"]
        app.launch()
        let question = app.buttons["code.question"]
        let approval = app.buttons["code.approval"]
        XCTAssertTrue(question.wait(for: \.isHittable, toEqual: true, timeout: 12))
        XCTAssertTrue(approval.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "code.question").count, 1)
        capture(app, "BothActions")

        question.tap()
        let note = app.staticTexts["code.question.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.label, "Answering won’t approve the action.")
        let field = app.descendants(matching: .any).matching(identifier: "code.question.answer").firstMatch
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        field.tap()
        field.typeText("Local time")
        app.buttons["code.question.close"].tap()

        XCTAssertTrue(approval.wait(for: \.isHittable, toEqual: true, timeout: 5))
        approval.tap()
        let approve = app.buttons["code.approval.approve"]
        XCTAssertTrue(approve.wait(for: \.isHittable, toEqual: true, timeout: 5))
        approve.tap()
        XCTAssertTrue(approval.waitForNonExistence(timeout: 8))

        XCTAssertTrue(question.wait(for: \.isHittable, toEqual: true, timeout: 5))
        question.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Local time")
        capture(app, "RestoredQuestion")
        app.buttons["code.question.send"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 6))
    }

    func testActivityQuestionAndQueuedFollowUp() {
        let app = launchActivity(running: true, tools: true)
        let question = app.buttons["code.question"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        let afterReply = app.staticTexts["Testing meetings that cross midnight."]
        XCTAssertFalse(afterReply.exists)
        XCTAssertTrue(app.buttons["turn.stop"].exists)
        XCTAssertTrue(app.buttons["code.run.context"].exists)
        capture(app, "Running")
        question.tap()
        XCTAssertTrue(app.buttons["Local time"].waitForExistence(timeout: 5))
        app.buttons["Local time"].tap()
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture(app, "Question")
        send.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        XCTAssertTrue(afterReply.waitForExistence(timeout: 5))
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Check daylight saving time as well.")
        submitDraft(app)
        XCTAssertTrue(app.descendants(matching: .any)["turn.queued"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["turn.send"].exists)
        capture(app, "Queued")
        stopActivity(app, queued: true, captureName: "StoppedBoth")
    }

    func testMultilineReplySurvivesSelectingASuggestion() async throws {
        let app = launchActivity(running: true, tools: true)
        let card = app.buttons["code.question"]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        card.tap()
        let field = app.descendants(matching: .any).matching(identifier: "code.question.answer").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        capture(app, "QuestionEmpty")
        field.tap()
        let draft = "Use the local time zone.\nInclude daylight saving changes."
        field.typeText(draft)
        let send = app.buttons["code.question.send"]
        // A physical phone can finish injecting text before the software
        // keyboard has moved the sheet. Wait for its final visible frame.
        if app.keyboards.firstMatch.waitForExistence(timeout: 2), app.frame.width < 600 {
            for _ in 0..<40 {
                let top = app.keyboards.firstMatch.frame.minY
                if send.frame.maxY <= top + 1 && top < app.frame.height - 100 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        }
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertTrue(send.isEnabled && send.isHittable)
        capture(app, "QuestionTyping")
        app.buttons["Local time"].tap()
        let restore = app.buttons["code.question.custom"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        app.buttons["Local time"].tap()
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 6))
    }

    func testChooseAndSendSessionAnswer() {
        checkSessionReply(skip: false)
    }

    func testLostResponseRefreshesQuestionAfterSubmission() {
        checkSessionReply(skip: false, lostResponse: true)
    }

    func testSkipSessionQuestion() {
        checkSessionReply(skip: true)
    }

    private func checkSessionReply(skip: Bool, lostResponse: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-question"]
        if skip { app.launchArguments.append("--fixture-skip") }
        if lostResponse { app.launchArguments.append("--fixture-lost-answer") }
        app.launch()
        let question = app.buttons["code.question"]
        XCTAssertTrue(question.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Compacting context…"].exists)
        question.tap()
        let send = app.buttons["code.question.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        if skip {
            app.buttons["code.question.skip"].tap()
        } else {
            app.buttons["Local time"].tap()
            XCTAssertTrue(send.isEnabled)
            capture(app, "SuggestedAnswer")
            send.tap()
        }
        XCTAssertTrue(question.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Context automatically compacted"].waitForExistence(timeout: 5))
    }
}
#endif
