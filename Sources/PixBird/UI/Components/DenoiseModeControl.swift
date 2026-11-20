import SwiftUI

// MARK: - Off / Fast / AI selector

/// The three user-facing denoise states. `Off` maps to `denoiseEnabled = false`; `Fast` and
/// `AI` map to `DenoiseMode.fast` / `.neural` with denoise enabled.
enum DenoiseSelection: String, CaseIterable, Identifiable {
    case off
    case fast
    case ai

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .off: return "editor.denoise.mode.off"
        case .fast: return "editor.denoise.mode.fast"
        case .ai: return "editor.denoise.mode.ai"
        }
    }
}

/// Compact segmented control for the Denoise section. The AI segment is disabled (with an
/// explanatory tooltip) when the neural model is not available on this build/machine.
struct DenoiseModeControl: View {
    let selection: DenoiseSelection
    let isNeuralAvailable: Bool
    let onSelect: (DenoiseSelection) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DenoiseSelection.allCases) { option in
                segment(option)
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.t("editor.denoise.mode.a11y"))
    }

    private func segment(_ option: DenoiseSelection) -> some View {
        let isSelected = selection == option
        let isEnabled = option != .ai || isNeuralAvailable

        return HoverButton(isEnabled: isEnabled, action: { onSelect(option) }) { hover in
            HStack(spacing: 3) {
                if option == .ai {
                    Image(systemName: "sparkles")
                        .font(.system(size: 8, weight: .semibold))
                }
                Text(L.t(option.titleKey))
                    .font(.system(size: 10.5, weight: option == .ai ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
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
        .help(helpText(for: option))
        .accessibilityLabel(L.t(option.titleKey))
        .accessibilityValue(isSelected ? L.t("editor.selected") : "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .opacity(isEnabled ? 1 : 0.38)
    }

    private func foreground(hover: Bool, isSelected: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(hover: Bool, isSelected: Bool) -> Color {
        if isSelected { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : Color.clear
    }

    private func helpText(for option: DenoiseSelection) -> String {
        switch option {
        case .off:
            return L.t("editor.denoise.mode.off.tooltip")
        case .fast:
            return L.t("editor.denoise.mode.fast.tooltip")
        case .ai:
            return isNeuralAvailable
                ? L.t("editor.denoise.ai.tooltip")
                : L.t("editor.denoise.ai.unavailable.tooltip")
        }
    }
}

// MARK: - AI badge

/// Small amber "AI" badge shown in the Denoise header while the neural engine is selected.
struct AIDenoiseBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "sparkles")
                .font(.system(size: 7.5, weight: .semibold))
            Text(L.t("editor.denoise.ai.badge"))
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.6)
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(Capsule().fill(Theme.accentSoft))
        .overlay(Capsule().strokeBorder(Theme.accentHairline, lineWidth: 1))
        .help(L.t("editor.denoise.ai.tooltip"))
        .accessibilityLabel(L.t("editor.denoise.ai.badge"))
    }
}
