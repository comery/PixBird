import SwiftUI

/// 60 pt header for the library page: brand mark, page title and the two entry points
/// (open a photo / batch process). Everything starts after the 78 pt traffic-light inset,
/// matching the editor's TopBar so switching routes keeps the chrome stable.
struct LibraryHeader: View {
    var photoCount: Int
    @Binding var viewMode: LibraryViewMode
    var onOpenPhoto: () -> Void
    var onOpenPhotos: () -> Void
    var onCull: () -> Void
    var onBatch: () -> Void
    var onClearLibrary: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            brand
            VLine().frame(height: 18)
            Text(L.t("library.header.title"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 16)
            LibraryViewModeControl(selection: $viewMode)
            trailing
        }
        .padding(.leading, Theme.Layout.leftInset)
        .padding(.trailing, 14)
        .frame(height: Theme.Layout.topBarHeight)
        .background(Theme.window)
        .overlay(alignment: .bottom) { HLine() }
    }

    // MARK: Brand

    private var brand: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.accentSoft)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.accentHairline, lineWidth: 1)
                Image(systemName: "bird.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)

            Text("PixBird")
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(0.2)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Trailing controls

    private var trailing: some View {
        HStack(spacing: 8) {
            if photoCount > 0 {
                Text(L.f(
                    photoCount == 1 ? "library.photoCount.one" : "library.photoCount.other",
                    photoCount
                ))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            overflowMenu

            PBButton(
                L.t("library.openPhotos"),
                systemImage: "folder",
                kind: .secondary,
                tooltip: L.t("library.openPhotos.tooltip")
            ) {
                onOpenPhotos()
            }

            PBButton(
                L.t("library.cull"),
                systemImage: "rectangle.stack",
                kind: .secondary,
                tooltip: L.t("library.cull.tooltip")
            ) {
                onCull()
            }

            PBButton(
                L.t("library.batch"),
                systemImage: "square.stack.3d.up",
                kind: .primary,
                tooltip: L.t("library.batch.tooltip")
            ) {
                onBatch()
            }
        }
    }

    private var overflowMenu: some View {
        LibraryMenuButton(
            onOpenPhoto: onOpenPhoto,
            onCull: onCull,
            onClearLibrary: onClearLibrary,
            isClearEnabled: photoCount > 0
        )
    }
}

// MARK: - Overflow menu

/// Ellipsis menu styled like the rest of the chrome (the stock menu button is too heavy here).
private struct LibraryMenuButton: View {
    var onOpenPhoto: () -> Void
    var onCull: () -> Void
    var onClearLibrary: () -> Void
    var isClearEnabled: Bool
    @State private var isHovering = false

    var body: some View {
        Menu {
            Button {
                onOpenPhoto()
            } label: {
                Label(L.t("library.openPhoto"), systemImage: "photo")
            }

            Button {
                onCull()
            } label: {
                Label(L.t("library.cull"), systemImage: "rectangle.stack")
            }

            Divider()

            Button(role: .destructive) {
                onClearLibrary()
            } label: {
                Label(L.t("library.clearLibrary"), systemImage: "trash")
            }
            .disabled(!isClearEnabled)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isHovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 30, height: Theme.Layout.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Layout.controlRadius, style: .continuous)
                        .fill(isHovering ? Color.white.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 30, height: Theme.Layout.buttonHeight)
        .onHover { inside in
            isHovering = inside
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .help(L.t("library.moreActions"))
        .accessibilityLabel(L.t("library.moreActions"))
    }
}
