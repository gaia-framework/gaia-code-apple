# GAIA Code for Apple

[![CI](https://github.com/gaia-framework/gaia-code-apple/actions/workflows/apple.yml/badge.svg?branch=main)](https://github.com/gaia-framework/gaia-code-apple/actions/workflows/apple.yml) [![SonarQube Cloud Quality Gate](https://sonarcloud.io/api/project_badges/measure?project=gaia-framework_gaia-code-apple&metric=alert_status)](https://sonarcloud.io/dashboard?id=gaia-framework_gaia-code-apple)

GAIA Code is a SwiftUI client for iPhone, iPad and Mac. Pair with a GAIA server to start a coding task, steer an active run, review a diff or continue on another device. You can also open an exported review locally without connecting to a server.

[Build from source](docs/DEVELOPMENT.md) · [Browse the guides](docs/README.md) · [Explore the architecture](docs/ARCHITECTURE.md) · [Release process](docs/RELEASES.md)

## Get started

Use macOS 14 or later, or iOS or iPadOS 18.6 or later. Developers need Xcode with the iOS 26 and macOS 26 SDKs. The Xcode project resolves its [Swift SDK](https://github.com/gaia-framework/gaia-ios) from a sibling directory named `ios`.

From a new directory on a Mac with GitHub access to this repository, clone both projects and select the compatible SDK revision.

```sh
git clone --branch develop https://github.com/gaia-framework/gaia-code-apple.git
git clone https://github.com/gaia-framework/gaia-ios.git ios
cd gaia-code-apple
git -C ../ios checkout --detach "$(cat SDK_REVISION)"
open GaiaCode.xcodeproj
```

Select the **GaiaCode** scheme and a Mac or simulator. Choose your development team in Xcode for hardware or Keychain testing. Keep local signing settings out of source control.

## Start a task

On iPhone, iPad and Mac, the welcome screen offers **Pair with GAIA** for a connected workspace and **Open offline review** to inspect a saved review locally.

1. In GAIA Assistant on iPhone or iPad, open **More → Code → Pair app**. On the web, choose **Code → Devices → Pair GAIA Code**. Request a one-time pairing code for the device.
2. In GAIA Code, choose **Pair with GAIA**, enter the issuing server’s HTTPS address ending in `/api/v1`, then enter the code.
3. Choose **New session**. Check the repository, base branch, host, model and permissions. Start with a small request such as “Read the project overview and explain how to run its tests.”
4. Follow progress in **Activity**. Answer questions or review tool requests as they arrive. Open **Changes** to inspect the exact revision, files and checks.

Each device pairs separately. The server controls which repositories, commands and tools are available. Pairing replaces the current offline workspace, so save or share any local notes first.

## Explore the app

| Goal | Guide |
| --- | --- |
| Choose models, attach media, make calls or assign agents | [Sessions and activity](docs/SESSIONS.md) |
| Edit files, run checks, use the debugger or recover drafts | [Files and workspaces](docs/WORKSPACES.md) |
| Install Chrome integration, connect an existing tab or take control of a desktop | [Browser setup](docs/SHARED-BROWSER.md) |
| Run simulator tests or change a SwiftUI component | [Developer guide](docs/DEVELOPMENT.md) |
| Build a versioned app or package a signed Mac installer | [Versioning and releases](docs/RELEASES.md) |

The optional [GAIA Code Chrome extension](https://chromewebstore.google.com/detail/gdmfihlgaffpcdicfglppceflbikpmhg) runs on your desktop. The [browser guide](docs/SHARED-BROWSER.md#install-a-development-build) also covers unpacked installation, desktop registration and sharing controls.

## Contributing

Start with the [contribution guide](CONTRIBUTING.md) for setup, tests and pull requests.
[AGENTS.md](AGENTS.md) maps changes to the relevant architecture and testing guides.

[Code of conduct](CODE_OF_CONDUCT.md) · [Report a vulnerability privately](SECURITY.md) · [MIT license](LICENSE) · [Third-party components](THIRD_PARTY_NOTICES.md)
