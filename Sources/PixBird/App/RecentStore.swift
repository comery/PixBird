import CoreGraphics
import Foundation

// MARK: - Recent entry

/// One photo in the "recent files" library.
struct RecentEntry: Codable, Identifiable, Equatable {
    var path: String
    var filename: String
    var folder: String
    var pixelWidth: Int
    var pixelHeight: Int
    var isRAW: Bool
    var lastAccess: Date
    var lastEdit: Date?
    var openCount: Int
    var thumbnailName: String?

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }

    var exists: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// The timestamp used for sorting and grouping: the latest of opening and exporting.
    var activityDate: Date {
        lastEdit.map { max($0, lastAccess) } ?? lastAccess
    }

    var isEdited: Bool { lastEdit != nil }

    var dimensionsLabel: String { "\(pixelWidth) × \(pixelHeight)" }

    var folderLabel: String { (folder as NSString).abbreviatingWithTildeInPath }
}

/// A date-grouped section of the recent files list.
struct RecentGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var entries: [RecentEntry]
}

// MARK: - Recent store

/// Persistent recent-file index ("photo library" of the home screen).
///
/// The store is main-actor bound: UI reads `entries`/`groups()` and mutations happen from user
/// actions. Thumbnails are rendered at open time and stored as JPEGs by `ThumbnailCache`.
@MainActor
final class RecentStore {
    /// Called after every mutation so the owning `AppState` can refresh its published groups.
    var onChange: (() -> Void)?

    private(set) var entries: [RecentEntry] = []

    private let limit = 150
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init() {
        load()
    }

    // MARK: Recording

    /// Records that a photo was opened, refreshing its metadata and thumbnail.
    func recordOpen(_ document: PhotoDocument) {
        let url = document.info.url.standardizedFileURL
        let path = url.path
        var entry = entries.first { $0.path == path } ?? RecentEntry(
            path: path,
            filename: document.info.filename,
            folder: url.deletingLastPathComponent().path,
            pixelWidth: document.info.pixelWidth,
            pixelHeight: document.info.pixelHeight,
            isRAW: document.info.isRAW,
            lastAccess: Date(),
            lastEdit: nil,
            openCount: 0,
            thumbnailName: nil
        )
        entry.filename = document.info.filename
        entry.folder = url.deletingLastPathComponent().path
        entry.pixelWidth = document.info.pixelWidth
        entry.pixelHeight = document.info.pixelHeight
        entry.isRAW = document.info.isRAW
        entry.lastAccess = Date()
        entry.openCount += 1
        if let name = ThumbnailCache.shared.storeLibraryThumbnail(from: document.previewBase, for: url) {
            entry.thumbnailName = name
        }
        upsert(entry)
    }

    /// Marks a photo as exported (the "edited" badge in the library).
    func recordEdit(url: URL) {
        let path = url.standardizedFileURL.path
        var entry: RecentEntry
        if let existing = entries.first(where: { $0.path == path }) {
            entry = existing
        } else {
            // Exported from the CLI or before it was ever opened in the UI: still list it.
            entry = RecentEntry(
                path: path,
                filename: url.lastPathComponent,
                folder: url.deletingLastPathComponent().path,
                pixelWidth: 0,
                pixelHeight: 0,
                isRAW: PhotoDocument.isRawExtension(url.pathExtension),
                lastAccess: Date(),
                lastEdit: nil,
                openCount: 0,
                thumbnailName: nil
            )
        }
        entry.lastEdit = Date()
        upsert(entry)
    }

    /// Bumps access time when a photo is opened from the library.
    func touch(path: String) {
        guard var entry = entries.first(where: { $0.path == path }) else { return }
        entry.lastAccess = Date()
        entry.openCount += 1
        upsert(entry)
    }

    // MARK: Mutations

    func remove(_ entry: RecentEntry) {
        entries.removeAll { $0.id == entry.id }
        if let name = entry.thumbnailName, let directory = AppPaths.thumbnailsDirectory {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        persist()
        onChange?()
    }

    func removeAll() {
        for entry in entries {
            if let name = entry.thumbnailName, let directory = AppPaths.thumbnailsDirectory {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
        entries.removeAll()
        persist()
        onChange?()
    }

    func thumbnail(for entry: RecentEntry) -> CGImage? {
        guard let name = entry.thumbnailName else { return nil }
        return ThumbnailCache.shared.libraryThumbnail(named: name)
    }

    // MARK: Grouping

    /// Groups entries by activity date, newest first:
    /// Today · Yesterday · Previous 7 Days · Previous 30 Days · then one group per month.
    func groups(language: AppLanguage = .english, referenceDate: Date = Date()) -> [RecentGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: referenceDate)
        var order: [String] = []
        var buckets: [String: [RecentEntry]] = [:]
        let monthFormatter = DateFormatter()
        monthFormatter.locale = language.locale
        monthFormatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")

        for entry in entries.sorted(by: { $0.activityDate > $1.activityDate }) {
            let day = calendar.startOfDay(for: entry.activityDate)
            let days = calendar.dateComponents([.day], from: day, to: today).day ?? 999
            let key: String
            switch days {
            case ..<0: key = L.t("group.today")
            case 0: key = L.t("group.today")
            case 1: key = L.t("group.yesterday")
            case 2...7: key = L.t("group.previous7")
            case 8...30: key = L.t("group.previous30")
            default:
                if let month = calendar.dateInterval(of: .month, for: entry.activityDate)?.start {
                    key = monthFormatter.string(from: month)
                } else {
                    key = "Earlier"
                }
            }
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(entry)
        }

        // Months may be interleaved with the relative buckets; sort month groups newest first.
        let fixed = [
            L.t("group.today"),
            L.t("group.yesterday"),
            L.t("group.previous7"),
            L.t("group.previous30")
        ]
        let monthKeys = order.filter { !fixed.contains($0) }
        let sortedMonths = monthKeys.sorted { first, second in
            monthDate(first, language: language) > monthDate(second, language: language)
        }
        let orderedKeys = fixed.filter { buckets[$0] != nil } + sortedMonths
        return orderedKeys.compactMap { key in
            guard let items = buckets[key], !items.isEmpty else { return nil }
            return RecentGroup(id: key, title: key, entries: items)
        }
    }

    private func monthDate(_ label: String, language: AppLanguage) -> Date {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.date(from: label) ?? .distantPast
    }

    // MARK: Storage

    private func upsert(_ entry: RecentEntry) {
        entries.removeAll { $0.path == entry.path }
        entries.insert(entry, at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        persist()
        onChange?()
    }

    private func persist() {
        guard AppPaths.prepare(), let fileURL = AppPaths.libraryFile else { return }
        do {
            let data = try Self.encoder.encode(entries)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // A non-writable environment (sandboxed shell launch) simply keeps the list in memory.
        }
    }

    private func load() {
        guard let fileURL = AppPaths.libraryFile,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? Self.decoder.decode([RecentEntry].self, from: data) else {
            return
        }
        entries = decoded
    }
}
