#if os(iOS)
import XCTest

@MainActor
final class DocumentsUITests: XCTestCase {
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func tap(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: 8), file: file, line: line)
        target.tap()
    }

    private func chooseFiles(in app: XCUIApplication) {
        tap(app.buttons["tabs.open"])
        tap(app.buttons["tabs.add.Files"])
    }

    private func openFile(_ path: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // An open tab has the same label. Only a file list row triggers a fresh read.
        let row = app.cells.buttons[path]
        XCTAssertTrue(row.waitForExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(row.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        row.tap()
    }

    private func start(extraArguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents"] + extraArguments
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        app.launch()
        tap(app.buttons["Files"])
        return app
    }

    private func routines(assistant: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--ui-test-documents", "--fixture-routines"]
        if assistant { app.launchArguments.append("--fixture-assistant") }
        app.launch()
        tap(app.buttons["code.routines"])
        return app
    }

    func testWorkflowRequiresChecksAndKeepsSelectionOnRefresh() {
        let app = routines(assistant: false)
        tap(app.buttons["code.workflow"])
        let check = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Check calendar'")).firstMatch
        let review = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Review results'")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertFalse(review.isEnabled)
        tap(check)
        tap(review)
        let start = app.buttons["Start workflow"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        tap(app.buttons["Refresh workflow"])
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        capture("Workflow", app)
        tap(app.buttons["Remove last routine"])
        XCTAssertFalse(start.exists)
    }

    func testAssistantRoutineUsesScheduleAndDismissesKeyboard() {
        let app = routines(assistant: true)
        let check = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Check calendar'")).firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["code.workflow"].exists)
        tap(check)
        XCTAssertTrue(app.staticTexts["Runs the repository’s configured checks."].waitForExistence(timeout: 6))
        let schedule = app.segmentedControls.buttons["Schedule"]
        if !schedule.isHittable { app.swipeUp() }
        tap(schedule)
        let interval = app.textFields["routine.interval"]
        if !interval.isHittable { app.swipeUp() }
        tap(interval)
        tap(app.buttons["Next"].firstMatch)
        XCTAssertTrue(app.textFields["routine.count"].exists)
        tap(app.buttons["Done"].firstMatch)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        capture("Routine schedule", app)
    }

    func testReadWithLargerText() {
        let app = start(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        openFile("README.md", in: app)
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["document.edit"].isHittable)
        capture("Larger text", app)
        chooseFiles(in: app)
        openFile("report.csv", in: app)
        tap(app.buttons["table.B2"])
        XCTAssertTrue(app.buttons["table.value"].label.contains("Passed"))
        let cell = app.buttons["table.B2"].frame
        let valueBar = app.buttons["table.value"].frame
        XCTAssertLessThanOrEqual(cell.maxX, valueBar.maxX + 1)
        XCTAssertGreaterThanOrEqual(cell.minX, valueBar.minX - 1)
        capture("Larger table", app)
    }

    func testOpenSwitchAndClosePreviews() {
        let app = start()
        openFile("README.md", in: app)
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 10))
        capture("Markdown", app)
        tap(app.buttons["Source"])
        XCTAssertTrue(app.staticTexts["document.source"].label.contains("# Calendar notes"))
        capture("Source", app)
        chooseFiles(in: app)
        openFile("report.csv", in: app)
        tap(app.buttons["table.B2"])
        XCTAssertTrue(app.buttons["table.value"].label.contains("Passed"))
        capture("Spreadsheet", app)
        tap(app.buttons["table.value"])
        XCTAssertTrue(app.staticTexts["Passed"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        chooseFiles(in: app)
        openFile("index.html", in: app)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Layout report"].waitForExistence(timeout: 6))
        capture("Web page", app)
        tap(app.buttons["tabs.close.index.html"])
        XCTAssertTrue(app.buttons["table.A1"].waitForExistence(timeout: 5))
        tap(app.buttons["tabs.close.report.csv"])
        XCTAssertTrue(app.staticTexts["document.source"].waitForExistence(timeout: 5))
        tap(app.buttons["Preview"])
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 5))
        tap(app.buttons["tabs.close.README.md"])
        XCTAssertFalse(app.buttons["document.edit"].exists)
    }

    func testReopeningActiveFileReadsNewRevision() {
        let app = start(extraArguments: ["--fixture-next-revision"])
        openFile("README.md", in: app)
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 10))
        chooseFiles(in: app)
        openFile("README.md", in: app)
        XCTAssertTrue(app.staticTexts["Updated calendar"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "tabs.select.README.md").count, 1)
        tap(app.buttons["document.edit"])
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "# Updated calendar")
    }

    func testReopeningDirtyMarkdownPreservesTheWorkingCopy() {
        let app = start(extraArguments: ["--fixture-next-revision"])
        openFile("README.md", in: app)
        tap(app.buttons["document.edit"])
        let editor = app.textViews["source.editor"]
        tap(editor)
        editor.typeText("my edits")
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 10))
        let original = editor.value as? String
        XCTAssertTrue(original?.contains("my edits") == true)
        chooseFiles(in: app)
        openFile("README.md", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, original)
        XCTAssertEqual(app.buttons.matching(identifier: "tabs.select.README.md").count, 1)
        let compare = app.buttons["document.recoveryAction"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        XCTAssertEqual(compare.label, "Compare")
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        tap(compare)
        XCTAssertTrue(app.staticTexts["# Updated calendar"].waitForExistence(timeout: 8))
        capture("Review newer Markdown", app)
        tap(app.buttons["Cancel"])
        tap(app.buttons["tabs.close.README.md"])
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["tabs.select.README.md"].waitForNonExistence(timeout: 8))
    }

    func testOpenFromDiscussionAndReturn() {
        let app = start()
        let close = app.buttons["Close inspector"]
        tap(close.exists ? close : app.buttons["Close"])
        tap(app.buttons["Discuss"])
        let reference = app.buttons["discussion.file.report.csv"]
        XCTAssertTrue(reference.waitForExistence(timeout: 10))
        if !reference.isHittable { app.swipeUp() }
        tap(reference)
        XCTAssertTrue(app.buttons["table.A1"].waitForExistence(timeout: 8))
        if UIDevice.current.userInterfaceIdiom == .pad {
            tap(app.buttons["Expand inspector"])
        }
        tap(app.buttons["Discuss"])
        XCTAssertTrue(reference.waitForExistence(timeout: 6))
    }

    func testEditMarkdownAsPageAndSave() {
        let app = start()
        openFile("README.md", in: app)
        tap(app.buttons["document.edit"])
        if UIDevice.current.userInterfaceIdiom == .pad {
            tap(app.buttons["Expand inspector"])
            XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 6))
            tap(app.buttons["Show file alongside"])
            XCTAssertTrue(app.buttons["Close inspector"].waitForExistence(timeout: 6))
        }
        tap(app.buttons["Page"])
        tap(app.buttons["markdown.edit.0"])
        let field = app.descendants(matching: .any)["markdown.editor"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" updated")
        capture("Page editor", app)
        tap(app.buttons["markdown.done"])
        tap(app.segmentedControls["editor.mode"].buttons["Source"])
        let source = app.textViews["source.editor"].value as? String
        XCTAssertTrue(source?.contains("# Calendar notes updated") == true)
        tap(app.buttons["editor.save"])
        XCTAssertTrue(app.staticTexts["Calendar notes updated"].waitForExistence(timeout: 10))
        capture("Saved page", app)
    }
}
#endif
