#if targetEnvironment(simulator) && os(iOS)
import XCTest

@MainActor
final class AttachmentUITests: XCTestCase {
    private func start(running: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-media", "--fixture-effort"]
        if running { app.launchArguments += ["--fixture-running", "--fixture-steering"] }
        app.launch()
        XCTAssertTrue(app.buttons["code.run.work"].waitForExistence(timeout: 18))
        return app
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let snapshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        snapshot.name = name
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }

    private func control(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func pasteImage(_ app: XCUIApplication) {
        let add = control(app, "code.attachments.add")
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let paste = app.buttons["Paste image"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        XCTAssertTrue(control(app, "code.attachments.remove").waitForExistence(timeout: 8))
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
        queued.tap()
        XCTAssertTrue(control(app, "code.attachments.preview").waitForExistence(timeout: 8))
        capture(app, name: "Queued attachment")
    }

    func testDelegationIsOptionalAndCanChangeModesBeforeSending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-create", "--fixture-effort",
                               "--fixture-agents", "--fixture-media"]
        app.launch()

        let picker = control(app, "code.delegation")
        XCTAssertTrue(picker.waitForExistence(timeout: 16))
        XCTAssertTrue(control(app, "code.attachments.add").exists)
        picker.tap()
        let team = app.buttons["Agent team"].firstMatch
        XCTAssertTrue(team.waitForExistence(timeout: 6))
        team.tap()
        let workspace = control(app, "code.delegation.workspace")
        XCTAssertTrue(workspace.waitForExistence(timeout: 6))
        let shared = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Agents edit the task")).firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 6))
        capture(app, name: "Team opt in")

        workspace.tap()
        app.buttons["Separate worktrees"].firstMatch.tap()
        let separate = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Agents edit separate")).firstMatch
        XCTAssertTrue(separate.waitForExistence(timeout: 6))
        capture(app, name: "Separate worktrees")

        workspace.tap()
        app.buttons["Advice only"].firstMatch.tap()
        let advice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Agents advise")).firstMatch
        XCTAssertTrue(advice.waitForExistence(timeout: 6))

        picker.tap()
        app.buttons["Subagents"].firstMatch.tap()
        XCTAssertTrue(advice.waitForExistence(timeout: 5))

        picker.tap()
        app.buttons["Off"].firstMatch.tap()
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
        expand.tap()
        capture(app, name: "Agent activity")
        app.buttons["code.agents.details"].tap()
        let assignment = control(app, "code.agent.details.date-audit")
        XCTAssertTrue(assignment.waitForExistence(timeout: 8))
        capture(app, name: "Agent assignments")
        assignment.tap()
        let context = app.buttons["code.agent.context"]
        XCTAssertTrue(context.waitForExistence(timeout: 8))
        XCTAssertTrue(control(app, "code.agent.integration").exists)
        let previous = app.buttons["code.agent.earlier"]
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        capture(app, name: "Agent transcript")
        if !previous.isHittable { app.swipeUp() }
        previous.tap()
        XCTAssertTrue(previous.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Trace the date grouping logic."].waitForExistence(timeout: 6))
        capture(app, name: "Agent previous page")
        if !context.isHittable { app.swipeDown() }
        context.tap()
        let usage = control(app, "code.context.usage")
        XCTAssertTrue(usage.waitForExistence(timeout: 8))
        XCTAssertTrue(usage.label.contains("41%"))
        XCTAssertTrue(control(app, "code.context.agent").label.contains("Date reviewer"))
        capture(app, name: "Agent context")
    }

    func testAgentConflictAtAccessibilitySize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-documents", "--fixture-activity", "--fixture-running",
            "--fixture-agents", "--fixture-agent-conflict",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"
        ]
        app.launch()

        let expand = app.buttons["code.agents.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 16))
        expand.tap()

        let reviewer = app.buttons["code.agent.open.date-audit"]
        XCTAssertTrue(reviewer.waitForExistence(timeout: 6))
        XCTAssertTrue(reviewer.label.contains("Completed"))
        XCTAssertTrue(reviewer.label.contains("Edit conflict"))
        XCTAssertLessThanOrEqual(reviewer.frame.maxX, app.frame.maxX + 1)
        if !reviewer.isHittable { app.swipeUp() }
        capture(app, name: "Large agent conflict")
        reviewer.tap()

        let outcome = control(app, "code.agent.integration")
        XCTAssertTrue(outcome.waitForExistence(timeout: 8))
        if !outcome.isHittable { app.swipeUp() }
        capture(app, name: "Conflict details")
    }

    func testOpenRunningAgentDirectlyFromActivity() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running", "--fixture-agents"]
        app.launch()
        let expand = app.buttons["code.agents.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 16))
        expand.tap()
        app.buttons["code.agent.open.test-review"].tap()
        XCTAssertTrue(app.staticTexts["Running the calendar tests."].waitForExistence(timeout: 8))
        capture(app, name: "Running agent")
        app.buttons["code.agent.refresh"].tap()
        XCTAssertEqual(app.staticTexts.matching(identifier: "Running the calendar tests.").count, 1)
        app.buttons["code.agents.done"].tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
    }
}
#endif
