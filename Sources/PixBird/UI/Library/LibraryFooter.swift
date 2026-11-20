import AppKit
import SwiftUI

/// Slim status bar at the bottom of the library: where the library lives and the one
/// destructive action on this page. Kept quiet so it never competes with the photos.
struct LibraryFooter: View {
    var photoCount: Int
    var onClearLibrary: () -> Void

    private var libraryPath: String {
        guard let url = AppPaths.supportDirectory else { return "Application Support/PixBird" }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "externaldrive")
                    .font(.system(size: 9.5, weight: .regular))
                Text(L.t("library.footer.label"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(1.1)
                Text(libraryPath)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            .foregroundStyle(Theme.textTertiary)

            Spacer(minLength: 16)

            Text(L.f(
                photoCount == 1 ? "library.photoCount.one" : "library.photoCount.other",
                photoCount
            ))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)

            VLine().frame(height: 12).opacity(0.7)

            PBIconButton(
                "folder",
                size: 22,
                tooltip: L.t("library.footer.revealTooltip")
            ) {
                revealLibraryFolder()
            }

            PBButton(
                L.t("library.clearLibrary"),
                systemImage: "trash",
                kind: .quiet,
                tooltip: L.t("library.clearLibrary.tooltip")
            ) {
                onClearLibrary()
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 32)
        .background(Theme.window)
        .overlay(alignment: .top) { HLine() }
    }

    private func revealLibraryFolder() {
        AppPaths.prepare()
        guard let directory = AppPaths.supportDirectory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }
}
