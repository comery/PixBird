import CoreImage
import Foundation
import ImageIO

/// RAW decode support built around `CIRAWFilter`.
///
/// * The interactive preview uses one cached filter per document, configured with a
///   `scaleFactor` that brings the long edge to ~2400 px and with draft mode disabled, so it
///   stays sharp enough to judge noise and detail.
/// * Export creates a full-resolution filter on demand and maps the noise-reduction, detail,
///   sharpness, contrast and white-balance settings into the RAW decoder where the camera
///   metadata supports them. Whatever could not be mapped is reported back so the Core Image
///   pipeline can apply it afterwards (never twice).
/// * Every property is guarded by its `is…Supported` flag, so unsupported RAW files simply
///   fall back to the generic pipeline instead of crashing.
final class RAWSupport: @unchecked Sendable {

    /// Which adjustment groups were applied inside the RAW decoder. The caller must not apply
    /// those stages again.
    struct MappedAdjustments: OptionSet {
        let rawValue: Int
        static let luminanceNoiseReduction = MappedAdjustments(rawValue: 1 << 0)
        static let colorNoiseReduction = MappedAdjustments(rawValue: 1 << 1)
        static let detail = MappedAdjustments(rawValue: 1 << 2)
        static let sharpness = MappedAdjustments(rawValue: 1 << 3)
        static let contrast = MappedAdjustments(rawValue: 1 << 4)
        static let whiteBalance = MappedAdjustments(rawValue: 1 << 5)
    }

    /// A decoded full-resolution RAW image plus the adjustments already consumed by the decoder.
    struct FullResolution {
        let image: CIImage
        let mapped: MappedAdjustments
        /// Keeps the underlying RAW filter alive for as long as the image is rendered.
        let retainedFilter: CIRAWFilter?
    }

    private let context: CIContext
    private let lock = NSLock()
    private var cachedURL: URL?
    private var cachedFilter: CIRAWFilter?
    private var cachedPreview: CIImage?

    /// Longest preview edge we ask the RAW decoder for. Matches the app's preview dimension.
    static let previewLongEdge: CGFloat = 2400

    init(context: CIContext) {
        self.context = context
    }

    // MARK: - Lifecycle

    /// Called when a document is opened; releases the previous document's RAW decoder.
    /// Uses a try-lock: if a background preview render is currently decoding, the lazy URL
    /// check inside `previewImage` will release the cache anyway, and the main thread must
    /// never wait on the decoder.
    func prepare(for document: PhotoDocument) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        if cachedURL != document.info.url {
            cachedURL = document.info.url
            cachedFilter = nil
            cachedPreview = nil
        }
    }

    // MARK: - Preview

    /// Cached, orientation-normalised RAW preview at roughly `previewLongEdge` pixels.
    /// The filter is configured once and never mutated afterwards, so the returned image is
    /// safe to render from multiple threads.
    func previewImage(for document: PhotoDocument, maxDimension: CGFloat) -> CIImage? {
        guard document.isRAW else { return nil }
        lock.lock()
        defer { lock.unlock() }

        if cachedURL != document.info.url {
            cachedURL = document.info.url
            cachedFilter = nil
            cachedPreview = nil
        }
        if let cachedPreview {
            return cachedPreview
        }

        // Decode once at (at least) the spec's ~2400 px long edge. Requests for smaller
        // previews are downscaled by the pipeline; this keeps the cached decoder resolution
        // stable, so dragging sliders never re-decodes the RAW file.
        guard let filter = Self.makeFilter(for: document, scaleFactor: 1) else { return nil }
        let native = filter.nativeSize
        let nativeLongest = max(native.width, native.height)
        if nativeLongest > 0 {
            let target = max(maxDimension, Self.previewLongEdge)
            filter.scaleFactor = min(1, Float(target / nativeLongest))
        }
        guard let output = filter.outputImage else { return nil }

        // Bake the decode into a 16-bit image once. Rendering the RAW filter's CIImage directly
        // on every slider change can re-run parts of the RAW conversion; a cached bitmap makes
        // interactive edits cheap while keeping plenty of precision for the tone curve.
        let normalised = Self.zeroOrigin(output)
        guard let decoded = context.createCGImage(
            normalised,
            from: normalised.extent,
            format: .RGBA16,
            colorSpace: ProcessingEngine.workingColorSpace
        ) else {
            cachedFilter = filter
            cachedPreview = normalised
            return cachedPreview
        }

        cachedFilter = filter
        cachedPreview = CIImage(cgImage: decoded)
        return cachedPreview
    }

    // MARK: - Export

    /// Full-resolution decode with the edit mapped into the RAW decoder where supported.
    func fullResolutionImage(for document: PhotoDocument, adjustments: Adjustments) -> FullResolution? {
        guard document.isRAW else { return nil }
        guard let filter = Self.makeFilter(for: document, scaleFactor: 1) else { return nil }
        let mapped = Self.map(adjustments.clamped(), onto: filter)
        guard let output = filter.outputImage else { return nil }
        return FullResolution(
            image: Self.zeroOrigin(output),
            mapped: mapped,
            retainedFilter: filter
        )
    }

    // MARK: - Filter creation

    private static func makeFilter(for document: PhotoDocument, scaleFactor: Float) -> CIRAWFilter? {
        guard let filter = CIRAWFilter(imageURL: document.info.url) else { return nil }
        filter.scaleFactor = max(0.01, min(1, scaleFactor))
        filter.isDraftModeEnabled = false
        // CIRAWFilter sometimes ignores the EXIF orientation; normalise it without double
        // rotating landscape files.
        PhotoDocument.normaliseRAWOrientation(
            filter,
            metadataOrientation: metadataOrientation(of: document.info.url)
        )
        return filter
    }

    private static func metadataOrientation(of url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let value = properties[kCGImagePropertyOrientation] as? NSNumber else {
            return 1
        }
        return value.intValue
    }

    // MARK: - Adjustment mapping

    private static func map(_ a: Adjustments, onto filter: CIRAWFilter) -> MappedAdjustments {
        var mapped: MappedAdjustments = []

        // AI denoise runs on the decoder's output (post-demosaic sRGB pixels), so the RAW decoder
        // must not pre-denoise/enhance what the network sees: the two would fight each other and
        // the network's noise model expects un-pre-processed detail. Note this is still a
        // demosaiced image — PixBird has no Bayer-domain access. Fast mode keeps mapping the
        // classic NR/detail/sharpness settings exactly as before.
        let servesNeuralDenoise = a.denoiseMode == .neural

        if servesNeuralDenoise {
            // CIRAWFilter applies its own default noise reduction even when the app never maps
            // the sliders. That would double-denoise ahead of the network, so zero only the
            // denoising. Capture detail and sharpness are NOT denoising: switching them off as
            // well made the network input visibly soft (especially on clean low-ISO RAW, where
            // the decoder's default detail pass is most of the perceived micro-contrast), so they
            // keep their normal values below and are mapped as usual.
            if filter.isLuminanceNoiseReductionSupported {
                filter.luminanceNoiseReductionAmount = 0
            }
            if filter.isColorNoiseReductionSupported {
                filter.colorNoiseReductionAmount = 0
            }
        }

        if a.denoiseEnabled && !servesNeuralDenoise {
            if filter.isLuminanceNoiseReductionSupported {
                filter.luminanceNoiseReductionAmount = Float(a.luminanceNR / 100.0)
                mapped.insert(.luminanceNoiseReduction)
            }
            if filter.isColorNoiseReductionSupported {
                filter.colorNoiseReductionAmount = Float(a.chromaNR / 100.0)
                mapped.insert(.colorNoiseReduction)
            }
        }
        if filter.isDetailSupported {
            // 0 = no enhancement, 3 = maximum; 1.5 is a natural "mid" detail amount.
            filter.detailAmount = Float(min(3, max(0, (a.detailPreserve / 100.0) * 1.5)))
            mapped.insert(.detail)
        }
        if filter.isSharpnessSupported {
            // Capture sharpening only; output sharpening still happens in the pipeline.
            filter.sharpnessAmount = Float(min(1, max(0, a.sharpenAmount / 100.0 * 0.5)))
            mapped.insert(.sharpness)
        }
        if filter.isContrastSupported {
            // Only a light global contrast stretch; the real contrast lives in the tone curve.
            filter.contrastAmount = Float(1.0 + (a.contrast / 100.0) * 0.1)
            mapped.insert(.contrast)
        }

        // White balance: only touched when the decoder exposes a valid as-shot neutral and the
        // properties are actually settable. Otherwise the pipeline's CITemperatureAndTint is
        // used instead.
        let baseTemperature = filter.neutralTemperature
        let baseTint = filter.neutralTint
        let canSetTemperature = filter.responds(to: NSSelectorFromString("setNeutralTemperature:"))
        let canSetTint = filter.responds(to: NSSelectorFromString("setNeutralTint:"))
        if baseTemperature > 0, canSetTemperature {
            // Positive slider = warmer image: raise the neutral temperature (assume a cooler
            // illuminant, which warms the rendering).
            let target = baseTemperature + Float(a.temperature / 100.0) * 2500
            filter.neutralTemperature = min(50_000, max(2_000, target))
            if canSetTint {
                // Positive slider = magenta: CIRAWFilter's tint axis is green positive.
                let tint = baseTint - Float(a.tint / 100.0) * 60
                filter.neutralTint = min(150, max(-150, tint))
            }
            mapped.insert(.whiteBalance)
        }

        return mapped
    }

    // MARK: - Helpers

    private static func zeroOrigin(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.origin != .zero else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
    }
}
