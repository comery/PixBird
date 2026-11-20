import CoreImage
import Foundation

/// Outcome for one file in a batch run.
struct BatchFileResult: Sendable {
    let source: URL
    let output: URL?
    let error: String?
}

/// Aggregate outcome of a batch run.
struct BatchRunOutcome: Sendable {
    let results: [BatchFileResult]
    let wasCancelled: Bool

    var succeeded: Int { results.filter { $0.error == nil }.count }
    var failed: Int { results.filter { $0.error != nil }.count }
}

/// Runs a batch of photos through the same rendering engine as the editor.
///
/// This type is deliberately UI-free: the batch panel, the CLI (`--batch`) and the automated
/// verification suite all go through it. Files are processed sequentially so that large RAW
/// decodes never compete for memory; each file is fully released before the next one starts.
///
/// The run is *non-destructive* and *failure-isolated*:
///  * outputs are written to a temporary file next to the destination and only published after a
///    successful encode, so a cancelled/killed run never leaves a half-written output behind;
///  * a name that would overwrite a source file (or another output of the same run) is always
///    numbered, even when "overwrite existing" is on;
///  * a missing/corrupt/unwritable file produces one actionable error and the run continues.
///
/// Cancellation is checked between files: the file that is currently rendering completes (so its
/// result is real, not truncated) and the outcome reports `wasCancelled == true` with the partial
/// results preserved. Callers can start again afterwards.
final class BatchProcessor: @unchecked Sendable {
    private let engine: ProcessingEngine

    init(engine: ProcessingEngine) {
        self.engine = engine
    }

    /// Processes `urls` with `settings`.
    ///
    /// - Parameters:
    ///   - onStart: called with the file that is about to be rendered.
    ///   - onResult: called after each file finishes (success or failure).
    func run(
        urls: [URL],
        settings inputSettings: BatchSettings,
        onStart: (@Sendable (URL) -> Void)? = nil,
        onResult: (@Sendable (BatchFileResult) -> Void)? = nil
    ) async -> BatchRunOutcome {
        // Validate once per run: clamped quality/adjustments and a sanitised suffix. Rendering and
        // naming below both use this normalised copy, so a bad CLI value cannot produce a bad name
        // or an out-of-range encoder setting.
        let settings = inputSettings.normalised()
        let protectedPaths = Set(urls.map { Self.canonicalPath($0) })
        var reservedPaths: Set<String> = []
        var results: [BatchFileResult] = []
        var wasCancelled = false

        for url in urls {
            // Cancellation is observed between files only: the in-flight file completes so its
            // result (and its atomically published output) is never truncated.
            if Task.isCancelled {
                wasCancelled = true
                break
            }
            onStart?(url)

            // The autorelease pool releases the ImageIO/AppKit objects created while decoding this
            // file; `process` additionally drops `PhotoDocument`'s cached full-resolution image and
            // Core Image's intermediate/texture caches before the next (possibly RAW) file starts.
            let (result, claimedOutput): (BatchFileResult, URL?) = autoreleasepool {
                self.process(
                    source: url,
                    settings: settings,
                    protectedPaths: protectedPaths,
                    reservedPaths: reservedPaths
                )
            }
            if let claimedOutput {
                reservedPaths.insert(Self.canonicalPath(claimedOutput))
            }
            results.append(result)
            onResult?(result)
            reclaimMemory()
        }

        return BatchRunOutcome(results: results, wasCancelled: wasCancelled)
    }

    // MARK: - Per-file processing

    /// Processes one file. Returns the result and, on success, the URL it published (so the run can
    /// reserve that name for later files).
    private func process(
        source: URL,
        settings: BatchSettings,
        protectedPaths: Set<String>,
        reservedPaths: Set<String>
    ) -> (BatchFileResult, URL?) {
        let filename = source.lastPathComponent
        guard FileManager.default.fileExists(atPath: source.path) else {
            let message = L.f("batch.error.notFound", filename)
            return (BatchFileResult(source: source, output: nil, error: message), nil)
        }

        let output: URL
        do {
            output = try Self.resolvedOutputURL(
                for: source,
                settings: settings,
                protectedPaths: protectedPaths,
                reservedPaths: reservedPaths
            )
        } catch let failure as BatchFailure {
            return (BatchFileResult(source: source, output: nil, error: failure.message), nil)
        } catch {
            let message = L.f("batch.error.prepareOutput", filename, error.localizedDescription)
            return (BatchFileResult(source: source, output: nil, error: message), nil)
        }

        var document: PhotoDocument?
        // Release the full-resolution decode even when decoding or exporting throws: a RAW batch
        // must not accumulate one full-resolution bitmap per file.
        defer { document?.releaseCachedImages() }

        do {
            do {
                document = try PhotoDocument.load(url: source)
            } catch let loadError as PhotoLoadError {
                switch loadError {
                case .fileNotFound:
                    throw BatchFailure(L.f("batch.error.notFound", filename))
                case .unreadable:
                    throw BatchFailure(Self.decodeMessage(filename: filename))
                }
            } catch {
                throw BatchFailure(L.f("batch.error.couldNotOpen", filename, error.localizedDescription))
            }
            guard let document else {
                throw BatchFailure(Self.decodeMessage(filename: filename))
            }

            try exportAtomically(document: document, adjustments: settings.resolvedAdjustments, to: output, settings: settings)
            return (BatchFileResult(source: source, output: output, error: nil), output)
        } catch let failure as BatchFailure {
            return (BatchFileResult(source: source, output: nil, error: failure.message), nil)
        } catch let exportError as ExportError {
            return (BatchFileResult(source: source, output: nil, error: Self.message(for: exportError, source: source, output: output)), nil)
        } catch {
            let message = L.f("batch.error.export", filename, output.lastPathComponent, error.localizedDescription)
            return (BatchFileResult(source: source, output: nil, error: message), nil)
        }
    }

    /// Renders to a hidden temporary file in the destination folder and moves it into place only
    /// after the encoder finished successfully. A crash or a cancellation mid-encode therefore
    /// leaves the previous output (if any) untouched and never publishes a truncated file.
    private func exportAtomically(
        document: PhotoDocument,
        adjustments: Adjustments,
        to output: URL,
        settings: BatchSettings
    ) throws {
        let fileManager = FileManager.default
        let directory = output.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent(
            ".pixbird-\(UUID().uuidString).\(settings.format.fileExtension)"
        )
        defer { try? fileManager.removeItem(at: temporaryURL) }

        try engine.export(
            document: document,
            adjustments: adjustments,
            to: temporaryURL,
            format: settings.format,
            quality: settings.quality
        )

        if fileManager.fileExists(atPath: output.path) {
            // The naming step only allows an existing destination when the user asked to overwrite.
            guard settings.overwriteExisting else {
                throw BatchFailure(L.f("batch.error.alreadyExists", output.lastPathComponent))
            }
            do {
                _ = try fileManager.replaceItemAt(output, withItemAt: temporaryURL)
            } catch {
                // Some filesystems/volumes refuse replaceItemAt; fall back to remove + move. The
                // output is briefly missing rather than ever being a truncated file.
                do {
                    try fileManager.removeItem(at: output)
                    try fileManager.moveItem(at: temporaryURL, to: output)
                } catch let moveError {
                    throw BatchFailure(
                        L.f("batch.error.replace", output.lastPathComponent, directory.path, moveError.localizedDescription)
                    )
                }
            }
        } else {
            do {
                try fileManager.moveItem(at: temporaryURL, to: output)
            } catch {
                throw BatchFailure(
                    L.f("batch.error.save", output.lastPathComponent, directory.path, error.localizedDescription)
                )
            }
        }
    }

    /// Drops per-file render caches so long RAW-sized batches stay within a bounded footprint.
    /// Other than a small amount of re-compilation, this is invisible to the next file.
    private func reclaimMemory() {
        engine.context.clearCaches()
    }

    // MARK: - Output naming

    /// Decides the output URL for `source`, creating the destination folder and numbering when the
    /// plain name is taken. Throws a `BatchFailure` with an actionable message when no safe name can
    /// be found or the folder cannot be created/written.
    ///
    /// - Parameters:
    ///   - protectedPaths: canonical paths that must never be overwritten (the batch's source
    ///     files, including the current one).
    ///   - reservedPaths: canonical paths already claimed by earlier files of the same run.
    static func resolvedOutputURL(
        for source: URL,
        settings: BatchSettings,
        protectedPaths: Set<String> = [],
        reservedPaths: Set<String> = []
    ) throws -> URL {
        let directory = settings.outputDirectory(for: source)
        try ensureDirectory(directory)

        let fileName = settings.outputFileName(for: source)
        let extensionName = settings.format.fileExtension
        let nsName = fileName as NSString
        let base = nsName.deletingPathExtension
        let suffixExtension = nsName.pathExtension
        guard suffixExtension.lowercased() == extensionName.lowercased() else {
            throw BatchFailure(
                L.f("batch.error.invalidName", settings.format.displayName, source.lastPathComponent)
            )
        }

        var counter = 1
        var candidateName = fileName
        while true {
            let candidate = directory.appendingPathComponent(candidateName)
            let canonical = canonicalPath(candidate)
            let exists = FileManager.default.fileExists(atPath: candidate.path)
            if !protectedPaths.contains(canonical)
                && !reservedPaths.contains(canonical)
                && (settings.overwriteExisting || !exists) {
                if exists && isDirectory(candidate) {
                    throw BatchFailure(
                        L.f("batch.error.folderExists", candidateName, directory.path)
                    )
                }
                return candidate
            }
            counter += 1
            guard counter <= BatchSettings.maximumCollisionNumber else {
                throw BatchFailure(
                    L.f("batch.error.noName", source.lastPathComponent, directory.path, BatchSettings.maximumCollisionNumber)
                )
            }
            candidateName = "\(base) \(counter).\(suffixExtension)"
        }
    }

    /// Compatibility helper: best-effort version of `resolvedOutputURL` that never overwrites the
    /// source file. It swallows errors instead of reporting them (the destination folder is still
    /// created as a side effect); `run` uses the throwing variant so the user gets a clear
    /// per-file error.
    static func uniqueOutputURL(
        for source: URL,
        settings: BatchSettings,
        reserved: Set<URL> = []
    ) -> URL {
        let reservedPaths = Set(reserved.map { canonicalPath($0) })
        do {
            return try resolvedOutputURL(
                for: source,
                settings: settings,
                protectedPaths: [canonicalPath(source)],
                reservedPaths: reservedPaths
            )
        } catch {
            return settings.outputDirectory(for: source).appendingPathComponent(settings.outputFileName(for: source))
        }
    }

    private static func ensureDirectory(_ directory: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.path) {
            guard isDirectory(directory) else {
                throw BatchFailure(L.f("batch.error.destinationIsFile", directory.path))
            }
        } else {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw BatchFailure(
                    L.f("batch.error.createFolder", directory.path, error.localizedDescription)
                )
            }
        }
        guard fileManager.isWritableFile(atPath: directory.path) else {
            throw BatchFailure(
                L.f("batch.error.notWritable", directory.path)
            )
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    /// Canonical comparison key for "is this the same file?" checks: symlinks resolved, case
    /// folded (APFS is case-insensitive by default, so refusing a case-only collision is safer than
    /// overwriting the source).
    static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    // MARK: - Error messages

    private static func decodeMessage(filename: String) -> String {
        L.f("batch.error.decode", filename)
    }

    private static func message(for error: ExportError, source: URL, output: URL) -> String {
        switch error {
        case .renderFailed:
            return L.f("batch.error.render", source.lastPathComponent)
        case .writeFailed:
            return L.f(
                "batch.error.write",
                output.lastPathComponent,
                source.lastPathComponent,
                output.deletingLastPathComponent().path
            )
        }
    }
}

/// Internal per-file failure carrying a user-facing sentence.
private struct BatchFailure: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
