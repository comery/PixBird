import SwiftUI

/// Export sheet: format, quality (lossy formats only), output summary, then the system save panel.
struct ExportSheet: View {
    @EnvironmentObject private var state: AppState
    @Binding var isPresented: Bool

    @State private var isStartingExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HLine()
            VStack(alignment: .leading, spacing: 18) {
                formatSection
                if state.exportFormat.supportsQuality {
                    qualitySection
                }
                summaryCard
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 18)
        }
        .frame(width: 440)
        .background(Theme.panel)
        .presentationBackground(Theme.panel)
        .interactiveDismissDisabled(state.isExporting)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.accentSoft)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.accentHairline, lineWidth: 1)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(L.t("editor.export.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(state.document?.info.filename ?? L.t("editor.export.noPhoto"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            PBIconButton("xmark", size: 24, tooltip: L.t("editor.export.close")) {
                isPresented = false
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    // MARK: Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("editor.export.format"))
                .font(.pbSectionLabel)
                .tracking(1.3)
                .foregroundStyle(Theme.textTertiary)

            HStack(spacing: 6) {
                ForEach(ExportFormat.allCases) { format in
                    formatButton(format)
                }
            }
        }
    }

    private func formatButton(_ format: ExportFormat) -> some View {
        let isSelected = state.exportFormat == format
        return HoverButton(action: { state.exportFormat = format }) { hover in
            VStack(spacing: 2) {
                Text(format.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.accent : (hover ? Theme.textPrimary : Theme.textSecondary))
                Text(".\(format.fileExtension)")
                    .font(.system(size: 8.5, weight: .regular))
                    .foregroundStyle(isSelected ? Theme.accent.opacity(0.65) : Theme.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Theme.accentSoft : (hover ? Color.white.opacity(0.06) : Color.white.opacity(0.03)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accentHairline : Theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help(L.f("editor.export.formatAs", format.displayName))
        .accessibilityLabel(format.displayName)
        .accessibilityValue(isSelected ? L.t("editor.selected") : "")
    }

    // MARK: Quality

    private var qualitySection: some View {
        PBSliderRow(
            title: L.t("editor.export.quality"),
            range: 0...1,
            neutralValue: 0.92,
            step: 0.01,
            horizontalPadding: 0,
            format: { "\(Int(($0 * 100).rounded()))%" },
            value: Binding(
                get: { state.exportQuality },
                set: { state.exportQuality = min(max($0, 0), 1) }
            )
        )
        .help(L.t("editor.export.quality.tooltip"))
    }

    // MARK: Summary

    private var summaryCard: some View {
        VStack(spacing: 7) {
            summaryRow(L.t("editor.info.dimensions"), dimensionsLabel)
            summaryRow(L.t("editor.export.colourSpace"), "sRGB")
            summaryRow(L.t("editor.export.fileType"), fileTypeLabel)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.028))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private var dimensionsLabel: String {
        guard let info = state.document?.info else { return "—" }
        let megapixels = Double(info.pixelWidth * info.pixelHeight) / 1_000_000
        return "\(info.dimensionsLabel) px · \(String(format: "%.1f", megapixels)) MP"
    }

    private var fileTypeLabel: String {
        "\(state.exportFormat.displayName) · .\(state.exportFormat.fileExtension)"
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            PBButton(L.t("editor.export.cancel"), kind: .secondary, isEnabled: !state.isExporting) {
                isPresented = false
            }
            PBButton(
                state.isExporting ? L.t("editor.exporting") : L.t("editor.export"),
                systemImage: "square.and.arrow.up",
                kind: .primary,
                isEnabled: state.hasDocument && !state.isExporting && !isStartingExport
            ) {
                startExport()
            }
        }
        .padding(.top, 2)
    }

    private func startExport() {
        isStartingExport = true
        isPresented = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            state.presentExportPanel()
            isStartingExport = false
        }
    }
}
