import SwiftUI

/// Experimental "RAW Bayer AI" switch, shown only for RAW files in AI mode.
/// Off = the normal CIRAWFilter + sRGB neural path; On = LibRaw decode + Bayer-domain model.
struct RawBayerRow: View {
    @Binding var isOn: Bool
    let isAvailable: Bool

    var body: some View {
        HoverButton(isEnabled: isAvailable, action: { isOn.toggle() }) { hover in
            HStack(spacing: 8) {
                Text(L.t("editor.denoise.rawBayer"))
                    .font(.pbLabel)
                    .foregroundStyle(labelColor(hover))
                    .lineLimit(1)
                Spacer(minLength: 8)
                switchVisual(hover: hover)
            }
            .padding(.horizontal, Theme.Layout.railPadding)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .opacity(isAvailable ? 1 : 0.42)
        .help(isAvailable
            ? L.t("editor.denoise.rawBayer.tooltip")
            : L.t("editor.denoise.rawBayer.unavailable.tooltip"))
        .accessibilityLabel(L.t("editor.denoise.rawBayer"))
        .accessibilityValue(isOn ? L.t("common.on") : L.t("common.off"))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func labelColor(_ hover: Bool) -> Color {
        guard isAvailable else { return Theme.textSecondary }
        return isOn || hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func switchVisual(hover: Bool) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? Theme.accent.opacity(hover ? 1.0 : 0.88)
                           : Color.white.opacity(hover ? 0.15 : 0.10))
            Circle()
                .fill(isOn ? Color.white.opacity(0.98) : Color.white.opacity(0.68))
                .frame(width: 13, height: 13)
                .padding(2)
                .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
        }
        .frame(width: 30, height: 17)
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
    }
}
