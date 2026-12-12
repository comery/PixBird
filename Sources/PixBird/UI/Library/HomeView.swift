import SwiftUI
import UniformTypeIdentifiers

/// Default page: the Photo Library.
///
/// A date-grouped grid of recently opened and exported photos, with the two main entry
/// points always visible in the header: open a photo (or several) and batch process.
struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @State private var isDropTargeted = false
    @State private var showClearConfirmation = false
    @AppStorage("PixBird.libraryViewMode") private var viewModeRaw = LibraryViewMode.icons.rawValue

    private var viewMode: LibraryViewMode {
        LibraryViewMode(rawValue: viewModeRaw) ?? .icons
    }

    private var viewModeBinding: Binding<LibraryViewMode> {
        Binding(
            get: { LibraryViewMode(rawValue: viewModeRaw) ?? .icons },
            set: { viewModeRaw = $0.rawValue }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            LibraryHeader(
                photoCount: totalCount,
                viewMode: viewModeBinding,
                onOpenPhoto: { state.presentOpenPanel() },
                onOpenPhotos: { state.presentOpenPhotosPanel() },
                onCull: { state.openCull() },
                onBatch: { state.openBatch() },
                onClearLibrary: { showClearConfirmation = true }
            )

            if state.hasRecentFiles {
                if viewMode == .columns || viewMode == .gallery {
                    VStack(spacing: 0) {
                        summaryBlock
                        if viewMode == .columns {
                            LibraryColumnsView(groups: state.recentGroups) { state.openRecent($0) }
                        } else {
                            LibraryGalleryView(groups: state.recentGroups) { state.openRecent($0) }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView {
                        libraryContent
                    }
                }
                LibraryFooter(
                    photoCount: totalCount,
                    onClearLibrary: { showClearConfirmation = true }
                )
            } else {
                LibraryEmptyState(
                    onOpenPhotos: { state.presentOpenPhotosPanel() },
                    onBatch: { state.openBatch() }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .overlay { dropOverlay }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            state.handleDrop(providers: providers)
        }
        .alert(L.t("library.alert.clearTitle"), isPresented: $showClearConfirmation) {
            Button(L.t("library.alert.cancel"), role: .cancel) {}
            Button(L.t("library.alert.clearConfirm"), role: .destructive) {
                state.clearRecentFiles()
            }
        } message: {
            Text(L.f(
                totalCount == 1 ? "library.alert.message.one" : "library.alert.message.other",
                totalCount
            ))
        }
    }

    // MARK: Scrollable content

    private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            LibrarySummary(
                photoCount: totalCount,
                rawCount: rawCount,
                exportedCount: exportedCount,
                missingCount: missingCount
            )

            if viewMode == .icons {
                LibraryGrid(groups: state.recentGroups)
            } else {
                LibraryListView(groups: state.recentGroups) { state.openRecent($0) }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryBlock: some View {
        LibrarySummary(
            photoCount: totalCount,
            rawCount: rawCount,
            exportedCount: exportedCount,
            missingCount: missingCount
        )
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Drag target

    private var dropOverlay: some View {
        ZStack {
            if isDropTargeted {
                Theme.accent.opacity(0.045)
                    .ignoresSafeArea()

                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        Theme.accent.opacity(0.9),
                        style: StrokeStyle(lineWidth: 2, dash: [9, 6])
                    )
                    .padding(12)
                    .ignoresSafeArea()

                dropCallout
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.16), value: isDropTargeted)
    }

    private var dropCallout: some View {
        HStack(spacing: 12) {
            Image(systemName: "bird.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 2) {
                Text(L.t("library.drop.title"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(L.t("library.drop.subtitle"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 9)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.accentHairline, lineWidth: 1)
        )
    }

    // MARK: Counts

    private var entries: [RecentEntry] {
        state.recentGroups.flatMap(\.entries)
    }

    private var totalCount: Int {
        entries.count
    }

    private var rawCount: Int {
        entries.lazy.filter(\.isRAW).count
    }

    private var exportedCount: Int {
        entries.lazy.filter(\.isEdited).count
    }

    private var missingCount: Int {
        entries.lazy.filter { !$0.exists }.count
    }
}

// MARK: - Summary strip

/// "Recent Photos" heading plus a compact factual line about the library.
private struct LibrarySummary: View {
    var photoCount: Int
    var rawCount: Int
    var exportedCount: Int
    var missingCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L.t("library.recent.title"))
                .font(.system(size: 22, weight: .semibold))
                .tracking(0.1)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 7) {
                Text(L.f(
                    photoCount == 1 ? "library.photoCount.one" : "library.photoCount.other",
                    photoCount
                ))
                    .foregroundStyle(Theme.textSecondary)

                if rawCount > 0 {
                    separator
                    Text(L.f("library.rawCount", rawCount))
                        .foregroundStyle(Theme.textSecondary)
                }

                if exportedCount > 0 {
                    separator
                    Text(L.f("library.exportedCount", exportedCount))
                        .foregroundStyle(Theme.accent.opacity(0.92))
                }

                if missingCount > 0 {
                    separator
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(L.f("library.missingCount", missingCount))
                    }
                    .foregroundStyle(Theme.highlightClip)
                }
            }
            .font(.system(size: 10.5, weight: .regular))
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var separator: some View {
        Text("·")
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textTertiary)
    }
}
