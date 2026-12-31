import AppKit
import os

/// Starts and stops what feeds the island: the hotkeys, the plugins (Music, Clipboard, Files and Agents among them),
/// and in Release builds the update check
final class AppIntegration {
    static let shared = AppIntegration()

    private var hotKeyMonitor: HotKeyMonitor?
    private var catalogRefreshTask: Task<Void, Never>?
    private let logger = Logger(subsystem: Log.subsystem, category: "AppIntegration")

    private init() {}

    func start() {
        #if DEBUG
        Self.quitInstalledRelease()
        #endif
        MainActor.assumeIsolated {
            let controller = IslandController.shared
            hotKeyMonitor?.stop()
            hotKeyMonitor = HotKeyMonitor(appState: controller.getAppState(), islandController: controller)
            hotKeyMonitor?.start()
            // Built-in plugins run in-process natively; external plugins run as isolated child processes
            PluginStore.shared.onOpen = { IslandController.shared.showPluginTab($0, hold: $1) }
            PluginStore.shared.onClose = { IslandController.shared.closePluginTab($0) }
            PluginStore.shared.start()
            UpdateStore.shared.start()
        }
        catalogRefreshTask?.cancel()
        catalogRefreshTask = Task { @MainActor [weak self] in
            // The catalog, so Settings > Plugins can show at once which plugins have updates
            await PluginCatalogStore.shared.refreshIfStale()
            self?.catalogRefreshTask = nil
        }
        logger.info("Started")
    }

    func stop() {
        catalogRefreshTask?.cancel()
        catalogRefreshTask = nil
        hotKeyMonitor?.stop()
        hotKeyMonitor = nil
        // Waits briefly for them to quit, then ends whatever is left, so no plugin outlives the app
        MainActor.assumeIsolated {
            DragMonitor.shared.stopMonitoring()
            FullScreenVideo.shared.stop()
            MenuBarSpace.shared.stop()
            UpdateStore.shared.stop()
            PluginStore.shared.onOpen = { _, _ in }
            PluginStore.shared.onClose = { _ in }
            PluginStore.shared.stopForQuit()
        }
        logger.info("Stopped")
        #if DEBUG
        Self.reopenInstalledRelease()
        #endif
    }

    // MARK: - Dev builds

    #if DEBUG
    /// Where the installed release was when a dev build quit it. In the dev app's own defaults, so it outlives a dev
    /// build that is killed and rebuilt (Launch.command, Xcode's Stop)
    private static let steppedAsideReleaseKey = "steppedAsideRelease"

    /// A dev build is a separate app from the installed release, but there is one notch: the release quits while a
    /// dev build runs. Waits until it has, so its hotkeys are free
    private static func quitInstalledRelease() {
        let devID = Bundle.main.bundleIdentifier ?? "com.pixelpsyche.island4mac.dev"
        let releaseID = devID.hasSuffix(".dev") ? String(devID.dropLast(4)) : "com.pixelpsyche.island4mac"
        let releases = NSRunningApplication.runningApplications(withBundleIdentifier: releaseID)
        guard let path = releases.first?.bundleURL?.path else { return }
        UserDefaults.standard.set(path, forKey: steppedAsideReleaseKey)
        releases.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(5)
        while releases.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// And comes back when the dev build quits; `open` runs on after this process has gone
    private static func reopenInstalledRelease() {
        guard let path = UserDefaults.standard.string(forKey: steppedAsideReleaseKey) else { return }
        UserDefaults.standard.removeObject(forKey: steppedAsideReleaseKey)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [path]
        try? open.run()
    }
    #endif
}
