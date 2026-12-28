#if os(iOS)
import XCTest

@MainActor
final class InspectorHistoryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ fixture: String) {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-effort", fixture]
        app.launch()
        XCTAssertTrue(app.buttons["turn.send"].waitForExistence(timeout: 16))
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 7), file: file, line: line)
        element.tap()
    }

    private func choose(_ name: String) {
        tap("tabs.open")
        let choice = app.buttons["tabs.add.\(name)"]
        if choice.waitForExistence(timeout: 1) {
            choice.tap()
        } else {
            app.buttons[name].firstMatch.tap()
        }
    }

    func testBrowserCapturesAreOptionalAndCollapsed() {
        launch("--fixture-browser-captures")
        let image = app.images["history.browserCapture.image"]
        XCTAssertFalse(image.exists)
        tap("history.browserCaptures")
        XCTAssertTrue(image.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Workspace preview"].exists)
        XCTAssertTrue(app.staticTexts["Revision 123456789abc"].exists)
        XCTAssertTrue(app.staticTexts["Capture unavailable"].waitForExistence(timeout: 4))
        tap("history.browserCaptures")
        XCTAssertTrue(image.waitForNonExistence(timeout: 4))
        launch("--fixture-browser")
        XCTAssertFalse(app.descendants(matching: .any)["history.browserCaptures"].exists)
    }

    func testInspectorToolAndDocumentTabs() {
        launch("--fixture-browser")
        let split = app.buttons["Show changes alongside"]
        if split.exists { split.tap() }
        else { app.segmentedControls.buttons["Changes"].firstMatch.tap() }
        tap("tabs.open")
        XCTAssertTrue(app.buttons["Checks"].firstMatch.waitForExistence(timeout: 4))
        capture("Tabs")
        app.buttons["Checks"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tabs.select.Checks"].waitForExistence(timeout: 5))
        capture("Checks")
        choose("Files")
        XCTAssertTrue(app.buttons["README.md"].waitForExistence(timeout: 6))
        app.buttons["README.md"].tap()
        let document = app.buttons["tabs.select.README.md"]
        XCTAssertTrue(document.wait(for: \.isSelected, toEqual: true, timeout: 8))
        let content = app.buttons["Edit"].firstMatch
        if content.waitForExistence(timeout: 2) {
            XCTAssertLessThan(content.frame.minY - document.frame.maxY, 80)
        }
        capture("Document")
        choose("Side chat")
        XCTAssertTrue(app.buttons["tabs.select.Side chat"].waitForExistence(timeout: 6))
        capture("Discussion")
        choose("Terminal")
        XCTAssertTrue(app.buttons["Detach"].waitForExistence(timeout: 5))
        capture("Terminal")
        tap("tabs.close.Terminal")
        XCTAssertTrue(app.buttons["tabs.select.Side chat"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        tap("tabs.close.Side chat")
        choose("Checks")
        XCTAssertEqual(app.buttons.matching(identifier: "tabs.select.Checks").count, 1)
        tap("tabs.close.Checks")
        XCTAssertFalse(app.buttons["tabs.select.Checks"].exists)
        XCTAssertTrue(document.exists)
    }

    func testHiddenTerminalReleasesKeyboardAndKeepsUnsentLine() {
        launch("--fixture-browser")
        let split = app.buttons["Show changes alongside"]
        if split.exists { split.tap() }
        else { app.segmentedControls.buttons["Changes"].firstMatch.tap() }
        choose("Terminal")
        let input = app.textFields["Enter a line"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("echo unsent")
        choose("Checks")
        XCTAssertTrue(app.buttons["tabs.select.Checks"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
        choose("Terminal")
        XCTAssertTrue(input.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(input.value as? String, "echo unsent")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testClosingSourceTabKeepsActiveBrowser() {
        launch("--fixture-browser")
        app.buttons["Files"].firstMatch.tap()
        let source = app.buttons["launch.html"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        source.tap()
        tap("browser.run")
        let preview = app.descendants(matching: .any)["browser.preview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        tap("tabs.close.launch.html")
        XCTAssertTrue(app.buttons["tabs.select.launch.html"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tabs.browser"].isSelected)
        XCTAssertTrue(preview.exists)
    }

    func testLongHistoryStartsAtLatestAndPreservesTheDraft() {
        launch("--fixture-scale")
        let last = app.staticTexts["Calendar item 100000 passed."]
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let draft = app.descendants(matching: .any)["turn.prompt"].firstMatch
        draft.tap()
        draft.typeText("My next change")
        capture("Latest")
        // The compact toolbar is itself a scroll view. Match the transcript
        // by its visible messages, including after the first page is evicted.
        let scroll = app.scrollViews.containing(
            NSPredicate(format: "label MATCHES %@", #"Calendar item [0-9]+ passed\."#)
        ).firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        // Momentum varies by device and keyboard height. Verify that at
        // least one row from the preceding page is actually on screen.
        let previous = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", #"Calendar item 999(?:[2-5][0-9]|60) passed\."#)
        )
        func earlierVisible() -> Bool {
            previous.allElementsBoundByAccessibilityElement.contains { $0.isHittable }
        }
        for _ in 0..<18 {
            if earlierVisible() { break }
            scroll.swipeDown(velocity: .fast)
        }
        capture("Boundary")
        XCTAssertTrue(earlierVisible())
        XCTAssertFalse(app.buttons["history.first"].exists)
        XCTAssertFalse(app.buttons["history.older"].exists)
        XCTAssertFalse(app.buttons["Go to latest"].exists)
        capture("Earlier")
        for _ in 0..<18 {
            if last.isHittable { break }
            scroll.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(draft.value as? String, "My next change")
        capture("Returned")
    }
}
#endif
