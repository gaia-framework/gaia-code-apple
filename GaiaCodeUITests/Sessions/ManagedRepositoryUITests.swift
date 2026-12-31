import XCTest

@MainActor
final class ManagedRepositoryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ flags: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-import"] + flags
        app.launch()
    }

    private func press(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10), file: file, line: line)
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    private func capture(_ name: String) {
        #if os(macOS)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #else
        let attachment = XCTAttachment(screenshot: app.screenshot())
        #endif
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testImportAndChooseWithoutStartingWork() {
        open(["--fixture-create"])
        let manage = app.buttons["code.repositories"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 10))
        capture("Empty picker")
        press(manage)
        let add = app.buttons["code.repositories.add.1"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["code.repositories.reload"].firstMatch.exists)
        capture("Available repositories")
        press(add)
        let confirm = app.buttons["Import"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Confirm import")
        press(confirm)
        let choose = app.buttons["code.repositories.choose.1"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        capture("Imported repository")
        press(choose)
        #if os(macOS)
        let host = app.staticTexts["Managed Docker"].firstMatch
        #else
        let host = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Managed Docker'")).firstMatch
        #endif
        XCTAssertTrue(host.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Send"].firstMatch.isEnabled)
        capture("Selected repository")
    }

    func testImportWithoutChoosingKeepsNewSessionInChat() {
        open(["--fixture-create", "--fixture-chat"])
        press(app.buttons["code.repositories"].firstMatch)
        press(app.buttons["code.repositories.add.1"].firstMatch)
        press(app.buttons["Import"].firstMatch)
        XCTAssertTrue(app.buttons["code.repositories.choose.1"].firstMatch.waitForExistence(timeout: 10))
        press(app.buttons["code.repositories.done"].firstMatch)
        let chat = app.staticTexts[
            "Ask a question without giving access to files or commands. You can choose a repository later."
        ].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Managed Docker"].exists)
    }

    func testRefreshAndRemoveFromSettings() {
        open(["--fixture-workspace"])
        press(app.buttons["code.settings"].firstMatch)
        press(app.buttons["code.repositories"].firstMatch)
        let add = app.buttons["code.repositories.add.1"].firstMatch
        press(add)
        press(app.buttons["Import"].firstMatch)
        selectAction("Refresh")
        press(app.buttons["Refresh"].firstMatch)
        XCTAssertTrue(app.staticTexts["bf4a821cbf"].firstMatch.waitForExistence(timeout: 10))
        capture("Refreshed source")
        selectAction("Remove")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture("Remove warning")
        press(cancel)
        selectAction("Remove")
        press(app.buttons["Remove"].firstMatch)
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        capture("Removed source")
    }

    private func selectAction(_ title: String) {
        let menu = app.descendants(matching: .any)["code.repositories.actions.1"].firstMatch
        press(menu)
        #if os(macOS)
        press(app.menuItems[title].firstMatch)
        #else
        press(app.buttons[title].firstMatch)
        #endif
    }

    func testDisconnectedAccountOffersAssistantConnection() {
        open(["--fixture-create", "--fixture-no-github"])
        press(app.buttons["code.repositories"].firstMatch)
        let connection = app.descendants(matching: .any)["code.repositories.connection"].firstMatch
        XCTAssertTrue(connection.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["code.repositories.add.1"].exists)
        capture("Connect GitHub")
    }
}
