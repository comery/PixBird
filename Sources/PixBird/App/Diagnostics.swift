import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Headless imaging self test. Run with `PixBird --selftest`.
///
/// It renders a deterministic, synthetic "high-ISO photo" (noise + colour chart + detail) through
/// the real pipeline and verifies the properties we care about:
///   * preview renders and stays fast,
///   * noise reduction actually removes noise,
///   * fine detail survives noise reduction,
///   * histograms are produced,
///   * every slider extreme renders safely,
///   * export writes a valid image file.
enum Diagnostics {
    private struct Check {
        let name: String
        let passed: Bool
        let detail: String
    }

    static func run() -> Int32 {
        let started = Date()
        var checks: [Check] = []
        let tempDirectory = makeTempDirectory()

        print("PixBird imaging self test")
        print("  host      \(hostDescription())")
        print("  temp      \(tempDirectory.path)")
        print("")

        guard let fixture = makeFixture(in: tempDirectory) else {
            print("FAIL  could not create synthetic fixture")
            return 1
        }
        print("  fixture   \(fixture.lastPathComponent) \(imageSize(fixture))")

        let document: PhotoDocument
        do {
            document = try PhotoDocument.load(url: fixture)
        } catch {
            print("FAIL  could not load fixture: \(error.localizedDescription)")
            return 1
        }

        let engine = ProcessingEngine()

        // MARK: Preview timing + neutral render
        var neutral: CGImage?
        let neutralStart = Date()
        neutral = engine.previewCGImage(for: document, adjustments: .neutral, maxDimension: 1600)
        let neutralTime = Date().timeIntervalSince(neutralStart)
        checks.append(Check(
            name: "preview renders",
            passed: neutral != nil,
            detail: String(format: "%dx%d in %.0f ms", neutral?.width ?? 0, neutral?.height ?? 0, neutralTime * 1000)
        ))
        checks.append(Check(
            name: "preview speed",
            passed: neutralTime < 1.0,
            detail: String(format: "%.0f ms (target < 1000 ms)", neutralTime * 1000)
        ))

        // MARK: Noise reduction
        var denoised = Adjustments.neutral
        denoised.denoiseEnabled = true
        denoised.luminanceNR = 80
        denoised.chromaNR = 80
        denoised.detailPreserve = 50
        denoised.sharpenAmount = 0
        let denoisedStart = Date()
        let denoisedImage = engine.previewCGImage(for: document, adjustments: denoised, maxDimension: 1600)
        let denoisedTime = Date().timeIntervalSince(denoisedStart)

        if let neutral, let denoisedImage,
           let before = lumaStatistics(of: neutral, region: (0.04, 0.62, 0.28, 0.34)),
           let after = lumaStatistics(of: denoisedImage, region: (0.04, 0.62, 0.28, 0.34)) {
            let reduction = 1 - after.highFrequency / max(before.highFrequency, 0.0001)
            checks.append(Check(
                name: "denoise removes noise",
                passed: reduction > 0.30,
                detail: String(format: "high-frequency energy down %.0f%% (target > 30%%)", reduction * 100)
            ))
            checks.append(Check(
                name: "denoise keeps brightness",
                passed: abs(after.mean - before.mean) < 0.08,
                detail: String(format: "mean %.3f → %.3f", before.mean, after.mean)
            ))
        } else {
            checks.append(Check(name: "denoise removes noise", passed: false, detail: "render failed"))
        }
        checks.append(Check(
            name: "denoise speed",
            passed: denoisedTime < 2.0,
            detail: String(format: "%.0f ms (target < 2000 ms)", denoisedTime * 1000)
        ))

        // MARK: Detail retention
        if let neutral, let denoisedImage,
           let before = lumaStatistics(of: neutral, region: (0.62, 0.10, 0.16, 0.22)),
           let after = lumaStatistics(of: denoisedImage, region: (0.62, 0.10, 0.16, 0.22)) {
            let retained = after.highFrequency / max(before.highFrequency, 0.0001)
            checks.append(Check(
                name: "detail retained",
                passed: retained > 0.35,
                detail: String(format: "edge energy kept %.0f%% (target > 35%%)", retained * 100)
            ))
        }

        // MARK: Neural (AI) denoise
        checks.append(Check(
            name: "neural model",
            passed: engine.isNeuralAvailable,
            detail: engine.isNeuralAvailable ? "Core ML model loaded" : "model missing or failed to load"
        ))

        var neuralAdjustments = Adjustments.neutral
        neuralAdjustments.denoiseEnabled = true
        neuralAdjustments.denoiseMode = .neural
        neuralAdjustments.neuralStrength = 80
        let neuralStart = Date()
        let neuralImage = engine.previewCGImage(for: document, adjustments: neuralAdjustments, maxDimension: 1600)
        let neuralTime = Date().timeIntervalSince(neuralStart)

        if engine.isNeuralAvailable,
           let neutral,
           let neuralImage,
           let before = lumaStatistics(of: neutral, region: (0.04, 0.62, 0.28, 0.34)),
           let after = lumaStatistics(of: neuralImage, region: (0.04, 0.62, 0.28, 0.34)) {
            let reduction = 1 - after.highFrequency / max(before.highFrequency, 0.0001)
            checks.append(Check(
                name: "neural removes noise",
                passed: reduction > 0.30,
                detail: String(format: "high-frequency energy down %.0f%% (target > 30%%)", reduction * 100)
            ))
            checks.append(Check(
                name: "neural keeps brightness",
                passed: abs(after.mean - before.mean) < 0.06,
                detail: String(format: "mean %.3f → %.3f", before.mean, after.mean)
            ))
            checks.append(Check(
                name: "neural render speed",
                passed: neuralTime < 15.0,
                detail: String(format: "%.0f ms at 1600 px (target < 15000 ms)", neuralTime * 1000)
            ))
        } else if engine.isNeuralAvailable {
            checks.append(Check(name: "neural removes noise", passed: false, detail: "render failed"))
        }

        // MARK: Neural max (larger model)
        var maxAdjustments = Adjustments.neutral
        maxAdjustments.denoiseEnabled = true
        maxAdjustments.denoiseMode = .neural
        maxAdjustments.neuralQuality = .max
        maxAdjustments.neuralStrength = 80
        let maxStart = Date()
        let maxImage = engine.previewCGImage(for: document, adjustments: maxAdjustments, maxDimension: 1600)
        let maxTime = Date().timeIntervalSince(maxStart)
        checks.append(Check(
            name: "neural max model",
            passed: engine.isNeuralMaxAvailable,
            detail: engine.isNeuralMaxAvailable ? "larger Core ML model loaded" : "max model missing or failed to load"
        ))
        if engine.isNeuralMaxAvailable,
           let neutral,
           let maxImage,
           let before = lumaStatistics(of: neutral, region: (0.04, 0.62, 0.28, 0.34)),
           let after = lumaStatistics(of: maxImage, region: (0.04, 0.62, 0.28, 0.34)) {
            let reduction = 1 - after.highFrequency / max(before.highFrequency, 0.0001)
            checks.append(Check(
                name: "neural max removes noise",
                passed: reduction > 0.30,
                detail: String(format: "high-frequency energy down %.0f%% in %.0f ms", reduction * 100, maxTime * 1000)
            ))
        } else if engine.isNeuralMaxAvailable {
            checks.append(Check(name: "neural max removes noise", passed: false, detail: "render failed"))
        }

        // MARK: Neural pro (mature SIDD model)
        var proAdjustments = Adjustments.neutral
        proAdjustments.denoiseEnabled = true
        proAdjustments.denoiseMode = .neural
        proAdjustments.neuralQuality = .pro
        proAdjustments.neuralStrength = 80
        let proStart = Date()
        let proImage = engine.previewCGImage(for: document, adjustments: proAdjustments, maxDimension: 1600)
        let proTime = Date().timeIntervalSince(proStart)
        checks.append(Check(
            name: "neural pro model",
            passed: engine.isNeuralProAvailable,
            detail: engine.isNeuralProAvailable ? "NAFNet-SIDD model loaded" : "pro model missing or failed to load"
        ))
        if engine.isNeuralProAvailable,
           let neutral,
           let proImage,
           let before = lumaStatistics(of: neutral, region: (0.04, 0.62, 0.28, 0.34)),
           let after = lumaStatistics(of: proImage, region: (0.04, 0.62, 0.28, 0.34)) {
            let reduction = 1 - after.highFrequency / max(before.highFrequency, 0.0001)
            checks.append(Check(
                name: "neural pro removes noise",
                passed: reduction > 0.40,
                detail: String(format: "high-frequency energy down %.0f%% in %.0f ms", reduction * 100, proTime * 1000)
            ))
        } else if engine.isNeuralProAvailable {
            checks.append(Check(name: "neural pro removes noise", passed: false, detail: "render failed"))
        }

        // MARK: Histogram
        if let neutral {
            let histogram = ProcessingEngine.histogram(from: neutral)
            let valid = histogram.isAvailable
                && histogram.luma.count >= 32
                && histogram.averageLuma > 0.01
                && histogram.averageLuma < 0.99
            checks.append(Check(
                name: "histogram",
                passed: valid,
                detail: String(
                    format: "%d bins, mean %.2f, clip %.1f%%/%.1f%%",
                    histogram.luma.count,
                    histogram.averageLuma,
                    histogram.shadowClip * 100,
                    histogram.highlightClip * 100
                )
            ))
        }

        // MARK: Slider extremes
        var extremesFailed: [String] = []
        var extremes = Adjustments.neutral
        extremes.exposure = 4
        extremes.contrast = 100
        extremes.highlights = -100
        extremes.shadows = 100
        extremes.whites = 100
        extremes.blacks = -100
        extremes.temperature = 100
        extremes.tint = -100
        extremes.vibrance = 100
        extremes.saturation = 100
        extremes.clarity = 100
        extremes.sharpenAmount = 100
        extremes.luminanceNR = 100
        extremes.chromaNR = 100
        if engine.previewCGImage(for: document, adjustments: extremes, maxDimension: 900) == nil {
            extremesFailed.append("max")
        }
        var opposites = Adjustments.neutral
        opposites.exposure = -4
        opposites.contrast = -100
        opposites.highlights = 100
        opposites.shadows = -100
        opposites.whites = -100
        opposites.blacks = 100
        opposites.temperature = -100
        opposites.tint = 100
        opposites.vibrance = -100
        opposites.saturation = -100
        opposites.clarity = -100
        opposites.monochrome = true
        if engine.previewCGImage(for: document, adjustments: opposites, maxDimension: 900) == nil {
            extremesFailed.append("min")
        }
        checks.append(Check(
            name: "slider extremes render",
            passed: extremesFailed.isEmpty,
            detail: extremesFailed.isEmpty ? "min & max ok" : "failed: \(extremesFailed.joined(separator: ", "))"
        ))

        // MARK: Export
        let exportURL = tempDirectory.appendingPathComponent("selftest-export.jpg")
        do {
            try engine.export(document: document, adjustments: denoised, to: exportURL, format: .jpeg, quality: 0.9)
            let size = (try? FileManager.default.attributesOfItem(atPath: exportURL.path)[.size] as? NSNumber)??.int64Value ?? 0
            var exportedSize = CGSize.zero
            if let source = CGImageSourceCreateWithURL(exportURL as CFURL, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                let w = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
                let h = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
                exportedSize = CGSize(width: w, height: h)
            }
            let expected = document.nativeSize
            let dimensionOK = abs(exportedSize.width - expected.width) <= 1
                && abs(exportedSize.height - expected.height) <= 1
            checks.append(Check(
                name: "export",
                passed: size > 10_000 && dimensionOK,
                detail: String(
                    format: "%dx%d, %.0f KB",
                    Int(exportedSize.width),
                    Int(exportedSize.height),
                    Double(size) / 1024
                )
            ))
        } catch {
            checks.append(Check(name: "export", passed: false, detail: error.localizedDescription))
        }

        // MARK: Report
        print("")
        var failures = 0
        for check in checks {
            print("  \(check.passed ? "PASS" : "FAIL")  \(check.name.padding(toLength: 24, withPad: " ", startingAt: 0)) \(check.detail)")
            if !check.passed { failures += 1 }
        }
        let elapsed = Date().timeIntervalSince(started)
        print("")
        if failures == 0 {
            print("PASS  all \(checks.count) checks in \(String(format: "%.2f", elapsed))s")
            return 0
        } else {
            print("FAIL  \(failures) of \(checks.count) checks failed in \(String(format: "%.2f", elapsed))s")
            return 1
        }
    }

    // MARK: - Fixture

    /// Deterministic synthetic photo: noisy sky gradient, colour chart, fine detail patch,
    /// noisy flat wall. 1600 x 1067 so noise statistics are stable.
    static func makeFixture(in directory: URL) -> URL? {
        let width = 1600
        let height = 1067
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var rng: UInt64 = 0x9E3779B97F4A7C15
        func random() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 11) & 0x1F_FFFF) / Double(0x1F_FFFF)
        }

        func noise(_ amplitude: Double) -> Double {
            (random() + random() + random() - 1.5) * amplitude
        }

        let patches: [(x0: Double, x1: Double, r: Double, g: Double, b: Double)] = [
            (0.06, 0.20, 0.82, 0.16, 0.16),
            (0.22, 0.36, 0.16, 0.62, 0.24),
            (0.38, 0.52, 0.18, 0.26, 0.72),
            (0.54, 0.68, 0.85, 0.68, 0.16),
            (0.70, 0.84, 0.78, 0.32, 0.66),
            (0.86, 0.98, 0.55, 0.55, 0.58)
        ]

        for y in 0..<height {
            let fy = Double(y) / Double(height - 1)
            for x in 0..<width {
                let fx = Double(x) / Double(width - 1)
                var r = 0.0, g = 0.0, b = 0.0

                if fy < 0.55 {
                    // Sky: blue to warm horizon, plus a soft sun.
                    let t = fy / 0.55
                    r = 0.16 + 0.52 * t * t
                    g = 0.32 + 0.42 * t * t
                    b = 0.62 + 0.20 * t
                    let sunDistance = hypot(fx - 0.78, fy - 0.20)
                    let sun = max(0, 1 - sunDistance / 0.16)
                    r = min(1, r + sun * 0.55)
                    g = min(1, g + sun * 0.45)
                    b = min(1, b + sun * 0.25)
                } else {
                    // Ground: green/brown gradient.
                    let t = (fy - 0.55) / 0.45
                    r = 0.20 + 0.14 * t
                    g = 0.26 + 0.10 * t
                    b = 0.14 + 0.06 * t
                }

                // Colour chart in the lower half.
                if fy > 0.60 && fy < 0.92 {
                    for patch in patches where fx > patch.x0 && fx < patch.x1 {
                        r = patch.r
                        g = patch.g
                        b = patch.b
                    }
                }

                // Fine detail patch: 6 px checkerboard in the upper right.
                if fx > 0.62 && fx < 0.82 && fy > 0.10 && fy < 0.32 {
                    let cell = ((x / 6) + (y / 6)) % 2
                    let value = cell == 0 ? 0.12 : 0.88
                    r = value
                    g = value
                    b = value
                }

                // High frequency texture lines in the lower left (detail retention test).
                if fx > 0.04 && fx < 0.32 && fy > 0.62 && fy < 0.96 {
                    let stripe = sin(Double(x) * 0.9) > 0.6 ? 0.12 : 0.0
                    r = min(1, r + stripe)
                    g = min(1, g + stripe)
                    b = min(1, b + stripe)
                }

                // ISO 6400-ish noise, stronger in the shadows.
                let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
                let amplitude = 0.06 + 0.16 * (1 - luminance)
                r += noise(amplitude)
                g += noise(amplitude)
                b += noise(amplitude * 1.25)

                let offset = (y * width + x) * 4
                pixels[offset] = UInt8(max(0, min(255, (r * 255).rounded())))
                pixels[offset + 1] = UInt8(max(0, min(255, (g * 255).rounded())))
                pixels[offset + 2] = UInt8(max(0, min(255, (b * 255).rounded())))
                pixels[offset + 3] = 255
            }
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }

        let url = directory.appendingPathComponent("selftest-fixture.png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return url
    }

    // MARK: - Pixel metrics

    private struct LumaStatistics {
        var mean: Double
        var highFrequency: Double
    }

    private static func lumaStatistics(
        of image: CGImage,
        region: (x: Double, y: Double, width: Double, height: Double)
    ) -> LumaStatistics? {
        let margin = 1
        let x0 = max(margin, Int(region.x * Double(image.width)))
        let y0 = max(margin, Int(region.y * Double(image.height)))
        let w = min(Int(region.width * Double(image.width)), image.width - x0 - margin)
        let h = min(Int(region.height * Double(image.height)), image.height - y0 - margin)
        guard w > 4, h > 4 else { return nil }

        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        var luma = [Double](repeating: 0, count: w * h)
        var sum = 0.0
        for row in 0..<h {
            for column in 0..<w {
                let px = ((y0 + row) * image.width + (x0 + column)) * 4
                let l = 0.2126 * Double(pixels[px])
                    + 0.7152 * Double(pixels[px + 1])
                    + 0.0722 * Double(pixels[px + 2])
                luma[row * w + column] = l / 255
                sum += l / 255
            }
        }

        var gradientSum = 0.0
        var gradientCount = 0.0
        for row in 0..<h {
            for column in 0..<(w - 1) {
                gradientSum += abs(luma[row * w + column + 1] - luma[row * w + column])
                gradientCount += 1
            }
        }
        for row in 0..<(h - 1) {
            for column in 0..<w {
                gradientSum += abs(luma[(row + 1) * w + column] - luma[row * w + column])
                gradientCount += 1
            }
        }
        return LumaStatistics(
            mean: sum / Double(w * h),
            highFrequency: gradientSum / max(gradientCount, 1)
        )
    }

    // MARK: - Helpers

    private static func makeTempDirectory() -> URL {
        let candidates = [
            URL(fileURLWithPath: "/tmp", isDirectory: true),
            FileManager.default.temporaryDirectory
        ]
        for base in candidates {
            let url = base.appendingPathComponent("pixbird-selftest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            if (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil {
                return url
            }
        }
        return FileManager.default.temporaryDirectory
    }

    private static func imageSize(_ url: URL) -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return ""
        }
        let w = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return "\(w)×\(h)"
    }

    private static func hostDescription() -> String {
        let process = ProcessInfo.processInfo
        return "\(process.operatingSystemVersionString) · \(process.activeProcessorCount) cores · \(process.physicalMemory / 1_073_741_824) GB"
    }
}
