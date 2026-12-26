import XCTest

/// Exercise the paired navigation stack over an isolated, deterministic workspace.
@MainActor
final class CodingTurnUITests: XCTestCase {
    private let astra = "openai/gpt-6.3-astra"
    private let sol = "openai/gpt-6.2-sol"
    private let flash = "google/gemini-3.5-flash"
    private let app = XCUIApplication()

    private var prompt: XCUIElement {
        #if os(macOS)
        app.textViews["turn.prompt"]
        #else
        app.descendants(matching: .any)["turn.prompt"].firstMatch
        #endif
    }

    private var send: XCUIElement { app.buttons["turn.send"] }
    private var picker: XCUIElement { app.descendants(matching: .any)["turn.model"].firstMatch }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 8), file: file, line: line)
        #if os(macOS)
        if element.elementType == .menuItem {
            element.click()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        }
        #else
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 8), file: file, line: line)
        element.tap()
        #endif
    }

    private func capture(_ title: String) {
        #if os(macOS)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #else
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #endif
        attachment.name = "Turns · " + title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func pane(_ name: String) -> XCUIElement {
        #if os(macOS)
        app.radioButtons[name]
        #else
        app.buttons[name]
        #endif
    }

    private func open(large: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-turns"]
        #if os(macOS)
        app.launchArguments.append("--fixture-wide")
        #else
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = tablet ? .landscapeLeft : .portrait
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        #endif
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fix calendar dates'")).firstMatch)
        let alongside = app.buttons["Show changes alongside"]
        #if os(iOS)
        if large {
            tap(app.buttons["Session pane"])
        } else if tablet {
            tap(alongside)
            XCTAssertTrue(app.buttons["Close inspector"].waitForExistence(timeout: 6))
        }
        #else
        XCTAssertTrue(pane("Activity").wait(for: \.isEnabled, toEqual: true, timeout: 8))
        if alongside.exists {
            tap(alongside)
            XCTAssertTrue(app.buttons["Close inspector"].waitForExistence(timeout: 6))
        }
        #endif
        tap(pane("Activity"))
        XCTAssertTrue(send.wait(for: \.label, toEqual: "Send task", timeout: 8))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
    }

    private func write(_ text: String) {
        #if os(macOS)
        prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        app.typeText(text)
        #else
        tap(prompt)
        prompt.typeText(text)
        #endif
        XCTAssertEqual(prompt.value as? String, text)
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        #if os(iOS)
        if !send.wait(for: \.isHittable, toEqual: true, timeout: 6) {
            capture("Blocked send")
            XCTFail("Send is obscured after typing")
        }
        #endif
    }

    private func choose(_ model: String, title: String, screenshot: Bool = false) {
        tap(picker)
        #if os(macOS)
        let choice = app.menuItems[title]
        #else
        let choice = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        #endif
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        if screenshot { capture("Models") }
        tap(choice)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, model)
    }

    func testSendAndQueueWithIndependentModels() {
        open()
        XCTAssertEqual(picker.value as? String, astra)
        capture("Code")
        choose(sol, title: "GPT-6.2 Sol", screenshot: true)
        let first = "Use the local calendar for all-day events."
        write(first)
        capture("Writing")

        tap(pane("Discuss"))
        let question = app.descendants(matching: .any)["session.question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertNotEqual(question.value as? String, first)
        tap(pane("Activity"))
        XCTAssertTrue(prompt.waitForExistence(timeout: 6))
        XCTAssertEqual(prompt.value as? String, first)
        XCTAssertEqual(picker.value as? String, sol)
        tap(send)
        XCTAssertTrue(send.wait(for: \.label, toEqual: "Queue follow-up", timeout: 10))
        XCTAssertFalse(send.isEnabled)
        XCTAssertNotEqual(prompt.value as? String, first)
        XCTAssertEqual(picker.value as? String, sol)

        choose(flash, title: "Gemini 3.5 Flash")
        let next = "Test a meeting near midnight."
        write(next)
        #if os(iOS)
        XCTAssertTrue(app.buttons["Go to latest"].waitForNonExistence(timeout: 3))
        #endif
        capture("Queue")
        tap(send)
        let queued = app.descendants(matching: .any)["turn.queued"].firstMatch
        XCTAssertTrue(queued.waitForExistence(timeout: 10))
        let description = queued.label + " " + (queued.value as? String ?? "")
        XCTAssertTrue(description.contains(next))
        XCTAssertTrue(description.contains(flash))
        XCTAssertFalse(send.exists && send.isEnabled)
        XCTAssertFalse(app.buttons["Stop task"].exists && app.buttons["Stop task"].isHittable)
        capture("Up next")
        tap(queued)
        tap(app.buttons["turn.queued.done"])
        tap(app.buttons["turn.stop"])
        let confirm = app.buttons["Stop both"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        tap(confirm)
        XCTAssertTrue(send.wait(for: \.label, toEqual: "Send task", timeout: 10))
        XCTAssertFalse(queued.exists)
        XCTAssertEqual(picker.value as? String, sol)
        capture("Stopped")
    }

    #if os(iOS)
    func testModeMenuAndDebugConsent() {
        open()
        let mode = app.buttons["turn.mode"]
        tap(mode)
        let debug = app.buttons["Allow debugging this turn…"]
        XCTAssertTrue(debug.waitForExistence(timeout: 6))
        capture("Modes")
        tap(debug)
        tap(app.buttons["Allow for this turn"])
        XCTAssertTrue(mode.wait(for: \.label, toEqual: "Code with debugging", timeout: 6))
        tap(app.buttons["turn.expand"])
        XCTAssertTrue(app.navigationBars["Code with debugging"].waitForExistence(timeout: 6))
        tap(app.buttons["turn.collapse"])
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .landscapeLeft
            write("Inspect the calendar.")
            XCTAssertTrue(mode.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertEqual(mode.label, "Code with debugging")
            XCTAssertTrue(app.buttons["Go to latest"].waitForNonExistence(timeout: 3))
            capture("Landscape debugging")
            tap(app.buttons["turn.dismiss"])
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 6))
            XCUIDevice.shared.orientation = .portrait
            XCTAssertEqual(prompt.value as? String, "Inspect the calendar.")
        }
        choose(sol, title: "GPT-6.2 Sol")
        XCTAssertEqual(mode.label, "Code")
        tap(mode)
        tap(app.buttons["Ask · No file edits"])
        let ask = app.buttons["discussion.mode"]
        XCTAssertTrue(ask.waitForExistence(timeout: 8))
        XCTAssertFalse(picker.exists)
        capture("Ask")
        tap(ask)
        tap(app.buttons["Code · Make changes"])
        XCTAssertTrue(picker.waitForExistence(timeout: 6))
        XCTAssertEqual(picker.value as? String, sol)
    }

    func testLargeType() {
        open(large: true)
        write("Check daylight saving time.")
        XCTAssertTrue(app.buttons["Go to latest"].waitForNonExistence(timeout: 3))
        capture("Large text")
        tap(send)
        XCTAssertTrue(send.wait(for: \.label, toEqual: "Queue follow-up", timeout: 10))
        XCTAssertFalse(send.isEnabled)
    }
    #endif
}
