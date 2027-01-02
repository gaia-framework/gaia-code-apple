# Apple development

[Documentation](README.md) · [Architecture](ARCHITECTURE.md) · [Releases](RELEASES.md)

## Build from a checkout

Follow the [clone instructions](../README.md#get-started) on a Mac. The app resolves the two Swift package products `GaiaSDK` and `GaiaCodeReview` from `../ios`. The app repository requires access to GAIA Code. The SDK is public. No separate GitHub token is needed for that dependency.

The [SDK revision](../SDK_REVISION) pins the exact compatible commit. Use a dedicated sibling checkout so switching revisions leaves any other Assistant work untouched. When updating the dependency, test the pair together and commit the full SDK SHA. A similarly named branch can change underneath a build.

The minimum deployment targets are macOS 14 and iOS or iPadOS 18.6. CI selects Xcode 26.3. For local compilation, install the iOS 26 and macOS 26 SDKs or later. The following command uses a temporary DerivedData directory, builds the Mac app without signing and runs tests in an available iPhone simulator.

```sh
git -C ../ios rev-parse HEAD
cat SDK_REVISION
xcrun simctl list devices available
bash scripts/verify-apple.sh 0.1.0 1
```

Set `SIMULATOR_ID` to a disposable iPhone simulator UDID to select one explicitly. The script logs the output directory and checks both Release bundles' version, build number and default extension ID. Signing and real device work are separate. Keep team selections, credentials, provisioning profiles and local pairing codes off the branch.

## App icon

The [AppIcon set](../GaiaCode/Assets.xcassets/AppIcon.appiconset) uses the Apple Assistant’s 1024-pixel artwork. The same file supplies iPhone, iPad and the largest Mac slot. When the artwork changes, replace it and regenerate the smaller Mac PNGs at the pixel sizes in their filenames. Keep the in-app `GaiaMark` separate.

The verification script checks the Mac icon resource and both mobile device families in the built bundles. To verify the appearance, launch a fresh build and check the Dock on Mac and the Home Screen on each simulator.

[Mac icon](images/mac-app-icon.png) · [iPhone Home Screen](images/iphone-app-icon.png) · [iPad Home Screen](images/ipad-app-icon.png)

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

Keep feature names consistent across the layers. For example, the shared
browser uses [shared browser views](../GaiaCode/Views/Browser/Shared),
[a view model](../GaiaCode/ViewModels/Browser/SharedBrowserModel.swift),
[page and frame models](../GaiaCode/Models/Browser) and a
[service contract](../GaiaCode/Services/Browser/SharedBrowserService.swift).
The separate [browser preview](../GaiaCode/Views/Browser/Preview) uses the
debugger. Tests for both live under [browser unit tests](../GaiaCodeTests/Browser)
and [browser UI tests](../GaiaCodeUITests/Browser).

The [coding turn](../GaiaCodeTests/Sessions/CodingTurn) and
[conversation](../GaiaCodeUITests/Sessions/Conversation) suites keep their
shared fixtures in the file named after the test class. Extensions group
tests by feature without changing the XCTest selectors.

## Focused tests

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

## Browser and tab checks

Run `SharedBrowserUITests` with sample destinations. The empty-list test
starts without a browser, opens Chrome setup, then discovers a new destination
on refresh. It must not start sharing. No desktop bridge is required.

Use `TEST_RUNNER_GAIA_IDLE_TEST=1` with `xcodebuild` to include
`BrowserPreviewUITests/testVisibleBrowserAfter315SecondsWithoutLive`.
Leave the preview in the foreground during the five-minute idle interval.

## Multi-file fixture checks

Run [MultiFileUITests](../GaiaCodeUITests/Editor/MultiFileUITests.swift) on a
disposable simulator with working Keychain access.

~~~sh
xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode -configuration Debug \
  -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO \
  -only-testing:GaiaCodeUITests/MultiFileUITests test
~~~

On a disposable simulator with clipboard sharing turned off, set
`TEST_RUNNER_GAIA_VERIFY_COPY=1` in the environment of xcodebuild to
exercise native paste and compare the path bytes. Run
`MultiFileUITests/testFileOptionsOfferCopyPath` and
`CodingTurnUITests/testActivityOpensFirstAndChangesRetainsTheSession`
for the file and diff actions. These checks replace the simulator clipboard.

The Debug arguments `--ui-test-documents --fixture-multifile` provide
empty `Alpha.txt` and `Beta.txt` plus `File01.txt` through `File12.txt`.
The tests switch between edits, relaunch, discard one draft, check the
other, save two files in order and navigate twelve tabs. Adding
`--fixture-changed-sibling` simulates a separate change to Beta after
Alpha saves, so Beta must enter review.

Each test supplies a fresh UUID in `GAIA_EDITOR_TEST_SCOPE` and reuses
it across its own launches. The sample server resets on process restart.
Draft recovery uses the app’s protected local storage. Verify real paired
writes, physical suspension and signed package recovery separately.
