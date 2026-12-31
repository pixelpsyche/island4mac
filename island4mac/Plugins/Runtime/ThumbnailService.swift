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
    private let inFlightLock = NSLock()
    private var inFlight: [NSURL: [@Sendable (NSImage?) -> Void]] = [:]

    private init() {
        cache.countLimit = 24
        cache.totalCostLimit = 6 * 1024 * 1024 // 6 MB
    }

    // MARK: - Public API

    func generateThumbnail(for url: URL, completion: @escaping @Sendable (NSImage?) -> Void) {
        let key = url as NSURL
        // Check cache first
        if let cached = cache.object(forKey: key) {
            completion(cached)
            return
        }

        // Coalesce concurrent requests for the same URL and drop the entry as soon as generation completes.
        inFlightLock.lock()
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            inFlightLock.unlock()
            return
        }
        inFlight[key] = [completion]
        inFlightLock.unlock()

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
                self.cache.setObject(thumbnail, forKey: key, cost: cost)
            }

            self.inFlightLock.lock()
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.inFlightLock.unlock()

            DispatchQueue.main.async {
                for callback in callbacks {
                    callback(thumbnail)
                }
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
        autoreleasepool {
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

        final class ResultBox: @unchecked Sendable {
            let lock = NSLock()
            var image: NSImage?
        }

        let box = ResultBox()
        let semaphore = DispatchSemaphore(value: 0)

        // generateBestRepresentation fires strictly once, avoiding multi-callback races from generateRepresentations.
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            autoreleasepool {
                if let rep {
                    let img = rep.nsImage
                    box.lock.lock()
                    box.image = img
                    box.lock.unlock()
                }
            }
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + 2.0) == .timedOut {
            QLThumbnailGenerator.shared.cancel(request)
        }
        box.lock.lock()
        let result = box.image
        box.lock.unlock()
        return result
    }

    private static func bitmapByteCost(of image: NSImage) -> Int {
        let repBytes = image.representations.reduce(0) { total, rep in
            guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return total }
            return total + rep.pixelsWide * rep.pixelsHigh * 4
        }
        if repBytes > 0 { return repBytes }
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return max(cgImage.width * cgImage.height * 4, 1)
        }
        let width = max(Int(ceil(image.size.width)), 1)
        let height = max(Int(ceil(image.size.height)), 1)
        return width * height * 4
    }

    // MARK: - Cache Management

    func hasCachedThumbnail(for url: URL) -> Bool {
        cache.object(forKey: url as NSURL) != nil
    }

    var inFlightCount: Int {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return inFlight.count
    }

    func removeThumbnail(for url: URL) {
        cache.removeObject(forKey: url as NSURL)
    }

    func clearCache() {
        cache.removeAllObjects()
    }

    func purgeForIdle() {
        cache.removeAllObjects()
        malloc_zone_pressure_relief(nil, 0)
    }
}
