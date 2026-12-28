# GAIA Code for Apple platforms

[Architecture and contributor guide](ARCHITECTURE.md) · [Mac and device review guide](docs/MAC-REVIEW.md)

Local preview for iPhone, iPad and Mac. This independent SwiftUI app uses
one multiplatform target, its own bundle identifier and the Swift package
products GaiaSDK and GaiaCodeReview. It never loads an Assistant keychain.

## Run

Place the unreleased Apple SDK worktree at `../ios` relative to this directory.
Use Xcode with the iOS 26 and macOS 26 SDKs or newer to build the availability-gated views.
Open `GaiaCode.xcodeproj`, select **GaiaCode**, and run on macOS 14 or newer
or an iOS or iPadOS 18.6+ simulator. The local Swift package dependency is
temporary. Pin a compatible published SDK release before distribution.

## Project layout

The shared GaiaCode scheme builds the multiplatform app. Its synchronized
folders mirror the Apple Assistant project. Add files to the folder for
the appropriate target.

- **GaiaCode/GaiaCodeApp.swift** starts the scene and defines Mac menu commands.
- **Views** groups screens by feature, including pairing, sessions, offline
  review, workspace tools, terminal and file editing.
- **ViewModels** owns observable session, discussion, offline review and
  editor state, including the draft recovery lifecycle.
- **Models** holds review snapshots, tool selection and draft identity.
- **Services** handles file access, the live editing interface and protected
  draft storage. GaiaSDK owns authenticated HTTP and request validation.
- **Components/Editor** shares gutter layout between AppKit and UIKit.
- **GaiaCodeTests** checks review import, session ordering and expiry,
  conflict handling, encrypted storage and account isolation.
- **GaiaCodeUITests** exercises the iOS and iPadOS pairing sheet and actual
  source editor. The Debug-only preview host serves sample files in memory.
  Its local draft uses the normal device protection path with a separate
  preview identity. The UI tests never require a GAIA account.

Run the shared scheme’s tests on a disposable iPhone or iPad simulator
with Product → Test. To run from a terminal, replace the simulator ID below
with the identifier of an available simulator.

~~~sh
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode \
  -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO test
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode \
  -destination 'platform=macOS' -configuration Debug CODE_SIGNING_ALLOWED=NO build
(cd ../ios && swift test)
~~~

## Connected sessions

In Assistant, choose **More → Code → Pair app** (or open `/code` on the web) and request
a one-time code. In the dedicated app, choose **Pair with GAIA**, enter
the issuing server’s HTTPS API address ending in `/api/v1`, and enter
the code. Local development also accepts HTTP on loopback. Use only
trusted deployments. Connect before opening local files as pairing
replaces the offline workspace, including unsaved local notes.
Before disconnecting, check each edited file for **Draft saved on this
device**. If recovery is unavailable, copy your edits while you still
have access. Check **Session options** for the current access deadline.
The foreground app renews eligible access near that deadline while in use
or while the selected task is active. It checks again when you return or
submit a message, sharing simultaneous renewal requests. A temporary connection
failure schedules a retry while the current grant is valid. No message is
resent automatically. Idle windows, revocation and the server’s maximum
lifetime can end access even while a task is running.
Choose **Pair again** and use a fresh one-time code. The server address is
prefilled for this reconnect. Reopen the session to continue from its saved history.

Select a session to open **Activity**, or choose **New session**. If you left
an unsent question in **Discuss**, reopening that session resumes the question.
Open **Changes** to review the diff, add a comment
on the revision or a file and line, rerun checks, and inspect the exact
commit or push before approving it separately. Actions depend on the
server’s permissions and the latest session state. Confirm GitHub pushes and
draft pull requests in Assistant. Pairing never delegates GitHub publication.
If the server offers multiple coding models, select one when creating the
session. To continue coding in the same conversation, choose **Activity**
or **Request changes**. Tap the model name beside **Code** to choose a
model for your next task. Switching requires server permission and multiple
available models. You can still adjust reasoning on a single model if
the server offers that option. Models with the same display name show
their full identifiers. The model changes when the task starts and remains
selected for subsequent tasks. Switching keeps the session and its messages.
Expand the repository in **Changes** to see the current session model.
To check which model received an earlier request, long-press your message
in Activity or right-click it on Mac. The menu shows the recorded identifier
when available. On Mac, choose **Select text…** to copy part of a prompt.

In **Activity**, choose **Reuse prompt** under your message or **Quote
reply** under a completed answer. Each action appends to the current task’s
draft and places the cursor at the end. Review the result before choosing
**Send task** or **Queue follow-up**. If the message won’t fit, your draft
stays unchanged.

Search **Model settings** by provider or model name. Expand a reasoning
summary in Activity to see it beside the associated work. Select
**Reasoning** for the selected model. **Automatic** restores its default.
Unsent reasoning choices stay with their models, including in the queue
and linked-task handoffs. Choose **Inspect run details** to check the
recorded model and effort. The context indicator shows the latest request’s
usable input separately from cumulative run totals.

### Speech and task calls

Open **Settings** in the sidebar to check the account and server, follow
the system theme or select light or dark, and choose **Provider**, **Model**
and **Voice** separately for **Read aloud** and **Voice calls**. Changing
the provider selects its first usable model and that model’s default voice.
Choices stay on this device for the paired server and account. If a
provider goes offline, choose a different provider or wait for it to
return. Under a saved answer, use Copy, Read aloud,
Stop or **… → Inspect run details**. The selected speech provider receives
the saved answer when you request playback.

Choose **Start with voice** in a blank new session after checking its
repository, host, base branch, coding model and permissions. For a local
target, wait for the checkout inspection. In Activity, open **Call history**
and choose the date of a saved call. **Task status** shows a receipt from the
coding agent, and **Voice assistant** identifies a spoken reply.
Under a transcript, use Copy or Add to
draft. The speaker plays the original voice recording when available
and turns into Stop during playback. Adding text appends it without sending.

**Start call** requests microphone access. The selected voice provider
receives task history and your input. GAIA saves transcripts and assistant
audio with the task. Use the bar above Activity to mute or end the call.
On supported models, its keyboard button lets you type to the voice
assistant separately from your coding draft. Live transcripts appear
beside task updates. The controls stay available as you open Files,
switch to Changes or use the terminal. You can still answer questions
and review tool approvals on screen. Open **Voice commands** for examples
before or during a call.

- “Code task, check the calendar” submits work with the current task
  permissions. Activity opens when GAIA creates the task and the call continues.
- If asked to confirm a read-back, check the words before saying
  “Confirm instruction” or “Cancel instruction”.
- “Code status” asks for progress. “Code answer” followed by your reply
  answers a single question. For grouped questions it drafts an answer to
  the current spoken question and advances. “Code skip question” skips one.
- Say “Code previous question” or “Code next question” to move within a group.
  “Code review answers” reads back the voice drafts. “Code submit answers”
  submits them together. If you changed a reply in the sheet, use **Submit all**
  there to include the on-device edits.
- Mute or end the call directly in a question or tool approval sheet. Ending
  the call keeps the sheet open and your replies available for review.
- If asked to authorize an eligible tool, say “Approve” or “Reject”
  followed by the exact confirmation phrase. Review publication on screen.

Ending the call or leaving it stops microphone capture. Submitted coding
work can continue. Check Activity before repeating a command after an
interruption. A server without Code speech keeps text workflows available.

### Agents and workspaces

When creating a task, choose **Subagents** for independent assignments
or **Agent team** for coordinated work. Delegation starts off. The same
choice applies to tasks you start by voice.

- **Shared workspace** is the default when supported. Workers edit the
  task files together. Revision checks protect newer changes.
- **Separate worktrees** lets the lead inspect each draft before importing
  it. For a linked local checkout, temporary server worktrees contain
  only files shared by the lead and worker drafts.
- **Advice only** leaves file access with the lead.

In **Activity**, select a worker to read its assignment and public
conversation, inspect file changes, or check its own context usage.
The context ring in the composer still refers to the lead.

### Changes and follow-ups

If you have pending file edits, choose **Review edits** to reopen the file,
or **Keep draft on device** to close it after protecting the draft locally.
Local drafts are excluded from the next task. Save changes to the task
first if you want the agent to use them.

While the agent is running, **Queue** can hold one follow-up with its own
model. The running task keeps its model. Choose **Up next** to read the full accepted prompt. The follow-up runs
after the current turn succeeds. Stopping also cancels queued work.
Open **Permissions** on supported targets to allow debugging for a single
turn or the session. The default is off. **Auto** appears only for the
listed operator-approved tools. A queued task uses the session’s existing
permissions and cannot request additional access. **Revoke** disables
both session grants. Pending approval requests still need a decision.
Changing models clears one-turn consent. Switching away clears unsent
permission changes.
If a request is unconfirmed, check the task before choosing **Retry**.
Retry uses the original request, including its model and attempt.

Review code blocks using **Wrap lines** or horizontal scrolling,
then use **Copy code** to copy the source without the Markdown fence.
Scroll up in a discussion or terminal to read previous output. **Latest**
returns to the newest response. Command-Return submits a question or task.
Command-Shift-R requests changes from a review. Command-S saves a file.

When the server offers **Routines**, open one and check its target,
host, branch, prompt and model before choosing **Run once**. Checks-only
routines skip inference. The resulting session opens for review without
automatic commits or publication. Manage schedules in Assistant. Running
a routine once leaves existing schedules unchanged.

When available, choose **Routines → Run a workflow** to combine 2–8 approved
routines. Add prerequisite routines first. Toggle additional **After** links
to make a step wait for passing checks. Required links stay on. Verify the
targets, models and instructions, then confirm **Start workflow**. Independent
steps can run two at a time. A failure blocks dependent steps. Closing the
sheet leaves work running. Reopen it to refresh, review individual tasks,
or cancel pending steps. Active tasks continue when you cancel.

If a routine lists **Required checks**, the latest run of that checks
routine must pass before you can start. Use **Refresh checks** after
running the prerequisite. You can still inspect earlier runs while waiting.

Use **Recent runs** to reopen up to five previous tasks for that routine.
The saved checks describe the task at its last update. Open it to review
the evidence without starting another run.

**Workspace checks** applies to the revision shown in the section. **No check
results** means this revision has no recorded test outcome. Choose **Run
checks** when available. **Checks incomplete** means at least one check
has no final outcome and none reported a failure. **Checks failed** means
at least one check explicitly failed. Choose **View output** on that
check, fix the issue and rerun. **Checks passed** requires a recorded
pass for every check. A partial diff still blocks publication. A changed
local worktree needs fresh checks even if a previous revision passed.

After pushing to a linked GitHub repository, **GitHub checks · Last push**
shows hosted checks for that specific commit. Pending checks refresh every
30 seconds while visible. Use the refresh button after a new check starts.
Local work may differ from the last push and needs its own checks.

Choose the correct host and branch before starting. A target labeled
**Local Agent · device name** uses an already approved checkout on that
device. Selecting it cannot grant access to a new local folder. Device
targets allow review, approved checks and authorized file edits. They
cannot run arbitrary commands, start a terminal or restore a checkpoint.
A separately granted **Debugger** can work on an isolated snapshot.
Check the displayed starting commit before sending. Local edits stay in the
original folder. A changed worktree requires a new review. The app checks
on focus and periodically when the server supports worktree verification.

On Mac, use **GAIA Local Agent → Grant Code repository** in the separate
menu bar app. Link the generated configuration on the trusted host, then
choose the grant and **Connect for Code**. Disconnect before revoking.
GAIA Code keeps its own read-only sandbox. iPhone and iPad only connect
to approved remote targets.

**Interrupted tasks.** If a blocked task offers **Inspect retained
changes**, inspect the saved files and review the diff. **Verify retained
checkout** separately checks the reviewed revision before returning the
session to review. Run checks again before committing. No interrupted
command or prompt is retried automatically.

To continue on another client, choose **Share session ID** in review,
then **Open shared session** on the destination. Sign in or pair on the
same server first. A pasted Code web link also works. The app uses its
session ID only, without visiting the destination URL, transferring
credentials or starting a second run. The server rechecks your access.

In **Files**, browse 250 paths per page or search the entire repository
by any part of a path, regardless of capitalization. Search results include
the path to distinguish duplicate names. **Files** in the **+** menu returns to your
search and page while the session version is unchanged. Refresh restarts
the search if the checkout changes. Paired
connections to older hosts may still transfer the complete tree initially.

Larger reviews include **Filter changed paths**, which searches the new
and previous names of renamed files. Reviews with more than 30 files
start folded. Use **Show more files** or filter to find a specific edit.

Use **+** beside **Projects** to create a Code project. Long-press a project
or session, right-click on Mac, or open its **…** menu. Rename a project,
pin a session or choose **Move to project**. Servers that advertise session
renaming also let you edit a session title while the agent is working.

When the agent asks a question, open **Reply requested**. Choose a suggestion
or write your own reply. Switching to a suggestion keeps your typed draft.
Choose **Continue your draft** to return to it. Use the up arrow on iPhone
or iPad, or **Send reply** on Mac (⌘Return), to send your choice.

**Close** keeps the question and your draft in the current session. **Skip
question** dismisses it without sending a reply. If you already chose or
typed a reply, confirm before discarding it. A late reply may start a
follow-up. Skipping never does. **Activity** shows answered and skipped
questions. If the connection drops, the app checks the latest question
before offering to retry.

When several questions arrive together, use the arrows beside **1 of 3**
to switch questions. Each keeps its own draft and **Undo skip** brings
back a skipped answer. Open **Review** to edit any response. **Submit all**
becomes available once every question is answered or explicitly skipped.
Submitting answers never approves a tool. Voice drafts fill untouched
questions. **Restore voice draft** returns to the spoken reply after a local edit.

On a paired server that provides a draft scope, grouped drafts use the
device-only Keychain and can reopen after a restart. Disconnecting clears
these drafts for that account. If draft storage is unavailable, keep the
current session open while answering.

**Activity** opens automatically when you select a running session or one
with a pending question. Expand **Working for** or **Worked for** to see
progress and tool updates. The latest update stays visible during a run.
**Reasoning summary** appears when the server provides a public summary.
Each summary expands independently at the point where it arrived. When a
run has more than one, the cards show their order.
Compaction markers remain in the turn history. Use **… → Inspect run details**
to see status, times, model, run ID and any reported token counts.

Expand a group of tool calls to review individual files, statuses and commands.
Select an edit to see its captured diff or a command to see its output.
These details load on demand. Use the separate file button to open the
current version when editing is available. Copy a command or its output
using the button beside it.

When the latest turn reports context use, the ring in the composer shows
how much of the input budget the last request used. Tap or click it for
the percentage, token counts, output reserve and capture time. **≈** marks
an estimate. VoiceOver can read the percentage without opening the details.
Missing samples and samples older than the
last compaction show as unavailable in **Inspect run details**. Run totals
are cumulative and never used to estimate context.

**Approval requested** opens the proposed tool actions for this task.
Review the repository, branch and host along with each action before
choosing **Approve once** or **Reject**. Closing the sheet leaves the request
pending. If a decision cannot be confirmed, the app reads the latest state
without automatically repeating your decision. Replying to a question
does not approve a tool action.

Send a follow-up from **Activity**. While the agent is running, the send
control changes to **Queue follow-up**. Only one follow-up can be queued for
that run. Its text appears above the keyboard until the server processes it.
**Stop task** asks for confirmation. If work is queued, **Stop both**
cancels the current task and its follow-up. If the connection drops during
Stop, GAIA Code checks the task before offering a retry. Expand **Stopped
after** to review any recorded activity.

**Request changes** on the **Changes** tab still provides model selection
and debugging options on supported hosts.

**Changes** opens the branch diff. Select a comparison, then expand a file for original
and current line numbers. Use the comment button on a current branch line
to start a review note. **Unstaged** and **Staged** offer per-file actions
when allowed. For a modified text file in a complete comparison, the paired
client can also show **Stage hunk** or **Unstage hunk** beside a range.
Review the path and range before confirming. If the index or comparison
changed, refresh the session before selecting a range again. A commit
approval still covers the complete reviewed diff, including unstaged changes.
On Mac, use **Show more lines** to reveal the rest of a long hunk.

Switch between **Code** in **Activity** and **Ask only** in **Discuss**
from the composer or the session tabs. Coding can change files and run
checks. Questions are read-only. Discuss uses the session model
even if you have selected another model for a draft or queued follow-up.
Each mode keeps a separate draft. Return inserts a line break. Use the up arrow or press
⌘Return in the composer to ask. Choose **Expand composer** for more writing
space. Collapsing it keeps the draft. You can keep typing while GAIA answers.

Activity starts at the latest messages. Scroll up to read earlier messages
and down to return to the latest reply. Messages load as you scroll, and
your draft stays in the composer.
If a page fails to load, choose **Retry** to request that page again.
Use **Earlier voice messages** inside **Call history** for longer recordings.

Use **+** in the inspector to open **Changes**, **Checks**, **Files**,
**Terminal** or **Side chat** when your workspace allows them. Selecting
an open tool returns to its tab. Scroll the tab row for more documents.
Closing a terminal tab detaches it. Use **End terminal** to discard the
isolated copy. Side chat and Discuss use the same conversation and draft.

When there’s room on Mac or iPad, use the inspector button at the right
end of the session tabs (⌥⌘I) to keep changes, a file or a browser preview
beside the conversation. Close the inspector from the same position. Drag the divider
handle to resize it, or double-click or double-tap the handle to reset its
width. On iPad, tap the sidebar icon next to the sidebar menu to hide
the session list. Tap **Sessions** at the top left to bring it back without
closing the file. On Mac, use the sidebar button in the toolbar. With a
keyboard, press ⌘0 to toggle the session sidebar.

On iPhone and in narrower windows, switch between the tabs to read the diff
and continue writing. Use Back to return to the list. Unsent prompts stay
in memory for their session in this paired workspace. Closing the window,
disconnecting or losing access can clear them. The sidebar
menu contains **Refresh** and **Disconnect**.

**Load older sessions** retrieves another page when available. Search covers
loaded sessions only. On servers supporting archives, use the menu on an
inactive session to archive it. Expand **Archived** to restore a session.
A new task revision automatically returns the session to the active lists.

With interactive access, choose **Files** (⌘O) or a document reference
under a discussion answer. Each file opens in a tab beside **Changes**.
Choose **+** then **Files** to open another file. On wide screens, continue the
conversation beside the file. On compact screens, switch between
**Files**, **Activity** and **Discuss**.

Tabs stay in opening order. To find a hidden tab or distinguish files
with the same name, choose **File options → Open tabs**. It lists full
paths with the most recently used first. Selecting an open file returns
to its working copy. Use **Reload file** on a clean reader to fetch the
latest version.

- **Markdown** opens as a document with headings, lists, tables and code.
  Select a relative file link to open another tab in the same task.
  External links and embedded images stay inert.
  Choose **Edit → Page** to edit one block at a time. **Done** returns to
  the page inside your draft. Only **Save** writes to the repository.
  Use **Source** for raw syntax and unsupported blocks. The preview
  accepts up to 512 KiB and 5,000 blocks.
- **CSV and TSV** open as a grid. Select a cell for its address and text,
  then open the value bar for the complete field. Formulas stay literal.
  The grid accepts up to 4 MiB and displays at most 5,000 rows, 128
  columns and 100,000 cells. Source retains the complete response.
- **HTML** uses a private static WebKit preview. Inline styling and embedded
  images work. Scripts, navigation, external files and network access are
  blocked. A page that needs JavaScript may offer **View source** and
  [**Run app**](#run-an-app-in-the-browser-pane). Opening the file alone
  never starts the app.

Choose **Source** for plain text or **Edit** to change a file. The source
editor numbers logical lines and leaves wrapped continuations unnumbered.
The software keyboard includes undo, redo and find. On a Mac use ⌘F.
While switching tabs, each open source editor keeps its own text, cursor,
scroll position and undo history. Source and Page share one working copy.

**Save** updates one file on the task. You can edit two files, save the
first and return to the second with your edits intact. Before each save,
Code checks access, the task and review revisions, and the file itself.
If the only task updates were confirmed saves from this window and the
second file is unchanged, you can save it directly. If the base changed
unexpectedly, choose **Compare**. Keeping your edits uses the latest
version as the new base. Review and incorporate any remote changes
yourself before choosing **Save** again.

If a save is unconfirmed, choose **Check again** to read back the file.
This check never resubmits your edit. If a confirmed save leaves a local
draft behind, choose **Retry cleanup** to retry only the local deletion.

For a managed target granting single commands without a shell,
**Run command** executes a single confirmed command on the remote host
and shows output and exit status.
Do not reissue commands after a lost receipt until the outcome is verified.

For a target offering an interactive shell, choose **Terminal**. Each
session gets one temporary isolated shell snapshot with no network access.
The shell retains its working directory and environment across lines.
Use **Ctrl+C** to interrupt, **Detach** to leave it running, or **End
terminal** to discard the snapshot immediately. Reopen with the same
paired credential before the session expires. The terminal shows the
idle timeout when supplied by the host. Terminal changes stay in the
snapshot. Use **Files** for lasting edits.

The window holds its own Code credential in memory. Use **Disconnect**
to request revocation before closing it. If disconnected offline, server
access may remain valid until expiration.

## Share a browser

Open **Browser** in a paired task to share a page or take control.
See [Browser sharing](docs/SHARED-BROWSER.md) to set up desktop Chrome
without the Store, ask for an open tab in plain English, use `@chrome` or share tabs manually.

## Run an app in the browser pane

In **Files**, open a saved HTML, JavaScript, JSX, TypeScript or TSX entry
and choose **Run app**. This requires a shell grant and a browser adapter
that accepts the entry. Resolve any unsaved changes to the entry first.
Running uses the isolated task snapshot and never saves your draft.

Use the globe in the tab strip to return to the browser. A running browser
is reused. Stop it before starting a different entry. If a different
debugger is running, you can cancel the replacement and leave it alone.

- **Capture page** refreshes the image. **Browser options → Live** requests
  repeated captures. With Live off, a visible pane still checks in on hosts
  that report an idle timeout. **Page text** shows the host's text summary
  when available.
- On hosts with input support, tap a field, type test data into **Insert
  test text**, then choose **Insert text**. Use **Send Enter** to submit
  or **Send key** for Tab and other keys. Never enter credentials.
  In compact layouts, find Back, Forward and Reload in **Browser options**.
- **Fit pane** follows the available space on hosts with responsive previews.
  Choose **Desktop** for a 1280 × 720 viewport. Zoom magnifies the capture
  without resizing the page. Drag at normal size to scroll or zoom in to pan.
- **Detach** leaves the guest running until the host expires it. **Stop
  browser** ends the app and closes a dedicated preview session. A shared
  terminal stays open. If a reply is lost, check the page before repeating
  input. After expiry, choose **Run app** to start again.

## Managed workspace tools

These tools require a paired session and a managed target that grants
interactive access. Their availability depends on server capabilities.

- In **Changes**, choose **Revision range** to compare any two distinct
  saved revisions of this task. Select the base, a checkpoint, a commit
  or the current review in either direction. Switch back to **Branch**
  for line comments or **Staged** and **Unstaged** for staging.
- In **Workspace tools → Extensions**, select an approved extension.
  Review the pinned image and command before choosing **Run extension**.
  The guest runs in an isolated copy without network access. Browser
  reports show viewport and content widths, missing image descriptions
  and a capture when available. Treat guest content as untrusted.
- In **Workspace tools → Merge file**, select a text file to compare with
  the configured source branch. Inspect the base, current file, incoming
  file and auto merge. Wide windows show a reference alongside the editor.
  Choose **Auto merge** and **Review conflict at line…** to compare a
  block against its common base. **Keep current** or **Use incoming**
  replaces only that block in the draft. Repeat for each conflict, or
  edit the draft directly. Remove any remaining conflict markers and
  select **Review save**. Confirm **Save resolution** only after
  reviewing the entire file. The server checks both the original file
  and the source tip. A save updates this task only. Rerun its checks.
  Merge edits stay in this window and are separate from protected file
  drafts. If a save is unconfirmed, copy edits before closing and reload.
- In **Workspace tools → Rebase branch**, review the task head, original
  base and target tip for a clean, unpublished task branch. For a text,
  binary or rename conflict, choose **Task** to use the replayed commit
  or **Target** to use the upstream version including earlier replayed
  commits. All listed paths in a rename group move together. Choose
  **Preview choices** until the plan is ready. Review all previous
  choices before selecting **Review rebase** and **Apply rebase**.
  Applying rewrites the task branch. It leaves the remote untouched.
  Refresh the review and rerun checks before publishing.

## Debug with a paired workspace

For one agent-assisted turn, choose an eligible target, open **Permissions**
using the shield and enable **Allow debugging this turn**. This permits
the model to inspect variables, output and page text in isolation.
Changing the model, reasoning level or destination resets consent. Queued requests do
not carry consent. The review shows browser captures with their labels
and snapshot revisions. The app does not save these images to Photos.

For manual debugging, open **Terminal → Debugger** on a managed target
or **Debugger** on a Local Agent with a debug snapshot grant. The server advertises the available adapters
and extensions on this lease. The app installs no language tooling. The
guest runs an isolated copy. A local snapshot grant does not allow commands
on the originating computer.

Choose **.NET · Debug** for stepping through source and inspecting locals.
In **.NET · Release**, compiler optimizations can remove variables or
combine lines. A breakpoint on such a line may never be reached. For a
prebuilt DLL, include the matching portable PDB and runtime configuration
in the snapshot.

1. Select the adapter and choose **Program** or **Tests** when offered.
   Type the repository-relative path or choose **Browse entry files**.
   The picker filters each page by the selected adapter’s extensions.
   Search by folder or filename to narrow the list. Picking a new entry
   clears the previous source and lines. Set any breakpoints afterward.
   For an HTML entry or a .NET project, set **Breakpoint source**
   to a repository-relative source file such as `src/App.tsx` or
   `Program.cs`, or use **Browse breakpoint sources**. Breakpoint lines
   apply to that file. At a stop, the
   debugger shows the selected frame and keeps the entry file visible.
   Choose **Start debugger** and confirm. The last launch fields are
   stored in this device’s Keychain when the server provides an account
   scope. **Forget settings** removes them. A saved launch never runs
   automatically.
2. Inspect the reported pause reason and use **Continue**, **Step over**,
   **Step in**, **Step out** or **Pause**. Confirm **Restart** to rerun.
   **Stop** ends the program and leaves the isolated shell open.
3. In **Breakpoints and source**, open a file from the stack, choose one
   with existing breakpoints or enter a different path. Select lines in
   **Reviewed source** or type comma-separated numbers. Conditions accept
   simple comparisons such as `count >= 3`. Apply changes before switching
   files. Reviewed files can differ from edits made in the temporary shell.
4. Select a thread or stack frame when paused. Inspect variables with
   children and add or remove watches for paths such as `cart.total`.
   Use **Exception handling** to pause on supported exceptions.
5. For a browser launch, **Capture** takes a picture inside the guest.
   **Pin for comparison** keeps one reference image in the open inspector.
   Choose a point or enter coordinates and press **Click** while running.
   The reference disappears when you close the inspector.
6. Detach to leave the lease running. After a lost reply, reconnect to
   inspect the state before issuing another action. The displayed options
   depend on the selected adapter and host permissions.

## Linked tasks

**Check a group of tasks** runs checks across 2–8 reviews on servers offering
saved groups. Select tasks, then choose **Run selected checks**. A request
receipt means the server accepted work. Choose **Refresh results** to see
the actual outcomes. Use **Resume unchanged checks** after reconnecting.
This reuses the original request IDs and skips reviews whose revision or
version changed. **Forget group** clears the saved group without cancelling
tasks or removing the independently saved two-task comparison.

On servers with projects and review access, choose **Linked tasks** from
the sidebar. Pick two distinct active tasks, optionally narrowing the
list to a Code project. The picker uses loaded sessions. Use **Load
older sessions** in the sidebar if a task is missing. Archived tasks
return to the active list when a newer version arrives.

Compare saved revisions, changed files, agent summaries and check output.
The panels stack on narrow screens. Open either task for the full diff.
**Rerun checks** runs one task’s checks. **Rerun both checks** sends two
independent requests. If only one succeeds, its result remains visible.
Use **Retry request** for an unconfirmed operation to reuse its original
request ID, or **Refresh** to read the latest state before deciding again.

On paired servers with saved checks, **Rerun both checks** first saves
the latest pair for your account. On another device, select **Open last
check pair** to load both reviews, even if those tasks are outside the
current sidebar page. **Resume pending checks** reuses the saved request
IDs only for tasks that still match the saved version and revision.
**Forget pair** removes the saved link across devices. It leaves task
history and running checks alone.

Choose **Prepare handoff here** on the receiving task. Write instructions
or explicitly insert and edit the other task’s last summary. Check the
destination, model and contents before selecting **Send handoff**. Only
the approved text goes to the destination agent. This starts a new turn
in that task. It never merges worktrees or publishes changes. Queued
turns, interrupted sessions and scheduled routines cannot receive a
handoff. Local destinations require a fresh worktree check.

## Recover an interrupted edit

**Unsaved edits** may still be in memory. Wait for **Draft saved on this
device** in each edited file before leaving the app. **Saved to the task**
indicates a server save. When closing a changed tab, choose **Keep Draft**
to protect the edit locally, **Save** to update the task when available,
**Discard changes** to remove this file’s edits, or **Cancel** to return.
If local protection fails, keep the tab open and retry or copy your edits.

After a restart, pair again with the same account and server, reopen the
task and select each file. The tab list, cursor and undo history last
only for the editing session. Code restores protected text automatically
when the authorized target, review revision and file revision still
match. For an older draft, choose **Compare** to inspect the versions
before using or discarding it. Reopening a draft never submits a change.

The app encrypts draft contents with AES-GCM in Application Support and
excludes that directory from backup. The encryption key stays in the
device-only Keychain and is accessible only while unlocked. The encrypted
record is bound to the endpoint, server-provided account and grant scope,
target, task and file. Disconnecting clears the in-memory credential.
A saved draft can remain on this device until a confirmed save or explicit
discard. A changed account, grant or deployment may make it inaccessible.

Servers without a draft scope and unavailable device protection leave the
editor usable with a warning. Copy edits before closing in that case.
Changes made immediately before termination may not have reached storage.
Command input, offline review notes and pairing credentials are not part
of file recovery.

## Offline review

Choose **Open file** or press ⌘O and select an exported GAIA Code v1 detail
snapshot with a review, up to 1 MiB. Review changes, find lines, inspect
checks and select a diff line to write a note. On iPad and Mac each window
can compare multiple snapshots by switching between them in the sidebar.
Notes stay in memory per snapshot and diff line. **Share note** opens the
system share sheet for the repository name, revision, diff line number
and note. No source lines are included automatically.

## Boundaries

Treat imported status and test output as unverified information from the
selected file. Local reviews cannot authorize commands or repository changes.
Terminal input is line-oriented. On a Mac, **GAIA Code → Check Local Agent
Status** requests a read-only XPC handshake from the independent Framework
menu app. Both apps must be signed by the same team, with Local Agent login
startup enabled. Development builds without a team remain remote-only.
The Mac sandbox permits lookup of only the Local Agent status service via
a temporary Mach lookup exception. Confirm entitlement eligibility and
distribution review before shipping. No iOS entitlement is requested.
**Check for Local Agent Updates** requests a check through that authenticated
channel. Review the result and approve the update in the independent menu.
The app cannot provide a package or installer URL. For externally managed
installations, follow your administrator’s update process. Code grants and
reconnect settings remain under the menu app’s control. Signed distribution
and full cross-device handoff qualification remain outstanding.

## Multi-file fixture checks

Run [MultiFileUITests](GaiaCodeUITests/MultiFileUITests.swift) on a
disposable simulator with working Keychain access.

~~~sh
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode -configuration Debug \
  -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO \
  -only-testing:GaiaCodeUITests/MultiFileUITests test
~~~

The Debug arguments `--ui-test-documents --fixture-multifile` provide
empty `Alpha.txt` and `Beta.txt` plus `File01.txt` through `File12.txt`.
The tests switch between edits, relaunch, discard one draft, check the
other, save two files in order and navigate twelve tabs. Adding
`--fixture-changed-sibling` simulates a separate change to Beta after
Alpha saves, so Beta must enter review.

To check iPad animation stalls, run
`testChangedSiblingRequiresReviewBeforeSaving` three times in succession
on the same simulator with `-test-iterations 3`, then run
`testTwelveFilesKeepTheFirstTab`. Check the XCTest log for missed
animation completion notifications while typing, changing tabs and
searching. After the session opens, its loading indicator should leave
the view hierarchy even when the review stays mounted behind an editor.

Each test supplies a fresh UUID in `GAIA_EDITOR_TEST_SCOPE` and reuses
it across its own launches. The sample server resets on process restart.
Draft recovery uses the app’s protected local storage. Verify real paired
writes, physical suspension and signed package recovery separately.

## Physical suspension qualification

Run `GaiaCodeUITests/EditorUITests/testProtectedDraftSurvivesObservedSuspension` on each
unlocked iPhone and iPad with no debugger attached. Leave the device on its Home
Screen while XCTest waits up to 90 seconds. Require an actual pass in the test
report. A skip means there was no evidence of suspension, including on a simulator.
The test uses a local editor fixture and verifies the draft and save receipt.
Keep the background and process termination tests separate. For a release, also
exercise a disposable paired repository and verify the session, revision and
single server write after returning to the editor.

### Observing a detached editor on hardware

If XCTest keeps the app running, use two development-only copies with
distinct bundle identifiers. Give each a separate build directory. Install
only the test builds on an unlocked device. Run these steps on the iPhone
and the iPad separately.

1. Build the editor copy with an isolated application identifier. For
   the in-memory test, launch it with `--ui-test-editor`. For the live
   test, pair it with a disposable workspace, open a text file and note
   the task ID, version, review revision and current file content.
   Keep credentials out of command-line arguments and logs.
2. Launch the editor independently using `xcrun devicectl device process
   launch --device "$DEVICE" "$EDITOR_ID"`, without a debugger or a
   start-stopped flag. Record the PID. Build a separate UI test runner
   from the second copy. In this companion runner, get the already running
   app via `XCUIApplication(bundleIdentifier: editorID)`. Do not call
   `launch()` on it.
3. Type a unique change into `source.editor`. Wait for `editor.protected`
   and retain the full edited string. Press Home once and let iOS decide
   when to suspend the process. Record the state observed by the companion.

   ```swift
   XCUIDevice.shared.press(.home)
   let suspended = app.wait(for: .runningBackgroundSuspended, timeout: 90)
   let terminated = app.state == .notRunning
   app.activate()
   try XCTSkipUnless(suspended && !terminated, "No confirmed suspension")
   ```

4. Confirm the same PID after activation. Check that the editor value
   exactly matches the captured string, then tap `editor.save` once.
   For a live checkout, refetch the same task and file. Verify the full
   saved text, a version increase of one, a changed revision, and exactly
   one file write request. A pause in a timer may corroborate suspension
   but cannot establish it by itself.
5. Remove both QA bundles and revoke the disposable pairing. Keep only
   the redacted state transitions, timings and result counts in evidence.

## Distributing the Mac desktop build

Use the Apple Developer Program team authorized for this product. The Account Holder
creates Developer ID Application and Developer ID Installer certificates using CSRs
from the signing Mac. Keep the matching private keys on that Mac. Archive the
Release scheme for macOS with hardened runtime enabled, then export a Developer ID
signed GaiaCode.app using Xcode's direct distribution workflow. Check the bundle
identifier in the packaging script before changing it in Xcode.

The Mac app stores the draft encryption key and debugger launch preferences in
the Data Protection Keychain. Use development signing for Debug and a matching
Developer ID provisioning profile for direct distribution. Preserve
`GaiaCode-macOS.entitlements` in both configurations. The sole Keychain group
must expand to the app’s signed identifier. A QA bundle with a different identifier
gets its own group. Keep certificates, profiles and team settings out of Git.

Set `GAIA_TEAM_ID` and run
`bash scripts/package-macos.sh /path/GaiaCode.app --verify-only` on the exported
app before notarization. This checks the signature, embedded profile presence,
private Keychain group, sandbox, file and network permissions and debugging status.
Use `--verify-previous-payload` only when rehearsing an upgrade from a historical
package that may predate Keychain support. This mode cannot create an installer.
Run `EditorDraftStoreTests` with development signing to exercise the real Keychain.
Confirm draft recovery across launches on the signed build before distributing.

Store notarization credentials interactively with `xcrun notarytool store-credentials`.
Set `GAIA_TEAM_ID`, `GAIA_INSTALLER_IDENTITY` (the complete Developer ID Installer
name with team suffix) and `GAIA_NOTARY_PROFILE` (the Keychain profile name).
Run `bash scripts/package-macos.sh /path/GaiaCode.app /path/GaiaCode.pkg` on
the release Mac. This submits the signed installer to Apple. Only an accepted,
stapled package that passes Gatekeeper assessment is copied out. Test the exact
package on a clean Mac before publishing. The Local Agent uses its own package.
The packager stages a private copy with mode `0755` for directories and executables
and `0644` for ordinary files. It expands the signed installer and checks those
permissions and the app signature before notarization. A valid signature alone
does not ensure that a regular user can launch a root-owned app. Use
`--verify-payload` on an expanded GaiaCode.app to repeat the check.
Development signing remains sufficient for local device tests.

### Upgrade rehearsal

On a Mac with Xcode and `GAIA_TEAM_ID` set, run as a regular user with two
stapled packages from that team. Increase both the marketing version and build
number for the second package.

```sh
bash scripts/test-macos-packages.sh /path/previous.pkg /path/candidate.pkg
```

This verifies the installer signatures, notarization tickets, bundle signatures
and versions, then rehearses replacement, rollback and removal on a temporary
APFS volume. It checks that unrelated data and a sibling app fixture survive.
It leaves the host Applications folder and Installer receipts alone. For release
qualification, repeat the lifecycle with macOS Installer on a clean guest and
verify the installed receipts, versions and app launch.
