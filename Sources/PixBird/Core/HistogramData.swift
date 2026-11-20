import Foundation

// MARK: - Histogram

/// Normalised RGB + luminance histogram plus clipping statistics for one rendered frame.
/// All bins are in `0...1`, so charts can normalise against the maximum bin.
struct HistogramData: Equatable {
    var red: [Double] = []
    var green: [Double] = []
    var blue: [Double] = []
    var luma: [Double] = []

    /// Fraction of pixels crushed to black (0...1).
    var shadowClip: Double = 0
    /// Fraction of pixels blown to white (0...1).
    var highlightClip: Double = 0
    /// Average luminance (0...1).
    var averageLuma: Double = 0

    static let empty = HistogramData()

    var isAvailable: Bool { !luma.isEmpty }

    func peak() -> Double {
        max(luma.max() ?? 0, 0.0001)
    }
}
