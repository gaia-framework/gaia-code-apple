# Working on GAIA Code for Apple

Read the [contribution guide](CONTRIBUTING.md), [architecture](docs/ARCHITECTURE.md)
and [development guide](docs/DEVELOPMENT.md) before changing the app. Check
`git status --short --branch` and preserve unrelated edits. Work from
`develop` for feature PRs. Check the [security policy](SECURITY.md) before
sharing diagnostics or reporting a vulnerability.

## Place changes by feature

The shared `GaiaCode` scheme targets Mac, iPhone and iPad. Xcode synchronizes
the source directories. Put new files under the right target and feature folder.

| Area | Responsibility |
| --- | --- |
| [Views](GaiaCode/Views) and [Components](GaiaCode/Components) | SwiftUI presentation, accessibility, navigation and native editor adapters |
| [ViewModels](GaiaCode/ViewModels) | Observable window state, async tasks, selection, draft recovery and cancellation |
| [Models](GaiaCode/Models) | File identity, immutable snapshots and decisions that can be tested independently |
| [Services](GaiaCode/Services) | Workspace interfaces, audio, Keychain and local storage |
| [Preview Content](GaiaCode/Preview%20Content) | Debug-only fixtures with synthetic data |

Keep the same feature names in [unit tests](GaiaCodeTests) and [UI tests](GaiaCodeUITests).
Split a growing SwiftUI body at a meaningful feature or lifecycle boundary.
Keep the owner of an observable model stable across layout changes. Use the
existing test class and its feature extensions when adding related XCTest cases.

## Preserve workspace boundaries

- Use the pinned sibling package for authenticated HTTP, wire types and shared
  review views. Verify `git -C ../ios rev-parse HEAD` against [SDK_REVISION](SDK_REVISION).
  Keep app code and package changes in their respective repositories. Never
  switch an unrelated Assistant checkout or replace the pin with a branch.
- Match target grants through `CodeCapabilities.target(id:)`. Keep opaque
  paths and IDs byte-exact. Recheck the active authority, request generation
  and selection after awaiting a response that changes visible state.
- Preserve unsent drafts across ordinary navigation. Invalidate revoked access
  before exposing a cached document. Keep retry IDs bound to the reviewed
  request and honor separate permissions for commands, editing and approvals.
- Keep credentials, real workspace contents, recordings, local signing settings
  and test result bundles out of Git. Use disposable fixtures for automated
  tests. Follow [SECURITY.md](SECURITY.md) for private reports.

## Verify and hand off

Run the [focused tests](docs/DEVELOPMENT.md#focused-tests) for the affected
feature and `bash scripts/verify-apple.sh 0.1.0 1` from the repository root on a
Mac. Run `(cd ../ios && swift test)` when changing the package pin. For planner
changes, follow the [GitVersion rehearsal](docs/RELEASES.md#rehearse-without-publishing).
Finish with `git diff --check`. Report the commands, platforms and skips.
Separate simulator results from hardware, signing and live-server evidence.

Update the relevant [guide](docs/README.md) when behavior or setup changes.
Leave version assignment to [CI](.github/workflows/apple.yml). Tags, releases
and signed packages are separate maintainer operations described in the
[release guide](docs/RELEASES.md).
