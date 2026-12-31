import SwiftUI
import AppKit

/// A plugin's picture (PluginImage), sized and cropped by the island: rounded like the island's own thumbnails.
/// Until it loads, or if it can't, the plugin's symbol shows instead
struct PluginImageView: View {
    let image: PluginImage
    let width: CGFloat
    let height: CGFloat
    var fallbackSymbol: String?
    /// A card's preview shows the whole picture, at a fixed corner radius, rather than a cropped thumbnail
    private var isPreview = false

    @State private var loaded: NSImage?

    init(image: PluginImage, size: CGFloat, fallbackSymbol: String? = nil) {
        self.image = image
        self.width = size
        self.height = size
        self.fallbackSymbol = fallbackSymbol
    }

    /// The large picture of a card (PluginCardPreview)
    init(preview image: PluginImage, width: CGFloat, height: CGFloat, fallbackSymbol: String? = nil) {
        self.image = image
        self.width = width
        self.height = height
        self.fallbackSymbol = fallbackSymbol
        self.isPreview = true
    }

    var body: some View {
        Group {
            if let loaded {
                Image(nsImage: loaded)
                    .resizable()
                    .aspectRatio(contentMode: isIcon || isPreview ? .fit : .fill)
                    .clipShape(RoundedRectangle(cornerRadius: isPreview ? 6 : 0, style: .continuous))
            } else {
                Image(systemName: fallbackSymbol ?? "photo")
                    .font(.system(size: min(width, height) * (isPreview ? 0.4 : 0.6), weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: isIcon || isPreview ? 0 : width * 0.22, style: .continuous))
        .task(id: image) { loaded = await PluginImageLoader.shared.image(for: image, size: max(width, height)) }
    }

    /// App icons keep their own shape; thumbnails and pictures are cropped square
    private var isIcon: Bool {
        if case .app = image { return true }
        return false
    }
}

/// Loads and caches plugins' pictures: file thumbnails, app icons and https downloads
@MainActor
final class PluginImageLoader {
    static let shared = PluginImageLoader()

    /// Downloads larger than this are refused
    static let maxDownloadSize = 5 * 1024 * 1024

    private let cache = NSCache<NSString, NSImage>()
    private var fileKeys = Set<NSString>()

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = 8 * 1024 * 1024 // 8 MB
    }

    func image(for image: PluginImage, size: CGFloat) async -> NSImage? {
        let key = Self.cacheKey(for: image, size: size)
        if let cached = cache.object(forKey: key) { return cached }
        let loaded: NSImage?
        switch image {
        case .file(let path):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            loaded = await ThumbnailService.shared.generateThumbnail(for: url, size: CGSize(width: size * scale, height: size * scale))
                ?? NSWorkspace.shared.icon(forFile: url.path)
        case .app(let bundleID):
            loaded = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .url(let url):
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  data.count <= Self.maxDownloadSize else { return nil }
            loaded = NSImage(data: data)
        }
        if let loaded {
            let rep = loaded.representations.first
            let cost = max(1, (rep?.pixelsWide ?? Int(loaded.size.width)) * (rep?.pixelsHigh ?? Int(loaded.size.height)) * 4)
            cache.setObject(loaded, forKey: key, cost: cost)
            if case .file = image { fileKeys.insert(key) }
        }
        return loaded
    }

    /// Drops cached file thumbnails (e.g. when the Files tab collapses) without disturbing app icons or remote cover art
    func clearFileThumbnails() {
        for key in fileKeys { cache.removeObject(forKey: key) }
        fileKeys.removeAll()
    }

    /// Evicts all cached images when the island settles into idle so memory returns promptly to macOS
    func purgeForIdle() {
        cache.removeAllObjects()
        fileKeys.removeAll()
    }

    /// Removes cached entries matching `image` (e.g. artwork when playback stops)
    func remove(_ image: PluginImage) {
        let prefix = "\(image)@"
        if case .file = image {
            let matching = fileKeys.filter { ($0 as String).hasPrefix(prefix) }
            for key in matching {
                cache.removeObject(forKey: key)
                fileKeys.remove(key)
            }
        } else {
            // URL and app icons are rare; drop common display sizes if cached
            for size in [16, 20, 24, 32, 48, 56, 64, 80, 96, 120, 128, 160, 200, 256] {
                cache.removeObject(forKey: "\(image)@\(size)" as NSString)
            }
        }
    }

    private static func cacheKey(for image: PluginImage, size: CGFloat) -> NSString {
        "\(image)@\(Int(size))" as NSString
    }
}
