# Apple architecture

One SwiftUI application target supports macOS, iPhone and iPad. [GaiaCodeApp](GaiaCode/GaiaCodeApp.swift) owns scene startup. Keep platform layout and native editor integration in views. The companion Swift package supplies GaiaSDK and GaiaCodeReview. The app pairs independently of the personal Assistant.

| Layer | Responsibilities |
| --- | --- |
| [Views](GaiaCode/Views) | Navigation, sheets, accessibility, focus and platform-specific editor adapters |
| [Components](GaiaCode/Components) | Shared presentation such as the editor gutter |
| [View models](GaiaCode/ViewModels) | Observable session state, draft transitions, save conflicts and offline review |
| [Models](GaiaCode/Models) | Values for revisions, file identity, selection and snapshots |
| [Services](GaiaCode/Services) | File access, storage, Keychain and live workspace operations |

## Editor lifecycle

- [SessionFiles](GaiaCode/Views/Sessions/SessionFiles.swift) holds session-local tab paths, the file browser and per-tab view choices. The visible tab reads its document through the paired workspace. Editing uses the original session and file snapshot with the same draft and save validation for both Source and Page. The static HTML renderer never receives a base URL, tokens or workspace access. The Debug-only `--ui-test-documents` fixture uses a private URL session for sample files and saves.
- The app must regain access to the server and task before looking up an unsent edit. [EditorDraftScope](GaiaCode/Models/EditorDraft.swift) includes the server, authorized scope, task, repository target and file path. A missing scope disables local recovery.
- [EditorDraftViewModel](GaiaCode/ViewModels/Editor/EditorDraftViewModel.swift) checkpoints dirty text. [EditorDraftStore](GaiaCode/Services/EditorDraftStore.swift) serializes access and compares draft identities before replacing data. It authenticates the scope with the encrypted payload. The device-only key lives in Keychain.
- Restore automatically only when file and review revisions match. Offer an older draft separately. Recovery must never transmit the draft. A successful explicit save clears the local copy. Changing a reviewed file invalidates the previous check evidence.
- Keep macOS local access behind the independent Agent. Phones and tablets edit the remote workspace. A shared link identifies a session and carries no grant.

## Linked task comparison

[LinkedTasksViewModel](GaiaCode/ViewModels/Sessions/LinkedTasksViewModel.swift)
holds a pair of task IDs, filters loaded rows using project membership and
archive versions, and fetches each detail independently. The
[request model](GaiaCode/Models/LinkedTaskRequest.swift) freezes the selected
snapshot, action, approved instructions and request ID. The
[client adapter](GaiaCode/Services/LinkedTaskClient.swift) uses the existing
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

- [MergeResolutionView](GaiaCode/Views/Editor/MergeResolutionView.swift)
  keeps the source tip and original blob from a single preview. The
  resolution is in memory until the user confirms the file replacement.
- [GuestExtensionsView](GaiaCode/Views/Workspace/GuestExtensionsView.swift)
  submits an unchanged catalog recipe. ImageIO bounds JPEG thumbnails.
  Report URLs are never loaded.
- [DebuggerDraft](GaiaCode/Models/DebuggerDraft.swift) validates the
  breakpoint list. [DebuggerControls](GaiaCode/Views/Terminal/DebuggerControls.swift)
  issues typed actions through [TerminalSheet](GaiaCode/Views/Terminal/TerminalSheet.swift).
  GaiaSDK binds each command to the advertised debugger lease and sequence.
  [DebuggerSnapshot](GaiaCode/Views/Terminal/DebuggerSnapshot.swift) shows
  structured frames, variables and output. Terminal prompts are never parsed.
- The shell catalog determines the launch menu. A launch profile is keyed
  by API endpoint, draft authority and task in the device-only Keychain.
  [DebuggerPreferences](GaiaCode/Services/DebuggerPreferences.swift) stores
  only the runtime, mode, path and entry lines. Conditions, watches,
  session secrets and images are outside the profile.
- [BreakpointDraft](GaiaCode/Models/BreakpointDraft.swift) preserves the
  line-to-condition association when users sort lines. The file viewer
  checks review revision and task version around each source read.
  [BrowserInspector](GaiaCode/Views/Terminal/BrowserInspector.swift)
  renders bounded ImageIO thumbnails, scales taps to guest coordinates,
  and requires a separate click action. It never loads guest URLs.
- [RebaseViewModel](GaiaCode/ViewModels/Sessions/RebaseViewModel.swift)
  tracks pending and reviewed decisions. The SDK keeps the task version,
  revision, head, base, target and validated choices together in the plan.
  Only the explicit approval action can apply a ready plan.

The Debug-only workspace fixture verifies merge editing, command review,
guest report presentation, rebase approval and debugger controls with no server writes.
Use an isolated paired test repository for live API checks.

## Verification

Add state and storage tests to [GaiaCodeTests](GaiaCodeTests) and native interactions to [GaiaCodeUITests](GaiaCodeUITests). Check background return, process termination, expired access, concurrent windows and a stale remote file separately. Record OS suspension only when the device actually reports it. See [setup and simulator commands](README.md).
