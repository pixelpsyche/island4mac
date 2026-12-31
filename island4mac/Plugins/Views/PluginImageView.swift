import SwiftUI
import AppKit
import Darwin
import ImageIO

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
        .task(id: image) {
            let result = await PluginImageLoader.shared.image(for: image, size: max(width, height))
            if !Task.isCancelled {
                loaded = result
            }
        }
        .onDisappear { loaded = nil }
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
    /// Maximum pixel dimension for decoded remote artwork so huge covers never bloat RAM
    private static let maxRemotePixelSize = 512

    /// Dedicated ephemeral session so downloaded artwork never accumulates in `URLCache.shared`.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private struct InFlightEntry {
        let token: UUID
        let task: Task<NSImage?, Never>
        var waiters: Int
    }

    private let cache = NSCache<NSString, NSImage>()
    private var cachedKeys = Set<NSString>()
    private var fileKeys = Set<NSString>()
    private var inFlight: [NSString: InFlightEntry] = [:]

    var inFlightCount: Int { inFlight.count }

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = 8 * 1024 * 1024 // 8 MB
    }

    func image(for image: PluginImage, size: CGFloat) async -> NSImage? {
        let key = Self.cacheKey(for: image, size: size)
        if let cached = cache.object(forKey: key) { return cached }

        let token: UUID
        let task: Task<NSImage?, Never>
        if var existing = inFlight[key] {
            existing.waiters += 1
            inFlight[key] = existing
            token = existing.token
            task = existing.task
        } else {
            let newToken = UUID()
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let newTask = Task<NSImage?, Never> { [weak self] in
                let loaded = await Self.loadImage(image, size: size, scale: scale)
                guard let self else { return nil }
                if self.inFlight[key]?.token == newToken {
                    self.inFlight.removeValue(forKey: key)
                }
                guard !Task.isCancelled, let loaded else { return nil }
                self.store(loaded, forKey: key, isFile: Self.isFile(image))
                return loaded
            }
            inFlight[key] = InFlightEntry(token: newToken, task: newTask, waiters: 1)
            token = newToken
            task = newTask
        }

        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, var entry = self.inFlight[key], entry.token == token else { return }
                entry.waiters -= 1
                if entry.waiters <= 0 {
                    entry.task.cancel()
                    self.inFlight.removeValue(forKey: key)
                } else {
                    self.inFlight[key] = entry
                }
            }
        }
        return result
    }

    func isCached(_ image: PluginImage, size: CGFloat) -> Bool {
        cache.object(forKey: Self.cacheKey(for: image, size: size)) != nil
    }

    /// Drops cached file thumbnails (e.g. when the Files tab collapses) without disturbing app icons or remote cover art
    func clearFileThumbnails() {
        for key in fileKeys {
            cache.removeObject(forKey: key)
            cachedKeys.remove(key)
            if let entry = inFlight.removeValue(forKey: key) {
                entry.task.cancel()
            }
        }
        fileKeys.removeAll(keepingCapacity: false)
    }

    /// Evicts all cached images when the island settles into idle so memory returns promptly to macOS
    func purgeForIdle() {
        for entry in inFlight.values { entry.task.cancel() }
        inFlight.removeAll(keepingCapacity: false)
        cache.removeAllObjects()
        cachedKeys.removeAll(keepingCapacity: false)
        fileKeys.removeAll(keepingCapacity: false)
        malloc_zone_pressure_relief(nil, 0)
    }

    /// Removes cached entries matching `image` (e.g. artwork when playback stops)
    func remove(_ image: PluginImage) {
        let prefix = "\(image)@"
        let matchingCached = cachedKeys.filter { ($0 as String).hasPrefix(prefix) }
        for key in matchingCached {
            cache.removeObject(forKey: key)
            cachedKeys.remove(key)
            fileKeys.remove(key)
        }
        let matchingInFlight = inFlight.keys.filter { ($0 as String).hasPrefix(prefix) }
        for key in matchingInFlight {
            inFlight.removeValue(forKey: key)?.task.cancel()
        }
    }

    private func store(_ image: NSImage, forKey key: NSString, isFile: Bool) {
        let cost = Self.bitmapByteCost(of: image)
        cache.setObject(image, forKey: key, cost: cost)
        cachedKeys.insert(key)
        if isFile { fileKeys.insert(key) }
        // Keep tracked key sets strictly bounded to what NSCache still retains.
        if cachedKeys.count > cache.countLimit {
            cachedKeys = cachedKeys.filter { cache.object(forKey: $0) != nil }
            fileKeys = fileKeys.intersection(cachedKeys)
        }
    }

    private static func loadImage(_ image: PluginImage, size: CGFloat, scale: CGFloat) async -> NSImage? {
        switch image {
        case .file(let path):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return await ThumbnailService.shared.generateThumbnail(for: url, size: CGSize(width: size * scale, height: size * scale))
                ?? NSWorkspace.shared.icon(forFile: url.path)
        case .app(let bundleID):
            return autoreleasepool {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            }
        case .url(let url):
            guard let (data, response) = try? await session.data(from: url),
                  !Task.isCancelled,
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  data.count <= Self.maxDownloadSize else { return nil }
            let maxPixels = min(max(Int(ceil(size * scale)), 1), Self.maxRemotePixelSize)
            return await Task.detached(priority: .userInitiated) {
                Self.decodeDownsampledImage(data: data, maxPixelSize: maxPixels)
            }.value
        }
    }

    nonisolated private static func decodeDownsampledImage(data: Data, maxPixelSize: Int) -> NSImage? {
        autoreleasepool {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
                    return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                }
            }
            return NSImage(data: data)
        }
    }

    private static func bitmapByteCost(of image: NSImage) -> Int {
        let repBytes = image.representations.reduce(0) { total, rep in
            guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return total }
            return total + rep.pixelsWide * rep.pixelsHigh * 4
        }
        if repBytes > 0 { return repBytes }
        return max(1, Int(ceil(image.size.width)) * Int(ceil(image.size.height)) * 4)
    }

    private static func isFile(_ image: PluginImage) -> Bool {
        if case .file = image { return true }
        return false
    }

    private static func cacheKey(for image: PluginImage, size: CGFloat) -> NSString {
        "\(image)@\(Int(size))" as NSString
    }
}
