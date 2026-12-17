/// The window's two sizes: small while nothing runs, the device's own once Android is up.
public enum WindowSize: Sendable, Equatable {
    /// The fixed stopped window: the device's picture, its name and Start.
    case small
    /// The drawn device with its title and toolbar, at the size the user chose.
    case full
}

/// Decides when the window changes size (board 30b).
///
/// It shrinks only when nothing is running: a shutdown has begun, or the emulator has gone. It
/// grows only when Android is live, or when Pane has to show its can't-connect card. Everything
/// in between (starting, connecting, booting, reconnecting, restarting) keeps the size it has.
public struct WindowSizeRule: Sendable, Equatable {
    public enum Activity: Sendable, Equatable {
        /// Nothing running.
        case stopped
        /// A shutdown has begun; the emulator may still be saving.
        case stopping
        /// Starting, connecting, booting, reconnecting or restarting.
        case comingUp
        case live
        /// A running emulator that can't be reached.
        case failed
    }

    public private(set) var size: WindowSize

    /// The size a window opens at: full when there is an emulator to show, small when not.
    public init(isRunning: Bool) { size = isRunning ? .full : .small }

    /// Takes the window's latest activity. True when the size changed.
    @discardableResult
    public mutating func update(_ activity: Activity) -> Bool {
        let before = size
        switch activity {
        case .stopped, .stopping: size = .small
        case .live, .failed: size = .full
        case .comingUp: break
        }
        return size != before
    }
}
