import XCTest

@MainActor
final class AttachmentUITests: XCTestCase {
    private func capture(_ app: XCUIApplication, name: String) {
        guard app.state == .runningForeground else {
            XCTFail("GAIA Code lost the foreground before the capture.")
            return
        }
        let snapshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        snapshot.name = name
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    private func control(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    // The image tests replace the pasteboard with a synthetic chart on a simulator only.
    #if targetEnvironment(simulator) && os(iOS)
    private func start(running: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-media", "--fixture-effort"]
        if running { app.launchArguments += ["--fixture-running", "--fixture-steering"] }
        app.launch()
        XCTAssertTrue(app.buttons["code.run.work"].waitForExistence(timeout: 18))
        return app
    }

    private func pasteImage(_ app: XCUIApplication) {
        let add = control(app, "code.attachments.add")
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let paste = app.buttons["Paste image"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let imported = control(app, "code.attachments.remove")
        if !imported.waitForExistence(timeout: 8) {
            capture(app, name: "Paste failed")
            let warning = app.staticTexts["code.attachments.draft"].firstMatch
            XCTFail(warning.exists ? warning.label : "Paste never produced a removable image")
        }
    }

    private func send(_ app: XCUIApplication) {
        let field = control(app, "turn.prompt")
        field.tap()
        field.typeText("Explain this chart.")
        let submit = app.buttons["turn.send"]
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        capture(app, name: "Media draft")
        submit.tap()
        XCTAssertTrue(control(app, "code.attachments.remove").waitForNonExistence(timeout: 8))
    }

    func testPasteRemoveAndOpenSavedImage() {
        let app = start(running: false)
        pasteImage(app)
        control(app, "code.attachments.preview").tap()
        XCTAssertTrue(control(app, "code.attachments.image").waitForExistence(timeout: 8))
        capture(app, name: "Draft image preview")
        app.buttons["code.attachments.done"].firstMatch.tap()
        XCTAssertTrue(control(app, "code.attachments.remove").waitForExistence(timeout: 5))
        control(app, "code.attachments.remove").tap()
        XCTAssertTrue(control(app, "code.attachments.remove").waitForNonExistence(timeout: 5))

        pasteImage(app)
        send(app)
        let image = control(app, "code.attachments.preview")
        XCTAssertTrue(image.waitForExistence(timeout: 8))
        capture(app, name: "History image")
        image.tap()
        XCTAssertTrue(app.buttons["code.attachments.done"].firstMatch.waitForExistence(timeout: 8))
        let preview = control(app, "code.attachments.image")
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        app.buttons["Zoom in"].firstMatch.tap()
        XCTAssertEqual(preview.value as? String, 2.0.formatted(.percent))
        capture(app, name: "Expanded image")
    }

    func testMediaQueuesWithoutSteering() {
        let app = start(running: true)
        XCTAssertTrue(app.buttons["turn.steer"].waitForExistence(timeout: 5))
        pasteImage(app)
        XCTAssertFalse(app.buttons["turn.steer"].exists)
        send(app)

        let queued = control(app, "turn.queued")
        XCTAssertTrue(queued.waitForExistence(timeout: 8))
        XCTAssertEqual(queued.value as? String, "1 attachment")
        queued.tap()
        XCTAssertTrue(control(app, "code.attachments.preview").waitForExistence(timeout: 8))
        capture(app, name: "Queued attachment")
    }

    func testExpandedQueueKeepsDraftWhenAddingAndRemovingMedia() {
        let app = start(running: true)
        let field = control(app, "turn.prompt")
        field.tap()
        let message = "Check this chart."
        field.typeText(message)
        app.buttons["turn.expand"].tap()
        let editor = app.textViews["turn.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, message)
        let queue = app.buttons["turn.editor.send"]
        let steer = app.buttons["turn.editor.steer"]
        XCTAssertTrue(steer.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(queue.label, "Queue follow-up")
        XCTAssertFalse(queue.frame.intersects(steer.frame))
        capture(app, name: "Expanded queue and steer")
        pasteImage(app)
        XCTAssertTrue(steer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(queue.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertEqual(editor.value as? String, message)
        capture(app, name: "Expanded queue with media")
        control(app, "code.attachments.remove").tap()
        XCTAssertTrue(steer.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.buttons["turn.collapse"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, message)
        XCTAssertFalse(control(app, "turn.queued").exists)
    }
    #endif

    private func activate(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 6), file: file, line: line)
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    private func choose(_ app: XCUIApplication, _ picker: XCUIElement, _ option: String) {
        activate(picker)
        #if os(macOS)
        activate(app.menuItems[option].firstMatch)
        #else
        activate(app.buttons[option].firstMatch)
        #endif
    }

    private func description(_ app: XCUIApplication, beginning: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR value BEGINSWITH %@", beginning, beginning
        )).firstMatch
    }

    private func displayedText(_ element: XCUIElement) -> String {
        element.label + " " + (element.value as? String ?? "")
    }

    func testDelegationIsOptionalAndCanChangeModesBeforeSending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-create", "--fixture-effort",
                               "--fixture-agents", "--fixture-media"]
        app.launch()

        #if os(macOS)
        let picker = app.popUpButtons["code.delegation"]
        let workspace = app.popUpButtons["code.delegation.workspace"]
        #else
        let picker = control(app, "code.delegation")
        let workspace = control(app, "code.delegation.workspace")
        #endif
        XCTAssertTrue(picker.waitForExistence(timeout: 16))
        XCTAssertTrue(control(app, "code.attachments.add").exists)
        XCTAssertFalse(workspace.exists)
        choose(app, picker, "Agent team")
        XCTAssertTrue(workspace.waitForExistence(timeout: 6))
        let shared = description(app, beginning: "Agents edit the task")
        XCTAssertTrue(shared.waitForExistence(timeout: 6))
        capture(app, name: "Team opt in")

        choose(app, workspace, "Separate worktrees")
        let separate = description(app, beginning: "Agents edit separate")
        XCTAssertTrue(separate.waitForExistence(timeout: 6))
        capture(app, name: "Separate worktrees")

        choose(app, workspace, "Advice only")
        let advice = description(app, beginning: "Agents advise")
        XCTAssertTrue(advice.waitForExistence(timeout: 6))

        choose(app, picker, "Subagents")
        XCTAssertTrue(advice.waitForExistence(timeout: 5))

        choose(app, picker, "Off")
        XCTAssertTrue(workspace.waitForNonExistence(timeout: 5))
        XCTAssertFalse(advice.exists)
        XCTAssertFalse(app.buttons["Send"].isEnabled)
    }

    func testAgentAssignmentsAndIndependentContext() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-agents", "--fixture-media", "--fixture-effort"]
        app.launch()
        let expand = app.buttons["code.agents.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 16))
        activate(expand)
        capture(app, name: "Agent activity")
        activate(app.buttons["code.agents.details"])
        let assignment = control(app, "code.agent.details.date-audit")
        XCTAssertTrue(assignment.waitForExistence(timeout: 8))
        capture(app, name: "Agent assignments")
        activate(assignment)
        let context = app.buttons["code.agent.context"]
        XCTAssertTrue(context.waitForExistence(timeout: 8))
        XCTAssertTrue(control(app, "code.agent.integration").exists)
        let previous = app.buttons["code.agent.earlier"]
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        capture(app, name: "Agent transcript")
        #if os(iOS)
        if !previous.isHittable { app.swipeUp() }
        #endif
        activate(previous)
        XCTAssertTrue(previous.waitForNonExistence(timeout: 5))
        XCTAssertTrue(description(app, beginning: "Trace the date grouping logic.").waitForExistence(timeout: 6))
        capture(app, name: "Agent previous page")
        #if os(iOS)
        if !context.isHittable { app.swipeDown() }
        #endif
        activate(context)
        let usage = control(app, "code.context.usage")
        XCTAssertTrue(usage.waitForExistence(timeout: 8))
        XCTAssertTrue(displayedText(usage).contains("41%"))
        XCTAssertTrue(displayedText(control(app, "code.context.agent")).contains("Date reviewer"))
        capture(app, name: "Agent context")
    }

    #if os(iOS)
    func testAgentConflictAtAccessibilitySize() {
        verifyConflict(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
    }
    #else
    func testAgentConflict() {
        verifyConflict(extraArguments: [])
    }
    #endif

    private func verifyConflict(extraArguments: [String]) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-documents", "--fixture-activity", "--fixture-running",
            "--fixture-agents", "--fixture-agent-conflict"
        ] + extraArguments
        app.launch()

        let expand = app.buttons["code.agents.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 16))
        activate(expand)

        let reviewer = app.buttons["code.agent.open.date-audit"]
        XCTAssertTrue(reviewer.waitForExistence(timeout: 6))
        XCTAssertTrue(displayedText(reviewer).contains("Completed"))
        XCTAssertTrue(displayedText(reviewer).contains("Edit conflict"))
        XCTAssertLessThanOrEqual(reviewer.frame.maxX, app.windows.firstMatch.frame.maxX + 1)
        #if os(iOS)
        if !reviewer.isHittable { app.swipeUp() }
        #endif
        capture(app, name: "Agent conflict")
        activate(reviewer)

        let outcome = control(app, "code.agent.integration")
        XCTAssertTrue(outcome.waitForExistence(timeout: 8))
        #if os(iOS)
        if !outcome.isHittable { app.swipeUp() }
        #endif
        capture(app, name: "Conflict details")
    }

    func testOpenRunningAgentDirectlyFromActivity() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running", "--fixture-agents"]
        app.launch()
        let expand = app.buttons["code.agents.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 16))
        activate(expand)
        activate(app.buttons["code.agent.open.test-review"])
        let running = description(app, beginning: "Running the calendar tests.")
        XCTAssertTrue(running.waitForExistence(timeout: 8))
        capture(app, name: "Running agent")
        let refresh = app.buttons["code.agent.refresh"]
        activate(refresh)
        XCTAssertTrue(refresh.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        #if os(macOS)
        // A sheet leaves the main Activity window in the accessibility tree.
        let transcript = app.sheets.firstMatch
        #else
        let transcript = app
        #endif
        let updates = transcript.staticTexts.matching(NSPredicate(
            format: "label == %@ OR value == %@", "Running the calendar tests.", "Running the calendar tests."
        ))
        #if os(macOS)
        // Selectable text can expose both a parent and its text at the same
        // position. A duplicate event would add a second row to the transcript.
        let frames = updates.allElementsBoundByIndex.map(\.frame)
        guard let first = frames.first, !first.isEmpty else { return XCTFail("Missing status update") }
        XCTAssertTrue(frames.allSatisfy { $0.intersects(first) }, "Duplicate status rows: \(frames)")
        capture(app, name: "Refreshed agent")
        #else
        XCTAssertEqual(updates.count, 1)
        #endif
        activate(app.buttons["code.agents.done"])
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
    }
}
