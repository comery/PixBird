import AppKit
import SwiftUI

/// Finder-like list view: date groups with compact rows and sortable-looking columns.
struct LibraryListView: View {
    let groups: [RecentGroup]
    let onOpen: (RecentEntry) -> Void

    var body: some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        LibraryListRow(entry: entry, onOpen: onOpen)
                    }
                } header: {
                    DateGroupHeader(title: group.title, count: group.entries.count)
                        .padding(.horizontal, 4)
                        .padding(.top, 10)
                        .padding(.bottom, 6)
                        .background(Theme.window)
                }
            }
        }
    }
}

private struct LibraryListRow: View {
    let entry: RecentEntry
    let onOpen: (RecentEntry) -> Void

    @EnvironmentObject private var state: AppState
    @State private var isHovering = false

    var body: some View {
        Button { onOpen(entry) } label: {
            HStack(spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(entry.filename)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(entry.exists ? Theme.textPrimary : Theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        PBChip(entry.isRAW ? "RAW" : "RGB",
                               foreground: entry.isRAW ? Theme.accent : Theme.textSecondary,
                               background: entry.isRAW ? Theme.accentSoft : Color.white.opacity(0.05),
                               border: entry.isRAW ? Theme.accentHairline : .clear)
                        if entry.isEdited {
                            PBChip(L.t("library.badge.exported"), foreground: Theme.accentInk,
                                   background: Theme.accent, border: .clear)
                        }
                    }
                    Text(entry.folderLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(entry.dimensionsLabel)
                    .font(.pbMonoSmall)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 110, alignment: .leading)
                Text(entry.activityDate.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 150, alignment: .leading)

                if entry.exists {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary.opacity(0.7))
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.highlightClip)
                        .help(L.t("library.badge.missing"))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Color.white.opacity(0.055) : .clear)
                .padding(.horizontal, 2)
        )
        .onHover { inside in
            isHovering = inside
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help(entry.filename)
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Theme.panelRaised)
            if let image = state.thumbnail(for: entry) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Image(systemName: entry.isRAW ? "camera.aperture" : "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(width: 58, height: 39)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .opacity(entry.exists ? 1 : 0.45)
    }
}
