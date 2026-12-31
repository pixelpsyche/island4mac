import Foundation
import Combine

/// In-process native driver for the bundled Music plugin.
/// Reuses `MusicStore` and `NowPlayingClient` directly inside `island4mac` with zero plugin child process.
/// Stops the MediaRemote helper cleanly when disabled or when the Mac/display sleeps, and evicts artwork
/// and lyrics caches whenever playback stops.
@MainActor
final class MusicNativeDriver: NativePluginDriver {
    private var context: NativePluginContext?
    private var store: MusicStore?
    private var mediaCancellable: AnyCancellable?
    private var lyricsCancellable: AnyCancellable?
    private var lastArtwork: PluginImage?

    func start(context: NativePluginContext) {
        self.context = context

        let settings = Self.settings(from: context.initialPreferences)
        let artworkFolder = context.dataFolder.appendingPathComponent("Artwork", isDirectory: true)
        let store = MusicStore(artworkFolder: artworkFolder, settings: settings)
        self.store = store

        mediaCancellable = store.$media
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] media in
                MainActor.assumeIsolated { self?.handleMediaChange(media) }
            }

        lyricsCancellable = store.$lyrics
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] lines in
                MainActor.assumeIsolated { self?.handleLyricsChange(lines) }
            }

        let adapterURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Frameworks/libMediaRemoteAdapter.dylib")
            .standardizedFileURL
        if context.isSuspended { store.suspend() }
        store.connect(to: NowPlayingClient(adapterURL: adapterURL))
    }

    func stop() {
        mediaCancellable = nil
        lyricsCancellable = nil
        if let lastArtwork {
            PluginImageLoader.shared.remove(lastArtwork)
            self.lastArtwork = nil
        }
        store?.stop()
        store = nil
        context = nil
    }

    func suspend() {
        if let lastArtwork {
            if case .app = lastArtwork {
                // Keep shared app icon
            } else {
                PluginImageLoader.shared.remove(lastArtwork)
            }
            self.lastArtwork = nil
        }
        store?.suspend()
    }

    func resume() {
        store?.resume()
    }

    func handle(_ event: PluginEvent) {
        guard let store else { return }
        switch event {
        case .preferences(let values):
            let next = Self.settings(from: values)
            if store.settings != next {
                store.settings = next
            }
        case .control(let command):
            store.control(command)
        case .seek(let position):
            store.seek(to: position)
        case .action, .visible, .submit, .wake, .drop, .sudo:
            break
        }
    }

    // MARK: - Output

    private func handleMediaChange(_ media: PluginMedia?) {
        guard let context else { return }
        let nextArtwork = media?.artwork
        if let previous = lastArtwork, previous != nextArtwork {
            // Only evict file/url cover art; app icons are tiny and reused across the island.
            if case .app = previous {
                // Keep shared app icon
            } else {
                PluginImageLoader.shared.remove(previous)
            }
        }
        lastArtwork = nextArtwork

        if let media {
            context.emit(.media(media))
        } else {
            context.emit(.clear(.media))
        }
    }

    private func handleLyricsChange(_ lines: [PluginLyricLine]) {
        guard let context else { return }
        if lines.isEmpty {
            context.emit(.clear(.lyrics))
        } else {
            context.emit(.lyrics(lines))
        }
    }

    private static func settings(from values: [String: PluginPreferenceValue]) -> MusicStore.Settings {
        var settings = MusicStore.Settings()
        if case .string(let source)? = values["lyricsSource"] {
            settings.lyricsSource = source
        }
        return settings
    }
}
