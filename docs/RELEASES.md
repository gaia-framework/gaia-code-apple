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
python3 eng/test-macos-release.py
python3 eng/apple-version.py --branch "$(git branch --show-current)" --build 1
```

Pushes to `feature/**` run the same app builds and simulator tests as open pull requests. A newer push cancels an older build of that feature branch.

Use a full checkout with current upstream branches and tags. Check the reported `marketing` and `build` values with `bash scripts/verify-apple.sh <marketing> <build>` on a Mac. Manual workflow runs, ordinary pushes and open pull requests do not publish.

## Create a GitHub release

1. Branch from `develop` as `release/X.Y.Z`, or from `main` as `hotfix/X.Y.Z`. Choose the version from the repository’s release history.
2. Review a pull request from that branch to `main` in this repository. Merge with a **merge commit**. The version planner checks that the second parent is the reviewed head and that GitVersion’s stable version matches the branch.
3. After the merged revision passes the Apple job, the workflow claims `apple-vX.Y.Z` at that exact commit and creates a GitHub release with generated notes and the SDK revision. A retry reuses the same tag. A conflicting tag stops publication.
4. The shared GAIA sync workflow opens or reuses a synchronization pull request from the released history into `develop`. Allow Actions to create pull requests. Resolve conflicts and satisfy required checks before merging.

By default GitHub publishes source and release notes. The opt-in signing job below
adds a notarized Mac installer and its SHA-256 checksum. An enabled signing job
must succeed before CI can create a tag or publish the release.

## Enable Mac installers in GitHub Actions

Only a reviewed release or hotfix merged to `main` in the upstream repository
can enter the signing job. Forks, open PRs, feature builds and manual runs do not
request the environment or import keys. The ordinary CI builds need no signing
credentials.

1. Create a **macos-signing** GitHub environment. Require a maintainer's approval,
   prevent self-review and restrict deployments to the `main` branch. Protect
   `main` and the `apple-v*` tags. Review the merge commit, signing scripts,
   workflow, package pin and target build phases before approving each run.
2. Create the Developer ID certificates and explicit Mac distribution profile
   described below. Use a dedicated pair of release identities. Export both
   identities with their private keys as one password-protected PKCS#12 file.
   Use a team App Store Connect API key authorized to submit for notarization.
3. Add the following **environment** variables and secrets. Encode binary files
   and the private key as single-line Base64 locally. From the upstream
   checkout on the signing Mac, use the authenticated GitHub CLI to stream
   each file directly into the corresponding environment secret, for example
   `base64 -i identities.p12 | tr -d '\n' | gh secret set GAIA_MACOS_CERTIFICATES --env macos-signing`.
   Keep these values out of repository files and logs.

| Name | Kind | Value |
| --- | --- | --- |
| `GAIA_TEAM_ID` | Variable | Ten-character team ID |
| `GAIA_INSTALLER_IDENTITY` | Variable | Full Developer ID Installer identity including team suffix |
| `GAIA_MACOS_CERTIFICATES` | Secret | Base64 PKCS#12 containing both Application and Installer identities |
| `GAIA_MACOS_PASSWORD` | Secret | Password for that PKCS#12 |
| `GAIA_MACOS_PROFILE` | Secret | Base64 Developer ID provisioning profile for `org.gaiaframework.CodePilot` |
| `GAIA_NOTARY_KEY` | Secret | Base64 of the complete App Store Connect private key file |
| `GAIA_NOTARY_KEY_ID` | Secret | Key ID issued with that file |
| `GAIA_NOTARY_ISSUER` | Secret | Team issuer UUID |

4. Set the **repository variable** `GAIA_MACOS_SIGNING_ENABLED` to `true` only
   after configuring the environment. CI records this choice during planning.
   Leaving it unset or setting it to `false` selects a source-only release.

The [signing script](../scripts/sign-macos.sh) uses an ephemeral GitHub-hosted
Mac with a temporary Keychain. It checks the profile, builds a universal Release
app with hardened runtime and the planned marketing and build values, checks
the bundle, and runs [package-macos.sh](../scripts/package-macos.sh). The job
has read-only repository access and uploads only the stapled installer and its
checksum. A separate release job verifies the exact artifact ID and digest,
stages assets in a draft, publishes, then downloads and verifies both files again.
Existing assets are never replaced. Investigate a conflicting tag, an incomplete
draft or a digest mismatch before retrying. A new signed binary has a new
timestamp and must use a new version if the original was already published.

For version 1.2.3, download both files to one folder and verify the package on
a Mac before installing.

```sh
shasum -a 256 -c GaiaCode-1.2.3-macOS.pkg.sha256
pkgutil --check-signature GaiaCode-1.2.3-macOS.pkg
xcrun stapler validate GaiaCode-1.2.3-macOS.pkg
spctl --assess --type install -v GaiaCode-1.2.3-macOS.pkg
```

## iPhone and iPad distribution

The iOS Release build in CI runs on a simulator. A Mac Developer ID certificate
cannot sign a distribution build for iPhone or iPad. For TestFlight or the App
Store, archive the same version and build in Xcode for a generic iOS device,
use the app's Apple Distribution signing and App Store Connect provisioning,
then validate and upload from Organizer. This workflow does not upload mobile
builds to Apple or publish an installable IPA on GitHub.

## Distributing the Mac desktop build

Use the Apple Developer Program team authorized for this product. The Account Holder
creates Developer ID Application and Developer ID Installer certificates using CSRs
from the signing Mac. For a manual release keep the keys on that Mac. Archive the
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
