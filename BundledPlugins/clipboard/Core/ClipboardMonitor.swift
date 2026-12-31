import AppKit

/// Watches the pasteboard using adaptive low-frequency polling (macOS has no notification for pasteboard changes)
/// and adds what you copy to the clipboard history, with the app it came from.
/// Checks `changeCount` cheaply with zero allocations until the pasteboard actually changes, avoids decoding
/// full-size `NSImage` copies in memory, and pauses completely while locked or asleep.
@MainActor
final class ClipboardMonitor {
    /// Polling cadence shortly after a copy.
    static let activeInterval: TimeInterval = 0.75
    /// Slower polling cadence once the pasteboard has been quiet for `idleAfter`.
    static let idleInterval: TimeInterval = 2.0
    /// Time without a pasteboard change before backing off to `idleInterval`.
    static let idleAfter: TimeInterval = 15

    private var timer: Timer?
    private var currentInterval: TimeInterval = activeInterval
    private var lastChangeDate = Date()
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var isRunning = false
    private var isPaused = false
    private let store: ClipboardStore

    /// Something new was copied and added
    var onCopy: () -> Void = {}

    init(store: ClipboardStore) {
        self.store = store
    }

    deinit {
        timer?.invalidate()
        timer = nil
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastChangeCount = NSPasteboard.general.changeCount
        lastChangeDate = Date()
        guard !isPaused else { return }
        scheduleTimer(interval: Self.activeInterval)
    }

    func stop() {
        isRunning = false
        invalidateTimer()
    }

    /// Suspends polling (e.g. screen sleep, system sleep, or session locked) with zero background wakeups.
    func pause() {
        guard !isPaused else { return }
        isPaused = true
        invalidateTimer()
    }

    /// Resumes polling and checks once immediately for anything copied while paused.
    func resume() {
        guard isPaused else { return }
        isPaused = false
        guard isRunning else { return }
        checkClipboard()
        scheduleTimer(interval: Self.activeInterval)
    }

    private func scheduleTimer(interval: TimeInterval) {
        invalidateTimer()
        currentInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkClipboard() }
        }
        // Allow macOS timer coalescing to save power.
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func invalidateTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func checkClipboard() {
        autoreleasepool {
            let pasteboard = NSPasteboard.general
            let changeCount = pasteboard.changeCount
            guard changeCount != lastChangeCount else {
                if currentInterval != Self.idleInterval, Date().timeIntervalSince(lastChangeDate) >= Self.idleAfter {
                    scheduleTimer(interval: Self.idleInterval)
                }
                return
            }
            lastChangeCount = changeCount
            lastChangeDate = Date()
            if currentInterval != Self.activeInterval, isRunning, !isPaused {
                scheduleTimer(interval: Self.activeInterval)
            }

            guard let types = pasteboard.types, !types.isEmpty else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication
            let bundleID = frontmost?.bundleIdentifier
            let appName = frontmost?.localizedName

            // Prefer raw PNG bytes directly to avoid decoding a full-size NSImage + uncompressed TIFF buffer.
            if types.contains(.png), let pngData = pasteboard.data(forType: .png), !pngData.isEmpty {
                store.addItem(content: "[Image]", type: .image, sourceBundleID: bundleID, sourceAppName: appName, imageData: pngData)
                onCopy()
                return
            }

            if types.contains(.tiff) {
                let pngData: Data? = autoreleasepool {
                    guard let tiffData = pasteboard.data(forType: .tiff),
                          let bitmap = NSBitmapImageRep(data: tiffData) else { return nil }
                    return bitmap.representation(using: .png, properties: [:])
                }
                if let pngData, !pngData.isEmpty {
                    store.addItem(content: "[Image]", type: .image, sourceBundleID: bundleID, sourceAppName: appName, imageData: pngData)
                    onCopy()
                    return
                }
            }

            if types.contains(.string), let string = pasteboard.string(forType: .string) {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                store.addItem(content: trimmed, type: Self.detectType(trimmed), sourceBundleID: bundleID, sourceAppName: appName, imageData: nil)
                onCopy()
            }
        }
    }

    static func detectType(_ content: String) -> ClipboardItem.ItemType {
        if let url = URL(string: content), url.scheme != nil { return .url }
        let codeMarkers = ["{", "}", ";", "func ", "let ", "var ", "import", "class"]
        if codeMarkers.contains(where: { content.contains($0) }) { return .code }
        return .text
    }
}
