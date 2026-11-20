import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// State for the batch-import / batch-export screen: the queue, the output settings and the run.
///
/// The heavy lifting lives in `BatchProcessor`; this class only owns the queue, the UI-facing
/// progress and the recent-library bookkeeping for exported files.
///
/// Threading model: the processor renders on a background executor and reports progress through
/// synchronous callbacks. Those callbacks are funnelled through a single `AsyncStream` that is
/// consumed on the main actor in emission order. `finish` runs only after that consumer has drained,
/// so a file's result can never be applied after the run was summarised (which used to lose the
/// last file's status and double-count `processedCount`).
@MainActor
final class BatchModel: ObservableObject {
    enum Status: String, Equatable {
        case waiting
        case processing
        case done
        case failed

        var label: String {
            switch self {
            case .waiting: return L.t("batch.status.waiting")
            case .processing: return L.t("batch.status.processing")
            case .done: return L.t("batch.status.done")
            case .failed: return L.t("batch.status.failed")
            }
        }
    }

    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        var status: Status = .waiting
        var outputURL: URL?
        var errorMessage: String?
        var thumbnail: CGImage?
        var pixelWidth: Int = 0
        var pixelHeight: Int = 0
        var isRAW: Bool = false
        var byteSize: Int64 = 0

        var filename: String { url.lastPathComponent }
        var folderLabel: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
        var dimensionsLabel: String { pixelWidth > 0 ? "\(pixelWidth) × \(pixelHeight)" : "" }
        var sizeLabel: String {
            guard byteSize > 0 else { return "" }
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            return formatter.string(fromByteCount: byteSize)
        }
    }

    /// One progress event emitted by `BatchProcessor` and applied on the main actor in order.
    private enum RunEvent: Sendable {
        case started(URL)
        case finished(BatchFileResult)
    }

    // MARK: Published state

    @Published private(set) var items: [Item] = []
    @Published var settings: BatchSettings {
        didSet {
            guard !isRunning else { return }
            // `persist` stores a validated snapshot without the destination folder.
            settings.persist()
        }
    }
    @Published private(set) var isRunning = false
    @Published private(set) var processedCount = 0
    @Published private(set) var failedCount = 0
    @Published private(set) var currentFilename: String?
    @Published private(set) var lastOutputDirectory: URL?
    @Published var errorMessage: String?

    private let processor: BatchProcessor
    private let recentStore: RecentStore
    private var runTask: Task<Void, Never>?
    private var isPrepared = false
    /// Number of files in the current/last run (the progress denominator). The queue can contain
    /// finished items from earlier runs that must not shrink the progress of this run.
    private var runTotal = 0
    /// Sources whose result has already been applied in the current run, so a duplicated callback
    /// can never double-count.
    private var processedPaths: Set<String> = []
    /// Suffix warning key captured from the settings snapshot the current run actually used.
    private var runSuffixWarningKey: String?
    /// Counts of the last finished run; the user-facing text is formatted lazily so it follows the
    /// current interface language even if the language is switched after the run.
    private struct SummaryCounts {
        var succeeded: Int
        var total: Int
        var failed: Int
        var cancelled: Bool
        var suffixWarningKey: String?
    }
    private var summaryCounts: SummaryCounts?

    init(engine: ProcessingEngine, recentStore: RecentStore) {
        self.processor = BatchProcessor(engine: engine)
        self.recentStore = recentStore
        self.settings = BatchSettings.loadPersisted()
    }

    // MARK: Derived state

    var totalCount: Int { items.count }
    var remainingCount: Int { items.filter { $0.status == .waiting || $0.status == .processing }.count }
    var canStart: Bool { !items.isEmpty && !isRunning && remainingCount > 0 }
    var canCancel: Bool { isRunning }
    /// Fraction of the current run that has finished. While idle it describes the whole queue, so
    /// the bar also reads sensibly after Remove Finished / Clear Queue.
    var progress: Double {
        if isRunning {
            guard runTotal > 0 else { return 0 }
            return min(1, Double(processedCount) / Double(runTotal))
        }
        guard !items.isEmpty else { return 0 }
        let finished = items.reduce(0) { count, item in
            count + ((item.status == .done || item.status == .failed) ? 1 : 0)
        }
        return Double(finished) / Double(items.count)
    }

    var summary: String? {
        guard let counts = summaryCounts else { return nil }
        var text: String
        if counts.cancelled {
            text = L.f("batch.summary.cancelled", counts.succeeded, counts.failed)
        } else if counts.failed == 0 {
            text = L.f("batch.summary.done", counts.succeeded, counts.total)
        } else {
            text = L.f("batch.summary.failed", counts.succeeded, counts.failed)
        }
        if let warningKey = counts.suffixWarningKey {
            text += " · " + L.t(warningKey)
        }
        return text
    }

    /// Called when the batch screen appears: loads settings once and clears stale run state.
    func prepareForPresentation() {
        guard !isPrepared else { return }
        isPrepared = true
        summaryCounts = nil
        runTotal = 0
        processedCount = items.filter { $0.status == .done || $0.status == .failed }.count
        failedCount = items.filter { $0.status == .failed }.count
    }

    // MARK: Queue

    /// Adds files, skipping duplicates already in the queue. Returns how many were added.
    ///
    /// Files may be dropped while a run is in flight: they are appended as `.waiting` and are picked
    /// up by the next `start()`. The current run works on a snapshot taken in `start()`, so adding
    /// files never changes the running progress or double-counts a result.
    @discardableResult
    func add(urls: [URL]) -> Int {
        let supported = urls.filter { !$0.hasDirectoryPath }
        var added = 0
        for url in supported {
            let standardized = url.standardizedFileURL
            guard !items.contains(where: { $0.url.standardizedFileURL == standardized }) else { continue }
            var item = Item(url: standardized)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: standardized.path),
               let size = attributes[.size] as? NSNumber {
                item.byteSize = size.int64Value
            }
            item.isRAW = PhotoDocument.isRawExtension(standardized.pathExtension)
            items.append(item)
            added += 1
            loadMetadata(for: item.id)
        }
        if added > 0 {
            summaryCounts = nil
        }
        return added
    }

    /// Presents a multi-file open panel and adds the selection to the queue.
    func addFromPanel() {
        let panel = NSOpenPanel()
        panel.title = L.t("panel.addPhotos.title")
        panel.prompt = L.t("panel.addPhotos.prompt")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = PhotoDocument.supportedContentTypes
        if let last = UserDefaults.standard.string(forKey: "PixBird.lastOpenDirectory") {
            panel.directoryURL = URL(fileURLWithPath: last)
        }
        guard panel.runModal() == .OK else { return }
        if let first = panel.urls.first {
            UserDefaults.standard.set(first.deletingLastPathComponent().path, forKey: "PixBird.lastOpenDirectory")
        }
        add(urls: panel.urls)
    }

    /// Asynchronously fills in the row thumbnail and pixel dimensions.
    ///
    /// Thumbnails come from `ThumbnailCache`, which is bounded, so a 100+ item queue cannot grow the
    /// process without limit. A file that cannot be decoded (unreadable/corrupt) simply keeps a nil
    /// thumbnail — the row shows the panel placeholder and the file fails with a clear error when
    /// the batch runs.
    private func loadMetadata(for id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let url = item.url
        Task { [weak self] in
            let result: (CGImage?, Int, Int, Int64)? = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
                    return nil
                }
                let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
                let swapped = orientation >= 5 && orientation <= 8
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
                let thumb = ThumbnailCache.shared.thumbnail(forImageAt: url, maxPixel: 220)
                return (thumb, swapped ? height : width, swapped ? width : height, size?.int64Value ?? 0)
            }.value
            guard let self, let result else { return }
            guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
            self.items[index].thumbnail = result.0
            self.items[index].pixelWidth = result.1
            self.items[index].pixelHeight = result.2
            if result.3 > 0 { self.items[index].byteSize = result.3 }
        }
    }

    func remove(_ item: Item) {
        guard !isRunning else { return }
        items.removeAll { $0.id == item.id }
        summaryCounts = nil
    }

    func clearQueue() {
        guard !isRunning else { return }
        items.removeAll()
        processedCount = 0
        failedCount = 0
        runTotal = 0
        processedPaths.removeAll()
        summaryCounts = nil
        lastOutputDirectory = nil
    }

    func removeFinished() {
        guard !isRunning else { return }
        items.removeAll { $0.status == .done || $0.status == .failed }
        processedCount = 0
        failedCount = 0
        runTotal = 0
        processedPaths.removeAll()
    }

    // MARK: Destination

    func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = L.t("panel.chooseFolder.title")
        panel.prompt = L.t("panel.chooseFolder.prompt")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let current = settings.destinationFolder {
            panel.directoryURL = current
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.destinationFolder = url
    }

    func useSourceFolders() {
        settings.destinationFolder = nil
    }

    // MARK: Run

    func start() {
        guard !isRunning else { return }

        // Snapshot the queue: waiting/processing items take part in this run. Done/failed items keep
        // their result (Remove Finished clears them), and files added during the run stay `.waiting`
        // for the next Start. This makes "start → cancel → start" restartable and idempotent.
        let pending = items.filter { $0.status == .waiting || $0.status == .processing }
        guard !pending.isEmpty else { return }
        let pendingURLs = pending.map(\.url)
        let pendingPaths = Set(pendingURLs.map { $0.standardizedFileURL.path })

        isRunning = true
        summaryCounts = nil
        errorMessage = nil
        processedCount = 0
        failedCount = 0
        currentFilename = nil
        lastOutputDirectory = nil
        runTotal = pendingURLs.count
        processedPaths.removeAll(keepingCapacity: true)

        for index in items.indices where pendingPaths.contains(items[index].url.standardizedFileURL.path) {
            items[index].status = .waiting
            items[index].outputURL = nil
            items[index].errorMessage = nil
        }

        let settings = self.settings
        let processor = self.processor
        runSuffixWarningKey = settings.suffixWarningKey
        let (events, continuation) = AsyncStream<RunEvent>.makeStream(bufferingPolicy: .unbounded)

        // Single ordered consumer on the main actor. It is awaited before `finish`, which is what
        // guarantees the last result is applied before the run is summarised.
        let consumer = Task { @MainActor [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .started(let url):
                    self.markProcessing(url: url)
                case .finished(let result):
                    self.apply(result: result)
                }
            }
        }

        runTask = Task { @MainActor [weak self] in
            let outcome = await processor.run(
                urls: pendingURLs,
                settings: settings,
                onStart: { url in continuation.yield(.started(url)) },
                onResult: { result in continuation.yield(.finished(result)) }
            )
            continuation.finish()
            await consumer.value
            guard let self else { return }
            self.finish(outcome: outcome)
        }
    }

    /// Asks the current run to stop after the file it is rendering. The model stays `isRunning` until
    /// that file publishes and the outcome is applied; afterwards `start()` runs the remaining
    /// waiting files again.
    func cancel() {
        runTask?.cancel()
    }

    private func markProcessing(url: URL) {
        currentFilename = url.lastPathComponent
        guard let index = items.firstIndex(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return }
        items[index].status = .processing
    }

    private func apply(result: BatchFileResult) {
        let path = result.source.standardizedFileURL.path
        guard !processedPaths.contains(path) else { return }
        processedPaths.insert(path)

        guard let index = items.firstIndex(where: { $0.url.standardizedFileURL.path == path }) else {
            // The item was removed while the batch was running (the UI blocks this, but be safe).
            processedCount += 1
            return
        }

        if let error = result.error {
            items[index].status = .failed
            items[index].errorMessage = error
            failedCount += 1
        } else {
            items[index].status = .done
            items[index].outputURL = result.output
            if let output = result.output {
                lastOutputDirectory = output.deletingLastPathComponent()
            }
            // Record the export against the *source* photo so it shows as "Edited" in the library,
            // even when it was queued for batch without ever being opened in the editor.
            recentStore.recordEdit(url: result.source)
        }
        processedCount += 1
    }

    private func finish(outcome: BatchRunOutcome) {
        let total = runTotal
        isRunning = false
        runTask = nil
        currentFilename = nil
        runTotal = 0
        processedPaths.removeAll(keepingCapacity: true)
        processedCount = outcome.results.count
        failedCount = outcome.failed

        summaryCounts = SummaryCounts(
            succeeded: outcome.succeeded,
            total: total,
            failed: outcome.failed,
            cancelled: outcome.wasCancelled,
            suffixWarningKey: outcome.wasCancelled ? nil : runSuffixWarningKey
        )
        runSuffixWarningKey = nil
        lastOutputDirectory = outcome.results.compactMap(\.output).last?.deletingLastPathComponent()
    }

    // MARK: Output helpers

    func revealOutput() {
        guard let directory = lastOutputDirectory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    /// The folder that outputs will land in for the first queued item.
    var resolvedOutputFolderLabel: String {
        if let custom = settings.destinationFolder {
            return (custom.path as NSString).abbreviatingWithTildeInPath
        }
        if let first = items.first {
            return L.f("batch.destination.next", (first.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
        }
        return L.t("batch.destination.nextNone")
    }
}
