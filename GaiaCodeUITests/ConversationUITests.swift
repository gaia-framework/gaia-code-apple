#if os(iOS)
import XCTest

@MainActor
final class ConversationUITests: XCTestCase {
    private func launchActivity(running: Bool, tools: Bool = false, effort: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity"]
        if running { app.launchArguments += ["--fixture-running", "--fixture-question"] }
        if tools { app.launchArguments.append("--fixture-tools") }
        if effort { app.launchArguments.append("--fixture-effort") }
        app.launch()
        XCTAssertTrue(app.buttons["code.run.work"].waitForExistence(timeout: 15))
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        #if targetEnvironment(simulator)
        // The application crop can retain portrait bounds on a landscape iPad.
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #else
        let image = XCTAttachment(screenshot: app.screenshot())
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
        capture(app, "Question")
        app.buttons["code.question.send"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Check daylight saving time as well.")
        submitDraft(app)
        XCTAssertTrue(app.descendants(matching: .any)["turn.queued"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["turn.send"].exists)
        capture(app, "Queued")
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
        stop.tap()
        let confirm = app.buttons["Stop task"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 6))
        confirm.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["turn.send"].exists)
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
        let jump = app.buttons["Go to latest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 6))
        XCTAssertTrue(latest.isHittable)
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
