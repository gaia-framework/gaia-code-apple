# Task browser on Apple platforms

Open **Browser** from the globe in an interactive task or from the inspector’s **+** menu. The task has one shared session. Opening the pane on another paired device shows the same page and control state.

**Run app** still uses its own isolated preview. This tab is now called **App preview** to distinguish it from the shared task browser.

## Where the page runs

The host advertises destinations for each task. Devices only display supported options.

| Destination | How to open it |
| --- | --- |
| Workspace | After the current turn finishes and a review snapshot is available, supply a saved relative path such as `index.html`. Reopen the workspace preview to include subsequent changes. |
| Private browser | Select an allowed HTTPS site. You can change the path within that site. |
| Chrome | The user on the host selects one tab or a group of same-origin tabs. Switch among the shared tabs from the tab strip. Creating and closing Chrome tabs stays with the host. Sharing continues in the background, even while Chrome is minimized. Choose **Stop browser** here or stop sharing in Chrome. |
| Computer | Choose the host’s available display. The host determines which actions are permitted. |

## Control and privacy

- New sessions start under human control. **Give control** asks for confirmation before the model can use the shared page. Page content and screenshots can be sent to the model and saved with the run. Only share content that belongs in the task.
- **Take over** pauses further agent input. The active controller and available actions come from the server. The activity sheet lists recent events. The conversation’s browser activity row reopens the pane.
- **Hide view**, changing panes and backgrounding pause the viewer and drop its displayed frame. These actions leave the current controller in place. **Stop browser** ends the shared session for the task.
- Tap or click the captured page, drag to scroll or use the Mac scroll wheel. To type, select a field on the page, enter a line locally, then send it. Additional keys and scrolling are available in the keyboard menu.
- Pinch or choose **Zoom in** for a larger local image. Drag to pan and use **Reset zoom** to return to normal scrolling. Only **Fit to pane** requests a change to an existing host viewport, and it appears only for resizable targets.
- After an interrupted command, check the page before trying again. A stale control version or ended session triggers discovery. Input is never automatically repeated.

## Implementation and tests

`CodeSharedBrowserClient` requires the browser capability and an interactive target. It uses the existing Code workspace authentication and rejects unsupported operations before sending them. `SharedBrowserModel` serializes input, reads while visible and cancels reads when the pane closes. `BrowserFrame` handles aspect fitting, decoding and mapping points back to the host’s coordinates. Tab controls, input, activity, destination selection and the surface are in `GaiaCode/Views/Browser`.

Run `swift test` in the sibling SDK checkout. Use the GaiaCode Xcode scheme for `GaiaCodeTests/SharedBrowserTests` and `GaiaCodeUITests/SharedBrowserUITests`. The UI fixture uses synthetic page captures without a host connection. A live test also requires an enabled interactive backend and a host that has explicitly shared a destination.
