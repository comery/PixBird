import CoreGraphics
import Foundation
import ImageIO
import Vision

enum FocusSource: String {
    case camera
    case subject
    case center

    var labelKey: String {
        switch self {
        case .camera: return "cull.focus.source.camera"
        case .subject: return "cull.focus.source.subject"
        case .center: return "cull.focus.source.center"
        }
    }
}

struct FocusDetection: Equatable {
    /// Normalised focus point in displayed image coordinates (top-left origin).
    var point: CGPoint
    /// Normalised width/height of the camera focus frame.
    var frameSize: CGSize
    var source: FocusSource
}

/// Reads the camera's autofocus point and falls back to a Vision saliency-based subject point.
///
/// Sony stores `FocusLocation` (MakerNote 0x2027: image width, image height, x, y) and
/// `FocusFrameSize` (0x2037: width, height, ...) in its MakerNotes. We parse that small TIFF
/// IFD directly; for cameras/files without these tags Vision attention saliency picks a likely
/// subject instead. This means the box is automatic, not placed by the user.
enum FocusDetector {
    // MARK: Camera MakerNote

    static func cameraFocus(for url: URL, orientation: Int) -> FocusDetection? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let maker = findSonyMakerNote(in: data) else { return nil }
        let base = maker.offset
        let tiffBase = maker.tiffBase
        let little = maker.littleEndian
        func u16(_ offset: Int) -> UInt16 {
            guard offset >= 0, offset + 2 <= data.count else { return 0 }
            let b0 = UInt16(data[offset]), b1 = UInt16(data[offset + 1])
            return little ? (b0 | b1 << 8) : (b0 << 8 | b1)
        }
        func u32(_ offset: Int) -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else { return 0 }
            let bytes = [data[offset], data[offset + 1], data[offset + 2], data[offset + 3]].map(UInt32.init)
            return little
                ? (bytes[0] | bytes[1] << 8 | bytes[2] << 16 | bytes[3] << 24)
                : (bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3])
        }

        let entryCount = Int(u16(base + 12))
        guard entryCount > 0, entryCount < 2000 else { return nil }
        var location: [Int] = []
        var frameSize: [Int] = []
        for index in 0..<entryCount {
            let entry = base + 14 + index * 12
            guard entry + 12 <= data.count else { break }
            let tag = u16(entry)
            let type = u16(entry + 2)
            let count = Int(u32(entry + 4))
            guard count > 0, count < 64 else { continue }
            let size = typeSize(type) * count
            let valueOffset: Int
            if size <= 4 {
                valueOffset = entry + 8
            } else {
                valueOffset = tiffBase + Int(u32(entry + 8))
            }
            guard valueOffset + size <= data.count else { continue }
            var values: [Int] = []
            if tag == 0x2037, type == 7, count >= 4 {
                // Sony stores FocusFrameSize as undef[6] read as int16u[3].
                values = (0..<min(count, 6) / 2).map { Int(u16(valueOffset + $0 * 2)) }
            } else {
                for i in 0..<count {
                    switch type {
                    case 3: values.append(Int(u16(valueOffset + i * 2)))
                    case 4: values.append(Int(u32(valueOffset + i * 4)))
                    case 7: values.append(Int(data[valueOffset + i]))
                    default: break
                    }
                }
            }
            if tag == 0x2027, values.count >= 4, location.isEmpty {
                location = values
            } else if tag == 0x2037, values.count >= 2, frameSize.isEmpty {
                frameSize = values
            }
        }
        guard location.count >= 4 else { return nil }
        let imageWidth = max(location[0], 1)
        let imageHeight = max(location[1], 1)
        var point = CGPoint(x: CGFloat(location[2]) / CGFloat(imageWidth),
                            y: CGFloat(location[3]) / CGFloat(imageHeight))
        point = orient(point, orientation: orientation)
        var frame = CGSize(width: 0.08, height: 0.08)
        if frameSize.count >= 2 {
            frame = CGSize(width: CGFloat(frameSize[0]) / CGFloat(imageWidth),
                           height: CGFloat(frameSize[1]) / CGFloat(imageHeight))
            if orientation == 5 || orientation == 6 || orientation == 7 || orientation == 8 {
                frame = CGSize(width: frame.height, height: frame.width)
            }
        }
        return FocusDetection(point: clamp(point), frameSize: frame, source: .camera)
    }

    static func orientation(for url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let value = properties[kCGImagePropertyOrientation] as? NSNumber else { return 1 }
        return value.intValue
    }

    private static func findSonyMakerNote(in data: Data) -> (offset: Int, tiffBase: Int, littleEndian: Bool)? {
        let markers = ["SONY DSC ", "SONY CAM ", "SONY MOBILE"]
        let searchLimit = min(data.count, 2_000_000)
        for marker in markers {
            guard let markerData = marker.data(using: .ascii),
                  let range = data.range(of: markerData, in: 0..<searchLimit) else { continue }
            let offset = range.lowerBound
            guard offset + 16 <= data.count else { continue }
            let tiffBase: Int
            if let tiff = data.range(of: Data([0x49, 0x49, 0x2a, 0x00]), in: 0..<offset)?.lowerBound {
                tiffBase = tiff
            } else if let tiff = data.range(of: Data([0x4d, 0x4d, 0x00, 0x2a]), in: 0..<offset)?.lowerBound {
                tiffBase = tiff
            } else {
                tiffBase = 0
            }
            let b0 = UInt16(data[offset + 12]), b1 = UInt16(data[offset + 13])
            let little: Bool
            let count: UInt16
            if b0 <= 0x00ff, b0 > 0, b1 <= 0x00ff {
                little = true
                count = b0 | b1 << 8
            } else {
                little = false
                count = b0 << 8 | b1
            }
            guard count > 0, count < 2000 else { continue }
            return (offset, tiffBase, little)
        }
        return nil
    }

    private static func typeSize(_ type: UInt16) -> Int {
        switch type {
        case 1, 2, 6, 7: return 1
        case 3, 8: return 2
        case 4, 9, 11: return 4
        case 5, 10, 12: return 8
        default: return 1
        }
    }

    private static func orient(_ point: CGPoint, orientation: Int) -> CGPoint {
        switch orientation {
        case 2: return CGPoint(x: 1 - point.x, y: point.y)
        case 3: return CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 4: return CGPoint(x: point.x, y: 1 - point.y)
        case 5: return CGPoint(x: point.y, y: point.x)
        case 6: return CGPoint(x: 1 - point.y, y: point.x)
        case 7: return CGPoint(x: 1 - point.y, y: 1 - point.x)
        case 8: return CGPoint(x: point.y, y: 1 - point.x)
        default: return point
        }
    }

    private static func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0.01), 0.99), y: min(max(point.y, 0.01), 0.99))
    }

    // MARK: Subject fallback

    static func subjectFocus(in image: CGImage) -> FocusDetection? {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first as? VNSaliencyImageObservation,
              let objects = observation.salientObjects, !objects.isEmpty else { return nil }
        let best = objects.max { lhs, rhs in
            lhs.boundingBox.width * lhs.boundingBox.height < rhs.boundingBox.width * rhs.boundingBox.height
        }
        guard let best else { return nil }
        let box = best.boundingBox
        let point = CGPoint(x: box.midX, y: 1 - box.midY)
        // Camera-style box: a compact frame around the salient subject, not its whole bounds.
        let frame = CGSize(width: 0.08, height: 0.08)
        return FocusDetection(point: clamp(point), frameSize: frame, source: .subject)
    }

    static func centerFocus() -> FocusDetection {
        FocusDetection(point: CGPoint(x: 0.5, y: 0.5),
                       frameSize: CGSize(width: 0.08, height: 0.08),
                       source: .center)
    }
}
