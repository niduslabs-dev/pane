import AppKit
import Observation
import PaneCore

/// Everything Pane remembers between launches, in one place, so the menus today and a Settings
/// window later bind to the same values. Stored in the app's defaults; per-emulator values are
/// keyed by AVD name.
@MainActor
@Observable
final class PaneSettings {
    static let shared = PaneSettings(defaults: .standard)

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        sharesClipboard = defaults.object(forKey: Key.shareClipboard) as? Bool ?? true
        includesDeviceFrame = defaults.bool(forKey: Key.includeDeviceFrame)
        selectedAVDName = defaults.string(forKey: Key.selectedAVD)
        startsWithoutSound = defaults.object(forKey: Key.startWithoutSound) as? Bool ?? true
        snapshotMode = defaults.string(forKey: Key.snapshotMode).flatMap(SnapshotMode.init(rawValue:)) ?? .avdDefault
        captureFolderPath = defaults.string(forKey: Key.captureFolderPath)
        takeoverSDKPath = defaults.string(forKey: Key.takeoverSDK)
        captureDestination = CaptureDestination(
            kind: defaults.string(forKey: Key.captureDestination), path: defaults.string(forKey: Key.captureFolderPath))
    }

    /// Share Clipboard: text moves both ways while the window is key. On unless turned off.
    var sharesClipboard: Bool {
        didSet { defaults.set(sharesClipboard, forKey: Key.shareClipboard) }
    }

    /// Include Device Frame: saved and copied screenshots are drawn inside Pane's frame, on a
    /// transparent background.
    var includesDeviceFrame: Bool {
        didSet { defaults.set(includesDeviceFrame, forKey: Key.includeDeviceFrame) }
    }

    /// Start emulators without sound: applies the next time Pane starts one. On unless turned
    /// off, as Pane has always started them.
    var startsWithoutSound: Bool {
        didSet { defaults.set(startsWithoutSound, forKey: Key.startWithoutSound) }
    }

    /// What started emulators do with their snapshot: applies the next time Pane starts one.
    /// The AVD's own behaviour unless changed.
    var snapshotMode: SnapshotMode {
        didSet { defaults.set(snapshotMode.rawValue, forKey: Key.snapshotMode) }
    }

    /// Save to: macOS's screenshot folder, the Desktop, or a chosen folder.
    var captureDestination: CaptureDestination {
        didSet {
            defaults.set(captureDestination.kind, forKey: Key.captureDestination)
            if case .folder(let path) = captureDestination { captureFolderPath = path }
        }
    }

    /// The folder last chosen for Save to, kept while another choice is active so the menu
    /// can offer it again.
    private(set) var captureFolderPath: String? {
        didSet { defaults.set(captureFolderPath, forKey: Key.captureFolderPath) }
    }

    /// Show all emulators in Pane: the SDK whose launcher Pane wraps, saved when the switch is
    /// turned on (its real path); nil while it is off. This is the user's choice, not whether
    /// the wrapper happens to be in place (an emulator update removes it until the repair).
    var takeoverSDKPath: String? {
        didSet { defaults.set(takeoverSDKPath, forKey: Key.takeoverSDK) }
    }

    /// The AVD the first window shows and Start launches.
    var selectedAVDName: String? {
        didSet { defaults.set(selectedAVDName, forKey: Key.selectedAVD) }
    }

    // MARK: Per emulator

    /// The Window menu size last chosen for an AVD; nil after a manual resize or the first time.
    func sizeMode(for avd: String) -> ScreenSizeMode? {
        defaults.string(forKey: Key.sizeMode + avd).flatMap(ScreenSizeMode.init(rawValue:))
    }

    func setSizeMode(_ mode: ScreenSizeMode?, for avd: String) {
        defaults.set(mode?.rawValue, forKey: Key.sizeMode + avd)
    }

    /// The shape an AVD's screen last had while Pane showed it, when it differed from its
    /// `config.ini` (a folded Fold), so Pane opens in it with no jump (board 27, item 5). Nil
    /// when it was the configured screen.
    func liveScreenSize(for avd: String) -> PixelSize? {
        defaults.string(forKey: Key.liveScreenSize + avd).flatMap(LiveScreen.parse)
    }

    func setLiveScreenSize(_ size: PixelSize?, for avd: String) {
        defaults.set(size.map(LiveScreen.stored), forKey: Key.liveScreenSize + avd)
    }

    /// Where an AVD's window goes: its centre, shared by the small and the full size. A place
    /// saved by an older version (the top left corner of a full window) is turned into the
    /// centre of a window of `fullSize` once, and saved as that.
    func windowSpot(for avd: String, fullSize: CGSize) -> WindowSpot? {
        if let centre = point(forKey: Key.windowCentre + avd) { return WindowSpot(centre: centre) }
        guard let topLeft = point(forKey: Key.windowTopLeft + avd) else { return nil }
        let spot = WindowSpot(topLeft: topLeft, size: fullSize)
        setWindowSpot(spot, for: avd)
        return spot
    }

    func setWindowSpot(_ spot: WindowSpot, for avd: String) {
        defaults.set([Double(spot.centre.x), Double(spot.centre.y)], forKey: Key.windowCentre + avd)
        defaults.removeObject(forKey: Key.windowTopLeft + avd)
    }

    /// Whether an AVD's window has been put somewhere before.
    func hasWindowSpot(for avd: String) -> Bool {
        point(forKey: Key.windowCentre + avd) != nil || point(forKey: Key.windowTopLeft + avd) != nil
    }

    private func point(forKey key: String) -> CGPoint? {
        guard let values = defaults.array(forKey: key) as? [Double], values.count == 2 else { return nil }
        return CGPoint(x: values[0], y: values[1])
    }

    /// The links opened on an AVD lately, newest first.
    func recentLinks(for avd: String) -> RecentLinks {
        RecentLinks(defaults.stringArray(forKey: Key.recentLinks + avd) ?? [])
    }

    func addRecentLink(_ link: String, for avd: String) {
        var recent = recentLinks(for: avd)
        recent.add(link)
        defaults.set(recent.links, forKey: Key.recentLinks + avd)
    }

    /// The custom location set for an AVD (Location ▸ Custom…), or nil for None.
    func location(for avd: String) -> DeviceLocation? {
        guard let values = defaults.array(forKey: Key.location + avd) as? [Double], values.count == 2 else {
            return nil
        }
        return DeviceLocation(latitude: values[0], longitude: values[1])
    }

    func setLocation(_ location: DeviceLocation?, for avd: String) {
        defaults.set(location.map { [$0.latitude, $0.longitude] }, forKey: Key.location + avd)
    }

    /// The last recording Pane saved, offered first by Export Recording as GIF. Nil once the
    /// file is gone.
    var lastRecording: URL? {
        get {
            guard let path = defaults.string(forKey: Key.lastRecording),
                FileManager.default.fileExists(atPath: path)
            else { return nil }
            return URL(filePath: path)
        }
        set { defaults.set(newValue?.path(percentEncoded: false), forKey: Key.lastRecording) }
    }

    private enum Key {
        static let shareClipboard = "shareClipboard"
        static let includeDeviceFrame = "includeDeviceFrame"
        static let selectedAVD = "selectedAVD"
        static let startWithoutSound = "startWithoutSound"
        static let snapshotMode = "snapshotMode"
        static let captureDestination = "captureDestination"
        static let captureFolderPath = "captureFolderPath"
        static let sizeMode = "sizeMode."
        static let windowCentre = "windowCentre."
        /// Written by versions before the small window; read once, then removed.
        static let windowTopLeft = "windowTopLeft."
        static let liveScreenSize = "liveScreenSize."
        static let recentLinks = "recentLinks."
        static let location = "location."
        static let lastRecording = "lastRecording"
        static let takeoverSDK = "takeoverSDK"
    }
}
