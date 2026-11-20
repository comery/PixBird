import SwiftUI

/// Empty queue: a single quiet dashed drop card with the PixBird mark, one call to action
/// and a short explanation of how the batch runs.
struct BatchEmptyState: View {
    let isDropTargeted: Bool
    let onAddPhotos: () -> Void

    private let formats = ["JPEG", "HEIC", "TIFF", "PNG", "RAW"]

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color.white.opacity(0.028), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 420
            )
            card
                .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var card: some View {
        VStack(spacing: 0) {
            mark
                .padding(.bottom, 20)

            Text(isDropTargeted
                 ? L.t("batch.empty.title.targeted")
                 : L.t("batch.empty.title"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 6)

            Text(L.t("batch.empty.subtitle"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 20)

            addButton
                .padding(.bottom, 20)

            HStack(spacing: 6) {
                ForEach(formats, id: \.self) { format in
                    PBChip(
                        format,
                        foreground: format == "RAW" ? Theme.accent.opacity(0.9) : Theme.textTertiary,
                        background: format == "RAW" ? Theme.accentSoft : Color.white.opacity(0.04),
                        border: Theme.hairline
                    )
                }
            }
            .padding(.bottom, 10)

            Text(L.t("batch.empty.footnote.sequential"))
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .padding(.bottom, 2)

            Text(L.t("batch.empty.footnote.drag"))
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary.opacity(0.7))
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .frame(maxWidth: 560)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isDropTargeted ? Theme.accentSoft : Color.white.opacity(0.014))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Theme.accent.opacity(0.85) : Color.white.opacity(0.10),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [7, 6])
                )
        )
        .animation(.easeOut(duration: 0.18), value: isDropTargeted)
    }

    private var mark: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 86, height: 86)
                .blur(radius: 24)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.07), Color.white.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 70, height: 70)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            Image(systemName: "square.stack.3d.down.right")
                .font(.system(size: 27, weight: .light))
                .foregroundStyle(Theme.accent)
        }
    }

    private var addButton: some View {
        HoverButton(action: onAddPhotos) { hover in
            HStack(spacing: 7) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(L.t("batch.addPhotos.button"))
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
        .help(L.t("batch.addPhotos.tooltip.empty"))
        .accessibilityLabel(L.t("batch.addPhotos.a11y"))
    }
}
