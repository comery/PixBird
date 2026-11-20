import AppKit
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Photo metadata

struct PhotoInfo: Equatable {
    var url: URL
    var filename: String
    var pixelWidth: Int
    var pixelHeight: Int
    var isRAW: Bool
    var cameraModel: String?
    var lensModel: String?
    var iso: Int?
    var exposureTime: Double?
    var aperture: Double?
    var focalLength: Double?
    var capturedAt: Date?
    var fileSize: Int64?

    var dimensionsLabel: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    var fileSizeLabel: String {
        guard let fileSize else { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    /// "Sony A7 IV · 35mm · f/1.8 · 1/250s · ISO 400"
    var captureSummary: String {
        var parts: [String] = []
        if let cameraModel, !cameraModel.isEmpty { parts.append(cameraModel) }
        if let focalLength, focalLength > 0 { parts.append("\(Int(focalLength.rounded()))mm") }
        if let aperture, aperture > 0 { parts.append(String(format: "f/%.1f", aperture)) }
        if let exposureTime, exposureTime > 0 {
            if exposureTime >= 1 {
                parts.append(String(format: "%.1fs", exposureTime))
            } else {
                parts.append("1/\(Int((1 / exposureTime).rounded()))s")
            }
        }
        if let iso, iso > 0 { parts.append("ISO \(iso)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Photo document

/// A decoded photo. Holds a fast preview base plus a lazily decoded full-resolution image.
/// Immutable once constructed; safe to hand to background render tasks.
final class PhotoDocument: @unchecked Sendable {
    /// Longest edge used for the interactive preview base.
    static let previewBaseMaxDimension: CGFloat = 2200

    let info: PhotoInfo
    let isRAW: Bool
    /// Oriented, downscaled image used as the input for every interactive preview render.
    let previewBase: CIImage

    private let fullImageLock = NSLock()
    private var cachedFullImage: CIImage?

    private init(info: PhotoInfo, isRAW: Bool, previewBase: CIImage) {
        self.info = info
        self.isRAW = isRAW
        self.previewBase = previewBase
    }

    // MARK: Loading

    static func isRawExtension(_ ext: String) -> Bool {
        let rawExtensions: Set<String> = [
            "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "dng", "orf", "rw2",
            "raf", "raw", "pef", "ptx", "erf", "mef", "mos", "mrw", "x3f", "iiq", "3fr",
            "fff", "srw", "rwl", "kdc", "dcr", "gpr", "braw", "r3d", "ari", "cap", "cine"
        ]
        return rawExtensions.contains(ext.lowercased())
    }

    static let supportedContentTypes: [UTType] = {
        var types: [UTType] = [.image, .jpeg, .png, .tiff, .heic, .heif]
        if let raw = UTType("public.camera-raw-image") { types.append(raw) }
        return types
    }()

    static func load(url: URL) throws -> PhotoDocument {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PhotoLoadError.fileNotFound
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw PhotoLoadError.unreadable
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        // RAW files need Core Image's RAW decoder; CIRAWFilter also accepts plain images, so the
        // extension is part of the detection.
        let rawFilter = Self.isRawExtension(url.pathExtension) ? CIRAWFilter(imageURL: url) : nil
        let isRAW = rawFilter != nil

        let displayWidth: Int
        let displayHeight: Int
        if isRAW, let rawFilter {
            let native = rawFilter.nativeSize
            let rotated = orientation >= 5 && orientation <= 8
            displayWidth = Int((rotated ? native.height : native.width).rounded())
            displayHeight = Int((rotated ? native.width : native.height).rounded())
        } else if orientation >= 5 && orientation <= 8 {
            displayWidth = pixelHeight
            displayHeight = pixelWidth
        } else {
            displayWidth = pixelWidth
            displayHeight = pixelHeight
        }

        let previewBase: CIImage
        if let rawFilter {
            let longestEdge = max(rawFilter.nativeSize.width, rawFilter.nativeSize.height)
            let scale = longestEdge > 0 ? min(1, previewBaseMaxDimension / longestEdge) : 1
            rawFilter.scaleFactor = Float(scale)
            rawFilter.isDraftModeEnabled = false
            Self.normaliseRAWOrientation(rawFilter, metadataOrientation: orientation)
            guard let output = rawFilter.outputImage else {
                throw PhotoLoadError.unreadable
            }
            previewBase = output
        } else {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: previewBaseMaxDimension,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                throw PhotoLoadError.unreadable
            }
            previewBase = CIImage(cgImage: thumbnail)
        }

        var info = PhotoInfo(
            url: url,
            filename: url.lastPathComponent,
            pixelWidth: displayWidth,
            pixelHeight: displayHeight,
            isRAW: isRAW
        )
        info.cameraModel = tiff[kCGImagePropertyTIFFModel] as? String
        info.lensModel = exif[kCGImagePropertyExifLensModel] as? String
        info.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue
        if let exposure = exif[kCGImagePropertyExifExposureTime] as? NSNumber {
            info.exposureTime = exposure.doubleValue
        }
        if let aperture = exif[kCGImagePropertyExifFNumber] as? NSNumber {
            info.aperture = aperture.doubleValue
        }
        if let focal = exif[kCGImagePropertyExifFocalLength] as? NSNumber {
            info.focalLength = focal.doubleValue
        }
        if let dateString = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            info.capturedAt = formatter.date(from: dateString)
        }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber {
            info.fileSize = size.int64Value
        }

        return PhotoDocument(info: info, isRAW: isRAW, previewBase: previewBase)
    }

    // MARK: Full resolution

    /// Full-resolution, orientation-normalised source image. Decoded on first request and cached.
    /// Used for export and for the sharpest 100% previews.
    func fullResolutionImage() -> CIImage? {
        fullImageLock.lock()
        defer { fullImageLock.unlock() }
        if let cachedFullImage { return cachedFullImage }

        let image: CIImage?
        if let rawFilter = CIRAWFilter(imageURL: info.url) {
            rawFilter.scaleFactor = 1
            rawFilter.isDraftModeEnabled = false
            let metadataOrientation = (CGImageSourceCreateWithURL(info.url as CFURL, nil).flatMap {
                CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]
            }?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            Self.normaliseRAWOrientation(rawFilter, metadataOrientation: metadataOrientation)
            image = rawFilter.outputImage
        } else {
            image = CIImage(
                contentsOf: info.url,
                options: [.applyOrientationProperty: true, .cacheImmediately: false]
            )
        }
        cachedFullImage = image
        return image
    }

    /// CIRAWFilter does not always apply the EXIF orientation to `outputImage` (behaviour depends on
    /// the camera file). Detect the un-rotated case from the output aspect ratio and ask the filter
    /// to rotate. This keeps portrait RAW files upright without double-rotating landscape ones.
    static func normaliseRAWOrientation(_ filter: CIRAWFilter, metadataOrientation: Int) {
        guard metadataOrientation >= 5, metadataOrientation <= 8 else { return }
        let native = filter.nativeSize
        guard native.width > 0, native.height > 0 else { return }
        guard let extent = filter.outputImage?.extent, extent.width > 0, extent.height > 0 else { return }
        let nativeLandscape = native.width >= native.height
        let outputLandscape = extent.width >= extent.height
        if nativeLandscape == outputLandscape {
            filter.orientation = CGImagePropertyOrientation(rawValue: UInt32(metadataOrientation)) ?? .up
        }
    }

    /// Releases the cached full-resolution decode so long batch runs stay within memory.
    func releaseCachedImages() {
        fullImageLock.lock()
        cachedFullImage = nil
        fullImageLock.unlock()
    }

    /// Size (in pixels) of the full resolution image after orientation.
    var nativeSize: CGSize {
        CGSize(width: info.pixelWidth, height: info.pixelHeight)
    }
}

enum PhotoLoadError: LocalizedError {
    case fileNotFound
    case unreadable

    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return L.t("error.fileNotFound")
        case .unreadable:
            return L.t("error.unreadable")
        }
    }
}
