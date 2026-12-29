#if os(iOS)
import XCTest

@MainActor
final class MultiFileUITests: XCTestCase {
    private let alpha = "Alpha.txt"
    private let beta = "Beta.txt"
    private let first = "First buffer\nLine two"
    private let second = "Second buffer"

    private func launch(changedSibling: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-multifile"]
        if changedSibling { app.launchArguments.append("--fixture-changed-sibling") }
        // Keep this test's encrypted drafts in their own scope across relaunches.
        app.launchEnvironment["GAIA_EDITOR_TEST_SCOPE"] = UUID().uuidString
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        app.launch()
        return app
    }

    private func relaunch(_ app: XCUIApplication) {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 8))
        app.launch()
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 12), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        element.tap()
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func open(_ path: String, in app: XCUIApplication, initial: Bool = false, search: Bool = false) {
        if initial {
            tap(app.buttons["Files"])
        } else {
            tap(app.buttons["tabs.open"])
            tap(app.buttons["tabs.add.Files"])
        }
        if search {
            let query = app.textFields["code.files.search"]
            XCTAssertTrue(query.waitForExistence(timeout: 8))
            if app.buttons["Clear search"].exists { tap(app.buttons["Clear search"]) }
            tap(query)
            query.typeText(path)
        }
        tap(app.buttons[path])
        XCTAssertTrue(app.buttons["tabs.select.\(path)"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["document.edit"].waitForExistence(timeout: 10))
    }

    private func expectProtected(_ value: String, in app: XCUIApplication) {
        let editor = app.textViews.matching(identifier: "source.editor")
            .matching(NSPredicate(format: "value == %@", value)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12))
        XCTAssertTrue(app.descendants(matching: .any)["editor.protected"].firstMatch.waitForExistence(timeout: 12))
    }

    private func type(_ text: String, in app: XCUIApplication) {
        tap(app.buttons["document.edit"])
        let editor = app.textViews["source.editor"]
        tap(editor)
        editor.typeText(text)
        expectProtected(text, in: app)
    }

    private func select(_ path: String, from previous: String, in app: XCUIApplication) {
        let target = app.buttons["tabs.select.\(path)"]
        if !target.isHittable {
            let current = app.buttons["tabs.select.\(previous)"]
            if path == alpha { current.swipeRight() } else { current.swipeLeft() }
        }
        tap(target)
    }

    private func editBoth(in app: XCUIApplication) {
        open(alpha, in: app, initial: true)
        type(first, in: app)
        open(beta, in: app)
        type(second, in: app)
        select(alpha, from: beta, in: app)
        expectProtected(first, in: app)
    }

    func testFileOptionsOfferCopyPath() {
        let app = launch()
        open(alpha, in: app, initial: true)
        tap(app.buttons["File options"])

        XCTAssertTrue(app.buttons["Copy path"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Copy contents"].exists)
        capture("CopyPath")
    }

    func testSwitchRestoreAndDiscardOneDraft() {
        let app = launch()
        editBoth(in: app)
        capture("Two protected edits")
        relaunch(app)
        open(beta, in: app, initial: true)
        tap(app.buttons["document.edit"])
        expectProtected(second, in: app)
        open(alpha, in: app)
        tap(app.buttons["document.edit"])
        expectProtected(first, in: app)
        capture("Reopened Alpha and Beta")
        tap(app.buttons["tabs.close.\(alpha)"])
        XCTAssertTrue(app.buttons["Keep Draft"].waitForExistence(timeout: 8))
        capture("Close edited Alpha")
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["tabs.select.\(alpha)"].waitForNonExistence(timeout: 12))
        expectProtected(second, in: app)

        relaunch(app)
        open(alpha, in: app, initial: true)
        tap(app.buttons["document.edit"])
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String ?? "", "")
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        open(beta, in: app)
        tap(app.buttons["document.edit"])
        expectProtected(second, in: app)
        capture("Beta recovered after discarding Alpha")
        tap(app.buttons["tabs.close.\(beta)"])
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["tabs.select.\(beta)"].waitForNonExistence(timeout: 10))
    }

    func testSaveAlphaThenSaveUnchangedSibling() {
        let app = launch()
        editBoth(in: app)
        tap(app.buttons["editor.save"])
        expectReader(first, in: app)
        select(beta, from: alpha, in: app)
        expectProtected(second, in: app)
        capture("Beta retained after saving Alpha")
        tap(app.buttons["editor.save"])
        expectReader(second, in: app)
        select(alpha, from: beta, in: app)
        expectReader(first, in: app)
        capture("Both files saved to the task")
    }

    func testChangedSiblingRequiresReviewBeforeSaving() {
        let app = launch(changedSibling: true)
        editBoth(in: app)
        tap(app.buttons["editor.save"])
        expectReader(first, in: app)
        select(beta, from: alpha, in: app)
        expectProtected(second, in: app)
        tap(app.buttons["editor.save"])
        let reviewTab = app.buttons.matching(identifier: "tabs.select.\(beta)")
            .matching(NSPredicate(format: "value == 'Review changes'")).firstMatch
        XCTAssertTrue(reviewTab.waitForExistence(timeout: 12))
        XCTAssertEqual(app.textViews["source.editor"].value as? String, second)
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        capture("Beta requires review after remote change")
        let compare = app.buttons["document.recoveryAction"]
        XCTAssertEqual(compare.label, "Compare")
        tap(compare)
        XCTAssertTrue(app.buttons["Keep my edits on the latest version"].waitForExistence(timeout: 8))
        capture("Compare sibling versions")
        tap(app.buttons["Cancel"])
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
    }

    private func expectReader(_ text: String, in app: XCUIApplication) {
        let source = app.staticTexts.matching(identifier: "document.source")
            .matching(NSPredicate(format: "label == %@", text)).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 12))
        XCTAssertFalse(app.textViews["source.editor"].exists)
    }

    func testKeyboardAndKeepDraftWhenClosing() {
        let app = launch()
        open(alpha, in: app, initial: true)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        type(first, in: app)
        let editor = app.textViews["source.editor"]
        XCTAssertTrue(editor.isHittable)
        XCTAssertGreaterThanOrEqual(editor.frame.height, 32)
        capture("Editing with tabs and keyboard")
        tap(app.buttons["tabs.close.\(alpha)"])
        tap(app.buttons["Keep Draft"])
        XCTAssertTrue(app.buttons["tabs.select.\(alpha)"].waitForNonExistence(timeout: 12))
        if UIDevice.current.userInterfaceIdiom == .phone { XCUIDevice.shared.orientation = .portrait }
        open(alpha, in: app, initial: true)
        tap(app.buttons["document.edit"])
        expectProtected(first, in: app)
        tap(app.buttons["tabs.close.\(alpha)"])
        tap(app.buttons["Discard changes"])
        XCTAssertTrue(app.buttons["tabs.select.\(alpha)"].waitForNonExistence(timeout: 12))
    }

    func testTwelveFilesKeepTheFirstTab() {
        let app = launch()
        for index in 1...12 {
            open(String(format: "File%02d.txt", index), in: app, initial: index == 1, search: true)
        }
        tap(app.buttons["File options"])
        tap(app.buttons["Open tabs"])
        capture("Twelve open files")
        let firstFile = app.buttons["File01.txt"].firstMatch
        tap(firstFile)
        let tab = app.buttons["tabs.select.File01.txt"]
        XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "tabs.select.File01.txt").count, 1)
    }
}
#endif
