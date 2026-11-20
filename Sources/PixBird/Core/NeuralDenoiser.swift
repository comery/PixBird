import Accelerate
import CoreGraphics
import CoreImage
import CoreML
import Foundation

/// On-device neural denoiser backed by one of two bundled Core ML models:
///   * `NeuralDenoiser.mlmodelc` — the compact standard model ("AI standard"),
///   * `NeuralDenoiserMax.mlmodelc` — the optional larger model ("AI max"),
///   * `NeuralDenoiserPro.mlmodelc` — the mature real-world SIDD model (NAFNet width32, "AI pro").
///
/// Both are residual CNNs operating on RGB tiles, float32-or-float16 multi-arrays shaped
/// `[1, 3, H, W]` with values in `0...1`. Tile size is read from `modelDescription`, never
/// hardcoded, and each model loads independently: if the large model is missing or broken the
/// selected quality silently resolves to the standard model (logged once), and if neither can
/// load the engine falls back to the fast bilateral denoiser.
///
/// Coordinate conventions (important — mixing them silently mirrors the image):
///   * Core Image uses a bottom-left origin: increasing y is up.
///   * `CIContext.render(_:toBitmap:rowBytes:bounds:...)` and the final `CGImage` both use
///     top-down bitmaps: buffer row 0 is the TOP row of the rendered `bounds` rect.
///   * This file therefore does all tile/band bookkeeping in TOP-DOWN image rows ("top row of
///     the image is row 0"). A tile whose top-down origin is `rowTop` covers CI y
///     `height - rowTop - tileHeight ... height - rowTop - 1`.
///
/// Inference is tiled with an overlap and a smooth feather so tile boundaries are invisible:
///
///   source pixels ──► tile render ──► MLMultiArray ──► Core ML ──► float RGB tile
///                        │                                            │
///                        └──────────► weighted accumulation ◄─────────┘
///                                              │
///                                     band finalise ──► RGB8 image
///
/// Pixel plumbing uses vImage/vDSP (channel de-interleave, float16 conversion, weighted
/// accumulation, quantise + re-interleave) so tile overhead stays low even in unoptimised
/// debug builds. Only one row-band of accumulators is kept in memory (band height = model
/// tile height), so full-resolution exports stay bounded.
final class NeuralDenoiser: @unchecked Sendable {
    static let shared = NeuralDenoiser()

    /// Metadata discovered from a compiled model.
    struct ModelInfo {
        /// Which quality setting this model serves.
        let quality: NeuralQuality
        let url: URL
        let inputName: String
        let outputName: String
        let inputWidth: Int
        let inputHeight: Int
        let inputDataType: MLMultiArrayDataType
        let outputDataType: MLMultiArrayDataType

        /// Stable identifier used in cache keys ("standard" / "max").
        var modelID: String { quality.rawValue }
    }

    /// Overlap in pixels between neighbouring tiles. ~48 px at the 512 px tile the model is
    /// trained for; scaled down for tiny smoke-test models so the stride stays sensible.
    static let preferredOverlap = 48

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// File name stem of the compiled model bundled for a quality setting.
    static func resourceName(for quality: NeuralQuality) -> String {
        switch quality {
        case .standard: return "NeuralDenoiser"
        case .max: return "NeuralDenoiserMax"
        case .pro: return "NeuralDenoiserPro"
        }
    }

    private enum LoadState {
        case unknown
        case loaded(ModelInfo, MLModel)
        case failed
    }

    /// Per-call scratch buffers reused for every tile.
    private final class WorkBuffers {
        let tileWidth: Int
        let tileHeight: Int
        let planeCount: Int
        /// ARGB8888 tile (W*H*4), top-down rows.
        let tileARGB: UnsafeMutablePointer<UInt8>
        /// Dummy alpha plane required by `vImageConvert_ARGB8888toPlanarF`.
        let alphaPlane: UnsafeMutablePointer<Float>
        /// Planar float RGB model input (3*W*H).
        let planarInput: UnsafeMutablePointer<Float>
        /// Planar float RGB model output (3*W*H).
        let planarOutput: UnsafeMutablePointer<Float>
        /// Column feather weights scaled by the row weight (W).
        let scaledWeights: UnsafeMutablePointer<Float>
        /// Element-wise product scratch (W).
        let weightedRow: UnsafeMutablePointer<Float>

        init?(tileWidth: Int, tileHeight: Int) {
            let planeCount = tileWidth * tileHeight
            self.tileWidth = tileWidth
            self.tileHeight = tileHeight
            self.planeCount = planeCount
            guard let tileARGB = malloc(planeCount * 4)?.assumingMemoryBound(to: UInt8.self),
                  let alphaPlane = malloc(planeCount * MemoryLayout<Float>.size)?.assumingMemoryBound(to: Float.self),
                  let planarInput = malloc(planeCount * 3 * MemoryLayout<Float>.size)?.assumingMemoryBound(to: Float.self),
                  let planarOutput = malloc(planeCount * 3 * MemoryLayout<Float>.size)?.assumingMemoryBound(to: Float.self),
                  let scaledWeights = malloc(tileWidth * MemoryLayout<Float>.size)?.assumingMemoryBound(to: Float.self),
                  let weightedRow = malloc(tileWidth * MemoryLayout<Float>.size)?.assumingMemoryBound(to: Float.self) else {
                return nil
            }
            self.tileARGB = tileARGB
            self.alphaPlane = alphaPlane
            self.planarInput = planarInput
            self.planarOutput = planarOutput
            self.scaledWeights = scaledWeights
            self.weightedRow = weightedRow
        }

        deinit {
            free(tileARGB)
            free(alphaPlane)
            free(planarInput)
            free(planarOutput)
            free(scaledWeights)
            free(weightedRow)
        }
    }

    /// Independent loading state for one model. All access guarded by `lock`.
    private final class ModelSlot {
        let quality: NeuralQuality
        var state: LoadState = .unknown
        var resolvedURL: URL?
        var didResolveURL = false

        init(quality: NeuralQuality) {
            self.quality = quality
        }
    }

    private let lock = NSLock()
    private let standardSlot = ModelSlot(quality: .standard)
    private let maxSlot = ModelSlot(quality: .max)
    private let proSlot = ModelSlot(quality: .pro)
    private var hasLoggedFailure = false
    private var hasLoggedMaxFallback = false
    private var loggedQualityFallbacks: Set<NeuralQuality> = []
    private var ranDebugRegressionCheck = false
    private var preloadStarted = false

    private init() {}

    private func slot(for quality: NeuralQuality) -> ModelSlot {
        switch quality {
        case .standard: return standardSlot
        case .max: return maxSlot
        case .pro: return proSlot
        }
    }

    // MARK: - Availability

    /// Cheap availability check for the UI (never loads the model). True when the standard
    /// model resource can be found and a load has not already failed in this process.
    var isAvailable: Bool { isAvailable(.standard) }

    /// Cheap availability check for the larger "AI max" model.
    var isMaxAvailable: Bool { isAvailable(.max) }

    /// Cheap availability check for the mature "AI pro" model.
    var isProAvailable: Bool { isAvailable(.pro) }

    /// Cheap per-model availability check. Never loads the model.
    func isAvailable(_ quality: NeuralQuality) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return availabilityLocked(for: quality)
    }

    private func availabilityLocked(for quality: NeuralQuality) -> Bool {
        let target = slot(for: quality)
        switch target.state {
        case .failed: return false
        case .loaded: return true
        case .unknown:
            if !target.didResolveURL {
                target.didResolveURL = true
                target.resolvedURL = Self.resolveModelURL(named: Self.resourceName(for: quality))
            }
            return target.resolvedURL != nil
        }
    }

    /// Loads the requested model and returns the quality that will actually be used.
    /// Fallback chain: `.pro` -> `.max` -> `.standard`; a missing/broken larger model is logged
    /// once and the next-smaller model is used instead. `nil` means no neural model can run.
    func resolveQuality(_ requested: NeuralQuality) -> NeuralQuality? {
        lock.lock()
        defer { lock.unlock() }
        switch requested {
        case .standard:
            return ensureLoadedLocked(.standard) ? .standard : nil
        case .max:
            if ensureLoadedLocked(.max) { return .max }
            logQualityFallbackOnce(attempted: .max)
            return ensureLoadedLocked(.standard) ? .standard : nil
        case .pro:
            if ensureLoadedLocked(.pro) { return .pro }
            logQualityFallbackOnce(attempted: .pro)
            if ensureLoadedLocked(.max) { return .max }
            return ensureLoadedLocked(.standard) ? .standard : nil
        }
    }

    private func logQualityFallbackOnce(attempted: NeuralQuality) {
        guard !loggedQualityFallbacks.contains(attempted) else { return }
        loggedQualityFallbacks.insert(attempted)
        let name = attempted == .pro ? "AI pro" : "AI max"
        NSLog("[PixBird] %@ denoiser unavailable; using the next smaller neural model", name)
    }

    /// Loads one model (caller holds `lock`). Returns true when it can run inference.
    private func ensureLoadedLocked(_ quality: NeuralQuality) -> Bool {
        let target = slot(for: quality)
        switch target.state {
        case .loaded: return true
        case .failed: return false
        case .unknown:
            if !target.didResolveURL {
                target.didResolveURL = true
                target.resolvedURL = Self.resolveModelURL(named: Self.resourceName(for: quality))
            }
            guard let url = target.resolvedURL else {
                target.state = .failed
                if quality == .standard { logFailureLocked("model resource not found") }
                return false
            }
            guard let loaded = Self.loadModel(at: url, quality: quality) else {
                target.state = .failed
                if quality == .standard { logFailureLocked("could not load \(url.lastPathComponent)") }
                return false
            }
            target.state = .loaded(loaded.info, loaded.model)
            return true
        }
    }

    /// Kicks off model loading on background queues so the first neural render does not pay
    /// for the load on top of the first inference. Both models are preloaded; the larger one is
    /// optional and silently skipped when it is missing.
    func preload() {
        lock.lock()
        let alreadyStarted = preloadStarted
        preloadStarted = true
        lock.unlock()
        guard !alreadyStarted else { return }
        Task.detached(priority: .utility) { [self] in
            _ = resolveQuality(.standard)
            runDebugRegressionCheckIfNeeded()
        }
        Task.detached(priority: .utility) { [self] in
            _ = resolveQuality(.max)
        }
        // The pro model is large (56 MB) and slow to load; preload it once in the background so
        // the first "AI 专业" selection does not pay a multi-second model-load pause.
        Task.detached(priority: .utility) { [self] in
            _ = resolveQuality(.pro)
        }
    }

    /// Loads a model if needed and returns its description, `nil` when unavailable.
    func modelInfo(for quality: NeuralQuality = .standard) -> ModelInfo? {
        lock.lock()
        let loaded = ensureLoadedLocked(quality)
        var info: ModelInfo?
        if loaded, case .loaded(let loadedInfo, _) = slot(for: quality).state {
            info = loadedInfo
        }
        lock.unlock()
        if loaded { runDebugRegressionCheckIfNeeded() }
        return info
    }

    // MARK: - Model resolution

    /// Resolution order: SwiftPM resource bundle, main bundle, per-user Application Support.
    static func resolveModelURL(named resourceName: String) -> URL? {
        let resourceExtension = "mlmodelc"
        let fileManager = FileManager.default

        // 1. SwiftPM resource bundle (PixBird_PixBird.bundle). Check that the bundle itself
        // exists before touching `Bundle.module`, whose accessor traps when it is missing.
        let bundleName = "PixBird_PixBird.bundle"
        var candidates: [URL?] = []
        if let override = ProcessInfo.processInfo.environment["PACKAGE_RESOURCE_BUNDLE_PATH"] {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(Bundle.main.resourceURL?.appendingPathComponent(bundleName))
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))
        for candidate in candidates {
            guard let bundleURL = candidate, fileManager.fileExists(atPath: bundleURL.path),
                  let bundle = Bundle(url: bundleURL),
                  let url = bundle.url(forResource: resourceName, withExtension: resourceExtension) else { continue }
            return url
        }
        // Same lookup through the generated accessor (safe now that a candidate exists).
        if candidates.contains(where: { $0.map { fileManager.fileExists(atPath: $0.path) } ?? false }),
           let url = Bundle.module.url(forResource: resourceName, withExtension: resourceExtension) {
            return url
        }

        // 2. Plain app bundle resource.
        if let url = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension) {
            return url
        }

        // 3. ~/Library/Application Support/PixBird/<name>.mlmodelc (overridable model).
        let support = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/PixBird", isDirectory: true)
            .appendingPathComponent("\(resourceName).\(resourceExtension)", isDirectory: true)
        if fileManager.fileExists(atPath: support.path) {
            return support
        }
        return nil
    }

    // MARK: - Loading & validation

    private static func loadModel(at url: URL, quality: NeuralQuality) -> (info: ModelInfo, model: MLModel)? {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: configuration) else { return nil }

        let description = model.modelDescription
        // The contract is strict on purpose: a mismatched model must fall back to the fast
        // denoiser instead of producing garbage or crashing. Third-party exports do not always
        // use the name "output" (NAFNet exports it as "denoised"), so accept the first declared
        // multi-array output.
        guard let input = description.inputDescriptionsByName["image"],
              let inputConstraint = input.multiArrayConstraint,
              let outputName = description.outputDescriptionsByName.keys.first,
              let output = description.outputDescriptionsByName[outputName],
              let outputConstraint = output.multiArrayConstraint else { return nil }

        let inputShape = inputConstraint.shape.map { $0.intValue }
        let outputShape = outputConstraint.shape.map { $0.intValue }
        guard inputShape.count == 4, outputShape.count == 4,
              inputShape[0] == 1, outputShape[0] == 1,
              inputShape[1] == 3, outputShape[1] == 3 else { return nil }

        let height = inputShape[2]
        let width = inputShape[3]
        guard height > 0, width > 0,
              height <= 4096, width <= 4096,
              outputShape[2] == height, outputShape[3] == width else { return nil }
        guard isSupported(inputConstraint.dataType), isSupported(outputConstraint.dataType) else { return nil }

        let info = ModelInfo(
            quality: quality,
            url: url,
            inputName: "image",
            outputName: outputName,
            inputWidth: width,
            inputHeight: height,
            inputDataType: inputConstraint.dataType,
            outputDataType: outputConstraint.dataType
        )
        return (info, model)
    }

    private static func isSupported(_ dataType: MLMultiArrayDataType) -> Bool {
        dataType == .float32 || dataType == .float16
    }

    // MARK: - Denoise

    /// Runs the network over the whole image and returns the (unblended) denoised image with the
    /// same extent as `image`. Returns `nil` when the model is unavailable or inference fails.
    ///
    /// The result is an 8-bit sRGB image: it is fed back into the creative pipeline and the
    /// editor always ends up at 8-bit output, so the network result is stored that way too.
    /// `quality` must be an already resolved quality (see `resolveQuality(_:)`).
    func denoise(_ image: CIImage, context: CIContext, quality: NeuralQuality = .standard) -> CIImage? {
        lock.lock()
        let loaded: (info: ModelInfo, model: MLModel)?
        if case .loaded(let info, let model) = slot(for: quality).state {
            loaded = (info, model)
        } else {
            loaded = nil
        }
        lock.unlock()
        guard let loaded else { return nil }

        let info = loaded.info
        let model = loaded.model
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1 else { return nil }

        let width = Int(extent.width.rounded(.up))
        let height = Int(extent.height.rounded(.up))
        let tileWidth = info.inputWidth
        let tileHeight = info.inputHeight
        let paddedWidth = max(width, tileWidth)
        let paddedHeight = max(height, tileHeight)

        let normalised = Self.zeroOrigin(image)
        let workingSource: CIImage
        if width < tileWidth || height < tileHeight {
            // Small image: extend with clamped edge pixels so every tile can be rendered. The
            // real pixels are placed at the TOP-LEFT of the padded canvas, which keeps padded
            // top-down rows 0..<height equal to the real image rows.
            let verticalPadding = CGFloat(paddedHeight - height)
            workingSource = normalised
                .transformed(by: CGAffineTransform(translationX: 0, y: verticalPadding))
                .clampedToExtent()
                .cropped(to: CGRect(x: 0, y: 0, width: paddedWidth, height: paddedHeight))
        } else {
            workingSource = normalised
        }

        let overlapX = min(Self.preferredOverlap, max(8, tileWidth / 4))
        let overlapY = min(Self.preferredOverlap, max(8, tileHeight / 4))
        let columnOrigins = Self.tileOrigins(imageSize: paddedWidth, tileSize: tileWidth, overlap: overlapX)
        let rowTops = Self.tileOrigins(imageSize: paddedHeight, tileSize: tileHeight, overlap: overlapY)
        guard !columnOrigins.isEmpty, !rowTops.isEmpty else { return nil }
        guard let work = WorkBuffers(tileWidth: tileWidth, tileHeight: tileHeight) else {
            logFailure("could not allocate inference buffers")
            return nil
        }

        let planeCount = tileWidth * tileHeight
        let bandRows = tileHeight
        let bandPlaneStride = paddedWidth * bandRows

        // Band accumulators (planar float RGB + per-pixel weight). All row indices are
        // TOP-DOWN image rows.
        guard let bandPlanesRaw = malloc(bandPlaneStride * 3 * MemoryLayout<Float>.size),
              let bandWeightRaw = malloc(bandPlaneStride * MemoryLayout<Float>.size) else {
            return nil
        }
        let bandPlanes = bandPlanesRaw.assumingMemoryBound(to: Float.self)
        let bandWeight = bandWeightRaw.assumingMemoryBound(to: Float.self)
        memset(bandPlanes, 0, bandPlaneStride * 3 * MemoryLayout<Float>.size)
        memset(bandWeight, 0, bandPlaneStride * MemoryLayout<Float>.size)
        let originalBand = UnsafeMutablePointer<UInt8>.allocate(capacity: width * bandRows * 4)
        originalBand.initialize(repeating: 0, count: width * bandRows * 4)
        let floatRow = UnsafeMutablePointer<Float>.allocate(capacity: width)
        let planar8Row = UnsafeMutablePointer<UInt8>.allocate(capacity: width * 3)
        defer {
            free(bandPlanesRaw)
            free(bandWeightRaw)
            originalBand.deallocate()
            floatRow.deallocate()
            planar8Row.deallocate()
        }

        // Streaming output: RGB8 (24 bits per pixel) allocated once and filled row band by row
        // band; nothing else holds a full-frame float copy.
        let outputByteCount = width * height * 3
        guard let outputRaw = malloc(outputByteCount) else { return nil }
        var outputOwnedByProvider = false
        defer {
            if !outputOwnedByProvider { free(outputRaw) }
        }
        memset(outputRaw, 0, outputByteCount)
        let output = outputRaw.assumingMemoryBound(to: UInt8.self)

        guard let inputArray = try? MLMultiArray(
            shape: [1, 3, NSNumber(value: tileHeight), NSNumber(value: tileWidth)],
            dataType: info.inputDataType
        ) else {
            logFailure("could not allocate model input")
            return nil
        }
        let inputStrides = inputArray.strides.map { $0.intValue }
        guard inputStrides.count == 4,
              inputStrides[1] == planeCount,
              inputStrides[2] == tileWidth,
              inputStrides[3] == 1 else {
            logFailure("unexpected model input layout")
            return nil
        }

        let columnWeights = columnOrigins.map {
            Self.featherWeights(origin: $0, tileSize: tileWidth, paddedSize: paddedWidth, overlap: overlapX)
        }
        let rowWeights = rowTops.map {
            Self.featherWeights(origin: $0, tileSize: tileHeight, paddedSize: paddedHeight, overlap: overlapY)
        }

        var bandStart = 0
        var emittedRows = 0

        for (rowIndex, rowTop) in rowTops.enumerated() {
            // Shift the overlap rows accumulated by the previous tile row into the new band.
            if rowTop != bandStart {
                let shift = rowTop - bandStart
                if shift >= bandRows {
                    memset(bandPlanes, 0, bandPlaneStride * 3 * MemoryLayout<Float>.size)
                    memset(bandWeight, 0, bandPlaneStride * MemoryLayout<Float>.size)
                } else {
                    let keptRows = bandRows - shift
                    for channel in 0..<3 {
                        let plane = bandPlanes + channel * bandPlaneStride
                        memmove(plane, plane + shift * paddedWidth, keptRows * paddedWidth * MemoryLayout<Float>.size)
                        memset(
                            plane + keptRows * paddedWidth,
                            0,
                            (bandRows - keptRows) * paddedWidth * MemoryLayout<Float>.size
                        )
                    }
                    memmove(
                        bandWeight,
                        bandWeight + shift * paddedWidth,
                        keptRows * paddedWidth * MemoryLayout<Float>.size
                    )
                    memset(
                        bandWeight + keptRows * paddedWidth,
                        0,
                        (bandRows - keptRows) * paddedWidth * MemoryLayout<Float>.size
                    )
                }
                bandStart = rowTop
            }

            // CI y of the tile's bottom edge. The tile's top-down rows are rowTop...
            let tileBottomY = paddedHeight - rowTop - tileHeight
            for (columnIndex, tileX) in columnOrigins.enumerated() {
                guard processTile(
                    tileX: tileX,
                    tileBottomY: tileBottomY,
                    rowTop: rowTop,
                    source: workingSource,
                    context: context,
                    model: model,
                    info: info,
                    inputArray: inputArray,
                    inputStrides: inputStrides,
                    work: work,
                    columnWeights: columnWeights[columnIndex],
                    rowWeights: rowWeights[rowIndex],
                    bandStart: bandStart,
                    paddedWidth: paddedWidth,
                    bandRows: bandRows,
                    imageWidth: width,
                    imageHeight: height,
                    bandPlanes: bandPlanes,
                    bandPlaneStride: bandPlaneStride,
                    bandWeight: bandWeight
                ) else {
                    return nil
                }
            }

            let nextRowTop = rowIndex + 1 < rowTops.count ? rowTops[rowIndex + 1] : paddedHeight
            let finalisedRows = min(nextRowTop, height) - rowTop
            if finalisedRows > 0 {
                Self.renderOriginalRows(
                    source: normalised,
                    context: context,
                    topRow: rowTop,
                    rowCount: finalisedRows,
                    width: width,
                    imageHeight: height,
                    into: originalBand
                )
                Self.finaliseRows(
                    output: output,
                    bandPlanes: bandPlanes,
                    bandPlaneStride: bandPlaneStride,
                    bandWeight: bandWeight,
                    originalBand: originalBand,
                    bandStart: bandStart,
                    rowStart: rowTop,
                    rowCount: finalisedRows,
                    width: width,
                    paddedWidth: paddedWidth,
                    imageHeight: height,
                    floatRow: floatRow,
                    planar8Row: planar8Row
                )
                emittedRows = max(emittedRows, rowTop + finalisedRows)
            }
        }

        // Safety net: if coverage was ever incomplete, fill the remaining rows with the source.
        while emittedRows < height {
            let chunk = min(height - emittedRows, bandRows)
            Self.renderOriginalRows(
                source: normalised,
                context: context,
                topRow: emittedRows,
                rowCount: chunk,
                width: width,
                imageHeight: height,
                into: originalBand
            )
            for row in 0..<chunk {
                vImageConvert_RGBA8888toRGB888Rows(
                    source: originalBand + row * width * 4,
                    destination: output + (emittedRows + row) * width * 3,
                    width: width
                )
            }
            emittedRows += chunk
        }

        guard let provider = CGDataProvider(
            dataInfo: nil,
            data: UnsafeRawPointer(output),
            size: outputByteCount,
            releaseData: { _, data, _ in
                free(UnsafeMutableRawPointer(mutating: data))
            }
        ) else {
            return nil
        }
        outputOwnedByProvider = true
        guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: width * 3,
            space: Self.sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else {
            return nil
        }
        let outputImage = CIImage(cgImage: cgImage)
        return outputImage.cropped(to: image.extent)
    }

    // MARK: - One tile

    private func processTile(
        tileX: Int,
        tileBottomY: Int,
        rowTop: Int,
        source: CIImage,
        context: CIContext,
        model: MLModel,
        info: ModelInfo,
        inputArray: MLMultiArray,
        inputStrides: [Int],
        work: WorkBuffers,
        columnWeights: [Float],
        rowWeights: [Float],
        bandStart: Int,
        paddedWidth: Int,
        bandRows: Int,
        imageWidth: Int,
        imageHeight: Int,
        bandPlanes: UnsafeMutablePointer<Float>,
        bandPlaneStride: Int,
        bandWeight: UnsafeMutablePointer<Float>
    ) -> Bool {
        let tileWidth = work.tileWidth
        let tileHeight = work.tileHeight
        let planeCount = work.planeCount

        // `bounds` is in Core Image coordinates (bottom-left origin). The rendered buffer is
        // top-down, so buffer row 0 == the tile's top row == top-down row `rowTop`.
        let tileRect = CGRect(
            x: CGFloat(tileX),
            y: CGFloat(tileBottomY),
            width: CGFloat(tileWidth),
            height: CGFloat(tileHeight)
        )
        context.render(
            source,
            toBitmap: work.tileARGB,
            rowBytes: tileWidth * 4,
            bounds: tileRect,
            format: .ARGB8,
            colorSpace: Self.sRGB
        )

        // ARGB8 tile -> planar float RGB, then into the model dtype.
        var sourceBuffer = vImage_Buffer(
            data: work.tileARGB,
            height: vImagePixelCount(tileHeight),
            width: vImagePixelCount(tileWidth),
            rowBytes: tileWidth * 4
        )
        var alphaBuffer = vImage_Buffer(
            data: work.alphaPlane,
            height: vImagePixelCount(tileHeight),
            width: vImagePixelCount(tileWidth),
            rowBytes: tileWidth * MemoryLayout<Float>.size
        )
        var redBuffer = vImage_Buffer(
            data: work.planarInput,
            height: vImagePixelCount(tileHeight),
            width: vImagePixelCount(tileWidth),
            rowBytes: tileWidth * MemoryLayout<Float>.size
        )
        var greenBuffer = vImage_Buffer(
            data: work.planarInput + planeCount,
            height: vImagePixelCount(tileHeight),
            width: vImagePixelCount(tileWidth),
            rowBytes: tileWidth * MemoryLayout<Float>.size
        )
        var blueBuffer = vImage_Buffer(
            data: work.planarInput + planeCount * 2,
            height: vImagePixelCount(tileHeight),
            width: vImagePixelCount(tileWidth),
            rowBytes: tileWidth * MemoryLayout<Float>.size
        )
        let maxFloat: [Float] = [1, 1, 1, 1]
        let minFloat: [Float] = [0, 0, 0, 0]
        guard vImageConvert_ARGB8888toPlanarF(
            &sourceBuffer,
            &alphaBuffer,
            &redBuffer,
            &greenBuffer,
            &blueBuffer,
            maxFloat,
            minFloat,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else {
            logFailure("vImage ARGB conversion failed")
            return false
        }

        switch info.inputDataType {
        case .float16:
            let base = inputArray.dataPointer.assumingMemoryBound(to: Float16.self)
            for channel in 0..<3 {
                var floatBuffer = vImage_Buffer(
                    data: work.planarInput + channel * planeCount,
                    height: vImagePixelCount(tileHeight),
                    width: vImagePixelCount(tileWidth),
                    rowBytes: tileWidth * MemoryLayout<Float>.size
                )
                var halfBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(base + channel * planeCount),
                    height: vImagePixelCount(tileHeight),
                    width: vImagePixelCount(tileWidth),
                    rowBytes: tileWidth * MemoryLayout<Float16>.size
                )
                guard vImageConvert_PlanarFtoPlanar16F(
                    &floatBuffer,
                    &halfBuffer,
                    vImage_Flags(kvImageNoFlags)
                ) == kvImageNoError else {
                    logFailure("vImage float16 conversion failed")
                    return false
                }
            }
        case .float32:
            memcpy(
                inputArray.dataPointer,
                work.planarInput,
                planeCount * 3 * MemoryLayout<Float>.size
            )
        default:
            return false
        }

        let prediction: MLFeatureProvider
        do {
            let provider = try MLDictionaryFeatureProvider(
                dictionary: [info.inputName: MLFeatureValue(multiArray: inputArray)]
            )
            prediction = try model.prediction(from: provider)
        } catch {
            logFailure("inference failed: \(error.localizedDescription)")
            return false
        }
        guard let outputArray = prediction.featureValue(for: info.outputName)?.multiArrayValue,
              outputArray.count == planeCount * 3 else {
            logFailure("unexpected model output")
            return false
        }

        // Model output -> planar float RGB (row 0 = tile top row, matching the input).
        let outputStrides = outputArray.strides.map { $0.intValue }
        guard outputStrides.count == 4,
              outputStrides[1] == planeCount,
              outputStrides[2] == tileWidth,
              outputStrides[3] == 1 else {
            logFailure("unexpected model output layout")
            return false
        }
        switch info.outputDataType {
        case .float16:
            let base = outputArray.dataPointer.assumingMemoryBound(to: Float16.self)
            for channel in 0..<3 {
                var halfBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(base + channel * planeCount),
                    height: vImagePixelCount(tileHeight),
                    width: vImagePixelCount(tileWidth),
                    rowBytes: tileWidth * MemoryLayout<Float16>.size
                )
                var floatBuffer = vImage_Buffer(
                    data: work.planarOutput + channel * planeCount,
                    height: vImagePixelCount(tileHeight),
                    width: vImagePixelCount(tileWidth),
                    rowBytes: tileWidth * MemoryLayout<Float>.size
                )
                guard vImageConvert_Planar16FtoPlanarF(
                    &halfBuffer,
                    &floatBuffer,
                    vImage_Flags(kvImageNoFlags)
                ) == kvImageNoError else {
                    logFailure("vImage float16 conversion failed")
                    return false
                }
            }
        case .float32:
            memcpy(
                work.planarOutput,
                UnsafeRawPointer(outputArray.dataPointer),
                planeCount * 3 * MemoryLayout<Float>.size
            )
        default:
            return false
        }

        // Accumulate the tile into the current row band with a feathered weight.
        for row in 0..<tileHeight {
            let globalRow = rowTop + row
            guard globalRow < imageHeight else { break }
            let bandRow = globalRow - bandStart
            guard bandRow >= 0, bandRow < bandRows else { continue }
            let rowWeight = rowWeights[row]
            if rowWeight <= 0 { continue }
            let count = min(tileWidth, imageWidth - tileX)
            if count <= 0 { break }
            let length = vDSP_Length(count)

            var weight = rowWeight
            vDSP_vsmul(columnWeights, 1, &weight, work.scaledWeights, 1, length)

            let bandOffset = bandRow * paddedWidth + tileX
            let tileOffset = row * tileWidth
            for channel in 0..<3 {
                let tileRow = work.planarOutput + channel * planeCount + tileOffset
                let bandRowPointer = bandPlanes + channel * bandPlaneStride + bandOffset
                // vDSP_vma(A, IA, B, IB, C, IC, D, ID, N): D = A*B + C, in place on C.
                vDSP_vma(tileRow, 1, work.scaledWeights, 1, bandRowPointer, 1, bandRowPointer, 1, length)
            }
            vDSP_vadd(
                bandWeight + bandOffset,
                1,
                work.scaledWeights,
                1,
                bandWeight + bandOffset,
                1,
                length
            )
        }
        return true
    }

    // MARK: - Row finalisation

    /// Renders a contiguous band of source rows into a top-down RGBA8 buffer. `topRow` is the
    /// top-down index of the first row; Core Image y is derived from the image height.
    private static func renderOriginalRows(
        source: CIImage,
        context: CIContext,
        topRow: Int,
        rowCount: Int,
        width: Int,
        imageHeight: Int,
        into buffer: UnsafeMutablePointer<UInt8>
    ) {
        guard rowCount > 0 else { return }
        let bottomUpY = imageHeight - topRow - rowCount
        guard bottomUpY >= 0 else { return }
        context.render(
            source,
            toBitmap: buffer,
            rowBytes: width * 4,
            bounds: CGRect(
                x: 0,
                y: CGFloat(bottomUpY),
                width: CGFloat(width),
                height: CGFloat(rowCount)
            ),
            format: .RGBA8,
            colorSpace: sRGB
        )
    }

    private static func finaliseRows(
        output: UnsafeMutablePointer<UInt8>,           // RGB8, rowBytes = width*3
        bandPlanes: UnsafeMutablePointer<Float>,
        bandPlaneStride: Int,
        bandWeight: UnsafeMutablePointer<Float>,
        originalBand: UnsafeMutablePointer<UInt8>,     // RGBA8, rowBytes = width*4
        bandStart: Int,
        rowStart: Int,
        rowCount: Int,
        width: Int,
        paddedWidth: Int,
        imageHeight: Int,
        floatRow: UnsafeMutablePointer<Float>,
        planar8Row: UnsafeMutablePointer<UInt8>
    ) {
        var low: Float = 0
        var high: Float = 1
        let length = vDSP_Length(width)
        for row in 0..<rowCount {
            let globalRow = rowStart + row
            guard globalRow < imageHeight else { break }
            let bandRow = globalRow - bandStart
            let weightRow = bandWeight + bandRow * paddedWidth
            let outputRow = output + globalRow * width * 3

            var minimumWeight: Float = 0
            vDSP_minv(weightRow, 1, &minimumWeight, length)
            if minimumWeight <= 1e-6 {
                // Should not happen for covered rows; fall back to the source pixels.
                vImageConvert_RGBA8888toRGB888Rows(
                    source: originalBand + row * width * 4,
                    destination: outputRow,
                    width: width
                )
                continue
            }

            for channel in 0..<3 {
                let bandRowPointer = bandPlanes + channel * bandPlaneStride + bandRow * paddedWidth
                // out = band / weight (vDSP_vdiv divides the third argument by the first).
                vDSP_vdiv(weightRow, 1, bandRowPointer, 1, floatRow, 1, length)
                vDSP_vclip(floatRow, 1, &low, &high, floatRow, 1, length)
                var floatBuffer = vImage_Buffer(
                    data: floatRow,
                    height: 1,
                    width: vImagePixelCount(width),
                    rowBytes: width * MemoryLayout<Float>.size
                )
                var byteBuffer = vImage_Buffer(
                    data: planar8Row + channel * width,
                    height: 1,
                    width: vImagePixelCount(width),
                    rowBytes: width
                )
                guard vImageConvert_PlanarFtoPlanar8(
                    &floatBuffer,
                    &byteBuffer,
                    1.0,
                    0.0,
                    vImage_Flags(kvImageNoFlags)
                ) == kvImageNoError else {
                    continue
                }
            }
            var redBuffer = vImage_Buffer(
                data: planar8Row,
                height: 1,
                width: vImagePixelCount(width),
                rowBytes: width
            )
            var greenBuffer = vImage_Buffer(
                data: planar8Row + width,
                height: 1,
                width: vImagePixelCount(width),
                rowBytes: width
            )
            var blueBuffer = vImage_Buffer(
                data: planar8Row + width * 2,
                height: 1,
                width: vImagePixelCount(width),
                rowBytes: width
            )
            var destinationBuffer = vImage_Buffer(
                data: outputRow,
                height: 1,
                width: vImagePixelCount(width),
                rowBytes: width * 3
            )
            _ = vImageConvert_Planar8toRGB888(
                &redBuffer,
                &greenBuffer,
                &blueBuffer,
                &destinationBuffer,
                vImage_Flags(kvImageNoFlags)
            )
        }
    }

    // MARK: - Tiling helpers

    /// Tile origins in top-down row order covering `imageSize` with `tileSize` tiles and the
    /// given overlap. The last origin is clamped so the tile stays inside the image.
    static func tileOrigins(imageSize: Int, tileSize: Int, overlap: Int) -> [Int] {
        guard imageSize > 0, tileSize > 0 else { return [] }
        if imageSize <= tileSize { return [0] }
        let stride = max(1, tileSize - max(0, min(overlap, tileSize - 1)))
        var origins: [Int] = []
        var origin = 0
        while origin + tileSize < imageSize {
            origins.append(origin)
            origin += stride
        }
        let last = imageSize - tileSize
        if origins.last != last { origins.append(last) }
        return origins
    }

    /// Smooth feather for one tile along one axis. Tiles at the image border keep weight 1;
    /// interior overlap regions ramp in/out with a smoothstep so neighbouring weights
    /// cross-fade without a visible seam.
    static func featherWeights(origin: Int, tileSize: Int, paddedSize: Int, overlap: Int) -> [Float] {
        var weights = [Float](repeating: 1, count: tileSize)
        guard overlap > 0 else { return weights }
        let overlapsBefore = origin > 0
        let overlapsAfter = origin + tileSize < paddedSize
        guard overlapsBefore || overlapsAfter else { return weights }
        let overlapSize = Float(max(1, overlap))
        for index in 0..<tileSize {
            var weight: Float = 1
            if overlapsBefore, index < overlap {
                let t = min(1, max(0, (Float(index) + 0.5) / overlapSize))
                weight *= t * t * (3 - 2 * t)
            }
            if overlapsAfter, tileSize - 1 - index < overlap {
                let t = min(1, max(0, (Float(tileSize - 1 - index) + 0.5) / overlapSize))
                weight *= t * t * (3 - 2 * t)
            }
            weights[index] = max(weight, 1e-5)
        }
        return weights
    }

    // MARK: - Regression check (debug builds)

    /// Runs a synthetic orientation/tile-seam self check once in debug builds. The test image is
    /// a vertical ramp spanning more than two tile rows: a correctly composited result keeps the
    /// ramp orientation (dark top -> bright bottom) and stays monotonically increasing, while a
    /// flipped or duplicated row band shows up as a decreasing or saw-tooth row profile.
    static func orientationRegressionCheck() -> String? {
        let denoiser = NeuralDenoiser.shared
        guard let info = denoiser.modelInfo(for: .standard) else { return "model unavailable" }
        let width = info.inputWidth + 64
        let height = info.inputHeight * 2 + 32
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CIContext(options: [.workingColorSpace: colorSpace, .outputColorSpace: colorSpace])

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let value = 0.12 + 0.76 * (Double(row) / Double(height - 1))
            let byte = UInt8(max(0, min(255, (value * 255).rounded())))
            for column in 0..<width {
                let index = (row * width + column) * 4
                pixels[index] = byte
                pixels[index + 1] = byte
                pixels[index + 2] = byte
                pixels[index + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let inputCG = CGImage(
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
            return "could not build regression fixture"
        }
        guard let output = denoiser.denoise(CIImage(cgImage: inputCG), context: context, quality: .standard) else {
            return "inference failed"
        }
        guard Int(output.extent.width.rounded()) == width,
              Int(output.extent.height.rounded()) == height else {
            return "extent mismatch \(output.extent)"
        }
        guard let outputCG = context.createCGImage(
            output,
            from: output.extent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) else {
            return "could not render output"
        }

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let bitmap = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return "could not read output"
        }
        bitmap.draw(outputCG, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rowMeans = [Double](repeating: 0, count: height)
        for row in 0..<height {
            var sum = 0.0
            for column in 0..<width {
                sum += Double(bytes[(row * width + column) * 4])
            }
            rowMeans[row] = sum / Double(width)
        }
        let quarter = height / 4
        let topMean = rowMeans[0..<quarter].reduce(0, +) / Double(quarter)
        let bottomMean = rowMeans[(height - quarter)..<height].reduce(0, +) / Double(quarter)
        if bottomMean - topMean < 40 {
            return String(format: "row orientation inverted (top %.1f bottom %.1f)", topMean, bottomMean)
        }
        // Duplicated/lost bands would create large dips/spikes in the row profile; a correct
        // ramp changes by at most a few 8-bit levels per row.
        var maxStep = 0.0
        for row in 1..<height {
            maxStep = max(maxStep, abs(rowMeans[row] - rowMeans[row - 1]))
        }
        if maxStep > 12 {
            return String(format: "row bands duplicated or misaligned (max row step %.1f)", maxStep)
        }
        return nil
    }

    private func runDebugRegressionCheckIfNeeded() {
        #if DEBUG
        lock.lock()
        let shouldRun = !ranDebugRegressionCheck
        ranDebugRegressionCheck = true
        let loaded: Bool
        if case .loaded = standardSlot.state { loaded = true } else { loaded = false }
        lock.unlock()
        guard shouldRun, loaded else { return }
        if let failure = Self.orientationRegressionCheck() {
            logFailure("tiling regression check failed: \(failure)")
        }
        #endif
    }

    // MARK: - Helpers

    private static func zeroOrigin(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.origin != .zero else { return image }
        return image.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )
    }

    // MARK: - Logging

    /// One-line diagnostic, once per process, so a broken model never spams the log or the UI.
    private func logFailure(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        logFailureLocked(message)
    }

    /// Caller holds `lock`.
    private func logFailureLocked(_ message: String) {
        guard !hasLoggedFailure else { return }
        hasLoggedFailure = true
        FileHandle.standardError.write(Data("[PixBird] neural denoise disabled: \(message)\n".utf8))
    }

    /// Logged once when the user asked for the large model but only the standard one exists.
    private func logMaxFallbackOnce() {
        lock.lock()
        defer { lock.unlock() }
        guard !hasLoggedMaxFallback else { return }
        hasLoggedMaxFallback = true
        FileHandle.standardError.write(
            Data("[PixBird] AI max denoiser unavailable; using the standard neural model\n".utf8)
        )
    }

}

// MARK: - RGBA8 -> RGB8 row helper

private func vImageConvert_RGBA8888toRGB888Rows(
    source: UnsafePointer<UInt8>,
    destination: UnsafeMutablePointer<UInt8>,
    width: Int
) {
    var column = 0
    while column < width {
        destination[column * 3] = source[column * 4]
        destination[column * 3 + 1] = source[column * 4 + 1]
        destination[column * 3 + 2] = source[column * 4 + 2]
        column += 1
    }
}
