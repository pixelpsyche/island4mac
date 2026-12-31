import Foundation
import Combine

/// In-process native driver for the bundled Clipboard plugin.
/// Reuses `ClipboardStore` and adaptive `ClipboardMonitor` directly inside `island4mac` with zero child process.
/// Image bytes stay on disk only, polling pauses completely on sleep/lock, and relative-time ticks run only
/// while the Clipboard tab is visible and non-empty.
@MainActor
final class ClipboardNativeDriver: NativePluginDriver {
    private var context: NativePluginContext?
    private var store: ClipboardStore?
    private var monitor: ClipboardMonitor?
    private var itemsCancellable: AnyCancellable?
    private var relativeTimeTimer: Timer?
    private var lastImagePaths = Set<String>()
    private var isVisible = false
    private var isSuspended = false

    deinit {
        relativeTimeTimer?.invalidate()
        relativeTimeTimer = nil
    }

    func start(context: NativePluginContext) {
        self.context = context
        self.isVisible = context.isVisible
        self.isSuspended = context.isSuspended

        let settings = Self.settings(from: context.initialPreferences)
        let store = ClipboardStore(folder: context.dataFolder, settings: settings)
        store.load()
        self.store = store

        let monitor = ClipboardMonitor(store: store)
        if context.isSuspended { monitor.pause() }
        self.monitor = monitor

        itemsCancellable = store.$items
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.emitContent()
                    self?.updateRelativeTimeTimer()
                }
            }

        emitContent()
        updateRelativeTimeTimer()
        monitor.start()
    }

    func stop() {
        invalidateRelativeTimeTimer()
        itemsCancellable = nil
        monitor?.stop()
        monitor = nil
        store?.stop()
        store = nil
        for path in lastImagePaths {
            PluginImageLoader.shared.remove(.file(path))
        }
        lastImagePaths.removeAll(keepingCapacity: false)
        context = nil
        isVisible = false
        isSuspended = false
    }

    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        monitor?.pause()
        invalidateRelativeTimeTimer()
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        monitor?.resume()
        if isVisible {
            store?.pruneExpiredItems()
            emitContent()
        }
        updateRelativeTimeTimer()
    }

    func handle(_ event: PluginEvent) {
        guard let store else { return }
        switch event {
        case .preferences(let values):
            let next = Self.settings(from: values)
            if store.settings != next {
                store.settings = next
                emitContent()
                updateRelativeTimeTimer()
            }
        case .visible(let visible):
            isVisible = visible
            if visible {
                store.pruneExpiredItems()
                emitContent()
            }
            updateRelativeTimeTimer()
        case .action(let id):
            if id == "clear" {
                store.clearAll()
            } else if id.hasPrefix("delete:") {
                let uuidString = String(id.dropFirst("delete:".count))
                if let item = store.items.first(where: { $0.id.uuidString == uuidString }) {
                    store.removeItem(item)
                }
            } else if id.hasPrefix("paste:") {
                let uuidString = String(id.dropFirst("paste:".count))
                if let item = store.items.first(where: { $0.id.uuidString == uuidString }) {
                    context?.emit(.close)
                    store.pasteItem(item)
                }
            }
        case .submit, .wake, .drop, .control, .seek, .sudo:
            break
        }
    }

    // MARK: - Rendering

    private func emitContent() {
        guard let context, let store else { return }
        let items = store.items
        var currentImagePaths = Set<String>()
        guard !items.isEmpty else {
            for path in lastImagePaths {
                PluginImageLoader.shared.remove(.file(path))
            }
            lastImagePaths.removeAll(keepingCapacity: false)
            context.emit(.clear(.cards))
            context.emit(.clear(.buttons))
            return
        }

        let cards: [PluginCard] = items.map { item in
            let id = item.id.uuidString
            let preview: PluginCardPreview
            if item.type == .image, let file = store.imageFile(for: item) {
                currentImagePaths.insert(file.path)
                preview = .image(.file(file.path))
            } else {
                preview = .text(item.content)
            }
            return PluginCard(
                id: "paste:\(id)",
                title: item.sourceAppName ?? "Unknown",
                subtitle: item.relativeTime,
                symbol: "doc.on.clipboard",
                image: item.sourceBundleID.map(PluginImage.app),
                preview: preview,
                file: nil,
                actions: [PluginRowAction(id: "delete:\(id)", title: "Delete", symbol: "trash")],
                state: nil
            )
        }
        for stalePath in lastImagePaths.subtracting(currentImagePaths) {
            PluginImageLoader.shared.remove(.file(stalePath))
        }
        lastImagePaths = currentImagePaths
        context.emit(.cards(cards))
        context.emit(.buttons([PluginButton(id: "clear", title: "Clear", symbol: "trash", confirm: nil)]))
    }

    private func updateRelativeTimeTimer() {
        let shouldTick = isVisible && !isSuspended && (store?.items.isEmpty == false)
        if shouldTick {
            guard relativeTimeTimer == nil else { return }
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.store?.pruneExpiredItems()
                    self?.emitContent()
                }
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            relativeTimeTimer = timer
        } else {
            invalidateRelativeTimeTimer()
        }
    }

    private func invalidateRelativeTimeTimer() {
        relativeTimeTimer?.invalidate()
        relativeTimeTimer = nil
    }

    private static func settings(from values: [String: PluginPreferenceValue]) -> ClipboardStore.Settings {
        var settings = ClipboardStore.Settings()
        if case .number(let maxItems)? = values["maxItems"] {
            settings.maxItems = max(1, Int(maxItems))
        }
        if case .number(let keepHours)? = values["keepHours"] {
            settings.keepHours = max(0, Int(keepHours))
        }
        return settings
    }
}
