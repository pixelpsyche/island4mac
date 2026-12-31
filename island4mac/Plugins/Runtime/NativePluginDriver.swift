import Foundation

/// Host context passed to an in-process built-in plugin driver when it starts.
@MainActor
struct NativePluginContext {
    let pluginID: String
    let manifest: PluginManifest
    /// `~/Library/Application Support/island4mac/PluginData/<pluginID>`
    let dataFolder: URL
    /// Current preference values from `PluginPreferencesStore` at launch time.
    let initialPreferences: [String: PluginPreferenceValue]
    /// Whether any island window is currently showing this plugin's tab.
    let isVisible: Bool
    /// Whether the display, system, or user session is currently suspended/locked.
    let isSuspended: Bool
    /// Delivers a `PluginMessage` to `PluginStore`, identical to a subprocess writing JSON on stdout.
    let emit: @MainActor (PluginMessage) -> Void
}

/// An in-process implementation of a bundled plugin.
/// Feeds the exact same `PluginStore.Content`, popups, open/close, preferences, and actions API
/// as an external subprocess `PluginClient`, with zero child-process overhead.
@MainActor
protocol NativePluginDriver: AnyObject {
    /// Called once when the plugin is enabled and ready to run.
    /// `context.emit` remains valid until `stop()` returns.
    func start(context: NativePluginContext)

    /// Called when the plugin is disabled, reloaded, or the app quits.
    /// Implementations must invalidate timers, stop monitors/helpers, and release caches.
    func stop()

    /// Delivers an event from the island (action, visible, submit, preferences, drop, control, seek, wake, sudo).
    func handle(_ event: PluginEvent)

    /// Called when the display sleeps, the Mac sleeps, or the user session resigns active.
    func suspend()

    /// Called when the display/Mac wakes and the user session is active again.
    func resume()
}

extension NativePluginDriver {
    func suspend() {}
    func resume() {}
}

typealias NativePluginDriverFactory = @MainActor () -> any NativePluginDriver

/// Lifecycle adapter wrapping one `NativePluginDriver` for `PluginStore`.
@MainActor
final class InProcessPluginClient {
    let manifest: PluginManifest
    let dataFolder: URL
    let driver: any NativePluginDriver

    var onMessage: (PluginMessage) -> Void = { _ in }
    var onLaunch: () -> Void = {}

    private(set) var isRunning = false
    private(set) var isSuspended = false

    init(manifest: PluginManifest, dataFolder: URL, driver: any NativePluginDriver) {
        self.manifest = manifest
        self.dataFolder = dataFolder
        self.driver = driver
    }

    func start(initialPreferences: [String: PluginPreferenceValue], isVisible: Bool, startSuspended: Bool) {
        guard !isRunning else { return }
        isRunning = true
        isSuspended = startSuspended
        try? FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        let context = NativePluginContext(
            pluginID: manifest.id,
            manifest: manifest,
            dataFolder: dataFolder,
            initialPreferences: initialPreferences,
            isVisible: isVisible,
            isSuspended: startSuspended,
            emit: { [weak self] message in
                guard let self, self.isRunning else { return }
                self.onMessage(message.trimmed)
            }
        )
        onLaunch()
        driver.start(context: context)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        driver.stop()
        isSuspended = false
        onMessage = { _ in }
        onLaunch = {}
    }

    func send(_ event: PluginEvent) {
        guard isRunning else { return }
        driver.handle(event)
    }

    func suspend() {
        guard isRunning, !isSuspended else { return }
        isSuspended = true
        driver.suspend()
    }

    func resume() {
        guard isRunning, isSuspended else { return }
        isSuspended = false
        driver.resume()
    }
}

/// Default registry of in-process drivers for bundled plugins.
/// Use `PluginStore.shared.registerNativeDriver(for:factory:)` or `NativePluginRegistry.register(pluginID:factory:)`
/// to wire additional built-in drivers (such as `agents`) with zero subprocess overhead.
@MainActor
enum NativePluginRegistry {
    private static var extraDrivers: [String: NativePluginDriverFactory] = [:]

    static func register(pluginID: String, factory: @escaping NativePluginDriverFactory) {
        extraDrivers[pluginID] = factory
    }

    static func defaultDrivers() -> [String: NativePluginDriverFactory] {
        var drivers: [String: NativePluginDriverFactory] = [
            "agents": { AgentsNativeDriver() },
            "clipboard": { ClipboardNativeDriver() },
            "files": { FilesNativeDriver() },
            "music": { MusicNativeDriver() },
        ]
        for (id, factory) in extraDrivers {
            drivers[id] = factory
        }
        return drivers
    }
}
