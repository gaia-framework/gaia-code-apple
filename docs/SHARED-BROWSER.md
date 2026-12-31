# Task browser on Apple platforms

Open **Browser** from the globe in an interactive task or from the inspector’s **+** menu. The task has one shared session, bound to the device that opened it. Return to the same paired device to resume the view.

**Run app** opens a separate [isolated app preview](WORKSPACES.md#run-an-app-in-the-browser-pane).

## Where the page runs

The host advertises destinations for each task. Devices only display supported options.

| Destination | How to open it |
| --- | --- |
| Workspace | After the current turn finishes and a review snapshot is available, supply a saved relative path such as `index.html`. Reopen the workspace preview to include subsequent changes. |
| Private browser | Select an allowed HTTPS site. You can change the path within that site. |
| Chrome | Ask for one tab in chat or share tabs manually and switch among them from the tab strip. Creating and closing Chrome tabs stays with the host. |
| Computer | Choose the host’s available display. The host determines which actions are permitted. |

## Connect an existing Chrome window

Sharing sends sites, tab titles, screenshots, controls and page text, including off-screen text, to GAIA Code. Your model may receive this data and it may be saved with the run. Avoid sharing sensitive pages.

If the list is empty, this task has no available browser or desktop. You can still use the task without sharing anything. If you already shared a tab or desktop, choose **Refresh browsers**. Refreshing checks what’s available without starting a new session.

Choose **Set up Chrome** to see the installation and sharing instructions. Choose **Open Chrome Web Store** on Mac or **Copy Chrome Web Store link** on iPhone or iPad. Open the link on your paired desktop in the Chrome profile with your tabs, choose **Add to Chrome** and review the permissions before confirming.

Debug and Release builds use the GAIA listing by default. Override the Xcode build setting `GAIA_CODE_CHROME_EXTENSION_ID` to use a different listing. Use `GAIA_CODE_CHROME_EXTENSION_ID=unpacked` for local setup. An override must contain exactly 32 lowercase letters from a through p to enable the Store action. Other values show local setup.

[GAIA Code · Connect from chat](https://chromewebstore.google.com/detail/gdmfihlgaffpcdicfglppceflbikpmhg) is unlisted. Use the direct link in desktop Chrome. Register the installed extension with the desktop bridge. The official Store ID is `gdmfihlgaffpcdicfglppceflbikpmhg`.

## Install a development build

Use Chrome 116 or later and Node.js 24 on the desktop. From the matching Framework checkout on Mac, prepare the combined build for **Connect from chat** and optional toolbar sharing. Choose a fresh output folder.

```sh
yarn install --immutable
node apps/local-agent/browser/native/prepare.ts "$HOME/GAIA-Code-Chrome"
```

For manual toolbar sharing alone, run `yarn workspace @gaia-framework/local-agent-app browser:build` instead of the prepare command. Use `apps/local-agent/dist/browser/extension` as your generated folder.

1. In the desktop Chrome profile with your test page, open `chrome://extensions`, enable **Developer mode** and choose **Load unpacked**.
2. Select the generated folder containing `manifest.json`. The combined build above puts it in `$HOME/GAIA-Code-Chrome`. Keep the folder and Framework checkout in place.
3. Record the ID shown by Chrome. Unpacked copies can have a different ID from the Store version. Leave sharing off until you have registered the bridge.

## Register and pair the desktop

Follow the [Framework Chrome guide](https://github.com/gaia-framework/gaia-framework/blob/53390f2db1617445421f5581f93693daee378b12/apps/local-agent/docs/chrome.md#configure-the-server-and-desktop) for server policy, keys, registration and Windows commands. Keep the desktop key and bridge configuration outside the extension folder.

For one combined installation set `extensionId` and `chatExtensionId` to its installed ID. Enable `allowTaskRequests` on the host and the approved server target for chat. Check the configuration before registering it as the desktop Chrome user.

```sh
bridge="$HOME/.gaia-code-bridge/bridge.json"
node apps/local-agent/browser/native/register.ts "$bridge" --check
node apps/local-agent/browser/native/register.ts "$bridge"
```

Use `--update` on the registration command for an existing bridge. Keep the checkout and Node installation in place. [Pair the client](SESSIONS.md#pairing-and-access) with that server. iPhone and iPad control the connected desktop through GAIA.

Open **Details → Extension options → Chrome access** and enable the sharing method you plan to use. Test on an approved page without sensitive data. **Stop** ends the current sharing session.

## Choose a tab in chat

If your server supports it, enable **Connect from chat** in the Chrome extension on your paired desktop. Start a new task or send a direct follow-up when the task is idle. Chrome can stay in the background. You do not need to click the toolbar button.

| What you want | Example request |
| --- | --- |
| An existing tab on a site | `Use my open YouTube tab and summarize it` |
| Tab with a specific title | `Use my "Field notes" tab and read the heading` |
| Active tab in the last focused Chrome window | `Check my active Chrome tab` |
| List eligible tabs | `List my open Chrome tabs` |
| Let the agent choose | `Search my open Chrome tabs for the supplies page and select it` |

**Choosing one tab** keeps matching on your desktop. If more than one tab matches, GAIA stops and you can retry with a more specific quoted title. Once approved, the agent can control that tab for one turn. Review the page for sensitive information first. Use toolbar sharing to choose several tabs manually.

**Listing or searching tabs** requires [tab discovery](https://github.com/gaia-framework/gaia-framework/blob/53390f2db1617445421f5581f93693daee378b12/apps/local-agent/docs/chrome.md#connect-from-a-task-message) and shares eligible tab titles and site names with the model. Enable `allowSelectedHttps` on both sides only if the deployment permits any selected HTTPS site. A list request alone does not grant control of any tab.

You can also start a message with `@chrome youtube.com`, `@chrome "Field notes"`, `@chrome active` or `@chrome tabs` followed by your instructions.

The desktop extension controls website permissions for every paired client. New setups ask before using an unapproved site. **Allow once** authorizes this request. **Allow for this site** remembers the exact origin on that Chrome profile. **Allow for all sites** also allows future tab lists without prompting, within the desktop and server policies. Manage saved sites in the extension options. A prompt for the tab directory covers titles and sites only.

## Share tabs manually

1. For the store or chat build, enable **Toolbar sharing** in **Chrome access**. Open an approved page in a regular Chrome window. Click the GAIA Code extension on each tab you want to use before connecting from the app. All selected tabs must share the same origin and window. A Chrome group is only a visual aid. Adding tabs to it never grants access.
2. Choose **Refresh browsers** in the setup sheet or use the refresh arrow beside the destination heading. Refresh keeps an edited address if the same destination is still selected. It never opens a new browser or grants control. Select the desktop and choose **Open browser**.
3. Choose **Give control** only if all selected tabs can be sent to the model. The app marks the tab being controlled with an arrow. An unmodified temporary Chrome group also indicates the active position. Background and minimized windows remain shared.
4. **Take over** keeps the connection and pauses agent input. **Stop browser** ends the entire share without closing the desktop tabs. The app removes the spent destination. To reconnect or change the set, share tabs in Chrome again and refresh.

## Control and privacy

- Sessions opened in the destination picker start under human control. **Give control** asks for confirmation before the model can use the shared page. Page content and screenshots can be sent to the model and saved with the run. Only share content that belongs in the task.
- **Take over** pauses further agent input. The active controller and available actions come from the server. The activity sheet lists recent events. The conversation’s browser activity row reopens the pane.
- **Hide view**, changing panes and backgrounding pause the viewer and drop its displayed frame. These actions leave the current controller in place. **Stop browser** ends the shared session for the task.
- Tap or click the captured page, drag to scroll or use the Mac scroll wheel. To type, select a field on the page, enter a line locally, then send it. Additional keys and scrolling are available in the keyboard menu.
- On iPhone in landscape, focusing the typing field temporarily hides the navigation controls. Use **Dismiss keyboard** beside the field to bring them back and keep your unsent line. **Go** in a file or address field opens a valid destination.
- Pinch or choose **Zoom in** for a larger local image. Drag to pan and use **Reset zoom** to return to normal scrolling. Only **Fit to pane** requests a change to an existing host viewport, and it appears only for resizable targets.
- After an interrupted command, check the page before trying again. A stale control version or ended session triggers discovery. Input is never automatically repeated.

With review access, expand **Browser captures** in the latest **Activity** view to see the saved project's most recent model screenshot and its revision. The next prompt clears captures. Images load when you expand the section, without reconnecting to a browser. Chrome and private-site screenshots stay out of this section but can still be saved with the model run.

## Implementation and tests

`CodeSharedBrowserClient` requires the browser capability and an interactive target. It uses the existing Code workspace authentication and rejects unsupported operations before sending them. `SharedBrowserModel` serializes input, reads while visible and cancels reads when the pane closes. `BrowserFrame` handles aspect fitting, decoding and mapping points back to the host’s coordinates. Tab controls, input, activity, destination selection and the surface are in `GaiaCode/Views/Browser`.

Run `swift test` in the sibling SDK checkout. Use the GaiaCode Xcode scheme for `GaiaCodeTests/SharedBrowserTests` and `GaiaCodeUITests/SharedBrowserUITests`. The UI fixture uses synthetic page captures without a host connection. A live test also requires an enabled interactive backend and a host that has explicitly shared a destination.
