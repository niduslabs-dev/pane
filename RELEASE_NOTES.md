# Release notes

The release workflow takes the section for the version it builds: its "- " lines go in the
GitHub release and the update feed, and the first three show in Pane's update surface. Keep
them short, one change per line, with no full stop at the end. Add a `## X.Y.Z` section
before tagging `vX.Y.Z`. Pane also bundles this file: Settings' What's new lists every
section up to the running version.

## 1.4.0

- Dialogs are now a small card inside Pane's window
- Shut Down and Restart always ask first

## 1.3.1

- Pane stays connected when a cleanup tool clears the Mac's caches
- Start says when the emulator is already running, and offers to restart it

## 1.3.0

- With no emulator running, Pane is a small window with your device and Start
- It grows when Android is ready and shrinks back to the same spot when you shut down
- A start that takes too long can now be stopped while Android is booting
- Fixed the spinner that couldn't be seen in light mode

## 1.2.4

- Emulators keep their last state by default
- New Snapshots setting: keep state, don't save, or always cold boot
- Shut Down saves the emulator's state first and shows its progress
- The emulator command now opens its window in front
- Fixed dragging files onto the window

## 1.2.3

- App icon looks the same at every size

## 1.2.2

- New app icon

## 1.2.1

- Refreshed colours in signal blue, with a deeper dark mode

## 1.2.0

- Foldables show the folded screen at its real shape
- Folding and rotating reshape the window smoothly
- Clicks on a folded screen land where you click
- Fold, unfold and change posture from More or with Shift-Command-F
- Tablets show their buttons on the top edge

## 1.1.1

- The camera hole is now the device's own, at its real size and place

## 1.1.0

- Show all emulators in Pane now works from every terminal and tool. macOS lists its repair helper under Login Items

## 1.0.3

- Settings shows an update in the version row: checking, downloading, ready and any failure
- What's new in Settings lists the release notes, newest first
- A check started from Settings no longer opens the update popup
- Settings says which version Pane updated to

## 1.0.2

- Device › Switch Emulator… (⌘E) opens the emulator switcher from the keyboard

## 1.0.1

- Screenshots follow macOS's Save to setting, including Clipboard
- A screenshot flashes the screen and says where it went
- Recording slides open with the time and says where the movie went
- The recording time rolls smoothly and no longer adds memory as it counts
- Pane no longer stays in the Dock after quitting when it started an emulator
- Recording a screen that doesn't change now saves a movie as long as the recording
- Stopping a recording no longer flashes a dark dot on the Record button
- The emulator switcher shows each emulator's device and status, and looks like a control
- The recording time's colon no longer jumps as the seconds roll
- Rotating turns the window in about a third of a second, also on the home screen
- Pressing Record no longer freezes the window for a moment
- Recording uses about 100 MB less memory

## 1.0.0

- Your Android emulator in a clean window, inside a device frame
- Click, scroll and type on the screen. The frame's power and volume buttons work
- Inspect layout, measure and pick colours, in dp
- Drop an app on the screen to install it. Share the clipboard
- Screenshots and recordings, with the device frame if you want it
- Every emulator can open in Pane, without its own window
