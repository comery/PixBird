import SwiftUI

/// Centered empty state for a library with no recent photos yet.
/// Restrained: one mark, one title, one line of explanation, the two entry points and
/// the supported formats — no extra chrome.
struct LibraryEmptyState: View {
    var onOpenPhotos: () -> Void
    var onBatch: () -> Void

    private let formats = ["JPEG", "HEIC", "TIFF", "PNG", "RAW"]

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color.white.opacity(0.028), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 440
            )

            VStack(spacing: 0) {
                Spacer(minLength: 24)

                birdMark
                    .padding(.bottom, 26)

                Text(L.t("library.empty.title"))
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(0.1)
                    .foregroundStyle(Theme.textPrimary)

                Text(L.t("library.empty.subtitle"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3.5)
                    .frame(maxWidth: 430)
                    .padding(.top, 9)

                HStack(spacing: 10) {
                    primaryAction
                    secondaryAction
                }
                .padding(.top, 24)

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
                .padding(.top, 22)

                Text(L.t("library.empty.footnote"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 9)

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.t("library.empty.title"))
    }

    // MARK: Mark

    private var birdMark: some View {
        ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 116, height: 116)
                .blur(radius: 32)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.075), Color.white.opacity(0.018)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 84, height: 84)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))

            Image(systemName: "bird.fill")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Theme.accentBright, Theme.accent],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
        .accessibilityHidden(true)
    }

    // MARK: Actions

    private var primaryAction: some View {
        HoverButton(action: onOpenPhotos) { hover in
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(L.t("library.openPhotos"))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Theme.accentInk)
            .padding(.horizontal, 17)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hover ? Theme.accentBright : Theme.accent)
            )
            .shadow(color: Theme.accent.opacity(hover ? 0.30 : 0.18), radius: 14, y: 4)
            .contentShape(Rectangle())
        }
        .help(L.t("library.openPhotos.tooltip"))
        .accessibilityLabel(L.t("library.openPhotos.a11y"))
    }

    private var secondaryAction: some View {
        HoverButton(action: onBatch) { hover in
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(L.t("library.batch"))
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hover ? Color.white.opacity(0.10) : Color.white.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(hover ? Theme.hairlineStrong : Theme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help(L.t("library.batch.tooltip"))
        .accessibilityLabel(L.t("library.batch"))
    }
}
