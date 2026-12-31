import Foundation
import AppKit

/// In-process, 100% lazy on-demand native driver for the bundled Files plugin.
/// Zero polling and zero disk I/O at launch: `ShelfStore` is loaded from disk only when the tab opens,
/// receives a drop, or handles an action, and released together with cached file thumbnails on collapse.
@MainActor
final class FilesNativeDriver: NativePluginDriver {
    private var context: NativePluginContext?
    private var store: ShelfStore?
    private var isVisible = false

    func start(context: NativePluginContext) {
        self.context = context
        self.isVisible = context.isVisible
        if context.isVisible {
            emitContent(from: ensureStore())
        }
    }

    func stop() {
        releaseRuntimeState()
        context = nil
        isVisible = false
    }

    func suspend() {
        releaseRuntimeState()
    }

    func resume() {
        if isVisible {
            emitContent(from: ensureStore())
        }
    }

    func handle(_ event: PluginEvent) {
        switch event {
        case .visible(let visible):
            isVisible = visible
            if visible {
                emitContent(from: ensureStore())
            } else {
                releaseRuntimeState()
            }
        case .drop(let paths, let urls):
            let store = ensureStore()
            store.add(paths: paths, urls: urls)
            emitContent(from: store)
            if !isVisible {
                self.store = nil
            }
        case .action(let id):
            let store = ensureStore()
            if id == "choose" {
                chooseFiles(into: store)
            } else if id == "clear" {
                store.clearAll()
                ThumbnailService.shared.clearCache()
                PluginImageLoader.shared.clearFileThumbnails()
                emitContent(from: store)
            } else if id.hasPrefix("remove:") {
                let uuidString = String(id.dropFirst("remove:".count))
                if let uuid = UUID(uuidString: uuidString) {
                    if let removed = store.items.first(where: { $0.id == uuid }), removed.url.isFileURL {
                        ThumbnailService.shared.removeThumbnail(for: removed.url)
                        PluginImageLoader.shared.remove(.file(removed.url.path))
                    }
                    store.removeItem(uuid)
                    emitContent(from: store)
                }
            } else if id.hasPrefix("reveal:") {
                let uuidString = String(id.dropFirst("reveal:".count))
                if let uuid = UUID(uuidString: uuidString),
                   let item = store.items.first(where: { $0.id == uuid }) {
                    NSWorkspace.shared.activateFileViewerSelecting([store.resolveFileURL(for: item) ?? item.url])
                }
            } else if id.hasPrefix("open:") {
                let uuidString = String(id.dropFirst("open:".count))
                if let uuid = UUID(uuidString: uuidString),
                   let item = store.items.first(where: { $0.id == uuid }) {
                    NSWorkspace.shared.open(store.resolveFileURL(for: item) ?? item.url)
                }
            }
        case .preferences, .submit, .wake, .control, .seek, .sudo:
            break
        }
    }

    // MARK: - Lazy storage & cleanup

    private func ensureStore() -> ShelfStore {
        if let store { return store }
        let folder = context?.dataFolder ?? FileManager.default.temporaryDirectory.appendingPathComponent("files")
        let loaded = ShelfStore(folder: folder)
        self.store = loaded
        return loaded
    }

    private func releaseRuntimeState() {
        store = nil
        ThumbnailService.shared.clearCache()
        PluginImageLoader.shared.clearFileThumbnails()
    }

    // MARK: - Picker

    private func chooseFiles(into store: ShelfStore) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        store.add(paths: panel.urls.map(\.path))
        emitContent(from: store)
    }

    // MARK: - Rendering

    private func emitContent(from store: ShelfStore) {
        guard let context else { return }
        let items = store.items
        guard !items.isEmpty else {
            context.emit(.clear(.cards))
            context.emit(.buttons([PluginButton(id: "choose", title: "Drop files here", symbol: "tray.and.arrow.down", confirm: nil)]))
            return
        }

        let cards = items.map { Self.card(for: $0) }
        context.emit(.cards(cards))
        context.emit(.buttons([PluginButton(id: "clear", title: "Clear", symbol: "trash", confirm: nil)]))
    }

    private static func card(for item: ShelfItem) -> PluginCard {
        let remove = PluginRowAction(id: "remove:\(item.id.uuidString)", title: "Remove", symbol: "xmark")
        guard item.url.isFileURL else {
            return PluginCard(
                id: "open:\(item.id.uuidString)",
                title: item.displayName,
                subtitle: nil,
                symbol: "link",
                image: nil,
                preview: .text(item.url.absoluteString),
                file: nil,
                actions: [remove],
                state: nil
            )
        }
        let reveal = PluginRowAction(id: "reveal:\(item.id.uuidString)", title: "Show in Finder", symbol: "folder")
        return PluginCard(
            id: "open:\(item.id.uuidString)",
            title: item.displayName,
            subtitle: detail(of: item.url),
            symbol: item.iconName,
            image: appOpening(item.url).map(PluginImage.app),
            preview: .image(.file(item.url.path)),
            file: item.url.path,
            actions: [reveal, remove],
            state: nil
        )
    }

    private static func detail(of url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]) else { return nil }
        if values.isDirectory == true { return "Folder" }
        return values.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
    }

    private static func appOpening(_ url: URL) -> String? {
        autoreleasepool {
            guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
            // Read only Info.plist via CoreFoundation instead of `Bundle(url:)` which caches NSBundle globally forever.
            let info = CFBundleCopyInfoDictionaryForURL(appURL as CFURL) as? [String: Any]
            return info?[kCFBundleIdentifierKey as String] as? String
        }
    }
}
