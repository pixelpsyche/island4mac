import Foundation
import AppKit
import Combine

/// Your clipboard history, newest first, kept in its own folder: `history.json` and a file per copied picture.
/// Image bytes live on disk only (never kept in memory or base64-encoded inside `history.json`).
/// The folder is the Clipboard plugin's data folder (PluginData/clipboard). No SwiftUI and no island in here.
@MainActor
final class ClipboardStore: ObservableObject {
    /// What you can set: how many items it keeps and for how long
    nonisolated struct Settings: Equatable {
        var maxItems = 50
        /// 0: forever
        var keepHours = 24
    }

    @Published private(set) var items: [ClipboardItem] = []

    @Published var settings: Settings {
        didSet { applySettings() }
    }

    let folder: URL
    /// Copied pictures as files, one per item (`<id>.png`), so the tab can show them as pictures (PluginImage)
    var imageFolder: URL { folder.appendingPathComponent("Images", isDirectory: true) }
    private var historyFile: URL { folder.appendingPathComponent("history.json") }

    /// The app you were using: pasting goes into it. Ignores this process unless told otherwise (a plugin
    /// ignores the island app that runs it)
    let frontmostApps: FrontmostAppMonitor

    init(folder: URL, settings: Settings = Settings(), frontmostApps: FrontmostAppMonitor? = nil) {
        self.folder = folder
        self.settings = settings
        self.frontmostApps = frontmostApps ?? FrontmostAppMonitor(ignoring: ProcessInfo.processInfo.processIdentifier)
    }

    var imageItemCount: Int { items.filter { $0.type == .image }.count }

    func stop() {
        frontmostApps.stop()
    }

    // MARK: - Changing the history

    func addItem(content: String, type: ClipboardItem.ItemType, sourceBundleID: String?, sourceAppName: String?, imageData: Data?) {
        let digest = type == .image ? imageData.map(ClipboardItem.digest(for:)) : nil
        // Skip consecutive duplicates. Images compare SHA-256 digests so bytes never stay in RAM.
        if let last = items.first, last.content == content, last.type == type, last.imageDigest == digest { return }

        let id = UUID()
        var imageFileURL: URL?
        if type == .image, let imageData {
            imageFileURL = writeImageFile(imageData, for: id)
            guard imageFileURL != nil else { return }
        }

        let item = ClipboardItem(
            id: id,
            content: content,
            type: type,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            imageDigest: digest,
            imageFileURL: imageFileURL
        )

        let limit = max(1, settings.maxItems)
        var updated = [item] + items
        var didEvict = false
        if updated.count > limit {
            let dropped = updated[limit...]
            deleteImageFiles(for: dropped)
            updated = Array(updated.prefix(limit))
            didEvict = true
        }
        items = updated
        if didEvict { removeOrphanedImageFiles() }
        save()
    }

    func removeItem(_ item: ClipboardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let removed = items.remove(at: index)
        deleteImageFile(for: removed)
        save()
    }

    func clearAll() {
        let removed = items
        items.removeAll(keepingCapacity: false)
        deleteImageFiles(for: removed)
        removeOrphanedImageFiles()
        save()
    }

    /// Drops what's older than you keep
    func pruneExpiredItems(now: Date = Date()) {
        guard settings.keepHours > 0 else { return }
        let maxAge = Double(settings.keepHours * 3600)
        var kept: [ClipboardItem] = []
        var expired: [ClipboardItem] = []
        for item in items {
            if now.timeIntervalSince(item.timestamp) <= maxAge {
                kept.append(item)
            } else {
                expired.append(item)
            }
        }
        guard !expired.isEmpty else { return }
        deleteImageFiles(for: expired)
        items = kept
        removeOrphanedImageFiles()
        save()
    }

    private func applySettings() {
        let limit = max(1, settings.maxItems)
        if items.count > limit {
            let dropped = items[limit...]
            deleteImageFiles(for: dropped)
            items = Array(items.prefix(limit))
            removeOrphanedImageFiles()
            save()
        }
        pruneExpiredItems()
    }

    // MARK: - Pasting

    /// Pastes the item into `app`, the app you were using (by default the one before the island). Clicking the
    /// card brought the island to the front, so that app comes back first, or the ⌘V would land in the island
    func pasteItem(_ item: ClipboardItem, into app: NSRunningApplication? = nil) {
        copyToClipboard(item)
        guard let app = app ?? frontmostApps.previousApp, !app.isTerminated else { return }
        app.activate(options: [])
        Task {
            // Activating takes a moment (from a plugin, the island hands it back as it closes). If it doesn't come
            // forward the item stays on the clipboard, rather than being pasted into whatever is in front
            var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }
            for _ in 0..<60 {
                if isInFront { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard isInFront else { return }
            // Its window becomes key just after
            try? await Task.sleep(for: .milliseconds(50))
            // Off the main thread: an Apple Event can wait on a permission prompt
            _ = await AppleScriptClient.execute(Self.pasteScript)
        }
    }

    private static let pasteScript = """
        tell application "System Events"
            keystroke "v" using {command down}
        end tell
        """

    func copyToClipboard(_ item: ClipboardItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch item.type {
        case .image:
            // Decode ephemerally inside an autorelease pool so no full-size bitmap lingers in RAM.
            autoreleasepool {
                guard let data = imageData(for: item), let image = NSImage(data: data) else { return }
                pasteboard.writeObjects([image])
            }
        default:
            pasteboard.setString(item.content, forType: .string)
        }
    }

    // MARK: - Pictures as files

    /// The file of an image item, once written
    func imageFile(for item: ClipboardItem) -> URL? {
        let url = item.imageFileURL ?? imageURL(for: item.id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Reads image bytes lazily from disk when needed (e.g. pasting)
    func imageData(for item: ClipboardItem) -> Data? {
        guard item.type == .image, let url = imageFile(for: item) else { return nil }
        return autoreleasepool { try? Data(contentsOf: url) }
    }

    private func imageURL(for id: UUID) -> URL {
        imageFolder.appendingPathComponent("\(id.uuidString).png")
    }

    private func writeImageFile(_ data: Data, for id: UUID) -> URL? {
        let fileManager = FileManager.default
        let url = imageURL(for: id)
        do {
            try fileManager.createDirectory(at: imageFolder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func deleteImageFile(for item: ClipboardItem) {
        guard item.type == .image else { return }
        let url = item.imageFileURL ?? imageURL(for: item.id)
        try? FileManager.default.removeItem(at: url)
    }

    private func deleteImageFiles<S: Sequence>(for items: S) where S.Element == ClipboardItem {
        for item in items { deleteImageFile(for: item) }
    }

    func removeOrphanedImageFiles() {
        let fileManager = FileManager.default
        let wanted = Set(items.lazy.filter { $0.type == .image }.map { "\($0.id.uuidString).png" })
        for name in (try? fileManager.contentsOfDirectory(atPath: imageFolder.path)) ?? [] where !wanted.contains(name) {
            try? fileManager.removeItem(at: imageFolder.appendingPathComponent(name))
        }
    }

    // MARK: - On disk

    private struct DiskRecord: Decodable {
        let id: UUID
        let content: String
        let type: ClipboardItem.ItemType
        let timestamp: Date
        let sourceBundleID: String?
        let sourceAppName: String?
        let imageDigest: String?
        /// Present only in 1.x `history.json` files; migrated once to `Images/<id>.png` and dropped.
        let imageData: Data?
    }

    private func save() {
        autoreleasepool {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(items) else { return }
            try? data.write(to: historyFile, options: .atomic)
        }
    }

    /// Reads the history from the folder, migrating any legacy inline base64 image data to disk files once
    func load() {
        var didChange = false
        autoreleasepool {
            if let data = try? Data(contentsOf: historyFile),
               let records = try? JSONDecoder().decode([DiskRecord].self, from: data) {
                var loaded: [ClipboardItem] = []
                loaded.reserveCapacity(records.count)
                for record in records {
                    var digest = record.imageDigest
                    var fileURL: URL?
                    if record.type == .image {
                        let expected = imageURL(for: record.id)
                        if let legacyData = record.imageData {
                            didChange = true
                            digest = digest ?? ClipboardItem.digest(for: legacyData)
                            if FileManager.default.fileExists(atPath: expected.path) {
                                fileURL = expected
                            } else {
                                fileURL = writeImageFile(legacyData, for: record.id)
                            }
                        } else if FileManager.default.fileExists(atPath: expected.path) {
                            fileURL = expected
                        }
                    }
                    loaded.append(ClipboardItem(
                        id: record.id,
                        content: record.content,
                        type: record.type,
                        timestamp: record.timestamp,
                        sourceBundleID: record.sourceBundleID,
                        sourceAppName: record.sourceAppName,
                        imageDigest: digest,
                        imageFileURL: fileURL
                    ))
                }
                let limit = max(1, settings.maxItems)
                if loaded.count > limit {
                    let dropped = loaded[limit...]
                    deleteImageFiles(for: dropped)
                    loaded = Array(loaded.prefix(limit))
                    didChange = true
                }
                items = loaded
            }
        }
        removeOrphanedImageFiles()
        if didChange { save() }
        pruneExpiredItems()
    }
}
