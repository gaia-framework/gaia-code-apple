#if os(iOS)
import XCTest

@MainActor
final class ConversationUITests: XCTestCase {
    private func launchActivity(running: Bool, tools: Bool = false, effort: Bool = false,
                                lostStop: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity"]
        if running { app.launchArguments += ["--fixture-running", "--fixture-question"] }
        if tools { app.launchArguments.append("--fixture-tools") }
        if effort { app.launchArguments.append("--fixture-effort") }
        if lostStop { app.launchArguments.append("--fixture-lost-stop") }
        app.launch()
        XCTAssertTrue(app.buttons["code.run.work"].waitForExistence(timeout: 15))
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        #if targetEnvironment(simulator)
        // The application crop can retain portrait bounds on a landscape iPad.
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #else
        guard app.state == .runningForeground else {
            XCTFail("GAIA Code lost the foreground before the capture.")
            return
        }
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #endif
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func submitDraft(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let send = app.buttons["turn.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5), file: file, line: line)
        XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
        send.tap()
    }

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

    func testModelSearchAndSessionPermissions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-effort",
                               "--fixture-policy", "--fixture-tools"]
        app.launch()
        let models = app.buttons["code.followup.model"]
        XCTAssertTrue(models.waitForExistence(timeout: 15))
        models.tap()
        let search = app.textFields["code.model.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("ocus")
        XCTAssertTrue(app.buttons["Fast"].firstMatch.waitForNonExistence(timeout: 5))
        capture(app, "ModelSearch")
        app.buttons["Focused"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let extra = app.buttons["Extra high"].firstMatch
        if !extra.exists || !extra.isHittable { app.buttons["Focused"].firstMatch.swipeUp() }
        XCTAssertTrue(extra.waitForExistence(timeout: 5))
        extra.tap()
        app.buttons["code.model.done"].tap()
        app.buttons["code.permissions"].tap()
        let session = app.segmentedControls["code.debugScope"].buttons["Session"]
        XCTAssertTrue(session.waitForExistence(timeout: 6))
        session.tap()
        app.segmentedControls["code.approvalMode"].buttons["Auto"].tap()
        XCTAssertTrue(app.staticTexts["code_workspace"].exists)
        XCTAssertTrue(app.staticTexts["Workspace access includes file edits and checks in this task’s checkout."].exists)
        capture(app, "Policy")
        app.buttons["code.permissions.done"].tap()
        let draft = app.descendants(matching: .any)["turn.prompt"].firstMatch
        draft.tap()
        draft.typeText("Run checks with debugging.")
        capture(app, "PolicyDraft")
        submitDraft(app)
        let revoke = app.buttons["turn.revoke"]
        XCTAssertTrue(revoke.waitForExistence(timeout: 10))
        capture(app, "Revoke")
        revoke.tap()
        XCTAssertTrue(revoke.waitForNonExistence(timeout: 7))
        XCTAssertTrue(app.buttons["turn.stop"].exists)
        capture(app, "Revoked")
    }

    func testAssistantWarnsBeforeCancellingQueuedWork() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-assistant-review",
                               "--fixture-running", "--fixture-effort"]
        app.launch()
        let draft = app.descendants(matching: .any).matching(identifier: "code.followup.draft").firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 12))
        draft.tap()
        draft.typeText("Check the next calendar day.")
        let send = app.buttons["code.followup.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        capture(app, "AssistantQueue")
        send.tap()
        let queued = app.descendants(matching: .any).matching(identifier: "code.followup.queued").firstMatch
        XCTAssertTrue(queued.waitForExistence(timeout: 8))
        let stop = app.buttons["code.followup.stop"]
        stop.tap()
        let both = app.buttons["Stop both"]
        XCTAssertTrue(both.waitForExistence(timeout: 5))
        capture(app, "AssistantStop")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(both.waitForNonExistence(timeout: 5))
        XCTAssertTrue(queued.exists)
        stop.tap()
        XCTAssertTrue(both.waitForExistence(timeout: 5))
        both.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertFalse(queued.exists)
        XCTAssertFalse(stop.exists)
        XCTAssertFalse(app.buttons["Request changes"].exists)
        capture(app, "AssistantStopped")
    }

    func testStandaloneNewSessionEffort() {
        continueAfterFailure = false
        #if targetEnvironment(simulator)
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if tablet { XCUIDevice.shared.orientation = .portrait } }
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-create", "--fixture-effort"]
        app.launch()
        let picker = app.buttons["code.model"]
        XCTAssertTrue(picker.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Base branch"].exists)
        XCTAssertTrue(app.staticTexts["Host"].exists)
        let prompt = app.descendants(matching: .any).matching(identifier: "code.prompt").firstMatch
        XCTAssertTrue(prompt.wait(for: \.isHittable, toEqual: true, timeout: 6))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        }
        capture(app, "NewSessionDirect")
        prompt.tap()
        prompt.typeText("Check the entry file.")
        XCTAssertTrue(app.buttons["Send"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture(app, "NewSessionTyping")

        let hideKeyboard = app.buttons["code.prompt.hideKeyboard"]
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 4))
            XCTAssertTrue(hideKeyboard.isHittable)
            XCTAssertLessThanOrEqual(hideKeyboard.frame.maxY, prompt.frame.minY)
            hideKeyboard.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(hideKeyboard.waitForNonExistence(timeout: 3))
            XCTAssertEqual(prompt.value as? String, "Check the entry file.")
            prompt.tap()
            XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 4))
        } else {
            XCTAssertFalse(hideKeyboard.exists)
        }

        picker.tap()
        XCTAssertTrue(app.buttons["code.model.done"].waitForExistence(timeout: 5))
        let reason = app.buttons["High"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 6))
        reason.tap()
        app.buttons["code.model.done"].tap()
        XCTAssertEqual(picker.value as? String, "Standard · High")
        XCTAssertEqual(prompt.value as? String, "Check the entry file.")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["New session"].waitForExistence(timeout: 6))
    }

    func testNewSessionEffort() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-effort"]
        app.launch()
        let create = app.buttons["New session"]
        XCTAssertTrue(create.waitForExistence(timeout: 12))
        create.tap()
        let picker = app.buttons["code.model"]
        XCTAssertTrue(picker.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Base branch"].exists)
        XCTAssertTrue(app.staticTexts["Host"].exists)
        picker.tap()
        XCTAssertTrue(app.buttons["code.model.done"].waitForExistence(timeout: 5))
        capture(app, "Options")
        XCTAssertTrue(app.buttons["High"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Extra high"].firstMatch.exists)
        app.buttons["High"].firstMatch.tap()
        app.buttons["code.model.done"].tap()
        XCTAssertEqual(picker.value as? String, "Standard · High")
        capture(app, "NewSession")
        let permissions = app.buttons["code.permissions"]
        permissions.tap()
        let debug = app.switches["code.allowDebug"].firstMatch
        XCTAssertTrue(debug.waitForExistence(timeout: 5))
        XCTAssertEqual(debug.value as? String, "0")
        capture(app, "BeforeDebug")
        // XCTest can return the entire row or the switch itself. Target the
        // trailing switch in either case and wait for the binding to settle.
        debug.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -24, dy: 0)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: debug)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        XCTAssertEqual(debug.value as? String, "1")
        capture(app, "Permissions")
        app.buttons["code.permissions.done"].tap()
        XCTAssertEqual(permissions.value as? String, "Debugging on for this turn")
        picker.tap()
        app.buttons["Focused"].firstMatch.tap()
        app.buttons["code.model.done"].tap()
        XCTAssertEqual(permissions.value as? String, "Debugging off")
    }

    func testModelEffortsAndQueuedOverride() {
        let app = launchActivity(running: true, tools: true, effort: true)
        let model = app.buttons["code.followup.model"]
        XCTAssertTrue(model.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["code.permissions"].exists)
        capture(app, "Model")
        model.tap()
        XCTAssertTrue(app.buttons["High"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Extra high"].firstMatch.exists)
        app.buttons["High"].firstMatch.tap()
        app.buttons["Fast"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Automatic"].firstMatch.waitForNonExistence(timeout: 5))
        capture(app, "FixedModel")
        app.buttons["Focused"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Extra high"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["High"].firstMatch.exists)
        app.buttons["Extra high"].firstMatch.tap()
        capture(app, "ReasoningLevels")
        app.buttons["code.model.done"].tap()
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Check local time.")
        submitDraft(app)
        XCTAssertTrue(app.descendants(matching: .any)["turn.queued"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["turn.queued"].firstMatch.label.contains("Focused · Extra high"))
        capture(app, "QueuedEffort")
    }

    func testFollowUpEffort() {
        let app = launchActivity(running: false, tools: true, effort: true)
        let model = app.buttons["code.followup.model"]
        XCTAssertTrue(model.waitForExistence(timeout: 6))
        model.tap()
        app.buttons["High"].firstMatch.tap()
        app.buttons["code.model.done"].tap()
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Run the tests again.")
        capture(app, "Send")
        submitDraft(app)
        XCTAssertTrue(app.buttons["turn.stop"].waitForExistence(timeout: 8))
        XCTAssertEqual(model.value as? String, "Standard · High")
        XCTAssertFalse(app.buttons["code.permissions"].exists)
        capture(app, "FollowUp")
    }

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
            XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 6))
            // Rotation should retain the reader’s position, while the start
            // of the prompt remains reachable above the choices.
            for _ in 0..<6 where prompt.frame.minY < send.frame.midY {
                scroll.swipeDown(velocity: .slow)
            }
            XCTAssertGreaterThanOrEqual(prompt.frame.minY, send.frame.midY)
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
        XCTAssertTrue(app.staticTexts["Testing meetings that cross midnight."].exists)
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

    func testContextRingOpensUsageWithoutInlinePercent() {
        // The device app screenshot can retain portrait bounds after a previous
        // landscape editor test. Restore that orientation before taking evidence.
        XCUIDevice.shared.orientation = .portrait
        for running in [false, true] {
            let app = launchActivity(running: running, tools: true)
            let ring = app.buttons["code.run.context"]
            XCTAssertTrue(ring.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(ring.label, "Inspect last request context")
            XCTAssertTrue((ring.value as? String)?.contains("37%") == true)
            XCTAssertGreaterThanOrEqual(ring.frame.width, 44)
            XCTAssertGreaterThanOrEqual(ring.frame.height, 44)
            XCTAssertFalse(app.staticTexts["37%"].exists)
            XCTAssertFalse(app.staticTexts["≈37%"].exists)
            let usage = app.staticTexts["code.context.usage"]
            XCTAssertFalse(usage.exists)
            capture(app, running ? "EstimatedRing" : "Ring")
            ring.tap()
            XCTAssertTrue(usage.waitForExistence(timeout: 5))
            XCTAssertEqual(usage.label, running ? "≈37% used" : "37% used")
            XCTAssertTrue(app.staticTexts[running ? "Estimated" : "Measured"].exists)
            capture(app, running ? "EstimatedDetails" : "Details")
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(usage.waitForNonExistence(timeout: 5))
            XCTAssertTrue(ring.isHittable)
            app.terminate()
        }
    }

    func testLargeTextContextRing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-documents", "--fixture-activity", "--fixture-tools",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"
        ]
        app.launch()
        let ring = app.buttons["code.run.context"]
        XCTAssertTrue(ring.wait(for: \.isHittable, toEqual: true, timeout: 12))
        capture(app, "LargeRing")
        ring.tap()
        let usage = app.staticTexts["code.context.usage"]
        XCTAssertTrue(usage.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(usage.label, "37% used")
        capture(app, "LargeDetails")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(usage.waitForNonExistence(timeout: 5))
    }

    func testActivityToolsAndContext() {
        let app = launchActivity(running: false, tools: true)

        // XCUI can otherwise choose an edge of these full-width disclosures next to selectable text.
        func toggle(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 5))
            let bounds = element.frame
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            XCTAssertTrue(app.frame.contains(center))
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: center.x - app.frame.minX, dy: center.y - app.frame.minY))
                .tap()
        }

        let group = app.buttons["code.run.tools"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        let patch = app.buttons["code.run.patch"]
        XCTAssertFalse(patch.exists)
        capture(app, "Activity")
        toggle(group)
        XCTAssertTrue(patch.waitForExistence(timeout: 5))
        capture(app, "Tools")
        toggle(patch)
        let added = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Calendar.autoupdatingCurrent'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        capture(app, "Patch")
        toggle(patch)
        XCTAssertTrue(added.waitForNonExistence(timeout: 5))
        let check = app.buttons["code.run.output"]
        XCTAssertTrue(app.buttons["Copy command"].exists)
        toggle(check)
        XCTAssertTrue(app.buttons["Copy output"].waitForExistence(timeout: 5))
        capture(app, "Output")
        toggle(check)
        toggle(group)
        app.buttons["code.run.context"].tap()
        let usable = app.descendants(matching: .any).matching(identifier: "code.context.usable").firstMatch
        XCTAssertTrue(usable.waitForExistence(timeout: 5))
        XCTAssertEqual(usable.label, "Usable input")
        XCTAssertEqual(usable.value as? String, 4000.formatted())
        capture(app, "Context")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(patch.exists)
        toggle(group)
        app.buttons.matching(identifier: "Open Example.swift").firstMatch.tap()
        XCTAssertTrue(app.buttons["document.edit"].waitForExistence(timeout: 7))
        capture(app, "OpenFile")
    }

    func testActivityReasoningAndDetails() {
        let app = launchActivity(running: false, effort: true)
        let first = app.staticTexts["The calendar groups events by UTC day. Evening meetings can land on the next date."]
        XCTAssertFalse(first.exists)
        let work = app.buttons["code.run.work"]
        work.tap()
        XCTAssertTrue(app.staticTexts["Ran 12 calendar tests"].waitForExistence(timeout: 5))
        capture(app, "Updates")
        let summaries = app.buttons.matching(identifier: "code.run.reasoning")
        XCTAssertEqual(summaries.count, 2)
        XCTAssertEqual(summaries.firstMatch.label, "Show reasoning")
        XCTAssertEqual(summaries.firstMatch.value as? String, "Collapsed")
        XCTAssertGreaterThanOrEqual(summaries.firstMatch.frame.height, 44)
        let preceding = app.staticTexts["Read Calendar/WeekView.swift"]
        let following = app.staticTexts["Testing meetings that cross midnight."]
        XCTAssertTrue(preceding.exists && following.exists)
        XCTAssertGreaterThanOrEqual(summaries.firstMatch.frame.minY - preceding.frame.maxY, 15)
        XCTAssertGreaterThanOrEqual(following.frame.minY - summaries.firstMatch.frame.maxY, 15)
        // Exercise the trailing chevron, then the label and center of the same row.
        func tapSummary(_ fraction: CGFloat) {
            let frame = summaries.element(boundBy: 0).frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.minX + frame.width * fraction - app.frame.minX,
                                     dy: frame.midY - app.frame.minY))
                .tap()
        }
        tapSummary(0.98)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(summaries.element(boundBy: 0).value as? String, "Expanded")
        XCTAssertEqual(summaries.element(boundBy: 1).label, "Show reasoning")
        XCTAssertTrue(app.staticTexts["code.run.compaction"].exists)
        capture(app, "Reasoning")
        // Use the edge of the visible card. The accessibility frame of a
        // selectable multiline text view includes the selection handles.
        let card = app.descendants(matching: .any).matching(identifier: "code.run.reasoning.group").firstMatch
        XCTAssertTrue(card.exists)
        XCTAssertGreaterThanOrEqual(following.frame.minY - card.frame.maxY, 15)
        XCTAssertGreaterThan(card.frame.height, summaries.firstMatch.frame.height)
        app.buttons["code.run.options"].tap()
        app.buttons["Inspect run details"].firstMatch.tap()
        let effort = app.descendants(matching: .any).matching(identifier: "code.run.effort").firstMatch
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        XCTAssertEqual(effort.value as? String, "Low")
        capture(app, "Inspector")
        let runID = app.staticTexts["calendar-run"]
        if !runID.exists { effort.swipeUp() }
        XCTAssertTrue(runID.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            tapSummary(0.1)
            XCTAssertTrue(first.waitForNonExistence(timeout: 3))
            tapSummary(0.5)
            XCTAssertTrue(first.waitForExistence(timeout: 3))
        }
        XCTAssertEqual(summaries.element(boundBy: 1).value as? String, "Collapsed")
    }

    func testActivitySendAndStopFollowUp() {
        let app = launchActivity(running: false, tools: true)
        XCTAssertTrue(app.buttons["code.run.context"].exists)
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Verify daylight saving time.")
        submitDraft(app)
        let stop = app.buttons["turn.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["code.run.context"].exists)
        stopActivity(app, captureName: "Stopped")
    }

    func testActivityStopRecoversAfterReceiptIsLost() {
        let app = launchActivity(running: true, lostStop: true)
        stopActivity(app, captureName: "LostStop")
        XCTAssertFalse(app.buttons["code.question"].exists)
        let work = app.buttons["code.run.work"]
        XCTAssertTrue(work.label.contains("Stopped after"), work.label)
        XCTAssertFalse(app.staticTexts["Task stopped."].exists)
        XCTAssertFalse(app.staticTexts["Stopped"].exists)
        work.tap()
        XCTAssertTrue(app.staticTexts["Testing meetings that cross midnight."].waitForExistence(timeout: 5))
    }

    private func stopActivity(_ app: XCUIApplication, queued: Bool = false, captureName: String) {
        let stop = app.buttons["turn.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        stop.tap()
        let confirm = app.buttons[queued ? "Stop both" : "Stop task"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()

        // The stop button disappears as soon as the server says "stopping".
        // Wait for the actual terminal activity and a usable composer as well.
        let stopped = app.buttons.matching(identifier: "code.run.work")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Stopped'")).firstMatch
        let terminal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Stopped'")).firstMatch
        XCTAssertTrue(stopped.waitForExistence(timeout: 2) || terminal.waitForExistence(timeout: 6))
        XCTAssertTrue(stop.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["turn.send"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.descendants(matching: .any)["turn.queued"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.stop.failure"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.failure"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["history.sessionStatus"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'wasn’t confirmed'")).firstMatch.exists)
        capture(app, captureName)
    }

    func testRenameAndMoveSessionFromContextMenus() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-organizer"]
        app.launch()

        func rename(_ row: XCUIElement, to name: String) {
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.press(forDuration: 0.8)
            app.buttons["Rename"].firstMatch.tap()
            let alert = app.alerts.firstMatch
            let field = alert.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            let length = (field.value as? String)?.count ?? 0
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length) + name)
            let edited = alert.textFields.matching(NSPredicate(format: "value == %@", name)).firstMatch
            XCTAssertTrue(edited.waitForExistence(timeout: 5))
            let save = alert.buttons["Save"]
            XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            save.tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        }

        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }

        rename(row("Keep meeting dates"), to: "Daylight")
        XCTAssertTrue(row("Daylight").waitForExistence(timeout: 5))
        rename(row("Schedule"), to: "Winter")
        XCTAssertTrue(row("Winter").waitForExistence(timeout: 5))
        row("Daylight").press(forDuration: 0.8)
        app.buttons["Move to project"].firstMatch.tap()
        app.buttons["Winter"].firstMatch.tap()
        let moved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Daylight' AND label CONTAINS 'Winter'"))
        XCTAssertTrue(moved.firstMatch.waitForExistence(timeout: 5))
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

    func testShortDiscussionStartsAtTopWithoutLatestButton() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation", "--short-thread"]
        app.launch()
        let question = app.staticTexts["You: What changed in step 1?"]
        XCTAssertTrue(question.waitForExistence(timeout: 12))
        // The scroll view extends under the translucent navigation bar.
        let top = app.navigationBars.firstMatch.frame.maxY
        XCTAssertTrue(question.isHittable)
        XCTAssertGreaterThanOrEqual(question.frame.minY, top)
        XCTAssertLessThan(question.frame.minY - top, 56)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Short discussion"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(app.buttons["Go to latest"].exists)
    }

    func testLongHistoryReturnsToLatestWithoutLosingEarlierMessages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let latest = app.staticTexts["You: What changed in step 18?"]
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons.matching(identifier: "Copy code").firstMatch.waitForExistence(timeout: 6))
        let scroll = app.scrollViews.firstMatch
        scroll.swipeDown()
        XCTAssertFalse(app.buttons["Go to latest"].exists)
        scroll.swipeUp(velocity: .fast)
        XCTAssertTrue(latest.wait(for: \.isHittable, toEqual: true, timeout: 6))
    }

    func testDiscussionCanSwitchLineWrapping() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let choices = app.buttons.matching(NSPredicate(format: "label IN %@", ["Wrap lines", "Show full lines"]))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 12))
        let candidates = choices.allElementsBoundByAccessibilityElement
        guard let action = candidates.last else { return XCTFail("Missing wrapping control") }
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let next = action.label == "Wrap lines" ? "Show full lines" : "Wrap lines"
        action.tap()
        let changed = app.buttons.matching(identifier: next).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        XCTAssertTrue(changed.isHittable)
        changed.tap()
    }

    #if targetEnvironment(simulator)
    func testConversationAfterOrientationChange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        let latest = app.staticTexts["You: What changed in step 18?"]
        XCTAssertTrue(latest.waitForExistence(timeout: 12))
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons.matching(identifier: "Copy code").firstMatch.waitForExistence(timeout: 5))
        // XCUIApplication.screenshot may crop to stale portrait coordinates
        // after rotation. Capture only our disposable simulator display.
        let rendered = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(rendered.image.size.width, rendered.image.size.height)
        let screenshot = XCTAttachment(screenshot: rendered)
        screenshot.name = "Discussion landscape"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
    #endif

    func testPairingRejectsInvalidURLWithoutSendingCode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let pair = app.buttons["Pair with GAIA"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 12))
        pair.tap()
        let field = app.textFields["GAIA server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("invalid")
        let code = app.secureTextFields.firstMatch
        code.tap()
        code.typeText("fixture")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["pairing.invalidAddress"].waitForExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "invalid")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pairing validation"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        field.tap()
        field.typeText("x")
        XCTAssertTrue(app.staticTexts["pairing.invalidAddress"].waitForNonExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 6))
    }
}
#endif
