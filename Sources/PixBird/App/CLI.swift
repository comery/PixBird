import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Command line entry points. Everything that is not a GUI launch is handled here so it can run
/// headlessly (no NSApplication), which makes automated verification of the imaging pipeline easy.
///
/// Usage:
///   PixBird <photo> [photo...]              open in the GUI (several photos → batch screen)
///   PixBird --open <photo>                  ... explicit form
///   PixBird <photo> --export <out> [opts]   render + export one photo, exit
///   PixBird --batch <dir> <photo...> [opts] batch render + export, exit
///   PixBird --selftest                      run the imaging self test, exit
///
/// Batch options:
///   --preset <id>       neutral|clean|punchy|portrait|landscape|film|mono
///   --format <fmt>      jpeg|png|tiff|heif          (default: from --export extension)
///   --quality <0..1>    lossy quality               (default 0.92)
///   --max <px>          longest edge for preview    (default 2400)
///   --no-denoise        disable noise reduction
///   --denoise <mode>    fast | neural  (default from preset / fast)
///   --neural-strength   neural denoise strength 0..100 (default 80)
///   --neural-quality    standard | max | pro  (default pro)
///   --nr <0..100>       luminance noise reduction
///   --chroma <0..100>   chroma noise reduction
///   --detail <0..100>   detail preservation
///   --sharpen <0..100>  output sharpening
///   --suffix <text>     output name suffix (default -PixBird)
///   --overwrite         replace existing output files instead of numbering them
///   --raw-bayer         experimental: LibRaw decode + Bayer-domain AI denoise (export only)
enum CLI {
    /// Set when the process was launched with photo paths but should still show the GUI.
    static var pendingOpenURLs: [URL] = []

    // MARK: - Entry

    /// Returns an exit code when the process should terminate without starting the GUI.
    static func runIfNeeded() -> Int32? {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else { return nil }

        var positional: [String] = []
        var exportPath: String?
        var format: ExportFormat?
        var quality: Double?
        var presetID: String?
        var maxDimension: CGFloat = 2400
        var denoiseDisabled = false
        var batchDirectory: String?
        var suffix = "-PixBird"
        var overwrite = false
        var denoiseMode: DenoiseMode?
        var neuralStrength: Double?
        var neuralQuality: NeuralQuality?
        var lumaNR: Double?
        var chromaNR: Double?
        var detailPreserve: Double?
        var sharpenAmount: Double?
        var selfTest = false
        var explicitOpen: String?
        var rawBayer = false

        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            func nextValue() -> String? {
                guard index + 1 < arguments.count else { return nil }
                index += 1
                return arguments[index]
            }
            switch argument {
            case "--selftest":
                selfTest = true
            case "--open":
                explicitOpen = nextValue()
            case "--export":
                exportPath = nextValue()
            case "--format":
                if let value = nextValue() {
                    format = ExportFormat(rawValue: value.lowercased())
                }
            case "--quality":
                if let value = nextValue(), let parsed = Double(value) {
                    quality = parsed
                }
            case "--preset":
                presetID = nextValue()
            case "--max":
                if let value = nextValue(), let parsed = Double(value) {
                    maxDimension = CGFloat(parsed)
                }
            case "--batch":
                batchDirectory = nextValue()
            case "--suffix":
                if let value = nextValue() { suffix = value }
            case "--overwrite":
                overwrite = true
            case "--raw-bayer":
                rawBayer = true
            case "--no-denoise":
                denoiseDisabled = true
            case "--denoise":
                if let value = nextValue(), let mode = DenoiseMode(rawValue: value.lowercased()) {
                    denoiseMode = mode
                }
            case "--neural-strength":
                if let value = nextValue(), let parsed = Double(value) {
                    neuralStrength = parsed
                }
            case "--neural-quality":
                if let value = nextValue(), let quality = NeuralQuality(rawValue: value.lowercased()) {
                    neuralQuality = quality
                }
            case "--nr":
                if let value = nextValue(), let parsed = Double(value) {
                    lumaNR = parsed
                }
            case "--chroma":
                if let value = nextValue(), let parsed = Double(value) {
                    chromaNR = parsed
                }
            case "--detail":
                if let value = nextValue(), let parsed = Double(value) {
                    detailPreserve = parsed
                }
            case "--sharpen":
                if let value = nextValue(), let parsed = Double(value) {
                    sharpenAmount = parsed
                }
            case "--help", "-h":
                printUsage()
                return 0
            default:
                if argument.hasPrefix("-") {
                    // Unknown flags (Finder / NSApplication injects a few) are ignored so a normal
                    // GUI launch still works.
                    continue
                }
                if !argument.isEmpty {
                    positional.append(argument)
                }
            }
            index += 1
        }

        if selfTest {
            return Diagnostics.run()
        }

        let paths = explicitOpen.map { [$0] } ?? positional
        guard !paths.isEmpty else {
            printUsage()
            return 1
        }
        let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        // In batch mode a missing file is reported per-file and the rest of the queue continues.
        if batchDirectory == nil {
            for url in urls where !FileManager.default.fileExists(atPath: url.path) {
                FileHandle.standardError.write(Data("error: no such file: \(url.path)\n".utf8))
                return 1
            }
        }
        let imageURL = urls[0]

        if let batchDirectory {
            let destination = URL(fileURLWithPath: batchDirectory).standardizedFileURL
            let files: [URL] = (explicitOpen.map { [$0] } ?? [])
                .map { URL(fileURLWithPath: $0) }
                + positional.map { URL(fileURLWithPath: $0) }
            return runBatch(
                files: files.isEmpty ? [] : files,
                outputDirectory: destination,
                format: format ?? .jpeg,
                quality: quality ?? 0.92,
                presetID: presetID,
                denoiseDisabled: denoiseDisabled,
                denoiseMode: denoiseMode,
                neuralStrength: neuralStrength,
                neuralQuality: neuralQuality,
                lumaNR: lumaNR,
                chromaNR: chromaNR,
                detailPreserve: detailPreserve,
                sharpenAmount: sharpenAmount,
                suffix: suffix,
                overwrite: overwrite
            )
        }

        if rawBayer, let exportPath {
            let destination = URL(fileURLWithPath: exportPath).standardizedFileURL
            return runRawBayerExport(imageURL: imageURL, destination: destination, presetID: presetID)
        }

        if let exportPath {
            let destination = URL(fileURLWithPath: exportPath).standardizedFileURL
            return runBatchExport(
                imageURL: imageURL,
                destination: destination,
                format: format,
                quality: quality ?? 0.92,
                presetID: presetID,
                maxDimension: maxDimension,
                denoiseDisabled: denoiseDisabled,
                denoiseMode: denoiseMode,
                neuralStrength: neuralStrength,
                neuralQuality: neuralQuality,
                lumaNR: lumaNR,
                chromaNR: chromaNR,
                detailPreserve: detailPreserve,
                sharpenAmount: sharpenAmount
            )
        }

        pendingOpenURLs = urls
        return nil
    }

    // MARK: - Experimental LibRaw + Bayer AI export

    private static func runRawBayerExport(imageURL: URL, destination: URL, presetID: String?) -> Int32 {
        guard let decoder = LibRawDecoder(path: imageURL.path),
              let info = decoder.info(),
              let bayer = decoder.bayer() else {
            FileHandle.standardError.write(Data("error: LibRaw could not decode \(imageURL.lastPathComponent)\n".utf8))
            return 1
        }
        guard BayerDenoiser.shared.isAvailable else {
            FileHandle.standardError.write(Data("error: BayerDenoiser model is missing\n".utf8))
            return 1
        }
        let start = Date()
        guard let denoised = BayerDenoiser.shared.denoise(
            plane: bayer, width: info.width, height: info.height,
            black: info.black, white: info.white
        ) else {
            FileHandle.standardError.write(Data("error: Bayer denoise failed\n".utf8))
            return 1
        }
        guard decoder.applyDenoisedBayer(denoised), let image = decoder.process() else {
            FileHandle.standardError.write(Data("error: LibRaw processing failed\n".utf8))
            return 1
        }
        // Match the app's normal tone/colour pipeline (LibRaw only does demosaic + camera colour).
        let context = CIContext(options: [
            .workingColorSpace: ProcessingEngine.workingColorSpace,
            .outputColorSpace: ProcessingEngine.workingColorSpace,
            .cacheIntermediates: true,
            .useSoftwareRenderer: false
        ])
        let preset = presetID.flatMap { Preset.preset(id: $0) } ?? Preset.preset(id: "neutral")
        var configuration = ImagePipeline.Configuration()
        configuration.isRAW = false
        let processed = ImagePipeline.process(
            CIImage(cgImage: image),
            adjustments: preset?.adjustments ?? .neutral,
            configuration: configuration
        )
        var outputImage = processed
        if let sharpen = CIFilter(name: "CISharpenLuminance") {
            sharpen.setValue(processed, forKey: kCIInputImageKey)
            sharpen.setValue(1.2, forKey: kCIInputSharpnessKey)
            sharpen.setValue(1.0, forKey: kCIInputRadiusKey)
            if let sharpened = sharpen.outputImage { outputImage = sharpened.cropped(to: processed.extent) }
        }
        guard let finalImage = context.createCGImage(
            outputImage, from: outputImage.extent, format: .RGBA8,
            colorSpace: ProcessingEngine.workingColorSpace
        ) else {
            FileHandle.standardError.write(Data("error: pipeline render failed\n".utf8))
            return 1
        }
        let format = ExportFormat(rawValue: destination.pathExtension.lowercased()) ?? .jpeg
        guard let destinationHandle = CGImageDestinationCreateWithURL(
            destination as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            FileHandle.standardError.write(Data("error: cannot create \(destination.path)\n".utf8))
            return 1
        }
        let properties: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.92] : [:]
        CGImageDestinationAddImage(destinationHandle, finalImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destinationHandle) else { return 1 }
        let elapsed = Date().timeIntervalSince(start)
        print("exported \(destination.path)")
        print("  source    \(imageURL.lastPathComponent) \(info.width) × \(info.height) RAW (LibRaw + Bayer AI)")
        print("  format    \(format.rawValue.uppercased())")
        print("  elapsed   \(String(format: "%.2f", elapsed))s")
        return 0
    }

    // MARK: - Batch

    private static func runBatchExport(
        imageURL: URL,
        destination: URL,
        format: ExportFormat?,
        quality: Double,
        presetID: String?,
        maxDimension: CGFloat,
        denoiseDisabled: Bool,
        denoiseMode: DenoiseMode?,
        neuralStrength: Double?,
        neuralQuality: NeuralQuality?,
        lumaNR: Double?,
        chromaNR: Double?,
        detailPreserve: Double?,
        sharpenAmount: Double?
    ) -> Int32 {
        let start = Date()
        do {
            let document = try PhotoDocument.load(url: imageURL)
            var adjustments = presetID.flatMap { Preset.preset(id: $0)?.adjustments } ?? .neutral
            if denoiseDisabled {
                adjustments.denoiseEnabled = false
            }
            if let denoiseMode { adjustments.denoiseMode = denoiseMode }
            if let neuralStrength { adjustments.neuralStrength = neuralStrength }
            if let neuralQuality { adjustments.neuralQuality = neuralQuality }
            if let lumaNR { adjustments.luminanceNR = lumaNR }
            if let chromaNR { adjustments.chromaNR = chromaNR }
            if let detailPreserve { adjustments.detailPreserve = detailPreserve }
            if let sharpenAmount { adjustments.sharpenAmount = sharpenAmount }
            let engine = ProcessingEngine()
            _ = engine.previewCGImage(for: document, adjustments: adjustments, maxDimension: maxDimension)
            let resolvedFormat = format ?? formatFromExtension(destination.pathExtension) ?? .jpeg
            try engine.export(
                document: document,
                adjustments: adjustments,
                to: destination,
                format: resolvedFormat,
                quality: quality
            )
            let elapsed = Date().timeIntervalSince(start)
            let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)??.int64Value ?? 0
            print("exported \(destination.path)")
            print("  source    \(document.info.filename) \(document.info.dimensionsLabel)\(document.info.isRAW ? " RAW" : "")")
            print("  format    \(resolvedFormat.displayName) quality \(String(format: "%.2f", quality))")
            print("  bytes     \(size)")
            print("  elapsed   \(String(format: "%.2f", elapsed))s")
            return 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    // MARK: - Batch

    private static func runBatch(
        files: [URL],
        outputDirectory: URL,
        format: ExportFormat,
        quality: Double,
        presetID: String?,
        denoiseDisabled: Bool,
        denoiseMode: DenoiseMode?,
        neuralStrength: Double?,
        neuralQuality: NeuralQuality?,
        lumaNR: Double?,
        chromaNR: Double?,
        detailPreserve: Double?,
        sharpenAmount: Double?,
        suffix: String,
        overwrite: Bool
    ) -> Int32 {
        guard !files.isEmpty else {
            FileHandle.standardError.write(Data("error: --batch needs at least one photo\n".utf8))
            return 1
        }

        var settings = presetID.flatMap { Preset.preset(id: $0) }.map { BatchSettings.preset($0.id) }
            ?? BatchSettings.preset("clean")
        settings.format = format
        settings.quality = quality
        settings.destinationFolder = outputDirectory
        settings.suffix = suffix
        settings.overwriteExisting = overwrite
        if denoiseDisabled { settings.adjustments.denoiseEnabled = false }
        if let denoiseMode { settings.adjustments.denoiseMode = denoiseMode }
        if let neuralStrength { settings.adjustments.neuralStrength = neuralStrength }
        if let neuralQuality { settings.adjustments.neuralQuality = neuralQuality }
        if let lumaNR { settings.adjustments.luminanceNR = lumaNR }
        if let chromaNR { settings.adjustments.chromaNR = chromaNR }
        if let detailPreserve { settings.adjustments.detailPreserve = detailPreserve }
        if let sharpenAmount { settings.adjustments.sharpenAmount = sharpenAmount }

        let start = Date()
        print("batch: \(files.count) file(s) → \(outputDirectory.path)")
        print("  preset    \(presetID ?? "custom")")
        print("  denoise   \(settings.adjustments.denoiseMode.rawValue) / \(settings.adjustments.neuralQuality.rawValue)")
        print("  format    \(format.displayName) quality \(String(format: "%.2f", quality))")
        print("  denoise   \(settings.adjustments.denoiseMode.rawValue) / \(settings.adjustments.neuralQuality.rawValue)")
        print("")

        let engine = ProcessingEngine()
        let processor = BatchProcessor(engine: engine)
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: BatchRunOutcome?

        Task.detached(priority: .userInitiated) {
            let result = await processor.run(
                urls: files,
                settings: settings,
                onStart: { url in
                    print("  …  \(url.lastPathComponent)")
                },
                onResult: { result in
                    if let error = result.error {
                        print("  FAIL  \(result.source.lastPathComponent): \(error)")
                    } else if let output = result.output {
                        print("  OK    \(result.source.lastPathComponent) → \(output.lastPathComponent)")
                    }
                }
            )
            outcome = result
            semaphore.signal()
        }
        semaphore.wait()

        guard let outcome else {
            FileHandle.standardError.write(Data("error: batch did not finish\n".utf8))
            return 1
        }
        let elapsed = Date().timeIntervalSince(start)
        print("")
        print("  exported  \(outcome.succeeded)")
        print("  failed    \(outcome.failed)")
        print("  cancelled \(outcome.wasCancelled)")
        print("  elapsed   \(String(format: "%.2f", elapsed))s")
        return outcome.failed == 0 && !outcome.wasCancelled ? 0 : 1
    }

    private static func formatFromExtension(_ ext: String) -> ExportFormat? {
        switch ext.lowercased() {
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        case "tif", "tiff": return .tiff
        case "heic", "heif": return .heif
        default: return nil
        }
    }

    static func printUsage() {
        let usage = """
        PixBird — minimal RAW denoise & colour for macOS

        USAGE
          PixBird <photo> [photo...]             Open a photo, or several in the batch screen
          PixBird <photo> --export <out> [opts]  Render and export one photo without the GUI
          PixBird --batch <dir> <photo...>       Render and export many photos without the GUI
          PixBird --selftest                     Run the imaging self test

        OPTIONS
          --preset <id>      neutral | clean | punchy | portrait | landscape | film | mono
          --format <fmt>     jpeg | png | tiff | heif
          --quality <0..1>   Lossy quality for JPEG / HEIF (default 0.92)
          --max <px>         Longest preview edge (default 2400)
          --no-denoise       Skip noise reduction
          --denoise <mode>   fast | neural (default fast)
          --neural-strength  Neural strength 0..100 (default 80)
          --neural-quality   standard | max | pro (default pro)
          --nr <0..100>      Luminance noise reduction
          --chroma <0..100>  Chroma noise reduction
          --detail <0..100>  Detail preservation
          --sharpen <0..100> Output sharpening
          --suffix <text>    Output filename suffix (default -PixBird)
          --overwrite        Replace existing outputs instead of numbering them
          --help             Show this help
        """
        print(usage)
    }
}
