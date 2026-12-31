# Contributing to GAIA Code for Apple

GAIA Code uses a shared SwiftUI project for iPhone, iPad and Mac. Start with
the [app overview](README.md), [architecture](docs/ARCHITECTURE.md) and
[Code of Conduct](CODE_OF_CONDUCT.md). Contributions are covered by the
[MIT license](LICENSE).

## Set up a development checkout

Start a feature branch from the latest `develop`. If you work from a fork,
use your fork for the app checkout and add the original repository as
`upstream`. The project resolves `GaiaSDK` and `GaiaCodeReview` from the public
[Swift package](https://github.com/gaia-framework/gaia-ios). Follow the
[clone instructions](README.md#get-started) to put its pinned checkout at
`../ios`. Check that the exact commit matches before opening the shared scheme.

```sh
test "$(git -C ../ios rev-parse HEAD)" = "$(cat SDK_REVISION)"
open GaiaCode.xcodeproj
```

Use Xcode 26.3 to match CI. The minimum deployment targets are macOS 14
and iOS or iPadOS 18.6. For a package change, link the corresponding SDK PR,
then update [SDK_REVISION](SDK_REVISION) to the full tested public commit ID.
Include the pin and the app changes that need it in the same PR.

## Make and test your change

Follow the [project layout](docs/DEVELOPMENT.md#project-layout). Put views,
observable state, models and services in the corresponding feature folders.
Keep shared transport and review behavior in the Swift package. Add a
regression test under [GaiaCodeTests](GaiaCodeTests) for state changes and
use [GaiaCodeUITests](GaiaCodeUITests) for interactions. Debug fixtures let
the UI tests run without a personal GAIA account.

On a Mac with an available iPhone simulator, run the checks from the app root.

```sh
xcrun simctl list devices available
bash scripts/verify-apple.sh 0.1.0 1
git diff --check
```

The [verification script](scripts/verify-apple.sh) builds and analyzes macOS,
runs iPhone simulator unit tests and a Chrome setup UI test, then builds
the iOS simulator Release configuration and checks both bundles. Run the
[relevant UI suite](docs/DEVELOPMENT.md#focused-tests) separately for changes
to other interactions. For SDK updates, also run `(cd ../ios && swift test)`.
Use disposable accounts for live tests. Remove server addresses, pairing
codes, tokens, file contents and other private details from shared evidence.
Report vulnerabilities privately through [SECURITY.md](SECURITY.md).

## Open a pull request

GitHub opens `main` by default. For feature PRs, select
`develop` as the base before opening the PR. Maintainers cut
`release/*` from `develop` and target `main` for the release.

Describe the behavior change,
link related work, list commands and results, and identify any untested
platforms. Include sanitized screenshots for visible changes and update
the relevant [user or developer guide](docs/README.md).

[Apple CI](.github/workflows/apple.yml) runs on feature branch pushes and
pull requests with read-only build permissions. Fork builds can use the
public SDK pin without signing credentials. The planner can rehearse a
preview even when the fork contains only the feature branch. To verify
version changes locally, run the [release planner tests](docs/RELEASES.md#rehearse-without-publishing).

GitVersion supplies the marketing version and the workflow run number supplies
the build number. Leave the Xcode defaults in place for feature work. Maintainers
manage releases through a same-repository release or hotfix PR into `main`.
See [versioning and distribution](docs/RELEASES.md) for the merge, tag,
signing and packaging process.

## Fork CI access

When an upstream run needs approval, ask a maintainer to review the workflow.
Private repositories also require the organization and repository to allow fork
pull request workflows. If those runs are disabled, include the local test
results and tell the maintainer which checks still need to run. Keep fork
validation read-only and leave publishing credentials out of the build.
