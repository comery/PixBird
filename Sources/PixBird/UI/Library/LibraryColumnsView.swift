import AppKit
import SwiftUI

/// Finder-like column browser: date groups → photos → preview.
struct LibraryColumnsView: View {
    let groups: [RecentGroup]
    let onOpen: (RecentEntry) -> Void

    @State private var selectedGroupID: String?
    @State private var selectedEntryID: String?

    private var selectedGroup: RecentGroup? {
        groups.first { $0.id == selectedGroupID } ?? groups.first
    }

    private var selectedEntry: RecentEntry? {
        if let selectedEntryID, let entry = selectedGroup?.entries.first(where: { $0.id == selectedEntryID }) {
            return entry
        }
        return selectedGroup?.entries.first
    }

    var body: some View {
        HStack(spacing: 0) {
            groupColumn
            VLine()
            entryColumn
            VLine()
            previewColumn
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { ensureSelection() }
        .onChange(of: groups) { _, _ in ensureSelection() }
    }

    private var groupColumn: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(groups) { group in
                    Button {
                        selectedGroupID = group.id
                        selectedEntryID = group.entries.first?.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .font(.system(size: 10))
                                .foregroundStyle(group.id == selectedGroup?.id ? Theme.accent : Theme.textTertiary)
                            Text(group.title)
                                .font(.system(size: 12))
                                .foregroundStyle(group.id == selectedGroup?.id ? Theme.textPrimary : Theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text("\(group.entries.count)")
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(group.id == selectedGroup?.id ? Theme.accentSoft : .clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .frame(width: 190)
        .background(Theme.panel.opacity(0.55))
    }

    private var entryColumn: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(selectedGroup?.entries ?? []) { entry in
                    Button {
                        selectedEntryID = entry.id
                    } label: {
                        HStack(spacing: 8) {
                            Text(entry.filename)
                                .font(.system(size: 11.5))
                                .foregroundStyle(entry.id == selectedEntry?.id ? Theme.textPrimary : Theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            if !entry.exists {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Theme.highlightClip)
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(entry.id == selectedEntry?.id ? Theme.accentSoft : .clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
        .frame(width: 260)
        .background(Theme.panel.opacity(0.35))
    }

    @ViewBuilder
    private var previewColumn: some View {
        if let entry = selectedEntry {
            VStack(spacing: 0) {
                Spacer(minLength: 12)
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.canvas)
                    if let image = state.thumbnail(for: entry) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(10)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: entry.isRAW ? "camera.aperture" : "photo")
                                .font(.system(size: 28))
                            Text(entry.isRAW ? "RAW" : "RGB")
                                .font(.pbMonoSmall)
                        }
                        .foregroundStyle(Theme.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.filename)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 8) {
                        Text(entry.dimensionsLabel).font(.pbMonoSmall)
                        if entry.isRAW { PBChip("RAW", foreground: Theme.accent, background: Theme.accentSoft, border: Theme.accentHairline) }
                        if entry.isEdited { PBChip(L.t("library.badge.exported"), foreground: Theme.accentInk, background: Theme.accent, border: .clear) }
                    }
                    .foregroundStyle(Theme.textSecondary)
                    Text(entry.folderLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 10)

                HStack(spacing: 8) {
                    Spacer()
                    PBButton(L.t("library.list.open"), systemImage: "arrow.up.forward.square", kind: .secondary) {
                        onOpen(entry)
                    }
                    .disabled(!entry.exists)
                }
                .padding(14)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 26))
                Text(L.t("library.columns.select"))
                    .font(.system(size: 11))
            }
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @EnvironmentObject private var state: AppState

    private func ensureSelection() {
        if selectedGroupID == nil || groups.first(where: { $0.id == selectedGroupID }) == nil {
            selectedGroupID = groups.first?.id
            selectedEntryID = groups.first?.entries.first?.id
        }
        if let group = selectedGroup, selectedEntryID == nil || group.entries.first(where: { $0.id == selectedEntryID }) == nil {
            selectedEntryID = group.entries.first?.id
        }
    }
}
