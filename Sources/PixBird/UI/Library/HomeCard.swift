import AppKit
import SwiftUI

/// One recent photo in the library grid.
///
/// The whole card is the open action; the hover action bar is a sibling overlay (not a nested
/// button) so its controls never trigger an accidental open. Right click exposes the same actions.
struct HomeCard: View {
    let entry: RecentEntry

    @EnvironmentObject private var state: AppState
    @State private var isHovering = false

    private var isMissing: Bool { !entry.exists }

    /// Height of the text block below the thumbnail. Kept as a constant so the hover actions
    /// can sit over the bottom-right of the photo instead of on top of the metadata.
    private let detailsHeight: CGFloat = 69

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                state.openRecent(entry)
            } label: {
                cardBody
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(isMissing
                               ? L.t("library.card.hintMissing")
                               : L.t("library.card.hintOpen"))
            .accessibilityAddTraits(.isButton)

            if isHovering {
                actionBar
                    .padding(8)
                    .padding(.bottom, detailsHeight)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)))
            }
        }
        .onHover { inside in
            isHovering = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .contextMenu { contextMenu }
        .help(isMissing
              ? L.f("library.card.helpMissing", entry.filename)
              : L.f("library.card.helpOpen", entry.filename))
    }

    // MARK: Card body

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            thumbnail
            details
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Layout.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Layout.cardRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .shadow(
            color: .black.opacity(isHovering ? 0.42 : 0.22),
            radius: isHovering ? 16 : 7,
            x: 0,
            y: isHovering ? 8 : 3
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.Layout.cardRadius, style: .continuous))
    }

    private var borderColor: Color {
        if isMissing { return Theme.highlightClip.opacity(isHovering ? 0.55 : 0.28) }
        return isHovering ? Theme.hairlineStrong : Theme.hairline
    }

    // MARK: Thumbnail

    private var thumbnail: some View {
        Rectangle()
            .fill(Theme.panelRaised)
            .aspectRatio(3.0 / 2.0, contentMode: .fit)
            .overlay {
                // The image lives in an overlay: it is sized to the ratio box instead of
                // contributing its own intrinsic size to the card's layout width.
                ZStack {
                    if let image = state.thumbnail(for: entry) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .scaleEffect(isHovering ? 1.035 : 1)
                    } else {
                        placeholderArtwork
                    }

                    if isMissing {
                        missingScrim
                    } else if isHovering {
                        Color.white.opacity(0.03)
                    }
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) { topLeadingBadge.padding(8) }
            .overlay(alignment: .topTrailing) {
                if entry.isEdited {
                    badge(
                        L.t("library.badge.exported"),
                        foreground: Theme.accentInk,
                        background: Theme.accent,
                        border: .clear
                    )
                    .padding(8)
                }
            }
    }

    private var placeholderArtwork: some View {
        ZStack {
            LinearGradient(
                colors: [Color.white.opacity(0.055), Color.white.opacity(0.012)],
                startPoint: .top,
                endPoint: .bottom
            )
            Image(systemName: isMissing ? "exclamationmark.triangle" : "photo")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.white.opacity(0.18))
        }
    }

    @ViewBuilder
    private var topLeadingBadge: some View {
        if isMissing {
            badge(
                L.t("library.badge.missing"),
                foreground: Theme.highlightClip,
                background: Color.black.opacity(0.55),
                border: Theme.highlightClip.opacity(0.45)
            )
        } else if entry.isRAW {
            badge(
                "RAW",
                foreground: Theme.accentBright,
                background: Color.black.opacity(0.58),
                border: Theme.accentHairline
            )
        }
    }

    private var missingScrim: some View {
        ZStack {
            Color.black.opacity(0.58)
            VStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.highlightClip)
                Text(L.t("library.card.fileNotFound"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }

    private func badge(
        _ text: String,
        foreground: Color,
        background: Color,
        border: Color
    ) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(foreground)
            .padding(.horizontal, 5)
            .padding(.vertical, 2.5)
            .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.filename)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isMissing ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(entry.folderLabel)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            metadataLine
                .padding(.top, 1)
        }
        .padding(.horizontal, 11)
        .padding(.top, 9)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metadataLine: some View {
        HStack(spacing: 5) {
            if entry.pixelWidth > 0 {
                Text(entry.dimensionsLabel)
                dot
            }
            Text(entry.isRAW ? "RAW" : "RGB")
            if isMissing {
                dot
                Text(L.t("library.card.missing"))
                    .foregroundStyle(Theme.highlightClip)
            }
        }
        .font(.system(size: 9.5, weight: .regular))
        .monospacedDigit()
        .foregroundStyle(Theme.textTertiary)
        .lineLimit(1)
    }

    private var dot: some View {
        Text("·")
            .font(.system(size: 9.5, weight: .regular))
            .foregroundStyle(Theme.textTertiary.opacity(0.8))
    }

    // MARK: Hover actions

    private var actionBar: some View {
        HStack(spacing: 1) {
            CardActionButton(
                "arrow.up.forward",
                tooltip: L.t("library.action.openEditor.tooltip"),
                isEnabled: !isMissing
            ) {
                state.openRecent(entry)
            }
            CardActionButton(
                "folder",
                tooltip: L.t("library.action.showInFinder"),
                isEnabled: !isMissing
            ) {
                state.revealRecent(entry)
            }
            CardActionButton(
                "trash",
                tooltip: L.t("library.action.remove.tooltip"),
                hoverTint: Theme.highlightClip
            ) {
                state.removeRecent(entry)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.68))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    // MARK: Context menu

    @ViewBuilder
    private var contextMenu: some View {
        Button {
            state.openRecent(entry)
        } label: {
            Label(L.t("library.action.openInEditor"), systemImage: "arrow.up.forward")
        }
        .disabled(isMissing)

        Button {
            state.revealRecent(entry)
        } label: {
            Label(L.t("library.action.showInFinder"), systemImage: "folder")
        }
        .disabled(isMissing)

        Divider()

        Button(role: .destructive) {
            state.removeRecent(entry)
        } label: {
            Label(L.t("library.action.removeFromLibrary"), systemImage: "trash")
        }
    }

    private var accessibilityLabel: String {
        var parts = [entry.filename]
        parts.append(
            entry.isRAW
                ? L.t("library.card.a11y.rawPhoto")
                : L.t("library.card.a11y.photo")
        )
        if entry.pixelWidth > 0 { parts.append(entry.dimensionsLabel) }
        if entry.isEdited { parts.append(L.t("library.card.a11y.exported")) }
        if isMissing { parts.append(L.t("library.card.a11y.missing")) }
        return parts.joined(separator: L.isChinese ? "，" : ", ")
    }
}

// MARK: - Card action button

/// Compact icon button used in the hover action capsule over a thumbnail.
private struct CardActionButton: View {
    let systemImage: String
    let tooltip: String
    var isEnabled: Bool = true
    var hoverTint: Color = Theme.textPrimary
    let action: () -> Void

    @State private var isHovering = false

    init(
        _ systemImage: String,
        tooltip: String,
        isEnabled: Bool = true,
        hoverTint: Color = Theme.textPrimary,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.isEnabled = isEnabled
        self.hoverTint = hoverTint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 25, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovering && isEnabled ? Color.white.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { inside in
            isHovering = inside
            if isEnabled {
                (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
        }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    private var foreground: Color {
        guard isEnabled else { return Color.white.opacity(0.22) }
        return isHovering ? hoverTint : Color.white.opacity(0.78)
    }
}
