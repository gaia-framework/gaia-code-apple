# Sessions and activity

[Documentation](README.md) · [Files and local workspaces](WORKSPACES.md) · [Browser sharing](SHARED-BROWSER.md)

## Start in chat or choose a repository

On supported servers, **New session** defaults to **None · Chat only**.
Ask a question, plan a change or clarify requirements without opening files
or running commands. To work with files from the first message, choose a
repository under **Destination**. Older servers require a repository.

To continue a chat with repository access, choose **Choose repository**
above the reply field. A suggestion is optional. Verify the repository,
host, starting branch and permissions, then send the first task. This
keeps earlier messages in the same session. Cancelling leaves the chat
unconnected. Start another session to switch repositories.

## Open a session from Assistant

In Assistant, open a session under **More → Code** and choose **Open in
GAIA Code**. The link carries only the session ID. The receiving window
checks the session on its current paired server. If the window has no
pairing, pair with the server that owns the session. If the app cannot
open, **Open in browser** is offered when the administrator configured
a secure Code web address. Sign in there separately. You can also use
**Share session ID** and **Open shared session**.

## Pairing and access

Without a remembered device, each new window starts at **GAIA Code**. Choose **Open offline review**
to read a saved session JSON file locally. To connect, follow the steps below.

In GAIA Assistant on iPhone or iPad, choose **More → Code → Pair GAIA Code**.
On the web, choose **Code → Devices → Pair GAIA Code**. Request a one-time
code for this device. In the dedicated app, choose **Pair with GAIA**, enter
the issuing server’s HTTPS API address ending in `/api/v1`, and enter
the code. Local development also accepts HTTP on loopback. Use only
trusted deployments. Connect before opening local files as pairing
replaces the offline workspace, including unsaved local notes.
Before disconnecting, check each edited file for **Draft saved on this
device**. If recovery is unavailable, copy your edits while you still
have access. Check **Session options** for the current access deadline.
On Mac the ellipsis menu stays in the main toolbar when the sidebar
is hidden. Open Settings from the [gear beside the sidebar toggle](images/mac-sidebar.png)
or press Command-Comma.

With **Stay signed in** off, the foreground app renews eligible access near that deadline while in use
or while the selected task is active. It checks again when you return or
submit a message, sharing simultaneous renewal requests. A temporary connection
failure schedules a retry while the current grant is valid. No message is
resent automatically. Idle windows, revocation and the server’s maximum
lifetime can end access even while a task is running.
Choose **Pair again** and use a fresh one-time code. The server address is
prefilled for this reconnect. Reopen the session to continue from its saved history.
To review connected clients on the web, open **Code → Devices → Paired sessions**.

A temporary window holds its own Code credential in memory. Use **Disconnect**
to request revocation before closing it. If disconnected offline, server
access may remain valid until expiration.

### Stay signed in

On supported servers, **Stay signed in** is off by default. Turn it on only
on a device you trust. Enter a recognizable name. In GAIA Assistant, open
**More → Code → Paired devices**. Check the account and server and compare
the name and six digits. Approve only a request you started. Choose **I
approved this device** in Code. If the Keychain is unavailable you can
continue temporarily. You can still open offline reviews while disconnected.

The server sets the number of days a device can remain inactive. An
administrator may allow **Stay signed in until removed** as a separate choice
during approval. Both options remain subject to revocation and current access.
Closing all windows, quitting or restarting leaves a trusted installation
paired. A visible but unattended window, background polling and a running
task cannot keep the trusted connection alive. Interact with the app or
return to the window to reconnect. Its next active window proves the device key, checks the current
task list and reopens a permitted task. An unsent text draft can return
when the same task and account still have writing access. Check history
before sending. Reconnection never sends a prompt, command or approval.

For a sensitive action, sign in again to the same account in GAIA Assistant
and use **Verify again** on that device. In Code, choose **Reconnect after
verification** and review the action again. Reconnecting never grants
additional repository or desktop privileges.

**Sign out and forget this device** ends trusted access in every window using
that installation. Save edits in other windows first. When offline, the app
removes the usable key and keeps a removal request for delivery. Use **Retry
removal** or remove the installation in Assistant if you cannot reconnect.
Use Assistant to remove a lost device. Signing out of the authorizing
Assistant session can also end linked access. Running tasks are separate.
Use the task’s stop action if it should not continue.

## Import a GitHub repository for Managed Docker

If your server enables imports, open **Settings → GitHub repositories**
or choose **Add or manage GitHub repositories** in **New session**.
Both work before you have a repository. Use **Manage GitHub connection**
to connect or update access in GAIA Assistant. Credentials stay with
Assistant. The app does not ask for a personal token.

1. Search by owner or repository. Check the full name and visibility,
   then choose **Import**. Confirm only if the GAIA server can store the
   repository and its Git branch history, including private content.
   New tasks use the default branch unless you choose another.
2. In **New session**, select **Choose** next to the imported repository.
   Review the host, starting branch and permissions before sending the task.
   Importing alone starts no work and grants no publishing permission.
3. In the repository’s actions menu, **Refresh** updates the source for
   new tasks. **Remove** makes existing sessions for that import unavailable.
   It leaves the original repository on GitHub intact. You can remove an
   import even if GitHub is disconnected.

## Repository and host

Choose the repository and check its **Host** before starting.
**Managed Docker** runs commands in Docker against a server-managed checkout.
**Local Agent · device name** uses an approved repository on the named
computer. Selecting it cannot grant access to a new local folder. With
ordinary workspace permissions, local tasks can review files, perform
authorized edits and run approved checks. They cannot run arbitrary
commands, start a terminal or restore a checkpoint.
A separately granted **Debugger** can work on an isolated snapshot.

The app checks the local branch automatically. Open **More settings** (…)
beside **Host** to review the **Starting commit**, see whether the working
tree is clean or choose **Refresh checkout**. Local changes, unavailable
checks and connection problems appear even with settings closed. Expand
**Local changes** to see which edits will stay in the original folder.
If the base changes before sending, review the updated commit before retrying.

During a session, a changed worktree requires a new review. The app checks
on focus and periodically when the server supports worktree verification.

On Mac, use the separate GAIA Local Agent menu bar app. For a single
repository, choose **Grant Code repository**, link its configuration on
the trusted host, then choose the grant and **Connect for Code**. For
several trusted projects, choose **Grant Code folder**, review the detected
repositories and approve only the intended folder. Choose **Connect for Code**
in its menu to review the metadata sent to the paired server and sync
eligible grants when the server allows it. Rescan to include new clones.
Disconnect before revoking. The Code app on iPhone, iPad or Mac cannot
expand a local grant by itself.

### Choose task permissions

**New session → Permissions** shows the modes advertised for the selected host.
Changing repository resets these choices.

- **Read only** allows inspection and questions. File edits, shell commands,
  debugging, publishing and write delegation are disabled.
- **Workspace access** is the ordinary default. Work stays subject to
  the selected repository and host permissions.
- **Full access** requires an eligible paired client, server authorization
  and a separate confirmation for a typed task. On a Mac host, use a
  temporary Code connection with **Save in Keychain** off and explicitly
  enable full access. Commands can act as the signed-in user, read files
  outside the repository and use credentials on that computer. This can
  bypass publishing restrictions. Disconnect the agent to end access.
  Saving or reconnecting a normal session never enables this option.

## Task branches and GitHub

Choose **New session** and check **Repository** and **Host**. For a long
list, search by repository, host or branch.

- Select **Starting branch** directly to list existing Git branches offered by that host.
  Search by name and choose the branch you want to build on. Opening
  the picker requests a fresh list. If the host can’t list branches, the
  picker offers the configured choices and a retry. Local Agent normally
  offers only its configured branch. On a compatible Mac the person
  connecting the agent can opt into other local branches for that connection.
  Changing the starting branch triggers a new local checkout inspection.
- Open **More settings** (…) beside **Host** to name the new **Task branch**. Leave it blank for
  `gaia/<session-id>` or enter a name such as `feature/calendar` when
  supported. An override stays visible when you close settings. Choose
  **Use automatic branch** to restore the default. Voice uses the same
  selection. Both Managed Docker and Local Agent use the selected task
  branch. Its name cannot change the repository, base, host or GitHub permissions.

Under **More settings**, open **Additional repositories** and leave **All eligible repositories**
on to make the approved group available when requested. Turn it off to
use only the primary repository or choose up to 15 others. Choose **Done**
to apply your selection or **Cancel** to keep the previous scope. Availability
alone does not start any work.

Open **Settings → Manage GitHub connection** to manage the account in
Assistant on the same server. The link contains no pairing credential.
The same link appears in **More settings**. Connecting GitHub does not
change the host’s permissions.

Ask in chat for the work and specify the repositories, branch names and
whether to keep pull requests in draft. Open **Changes** to inspect the
diff and workspace checks. For manual control, use **Git and review**.
Each manual write requires a separate decision. Only actions enabled
for the current checkout, session and device appear.

1. After checks pass, use **Review commit** to save the reviewed changes
   on the task branch. The commit stays on its host until you approve a push.
2. If available, choose **Review push**. Check the GitHub repository,
   branch and commit before approving.
3. Choose **Review draft pull request**, enter a title and confirm the
   base branch. A draft opens against that base on GitHub.
4. When the changes are ready for reviewers, choose **Mark ready for review**.
5. If your administrator enabled merges, use **Review merge**. Verify
   the destination, pull request and commit, then enter the exact task
   branch name. The final confirmation changes the shared base branch.
   GitHub checks, required approvals and branch protections still apply.

Pairing alone does not grant publication. The server must enable GitHub
for that repository and allow paired clients to publish. If only Assistant
has access, open the same session there. If a checkout, branch or pull
request changes, refresh and review it again. After a lost response, check
the session and GitHub before retrying. After merging, you can still ask
follow-up questions. Start a new session to publish additional changes.

### Follow up on a draft in chat

After pushing on **Managed Docker** or **Local Agent**, use the
main task conversation to ask whether GitHub checks passed for the
pushed commit, even before opening a pull request. If GitHub reports
no checks, the result is unknown.

When an administrator enables GitHub publishing in chat, you can ask
the coding agent in your own words to mark the linked draft ready for
review. This can notify reviewers. To merge the pull request into its base
branch, authorize the agent to merge in a separate chat request. You can
also use **Changes → Git and review** for either action.

The agent uses typed tools bound to the task’s repository and pull request.
Availability depends on the host grant, paired client permissions, reviewed
revision, branch and checks. GitHub’s required approvals and branch
protections still apply.

## Organize sessions

On iPhone, go back to the session list. On iPad and Mac, show the sidebar.
If the server supports projects, choose **+** beside **Projects** to
create one. A session’s menu offers **Move to project** and **Pin**.
A project’s menu also offers **Pin project**. Expand a folder to see
its sessions. Pinned sessions stay in **Recent** and in their project.

Search loaded sessions by title, repository, branch, host, model, project
name or a partial session identifier prefixed with #. Choose **Active**
to find work in progress, or **Needs you** to find blocked or failed tasks,
reviews with failed checks, questions and approvals. A stopped task's last
question no longer counts. Counts reflect the current search. Tap a selected filter
again or choose **Clear filter** to return to the folders and recent
sessions. Clear the search field to browse all projects.

A **Completed** session can still have changes to review. In a unified
diff, removed lines use the original file’s line numbers. Other lines
use the updated file’s numbers. Switch to the split view to compare
both versions side by side when space allows.

## Recover from a failed task

Open the session in Activity or Changes. **View changes** opens the saved diff
when one is available. A saved edit and a successful verification are separate
results. If verification did not finish, **Retry check** asks for confirmation
and runs only the configured check against the reviewed revision. A completed
check that reported failure uses **Rerun checks**. A changed local worktree,
missing permission or missing check can make retry unavailable. Refresh and
inspect the latest result before deciding what to do next.

**Continue** focuses the composer for new instructions in this session.
Nothing runs until you send them. **Acknowledge failure** clears the current
alert and keeps the task in Recent. **Undo acknowledgment** restores the alert.
A later failure, question or approval can still require attention. **Archive**
moves an inactive task out of Recent and the filtered counts. Clear the filter
and expand **Archived** to restore it. Acknowledgment does not change a check
result, approve a tool or discard changes.

Upgrade the GAIA Framework server first. Recovery actions appear when the server
advertises support and supplies details for the failure. Older servers retain
their existing review controls.

## Models and prompts

Select a session to open **Activity**, or choose **New session**. If you left
an unsent question in **Discuss**, reopening that session resumes the question.
Open **Changes** to review the diff, rerun checks and inspect the exact
commit or push before approving it separately. **Add note** saves a note
with the revision or a file and line in GAIA. It doesn’t post a comment
to GitHub. Actions depend on the
server’s permissions and the latest session state. See
[Task branches and GitHub](#task-branches-and-github).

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

## Attach media

In the composer, choose **+** and select **Photo Library** or **Choose files…**. The selected model and the server determine which images, audio or video can be attached. Review the tray before sending. Attachments go with the next task or queued follow-up. Steering an active run accepts text only.

## Messages, activity and context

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

The context ring shows how much of the input budget the last request used.
During a run it sits beside the running model. Once the task finishes,
it returns to the composer. Tap or click it for
the percentage, token counts, output reserve and capture time. **≈** marks
an estimate. VoiceOver can read the percentage without opening the details.
Missing samples and samples older than the
last compaction show as unavailable in **Inspect run details**. Run totals
are cumulative and never used to estimate context.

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

Review code blocks using **Wrap lines** or horizontal scrolling,
then use **Copy code** to copy the source without the Markdown fence.
Scroll up in a discussion or terminal to read previous output. **Latest**
returns to the newest response. Command-Return submits a question or task.
Command-Shift-R requests changes from a review. Command-S saves a file.

## Questions and approvals

When the agent asks a question, open **Reply requested**. Choose a suggestion
or write your own reply. Switching to a suggestion keeps your typed draft.
Choose **Continue your draft** to return to it. In a short landscape window,
the [reply stays above the keyboard](images/iphone-landscape-reply.png) while you type.
Tap **Hide keyboard** to see the suggestions again. Use the up arrow on
iPhone or iPad, or **Send reply** on Mac
(⌘Return), to send your choice.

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

**Approval requested** opens the proposed tool actions for this task.
Review the repository, branch and host along with each action before
choosing **Approve once** or **Reject**. Closing the sheet leaves the request
pending. If a decision cannot be confirmed, the app reads the latest state
without automatically repeating your decision. Replying to a question
does not approve a tool action.

## Follow-ups and steering

If you have pending file edits, choose **Review edits** to reopen the file,
or **Keep draft on device** to close it after protecting the draft locally.
Local drafts are excluded from the next task. Save changes to the task
first if you want the agent to use them.

When available, **Steer** sends text to the running task using its current
model. **Queue** schedules one follow-up using the model selected in the
composer. Expanding or collapsing the composer keeps your draft and
attachments. Choose **Up next** to read the accepted follow-up.
Open **Tool approvals** in the task form or **Permissions** in the
composer on supported targets to allow debugging for a single
turn or the session. The default is off. **Auto** appears only for the
listed operator-approved tools. A queued task uses the session’s existing
permissions and cannot request additional access. **Revoke** disables
both session grants. Pending approval requests still need a decision.
Changing models clears one-turn consent. Switching away clears unsent
permission changes.
If a request is unconfirmed, check the task before choosing **Retry**.
Retry uses the original request, including its model and attempt.

A queued follow-up starts after the current turn succeeds. Its text stays
above the keyboard until the server processes it.
**Stop task** asks for confirmation. If work is queued, **Stop both**
cancels the current task and its follow-up. If the connection drops during
Stop, GAIA Code checks the task before offering a retry. Expand **Stopped
after** to review any recorded activity.

**Request changes** on the **Changes** tab still provides model selection
and debugging options on supported hosts.

## Speech and task calls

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
Under a transcript, use Copy or Add to draft. The speaker plays the original
voice recording when available and turns into Stop during playback. Paging
through call history stops its recording while Read aloud can continue
playing a saved answer. Adding text appends it without sending.

**Start call** requests microphone access. The selected voice provider
receives task history and your input. GAIA saves transcripts and assistant
audio with the task. Use the bar above Activity to mute or end the call.
On supported models, its keyboard button lets you type to the voice
assistant separately from your coding draft. Live transcripts appear
beside task updates. The controls stay available as you open Files,
switch to Changes or use the terminal. You can still answer questions
and review tool approvals on screen. Open **Voice commands** for examples
before or during a call. Mute and End call stay above the examples while
a call is active. Closing the guide keeps the call and its mute setting.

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

## Agents and workspaces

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

## Projects and navigation

Use **+** beside **Projects** to create a Code project. Long-press a project
or session, right-click on Mac, or open its **…** menu. Rename a project,
pin a session or choose **Move to project**. Servers that advertise session
renaming also let you edit a session title while the agent is working.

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

To continue on another client, choose **Share session ID** in review,
then **Open shared session** on the destination. Sign in or pair on the
same server first. A pasted Code web link also works. The app uses its
session ID only, without visiting the destination URL, transferring
credentials or starting a second run. The server rechecks your access.

**Interrupted tasks.** If a blocked task offers **Inspect retained
changes**, inspect the saved files and review the diff. **Verify retained
checkout** separately checks the reviewed revision before returning the
session to review. Run checks again before committing. No interrupted
command or prompt is retried automatically.

## Changes and checks

**Changes** opens the branch diff. Select a comparison, then expand a file for original
and current line numbers. Use **Add note** on a current branch line
to start a review note. **Unstaged** and **Staged** offer per-file actions
when allowed. For a modified text file in a complete comparison, the paired
client can also show **Stage hunk** or **Unstage hunk** beside a range.
Review the path and range before confirming. If the index or comparison
changed, refresh the session before selecting a range again. A commit
approval still covers the complete reviewed diff, including unstaged changes.
On Mac, use **Show more lines** to reveal the rest of a long hunk.

Larger reviews include **Filter changed paths**, which searches the new
and previous names of renamed files. Reviews with more than 30 files
start folded. Use **Show more files** or filter to find a specific edit.

**Workspace checks** applies to the revision shown in the section. **No check
results** means this revision has no recorded test outcome. Choose **Run
checks** when available. **Checks incomplete** means at least one check
has no final outcome and none reported a failure. **Checks failed** means
at least one check explicitly failed. Choose **View output** on that
check, fix the issue and rerun. **Checks passed** requires a recorded
pass for every check. A partial diff still blocks publication. A changed
local worktree needs fresh checks even if a previous revision passed.

**Git and review → Publication details** shows the destination, pull request
state and commit when available. **View PR** opens the linked pull request.
Hosted checks appear separately from local workspace results.
Each task links to one pull request. In **Linked tasks**, expand either
task’s pull request to compare it with the other. Open the task to act on it.
Use the copy button beside a short commit
ID to copy its full value. Review the complete ID and destination in the
confirmation sheet before approving an action.

After pushing to a linked GitHub repository, **GitHub checks · Last push**
shows hosted checks for that specific commit. Pending checks refresh every
30 seconds while visible. Use the refresh button after a new check starts.
Local work may differ from the last push and needs its own checks.

## Routines and workflows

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

## Linked tasks

On servers that allow a chat to start work in another approved repository,
each repository gets its own session, branch, checks and pull request.
In the parent session’s **Activity**, select the repository count to
open a sheet of workspaces, hosts, branches, checks and pull requests.
The selected repository has a checkmark. Choose its name for its diff,
another repository for its session or a PR number for GitHub. In a child
session, open **Repositories** in **Activity** to return to the parent or
another related repository. **Switch repository** in **Changes** opens
the same list. Groups with more than six repositories support search.
The file total requires a count for each repository. A passing workspace
summary requires passing checks from every repository. Refresh the parent
to update these snapshots. Links in replies are enabled only when they
match a linked pull request for this session or one of its children.

**Recent** groups delegated sessions under a visible parent. Search for
an individual session to open it directly. A child that needs attention
or whose parent is unavailable remains independently visible.

Open **Linked tasks** to compare any two sessions. Expanding a pull request
shows its status and GitHub link. Open the individual session to review
its full changes or take an action. Publishing one task leaves the
others unchanged.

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
