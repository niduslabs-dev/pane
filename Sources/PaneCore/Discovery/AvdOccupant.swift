import Darwin
import Foundation

/// The emulator process that already runs an AVD, found without its registration file: the AVD's
/// folder holds a lock file with its PID.
public enum AvdOccupant {
    /// Every emulator keeps this beside the AVD's data. It can outlive a crash.
    public static let lockFileName = "hardware-qemu.ini.lock"

    /// The live emulator process running `avdName`, whose folder is `directory`, or nil.
    /// `isEmulator` decides by the executable's file name.
    public static func find(
        avdName: String, directory: URL, isEmulator: (String) -> Bool = isEmulatorExecutable
    ) -> EmulatorProcess? {
        guard let text = try? String(contentsOf: directory.appending(path: lockFileName), encoding: .utf8),
            let pid = pid(fromLock: text), let process = EmulatorProcess(pid: pid),
            let executable = executableName(of: pid), isEmulator(executable),
            let arguments = arguments(of: pid), names(arguments, avd: avdName)
        else { return nil }
        return process
    }

    /// Waits up to `limit` for the process `find` returns to go. Nil as soon as there is none.
    public static func wait(
        upTo limit: Duration, pollInterval: Duration, isolation: isolated (any Actor)? = #isolation,
        find: () -> EmulatorProcess?
    ) async -> EmulatorProcess? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: limit)
        while let process = find() {
            guard clock.now < deadline, !Task.isCancelled else { return process }
            try? await Task.sleep(for: pollInterval)
        }
        return nil
    }

    /// The lock file's PID. The emulator ends it with a zero byte ("39003\0").
    static func pid(fromLock text: String) -> Int32? {
        let padding = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        guard let pid = Int32(text.trimmingCharacters(in: padding)), pid > 1 else { return nil }
        return pid
    }

    /// The engine the `emulator` launcher turns into: `qemu-system-aarch64`, `…-headless` and so on.
    public static func isEmulatorExecutable(_ name: String) -> Bool { name.hasPrefix("qemu-system-") }

    /// Whether an emulator's arguments start `avd`: `-avd <name>` or `@<name>`. What follows
    /// `-qemu` is QEMU's own.
    static func names(_ arguments: [String], avd: String) -> Bool {
        let own = arguments.dropFirst().prefix { $0 != "-qemu" }
        if own.contains("@" + avd) { return true }
        return zip(own, own.dropFirst()).contains { $0 == "-avd" && $1 == avd }
    }

    private static func executableName(of pid: Int32) -> String? {
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        guard length > 0 else { return nil }
        return String(decoding: path.prefix(Int(length)), as: UTF8.self).split(separator: "/").last.map(String.init)
    }

    /// A process's arguments, its own name first. Never log them.
    static func arguments(of pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &bytes, &size, nil, 0) == 0 else { return nil }
        return arguments(fromProcessArguments: bytes.prefix(size))
    }

    /// The kernel's layout: the argument count, the executable's path, zeros, then each
    /// argument ended by a zero (and the environment, which is left out).
    static func arguments(fromProcessArguments bytes: ArraySlice<UInt8>) -> [String]? {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return nil }
        let count = bytes.prefix(countSize).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let rest = bytes.dropFirst(countSize).drop { $0 != 0 }.drop { $0 == 0 }
        guard count > 0 else { return nil }
        let arguments = rest.split(separator: 0, maxSplits: Int(count), omittingEmptySubsequences: false)
            .prefix(Int(count))
        guard arguments.count == Int(count) else { return nil }
        return arguments.map { String(decoding: $0, as: UTF8.self) }
    }
}
