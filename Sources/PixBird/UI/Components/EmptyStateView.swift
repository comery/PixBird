import SwiftUI

/// Full-canvas empty state: a quiet dashed drop zone with the PixBird mark,
/// supported formats and one clear call to action.
struct EmptyStateView: View {
    let isDropTargeted: Bool
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color.white.opacity(0.028), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 420
            )
            dropZone
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }

    private var dropZone: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            birdMark
                .padding(.bottom, 24)

            Text(isDropTargeted ? L.t("editor.canvas.dropToOpen") : L.t("editor.empty.title"))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.bottom, 7)

            Text(L.t("editor.empty.hint"))
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .padding(.bottom, 22)

            openButton
                .padding(.bottom, 22)

            HStack(spacing: 6) {
                ForEach(["JPEG", "HEIC", "TIFF", "PNG", "RAW"], id: \.self) { format in
                    PBChip(
                        format,
                        foreground: format == "RAW" ? Theme.accent.opacity(0.9) : Theme.textTertiary,
                        background: format == "RAW" ? Theme.accentSoft : Color.white.opacity(0.04),
                        border: Theme.hairline
                    )
                }
            }
            .padding(.bottom, 10)

            Text(L.t("editor.empty.footnote"))
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: 720, maxHeight: 500)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isDropTargeted ? Theme.accentSoft : Color.white.opacity(0.014))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Theme.accent.opacity(0.85) : Color.white.opacity(0.085),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [7, 6])
                )
        )
        .animation(.easeOut(duration: 0.18), value: isDropTargeted)
    }

    private var birdMark: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 92, height: 92)
                .blur(radius: 26)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.07), Color.white.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 76, height: 76)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            Image(systemName: "bird.fill")
                .font(.system(size: 31, weight: .regular))
                .foregroundStyle(Theme.accent)
        }
    }

    private var openButton: some View {
        HoverButton(action: { state.presentOpenPanel() }) { hover in
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(L.t("editor.empty.open"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Theme.accentInk)
            .padding(.horizontal, 17)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hover ? Theme.accentBright : Theme.accent)
            )
            .shadow(color: Theme.accent.opacity(hover ? 0.3 : 0.18), radius: 14, y: 4)
            .contentShape(Rectangle())
        }
        .help(L.t("editor.open.tooltip"))
        .accessibilityLabel(L.t("editor.empty.openA11y"))
    }
}
