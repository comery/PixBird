import CoreImage
import Foundation
import Metal

// MARK: - Metal kernels (compiled from a source string, no .metal resource needed)

/// Custom Core Image Metal kernels used by the imaging pipeline.
///
/// The denoiser is an edge-preserving (bilateral-style) filter that separates luminance from
/// chrominance:
///   * luminance is averaged with a range weight on luma difference, so real edges keep
///     their contrast instead of being blended across (no halos, no smearing),
///   * chrominance is averaged over a slightly larger support with a luma-similarity weight,
///     which kills colour blotches without bleeding colour across tonal edges.
///
/// The kernels are compiled once, lazily, from a Metal source string via
/// `CIKernel.kernels(withMetalString:)` (requires a Metal-backed CIContext on a device with
/// dynamic library support, i.e. every Apple Silicon Mac). If compilation fails, callers fall
/// back to Core Image's `CINoiseReduction` / `CIUnsharpMask`.
final class MetalKernels: @unchecked Sendable {
    static let shared = MetalKernels()

    let denoise: CIKernel?
    let clarity: CIKernel?
    let sharpen: CIKernel?

    private init() {
        // Dynamic CI kernels need a Metal device that supports dynamic libraries.
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsDynamicLibraries else {
            denoise = nil
            clarity = nil
            sharpen = nil
            return
        }
        do {
            let kernels = try CIKernel.kernels(withMetalString: Self.source)
            denoise = kernels.first { $0.name == "pixbirdDenoise" }
            clarity = kernels.first { $0.name == "pixbirdClarity" }
            sharpen = kernels.first { $0.name == "pixbirdSharpen" }
        } catch {
            denoise = nil
            clarity = nil
            sharpen = nil
        }
    }

    /// The Metal source. Pixel values are sRGB-encoded (the engine works in sRGB), which is the
    /// right domain for perceptual noise thresholds and sharpening.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    #include <CoreImage/CoreImage.h>

    extern "C" {
    namespace coreimage {

    [[ stitchable ]] float4 pixbirdDenoise(coreimage::sampler img,
                                           float2 imgExtent,
                                           float lumaSigma,
                                           float chromaSigma,
                                           float lumaRadius,
                                           float chromaRadius) {
        const float3 lumaWeights = float3(0.2126, 0.7152, 0.0722);
        float2 lo = float2(1.0);
        float2 hi = imgExtent - float2(2.0);
        float2 coord = clamp(img.coord(), lo, hi);
        float4 center = img.sample(coord);
        float centerLuma = dot(center.rgb, lumaWeights);

        int rl = int(lumaRadius + 0.5);
        int rc = int(chromaRadius + 0.5);
        int rmax = max(rl, rc);
        float lumaSigma2 = max(2.0 * lumaSigma * lumaSigma, 1e-6);
        float chromaSigma2 = max(2.0 * chromaSigma * chromaSigma, 1e-6);
        float spatialL = max(2.0 * 0.30 * float(max(rl, 1)) * float(max(rl, 1)), 1e-6);
        float spatialC = max(2.0 * 0.30 * float(max(rc, 1)) * float(max(rc, 1)), 1e-6);

        float lumaAccum = 0.0;
        float lumaWeight = 0.0;
        float3 chromaAccum = float3(0.0);
        float chromaWeight = 0.0;

        for (int dy = -rmax; dy <= rmax; ++dy) {
            for (int dx = -rmax; dx <= rmax; ++dx) {
                int d2 = dx * dx + dy * dy;
                float2 p = clamp(coord + float2(float(dx), float(dy)), lo, hi);
                float4 sampleValue = img.sample(p);
                float sampleLuma = dot(sampleValue.rgb, lumaWeights);
                float lumaDelta = sampleLuma - centerLuma;
                float spatial = float(d2);
                if (d2 <= rl * rl) {
                    float w = exp(-(lumaDelta * lumaDelta / lumaSigma2 + spatial / spatialL));
                    lumaAccum += w * sampleLuma;
                    lumaWeight += w;
                }
                if (d2 <= rc * rc) {
                    // Weight chroma by luma similarity only: chroma differences are exactly
                    // the colour noise this stage is meant to remove.
                    float wc = exp(-(lumaDelta * lumaDelta / chromaSigma2 + spatial / spatialC));
                    chromaAccum += wc * (sampleValue.rgb - float3(sampleLuma));
                    chromaWeight += wc;
                }
            }
        }

        float filteredLuma = lumaAccum / max(lumaWeight, 1e-4);
        float3 filteredChroma = chromaAccum / max(chromaWeight, 1e-4);
        float3 result = float3(filteredLuma) + filteredChroma;
        return float4(clamp(result, 0.0, 1.0), center.a);
    }

    [[ stitchable ]] float4 pixbirdClarity(coreimage::sampler img,
                                           coreimage::sampler blurred,
                                           float amount,
                                           float2 imgExtent) {
        float2 coord = clamp(img.coord(), float2(1.0), imgExtent - float2(2.0));
        float4 base = img.sample(coord);
        float4 blur = blurred.sample(coord);
        float luma = dot(base.rgb, float3(0.2126, 0.7152, 0.0722));
        // Midtone mask: protect highlights and deep shadows, where local contrast
        // amplification would create halos or blocky noise.
        float mask = clamp(4.0 * luma * (1.0 - luma), 0.0, 1.0);
        float3 result = base.rgb + amount * mask * (base.rgb - blur.rgb);
        return float4(clamp(result, 0.0, 1.0), base.a);
    }

    [[ stitchable ]] float4 pixbirdSharpen(coreimage::sampler img,
                                           coreimage::sampler blurred,
                                           float amount,
                                           float2 imgExtent) {
        float2 coord = clamp(img.coord(), float2(1.0), imgExtent - float2(2.0));
        float4 base = img.sample(coord);
        float4 blur = blurred.sample(coord);
        float3 result = base.rgb + amount * (base.rgb - blur.rgb);
        return float4(clamp(result, 0.0, 1.0), base.a);
    }

    }
    }
    """
}

// MARK: - Denoise

/// Luminance / chrominance noise reduction. Uses the custom Metal kernel when available and
/// falls back to `CINoiseReduction` otherwise.
enum DenoiseFilter {

    /// Applies denoising. Returns `nil` only when both the kernel and the fallback fail.
    /// The strengths are passed explicitly so RAW exports can zero out the component that the
    /// RAW decoder already handled.
    static func apply(
        to image: CIImage,
        luminanceNR: Double,
        chromaNR: Double,
        detailPreserve: Double,
        renderScale: CGFloat
    ) -> CIImage? {
        let lumaStrength = min(max(luminanceNR, 0), 100) / 100.0
        let chromaStrength = min(max(chromaNR, 0), 100) / 100.0
        guard lumaStrength > 0.001 || chromaStrength > 0.001 else { return image }
        let detail = min(max(detailPreserve, 0), 100) / 100.0
        let scale = Double(min(max(renderScale, 0.25), 1.0))

        // Higher NR -> wider support; higher detail preservation -> tighter support and a
        // sharper luma-difference cut-off (fewer pixels qualify as "same tone").
        let baseRadius = (1.6 + lumaStrength * 3.4) * (1.0 - detail * 0.28)
        let lumaRadius = lumaStrength > 0.001 ? max(1, min(5, Int(baseRadius.rounded()))) : 0
        // Chroma blotches are physically larger than luma grain, so they need a wider
        // support; a zero chroma setting must leave chroma completely untouched.
        let chromaBase = max(3, min(6, lumaRadius + 2 + Int(chromaStrength * 2)))
        let chromaRadius = chromaStrength > 0.001 ? chromaBase : 0

        // Range sigmas are in sRGB value units (working space). They shrink at preview
        // resolution, where downscaling has already averaged away part of the noise.
        let sigmaScale = 0.45 + 0.55 * scale
        let lumaSigma = ((0.112 - detail * 0.056) * (0.28 + 0.72 * lumaStrength) + 0.006) * sigmaScale
        let chromaSigma = ((0.18 - detail * 0.10) * (0.30 + 0.70 * chromaStrength) + 0.010) * sigmaScale

        if let kernel = MetalKernels.shared.denoise {
            let extent = image.extent
            let arguments: [Any] = [
                image,
                CIVector(x: extent.width, y: extent.height),
                Float(lumaSigma),
                Float(chromaSigma),
                Float(lumaRadius),
                Float(chromaRadius)
            ]
            let roi: CIKernelROICallback = { index, rect in
                index == 0 ? rect.insetBy(dx: -CGFloat(max(lumaRadius, chromaRadius)) - 1,
                                          dy: -CGFloat(max(lumaRadius, chromaRadius)) - 1) : rect
            }
            if let output = kernel.apply(extent: extent, roiCallback: roi, arguments: arguments) {
                return output
            }
        }

        // Fallback: Core Image's built-in noise reduction (luma only). Chroma blotches are
        // still reduced a little by the smoothing inherent in this filter.
        guard let filter = CIFilter(name: "CINoiseReduction") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(0.02 + 0.10 * lumaStrength, forKey: "inputNoiseLevel")
        filter.setValue(0.2 + 0.4 * detail, forKey: "inputSharpness")
        return filter.outputImage ?? image
    }

    // MARK: - Detail (clarity + sharpening)

    /// Local midtone contrast ("clarity"): a large-radius high pass, masked to midtones and
    /// applied with a small gain so it never produces halos.
    static func applyClarity(to image: CIImage, amount: Double) -> CIImage? {
        guard abs(amount) > 0.001 else { return image }
        let longEdge = max(image.extent.width, image.extent.height)
        let radius = max(6.0, Double(longEdge) * 0.012)
        guard let blurred = gaussianBlur(image, radius: radius) else { return image }
        let strength = (amount / 100.0) * 0.38
        if let kernel = MetalKernels.shared.clarity {
            let extent = image.extent
            let arguments: [Any] = [
                image,
                blurred,
                Float(strength),
                CIVector(x: extent.width, y: extent.height)
            ]
            let roi: CIKernelROICallback = { _, rect in rect }
            if let output = kernel.apply(extent: extent, roiCallback: roi, arguments: arguments) {
                return output
            }
        }
        guard let filter = CIFilter(name: "CIUnsharpMask") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        filter.setValue(abs(strength) * 0.6, forKey: kCIInputIntensityKey)
        return filter.outputImage ?? image
    }

    /// Output sharpening: small-radius unsharp mask applied as the very last step.
    static func applySharpen(to image: CIImage, amount: Double, radius: Double, renderScale: CGFloat) -> CIImage? {
        guard amount > 0.001 else { return image }
        let renderScale = Double(min(max(renderScale, 0.2), 1.0))
        let blurRadius = max(0.5, min(3.0, radius * renderScale))
        guard let blurred = gaussianBlur(image, radius: blurRadius) else { return image }
        let strength = (amount / 100.0) * 0.55
        if let kernel = MetalKernels.shared.sharpen {
            let extent = image.extent
            let arguments: [Any] = [
                image,
                blurred,
                Float(strength),
                CIVector(x: extent.width, y: extent.height)
            ]
            let roi: CIKernelROICallback = { _, rect in rect }
            if let output = kernel.apply(extent: extent, roiCallback: roi, arguments: arguments) {
                return output
            }
        }
        guard let filter = CIFilter(name: "CIUnsharpMask") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(blurRadius, forKey: kCIInputRadiusKey)
        filter.setValue(strength, forKey: kCIInputIntensityKey)
        return filter.outputImage ?? image
    }

    // MARK: - Helpers

    static func gaussianBlur(_ image: CIImage, radius: Double) -> CIImage? {
        guard radius > 0.05, let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        return filter.outputImage
    }
}
