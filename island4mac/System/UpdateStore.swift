import AppKit
import Combine
import Foundation
import os

/// Drives automatic and user-initiated updates from GitHub Releases (`UpdateClient`).
/// Uses a single low-power `Task.sleep` schedule + wake observer (zero timers, zero idle wakeups) and conditional
/// ETag requests so periodic background checks stay within GitHub's anonymous rate limit.
@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case available(UpdateClient.Release)
        case downloading(UpdateClient.Release, progress: Double?)
        case verifying(UpdateClient.Release)
        case installing(UpdateClient.Release)
        case failed(message: String, release: UpdateClient.Release?)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastCheckedAt: Date?

    var availableRelease: UpdateClient.Release? {
        switch state {
        case .available(let release),
             .downloading(let release, _),
             .verifying(let release),
             .installing(let release):
            return release
        case .failed(_, let release):
            return release
        case .idle, .checking, .upToDate:
            return nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing: return true
        case .idle, .upToDate, .available, .failed: return false
        }
    }

    /// Background check cadence (6 hours with generous leeway so macOS coalesces wakeups).
    static let defaultCheckInterval: TimeInterval = 6 * 3600
    private static let launchCheckDelay: Duration = .seconds(8)
    private static let wakeCheckDelay: Duration = .seconds(15)

    private static let lastCheckKey = "update.lastCheckTimestamp"
    private static let etagKey = "update.latestReleaseETag"
    private static let skippedVersionKey = "update.skippedVersion"

    private let client: UpdateClient
    private let currentVersionProvider: () -> String
    private let appBundleURLProvider: () -> URL
    private let defaults: UserDefaults
    private let checkInterval: TimeInterval
    private let isDebugBuild: Bool
    private let relaunchHandler: (URL) -> Void
    private let terminateHandler: () -> Void
    private let promptHandler: (UpdateClient.Release) -> Void
    private let logger = Logger(subsystem: Log.subsystem, category: "UpdateStore")

    private var scheduleTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var settingsCancellable: AnyCancellable?
    private var promptedVersion: String?
    private var started = false

    init(
        client: UpdateClient = UpdateClient(),
        currentVersionProvider: @escaping () -> String = {
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        },
        appBundleURLProvider: @escaping () -> URL = { Bundle.main.bundleURL },
        defaults: UserDefaults = .standard,
        checkInterval: TimeInterval = UpdateStore.defaultCheckInterval,
        isDebugBuild: Bool = {
            #if DEBUG
            return true
            #else
            return false
            #endif
        }(),
        relaunchHandler: @escaping (URL) -> Void = { UpdateClient.relaunch($0) },
        terminateHandler: @escaping () -> Void = { NSApp.terminate(nil) },
        promptHandler: ((UpdateClient.Release) -> Void)? = nil
    ) {
        self.client = client
        self.currentVersionProvider = currentVersionProvider
        self.appBundleURLProvider = appBundleURLProvider
        self.defaults = defaults
        self.checkInterval = checkInterval
        self.isDebugBuild = isDebugBuild
        self.relaunchHandler = relaunchHandler
        self.terminateHandler = terminateHandler
        self.promptHandler = promptHandler ?? { release in
            UpdateStore.defaultPrompt(for: release)
        }
        let savedTimestamp = defaults.double(forKey: Self.lastCheckKey)
        if savedTimestamp > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: savedTimestamp)
        }
    }

    var currentVersion: String { currentVersionProvider() }

    var skippedVersion: String? {
        get { defaults.string(forKey: Self.skippedVersionKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.skippedVersionKey)
            } else {
                defaults.removeObject(forKey: Self.skippedVersionKey)
            }
        }
    }

    private var savedETag: String? {
        get {
            guard let stored = defaults.string(forKey: Self.etagKey) else { return nil }
            let prefix = "\(currentVersion)|"
            guard stored.hasPrefix(prefix) else { return nil }
            return String(stored.dropFirst(prefix.count))
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set("\(currentVersion)|\(newValue)", forKey: Self.etagKey)
            } else {
                defaults.removeObject(forKey: Self.etagKey)
            }
        }
    }

    private var autoCheckEnabled: Bool {
        if let value = defaults.object(forKey: SettingsDefaults.automaticallyCheckForUpdates.key) as? Bool {
            return value
        }
        return SettingsDefaults.automaticallyCheckForUpdates.defaultValue
    }

    private var autoInstallEnabled: Bool {
        if let value = defaults.object(forKey: SettingsDefaults.automaticallyInstallUpdates.key) as? Bool {
            return value
        }
        return SettingsDefaults.automaticallyInstallUpdates.defaultValue
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        // Debug builds skip automatic background checks so dev runs never overwrite themselves;
        // manual "Check for Updates…" still works from the menu bar and Settings > About.
        guard !isDebugBuild else { return }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWake()
            }
        }

        settingsCancellable = SettingsDefaults.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncScheduleWithPreference()
                }
            }

        syncScheduleWithPreference()
    }

    func stop() {
        started = false
        scheduleTask?.cancel()
        scheduleTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        installTask?.cancel()
        installTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        settingsCancellable?.cancel()
        settingsCancellable = nil
    }

    deinit {
        scheduleTask?.cancel()
        wakeTask?.cancel()
        installTask?.cancel()
        settingsCancellable?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Actions

    /// Checks GitHub Releases for a newer version.
    /// - Parameter userInitiated: When `true`, bypasses ETag & skipped-version suppression and surfaces errors in UI.
    func checkNow(userInitiated: Bool = true) async {
        guard !isBusy else { return }
        let previousState = state
        if userInitiated {
            state = .checking
        }

        let etag = userInitiated ? nil : savedETag
        do {
            let result = try await client.checkForUpdate(currentVersion: currentVersion, etag: etag)
            let now = Date()
            recordCheckDate(now)

            switch result {
            case .notModified:
                // 304 Not Modified: keep known available release if any, otherwise stay up to date.
                if case .available = previousState {
                    state = previousState
                } else {
                    state = .upToDate(checkedAt: now)
                }

            case .upToDate(let newETag):
                if let newETag { savedETag = newETag }
                state = .upToDate(checkedAt: now)

            case .updateAvailable(let release, let newETag):
                if !userInitiated && release.version == skippedVersion {
                    if let newETag { savedETag = newETag }
                    state = .upToDate(checkedAt: now)
                    return
                }
                // Don't cache ETag while an unskipped update is pending, so a later launch still discovers it.
                savedETag = nil
                state = .available(release)
                handleDiscoveredRelease(release, userInitiated: userInitiated)
            }
        } catch is CancellationError {
            state = previousState
        } catch {
            logger.error("Update check failed: \(String(describing: error), privacy: .public)")
            if userInitiated {
                state = .failed(message: String(describing: error), release: availableRelease)
            } else {
                state = previousState
            }
        }
    }

    /// Downloads, verifies (SHA-256 + Developer ID signature), installs, and relaunches `release`.
    func installAndRelaunch(_ release: UpdateClient.Release) {
        guard !isBusy else { return }
        if isDebugBuild {
            state = .failed(
                message: "Debug builds aren't replaced in place. Download the release from GitHub instead.",
                release: release
            )
            return
        }

        let appURL = appBundleURLProvider()
        state = .downloading(release, progress: 0)

        installTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.install(release, over: appURL) { [weak self] phase in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        switch phase {
                        case .downloading(let progress):
                            self.state = .downloading(release, progress: progress)
                        case .verifying:
                            self.state = .verifying(release)
                        case .installing:
                            self.state = .installing(release)
                        }
                    }
                }
                self.skippedVersion = nil
                self.savedETag = nil
                self.installTask = nil
                self.relaunchHandler(appURL)
                self.terminateHandler()
            } catch is CancellationError {
                self.installTask = nil
                self.state = .available(release)
            } catch {
                self.installTask = nil
                self.logger.error("Update to \(release.version, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                self.state = .failed(message: String(describing: error), release: release)
            }
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
    }

    func skipVersion(_ version: String) {
        skippedVersion = version
        state = .upToDate(checkedAt: lastCheckedAt ?? Date())
    }

    // MARK: - Scheduling & Prompting

    private func syncScheduleWithPreference() {
        guard started, !isDebugBuild else { return }
        if autoCheckEnabled {
            if scheduleTask == nil {
                startBackgroundLoop()
            }
        } else {
            scheduleTask?.cancel()
            scheduleTask = nil
            wakeTask?.cancel()
            wakeTask = nil
        }
    }

    private func startBackgroundLoop() {
        scheduleTask?.cancel()
        let interval = checkInterval
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.launchCheckDelay, tolerance: .seconds(2))
            while !Task.isCancelled {
                // Scope strong `self` strictly to the check so `UpdateStore` isn't retained across the 6-hour sleep
                if let self {
                    if self.autoCheckEnabled {
                        await self.checkNow(userInitiated: false)
                    }
                } else {
                    return
                }
                let tolerance = min(1800.0, max(1.0, interval * 0.1))
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(tolerance))
            }
        }
    }

    private func handleWake() {
        guard started, !isDebugBuild, autoCheckEnabled, !isBusy else { return }
        if let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < checkInterval {
            return
        }
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.wakeCheckDelay, tolerance: .seconds(5))
            guard let self, !Task.isCancelled else { return }
            self.wakeTask = nil
            guard self.started, self.autoCheckEnabled else { return }
            await self.checkNow(userInitiated: false)
        }
    }

    private func handleDiscoveredRelease(_ release: UpdateClient.Release, userInitiated: Bool) {
        guard !userInitiated, !isDebugBuild else { return }

        if autoInstallEnabled {
            do {
                try UpdateClient.preflightInstall(over: appBundleURLProvider())
                logger.info("Auto-installing island4mac \(release.version, privacy: .public)")
                installAndRelaunch(release)
                return
            } catch {
                // Fall back to notifying the user if the app isn't writable in place
                logger.warning("Skipping silent auto-install: \(String(describing: error), privacy: .public)")
            }
        }

        guard promptedVersion != release.version else { return }
        promptedVersion = release.version
        promptHandler(release)
    }

    private func recordCheckDate(_ date: Date) {
        lastCheckedAt = date
        defaults.set(date.timeIntervalSince1970, forKey: Self.lastCheckKey)
    }

    private static func defaultPrompt(for release: UpdateClient.Release) {
        let current = UpdateStore.shared.currentVersion
        let alert = NSAlert()
        alert.messageText = "island4mac \(release.version) is available"
        var details = "You're running \(current). Installing replaces this copy and relaunches island4mac; your settings, plugins, and permissions stay intact."
        if let notes = release.notes, !notes.isEmpty {
            let preview = notes
                .split(whereSeparator: \.isNewline)
                .prefix(5)
                .joined(separator: "\n")
            details += "\n\n\(preview)"
        }
        alert.informativeText = details
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        NSApp.activate(ignoringOtherApps: true)

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            SettingsWindowController.shared.showSettings(pane: .about)
            UpdateStore.shared.installAndRelaunch(release)
        case .alertThirdButtonReturn:
            UpdateStore.shared.skipVersion(release.version)
        default:
            break
        }
    }
}
