import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pre-batch culling desk: import a folder, flip through photos, mark a camera-like focus box,
/// jump to that focus point, and keep only the passing shots for batch processing.
struct CullView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var model: CullingModel

    @State private var keyMonitor: Any?
    @State private var isFocusZoomed = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            HLine()
            if model.items.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    previewColumn
                    VLine()
                    CullInspector(
                        model: model,
                        isFocusZoomed: $isFocusZoomed,
                        onSendToBatch: sendPassesToBatch
                    )
                    .frame(width: 300)
                }
                filmstrip
                shortcutBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .tint(Theme.accent)
        .onAppear { installKeyMonitor() }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            PBIconButton("chevron.left", size: 28, tooltip: L.t("cull.back.tooltip")) {
                removeKeyMonitor()
                state.showHome()
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(L.t("cull.title"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    PBChip(
                        "\(model.items.count)",
                        foreground: model.items.isEmpty ? Theme.textSecondary : Theme.accent,
                        background: model.items.isEmpty ? Color.white.opacity(0.06) : Theme.accentSoft,
                        border: model.items.isEmpty ? .clear : Theme.accentHairline
                    )
                }
                Text(model.folderURL?.lastPathComponent ?? L.t("cull.header.hint"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            CullFilterControl(filter: $model.filter)

            PBButton(L.t("cull.import"), systemImage: "folder.badge.plus", kind: .secondary,
                     tooltip: L.t("cull.import.tooltip")) {
                model.presentFolderPanel()
            }

            PBButton(L.t("cull.sendToBatch"), systemImage: "square.stack.3d.up", kind: .primary,
                     isEnabled: !model.passURLs.isEmpty,
                     tooltip: model.passURLs.isEmpty ? L.t("cull.sendToBatch.empty") : L.t("cull.sendToBatch.tooltip")) {
                sendPassesToBatch()
            }
        }
        .padding(.leading, Theme.Layout.leftInset)
        .padding(.trailing, 14)
        .frame(height: Theme.Layout.topBarHeight)
        .background(Theme.window)
    }

    // MARK: Preview column

    private var previewColumn: some View {
        ZStack {
            Theme.canvas
            if let image = model.previewImage {
                CullPreview(
                    image: image,
                    focus: model.selectedItem?.focus,
                    isZoomed: isFocusZoomed,
                    onFocus: { model.setFocus($0) }
                )
            } else if model.isLoadingPreview {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L.t("cull.loading")).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary)
                }
            } else {
                Text(L.t("cull.noPreview")).font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            }

            if let item = model.selectedItem {
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Text(item.filename)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(visibleIndex(item))/\(model.filteredItems.count)")
                                .font(.pbMonoSmall)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Theme.panel.opacity(0.85), in: Capsule())
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    // MARK: Strip / footer

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(model.filteredItems) { item in
                        CullFilmstripCell(
                            item: item,
                            isSelected: item.id == model.selectedItem?.id,
                            model: model
                        ) {
                            model.select(item.id)
                        }
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Theme.window)
            .overlay(alignment: .top) { HLine() }
            .frame(height: 104)
            .onChange(of: model.selectedItem?.id) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var shortcutBar: some View {
        HStack(spacing: 14) {
            shortcut("← →", L.t("cull.shortcut.browse"))
            shortcut("P", L.t("cull.shortcut.pass"))
            shortcut("X", L.t("cull.shortcut.fail"))
            shortcut("U", L.t("cull.shortcut.unmark"))
            shortcut("F", L.t("cull.shortcut.focus"))
            shortcut("Esc", L.t("cull.shortcut.fit"))
            Spacer(minLength: 8)
            Text(L.t("cull.footer.note"))
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .frame(height: 30)
        .background(Theme.window)
        .overlay(alignment: .top) { HLine() }
    }

    private func shortcut(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.pbMonoSmall)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 4)
                .frame(height: 16)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(label).font(.system(size: 9)).foregroundStyle(Theme.textTertiary)
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                Circle().fill(Theme.accent.opacity(0.14)).frame(width: 86, height: 86).blur(radius: 24)
                Circle().fill(Color.white.opacity(0.04)).frame(width: 70, height: 70)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                Image(systemName: "camera.aperture")
                    .font(.system(size: 27, weight: .light))
                    .foregroundStyle(Theme.accent)
            }
            .padding(.bottom, 18)
            Text(L.t("cull.empty.title"))
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.bottom, 6)
            Text(L.t("cull.empty.subtitle"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 420)
                .padding(.bottom, 18)
            PBButton(L.t("cull.empty.button"), systemImage: "folder.badge.plus", kind: .primary) {
                model.presentFolderPanel()
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Actions

    private func visibleIndex(_ item: CullItem) -> Int {
        (model.filteredItems.firstIndex { $0.id == item.id } ?? 0) + 1
    }

    private func sendPassesToBatch() {
        let urls = model.passURLs
        guard !urls.isEmpty else { return }
        removeKeyMonitor()
        state.openBatch(with: urls)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
                if isDirectory.boolValue {
                    model.importFolder(url)
                } else {
                    model.importFolder(url.deletingLastPathComponent())
                }
            }
        }
        return true
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard NSApp.keyWindow?.attachedSheet == nil else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control])
            guard modifiers.isEmpty else { return event }
            switch event.keyCode {
            case 123: // left
                model.selectAdjacent(-1); return nil
            case 124: // right
                model.selectAdjacent(1); return nil
            case 53: // escape
                isFocusZoomed = false; return nil
            case 49, 36: // space / return
                model.selectAdjacent(1); return nil
            default:
                break
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p": model.setVerdict(.pass); return nil
            case "x": model.setVerdict(.fail); return nil
            case "u": model.setVerdict(.unmarked); return nil
            case "f":
                guard model.selectedItem?.focus != nil else { return nil }
                isFocusZoomed.toggle(); return nil
            case "0": isFocusZoomed = false; return nil
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

// MARK: - Preview with focus box

private struct CullPreview: View {
    let image: CGImage
    let focus: CGPoint?
    let isZoomed: Bool
    let onFocus: (CGPoint) -> Void

    var body: some View {
        GeometryReader { geo in
            let fit = aspectFit(image: image, in: geo.size)
            let scale: CGFloat = isZoomed ? 2.5 : 1
            let display = CGSize(width: fit.width * scale, height: fit.height * scale)
            let anchor = focus ?? CGPoint(x: 0.5, y: 0.5)
            let shift = CGSize(
                width: isZoomed ? (0.5 - anchor.x) * display.width : 0,
                height: isZoomed ? (0.5 - anchor.y) * display.height : 0
            )
            let origin = CGPoint(
                x: (geo.size.width - display.width) / 2 + shift.width,
                y: (geo.size.height - display.height) / 2 + shift.height
            )
            ZStack(alignment: .topLeading) {
                Theme.canvas
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: display.width, height: display.height)
                    .position(x: origin.x + display.width / 2, y: origin.y + display.height / 2)
                if let focus {
                    CullFocusBox()
                        .position(x: origin.x + display.width * focus.x,
                                  y: origin.y + display.height * focus.y)
                        .allowsHitTesting(false)
                }
                if focus == nil {
                    Text(L.t("cull.focusHint"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Color.black.opacity(0.48), in: Capsule())
                        .position(x: geo.size.width / 2, y: 44)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    let nx = (value.location.x - origin.x) / display.width
                    let ny = (value.location.y - origin.y) / display.height
                    guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return }
                    onFocus(CGPoint(x: nx, y: ny))
                }
            )
            .onHover { inside in (inside ? NSCursor.crosshair : NSCursor.arrow).set() }
        }
    }

    private func aspectFit(image: CGImage, in size: CGSize) -> CGSize {
        let imageAspect = CGFloat(image.width) / CGFloat(max(image.height, 1))
        let available = CGSize(width: max(size.width - 32, 1), height: max(size.height - 32, 1))
        var result = CGSize(width: available.width, height: available.width / imageAspect)
        if result.height > available.height {
            result = CGSize(width: available.height * imageAspect, height: available.height)
        }
        return result
    }
}

private struct CullFocusBox: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: 1.5)
                .frame(width: 64, height: 48)
                .background(Color.black.opacity(0.06))
            Rectangle().fill(Theme.accent).frame(width: 1, height: 10)
            Rectangle().fill(Theme.accent).frame(width: 10, height: 1)
        }
        .shadow(color: .black.opacity(0.5), radius: 2)
    }
}

// MARK: - Filmstrip cell

private struct CullFilmstripCell: View {
    let item: CullItem
    let isSelected: Bool
    @ObservedObject var model: CullingModel
    let onSelect: () -> Void

    @State private var thumbnail: CGImage?
    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.panelRaised)
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    Image(systemName: item.isRAW ? "camera.aperture" : "photo")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(width: 92, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent : (isHovering ? Theme.hairline : .clear),
                                  lineWidth: isSelected ? 2 : 1)
            )
            .overlay(alignment: .topTrailing) {
                verdictBadge.padding(3)
            }
            .task(id: item.id) { thumbnail = await model.thumbnail(for: item) }
            .onHover { inside in
                isHovering = inside
                (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
            .help(item.filename)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var verdictBadge: some View {
        switch item.verdict {
        case .pass:
            Image(systemName: "checkmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Theme.accentInk)
                .frame(width: 13, height: 13)
                .background(Theme.accent, in: Circle())
        case .fail:
            Image(systemName: "xmark")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 13, height: 13)
                .background(Color.red.opacity(0.85), in: Circle())
        case .unmarked:
            EmptyView()
        }
    }
}

// MARK: - Filter

private struct CullFilterControl: View {
    @Binding var filter: CullFilter

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CullFilter.allCases) { option in
                HoverButton(action: { filter = option }) { hover in
                    Text(label(option))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(filter == option ? Theme.textPrimary : Theme.textSecondary)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(filter == option ? Theme.accentSoft : (hover ? Color.white.opacity(0.06) : .clear))
                        )
                        .contentShape(Rectangle())
                }
                .help(label(option))
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func label(_ filter: CullFilter) -> String {
        switch filter {
        case .all: return L.t("cull.filter.all")
        case .pass: return L.t("cull.filter.pass")
        case .fail: return L.t("cull.filter.fail")
        }
    }
}

// MARK: - Inspector

private struct CullInspector: View {
    @ObservedObject var model: CullingModel
    @Binding var isFocusZoomed: Bool
    let onSendToBatch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let item = model.selectedItem {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.filename)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 7) {
                        PBChip(item.isRAW ? "RAW" : "RGB",
                               foreground: item.isRAW ? Theme.accent : Theme.textSecondary,
                               background: item.isRAW ? Theme.accentSoft : Color.white.opacity(0.05),
                               border: item.isRAW ? Theme.accentHairline : .clear)
                        Text(item.dimensionsLabel)
                            .font(.pbMonoSmall)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Text(item.folder)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }

            HLine()

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel(L.t("cull.mark.title"))
                HStack(spacing: 8) {
                    markButton(.pass, title: L.t("cull.mark.pass"), symbol: "checkmark", color: Theme.accent)
                    markButton(.fail, title: L.t("cull.mark.fail"), symbol: "xmark", color: Color.red.opacity(0.9))
                }
                HStack(spacing: 8) {
                    PBButton(L.t("cull.mark.clear"), systemImage: "arrow.uturn.backward", kind: .quiet) {
                        model.setVerdict(.unmarked)
                    }
                    Spacer()
                }
            }

            HLine()

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel(L.t("cull.focus.title"))
                if let focus = model.selectedItem?.focus {
                    Text(String(format: "x %.0f%%   y %.0f%%", focus.x * 100, focus.y * 100))
                        .font(.pbMonoSmall)
                        .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 8) {
                        PBButton(L.t("cull.focus.jump"), systemImage: "scope", kind: .secondary) {
                            isFocusZoomed = true
                        }
                        PBButton(L.t("cull.focus.clear"), systemImage: "xmark.circle", kind: .quiet) {
                            model.setFocus(nil)
                            isFocusZoomed = false
                        }
                    }
                } else {
                    Text(L.t("cull.focus.empty"))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                }
            }

            HLine()

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel(L.t("cull.summary.title"))
                HStack(spacing: 6) {
                    countChip(L.t("cull.mark.pass"), model.passCount, Theme.accent)
                    countChip(L.t("cull.mark.fail"), model.failCount, Color.red.opacity(0.9))
                    countChip(L.t("cull.mark.unmarked"), model.unmarkedCount, Theme.textTertiary)
                }
            }

            Spacer()

            PBButton(L.t("cull.sendToBatch"), systemImage: "square.stack.3d.up", kind: .primary,
                     isEnabled: !model.passURLs.isEmpty,
                     tooltip: model.passURLs.isEmpty ? L.t("cull.sendToBatch.empty") : L.t("cull.sendToBatch.tooltip")) {
                onSendToBatch()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel.opacity(0.55))
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 8.5, weight: .bold))
            .tracking(1.1)
            .foregroundStyle(Theme.textTertiary)
    }

    private func markButton(_ verdict: CullVerdict, title: String, symbol: String, color: Color) -> some View {
        let selected = model.selectedItem?.verdict == verdict
        return HoverButton(action: { model.setVerdict(verdict) }) { hover in
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(selected ? Theme.accentInk : color)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? color : (hover ? Color.white.opacity(0.07) : Color.white.opacity(0.035)))
            )
            .contentShape(Rectangle())
        }
        .help(title)
    }

    private func countChip(_ title: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(count)").font(.pbMonoSmall).foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 5)
        .frame(height: 18)
        .background(Color.white.opacity(0.04), in: Capsule())
    }
}
