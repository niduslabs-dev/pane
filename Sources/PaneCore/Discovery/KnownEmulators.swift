/// The emulators running now: the registered ones, and those Pane has connected to whose
/// registration file has gone while their process still runs (a cleanup tool cleared the caches).
public struct EmulatorList: Sendable, Equatable {
    /// With a registration file.
    public var registered: [RunningEmulator]
    /// Without one, known from when Pane connected, and answering when last asked.
    public var unregistered: [RunningEmulator]

    public init(registered: [RunningEmulator] = [], unregistered: [RunningEmulator] = []) {
        self.registered = registered
        self.unregistered = unregistered
    }

    /// The registered ones first, so an AVD's new emulator is found before one that is exiting.
    public var all: [RunningEmulator] { registered + unregistered }
    public var avdNames: [String] { all.map(\.avdName) }

    public func first(named avdName: String) -> RunningEmulator? { all.first { $0.avdName == avdName } }
    public func first(pid: Int32) -> RunningEmulator? { all.first { $0.pid == pid } }

    public func isRegistered(pid: Int32) -> Bool { registered.contains { $0.pid == pid } }

    /// The emulator a window that shows none attaches to by itself: the wanted AVD's, else any
    /// free one. An emulator that is exiting deletes its file first, so one without a file is
    /// only taken when it is the AVD the window shows, and never while the window waits for a start.
    public func toAttach(
        wanted: String?, isStarting: Bool, isFree: (RunningEmulator) -> Bool
    ) -> RunningEmulator? {
        let free = registered.filter(isFree)
        if let match = free.first(where: { $0.avdName == wanted }) { return match }
        if isStarting { return nil }
        return unregistered.first { $0.avdName == wanted && isFree($0) } ?? free.first
    }
}

/// Remembers each emulator Pane has connected to until its process ends. The process says
/// whether an emulator runs; its registration file only says how to reach it.
public struct KnownEmulators: Sendable {
    private struct Entry: Sendable {
        var emulator: RunningEmulator
        var process: EmulatorProcess
        /// It stopped answering and has no registration file, so there is no way to reach it.
        var isSilent = false
    }

    private var entries: [Int32: Entry] = [:]
    /// Processes that said they exited, which the system may still list for a moment.
    private var exited: Set<EmulatorProcess> = []

    public init() {}

    /// Pane connects to `emulator`, which `process` runs.
    public mutating func connected(_ emulator: RunningEmulator, process: EmulatorProcess) {
        entries[emulator.pid] = Entry(emulator: emulator, process: process)
    }

    public mutating func exited(_ process: EmulatorProcess) {
        exited.insert(process)
        if entries[process.pid]?.process == process { entries[process.pid] = nil }
    }

    /// It has no file and several tries to reach it failed: it isn't listed again until it
    /// registers or `answered`.
    public mutating func stoppedAnswering(pid: Int32) { entries[pid]?.isSilent = true }

    public mutating func answered(pid: Int32) { entries[pid]?.isSilent = false }

    /// The emulator with this PID while it runs without answering, to try again.
    public func silent(
        pid: Int32, process: (Int32) -> EmulatorProcess? = EmulatorProcess.init(pid:)
    ) -> RunningEmulator? {
        guard let entry = entries[pid], entry.isSilent, process(pid) == entry.process else { return nil }
        return entry.emulator
    }

    /// What runs now, given the registration files' emulators. A file's port and token replace
    /// the remembered ones; a remembered emulator whose process has ended, or whose PID another
    /// process has now, is forgotten.
    public mutating func running(
        registered: [RunningEmulator], process: (Int32) -> EmulatorProcess? = EmulatorProcess.init(pid:)
    ) -> EmulatorList {
        let registered = registered.filter { emulator in
            process(emulator.pid).map { !exited.contains($0) } ?? false
        }
        entries = entries.filter { process($0.key) == $0.value.process && !exited.contains($0.value.process) }
        for emulator in registered {
            entries[emulator.pid]?.emulator = emulator
            entries[emulator.pid]?.isSilent = false
        }
        let pids = Set(registered.map(\.pid))
        let unregistered = entries.values.filter { !$0.isSilent }.map(\.emulator).filter { !pids.contains($0.pid) }
            .sorted { $0.pid < $1.pid }
        return EmulatorList(registered: registered, unregistered: unregistered)
    }
}
