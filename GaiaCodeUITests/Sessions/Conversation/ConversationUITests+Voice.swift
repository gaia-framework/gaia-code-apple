#if os(iOS)
import XCTest

extension ConversationUITests {
    func testAnswerActionsVoiceSettingsAndCall() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-effort",
                               "--fixture-activity", "--fixture-tools"]
        app.launch()
        let read = app.buttons["code.answer.read"]
        XCTAssertTrue(read.waitForExistence(timeout: 18))
        XCTAssertTrue(app.buttons["Copy response"].exists)
        let history = app.buttons["Call history"]
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["voice.replay"].exists)
        XCTAssertFalse(app.buttons["voice.start"].exists)
        capture(app, "Answer")
        // The offscreen Changes list can retain its status cell. Only the
        // Activity scroll view should omit the redundant footer.
        let conversation = app.scrollViews.containing(.button, identifier: "code.answer.read").firstMatch
        XCTAssertTrue(conversation.exists)
        XCTAssertFalse(conversation.staticTexts["Ready for review"].exists)
        XCTAssertTrue((history.value as? String)?.contains("2026") == true)
        read.tap()
        XCTAssertTrue(read.wait(for: \.label, toEqual: "Stop reading", timeout: 5))
        capture(app, "Reading")
        read.tap()
        XCTAssertTrue(read.wait(for: \.label, toEqual: "Read aloud", timeout: 4))
        let prompt = app.descendants(matching: .any)["turn.prompt"].firstMatch
        XCTAssertTrue(prompt.wait(for: \.isHittable, toEqual: true, timeout: 5))
        prompt.tap()
        prompt.typeText("Keep these notes.")
        app.buttons["voice.open"].tap()
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["voice.replay"].exists)
        capture(app, "Saved")
        history.tap()
        XCTAssertTrue(app.buttons["voice.replay"].waitForExistence(timeout: 6))
        let promptText = NSPredicate(format: "label ENDSWITH %@", "What changed in the calendar?")
        XCTAssertEqual(app.staticTexts.matching(promptText).count, 1)
        XCTAssertFalse(app.buttons.matching(promptText).firstMatch.exists)
        capture(app, "History")
        app.buttons["voice.settings"].tap()
        let account = app.descendants(matching: .any).matching(identifier: "voice.account").firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 6))
        XCTAssertTrue(account.label.contains("Calendar QA") || account.value as? String == "Calendar QA")
        capture(app, "Settings")
        app.buttons["voice.settings.done"].tap()
        let replay = app.buttons["voice.replay"]
        XCTAssertEqual(replay.label, "Play original voice recording")
        XCTAssertTrue(app.buttons["Copy transcript"].firstMatch.exists)
        replay.tap()
        XCTAssertTrue(replay.wait(for: \.label, toEqual: "Stop playing original voice recording", timeout: 5))
        capture(app, "Replaying")
        replay.tap()
        XCTAssertTrue(replay.wait(for: \.label, toEqual: "Play original voice recording", timeout: 4))
        replay.tap()
        XCTAssertTrue(replay.wait(for: \.label, toEqual: "Stop playing original voice recording", timeout: 5))
        XCTAssertTrue(history.isHittable)
        XCTAssertLessThanOrEqual(history.frame.maxY, replay.frame.minY,
                                 "The disclosure must not claim its transcript’s touch region.")
        history.tap()
        capture(app, "AfterReplay")
        XCTAssertTrue(replay.waitForNonExistence(timeout: 4))
        history.tap()
        XCTAssertTrue(replay.waitForExistence(timeout: 4))
        XCTAssertEqual(replay.label, "Play original voice recording")
        let start = app.buttons["voice.start"]
        start.tap()
        let mute = app.buttons["voice.mute"]
        // Starting directly after replay must finish audio-session teardown
        // before connecting. Measure the greeting from the connected state.
        XCTAssertTrue(mute.wait(for: \.isEnabled, toEqual: true, timeout: 18))
        XCTAssertTrue(app.staticTexts["Which test would you like to discuss?"].waitForExistence(timeout: 8))
        mute.tap()
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "Unmute", timeout: 4))
        XCTAssertTrue(app.buttons["turn.send"].exists)
        XCTAssertTrue(app.staticTexts["Current call"].exists)
        capture(app, "Call")
        app.buttons["voice.keyboard"].tap()
        let text = app.descendants(matching: .any).matching(identifier: "voice.text").firstMatch
        text.tap()
        text.typeText("Which case changed?")
        app.buttons["voice.send"].tap()
        XCTAssertTrue(app.staticTexts["The new regression test covers events near midnight."].waitForExistence(timeout: 6))
        // The software keyboard can still be animating while the fixture replies.
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4))
        let end = app.buttons["voice.end"]
        XCTAssertTrue(end.wait(for: \.isHittable, toEqual: true, timeout: 4))
        end.tap()
        XCTAssertTrue(end.waitForNonExistence(timeout: 7))
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Current call"].exists)
        XCTAssertFalse(app.buttons["voice.replay"].exists)
        capture(app, "Closed")
        history.tap()
        XCTAssertTrue(app.buttons["voice.replay"].waitForExistence(timeout: 4))
        let options = app.buttons.matching(identifier: "voice.insert")
        XCTAssertEqual(options.count, 3)
        XCTAssertTrue(app.staticTexts["Task status"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "voice.replay").count, 1)
        XCTAssertEqual(options.firstMatch.label, "Add transcript to draft")
        capture(app, "Ended")
        options.element(boundBy: options.count - 1).tap()
        XCTAssertFalse(start.exists)
        let send = app.buttons["turn.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        capture(app, "VoiceDraft")
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(prompt.value as? String, "Keep these notes.\nThe new regression test covers events near midnight.")
    }

    func testHangupFetchesTheFinalRecordingWithoutReopeningTheTask() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-final-call", "--fixture-activity"]
        app.launch()
        let history = app.buttons["Call history"]
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        app.buttons["voice.open"].tap()
        app.buttons["voice.start"].tap()
        let greeting = app.staticTexts["Which test would you like to discuss?"]
        let final = app.staticTexts["Final calendar recording."]
        XCTAssertTrue(greeting.waitForExistence(timeout: 8))
        XCTAssertFalse(final.exists)
        let end = app.buttons["voice.end"]
        end.tap()
        XCTAssertTrue(end.waitForNonExistence(timeout: 7))
        history.tap()
        XCTAssertTrue(final.waitForExistence(timeout: 6))
        XCTAssertTrue(greeting.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "voice.replay").count, 1)
        let replay = app.buttons["voice.replay"]
        replay.tap()
        XCTAssertTrue(replay.wait(for: \.label, toEqual: "Stop playing original voice recording", timeout: 5))
        replay.tap()
        XCTAssertTrue(replay.wait(for: \.label, toEqual: "Play original voice recording", timeout: 5))
    }

    func testEarlierCallJoinsAcrossPages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-long-call", "--fixture-activity"]
        app.launch()
        let archive = app.buttons["Call history"]
        XCTAssertTrue(archive.waitForExistence(timeout: 15))
        archive.tap()
        let earlier = app.buttons["voice.history.earlier"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 6))
        capture(app, "ArchiveHead")
        earlier.tap()
        let head = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "Calendar review, part 1.")).firstMatch
        let second = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "Calendar review, part 2.")).firstMatch
        XCTAssertTrue(head.waitForExistence(timeout: 6))
        XCTAssertTrue(second.waitForExistence(timeout: 6))
        XCTAssertFalse(earlier.exists)
        let entries = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026"))
        XCTAssertEqual(entries.count, 2)
        capture(app, "ArchiveJoined")

        // Use the date controls themselves to switch between calls. The
        // reader must be able to return without losing the joined prefix.
        let latest = entries.element(boundBy: 0)
        let older = entries.element(boundBy: 1)
        XCTAssertTrue(latest.isHittable)
        latest.tap()
        XCTAssertTrue(app.buttons["voice.replay"].waitForExistence(timeout: 5))
        // The first spoken question remains in the compact call preview.
        // The corresponding reply must disappear with the transcript.
        XCTAssertTrue((older.value as? String)?.contains("Calendar review, part 1.") == true)
        XCTAssertFalse(second.exists)
        older.tap()
        XCTAssertTrue(head.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["voice.replay"].exists)

        let next = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "Calendar review, part 7.")).firstMatch
        let activity = app.scrollViews.containing(.button, identifier: "Call history").firstMatch
        for _ in 0..<5 where !next.isHittable {
            activity.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(next.isHittable)
        capture(app, "ArchiveTail")
    }

    func testVoiceSurvivesFilesAndKeepsCallControlsVisible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-effort",
                               "--fixture-activity", "--fixture-tools"]
        app.launch()
        let open = app.buttons["voice.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 16))
        open.tap()
        let start = app.buttons["voice.start"]
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        start.tap()
        let mute = app.buttons["voice.mute"]
        XCTAssertTrue(mute.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["Files"].tap()

        let file = app.buttons["README.md"]
        XCTAssertTrue(file.waitForExistence(timeout: 8))
        XCTAssertTrue(mute.wait(for: \.isHittable, toEqual: true, timeout: 5))
        mute.tap()
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "Unmute", timeout: 4))
        capture(app, "FilesDuringCall")
        file.tap()
        XCTAssertTrue(app.buttons["tabs.select.README.md"].waitForExistence(timeout: 8))
        XCTAssertTrue(mute.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(mute.label, "Unmute")
        capture(app, "PreviewDuringCall")
        app.buttons["voice.end"].tap()
        XCTAssertTrue(app.buttons["voice.end"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["tabs.select.README.md"].exists)
    }
}
#endif
