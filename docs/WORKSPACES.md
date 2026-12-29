# Files and workspaces

[Documentation](README.md) · [Sessions](SESSIONS.md) · [Browser sharing](SHARED-BROWSER.md)

## Find and edit a file

In **Files**, browse 250 paths per page or search the entire repository
by any part of a path, regardless of capitalization. Search results include
the path to distinguish duplicate names. **Files** in the **+** menu returns to your
search and page while the session version is unchanged. Refresh restarts
the search if the checkout changes. Paired
connections to older hosts may still transfer the complete tree initially.

With interactive access, choose **Files** (⌘O) or a document reference
under a discussion answer. Each file opens in a tab beside **Changes**.
Choose **+** then **Files** to open another file. On wide screens, continue the
conversation beside the file. On compact screens, switch between
**Files**, **Activity** and **Discuss**.

Tabs stay in opening order. The selected tab scrolls into view, and faded
edges indicate more tabs. To find a hidden tab or distinguish files
with the same name, choose **File options → [Open tabs](images/ipad-open-tabs.png)**. It lists full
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
device-only Keychain and is accessible only while unlocked. When you edit
a file or reopen a saved draft, your device may ask you to authenticate.
Autosave runs silently. If you cancel or your device locks, autosave pauses.
You can still edit. When closing a tab, choose **Unlock and Keep Draft** to
protect those edits locally. If the stored draft differs, compare the copies
before closing. **Close without deleting** leaves the stored copy untouched
when cleanup cannot confirm its identity. Choose **Retry** to resume local
protection without closing the tab. You can still save to the task if authorized.
After the key is upgraded, older versions of GAIA Code can no longer open
these drafts. Save or copy your edits before downgrading.

The encrypted record is bound to the endpoint, account and grant scope,
target, task and file. Disconnecting clears the in-memory credential.
A saved draft can remain on this device until a confirmed save or explicit
discard. A changed account, grant or deployment may make it inaccessible.

Servers without a draft scope and unavailable device protection leave the
editor usable with a warning. Copy edits before closing in that case.
Changes made immediately before termination may not have reached storage.
Command input, offline review notes and pairing credentials are not part
of file recovery.

## Commands and terminal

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

## Shared browser and app preview

[Browser sharing](SHARED-BROWSER.md) covers task browsers, Chrome installation and remote Computer control. Use **App preview** to run a saved entry in an isolated snapshot.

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

## Offline review

Choose **Open file** or press ⌘O and select an exported GAIA Code v1 detail
snapshot with a review, up to 1 MiB. Review changes, find lines, inspect
checks and select a diff line to write a note. On iPad and Mac each window
can compare multiple snapshots by switching between them in the sidebar.
Notes stay in memory per snapshot and diff line. **Share note** opens the
system share sheet for the repository name, revision, diff line number
and note. No source lines are included automatically.

Treat imported status and test output as unverified information from the
selected file. Local reviews cannot authorize commands or repository changes.

## Local Agent on Mac

On a Mac, **GAIA Code → Check Local Agent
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
reconnect settings remain under the menu app’s control.
