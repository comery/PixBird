import CoreImage
import Foundation

/// Small thread-safe LRU cache for neural denoise results.
///
/// The neural network is slow compared with the creative stages, so its result is cached per
/// (document, rendered pixel extent, network quality): dragging tone/colour/clarity sliders and
/// changing the neural strength only re-blends the cached result instead of re-running inference,
/// while switching between "AI standard" and "AI max" correctly misses and re-runs the other
/// network. `prepare(for:)` purges the cache when a different photo is opened, and the LRU/byte
/// limits keep memory bounded during batch runs where many documents pass through one engine.
final class NeuralDenoiseCache: @unchecked Sendable {

    struct Key: Hashable {
        let documentPath: String
        let width: Int
        let height: Int
        /// Distinguishes source pixels that depend on the edit itself. Preview decodes are
        /// independent of the adjustments, but a full-resolution RAW export maps white
        /// balance/contrast/detail into the decoder, so those go into the key for RAW exports.
        let sourceSignature: Int
        /// Which network produced the pixels ("standard" / "max"). Switching AI quality must
        /// never reuse the other model's result.
        let modelID: String

        init(documentPath: String, extent: CGRect, sourceSignature: Int = 0, modelID: String = "standard") {
            self.documentPath = documentPath
            self.width = Int(extent.width.rounded(.up))
            self.height = Int(extent.height.rounded(.up))
            self.sourceSignature = sourceSignature
            self.modelID = modelID
        }
    }

    private struct Entry {
        let image: CIImage
        let byteCount: Int
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    /// Least recently used first.
    private var order: [Key] = []
    private var totalBytes = 0

    /// Keep the working set small: a preview plus at most a couple of export-size results.
    private let maximumEntryCount = 3
    /// Budget for cached bitmaps (~8 MP each, so this typically holds a preview and one export).
    private let maximumByteCount = 384 * 1024 * 1024

    func value(for key: Key) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return nil }
        touch(key)
        return entry.image
    }

    func contains(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[key] != nil
    }

    func insert(_ image: CIImage, for key: Key) {
        lock.lock()
        defer { lock.unlock() }

        let extent = image.extent
        let byteCount = max(1, Int(extent.width.rounded(.up)) * Int(extent.height.rounded(.up)) * 4)
        // Oversized results (e.g. 45 MP exports) are not worth keeping around: one entry would
        // consume the whole budget and it is unlikely to be rendered again immediately.
        guard byteCount <= maximumByteCount else { return }

        if let existing = entries[key] {
            totalBytes -= existing.byteCount
            entries[key] = nil
            if let index = order.firstIndex(of: key) { order.remove(at: index) }
        }
        entries[key] = Entry(image: image, byteCount: byteCount)
        order.append(key)
        totalBytes += byteCount
        evictIfNeeded()
    }

    func purge() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        order.removeAll()
        totalBytes = 0
    }

    // MARK: - Private

    private func touch(_ key: Key) {
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
    }

    private func evictIfNeeded() {
        while (entries.count > maximumEntryCount || totalBytes > maximumByteCount), let oldest = order.first {
            order.removeFirst()
            if let entry = entries.removeValue(forKey: oldest) {
                totalBytes -= entry.byteCount
            }
        }
    }
}
