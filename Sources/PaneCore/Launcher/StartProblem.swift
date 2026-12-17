/// Why a Start didn't work, for the line under the button.
public enum StartProblem: Sendable, Equatable {
    case failed(String)
    /// Its emulator already runs, but Pane has no port and token to reach it with.
    case alreadyRunning(EmulatorProcess)

    public var sentence: String {
        switch self {
        case .failed(let sentence): sentence
        case .alreadyRunning: "It's already running, but Pane can't connect to it."
        }
    }

    /// The process that has to go before Start can work.
    public var occupant: EmulatorProcess? {
        if case .alreadyRunning(let process) = self { process } else { nil }
    }
}
