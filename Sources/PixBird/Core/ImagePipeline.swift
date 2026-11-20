import CoreImage
import Foundation

/// The creative pipeline: takes an already decoded (and, for RAW, already partly adjusted)
/// source image and applies the edit in the professional order:
///
///   denoise → white balance → tone curve → vibrance/saturation → clarity → mono → sharpen
///
/// The order matters: denoising before tone avoids amplifying noise with the tone curve, the
/// tone curve is one single pass, local contrast (clarity) never touches the highlights, the
/// monochrome conversion is a luminance-accurate desaturation, and output sharpening is last so
/// it survives everything else.
enum ImagePipeline {

    struct Configuration {
        /// Rendered pixels / native pixels. Used to scale noise thresholds for previews.
        var renderScale: CGFloat = 1
        var isRAW: Bool = false
        /// Adjustments the RAW decoder already consumed; never apply those twice.
        var rawMapped: RAWSupport.MappedAdjustments = []
        /// Set by the engine when the neural denoiser already produced the pixels. The fast
        /// bilateral stage is skipped entirely; everything else runs unchanged.
        var skipDenoise: Bool = false

        static let standard = Configuration()
    }

    /// Applies the full pipeline. Always returns an image with the same extent as `input`.
    static func process(
        _ input: CIImage,
        adjustments: Adjustments,
        configuration: Configuration
    ) -> CIImage {
        let a = adjustments.clamped()
        let extent = input.extent
        var image = input

        // MARK: 1. Noise reduction
        if a.hasDenoise, !configuration.skipDenoise {
            let mapped = configuration.rawMapped
            let decoderDidLuma = configuration.isRAW && mapped.contains(.luminanceNoiseReduction)
            let decoderDidChroma = configuration.isRAW && mapped.contains(.colorNoiseReduction)
            if !(decoderDidLuma && decoderDidChroma) {
                if let denoised = DenoiseFilter.apply(
                    to: image,
                    luminanceNR: decoderDidLuma ? 0 : a.luminanceNR,
                    chromaNR: decoderDidChroma ? 0 : a.chromaNR,
                    detailPreserve: a.detailPreserve,
                    renderScale: configuration.renderScale
                ) {
                    image = denoised
                }
            }
        }

        // MARK: 2. White balance
        let decoderDidWhiteBalance = configuration.isRAW && configuration.rawMapped.contains(.whiteBalance)
        if !decoderDidWhiteBalance, a.temperature != 0 || a.tint != 0,
           let balanced = whiteBalance(image, temperature: a.temperature, tint: a.tint) {
            image = balanced
        }

        // MARK: 3. Tone curve (one smooth monotone pass)
        let tone = ToneCurveBuilder.Parameters(a)
        if !tone.isNeutral, let filter = CIFilter(name: "CIColorCurves") {
            filter.setValue(image, forKey: kCIInputImageKey)
            filter.setValue(ToneCurveBuilder.lutData(parameters: tone) as NSData, forKey: "inputCurvesData")
            filter.setValue(CIVector(x: 0, y: 1), forKey: "inputCurvesDomain")
            filter.setValue(ProcessingEngine.workingColorSpace, forKey: "inputColorSpace")
            image = filter.outputImage ?? image
        }

        // MARK: 4. Vibrance / saturation
        if !a.monochrome {
            if a.vibrance != 0, let filter = CIFilter(name: "CIVibrance") {
                filter.setValue(image, forKey: kCIInputImageKey)
                filter.setValue(a.vibrance / 100.0, forKey: "inputAmount")
                image = filter.outputImage ?? image
            }
            if a.saturation != 0, let filter = CIFilter(name: "CIColorControls") {
                filter.setValue(image, forKey: kCIInputImageKey)
                filter.setValue(max(0, 1 + a.saturation / 100.0), forKey: kCIInputSaturationKey)
                image = filter.outputImage ?? image
            }
        }

        // MARK: 5. Clarity (subtle local contrast, midtone masked, halo free)
        if a.clarity != 0, let clarified = DenoiseFilter.applyClarity(to: image, amount: a.clarity) {
            image = clarified
        }

        // MARK: 6. Monochrome (luminance-accurate Rec.709 desaturation, keeps slider control)
        if a.monochrome, let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(image, forKey: kCIInputImageKey)
            filter.setValue(0.0, forKey: kCIInputSaturationKey)
            image = filter.outputImage ?? image
        }

        // MARK: 7. Output sharpening (last)
        let decoderDidSharpen = configuration.isRAW && configuration.rawMapped.contains(.sharpness)
        if a.sharpenAmount > 0, !decoderDidSharpen,
           let sharpened = DenoiseFilter.applySharpen(
            to: image,
            amount: a.sharpenAmount,
            radius: a.sharpenRadius,
            renderScale: configuration.renderScale
           ) {
            image = sharpened
        }

        return image.cropped(to: extent)
    }

    // MARK: - White balance

    /// White balance for non-RAW images and for RAW files whose decoder could not map it.
    ///
    /// The slider is -100...100. Positive temperature means "warmer": the target neutral is
    /// pushed towards a lower Kelvin value, which is exactly what `CITemperatureAndTint` needs
    /// to render a warmer image (verified against rendered grey patches). Positive tint is
    /// magenta, so the target tint goes negative.
    static func whiteBalance(_ image: CIImage, temperature: Double, tint: Double) -> CIImage? {
        guard let filter = CIFilter(name: "CITemperatureAndTint") else { return nil }
        let kelvin = 6500.0 * pow(2.0, -(temperature / 100.0) * 0.8)
        let targetTemperature = min(20_000, max(2_000, kelvin))
        let targetTint = min(150, max(-150, -(tint / 100.0) * 40))
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
        filter.setValue(CIVector(x: targetTemperature, y: targetTint), forKey: "inputTargetNeutral")
        return filter.outputImage
    }
}
