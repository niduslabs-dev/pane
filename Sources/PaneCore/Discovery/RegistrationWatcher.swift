import Darwin
import Foundation

/// Calls back whenever an entry is added to, removed from or renamed in the registration
/// folder, so the window notices an emulator starting or stopping without polling.
///
/// The folder may be missing (no emulator has run yet), and may be deleted, moved away and made
/// again while Pane runs. So kqueue vnode sources sit on the folder and on each folder above it:
/// while it is missing, the deepest one that exists says when the next is made.
///
/// The folder says when a file is made, not when its text is written, so while a live process's
/// file can't be read it calls back again a few times.
public final class RegistrationWatcher: @unchecked Sendable {
    // Unchecked: `links`, `isRunning` and `retry` are only touched from `queue`.
    private let directory: URL
    private let queue = DispatchQueue(label: "dev.niduslabs.pane.registration-watcher")
    private var links: [Link] = []
    private var isRunning = false
    private let onChange: @Sendable () -> Void
    private var retry: DispatchWorkItem?
    /// When to look again at a file that isn't written yet, each counted from the look before.
    private static let retryDelays = [50, 100, 200, 400, 800, 1600].map(DispatchTimeInterval.milliseconds)

    /// One watched folder: its path, which folder was there when it was opened, and its source.
    private struct Link {
        var path: String
        var file: FileID
        var source: any DispatchSourceFileSystemObject
    }

    private struct FileID: Equatable {
        var device: dev_t
        var inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            self.init(info)
        }
    }

    public init(directory: URL = EmulatorDiscovery.registrationDirectory(), onChange: @escaping @Sendable () -> Void) {
        self.directory = directory
        self.onChange = onChange
    }

    deinit {
        for link in links { link.source.cancel() }
    }

    public func start() {
        queue.sync {
            guard !isRunning else { return }
            isRunning = true
            watchPath()
            if EmulatorDiscovery.hasUnfinishedRegistration(in: directory) { lookAgain(after: Self.retryDelays[...]) }
        }
    }

    public func stop() {
        queue.sync {
            isRunning = false
            retry?.cancel()
            cancelLinks()
        }
    }

    private func cancelLinks() {
        for link in links { link.source.cancel() }
        links = []
    }

    /// The registration folder's path and each one above it, from the top down.
    private var paths: [String] {
        var url = directory.standardizedFileURL
        var paths: [String] = []
        while url.path != "/" {
            paths.insert(url.path, at: 0)
            url.deleteLastPathComponent()
        }
        return paths
    }

    /// Watches every folder on the path that exists, down to the first one missing.
    private func watchPath() {
        cancelLinks()
        var opened: [(path: String, descriptor: Int32, file: FileID)] = []
        for path in paths {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { break }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else {
                close(descriptor)
                break
            }
            opened.append((path, descriptor, FileID(info)))
        }
        for (index, folder) in opened.enumerated() {
            // Only the deepest folder's contents matter: the registration files, or the next
            // folder being made. The ones above only say when they are deleted or moved.
            let events: DispatchSource.FileSystemEvent =
                index == opened.count - 1 ? [.write, .delete, .rename] : [.delete, .rename]
            let (path, descriptor) = (folder.path, folder.descriptor)
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: events, queue: queue)
            source.setEventHandler { [weak self] in self?.changed(at: path) }
            // Catches what happened between opening the folder and watching it.
            source.setRegistrationHandler { [weak self] in self?.rewatchIfMoved() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            links.append(Link(path: path, file: folder.file, source: source))
        }
    }

    private func changed(at path: String) {
        guard isRunning else { return }
        if !rewatchIfMoved(), path == paths.last { report() }
    }

    /// Watches the path again when a folder on it was made, deleted or replaced. The
    /// registration folder may have changed with it, so that counts as a change.
    @discardableResult
    private func rewatchIfMoved() -> Bool {
        guard isRunning else { return false }
        let isCurrent =
            links.allSatisfy { FileID(path: $0.path) == $0.file }
            && (links.count == paths.count || !Self.canOpen(paths[links.count]))
        guard !isCurrent else { return false }
        watchPath()
        report()
        return true
    }

    /// Calls back now, and again while a file isn't written yet. The look comes first, so a
    /// file it finds whole is whole for the callback too.
    private func report(retryDelays: ArraySlice<DispatchTimeInterval> = retryDelays[...]) {
        let isUnfinished = EmulatorDiscovery.hasUnfinishedRegistration(in: directory)
        onChange()
        retry?.cancel()
        if isUnfinished { lookAgain(after: retryDelays) }
    }

    private func lookAgain(after delays: ArraySlice<DispatchTimeInterval>) {
        guard let delay = delays.first else { return }
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.report(retryDelays: delays.dropFirst())
        }
        self.retry = retry
        queue.asyncAfter(deadline: .now() + delay, execute: retry)
    }

    private static func canOpen(_ path: String) -> Bool {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }
}
