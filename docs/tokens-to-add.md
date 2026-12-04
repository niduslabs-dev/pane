# Pane: tokens to add

Pane's own values still written in `Theme.swift` and `Kit/Kit.swift`, with no studio token yet. Each item is a proposal for Jatin.

- Shared values already come from `Sources/Pane/Theme/ThemeTokens.swift` (`scripts/sync-tokens.sh`), adopted 2026-11-17. Both `Theme.swift` and `Kit/Kit.swift` read it.
- Until Jatin decides an item, its value stays where it is, named, with its reason. None is a new raw value.
- The full value-by-value table from adoption: git history of the workspace's `studio/pane/adoption.md`.
- **Kit keeps its names.** `Kit.*` is a table of `ThemeTokens` reads plus Drop's own values, so call sites didn't move. Why: renaming every call site to `ThemeTokens.*` would make Pane's kit files differ from Drop's line by line and break the both-ways sync. Do it when Drop adopts the tokens.
- **Engine values stay in `Theme`** (`Theme.Timing`, `Diagnostics`, `Export`, snapping, frame and screen geometry limits, `Notice` and `Drop` durations). Why: they aren't design values. `tools/design/checks/static` on Pane finds only these, outside the theme files.

**`Theme.Screen.actionGap`, `Capsule.startPadding`**

- Values: 20, 20.
- Off the scale on purpose (board 3).
- Proposal: `app.pane.size.screen.actionGap`, or move to 24.

**`Theme.Sheet.rowPaddingV`**

- Value: 9 (commented).
- Proposal: `app.pane.size.recentRow.paddingY`, or 8.

**`Theme.Sheet.width`**

- Value: 355.
- A recorded deviation (`size.sheet.confirmationWidth` 420).
- Proposal: `app.pane.size.sheet.width`.

**`Theme.ErrorCard.glyphSize`, `TitleButton.paddingH` 9, `chevronSize` 8, `Notice.height` 28 and its shadow, `ModePill.shadow*`**

- Proposal: `app.pane.size.*` and `app.pane.shadow.notice`, `shadow.modePill`.

**`Theme.Typeface.statusDetail` (11 mono), `cardTitle` (15 regular), `modePill` and `notice` (12 medium)**

- Proposal: type styles `type.captionMono`, `type.sectionTitleRegular`, `type.calloutMedium`.

**`Theme.Drop.outlineWidth` 1.5, `scrimOpacity` 0.72**

- Proposal: `app.pane.size.dropOutline` (or reuse `app.pane.size.chip.outline`), `app.pane.opacity.dropScrim`.

**`Theme.CaptureFlash.peakOpacity`, `colour`**

- Values: 0.5, white (`#FFFFFF`, both modes).
- Proposal: `app.pane.opacity.captureFlash` and `app.pane.color.captureFlash`.
- Contract: `contracts/apps/pane/captureFlash.yaml` (2026-11-17; colour added 2026-11-18).

**`Kit.Motion.roll*`**

- Values: Drop's (rise 6, scale 0.8, blur 1.5, spring 0.35/0.4, stagger 0.07/0.15).
- Proposal: shared `motion.roll.*` tokens with Drop (`numericRoll`).

**`Theme.Window` title-row extras**

- Values: `fallbackTitleLeading` 108, `titleRowTrailingPadding` 56, `cascadeStep` 28.
- Proposal: `app.pane.size.titleRow.*`.

**`Theme.Frame` geometry and colours**

- Geometry: edge widths, inner edge inset, button edge and corner, hit outset, button positions.
- Colours: `frameInnerEdge`.
- Proposal: `app.pane.size.frame.*`, `app.pane.color.*` in one assets change.
- The body, edge, buttons and empty screen read the palette's neutral scale since 2026-12-04, so `app.pane.color.frameBody`, `frameEdge`, `frameButton`, `frameButtonNear` and `screenEmpty` can be retired.

**`Theme.Menu` widths and positions**

- Values: `switcherWidth` 262, `submenuWidth` 150, `switcherSubmenuWidth` 242, `lineSpacing` 1, menu positions (`moreTop`, `switcherTop`, submenu shift and drop).
- Proposal: `size.menuPanel.*` for the widths; positions stay Pane's.

**`Theme.Menu.statusDot` 8, `glyphArt` 14**

- The switcher's status dot and device glyph (board 20, 2026-11-18).
- Proposal: `app.pane.size.statusDot` (`contracts/apps/pane/DeviceStatus.yaml`); `glyphArt` stays Pane's.

**`Theme.InfoPopover`**

- Values: `width` 280, `paddingH` 14, `leading` 150, `lineSpacing` 5.4.
- Proposal: `size.infoPopover.*`.
- Drop's is `Kit.Settings.infoWidth` 260: settle one.

**`Theme.Tools` card, loupe and swatch sizes, `haloWidth`, shadows**

- Proposal: `app.pane.size.tools.*`.

**`Kit.*` Drop-only values**

- Listed in the workspace's `studio/drop/adoption.md`.
- Proposal: with Drop's adoption.
