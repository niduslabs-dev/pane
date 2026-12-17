# Pane: how it works and why

The decisions behind Pane and how the mirror works.

- Code map and rules: `AGENTS.md`. This file is the reasoning.
- Research with sources: `~/Work/personal/.claude/research/emulator-mirror-grpc.md`.
- Releasing and its reasons: [releasing.md](releasing.md).

## Goal

- A small Mac app that mirrors a running Android emulator in a clean window, inside a device frame we draw ourselves.
- Forwards clicks, scrolls and keys to it.
- Replaces the emulator's own window (grey title bar, separate side toolbar) for day-to-day work.

## Decisions

Decided 2026-11-16 and 2026-11-17 unless a date or board says otherwise.

### Scope and stack

**Android emulator only**

- Physical phones would need scrcpy's protocol.
- The iOS Simulator would need private Apple frameworks.

**Transport: the emulator's own gRPC interface** (`EmulatorController`)

- Straight from Swift with gRPC Swift 2.
- No helper process for the stream.
- WebRTC isn't in the macOS emulator build.

**Repo**

- Public, GPL-3.0, like Drop.
- A Swift package with no Xcode project, Swift 6, macOS 15+.

**Code generation**

- A pinned `protoc` release downloaded into a gitignored folder. No Homebrew install.
- The generated Swift is committed.

**Unsandboxed**

- The App Sandbox blocks the discovery folder.

### Frame

**Our own frame**

- Drawn from the device's screen size (body, bezel, side buttons).
- Fits any emulator.
- Google's Pixel skins aren't bundled or downloaded: their licence is stated only in a sibling file's header, and "Pixel" is a trademark.

**No camera cutout drawn** (board 26, approved 2026-11-22)

- Android already draws it into the frames it streams and screenshots.

**Frame buttons work like the iOS Simulator's**

- Nearly flush with a light outline.
- The nearest slides out when the pointer comes within 24 pt, and pushes in while pressed.
- Click power or volume to press it; holding power passes through (power menu).
- Sent as key events over gRPC.

**Buttons per kind, from one set** (board 28, approved 2026-11-22)

- Every kind uses `Theme.Frame.buttons`: power at 150 pt, volume up at 232, volume down at 278, at the 700 pt reference height times the frame's scale.
- Only the edge and the end the points are measured from change.
- No table keyed by model, nothing measured from Google's artwork.

**The device kind comes from `config.ini`, not the name** (board 28)

- The switcher glyph follows (changes board 20, which went by name).

**Fold control** (board 28)

- Fold/Unfold (⇧⌘F) and a Posture submenu with only the AVD's postures, in More and the Device menu, foldables only.
- Both call `setPosture`. A refusal says "Couldn't change the posture."
- No hinge-angle slider.
- The tick and label follow the emulator's posture notifications, so a fold from adb moves them too.

Button placement per kind:

| Kind | Edge | Measured from |
|---|---|---|
| Phone, foldable (open and closed), any fallback | Right | Top |
| Tablet | Top edge of its landscape body | Right end, power nearest the corner |

Device kind rules:

**Foldable** (Android Studio's rule)

- `hw.sensor.hinge=yes`.
- A hinge count above 0.
- A posture list matching its angle definitions.
- No `hw.resizable.configs`.

**Tablet**

- A phone or tablet image (`tag.id` default, google_apis, google_apis_playstore, google_atd, aosp_atd).
- A short side of at least 600 dp.

**Phone**

- Everything else, Automotive, Desktop, TV and Wear included.

Flip and fold-out reshapes follow board 27, unverified.

### Window and chrome

**Chrome matches Apple's Device Hub** (measured with the Accessibility API)

- Traffic lights, then the device name over model and Android version, left-aligned.
- More as a real toolbar item.
- Under the device a 36 pt glass capsule (Home, Screenshot, Record) and a 36 pt glass circle (Rotate).

**No full screen**

- The green button zooms to Fit Screen.
- Back is an edge swipe.

**Home and Rotate are our own symbols**

- Drawn by `scripts/make-symbols.py` from measurements of Device Hub's toolbar.
- Never from Apple's artwork.

**Glass window in light mode too**

- Jatin's choice (the studio guide says solid paper).
- Recorded as a deviation in `AGENTS.md`.

**Window menu sizes like the Simulator's**

- Physical Size, Point Accurate (1 dp = 1 pt), Pixel Accurate (1 px = 1 backing pixel), Fit Screen (Command-1 to 4), Zoom In and Out.
- Fit Screen the first time, then the last mode per emulator.
- Pixel Accurate may run past the screen edge, as in Simulator.

**Menus are Pane's own panels** (`PaneMenu`), never `NSMenu`

- `NSMenu` can't be shown or captured while Pane is in the background.
- The menu bar keeps native items with the same commands.

**Tools share one pattern**

- The toolbar swaps to a pill with the tool's name and Done.
- Clicks, scrolls, keys and frame buttons stay in Pane.
- Esc or Done ends it. One tool at a time.

**One window per emulator**

- Closing the last window quits Pane and leaves emulators running.

**Dialogs are a card inside the window** (2026-12-18)

- Shut down, Restart, Open link, Set location and Export GIF open a card near the window's bottom, over a dim. A system sheet was wider than the small window.
- Return runs the highlighted action, also Shut Down and Restart. Esc or a click outside cancels.
- Until 2026-12-18 Cancel was the default there. Jatin chose the quicker key, knowing the risk, so a held or too early Return does nothing.
- A card closes when its emulator goes away, and acts only on the emulator it names.

**Shut Down and Restart always ask** (2026-12-18)

- Also for an emulator Pane started. Remembering which ones those are across launches was built and dropped: one rule is easier to trust.
- Stop on a slow start doesn't ask. Nothing is running yet.

### Emulators, capture and input

**No emulator running**

- The window is small (296 × 620), as in Device Hub: a picture of the device, its name, Start, and "Choose another emulator" with two or more. Board 30, approved 2026-12-17.
- One small size for every device, not resizable.
- It grows once Android is live, not at the boot logo as Device Hub does. Pane starts emulators without the boot animation, so earlier frames would be black.
- It shrinks as soon as Shut Down is pressed, before the emulator has gone.
- Starting, booting, reconnecting and restarting never change its size.
- It grows and shrinks around its centre, which is the one spot remembered per emulator. Near a screen edge it shifts to fit and comes back.
- Stop appears 30 s after Start and covers booting too.

**Pane starts emulators**

- As well as attaching to running ones.
- The emulator runs headless (`-no-window`). Pane is how it is seen.

**Pane never starts one on its own**

- Only Start and Restart do.

**Start when the emulator already runs, but Pane can't reach it** (board 31, approved 2026-12-18)

- It happens when the registration file was deleted before Pane connected. A second copy of the same emulator quits at once, so Start can't work.
- Pane finds the running one by the lock file in the AVD's folder, gives it 5 s to finish closing, then says so and offers Restart emulator.
- Restarting asks first, as it always does.

**Record and screenshots**

- Record saves the frames Pane already receives as H.264 `.mov` (variable frame rate, the emulator's frame times).
- Screenshots are full-size PNGs from the emulator.
- Both are named like macOS's own captures and go where macOS screenshots go (`location` in `com.apple.screencapture`), else the Desktop.

**Scrolling is a touch drag, not `WheelEvent`**

- Phone AVDs have no wheel device, so the emulator drops wheel events.

## How it works

### Discovery

- Each running emulator writes `~/Library/Caches/TemporaryItems/avd/running/pid_<pid>.ini` with `grpc.port` and `grpc.token`.
- Pane watches that folder (kqueue, no polling) and authenticates with `authorization: Bearer <token>`.
- The file says how to reach an emulator, not that it runs. Cleanup tools clear `~/Library/Caches`, so Pane stays connected until the emulator's process ends.
- One with no file that also stops answering is let go after two failed reconnects: the window shrinks and shows Start. Pane connects again if it answers or registers.
- gRPC is on by default since emulator 37.2.13.

### Frames

- `streamScreenshot` in RGBA at the view's pixel size (set both width and height, or it ignores scaling).
- Restarted only on resize (debounced) or rotation.
- The emulator sends a frame only when the screen changes.
- Metal wasn't needed (42 to 59 fps while scrolling).

### Rotation

- The physical model's z angle, as Android Studio does.
- The emulator eases the angle, so a turn can briefly report another orientation. Pane follows only the one it asked for.

### Input

- One long-lived `streamInputEvent` call for mouse, touch, scroll and keys.
- Window points map to device pixels through the drawn screen rectangle and the rotation.
- A release is always sent when the pointer leaves or the window loses focus, so no touch sticks.

### Live screen size (board 27, 2026-11-22)

- The window always has the shape of the screen Android shows.
- Each frame's `ImageFormat.foldedDisplay` (exact pixels, portrait) wins over `config.ini`'s `hw.lcd`.
- Not followed: `getDisplayConfigurations` (never changes on a fold) and `wm size` overrides (change neither stream nor touch).
- A frame of another size or orientation than the stream asked for is dropped and starts the reshape.
- Each AVD's last folded shape is remembered (`liveScreenSize.<avd>`), so a folded Fold opens folded.
- Research: `.claude/research/fold-stretch.md`.

### Reshape

- Held touches are released and clicks wait.
- The last frame is blurred (`revealBlur`, 8 pt) and dimmed (`scrim`) as a layer filter on the screen, filling it cropped and centred.
- Meanwhile `WindowMorph` steps the window and an interpolated `DeviceFrameLayout` on `slideIn` from a display link, and the stream restarts at the new size.
- Top edge and centre are held, clamped to the display. The centre asked for is kept across reshapes (`HeldCentre`), so the window server's rounding never walks the window sideways.
- The new frame waits under the veil until the morph settles (`ReshapeTransition`), then the veil eases out over `fade`.
- A turn from Pane's button starts on the click and fades the side buttons.
- Reduce Motion: new size at once, then a 200 ms crossfade.
- Pane keeps the height the user chose and shows max(chosen, the shape's minimum), so forced raises never stick.

## "Show All Emulators in Pane"

When on (Settings), every emulator launched from the SDK Pane wraps runs headless and opens in Pane.

- Plan, spike results and sources: the workspace's `studio/pane/takeover.md` (approved by Jatin 2026-11-22; boards 23 and 25).
- Replaced 1.0's shadow SDK, which reached only shells started after install, let `sdkmanager` write into it, broke on updates through it and fixed Pane's path.

### The wrapper

- Sits in the real SDK (`Sources/PaneTakeover/TakeoverWrapper.swift`): `<sdk>/emulator/emulator` becomes a script, and the real launcher is `emulator-real` beside it.
- An AVD launch (`@name`, `-avd name`) asks Pane to show it (`open -b <Pane's bundle id> pane://attach?avd=… --args --attach …`, which starts Pane when it isn't running and brings that emulator's window to the front; Jatin, 2026-12-09), then `exec`s the real launcher with `-no-window` (before any `-qemu`).
- Pass through, never opening Pane: `-no-window`, `-qt-hide-window` (Studio's tool window), info calls and `PANE_TAKEOVER=0`.
- When `open` fails (Pane in the Trash), the emulator runs as without Pane, window and all.
- No path is baked in, so Pane can move.
- **Expo and RN CLI** run `$ANDROID_HOME/emulator/emulator @<avd>` with `spawn`, no shell. The kernel runs the script, and `exec` keeps the PID, so Expo's "quit before it opened" check holds (checked with Expo's exact call on a scratch SDK, 2026-11-22).
- **Pane's own launches skip the wrapper** (`AndroidSDK.launchable`: `emulator-real` when it's there), or Pane would ask itself to attach.

### On and off

- **On means the user's choice,** saved with the SDK's real path (`PaneSettings.takeoverSDKPath`), never "the wrapper is there now".
- The SDK is resolved once when the switch turns on, in this order:
  1. `PANE_REAL_SDK` (checks);
  2. the login shell's `ANDROID_HOME`/`ANDROID_SDK_ROOT` (`$SHELL -l -i -c`, since Pane opened from the Dock or by the wrapper has launchd's environment);
  3. Pane's own lookup.
- **Off** unloads and deletes the agent and renames `emulator-real` back over the wrapper (one atomic step).
- **On other people's Macs:** off by default, never turned on by Pane or by an update, except to carry 1.0's switch forward.
- **Debug builds refuse the real work** unless `PANE_REAL_SDK` and `PANE_LAUNCH_AGENTS` point at scratch folders (and run the 1.0 migration only with `PANE_SHADOW_SDK` set), so a debug copy never wraps the real SDK.

### Repair after an emulator update

An emulator update replaces `sdk/emulator` whole, so the wrapper goes with it. sdkmanager and Studio share `BasicInstaller`: unpack while `emulator/.installer` exists, rename to `emulator.backup`, rename the new folder in, write `package.xml`, delete the backup.

**One repair** (`TakeoverRepair.wrap`) puts it back:
- Waits for no `.installer`, no `emulator.backup`, a `package.xml` and 2 s of quiet.
- Holds a `flock` (`~/Library/Caches/dev.niduslabs.pane/takeover-repair.lock`).
- Works through one directory handle (`linkat`, `openat`, `renameat`), so a folder swapped mid-repair takes the whole repair with it.
- Hard-links `emulator` to `emulator-real`, then renames the wrapper over `emulator`, so a launcher always exists.
- Leaves a script that isn't Pane's alone. A no-op when already wrapped.

**Who repairs:**
- Pane, on launch and on every change to the SDK's root folder while it runs (`SDKFolderWatcher`).
- A launch agent when Pane isn't running: `~/Library/LaunchAgents/<bundle id>.takeover-repair.plist` runs `Pane Emulator --repair <sdk> --bundle-id <id>` on `WatchPaths` = `<sdk>/emulator`. launchd keeps watching across the folder swap. It must be the real path, not a symlink.
- It's a per-user plist, not an `SMAppService` agent, because a bundled plist is fixed and the SDK can be anywhere.
- `AssociatedBundleIdentifiers` names Pane in macOS's notice and in Login Items.
- Pane rewrites the plist only when its contents change (the helper's path after a move, another SDK) and reloads it when launchd doesn't have it.
- Its output goes to `~/Library/Logs/Pane/takeover-repair.log`.

**Background item turned off** in System Settings:
- `SMAppService.statusForLegacyPlist(at:)` says `.requiresApproval`. It says `.enabled` for a tracked legacy agent that's on (verified on this Mac's agents); the off case is from the documentation, not seen live.
- Settings then says repairs are off, with Open Login Items. Pane still repairs on launch.

**"Background Items Added" shows only the first time:** macOS doesn't show it for the repair agent when Pane already has a Background Task Management record. Jatin turned the switch on in 1.1.0 on 2026-11-22: no notice, and the agent works. Board 25 draws the notice for a first-time install only.

### Moving from 1.0 and leftovers

- The first launch that finds the shadow SDK or its shell blocks runs the old uninstall (`scripts/emulator-takeover.sh uninstall`, bundled, which backs up each config first). When the old switch was fully on, it turns the new one on.
- If the uninstall fails, the new switch stays off and Settings says so the next time it opens.
- Pane dragged to the Trash leaves the wrapper (it runs the real launcher, since `open -b` fails) and the agent (its job fails quietly).
- Clean up by putting Pane back and turning the switch off, or by hand:

  ```sh
  launchctl bootout gui/$(id -u)/dev.niduslabs.pane.takeover-repair
  # then delete that plist, and:
  mv <sdk>/emulator/emulator-real <sdk>/emulator/emulator
  ```

- An emulator update also clears the wrapper.

## Risks

| Risk | Answer |
|---|---|
| Raw frames are large (10.4 MB full size) | Pane asks for the view's size (see below) |
| The proto can change between emulator versions | Copied protos pinned, emulator version checked at runtime |
| Auth may move to JWT only | The key-file route is the fallback |
| Emulator 37.2.13 crashes under any screen stream | See `AGENTS.md`, "The emulator build" |

- Full-size frames double the latency and data, and Pane drops frames (measured 2026-11-17).

## Not in v1

- Command shortcuts other than paste (copy, cut, select all) aren't forwarded to Android.
- No multi-touch (pinch).
- No physical phones.
