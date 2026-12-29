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
        if app.state != .runningForeground { app.activate() }
        // XCTest can try to scroll an already visible destination behind
        // the pinned controls. Click inside its visible window bounds.
        if element.identifier.hasPrefix("sharedBrowser.target.") || element.identifier == "sharedBrowser.refresh" {
            let window = app.windows.firstMatch
            let bounds = window.frame
            let point = CGPoint(x: element.frame.midX, y: element.frame.midY)
            guard bounds.contains(point) else { return XCTFail("Offscreen control", file: file, line: line) }
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: point.x - bounds.minX, dy: point.y - bounds.minY)).click()
            return
        }
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 8), file: file, line: line)
        element.click()
        #endif
    }

    private func control(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "sharedBrowser." + id).firstMatch
    }

    private var confirmation: XCUIElement {
        #if os(macOS)
        app.sheets.firstMatch
        #else
        app.alerts.firstMatch
        #endif
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testSetupFromEmptyBrowserListDiscoversWithoutSharing() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-shared-browser",
                               "--fixture-awaiting-browser"]
        app.launch()
        press(control("open"))
        XCTAssertTrue(control("chromeSetup").waitForExistence(timeout: 8))
        XCTAssertTrue(control("refresh").exists)
        XCTAssertFalse(control("target.chrome").exists)
        XCTAssertFalse(control("start").exists)
        capture("No browsers")
        press(control("chromeSetup"))
        press(control("refreshBrowsers"))
        XCTAssertTrue(control("target.chrome").waitForExistence(timeout: 8))
        XCTAssertFalse(control("frame").exists)
    }

    func testChromeSetupRefreshOnlyDiscoversDestinations() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-shared-browser"]
        app.launch()
        press(control("open"))
        press(control("chromeSetup"))
        XCTAssertTrue(control("refreshBrowsers").waitForExistence(timeout: 8))
        XCTAssertNotEqual(control("chromeInstall").exists, control("extensionFolder").exists,
                          "Offer exactly one installation path")
        capture("Chrome extension")
        #if os(iOS)
        let install = control("chromeInstall")
        if install.exists {
            press(install)
            XCTAssertTrue(install.wait(for: \.label, toEqual: "Link copied", timeout: 4))
            capture("Copied Chrome Store link")
        }
        #endif
        press(control("refreshBrowsers"))
        XCTAssertTrue(control("target.chrome").waitForExistence(timeout: 8))
        XCTAssertFalse(control("frame").exists)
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
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        let explanation = confirmation.staticTexts.matching(
            NSPredicate(format: "(label CONTAINS 'minimized' AND label CONTAINS '2 selected Chrome tabs') "
                        + "OR (value CONTAINS 'minimized' AND value CONTAINS '2 selected Chrome tabs')")
        )
        XCTAssertTrue(explanation.firstMatch.waitForExistence(timeout: 8))
        capture("Chrome consent")
        press(confirmation.buttons["Give control"])
        XCTAssertTrue(control("takeover").waitForExistence(timeout: 8))
        XCTAssertFalse(control("tab.one").isEnabled)
        capture("Chrome agent tab")
        press(control("takeover"))
        press(control("stop"))
        press(confirmation.buttons["Stop"])
        XCTAssertTrue(control("start").waitForExistence(timeout: 8))
        XCTAssertFalse(control("target.chrome").exists)
        capture("Chrome stopped")
        press(control("refresh"))
        XCTAssertTrue(control("target.chrome").waitForExistence(timeout: 8))
        XCTAssertFalse(control("frame").exists)
        XCTAssertFalse(control("target.chrome").isSelected)
    }

    func testDesktopTypingHideResumeAndReturnControl() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-shared-browser"]
        app.launch()
        press(control("open"))
        press(control("target.desktop"))
        XCTAssertTrue(control("target.desktop").wait(for: \.isSelected, toEqual: true, timeout: 8))
        press(control("start"))
        let frame = control("frame")
        XCTAssertTrue(frame.waitForExistence(timeout: 8))
        let input = control("text")
        press(input)
        input.typeText("Calendar")
        #if os(iOS)
        press(control("dismissKeyboard"))
        #endif
        XCTAssertEqual(input.value as? String, "Calendar")
        press(control("send"))
        XCTAssertTrue(control("send").wait(for: \.isEnabled, toEqual: false, timeout: 8))
        press(control("options"))
        #if os(iOS)
        press(app.buttons["Hide view"].firstMatch)
        #else
        press(app.menuItems["Hide view"].firstMatch)
        #endif
        XCTAssertTrue(control("show").waitForExistence(timeout: 8))
        XCTAssertFalse(frame.exists)
        capture("Desktop hidden")
        press(control("show"))
        XCTAssertTrue(frame.waitForExistence(timeout: 8))
        capture("Desktop resumed")
        press(control("stop"))
        press(confirmation.buttons["Return control"])
        XCTAssertTrue(control("start").waitForExistence(timeout: 8))
        XCTAssertFalse(frame.exists)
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
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        capture("Sharing permission")
        press(confirmation.buttons["Give control"])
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
        press(confirmation.buttons["Stop"])
        XCTAssertTrue(control("start").waitForExistence(timeout: 8))
        XCTAssertFalse(frame.exists)
    }
}
