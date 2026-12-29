#if os(iOS)
import XCTest

/// Native interactions with DocumentsProtocol’s synthetic Calendar browser.
/// These exercise the client against fixture receipts, never a real guest.
@MainActor
final class BrowserPreviewUITests: XCTestCase {
    private var tablet: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func open(_ path: String, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-browser"] + extra
        app.launchEnvironment["GAIA_EDITOR_TEST_SCOPE"] = UUID().uuidString
        XCUIDevice.shared.orientation = tablet ? .landscapeLeft : .portrait
        app.launch()
        tap(app.buttons["Files"])
        tap(app.buttons[path])
        XCTAssertTrue(app.buttons["document.edit"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["tabs.browser"].exists)
        return app
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        element.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func frame(_ text: String, in app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let canvas = app.descendants(matching: .any).matching(identifier: "browser.preview")
            .matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 12), file: file, line: line)
        XCTAssertTrue(app.buttons["browser.enter"].wait(for: \.isEnabled, toEqual: true, timeout: 8),
                      file: file, line: line)
        return canvas
    }

    private func run(_ app: XCUIApplication, expecting text: String = "Calendar · Counter 0") {
        tap(app.buttons["browser.run"])
        frame(text, in: app)
        XCTAssertTrue(app.buttons["tabs.browser"].isSelected)
    }

    private func option(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["browser.options"])
        tap(app.buttons[name])
    }

    private func insert(_ text: String, in app: XCUIApplication) {
        let field = app.textFields["browser.text"]
        tap(field)
        field.typeText(text)
        tap(app.buttons["browser.insert"])
        frame("Text \(text)", in: app)
        capture("Calendar · focused field")
        tap(app.buttons["browser.enter"])
        frame("Text \(text) · Enter", in: app)
        tap(app.buttons["Dismiss keyboard"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
    }

    private func stop(_ app: XCUIApplication) {
        tap(app.buttons["browser.stop"])
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == 'Stop browser' AND identifier != 'browser.stop'"
        )).firstMatch
        tap(confirm)
        XCTAssertTrue(app.buttons["tabs.browser"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["browser.run"].waitForExistence(timeout: 10))
    }

    func testStaticHTMLThenInputRotationAndSourceReturn() throws {
        let app = open("index.html")
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Layout report"].waitForExistence(timeout: 12))
        capture("Calendar · static reader")
        run(app)
        tap(app.buttons["browser.capture"])
        tap(frame("Counter 0", in: app))
        frame("Counter 1", in: app)
        insert("Café", in: app)
        let retained = "Counter 1 · Text Café · Enter"
        let initial = try XCTUnwrap(frame(retained, in: app).value as? String)
        capture("Calendar · interactive browser")

        XCUIDevice.shared.orientation = tablet ? .portrait : .landscapeLeft
        let resized = app.descendants(matching: .any).matching(identifier: "browser.preview")
            .matching(NSPredicate(format: "value CONTAINS %@ AND value != %@", retained, initial)).firstMatch
        XCTAssertTrue(resized.waitForExistence(timeout: 12))
        capture("Calendar · resized viewport")
        if !tablet {
            let toggle = app.buttons["browser.workspace"]
            XCTAssertFalse(app.buttons["tabs.browser"].exists)
            tap(toggle)
            XCTAssertTrue(app.buttons["tabs.browser"].waitForExistence(timeout: 6))
            tap(toggle)
            XCTAssertTrue(app.buttons["tabs.browser"].waitForNonExistence(timeout: 6))
            frame(retained, in: app)
        }
        XCUIDevice.shared.orientation = tablet ? .landscapeLeft : .portrait
        option("View source", in: app)
        let source = app.staticTexts["document.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue(source.label.contains("<title>Layout report</title>"))
        tap(app.buttons["tabs.browser"])
        frame(retained, in: app)
        stop(app)
        run(app)
        stop(app)
    }

    func testScriptOnlyEntryAndNavigation() {
        let app = open("launch.html")
        XCTAssertTrue(app.staticTexts["This page needs JavaScript"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("Calendar · JavaScript entry")
        tap(app.buttons["View source"])
        let source = app.staticTexts["document.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertTrue(source.label.contains("App.tsx"))
        run(app)
        tap(app.buttons["Send key"])
        tap(app.buttons["Tab"])
        frame(" · Tab · ", in: app).swipeUp()
        frame(" · Scroll · ", in: app)
        for (label, event) in [("Back", "Back"), ("Forward", "Forward"), ("Reload page", "Reload")] {
            // Compact layouts move navigation into Browser options.
            if app.buttons["Forward"].isHittable { tap(app.buttons[label]) }
            else { option(label, in: app) }
            frame(" · \(event) · ", in: app)
        }
        option("Page text", in: app)
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Counter 0'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue(text.label.contains("Reload"))
        capture("Calendar · accessible page text")
        tap(app.buttons["Done"])
        frame(" · Reload · ", in: app)
        stop(app)
    }

    func testSharedTerminalReattachesAndAcceptsInputAfterStopping() {
        let app = open("App.tsx", extra: ["--fixture-shared-terminal"])
        run(app)
        tap(frame("Counter 0", in: app))
        frame("Counter 1", in: app)
        option("Detach", in: app)
        XCTAssertTrue(app.buttons["tabs.browser"].waitForNonExistence(timeout: 8))
        run(app, expecting: "Counter 1")
        capture("Calendar · reattached browser")
        stop(app)
        tap(app.buttons["Terminal"])
        let line = app.textFields["Enter a line"]
        tap(line)
        line.typeText("echo sample")
        let pending = app.textFields.matching(NSPredicate(format: "value == 'echo sample'")).firstMatch
        XCTAssertTrue(pending.exists)
        tap(app.buttons["Send"])
        XCTAssertTrue(pending.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["End terminal"].exists)
        tap(app.buttons["Detach"])
    }

    func testUnsentEditsCannotLaunchFromReader() {
        let app = open("App.tsx")
        tap(app.buttons["document.edit"])
        let editor = app.textViews["source.editor"]
        tap(editor)
        editor.typeText("draft")
        tap(app.buttons["Return to reader"])
        let run = app.buttons["browser.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 8))
        XCTAssertFalse(run.isEnabled)
        XCTAssertFalse(app.buttons["tabs.browser"].exists)
        XCTAssertTrue(app.staticTexts["document.source"].label.contains("draft"))
        capture("Calendar · unsaved source")
        tap(app.buttons["tabs.close.App.tsx"])
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["tabs.select.App.tsx"].waitForNonExistence(timeout: 8))
    }

    func testVisibleBrowserAfter315SecondsWithoutLive() async throws {
        // Pass TEST_RUNNER_GAIA_IDLE_TEST=1 to xcodebuild for the extended fixture run.
        guard ProcessInfo.processInfo.environment["GAIA_IDLE_TEST"] == "1" else {
            throw XCTSkip("Opt in with TEST_RUNNER_GAIA_IDLE_TEST=1 for the 315-second browser check.")
        }
        executionTimeAllowance = 480
        let app = open("index.html")
        run(app)
        tap(frame("Counter 0", in: app))
        frame("Counter 1", in: app)
        insert("Idle check", in: app)
        let live = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '· Live'")).firstMatch
        XCTAssertFalse(live.exists)
        try await Task.sleep(for: .seconds(315))
        XCTAssertEqual(app.state, .runningForeground)
        tap(frame("Counter 1 · Text Idle check · Enter", in: app))
        frame("Counter 2 · Text Idle check", in: app)
        capture("Calendar · after 315 seconds")
        stop(app)
    }
}
#endif
