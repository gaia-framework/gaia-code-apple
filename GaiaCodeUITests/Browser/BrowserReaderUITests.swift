#if os(iOS)
import XCTest

@MainActor
final class BrowserReaderUITests: XCTestCase {
    private func open(_ path: String, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-browser"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launchEnvironment["GAIA_EDITOR_TEST_SCOPE"] = UUID().uuidString
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        app.launch()
        tap(app.buttons["Files"])
        tap(app.buttons[path])
        return app
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        element.tap()
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testLocalMarkdownLinkOpensStaticHTMLWithoutLaunchingBrowser() {
        let app = open("README.md")
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 10))
        let link = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Open layout report'")).firstMatch
        XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 8))
        capture("Calendar · Markdown with local HTML link")
        // SwiftUI may expose a standalone attributed link as a full-width text row.
        link.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 24, dy: 0)).tap()
        let selected = app.buttons["tabs.select.index.html"]
        XCTAssertTrue(selected.wait(for: \.isSelected, toEqual: true, timeout: 10))
        XCTAssertTrue(app.webViews.firstMatch.staticTexts["Layout report"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["tabs.browser"].exists)
        XCTAssertTrue(app.buttons["browser.run"].isEnabled)
        capture("Calendar · local link opened in static reader")
        tap(app.buttons["tabs.close.index.html"])
        XCTAssertTrue(app.buttons["tabs.select.README.md"].wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertTrue(app.staticTexts["Calendar notes"].waitForExistence(timeout: 10))
    }

    func testJavaScriptEntryAtAccessibilityLarge() {
        let app = open("launch.html", largeText: true)
        XCTAssertTrue(app.staticTexts["This page needs JavaScript"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["tabs.browser"].exists)
        capture("Calendar · large text script-only reader")
        let run = app.buttons["browser.run"]
        let reader = app.scrollViews.containing(.button, identifier: "browser.run").firstMatch
        for _ in 0..<3 where !run.isHittable && reader.exists { reader.swipeUp() }
        tap(run)
        let preview = app.descendants(matching: .any).matching(identifier: "browser.preview")
            .matching(NSPredicate(format: "value CONTAINS 'Calendar · Counter 0'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["browser.enter"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertTrue(app.buttons["browser.stop"].isHittable)
        capture("Calendar · large text interactive browser")
        tap(app.buttons["browser.stop"])
        tap(app.buttons.matching(NSPredicate(
            format: "label == 'Stop browser' AND identifier != 'browser.stop'"
        )).firstMatch)
        XCTAssertTrue(app.buttons["tabs.browser"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["This page needs JavaScript"].waitForExistence(timeout: 10))
        XCTAssertTrue(run.waitForExistence(timeout: 8))
    }
}
#endif
