import SwiftUI

/// 60 pt custom title bar. Traffic lights live in the first 78 pt (the window uses
/// `.hiddenTitleBar`), so everything starts after that inset.
struct TopBar: View {
    @EnvironmentObject private var state: AppState
    @State private var showExportSheet = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                HStack(spacing: 0) {
                    brand
                    Color.clear.frame(width: 16)
                    VLine().frame(height: 18)
                    Color.clear.frame(width: 16)
                    documentInfo(maxWidth: documentInfoMaxWidth(for: geo.size.width))
                    Spacer(minLength: 16)
                    trailingControls
                }
                .padding(.leading, Theme.Layout.leftInset)
                .padding(.trailing, 14)

                CompareControl()
                    .zIndex(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: Theme.Layout.topBarHeight)
        .background(Theme.window)
        .overlay(alignment: .bottom) { HLine() }
        .sheet(isPresented: $showExportSheet) {
            ExportSheet(isPresented: $showExportSheet)
                .environmentObject(state)
        }
    }

    // MARK: Brand

    private var brand: some View {
        HStack(spacing: 9) {
            PBIconButton(
                "square.grid.2x2",
                size: 26,
                tooltip: L.t("editor.topbar.library.tooltip")
            ) {
                state.showHome()
            }

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.accentSoft)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.accentHairline, lineWidth: 1)
                Image(systemName: "bird.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 26, height: 26)

            Text("PixBird")
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(0.2)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    // MARK: Document info

    private func documentInfoMaxWidth(for width: CGFloat) -> CGFloat {
        // Keep the left cluster clear of the centred compare control.
        max(150, width / 2 - 303)
    }

    @ViewBuilder
    private func documentInfo(maxWidth: CGFloat) -> some View {
        if let document = state.document {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(document.info.filename)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    PBChip(
                        document.info.isRAW ? "RAW" : "RGB",
                        foreground: document.info.isRAW ? Theme.accent : Theme.textSecondary,
                        background: document.info.isRAW ? Theme.accentSoft : Color.white.opacity(0.06),
                        border: document.info.isRAW ? Theme.accentHairline : .clear
                    )
                }
                Text(summaryLine(document.info))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t("editor.topbar.noPhoto"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(L.t("editor.topbar.dropHint"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
        }
    }

    private func summaryLine(_ info: PhotoInfo) -> String {
        let capture = info.captureSummary
        if !capture.isEmpty {
            return "\(capture) · \(info.dimensionsLabel)"
        }
        let megapixels = Double(info.pixelWidth * info.pixelHeight) / 1_000_000
        let mp = String(format: "%.1f MP", megapixels)
        let size = info.fileSizeLabel
        return size.isEmpty
            ? "\(info.dimensionsLabel) · \(mp) · sRGB"
            : "\(info.dimensionsLabel) · \(mp) · \(size)"
    }

    // MARK: Trailing controls

    private var trailingControls: some View {
        HStack(spacing: 8) {
            PBIconButton(
                "chart.bar.fill",
                isActive: state.showHistogram,
                tooltip: L.t("editor.topbar.histogram.tooltip")
            ) {
                state.showHistogram.toggle()
            }
            VLine().frame(height: 18).opacity(0.9)
            PBButton(L.t("editor.open"), systemImage: "folder", kind: .quiet, tooltip: L.t("editor.open.tooltip")) {
                state.presentOpenPanel()
            }
            PBButton(
                L.t("editor.export"),
                systemImage: "square.and.arrow.up",
                kind: .primary,
                isEnabled: state.hasDocument,
                tooltip: L.t("editor.export.tooltip")
            ) {
                showExportSheet = true
            }
        }
    }
}

// MARK: - Compare control

struct CompareControl: View {
    @EnvironmentObject private var state: AppState
    private let modes: [CompareMode] = [.before, .split, .after]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(modes) { mode in
                HoverButton(
                    isEnabled: state.hasDocument,
                    action: { state.compareMode = mode }
                ) { hover in
                    HStack(spacing: 4) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(localizedLabel(for: mode))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(foreground(mode, hover: hover))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(background(mode, hover: hover))
                    )
                    .contentShape(Rectangle())
                }
                .help(helpText(for: mode))
                .accessibilityLabel(L.f("editor.compare.a11yView", localizedLabel(for: mode)))
                .accessibilityValue(state.compareMode == mode ? L.t("editor.selected") : "")
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .opacity(state.hasDocument ? 1 : 0.35)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.t("editor.compare.a11yTitle"))
    }

    private func localizedLabel(for mode: CompareMode) -> String {
        switch mode {
        case .before: return L.t("editor.compare.before")
        case .split: return L.t("editor.compare.split")
        case .after: return L.t("editor.compare.after")
        }
    }

    private func helpText(for mode: CompareMode) -> String {
        switch mode {
        case .before: return L.t("editor.compare.before.tooltip")
        case .split: return L.t("editor.compare.split.tooltip")
        case .after: return L.t("editor.compare.after.tooltip")
        }
    }

    private func foreground(_ mode: CompareMode, hover: Bool) -> Color {
        if state.compareMode == mode { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(_ mode: CompareMode, hover: Bool) -> Color {
        if state.compareMode == mode { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : Color.clear
    }
}
