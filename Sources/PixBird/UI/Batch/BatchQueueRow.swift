import AppKit
import SwiftUI

/// One row in the batch queue: thumb, filename/metadata, status chip and hover remove.
///
/// Failed rows keep the error visible (one line, full text in the tooltip); finished rows
/// show the exported filename so the run is auditable at a glance.
struct BatchQueueRow: View {
    let item: BatchModel.Item
    let isRunning: Bool
    let onRemove: () -> Void
    let onReveal: () -> Void

    @State private var isHovering = false

    private var rowBackground: Color {
        isHovering ? Color.white.opacity(0.035) : .clear
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            textColumn
            Spacer(minLength: 8)
            BatchStatusChip(status: item.status)
                .opacity(item.status == .waiting ? 0.9 : 1)
            removeButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(height: 68)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
        .contextMenu { contextMenu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.filename)
        .accessibilityValue(item.status.label)
    }

    // MARK: Thumbnail

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.panelRaised)

            if let image = item.thumbnail {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: item.status == .failed ? "exclamationmark.triangle" : "photo")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(width: 76, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    item.status == .failed ? Color(hex: 0xE0704F).opacity(0.45) : Theme.hairline,
                    lineWidth: 1
                )
        )
        .overlay(alignment: .topLeading) {
            if item.isRAW {
                Text("RAW")
                    .font(.system(size: 7, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(Theme.accentInk)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Theme.accent.opacity(0.94), in: Capsule())
                    .padding(4)
            }
        }
    }

    // MARK: Text

    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Text(item.filename)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.status == .processing {
                    Text(L.t("batch.status.editing"))
                        .font(.system(size: 7.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
            }
            metadataLine
            detailLine
        }
    }

    private var metadataLine: some View {
        HStack(spacing: 6) {
            if !item.dimensionsLabel.isEmpty {
                Text(item.dimensionsLabel)
                dot
            }
            if !item.sizeLabel.isEmpty {
                Text(item.sizeLabel)
                dot
            }
            Text(fileTypeLabel)
            if item.status == .failed, let error = item.errorMessage {
                dot
                Text(error)
                    .foregroundStyle(Color(hex: 0xE0704F))
                    .lineLimit(1)
                    .help(error)
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(Theme.textTertiary)
    }

    private var fileTypeLabel: String {
        if item.isRAW { return "RAW" }
        let ext = item.url.pathExtension.uppercased()
        return ext.isEmpty ? L.t("batch.row.imageType") : ext
    }

    private var dot: some View {
        Text("·").foregroundStyle(Theme.textTertiary.opacity(0.6))
    }

    @ViewBuilder
    private var detailLine: some View {
        if item.status == .done, let output = item.outputURL {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 8, weight: .semibold))
                Text(output.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.accent.opacity(0.78))
            .help(output.path)
        } else if item.status == .failed {
            EmptyView()
        } else {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .font(.system(size: 8, weight: .regular))
                Text(item.folderLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.textTertiary.opacity(0.8))
            .help(item.url.path)
        }
    }

    // MARK: Remove

    @ViewBuilder
    private var removeButton: some View {
        if !isRunning {
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isHovering ? Theme.textSecondary : Theme.textTertiary)
                    .frame(width: 20, height: 20)
                    .background(
                        Circle().fill(isHovering ? Color.white.opacity(0.08) : .clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L.t("batch.row.remove.tooltip"))
            .accessibilityLabel(L.f("batch.row.remove.a11y", item.filename))
            .opacity(isHovering ? 1 : 0.001)
            .animation(.easeOut(duration: 0.12), value: isHovering)
        }
    }

    // MARK: Context menu

    @ViewBuilder
    private var contextMenu: some View {
        if item.outputURL != nil {
            Button(L.t("batch.row.context.showExported"), action: onReveal)
        }
        Button(L.t("batch.row.context.showOriginal")) {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
        if !isRunning {
            Divider()
            Button(L.t("batch.row.context.remove"), action: onRemove)
        }
    }
}
