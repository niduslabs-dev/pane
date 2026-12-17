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

    /// Whether this very process still runs, not just one with its PID.
    public var isRunning: Bool { EmulatorProcess(pid: pid) == self }

    /// The TCP ports it listens on.
    public var listeningPorts: Set<Int> {
        let entrySize = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / entrySize)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * entrySize))
        guard filled > 0 else { return [] }
        var ports: Set<Int> = []
        for file in files.prefix(Int(filled) / entrySize) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.stride)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                info.psi.soi_kind == SOCKINFO_TCP, info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN
            else { continue }
            let port = UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)
            ports.insert(Int(UInt16(bigEndian: port)))
        }
        return ports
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
