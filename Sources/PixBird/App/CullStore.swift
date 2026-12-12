import CoreGraphics
import Foundation

/// One focus point / pass-fail decision for a photo in the culling desk.
struct CullRecord: Codable {
    var verdict: CullVerdict = .unmarked
    var focusX: Double?
    var focusY: Double?
    var updatedAt: Date = Date()
}

/// Persistent per-file culling decisions, keyed by absolute file path.
///
/// Kept in Application Support next to the recent-photo library so pass/fail marks and focus
/// points survive quitting the app. Missing files simply keep their record.
@MainActor
final class CullStore {
    private var records: [String: CullRecord] = [:]
    private var loaded = false

    private var fileURL: URL? {
        AppPaths.supportDirectory?.appendingPathComponent("culling.json")
    }

    func record(for path: String) -> CullRecord {
        loadIfNeeded()
        return records[path] ?? CullRecord()
    }

    func setVerdict(_ verdict: CullVerdict, for path: String) {
        loadIfNeeded()
        var record = records[path] ?? CullRecord()
        record.verdict = verdict
        record.updatedAt = Date()
        records[path] = record
        save()
    }

    func setFocus(_ focus: CGPoint?, for path: String) {
        loadIfNeeded()
        var record = records[path] ?? CullRecord()
        record.focusX = focus.map { Double($0.x) }
        record.focusY = focus.map { Double($0.y) }
        record.updatedAt = Date()
        records[path] = record
        save()
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard AppPaths.prepare(), let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: CullRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func save() {
        guard AppPaths.prepare(), let fileURL else { return }
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
