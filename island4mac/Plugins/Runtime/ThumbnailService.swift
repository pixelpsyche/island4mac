import Foundation
import AppKit
import Darwin
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Service for generating thumbnails for files
final class ThumbnailService: @unchecked Sendable {
    static let shared = ThumbnailService()

    private let cache = NSCache<NSURL, NSImage>()
    private let thumbnailSize = CGSize(width: 128, height: 128)
    private let maxPixelSize = 128
    private let queue = DispatchQueue(label: "island4mac.thumbnail", qos: .userInitiated)

    private init() {
        cache.countLimit = 24
        cache.totalCostLimit = 6 * 1024 * 1024 // 6 MB
    }

    // MARK: - Public API

    func generateThumbnail(for url: URL, completion: @escaping @Sendable (NSImage?) -> Void) {
        // Check cache first
        if let cached = cache.object(forKey: url as NSURL) {
            completion(cached)
            return
        }

        queue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let thumbnail = autoreleasepool {
                self.generateThumbnailSync(for: url)
            }

            if let thumbnail {
                let cost = Self.bitmapByteCost(of: thumbnail)
                self.cache.setObject(thumbnail, forKey: url as NSURL, cost: cost)
            }

            DispatchQueue.main.async {
                completion(thumbnail)
            }
        }
    }

    func generateThumbnail(for url: URL) async -> NSImage? {
        await withCheckedContinuation { continuation in
            generateThumbnail(for: url) { image in
                continuation.resume(returning: image)
            }
        }
    }

    func generateThumbnail(for url: URL, size: CGSize) async -> NSImage? {
        // Use default thumbnail generation so the URL-keyed cache remains bounded and consistent
        await generateThumbnail(for: url)
    }

    // MARK: - Synchronous Generation

    private func generateThumbnailSync(for url: URL) -> NSImage? {
        // Prefer ImageIO for image files to avoid spinning up the QuickLook daemon for plain images
        if Self.isImageFile(url), let imageIOThumbnail = generateImageIOThumbnail(for: url) {
            return imageIOThumbnail
        }

        // Fall back to QuickLook thumbnail
        if let qlThumbnail = generateQuickLookThumbnail(for: url) {
            return qlThumbnail
        }

        // Fall back to icon
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private static func isImageFile(_ url: URL) -> Bool {
        guard !url.pathExtension.isEmpty,
              let type = UTType(filenameExtension: url.pathExtension) else {
            return false
        }
        return type.conforms(to: .image)
    }

    private func generateImageIOThumbnail(for url: URL) -> NSImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private func generateQuickLookThumbnail(for url: URL) -> NSImage? {
        // Use scale 1.0 so pixel dimensions stay strictly bounded at 128x128 (<= 64 KB RGBA)
        // and avoid touching MainActor-isolated NSScreen.main from the background queue.
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: thumbnailSize,
            scale: 1.0,
            representationTypes: .thumbnail
        )

        var thumbnail: NSImage?
        let semaphore = DispatchSemaphore(value: 0)

        QLThumbnailGenerator.shared.generateRepresentations(for: request) { rep, _, _ in
            if let rep {
                thumbnail = rep.nsImage
            }
            semaphore.signal()
        }

        _ = semaphore.wait(timeout: .now() + 2.0)
        return thumbnail
    }

    private static func bitmapByteCost(of image: NSImage) -> Int {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return max(cgImage.width * cgImage.height * 4, 1)
        }
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return rep.pixelsWide * rep.pixelsHigh * 4
        }
        let width = max(Int(ceil(image.size.width)), 1)
        let height = max(Int(ceil(image.size.height)), 1)
        return width * height * 4
    }

    // MARK: - Cache Management

    func clearCache() {
        cache.removeAllObjects()
    }

    func purgeForIdle() {
        cache.removeAllObjects()
        malloc_zone_pressure_relief(nil, 0)
    }
}
