import SwiftUI

/// Three-option AI quality selector (Standard / Max detail / Pro) shown inside the AI block.
///
/// Each option can be individually disabled while its Core ML model is unavailable, with a
/// tooltip explaining why. The row is labelled so it reads as a quality choice rather than a
/// second mode control.
struct AIQualityControl: View {
    @Binding var selection: NeuralQuality
    let isStandardAvailable: Bool
    let isMaxAvailable: Bool
    let isProAvailable: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(L.t("editor.denoise.ai.quality"))
                .font(.pbLabel)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)

            HStack(spacing: 2) {
                ForEach(NeuralQuality.allCases) { quality in
                    segment(quality)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L.t("editor.denoise.ai.quality"))
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .frame(height: 32)
    }

    private func segment(_ quality: NeuralQuality) -> some View {
        let isSelected = selection == quality
        let isEnabled = isAvailable(quality)

        return HoverButton(isEnabled: isEnabled, action: { selection = quality }) { hover in
            Text(L.t(titleKey(quality)))
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundStyle(foreground(hover: hover, isSelected: isSelected))
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(background(hover: hover, isSelected: isSelected))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Theme.accentHairline : .clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .help(L.t(isEnabled ? tooltipKey(quality) : unavailableTooltipKey(quality)))
        .accessibilityLabel(L.t(titleKey(quality)))
        .accessibilityValue(isSelected ? L.t("editor.selected") : "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .opacity(isEnabled ? 1 : 0.38)
    }

    private func isAvailable(_ quality: NeuralQuality) -> Bool {
        switch quality {
        case .standard: return isStandardAvailable
        case .max: return isMaxAvailable
        case .pro: return isProAvailable
        }
    }

    private func foreground(hover: Bool, isSelected: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(hover: Bool, isSelected: Bool) -> Color {
        if isSelected { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : Color.clear
    }

    private func titleKey(_ quality: NeuralQuality) -> String {
        switch quality {
        case .standard: return "editor.denoise.ai.quality.standard"
        case .max: return "editor.denoise.ai.quality.max"
        case .pro: return "editor.denoise.ai.quality.pro"
        }
    }

    private func tooltipKey(_ quality: NeuralQuality) -> String {
        switch quality {
        case .standard: return "editor.denoise.ai.quality.standard.tooltip"
        case .max: return "editor.denoise.ai.quality.max.tooltip"
        case .pro: return "editor.denoise.ai.quality.pro.tooltip"
        }
    }

    private func unavailableTooltipKey(_ quality: NeuralQuality) -> String {
        switch quality {
        case .standard: return "editor.denoise.ai.unavailable.tooltip"
        case .max: return "editor.denoise.ai.quality.max.unavailable.tooltip"
        case .pro: return "editor.denoise.ai.quality.pro.unavailable.tooltip"
        }
    }
}
