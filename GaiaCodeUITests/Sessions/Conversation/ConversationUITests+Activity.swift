#if os(iOS)
import XCTest

extension ConversationUITests {
    func testContextRingOpensUsageWithoutInlinePercent() {
        // The device app screenshot can retain portrait bounds after a previous
        // landscape editor test. Restore that orientation before taking evidence.
        XCUIDevice.shared.orientation = .portrait
        for running in [false, true] {
            let app = launchActivity(running: running, tools: true)
            let ring = app.buttons["code.run.context"]
            XCTAssertTrue(ring.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(ring.label, "Inspect last request context")
            XCTAssertTrue((ring.value as? String)?.contains("37%") == true)
            XCTAssertGreaterThanOrEqual(ring.frame.width, 44)
            XCTAssertGreaterThanOrEqual(ring.frame.height, 44)
            XCTAssertFalse(app.staticTexts["37%"].exists)
            XCTAssertFalse(app.staticTexts["≈37%"].exists)
            let usage = app.staticTexts["code.context.usage"]
            XCTAssertFalse(usage.exists)
            capture(app, running ? "EstimatedRing" : "Ring")
            ring.tap()
            XCTAssertTrue(usage.waitForExistence(timeout: 5))
            XCTAssertEqual(usage.label, running ? "≈37% used" : "37% used")
            XCTAssertTrue(app.staticTexts[running ? "Estimated" : "Measured"].exists)
            capture(app, running ? "EstimatedDetails" : "Details")
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(usage.waitForNonExistence(timeout: 5))
            XCTAssertTrue(ring.isHittable)
            app.terminate()
        }
    }

    func testLargeTextContextRing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-documents", "--fixture-activity", "--fixture-tools",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"
        ]
        app.launch()
        let ring = app.buttons["code.run.context"]
        XCTAssertTrue(ring.wait(for: \.isHittable, toEqual: true, timeout: 12))
        capture(app, "LargeRing")
        ring.tap()
        let usage = app.staticTexts["code.context.usage"]
        XCTAssertTrue(usage.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertEqual(usage.label, "37% used")
        capture(app, "LargeDetails")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(usage.waitForNonExistence(timeout: 5))
    }

    func testActivityToolsAndContext() {
        let app = launchActivity(running: false, tools: true)

        // XCUI can otherwise choose an edge of these full-width disclosures next to selectable text.
        func toggle(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 5))
            let bounds = element.frame
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            XCTAssertTrue(app.frame.contains(center))
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: center.x - app.frame.minX, dy: center.y - app.frame.minY))
                .tap()
        }

        let group = app.buttons["code.run.tools"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        let patch = app.buttons["code.run.patch"]
        XCTAssertFalse(patch.exists)
        capture(app, "Activity")
        toggle(group)
        XCTAssertTrue(patch.waitForExistence(timeout: 5))
        capture(app, "Tools")
        toggle(patch)
        let added = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Calendar.autoupdatingCurrent'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        capture(app, "Patch")
        toggle(patch)
        XCTAssertTrue(added.waitForNonExistence(timeout: 5))
        let check = app.buttons["code.run.output"]
        XCTAssertTrue(app.buttons["Copy command"].exists)
        toggle(check)
        XCTAssertTrue(app.buttons["Copy output"].waitForExistence(timeout: 5))
        capture(app, "Output")
        toggle(check)
        toggle(group)
        app.buttons["code.run.context"].tap()
        let usable = app.descendants(matching: .any).matching(identifier: "code.context.usable").firstMatch
        XCTAssertTrue(usable.waitForExistence(timeout: 5))
        XCTAssertEqual(usable.label, "Usable input")
        XCTAssertEqual(usable.value as? String, 4000.formatted())
        capture(app, "Context")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(patch.exists)
        toggle(group)
        app.buttons.matching(identifier: "Open Example.swift").firstMatch.tap()
        XCTAssertTrue(app.buttons["document.edit"].waitForExistence(timeout: 7))
        capture(app, "OpenFile")
    }

    func testActivityReasoningAndDetails() {
        let app = launchActivity(running: false, effort: true)
        let first = app.staticTexts["The calendar groups events by UTC day. Evening meetings can land on the next date."]
        XCTAssertFalse(first.exists)
        let work = app.buttons["code.run.work"]
        work.tap()
        XCTAssertTrue(app.staticTexts["Ran 12 calendar tests"].waitForExistence(timeout: 5))
        capture(app, "Updates")
        let summaries = app.buttons.matching(identifier: "code.run.reasoning")
        XCTAssertEqual(summaries.count, 2)
        XCTAssertEqual(summaries.firstMatch.label, "Show reasoning")
        XCTAssertEqual(summaries.firstMatch.value as? String, "Collapsed")
        XCTAssertGreaterThanOrEqual(summaries.firstMatch.frame.height, 44)
        let preceding = app.staticTexts["Read Calendar/WeekView.swift"]
        let following = app.staticTexts["Testing meetings that cross midnight."]
        XCTAssertTrue(preceding.exists && following.exists)
        XCTAssertGreaterThanOrEqual(summaries.firstMatch.frame.minY - preceding.frame.maxY, 15)
        XCTAssertGreaterThanOrEqual(following.frame.minY - summaries.firstMatch.frame.maxY, 15)
        // Exercise the trailing chevron, then the label and center of the same row.
        func tapSummary(_ fraction: CGFloat) {
            let frame = summaries.element(boundBy: 0).frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.minX + frame.width * fraction - app.frame.minX,
                                     dy: frame.midY - app.frame.minY))
                .tap()
        }
        tapSummary(0.98)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(summaries.element(boundBy: 0).value as? String, "Expanded")
        XCTAssertEqual(summaries.element(boundBy: 1).label, "Show reasoning")
        XCTAssertTrue(app.staticTexts["code.run.compaction"].exists)
        capture(app, "Reasoning")
        // Use the edge of the visible card. The accessibility frame of a
        // selectable multiline text view includes the selection handles.
        let card = app.descendants(matching: .any).matching(identifier: "code.run.reasoning.group").firstMatch
        XCTAssertTrue(card.exists)
        XCTAssertGreaterThanOrEqual(following.frame.minY - card.frame.maxY, 15)
        XCTAssertGreaterThan(card.frame.height, summaries.firstMatch.frame.height)
        app.buttons["code.run.options"].tap()
        app.buttons["Inspect run details"].firstMatch.tap()
        let effort = app.descendants(matching: .any).matching(identifier: "code.run.effort").firstMatch
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        XCTAssertEqual(effort.value as? String, "Low")
        capture(app, "Inspector")
        let runID = app.staticTexts["calendar-run"]
        if !runID.exists { effort.swipeUp() }
        XCTAssertTrue(runID.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        for _ in 0..<3 {
            tapSummary(0.1)
            XCTAssertTrue(first.waitForNonExistence(timeout: 3))
            tapSummary(0.5)
            XCTAssertTrue(first.waitForExistence(timeout: 3))
        }
        XCTAssertEqual(summaries.element(boundBy: 1).value as? String, "Collapsed")
    }

    func testActivitySendAndStopFollowUp() {
        let app = launchActivity(running: false, tools: true)
        XCTAssertTrue(app.buttons["code.run.context"].exists)
        let draft = app.descendants(matching: .any).matching(identifier: "turn.prompt").firstMatch
        draft.tap()
        draft.typeText("Verify daylight saving time.")
        submitDraft(app)
        let stop = app.buttons["turn.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["code.run.context"].exists)
        stopActivity(app, captureName: "Stopped")
    }

    func testActivityStopRecoversAfterReceiptIsLost() {
        let app = launchActivity(running: true, lostStop: true)
        stopActivity(app, captureName: "LostStop")
        XCTAssertFalse(app.buttons["code.question"].exists)
        let work = app.buttons["code.run.work"]
        XCTAssertTrue(work.label.contains("Stopped after"), work.label)
        XCTAssertFalse(app.staticTexts["Task stopped."].exists)
        XCTAssertFalse(app.staticTexts["Stopped"].exists)
        work.tap()
        XCTAssertTrue(app.staticTexts["Testing meetings that cross midnight."].waitForExistence(timeout: 5))
    }
}
#endif
