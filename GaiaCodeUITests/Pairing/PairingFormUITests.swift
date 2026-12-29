import XCTest

@MainActor
final class PairingFormUITests: XCTestCase {
    private func endpoint(host: String) -> String { "https://\(host)/api/v1" }

    func testWelcomeOffersPairingAndLocalReview() {
        let app = XCUIApplication()
        app.launch()
        checkWelcome(app, name: "Welcome")
    }

    #if os(iOS)
    func testWelcomeWithLargeText() {
        let app = XCUIApplication()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        checkWelcome(app, name: "Welcome large text")
    }
    #endif

    private func checkWelcome(_ app: XCUIApplication, name: String) {
        continueAfterFailure = false
        let pair = app.buttons["Pair with GAIA"].firstMatch
        let offline = app.buttons["Open offline review"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 12))
        XCTAssertTrue(offline.exists)
        XCTAssertTrue(app.staticTexts["GAIA Code"].firstMatch.exists)
        #if os(iOS)
        if !offline.isHittable { app.swipeUp() }
        XCTAssertGreaterThanOrEqual(offline.frame.height, 44)
        XCTAssertGreaterThanOrEqual(pair.frame.height, 44)
        #endif
        XCTAssertTrue(offline.isHittable)
        XCTAssertTrue(pair.isHittable)
        XCTAssertLessThanOrEqual(pair.frame.maxY, offline.frame.minY)
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testServerExampleOnlyAppearsAsPlaceholder() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let pair = app.buttons["Pair with GAIA"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 12))
        #if os(macOS)
        pair.click()
        #else
        pair.tap()
        #endif

        let field = app.textFields["GAIA server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        let example = endpoint(host: "gaia.example.com")
        let input = endpoint(host: "qa.invalid")
        capture(app, "Empty")
        XCTAssertEqual(field.placeholderValue, example)
        #if os(macOS)
        field.click()
        #else
        field.tap()
        #endif
        field.typeText(input)
        XCTAssertEqual(field.value as? String, input)
        capture(app, "Populated")
        XCTAssertFalse(app.links[example].exists)
        XCTAssertFalse(app.staticTexts[example].exists)
        XCTAssertFalse(app.buttons["Connect"].isEnabled)

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: input.count))
        // An empty field may report nil, an empty string or the prompt as
        // its accessibility value, depending on the OS and connected keyboard.
        let cleared = field.value as? String ?? ""
        XCTAssertTrue(cleared.isEmpty || cleared == example)
        XCTAssertEqual(field.placeholderValue, example)
        XCTAssertFalse(app.links[example].exists)
        XCTAssertFalse(app.staticTexts[example].exists)
        capture(app, "Cleared")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        let shot = XCTAttachment(screenshot: app.sheets.firstMatch.screenshot())
        #else
        let shot = XCTAttachment(screenshot: app.screenshot())
        #endif
        shot.name = "Pairing " + name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
