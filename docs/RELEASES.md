# Apple versioning and releases

[Documentation](README.md) · [Development](DEVELOPMENT.md)

## Version source and builds

[Apple CI and release](../.github/workflows/apple.yml) checks out the exact app revision with full history. [GitVersion](../GitVersion.yml) calculates this repository’s version independently of the Assistant app. The [planner](../eng/apple-version.py) maps only `apple-vX.Y.Z` tags into its temporary Git repository. Other tag families cannot advance the app.

| Input | Effect |
| --- | --- |
| GitVersion `SemVer` | Version shown in the build plan. Develop uses alpha versions and release or hotfix branches use beta versions. |
| GitVersion `MajorMinorPatch` | Numeric `MARKETING_VERSION` in Xcode and `CFBundleShortVersionString` in the app. |
| GitHub workflow run number | Positive `CURRENT_PROJECT_VERSION` and `CFBundleVersion`. Retrying a run keeps the same number. |
| [SDK_REVISION](../SDK_REVISION) | Exact public Swift package commit placed next to the app at `../ios`. |

The local project defaults to version 0.1.0, build 1. CI passes overrides on the Xcode command line. It compiles and analyzes macOS, runs simulator unit tests and the browser setup UI test, builds the iOS Release target, then reads both produced property lists. Diagnostic logs and the test result bundle stay in Actions for seven days.

## Rehearse without publishing

Install GitVersion 6.8.0 with the .NET SDK and run the test suite with Python 3.10 or later. The tests create temporary Git repositories with no remote writes.

```sh
tools="$(mktemp -d)"
dotnet tool install GitVersion.Tool --version 6.8.0 --tool-path "$tools"
export GITVERSION_EXE="$tools/dotnet-gitversion"
python3 eng/test-apple-version.py
python3 eng/apple-version.py --branch "$(git branch --show-current)" --build 1
```

Pushes to `feature/**` run the same app builds and simulator tests as open pull requests. A newer push cancels an older build of that feature branch.

Use a full checkout with current upstream branches and tags. Check the reported `marketing` and `build` values with `bash scripts/verify-apple.sh <marketing> <build>` on a Mac. Manual workflow runs, ordinary pushes and open pull requests do not publish.

## Create a GitHub release

1. Branch from `develop` as `release/X.Y.Z`, or from `main` as `hotfix/X.Y.Z`. Choose the version from the repository’s release history.
2. Review a pull request from that branch to `main` in this repository. Merge with a **merge commit**. The version planner checks that the second parent is the reviewed head and that GitVersion’s stable version matches the branch.
3. After the merged revision passes the Apple job, the workflow claims `apple-vX.Y.Z` at that exact commit and creates a GitHub release with generated notes and the SDK revision. A retry reuses the same tag. A conflicting tag stops publication.
4. The shared GAIA sync workflow opens or reuses a synchronization pull request from the released history into `develop`. Allow Actions to create pull requests. Resolve conflicts and satisfy required checks before merging.

The GitHub release contains source and release notes. Distribution to TestFlight, the App Store and signed Mac installers requires separate signing and submission. Use the same marketing and build values when archiving a matching artifact.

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
