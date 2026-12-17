import AppKit
import Carbon.HIToolbox
import Observation
import PaneCore
import SwiftUI
import Synchronization
import os

/// The window's state: which emulator is shown, the connection to it, the emulator Pane started
/// (if any), and the input rules (every press ends in a release, even when the pointer leaves or
/// the window loses focus).
@MainActor
@Observable
final class PaneModel {
    enum Status: Equatable {
        /// Nothing running: the screen offers Start (canvas option A).
        case noEmulator
        /// Pane launched an emulator and is waiting for it to register.
        case starting
        case connecting
        /// Connected, Android still booting.
        case booting
        case live
        /// Shut Down was chosen and the emulator hasn't exited yet (it saves its snapshot first).
        case shuttingDown
        /// Can't reach a running emulator (canvas error state).
        case failed
    }

    private(set) var status: Status = .noEmulator {
        didSet { statusChanged() }
    }
    /// The AVD being shut down, for the title while `status` is `.shuttingDown`.
    private(set) var shuttingDownAVDName: String?
    /// The AVD being shut down was asked for again from outside: once it has gone, the window
    /// waits for it to start instead of showing Start.
    @ObservationIgnored private var attachesAfterStopping = false
    private(set) var emulator: RunningEmulator? {
        didSet { if emulator?.pid != oldValue?.pid { watchForExit() } }
    }
    private(set) var profile = DeviceProfile()
    private(set) var layout = DeviceFrameLayout(spec: Theme.Frame.spec, deviceSize: Theme.Frame.fallbackDeviceSize)
    /// The frame button the pointer is near, which slides out.
    private(set) var nearButton: FrameButton?
    /// Frame buttons held down right now, so focus loss can release them.
    private(set) var heldButtons: Set<FrameButton> = []
    /// Quarter turns counter-clockwise from portrait, from the latest frame.
    private(set) var quadrants = 0
    /// The screen's long side in points; the window's size follows from it. It is the height
    /// the user chose, raised to the smallest for the current shape (`ScreenHeightRule`).
    private(set) var screenHeight = Theme.Frame.screenHeight
    /// The height the user chose (a drag or a Window menu size). A raise forced by a narrow
    /// shape never changes it, so turning or unfolding back returns to it.
    @ObservationIgnored private var chosenScreenHeight = Theme.Frame.screenHeight
    /// The screen Android is showing when it isn't the configured one (folded), from the
    /// frames' `foldedDisplay`; nil when it is the configured screen.
    private(set) var liveScreenSize: PixelSize?
    /// The device frame drawn while the window morphs to `layout`; nil when it isn't morphing.
    private(set) var morphLayout: DeviceFrameLayout?
    /// What the window draws: the morph's step, else the layout, or the device fitted into the
    /// small window (unseen, under its content). Its `windowContentSize` is the window's.
    var shownLayout: DeviceFrameLayout { morphLayout ?? (isSmall ? smallLayout : layout) }
    /// The device fitted into the small window, where the window's growing starts and its
    /// shrinking ends.
    var smallLayout: DeviceFrameLayout {
        .fitted(in: Theme.SmallWindow.size, spec: frameSpec, deviceSize: deviceSize, quadrants: quadrants)
    }
    /// When the window is small and when it has the device's size (board 30b).
    private(set) var sizeRule = WindowSizeRule(isRunning: false)
    /// The window shows the small window's content. Set by the window as a size change begins,
    /// a moment after the rule decides it when Shut Down shows its pill first.
    private(set) var isSmall = true
    /// The small window's content is drawn: while the window is small and until it has faded out.
    private(set) var keepsSmallContent = true
    @ObservationIgnored private var smallContentTask: Task<Void, Never>?
    /// How far the window is from small (0) to the device's size (1), for what moves with it.
    private(set) var fullness: CGFloat = 0
    /// The size rule changed its mind: the window takes the new size, starting from the layout
    /// it drew before (set by the window).
    @ObservationIgnored var onWindowSizeChange: ((DeviceFrameLayout) -> Void)?
    /// How many `settling` steps are under way, the layout drawn before the first, and whether
    /// the device's own size changed in them.
    @ObservationIgnored private var settleDepth = 0
    @ObservationIgnored private var layoutBeforeSettling: DeviceFrameLayout?
    @ObservationIgnored private var resizeAfterSettling = false
    /// The window, for its display before the screen's view is in it.
    @ObservationIgnored weak var hostWindow: NSWindow?
    /// The reshape after a fold, unfold or turn (board 27): clicks wait until it has cleared.
    private(set) var reshape = ReshapeTransition()
    /// True while the device turns: the side buttons fade out and come back on their new edge.
    private(set) var hidesSideButtons = false
    /// The new shape's first frame, held under the veil until the morph has settled.
    @ObservationIgnored private var pendingFrame: StreamFrame?
    /// Morphs the window from one layout to the other (`animated`), or sizes it at once, and
    /// calls `morphStep` and then `reshapeSettled` (set by the window).
    @ObservationIgnored var onReshape: ((DeviceFrameLayout, DeviceFrameLayout, Bool) -> Void)?
    /// Where the title starts: just past the system's traffic lights, measured by the window.
    var titleLeadingInset = Theme.Window.fallbackTitleLeading
    /// The Window menu size in effect (ticked), or nil after a manual resize.
    private(set) var sizeMode: ScreenSizeMode?
    /// When the running recording started, or nil when not recording. Set inside an animation
    /// (`RecordButton.animation`), so the toolbar's other buttons glide to their new places.
    private(set) var recordingStartedAt: Date?
    /// False while the window is hidden, minimised or covered: the recording time stops ticking.
    var windowIsVisible = true
    /// A screenshot is on its way from the emulator: another press is ignored and Screenshot
    /// stays pressed until it lands.
    var captureGate = CaptureGate()
    /// Bumped when a screenshot lands, for the flash over the screen (`CaptureFlash`).
    var captureFlashes = 0
    /// The AVDs on disk, for Start and "Choose another emulator".
    private(set) var avds: [AvdInfo] = []
    /// Why the last Start didn't work, shown under the Start button.
    private(set) var startProblem: StartProblem? {
        didSet { if startProblem != oldValue { startProblemChanged() } }
    }
    /// The AVD whose emulator already runs out of Pane's reach: Restart emulator takes Start's
    /// place. Nil when Start isn't blocked.
    var blockedAVDName: String? { status == .noEmulator ? startProblem?.occupant?.avdName : nil }
    var isBlocked: Bool { blockedAVDName != nil }

    /// A start that hasn't answered after `Theme.Timing.slowStart`: the line says so and
    /// offers Stop.
    private(set) var isSlowStart = false
    @ObservationIgnored private var slowStartTask: Task<Void, Never>?
    /// Start was just pressed: the Starting… pill shows before the device steps aside.
    private(set) var showsStartingPill = false
    @ObservationIgnored private var startingPillTask: Task<Void, Never>?
    /// Bumped to put the keys back on Start (the small window became key, Esc closed a menu).
    private(set) var startFocusRequests = 0

    /// Stop shows on a slow start, until Android is up. Pane stops only an emulator it started;
    /// while waiting for one started elsewhere to appear, Stop only gives up waiting.
    var offersStop: Bool { isSlowStart && (status == .starting || (status == .booting && ownsEmulator)) }

    /// A short line over the bottom of the screen ("Copied.", "Saved to Desktop.", an error),
    /// or nil.
    private(set) var notice: CaptureNotice?
    /// True while the notice's work is still running, for its spinner.
    private(set) var noticeIsBusy = false
    /// How long the notice stays once it can be seen: a status pill covers it until then.
    @ObservationIgnored private var noticeHold: Duration?

    /// The pill for a start or a shutdown under way, which takes the notice's place.
    var statusPill: String? {
        if status == .shuttingDown { return "Stopping…" }
        return showsStartingPill ? "Starting…" : nil
    }

    /// The device's theme and text size as last read, for the menus' ticks; nil when unknown.
    var deviceAppearance: DeviceAppearance?
    var deviceTextSize: DeviceTextSize?
    /// A foldable's posture from the emulator's notifications (board 28), for the Fold item's
    /// title and the Posture tick; nil until the first one arrives, and on other devices.
    private(set) var posture: DevicePosture?

    /// What Pane remembers between launches.
    @ObservationIgnored let settings: PaneSettings
    /// Inspect Layout, Measure and Pick Colour.
    @ObservationIgnored let tools = ToolsModel()
    /// Files dragged over and dropped on the device.
    @ObservationIgnored let drop = DropModel()

    /// Share Clipboard: text moves both ways while the window is key.
    var sharesClipboard: Bool {
        get { settings.sharesClipboard }
        set { settings.sharesClipboard = newValue }
    }

    /// The AVD Start launches. The last one chosen in any window is remembered for the next
    /// launch.
    var selectedAVDName: String? {
        didSet { if selectedAVDName != nil { settings.selectedAVDName = selectedAVDName } }
    }

    /// The AVD this window is about: the emulator on screen, the one starting, or the one
    /// Start would launch. One window per emulator is kept through this.
    var shownAVDName: String? { emulator?.avdName ?? launchedAVDName ?? selectedAVD?.name }

    /// Set by the app: whether another window already shows an AVD, and how to bring that
    /// window forward.
    /// Where the title's device name button is drawn (window content, y down), so the window
    /// can send a click there to the switcher, and whether the pointer is over it.
    @ObservationIgnored var switcherFrame = CGRect.zero
    /// Where a click opens the switcher now: nowhere in the small window, which has no title.
    var switcherHitFrame: CGRect { isSmall ? .zero : switcherFrame }
    private(set) var pointerOverTitle = false
    /// The keys are on the switcher's trigger: Esc closed the switcher and gave focus back to
    /// it, so Space, Return or Down opens it again. Any other key goes to the device (and
    /// takes focus with it), as does a click.
    var isTitleFocused = false
    /// The menu panel open over the window (More, the emulator switcher or the emulators
    /// menu); nil when none is.
    var menu: PaneMenu?
    /// The card open in the window (Shut down, Open link and the others); nil when none is. While
    /// it is, nothing reaches the device.
    private(set) var card: PaneCard? {
        didSet { if (card == nil) != (oldValue == nil) { onCardChange(card != nil) } }
    }
    /// A card opened (true) or closed (set by the window).
    @ObservationIgnored var onCardChange: (Bool) -> Void = { _ in }
    /// Whether the click under way brought the window forward (set by the window).
    @ObservationIgnored var clickActivates = false
    /// Opens or closes More's menu (set by the window).
    @ObservationIgnored var onShowMore: () -> Void = {}
    /// Opens the emulators menu under a point in the window (set by the window).
    @ObservationIgnored var onShowEmulators: (CGPoint) -> Void = { _ in }
    /// Asks before restarting an emulator Pane can't reach (set by the window).
    @ObservationIgnored var onRestartBlocked: () -> Void = {}
    /// Runs a menu command in this window (set by the window).
    @ObservationIgnored var onCommand: (DeviceCommand) -> Void = { _ in }
    /// Opens the emulator switcher under the title (set by the window).
    @ObservationIgnored var onShowSwitcher: () -> Void = {}
    @ObservationIgnored var isShownElsewhere: (String) -> Bool = { _ in false }
    /// The AVDs any Pane window is starting or waiting on to boot (set by the app).
    @ObservationIgnored var startingAVDs: () -> Set<String> = { [] }
    @ObservationIgnored var showWindow: (String) -> Void = { _ in }

    @ObservationIgnored let screenView = ScreenView(cornerRadius: Theme.Frame.screenRadius)
    @ObservationIgnored private(set) var connection: EmulatorConnection?
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var framesTask: Task<Void, Never>?
    @ObservationIgnored private var bootTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: RegistrationWatcher?
    /// Says when the process of the emulator on screen ends.
    @ObservationIgnored private var exitWatcher: ProcessExitWatcher?
    /// Says when the emulator that keeps Start from working ends.
    @ObservationIgnored private var occupantWatcher: ProcessExitWatcher?
    /// Every emulator a window has connected to and that still runs, so one is still known when
    /// its registration file is deleted under it.
    private static var knownEmulators = KnownEmulators()
    /// Forget each of those, and its token, as soon as its process ends.
    private static var knownExitWatchers: [EmulatorProcess: ProcessExitWatcher] = [:]
    /// Asks an emulator that stopped answering again, while it still runs.
    @ObservationIgnored private var silentTask: Task<Void, Never>?
    @ObservationIgnored private var pressedAt: DevicePoint?
    @ObservationIgnored private var scroll = ScrollGesture()
    @ObservationIgnored private var wheelReleaseTask: Task<Void, Never>?
    /// Named keys held down right now (arrows, Backspace), so focus loss can release them.
    @ObservationIgnored private var heldKeys: Set<String> = []
    /// The emulator this window launched (through the helper, or as Pane's child in a `swift run` build).
    @ObservationIgnored private var launchedEmulator: LaunchedEmulator?
    /// The launch waiting for its PID from the helper, so Stop pressed in that moment can still
    /// stop it once the PID arrives.
    @ObservationIgnored private var pendingLaunch: PendingLaunch?
    /// The emulators Pane started (any window), by the PID each registered with: the ones Stop
    /// may stop while they boot.
    private static var ownedEmulatorPIDs: Set<Int32> = []
    /// The latest emulator Pane launched for each AVD (any window), so one that registers after
    /// its window moved on is still known as Pane's.
    private static var launches: [String: LaunchedEmulator] = [:]
    private static var startPresses = StartPresses()
    /// Shutdowns still saving or exiting, by AVD name. A Start for the same AVD waits for its.
    private static var pendingShutdowns: [String: Task<Void, Never>] = [:]
    /// Failed tries since the connection last worked; drives the backoff.
    private(set) var reconnectAttempt = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var hasFrame = false
    @ObservationIgnored private var isBooted = false
    /// The window resizes itself to this when the layout changes for any reason but a drag.
    /// `byUser`: a size chosen in the Window menu, which opens around the window's remembered centre.
    @ObservationIgnored var onWindowContentSizeChange: ((_ size: CGSize, _ byUser: Bool) -> Void)?
    /// What the running screen stream was asked for, so a resize only restarts it on change.
    @ObservationIgnored private var streamRequest: StreamRequest?
    @ObservationIgnored private var restartFramesTask: Task<Void, Never>?
    /// The turns asked for and not yet shown by the emulator.
    @ObservationIgnored private var rotations = RotationRequests()
    /// The latest turn: its call, then the fresh frames that show it.
    @ObservationIgnored private var rotationTask: Task<Void, Never>?
    /// Counts the screen streams started, so a frame knows whether its stream is the latest.
    @ObservationIgnored private var streamGeneration = 0
    /// Frames the latest screen stream has delivered, in any orientation.
    @ObservationIgnored private var streamFrames = 0
    /// The recording the frame loop feeds, readable off the main actor.
    @ObservationIgnored nonisolated let recorderSlot = RecorderSlot()
    @ObservationIgnored let log = Logger(subsystem: "dev.niduslabs.pane", category: "model")
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored var exportTask: Task<Void, Never>?

    @ObservationIgnored private var clipboardSync = ClipboardSync()
    @ObservationIgnored private var clipboardTask: Task<Void, Never>?
    @ObservationIgnored private var postureTask: Task<Void, Never>?
    @ObservationIgnored private var pasteboardPollTask: Task<Void, Never>?
    /// The Mac clipboard's change count last seen, so only later changes are sent.
    @ObservationIgnored private var pasteboardChangeCount = PaneModel.pasteboard.changeCount

    var title: String { titleRow.title }

    var meta: String { titleRow.meta }

    /// The Start screen names the emulator Start would launch, so a second window isn't "Pane".
    private var titleRow: TitleRow {
        let state: TitleRow.State =
            switch status {
            case .noEmulator: .noEmulator
            case .starting, .shuttingDown: .starting
            case .connecting, .booting, .live: .connected
            case .failed: .failed
            }
        return TitleRow(
            state: state, emulatorName: emulator?.avdName, startingName: launchedAVDName ?? shuttingDownAVDName,
            selected: selectedAVD,
            profile: profile)
    }

    /// The chosen AVD, else the first one no other window shows.
    var selectedAVD: AvdInfo? {
        avds.first { $0.name == selectedAVDName } ?? avds.first { !isShownElsewhere($0.name) } ?? avds.first
    }

    /// True when the emulator on screen is one Pane started, so Stop may stop it.
    var ownsEmulator: Bool {
        guard let emulator else { return false }
        return Self.ownedEmulatorPIDs.contains(emulator.pid)
    }

    /// The screen Android shows now, portrait: folded or the configured one.
    var deviceSize: PixelSize { liveScreenSize ?? profile.screenSize ?? Theme.Frame.fallbackDeviceSize }

    /// `initialAVD` is what a second window opens on; the first window passes nil and shows the
    /// AVD remembered from last time.
    init(settings: PaneSettings = .shared, initialAVD: String? = nil) {
        self.settings = settings
        selectedAVDName = initialAVD ?? settings.selectedAVDName
        tools.host = self
        screenView.onPointer = { [weak self] phase, point in self?.handlePointer(phase, at: point) }
        screenView.onScroll = { [weak self] point, dx, dy, phase in
            self?.handleScroll(at: point, deltaX: dx, deltaY: dy, phase: phase)
        }
        screenView.onKey = { [weak self] event, isDown in self?.handleKey(event, isDown: isDown) ?? false }
        screenView.onPaste = { [weak self] in self?.paste() }
        drop.onProblem = { [weak self] text in self?.showProblem(text) }
    }

    /// Starts watching for emulators and attaches to the first one running.
    func start() {
        log.info(
            "Screenshots and recordings save to \(Self.captureFolder.path(percentEncoded: false), privacy: .public)")
        settleDepth += 1
        reloadAVDs()
        startWatcher()
        refresh()
        applyRememberedSize()
        // The window opens at the size that fits what it found; it isn't on screen yet.
        sizeRule = WindowSizeRule(isRunning: emulator != nil)
        isSmall = sizeRule.size == .small
        keepsSmallContent = isSmall
        fullness = isSmall ? 0 : 1
        layoutBeforeSettling = nil
        resizeAfterSettling = false
        settleDepth -= 1
        #if DEBUG
            if UserDefaults.standard.bool(forKey: "PaneTreatAsKey") { windowBecameKey() }
        #endif
    }

    // MARK: The window's two sizes (board 30)

    /// Runs steps that pass through states on their way to one (a switch goes through "nothing
    /// running" before it connects) and only then decides the window's size, so the window
    /// never shrinks and grows again.
    private func settling(_ steps: () -> Void) {
        if settleDepth == 0 { layoutBeforeSettling = shownLayout }
        settleDepth += 1
        steps()
        settleDepth -= 1
        if settleDepth == 0 { settleWindow() }
    }

    private func settleWindow() {
        let before = layoutBeforeSettling ?? shownLayout
        let resizes = resizeAfterSettling
        layoutBeforeSettling = nil
        resizeAfterSettling = false
        if sizeRule.update(activity) {
            menu = nil
            onWindowSizeChange?(before)
        } else if resizes, !isSmall, morphLayout == nil {
            onWindowContentSizeChange?(layout.windowContentSize, false)
        }
    }

    private var activity: WindowSizeRule.Activity {
        switch status {
        case .noEmulator: .stopped
        case .shuttingDown: .stopping
        case .starting, .connecting, .booting: .comingUp
        case .live: .live
        case .failed: .failed
        }
    }

    private func statusChanged() {
        if status != .starting { endStartingPill() }
        if activity != .comingUp { endSlowStartTimer() }
        if status == .live, let emulator { Self.startPresses.ended(emulator.avdName) }
        startNoticeTimer()
        if settleDepth == 0 { settleWindow() }
    }

    /// The window begins to change size: from here it draws the small window's content, or
    /// the device.
    func showSmallWindow(_ small: Bool) {
        guard isSmall != small else { return }
        isSmall = small
        smallContentTask?.cancel()
        if small {
            keepsSmallContent = true
            isTitleFocused = false
            pointerOverTitle = false
            nearButton = nil
        } else {
            smallContentTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Theme.SmallWindow.fadeDuration))
                guard !Task.isCancelled else { return }
                self?.keepsSmallContent = false
            }
        }
    }

    /// The small window has the keys: they go to Start.
    func focusStart() { startFocusRequests += 1 }

    func reloadAVDs() {
        avds = AvdCatalog.list(in: Self.avdHome)
        runningAVDNames = Set(Self.runningEmulators().avdNames)
        // The blocked AVD is gone from disk and the window shows another one now.
        if let blocked = startProblem?.occupant?.avdName, selectedAVD?.name != blocked { startProblem = nil }
        if status == .noEmulator, let avd = selectedAVD { setProfile(avd.profile, avd: avd.name) }
    }

    /// AVDs with an emulator running right now, for the menu's Running tags.
    private(set) var runningAVDNames: Set<String> = []

    /// `~/.android/avd`. Debug builds take `-PaneAVDHome <path>`, so checks can show a fixture
    /// list without creating real AVDs.
    static var avdHome: URL {
        #if DEBUG
            if let path = UserDefaults.standard.string(forKey: "PaneAVDHome") {
                return URL(filePath: path, directoryHint: .isDirectory)
            }
        #endif
        return AvdCatalog.directory()
    }

    /// The emulators' registration folder. Debug builds take `-PaneRegistrationFolder <path>`,
    /// so checks can fake an emulator starting and stopping without touching real ones.
    static var registrationFolder: URL {
        #if DEBUG
            if let path = UserDefaults.standard.string(forKey: "PaneRegistrationFolder") {
                return URL(filePath: path, directoryHint: .isDirectory)
            }
        #endif
        return EmulatorDiscovery.registrationDirectory()
    }

    /// The emulators running now, registered or still known from when a window connected.
    static func runningEmulators() -> EmulatorList {
        knownEmulators.running(registered: EmulatorDiscovery.runningEmulators(in: registrationFolder))
    }

    private static func remember(_ emulator: RunningEmulator, process: EmulatorProcess) {
        knownEmulators.connected(emulator, process: process)
        guard knownExitWatchers[process] == nil else { return }
        knownExitWatchers[process] = ProcessExitWatcher(process: process) {
            knownEmulators.exited(process)
            knownExitWatchers[process] = nil
        }
    }

    /// Chosen in the menu: attaches when that AVD is running, otherwise shows it with Start ready.
    func choose(_ avd: AvdInfo) {
        if isShownElsewhere(avd.name) {
            showWindow(avd.name)
            return
        }
        selectAVD(avd.name)
        if emulator != nil { disconnect() }
        follow(avd.name)
    }

    /// Shows what the AVD is doing: attaches to it, or waits for it to go or to come up.
    /// Returns where it led, so an attach request can wait for one that isn't there yet.
    @discardableResult
    private func follow(_ avdName: String) -> EmulatorRoute {
        let running = Self.runningEmulators().first(named: avdName)
        let shutdown = Self.pendingShutdowns[avdName]
        let launched = Self.launches[avdName].flatMap { $0.isAlive ? $0 : nil }
        let route = EmulatorRoute(
            isShuttingDown: shutdown != nil, isRunning: running != nil, isLaunched: launched != nil)
        switch route {
        case .stopping: if let shutdown { showStopping(avdName, until: shutdown) }
        case .connect: if let running { connect(to: running) }
        case .waitForLaunch:
            waitForStart(of: avdName, launched: launched)
            launchedEmulator = launched
            resumeSlowStartTimer(avdName)
        case .stopped: break
        }
        return route
    }

    func selectAVD(_ name: String) {
        selectedAVDName = name
        startProblem = nil
        if status == .noEmulator, let avd = selectedAVD { setProfile(avd.profile, avd: avd.name) }
    }

    private func startWatcher() {
        guard watcher == nil else { return }
        let watcher = RegistrationWatcher(directory: Self.registrationFolder) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        watcher.start()
        self.watcher = watcher
    }

    private func watchForExit() {
        exitWatcher = emulator.flatMap { EmulatorProcess(pid: $0.pid) }.map { process in
            ProcessExitWatcher(process: process) { [weak self] in
                Self.knownEmulators.exited(process)
                self?.refresh()
            }
        }
    }

    /// Looks at what runs now: drops an emulator whose process has ended, attaches to a new one
    /// (the selected AVD's first, else any). A missing registration file alone drops nothing.
    func refresh() { settling { attachToRunning() } }

    private func attachToRunning() {
        var running = Self.runningEmulators()
        if let current = emulator, running.first(pid: current.pid) == nil {
            // Stopped from outside (`adb emu kill`, a crash): show Start, never relaunch it. The
            // launch that started it is forgotten, so nothing can pick it up again.
            log.info("Emulator \(current.avdName, privacy: .public) is gone; showing Start")
            reconnectTask?.cancel()
            reconnectAttempt = 0
            disconnect()
            Self.ownedEmulatorPIDs.remove(current.pid)
            if status != .starting {
                forgetLaunch()
                status = .noEmulator
            }
        } else if let current = emulator, status == .failed, !running.isRegistered(pid: current.pid) {
            letGo(of: current)
            running = Self.runningEmulators()
        }
        guard emulator == nil, status != .shuttingDown else { return }
        #if DEBUG
            // `-PaneNoAutoAttach YES` keeps the small window up while one runs, so checks
            // can show the menu's Running tag and attach from it.
            if status == .noEmulator, UserDefaults.standard.bool(forKey: "PaneNoAutoAttach") { return }
        #endif
        let wanted = status == .starting ? launchedAVDName : selectedAVDName
        // An emulator another window shows is that window's, and one that is shutting down is
        // on its way out.
        let next = running.toAttach(wanted: wanted, isStarting: status == .starting) {
            !isShownElsewhere($0.avdName) && Self.pendingShutdowns[$0.avdName] == nil
        }
        if let next { connect(to: next) }
    }

    // MARK: Starting and restarting

    /// The AVD being started (by Pane, or elsewhere for an attach request), for the title.
    private(set) var launchedAVDName: String?

    /// The window stops following the emulator it launched: it has gone, or the window shows
    /// another. A launch still waiting for its PID runs on, so the emulator is known as Pane's;
    /// one that hasn't begun never does.
    private func forgetLaunch() {
        if let pendingLaunch {
            pendingLaunch.isAbandoned = true
            self.pendingLaunch = nil
        } else {
            startTask?.cancel()
        }
        startTask = nil
        launchedEmulator = nil
        launchedAVDName = nil
    }

    /// Launches the selected AVD headless and shows its progress until it is live. Only the
    /// Start button calls this: Pane never starts an emulator on its own.
    func startSelectedEmulator() {
        log.info("Start pressed")
        guard status == .noEmulator else { return }
        reloadAVDs()
        guard let avd = selectedAVD else {
            startProblem = .failed("No emulators set up.")
            return
        }
        let running = Self.runningEmulators().first(named: avd.name)
        if isShownElsewhere(avd.name), running != nil || startingAVDs().contains(avd.name) {
            log.info("\(avd.name, privacy: .public) is in another window; showing that one")
            showWindow(avd.name)
            return
        }
        if let running, Self.pendingShutdowns[avd.name] == nil {
            connect(to: running)
            return
        }
        launch(avdName: avd.name, profile: avd.profile)
        guard status == .starting else { return }
        beginStart(avd.name)
    }

    private func beginStart(_ avdName: String) {
        beginSlowStartTimer(avdName)
        showsStartingPill = true
        startingPillTask = Task { [weak self] in
            try? await Task.sleep(for: Theme.SmallWindow.startingPill)
            guard !Task.isCancelled else { return }
            self?.endStartingPill()
        }
    }

    private func endStartingPill() {
        startingPillTask?.cancel()
        startingPillTask = nil
        guard showsStartingPill else { return }
        showsStartingPill = false
        startNoticeTimer()
    }

    /// Counts a slow start from the press (or the attach request), through launching and
    /// booting, until Android is up or the start ends.
    private func beginSlowStartTimer(_ avdName: String) {
        Self.startPresses.pressed(avdName, at: .now)
        resumeSlowStartTimer(avdName)
    }

    /// Goes on counting from the original press, after the window showed another emulator.
    private func resumeSlowStartTimer(_ avdName: String) {
        endSlowStartTimer()
        guard let left = Self.startPresses.untilSlow(avdName, after: Self.slowStartDelay, at: .now) else { return }
        guard left > .zero else {
            isSlowStart = true
            return
        }
        slowStartTask = Task { [weak self] in
            try? await Task.sleep(for: left)
            guard !Task.isCancelled else { return }
            self?.isSlowStart = true
        }
    }

    private func endSlowStartTimer() {
        slowStartTask?.cancel()
        slowStartTask = nil
        isSlowStart = false
    }

    private func launch(avdName: String, profile: DeviceProfile) {
        guard let executable = AndroidSDK.emulatorExecutable().map({ AndroidSDK.launchable(emulator: $0) }) else {
            startProblem = .failed("Android SDK not found.")
            status = .noEmulator
            return
        }
        startProblem = nil
        setProfile(profile, avd: avdName)
        launchedAVDName = avdName
        status = .starting
        let withoutSound = settings.startsWithoutSound
        let snapshots = settings.snapshotMode
        let ticket = PendingLaunch()
        pendingLaunch = ticket
        let helper = EmulatorLauncher.helperURL().map {
            EmulatorLauncher.Helper(url: $0, timings: Theme.Timing.helperLaunch)
        }
        if helper == nil { log.info("No Pane Emulator helper in the bundle; starting the emulator as Pane's child") }
        startTask?.cancel()
        let shutdown = Self.pendingShutdowns[avdName]
        let directory = avds.first { $0.name == avdName }?.directory
        startTask = Task { [weak self] in
            await shutdown?.value
            var occupant: EmulatorProcess?
            if let directory, !Task.isCancelled, !ticket.stopPressed, !ticket.isAbandoned {
                occupant = await Self.occupant(of: avdName, in: directory)
            }
            if let self, occupant != nil || Task.isCancelled, self.pendingLaunch === ticket { self.pendingLaunch = nil }
            guard !Task.isCancelled, !ticket.stopPressed, !ticket.isAbandoned else { return }
            if let occupant {
                self?.startIsBlocked(avdName, by: occupant)
                return
            }
            let launched: LaunchedEmulator
            do {
                launched = try await EmulatorLauncher.launch(
                    executable: executable, avdName: avdName, withoutSound: withoutSound, snapshots: snapshots,
                    outputLog: EmulatorLauncher.outputLog(avdName: avdName), helper: helper)
            } catch {
                guard let self else { return }
                if self.pendingLaunch === ticket { self.pendingLaunch = nil }
                guard !Task.isCancelled, !ticket.stopPressed, !ticket.isAbandoned else { return }
                self.log.error("Launch failed: \(String(describing: error), privacy: .public)")
                self.startProblem = .failed("The emulator didn't start.")
                self.forgetLaunch()
                self.status = .noEmulator
                return
            }
            if !ticket.stopPressed { Self.launches[avdName] = launched }
            if self?.pendingLaunch === ticket { self?.pendingLaunch = nil }
            if ticket.stopPressed {
                self?.log.info(
                    "Stopping \(avdName, privacy: .public), PID \(launched.pid): Stop was pressed while it launched")
                _ = await EmulatorLauncher.stop(
                    pid: launched.pid, gracePeriod: Theme.Timing.stopGracePeriod, killWait: Theme.Timing.stopKillWait,
                    pollInterval: Theme.Timing.stopPoll)
                return
            }
            guard let self else { return }
            // Anything else that moved on (a switch to another AVD) leaves it running, as a
            // closed window does.
            guard !Task.isCancelled, !ticket.isAbandoned, self.status == .starting, self.launchedAVDName == avdName
            else { return }
            self.log.info("Launched \(avdName, privacy: .public) as PID \(launched.pid)")
            self.launchedEmulator = launched
            self.waitForStart(of: avdName, launched: launched)
        }
    }

    /// The emulator that still runs this AVD, after giving one that is closing time to go.
    private static func occupant(of avdName: String, in directory: URL) async -> EmulatorProcess? {
        await AvdOccupant.wait(upTo: Theme.Timing.occupantWait, pollInterval: Theme.Timing.stopPoll) {
            AvdOccupant.find(avdName: avdName, directory: directory, isEmulator: isEmulatorExecutable)
        }
    }

    /// Debug builds take `-PaneStandInEmulator <executable name>`, so checks can use a stand-in.
    private static func isEmulatorExecutable(_ name: String) -> Bool {
        #if DEBUG
            if name == UserDefaults.standard.string(forKey: "PaneStandInEmulator") { return true }
        #endif
        return AvdOccupant.isEmulatorExecutable(name)
    }

    /// Start can't work: `occupant` runs the AVD and didn't go, and Pane has no way to reach it.
    private func startIsBlocked(_ avdName: String, by occupant: EmulatorProcess) {
        guard status == .starting, launchedAVDName == avdName else { return }
        log.info("Start blocked: PID \(occupant.pid) already runs \(avdName, privacy: .public)")
        Self.startPresses.ended(avdName)
        forgetLaunch()
        selectedAVDName = avdName
        startProblem = .alreadyRunning(avdName: avdName, process: occupant)
        status = .noEmulator
        if let sentence = startProblem?.sentence { StatusAnnouncer.announce(sentence) }
    }

    /// Follows the emulator that blocks Start: when it ends, Start is back.
    private func startProblemChanged() {
        occupantWatcher = startProblem?.occupant.map { occupant in
            ProcessExitWatcher(process: occupant.process) { [weak self] in
                self?.log.info("The emulator that blocked Start has ended")
                self?.startProblem = nil
            }
        }
    }

    /// Restart emulator on an emulator Pane can't reach, which it may not have started. Callers
    /// confirm first, always.
    func restartBlockedEmulator() {
        guard isBlocked, let (avdName, process) = startProblem?.occupant else { return }
        let profile = avds.first { $0.name == avdName }?.profile ?? profile
        log.info("Restarting \(avdName, privacy: .public), PID \(process.pid), which Pane can't reach")
        startProblem = nil
        launchedAVDName = avdName
        status = .starting
        beginStart(avdName)
        let shutdown = Self.shutDown(avdName, pid: process.pid, process: process) {
            guard let executable = AndroidSDK.adbExecutable(),
                let adb = await Adb.console(
                    of: process, avdName: avdName, executable: executable, timeout: Theme.Timing.adbQuery),
                process.isRunning
            else { return false }
            _ = try? await adb.run(["emu", "kill"], timeout: Theme.Timing.stopGracePeriod)
            return true
        }
        startTask?.cancel()
        startTask = Task { [weak self] in
            await shutdown.value
            guard let self, !Task.isCancelled else { return }
            self.launch(avdName: avdName, profile: profile)
        }
    }

    /// Shows `avdName` starting and attaches once it registers. `launched` is the launch when
    /// Pane started it; nil for one started elsewhere (the emulator wrapper's attach request).
    private func waitForStart(of avdName: String, launched: LaunchedEmulator?) {
        launchedAVDName = avdName
        status = .starting
        startTask?.cancel()
        startTask = Task { [weak self] in
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: Theme.Timing.startTimeout)
            while !Task.isCancelled, clock.now < deadline {
                guard let self, self.status == .starting else { return }
                self.refresh()
                if let launched, !launched.isAlive, self.emulator == nil, self.status == .starting {
                    let status = launched.exitStatus.map { "status \($0)" } ?? "status unknown"
                    self.log.error("Emulator exited while starting, \(status, privacy: .public); its log says why")
                    self.startProblem = .failed("The emulator quit while starting.")
                    self.forgetLaunch()
                    self.status = .noEmulator
                    return
                }
                try? await Task.sleep(for: Theme.Timing.startPoll)
            }
            guard let self, self.status == .starting, !Task.isCancelled else { return }
            self.startProblem = .failed("The emulator didn't start.")
            Self.launches[avdName] = nil
            self.forgetLaunch()
            self.status = .noEmulator
        }
    }

    /// How long a start may take before the line changes. Debug builds take
    /// `-PaneSlowStartAfter <seconds>` so a check needn't wait.
    private static var slowStartDelay: Duration {
        #if DEBUG
            let seconds = UserDefaults.standard.double(forKey: "PaneSlowStartAfter")
            if seconds > 0 { return .seconds(seconds) }
        #endif
        return Theme.Timing.slowStart
    }

    /// Stop on a slow start, before or while Android boots. An emulator Pane launched is
    /// stopped (by PID) and the Stopping… pill shows until it has gone; one started elsewhere
    /// is left alone, and Pane only stops waiting for it.
    func stopStarting() {
        if status == .booting {
            guard ownsEmulator else { return }
            log.info("Stop pressed while booting")
            shutDownEmulator()
            return
        }
        guard status == .starting else { return }
        log.info("Stop pressed while starting")
        let launched = launchedEmulator
        let launch = pendingLaunch.flatMap { _ in startTask }
        if let pendingLaunch {
            // The launch isn't cancelled: it stops the emulator itself once the helper says
            // which process it is.
            pendingLaunch.stopPressed = true
            startTask = nil
            self.pendingLaunch = nil
        }
        let avdName = launchedAVDName
        forgetLaunch()
        guard let avdName else {
            status = .noEmulator
            return
        }
        if let launch {
            Self.pendingShutdowns[avdName] = launch
            Self.startPresses.ended(avdName)
            showStopping(avdName, until: launch)
        } else if let launched, launched.isAlive {
            showStopping(avdName, until: Self.shutDown(avdName, pid: launched.pid, askToQuit: nil))
        } else if let shutdown = Self.pendingShutdowns[avdName] {
            // A restart that was still stopping the old emulator: it stays stopped.
            showStopping(avdName, until: shutdown)
        } else {
            status = .noEmulator
        }
    }

    /// Stops an emulator and remembers the shutdown until it has gone, so a Start for the same
    /// AVD waits for it and no window attaches to it on its way out. With `process`, no signal
    /// goes to another process that has its PID by then.
    private static func shutDown(
        _ avdName: String, pid: Int32, process: EmulatorProcess? = nil, askToQuit: (@Sendable () async -> Bool)?
    ) -> Task<Void, Never> {
        let isAlive: @Sendable (Int32) -> Bool = { process?.isRunning ?? EmulatorDiscovery.processIsAlive($0) }
        launches[avdName] = nil
        let shutdown = Task {
            _ = await EmulatorLauncher.stop(
                pid: pid, gracePeriod: Theme.Timing.stopGracePeriod, killWait: Theme.Timing.stopKillWait,
                pollInterval: Theme.Timing.stopPoll, isAlive: isAlive, askToQuit: askToQuit)
            _ = pendingShutdowns.removeValue(forKey: avdName)
        }
        pendingShutdowns[avdName] = shutdown
        return shutdown
    }

    /// Shows the AVD stopping until `shutdown` is over, then Start, or the wait for its next
    /// start when an attach request asked for it (`attachesAfterStopping`).
    private func showStopping(_ avdName: String, until shutdown: Task<Void, Never>) {
        selectedAVDName = avdName
        shuttingDownAVDName = avdName
        attachesAfterStopping = false
        status = .shuttingDown
        Task { [weak self] in
            await shutdown.value
            if Self.pendingShutdowns[avdName] == shutdown { Self.pendingShutdowns[avdName] = nil }
            guard let self, self.status == .shuttingDown, self.shuttingDownAVDName == avdName else { return }
            self.shuttingDownAVDName = nil
            if self.attachesAfterStopping {
                self.waitForStart(of: avdName, launched: nil)
                self.beginSlowStartTimer(avdName)
            } else {
                self.status = .noEmulator
            }
        }
    }

    /// Shows an AVD that something else is starting or has started (the emulator wrapper:
    /// `pane://attach?avd=` or `--attach`). Attaches if it is running, else waits for it; one
    /// that is shutting down goes first. Never launches anything, and never stops the emulator
    /// on screen.
    func requestAttach(avdName: String) { settling { attachWhenRunning(avdName: avdName) } }

    private func attachWhenRunning(avdName: String) {
        log.info("Attach requested for \(avdName, privacy: .public)")
        reloadAVDs()
        selectedAVDName = avdName
        startProblem = nil
        let running = Self.runningEmulators().first(named: avdName)
        if let running, emulator?.pid == running.pid { return }
        if status == .starting, launchedAVDName == avdName { return }
        reconnectTask?.cancel()
        reconnectAttempt = 0
        if emulator != nil { disconnect() }
        if let avd = avds.first(where: { $0.name == avdName }) { setProfile(avd.profile, avd: avd.name) }
        forgetLaunch()
        status = .noEmulator
        switch follow(avdName) {
        case .stopping: attachesAfterStopping = true
        case .connect, .waitForLaunch: break
        case .stopped:
            waitForStart(of: avdName, launched: nil)
            beginSlowStartTimer(avdName)
        }
    }

    /// `adb emu kill` for `emulator`: a quit that lets it save its snapshot. Nil without an adb.
    private static func quitRequest(for emulator: RunningEmulator) -> (@Sendable () async -> Bool)? {
        guard let adb = Adb(emulator: emulator) else { return nil }
        return {
            _ = try? await adb.run(["emu", "kill"], timeout: Theme.Timing.stopGracePeriod)
            return true
        }
    }

    /// Restarts the emulator on screen. Callers confirm first, always.
    func restartEmulator() {
        guard let current = emulator else { return }
        log.info("Restart chosen")
        reconnectAttempt = 0
        reconnectTask?.cancel()
        let avdName = current.avdName
        let profile = profile
        selectedAVDName = avdName
        let quit = Self.quitRequest(for: current)
        let process = exitWatcher?.process
        log.info("Restarting \(avdName, privacy: .public), PID \(current.pid)")
        disconnect()
        Self.ownedEmulatorPIDs.remove(current.pid)
        status = .starting
        launchedAVDName = avdName
        beginSlowStartTimer(avdName)
        let shutdown = Self.shutDown(avdName, pid: current.pid, process: process, askToQuit: quit)
        startTask?.cancel()
        startTask = Task { [weak self] in
            await shutdown.value
            guard let self, !Task.isCancelled else { return }
            self.launch(avdName: avdName, profile: profile)
        }
    }

    /// Shuts the emulator on screen down and shows Start. Callers confirm first,
    /// always.
    func shutDownEmulator() {
        guard let current = emulator else { return }
        log.info("Shutting down \(current.avdName, privacy: .public), PID \(current.pid)")
        reconnectAttempt = 0
        reconnectTask?.cancel()
        selectedAVDName = current.avdName
        let process = exitWatcher?.process
        disconnect()
        Self.ownedEmulatorPIDs.remove(current.pid)
        forgetLaunch()
        showStopping(
            current.avdName,
            until: Self.shutDown(
                current.avdName, pid: current.pid, process: process, askToQuit: Self.quitRequest(for: current)))
    }

    /// The emulator switcher's "Show in this window": attaches to a running AVD at once; one
    /// that isn't running goes to the Start screen, because Pane never starts an emulator on
    /// its own. The emulator this window showed keeps running. An AVD another window shows
    /// brings that window forward instead.
    func switchTo(avdName: String) {
        guard avdName != emulator?.avdName, !(status == .starting && launchedAVDName == avdName) else { return }
        if isShownElsewhere(avdName) {
            showWindow(avdName)
            return
        }
        log.info("Switching to \(avdName, privacy: .public)")
        settling { showAVD(avdName) }
    }

    private func showAVD(_ avdName: String) {
        reloadAVDs()
        reconnectTask?.cancel()
        reconnectAttempt = 0
        if emulator != nil { disconnect() }
        forgetLaunch()
        status = .noEmulator
        startProblem = nil
        selectedAVDName = avdName
        if let avd = selectedAVD { setProfile(avd.profile, avd: avd.name) }
        follow(avdName)
    }

    /// The window is closing: lets go of the emulator (which keeps running) and stops watching.
    func close() {
        menu = nil
        tools.deactivate()
        exportTask?.cancel()
        reconnectTask?.cancel()
        silentTask?.cancel()
        forgetLaunch()
        slowStartTask?.cancel()
        endStartingPill()
        disconnect()
        watcher = nil
    }

    // MARK: Notices

    // MARK: Menu panels

    func closeMenu() { menu = nil }

    // MARK: The card

    /// What the window shows now, to compare with what the open card is about.
    var cardSubject: CardSubject {
        CardSubject(
            avdName: blockedAVDName ?? shownAVDName, pid: emulator?.pid, occupant: startProblem?.occupant?.process)
    }

    /// Opens a card and lets go of the device. Ignored while another card is open.
    func openCard(_ new: PaneCard) {
        guard card == nil else { return }
        releaseAll()
        menu = nil
        _ = drop.dragChanged(files: nil, context: dropContext)
        isTitleFocused = false
        card = new
        pointerMoved(to: nil)
        StatusAnnouncer.announce([new.title, new.line].compactMap { $0 }.joined(separator: " "))
    }

    /// Closes the card without doing anything.
    func cancelCard() { card = nil }

    /// Runs the card's action, if the window still shows what the card names.
    func confirmCard() {
        guard let card, card.canConfirm, card.hasArrived() else { return }
        guard card.subject.isShown(by: cardSubject) else {
            cancelCard()
            return
        }
        if card.closesOnConfirm { self.card = nil }
        card.onConfirm(card)
    }

    /// A click outside the card cancels it, but not the second half of the double click that
    /// opened it, nor the click that only brings the window forward.
    func dimClicked(_ clicked: PaneCard) {
        guard card === clicked, clicked.hasArrived(), !clickActivates else { return }
        cancelCard()
    }

    /// A row was chosen: the menu closes and the window runs its command.
    func choose(_ command: DeviceCommand) {
        menu = nil
        onCommand(command)
    }

    /// Shows a short line over the bottom of the screen. With `busy` it stays (with a spinner)
    /// until the next notice; otherwise it clears itself after `hold`.
    func showNotice(_ text: String, busy: Bool = false, for hold: Duration = Theme.Notice.doneDuration) {
        showNotice(CaptureNotice(text), busy: busy, for: hold)
    }

    /// Shows a notice whose folder name may be truncated in the middle (`CaptureNotice`).
    func showNotice(_ line: CaptureNotice, busy: Bool = false, for hold: Duration = Theme.Notice.doneDuration) {
        noticeTask?.cancel()
        notice = line
        noticeIsBusy = busy
        noticeHold = busy ? nil : hold
        startNoticeTimer()
    }

    /// Counts the notice's time from when it can be seen: after a Starting… or Stopping… pill.
    private func startNoticeTimer() {
        guard let hold = noticeHold, statusPill == nil else { return }
        noticeHold = nil
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard let self, !Task.isCancelled else { return }
            self.notice = nil
        }
    }

    /// An error stays up longer so it can be read.
    func showProblem(_ text: String) {
        showProblem(CaptureNotice(text))
    }

    func showProblem(_ line: CaptureNotice) {
        NSSound.beep()
        showNotice(line, for: Theme.Notice.errorDuration)
    }

    // MARK: Size and layout

    private struct StreamRequest: Equatable {
        var size: PixelSize
        var quadrants: Int
        /// The device's screen the stream was asked for (folded or not), portrait.
        var deviceSize: PixelSize
    }

    /// Shows `avd`'s device, in the shape its screen last had (folded or not).
    private func setProfile(_ profile: DeviceProfile, avd: String?) {
        let oldSize = deviceSize
        let oldDensity = self.profile.density
        let oldKind = self.profile.kind
        self.profile = profile
        liveScreenSize = LiveScreen.remembered(
            liveSize: avd.flatMap(settings.liveScreenSize(for:)), configured: profile.screenSize)
        if deviceSize != oldSize || profile.density != oldDensity || profile.kind != oldKind {
            relayout(resizeWindow: true)
            if screenView.window != nil { applyRememberedSize() }
        }
    }

    /// The frame for this device's kind: where its buttons go (board 28).
    var frameSpec: FrameSpec { Theme.Frame.spec(for: profile.kind) }

    /// The smallest screen height for this device and orientation: the theme's floor, raised
    /// until the window is wide enough for the widest panel drawn inside it (the switcher).
    var minScreenHeight: CGFloat {
        DeviceFrameLayout.smallestScreenHeight(
            forWindowWidth: Theme.Window.minWidth, spec: frameSpec, deviceSize: deviceSize,
            quadrants: quadrants, floor: Theme.Frame.minScreenHeight)
    }

    /// Rebuilds the layout; the window follows unless the user is resizing it or it is small.
    private func relayout(resizeWindow: Bool, byUser: Bool = false) {
        guard updateLayout() else { return }
        if resizeWindow {
            if settleDepth > 0 {
                resizeAfterSettling = true
            } else if !isSmall, morphLayout == nil {
                onWindowContentSizeChange?(layout.windowContentSize, byUser)
            }
        }
        scheduleFrameRestart()
    }

    /// Lays the frame out at the shown height for the current shape. False when nothing changed.
    @discardableResult
    private func updateLayout() -> Bool {
        screenHeight = ScreenHeightRule.shown(
            chosen: chosenScreenHeight, minimum: minScreenHeight, displayFit: sizeMode == nil ? displayFitHeight : nil)
        let next = DeviceFrameLayout(
            spec: frameSpec, deviceSize: deviceSize, screenHeight: screenHeight, quadrants: quadrants)
        guard next != layout else { return false }
        layout = next
        return true
    }

    /// The largest screen height that fits the window's display in the current shape.
    private var displayFitHeight: CGFloat? {
        guard let available = windowScreen?.visibleFrame.size else { return nil }
        return screenHeight(fitting: available, available: available)
    }

    /// The screen height whose layout fits a proposed window content size, kept between the
    /// theme's minimum and what fits in `available` (the screen's visible area).
    func screenHeight(fitting contentSize: CGSize, available: CGSize) -> CGFloat {
        let spec = frameSpec
        let largest = DeviceFrameLayout.screenHeight(
            fitting: available, spec: spec, deviceSize: deviceSize, quadrants: quadrants,
            range: minScreenHeight...Theme.Frame.maxScreenHeight)
        return DeviceFrameLayout.screenHeight(
            fitting: contentSize, spec: spec, deviceSize: deviceSize, quadrants: quadrants,
            range: minScreenHeight...max(minScreenHeight, largest))
    }

    /// The window content size for a screen height, at the current device and orientation.
    func windowContentSize(screenHeight: CGFloat) -> CGSize {
        DeviceFrameLayout(
            spec: frameSpec, deviceSize: deviceSize, screenHeight: screenHeight, quadrants: quadrants
        ).windowContentSize
    }

    /// The user resized the window to a size `windowWillResize` already snapped to the shape.
    /// A manual size clears the Window menu's tick.
    func windowResized(screenHeight: CGFloat) {
        guard screenHeight != self.screenHeight else { return }
        chosenScreenHeight = screenHeight
        setSizeMode(nil)
        relayout(resizeWindow: false)
    }

    // MARK: Window menu sizes

    private var sizeAVDName: String? { emulator?.avdName ?? selectedAVD?.name }

    /// The display the window is on, also before it is shown.
    private var windowScreen: NSScreen? { (screenView.window ?? hostWindow)?.screen ?? NSScreen.main }

    /// The display the window is on, for Physical Size and Pixel Accurate.
    private var displayMetrics: DisplayMetrics? {
        guard let screen = windowScreen else { return nil }
        let millimetres: CGFloat
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            millimetres = CGDisplayScreenSize(CGDirectDisplayID(number.uint32Value)).width
        } else {
            millimetres = 0
        }
        return DisplayMetrics(
            backingScale: screen.backingScaleFactor, widthPoints: screen.frame.width, widthMillimetres: millimetres)
    }

    /// The screen's long side for a size, or nil when this display can't show it.
    private func longSide(for mode: ScreenSizeMode) -> CGFloat? {
        if mode == .fit {
            guard let available = windowScreen?.visibleFrame.size else { return nil }
            return screenHeight(fitting: available, available: available)
        }
        guard let display = displayMetrics else { return nil }
        return ScreenSizing.longSide(
            mode, deviceSize: deviceSize, density: profile.density ?? Theme.Frame.fallbackDensity, display: display
        ).map { max(minScreenHeight, $0.rounded()) }
    }

    func isAvailable(_ mode: ScreenSizeMode) -> Bool { longSide(for: mode) != nil }

    /// Sizes the window for a Window menu size and remembers it for this AVD. Physical and
    /// Pixel sizes may be taller than the screen; the window then hangs off the bottom.
    /// `byUser`: chosen in the Window menu, not re-applied by Pane.
    func applySize(_ mode: ScreenSizeMode, byUser: Bool = false) {
        guard let side = longSide(for: mode) else { return }
        setSizeMode(mode)
        chosenScreenHeight = side
        relayout(resizeWindow: true, byUser: byUser)
    }

    /// Re-applies the size after the window moved to another display or its scale changed.
    func displayChanged() {
        guard let mode = sizeMode else { return }
        applySize(mode)
    }

    /// The remembered size for the AVD on screen, Fit Screen the first time.
    func applyRememberedSize() {
        applySize(sizeAVDName.flatMap(settings.sizeMode(for:)) ?? .fit)
    }

    private func setSizeMode(_ mode: ScreenSizeMode?) {
        log.info(
            "Size \(mode?.rawValue ?? "manual", privacy: .public), long side \(self.screenHeight, privacy: .public)")
        sizeMode = mode
        guard let name = sizeAVDName else { return }
        settings.setSizeMode(mode, for: name)
    }

    private var zoomSizes: [CGFloat] { ScreenSizeMode.allCases.compactMap(longSide(for:)) }

    func canZoom(in up: Bool) -> Bool {
        ScreenSizing.step(from: screenHeight, among: zoomSizes, up: up) != nil
    }

    /// Steps to the next Window menu size up or down from the current one.
    func zoom(in up: Bool) {
        guard let next = ScreenSizing.step(from: screenHeight, among: zoomSizes, up: up) else { return }
        let tolerance: CGFloat = 1
        if let mode = ScreenSizeMode.allCases.first(where: {
            longSide(for: $0).map { abs($0 - next) <= tolerance } ?? false
        }) {
            applySize(mode, byUser: true)
        }
    }

    /// The window moved to a display with another backing scale: ask for sharper or smaller frames.
    func backingScaleChanged() { scheduleFrameRestart() }

    /// Restarts the screen stream at the new size once resizing settles, and only when the size
    /// or orientation to ask for actually changed.
    private func scheduleFrameRestart() {
        guard connection != nil else { return }
        restartFramesTask?.cancel()
        restartFramesTask = Task { [weak self] in
            try? await Task.sleep(for: Theme.Timing.frameRestartDebounce)
            guard let self, !Task.isCancelled, let connection = self.connection else { return }
            guard self.currentStreamRequest() != self.streamRequest else { return }
            self.framesTask?.cancel()
            self.startFrames(on: connection)
        }
    }

    private func currentStreamRequest() -> StreamRequest {
        let backingScale = screenView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let size = ScreenMapping.requestedImageSize(
            screenPoints: layout.screenRect.size, backingScale: backingScale, deviceSize: deviceSize,
            quadrants: quadrants)
        return StreamRequest(size: size, quadrants: quadrants, deviceSize: deviceSize)
    }

    // MARK: Home

    /// Android's Home key (`GoHome`, as Android Studio sends it), pressed and released.
    func pressHome() {
        guard let connection, status == .live else { return }
        connection.send(.key(name: Self.homeKeyName, isDown: true))
        connection.send(.key(name: Self.homeKeyName, isDown: false))
    }

    private static let homeKeyName = "GoHome"

    // MARK: Recording

    /// Starts or stops a recording. The state changes inside `animation`, which the Record
    /// button passes (`Spring.toggle`; none under Reduce Motion), so the capsule's width
    /// and its neighbours move with it.
    func toggleRecording(animation: Animation? = nil) {
        if recordingStartedAt != nil {
            stopRecording(animation: animation)
        } else {
            startRecording(animation: animation)
        }
    }

    /// Records the frames already arriving into a movie in the screenshot folder, starting with
    /// the frame on screen now, so a screen that never changes still makes a movie. A movie is
    /// always a file, whatever macOS's recording target says (`CaptureOutcome`).
    ///
    /// The button shows recording at once; the writer is set up off the main actor
    /// (`FrameRecorder.start()`), since that can take 150 ms. If it can't start, the button
    /// goes back and Pane beeps, as when it failed before the button changed. A Stop that comes
    /// first ends it instead, through Stop's own "couldn't save" path.
    private func startRecording(animation: Animation?) {
        guard status == .live, let size = streamRequest?.size else { return }
        let now = Date()
        let url = CaptureFileName.unusedURL(
            in: Self.captureFolder, prefix: "Pane Recording", date: now, fileExtension: "mov")
        let recorder = FrameRecorder(
            url: url, size: size, start: FrameStats.microseconds(at: now), firstFrame: screenView.latestFrame)
        recorderSlot.current = recorder
        withAnimation(animation) { recordingStartedAt = now }
        log.info("Recording to \(url.lastPathComponent, privacy: .public)")
        let log = log
        Task { [weak self] in
            do {
                try await recorder.start()
            } catch {
                log.error("Recording failed to start: \(String(describing: error), privacy: .public)")
                self?.recordingFailedToStart(recorder, animation: animation)
            }
        }
    }

    /// Takes the button back out of recording after `recorder` couldn't start, unless Stop
    /// already ended it.
    private func recordingFailedToStart(_ recorder: FrameRecorder, animation: Animation?) {
        guard recorderSlot.current === recorder else { return }
        recorderSlot.current = nil
        withAnimation(animation) { recordingStartedAt = nil }
        NSSound.beep()
    }

    /// Ends the recording, if any, and returns once the movie is written. The frame on screen
    /// is written again at Stop, so the movie is as long as the recording. The pill then says
    /// where it went, or that it couldn't be saved.
    @discardableResult
    func stopRecording(animation: Animation? = nil) -> Task<Void, Never>? {
        guard let recorder = recorderSlot.current else { return nil }
        recorderSlot.current = nil
        let stop = FrameStats.nowMicroseconds()
        let onScreen = screenView.latestFrame
        withAnimation(animation) { recordingStartedAt = nil }
        let log = log
        let settings = settings
        let folder = recorder.url.deletingLastPathComponent()
        return Task { [weak self] in
            do {
                try await recorder.finish(at: stop, onScreen: onScreen, wait: Theme.Timing.recordingEncoderWait)
                settings.lastRecording = recorder.url
                log.info("Saved recording \(recorder.url.lastPathComponent, privacy: .public)")
                self?.showNotice(.recordingSaved(to: folder))
            } catch {
                log.error("Recording not saved: \(String(describing: error), privacy: .public)")
                self?.showProblem(.recordingFailed)
            }
        }
    }

    // MARK: Screenshot

    /// Settings' Save to: by default where macOS saves screenshots (`CaptureLocation`), read at
    /// each capture so a change in the Screenshot app applies at once. Debug builds take `-PaneCaptureFolder <path>` (checks
    /// never write to the real folder) and `-PaneScreenCaptureLocation <value>`, which stands in
    /// for the system setting so checks never change it.
    static var captureFolder: URL {
        #if DEBUG
            if let path = UserDefaults.standard.string(forKey: "PaneCaptureFolder") {
                return URL(filePath: path, directoryHint: .isDirectory)
            }
            let configured =
                UserDefaults.standard.string(forKey: "PaneScreenCaptureLocation")
                ?? CaptureLocation.configuredLocation()
        #else
            let configured = CaptureLocation.configuredLocation()
        #endif
        return CaptureLocation.folder(for: PaneSettings.shared.captureDestination, configured: configured)
    }

    /// macOS's Save to (`target` keys), read at each capture. Debug builds take
    /// `-PaneScreenCaptureTarget <value>`, which stands in for every target key so checks never
    /// read or change the real setting.
    static var captureTargets: SystemCaptureTargets {
        #if DEBUG
            if let target = UserDefaults.standard.string(forKey: "PaneScreenCaptureTarget") {
                return SystemCaptureTargets(target: target)
            }
        #endif
        return SystemCaptureTargets.current()
    }

    // MARK: Rotation

    /// Turns the device a quarter counter-clockwise (Device Hub's "Rotate Left"). The layout
    /// follows when the first frame in the new orientation arrives.
    ///
    /// The emulator sends a frame only when Android redraws, and a screen that doesn't turn
    /// (the launcher, a portrait-only app, upside down on a phone) doesn't, so that frame
    /// could take seconds or never come. Once the call returns, the stream restarts every
    /// time its first frame (always sent) still shows the old orientation, until a frame
    /// shows the turn or `rotationRefreshLimit` passes. A stream whose first frame takes
    /// longer than `rotationRefresh` is restarted anyway. Presses count from the last turn asked for, so each
    /// turns once more; their calls go out in order, and a newer press takes over the wait.
    func rotate() {
        guard let connection, status == .live else { return }
        let target = rotations.ask(from: quadrants)
        releaseAll()
        // The reshape starts on the click; the stream restarts once the turn is asked for.
        shapeChanged(liveSize: deviceSize, quadrants: target, restartOn: nil)
        let previous = rotationTask
        previous?.cancel()
        rotationTask = Task { [weak self] in
            await previous?.value
            do {
                try await connection.rotate(toQuadrants: target)
            } catch {
                self?.log.error("Rotate failed: \(String(describing: error), privacy: .public)")
                self?.rotations.giveUp(on: target)
                return
            }
            let deadline = ContinuousClock.now + Theme.Timing.rotationRefreshLimit
            while let self, !Task.isCancelled, self.rotations.isWaiting(for: target), self.connection === connection,
                ContinuousClock.now < deadline
            {
                self.restartFrames(on: connection)
                let restartedAt = ContinuousClock.now
                while !Task.isCancelled, self.streamFrames == 0, self.rotations.isWaiting(for: target),
                    ContinuousClock.now - restartedAt < Theme.Timing.rotationRefresh
                {
                    try? await Task.sleep(for: Theme.Timing.rotationPoll)
                }
            }
            guard let self, !Task.isCancelled, self.rotations.isWaiting(for: target) else { return }
            self.log.info("Turn to \(target) not shown; following any orientation again")
            self.rotations.giveUp(on: target)
        }
    }

    /// Asks for frames again with the same request: a new stream's first frame comes at
    /// once, whether or not the screen changed.
    private func restartFrames(on connection: EmulatorConnection) {
        restartFramesTask?.cancel()
        framesTask?.cancel()
        startFrames(on: connection)
    }

    /// The device's screen changed shape (a fold, an unfold, a turn): the reshape starts
    /// (board 27). Held touches are released and clicks wait; an open menu closes, since what
    /// was under it moved. The last frame is veiled while the window morphs to the new shape,
    /// and the stream restarts at the new size (`restartOn`; a turn from Pane's button restarts
    /// it once the turn is asked for). The Window menu's sizes follow the real screen, Fit fits
    /// again, and a manual size keeps the chosen height (`ScreenHeightRule`).
    private func shapeChanged(
        liveSize: PixelSize?, quadrants newQuadrants: Int, restartOn connection: EmulatorConnection?
    ) {
        let newLive = LiveScreen.remembered(liveSize: liveSize, configured: profile.screenSize)
        let resized = newLive != liveScreenSize
        let turned = newQuadrants != quadrants
        guard resized || turned else { return }
        log.info(
            "Shape \(self.deviceSize.description, privacy: .public) turned \(self.quadrants) -> \((newLive ?? self.profile.screenSize)?.description ?? "?", privacy: .public) turned \(newQuadrants), size \(self.sizeMode?.rawValue ?? "manual", privacy: .public)"
        )
        releaseAll()
        menu = nil
        if resized, let name = emulator?.avdName { settings.setLiveScreenSize(newLive, for: name) }
        let from = shownLayout
        liveScreenSize = newLive
        quadrants = newQuadrants
        if let mode = sizeMode, let side = longSide(for: mode) { chosenScreenHeight = side }
        updateLayout()
        let reduceMotion = MotionOptions.reduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        reshape.begin(reduceMotion: reduceMotion)
        pendingFrame = nil
        if turned { withAnimation(Theme.Reshape.sideButtonFade) { hidesSideButtons = true } }
        screenView.beginVeil()
        // The small window keeps its size: Android folded or turned while it booted.
        if let onReshape, !isSmall {
            onReshape(from, layout, !reduceMotion)
        } else {
            reshapeSettled()
        }
        if let connection { restartFrames(on: connection) }
    }

    /// One step of the window's morph (nil once it has settled).
    func morphStep(_ layout: DeviceFrameLayout?, fullness: CGFloat? = nil) {
        morphLayout = layout
        if layout == nil {
            self.fullness = isSmall ? 0 : 1
        } else if let fullness {
            self.fullness = fullness
        }
    }

    /// The window has its new shape. The veil clears once the new frame is in too.
    func reshapeSettled() {
        if reshape.morphSettled() { clearVeil() }
    }

    /// Shows the new shape's frame and clears the veil; clicks work again once it has cleared.
    private func clearVeil() {
        let frame = pendingFrame
        pendingFrame = nil
        withAnimation(Theme.Reshape.sideButtonFade) { hidesSideButtons = false }
        screenView.clearVeil(showing: frame, crossfade: reshape.clear == .crossfade) { [weak self] in
            guard let self else { return }
            self.reshape.cleared()
            self.tools.screenChanged()
        }
        hasFrame = true
        updateLiveStatus()
    }

    /// What a streamed frame does: shown, held under the reshape's veil, or dropped. A frame
    /// whose screen (folded or not) or orientation differs from the window's starts a reshape;
    /// one from a stream asked for at another shape is dropped while its restart is on its way.
    /// Returns the recording to add the frame to.
    private func receive(_ frame: StreamFrame, on connection: EmulatorConnection) -> FrameRecorder? {
        let turn = frame.rotationQuadrants
        // While a turn is under way the emulator eases the angle and can pass through another
        // orientation (180 to -90 goes via 0); only the ones asked for count.
        if turn != quadrants, !rotations.follows(turn) { return nil }
        rotations.shown(turn)
        let live = LiveScreen.size(foldedDisplay: frame.foldedDisplay, configured: profile.screenSize)
        if turn != quadrants || !LiveScreen.frame(liveSize: live, matches: deviceSize) {
            shapeChanged(liveSize: live, quadrants: turn, restartOn: connection)
            return nil
        }
        guard let request = streamRequest, request.quadrants == turn,
            LiveScreen.frame(liveSize: live, matches: request.deviceSize)
        else { return nil }
        if reshape.holdsFrames {
            pendingFrame = frame
            if reshape.frameArrived() { clearVeil() }
            return recorderSlot.current
        }
        screenView.show(frame)
        hasFrame = true
        updateLiveStatus()
        tools.screenChanged()
        return recorderSlot.current
    }

    // MARK: Connection

    private func connect(to emulator: RunningEmulator) {
        let wasStarting = status == .starting
        startProblem = nil
        self.emulator = emulator
        if let process = exitWatcher?.process { Self.remember(emulator, process: process) }
        if let launched = Self.launches[emulator.avdName]?.pid,
            emulator.pid == launched || EmulatorLauncher.parentPID(of: emulator.pid) == launched
        {
            Self.ownedEmulatorPIDs.insert(emulator.pid)
        }
        if wasStarting { startTask?.cancel() }
        setProfile(
            emulator.avdDirectory.map(DeviceProfile.load(avdDirectory:)) ?? DeviceProfile(), avd: emulator.avdName)
        status = wasStarting ? .booting : .connecting
        // Back on one that is still coming up: Stop is due from the original press.
        if !wasStarting, ownsEmulator { resumeSlowStartTimer(emulator.avdName) }
        hasFrame = false
        isBooted = false
        log.info(
            "Connecting to \(emulator.avdName, privacy: .public) on port \(emulator.grpcPort), version \(emulator.emulatorVersion ?? "?", privacy: .public), PID \(emulator.pid), owned \(self.ownsEmulator)"
        )

        let connection: EmulatorConnection
        do {
            connection = try EmulatorConnection(emulator: emulator, deviceSize: largestScreenSize)
        } catch {
            connectionFailed(error, on: nil)
            return
        }
        self.connection = connection
        connectionTask = Task {
            do {
                try await connection.run()
            } catch {
                self.connectionFailed(error, on: connection)
            }
        }
        watchBoot(on: connection)
        startFrames(on: connection)
        startClipboard(on: connection)
        startPostures(on: connection)
    }

    /// The largest screen the device can show (folded or not), which sizes the connection's
    /// message limit for its whole life.
    private var largestScreenSize: PixelSize {
        [profile.screenSize, liveScreenSize].compactMap { $0 }.max { $0.width * $0.height < $1.width * $1.height }
            ?? deviceSize
    }

    /// Polls `getStatus` until Android has booted, then shows the screen.
    private func watchBoot(on connection: EmulatorConnection) {
        bootTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let booted = try await connection.status(timeout: Theme.Timing.statusTimeout).booted
                    guard let self, self.connection === connection else { return }
                    if booted {
                        self.isBooted = true
                        self.updateLiveStatus()
                    } else if self.status == .connecting {
                        self.status = .booting
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.connectionFailed(error, on: connection)
                    return
                }
                // Once booted, the same call is the heartbeat.
                let booted = self?.isBooted ?? false
                try? await Task.sleep(for: booted ? Theme.Timing.heartbeat : Theme.Timing.bootPoll)
            }
        }
    }

    private func updateLiveStatus() {
        guard isBooted, hasFrame, status == .connecting || status == .booting else { return }
        status = .live
        reconnectAttempt = 0
        deviceBecameLive()
    }

    private func connectionFailed(_ error: any Error, on failed: EmulatorConnection?) {
        guard failed == nil || connection === failed else { return }
        log.error("Connection failed: \(String(describing: error), privacy: .public)")
        // A gone emulator is "no emulator", not an error.
        if let emulator, Self.runningEmulators().first(pid: emulator.pid) == nil {
            refresh()
            return
        }
        guard let current = emulator else { return }
        let delay: Duration
        switch Theme.Timing.reconnect.step(
            failedReconnects: reconnectAttempt, isRegistered: Self.runningEmulators().isRegistered(pid: current.pid))
        {
        case .retry(let wait): delay = wait
        case .letGo:
            letGo(of: current)
            return
        case .giveUp:
            disconnect()
            log.error("Giving up on \(current.avdName, privacy: .public) after \(self.reconnectAttempt) retries")
            emulator = current
            status = .failed
            return
        }
        disconnect()
        reconnectAttempt += 1
        log.info("Reconnecting, try \(self.reconnectAttempt), in \(delay, privacy: .public)")
        emulator = current
        status = .connecting
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.status == .connecting, self.connection == nil else { return }
            // Its registration as it is now, which may have a new port and token, else the one
            // Pane remembers.
            guard let fresh = Self.runningEmulators().first(pid: current.pid) else {
                self.settling {
                    self.emulator = nil
                    self.status = .noEmulator
                    self.reconnectAttempt = 0
                    self.refresh()
                }
                return
            }
            self.emulator = nil
            self.connect(to: fresh)
        }
    }

    /// The emulator still runs, but has no registration and stopped answering, as one that takes
    /// long to exit: the window shows Start, and goes back to it if it answers or registers.
    private func letGo(of current: RunningEmulator) {
        log.info("\(current.avdName, privacy: .public) stopped answering and isn't registered; showing Start")
        Self.knownEmulators.stoppedAnswering(pid: current.pid)
        Self.launches[current.avdName] = nil
        reconnectTask?.cancel()
        reconnectAttempt = 0
        selectedAVDName = current.avdName
        disconnect()
        forgetLaunch()
        status = .noEmulator
        silentTask?.cancel()
        silentTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Theme.Timing.silentPoll)
                guard let self, let silent = Self.knownEmulators.silent(pid: current.pid) else { return }
                guard self.canTakeBack(silent), await self.answers(silent), self.canTakeBack(silent), !Task.isCancelled
                else { continue }
                self.log.info("\(silent.avdName, privacy: .public) answers again")
                Self.knownEmulators.answered(pid: silent.pid)
                self.connect(to: silent)
                return
            }
        }
    }

    private func canTakeBack(_ silent: RunningEmulator) -> Bool {
        emulator == nil && (status == .noEmulator || status == .starting) && shownAVDName == silent.avdName
            && Self.pendingShutdowns[silent.avdName] == nil && !isShownElsewhere(silent.avdName)
    }

    private func answers(_ emulator: RunningEmulator) async -> Bool {
        guard let connection = try? EmulatorConnection(emulator: emulator, deviceSize: largestScreenSize) else {
            return false
        }
        let run = Task { try? await connection.run() }
        defer {
            connection.shutdown()
            run.cancel()
        }
        return (try? await connection.status(timeout: Theme.Timing.statusTimeout)) != nil
    }

    private func startFrames(on connection: EmulatorConnection) {
        let request = currentStreamRequest()
        streamRequest = request
        streamGeneration += 1
        streamFrames = 0
        let generation = streamGeneration
        let size = request.size
        log.info("Requesting frames at \(size.description, privacy: .public)")
        let log = log
        framesTask = Task.detached { [weak self] in
            var stats = FrameStats(intervalSeconds: Theme.Diagnostics.frameStatsInterval)
            do {
                for try await frame in connection.screenFrames(size: size) {
                    if let summary = stats.record(
                        sequence: frame.sequence, emulatorTimestamp: frame.timestampMicroseconds)
                    {
                        log.info(
                            "Frames: \(summary.frames) in window, \(summary.framesPerSecond, format: .fixed(precision: 1)) fps, \(summary.dropped) dropped, latency mean \(summary.meanLatencyMilliseconds, format: .fixed(precision: 1)) ms max \(summary.maxLatencyMilliseconds, format: .fixed(precision: 1)) ms, \(frame.size.description, privacy: .public)"
                        )
                    }
                    // The recording is read on the main actor as the frame is shown, so every
                    // frame after the one Start wrote first is recorded, and none twice.
                    let recorder: FrameRecorder? = await MainActor.run {
                        guard let self, self.connection === connection else { return nil }
                        if generation == self.streamGeneration { self.streamFrames += 1 }
                        // Frames of another shape than the stream was asked for are dropped,
                        // and the stream restarts in the new one (as Android Studio does).
                        return self.receive(frame, on: connection)
                    }
                    if let recorder {
                        await recorder.append(frame)
                    }
                }
            } catch is CancellationError {
            } catch {
                // A stream cancelled for a restart ends with an error too; only others count.
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.connectionFailed(error, on: connection) }
            }
        }
    }

    func disconnect() {
        releaseAll()
        stopRecording()
        tools.deactivate()
        menu = nil
        deviceAppearance = nil
        deviceTextSize = nil
        clipboardTask?.cancel()
        clipboardTask = nil
        postureTask?.cancel()
        postureTask = nil
        posture = nil
        drop.reset()
        framesTask?.cancel()
        connectionTask?.cancel()
        bootTask?.cancel()
        restartFramesTask?.cancel()
        streamRequest = nil
        rotationTask?.cancel()
        rotationTask = nil
        rotations.reset()
        reshape.reset()
        pendingFrame = nil
        hidesSideButtons = false
        screenView.removeVeil()
        connection?.shutdown()
        framesTask = nil
        connectionTask = nil
        bootTask = nil
        connection = nil
        emulator = nil
        hasFrame = false
        isBooted = false
        scroll = ScrollGesture()
        screenView.show(nil)
    }

    // MARK: Input

    /// Clicks reach the device once the window and the screen have settled in their shape.
    private var acceptsInput: Bool { card == nil && reshape.acceptsInput && morphLayout == nil }

    private var mapping: ScreenMapping {
        ScreenMapping(
            screenRect: CGRect(origin: .zero, size: layout.screenRect.size), deviceSize: deviceSize,
            quadrants: quadrants)
    }

    private func handlePointer(_ phase: ScreenView.PointerPhase, at point: CGPoint) {
        log.debug("Pointer \(String(describing: phase), privacy: .public) at \(point.x), \(point.y)")
        // Clicks wait while the screen changes shape: what was under them moved.
        guard acceptsInput else { return }
        // While a tool is on, the screen's clicks are the tool's and never reach the device.
        if tools.isActive {
            tools.pointer(phase, at: point)
            return
        }
        guard let connection, status == .live else { return }
        switch phase {
        case .down:
            guard let device = mapping.devicePoint(for: point) else { return }
            pressedAt = device
            connection.send(.press(device))
        case .dragged:
            guard pressedAt != nil else { return }
            if let device = mapping.devicePoint(for: point) {
                pressedAt = device
                connection.send(.press(device))
            } else {
                // Dragged off the screen: lift at the edge, as Android Studio does.
                connection.send(.release(mapping.clampedDevicePoint(for: point)))
                pressedAt = nil
            }
        case .up:
            guard pressedAt != nil else { return }
            connection.send(.release(mapping.clampedDevicePoint(for: point)))
            pressedAt = nil
        case .exited:
            releasePointer()
        }
    }

    /// Scrolls by dragging a finger on the device's screen (see `ScrollGesture`).
    private func handleScroll(at point: CGPoint, deltaX: CGFloat, deltaY: CGFloat, phase: ScrollGesture.Phase?) {
        guard let connection, status == .live, pressedAt == nil, !tools.isActive, acceptsInput else { return }
        let gesturePhase: ScrollGesture.Phase
        var delta = CGVector(dx: deltaX, dy: deltaY)
        if let phase {
            gesturePhase = phase
        } else {
            gesturePhase = .wheel
            delta = CGVector(dx: deltaX * Theme.Timing.wheelLinePoints, dy: deltaY * Theme.Timing.wheelLinePoints)
        }
        let bounds = CGRect(origin: .zero, size: layout.screenRect.size)
        for action in scroll.handle(phase: gesturePhase, pointer: point, delta: delta, bounds: bounds) {
            send(action, on: connection)
        }
        guard gesturePhase == .wheel else { return }
        wheelReleaseTask?.cancel()
        wheelReleaseTask = Task { [weak self] in
            try? await Task.sleep(for: Theme.Timing.wheelRelease)
            guard let self, !Task.isCancelled, let action = self.scroll.endWheel(), let connection = self.connection
            else { return }
            self.send(action, on: connection)
        }
    }

    private func send(_ action: ScrollGesture.Action, on connection: EmulatorConnection) {
        switch action {
        case .down(let point), .move(let point): connection.send(.press(mapping.clampedDevicePoint(for: point)))
        case .up(let point): connection.send(.release(mapping.clampedDevicePoint(for: point)))
        }
    }

    /// Sends a key while the window is key. Command shortcuts stay with the Mac's menus.
    func handleKey(_ event: NSEvent, isDown: Bool) -> Bool {
        // ⇧⌘F reaches the window only when the menu bar didn't take it (no foldable here):
        // nothing happens, with no beep, and it never goes to the device.
        if DeviceMenu.isFoldShortcut(keyCode: Int(event.keyCode), modifiers: event.modifierFlags) { return true }
        // The card has the keys (`PaneWindow.sendEvent`); one that still lands here goes nowhere.
        if card != nil { return !event.modifierFlags.contains(.command) }
        if let menu {
            // An open menu takes the keys: arrows, Return, Esc and letters. None reach the device.
            let command = event.modifierFlags.contains(.command)
            guard isDown else { return !command }
            let result = menu.handleKey(
                code: Int(event.keyCode), characters: event.charactersIgnoringModifiers, command: command)
            switch result {
            case .close:
                closeMenu()
                if isSmall {
                    focusStart()
                } else if menu.anchor == .title {
                    isTitleFocused = true
                }
            case .choose(let command): choose(command)
            case .handled: break
            case .ignored: if command { return false }
            }
            return true
        }
        if isTitleFocused, isDown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            switch Int(event.keyCode) {
            case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter, kVK_DownArrow:
                onShowSwitcher()
                return true
            case kVK_Escape:
                isTitleFocused = false
                return true
            default:
                isTitleFocused = false
            }
        }
        if tools.isActive {
            // Esc leaves the tool; every other key is kept from the device.
            if isDown, Int(event.keyCode) == kVK_Escape { tools.deactivate() }
            return !event.modifierFlags.contains(.command)
        }
        // The drop card's Return (open the app just installed) and Esc (dismiss).
        if isDown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
            drop.handleKey(code: Int(event.keyCode))
        {
            return true
        }
        guard let connection, status == .live else { return false }
        if event.modifierFlags.contains(.command) {
            let shortcut = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard shortcut == .command, Int(event.keyCode) == kVK_ANSI_V else { return false }
            if isDown { paste() }
            return true
        }
        if let name = KeyMapping.keyName(macKeyCode: event.keyCode) {
            if isDown {
                heldKeys.insert(name)
            } else {
                guard heldKeys.remove(name) != nil else { return true }
            }
            connection.send(.key(name: name, isDown: isDown))
            return true
        }
        guard isDown else { return true }
        if event.modifierFlags.contains(.control) { return false }
        guard let text = event.characters.flatMap(KeyMapping.typedText) else { return false }
        connection.send(.text(text))
        return true
    }

    // MARK: Drag and drop

    /// What the drop needs to know about this window's emulator.
    private var dropContext: DropModel.Context {
        let live = status == .live ? emulator : nil
        return DropModel.Context(
            emulatorName: live?.avdName, adb: live.flatMap(Adb.init(emulator:)), showsRefusal: status == .noEmulator)
    }

    /// Files are being dragged over the window (nil: they left). True when a drop would be
    /// taken; the drag card shows either way.
    func dragChanged(files: [URL]?) -> Bool {
        guard card == nil else { return false }
        return drop.dragChanged(files: files, context: dropContext)
    }

    /// Files dropped on the window: installs the apps and copies the rest (`DropModel`).
    func drop(files: [URL]) -> Bool {
        guard card == nil else { return false }
        return drop.drop(files: files, context: dropContext)
    }

    // MARK: Clipboard

    var isKey: Bool {
        #if DEBUG
            if UserDefaults.standard.bool(forKey: "PaneTreatAsKey") { return true }
        #endif
        return NSApp.isActive && screenView.window?.isKeyWindow == true
    }

    /// The Mac's clipboard. Debug builds take `-PanePasteboard <name>` (a private pasteboard)
    /// and `-PaneTreatAsKey YES`, so background checks never touch the real clipboard or need
    /// the window in front.
    static var pasteboard: NSPasteboard {
        #if DEBUG
            if let name = UserDefaults.standard.string(forKey: "PanePasteboard") {
                return NSPasteboard(name: NSPasteboard.Name(name))
            }
        #endif
        return .general
    }

    /// Follows the device's clipboard for as long as the connection lasts. Contents are never
    /// logged.
    private func startClipboard(on connection: EmulatorConnection) {
        clipboardSync.reset()
        clipboardTask?.cancel()
        clipboardTask = Task { [weak self] in
            do {
                // An unreadable clipboard counts as empty: the first copy on the device is new.
                let baseline = (try? await connection.clipboardText()) ?? ""
                guard let self, self.connection === connection else { return }
                self.clipboardSync.deviceBaseline(baseline)
                for try await text in connection.clipboardUpdates() {
                    guard self.connection === connection else { return }
                    self.log.debug("Clipboard: device update")
                    let action = self.clipboardSync.deviceChanged(
                        to: text, isKey: self.isKey, isEnabled: self.sharesClipboard)
                    if case .setMac(let text) = action {
                        Self.pasteboard.clearContents()
                        Self.pasteboard.setString(text, forType: .string)
                        self.pasteboardChangeCount = Self.pasteboard.changeCount
                        self.log.info("Clipboard: device to Mac")
                    }
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.log.error("Clipboard stream ended: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: Fold (board 28)

    /// The hinge of the device on screen or starting; nil on anything that isn't a foldable.
    var fold: FoldProfile? { profile.fold }

    /// Follows a foldable's posture for as long as the connection lasts. The tick and the Fold
    /// item read this, so a fold from adb moves them too. Nothing is announced (board 28).
    private func startPostures(on connection: EmulatorConnection) {
        postureTask?.cancel()
        posture = nil
        guard fold != nil else { return }
        postureTask = Task { [weak self] in
            do {
                for try await posture in connection.postureUpdates() {
                    guard let self, self.connection === connection else { return }
                    self.log.info("Posture: \(posture?.title ?? "unknown", privacy: .public)")
                    self.posture = posture
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.log.error("Posture stream ended: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Fold (⇧⌘F): to the fold posture, or back to Open from it. Does nothing on a device
    /// that isn't a foldable.
    func toggleFold() {
        guard let fold else { return }
        setPosture(fold.toggled(from: posture))
    }

    /// Asks the emulator for a posture; it alone decides whether the device has it. The window
    /// reshapes from the frames (board 27) and the tick moves with the notification; a refusal
    /// leaves the tick and says so in the pill.
    func setPosture(_ target: DevicePosture) {
        guard let connection, status == .live, fold != nil else { return }
        log.info("Posture: asking for \(target.title, privacy: .public)")
        Task { [weak self] in
            do {
                try await connection.setPosture(target)
            } catch {
                guard let self, self.connection === connection else { return }
                self.log.error("Posture refused: \(String(describing: error), privacy: .public)")
                self.showProblem(FoldProfile.refusal)
            }
        }
    }

    /// The window became key: from now on a change to the Mac's clipboard goes to the device.
    /// What is on it already stays put until pasted.
    func windowBecameKey() {
        pasteboardChangeCount = Self.pasteboard.changeCount
        pasteboardPollTask?.cancel()
        pasteboardPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Theme.Timing.clipboardPoll)
                guard let self, !Task.isCancelled else { return }
                let count = Self.pasteboard.changeCount
                guard count != self.pasteboardChangeCount else { continue }
                self.pasteboardChangeCount = count
                // Text copied in a card's field is the card's.
                guard self.card == nil else { continue }
                guard let connection = self.connection, self.status == .live else { continue }
                let action = self.clipboardSync.macChanged(
                    to: Self.pasteboard.string(forType: .string), isKey: self.isKey,
                    isEnabled: self.sharesClipboard)
                if case .setDevice(let text) = action {
                    self.log.info("Clipboard: Mac to device")
                    try? await connection.setClipboard(text)
                }
            }
        }
    }

    func windowResignedKey() {
        pasteboardPollTask?.cancel()
        pasteboardPollTask = nil
    }

    /// Command-V in the window: the Mac's text goes to the device (when sharing is on), then
    /// Android's paste shortcut is pressed.
    func paste() {
        guard let connection, status == .live, card == nil else { return }
        let action = clipboardSync.pasteRequested(
            macText: Self.pasteboard.string(forType: .string), isEnabled: sharesClipboard)
        Task { [weak self] in
            if case .setDevice(let text) = action {
                self?.log.info("Clipboard: Mac to device for paste")
                do {
                    try await connection.setClipboard(text)
                    try? await Task.sleep(for: Theme.Timing.pasteAfterClipboard)
                } catch {
                    self?.log.error("Clipboard not set: \(String(describing: error), privacy: .public)")
                }
            }
            for (name, isDown) in Self.pasteKeys { connection.send(.key(name: name, isDown: isDown)) }
        }
    }

    /// Control-V, Android's paste shortcut on a hardware keyboard.
    private static let pasteKeys: [(String, Bool)] = [("Control", true), ("v", true), ("v", false), ("Control", false)]

    private func releasePointer() {
        guard let point = pressedAt else { return }
        connection?.send(.release(point))
        pressedAt = nil
    }

    #if DEBUG
        /// `pane://check-switcher-hover?title=1`: posted pointer moves don't reach a background
        /// window's tracking, so checks set the title's hover here.
        func checkPointerOverTitle(_ over: Bool) { pointerOverTitle = over }
    #endif

    /// The pointer moved over the window (window coordinates, y down), or left it (nil).
    func pointerMoved(to point: CGPoint?) {
        let point = card == nil ? point : nil
        let overTitle = point.map(switcherHitFrame.contains) ?? false
        if overTitle != pointerOverTitle { pointerOverTitle = overTitle }
        if tools.isActive {
            if nearButton != nil { nearButton = nil }
            tools.hover(at: point.map { CGPoint(x: $0.x - layout.screenRect.minX, y: $0.y - layout.screenRect.minY) })
            return
        }
        let near = isSmall ? nil : point.flatMap { layout.nearestButton(to: $0, within: Theme.Frame.buttonProximity) }
        if near != nearButton { nearButton = near }
    }

    /// The Mac clipboard was just written by Pane itself (a copied colour or screenshot): not
    /// a change to send to the device.
    func noteOwnPasteboardWrite() {
        pasteboardChangeCount = Self.pasteboard.changeCount
    }

    /// Presses or releases a frame button. Power is held for as long as the mouse is down, so a
    /// long press opens Android's power menu.
    func setButton(_ button: FrameButton, isDown: Bool) {
        guard let connection else { return }
        if isDown {
            guard !tools.isActive, acceptsInput else { return }
            guard heldButtons.insert(button).inserted else { return }
        } else {
            guard heldButtons.remove(button) != nil else { return }
        }
        log.debug("Key \(button.keyName, privacy: .public) \(isDown ? "down" : "up", privacy: .public)")
        connection.send(.key(name: button.keyName, isDown: isDown))
    }

    /// Lifts any held touch and key. Called on focus loss and app deactivation.
    func releaseAll() {
        releasePointer()
        wheelReleaseTask?.cancel()
        if let action = scroll.endWheel(), let connection { send(action, on: connection) }
        for name in heldKeys { connection?.send(.key(name: name, isDown: false)) }
        heldKeys.removeAll()
        for button in heldButtons { setButton(button, isDown: false) }
    }
}

/// The running recording, shared between the main actor (start and stop) and the frame loop.
final class RecorderSlot: Sendable {
    private let lock = Mutex<FrameRecorder?>(nil)

    var current: FrameRecorder? {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

/// One Start's launch while it waits for the helper's PID.
@MainActor private final class PendingLaunch {
    var stopPressed = false
    /// The window moved on to another emulator.
    var isAbandoned = false
}
