import Cocoa
import Combine

/// The menu bar item: show or hide the island, open Settings, check for updates, quit
@MainActor
final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private let appState: AppState
    private let islandController: IslandController
    private var updateMenuItem: NSMenuItem?
    private var updateCancellable: AnyCancellable?

    init(appState: AppState, islandController: IslandController) {
        self.appState = appState
        self.islandController = islandController
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.pillIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "island4mac"
        }
        item.menu = makeMenu()
        self.statusItem = item
        updateCancellable = UpdateStore.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    self?.refreshUpdateMenuItem(for: state)
                }
            }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, action, key) in [
            ("Show Island", #selector(onShow), "s"),
            ("Hide Island", #selector(onHide), "h"),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(onSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(onCheckForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)
        self.updateMenuItem = updates
        let reset = NSMenuItem(title: "Reset Island Position", action: #selector(onReposition), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit island4mac", action: #selector(onQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    private func refreshUpdateMenuItem(for state: UpdateStore.State) {
        guard let item = updateMenuItem else { return }
        switch state {
        case .available(let release):
            item.title = "Update Available (v\(release.version))…"
        case .downloading(let release, let progress):
            if let progress {
                item.title = "Downloading v\(release.version) (\(Int((progress * 100).rounded()))%)…"
            } else {
                item.title = "Downloading v\(release.version)…"
            }
        case .verifying(let release):
            item.title = "Verifying v\(release.version)…"
        case .installing(let release):
            item.title = "Installing v\(release.version)…"
        case .checking:
            item.title = "Checking for Updates…"
        case .idle, .upToDate, .failed:
            item.title = "Check for Updates…"
        }
    }

    @objc private func onShow() {
        NSApp.activate(ignoringOtherApps: true)
        islandController.show()
    }

    @objc private func onHide() { islandController.hide() }

    @objc private func onSettings() { SettingsWindowController.shared.showSettings() }

    @objc private func onCheckForUpdates() {
        SettingsWindowController.shared.showSettings(pane: .about)
        if UpdateStore.shared.availableRelease == nil && !UpdateStore.shared.isBusy {
            Task { await UpdateStore.shared.checkNow(userInitiated: true) }
        }
    }

    /// Puts every island back where it belongs, collapsed
    @objc private func onReposition() {
        islandController.reposition()
        appState.isIslandVisible = true
        appState.islandMode = .compact
    }

    @objc private func onQuit() { NSApp.terminate(nil) }

    /// A small pill, like the island itself; a template image, so it follows the menu bar's appearance
    private static func pillIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 3, y: 5, width: 12, height: 6), xRadius: 3, yRadius: 3).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    deinit {
        updateCancellable?.cancel()
        guard let item = statusItem else { return }
        // `deinit` is nonisolated under default MainActor isolation: touch AppKit strictly on the main thread
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                item.menu = nil
                NSStatusBar.system.removeStatusItem(item)
            }
        } else {
            nonisolated(unsafe) let detachedItem = item
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    detachedItem.menu = nil
                    NSStatusBar.system.removeStatusItem(detachedItem)
                }
            }
        }
    }
}
