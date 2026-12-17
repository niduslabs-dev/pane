/// How often and how long to retry a dropped connection: exponential backoff from `initialDelay`,
/// capped at `maxDelay`, for at most `maxAttempts` tries before the window shows can't-connect.
public struct ReconnectPolicy: Sendable, Equatable {
    public var maxAttempts: Int
    public var initialDelay: Duration
    public var maxDelay: Duration

    public init(maxAttempts: Int, initialDelay: Duration, maxDelay: Duration) {
        self.maxAttempts = maxAttempts
        self.initialDelay = initialDelay
        self.maxDelay = maxDelay
    }

    /// The wait before try number `attempt` (1-based), or nil once the tries are used up.
    public func delay(beforeAttempt attempt: Int) -> Duration? {
        guard attempt >= 1, attempt <= maxAttempts else { return nil }
        var delay = initialDelay
        for _ in 1..<attempt {
            delay = delay * 2
            if delay >= maxDelay { return maxDelay }
        }
        return min(delay, maxDelay)
    }

    /// What to do when a connection fails.
    public enum Step: Sendable, Equatable {
        case retry(after: Duration)
        /// Show can't-connect.
        case giveUp
        /// It has no registration and doesn't answer, most likely because it is on its way out:
        /// show Start.
        case letGo
    }

    /// Failed reconnects in a row after which an emulator without a registration is let go.
    static let triesWithoutRegistration = 2

    /// The step after a failure. `failedReconnects` counts the reconnects that failed since the
    /// connection last worked, so 0 is the drop itself.
    public func step(failedReconnects: Int, isRegistered: Bool) -> Step {
        if !isRegistered, failedReconnects >= Self.triesWithoutRegistration { return .letGo }
        return delay(beforeAttempt: failedReconnects + 1).map(Step.retry(after:)) ?? .giveUp
    }
}
