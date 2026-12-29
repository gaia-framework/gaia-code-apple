#if os(iOS)
import XCTest

extension ConversationUITests {
    func testVoiceKeepsRunningTaskActionsAvailable() {
        continueAfterFailure = false
        for approval in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-activity",
                                   "--fixture-running", "--fixture-effort",
                                   approval ? "--fixture-approval" : "--fixture-question"]
            app.launch()
            let open = app.buttons["voice.open"]
            XCTAssertTrue(open.waitForExistence(timeout: 16))
            open.tap()
            let start = app.buttons["voice.start"]
            XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            start.tap()
            let mute = app.buttons["voice.mute"]
            XCTAssertTrue(mute.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            let card = app.buttons[approval ? "code.approval" : "code.question"]
            XCTAssertTrue(card.isHittable)
            capture(app, approval ? "CallApproval" : "CallQuestion")
            card.tap()
            if approval {
                XCTAssertTrue(app.staticTexts["swift build"].waitForExistence(timeout: 5))
                // The form becomes accessible before its bottom inset has
                // finished moving with the presentation on a compact phone.
                let approve = app.buttons["code.approval.approve"]
                XCTAssertTrue(approve.wait(for: \.isHittable, toEqual: true, timeout: 6))
                capture(app, "CallApprovalSheet")
                approve.tap()
            } else {
                let choice = app.buttons["Local time"]
                XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 6))
                choice.tap()
                capture(app, "CallQuestionSheet")
                app.buttons["code.question.send"].tap()
            }
            XCTAssertTrue(card.waitForNonExistence(timeout: 8))
            XCTAssertTrue(mute.isHittable)
            app.buttons["voice.end"].tap()
            XCTAssertTrue(app.buttons["voice.end"].waitForNonExistence(timeout: 8))
            app.terminate()
        }
    }

    func testGroupedQuestionsStayEditableThroughAConversation() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-activity",
                               "--fixture-running", "--fixture-effort", "--fixture-question", "--fixture-question-group"]
        app.launch()
        XCTAssertTrue(app.buttons["voice.open"].waitForExistence(timeout: 15))
        app.buttons["voice.open"].tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        start.tap()
        let mute = app.buttons["voice.mute"]
        XCTAssertTrue(mute.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        let banner = app.buttons["code.question"]
        XCTAssertTrue(banner.isHittable)
        capture(app, "GroupCall")
        banner.tap()
        XCTAssertTrue(app.buttons["Local time"].waitForExistence(timeout: 5))
        let sheetMute = app.buttons["voice.sheet.mute"]
        let sheetEnd = app.buttons["voice.sheet.end"]
        XCTAssertTrue(sheetMute.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(sheetEnd.isHittable)
        XCTAssertTrue(app.staticTexts["code.questions.voiceHint"].exists)
        capture(app, "GroupCallControls")
        app.buttons["Local time"].tap()
        app.buttons["code.questions.next"].tap()
        XCTAssertTrue(app.staticTexts["Draft from voice"].waitForExistence(timeout: 5))
        sheetMute.tap()
        XCTAssertTrue(sheetMute.wait(for: \.label, toEqual: "Unmute", timeout: 4))
        capture(app, "GroupByVoice")
        app.buttons["code.question.close"].tap()
        XCTAssertTrue(mute.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(mute.label, "Unmute")
        banner.tap()
        XCTAssertTrue(sheetMute.wait(for: \.isHittable, toEqual: true, timeout: 6))
        sheetMute.tap()
        XCTAssertTrue(sheetMute.wait(for: \.label, toEqual: "Mute", timeout: 4))
        sheetEnd.tap()
        XCTAssertTrue(sheetEnd.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Draft from voice"].waitForExistence(timeout: 5))
        app.buttons["code.questions.previous"].tap()
        XCTAssertTrue(app.buttons["Local time"].isSelected)
    }

    func testEndingCallInToolReviewLeavesDecisionPending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-activity",
                               "--fixture-running", "--fixture-effort", "--fixture-approval"]
        app.launch()
        XCTAssertTrue(app.buttons["voice.open"].waitForExistence(timeout: 15))
        app.buttons["voice.open"].tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        start.tap()
        XCTAssertTrue(app.buttons["voice.mute"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["code.approval"].tap()
        let end = app.buttons["voice.sheet.end"]
        XCTAssertTrue(end.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(app.buttons["voice.sheet.mute"].isHittable)
        capture(app, "CallApprovalSheet")
        end.tap()
        XCTAssertTrue(end.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["code.approval.approve"].isHittable)
        XCTAssertTrue(app.buttons["code.approval.reject"].isHittable)
    }

    func testEndCallFromCommandGuideAtAccessibilitySize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-activity",
                               "--fixture-effort", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let open = app.buttons["voice.open"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 18))
        open.tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.wait(for: \.isHittable, toEqual: true, timeout: 8))
        start.tap()
        XCTAssertTrue(app.buttons["voice.mute"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["voice.commands"].tap()
        let end = app.buttons["voice.commands.end"]
        XCTAssertTrue(end.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let mute = app.buttons["voice.commands.mute"]
        XCTAssertTrue(mute.isHittable)
        XCTAssertFalse(mute.frame.intersects(end.frame))
        capture(app, "VoiceGuideLarge")
        end.tap()
        XCTAssertTrue(app.buttons["voice.commands.done"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 8))
    }

    func testNewTaskVoiceDelegationOpensSession() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-effort",
                               "--fixture-activity", "--fixture-create"]
        app.launch()
        let voice = app.buttons["voice.new"]
        XCTAssertTrue(voice.waitForExistence(timeout: 15))
        capture(app, "NewVoice")
        voice.tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        capture(app, "NewCall")
        start.tap()
        XCTAssertTrue(app.staticTexts["Which test would you like to discuss?"].waitForExistence(timeout: 8))
        app.buttons["voice.keyboard"].tap()
        let text = app.descendants(matching: .any).matching(identifier: "voice.text").firstMatch
        text.tap()
        text.typeText("Code task, check the calendar")
        app.buttons["voice.send"].tap()
        XCTAssertTrue(app.buttons["turn.send"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["voice.end"].exists)
        XCTAssertTrue(app.staticTexts["The new regression test covers events near midnight."].exists)
        capture(app, "Created")
        app.buttons["voice.end"].tap()
        XCTAssertTrue(app.buttons["code.answer.read"].waitForExistence(timeout: 10))
    }

    func testIndependentProviderModelAndVoiceSelections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-providers",
                               "--fixture-activity", "--fixture-effort"]
        app.launch()
        XCTAssertTrue(app.buttons["voice.open"].waitForExistence(timeout: 18))
        app.buttons["voice.open"].tap()
        XCTAssertTrue(app.buttons["voice.settings"].waitForExistence(timeout: 6))
        app.buttons["voice.settings"].tap()

        func picker(_ key: String) -> XCUIElement {
            let control = app.descendants(matching: .any).matching(identifier: "voice." + key).firstMatch
            if key.hasPrefix("call."), !control.waitForExistence(timeout: 1) || !control.isHittable {
                app.descendants(matching: .any)["voice.read.model"].firstMatch.swipeUp()
            }
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            return control
        }

        func choose(_ key: String, _ option: String) {
            picker(key).tap()
            let row = app.buttons[option].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 4))
            row.tap()
        }

        choose("read.provider", "Azure")
        choose("read.model", "Studio HD")
        choose("read.voice", "Guy")
        choose("call.provider", "Google")
        app.buttons["voice.settings.done"].tap()
        app.buttons["voice.settings"].tap()
        for (key, value) in [
            ("read.provider", "Azure"), ("read.model", "Studio HD"), ("read.voice", "Guy"),
            ("call.provider", "Google"), ("call.model", "Native Audio"), ("call.voice", "Aoede")
        ] {
            let control = picker(key)
            XCTAssertTrue(control.label.contains(value) || control.value as? String == value, "\(key): \(control)")
        }
        capture(app, "Providers")
    }

    func testVoiceOnlyModelDoesNotOfferTyping() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-audio-only",
                               "--fixture-activity", "--fixture-effort"]
        app.launch()
        XCTAssertTrue(app.buttons["voice.open"].waitForExistence(timeout: 18))
        app.buttons["voice.open"].tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        start.tap()
        XCTAssertTrue(app.staticTexts["Which test would you like to discuss?"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["voice.send"].exists)
        XCTAssertFalse(app.buttons["voice.keyboard"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["voice.text"].firstMatch.exists)
        app.buttons["voice.end"].tap()
        XCTAssertTrue(app.buttons["voice.end"].waitForNonExistence(timeout: 6))
    }
}
#endif
