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
        control(app, "code.attachments.remove").tap()
        XCTAssertTrue(control(app, "code.attachments.remove").waitForNonExistence(timeout: 5))

        pasteImage(app)
        send(app)
        let image = control(app, "code.attachments.preview")
        XCTAssertTrue(image.waitForExistence(timeout: 8))
        capture(app, name: "History image")
        image.tap()
        XCTAssertTrue(app.buttons["code.attachments.done"].firstMatch.waitForExistence(timeout: 8))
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
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Specialists work together")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 6))
        capture(app, name: "Team opt in")

        picker.tap()
        app.buttons["Subagents"].firstMatch.tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        let standard = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Specialists analyze")).firstMatch
        XCTAssertTrue(standard.waitForExistence(timeout: 5))

        picker.tap()
        app.buttons["Off"].firstMatch.tap()
        XCTAssertTrue(standard.waitForNonExistence(timeout: 5))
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
        let context = app.buttons["code.agent.context"]
        XCTAssertTrue(context.waitForExistence(timeout: 8))
        capture(app, name: "Agent assignments")
        if !context.isHittable { app.swipeUp() }
        context.tap()
        let usage = control(app, "code.context.usage")
        XCTAssertTrue(usage.waitForExistence(timeout: 8))
        XCTAssertTrue(usage.label.contains("41%"))
        capture(app, name: "Agent context")
    }
}
#endif
