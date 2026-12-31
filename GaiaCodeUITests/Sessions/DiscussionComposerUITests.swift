#if os(iOS)
import XCTest

/// The full workspace fixture uses the same navigation hierarchy as a paired window.
@MainActor
final class DiscussionComposerUITests: XCTestCase {
    private var tablet: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func tap(_ item: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 8), file: file, line: line)
        XCTAssertTrue(item.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        item.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Composer · " + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func calendar(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Keep meeting dates in local time'")).firstMatch
    }

    private func open(large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-slow-answer"]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        XCUIDevice.shared.orientation = tablet ? .landscapeLeft : .portrait
        app.launch()
        tap(calendar(app))
        if large { tap(app.buttons["Session pane"]) }
        tap(app.buttons["Discuss"])
        XCTAssertTrue(app.buttons["discussion.refresh"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        return app
    }

    func testSessionNavigationAndDraft() {
        let app = open()
        let field = app.descendants(matching: .any)["session.question"].firstMatch
        let send = app.buttons["discussion.send"]
        XCTAssertFalse(send.isEnabled)
        capture("Discussion")
        if tablet {
            tap(app.buttons["discussion.file.index.html"])
            XCTAssertTrue(app.buttons["tabs.select.index.html"].waitForExistence(timeout: 10))
            capture("Workspace")
        }
        tap(field)
        field.typeText("Check the calendar.\nWhat changed on Friday?")
        XCTAssertTrue(send.isEnabled)
        capture("Writing")
        if !tablet {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue((field.value as? String)?.contains("Friday?") == true)
            capture("Landscape")
            tap(app.buttons["discussion.dismiss"])
            XCUIDevice.shared.orientation = .portrait
        } else {
            tap(app.buttons["discussion.dismiss"])
        }
        if tablet {
            tap(app.buttons["sessions.sidebar"])
            XCTAssertTrue(calendar(app).waitForNonExistence(timeout: 8))
            capture("Sidebar hidden")
            tap(app.buttons["sessions.sidebar"])
            XCTAssertTrue(calendar(app).wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(app.buttons["tabs.select.index.html"].exists)
            capture("Sidebar restored")
        }
        tap(app.buttons["Activity"])
        tap(app.buttons["Discuss"])
        XCTAssertTrue((field.value as? String)?.contains("Friday?") == true)
        tap(app.buttons["discussion.expand"])
        let editor = app.textViews["discussion.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertTrue((editor.value as? String)?.contains("Friday?") == true)
        capture("Expanded")
        tap(app.buttons["discussion.collapse"])
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue((field.value as? String)?.contains("Friday?") == true)
        if !tablet {
            tap(app.navigationBars.firstMatch.buttons.firstMatch)
            XCTAssertTrue(calendar(app).waitForExistence(timeout: 8))
        }
    }

    func testAskAndRefresh() {
        let app = open()
        let field = app.descendants(matching: .any)["session.question"].firstMatch
        let send = app.buttons["discussion.send"]
        tap(field)
        field.typeText("  ")
        XCTAssertFalse(send.isEnabled)
        field.typeText("Did the tests pass?")
        tap(send)
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: false, timeout: 3))
        XCTAssertTrue(field.isEnabled)
        XCTAssertFalse((field.value as? String)?.contains("Did the tests pass?") == true)
        capture("Sending")
        field.typeText("Which tests ran?")
        let reply = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Calendar checks passed'"))
        XCTAssertTrue(reply.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        XCTAssertEqual(field.value as? String, "Which tests ran?")
        if app.buttons["discussion.dismiss"].exists { tap(app.buttons["discussion.dismiss"]) }
        tap(app.buttons["discussion.refresh"])
        XCTAssertTrue(app.buttons["discussion.refresh"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertEqual(reply.count, 1)
        XCTAssertEqual(field.value as? String, "Which tests ran?")
        capture("Answer")
    }

    func testLargeType() {
        let app = open(large: true)
        let field = app.descendants(matching: .any)["session.question"].firstMatch
        tap(field)
        field.typeText("Any issues?")
        XCTAssertTrue(app.buttons["discussion.send"].isHittable)
        capture("Large text")
        tap(app.buttons["discussion.dismiss"])
        tap(app.buttons["discussion.expand"])
        XCTAssertTrue(app.textViews["discussion.editor"].waitForExistence(timeout: 8))
        tap(app.buttons["discussion.editor.send"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Calendar checks passed'"))
            .firstMatch.waitForExistence(timeout: 12))
    }
}
#endif

#if os(macOS)
import XCTest

@MainActor
final class MacDiscussionUITests: XCTestCase {
    func testPairedSessionLinkOpensTheAuthorizedTaskOnMac() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-related", "--fixture-turns"]
        app.launch()
        XCTAssertTrue(app.buttons["Open shared session"].firstMatch.waitForExistence(timeout: 10))
        app.open(try XCTUnwrap(URL(string: "gaia-code://session/widget")))
        let response = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'The agenda now updates.'")).firstMatch
        XCTAssertTrue(response.waitForExistence(timeout: 10))
        capture(app, "Authorized session")
    }

    func testChatConnectsToTheChosenRepositoryOnMac() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-chat", "--fixture-create"]
        app.launch()
        let field = app.descendants(matching: .any)["code.prompt"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        capture(app, "New chat")
        field.click()
        app.typeText("Plan calendar work")
        app.typeKey(.return, modifierFlags: .command)
        let choose = app.buttons["code.chat.attach"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        capture(app, "Choose a repository when ready")
        choose.click()
        let suggestion = app.buttons["code.repository.suggestion"].firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 8))
        suggestion.click()
        field.click()
        app.typeText("Use the local calendar day.")
        capture(app, "Confirm repository")
        app.typeKey(.return, modifierFlags: .command)
        let response = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Grouped meetings by local day'")).firstMatch
        XCTAssertTrue(response.waitForExistence(timeout: 10))
        XCTAssertFalse(choose.exists)
        capture(app, "Attached and ready")
    }

    func testSettingsIsAStandaloneSidebarControl() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace"]
        app.launch()
        let gear = app.buttons["code.settings"].firstMatch
        XCTAssertTrue(gear.wait(for: \.isHittable, toEqual: true, timeout: 12))
        capture(app, "Mac sidebar settings")
        if #available(macOS 26, *) {
            // AX reports each toolbar item's entire hit area, including
            // vertical padding around the circular glass background.
            let sidebar = app.buttons["Hide Sidebar"].firstMatch
            XCTAssertTrue(sidebar.exists)
            XCTAssertEqual(gear.frame.width, sidebar.frame.width, accuracy: 1)
            XCTAssertEqual(gear.frame.height, sidebar.frame.height, accuracy: 1)
            XCTAssertEqual(gear.frame.midY, sidebar.frame.midY, accuracy: 1)
            XCTAssertLessThanOrEqual(gear.frame.maxX, sidebar.frame.minX)
        }
        gear.click()
        let done = app.buttons["voice.settings.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        capture(app, "Mac settings")
        done.click()
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))
    }

    func testSidebarShortcutAndAccessibilityAfterReply() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-slow-answer"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Keep meeting dates in local time'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.click()
        let discuss = app.radioButtons["Discuss"]
        XCTAssertTrue(discuss.waitForExistence(timeout: 8))
        XCTAssertTrue(discuss.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        discuss.click()
        let field = app.textViews["session.question"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["discussion.refresh"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        capture(app, "Mac workspace")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        app.typeText("Check the day view.")
        app.typeKey(.return, modifierFlags: [])
        app.typeText("Any issues?")
        XCTAssertEqual(field.value as? String, "Check the day view.\nAny issues?")
        let send = app.buttons["discussion.send"]
        XCTAssertTrue(send.isEnabled)
        capture(app, "Mac draft")
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: false, timeout: 4))
        let answer = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Calendar checks passed'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        XCTAssertFalse(send.isEnabled)
        app.typeText("Follow up")
        XCTAssertEqual(field.value as? String, "Follow up")
        XCTAssertTrue(send.isEnabled)
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        capture(app, "Mac answer")
        app.typeKey("0", modifierFlags: .command)
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(answer.exists)
        let expand = app.buttons["discussion.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
        expand.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let editor = app.textViews["discussion.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        XCTAssertEqual(editor.value as? String, "Follow up")
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText(" from the editor")
        let collapse = app.buttons["discussion.collapse"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 6))
        capture(app, "Mac expanded")
        collapse.click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
        XCTAssertEqual(field.value as? String, "Follow up from the editor")
        capture(app, "Mac restored")
    }

    private func capture(_ app: XCUIApplication, _ title: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "Composer · " + title
        shot.lifetime = .keepAlways
        add(shot)
    }
}
#endif
