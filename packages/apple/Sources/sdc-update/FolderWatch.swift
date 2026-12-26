import Foundation

/// Wakes a waiting thread when something is put in (or taken from) a folder.
final class FolderWatch {
    private let changed = DispatchSemaphore(value: 0)
    private var source: (any DispatchSourceFileSystemObject)?

    init(_ folder: URL) {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .global())
        source.setEventHandler { [changed] in changed.signal() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    deinit { source?.cancel() }

    /// Returns at a change since the last wait, or after `timeout`.
    func wait(upTo timeout: TimeInterval) {
        guard changed.wait(timeout: .now() + timeout) == .success else { return }
        // One look covers every change so far.
        while changed.wait(timeout: .now()) == .success {}
    }
}
