import Foundation
import Darwin

/// Watches the plugins folder and each plugin's folder, and reports (once things settle) when anything in them
/// was added, removed or replaced: an install from Settings, or `island-plugin dev` swapping in a new build
@MainActor
final class PluginFolderMonitor {
    private struct Watch {
        let source: DispatchSourceFileSystemObject
        let inode: UInt64
    }

    private let folder: URL
    private let onChange: () -> Void
    private let delay: TimeInterval
    private var watches: [String: Watch] = [:]
    private var pending: DispatchWorkItem?

    /// Number of currently active file-system watch descriptors (for tests)
    var watchedFolderCount: Int { watches.count }

    init(folder: URL, delay: TimeInterval = 0.3, onChange: @escaping () -> Void) {
        self.folder = folder
        self.delay = delay
        self.onChange = onChange
    }

    deinit {
        pending?.cancel()
        pending = nil
        for watch in watches.values {
            watch.source.setEventHandler(handler: nil)
            watch.source.cancel()
        }
        watches.removeAll(keepingCapacity: false)
    }

    func start() {
        rearm()
    }

    func stop() {
        pending?.cancel()
        pending = nil
        for watch in watches.values {
            watch.source.setEventHandler(handler: nil)
            watch.source.cancel()
        }
        watches.removeAll(keepingCapacity: false)
    }

    /// Watches the folder and the folders in it now; called again after each change, since folders come and go
    private func rearm() {
        let subfolders = ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let wanted = Set([folder.path] + subfolders.map(\.path))

        for path in Array(watches.keys) {
            guard let existing = watches[path] else { continue }
            // Drop removed folders AND folders replaced atomically with a new inode so old descriptors never leak.
            if !wanted.contains(path) || Self.inode(at: path) != existing.inode {
                existing.source.setEventHandler(handler: nil)
                existing.source.cancel()
                watches.removeValue(forKey: path)
            }
        }
        for path in wanted where watches[path] == nil {
            let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
            guard descriptor >= 0 else { continue }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else {
                Darwin.close(descriptor)
                continue
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend, .attrib], queue: .main
            )
            source.setEventHandler { MainActor.assumeIsolated { [weak self] in self?.changed() } }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume()
            watches[path] = Watch(source: source, inode: info.st_ino)
        }
    }

    private static func inode(at path: String) -> UInt64? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return info.st_ino
    }

    /// Several events arrive for one install; report once they stop
    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.rearm()
            self.onChange()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
