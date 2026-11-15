import CoreServices
import Foundation

/// Watches added folders with FSEvents and reports debounced changes on the main queue.
///
/// Events are coalesced so a burst of file system activity (copying a folder of
/// fonts) results in a single rescan. All stream bookkeeping happens on a private
/// serial queue; `onChanges` is only read and written on the main queue.
///
/// `@unchecked Sendable`: mutable state is confined to `queue` and `onChanges`
/// is only touched on the main queue.
nonisolated final class FolderMonitor: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private var watchedRoots: [URL] = []
    private var pendingNotification: DispatchWorkItem?
    private var pendingPaths: Set<URL> = []
    private var needsFullScan = false
    private let queue = DispatchQueue(label: "pmgwork.typecase.folder-monitor", qos: .utility)

    /// Called on the main queue after file system changes settle down.
    var onChanges: ((Set<URL>?) -> Void)?

    func update(roots: [URL]) {
        let normalized = roots.map(\.standardizedFileURL)
        queue.async { [weak self] in
            guard let self, normalized != self.watchedRoots else { return }
            self.watchedRoots = normalized
            self.restartStream()
        }
    }

    /// Drain the stream before releasing a monitor (also useful for tests).
    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.stopStream()
                self.pendingNotification?.cancel()
                self.pendingNotification = nil
                self.pendingPaths.removeAll()
                self.needsFullScan = false
                self.watchedRoots = []
                continuation.resume()
            }
        }
    }

    deinit {
        pendingNotification?.cancel()
        stopStream()
    }

    fileprivate func eventReceived(paths: [String], flags: [FSEventStreamEventFlags]) {
        let recoveryFlags = FSEventStreamEventFlags(
            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
                | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagMount
                | kFSEventStreamEventFlagUnmount
        )
        for (path, flag) in zip(paths, flags) {
            if flag & recoveryFlags != 0 { needsFullScan = true }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            // Directory events include renames/deletions. Ignore ordinary
            // non-font files, such as editor metadata and documentation.
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
                || ["otf", "ttf", "ttc", "dfont"].contains(url.pathExtension.lowercased()) {
                pendingPaths.insert(url)
            }
        }
        guard needsFullScan || !pendingPaths.isEmpty else { return }
        guard pendingNotification == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingNotification = nil
            let changes: Set<URL>? = self.needsFullScan ? nil : self.pendingPaths
            self.pendingPaths.removeAll()
            self.needsFullScan = false
            DispatchQueue.main.async { self.onChanges?(changes) }
        }
        pendingNotification = work
        queue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func restartStream() {
        stopStream()
        guard !watchedRoots.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf
        )
        let paths = watchedRoots.map(\.path) as CFArray
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            folderMonitorCallback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            flags
        ) else { return }

        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

private nonisolated func folderMonitorCallback(
    _ stream: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _ eventIDs: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let monitor = Unmanaged<FolderMonitor>.fromOpaque(info).takeUnretainedValue()
    let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as! [String]
    monitor.eventReceived(paths: paths, flags: Array(UnsafeBufferPointer(start: eventFlags, count: numEvents)))
}
