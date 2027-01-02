# GAIA Code for Apple

[![CI](https://github.com/gaia-framework/gaia-code-apple/actions/workflows/apple.yml/badge.svg?branch=main)](https://github.com/gaia-framework/gaia-code-apple/actions/workflows/apple.yml) [![SonarQube Cloud Quality Gate](https://sonarcloud.io/api/project_badges/measure?project=gaia-framework_gaia-code-apple&metric=alert_status)](https://sonarcloud.io/dashboard?id=gaia-framework_gaia-code-apple)

Start a coding task on Mac, answer a question on iPhone and review the changes on iPad. Pair each device with the same GAIA server to share sessions, or open an exported review offline.

[Download for Mac](https://github.com/gaia-framework/gaia-code-apple/releases/latest) · [Build from source](docs/DEVELOPMENT.md) · [Browse the guides](docs/README.md) · [Connect Chrome](#use-a-local-chrome-tab)

## Watch a calendar fix across three repositories

A meeting appears a day early. Follow the time zone decision, check the Swift diff and see how the change reaches a widget on a paired Mac. Select a cover to open the matching MP4.

[![Mac demo showing the Swift change and passing calendar tests](docs/demos/gaia-code-mac-cover.jpg)](docs/demos/gaia-code-mac.mp4)

[Watch on Mac · 0:59](docs/demos/gaia-code-mac.mp4)

| [iPad · 1:00](docs/demos/gaia-code-ipad.mp4) | [iPhone · 0:59](docs/demos/gaia-code-iphone.mp4) |
| --- | --- |
| [![iPad demo showing linked changes across repositories](docs/demos/gaia-code-ipad-cover.jpg)](docs/demos/gaia-code-ipad.mp4) | [![iPhone demo showing the time zone question and task results](docs/demos/gaia-code-iphone-cover.jpg)](docs/demos/gaia-code-iphone.mp4) |

## Get started

**Mac** · Download the signed and notarized `.pkg` and its checksum from the [latest release](https://github.com/gaia-framework/gaia-code-apple/releases/latest). [Verify the installer](docs/RELEASES.md#enable-mac-installers-in-github-actions) and open it on an Intel or Apple silicon Mac running macOS 14 or later.

**iPhone and iPad** · Build with Xcode for iOS or iPadOS 18.6 or later. The Mac installer is for macOS only.

### Build from source

Use Xcode with the iOS 26 and macOS 26 SDKs or later. The project resolves its [Swift SDK](https://github.com/gaia-framework/gaia-ios) from a sibling directory named `ios`.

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

1. In GAIA Assistant on iPhone or iPad, open **More → Code → Pair GAIA Code**. On the web, choose **Code → Devices → Pair GAIA Code**. Request a one-time pairing code for the device.
2. In GAIA Code, choose **Pair with GAIA**, enter the issuing server’s HTTPS address ending in `/api/v1`, then enter the code. On a trusted device, you can choose **Stay signed in** when the server offers it. Approve the matching digits in Assistant → Code → Paired devices. See [Pairing and access](docs/SESSIONS.md#pairing-and-access).
3. Choose **New session**. Select a repository under **Destination** to work with files. Check the base branch, host, model and permissions. Try “Read the project overview and explain how to run its tests.”
4. Follow progress in **Activity**. Answer questions or review tool requests as they arrive. Open **Changes** to inspect the exact revision, files and checks.

Each device pairs separately. The server controls which repositories, commands and tools are available. Pairing replaces the current offline workspace, so save or share any local notes first.

## Use a local Chrome tab

Install the [GAIA Code extension](https://chromewebstore.google.com/detail/gdmfihlgaffpcdicfglppceflbikpmhg) on the desktop running Chrome, or [load a local build](docs/SHARED-BROWSER.md#install-a-development-build). [Register the desktop bridge](docs/SHARED-BROWSER.md#register-and-pair-the-desktop) using the ID of the installed extension. iPhone and iPad use the paired desktop.

Try a page without private information. Enable **Toolbar sharing**, open that page in Chrome and click the GAIA Code extension. In the task on your Apple device, open **Browser → Refresh browsers**, select the desktop and choose **Open browser**. Use **Stop** on the desktop when you finish. For one-turn control from a task message, [set up Connect from chat](docs/SHARED-BROWSER.md#choose-a-tab-in-chat).

## Explore the app

| Goal | Guide |
| --- | --- |
| Choose models, attach media, make calls or assign agents | [Sessions and activity](docs/SESSIONS.md) |
| Edit files, run checks, use the debugger or recover drafts | [Files and workspaces](docs/WORKSPACES.md) |
| Install Chrome integration, connect an existing tab or take control of a desktop | [Browser setup](docs/SHARED-BROWSER.md) |
| Run simulator tests or change a SwiftUI component | [Developer guide](docs/DEVELOPMENT.md) |
| Build a versioned app or package a signed Mac installer | [Versioning and releases](docs/RELEASES.md) |

## Contributing

Start with the [contribution guide](CONTRIBUTING.md) for setup, tests and pull requests.
[AGENTS.md](AGENTS.md) maps changes to the relevant architecture and testing guides.

[Code of conduct](CODE_OF_CONDUCT.md) · [Report a vulnerability privately](SECURITY.md) · [MIT license](LICENSE) · [Third-party components](THIRD_PARTY_NOTICES.md)
