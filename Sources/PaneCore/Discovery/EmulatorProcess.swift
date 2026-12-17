import Darwin
import Dispatch

/// One process, told apart from a later one that was given the same PID by when it started.
public struct EmulatorProcess: Sendable, Hashable {
    public let pid: Int32
    let startSeconds: Int
    let startMicroseconds: Int32

    init(pid: Int32, startSeconds: Int, startMicroseconds: Int32) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }

    /// The process that has this PID now. Nil when there is none, or when it has exited and
    /// only waits for its parent to collect it.
    public init?(pid: Int32) {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0,
            Int32(info.kp_proc.p_stat) != SZOMB
        else { return nil }
        let start = info.kp_proc.p_starttime
        self.init(pid: pid, startSeconds: start.tv_sec, startMicroseconds: start.tv_usec)
    }
}

/// Calls back once, on the main queue, when a process exits, or straight away when it already has.
public final class ProcessExitWatcher: Sendable {
    public let process: EmulatorProcess
    private let source: any DispatchSourceProcess

    public init(process: EmulatorProcess, onExit: @escaping @MainActor @Sendable () -> Void) {
        self.process = process
        source = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [source] in
            source.cancel()
            MainActor.assumeIsolated { onExit() }
        }
        source.resume()
    }

    deinit { source.cancel() }
}
