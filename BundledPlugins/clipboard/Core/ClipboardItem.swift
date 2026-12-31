import Foundation
import CryptoKit

/// One thing you copied: text, a link, code or a picture, and the app it came from.
/// Image bytes are stored on disk (`Images/<id>.png`), never retained in memory or `history.json`.
struct ClipboardItem: Identifiable, Codable, Equatable {
    let id: UUID
    let content: String
    let type: ItemType
    let timestamp: Date
    let sourceBundleID: String?
    let sourceAppName: String?
    /// Short SHA-256 hex digest of an image item's bytes, for O(1) duplicate checks without reading disk.
    let imageDigest: String?
    /// Location of the persisted PNG file on disk (not encoded into JSON; resolved from `ClipboardStore.imageFolder`).
    var imageFileURL: URL?

    enum ItemType: String, Codable {
        case text, image, url, code
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, type, timestamp, sourceBundleID, sourceAppName, imageDigest
    }

    /// Reads the item's image bytes lazily from disk; never caches decoded image data in RAM.
    var imageData: Data? {
        guard type == .image, let imageFileURL else { return nil }
        return try? Data(contentsOf: imageFileURL)
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    var relativeTime: String {
        Self.relativeDateFormatter.localizedString(for: timestamp, relativeTo: Date())
    }

    static func == (lhs: ClipboardItem, rhs: ClipboardItem) -> Bool {
        lhs.id == rhs.id
    }

    init(
        id: UUID = UUID(),
        content: String,
        type: ItemType,
        timestamp: Date = Date(),
        sourceBundleID: String?,
        sourceAppName: String?,
        imageDigest: String? = nil,
        imageFileURL: URL? = nil
    ) {
        self.id = id
        self.content = content
        self.type = type
        self.timestamp = timestamp
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.imageDigest = imageDigest
        self.imageFileURL = imageFileURL
    }

    static func digest(for data: Data) -> String {
        SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
