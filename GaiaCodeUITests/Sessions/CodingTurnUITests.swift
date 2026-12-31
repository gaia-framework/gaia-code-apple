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
    private var picker: XCUIElement { app.descendants(matching: .any)["code.followup.model"].firstMatch }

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
        #if targetEnvironment(simulator)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #else
        guard app.state == .runningForeground else {
            XCTFail("GAIA Code lost the foreground before the capture.")
            return
        }
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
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

    private func launch(large: Bool = false, history: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-workspace", "--fixture-turns"]
        if history { app.launchArguments.append("--fixture-history") }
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
    }

    private func open(large: Bool = false, history: Bool = false) {
        launch(large: large, history: history)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fix calendar dates'")).firstMatch)
        // The composer must be immediately available, including at accessibility sizes.
        XCTAssertTrue(send.wait(for: \.label, toEqual: "Send task", timeout: 8))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        if !history && !large { showInspectorIfAvailable() }
    }

    private func showInspectorIfAvailable() {
        let alongside = app.buttons["Show changes alongside"]
        #if os(iOS)
        // A visible sidebar or a narrow iPad window can leave under 800 pt for
        // the session. In that case Changes stays available as a full pane.
        if UIDevice.current.userInterfaceIdiom == .pad {
            let bar = app.navigationBars["Session"]
            if bar.exists && bar.frame.width >= 800 {
                XCTAssertTrue(alongside.waitForExistence(timeout: 4))
            } else {
                XCTAssertTrue(pane("Changes").exists)
            }
        }
        #endif
        if alongside.exists {
            let openX = alongside.frame.midX
            XCTAssertGreaterThan(alongside.frame.minX - pane("Discuss").frame.maxX, 40)
            #if os(macOS)
            // Also cover the native Mac shortcut. A system notification
            // can temporarily cover the trailing edge of the toolbar.
            app.typeKey("i", modifierFlags: [.command, .option])
            #else
            tap(alongside)
            #endif
            let close = app.buttons["Close inspector"]
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            XCTAssertEqual(close.frame.midX, openX, accuracy: 8)
            XCTAssertTrue(prompt.exists)
        }
    }

    func testSteerAndQueueRemainSeparateAndUndeliveredGuidanceIsReusable() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-steering", "--fixture-effort"]
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        #endif
        app.launch()
        let steer = app.buttons["turn.steer"]
        let queued = app.descendants(matching: .any)["turn.queued"].firstMatch
        XCTAssertTrue(steer.waitForExistence(timeout: 10))
        XCTAssertFalse(steer.isEnabled)
        XCTAssertEqual(send.label, "Queue follow-up")
        write("Check DST")
        capture("Steer or queue")
        tap(steer)
        XCTAssertTrue(app.descendants(matching: .any)["turn.guidance.pending"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(queued.exists)
        write("Review reports")
        tap(send)
        XCTAssertTrue(queued.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["turn.guidance.applied"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(send.exists)
        XCTAssertFalse(picker.exists)
        write("Check the date boundary", action: steer)
        tap(steer)
        let reuse = app.buttons["turn.guidance.reuse"]
        XCTAssertTrue(reuse.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["turn.guidance.undelivered"].firstMatch.exists)
        XCTAssertTrue(queued.label.contains("Review reports"))
        capture("Guidance receipts")
        tap(reuse)
        XCTAssertEqual(prompt.value as? String, "Check the date boundary")
        XCTAssertTrue(steer.isEnabled)
        XCTAssertFalse(send.exists)
    }

    func testExpandedSteeringWithVoiceAndMediaControls() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-steering", "--fixture-effort", "--fixture-voice",
                               "--fixture-media", "--fixture-tools"]
        #if os(iOS)
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        #endif
        app.launch()
        let expand = app.buttons["turn.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 12))
        let text = "Check DST"
        write(text)
        let steering = app.buttons["turn.steer"]
        let context = app.buttons["code.run.context"].firstMatch
        let media = app.descendants(matching: .any)["code.attachments.add"].firstMatch
        for button in [expand, media, app.buttons["voice.open"], context, steering, send] {
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), button.identifier)
            XCTAssertFalse(prompt.frame.intersects(button.frame), button.identifier)
        }
        XCTAssertFalse(steering.frame.intersects(send.frame))
        capture("Running task controls")
        tap(expand)
        let editor = app.textViews["turn.editor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, text)
        let queue = app.buttons["turn.editor.send"]
        let steer = app.buttons["turn.editor.steer"]
        XCTAssertTrue(queue.waitForExistence(timeout: 6))
        XCTAssertEqual(queue.label, "Queue follow-up")
        capture("Expanded running task")
        tap(steer)
        XCTAssertTrue(app.descendants(matching: .any)["turn.guidance.pending"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any)["turn.queued"].firstMatch.exists)
    }

    #if os(iOS)
    func testIPhoneSteeringKeyboardDuringCall() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-running",
                               "--fixture-steering", "--fixture-effort", "--fixture-voice"]
        app.launch()
        tap(app.buttons["voice.open"])
        tap(app.buttons["voice.start"])

        let mute = app.buttons["voice.mute"]
        let end = app.buttons["voice.end"]
        let callKeyboard = app.buttons["voice.keyboard"]
        let steer = app.buttons["turn.steer"]
        let stop = app.buttons["turn.stop"]
        tap(mute)
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "Unmute", timeout: 5))

        let guidance = "Check the date boundary"
        write(guidance)
        XCTAssertEqual(send.label, "Queue follow-up")
        XCTAssertEqual(steer.label, "Steer")
        let codingControls = [prompt, steer, send, app.buttons["turn.dismiss"], stop, callKeyboard, mute, end]
        checkKeyboard("Steering during a call · Portrait", controls: codingControls)
        XCUIDevice.shared.orientation = .landscapeLeft
        checkKeyboard("Steering during a call · Landscape", controls: codingControls, landscape: true)
        XCTAssertFalse(steer.frame.intersects(send.frame))

        tap(callKeyboard)
        let text = app.descendants(matching: .any)["voice.text"].firstMatch
        tap(text)
        let question = "Which case changed?"
        text.typeText(question)
        let callSend = app.buttons["voice.send"]
        let callControls = [text, callSend, callKeyboard, mute, end, stop]
        // On a physical phone even a small movement can reset the orientation
        // override while the keyboard switches editors.
        XCUIDevice.shared.orientation = .landscapeLeft
        checkKeyboard("Typed call · Landscape", controls: callControls, landscape: true)
        XCTAssertFalse(steer.exists)
        XCTAssertFalse(send.exists)
        XCUIDevice.shared.orientation = .portrait
        checkKeyboard("Typed call · Portrait", controls: callControls)
        XCTAssertEqual(text.value as? String, question)
        tap(callSend)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, guidance)
        XCTAssertEqual(mute.label, "Unmute")
        tap(mute)
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "Mute", timeout: 5))
        tap(steer)
        XCTAssertTrue(app.descendants(matching: .any)["turn.guidance.pending"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["turn.queued"].exists)
        tap(end)
        XCTAssertTrue(end.waitForNonExistence(timeout: 6))
    }

    private func checkKeyboard(_ title: String, controls: [XCUIElement], landscape: Bool = false,
                               file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), file: file, line: line)
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(window.width > window.height, landscape, title, file: file, line: line)
        capture(title)
        for control in controls {
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "\(title) · \(control.identifier)", file: file, line: line)
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(control.frame),
                          "\(title) · \(control.identifier) outside window", file: file, line: line)
            XCTAssertLessThanOrEqual(control.frame.maxY, keyboard.frame.minY + 1,
                                     "\(title) · \(control.identifier) under keyboard", file: file, line: line)
        }
    }
    #endif

    func testHistoryActionsAppendToFocusedDraftWithoutSending() {
        launch()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fix calendar dates'")).firstMatch)
        let reuse = app.buttons["code.prompt.reuse"].firstMatch
        let quote = app.buttons["code.answer.quote"].firstMatch
        XCTAssertTrue(reuse.waitForExistence(timeout: 8))
        XCTAssertEqual(reuse.label, "Reuse prompt")
        XCTAssertEqual(quote.label, "Quote reply")
        tap(reuse)
        XCTAssertEqual(prompt.value as? String, "Fix the week view.")
        tap(quote)
        let expected = "Fix the week view.\n\n> Grouped meetings by local day.\n\n"
        XCTAssertEqual(prompt.value as? String, expected)
        prompt.typeText("Continue")
        XCTAssertEqual(prompt.value as? String, expected + "Continue")
        XCTAssertTrue(send.isEnabled)
        XCTAssertEqual(send.label, "Send task")
        capture("Quoted draft")
        #if os(macOS)
        app.typeKey(.leftArrow, modifierFlags: .option)
        app.typeText("Please ")
        XCTAssertEqual(prompt.value as? String, expected + "Please Continue")
        #endif
    }

    func testSessionFiltersReturnToProjects() {
        continueAfterFailure = false
        app.launchArguments = [
            "--ui-test-documents", "--fixture-workspace", "--fixture-turns", "--fixture-projects",
            "--fixture-activity", "--fixture-question", "--fixture-running"
        ]
        #if os(iOS)
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        #endif
        app.launch()

        let add = app.buttons["New project"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        for id in ["sessions.active", "sessions.attention"] {
            tap(app.buttons[id])
            XCTAssertTrue(add.waitForNonExistence(timeout: 5))
            let task = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fix calendar dates'")).firstMatch
            XCTAssertTrue(task.waitForExistence(timeout: 5))
            tap(app.buttons["Clear filter"])
            XCTAssertTrue(add.waitForExistence(timeout: 5))
        }
    }

    func testActivityOpensFirstAndChangesRetainsTheSession() {
        open(history: true)
        let headings = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Turn ' OR value BEGINSWITH 'Turn '"))
        XCTAssertEqual(headings.count, 0)
        XCTAssertTrue(app.buttons["Copy code"].waitForExistence(timeout: 6))
        capture("Activity")
        tap(pane("Changes"))
        XCTAssertTrue(app.buttons["Fold all"].waitForExistence(timeout: 8))
        XCTAssertFalse(prompt.exists)
        XCTAssertTrue(app.buttons["review.copyPath.0"].waitForExistence(timeout: 6))
        #if os(iOS)
        let count = app.staticTexts["review.changeCount"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertLessThan(count.frame.maxX, app.buttons["Fold all"].frame.minX)
        XCTAssertLessThan(count.frame.minX, app.buttons["review.copyPath.0"].frame.minX)
        #endif
        capture("Changes")
        tap(pane("Discuss"))
        XCTAssertTrue(app.buttons["discussion.file.report.csv"].waitForExistence(timeout: 8))
        capture("Discuss")
        tap(pane("Activity"))
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        showInspectorIfAvailable()
        if app.buttons["Close inspector"].exists {
            XCTAssertTrue(app.buttons["Fold all"].waitForExistence(timeout: 8))
            #if os(iOS)
            XCTAssertTrue(app.buttons["Show full lines"].waitForExistence(timeout: 6))
            #endif
            capture("Activity alongside changes")
        }
        #if os(iOS) && targetEnvironment(simulator)
        if app.verifiesFixtureCopies {
            if app.buttons["Close inspector"].exists { tap(app.buttons["Close inspector"]) }
            tap(pane("Changes"))
            let copy = app.buttons["review.copyPath.0"]
            XCTAssertTrue(copy.waitForExistence(timeout: 6))
            if !copy.isHittable { app.swipeUp() }
            tap(copy)
            XCTAssertTrue(copy.wait(for: \.label, toEqual: "Copied", timeout: 4))
            tap(pane("Activity"))
            app.verifyFixturePaste("Example.swift", into: prompt)
        }
        #endif
    }

    func testRecordedModelIsSeparateFromSessionModel() {
        open(history: true)
        XCTAssertEqual(picker.value as? String, astra)
        tap(pane("Changes"))
        XCTAssertTrue(app.buttons["Fold all"].waitForExistence(timeout: 8))
        #if os(macOS)
        let disclosures = app.disclosureTriangles
        #else
        let disclosures = app.buttons
        #endif
        tap(disclosures.matching(NSPredicate(format: "label CONTAINS 'Calendar / fix/local-time'")).firstMatch)
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "GPT-6.3 Astra", "GPT-6.3 Astra")
        XCTAssertTrue(app.descendants(matching: .any).matching(predicate).firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(disclosures["Model history"].exists)
        capture("Session model")
        tap(pane("Activity"))
        // Lazy history and the eagerly laid out current turn need not be
        // enumerated in display order. Target the question sent to Sol.
        let first = app.descendants(matching: .any)
            .matching(identifier: "activity.prompt")
            .matching(NSPredicate(format: "label CONTAINS 'Why do some meetings' OR value CONTAINS 'Why do some meetings'"))
            .firstMatch
        #if os(iOS)
        // In a split workspace the window center may be over Changes.
        // Drag inside the actual Activity column, including on iPad.
        let activity = pane("Activity")
        let height = prompt.frame.minY - activity.frame.maxY
        let top = activity.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
        for _ in 0..<3 {
            if first.exists && first.isHittable && first.frame.minY >= activity.frame.maxY { break }
            top.withOffset(CGVector(dx: 0, dy: height * 0.2)).press(forDuration: 0.05,
                thenDragTo: top.withOffset(CGVector(dx: 0, dy: height * 0.8)))
        }
        #endif
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        #if os(macOS)
        first.rightClick()
        let copy = app.menuItems["Copy model ID"]
        #else
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 4))
        capture("Earlier messages")
        first.press(forDuration: 0.8)
        let copy = app.buttons["Copy model ID"]
        #endif
        XCTAssertTrue(copy.waitForExistence(timeout: 6))
        capture("Message menu")
        #if os(macOS)
        tap(app.menuItems["Select text…"])
        let selectable = app.popovers.firstMatch
        XCTAssertTrue(selectable.waitForExistence(timeout: 5))
        XCTAssertTrue(selectable.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS 'Why do some meetings'")).firstMatch.exists)
        #endif
    }

    func testReasoningChoiceKeepsFocusedDraft() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-activity", "--fixture-effort", "--fixture-tools"]
        #if os(iOS)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        #endif
        app.launch()
        let settings = app.buttons["code.followup.model"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        XCTAssertEqual(settings.value as? String, "Standard · Low")
        capture("Activity with tools")
        let text = "Review the calendar tests."
        write(text)
        tap(settings)
        let done = app.buttons["code.model.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        let high = app.buttons["High"].firstMatch
        #if os(iOS)
        if !high.isHittable { app.swipeUp() }
        #endif
        tap(high)
        capture("Reasoning choice")
        tap(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 6))
        XCTAssertEqual(settings.value as? String, "Standard · High")
        XCTAssertEqual(prompt.value as? String, text)
        XCTAssertTrue(send.isEnabled)
        capture("Draft after reasoning change")
    }

    func testVoiceCommandsAndQuestionStayAvailableDuringCall() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-voice", "--fixture-effort",
                               "--fixture-activity", "--fixture-running", "--fixture-question"]
        app.launch()
        tap(app.buttons["voice.open"])
        tap(app.buttons["voice.commands"])
        let done = app.buttons["voice.commands.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["voice.commands.end"].exists)
        capture("CommandGuide")
        tap(done)
        tap(app.buttons["voice.start"])
        let mute = app.buttons["voice.mute"]
        XCTAssertTrue(mute.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        tap(app.buttons["voice.commands"])
        let guideMute = app.buttons["voice.commands.mute"]
        tap(guideMute)
        XCTAssertTrue(guideMute.wait(for: \.label, toEqual: "Unmute", timeout: 5))
        XCTAssertTrue(app.buttons["voice.commands.end"].isHittable)
        capture("VoiceActiveGuide")
        tap(done)
        XCTAssertTrue(mute.wait(for: \.label, toEqual: "Unmute", timeout: 5))
        tap(app.buttons["code.question"])
        XCTAssertTrue(app.buttons["voice.sheet.end"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(app.buttons["voice.sheet.mute"].isHittable)
        XCTAssertEqual(app.buttons["voice.sheet.mute"].label, "Unmute")
        capture("VoiceSingleQuestion")
        tap(app.buttons["Local time"])
        tap(app.buttons["code.question.send"])
        XCTAssertTrue(app.buttons["code.question"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(mute.isEnabled)
        capture("VoiceSession")
        tap(app.buttons["voice.end"])
        XCTAssertTrue(app.buttons["voice.end"].waitForNonExistence(timeout: 8))
    }

    func testNewSessionTaskField() {
        launch()
        tap(app.buttons["New session"])
        let task = app.descendants(matching: .any)["code.prompt"].firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 8))
        let request = "Review the week view and run the calendar tests."
        #if os(macOS)
        // AppKit may report a focused TextEditor as disabled to XCTest.
        // Verify the actual editing result and the form's submission state.
        task.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).click()
        app.typeText(request)
        #else
        tap(task)
        task.typeText(request)
        #endif
        XCTAssertEqual(task.value as? String, request)
        XCTAssertTrue(app.buttons["Send"].wait(for: \.isEnabled, toEqual: true, timeout: 6))
        capture("New session")
        tap(app.buttons["Cancel"])
        XCTAssertTrue(task.waitForNonExistence(timeout: 6))
    }

    private func write(_ text: String, action: XCUIElement? = nil) {
        let destination = action ?? send
        #if os(macOS)
        // AppKit can mark an editable TextEditor disabled in the AX
        // hierarchy. Check the typed value and the intended action instead.
        prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        app.typeText(text)
        #else
        tap(prompt)
        prompt.typeText(text)
        #endif
        XCTAssertEqual(prompt.value as? String, text)
        XCTAssertTrue(destination.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        #if os(iOS)
        if !destination.wait(for: \.isHittable, toEqual: true, timeout: 6) {
            capture("Blocked action")
            XCTFail("\(destination.identifier) is obscured after typing")
        }
        #endif
    }

    private func choose(_ model: String, title: String, screenshot: Bool = false) {
        tap(picker)
        let choice = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        if screenshot { capture("Models") }
        tap(choice)
        tap(app.buttons["code.model.done"])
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
        // A server without activity details can report the outcome as plain text.
        XCTAssertTrue(app.staticTexts["Task stopped."].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["history.sessionStatus"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.failure"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["turn.stop.failure"].firstMatch.exists)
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
