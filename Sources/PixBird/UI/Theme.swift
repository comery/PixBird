import AppKit
import SwiftUI

// MARK: - Colour

extension Color {
    /// `Color(hex: 0xE3A64C)` — sRGB from a 24-bit literal.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }
}

/// The single source of truth for PixBird's visual language.
/// Dark neutral chrome, one warm amber accent, hairline separators, no heavy shadows.
enum Theme {
    // Surfaces
    static let window = Color(hex: 0x0D0E10)
    static let panel = Color(hex: 0x17191D)
    static let panelRaised = Color(hex: 0x1F2228)
    static let canvas = Color.black
    static let plot = Color(hex: 0x0A0B0D)

    // Lines & text
    static let hairline = Color.white.opacity(0.07)
    static let hairlineStrong = Color.white.opacity(0.13)
    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.56)
    static let textTertiary = Color.white.opacity(0.35)

    // The one accent
    static let accent = Color(hex: 0xE3A64C)
    static let accentBright = Color(hex: 0xF3BE6E)
    static let accentInk = Color(hex: 0x191307)
    static let accentSoft = Color(hex: 0xE3A64C, opacity: 0.15)
    static let accentHairline = Color(hex: 0xE3A64C, opacity: 0.45)

    // Semantic
    static let shadowClip = Color(hex: 0x5B8DEF)
    static let highlightClip = Color(hex: 0xE0644F)

    enum Layout {
        static let topBarHeight: CGFloat = 60
        static let railWidth: CGFloat = 328
        static let railPadding: CGFloat = 14
        static let leftInset: CGFloat = 78
        static let buttonHeight: CGFloat = 30
        static let controlRadius: CGFloat = 8
        static let cardRadius: CGFloat = 10
    }
}

extension Font {
    static let pbSectionLabel = Font.system(size: 9.5, weight: .semibold)
    static let pbLabel = Font.system(size: 11.5, weight: .regular)
    static let pbValue = Font.system(size: 10.5, weight: .medium).monospacedDigit()
    static let pbBody = Font.system(size: 12, weight: .regular)
    static let pbTitle = Font.system(size: 13, weight: .semibold)
    static let pbCaption = Font.system(size: 10, weight: .regular)
    static let pbMonoSmall = Font.system(size: 9.5, weight: .medium).monospacedDigit()
}

// MARK: - Hairlines

struct HLine: View {
    var color: Color = Theme.hairline
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}

struct VLine: View {
    var color: Color = Theme.hairline
    var body: some View { Rectangle().fill(color).frame(width: 1) }
}

// MARK: - Hover button

/// Plain button that exposes its hover state to the label, so every control in the app
/// can style itself without an extra observable object.
struct HoverButton<Label: View>: View {
    private let action: () -> Void
    private let isEnabled: Bool
    private let cursor: NSCursor
    private let label: (Bool) -> Label
    @State private var isHovering = false

    init(
        isEnabled: Bool = true,
        cursor: NSCursor = .pointingHand,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping (Bool) -> Label
    ) {
        self.isEnabled = isEnabled
        self.cursor = cursor
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) {
            label(isHovering && isEnabled)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { inside in
            isHovering = inside
            if isEnabled {
                (inside ? cursor : NSCursor.arrow).set()
            }
        }
    }
}

// MARK: - Buttons

enum PBButtonKind {
    case primary
    case secondary
    case quiet
}

struct PBButton: View {
    let title: String
    var systemImage: String?
    var kind: PBButtonKind = .secondary
    var isEnabled: Bool = true
    var tooltip: String?
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        kind: PBButtonKind = .secondary,
        isEnabled: Bool = true,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.kind = kind
        self.isEnabled = isEnabled
        self.tooltip = tooltip
        self.action = action
    }

    var body: some View {
        HoverButton(isEnabled: isEnabled, action: action) { hover in
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(foreground(hover))
            .padding(.horizontal, 11)
            .frame(height: Theme.Layout.buttonHeight)
            .background(
                RoundedRectangle(cornerRadius: Theme.Layout.controlRadius, style: .continuous)
                    .fill(background(hover))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Layout.controlRadius, style: .continuous)
                    .strokeBorder(border(hover), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help(tooltip ?? "")
        .accessibilityLabel(title)
    }

    private func foreground(_ hover: Bool) -> Color {
        guard isEnabled else { return Theme.textTertiary }
        switch kind {
        case .primary:
            return Theme.accentInk
        case .secondary:
            return hover ? Theme.textPrimary : Theme.textSecondary
        case .quiet:
            return hover ? Theme.textPrimary : Theme.textSecondary
        }
    }

    private func background(_ hover: Bool) -> Color {
        guard isEnabled else { return Color.white.opacity(0.04) }
        switch kind {
        case .primary:
            return hover ? Theme.accentBright : Theme.accent
        case .secondary:
            return hover ? Color.white.opacity(0.10) : Color.white.opacity(0.055)
        case .quiet:
            return hover ? Color.white.opacity(0.07) : Color.clear
        }
    }

    private func border(_ hover: Bool) -> Color {
        guard isEnabled else { return Theme.hairline }
        switch kind {
        case .primary:
            return .clear
        case .secondary:
            return hover ? Theme.hairlineStrong : Theme.hairline
        case .quiet:
            return .clear
        }
    }
}

struct PBIconButton: View {
    let systemImage: String
    var isActive: Bool = false
    var isEnabled: Bool = true
    var size: CGFloat = 30
    var tooltip: String?
    let action: () -> Void

    init(
        _ systemImage: String,
        isActive: Bool = false,
        isEnabled: Bool = true,
        size: CGFloat = 30,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.isActive = isActive
        self.isEnabled = isEnabled
        self.size = size
        self.tooltip = tooltip
        self.action = action
    }

    var body: some View {
        HoverButton(isEnabled: isEnabled, action: action) { hover in
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconColor(hover))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(background(hover))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isActive ? Theme.accentHairline : .clear, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.35)
                .contentShape(Rectangle())
        }
        .help(tooltip ?? "")
        .accessibilityLabel(tooltip ?? systemImage)
    }

    private func iconColor(_ hover: Bool) -> Color {
        if isActive { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(_ hover: Bool) -> Color {
        if isActive { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : Color.clear
    }
}

// MARK: - Chip

struct PBChip: View {
    let text: String
    var foreground: Color = Theme.textSecondary
    var background: Color = Color.white.opacity(0.06)
    var border: Color = .clear

    init(_ text: String,
         foreground: Color = Theme.textSecondary,
         background: Color = Color.white.opacity(0.06),
         border: Color = .clear) {
        self.text = text
        self.foreground = foreground
        self.background = background
        self.border = border
    }

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(foreground)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
    }
}

// MARK: - Toggle

struct PBToggle: View {
    @Binding var isOn: Bool
    var tint: Color = Theme.accent

    var body: some View {
        HoverButton(action: toggle) { hover in
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn
                          ? tint.opacity(hover ? 1.0 : 0.88)
                          : Color.white.opacity(hover ? 0.15 : 0.10))
                Circle()
                    .fill(isOn ? Color.white.opacity(0.98) : Color.white.opacity(0.68))
                    .frame(width: 13, height: 13)
                    .padding(2)
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
            }
            .frame(width: 30, height: 17)
            .overlay(
                Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.16), value: isOn)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(L.t("common.toggle"))
        .accessibilityValue(isOn ? L.t("common.on") : L.t("common.off"))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.16)) { isOn.toggle() }
    }
}

// MARK: - Rail section

/// Collapsible adjustment group: small caps title, rotating chevron, optional control on the right.
struct RailSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    private let accessory: AnyView?
    private let content: Content

    init(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.accessory = nil
        self.content = content()
    }

    init<Accessory: View>(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.accessory = AnyView(accessory())
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isExpanded {
                content
                    .padding(.bottom, 10)
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HoverButton(action: toggle) { hover in
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.15), value: isExpanded)
                    Text(title.uppercased())
                        .font(.pbSectionLabel)
                        .tracking(1.25)
                        .foregroundStyle(hover ? Theme.textSecondary : Theme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            Spacer(minLength: 8)
            if let accessory {
                accessory
            }
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .frame(height: 32)
    }

    private func toggle() {
        withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
    }
}

// MARK: - Section header (standalone, e.g. PRESETS / HISTOGRAM in the rail)

struct RailHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.pbSectionLabel)
                .tracking(1.3)
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 6)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .frame(height: 30)
    }
}
