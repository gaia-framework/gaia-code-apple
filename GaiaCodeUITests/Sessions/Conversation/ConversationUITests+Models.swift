#if os(iOS)
import XCTest

extension ConversationUITests {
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
}
#endif
