#if os(iOS)
    import XCTest

    final class WorkspaceToolsUITests: XCTestCase {
        @MainActor
        func testMergeRequiresResolutionAndConfirmation() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace"]
            app.launch()
            let choose = app.buttons["merge.choose"]
            XCTAssertTrue(choose.waitForExistence(timeout: 15))
            choose.tap()
            app.buttons["Auto merge"].tap()
            let editor = app.textViews["source.editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            let save = app.buttons["merge.review"]
            XCTAssertFalse(save.isEnabled)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Merge preview"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            choose.tap()
            app.buttons["Incoming"].tap()
            XCTAssertEqual(editor.value as? String, "incoming")
            editor.tap()
            editor.typeText(" resolved")
            XCTAssertTrue(save.isEnabled)
            save.tap()
            app.buttons["Save resolution"].tap()
            let receipt = app.staticTexts["merge.receipt"]
            XCTAssertTrue(receipt.waitForExistence(timeout: 5))
            XCTAssertTrue(receipt.label.contains("resolved"))
        }

        @MainActor
        func testConflictChoiceOnlyEditsDraftUntilConfirmed() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace"]
            app.launch()
            let choose = app.buttons["merge.choose"]
            XCTAssertTrue(choose.waitForExistence(timeout: 15))
            choose.tap()
            app.buttons["Auto merge"].tap()
            let compare = app.buttons["merge.conflict"]
            XCTAssertTrue(compare.waitForExistence(timeout: 5))
            compare.tap()
            let incoming = app.buttons["Use incoming"]
            XCTAssertTrue(incoming.waitForExistence(timeout: 5))
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Conflict choices"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            incoming.tap()
            let editor = app.textViews["source.editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            XCTAssertEqual(editor.value as? String, "incoming\n")
            let receipt = app.staticTexts["merge.receipt"]
            XCTAssertFalse(receipt.exists)
            app.buttons["merge.review"].tap()
            app.buttons["Save resolution"].tap()
            XCTAssertTrue(receipt.waitForExistence(timeout: 5))
            XCTAssertTrue(receipt.label.contains("incoming"))
        }

        @MainActor
        func testGuestShowsCommandAndInertBrowserEvidence() {
            checkWebPage(expected: "Web page exceeds the test viewport by 29 px")
        }

        @MainActor
        func testGuestShowsPageFittingViewport() {
            checkWebPage(arguments: ["--fits"], expected: "Web page fits the test viewport")
        }

        @MainActor
        func testGuestWarnsWhenThePageUsesADifferentViewport() {
            checkWebPage(arguments: ["--viewport-mismatch"],
                         expected: "The page used a 980 px viewport. Expected 390 px.")
        }

        @MainActor
        private func checkWebPage(arguments: [String] = [], expected: String) {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--guest"] + arguments
            app.launch()
            let choose = app.buttons["guest.choose"]
            XCTAssertTrue(choose.waitForExistence(timeout: 15))
            choose.tap()
            app.buttons["Mobile layout"].tap()
            XCTAssertTrue(app.staticTexts["scan /work/home.html"].waitForExistence(timeout: 5))
            app.buttons["Run extension"].tap()
            XCTAssertTrue(app.staticTexts["Clock demo · Test web page"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
            if arguments.contains("--viewport-mismatch") {
                XCTAssertFalse(app.staticTexts["Web page fits the test viewport"].exists)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "Viewport mismatch"
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
            XCTAssertFalse(app.buttons["Run extension"].exists)
            XCTAssertFalse(app.staticTexts["scan /work/home.html"].isHittable)
            let details = app.buttons["Reviewed command"]
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            details.tap()
            XCTAssertTrue(app.staticTexts["scan /work/home.html"].waitForExistence(timeout: 5))
        }

        @MainActor
        func testDebuggerShowsPauseAndBuildsBreakpoint() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--debugger"]
            app.launch()
            let field = app.textFields["debug.lines"]
            XCTAssertTrue(field.waitForExistence(timeout: 15))
            let paused = app.staticTexts["debug.state"]
            XCTAssertEqual(paused.label, "Paused at line 12")
            app.buttons["Step over"].tap()
            XCTAssertEqual(paused.label, "Paused at line 13")
            let send = app.buttons["Set breakpoints"]
            XCTAssertFalse(send.isEnabled)
            field.tap()
            field.typeText(",23")
            send.tap()
            XCTAssertEqual(app.staticTexts["debug.receipt"].label, "Lines [3, 23]")
        }

        @MainActor
        func testBrowseEntryAndDistinctSourceFiles() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--project-launch"]
            app.launch()
            let entry = app.buttons["debug.browse.entry"]
            XCTAssertTrue(entry.waitForExistence(timeout: 15))
            entry.tap()
            let index = app.buttons["index.html"]
            XCTAssertTrue(index.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["sample.csv"].exists)
            index.tap()
            let source = app.buttons["debug.browse.source"]
            XCTAssertTrue(source.waitForExistence(timeout: 6))
            if !source.isHittable { app.swipeUp() }
            source.tap()
            let path = app.buttons["src/App.tsx"]
            XCTAssertTrue(path.waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["tests/App.tsx"].exists)
            XCTAssertFalse(index.exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Debugger file picker"
            shot.lifetime = .keepAlways
            add(shot)
            let search = app.searchFields.firstMatch
            search.tap()
            search.typeText("Clock")
            let clock = app.buttons["src/Clock.tsx"]
            XCTAssertTrue(path.waitForNonExistence(timeout: 5))
            XCTAssertTrue(clock.waitForExistence(timeout: 6))
            clock.tap()
            XCTAssertTrue(app.textFields["debug.source"].waitForExistence(timeout: 6))
            XCTAssertEqual(app.textFields["debug.path"].value as? String, "index.html")
            XCTAssertEqual(app.textFields["debug.source"].value as? String, "src/Clock.tsx")
        }

        @MainActor
        func testProjectLaunchConfirmsSeparateBreakpointSource() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--project-launch"]
            app.launch()

            for (field, text) in [
                ("debug.path", "index.html"), ("debug.source", "src/App.tsx"), ("debug.lines", "5"),
            ] {
                let input = app.textFields[field]
                XCTAssertTrue(input.waitForExistence(timeout: 12))
                if !input.isHittable { app.swipeUp() }
                input.tap()
                input.typeText(text)
            }
            let start = app.buttons["Start debugger"]
            if !start.isHittable { app.swipeUp() }
            XCTAssertTrue(start.isEnabled)
            start.tap()
            XCTAssertFalse(app.staticTexts["index.html · src/App.tsx [5]"].exists)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(
                format: "label CONTAINS %@", "src/App.tsx:5"
            )).firstMatch.waitForExistence(timeout: 5))
            app.buttons["Start"].tap()
            let result = app.staticTexts["project.receipt"]
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            XCTAssertEqual(result.label, "index.html · src/App.tsx [5]")
        }

        @MainActor
        func testBrowserDebuggerSendsTypedCaptureOnlyAfterInteraction() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--browser-debugger"]
            app.launch()
            let capture = app.buttons["debug.capture"]
            XCTAssertTrue(capture.waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["debug.state"].label, "Paused at line 3")
            XCTAssertTrue(app.staticTexts["Chromium · Clock.tsx"].exists)
            XCTAssertFalse(app.staticTexts["Requested browser capture"].exists)
            if !capture.isHittable { app.swipeUp() }
            capture.tap()
            XCTAssertEqual(app.staticTexts["browser.receipt"].label, "Requested browser capture")
        }

        @MainActor
        func testRebaseRequiresChoiceAndApproval() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-workspace", "--rebase"]
            app.launch()
            let preview = app.buttons["Preview choices"]
            XCTAssertTrue(preview.waitForExistence(timeout: 15))
            XCTAssertFalse(preview.isEnabled)
            app.buttons["Task"].tap()
            preview.tap()
            let review = app.buttons["Review rebase"]
            XCTAssertTrue(review.waitForExistence(timeout: 5))
            review.tap()
            app.buttons["Apply rebase"].tap()
            XCTAssertTrue(app.staticTexts["Rebased"].waitForExistence(timeout: 5))
        }
    }
#endif
