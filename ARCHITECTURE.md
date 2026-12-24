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

## Verification

Add state and storage tests to [GaiaCodeTests](GaiaCodeTests) and native interactions to [GaiaCodeUITests](GaiaCodeUITests). Check background return, process termination, expired access, concurrent windows and a stale remote file separately. Record OS suspension only when the device actually reports it. See [setup and simulator commands](README.md).
