# Task browser on Apple platforms

Open **Browser** from the globe in an interactive task or from the inspector’s **+** menu. The task has one shared session, bound to the device that opened it. Return to the same paired device to resume the view.

**Run app** still uses its own isolated preview. This tab is now called **App preview** to distinguish it from the shared task browser.

## Where the page runs

The host advertises destinations for each task. Devices only display supported options.

| Destination | How to open it |
| --- | --- |
| Workspace | After the current turn finishes and a review snapshot is available, supply a saved relative path such as `index.html`. Reopen the workspace preview to include subsequent changes. |
| Private browser | Select an allowed HTTPS site. You can change the path within that site. |
| Chrome | The desktop user shares each approved tab individually. Switch among them from the tab strip. Creating and closing Chrome tabs stays with the host. |
| Computer | Choose the host’s available display. The host determines which actions are permitted. |

## Connect an existing Chrome window

Sharing sends sites, tab titles, screenshots, controls and page text, including off-screen text, to GAIA Code. Your model may receive this data and it may be saved with the run. Avoid sharing sensitive pages.

Choose **Install Chrome extension** in the destination picker, including when there are no destinations. If the listing is available, choose **Open Chrome Web Store** on Mac or **Copy Chrome Web Store link** on iPhone or iPad. Open the link in Chrome on the paired desktop, review the permissions and confirm there.

When building a published app, set the Xcode build setting `GAIA_CODE_CHROME_EXTENSION_ID` to the verified listing ID. Only 32 lowercase letters from a through p enable the store action. Without a valid ID the sheet shows local setup.

1. For local development or while Store approval is pending, follow the [macOS and Windows developer guide](https://github.com/gaia-framework/gaia-framework/blob/feature/gaia-code-pilot/apps/local-agent/docs/chrome.md#install-a-development-build). Prepare the combined build for **Connect from chat**. The checked-in `apps/local-agent/browser/extension` folder supports toolbar sharing only. In `chrome://extensions`, enable **Developer mode**, choose **Load unpacked** and select the folder. Register the native host on the desktop with the ID shown by Chrome and pair your Code client. iPhone and iPad use the connected desktop.
2. For the store or chat build, enable **Toolbar sharing** in **Chrome access**. Open an approved page in a regular Chrome window. Click **GAIA Code · Share this tab** on each tab you want to use before connecting from the app. All selected tabs must share the same origin and window. A Chrome group is only a visual aid. Adding tabs to it never grants access.
3. Choose **Refresh browsers** in the setup sheet. Select the desktop and choose **Open browser**. Refresh does not open a browser or grant control.
4. Choose **Give control** only if all selected tabs can be sent to the model. The app marks the tab being controlled with an arrow. An unmodified temporary Chrome group also indicates the active position. Background and minimized windows remain shared.
5. **Take over** keeps the connection and pauses agent input. **Stop browser** ends the entire share without closing the desktop tabs. The app removes the spent destination. To reconnect or change the set, share tabs in Chrome again and refresh.

## Optional chat shortcut

When the server permits it, enable **Connect from chat** in the desktop extension once. In a paired interactive task, type `@chrome youtube.com <instruction>` to select an approved site or `@chrome "title phrase" <instruction>` to identify an already-open tab. Replace the example with your own site or title and request. Approval grants access to the selected tab for one turn. When this feature is unavailable, use the manual setup above.

The desktop extension controls website permissions for every paired client. New setups ask before using an unapproved site. **Allow once** authorizes this request. **Allow for this site** remembers the exact origin on that Chrome profile. **Allow for all sites** also allows future tab lists without prompting, within the desktop and server policies. Manage saved sites in the extension options. A prompt for the tab directory covers titles and sites only.

Use `@chrome active Read the heading.` for the active tab in the last focused normal Chrome window. For automatic selection, try `@chrome tabs Find the calendar demo and check the date.` This requires [tab discovery](https://github.com/gaia-framework/gaia-framework/blob/feature/gaia-code-pilot/apps/local-agent/docs/chrome.md#connect-from-a-task-message) and shares eligible site names and tab titles with the model. Chat needs no toolbar click. The desktop can still ask for a website or list decision.

## Control and privacy

- Sessions opened in the destination picker start under human control. **Give control** asks for confirmation before the model can use the shared page. Page content and screenshots can be sent to the model and saved with the run. Only share content that belongs in the task.
- **Take over** pauses further agent input. The active controller and available actions come from the server. The activity sheet lists recent events. The conversation’s browser activity row reopens the pane.
- **Hide view**, changing panes and backgrounding pause the viewer and drop its displayed frame. These actions leave the current controller in place. **Stop browser** ends the shared session for the task.
- Tap or click the captured page, drag to scroll or use the Mac scroll wheel. To type, select a field on the page, enter a line locally, then send it. Additional keys and scrolling are available in the keyboard menu.
- Pinch or choose **Zoom in** for a larger local image. Drag to pan and use **Reset zoom** to return to normal scrolling. Only **Fit to pane** requests a change to an existing host viewport, and it appears only for resizable targets.
- After an interrupted command, check the page before trying again. A stale control version or ended session triggers discovery. Input is never automatically repeated.

With review access, expand **Browser captures** in the latest **Activity** view to see the saved project's most recent model screenshot and its revision. The next prompt clears captures. Images load when you expand the section, without reconnecting to a browser. Chrome and private-site screenshots stay out of this section but can still be saved with the model run.

## Implementation and tests

`CodeSharedBrowserClient` requires the browser capability and an interactive target. It uses the existing Code workspace authentication and rejects unsupported operations before sending them. `SharedBrowserModel` serializes input, reads while visible and cancels reads when the pane closes. `BrowserFrame` handles aspect fitting, decoding and mapping points back to the host’s coordinates. Tab controls, input, activity, destination selection and the surface are in `GaiaCode/Views/Browser`.

Run `swift test` in the sibling SDK checkout. Use the GaiaCode Xcode scheme for `GaiaCodeTests/SharedBrowserTests` and `GaiaCodeUITests/SharedBrowserUITests`. The UI fixture uses synthetic page captures without a host connection. A live test also requires an enabled interactive backend and a host that has explicitly shared a destination.
