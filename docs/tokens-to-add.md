# Pane: token follow-ups

Pane's tokens were settled on 2026-12-13. `Theme.swift` and `Kit/Kit.swift` now read `ThemeTokens` for every design value. What's left is below.

- **What stays written in `Theme`:** engine values (`Theme.Timing`, `Diagnostics`, `Export`, snapping, the frame's screen heights and limits, `Notice` and `Drop` durations), `Theme.Menu`'s positions (`moreTop`, `switcherTop`, the submenu shift and drop) and `glyphArt`. They aren't shared design values.
- **Kit keeps its names.** `Kit.*` is a table of `ThemeTokens` reads plus Drop's own values, so the kit files still copy between the apps.

## Left for Drop (in Drop's repo)

**Roll values**
- Read the shared `motion.roll.*` tokens in Drop's `Theme.Motion.roll*`, as Pane's `Kit.Motion` does now. The values are the same as Drop's current ones.

**ⓘ popover**
- `size.infoPopover.width` is 296: the card, padding included. Drop's `Theme.Settings.infoWidth` (260) is the text's width, inside 16 of padding (292 in all).
- At 296 (text 264), Drop's skip-prompt text takes 4 lines instead of 5, with no lone "launch." on the last line. Measured with `.claude/checks/tokens/wrap.swift`.
- Pane's `Kit.Settings.infoWidth` (260) is Drop's copy and isn't read by Pane. Swap it for the token in both apps' kit files in the same session.
- Optional: `size.infoPopover.paddingX` (14) and `lineSpacing` (5.4) are Pane's. Drop pads its native popover 16 on every side; adopt them or keep 16 as a named deviation.

**Drop-only `Kit` values**
- Listed in the workspace's `studio/drop/adoption.md`, settled with Drop's adoption.

## Open for Pane

**Retire the old frame colours**
- `app.pane.color.frameBody`, `frameEdge`, `frameButton`, `frameButtonNear` and `screenEmpty` are no longer read by Pane. Since 2026-12-04 the frame uses the palette's neutral steps.
- They can't go yet: the kit page still draws the frame with them (`tools/design/tools/kit/components.css`, `.k-frame` and `.k-edge`). The `DeviceFrame` and `FrameButton` contracts name them too.
- To retire them, point the kit page and both contracts at Pane's neutral steps first, then delete the tokens.
