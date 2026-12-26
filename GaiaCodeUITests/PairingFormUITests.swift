import XCTest

@MainActor
final class PairingFormUITests: XCTestCase {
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
        let example = "https://gaia.example.com/api/v1"
        let input = "https://qa.invalid/api/v1"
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
        #if os(macOS)
        XCTAssertEqual(field.value as? String, "")
        #else
        XCTAssertEqual(field.value as? String, example)
        #endif
        XCTAssertEqual(field.placeholderValue, example)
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
