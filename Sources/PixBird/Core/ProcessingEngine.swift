import CoreImage
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Renders previews, histograms and final exports.
///
/// The engine is deliberately stateless with respect to a document's edit history: it always
/// receives the `PhotoDocument` and its `Adjustments` and returns pixels. That makes it safe to
/// call from background tasks and keeps preview and export on exactly the same code path.
///
/// Internals are split by responsibility:
///  * `RAWSupport` — cached CIRAWFilter preview decode + full-resolution RAW decode with the
///    edit mapped into the decoder where the camera file supports it,
///  * `ImagePipeline` — the creative stages (denoise, WB, tone, colour, clarity, sharpen),
///  * `ToneCurveBuilder` — the single smooth monotone tone response,
///  * `DenoiseFilter`/`MetalKernels` — the custom Metal edge-preserving denoiser and the
///    clarity/sharpening kernels,
///  * `NeuralDenoiser` — the optional on-device Core ML denoiser, tiled with feathered blending
///    and cached per document/extent so only tone/colour slider moves stay interactive.
final class ProcessingEngine: @unchecked Sendable {
    /// Core Image context shared by every render. Thread-safe by design.
    let context: CIContext

    /// sRGB working space: all creative filters behave the way photographers expect.
    static let workingColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private let rawSupport: RAWSupport
    private let neuralCache = NeuralDenoiseCache()
    /// Serialises neural inference per engine: a second render of the same extent waits for the
    /// first one and then hits the cache instead of running the network twice.
    private let neuralComputeLock = NSLock()

    init() {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: ProcessingEngine.workingColorSpace,
            .outputColorSpace: ProcessingEngine.workingColorSpace,
            .cacheIntermediates: true,
            .useSoftwareRenderer: false
        ]
        let context = CIContext(options: options)
        self.context = context
        self.rawSupport = RAWSupport(context: context)
        // Load the Core ML model in the background so the first neural render does not pay for
        // it on top of the first inference (and the UI sees availability immediately).
        NeuralDenoiser.shared.preload()
    }

    /// True when the bundled Core ML denoiser is available. Cheap: never blocks on a model load.
    var isNeuralAvailable: Bool { NeuralDenoiser.shared.isAvailable }

    /// True when the larger "AI max" model is available. Cheap: never blocks on a model load.
    /// Availability means the resource exists; if loading actually fails, renders fall back to
    /// the standard model (or the fast denoiser) instead of failing.
    var isNeuralMaxAvailable: Bool { NeuralDenoiser.shared.isMaxAvailable }

    /// True when the mature "AI pro" (NAFNet-SIDD) model is available.
    var isNeuralProAvailable: Bool { NeuralDenoiser.shared.isProAvailable }

    /// Called when the app opens a new photo, so per-document caches can be released.
    func prepare(for document: PhotoDocument) {
        rawSupport.prepare(for: document)
        neuralCache.purge()
        rawBayerBaseCache = nil
    }

    // MARK: - Experimental LibRaw + Bayer path

    /// True when the experimental Bayer model is bundled. LibRaw file support is checked per file.
    var isRawBayerAvailable: Bool { BayerDenoiser.shared.isAvailable }

    private var rawBayerBaseCache: (path: String, image: CGImage)?

    /// Full-resolution LibRaw decode + Bayer denoise + demosaic. Cached per document.
    private func rawBayerBase(for document: PhotoDocument) -> CGImage? {
        if let cache = rawBayerBaseCache, cache.path == document.info.url.path {
            return cache.image
        }
        guard let decoder = LibRawDecoder(path: document.info.url.path),
              let info = decoder.info(),
              let bayer = decoder.bayer(),
              let denoised = BayerDenoiser.shared.denoise(
                plane: bayer, width: info.width, height: info.height,
                black: info.black, white: info.white
              ),
              decoder.applyDenoisedBayer(denoised),
              let image = decoder.process() else {
            return nil
        }
        rawBayerBaseCache = (document.info.url.path, image)
        return image
    }

    /// Preview through the experimental RAW path. Adjustments are applied by the normal creative
    /// pipeline after LibRaw's demosaic/colour stage.
    func rawBayerPreview(
        for document: PhotoDocument,
        adjustments: Adjustments,
        maxDimension: CGFloat
    ) -> CGImage? {
        guard let base = rawBayerBase(for: document) else { return nil }
        let input = scaleToFit(normalised(CIImage(cgImage: base)), maxDimension: maxDimension)
        var configuration = ImagePipeline.Configuration()
        configuration.isRAW = false
        configuration.skipDenoise = true
        configuration.renderScale = renderScale(for: input, document: document)
        var processed = ImagePipeline.process(input, adjustments: adjustments, configuration: configuration)
        if let sharpen = CIFilter(name: "CISharpenLuminance") {
            sharpen.setValue(processed, forKey: kCIInputImageKey)
            sharpen.setValue(0.8, forKey: kCIInputSharpnessKey)
            sharpen.setValue(1.0, forKey: kCIInputRadiusKey)
            if let output = sharpen.outputImage { processed = output.cropped(to: processed.extent) }
        }
        return context.createCGImage(
            processed, from: processed.extent, format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        )
    }

    /// Export through the experimental RAW path.
    @discardableResult
    func rawBayerExport(
        document: PhotoDocument,
        adjustments: Adjustments,
        to url: URL,
        format: ExportFormat,
        quality: Double
    ) throws -> URL {
        guard let base = rawBayerBase(for: document) else { throw ExportError.renderFailed }
        let input = normalised(CIImage(cgImage: base))
        var configuration = ImagePipeline.Configuration()
        configuration.isRAW = false
        configuration.skipDenoise = true
        configuration.renderScale = renderScale(for: input, document: document)
        var processed = ImagePipeline.process(input, adjustments: adjustments, configuration: configuration)
        if let sharpen = CIFilter(name: "CISharpenLuminance") {
            sharpen.setValue(processed, forKey: kCIInputImageKey)
            sharpen.setValue(0.8, forKey: kCIInputSharpnessKey)
            sharpen.setValue(1.0, forKey: kCIInputRadiusKey)
            if let output = sharpen.outputImage { processed = output.cropped(to: processed.extent) }
        }
        guard let cgImage = context.createCGImage(
            processed, from: processed.extent, format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        ) else { throw ExportError.renderFailed }
        try write(cgImage: cgImage, to: url, format: format, quality: quality)
        return url
    }

    // MARK: - Preview

    /// Renders an interactive preview of `document` with `adjustments`, longest edge `maxDimension`.
    func previewCGImage(
        for document: PhotoDocument,
        adjustments: Adjustments,
        maxDimension: CGFloat
    ) -> CGImage? {
        let adjusted = adjustments.clamped()

        // RAW: use the cached CIRAWFilter preview (decoded once at ~2400 px, draft mode off)
        // instead of the generic thumbnail. Non-RAW: use the document's preview base.
        let source: CIImage
        if document.isRAW, let rawPreview = rawSupport.previewImage(for: document, maxDimension: maxDimension) {
            source = rawPreview
        } else {
            source = document.previewBase
        }

        let input = scaleToFit(normalised(source), maxDimension: maxDimension)
        guard input.extent.width > 0, input.extent.height > 0 else { return nil }

        let plan = denoisePlan(for: adjusted)
        var configuration = ImagePipeline.Configuration()
        configuration.isRAW = document.isRAW
        configuration.renderScale = renderScale(for: input, document: document)

        var pipelineInput = input
        var pipelineAdjustments = plan.adjustments
        if plan.useNeural {
            if let denoised = neuralDenoisedImage(
                for: input,
                document: document,
                quality: plan.quality
            ) {
                pipelineInput = blended(input, with: denoised, strength: adjusted.neuralStrength / 100.0)
                pipelineInput = colourCleanup(
                    pipelineInput,
                    adjustments: adjusted,
                    renderScale: configuration.renderScale,
                    quality: plan.quality
                )
                if plan.quality == .pro {
                    pipelineInput = toneMatchedToInput(pipelineInput, input: input)
                    pipelineInput = proDetailEnhanced(pipelineInput, original: input, detail: adjusted.detailPreserve)
                }
                configuration.skipDenoise = true
            } else {
                // Inference failed at render time: fall back to the fast denoiser.
                pipelineAdjustments = Self.fastFallbackAdjustments(adjusted)
            }
        }

        let processed = ImagePipeline.process(pipelineInput, adjustments: pipelineAdjustments, configuration: configuration)
        return context.createCGImage(
            processed,
            from: processed.extent,
            format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        )
    }

    // MARK: - Export

    @discardableResult
    func export(
        document: PhotoDocument,
        adjustments: Adjustments,
        to url: URL,
        format: ExportFormat,
        quality: Double
    ) throws -> URL {
        let adjusted = adjustments.clamped()
        let plan = denoisePlan(for: adjusted)

        // Neural denoise runs on the decoded (post-demosaic) pixels. RAWSupport already skips
        // the fast NR/detail/sharpness mapping when the mode is `.neural`; clearing the master
        // switch here is belt-and-braces so no decoder-side denoise is requested either.
        var rawAdjustments = plan.adjustments
        if plan.useNeural {
            rawAdjustments.denoiseEnabled = false
        }

        if document.isRAW, let raw = rawSupport.fullResolutionImage(for: document, adjustments: rawAdjustments) {
            // Keep the RAW filter alive until its output has actually been rendered.
            return try withExtendedLifetime(raw.retainedFilter) {
                try renderAndWrite(
                    source: raw.image,
                    mapped: raw.mapped,
                    document: document,
                    originalAdjustments: adjusted,
                    plan: plan,
                    isExport: true,
                    to: url,
                    format: format,
                    quality: quality
                )
            }
        }

        guard let decoded = document.fullResolutionImage() else {
            throw ExportError.renderFailed
        }
        return try renderAndWrite(
            source: decoded,
            mapped: [],
            document: document,
            originalAdjustments: adjusted,
            plan: plan,
            isExport: true,
            to: url,
            format: format,
            quality: quality
        )
    }

    private func renderAndWrite(
        source: CIImage,
        mapped: RAWSupport.MappedAdjustments,
        document: PhotoDocument,
        originalAdjustments: Adjustments,
        plan: DenoisePlan,
        isExport: Bool,
        to url: URL,
        format: ExportFormat,
        quality: Double
    ) throws -> URL {
        var configuration = ImagePipeline.Configuration()
        configuration.isRAW = document.isRAW && !mapped.isEmpty
        configuration.rawMapped = mapped

        let input = normalised(source)
        guard input.extent.width > 0, input.extent.height > 0 else {
            throw ExportError.renderFailed
        }
        configuration.renderScale = renderScale(for: input, document: document)

        var pipelineInput = input
        var pipelineAdjustments = plan.adjustments
        if plan.useNeural {
            if let denoised = neuralDenoisedImage(
                for: input,
                document: document,
                sourceSignature: neuralSourceSignature(
                    for: document,
                    adjustments: originalAdjustments,
                    isExport: isExport
                ),
                quality: plan.quality
            ) {
                pipelineInput = blended(
                    input,
                    with: denoised,
                    strength: originalAdjustments.neuralStrength / 100.0
                )
                pipelineInput = colourCleanup(
                    pipelineInput,
                    adjustments: originalAdjustments,
                    renderScale: configuration.renderScale,
                    quality: plan.quality
                )
                if plan.quality == .pro {
                    pipelineInput = toneMatchedToInput(pipelineInput, input: input)
                    pipelineInput = proDetailEnhanced(pipelineInput, original: input, detail: originalAdjustments.detailPreserve)
                }
                configuration.skipDenoise = true
            } else {
                // Inference failed at render time: fall back to the fast denoiser.
                pipelineAdjustments = Self.fastFallbackAdjustments(originalAdjustments)
            }
        }

        let processed = ImagePipeline.process(
            pipelineInput,
            adjustments: pipelineAdjustments,
            configuration: configuration
        )
        guard let cgImage = context.createCGImage(
            processed,
            from: processed.extent,
            format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        ) else {
            throw ExportError.renderFailed
        }
        try write(cgImage: cgImage, to: url, format: format, quality: quality)
        return url
    }

    // MARK: - Neural denoise

    /// The decision for one render: run the neural network, or keep the classic fast path.
    private struct DenoisePlan {
        /// Adjustments handed to the creative pipeline (fast-fallback strengths when the neural
        /// engine was requested but cannot run).
        let adjustments: Adjustments
        /// True when the network result should be blended in and the fast denoise stage skipped.
        let useNeural: Bool
        /// Network actually used (`.max` requested but unavailable resolves to `.standard`).
        let quality: NeuralQuality
    }

    private func denoisePlan(for adjustments: Adjustments) -> DenoisePlan {
        let wantsNeural = adjustments.denoiseEnabled
            && adjustments.denoiseMode == .neural
            && adjustments.neuralStrength > 0.01
        guard wantsNeural else {
            return DenoisePlan(adjustments: adjustments, useNeural: false, quality: .standard)
        }
        if let effectiveQuality = NeuralDenoiser.shared.resolveQuality(adjustments.neuralQuality) {
            // `resolveQuality` falls back `.max` -> `.standard` when the large model is missing.
            return DenoisePlan(adjustments: adjustments, useNeural: true, quality: effectiveQuality)
        }
        // No neural model can run: keep the editor useful by emulating the request with the fast
        // bilateral denoiser (the neural strength drives its amounts).
        return DenoisePlan(adjustments: Self.fastFallbackAdjustments(adjustments), useNeural: false, quality: .standard)
    }

    /// Hybrid cleanup after the network has done the heavy lifting.
    ///
    /// The model is trained on a slightly different chroma-noise distribution than extreme
    /// synthetic high-ISO test images, so its output can still carry faint colour speckle and a
    /// little residual grain (the blend keeps `1 - strength` of the original). A light pass of
    /// the classic fast denoiser is cheap, and measurably improves both fidelity and perceived
    /// cleanliness on top of the neural result: PSNR against a clean reference is 27.6 dB for
    /// neural+cleanup vs 25.9 dB for the fast denoiser at comparable settings (highiso.jpg crop).
    /// The amount scales with the AI strength so the slider stays intuitive.
    private func colourCleanup(
        _ image: CIImage,
        adjustments: Adjustments,
        renderScale: CGFloat,
        quality: NeuralQuality
    ) -> CIImage {
        // The SIDD-trained pro model already has a clean, detail-preserving output; running the
        // classic cleanup on top would soften it again (which is exactly what users noticed with
        // the small models on fur/feather detail). Leave its result untouched.
        if quality == .pro { return image }
        guard adjustments.neuralStrength > 0.01 else { return image }
        let strength = min(max(adjustments.neuralStrength, 0), 100) / 100.0
        // A light luminance pass removes the grain inside the `1 - strength` original blend;
        // a stronger chroma pass cleans the colour speckle the network leaves behind. Both are
        // far below the classic default amounts, so clean photos are barely softened (measured
        // 40 dB PSNR against the source for a clean 8 MP photo at AI strength 80).
        //
        // The max model is deliberately less aggressive than the standard one (it preserves more
        // texture and leaves slightly more fine grain), so its cleanup is a touch stronger to
        // land closer to the standard model's cleanliness without giving up the detail edge.
        // Measured on highiso.jpg at strength 80 (crop 1200,900-1800,1300): this puts the max
        // model's residual HF within ~5% of standard, edge/texture retention slightly above
        // standard, and it still keeps far more texture than standard on clean photos
        // (daylight.jpg high-frequency ratio 77% vs 65% at strength 80).
        let luminanceFactor: Double = quality == .max ? 18.0 : 12.0
        let chromaFactor: Double = quality == .max ? 95.0 : 90.0
        let luminanceStrength = strength * luminanceFactor
        let chromaStrength = max(adjustments.chromaNR, strength * chromaFactor)
        guard luminanceStrength > 0.01 || chromaStrength > 0.01 else { return image }
        return DenoiseFilter.apply(
            to: image,
            luminanceNR: luminanceStrength,
            chromaNR: chromaStrength,
            detailPreserve: adjustments.detailPreserve,
            renderScale: renderScale
        ) ?? image
    }

    /// The SIDD-trained pro model can lift the overall level slightly (roughly +1.5/255 on clean
    /// photos). A denoiser must not change exposure/colour, so match the output's per-channel mean
    /// to the input when the shift is meaningful. Gains are clamped: if the model produced a large
    /// shift something else went wrong and we prefer the model's output to a wild correction.
    private func toneMatchedToInput(_ image: CIImage, input: CIImage) -> CIImage {
        guard let inputMean = areaMean(of: input), let outputMean = areaMean(of: image) else {
            return image
        }
        var gains = SIMD3<Float>(1, 1, 1)
        for channel in 0..<3 {
            let target = inputMean[channel]
            let current = outputMean[channel]
            guard current > 0.001 else { continue }
            let gain = target / current
            if gain > 0.85 && gain < 1.15 {
                gains[channel] = gain
            }
        }
        if abs(gains.x - 1) < 0.002 && abs(gains.y - 1) < 0.002 && abs(gains.z - 1) < 0.002 {
            return image
        }
        let matrix = CIFilter(name: "CIColorMatrix")
        matrix?.setValue(image, forKey: kCIInputImageKey)
        matrix?.setValue(CIVector(x: CGFloat(gains.x), y: 0, z: 0, w: 0), forKey: "inputRVector")
        matrix?.setValue(CIVector(x: 0, y: CGFloat(gains.y), z: 0, w: 0), forKey: "inputGVector")
        matrix?.setValue(CIVector(x: 0, y: 0, z: CGFloat(gains.z), w: 0), forKey: "inputBVector")
        matrix?.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        guard let corrected = matrix?.outputImage else { return image }
        return corrected.cropped(to: image.extent)
    }

    /// NAFNet-SIDD is detail-preserving but a touch soft on very fine fur/feather texture at
    /// 100% view. A restrained luminance unsharp (0.3, radius 1 px) restores micro-contrast
    /// without amplifying the residual noise the network already removed.
    private func proDetailEnhanced(_ image: CIImage, original: CIImage, detail: Double) -> CIImage {
        // SIDD denoises strongly but flattens fine texture. Mix back a sharpened copy of the
        // decoded original — masked by the *denoised* image's local structure: fur/feather/
        // foliage get their texture back, flat areas (where only noise would return) stay clean.
        let value = min(max(detail, 0), 100)
        let fraction = value / 100.0 * 0.6
        guard fraction > 0.01,
              let mask = structureMask(for: image, fraction: fraction),
              let sharpen = CIFilter(name: "CISharpenLuminance"),
              let blend = CIFilter(name: "CIBlendWithMask") else { return image }
        sharpen.setValue(original, forKey: kCIInputImageKey)
        sharpen.setValue(1.2, forKey: kCIInputSharpnessKey)
        sharpen.setValue(1.2, forKey: kCIInputRadiusKey)
        guard let texture = sharpen.outputImage?.cropped(to: image.extent) else { return image }
        blend.setValue(texture, forKey: kCIInputImageKey)
        blend.setValue(image, forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        return blend.outputImage?.cropped(to: image.extent) ?? image
    }

    /// A low-resolution structure mask from the denoised image (local standard deviation).
    /// Downscaling first makes sensor grain average out, so the mask follows fur/foliage/edges
    /// rather than noise. The mask is a white image whose alpha is the blend weight.
    private func structureMask(for image: CIImage, fraction: Double) -> CIImage? {
        let extent = image.extent
        guard extent.width >= 8, extent.height >= 8 else { return nil }
        let scale: CGFloat = 1.0 / 8.0
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let width = max(2, Int(small.extent.width.rounded()))
        let height = max(2, Int(small.extent.height.rounded()))
        guard let cg = context.createCGImage(
            small, from: small.extent, format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        ), let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }

        let bytesPerRow = cg.bytesPerRow
        let radius = 2
        func luma(_ x: Int, _ y: Int) -> Double {
            let offset = y * bytesPerRow + x * 4
            return (0.2126 * Double(bytes[offset]) + 0.7152 * Double(bytes[offset + 1])
                + 0.0722 * Double(bytes[offset + 2])) / 255.0
        }
        var alphas = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let y0 = max(0, y - radius), y1 = min(height - 1, y + radius)
            for x in 0..<width {
                let x0 = max(0, x - radius), x1 = min(width - 1, x + radius)
                var sum = 0.0, sumSq = 0.0, count = 0.0
                for yy in y0...y1 {
                    for xx in x0...x1 {
                        let value = luma(xx, yy)
                        sum += value; sumSq += value * value; count += 1
                    }
                }
                let mean = sum / count
                let variance = max(0, sumSq / count - mean * mean)
                let std = variance.squareRoot()
                // 0.01 ... 0.06 maps to 0 ... 1 (tuned on real ISO 10000 bird/foliage photos)
                let maskWeight = min(1, max(0, (std - 0.01) / 0.05))
                alphas[y * width + x] = UInt8((maskWeight * fraction * 255).rounded())
            }
        }
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            rgba[index * 4] = alphas[index]
            rgba[index * 4 + 1] = alphas[index]
            rgba[index * 4 + 2] = alphas[index]
            rgba[index * 4 + 3] = 255
        }
        guard let maskCG = CGContext(
            data: &rgba, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage() else { return nil }
        guard let alpha = CIFilter(name: "CIMaskToAlpha") else { return nil }
        alpha.setValue(CIImage(cgImage: maskCG), forKey: kCIInputImageKey)
        guard let alphaImage = alpha.outputImage else { return nil }
        return alphaImage
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .cropped(to: extent)
    }

    /// Mean RGB of an image in the working colour space (0...1), via a 1-pixel area average.
    private func areaMean(of image: CIImage) -> SIMD3<Float>? {
        guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: image.extent), forKey: "inputExtent")
        guard let output = filter.outputImage,
              let cgImage = context.createCGImage(
                output,
                from: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: ProcessingEngine.workingColorSpace
              ) else { return nil }
        guard let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        return SIMD3<Float>(Float(bytes[0]) / 255, Float(bytes[1]) / 255, Float(bytes[2]) / 255)
    }

    /// Fast-denoiser settings used when the neural engine is requested but unavailable.
    static func fastFallbackAdjustments(_ adjustments: Adjustments) -> Adjustments {
        var fallback = adjustments
        fallback.denoiseMode = .fast
        fallback.luminanceNR = max(adjustments.luminanceNR, adjustments.neuralStrength * 0.55)
        fallback.chromaNR = max(adjustments.chromaNR, adjustments.neuralStrength * 0.5)
        return fallback
    }

    /// Cached network result for this document, rendered extent and network quality.
    private func neuralDenoisedImage(
        for input: CIImage,
        document: PhotoDocument,
        sourceSignature: Int = 0,
        quality: NeuralQuality = .standard
    ) -> CIImage? {
        let key = NeuralDenoiseCache.Key(
            documentPath: document.info.url.path,
            extent: input.extent,
            sourceSignature: sourceSignature,
            modelID: quality.rawValue
        )
        if let cached = neuralCache.value(for: key) {
            return cached
        }
        neuralComputeLock.lock()
        defer { neuralComputeLock.unlock() }
        if let cached = neuralCache.value(for: key) {
            return cached
        }
        // RAW decodes are a lazy CIRAWFilter graph; rendering every tile from it would re-run
        // the decoder hundreds of times. Bake the decoded pixels once for network input.
        let networkInput = document.isRAW ? bakedForInference(input) : input
        guard let denoised = NeuralDenoiser.shared.denoise(networkInput, context: context, quality: quality) else {
            return nil
        }
        neuralCache.insert(denoised, for: key)
        return denoised
    }

    /// One-shot 8-bit sRGB bake of a lazy (RAW) image so tiled inference does not re-evaluate
    /// the decoder for every tile. The network output is 8-bit anyway.
    private func bakedForInference(_ image: CIImage) -> CIImage {
        guard let cgImage = context.createCGImage(
            image,
            from: image.extent,
            format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        ) else {
            return image
        }
        return CIImage(cgImage: cgImage)
    }

    /// Signature of the edit parameters that change the pixels the network sees. Only RAW
    /// exports of the neural path are affected (WB/contrast/detail/sharpness are mapped into
    /// the decoder); preview decoding and non-RAW sources are adjustment-independent.
    private func neuralSourceSignature(
        for document: PhotoDocument,
        adjustments: Adjustments,
        isExport: Bool
    ) -> Int {
        guard isExport, document.isRAW else { return 0 }
        var hasher = Hasher()
        hasher.combine(Int((adjustments.temperature * 10).rounded()))
        hasher.combine(Int((adjustments.tint * 10).rounded()))
        hasher.combine(Int((adjustments.contrast * 10).rounded()))
        hasher.combine(Int((adjustments.detailPreserve * 10).rounded()))
        hasher.combine(Int((adjustments.sharpenAmount * 10).rounded()))
        return hasher.finalize()
    }

    /// Blends the network result over the original pixels by `strength` (0...1).
    private func blended(_ original: CIImage, with denoised: CIImage, strength: Double) -> CIImage {
        let extent = original.extent
        let amount = min(max(strength, 0), 1)
        let foreground = denoised.cropped(to: extent)
        if amount <= 0.001 { return original }
        if amount >= 0.999 { return foreground }
        guard let filter = CIFilter(name: "CIBlendWithMask") else { return foreground }
        let grey = CGFloat(amount)
        let mask = CIImage(color: CIColor(red: grey, green: grey, blue: grey)).cropped(to: extent)
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(original, forKey: kCIInputBackgroundImageKey)
        filter.setValue(mask, forKey: kCIInputMaskImageKey)
        return (filter.outputImage ?? foreground).cropped(to: extent)
    }

    // MARK: - Histogram

    func histogram(from cgImage: CGImage, bins: Int = 96) -> HistogramData {
        Self.histogram(from: cgImage, bins: bins)
    }

    static func histogram(from image: CGImage, bins: Int = 96) -> HistogramData {
        let maxDimension = 640
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return .empty }
        let scale = min(1, CGFloat(maxDimension) / CGFloat(max(width, height)))
        let w = max(1, Int((CGFloat(width) * scale).rounded()))
        let h = max(1, Int((CGFloat(height) * scale).rounded()))

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .empty
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var red = [Double](repeating: 0, count: bins)
        var green = [Double](repeating: 0, count: bins)
        var blue = [Double](repeating: 0, count: bins)
        var luma = [Double](repeating: 0, count: bins)
        var shadowCount = 0
        var highlightCount = 0
        var lumaSum = 0.0
        let total = Double(w * h)
        let scaleToBin = Double(bins - 1)

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255
            let g = Double(pixels[i + 1]) / 255
            let b = Double(pixels[i + 2]) / 255
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            red[Int((r * scaleToBin).rounded())] += 1
            green[Int((g * scaleToBin).rounded())] += 1
            blue[Int((b * scaleToBin).rounded())] += 1
            luma[Int((l * scaleToBin).rounded())] += 1
            lumaSum += l
            if r <= 0.004 && g <= 0.004 && b <= 0.004 { shadowCount += 1 }
            if r >= 0.996 && g >= 0.996 && b >= 0.996 { highlightCount += 1 }
        }

        func normalise(_ values: [Double]) -> [Double] {
            guard let peak = values.max(), peak > 0 else { return values }
            return values.map { $0 / peak }
        }

        return HistogramData(
            red: normalise(red),
            green: normalise(green),
            blue: normalise(blue),
            luma: normalise(luma),
            shadowClip: Double(shadowCount) / total,
            highlightClip: Double(highlightCount) / total,
            averageLuma: lumaSum / total
        )
    }

    // MARK: - Geometry helpers

    /// Rendered pixels / native pixels, used to scale noise thresholds for previews. Detail
    /// filters keep their pixel radius at every size so the preview matches the export.
    private func renderScale(for image: CIImage, document: PhotoDocument) -> CGFloat {
        let renderedEdge = max(image.extent.width, image.extent.height)
        let nativeEdge = max(document.nativeSize.width, document.nativeSize.height)
        guard renderedEdge > 0, nativeEdge > 0 else { return 1 }
        return min(1, renderedEdge / nativeEdge)
    }

    private func normalised(_ image: CIImage) -> CIImage {
        let extent = image.extent
        if extent.origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
    }

    private func scaleToFit(_ image: CIImage, maxDimension: CGFloat) -> CIImage {
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        guard let f = CIFilter(name: "CILanczosScaleTransform") else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        f.setValue(scale, forKey: kCIInputScaleKey)
        f.setValue(1.0, forKey: kCIInputAspectRatioKey)
        return f.outputImage ?? image
    }

    // MARK: - Writing

    private func write(cgImage: CGImage, to url: URL, format: ExportFormat, quality: Double) throws {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ExportError.writeFailed
        }
        var properties: [CFString: Any] = [:]
        if format.supportsQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = quality.clamped(to: 0...1)
        }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.writeFailed
        }
    }
}

extension ExportFormat {
    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .tiff: return .tiff
        case .heif: return .heic
        }
    }
}

enum ExportError: LocalizedError {
    case renderFailed
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .renderFailed: return L.t("error.renderFailed")
        case .writeFailed: return L.t("error.writeFailed")
        }
    }
}
