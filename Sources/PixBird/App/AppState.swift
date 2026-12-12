import AppKit
import Combine
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// Top-level destinations of the app window.
enum AppRoute: Equatable {
    case home
    case editor
    case batch
    case cull
}

/// Single source of truth for the whole app: the open photo, its adjustments, the rendered
/// preview, zoom/compare state and all file operations.
@MainActor
final class AppState: ObservableObject {
    // MARK: Navigation
    @Published var route: AppRoute = .home

    // MARK: Language
    /// Interface language. Published so every view re-renders (and `L` is updated) when changed.
    @Published private(set) var language: AppLanguage = .english

    // MARK: Document
    @Published private(set) var document: PhotoDocument?
    @Published var adjustments: Adjustments = .neutral {
        didSet {
            guard !isApplyingPreset else { return }
            if adjustments != oldValue { selectedPresetID = nil }
            requestRender()
        }
    }
    @Published private(set) var selectedPresetID: String? = Preset.builtIn.first?.id

    // MARK: Rendered output
    @Published private(set) var previewImage: CGImage?
    @Published private(set) var beforeImage: CGImage?
    @Published private(set) var histogram: HistogramData = .empty
    @Published private(set) var isRendering = false
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    // MARK: View state
    @Published var compareMode: CompareMode = .after {
        didSet { if compareMode != oldValue { renderBeforeIfNeeded() } }
    }
    @Published var splitPosition: CGFloat = 0.5
    @Published var zoom: CGFloat = 1

    @Published var pan: CGSize = .zero
    /// Experimental RAW path: LibRaw decode + Bayer-domain model. Only used for RAW files in AI
    /// mode; falls back to the normal CIRAWFilter path if LibRaw cannot open the file.
    @Published var useRawBayerAI = false {
        didSet { if useRawBayerAI != oldValue { requestRender() } }
    }
    @Published var showHistogram = true
    @Published var exportFormat: ExportFormat = .jpeg
    @Published var exportQuality: Double = 0.92
    @Published private(set) var isExporting = false
    @Published var exportNotice: String?

    // MARK: Library / batch
    let recentStore = RecentStore()
    @Published private(set) var recentGroups: [RecentGroup] = []
    private(set) lazy var batch = BatchModel(engine: engine, recentStore: recentStore)
    private(set) lazy var cull = CullingModel()

    // MARK: Internals
    let engine = ProcessingEngine()
    private var renderTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var renderGeneration = 0
    private var isApplyingPreset = false
    private var beforeGeneration = 0

    private static let lastDirectoryKey = "PixBird.lastOpenDirectory"

    init() {
        let resolvedLanguage: AppLanguage
        if let override = ProcessInfo.processInfo.environment["PIXBIRD_LANGUAGE"],
           let forced = AppLanguage(rawValue: override) {
            resolvedLanguage = forced
        } else if let stored = UserDefaults.standard.string(forKey: Self.languageDefaultsKey),
                  let saved = AppLanguage(rawValue: stored) {
            resolvedLanguage = saved
        } else {
            resolvedLanguage = .systemDefault
        }
        language = resolvedLanguage
        L.setLanguage(resolvedLanguage)

        recentStore.onChange = { [weak self] in
            Task { @MainActor in
                self?.refreshRecentGroups()
            }
        }
        refreshRecentGroups()
    }

    var hasDocument: Bool { document != nil }
    var hasRecentFiles: Bool { !recentGroups.isEmpty }
    /// True when the bundled Core ML denoiser could be loaded on this machine.
    var isNeuralDenoiseAvailable: Bool { engine.isNeuralAvailable }
    /// True when the larger "AI max" model could be loaded on this machine.
    var isNeuralMaxDenoiseAvailable: Bool { engine.isNeuralMaxAvailable }
    /// True when the mature "AI pro" model could be loaded on this machine.
    var isNeuralProDenoiseAvailable: Bool { engine.isNeuralProAvailable }
    var isRawBayerAvailable: Bool { engine.isRawBayerAvailable }
    var locale: Locale { language.locale }

    private static let languageDefaultsKey = "PixBird.language"

    /// Changes the interface language immediately and remembers the choice.
    func setLanguage(_ newLanguage: AppLanguage) {
        guard newLanguage != language else { return }
        language = newLanguage
        L.setLanguage(newLanguage)
        UserDefaults.standard.set(newLanguage.rawValue, forKey: Self.languageDefaultsKey)
        refreshRecentGroups()
    }

    var windowTitle: String {
        document?.info.filename ?? "PixBird"
    }

    // MARK: - Navigation

    /// Shows the default home / recent-files page.
    func showHome() {
        loadTask?.cancel()
        isLoading = false
        refreshRecentGroups()
        route = .home
    }

    /// Returns to the editor when a photo is open.
    func showEditor() {
        guard hasDocument else {
            route = .home
            return
        }
        route = .editor
    }

    /// Opens the culling desk (select pass/fail before batch processing).
    func openCull() {
        loadTask?.cancel()
        isLoading = false
        route = .cull
    }

    /// Opens the batch screen, optionally queueing files first.
    func openBatch(with urls: [URL] = []) {
        loadTask?.cancel()
        isLoading = false
        if !urls.isEmpty {
            batch.add(urls: urls)
        }
        batch.prepareForPresentation()
        route = .batch
    }

    /// Opens the batch screen pre-filled with the current editor look.
    func batchUsingCurrentAdjustments() {
        batch.settings.adjustments = adjustments
        batch.settings.presetID = selectedPresetID
        batch.prepareForPresentation()
        route = .batch
    }

    // MARK: - Recent library

    func refreshRecentGroups() {
        recentGroups = recentStore.groups(language: language)
    }

    func thumbnail(for entry: RecentEntry) -> CGImage? {
        recentStore.thumbnail(for: entry)
    }

    func openRecent(_ entry: RecentEntry) {
        guard entry.exists else {
            errorMessage = L.f("error.missingFile", entry.filename)
            refreshRecentGroups()
            return
        }
        open(url: entry.url)
    }

    func removeRecent(_ entry: RecentEntry) {
        recentStore.remove(entry)
    }

    func clearRecentFiles() {
        recentStore.removeAll()
    }

    func revealRecent(_ entry: RecentEntry) {
        guard entry.exists else { return }
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
    }

    // MARK: - Open / close

    /// Multi-selection open: one photo goes to the editor, several go to the batch queue.
    func presentOpenPhotosPanel() {
        let panel = NSOpenPanel()
        panel.title = L.t("panel.openPhotos.title")
        panel.prompt = L.t("panel.open.prompt")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = PhotoDocument.supportedContentTypes
        panel.directoryURL = Self.lastDirectory
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        if let first = panel.urls.first {
            Self.rememberDirectory(first.deletingLastPathComponent())
        }
        openPhotos(urls: panel.urls)
    }

    /// Routes a set of files: a single photo opens in the editor, several join the batch queue.
    func openPhotos(urls: [URL]) {
        let files = urls.filter { !$0.hasDirectoryPath }
        guard !files.isEmpty else { return }
        if files.count == 1 {
            open(url: files[0])
        } else {
            openBatch(with: files)
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = L.t("panel.open.title")
        panel.prompt = L.t("panel.open.prompt")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = PhotoDocument.supportedContentTypes
        panel.directoryURL = Self.lastDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Self.rememberDirectory(url.deletingLastPathComponent())
        open(url: url)
    }

    func open(url: URL) {
        loadTask?.cancel()
        renderTask?.cancel()
        renderGeneration += 1
        isLoading = true
        errorMessage = nil
        previewImage = nil
        beforeImage = nil
        histogram = .empty
        isRendering = false
        zoom = 1
        pan = .zero

        loadTask = Task { [weak self] in
            do {
                let doc = try await Task.detached(priority: .userInitiated) {
                    try PhotoDocument.load(url: url)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.applyLoadedDocument(doc)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
                self.document = nil
            }
        }
    }

    private func applyLoadedDocument(_ doc: PhotoDocument) {
        document = doc
        isApplyingPreset = true
        adjustments = .neutral
        isApplyingPreset = false
        selectedPresetID = Preset.builtIn.first?.id
        engine.prepare(for: doc)
        isLoading = false
        route = .editor
        Self.rememberDirectory(doc.info.url.deletingLastPathComponent())
        recentStore.recordOpen(doc)
        requestRender(immediate: true)
    }

    func closeDocument() {
        loadTask?.cancel()
        renderTask?.cancel()
        renderGeneration += 1
        document = nil
        previewImage = nil
        beforeImage = nil
        histogram = .empty
        zoom = 1
        pan = .zero
        errorMessage = nil
        selectedPresetID = nil
        route = .home
        refreshRecentGroups()
    }

    // MARK: - Adjustments

    func applyPreset(_ preset: Preset) {
        isApplyingPreset = true
        adjustments = preset.adjustments
        isApplyingPreset = false
        selectedPresetID = preset.id
        requestRender()
    }

    func resetAdjustments() {
        if let neutral = Preset.preset(id: "neutral") {
            applyPreset(neutral)
        } else {
            isApplyingPreset = true
            adjustments = .neutral
            isApplyingPreset = false
            selectedPresetID = nil
            requestRender()
        }
    }

    func toggleMonochrome() {
        adjustments.monochrome.toggle()
    }

    // MARK: - Rendering

    /// Debounced preview render. Rapid slider movement only renders the final position.
    func requestRender(immediate: Bool = false) {
        guard let document, !isLoading else { return }
        renderGeneration += 1
        let generation = renderGeneration
        renderTask?.cancel()
        let delay: UInt64 = immediate ? 0 : 40_000_000
        renderTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, let self else { return }
            await self.renderPreview(generation: generation, document: document)
        }
    }

    private func renderPreview(generation: Int, document: PhotoDocument) async {
        let currentAdjustments = adjustments
        let maxDimension: CGFloat = 2400
        isRendering = true
        defer { if generation == renderGeneration { isRendering = false } }

        let engine = self.engine
        let useRawBayer = useRawBayerAI && document.isRAW
            && currentAdjustments.denoiseEnabled
            && currentAdjustments.denoiseMode == .neural
        let result: (CGImage, HistogramData)? = await Task.detached(priority: .userInitiated) {
            let image: CGImage?
            if useRawBayer {
                image = engine.rawBayerPreview(
                    for: document,
                    adjustments: currentAdjustments,
                    maxDimension: maxDimension
                ) ?? engine.previewCGImage(
                    for: document,
                    adjustments: currentAdjustments,
                    maxDimension: maxDimension
                )
            } else {
                image = engine.previewCGImage(
                    for: document,
                    adjustments: currentAdjustments,
                    maxDimension: maxDimension
                )
            }
            guard let image else { return nil }
            return (image, ProcessingEngine.histogram(from: image))
        }.value

        guard !Task.isCancelled, generation == renderGeneration else { return }
        if let result {
            previewImage = result.0
            histogram = result.1
        }
    }

    private func renderBeforeIfNeeded() {
        guard compareMode != .after, let document, beforeImage == nil else { return }
        beforeGeneration += 1
        let generation = beforeGeneration
        let engine = self.engine
        Task { [weak self] in
            let image: CGImage? = await Task.detached(priority: .userInitiated) {
                engine.previewCGImage(for: document, adjustments: .neutral, maxDimension: 2400)
            }.value
            guard let self, generation == self.beforeGeneration else { return }
            self.beforeImage = image
        }
    }

    // MARK: - Zoom

    func zoomIn() {
        zoom = min(zoom * 1.25, 4)
    }

    func zoomOut() {
        zoom = max(zoom / 1.25, 1)
    }

    func zoomToFit() {
        zoom = 1
        pan = .zero
    }

    /// Double-click on the canvas toggles between fit and 2x. Kept in AppState so an AppKit
    /// event monitor can drive it without a SwiftUI tap gesture (which could swallow clicks on
    /// the rest of the window after the double-click).
    func toggleCanvasZoom() {
        if zoom > 1.01 {
            zoom = 1
            pan = .zero
        } else {
            zoom = 2
            pan = .zero
        }
    }

    func setZoom(_ value: CGFloat) {
        zoom = value.clamped(to: 1...4)
    }

    // MARK: - Export

    func presentExportPanel() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.title = L.t("panel.export.title")
        panel.prompt = L.t("panel.export.prompt")
        panel.nameFieldStringValue = Self.exportFilename(for: document, format: exportFormat)
        panel.allowedContentTypes = [exportFormat.utType]
        panel.canCreateDirectories = true
        panel.directoryURL = Self.lastDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Self.rememberDirectory(url.deletingLastPathComponent())
        export(document: document, to: url)
    }

    func export(document: PhotoDocument, to url: URL) {
        guard !isExporting else { return }
        isExporting = true
        let adjustments = self.adjustments
        let format = exportFormat
        let quality = exportQuality
        let engine = self.engine
        let useRawBayer = useRawBayerAI && document.isRAW
            && adjustments.denoiseEnabled && adjustments.denoiseMode == .neural
        Task { [weak self] in
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    if useRawBayer {
                        do {
                            return try engine.rawBayerExport(
                                document: document,
                                adjustments: adjustments,
                                to: url,
                                format: format,
                                quality: quality
                            )
                        } catch {
                            // LibRaw unsupported file / model failure: use the normal path.
                        }
                    }
                    return try engine.export(
                        document: document,
                        adjustments: adjustments,
                        to: url,
                        format: format,
                        quality: quality
                    )
                }.value
                guard let self else { return }
                self.isExporting = false
                self.exportNotice = L.f("export.notice", url.lastPathComponent)
                self.recentStore.recordEdit(url: document.info.url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                guard let self else { return }
                self.isExporting = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private static func exportFilename(for document: PhotoDocument, format: ExportFormat) -> String {
        let base = document.info.url.deletingPathExtension().lastPathComponent
        return "\(base)-PixBird.\(format.fileExtension)"
    }

    // MARK: - Drag & drop

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        let collected = NSMutableArray()
        let lock = NSLock()
        let group = DispatchGroup()
        for provider in fileProviders {
            group.enter()
            provider.loadObject(ofClass: URL.self) { object, _ in
                if let url = object as URL? {
                    lock.lock()
                    collected.add(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            lock.lock()
            let urls = (collected as? [URL]) ?? []
            lock.unlock()
            Task { @MainActor in
                self?.openPhotos(urls: urls.sorted { $0.path < $1.path })
            }
        }
        return true
    }

    // MARK: - Helpers

    private static var lastDirectory: URL? {
        guard let path = UserDefaults.standard.string(forKey: lastDirectoryKey) else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func rememberDirectory(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: lastDirectoryKey)
    }
}
