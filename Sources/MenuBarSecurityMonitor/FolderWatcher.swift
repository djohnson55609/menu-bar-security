import CoreServices
import Foundation

/// Calls `onChange` when any file in the folders is created, edited, renamed or
/// deleted. A folder that does not exist yet is noticed when it appears.
final class FolderWatcher {

    private let paths: [String]
    private let latency: TimeInterval
    /// Given the files the events named, under the paths as you gave them.
    private let onChange: ([String]) -> Void
    private var resolved: [String] = []
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "folder-watcher")

    init(paths: [String], latency: TimeInterval = 2, onChange: @escaping ([String]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.onChange = onChange
    }

    /// Events are matched against real paths: through a symlink, edits are missed.
    static func realPath(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        // Not there yet: resolve the nearest parent that is.
        let parent = (path as NSString).deletingLastPathComponent
        guard parent != path, !parent.isEmpty else { return path }
        return (realPath(parent) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    deinit { stop() }

    func start() -> Bool {
        resolved = paths.map(Self.realPath)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let names = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            watcher.onChange(names.map(watcher.asGiven))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
                                             | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(nil, callback, &context, resolved as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               latency, flags) else { return false }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    /// Starts again if a watched folder now leads somewhere else.
    func refresh() -> Bool {
        if stream != nil && paths.map(Self.realPath) == resolved { return true }
        stop()
        return start()
    }

    private func asGiven(_ path: String) -> String {
        for (real, given) in zip(resolved, paths) where path.hasPrefix(real + "/") {
            return given + path.dropFirst(real.count)
        }
        return path
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        queue.sync {}  // let a callback that is running finish with `self`
    }
}
