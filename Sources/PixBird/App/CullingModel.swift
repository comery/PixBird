import AppKit
import CoreGraphics
import Foundation
import ImageIO

private let cullRawContext = CIContext(options: [
    .workingColorSpace: ProcessingEngine.workingColorSpace,
    .outputColorSpace: ProcessingEngine.workingColorSpace,
    .cacheIntermediates: true,
    .useSoftwareRenderer: false
])

enum CullVerdict: String, Codable, CaseIterable {
    case unmarked
    case pass
    case fail
}

enum CullFilter: String, CaseIterable, Identifiable {
    case all
    case pass
    case fail

    var id: String { rawValue }
}

/// One photo in the culling desk.
struct CullItem: Identifiable, Equatable {
    let url: URL
    let filename: String
    let isRAW: Bool
    let pixelWidth: Int
    let pixelHeight: Int
    var verdict: CullVerdict
    var focus: CGPoint?
    var focusFrame: CGSize?
    var focusSource: FocusSource?

    var id: String { url.path }
    var folder: String { url.deletingLastPathComponent().lastPathComponent }

    var dimensionsLabel: String { "\(pixelWidth) × \(pixelHeight)" }
}

/// Handles folder import, thumbnail/preview loading, pass/fail marks, focus points and filtering.
/// All state is main-actor bound; file reading happens off the main thread.
private enum StateDirectory {
    static var lastOpen: URL? {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "PixBird.cull.lastFolder") else { return nil }
            return URL(fileURLWithPath: raw)
        }
        set { UserDefaults.standard.set(newValue?.path, forKey: "PixBird.cull.lastFolder") }
    }
}

@MainActor
final class CullingModel: ObservableObject {
    @Published private(set) var items: [CullItem] = []
    @Published private(set) var selectedID: String?
    @Published var filter: CullFilter = .all {
        didSet { ensureSelectionVisible() }
    }
    @Published private(set) var previewImage: CGImage?
    @Published private(set) var isLoadingPreview = false
    @Published private(set) var isImporting = false
    @Published private(set) var folderURL: URL?
    @Published var errorMessage: String?

    private let store = CullStore()
    private var thumbnails: [String: CGImage] = [:]
    private var previewTask: Task<Void, Never>?

    // MARK: Derived

    var filteredItems: [CullItem] {
        switch filter {
        case .all: return items
        case .pass: return items.filter { $0.verdict == .pass }
        case .fail: return items.filter { $0.verdict == .fail }
        }
    }

    var selectedItem: CullItem? {
        if let selectedID, let item = items.first(where: { $0.id == selectedID }) { return item }
        return filteredItems.first
    }

    var passCount: Int { items.lazy.filter { $0.verdict == .pass }.count }
    var failCount: Int { items.lazy.filter { $0.verdict == .fail }.count }
    var unmarkedCount: Int { items.lazy.filter { $0.verdict == .unmarked }.count }

    var passURLs: [URL] { items.filter { $0.verdict == .pass }.map(\.url) }

    // MARK: Import

    func presentFolderPanel() {
        let panel = NSOpenPanel()
        panel.title = L.t("cull.import.panelTitle")
        panel.prompt = L.t("cull.import.panelPrompt")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = folderURL ?? StateDirectory.lastOpen
        guard panel.runModal() == .OK, let url = panel.url else { return }
        StateDirectory.lastOpen = url
        importFolder(url)
    }

    func importFolder(_ url: URL) {
        guard !isImporting else { return }
        isImporting = true
        errorMessage = nil
        let store = self.store
        Task {
            let result: Result<[(CullItem, CullRecord)], Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let urls = try Self.scanFolder(url)
                    var rows: [(CullItem, CullRecord)] = []
                    for file in urls {
                        let meta = Self.metadata(for: file)
                        let orientation = FocusDetector.orientation(for: file)
                        let detected = FocusDetector.cameraFocus(for: file, orientation: orientation)
                        var item = CullItem(
                            url: file,
                            filename: file.lastPathComponent,
                            isRAW: PhotoDocument.isRawExtension(file.pathExtension),
                            pixelWidth: meta.width,
                            pixelHeight: meta.height,
                            verdict: .unmarked,
                            focus: nil
                        )
                        item.focus = detected?.point
                        item.focusFrame = detected?.frameSize
                        item.focusSource = detected?.source
                        rows.append((item, CullRecord()))
                    }
                    return .success(rows)
                } catch {
                    return .failure(error)
                }
            }.value

            isImporting = false
            switch result {
            case .failure(let error):
                errorMessage = error.localizedDescription
            case .success(let rows):
                self.folderURL = url
                self.items = rows.map { row in
                    var item = row.0
                    let record = store.record(for: item.id)
                    item.verdict = record.verdict
                    return item
                }
                self.filter = .all
                self.thumbnails.removeAll()
                self.selectedID = self.items.first?.id
                self.loadPreview()
            }
        }
    }

    nonisolated private static func scanFolder(_ url: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "webp", "bmp"]
        return contents
            .filter { file in
                let ext = file.pathExtension.lowercased()
                guard !ext.isEmpty else { return false }
                let regular = (try? file.resourceValues(forKeys: Set(keys)).isRegularFile) ?? false
                return regular && (imageExtensions.contains(ext) || PhotoDocument.isRawExtension(ext))
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    nonisolated private static func metadata(for url: URL) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        if width == 0 || height == 0, PhotoDocument.isRawExtension(url.pathExtension),
           let filter = CIRAWFilter(imageURL: url) {
            let native = filter.nativeSize
            width = Int(native.width)
            height = Int(native.height)
        }
        return (width, height)
    }

    // MARK: Selection & preview

    func select(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        selectedID = id
        loadPreview()
    }

    func selectAdjacent(_ delta: Int) {
        let visible = filteredItems
        guard !visible.isEmpty else { return }
        let currentIndex = visible.firstIndex(where: { $0.id == selectedID }) ?? -1
        let nextIndex = min(max(currentIndex + delta, 0), visible.count - 1)
        select(visible[nextIndex].id)
    }

    private func ensureSelectionVisible() {
        let visible = filteredItems
        if !visible.contains(where: { $0.id == selectedID }) {
            selectedID = visible.first?.id
            if selectedID == nil {
                previewTask?.cancel()
                previewImage = nil
                isLoadingPreview = false
            } else {
                loadPreview()
            }
        }
    }

    func setVerdict(_ verdict: CullVerdict, for id: String? = nil) {
        let target = id ?? selectedID
        guard let target, let index = items.firstIndex(where: { $0.id == target }) else { return }
        items[index].verdict = verdict
        store.setVerdict(verdict, for: target)
        ensureSelectionVisible()
    }

    func cycleVerdict() {
        guard let item = selectedItem else { return }
        setVerdict(item.verdict == .pass ? .fail : .pass)
    }

    func applyAutoFocus(_ detection: FocusDetection, for id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].focus = detection.point
        items[index].focusFrame = detection.frameSize
        items[index].focusSource = detection.source
    }

    func loadPreview() {
        previewTask?.cancel()
        previewImage = nil
        guard let item = selectedItem else { return }
        isLoadingPreview = true
        let needsAutoFocus = item.focus == nil
        previewTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let image = await Self.loadImage(url: item.url, maxPixel: 1800)
                let detected: FocusDetection?
                if needsAutoFocus, let image {
                    detected = FocusDetector.subjectFocus(in: image)
                } else {
                    detected = nil
                }
                return (image, detected)
            }.value
            guard !Task.isCancelled, let self, self.selectedID == item.id else { return }
            self.previewImage = result.0
            if needsAutoFocus {
                self.applyAutoFocus(result.1 ?? FocusDetector.centerFocus(), for: item.id)
            }
            self.isLoadingPreview = false
        }
    }

    func thumbnail(for item: CullItem) async -> CGImage? {
        if let cached = thumbnails[item.id] { return cached }
        guard let image = await Self.loadImage(url: item.url, maxPixel: 320) else { return nil }
        thumbnails[item.id] = image
        return image
    }

    nonisolated private static func loadImage(url: URL, maxPixel: CGFloat) async -> CGImage? {
        if PhotoDocument.isRawExtension(url.pathExtension) {
            guard let filter = CIRAWFilter(imageURL: url) else { return nil }
            let native = filter.nativeSize
            let longest = max(native.width, native.height)
            if longest > 0 {
                filter.scaleFactor = min(1, Float(maxPixel / longest))
            }
            filter.isDraftModeEnabled = true
            if let orientation = Self.orientation(of: url) {
                PhotoDocument.normaliseRAWOrientation(filter, metadataOrientation: orientation)
            }
            guard let output = filter.outputImage else { return nil }
            let rect = output.extent
            return cullRawContext.createCGImage(
                output, from: rect, format: .RGBA8,
                colorSpace: ProcessingEngine.workingColorSpace
            )
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    nonisolated private static func orientation(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let value = properties[kCGImagePropertyOrientation] as? NSNumber else { return nil }
        return value.intValue
    }
}
