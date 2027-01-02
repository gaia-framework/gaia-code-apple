# Apple architecture

One SwiftUI application target supports macOS, iPhone and iPad. [GaiaCodeApp](../GaiaCode/GaiaCodeApp.swift) owns scene startup. Keep platform layout and native editor integration in views. The companion Swift package supplies GaiaSDK and GaiaCodeReview. The app pairs independently of the personal Assistant.

| Layer | Responsibilities |
| --- | --- |
| [Views](../GaiaCode/Views) | Navigation, sheets, accessibility, focus and platform-specific editor adapters |
| [Components](../GaiaCode/Components) | Shared presentation such as the editor gutter |
| [View models](../GaiaCode/ViewModels) | Observable session state, draft transitions, save conflicts and offline review |
| [Models](../GaiaCode/Models) | Values for revisions, file identity, selection and snapshots |
| [Services](../GaiaCode/Services) | File access, storage, Keychain and live workspace operations |

## Session navigation

[SessionBrowser](../GaiaCode/Views/Sessions/SessionBrowser.swift) passes
the loaded sessions and `.sidebar(search: model.filter)` to
`GaiaCodeReview.SessionOrganizer`. The SDK's `SessionGroups` matches
project names and task fields before building Pinned, Projects, Recents
and Archived. Active and Needs you use the same search and exclude archived
sessions. The Assistant uses the embedded mode and supplies its own filters.
Attach `.codeSessionNameDialogs()` to the sidebar itself so the naming
dialog keeps its draft if the keyboard moves a lazy row off screen.

The [sidebar watcher](../GaiaCode/ViewModels/Sessions/SessionBrowserViewModel+Sidebar.swift)
polls summary pages while the sidebar is visible in the foreground and a
different session is running, queued or stopping. It waits 15 seconds
between reads, or 60 seconds after a transient failure or when more than
500 rows are loaded. It updates only newer versions of existing background
rows in place. The selected conversation keeps its own detail updates.
Polling leaves the paging cursor, drafts and access renewal timer alone.

Activity opens first. The paired review loads the authorized detail and
verifies the worktree on every pane. The patch and hosted checks mount
when the review becomes visible and stay mounted across pane changes
for that revision. A changed or unreachable worktree and refresh errors
still expose recovery controls. The inspector remembers whether it was
beside Activity or Discuss. Each mode keeps its own draft. Reopening a
session with an unfinished question restores Discuss, even during a run.

The shared GaiaCodeReview question sheet keeps a single answer and its
Send button in one row, with the follow-up note underneath. On compact
landscape screens, typing hides the suggestions until the keyboard closes.
The editor stays visible when the choices return. Grouped questions keep
each draft separately and offer one submission from the review step.
Closing either sheet leaves the draft intact without sending or skipping.

The paired app and Assistant share CodeTurnView and CodeUserMessage.
Run details and the message menu read recorded data. The composer
selects a model and reasoning level for the next request. The paired
workspace owns its coding controls, while Assistant uses the inline
follow-up in the shared review. Stop confirmations expire on version
changes, including when a queued request arrives.

[InspectorTab](../GaiaCode/Models/Workspace/InspectorTab.swift) identifies tools separately
from byte-exact document paths. SessionFiles owns tab selection and reconciles
the open tools with current workspace permissions. Checks uses the same
verified snapshot and decision sheet as Changes. An inactive terminal pauses
its poll loop. A hidden browser releases its stream.

## Conversation lifecycle

[CodingTurnModel](../GaiaCode/ViewModels/Sessions/CodingTurnModel.swift)
owns the draft, model, reasoning and explicit permission choices for
the selected session. A submission captures the target, version, model,
effort and grants before the first asynchronous call. A queued follow-up
also binds to the active attempt and cannot grant new permissions.
Revocation uses a separate versioned request. It never submits a pending
approval or resends the draft.

[SessionHistory](../GaiaCode/Views/Sessions/SessionHistory.swift) keeps
earlier turns lazy and renders the active turn at its measured height.
[ConversationWindow](../GaiaCode/ViewModels/Sessions/ConversationWindow.swift)
retains up to three 40-turn pages with absolute ordinals for identity,
read aloud and anchor restoration. A fresh latest snapshot can replace
overlapping turns while the reader stays in an earlier page. The paired
client requests only one page of saved calls at a time and keeps playback
bound to the exact recording ID.
The shared review package displays provider summaries where they arrived,
loads each operation's saved evidence on demand and reveals its header in
the timeline. Context information refers only to the latest valid input
sample after compaction.

## Speech and calls

[CodeSpeechSettings](../GaiaCode/ViewModels/Voice/CodeSpeechSettings.swift)
owns per-window playback and appearance. A digest of the paired server
and its opaque draft scope keys device preferences. UserDefaults holds
only the selected model, provider, voice and theme. The shared review
package takes an optional reader for each saved turn. The paired SDK
requests a single answer part or a recorded clip at a time. Audio decoding
and playback run in [CodeClipPlayer](../GaiaCode/Services/Voice/CodeClipPlayer.swift).

[VoiceCallModel](../GaiaCode/ViewModels/Voice/VoiceCallModel.swift) owns the
call and serializes exchanges. A transient network failure can retry the
identical packet up to three times within a 3.5-second window. Each attempt
has up to 1.5 seconds of network inactivity before a timeout. Only the first
attempt can retry a timeout. The SDK checks the remaining time and capture
consent after credential renewal. The first assignment binds a new call to its
session. A conflicting assignment stops it. New sessions use the composer’s
confirmed local base, coding model, effort and explicit session permissions.
One-turn debugging and unsent drafts stay out of the call. The server routes
finalized commands and verifies spoken tool decisions. Ending a call never
resubmits a task or cancels one.

The window retains the same active call while a new task opens in Activity.
[VoiceCallBar](../GaiaCode/Views/Voice/VoiceCallBar.swift) controls capture
and keeps optional typed speech input separate from the coding draft.
The session transfers the controls to an in-call sheet when a workspace
tool opens. Its presentation stays stable when the user hangs up, so a
terminal, editor or file browser can remain open.
[VoiceTranscript](../GaiaCode/Views/Voice/VoiceTranscript.swift) uses the
session's existing timeline, with collapsible groups for previous messages.
Within each call, late speech transcripts use the server timestamp, with
arrival order for ties. The live stream and saved rows use the same parser
for timestamps with and without fractional seconds. A receipt and its spoken echo share a row and
retain the recording ID, even if another status arrived in between.
Matching ignores whitespace differences and stops at a new user turn or
call. Legacy history without a call ID requires adjacent lines. Original
messages stay intact.

Activity uses the same compact button row for saved answers and transcripts.
An answer reads from the selected synthesis provider. A recorded reply
plays only the original clip and never falls back to synthesis. Collapsing
its transcript stops playback. Session changes stop audio for the departing
session without interrupting a recording started in the new session.

[CodeCallAudio](../GaiaCode/Services/Voice/CodeCallAudio.swift) serializes
engine changes, converts input to 24 kHz mono PCM16 and bounds the microphone
queue to four seconds. An exchange carries up to 500 ms of input in order.
[CallAudioGraphQueue](../GaiaCode/Services/Voice/CallAudioGraphQueue.swift)
keeps graph commands at the priority of AVFAudio's playback timer, even
when a user interrupts speech or hangs up from the main thread. The system
controls scheduling for the device's render and capture callbacks.
After a terminal provider reply or exhausted network retries, capture stops
and already received speech can finish. Hangup stops playback immediately.
An excessive backlog stops the call with a visible warning. Mute discards
pending frames and invalidates ongoing conversion. Interruption, backgrounding
and dismissal stop capture. A late
start receipt is used to release the call. Release packaging validates the
audio-input entitlement and microphone usage description.

## Editor lifecycle

[SessionPanes](../GaiaCode/ViewModels/Sessions/SessionPanes.swift)
owns [SessionFiles](../GaiaCode/ViewModels/Editor/SessionFiles.swift) for
the selected task in one window. The [tab strip](../GaiaCode/Views/Sessions/FileTabStrip.swift)
shows files in opening order. A separate recent list drives the full-path
menu. File keys use the exact UTF-8 path, including Unicode spelling.
Resizing the inspector or switching between discussion and files leaves
the working copies in the session model.

Each loaded file has its own [WorkingDocument](../GaiaCode/ViewModels/Editor/WorkingDocument.swift), authorized base snapshot,
draft state, view choices and [native editor state](../GaiaCode/Components/Editor/SourceEditor.swift).
[SessionDocument](../GaiaCode/Views/Editor/SessionDocument.swift) binds Source
and Page to the same text. Switching tabs detaches the native delegate
and rotates the document generation so delayed callbacks cannot write
to a new selection. Retaining the native text system preserves selection,
scroll and undo while its editor stays open. A load must still match the
selected path, request and document before replacing a clean reader.
Live editors and pending changes survive reader refreshes.

Switching tasks clears the tab strip and checkpoints pending edits.
Retained work stays associated with the previous task and requires a
fresh authorized read before reopening. Invalidating access clears the
in-memory editors and their native buffers. Tab order and undo history
are never written to draft storage.

### Draft recovery

The app regains access before looking up an unsent edit.
[EditorDraftScope](../GaiaCode/Models/Editor/EditorDraft.swift) includes the server,
authorized scope, task, repository target and file path. Missing scope
disables local recovery. [EditorDraftViewModel](../GaiaCode/ViewModels/Editor/EditorDraftViewModel.swift)
debounces edits and requests an immediate checkpoint on deactivation.
[EditorDraftStore](../GaiaCode/Services/Drafts/EditorDraftStore.swift) serializes
local access and checks the previous draft UUID before replacing or
deleting a record. AES-GCM authenticates the scope with the encrypted
payload. [DraftKey](../GaiaCode/Services/Drafts/DraftKey.swift) keeps the key
in the device-only Keychain with user presence required. The store reuses
an authentication context and fetches the key for each operation. Automatic
checkpoints disable interaction. After a cancellation or lock, Retry can
request authentication again.

To upgrade an older installation, add the original key under the protected
account and verify an authenticated read before removing the legacy entry.
A cancellation leaves the original intact. On retry, check the protected
entry first and compare both keys before finishing the upgrade. Existing
draft files retain their ciphertext and revision metadata.

Restore text automatically only when the review and file revisions match
and the working copy has no competing edit. Offer an older draft for
comparison. Recovery and comparison never submit edits to the workspace.
Keeping a draft on close waits for local protection. Confirmed save and
explicit discard attempt to remove only that draft. Cleanup failures
have a separate local retry.

### Saving one file at a time

[EditorTaskWrites and FileEditorViewModel](../GaiaCode/ViewModels/Editor/FileEditorViewModel.swift)
serialize file saves and readbacks within a task in one window. Before
writing, recheck authority, task, target and file. A second file can follow
a chain of confirmed task revisions from this coordinator only if its
own revision and base bytes are unchanged. An unexpected advance calls
for comparison. A lost receipt triggers an unconfirmed state. An explicit
readback can confirm identical content without repeating the write.
After a confirmed save, reload the reader for the latest file revision.
Changing a reviewed file invalidates the previous check evidence.

Keep macOS local access behind the independent Agent. Phones and tablets
edit the remote workspace. A shared link identifies a session and carries
no grant.

## Document previews

[MarkdownFilePreview](../GaiaCode/Views/Editor/Preview/MarkdownFilePreview.swift)
maps validated relative links to opaque handles. Only an explicit tap
opens a task file through the normal tab and authorization path.
[HTMLFilePreview](../GaiaCode/Views/Editor/Preview/HTMLFilePreview.swift) uses a
private WebKit data store with JavaScript and external requests blocked.
It receives no workspace URL or credentials. App shell detection only
selects the prompt to display.

[BrowserPreviewModel](../GaiaCode/ViewModels/Browser/BrowserPreviewModel.swift)
serializes the paired shell operations for one task and window. **Run app**
rechecks the grant and saved revision, requests a debug-only lease and
checks its browser adapter. The returned `debugOnly` flag determines
whether Stop closes the lease. Recovery reads the current sequence and
never replays uncertain input. Visible sessions with `idleTimeoutSeconds`
use idle reads even with Live off. Hiding the pane stops polling.

[BrowserPane](../GaiaCode/Views/Browser/Preview/BrowserPane.swift) measures its
canvas for `browserViewport` hosts. [BrowserFrame](../GaiaCode/Models/Browser/BrowserFrame.swift)
decodes bounded JPEGs off the main actor and maps taps through the fitted,
zoomed image into the guest's acknowledged CSS viewport. Absent dimensions
use 1280 × 720 without resizing. Enhanced input requires `browserInput`
on both the adapter and the running browser.

## Linked task comparison

[LinkedTasksViewModel](../GaiaCode/ViewModels/LinkedTasks/LinkedTasksViewModel.swift)
holds a pair of task IDs, filters loaded rows using project membership and
archive versions, and fetches each detail independently. The
[request model](../GaiaCode/Models/LinkedTasks/LinkedTaskRequest.swift) freezes the selected
snapshot, action, approved instructions and request ID. The
[client adapter](../GaiaCode/Services/LinkedTasks/LinkedTaskClient.swift) uses the existing
revision-bound rerun and version-bound turn APIs. Receipt handling checks
the task and repository target before displaying a result. Unconfirmed
requests stay in memory for an explicit retry while the pair is open.

When the server advertises `linkedChecks`, the paired client first saves
the ordered IDs against the current organization version. Both returned
reviews must match the selected snapshots. The SDK preserves each
server-issued request ID verbatim through submission and retry. On resume,
the view model rechecks the saved pair, fetches each pending review and
compares its ID, target, version and revision before dispatch. A replaced
pair stops recovery. An advanced review leaves the other task eligible.
The server holds the saved pair. Instructions never enter that record.

A handoff is one destination turn. It never copies a diff or submits
an implicit summary. New local handoffs require worktree verification.
Only checks may run as a pair. An unavailable or outdated task does
not erase the other task’s evidence.

## Managed workspace

GaiaSDK checks the current repository grant, session and capabilities.
GaiaCodeReview keeps range comparisons separate from staging and line
comments. It also displays prerequisite results supplied by the server.

- [MergeResolutionView](../GaiaCode/Views/Editor/MergeResolutionView.swift)
  keeps the source tip and original blob from a single preview. The
  resolution is in memory until the user confirms the file replacement.
- [GuestExtensionsView](../GaiaCode/Views/Workspace/GuestExtensionsView.swift)
  submits an unchanged catalog recipe. ImageIO bounds JPEG thumbnails.
  Report URLs are never loaded.
- [DebuggerDraft](../GaiaCode/Models/Debugger/DebuggerDraft.swift) validates the
  breakpoint list. [DebuggerControls](../GaiaCode/Views/Debugger/DebuggerControls.swift)
  issues typed actions through [TerminalSheet](../GaiaCode/Views/Terminal/TerminalSheet.swift).
  GaiaSDK binds each command to the advertised debugger lease and sequence.
  [DebuggerSnapshot](../GaiaCode/Views/Debugger/DebuggerSnapshot.swift) shows
  structured frames, variables and output. Terminal prompts are never parsed.
- The shell catalog determines the launch menu. A launch profile is keyed
  by API endpoint, draft authority and task in the device-only Keychain.
  [DebuggerPreferences](../GaiaCode/Services/Debugger/DebuggerPreferences.swift) stores
  only the runtime, mode, path and entry lines. Conditions, watches,
  session secrets and images are outside the profile.
- [BreakpointDraft](../GaiaCode/Models/Debugger/BreakpointDraft.swift) preserves the
  line-to-condition association when users sort lines. The file viewer
  checks review revision and task version around each source read.
  [BrowserInspector](../GaiaCode/Views/Browser/Preview/BrowserInspector.swift)
  renders bounded ImageIO thumbnails, scales taps to guest coordinates,
  and requires a separate click action. It never loads guest URLs.
- [RebaseViewModel](../GaiaCode/ViewModels/Workspace/RebaseViewModel.swift)
  tracks pending and reviewed decisions. The SDK keeps the task version,
  revision, head, base, target and validated choices together in the plan.
  Only the explicit approval action can apply a ready plan.

The Debug-only workspace fixture verifies merge editing, command review,
guest report presentation, rebase approval and debugger controls with no server writes.
Use an isolated paired test repository for live API checks.

## Testing editor changes

[MultiFileUITests](../GaiaCodeUITests/Editor/MultiFileUITests.swift) uses the
[Debug document fixture](../GaiaCode/Preview%20Content/Workspace/DocumentsPreview.swift)
with a private URL session, in-memory file revisions and a separate
draft scope per case. See [multi-file fixture checks](DEVELOPMENT.md#multi-file-fixture-checks)
for launch arguments and the simulated concurrent edit.

Add state and storage tests to [GaiaCodeTests](../GaiaCodeTests) and native interactions to [GaiaCodeUITests](../GaiaCodeUITests). Exercise background return, process termination, expired access, concurrent windows and a stale remote file separately. See [setup and simulator commands](DEVELOPMENT.md).


## Trusted pairing

`TrustedPairing` coordinates one enrolled installation and one foreground
restore across windows. Each temporary pairing stays local to its window.
`TrustedPairingStore` serializes a device-only, when-unlocked Keychain item
separate from editor and question drafts. Use the Secure Enclave when
available. On other supported hardware use CryptoKit P-256 in the protected
item. Neither the one-time pairing code nor the short-lived bearer belongs on
disk. The pending comparison code is cleared on successful proof.

The SDK restricts the origin and challenge purpose and serializes proof
renewal. A cold restore reads fresh capabilities and an authorized task
before matching the byte-exact task, target and server-provided draft scope.
Only plain unsent composer text is eligible. A blocked grant, task or account
must never restore an action or elevated permission. On local sign-out, swap
the registration for its purpose-bound removal receipt in one Keychain
update. This lets removal finish later without retaining signing access.
