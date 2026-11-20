import Foundation

/// Shared app state. Created lazily on the main actor; the CLI can also reach it for
/// `open` requests received at launch.
@MainActor
enum AppEnvironment {
    static let state = AppState()
}
