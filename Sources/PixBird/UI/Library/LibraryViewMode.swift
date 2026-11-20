import SwiftUI

/// Finder-like library presentation styles.
enum LibraryViewMode: String, CaseIterable, Identifiable {
    case icons
    case list
    case columns
    case gallery

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .icons: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .columns: return "rectangle.split.3x1"
        case .gallery: return "photo.on.rectangle"
        }
    }

    var labelKey: String { "library.view.\(rawValue)" }
    var tooltipKey: String { "library.view.\(rawValue).tooltip" }
}

/// Four-segment icon control in the library header, mirroring Finder's view switcher.
struct LibraryViewModeControl: View {
    @Binding var selection: LibraryViewMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LibraryViewMode.allCases) { mode in
                HoverButton(action: { selection = mode }) { hover in
                    Image(systemName: mode.symbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(foreground(mode, hover: hover))
                        .frame(width: 30, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(background(mode, hover: hover))
                        )
                        .contentShape(Rectangle())
                }
                .help(L.t(mode.tooltipKey))
                .accessibilityLabel(L.t(mode.labelKey))
                .accessibilityValue(selection == mode ? L.t("editor.selected") : "")
                .accessibilityAddTraits(selection == mode ? [.isSelected] : [])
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
        .accessibilityLabel(L.t("library.view.a11y"))
    }

    private func foreground(_ mode: LibraryViewMode, hover: Bool) -> Color {
        if selection == mode { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(_ mode: LibraryViewMode, hover: Bool) -> Color {
        if selection == mode { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : .clear
    }
}
