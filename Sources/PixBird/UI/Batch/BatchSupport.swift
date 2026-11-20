import SwiftUI

// MARK: - Status presentation

extension BatchModel.Status {
    /// Colour used by the queue chips and the completion footer.
    var batchTint: Color {
        switch self {
        case .waiting: return Theme.textSecondary
        case .processing: return Theme.accent
        case .done: return Color(hex: 0x63C08A)
        case .failed: return Color(hex: 0xE0704F)
        }
    }
}

/// Small capsule that communicates one queue item's state without shouting.
struct BatchStatusChip: View {
    let status: BatchModel.Status

    var body: some View {
        let tint = status.batchTint
        HStack(spacing: 5) {
            if status == .processing {
                BatchSpinner(tint: tint)
            } else {
                Circle()
                    .fill(tint)
                    .frame(width: 4.5, height: 4.5)
            }
            Text(status.label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.6)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.13)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 1))
        .fixedSize()
    }
}

/// Tiny arc spinner used while a file is being rendered. Cheaper and more on-brand than
/// a stock indeterminate `ProgressView`.
struct BatchSpinner: View {
    var tint: Color = Theme.accent
    var size: CGFloat = 9

    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0.14, to: 0.86)
            .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(isSpinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                    isSpinning = true
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Segmented control

struct BatchSegmentOption: Identifiable, Equatable {
    let id: String
    let title: String
    var tooltip: String?
}

/// Custom segmented control: same visual language as the editor's compare control,
/// so the batch rail never falls back to stock AppKit blue.
struct BatchSegmentedControl: View {
    let options: [BatchSegmentOption]
    @Binding var selection: String
    var isEnabled: Bool = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .opacity(isEnabled ? 1 : 0.55)
        .allowsHitTesting(isEnabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.t("batch.segment.a11y"))
    }

    private func segment(_ option: BatchSegmentOption) -> some View {
        let isSelected = selection == option.id
        return HoverButton(isEnabled: isEnabled, action: { selection = option.id }) { hover in
            Text(option.title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(textColor(isSelected: isSelected, hover: hover))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(background(isSelected: isSelected, hover: hover))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Theme.accentHairline : .clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .help(option.tooltip ?? option.title)
        .accessibilityLabel(option.title)
        .accessibilityValue(isSelected ? L.t("batch.a11y.selected") : "")
    }

    private func textColor(isSelected: Bool, hover: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(isSelected: Bool, hover: Bool) -> Color {
        if isSelected { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.07) : .clear
    }
}

// MARK: - Full-width rail action

/// Full-width secondary action for the settings rail (Choose Folder, Clear Queue, …).
struct BatchRailButton: View {
    let title: String
    var systemImage: String?
    var isEnabled: Bool = true
    var destructive: Bool = false
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        isEnabled: Bool = true,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isEnabled = isEnabled
        self.destructive = destructive
        self.action = action
    }

    var body: some View {
        HoverButton(isEnabled: isEnabled, action: action) { hover in
            HStack(spacing: 7) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(foreground(hover: hover))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: Theme.Layout.buttonHeight, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Layout.controlRadius, style: .continuous)
                    .fill(background(hover: hover))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Layout.controlRadius, style: .continuous)
                    .strokeBorder(isEnabled ? (hover ? Theme.hairlineStrong : Theme.hairline) : Theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help(title)
        .accessibilityLabel(title)
    }

    private func foreground(hover: Bool) -> Color {
        guard isEnabled else { return Theme.textTertiary }
        if destructive && hover { return Color(hex: 0xE0704F) }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(hover: Bool) -> Color {
        guard isEnabled else { return Color.white.opacity(0.025) }
        return hover ? Color.white.opacity(0.09) : Color.white.opacity(0.05)
    }
}

// MARK: - Formatting helpers

enum BatchMetrics {
    static func countLabel(_ count: Int) -> String {
        switch count {
        case 0: return L.t("batch.count.zero")
        case 1: return L.t("batch.count.one")
        default: return L.f("batch.count.other", count)
        }
    }

    static func sizeLabel(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        // File sizes are technical units (MB/GB); the system formatter is intentionally
        // left locale-driven rather than language-driven so English stays byte-identical.
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func totalBytes(_ items: [BatchModel.Item]) -> Int64 {
        items.reduce(0) { $0 + $1.byteSize }
    }

    static func megapixelsLabel(_ items: [BatchModel.Item]) -> String? {
        let pixels = items.reduce(0.0) { partial, item in
            guard item.pixelWidth > 0, item.pixelHeight > 0 else { return partial }
            return partial + Double(item.pixelWidth) * Double(item.pixelHeight)
        }
        guard pixels > 0 else { return nil }
        return String(format: "%.1f MP", pixels / 1_000_000)
    }

    static func qualityLabel(_ value: Double) -> String {
        percentLabel(value)
    }

    static func percentLabel(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
