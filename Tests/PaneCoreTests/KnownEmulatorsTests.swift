import Darwin
import Foundation
import Testing

@testable import PaneCore

@Suite struct KnownEmulatorsTests {
    private func emulator(_ pid: Int32, _ name: String, port: Int = 8554, token: String = "t") -> RunningEmulator {
        RunningEmulator(pid: pid, grpcPort: port, token: GRPCToken(token), avdName: name)
    }

    private func process(_ pid: Int32, start: Int = 100) -> EmulatorProcess {
        EmulatorProcess(pid: pid, startSeconds: start, startMicroseconds: 0)
    }

    @Test func aMissingFileDropsNothingWhileTheProcessRuns() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        let list = known.running(registered: []) { self.process($0) }
        #expect(list == EmulatorList(unregistered: [emulator(1, "a")]))
        #expect(list.first(pid: 1) == emulator(1, "a"))
        #expect(list.first(named: "a") == emulator(1, "a"))
    }

    @Test func anEndedProcessIsGoneForGood() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        #expect(known.running(registered: []) { _ in nil }.all.isEmpty)
        #expect(known.running(registered: []) { self.process($0) }.all.isEmpty)
    }

    @Test func aReusedPIDIsNotTheEmulator() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        #expect(known.running(registered: []) { self.process($0, start: 200) }.all.isEmpty)
    }

    @Test func anExitCountsBeforeTheSystemStopsListingIt() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        known.exited(process(1))
        #expect(known.running(registered: [emulator(1, "a")]) { self.process($0) }.all.isEmpty)
        // A new emulator with the same PID is another process.
        let next = known.running(registered: [emulator(1, "b")]) { self.process($0, start: 200) }
        #expect(next.registered == [emulator(1, "b")])
    }

    @Test func aFreshFileReplacesTheRememberedPortAndToken() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        let fresh = emulator(1, "a", port: 9000, token: "new")
        #expect(known.running(registered: [fresh]) { self.process($0) } == EmulatorList(registered: [fresh]))
        #expect(known.running(registered: []) { self.process($0) }.all == [fresh])
    }

    @Test func anEmulatorPaneNeverConnectedToNeedsItsFile() {
        var known = KnownEmulators()
        #expect(known.running(registered: [emulator(2, "b")]) { self.process($0) }.avdNames == ["b"])
        #expect(known.running(registered: []) { self.process($0) }.all.isEmpty)
    }

    @Test func aSilentOneIsNotListedUntilItAnswersOrRegisters() {
        var known = KnownEmulators()
        known.connected(emulator(1, "a"), process: process(1))
        known.stoppedAnswering(pid: 1)
        #expect(known.running(registered: []) { self.process($0) }.all.isEmpty)
        #expect(known.silent(pid: 1) { self.process($0) } == emulator(1, "a"))
        #expect(known.silent(pid: 1) { _ in nil } == nil)

        known.answered(pid: 1)
        #expect(known.running(registered: []) { self.process($0) }.avdNames == ["a"])
        #expect(known.silent(pid: 1) { self.process($0) } == nil)

        known.stoppedAnswering(pid: 1)
        #expect(known.running(registered: [emulator(1, "a")]) { self.process($0) }.isRegistered(pid: 1))
        #expect(known.running(registered: []) { self.process($0) }.avdNames == ["a"])
    }

    @Test func aRegisteredEmulatorComesBeforeAnUnregisteredOneOfTheSameAVD() {
        let list = EmulatorList(registered: [emulator(9, "a")], unregistered: [emulator(1, "a")])
        #expect(list.first(named: "a")?.pid == 9)
        #expect(list.first(pid: 1)?.pid == 1)
    }

    @Test func aWindowAttachesToTheWantedEmulatorElseAnyRegisteredOne() {
        let list = EmulatorList(registered: [emulator(1, "a"), emulator(2, "b")], unregistered: [emulator(3, "c")])
        func pick(_ wanted: String?, isStarting: Bool = false, busy: Set<String> = []) -> Int32? {
            list.toAttach(wanted: wanted, isStarting: isStarting) { !busy.contains($0.avdName) }?.pid
        }
        #expect(pick("b") == 2)
        #expect(pick("c") == 3)
        #expect(pick("c", busy: ["c"]) == 1)
        #expect(pick(nil) == 1)
        #expect(pick("b", isStarting: true) == 2)
        #expect(pick("c", isStarting: true) == nil)
        #expect(pick("z", isStarting: true) == nil)
    }

    @Test func anUnregisteredEmulatorIsNeverPickedForAnotherAVD() {
        let list = EmulatorList(unregistered: [emulator(3, "c")])
        #expect(list.toAttach(wanted: "a", isStarting: false) { _ in true } == nil)
        #expect(list.toAttach(wanted: nil, isStarting: false) { _ in true } == nil)
    }
}

/// Real processes: short-lived `sleep`s of this test's own.
@Suite struct EmulatorProcessTests {
    private func spawn(_ seconds: String) throws -> pid_t {
        var pid: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup(seconds), nil]
        defer { for argument in arguments { free(argument) } }
        try #require(posix_spawn(&pid, "/bin/sleep", nil, nil, &arguments, nil) == 0)
        return pid
    }

    @Test func aProcessKeepsItsIdentityAndAnExitedOneHasNone() async throws {
        #expect(EmulatorProcess(pid: 0) == nil)
        let own = try #require(EmulatorProcess(pid: getpid()))
        #expect(own == EmulatorProcess(pid: getpid()))

        // Not collected by `waitpid` yet, so the PID still answers signal 0.
        let pid = try spawn("0")
        for _ in 0..<200 where EmulatorProcess(pid: pid) != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(EmulatorDiscovery.processIsAlive(pid))
        #expect(EmulatorProcess(pid: pid) == nil)
        var status: Int32 = 0
        waitpid(pid, &status, 0)
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func anExitIsReported() async throws {
        let pid = try spawn("30")
        let process = try #require(EmulatorProcess(pid: pid))
        var watcher: ProcessExitWatcher?
        await withCheckedContinuation { continuation in
            watcher = ProcessExitWatcher(process: process) { continuation.resume() }
            kill(pid, SIGKILL)
        }
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        // One that had already exited is reported too.
        await withCheckedContinuation { continuation in
            watcher = ProcessExitWatcher(process: process) { continuation.resume() }
        }
        _ = watcher
    }
}

/// The watcher against a real folder that is deleted, moved and made again.
@Suite struct RegistrationWatcherTests {
    private final class Changes: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        func take() -> Int {
            lock.withLock {
                defer { count = 0 }
                return count
            }
        }
        func next() async -> Bool {
            for _ in 0..<300 {
                if take() > 0 { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return false
        }
        /// Lets late events arrive, so the next one counted is new.
        func settle() async {
            repeat { try? await Task.sleep(for: .milliseconds(150)) } while take() > 0
        }
    }

    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appending(path: "pane-watcher-\(UUID().uuidString)")
    private var folder: URL { root.appending(path: "Caches/avd/running", directoryHint: .isDirectory) }

    private func write(_ name: String) throws {
        try Data().write(to: folder.appending(path: name))
    }

    private func makeFolder() throws { try files.createDirectory(at: folder, withIntermediateDirectories: true) }

    @Test func noticesFilesAfterTheFolderIsDeletedAndMadeAgain() async throws {
        defer { try? files.removeItem(at: root) }
        try makeFolder()
        let changes = Changes()
        let watcher = RegistrationWatcher(directory: folder) { changes.add() }
        watcher.start()
        await changes.settle()
        try write("pid_1.ini")
        #expect(await changes.next())
        for _ in 0..<2 {
            try files.removeItem(at: root.appending(path: "Caches"))
            #expect(await changes.next())
            await changes.settle()
            try makeFolder()
            #expect(await changes.next())
            await changes.settle()
            try write("pid_2.ini")
            #expect(await changes.next())
        }
        watcher.stop()
        await changes.settle()
        try write("pid_3.ini")
        try await Task.sleep(for: .milliseconds(200))
        #expect(changes.take() == 0)
    }

    /// Its file is made first and filled later, which the folder doesn't say.
    @Test(arguments: [true, false]) func noticesARegistrationWrittenAfterItsFile(isThereAtStart: Bool) async throws {
        defer { try? files.removeItem(at: root) }
        try makeFolder()
        let name = "pid_\(getpid()).ini"
        let changes = Changes()
        if isThereAtStart { try write(name) }
        let watcher = RegistrationWatcher(directory: folder) { changes.add() }
        watcher.start()
        if !isThereAtStart { try write(name) }
        #expect(await changes.next())
        #expect(EmulatorDiscovery.hasUnfinishedRegistration(in: folder))
        let file = try FileHandle(forWritingTo: folder.appending(path: name))
        try file.write(contentsOf: Data("grpc.port=8554\ngrpc.token=t\navd.name=a\n".utf8))
        try file.close()
        _ = changes.take()
        #expect(await changes.next())
        #expect(!EmulatorDiscovery.hasUnfinishedRegistration(in: folder))
        // Then it is left alone.
        await changes.settle()
        try await Task.sleep(for: .seconds(1))
        #expect(changes.take() == 0)
        watcher.stop()
    }

    @Test func noticesAFolderThatWasNeverThere() async throws {
        defer { try? files.removeItem(at: root) }
        let changes = Changes()
        let watcher = RegistrationWatcher(directory: folder) { changes.add() }
        watcher.start()
        await changes.settle()
        try makeFolder()
        try write("pid_1.ini")
        #expect(await changes.next())
        await changes.settle()
        try write("pid_2.ini")
        #expect(await changes.next())
        watcher.stop()
    }

    @Test func noticesAFolderAboveBeingMovedAway() async throws {
        defer { try? files.removeItem(at: root) }
        try makeFolder()
        let changes = Changes()
        let watcher = RegistrationWatcher(directory: folder) { changes.add() }
        watcher.start()
        await changes.settle()
        try files.moveItem(at: root.appending(path: "Caches"), to: root.appending(path: "Trash"))
        #expect(await changes.next())
        try makeFolder()
        #expect(await changes.next())
        await changes.settle()
        try write("pid_1.ini")
        #expect(await changes.next())
        watcher.stop()
    }
}
