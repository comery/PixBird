import Foundation

/// Filesystem locations owned by the app. Everything lives in the standard Application Support
/// directory so the library survives launches and rebuilds.
///
/// The app is not sandboxed when launched from Finder, so these writes normally succeed. If the
/// process is launched from a restrictive environment (e.g. a sandboxed shell), directory creation
/// fails gracefully and the recent-file list simply lives in memory for that session.
enum AppPaths {
    private static let folderName = "PixBird"

    /// `~/Library/Application Support/PixBird`
    ///
    /// `PIXBIRD_STATE_DIR` overrides the location; the automated test suite uses it to keep
    /// library state inside the repository instead of touching the real user library.
    static let supportDirectory: URL? = {
        if let override = ProcessInfo.processInfo.environment["PIXBIRD_STATE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent(folderName, isDirectory: true)
    }()

    /// `~/Library/Application Support/PixBird/thumbnails`
    static let thumbnailsDirectory: URL? = supportDirectory?.appendingPathComponent("thumbnails", isDirectory: true)

    /// `~/Library/Application Support/PixBird/library.json`
    static let libraryFile: URL? = supportDirectory?.appendingPathComponent("library.json")

    private static var prepared = false

    /// Creates the support directories once. Returns true when the filesystem is writable.
    @discardableResult
    static func prepare() -> Bool {
        if prepared { return true }
        guard let supportDirectory, let thumbnailsDirectory else { return false }
        do {
            try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
            prepared = true
            return true
        } catch {
            return false
        }
    }
}
