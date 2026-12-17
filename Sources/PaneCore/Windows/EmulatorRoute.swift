/// What a window shows for an AVD it was just asked for: picked in a menu, or named by an
/// attach request.
public enum EmulatorRoute: Sendable, Equatable {
    /// A shutdown is still under way. Its emulator may still be registered, but it is on its
    /// way out, so the window waits for it to go instead of attaching.
    case stopping
    /// Running: attach.
    case connect
    /// Pane launched it and it hasn't registered yet: wait for it.
    case waitForLaunch
    /// Nothing running.
    case stopped

    public init(isShuttingDown: Bool, isRunning: Bool, isLaunched: Bool) {
        if isShuttingDown {
            self = .stopping
        } else if isRunning {
            self = .connect
        } else {
            self = isLaunched ? .waitForLaunch : .stopped
        }
    }
}

/// When each AVD's start was pressed, so a slow start is counted from the press even when the
/// window shows another emulator in between.
public struct StartPresses: Sendable {
    private var pressedAt: [String: ContinuousClock.Instant] = [:]

    public init() {}

    public mutating func pressed(_ avd: String, at now: ContinuousClock.Instant) { pressedAt[avd] = now }

    /// The start is over: Android is up, or it was stopped.
    public mutating func ended(_ avd: String) { pressedAt[avd] = nil }

    /// How long until this start counts as slow, zero once it does. Nil without a start under way.
    public func untilSlow(_ avd: String, after delay: Duration, at now: ContinuousClock.Instant) -> Duration? {
        pressedAt[avd].map { max(.zero, delay - ($0.duration(to: now))) }
    }
}
