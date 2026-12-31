import CoreServices
import Foundation
import os

/// What says that a folder has changed. Tests stand in their own.
public protocol FolderWatching: AnyObject, Sendable {
    func start()
    func stop()
    /// Returns once changes are being reported, or cannot be.
    func started() async
}

/// Reports changes to one folder's direct contents, using FSEvents.
///
/// Neither `start()` nor `stop()` touches the filesystem on the caller's thread.
public final class FolderWatcher: FolderWatching, @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        case contentsChanged
        /// The watched folder was removed or renamed, or was not there to begin with. Its coming
        /// back is reported as `contentsChanged`.
        case folderGone
    }

    private let folder: URL
    private let latency: TimeInterval
    private let handler: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "Explorer.FolderWatcher", qos: .utility)
    private let lock = NSLock()
    private var watch: Watch?

    /// Watches `folder` (non-recursive interest: events for the folder itself and its direct children).
    /// Coalesces: at most one callback per `latency`. Callback on an internal serial queue.
    public init(folder: URL, latency: TimeInterval = 0.3, handler: @escaping @Sendable (Event) -> Void) {
        self.folder = folder
        self.latency = latency
        self.handler = handler
    }

    deinit { stop() }

    /// Whether "scan below `flagged`" can mean that the listing of `folder` is out of date: it
    /// does for the folder, a direct child, or a folder above it, but not for anything deeper, of
    /// which a recursive stream on a large tree has plenty.
    static func rescanConcerns(_ flagged: String, folder: String) -> Bool {
        func trimmed(_ path: String) -> String {
            path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        let flagged = trimmed(flagged)
        let folder = trimmed(folder)
        return flagged == folder || (flagged as NSString).deletingLastPathComponent == folder
            || folder.hasPrefix(flagged == "/" ? flagged : flagged + "/")
    }

    public func start() {
        lock.withLock {
            guard watch == nil else { return }
            let watch = Watch(latency: latency, queue: queue, handler: handler)
            self.watch = watch
            queue.async { [folder] in watch.open(folder) }
        }
    }

    /// Stops further events. A handler already in flight may still run after this returns.
    public func stop() {
        lock.withLock {
            guard let watch else { return }
            self.watch = nil
            watch.isStopped.withLock { $0 = true }
            queue.async { watch.close() }
        }
    }

    /// Returns once the stream asked for by `start()` is running, or has failed to.
    public func started() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    /// `started()`, blocking. For tests.
    func waitUntilStarted() {
        queue.sync {}
    }
}

/// One run of the stream. The stream retains it, not the `FolderWatcher`, which can therefore
/// be released while running. Everything but `isStopped` is confined to `queue`.
private final class Watch: @unchecked Sendable {
    let isStopped = OSAllocatedUnfairLock(initialState: false)
    private let latency: TimeInterval
    private let queue: DispatchQueue
    private let handler: @Sendable (FolderWatcher.Event) -> Void
    private var stream: FSEventStreamRef?
    /// The path of the stream: the folder's real path, which is what FSEvents reports, or that of
    /// the nearest folder above it while it is not there.
    private var path = ""
    /// The watched folder, by its real path once it has had one.
    private var target = ""
    /// True while the folder is not there, and the stream is waiting for it.
    private var isSeeking = false
    private var lastDelivery: DispatchTime?
    /// An event held back until `latency` has passed since the last one.
    private var pending: FolderWatcher.Event?

    init(latency: TimeInterval, queue: DispatchQueue, handler: @escaping @Sendable (FolderWatcher.Event) -> Void) {
        self.latency = latency
        self.queue = queue
        self.handler = handler
    }

    func open(_ folder: URL) {
        guard !isStopped.withLock({ $0 }) else { return }
        target = folder.path(percentEncoded: false)
        if let resolved = Self.realPath(target) {
            target = resolved
            startStream(on: resolved)
        } else {
            deliver(.folderGone)
            seek()
        }
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Moves the stream to the folder if it is there, and else to the nearest folder above it.
    private func seek() {
        isSeeking = true
        while !isStopped.withLock({ $0 }) {
            if let found = Self.realPath(target) {
                isSeeking = false
                target = found
                close()
                startStream(on: found)
                deliver(.contentsChanged)
                return
            }
            var above = (target as NSString).deletingLastPathComponent
            while above != "/", Self.realPath(above) == nil {
                above = (above as NSString).deletingLastPathComponent
            }
            let ancestor = Self.realPath(above) ?? above
            if stream != nil, ancestor == path { return }
            close()
            startStream(on: ancestor)
            // Look once more: it may have appeared before the stream was there to say so.
            guard stream != nil else { return }
        }
    }

    private func startStream(on folderPath: String) {
        path = folderPath

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<Watch>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                if let info { Unmanaged<Watch>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().receive(
                (0..<count).map { (String(cString: paths[$0]), flags[$0]) }
            )
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
                    // Also reports the renaming of an ancestor.
                    | kFSEventStreamCreateFlagWatchRoot
            )
        ) else {
            os_log(.error, "FSEventStreamCreate failed for %{private}@", path)
            return
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            os_log(.error, "FSEventStreamStart failed for %{private}@", path)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
    }

    func close() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func receive(_ events: [(path: String, flags: FSEventStreamEventFlags)]) {
        if isSeeking {
            // Only what happens to the folder waited in, or directly in it, can bring the next one.
            if events.contains(where: {
                $0.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0
                    || $0.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0
                    && FolderWatcher.rescanConcerns($0.path, folder: path)
                    || $0.path == path || $0.path == path + "/"
                    || ($0.path as NSString).deletingLastPathComponent == path
            }) {
                seek()
            }
            return
        }
        var changed = false
        for (eventPath, flags) in events {
            // Events were dropped or merged, so anything under that path may have changed.
            if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0,
               FolderWatcher.rescanConcerns(eventPath, folder: path) {
                changed = true
            }
            if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 {
                if isGone {
                    deliver(.folderGone)
                    seek()
                    return
                }
                changed = true
            } else if eventPath == path || eventPath == path + "/" {
                let moved = kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed
                // The flags accumulate, so ask whether it is really gone.
                if flags & FSEventStreamEventFlags(moved) != 0, isGone {
                    deliver(.folderGone)
                    seek()
                    return
                }
                changed = true
            } else if (eventPath as NSString).deletingLastPathComponent == path {
                changed = true
            }
        }
        if changed { deliver(.contentsChanged) }
    }

    /// Whether there is nothing at the watched path.
    private var isGone: Bool {
        var info = stat()
        return lstat(target, &info) != 0 && errno == ENOENT
    }

    /// Calls the handler now, or once `latency` has passed since it was last called.
    private func deliver(_ event: FolderWatcher.Event) {
        if pending != nil {
            // Losing the folder says more than a change in it.
            if event == .folderGone { pending = event }
            return
        }
        let now = DispatchTime.now()
        if let lastDelivery, now < lastDelivery + latency {
            pending = event
            queue.asyncAfter(deadline: lastDelivery + latency) { [self] in
                guard var event = pending else { return }
                pending = nil
                // The folder may have come back while the event was held.
                if event == .folderGone, !isGone { event = .contentsChanged }
                call(event)
            }
        } else {
            call(event)
        }
    }

    private func call(_ event: FolderWatcher.Event) {
        guard !isStopped.withLock({ $0 }) else { return }
        lastDelivery = .now()
        handler(event)
    }
}
