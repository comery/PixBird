import CoreGraphics
import Foundation
import LibRawBridge

/// Minimal LibRaw-backed RAW decoder for the experimental Bayer AI path. LibRaw does the demosaic
/// and camera colour pipeline; we only replace the Bayer plane with its denoised version.
final class LibRawDecoder {
    struct Info {
        var width: Int
        var height: Int
        var black: Int
        var white: Int
        var colors: Int
    }

    private var handle: OpaquePointer?

    init?(path: String) {
        guard let raw = pb_raw_open(path) else { return nil }
        var info = PbRawInfo()
        guard pb_raw_info(raw, &info) != 0 else {
            pb_raw_close(raw)
            return nil
        }
        handle = raw
    }

    deinit {
        if let handle { pb_raw_close(handle) }
    }

    func info() -> Info? {
        guard let handle else { return nil }
        var rawInfo = PbRawInfo()
        guard pb_raw_info(handle, &rawInfo) != 0 else { return nil }
        return Info(width: Int(rawInfo.width), height: Int(rawInfo.height),
                    black: Int(rawInfo.black), white: Int(rawInfo.maximum), colors: Int(rawInfo.colors))
    }

    func bayer() -> [UInt16]? {
        guard let handle, let pointer = pb_raw_bayer(handle) else { return nil }
        let info = self.info()
        guard let info else { return nil }
        return Array(UnsafeBufferPointer(start: pointer, count: info.width * info.height))
    }

    func applyDenoisedBayer(_ plane: [UInt16]) -> Bool {
        guard let handle else { return false }
        let info = self.info()
        guard let info, plane.count == info.width * info.height else { return false }
        return plane.withUnsafeBufferPointer { buffer in
            pb_raw_apply_bayer(handle, buffer.baseAddress, Int32(info.width), Int32(info.height)) != 0
        }
    }

    /// Runs LibRaw's demosaic + camera colour pipeline and returns an 8-bit sRGB image.
    func process(halfSize: Bool = false) -> CGImage? {
        guard let handle else { return nil }
        var width: Int32 = 0
        var height: Int32 = 0
        guard let data = pb_raw_process(handle, halfSize ? 1 : 0, &width, &height) else { return nil }
        defer { pb_raw_free(data) }
        let w = Int(width), h = Int(height)
        guard w > 0, h > 0 else { return nil }
        let bytesPerRow = w * 3
        guard let provider = CGDataProvider(data: Data(bytes: data, count: bytesPerRow * h) as CFData),
              let image = CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        return image
    }
}
