import Foundation

// MARK: - Denoise mode

/// Which noise-reduction engine to use.
enum DenoiseMode: String, Codable, CaseIterable, Identifiable {
    /// Fast edge-preserving bilateral filter (the classic PixBird denoiser).
    case fast
    /// On-device neural network (Core ML) for high-ISO photos; slower, much cleaner.
    case neural

    var id: String { rawValue }
}

/// Which neural network to use in AI mode.
enum NeuralQuality: String, Codable, CaseIterable, Identifiable {
    /// The compact model that ships with 1.3: fast, good for most high-ISO photos.
    case standard
    /// A larger network trained with real-camera noise calibration: slower, keeps more detail.
    case max
    /// Mature real-world SIDD model (NAFNet width32, MIT): best denoise/detail, slowest.
    case pro

    var id: String { rawValue }
}

// MARK: - Adjustments (the complete, serializable edit state of one photo)

/// Every slider in PixBird writes into exactly one field here.
/// The whole struct is `Codable`, so presets, sidecars and the undo stack are trivial.
struct Adjustments: Codable, Equatable, Hashable {
    // MARK: Denoise
    /// Master switch for noise reduction.
    var denoiseEnabled: Bool = true
    /// Luminance (grain) noise reduction, 0...100.
    var luminanceNR: Double = 0
    /// Chroma (colour blotch) noise reduction, 0...100.
    var chromaNR: Double = 0
    /// How much fine detail survives the denoiser, 0...100.
    var detailPreserve: Double = 50
    /// Noise-reduction engine.
    var denoiseMode: DenoiseMode = .fast
    /// Neural denoise strength (blend between original and network output), 0...100.
    var neuralStrength: Double = 80
    /// Which neural network AI mode uses. Pro is the best-quality real-noise model; the user can
    /// pick standard/max for speed.
    var neuralQuality: NeuralQuality = .pro

    // MARK: Detail
    /// Output sharpening amount, 0...100.
    var sharpenAmount: Double = 0
    /// Output sharpening radius in pixels, 0.5...3.0.
    var sharpenRadius: Double = 1.0

    // MARK: Light
    /// Exposure in stops, -4...4.
    var exposure: Double = 0
    /// Midtone contrast, -100...100.
    var contrast: Double = 0
    /// Highlight recovery, -100...100 (negative pulls highlights down).
    var highlights: Double = 0
    /// Shadow lift, -100...100 (positive opens shadows).
    var shadows: Double = 0
    /// White point, -100...100.
    var whites: Double = 0
    /// Black point, -100...100.
    var blacks: Double = 0
    /// Local midtone contrast / clarity, -100...100.
    var clarity: Double = 0

    // MARK: Color
    /// Warm/cool balance, -100 (cool) ... 100 (warm).
    var temperature: Double = 0
    /// Green/magenta balance, -100 (green) ... 100 (magenta).
    var tint: Double = 0
    /// Vibrance protects skin tones, -100...100.
    var vibrance: Double = 0
    /// Global saturation, -100...100.
    var saturation: Double = 0
    /// Black & white conversion.
    var monochrome: Bool = false

    /// The identity edit: no denoise, no tone or colour change, no sharpening. This is what
    /// "Neutral" means, what the before/after comparison shows as "Before", and what Reset
    /// returns to.
    static let neutral = Adjustments()

    var isNeutral: Bool { self == Adjustments() }

    /// True when the current mode will actually run a denoise stage.
    var hasDenoise: Bool {
        guard denoiseEnabled else { return false }
        switch denoiseMode {
        case .neural: return neuralStrength > 0.01
        case .fast: return luminanceNR > 0.01 || chromaNR > 0.01
        }
    }

    /// Clamp every value into its supported range. Called before rendering and when
    /// values arrive from JSON / presets / drag gestures.
    func clamped() -> Adjustments {
        var a = self
        a.luminanceNR = a.luminanceNR.clamped(to: 0...100)
        a.chromaNR = a.chromaNR.clamped(to: 0...100)
        a.detailPreserve = a.detailPreserve.clamped(to: 0...100)
        a.neuralStrength = a.neuralStrength.clamped(to: 0...100)
        a.sharpenAmount = a.sharpenAmount.clamped(to: 0...100)
        a.sharpenRadius = a.sharpenRadius.clamped(to: 0.5...3.0)
        a.exposure = a.exposure.clamped(to: -4...4)
        a.contrast = a.contrast.clamped(to: -100...100)
        a.highlights = a.highlights.clamped(to: -100...100)
        a.shadows = a.shadows.clamped(to: -100...100)
        a.whites = a.whites.clamped(to: -100...100)
        a.blacks = a.blacks.clamped(to: -100...100)
        a.clarity = a.clarity.clamped(to: -100...100)
        a.temperature = a.temperature.clamped(to: -100...100)
        a.tint = a.tint.clamped(to: -100...100)
        a.vibrance = a.vibrance.clamped(to: -100...100)
        a.saturation = a.saturation.clamped(to: -100...100)
        return a
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Presets

struct Preset: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    let adjustments: Adjustments

    static let builtIn: [Preset] = [
        Preset(
            id: "neutral",
            name: "Neutral",
            summary: "No look applied",
            symbol: "circle.dashed",
            adjustments: .neutral
        ),
        Preset(
            id: "clean",
            name: "Clean",
            summary: "Balanced noise control and gentle contrast",
            symbol: "sparkles",
            adjustments: Adjustments(
                luminanceNR: 42, chromaNR: 52, detailPreserve: 58,
                sharpenAmount: 8, sharpenRadius: 1.0,
                exposure: 0, contrast: 8, highlights: -18, shadows: 12, whites: 4, blacks: -4, clarity: 2,
                temperature: 2, tint: 0, vibrance: 12, saturation: 0
            )
        ),
        Preset(
            id: "punchy",
            name: "Punchy",
            summary: "Deep contrast, saturated colour",
            symbol: "bolt.fill",
            adjustments: Adjustments(
                luminanceNR: 20, chromaNR: 40, detailPreserve: 60,
                sharpenAmount: 18, sharpenRadius: 1.0,
                exposure: 0.05, contrast: 26, highlights: -22, shadows: 8, whites: 8, blacks: -14, clarity: 22,
                temperature: 6, tint: 0, vibrance: 30, saturation: 6
            )
        ),
        Preset(
            id: "portrait",
            name: "Portrait",
            summary: "Soft skin, lifted shadows",
            symbol: "person.crop.circle",
            adjustments: Adjustments(
                luminanceNR: 40, chromaNR: 35, detailPreserve: 45,
                sharpenAmount: 6, sharpenRadius: 1.0,
                exposure: 0.08, contrast: -4, highlights: -12, shadows: 20, whites: 2, blacks: 4, clarity: -12,
                temperature: 8, tint: 3, vibrance: 10, saturation: -2
            )
        ),
        Preset(
            id: "landscape",
            name: "Landscape",
            summary: "Open shadows, crisp colour",
            symbol: "mountain.2.fill",
            adjustments: Adjustments(
                luminanceNR: 15, chromaNR: 40, detailPreserve: 65,
                sharpenAmount: 16, sharpenRadius: 1.0,
                exposure: 0, contrast: 14, highlights: -35, shadows: 22, whites: 6, blacks: -8, clarity: 18,
                temperature: 4, tint: -4, vibrance: 26, saturation: 4
            )
        ),
        Preset(
            id: "film",
            name: "Film",
            summary: "Faded blacks, muted colour",
            symbol: "film",
            adjustments: Adjustments(
                luminanceNR: 35, chromaNR: 45, detailPreserve: 50,
                sharpenAmount: 4, sharpenRadius: 1.0,
                exposure: 0.05, contrast: -10, highlights: -8, shadows: 10, whites: -4, blacks: 16, clarity: -6,
                temperature: 10, tint: 4, vibrance: -6, saturation: -10
            )
        ),
        Preset(
            id: "mono",
            name: "Mono",
            summary: "High-contrast black & white",
            symbol: "circle.lefthalf.filled",
            adjustments: Adjustments(
                luminanceNR: 30, chromaNR: 0, detailPreserve: 65,
                sharpenAmount: 14, sharpenRadius: 1.0,
                exposure: 0, contrast: 20, highlights: -10, shadows: 6, whites: 6, blacks: -12, clarity: 14,
                temperature: 0, tint: 0, vibrance: 0, saturation: 0, monochrome: true
            )
        )
    ]

    static func preset(id: String) -> Preset? {
        builtIn.first { $0.id == id }
    }
}

// MARK: - Compare

enum CompareMode: String, CaseIterable, Identifiable {
    case after
    case split
    case before

    var id: String { rawValue }

    var label: String {
        switch self {
        case .after: return "After"
        case .split: return "Split"
        case .before: return "Before"
        }
    }

    var symbol: String {
        switch self {
        case .after: return "square.righthalf.filled"
        case .split: return "rectangle.split.2x1"
        case .before: return "square.lefthalf.filled"
        }
    }
}

// MARK: - Export

enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case jpeg
    case png
    case tiff
    case heif

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .tiff: return "TIFF"
        case .heif: return "HEIF"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .tiff: return "tif"
        case .heif: return "heic"
        }
    }

    var supportsQuality: Bool {
        self == .jpeg || self == .heif
    }
}
