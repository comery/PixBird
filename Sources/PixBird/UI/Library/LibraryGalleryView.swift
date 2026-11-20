import AppKit
import SwiftUI

/// Finder-like gallery: a large preview plus a horizontal filmstrip of every recent photo.
struct LibraryGalleryView: View {
    let groups: [RecentGroup]
    let onOpen: (RecentEntry) -> Void

    @EnvironmentObject private var state: AppState
    @State private var selectedEntryID: String?

    private var entries: [RecentEntry] { groups.flatMap(\.entries) }

    private var selectedEntry: RecentEntry? {
        entries.first { $0.id == selectedEntryID } ?? entries.first
    }

    var body: some View {
        VStack(spacing: 0) {
            preview
            filmstrip
        }
        .onAppear { ensureSelection() }
        .onChange(of: groups) { _, _ in ensureSelection() }
    }

    private var preview: some View {
        ZStack {
            Theme.canvas
            if let entry = selectedEntry {
                VStack(spacing: 0) {
                    Spacer(minLength: 18)
                    ZStack {
                        if let image = state.thumbnail(for: entry) {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .padding(18)
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: entry.isRAW ? "camera.aperture" : "photo")
                                    .font(.system(size: 38))
                                Text(entry.isRAW ? "RAW" : "RGB")
                                    .font(.pbMonoSmall)
                            }
                            .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.filename)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(entry.dimensionsLabel).font(.pbMonoSmall)
                                if entry.isRAW { PBChip("RAW", foreground: Theme.accent, background: Theme.accentSoft, border: Theme.accentHairline) }
                                if entry.isEdited { PBChip(L.t("library.badge.exported"), foreground: Theme.accentInk, background: Theme.accent, border: .clear) }
                            }
                            .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        PBButton(L.t("library.gallery.open"), systemImage: "arrow.up.forward.square", kind: .secondary) {
                            onOpen(entry)
                        }
                        .disabled(!entry.exists)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Theme.window.opacity(0.85))
                }
            } else {
                Text(L.t("library.gallery.empty"))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var filmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(entries) { entry in
                    Button {
                        selectedEntryID = entry.id
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Theme.panelRaised)
                            if let image = state.thumbnail(for: entry) {
                                Image(decorative: image, scale: 1)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFill()
                            } else {
                                Image(systemName: entry.isRAW ? "camera.aperture" : "photo")
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                        .frame(width: 108, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(entry.id == selectedEntry?.id ? Theme.accent : Theme.hairline,
                                              lineWidth: entry.id == selectedEntry?.id ? 2 : 1)
                        )
                        .opacity(entry.exists ? 1 : 0.45)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(entry.filename)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(Theme.window)
        .overlay(alignment: .top) { HLine() }
        .frame(height: 98)
    }

    private func ensureSelection() {
        if selectedEntryID == nil || entries.first(where: { $0.id == selectedEntryID }) == nil {
            selectedEntryID = entries.first?.id
        }
    }
}
