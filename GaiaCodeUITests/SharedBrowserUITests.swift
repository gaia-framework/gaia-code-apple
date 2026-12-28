import XCTest

@MainActor
final class SharedBrowserUITests: XCTestCase {
    private let app = XCUIApplication()

    private func press(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        #if os(iOS)
        element.tap()
        #else
        element.click()
        #endif
    }

    private func control(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "sharedBrowser." + id).firstMatch
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testRunningTaskKeepsChromeAvailableAndExplainsBackgroundSharing() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-shared-browser", "--fixture-running"]
        app.launch()
        press(control("open"))
        XCTAssertTrue(control("target.files").waitForExistence(timeout: 8))
        XCTAssertFalse(control("target.files").isEnabled)
        XCTAssertTrue(control("target.site").isEnabled)
        press(control("target.chrome"))
        XCTAssertTrue(control("backgroundSharing").waitForExistence(timeout: 8))
        capture("Chrome background sharing")
        press(control("start"))
        press(control("tab.two"))
        XCTAssertTrue(control("tab.two").wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertFalse(control("newTab").exists)
        XCTAssertFalse(control("closeTab.one").exists)
        XCTAssertFalse(control("closeTab.two").exists)
        capture("Shared Chrome tabs")
        press(control("release"))
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        let explanation = app.alerts.firstMatch.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'minimized' AND label CONTAINS '2 selected Chrome tabs'")
        )
        XCTAssertTrue(explanation.firstMatch.waitForExistence(timeout: 8))
        capture("Chrome consent")
        press(app.alerts.firstMatch.buttons["Cancel"])
        press(control("stop"))
        press(app.alerts.firstMatch.buttons["Stop"])
        XCTAssertTrue(control("start").waitForExistence(timeout: 8))
    }

    func testSharedBrowserAndControlHandoff() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-shared-browser"]
        app.launch()
        press(control("open"))
        XCTAssertTrue(control("target.site").waitForExistence(timeout: 8))
        capture("Browser destinations")
        press(control("start"))
        let frame = control("frame")
        XCTAssertTrue(frame.waitForExistence(timeout: 8))
        capture("Task browser")
        #if os(iOS)
        frame.pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(control("resetZoom").waitForExistence(timeout: 8))
        capture("Local zoom")
        press(control("resetZoom"))
        #endif
        press(frame)
        press(control("release"))
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
        capture("Sharing permission")
        press(app.alerts.firstMatch.buttons["Give control"])
        XCTAssertTrue(control("takeover").waitForExistence(timeout: 8))
        XCTAssertFalse(control("text").exists)
        capture("Agent control")
        press(control("takeover"))
        XCTAssertTrue(control("text").waitForExistence(timeout: 8))
        press(control("newTab"))
        press(control("go"))
        XCTAssertTrue(control("tab.two").waitForExistence(timeout: 8))
        capture("Browser tabs")
        press(control("tab.one"))
        XCTAssertTrue(control("tab.one").wait(for: \.isSelected, toEqual: true, timeout: 8))
        press(control("closeTab.two"))
        XCTAssertTrue(control("tab.two").waitForNonExistence(timeout: 8))
        press(control("options"))
        #if os(iOS)
        press(app.buttons["Activity"].firstMatch)
        #else
        press(app.menuItems["Activity"].firstMatch)
        #endif
        XCTAssertTrue(app.staticTexts["Clicked the page"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Took control"].firstMatch.exists)
        capture("Browser activity")
        press(control("done"))
        press(control("stop"))
        press(app.alerts.firstMatch.buttons["Stop"])
        XCTAssertTrue(control("start").waitForExistence(timeout: 8))
        XCTAssertFalse(frame.exists)
    }
}
