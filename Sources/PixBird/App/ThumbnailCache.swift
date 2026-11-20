import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Thumbnails for the recent-files library and the batch queue.
///
/// - Library thumbnails are persisted as small JPEGs next to the library index, keyed by the
///   photo's path, so the home page fills instantly on later launches.
/// - Batch rows and drag previews use the cheap ImageIO thumbnail path (embedded thumbnail or a
///   single draft decode, never a full-resolution render).
///
/// The in-memory cache is a bounded LRU: at most `maxEntries` images or `maxBytes` of pixel data,
/// whichever is reached first, and the oldest entries are evicted. A batch queue of 100+ rows
/// therefore stays in the tens of megabytes instead of retaining one thumbnail per file for the
/// lifetime of the process. Persisted library thumbnails evicted from memory are simply re-read
/// from disk on the next visit.
///
/// The cache is safe to use from any thread; `CGImage` creation is serialised through `CIContext`
/// and all dictionary mutation happens under `lock`.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    /// Cap by number of images and by pixel-data size. Queue thumbnails are ~0.2 MB each at the
    /// default 220 px; library thumbnails are ~1 MB at 520 px. 48 MB covers a full batch queue and
    /// a screenful of library rows while keeping the process comfortably bounded.
    private static let maxEntries = 200
    private static let maxBytes = 48 * 1024 * 1024

    private let context: CIContext
    private let lock = NSLock()
    private var memory: [String: CGImage] = [:]
    /// Cost (bytes) of each cached image so the byte budget can be enforced without re-measuring.
    private var costs: [String: Int] = [:]
    /// Insertion order, least recently used first.
    private var order: [String] = []

    private init() {
        context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            .cacheIntermediates: false
        ])
    }

    // MARK: Keys

    /// Stable, filesystem-safe key for a photo path.
    static func key(for url: URL) -> String {
        let data = Data(url.standardizedFileURL.path.utf8)
        let digest = SHA256.hash(data: data)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Bounded cache

    /// Test/diagnostic hook: number of images currently retained.
    var memoryEntryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return memory.count
    }

    /// Test/diagnostic hook: approximate retained pixel-data size in bytes.
    var memoryCostBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return costs.values.reduce(0, +)
    }

    private func cachedImage(for key: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let image = memory[key] else { return nil }
        touchLocked(key)
        return image
    }

    private func store(_ image: CGImage, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        if memory[key] == nil {
            let cost = image.height * image.bytesPerRow
            costs[key] = cost
        }
        memory[key] = image
        touchLocked(key)
        trimLocked()
    }

    /// Must be called with `lock` held.
    private func touchLocked(_ key: String) {
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
    }

    /// Must be called with `lock` held. Evicts least-recently-used entries until both budgets fit.
    private func trimLocked() {
        var total = costs.values.reduce(0, +)
        while (memory.count > Self.maxEntries || total > Self.maxBytes), !order.isEmpty {
            let oldest = order.removeFirst()
            if let cost = costs.removeValue(forKey: oldest) {
                total -= cost
            }
            memory.removeValue(forKey: oldest)
        }
    }

    // MARK: Library thumbnails (persisted)

    /// Renders `previewBase` to a small JPEG inside the thumbnails directory.
    /// Returns the file name (relative to `AppPaths.thumbnailsDirectory`) or nil on failure.
    @discardableResult
    func storeLibraryThumbnail(from previewBase: CIImage, for photoURL: URL, maxPixel: CGFloat = 520) -> String? {
        guard AppPaths.prepare(), let directory = AppPaths.thumbnailsDirectory else { return nil }
        let name = "thumb-\(Self.key(for: photoURL)).jpg"
        let fileURL = directory.appendingPathComponent(name)
        guard let cgImage = makeThumbnail(from: previewBase, maxPixel: maxPixel) else { return nil }
        guard let destination = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.82
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return name
    }

    /// Loads a persisted library thumbnail, if present.
    func libraryThumbnail(named name: String) -> CGImage? {
        if let cached = cachedImage(for: name) { return cached }

        guard let directory = AppPaths.thumbnailsDirectory else { return nil }
        let fileURL = directory.appendingPathComponent(name)
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        store(image, for: name)
        return image
    }

    /// Renders an arbitrary CIImage into a CGImage with a bounded long edge.
    func makeThumbnail(from image: CIImage, maxPixel: CGFloat) -> CGImage? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let longest = max(extent.width, extent.height)
        let scale = longest > maxPixel ? maxPixel / longest : 1
        let scaled: CIImage
        if scale < 1, let filter = CIFilter(name: "CILanczosScaleTransform") {
            filter.setValue(image, forKey: kCIInputImageKey)
            filter.setValue(scale, forKey: kCIInputScaleKey)
            filter.setValue(1, forKey: kCIInputAspectRatioKey)
            scaled = filter.outputImage ?? image
        } else {
            scaled = image
        }
        let rect = scaled.extent
        return context.createCGImage(scaled, from: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    // MARK: Queue thumbnails (cheap, not persisted)

    /// Quick thumbnail straight from an image file (embedded thumbnail + transform, or one draft
    /// decode when the file has none). Returns nil for unreadable files; callers show a placeholder.
    func thumbnail(forImageAt url: URL, maxPixel: CGFloat = 220) -> CGImage? {
        let cacheKey = "q-\(Self.key(for: url))-\(Int(maxPixel))"
        if let cached = cachedImage(for: cacheKey) { return cached }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        store(image, for: cacheKey)
        return image
    }

    /// Renders an `NSImage`-friendly thumbnail for a photo document (used when adding batch items
    /// after a document has already been decoded).
    func thumbnail(for document: PhotoDocument, maxPixel: CGFloat = 220) -> CGImage? {
        thumbnail(forImageAt: document.info.url, maxPixel: maxPixel)
    }

    func clearMemory() {
        lock.lock()
        memory.removeAll()
        costs.removeAll()
        order.removeAll()
        lock.unlock()
    }
}
