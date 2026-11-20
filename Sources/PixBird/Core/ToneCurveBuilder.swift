import CoreGraphics
import Foundation

// MARK: - Tone curve builder
//
// The whole tonal section of the edit is expressed as ONE smooth, monotonic transfer
// function of the input pixel value (sRGB-encoded working space):
//
//     exposure  ->  blacks / whites  ->  shadows / highlights  ->  contrast
//
// Everything is composed in a single function so the pipeline can apply it in one pass.
// The function is sampled into a 1024-entry lookup table (`lutData`) and applied with a
// single `CIColorCurves` filter: one interpolation stage, no stacked exposure/contrast/
// highlight filters, therefore no double-clipping and no banding.
//
// Design rules that make the sliders behave like a professional editor:
//   * exposure is a linear-light gain (2^EV) applied to linear values, clamped once,
//   * blacks/whites move the endpoints of the response (black point lift / white gain),
//   * shadows is a gamma blend weighted towards the low end (positive lifts, negative
//     deepens), highlights is the mirrored gamma blend for the high end (negative
//     recovers, positive brightens). Both fix the 0 and 1 endpoints,
//   * contrast is a smootherstep (inverse for negative values) blended with the identity,
//     which keeps 0 and 1 fixed and never inverts,
//   * the final LUT is forced non-decreasing, so no slider combination can ever produce
//     a tone reversal (negative derivative) that would show up as banding or solarisation.
//
// Note: `CIToneCurve` was evaluated for this stage. On the current macOS build it applies
// its 5-point spline in an sRGB-assumed domain regardless of the CIContext working space
// and returns non-monotonic results for real curves when the context works in sRGB
// (measured: a (0.5, 0.75) control point maps 0.5 -> 0.52 and dips below neighbouring
// samples). A 5-point spline also cannot represent the full composite response. The
// single LUT gives exactly the intended smooth monotone curve, so `controlPoints` is kept
// as the canonical 5-point description for parity/inspection while the renderer uses the
// exact LUT.

struct ToneCurveBuilder {

    /// The tonal parameters of one edit, i.e. everything that feeds the single tone curve.
    struct Parameters: Equatable {
        var exposure: Double
        var contrast: Double
        var highlights: Double
        var shadows: Double
        var whites: Double
        var blacks: Double

        static let neutral = Parameters(
            exposure: 0, contrast: 0, highlights: 0, shadows: 0, whites: 0, blacks: 0
        )

        init(exposure: Double, contrast: Double, highlights: Double, shadows: Double, whites: Double, blacks: Double) {
            self.exposure = exposure
            self.contrast = contrast
            self.highlights = highlights
            self.shadows = shadows
            self.whites = whites
            self.blacks = blacks
        }

        init(_ adjustments: Adjustments) {
            self.init(
                exposure: adjustments.exposure,
                contrast: adjustments.contrast,
                highlights: adjustments.highlights,
                shadows: adjustments.shadows,
                whites: adjustments.whites,
                blacks: adjustments.blacks
            )
        }

        var isNeutral: Bool {
            exposure == 0 && contrast == 0 && highlights == 0
                && shadows == 0 && whites == 0 && blacks == 0
        }
    }

    /// Number of entries in the sampled curve. 1024 is far beyond 8-bit output precision,
    /// so interpolation between entries is invisible.
    static let lutResolution = 1024

    // MARK: - The transfer function

    /// Maps one sRGB-encoded input value (0...1) to its output value.
    static func curveValue(at x: Double, parameters p: Parameters) -> Double {
        var v = clamp01(x)

        // 1. Exposure: a gain of 2^EV in linear light, re-encoded. This is what makes the
        //    exposure slider behave exactly like a camera stop.
        if p.exposure != 0 {
            let linear = sRGBToLinear(v) * pow(2.0, p.exposure)
            v = linearToSRGB(min(linear, 1.0))
        }

        // 2. Black / white points: positive blacks lifts the black point (faded film look),
        //    negative blacks crushes it; whites lowers/raises the white point.
        if p.blacks != 0 || p.whites != 0 {
            let lift = (p.blacks / 100.0) * 0.14
            let gain = 1.0 + (p.whites / 100.0) * 0.30
            v = clamp01(lift + v * (1.0 - lift) * gain)
        }

        // 3. Shadows: gamma blend that only bites at the low end. The weight (1-x)^2 keeps
        //    the black point and midtones mostly intact.
        if p.shadows != 0 {
            let amount = p.shadows / 100.0
            let gamma = pow(2.0, -amount * 1.5)
            let weight = (1.0 - v) * (1.0 - v)
            let shaped = pow(max(v, 0.0), gamma)
            v = clamp01((1.0 - weight) * v + weight * shaped)
        }

        // 4. Highlights: mirrored gamma blend for the high end. Negative recovers highlights,
        //    positive opens them. The white point stays fixed.
        if p.highlights != 0 {
            let amount = p.highlights / 100.0
            let gamma = pow(2.0, amount * 1.5)
            let weight = v * v
            let shaped = 1.0 - pow(max(1.0 - v, 0.0), gamma)
            v = clamp01((1.0 - weight) * v + weight * shaped)
        }

        // 5. Contrast: an S-curve blended in. Smootherstep has zero slope at both ends, so
        //    the endpoints never move; the inverse is used for negative contrast.
        if p.contrast != 0 {
            v = applyContrast(v, amount: p.contrast / 100.0)
        }

        return clamp01(v)
    }

    // MARK: - Sampled LUT

    /// 1024 RGB triplets of float32 (interleaved R,G,B) for `CIColorCurves`.
    static func lutData(parameters: Parameters) -> Data {
        let count = lutResolution
        var values = [Float](repeating: 0, count: count * 3)

        if parameters.isNeutral {
            for i in 0..<count {
                let v = Float(i) / Float(count - 1)
                values[i * 3] = v
                values[i * 3 + 1] = v
                values[i * 3 + 2] = v
            }
        } else {
            var previous: Double = 0
            for i in 0..<count {
                let x = Double(i) / Double(count - 1)
                var y = curveValue(at: x, parameters: parameters)
                // Force a non-decreasing response: guarantees a valid, inversion-free curve
                // for every combination of slider extremes.
                if y < previous { y = previous }
                previous = y
                let encoded = Float(y)
                values[i * 3] = encoded
                values[i * 3 + 1] = encoded
                values[i * 3 + 2] = encoded
            }
        }

        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// The canonical five CIToneCurve-style control points of the composite curve.
    /// Kept for inspection / parity with the documented five-point formulation.
    static func controlPoints(parameters: Parameters) -> [CGPoint] {
        let positions: [Double] = [0, 0.25, 0.5, 0.75, 1]
        var points: [CGPoint] = []
        var previous: Double = 0
        for position in positions {
            var y = curveValue(at: position, parameters: parameters)
            if y < previous { y = previous }
            previous = y
            points.append(CGPoint(x: position, y: y))
        }
        return points
    }

    // MARK: - Helpers

    static func applyContrast(_ value: Double, amount: Double) -> Double {
        let x = clamp01(value)
        if amount >= 0 {
            return clamp01((1 - amount) * x + amount * smootherstep(x))
        }
        let inverse = inverseSmootherstep(x)
        return clamp01((1 + amount) * x + -amount * inverse)
    }

    @inline(__always)
    static func clamp01(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    @inline(__always)
    static func smootherstep(_ x: Double) -> Double {
        let t = clamp01(x)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// Inverse of `smootherstep` on 0...1, found by bisection (only used while building the
    /// curve, at most a few thousand times per slider change).
    static func inverseSmootherstep(_ y: Double) -> Double {
        let target = clamp01(y)
        if target <= 0 { return 0 }
        if target >= 1 { return 1 }
        var low = 0.0
        var high = 1.0
        for _ in 0..<32 {
            let mid = (low + high) * 0.5
            if smootherstep(mid) < target { low = mid } else { high = mid }
        }
        return (low + high) * 0.5
    }

    /// Exact sRGB electro-optical transfer function.
    @inline(__always)
    static func sRGBToLinear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    @inline(__always)
    static func linearToSRGB(_ value: Double) -> Double {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1.0 / 2.4) - 0.055
    }
}
