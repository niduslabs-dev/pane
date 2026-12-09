/// What an emulator does with its snapshot, for the emulators Pane starts.
public enum SnapshotMode: String, Sendable, CaseIterable {
    /// Whatever the AVD says (quickboot: loads the last snapshot, saves one on exit).
    case avdDefault
    /// Always a cold boot, and nothing saved.
    case coldBoot
    /// Loads the AVD's snapshot but doesn't save a new one on exit.
    case dontSave

    /// The emulator's arguments for this mode.
    public var arguments: [String] {
        switch self {
        case .avdDefault: []
        case .coldBoot: ["-no-snapshot"]
        case .dontSave: ["-no-snapshot-save"]
        }
    }
}
