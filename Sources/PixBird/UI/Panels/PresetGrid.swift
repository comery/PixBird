import SwiftUI

/// Eight equal tiles: the seven built-in looks plus a reset tile.
struct PresetGrid: View {
    @EnvironmentObject private var state: AppState

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Preset.builtIn) { preset in
                PresetCard(
                    preset: preset,
                    isSelected: state.selectedPresetID == preset.id
                ) {
                    state.applyPreset(preset)
                }
            }
            ResetTile(isEnabled: !state.adjustments.isNeutral) {
                state.resetAdjustments()
            }
        }
    }
}

private struct PresetCard: View {
    let preset: Preset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        HoverButton(action: action) { hover in
            VStack(spacing: 5) {
                Image(systemName: preset.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(iconColor(hover))
                Text(preset.localizedName)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(textColor(hover))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(background(hover))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(border(hover), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help("\(preset.localizedName) — \(preset.localizedSummary)")
        .accessibilityLabel(preset.localizedName)
        .accessibilityValue(isSelected ? L.t("editor.selected") : "")
    }

    private func iconColor(_ hover: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func textColor(_ hover: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(_ hover: Bool) -> Color {
        if isSelected { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.075) : Color.white.opacity(0.035)
    }

    private func border(_ hover: Bool) -> Color {
        if isSelected { return Theme.accentHairline }
        return hover ? Theme.hairlineStrong : Theme.hairline
    }
}

private struct ResetTile: View {
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        HoverButton(isEnabled: isEnabled, action: action) { hover in
            VStack(spacing: 5) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hover ? Theme.textPrimary : Theme.textTertiary)
                Text(L.t("editor.preset.reset"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(hover ? Theme.textSecondary : Theme.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hover ? Color.white.opacity(0.06) : Color.white.opacity(0.02))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        Theme.hairline,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .help(L.t("editor.preset.reset.tooltip"))
        .accessibilityLabel(L.t("editor.preset.reset.a11y"))
    }
}
