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
        ("39003 ", Int32(39003)), ("39003\n", 39003), ("39003", 39003), ("", nil), (" ", nil), ("abc", nil),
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
        try writeLock("\(pid) ")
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
        #expect(StartProblem.alreadyRunning(process).occupant == process)
        #expect(StartProblem.alreadyRunning(process).sentence == "It's already running, but Pane can't connect to it.")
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

    @Test func picksTheOneEmulatorThatSaysItRunsTheAVD() async throws {
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "adb")
        try Data(
            """
            #!/bin/sh
            [ "$1" = devices ] && printf 'List of devices attached\\nemulator-1001\\tdevice\\nemulator-1003\\tdevice\\nemulator-1005\\tdevice\\n' && exit 0
            case $2 in emulator-1001) echo one ;; *) echo two ;; esac
            echo OK

            """.utf8
        ).write(to: script)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        func serial(_ avd: String) async -> String? {
            await Adb.running(avdName: avd, executable: script, timeout: .seconds(5))?.serial
        }
        #expect(await serial("one") == "emulator-1001")
        #expect(await serial("two") == nil)
        #expect(await serial("three") == nil)
    }
}
