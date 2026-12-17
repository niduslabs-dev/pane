import AppKit
import PaneCore
import SwiftUI
import UniformTypeIdentifiers
import os

/// One Pane window and the emulator it shows: owns the window's model, is the window's
/// delegate, runs the menus' commands, opens the cards and the emulator switcher, and
/// remembers where each emulator's window sits.
@MainActor
final class PaneWindowController: NSObject, NSWindowDelegate, NSMenuItemValidation {
    let model: PaneModel
    private(set) var window: PaneWindow!
    /// Asked for a second window (the switcher's Open in New Window).
    var openInNewWindow: (String) -> Void = { _ in }
    /// Told when the window became key or closed.
    var onBecameKey: () -> Void = {}
    var onClose: () -> Void = {}
    /// Told when the AVD the window is about changed.
    var onShownAVDChange: (String?) -> Void = { _ in }

    /// The AVD the window's position belongs to; nil until one is placed.
    private var placedAVD: String?
    /// Where the window belongs: the centre both its sizes share. Only the user moves it; a
    /// window shifted to fit the screen, folded or turned comes back to it.
    private var spot = WindowSpot(centre: .zero)
    /// True while Pane itself moves or resizes the window, so that isn't taken for a drag.
    private var isAdjustingFrame = false
    /// The window's morph to a new device shape while it runs (board 27).
    private var morph: WindowMorph?
    /// Shut Down's short wait before the window shrinks, so the Stopping… pill is seen first.
    private var pendingShrink: Task<Void, Never>?
    private let log = Logger(subsystem: "dev.niduslabs.pane", category: "window")

    init(settings: PaneSettings = .shared, initialAVD: String? = nil) {
        model = PaneModel(settings: settings, initialAVD: initialAVD)
        super.init()
        window = PaneWindow(model: model, onMore: { [weak self] in self?.toggleMoreMenu() })
        window.delegate = self
        model.hostWindow = window
        model.onWindowContentSizeChange = { [weak self] size, byUser in
            guard let self else { return }
            self.adjusting {
                // A size the user chose opens around the window's spot, which stays put.
                if byUser {
                    self.window.setFrame(self.frame(forContentSize: size), display: true)
                } else {
                    self.window.setContentSizeKeepingTop(size)
                }
            }
        }
        model.onWindowSizeChange = { [weak self] before in self?.sizeChanged(from: before) }
        model.onReshape = { [weak self] from, to, animated in self?.reshape(from: from, to: to, animated: animated) }
        model.onShowSwitcher = { [weak self] in self?.showSwitcher() }
        model.onShowMore = { [weak self] in self?.toggleMoreMenu() }
        model.onShowEmulators = { [weak self] anchor in self?.showEmulatorsMenu(above: anchor) }
        model.onRestartBlocked = { [weak self] in self?.restartBlocked() }
        model.onCommand = { [weak self] command in self?.perform(command) }
        model.onCardChange = { [weak self] isOpen in self?.cardChanged(isOpen: isOpen) }
        followCard()
        if let trailing = window.trafficLightsTrailingEdge {
            model.titleLeadingInset = trailing + Theme.Window.titleGap
        }
        adjusting { window.center() }
        spot = WindowSpot(frame: window.frame)
    }

    /// Looks for the window's emulator, then shows the window at the size that goes with what
    /// it found: the device's when one runs, small when not. `activate` brings it in front.
    func start(activate: Bool) {
        model.start()
        adjusting {
            window.setResizable(!model.isSmall)
            window.setContentSize(model.shownLayout.windowContentSize)
            window.center()
        }
        spot = WindowSpot(frame: window.frame)
        followShownAVD()
        followTitle()
        // Showing a window can nudge it onto the screen, which isn't the user moving it.
        adjusting {
            if activate {
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFront(nil)
            }
        }
        TitlebarToolbar.identifyMore(in: window)
    }

    /// Opens a step right of and below `other`, as a new window does, unless this emulator's
    /// window already has a place.
    func cascade(from other: PaneWindowController) {
        guard let shown = model.shownAVDName, !model.settings.hasWindowSpot(for: shown) else { return }
        let frame = other.window.frame
        adjusting {
            window.setFrameTopLeftPoint(
                CGPoint(x: frame.minX + Theme.Window.cascadeStep, y: frame.maxY - Theme.Window.cascadeStep))
        }
        spot = WindowSpot(frame: window.frame)
    }

    /// The window's title is its emulator's name, for VoiceOver, Mission Control and the Window
    /// menu; the title bar draws its own.
    private func followTitle() {
        window.title = withObservationTracking {
            model.title
        } onChange: { [weak self] in
            Task { @MainActor in self?.followTitle() }
        }
    }

    /// Runs `change` as Pane's own move or resize of the window, not the user's.
    private func adjusting(_ change: () -> Void) {
        isAdjustingFrame = true
        change()
        isAdjustingFrame = false
    }

    // MARK: Position per emulator

    /// Watches which AVD the window is about; each has its own remembered position.
    private func followShownAVD() {
        let shown = withObservationTracking {
            model.shownAVDName
        } onChange: { [weak self] in
            Task { @MainActor in self?.followShownAVD() }
        }
        guard takeSpot(of: shown), morph == nil else { return }
        adjusting { window.setFrame(frame(forContentSize: model.shownLayout.windowContentSize), display: true) }
    }

    /// Makes the spot the one remembered for `shown`. False when the window stays where it is:
    /// it is already this AVD's, or the AVD has no place of its own yet.
    private func takeSpot(of shown: String?) -> Bool {
        guard shown != placedAVD else { return false }
        placedAVD = shown
        onShownAVDChange(shown)
        let fullSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: model.layout.windowContentSize)
        ).size
        guard let shown, let saved = model.settings.windowSpot(for: shown, fullSize: fullSize),
            // Never restore to somewhere no screen shows any more.
            NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved.frame(size: fullSize, in: nil)) })
        else { return false }
        spot = saved
        return true
    }

    /// The window's frame for a content size around its spot, on the display that shows most of
    /// it. The small window goes exactly where the user left it, also partly off the screen.
    private func frame(forContentSize size: CGSize) -> NSRect {
        let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        return spot.frame(size: size, screens: NSScreen.screens.map(\.visibleFrame), staysExact: model.isSmall)
    }

    /// The user put the window somewhere: that is its emulator's place from now on.
    private func rememberPosition() {
        guard !isAdjustingFrame, !window.isZooming, morph == nil else { return }
        moveSpot(to: WindowSpot(frame: window.frame))
    }

    private func moveSpot(to new: WindowSpot) {
        spot = new
        log.info("Moved by the user to \(new.centre.x), \(new.centre.y)")
        if let placedAVD { model.settings.setWindowSpot(new, for: placedAVD) }
    }

    func windowDidMove(_ notification: Notification) { rememberPosition() }

    // MARK: Growing and shrinking (board 30)

    /// The size rule chose the other size. `before` is the layout the window draws now. Shut
    /// Down's shrink waits a moment, with the screen black and the pill up.
    private func sizeChanged(from before: DeviceFrameLayout) {
        pendingShrink?.cancel()
        pendingShrink = nil
        let shrinks = model.sizeRule.size == .small
        guard shrinks, model.status == .shuttingDown, window.isVisible, !reducesMotion else {
            changeSize(from: before)
            return
        }
        pendingShrink = Task { [weak self] in
            try? await Task.sleep(for: Theme.SmallWindow.shrinkDelay)
            guard let self, !Task.isCancelled else { return }
            self.pendingShrink = nil
            self.changeSize(from: self.model.shownLayout)
        }
    }

    /// Grows or shrinks the window around its spot to the size the rule chose, starting from
    /// wherever a running morph has got to.
    private func changeSize(from before: DeviceFrameLayout) {
        let small = model.sizeRule.size == .small
        guard small != model.isSmall else { return }
        _ = takeSpot(of: model.shownAVDName)
        morph?.stop()
        morph = nil
        model.showSmallWindow(small)
        if small { window.setResizable(false) }
        let to = small ? model.smallLayout : model.layout
        let target = frame(forContentSize: to.windowContentSize)
        log.info(
            "\(small ? "Shrinking" : "Growing", privacy: .public) around \(self.spot.centre.x), \(self.spot.centre.y)")
        if window.isVisible, !reducesMotion {
            run(from: before, to: to, targetFrame: target, anchor: .centre)
        } else {
            model.morphStep(nil)
            adjusting { window.setFrame(target, display: true) }
            settled()
        }
        if !small, window.isKeyWindow, model.card == nil { window.makeFirstResponder(model.screenView) }
    }

    private var reducesMotion: Bool {
        MotionOptions.reduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// Runs a morph and settles the window at its end.
    private func run(from: DeviceFrameLayout, to: DeviceFrameLayout, targetFrame: NSRect, anchor: WindowMorph.Anchor) {
        model.morphStep(from)
        let startFullness = model.fullness
        let targetFullness: CGFloat = model.isSmall ? 0 : 1
        let next = WindowMorph(
            window: window, from: from, to: to, targetFrame: targetFrame, anchor: anchor,
            onStep: { [weak self] layout, progress in
                self?.model.morphStep(
                    layout, fullness: startFullness + (targetFullness - startFullness) * progress)
            },
            onSettled: { [weak self] in
                self?.model.morphStep(nil)
                self?.settled()
            })
        morph = next
        next.start()
    }

    /// The window has its new size: it can be resized again if it is the device's, and the
    /// reshape's veil can clear.
    private func settled() {
        adjusting { window.setResizable(!model.isSmall) }
        morph = nil
        model.reshapeSettled()
        // The device's size changed while the window was on its way (another display).
        let size = model.shownLayout.windowContentSize
        if !window.hasContentSize(size) { adjusting { window.setContentSizeKeepingTop(size) } }
    }

    // MARK: Reshape

    /// Morphs the window and the drawn device to a new shape (a fold or a turn), starting from
    /// wherever a running morph has got to. Without animation (Reduce Motion, or a window
    /// that isn't on screen) the window takes the new size at once.
    ///
    /// A fold or a turn keeps the top edge; one that comes while the window is still growing
    /// goes on growing around its spot.
    private func reshape(from: DeviceFrameLayout, to: DeviceFrameLayout, animated: Bool) {
        let anchor = morph?.anchor ?? .top
        morph?.stop()
        morph = nil
        let target =
            switch anchor {
            case .top: window.frameKeepingTop(forContentSize: to.windowContentSize, from: window.frame)
            case .centre: frame(forContentSize: to.windowContentSize)
            }
        guard animated, window.isVisible else {
            model.morphStep(nil)
            adjusting { window.setFrame(target, display: true) }
            settled()
            return
        }
        run(from: from, to: to, targetFrame: target, anchor: anchor)
    }

    // MARK: Commands

    @objc func runDeviceCommand(_ sender: NSMenuItem) {
        guard let command = sender.deviceCommand else { return }
        perform(command)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { DeviceMenu.validate(item, model: model) }

    func perform(_ command: DeviceCommand) {
        if model.card != nil, command.waitsForCard { return }
        switch command {
        case .openLink: showOpenLink(text: "")
        case .copyScreenshot: model.copyScreenshot()
        case .saveScreenshot: model.saveScreenshot()
        case .exportGIF: chooseRecordingToExport()
        case .appearance(let appearance): model.setAppearance(appearance)
        case .textSize(let size): model.setTextSize(size)
        case .locationNone: model.setCustomLocation(nil)
        case .locationCustom: showCustomLocation(latitude: nil, longitude: nil)
        case .fold: model.toggleFold()
        case .posture(let posture): model.setPosture(posture)
        case .tool(let tool): model.tools.toggle(tool)
        case .restart: restart()
        case .shutDown: shutDown()
        case .showHere(let avd): model.switchTo(avdName: avd)
        case .openInNewWindow(let avd): openInNewWindow(avd)
        case .showEmulatorsInFinder: NSWorkspace.shared.open(PaneModel.avdHome)
        case .showSwitcher: showSwitcher()
        case .chooseAVD(let name):
            if let avd = model.avds.first(where: { $0.name == name }) { model.choose(avd) }
        case .settings: NSApp.sendAction(DeviceMenu.settingsAction, to: NSApp.delegate, from: self)
        }
    }

    // MARK: Cards

    /// Opens a card, unless the window has one or a file panel already.
    private func open(_ card: PaneCard) {
        guard window.attachedSheet == nil else { return }
        model.openCard(card)
    }

    /// Closes the card once the window no longer shows what it is about. A reconnect passes
    /// through "no emulator" within one step, so this looks a moment later.
    private func followCard() {
        let gone = withObservationTracking {
            model.card.map { !$0.subject.isShown(by: model.cardSubject) } ?? false
        } onChange: { [weak self] in
            Task { @MainActor in self?.followCard() }
        }
        if gone { model.cancelCard() }
    }

    /// A card opened or closed: More waits for it, and the keys go to it and back to the device,
    /// or to Start.
    private func cardChanged(isOpen: Bool) {
        window.setMoreEnabled(!isOpen)
        if isOpen {
            window.makeFirstResponder(nil)
        } else {
            focusContent()
        }
    }

    private func focusContent() {
        if model.isSmall {
            model.focusStart()
        } else {
            window.makeFirstResponder(model.screenView)
        }
    }

    /// A card about the emulator on screen.
    private func emulatorSubject(_ emulator: RunningEmulator) -> CardSubject {
        CardSubject(avdName: emulator.avdName, pid: emulator.pid)
    }

    /// What Shut down and Restart cost, in every card.
    private static let appsWillClose = "Open apps will close."

    /// Open Link. `text` prefills the field (checks use it; the menu passes none).
    func showOpenLink(text: String) {
        guard model.status == .live, let emulator = model.emulator, model.card == nil else { return }
        model.tools.deactivate()
        let recent = model.recentLinks
        open(
            PaneCard(
                title: "Open link", action: "Open", content: .link(recent: recent),
                subject: emulatorSubject(emulator), fields: [text],
                onItem: { [weak self] card, index in
                    // A recent link fills the field and opens.
                    card.fields[0] = recent[index]
                    self?.model.confirmCard()
                }, onConfirm: { [weak self] in self?.openLink(from: $0) }))
    }

    /// The card waits for Android. A link that doesn't open leaves it up, saying why.
    private func openLink(from card: PaneCard) {
        card.problem = nil
        card.isBusy = true
        Task { [weak self] in
            guard let model = self?.model else { return }
            let failure = await model.openLink(card.fields[0])
            card.isBusy = false
            guard model.card === card else { return }
            guard let failure else {
                model.cancelCard()
                return
            }
            card.problem = failure
            card.focus(.field(0))
            StatusAnnouncer.announce(failure)
        }
    }

    func showCustomLocation(latitude: String?, longitude: String?) {
        guard model.status == .live, let emulator = model.emulator else { return }
        let current = model.customLocation
        open(
            PaneCard(
                title: "Set location", line: "Stays until you choose Default.", action: "Set", content: .location,
                subject: emulatorSubject(emulator),
                fields: [
                    latitude ?? current.map { String($0.latitude) } ?? "",
                    longitude ?? current.map { String($0.longitude) } ?? "",
                ],
                onConfirm: { [weak self] card in self?.model.setCustomLocation(card.location) }))
    }

    /// Export Recording as GIF: offers the last recording, or any movie.
    func chooseRecordingToExport() {
        guard window.attachedSheet == nil, model.card == nil else { return }
        guard let last = model.settings.lastRecording else {
            chooseMovie()
            return
        }
        open(
            PaneCard(
                title: "Export recording as GIF", line: "Saved next to the recording.", action: "Export",
                content: .recording(last), subject: CardSubject(avdName: model.shownAVDName),
                onItem: { [weak self] _, _ in
                    self?.model.cancelCard()
                    self?.chooseMovie()
                }, onConfirm: { [weak self] _ in self?.model.exportGIF(from: last) }))
    }

    private func chooseMovie() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie, .mpeg4Movie, .movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = PaneModel.captureFolder
        panel.prompt = "Export"
        panel.message = "Choose a recording to export as a GIF."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.model.exportGIF(from: url)
        }
    }

    /// Restart and Shut Down always ask first, also for an emulator Pane started.
    func restart() {
        guard let emulator = model.emulator else { return }
        open(
            PaneCard(
                title: "Restart \(emulator.avdName)?", line: Self.appsWillClose, action: "Restart",
                subject: emulatorSubject(emulator), onConfirm: { [weak self] _ in self?.model.restartEmulator() }))
    }

    /// The same for an emulator Pane can't reach.
    private func restartBlocked() {
        guard let occupant = model.startProblem?.occupant, model.isBlocked else { return }
        open(
            PaneCard(
                title: "Restart \(occupant.avdName)?", line: Self.appsWillClose, action: "Restart",
                subject: CardSubject(avdName: occupant.avdName, occupant: occupant.process),
                onConfirm: { [weak self] _ in self?.model.restartBlockedEmulator() }))
    }

    func shutDown() {
        guard let emulator = model.emulator else { return }
        open(
            PaneCard(
                title: "Shut down \(emulator.avdName)?", line: Self.appsWillClose, action: "Shut Down",
                subject: emulatorSubject(emulator), onConfirm: { [weak self] _ in self?.model.shutDownEmulator() }))
    }

    // MARK: Emulator switcher

    // MARK: Menu panels

    /// Opens More's menu under its button, or closes it when it is open.
    func toggleMoreMenu() {
        guard !close(menuAt: .more), window.attachedSheet == nil, model.card == nil else { return }
        model.refreshDeviceSettings()
        model.menu = PaneMenu(
            label: "More", anchor: .more, items: DeviceMenu.morePanelItems(model: model), width: Theme.Menu.width,
            submenuWidth: Theme.Menu.submenuWidth)
    }

    /// Opens the emulator switcher under the title's device name, or closes it when it is open.
    /// It opens with this window's row highlighted.
    func showSwitcher() {
        guard !close(menuAt: .title), window.attachedSheet == nil, model.card == nil else { return }
        model.isTitleFocused = false
        let items = DeviceMenu.switcherPanelItems(entries: switcherEntries())
        model.menu = PaneMenu(
            label: "Emulators", anchor: .title, items: items, width: Theme.Menu.switcherWidth,
            submenuWidth: Theme.Menu.switcherSubmenuWidth, highlighted: DeviceMenu.switcherInitialRow(items))
    }

    /// The small window's "Choose another emulator": every AVD, above the link.
    func showEmulatorsMenu(above anchor: CGPoint) {
        guard !close(menuAt: .above(anchor)) else { return }
        let entries = switcherEntries().filter { entry in model.avds.contains { $0.name == entry.name } }
        model.menu = PaneMenu(
            label: "Emulators", anchor: .above(anchor),
            items: DeviceMenu.emulatorsPanelItems(entries: entries),
            width: Theme.Menu.switcherWidth, submenuWidth: Theme.Menu.switcherSubmenuWidth)
    }

    /// Stands in for the emulators on disk when set, so tests can open the switcher with known rows.
    var switcherEntriesOverride: (() -> [SwitcherEntry])?

    /// Every emulator as the switcher lists it, read fresh from disk and the registration folder.
    private func switcherEntries() -> [SwitcherEntry] {
        if let switcherEntriesOverride { return switcherEntriesOverride() }
        #if DEBUG
            if let fake = SwitcherFake.entries(current: model.shownAVDName) { return fake }
        #endif
        model.reloadAVDs()
        let running = PaneModel.runningEmulators().avdNames
        return SwitcherEntry.entries(
            avds: model.avds, running: running, starting: model.startingAVDs(), current: model.shownAVDName,
            shownElsewhere: Set(model.avds.map(\.name) + running).filter(model.isShownElsewhere))
    }

    /// Closes the open menu. True when it was the one at `anchor` (its trigger was pressed
    /// again, which only closes it).
    private func close(menuAt anchor: PaneMenu.Anchor) -> Bool {
        guard let open = model.menu else { return false }
        model.menu = nil
        return open.anchor == anchor
    }

    // MARK: Window delegate

    func windowDidResignKey(_ notification: Notification) {
        #if DEBUG
            let staysOpen = UserDefaults.standard.bool(forKey: "PaneTreatAsKey")
        #else
            let staysOpen = false
        #endif
        if !staysOpen { model.menu = nil }
        model.releaseAll()
        model.windowResignedKey()
    }

    /// Keys go to the emulator's screen whenever the window is key, to Start while it is small,
    /// and to an open card first.
    func windowDidBecomeKey(_ notification: Notification) {
        if let card = model.card { card.takeFocus() } else { focusContent() }
        model.windowBecameKey()
        onBecameKey()
    }

    /// Snaps every resize to the device's shape: the largest frame that fits the proposed size.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard !model.isSmall else { return sender.frame.size }
        let proposed = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize)).size
        let available = sender.screen?.visibleFrame.size ?? proposed
        let height = model.screenHeight(fitting: proposed, available: available)
        let content = model.windowContentSize(screenHeight: height)
        return sender.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
    }

    /// Follows a drag (which clears the chosen size); a resize that skipped `windowWillResize`
    /// (Accessibility) is snapped to the device's shape here. Sizes the model set itself
    /// already match and are left alone, even when taller than the screen. The small window
    /// has one size, which is never taken for the user's: one resized anyway goes back to it.
    func windowDidResize(_ notification: Notification) {
        guard morph == nil, !isAdjustingFrame else { return }
        if model.isSmall {
            guard !window.hasContentSize(Theme.SmallWindow.size) else { return }
            adjusting { window.setFrame(frame(forContentSize: Theme.SmallWindow.size), display: true) }
            return
        }
        let content = window.contentRect(forFrameRect: window.frame).size
        // AppKit rounds frames to whole points, so "already the model's size" is within a point.
        let expected = model.layout.windowContentSize
        if !window.inLiveResize, abs(content.width - expected.width) < 1, abs(content.height - expected.height) < 1 {
            return
        }
        let available = window.screen?.visibleFrame.size ?? content
        model.windowResized(screenHeight: model.screenHeight(fitting: content, available: available))
        let snapped = model.layout.windowContentSize
        if !window.inLiveResize, abs(snapped.width - content.width) >= 1 || abs(snapped.height - content.height) >= 1 {
            adjusting { window.setContentSizeKeepingTop(snapped) }
        }
        rememberPosition()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        model.backingScaleChanged()
        model.displayChanged()
    }

    func windowDidChangeScreen(_ notification: Notification) { model.displayChanged() }

    /// Hidden, minimised or fully covered: the recording time stops ticking (`reduceMotion`:
    /// decorative timers pause while the window can't be seen).
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        model.windowIsVisible = window.occlusionState.contains(.visible)
    }

    func windowWillClose(_ notification: Notification) {
        pendingShrink?.cancel()
        morph?.stop()
        model.stopRecording()
        model.close()
        onClose()
    }

    /// The green button zooms to the largest frame that fits the screen (no full screen).
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        guard !model.isSmall else { return window.frame }
        let available = window.screen?.visibleFrame ?? newFrame
        let height = model.screenHeight(fitting: available.size, available: available.size)
        let content = model.windowContentSize(screenHeight: height)
        return frame(forContentSize: content)
    }
}
