#if os(iOS)
import XCTest

@MainActor
final class PublicationUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ flags: [String] = []) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--ui-test-documents", "--fixture-publication"] + flags
        app.launch()
    }

    private func capture(_ name: String) {
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = name
        preview.lifetime = .keepAlways
        add(preview)
    }

    func testColdSessionLinkRequiresPairing() throws {
        app.open(try SessionLinkFixture.native("widget"))
        XCTAssertTrue(app.staticTexts["Pair to open this session"].firstMatch.waitForExistence(timeout: 10))
        capture("Pair to open this session")
    }

    #if targetEnvironment(simulator)
    private func deliver(_ id: String, query: [URLQueryItem] = []) throws {
        XCUIDevice.shared.system.open(try SessionLinkFixture.native(id, query: query))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = system.alerts.buttons["Open"].firstMatch
        if open.waitForExistence(timeout: 2) { open.tap() }
    }

    func testPairedSessionLinkChecksCurrentServer() throws {
        launch(["--fixture-workspace", "--fixture-related", "--fixture-turns"])
        XCTAssertTrue(app.buttons["Open shared session"].firstMatch.waitForExistence(timeout: 10))
        try deliver("widget")
        XCTAssertTrue(app.staticTexts["The agenda now updates."].firstMatch.waitForExistence(timeout: 10))
        capture("Authorized session")
        try deliver("unknown")
        XCTAssertTrue(app.alerts["Session unavailable"].waitForExistence(timeout: 10))
        capture("Unavailable link")
        app.buttons["OK"].firstMatch.tap()
        try deliver("widget", query: [URLQueryItem(name: "server", value: "other")])
        XCTAssertTrue(app.alerts["Invalid session link"].waitForExistence(timeout: 5))
        capture("Invalid link")
    }
    #endif

    func testAssistantOffersOnlyTheSessionIDToNativeCode() throws {
        launch(["--fixture-assistant-review", "--fixture-capture-link"])
        let button = app.buttons["code.open.client"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        let destination = try SessionLinkFixture.native("calendar")
        XCTAssertTrue(app.staticTexts[destination.absoluteString].firstMatch.waitForExistence(timeout: 5))
        capture("Native destination")
    }

    func testAssistantCanOfferIsolatedWebClientWhenNativeUnavailable() throws {
        launch(["--fixture-assistant-review", "--fixture-capture-link", "--fixture-decline-link", "--fixture-chat"])
        let button = app.buttons["code.open.client"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        let web = app.buttons["Open in browser"].firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 5))
        capture("Browser fallback")
        web.tap()
        let destination = try SessionLinkFixture.web("calendar")
        XCTAssertTrue(app.staticTexts[destination.absoluteString].firstMatch.waitForExistence(timeout: 5))
    }

    func testChatStartsWithoutAccessAndCanConnectARepository() {
        continueAfterFailure = false
        app.launchArguments = ["--ui-test-documents", "--fixture-chat", "--fixture-create"]
        app.launch()
        let field = app.descendants(matching: .any)["code.prompt"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        capture("New chat")
        field.tap()
        field.typeText("Plan calendar work")
        app.buttons["Send"].firstMatch.tap()
        let choose = app.buttons["code.chat.attach"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["No check results"].exists)
        capture("Choose a repository when ready")
        choose.tap()
        let suggestion = app.buttons["code.repository.suggestion"].firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 6))
        suggestion.tap()
        field.tap()
        field.typeText("Use the local calendar day.")
        capture("Confirm repository")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Grouped meetings by local day."].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(choose.exists)
        capture("Attached and ready")
    }

    func testForegroundQuestionUsesTheReviewedHeadWithoutPublishing() {
        launch(["--fixture-activity", "--fixture-draft-pr"])
        let draft = app.descendants(matching: .any)["turn.prompt"].firstMatch
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 10))
        draft.tap()
        draft.typeText("How are the checks?")
        let send = app.buttons["turn.send"]
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        send.tap()
        XCTAssertTrue(app.buttons["turn.stop"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["turn.failure"].exists)
    }

    func testTaskBranchRejectsTheBaseAndAcceptsAFeatureBranch() {
        launch(["--fixture-create"])
        verifyBranchSelection()
    }

    func testAssistantAcceptsNamedBranchesWithoutPairedAccess() {
        launch(["--fixture-assistant-create"])
        verifyBranchSelection()
    }

    private func verifyBranchSelection() {
        let branch = app.textFields["code.task.branch"]
        let options = app.buttons["code.task.options"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertFalse(branch.exists)
        capture("Default branch settings")
        options.tap()
        XCTAssertTrue(branch.waitForExistence(timeout: 10))
        branch.tap()
        branch.typeText("main")
        XCTAssertTrue(app.staticTexts["Choose a new branch distinct from the base."].waitForExistence(timeout: 5))
        branch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        branch.typeText("feature/calendar")
        XCTAssertTrue(app.staticTexts["Choose a new branch distinct from the base."].waitForNonExistence(timeout: 5))
        XCTAssertEqual(branch.value as? String, "feature/calendar")
        capture("Named task branch")
        options.tap()
        XCTAssertTrue(branch.waitForNonExistence(timeout: 5))
        let summary = app.descendants(matching: .any)["code.task.branch.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.value as? String, "feature/calendar")
        capture("Branch summary")
        options.tap()
        app.buttons["Use automatic branch"].tap()
        XCTAssertTrue(app.staticTexts["Leave blank to create a gaia/ branch from main."].firstMatch.waitForExistence(timeout: 5))
    }

    func testOpenSharedWebLinkInTheSignedInWorkspace() throws {
        launch(["--fixture-workspace", "--fixture-related", "--fixture-turns"])
        let shared = app.buttons["Open shared session"].firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 10))
        shared.tap()
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertFalse(open.isEnabled)
        let input = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(try SessionLinkFixture.web("widget").absoluteString)
        XCTAssertTrue(open.isEnabled)
        open.tap()
        XCTAssertTrue(app.staticTexts["The agenda now updates."].firstMatch.waitForExistence(timeout: 10))
    }

    func testOpenRelatedSessionWithoutSubmittingAnAction() {
        launch(["--fixture-workspace", "--fixture-related", "--fixture-turns"])
        let parent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fix calendar dates'")).firstMatch
        XCTAssertTrue(parent.waitForExistence(timeout: 10))
        parent.tap()
        let activity = app.segmentedControls.buttons["Activity"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 8))
        activity.tap()
        let group = app.buttons["code.related.repositories"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["code.reply.pullRequests"].firstMatch.waitForExistence(timeout: 5))
        if !group.isHittable { app.swipeUp() }
        capture("Conversation and repositories")
        group.tap()
        let widget = app.buttons["code.related.open.widget"].firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["code.related.open.alerts"].firstMatch.waitForExistence(timeout: 5))
        capture("Related repositories")
        widget.tap()
        XCTAssertTrue(app.staticTexts["The agenda now updates."].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(widget.exists)
        let siblings = app.buttons["code.related.repositories"].firstMatch
        XCTAssertTrue(siblings.waitForExistence(timeout: 6))
        if !siblings.isHittable { app.swipeUp() }
        siblings.tap()
        XCTAssertTrue(app.buttons["code.related.open.calendar"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["code.related.open.alerts"].firstMatch.exists)
        XCTAssertTrue(widget.isSelected)
    }

    func testHostedCheckErrorStaysVisibleWithoutOpeningGitActions() {
        launch(["--fixture-assistant-review", "--fixture-hosted-check-error"])
        XCTAssertTrue(app.staticTexts["Workspace checks"].firstMatch.waitForExistence(timeout: 8))
        app.swipeUp()
        XCTAssertTrue(app.buttons["code.review.menu"].firstMatch.waitForExistence(timeout: 5))
        let failure = app.staticTexts["Hosted checks unavailable. Refresh to try again."].firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["code.review.merge"].exists)
        XCTAssertTrue(app.buttons["Refresh hosted checks"].firstMatch.exists)
    }

    func testAssistantOffersReadyOnlyForADraft() {
        launch(["--fixture-assistant-review", "--fixture-draft-pr"])
        let ready = app.buttons["Mark ready for review"].firstMatch
        openGitMenu(action: ready)
        XCTAssertTrue(ready.wait(for: \.isHittable, toEqual: true, timeout: 6))
        capture("Draft pull request actions")
        XCTAssertFalse(app.buttons["code.review.merge"].exists)
        ready.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 6))
        let confirm = app.buttons["code.confirm.ready"]
        if !confirm.exists || !confirm.isHittable { app.swipeUp() }
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(ready.waitForNonExistence(timeout: 5))
    }

    func testAssistantCanReviewAMergeWithoutSubmittingIt() {
        launch(["--fixture-assistant-review"])
        verifyMergeCancellation()
    }

    func testMergeRequiresTheExactBranchAndCanBeCancelled() {
        launch()
        let changes = app.segmentedControls.buttons["Changes"].firstMatch
        XCTAssertTrue(changes.wait(for: \.isHittable, toEqual: true, timeout: 10))
        changes.tap()
        verifyMergeCancellation()
    }

    private func openGitMenu(action: XCUIElement) {
        XCTAssertTrue(app.staticTexts["Workspace checks"].firstMatch.waitForExistence(timeout: 8))
        app.swipeUp()
        let toggle = app.buttons["code.review.menu"].firstMatch
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(action.exists)
        capture("Changes and review menu")
        toggle.tap()
        capture("Open git actions")
        XCTAssertTrue(action.waitForExistence(timeout: 4))
    }

    private func verifyMergeCancellation() {
        let merge = app.buttons["Review merge"].firstMatch
        openGitMenu(action: merge)
        capture("Pull request and checks")
        XCTAssertTrue(merge.wait(for: \.isHittable, toEqual: true, timeout: 6))
        merge.tap()
        let field = app.textFields["code.merge.branch"]
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 6))
        capture("Merge destination")
        if !field.exists || !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let confirm = app.buttons["code.confirm.merge"]
        if !confirm.exists { app.swipeUp() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCTAssertFalse(confirm.isEnabled)
        field.tap()
        field.typeText("fix/local")
        XCTAssertFalse(confirm.isEnabled)
        field.typeText("-time")
        XCTAssertTrue(confirm.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertFalse(merge.exists)
    }

    func testCreateShowsOnlyAvailablePermissionsAndStartingBranches() {
        launch(["--fixture-create", "--fixture-workspace-options"])
        let more = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let base = app.buttons["code.task.base"].firstMatch
        XCTAssertTrue(base.waitForExistence(timeout: 5))
        base.tap()
        let configured = app.buttons["code.task.start.develop"].firstMatch
        XCTAssertTrue(configured.waitForExistence(timeout: 8))
        configured.tap()
        let access = app.buttons["code.task.access"].firstMatch
        if !access.isHittable { app.swipeUp() }
        XCTAssertTrue(access.waitForExistence(timeout: 5))
        access.tap()
        XCTAssertTrue(app.buttons["Read only"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Full access"].exists)
        capture("Available permissions")
        app.buttons["Read only"].firstMatch.tap()
        capture("Selected starting branch")
    }

    func testSearchTheHostWithoutOverridingTheNewBranchName() {
        launch(["--fixture-create", "--fixture-workspace-options", "--fixture-live-branches"])
        let more = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        app.buttons["code.task.base"].firstMatch.tap()
        let search = app.textFields["code.task.branchSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("widg")
        let release = app.buttons["code.task.start.release/widget"].firstMatch
        XCTAssertTrue(release.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["code.task.start.main"].exists)
        release.tap()
        let automatic = app.staticTexts["Leave blank to create a gaia/ branch from release/widget."].firstMatch
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
    }

    func testSearchLocalRepositoriesThenReinspectTheNewStartingBranch() {
        launch(["--fixture-create", "--fixture-many-targets", "--fixture-live-branches"])
        let menu = app.buttons["code.repository"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let search = app.searchFields["Repository, host or branch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Calendar 12")
        let local = app.buttons["code.repository.local-12"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["code.repository.local-1"].exists)
        capture("Search local repositories")
        local.tap()
        let inspection = app.descendants(matching: .any)["code.task.checkout"].firstMatch
        let options = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 6))
        XCTAssertFalse(inspection.exists)
        XCTAssertFalse(app.buttons["Refresh checkout"].exists)
        options.tap()
        XCTAssertTrue(inspection.waitForExistence(timeout: 6))
        XCTAssertEqual(inspection.value as? String, "aaaaaaaaaa")
        app.buttons["code.task.base"].firstMatch.tap()
        let branch = app.buttons["code.task.start.develop"].firstMatch
        XCTAssertTrue(branch.waitForExistence(timeout: 5))
        branch.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'dddddddddd'"), object: inspection)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 6), .completed)
        capture("Inspected local branch")
    }

    private func dismissPromptKeyboard() {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 2) else { return }
        let hide = UIDevice.current.userInterfaceIdiom == .pad
            ? keyboard.buttons["Hide keyboard"].firstMatch
            : app.buttons["code.prompt.hideKeyboard"].firstMatch
        XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 5))
        hide.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    func testCleanCheckoutAndRefreshLiveInSettingsWithoutBranchControls() {
        // A host without optional branch or access capabilities still needs settings.
        app.launchArguments = ["--ui-test-documents", "--fixture-create", "--fixture-local-checkout"]
        app.launch()
        let options = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        let inspection = app.descendants(matching: .any)["code.task.checkout"].firstMatch
        let refresh = app.buttons["Refresh checkout"].firstMatch
        let prompt = app.descendants(matching: .any)["code.prompt"].firstMatch
        prompt.tap()
        prompt.typeText("Review calendar")
        XCTAssertTrue(app.buttons["Send"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        dismissPromptKeyboard()
        XCTAssertFalse(inspection.exists)
        XCTAssertFalse(refresh.exists)
        capture("Local task")
        options.tap()
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertEqual(inspection.value as? String, "aaaaaaaaaa")
        capture("Local checkout settings")
        refresh.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'bbbbbbbbbb'"), object: inspection)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 6), .completed)
        options.tap()
        XCTAssertTrue(inspection.waitForNonExistence(timeout: 5))
        XCTAssertFalse(refresh.exists)
        XCTAssertEqual(prompt.value as? String, "Review calendar")
    }

    func testCheckoutWarningsStayVisibleOutsideSettings() {
        launch(["--fixture-create", "--fixture-local-checkout", "--fixture-local-warnings"])
        let changes = app.buttons["Local changes (1)"].firstMatch
        XCTAssertTrue(changes.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["This host does not allow checks, direct shell access or restore."].exists)
        XCTAssertFalse(app.buttons["Refresh checkout"].exists)
        changes.tap()
        XCTAssertTrue(app.staticTexts["Agenda.swift"].waitForExistence(timeout: 5))
        capture("Local changes and disabled checks")
    }

    func testCheckoutFailureBlocksSendingUntilRetry() {
        launch(["--fixture-create", "--fixture-local-checkout", "--fixture-local-offline"])
        let warning = app.staticTexts["Couldn’t inspect the branch. Check that the Local Agent is connected."]
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        let prompt = app.descendants(matching: .any)["code.prompt"].firstMatch
        prompt.tap()
        prompt.typeText("Review calendar")
        let send = app.buttons["Send"].firstMatch
        XCTAssertFalse(send.isEnabled)
        dismissPromptKeyboard()
        app.buttons["Refresh checkout"].firstMatch.tap()
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertFalse(warning.exists)
        XCTAssertFalse(app.buttons["Refresh checkout"].exists)
    }

    func testChangedBaseRevealsNewStartingCommit() {
        launch(["--fixture-create", "--fixture-local-checkout", "--fixture-local-stale"])
        let prompt = app.descendants(matching: .any)["code.prompt"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        prompt.tap()
        prompt.typeText("Review calendar")
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        send.tap()
        let warning = app.staticTexts["The checkout changed. Review the latest commit before sending."]
        XCTAssertTrue(warning.waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let inspection = app.descendants(matching: .any)["code.task.checkout"].firstMatch
        XCTAssertTrue(inspection.waitForExistence(timeout: 6))
        XCTAssertEqual(inspection.value as? String, "bbbbbbbbbb")
        capture("Changed checkout")
    }

    func testSearchMoreThanTwoHundredBranchesAndKeepDefaultName() {
        launch(["--fixture-create", "--fixture-workspace-options", "--fixture-many-branches"])
        let options = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["code.task.branch"].exists)
        app.buttons["code.task.base"].firstMatch.tap()
        let search = app.textFields["code.task.branchSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("agenda-250")
        let result = app.buttons["code.task.start.feature/agenda-250"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        capture("Filtered branch list")
        result.tap()
        options.tap()
        let expected = "Leave blank to create a gaia/ branch from feature/agenda-250."
        XCTAssertTrue(app.staticTexts[expected].firstMatch.waitForExistence(timeout: 6))
    }

    func testManageGitHubOpensOnlyTheAssistantOnThisServer() {
        launch(["--fixture-assistant-create", "--fixture-workspace-options", "--fixture-capture-link"])
        let options = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        let link = app.descendants(matching: .any)["code.task.github"].firstMatch
        if !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        let fixtureHost = "documents.invalid"
        let expected = "https://\(fixtureHost)/integrations/github"
        XCTAssertTrue(app.alerts.staticTexts[expected].firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].firstMatch.tap()
    }

    func testFullAccessRequiresSeparateConsentAndCanBeCancelled() {
        launch(["--fixture-create", "--fixture-workspace-options", "--fixture-full-option"])
        let access = app.buttons["code.task.access"].firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 10))
        if !access.isHittable { app.swipeUp() }
        access.tap()
        let full = app.buttons["Full access"].firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 4))
        full.tap()
        let alert = app.alerts["Allow full access for this task?"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Allow full access"].exists)
        capture("Full access requires consent")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(access.value as? String, "Workspace access")
        XCTAssertFalse(app.buttons["Allow full access"].exists)
        access.tap()
        full.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Allow full access"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertEqual(access.value as? String, "Full access")
        access.tap()
        app.buttons["Read only"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Inspect code without changing files."].firstMatch.waitForExistence(timeout: 5))
        access.tap()
        app.buttons["Workspace access"].firstMatch.tap()
        XCTAssertEqual(access.value as? String, "Workspace access")
    }

    func testSwitchingRepositoryResetsGrantedTaskPermissions() {
        launch(["--fixture-create", "--fixture-workspace-options", "--fixture-full-option"])
        let access = app.buttons["code.task.access"].firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 10))
        access.tap()
        app.buttons["Full access"].firstMatch.tap()
        app.alerts.buttons["Allow full access"].firstMatch.tap()
        XCTAssertEqual(access.value as? String, "Full access")
        app.buttons["code.repository"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Widget'")).firstMatch.tap()
        XCTAssertEqual(access.value as? String, "Workspace access")
        access.tap()
        XCTAssertTrue(app.buttons["Read only"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Full access"].exists)
    }

    func testAdditionalRepositoryScopeRequiresDone() {
        launch(["--fixture-create", "--fixture-workspace-options"])
        let options = app.buttons["code.task.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        let scope = app.buttons["code.task.additional"].firstMatch
        XCTAssertEqual(scope.value as? String, "All eligible")
        let all = app.switches["code.task.allEligible"].firstMatch
        scope.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.50)).tap()
        let widget = app.switches["code.task.additional.widget"].firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 5))
        widget.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.50)).tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(scope.value as? String, "1 of 2")
        scope.tap()
        all.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.50)).tap()
        app.navigationBars["Additional repositories"].buttons["Cancel"].firstMatch.tap()
        XCTAssertEqual(scope.value as? String, "1 of 2")
    }
}
#elseif os(macOS)
import XCTest

@MainActor
final class MacPublicationUITests: XCTestCase {
    func testWorkspaceSettingsRevealTheLocalCheckout() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-documents", "--fixture-create", "--fixture-publication",
                               "--fixture-local-checkout"]
        app.launch()
        let options = app.buttons["code.task.options"].firstMatch
        let inspection = app.descendants(matching: .any)["code.task.checkout"].firstMatch
        let refresh = app.buttons["Refresh checkout"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        XCTAssertFalse(inspection.exists)
        XCTAssertFalse(refresh.exists)
        capture(app, "Local task")
        options.click()
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertEqual(inspection.label, "Starting commit, aaaaaaaaaa")
        capture(app, "Local checkout settings")
        refresh.click()
        XCTAssertTrue(inspection.wait(for: \.label, toEqual: "Starting commit, bbbbbbbbbb", timeout: 5))
        options.click()
        XCTAssertTrue(inspection.waitForNonExistence(timeout: 5))
        XCTAssertFalse(refresh.exists)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
#endif
