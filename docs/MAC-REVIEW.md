# GAIA Code Apple review

Review the native SwiftUI experience on iPhone, iPad and macOS. Reproduce issues before editing. Keep the shared Assistant review controls consistent and do not change existing account, approval or draft semantics. Use disposable fixtures for destructive operations. Return screenshots with device, window size, appearance, content size, test outcome and remaining uncertainties. Avoid account data and credentials in evidence.

## Build the matching pair

The local Swift package must be in a sibling directory named **ios**. Use a new parent directory if you already have a checkout with local work. GitHub access to the private app repository is required. Replace the branch heads with the exact revisions supplied in the accompanying handoff if they have moved.

~~~sh
mkdir -p "$HOME/Developer"
cd "$(mktemp -d "$HOME/Developer/gaia-review.XXXXXXXX")"
git clone --single-branch --branch feature/gaia-code-pilot https://github.com/gaia-framework/gaia-ios.git ios
git clone --single-branch --branch feature/gaia-code-pilot https://github.com/gaia-framework/gaia-code-apple.git gaia-code-apple
cd gaia-code-apple
git rev-parse HEAD
git -C ../ios rev-parse HEAD
xcodebuild -version
(cd ../ios && swift test)
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode -configuration Debug \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcrun simctl list devices available
open GaiaCode.xcodeproj
~~~

Use Xcode with the macOS and iOS 26 SDKs or later. Select **GaiaCode** in Debug and run on My Mac, a compact iPhone and an iPad. Minimum OS versions are macOS 14 and iOS or iPadOS 18.6. The unsigned build checks compilation. Use normal local development signing for running with Keychain or on hardware. Keep any local signing choices out of Git. Use a dedicated simulator and QA bundle for tests that terminate the app or modify drafts.

~~~sh
# Run once per disposable simulator. Set SIMULATOR_ID to the selected UDID.
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode \
  -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO test
~~~

## Check voice playback and interruption

Leave Xcode's Thread Performance Checker enabled. Start a call in the QA app,
let one reply finish, then interrupt the next reply while it is playing.
Check that the next reply starts cleanly. Hang up during playback and repeat
after a reply finishes. Check the test log for priority inversion warnings
even when the suite passes. The playback timer and graph commands should
both run at default priority.

## Connect to the running preview

1. Use the HTTPS origin supplied separately. In Safari open **/code** on that origin. Continue through the tunnel landing page if present. Use **Continue with Microsoft** and the owner's approved development account in Assistant. Leave the Assistant session signed in. Do not share credentials, codes, browser cookies or tokens.
2. The QA deployment has its own database. Wait a few seconds for the repository grants on first login, then choose **Check again** or reload. Reopen **/code** if the sign-in flow returned to Chat. If the target names differ from the ones below, stop and confirm the deployment before running anything.
3. Select **Pair GAIA Code**. Launch the native app without test arguments. Choose **Pair with GAIA** and enter the displayed HTTPS address ending in **/api/v1**. Confirm the example disappears. Use the **Copy** button beside **Pairing code** in Assistant and paste into the secure field. The web field masks the code by default. Choose **Connect**. Use a fresh code for each device within its displayed lifetime. Save offline work before pairing. The app uses a separate Code session and has no direct Microsoft sign-in.
4. If pairing fails, check the full API suffix, tunnel availability and expiry. An anonymous GET to **/api/v1/code/capabilities** should return 401. A 200 HTML page there is the wrong route. On expiry copy unsaved work, choose **Pair again** and reopen the session. Use **Disconnect** at the end. Revoke any leftover test sessions from Assistant.
5. The test owner runs the normal web frontend on port 3000 and the Code-enabled backend on 3001 behind the tunnel. A phone's localhost points to itself. No Mac backend, local agent, GitHub installation, or provider keys are needed for these managed repositories. Do not enable publication, change sign-in settings or add external network access for this review.

## Live test sequence

- **New session → GAIA Example App**. Ask “Inspect src/acceptance/acceptanceUrls.ts and docs/testing.md. Summarize URL handling, run the configured tests and make no edits.” Expect two acceptance tests. Switch among **Changes**, **Activity** and **Discuss**. Send a side question. Scroll up while output arrives, then use **Latest**. Test copying a code block and toggling wrapping. Check long paths and mixed old and new line numbers.
- **Files**. In a separate disposable session edit one line of docs/testing.md. Background the app, return, save and verify the review updates. Open the session on another paired device. Refresh the review, compare last turn and branch, and rerun checks. Do not overwrite a newer revision. With an unsaved draft in a QA build, terminate and reopen to test restoration. Record true OS suspension only if the runner observed it.
- **Routines → Check layout demo entry** or create a **Layout demo** session and request checks. This only tests file presence. In the completed task choose **Workspace tools → Extensions**, select a layout check, read the image and command, then choose **Run extension**. Reopen the extension sheet for each width. Expect matching viewport and content at 390, 820 and 1440 CSS pixels, zero missing alt labels and a screenshot. The report refers to the tested HTML page. Verify the capture fits the SwiftUI sheet independently.
- **Metrics library**. Request checks without edits. The failing sum test is intentional. In **Linked tasks** compare it with the passing example. Check failure details, narrow layouts, task switching, handoff confirmation and cancellation. Do not send an actual handoff into a non-test task.
- **GAIA Code web**. Start a disposable session and inspect the existing app without editing. The configured check verifies only its entry file. Open **Terminal → Debugger** on the managed target. Select Chromium with entry `apps/code-frontend/index.html` and breakpoint source `apps/code-frontend/src/pages/Access.tsx`, line 36 in the demo snapshot. Check the entry and source remain distinct. Start and confirm, inspect the paused frame, continue, request a capture and stop. Test stale output clearing after a new launch. The isolated app has no live sign-in or unrestricted Internet access.
- The preview has no hosted Git remote. Use synthetic tests for rebase and merge. Review and cancel destructive actions. Paired clients must never offer GitHub push or draft PR creation. Check these actions in the matching Assistant project with controlled responses.

## Interactive browser checks

Use disposable tasks and synthetic input on Mac, iPhone and iPad. Record the task revision before and after. Keep credentials out of the guest and all evidence.

1. Open the **Layout demo** HTML and check static styling. Open `apps/code-frontend/index.html` in **GAIA Code web** and check the JavaScript prompt and **View source**. Verify neither file starts a guest on open. With a local edit pending, check **Run app** is unavailable and the draft stays intact.
2. On a clean entry choose **Run app**. With a synthetic test page, tap a field, insert Unicode, send Enter, scroll and exercise Back, Forward and Reload. Check **Page text**, keyboard controls and VoiceOver. For a host without enhanced input, verify only supported actions are offered.
3. With a counter and field populated, turn **Live** off. Rotate, show the keyboard, resize the Mac window and try iPad split view. Check that resizing preserves both values, zoom leaves the CSS viewport unchanged and taps in the margins do nothing. On an idle-timeout host, leave the pane visible and idle for at least 315 seconds, then confirm the values remain and input still works.
4. Switch tabs and background the app. Check that polling pauses and returning reconnects without restarting. After actual expiry, verify a new run requires a tap. Test **Detach** and reuse, cancel replacing another debugger, then **Stop browser**. Verify a regular terminal can open afterward. Repeat with an existing terminal and check that stopping the browser preserves that terminal.

## Reproducible iOS fixtures

After installing a Debug build on a disposable simulator, run the example below. Replace the launch arguments with the desired set. Remove all fixture flags before any live test.

~~~sh
xcrun simctl launch --terminate-running-process "$SIMULATOR_ID" \
  org.gaiaframework.CodePilot --ui-test-workspace --guest
~~~

| Launch arguments | Exercise |
| --- | --- |
| `--ui-test-workspace --guest` | Choose Mobile layout and Run extension. The 419 px page intentionally exceeds its 390 px test viewport by 29 px. |
| `--ui-test-workspace --guest --fits` | Same steps, successful fit |
| `--ui-test-workspace --guest --viewport-mismatch` | Choose Mobile layout and run the extension. Expect a warning that the page used 980 px when the test requested 390 px, even though its content fits 980 px. |
| `--ui-test-conversation` | Long history, Latest, rotation, copy and wrap |
| `--ui-test-editor` | Editing and protected draft recovery |
| `--ui-test-documents` | Follow the README.md links to report.csv and index.html. Switch Preview and Source, then edit a Markdown block in Page and save to the fixture. |
| `--ui-test-documents --fixture-workspace --fixture-turns` | Open Fix calendar dates and verify Activity appears first. Compare Changes and Discuss, then return to Activity. Change the model, switch to Discuss and back, send a task, select another model and queue one follow-up. Confirm Up next and stop both. Try the debugging consent menu and change models before sending. |
| `--ui-test-documents --fixture-workspace --fixture-turns --fixture-history` | Compare the session model in Changes with the first sent message’s context menu. Check that opening and closing the inspector uses the same trailing position in a wide window. |
| `--ui-test-documents --fixture-activity --fixture-effort --fixture-tools` | Open the tool group and inspect the patch, output and context. Type a follow-up in landscape and change Standard from Low to High. Check that the draft remains and the earlier run still reports Low. |
| `--ui-test-documents --fixture-activity --fixture-effort --fixture-policy --fixture-tools` | Filter models, choose Focused and Extra high, then check the Session and Auto scopes in Permissions. Submit the test request and revoke the grants. |
| `--ui-test-documents --fixture-create --fixture-effort` | The workspace opens New session automatically. Choose a reasoning level and allow debugging. Switch models and check that the consent clears. Cancel to return to the workspace. |
| `--ui-test-documents --fixture-activity --fixture-running --fixture-question` | Type a reply, choose Local time, resume the draft and close the sheet. Reopen and choose Local time to send. Add `--fixture-skip` to check skipping, or `--fixture-lost-answer` to check recovery. |
| `--ui-test-documents --fixture-voice --fixture-activity --fixture-effort --fixture-running --fixture-question` | Check Voice commands, start the simulated call, reply to the question and confirm that mute and end remain available. |
| `--ui-test-documents --fixture-activity --fixture-running --fixture-lost-stop` | Stop the task. After the automatic refresh, check for one timed stop status, no stale warning and an expandable work log. |
| `--ui-test-documents --fixture-activity --fixture-scale` | Jump to the first message, switch to Changes and back to Activity, then return to the latest message. Check that the draft survives. |
| `--ui-test-documents --fixture-activity --fixture-running --fixture-approval` | Inspect the proposed tools and approve once. Reopen with --fixture-reject and --fixture-lost-approval to verify recovery after a lost rejection response. |
| `--ui-test-documents --fixture-activity --fixture-assistant-review --fixture-running --fixture-effort` | In the shared Assistant review, queue a request, choose Stop and cancel. Confirm the queue is intact, then choose Stop both and verify a single composer returns. |
| `--ui-test-documents --fixture-browser` | Open launch.html for the JavaScript prompt. Try Run app from launch.html, index.html or App.tsx. Check the simulated counter, text and viewport. |
| `--ui-test-documents --fixture-browser --fixture-shared-terminal` | Check that Stop browser leaves the simulated shared terminal open. |
| `--ui-test-documents --fixture-next-revision` | Open README.md twice to verify the same tab reads the updated heading. |
| `--ui-test-documents --fixture-routines` | Build a workflow, refresh, and remove the last routine. |
| `--ui-test-documents --fixture-routines --fixture-assistant` | Check the shared Assistant scheduling form with synthetic data. |
| `--ui-test-linked --saved-checks` | Linked reviews and saved checks |
| `--ui-test-workspace` or add `--rebase` | Merge resolution or rebase decisions |
| `--ui-test-workspace` with one of `--debugger`, `--project-launch`, `--browser-debugger` | Adapter controls, separate source, browser evidence |

The document fixtures use a private in-memory session and intercept their own requests. The browser fixture draws sample captures and echoes actions. It cannot verify actual JavaScript, field focus, browser history or lease expiry. The routine fixtures accept reads only. For a real Mac draft recovery check, run the signed editor tests, then use a disposable pairing to edit a sample file, quit and reopen it. Verify the draft can be recovered only in that scope. Disconnect the test pairing after use.

## Focus the second pass

- On Mac, open a workspace with pinned, recent and archived sessions. Expand a project, select a task and search for another task. Clear the search, try a term with no matches and clear it again. Refresh and resize the window. Check that project rows remain indented, clearing the search restores the selected task, and the console shows no reentrant table view warnings. With a delayed first project response, check that archived tasks never flash in Recent. If the project request fails, verify that loaded sessions remain available and Reload projects works.

- In **GaiaCode/Views**, start with **Pairing/PairingForm**, **Offline/Workbench**, **Sessions/SessionBrowser**, **SessionDetail**, **SessionHistory**, **SideDiscussion**, **LinkedTasks**, **Editor/FileEditorView**, **Workspace/GuestExtensionsView** and **Terminal**. Inspect **Components/ReadingTimeline**, **Models/DebuggerDraft** and **ViewModels/Sessions/SideDiscussionViewModel** for state changes. Check shared **../ios/Sources/GaiaCodeReview** controls and **../ios/Sources/GaiaSDK** when behavior differs across clients.
- Check compact width, iPhone landscape with keyboard, iPad split view and resizing, narrow Mac windows, native toolbar and sidebar behavior, light and dark mode, increased contrast, Reduce Motion, accessibility text sizes, VoiceOver order, keyboard focus, return and cancel actions. Check ⌘0, ⌘S, ⌘Return and ⇧⌘R where applicable. Verify user reading position survives incoming output.
- Use Instruments for long history, repeated debugger captures, large diffs and switching sessions. Confirm sensitive content does not appear in sidebar previews, the wrong session or attachments. Record live and fixture results separately. The final UI polish still needs a physical repeat, VoiceOver and profiling. An iOS background transition alone cannot establish OS suspension.
