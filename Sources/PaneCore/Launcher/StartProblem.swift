/// Why a Start didn't work, for the line under the button.
public enum StartProblem: Sendable, Equatable {
    case failed(String)
    /// `avdName` already runs as `process`, but Pane has no port and token to reach it with.
    case alreadyRunning(avdName: String, process: EmulatorProcess)

    public var sentence: String {
        switch self {
        case .failed(let sentence): sentence
        case .alreadyRunning: "It's already running, but Pane can't connect to it."
        }
    }

    /// The emulator that has to go before Start can work.
    public var occupant: (avdName: String, process: EmulatorProcess)? {
        if case .alreadyRunning(let avdName, let process) = self { (avdName, process) } else { nil }
    }
}
