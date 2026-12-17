import Darwin
import Foundation
import Testing

@testable import PaneCore

/// Start on an AVD whose emulator already runs (board 31): finding it, waiting for it, stopping it.
@Suite struct AlreadyRunningTests {
    private let files = FileManager.default
    private let folder = FileManager.default.temporaryDirectory.appending(path: "pane-occupant-\(UUID().uuidString)")

    /// A stand-in whose arguments look like an emulator's: a shell that waits.
    private func standIn(avd: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = ["-c", "sleep 30 & trap 'kill $!' TERM; wait", "sh", "-avd", avd, "-no-window"]
        try process.run()
        return process
    }

    private func writeLock(_ text: String) throws {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: AvdOccupant.lockFileName))
    }

    @Test(arguments: [
        ("39003\0", Int32(39003)), ("39003 ", 39003), ("39003\n", 39003), ("39003\0\0\n", 39003), ("39003", 39003),
        ("\0", nil), ("39\u{0}003", nil), ("", nil), (" ", nil), ("abc", nil),
        ("0", nil), ("1", nil), ("-5", nil), ("12 34", nil), ("99999999999", nil),
    ])
    func theLockHoldsOnePID(text: String, pid: Int32?) {
        #expect(AvdOccupant.pid(fromLock: text) == pid)
    }

    @Test func onlyTheEngineIsAnEmulator() {
        #expect(AvdOccupant.isEmulatorExecutable("qemu-system-aarch64-headless"))
        #expect(AvdOccupant.isEmulatorExecutable("qemu-system-x86_64"))
        for other in ["node", "emulator-check", "qemu-img", "Pane", ""] {
            #expect(!AvdOccupant.isEmulatorExecutable(other))
        }
    }

    @Test func theArgumentsNameTheAVD() {
        #expect(AvdOccupant.names(["qemu", "-avd", "a", "-no-window"], avd: "a"))
        #expect(AvdOccupant.names(["qemu", "-no-window", "@a"], avd: "a"))
        #expect(!AvdOccupant.names(["qemu", "-avd", "ab"], avd: "a"))
        #expect(!AvdOccupant.names(["qemu", "-avd"], avd: "a"))
        #expect(!AvdOccupant.names(["qemu", "a"], avd: "a"))
        #expect(!AvdOccupant.names(["qemu", "-avd", "b", "-qemu", "-avd", "a"], avd: "a"))
        #expect(!AvdOccupant.names(["@a"], avd: "a"))
        #expect(!AvdOccupant.names([], avd: "a"))
    }

    @Test func readsTheKernelsArgumentLayout() {
        var bytes = withUnsafeBytes(of: Int32(3)) { Array($0) }
        bytes += Array("/bin/x\0\0\0\0x\0-avd\0a\0SECRET=1\0".utf8)
        #expect(AvdOccupant.arguments(fromProcessArguments: bytes[...]) == ["x", "-avd", "a"])
        #expect(AvdOccupant.arguments(fromProcessArguments: bytes.prefix(3)) == nil)
        #expect(AvdOccupant.arguments(fromProcessArguments: bytes.prefix(14)) == nil)
    }

    @Test func findsALiveEmulatorOfThisAVDOnly() throws {
        defer { try? files.removeItem(at: folder) }
        let process = try standIn(avd: "pane_test_avd")
        defer { process.terminate() }
        let pid = process.processIdentifier
        func find(_ avd: String, isEmulator: Bool = true) -> Int32? {
            AvdOccupant.find(avdName: avd, directory: folder, isEmulator: { _ in isEmulator })?.pid
        }
        #expect(find("pane_test_avd") == nil)
        try writeLock("\(pid)\0")
        #expect(find("pane_test_avd") == pid)
        #expect(find("another_avd") == nil)
        #expect(find("pane_test_avd", isEmulator: false) == nil)
        #expect(AvdOccupant.find(avdName: "pane_test_avd", directory: folder) == nil)
        // The lock outlives a crash.
        process.terminate()
        process.waitUntilExit()
        #expect(find("pane_test_avd") == nil)
    }

    @Test func waitsForOneThatIsClosingAndGivesUpOnOneThatStays() async {
        let process = EmulatorProcess(pid: 7, startSeconds: 1, startMicroseconds: 0)
        var looks = 0
        let gone = await AvdOccupant.wait(upTo: .seconds(5), pollInterval: .milliseconds(5)) {
            looks += 1
            return looks < 4 ? process : nil
        }
        #expect(gone == nil)
        #expect(looks == 4)
        let stays = await AvdOccupant.wait(upTo: .milliseconds(40), pollInterval: .milliseconds(5)) { process }
        #expect(stays == process)
        var checks = 0
        let free = await AvdOccupant.wait(upTo: .seconds(5), pollInterval: .seconds(5)) {
            checks += 1
            return nil
        }
        #expect(free == nil)
        #expect(checks == 1)
    }

    @Test func onlyARunningEmulatorTakesStartsPlace() {
        let process = EmulatorProcess(pid: 7, startSeconds: 1, startMicroseconds: 0)
        let blocked = StartProblem.alreadyRunning(avdName: "a", process: process)
        #expect(blocked.occupant?.process == process)
        #expect(blocked.occupant?.avdName == "a")
        #expect(blocked.sentence == "It's already running, but Pane can't connect to it.")
        #expect(StartProblem.failed("No.").occupant == nil)
        #expect(StartProblem.failed("No.").sentence == "No.")
    }

    @Test func neverSignalsAPIDThatIsAnotherProcessNow() async throws {
        let process = try standIn(avd: "pane_test_avd")
        defer { process.terminate() }
        let stopped = await EmulatorLauncher.stop(
            pid: process.processIdentifier, gracePeriod: .milliseconds(50), killWait: .milliseconds(50),
            pollInterval: .milliseconds(5), isAlive: { _ in false })
        #expect(stopped)
        try await Task.sleep(for: .milliseconds(100))
        #expect(process.isRunning)
    }

    @Test func readsAdbsEmulators() {
        let output =
            "List of devices attached\nemulator-5556\tdevice\nR3CX10\tdevice\nemulator-5558\toffline\nemulator-x\tdevice\n"
        #expect(Adb.emulatorSerials(fromDevices: output) == ["emulator-5556", "emulator-5558"])
        #expect(Adb.avdName(fromConsole: "my_avd\r\nOK\r\n") == "my_avd")
        #expect(Adb.avdName(fromConsole: "KO: unknown command\n") == nil)
        #expect(Adb.avdName(fromConsole: "error: no emulators found\n") == nil)
        #expect(Adb.avdName(fromConsole: "") == nil)
    }

    /// A process that listens on a free port, as an emulator does on its console port.
    private func listener() throws -> (process: Process, port: Int) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = [
            "-MIO::Socket::INET", "-e",
            "$|=1; $s=IO::Socket::INET->new(Listen=>1,LocalAddr=>'127.0.0.1') or die; print $s->sockport,\"\\n\"; sleep 30",
        ]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        return (process, try #require(Int(text.trimmingCharacters(in: .whitespacesAndNewlines))))
    }

    @Test func asksOnlyTheConsoleThatProcessListensOn() async throws {
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let (own, port) = try listener()
        let (other, otherPort) = try listener()
        defer {
            own.terminate()
            other.terminate()
        }
        let process = try #require(EmulatorProcess(pid: own.processIdentifier))
        #expect(process.listeningPorts == [port])

        // adb lists both, and both say they run the same AVD.
        func console(answering name: String, listed: [Int]) async throws -> String? {
            let script = folder.appending(path: "adb")
            let devices = listed.map { "emulator-\($0)\\tdevice\\n" }.joined()
            try Data(
                """
                #!/bin/sh
                [ "$1" = devices ] && printf 'List of devices attached\\n\(devices)' && exit 0
                printf '\(name)\\r\\nOK\\r\\n'

                """.utf8
            ).write(to: script)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            return await Adb.console(of: process, avdName: "a", executable: script, timeout: .seconds(5))?.serial
        }
        #expect(try await console(answering: "a", listed: [otherPort, port]) == "emulator-\(port)")
        #expect(try await console(answering: "a", listed: [otherPort]) == nil)
        #expect(try await console(answering: "b", listed: [port]) == nil)
        #expect(try await console(answering: "a", listed: []) == nil)
    }

    @Test(arguments: [(false, 0.0...1.0), (true, 0.5...3.0)])
    func waitsForAQuitOnlyWhenOneWasAsked(asked: Bool, seconds: ClosedRange<Double>) async throws {
        let process = try standIn(avd: "pane_test_avd")
        let took = await ContinuousClock().measure {
            _ = await EmulatorLauncher.stop(
                pid: process.processIdentifier, gracePeriod: .milliseconds(500), killWait: .seconds(1),
                pollInterval: .milliseconds(10), askToQuit: { asked })
        }
        #expect(seconds.contains(took / .seconds(1)))
        process.terminate()
    }
}
