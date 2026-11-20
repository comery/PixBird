import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Canvas

/// The centre workspace: black stage, fitted photo, zoom/pan, split compare, loading states,
/// floating zoom controls and transient toasts.
struct CanvasView: View {
    @EnvironmentObject private var state: AppState
    @Binding var isDropTargeted: Bool

    @State private var dragStartPan: CGSize?
    @State private var magnifyStartZoom: CGFloat?
    @State private var box = CanvasScrollBox()
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var scrollMonitor: Any?
    @State private var clickMonitor: Any?
    @State private var panMonitor: Any?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.canvas

                if state.hasDocument {
                    stage(size: geo.size)
                } else {
                    EmptyStateView(isDropTargeted: isDropTargeted)
                }

                if isDropTargeted, state.hasDocument {
                    dropHighlight
                }

                if state.isLoading || state.isRendering {
                    RenderingIndicator()
                        .frame(maxHeight: .infinity, alignment: .top)
                }

                if state.hasDocument, state.previewImage == nil, !state.isLoading {
                    previewSpinner
                }

                if state.hasDocument {
                    chrome(size: geo.size)
                }

                if state.isRendering, isAIDenoiseActive {
                    AIDenoiseStatusBadge()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                }

                if state.isLoading {
                    loadingOverlay
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(Rectangle())
            .clipped()
            .coordinateSpace(name: "canvas")
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: CanvasFramePreference.self,
                        value: proxy.frame(in: .global)
                    )
                }
            )
        }
        .background(WindowReader { window in box.window = window })
        .onPreferenceChange(CanvasFramePreference.self) { frame in
            box.frame = frame
        }
        .onAppear {
            box.state = state
            box.doubleClickAction = { state.toggleCanvasZoom() }
            installScrollMonitor()
            installClickMonitor()
            installPanMonitor()
        }
        .onDisappear {
            removeScrollMonitor()
            removeClickMonitor()
            removePanMonitor()
        }
        .onChange(of: state.exportNotice) { _, notice in
            presentToast(notice)
        }
    }

    // MARK: - AI denoise status

    private var isAIDenoiseActive: Bool {
        state.adjustments.denoiseEnabled && state.adjustments.denoiseMode == .neural
    }

    // MARK: - Stage

    private func stage(size: CGSize) -> some View {
        ZStack {
            // The zoomed photo is larger than the canvas; without this, its overflow can still
            // intercept mouse hits over the top bar even though the stage is clipped visually.
            imageContent(size: size)
                .allowsHitTesting(false)
            interactionLayer(size: size, isSplit: state.compareMode == .split)
                .zIndex(1)
            if state.compareMode == .split {
                splitDivider(size: size)
                    .zIndex(2)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(Rectangle())
        .contentShape(Rectangle())
        .clipped()
    }

    /// The displayed photo rectangle in canvas coordinates (fit size × zoom, plus pan).
    private func imageDisplayRect(in size: CGSize) -> CGRect? {
        guard let image = state.previewImage else { return nil }
        let fit = canvasFitSize(image, in: size)
        let displaySize = CGSize(width: fit.width * state.zoom, height: fit.height * state.zoom)
        let center = CGPoint(
            x: size.width / 2 + state.pan.width,
            y: size.height / 2 + state.pan.height
        )
        return CGRect(
            x: center.x - displaySize.width / 2,
            y: center.y - displaySize.height / 2,
            width: displaySize.width,
            height: displaySize.height
        )
    }

    @ViewBuilder
    private func imageContent(size: CGSize) -> some View {
        if let after = state.previewImage {
            let fit = canvasFitSize(after, in: size)
            let displaySize = CGSize(width: fit.width * state.zoom, height: fit.height * state.zoom)
            switch state.compareMode {
            case .after:
                photo(after, displaySize: displaySize)
                    .offset(x: state.pan.width, y: state.pan.height)
            case .before:
                photo(state.beforeImage ?? after, displaySize: displaySize)
                    .offset(x: state.pan.width, y: state.pan.height)
            case .split:
                ZStack {
                    photo(after, displaySize: displaySize)
                        .offset(x: state.pan.width, y: state.pan.height)
                    if let before = state.beforeImage {
                        photo(before, displaySize: displaySize)
                            // Split is a fraction of the *displayed image* (not the canvas), so
                            // the mask boundary and the divider stay on the same pixel at any
                            // zoom/pan level.
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(
                                        width: displaySize.width * state.splitPosition,
                                        height: displaySize.height
                                    )
                            }
                            .offset(x: state.pan.width, y: state.pan.height)
                    }
                }
            }
        }
    }

    private func photo(_ image: CGImage, displaySize: CGSize) -> some View {
        Image(decorative: image, scale: 1, orientation: .up)
            .resizable()
            .interpolation(.high)
            .frame(width: displaySize.width, height: displaySize.height)
            .overlay(
                Rectangle()
                    .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func interactionLayer(size: CGSize, isSplit: Bool) -> some View {
        let base = Color.clear
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onHover { inside in
                guard state.hasDocument else { return }
                (inside ? NSCursor.openHand : NSCursor.arrow).set()
            }
        if isSplit {
            // The split divider has its own hit strip above this layer; everywhere else the
            // canvas should still show the open hand and be pannable via the AppKit monitor.
            base
        } else {
            base
                .gesture(panGesture(size: size))
                .simultaneousGesture(magnifyGesture)
        }
    }

    // MARK: - Gestures

    private func panGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if dragStartPan == nil {
                    dragStartPan = state.pan
                }
                let start = dragStartPan ?? .zero
                let candidate = CGSize(
                    width: start.width + value.translation.width,
                    height: start.height + value.translation.height
                )
                state.pan = clampedCanvasPan(candidate, zoom: state.zoom, canvas: size)
                if state.zoom > 1.001 {
                    NSCursor.closedHand.set()
                }
            }
            .onEnded { _ in
                dragStartPan = nil
                NSCursor.openHand.set()
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0)
            .onChanged { value in
                guard state.hasDocument else { return }
                if magnifyStartZoom == nil {
                    magnifyStartZoom = state.zoom
                }
                let base = magnifyStartZoom ?? 1
                var newZoom = base * value.magnification
                newZoom = newZoom.clamped(to: 1...4)
                state.zoom = newZoom
                if newZoom <= 1.001 {
                    state.pan = .zero
                }
            }
            .onEnded { _ in
                magnifyStartZoom = nil
            }
    }

    private func clampedCanvasPan(_ pan: CGSize, zoom: CGFloat, canvas: CGSize) -> CGSize {
        guard let image = state.previewImage else { return .zero }
        return canvasClampedPan(pan, image: image, zoom: zoom, canvas: canvas)
    }

    // MARK: - Split compare

    private func splitDivider(size: CGSize) -> some View {
        let rect = imageDisplayRect(in: size)
        let x = splitCanvasX(in: size)
        let top = max(rect?.minY ?? 0, 0)
        let bottom = min(rect?.maxY ?? size.height, size.height)
        let lineHeight = max(0, bottom - top)
        let lineCenterY = top + lineHeight / 2
        return ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.75))
                .frame(width: 1, height: lineHeight)
                .position(x: x, y: lineCenterY)
                .allowsHitTesting(false)

            splitHandle
                .position(x: x, y: lineCenterY)
                .allowsHitTesting(false)

            // A wider invisible grab strip so the hairline is easy to catch; the drag uses
            // translation from the grab point, so a plain click never jumps the split.
            Color.clear
                .frame(width: 44, height: max(lineHeight, 160))
                .contentShape(Rectangle())
                .position(x: x, y: lineCenterY)
                .onHover { inside in
                    (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
                }
        }
        // The divider ZStack must span the whole stage so `.position(x:)` is expressed in canvas
        // coordinates; otherwise its intrinsic (44 px wide) size shifts the line after zooming.
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "splitDivider")
    }

    /// Canvas x of the split line for the current image fraction.
    private func splitCanvasX(in size: CGSize) -> CGFloat {
        guard let rect = imageDisplayRect(in: size), rect.width > 0 else {
            return size.width * state.splitPosition
        }
        return rect.minX + rect.width * state.splitPosition
    }

    private var splitHandle: some View {
        ZStack {
            Circle()
                .fill(Theme.panelRaised)
                .frame(width: 26, height: 26)
            Circle()
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                .frame(width: 26, height: 26)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
        }
        .shadow(color: .black.opacity(0.55), radius: 5, y: 1)
        .allowsHitTesting(false)
    }

    // MARK: - Chrome

    private func chrome(size: CGSize) -> some View {
        ZStack {
            VStack(spacing: 0) {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    if let info = state.document?.info {
                        dimensionsBadge(info)
                    }
                    Spacer(minLength: 8)
                    if state.zoom > 1.001 {
                        Text(L.t("editor.canvas.fitHint"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.bottom, 5)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
            }

            VStack(spacing: 0) {
                Spacer()
                zoomPill(size: size)
                    .padding(.bottom, 16)
            }

            if state.compareMode != .after {
                comparisonLabels(size: size)
            }

            if state.isExporting {
                exportingHUD
            }

            if let toast {
                toastView(toast)
            }
        }
    }

    private func dimensionsBadge(_ info: PhotoInfo) -> some View {
        HStack(spacing: 7) {
            if info.isRAW {
                PBChip(
                    "RAW",
                    foreground: Theme.accent,
                    background: Theme.accentSoft,
                    border: Theme.accentHairline
                )
            }
            Text(info.dimensionsLabel)
                .font(.pbMonoSmall)
                .foregroundStyle(Theme.textSecondary)
            Circle()
                .fill(Color.white.opacity(0.2))
                .frame(width: 2.5, height: 2.5)
            Text(info.fileSizeLabel)
                .font(.pbMonoSmall)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func zoomPill(size: CGSize) -> some View {
        HStack(spacing: 2) {
            PBIconButton("minus.magnifyingglass", size: 26, tooltip: L.t("editor.zoom.out.tooltip")) {
                stepZoom(-1, canvas: size)
            }
            Text("\(Int((state.zoom * 100).rounded()))%")
                .font(.pbMonoSmall)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 40)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { state.zoomToFit() } }
                .help(L.t("editor.zoom.clickFit"))
            PBIconButton("plus.magnifyingglass", size: 26, tooltip: L.t("editor.zoom.in.tooltip")) {
                stepZoom(1, canvas: size)
            }
            VLine().frame(height: 14)
            PBIconButton(
                "arrow.up.left.and.arrow.down.right",
                size: 26,
                tooltip: L.t("editor.zoom.fit.tooltip")
            ) {
                withAnimation(.easeOut(duration: 0.2)) { state.zoomToFit() }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.panel.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
    }

    private func stepZoom(_ direction: CGFloat, canvas: CGSize) {
        withAnimation(.easeOut(duration: 0.18)) {
            let next = (state.zoom * (direction > 0 ? 1.25 : 1 / 1.25)).clamped(to: 1...4)
            state.zoom = next
            if next <= 1.001 {
                state.pan = .zero
            } else {
                state.pan = clampedCanvasPan(state.pan, zoom: next, canvas: canvas)
            }
        }
    }

    private func comparisonLabels(size: CGSize) -> some View {
        let rect = imageDisplayRect(in: size)
        let leadingInset = max(16, min(rect?.minX ?? 16, size.width - 120) + 12)
        let trailingInset = max(16, size.width - min(rect?.maxX ?? size.width - 16, size.width - 12) + 12)
        let topInset = max(14, min(rect?.minY ?? 14, size.height - 60) + 12)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                compareLabel(L.t("editor.canvas.beforeChip"))
                Spacer(minLength: 8)
                if state.compareMode == .split {
                    compareLabel(L.t("editor.canvas.afterChip"))
                }
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .padding(.top, topInset)
            Spacer()
        }
    }

    private func compareLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Color.white.opacity(0.82))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
    }

    // MARK: - Transient states

    private var dropHighlight: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.45))
                .padding(18)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    Theme.accent,
                    style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])
                )
                .padding(18)
            VStack(spacing: 9) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Theme.accent)
                Text(L.t("editor.canvas.dropToOpen"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.window.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
        .allowsHitTesting(false)
    }

    private var previewSpinner: some View {
        HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accent)
            Text(L.t("editor.canvas.rendering"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.panel.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private var loadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accent)
                Text(L.t("editor.canvas.opening"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.panelRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
    }

    private var exportingHUD: some View {
        VStack {
            Spacer()
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accent)
                Text(L.t("editor.exporting"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(Theme.panelRaised))
            .overlay(Capsule().strokeBorder(Theme.hairlineStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            .padding(.bottom, 62)
        }
    }

    private func toastView(_ text: String) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Text(text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(Theme.panelRaised))
            .overlay(Capsule().strokeBorder(Theme.hairlineStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
            .padding(.bottom, 62)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .allowsHitTesting(false)
    }

    // MARK: - Toast

    private func presentToast(_ notice: String?) {
        guard let notice, !notice.isEmpty else { return }
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.22)) {
            toast = notice
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                toast = nil
            }
            state.exportNotice = nil
        }
    }

    // MARK: - Scroll wheel

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        let scrollBox = box
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated {
                scrollBox.handleScroll(event)
            }
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
    }

    /// Double-click to zoom is handled by an AppKit monitor rather than a SwiftUI
    /// `onTapGesture(count: 2)`: the tap gesture could leave the window's click routing in a
    /// state where the top-bar compare buttons no longer received clicks after zooming. The
    /// monitor observes the event without consuming it, so pan/pinch gestures keep working.
    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        let clickBox = box
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                clickBox.handleDoubleClick(event)
            }
            return event
        }
    }

    private func removeClickMonitor() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
    }

    /// AppKit-level pan monitor for the zoomed canvas. Keeping this out of the SwiftUI gesture
    /// system avoids the click-routing conflicts that the zoom/compare fixes had to work around,
    /// and gives the image a reliable click-drag pan at any zoom level.
    private func installPanMonitor() {
        guard panMonitor == nil else { return }
        let panBox = box
        panMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { event in
            MainActor.assumeIsolated {
                panBox.handlePanEvent(event)
            }
            return event
        }
    }

    private func removePanMonitor() {
        if let panMonitor {
            NSEvent.removeMonitor(panMonitor)
            self.panMonitor = nil
        }
    }
}

// MARK: - AI denoise status badge

/// Small, non-intrusive status shown while a neural-denoise render is in flight.
/// Appears only after a short delay so fast cached renders do not flash a badge.
private struct AIDenoiseStatusBadge: View {
    @State private var isVisible = false
    @State private var isPulsing = false

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.28))
                    .frame(width: 11, height: 11)
                    .scaleEffect(isPulsing ? 1.45 : 0.85)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 5, height: 5)
            }
            Text(L.t("editor.denoise.ai.processing"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(Capsule().fill(Theme.panel.opacity(0.94)))
        .overlay(Capsule().strokeBorder(Theme.hairlineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
        .opacity(isVisible ? 1 : 0)
        .onAppear {
            withAnimation(.easeIn(duration: 0.18).delay(0.25)) {
                isVisible = true
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
        .accessibilityLabel(L.t("editor.denoise.ai.processing"))
    }
}

// MARK: - Rendering indicator

/// A two pixel amber light that sweeps across the top edge while a preview renders.
struct RenderingIndicator: View {
    @State private var animate = false
    @State private var visible = false

    var body: some View {
        GeometryReader { geo in
            LinearGradient(
                colors: [.clear, Theme.accent.opacity(0.9), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: max(geo.size.width * 0.3, 1), height: 2)
            .offset(x: animate ? geo.size.width : -geo.size.width * 0.3)
            .opacity(visible ? 1 : 0)
            .onAppear {
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                    animate = true
                }
                withAnimation(.easeIn(duration: 0.18).delay(0.18)) {
                    visible = true
                }
            }
        }
        .frame(height: 2)
        .clipped()
        .allowsHitTesting(false)
    }
}

// MARK: - Geometry helpers

private func canvasFitSize(_ image: CGImage, in canvas: CGSize) -> CGSize {
    let imageWidth = CGFloat(image.width)
    let imageHeight = CGFloat(image.height)
    guard imageWidth > 0, imageHeight > 0, canvas.width > 0, canvas.height > 0 else {
        return .zero
    }
    let available = CGSize(
        width: max(80, canvas.width - 64),
        height: max(80, canvas.height - 100)
    )
    let scale = min(available.width / imageWidth, available.height / imageHeight)
    return CGSize(width: imageWidth * scale, height: imageHeight * scale)
}

private func canvasClampedPan(_ pan: CGSize, image: CGImage, zoom: CGFloat, canvas: CGSize) -> CGSize {
    let fit = canvasFitSize(image, in: canvas)
    let displayWidth = fit.width * zoom
    let displayHeight = fit.height * zoom
    let maxX = max(0, (displayWidth - canvas.width) / 2)
    let maxY = max(0, (displayHeight - canvas.height) / 2)
    return CGSize(
        width: min(max(pan.width, -maxX), maxX),
        height: min(max(pan.height, -maxY), maxY)
    )
}

// MARK: - Scroll wheel support

@MainActor
final class CanvasScrollBox {
    weak var state: AppState?
    weak var window: NSWindow?
    var frame: CGRect = .zero
    var doubleClickAction: (() -> Void)?
    private var isPanning = false
    private var panStart: CGPoint = .zero
    private var panStartOffset: CGSize = .zero
    private var isDraggingSplit = false
    private var splitStartFraction: CGFloat = 0.5
    private var splitStartX: CGFloat = 0
    private var splitDisplayWidth: CGFloat = 1

    /// Handles click-drag panning while the canvas is zoomed. Called from an AppKit local
    /// monitor, so it does not depend on SwiftUI gesture recognition/hit-testing.
    func handlePanEvent(_ event: NSEvent) {
        guard let state, state.hasDocument, let window,
              event.window === window, window.attachedSheet == nil,
              let content = window.contentView else { return }
        let local = content.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: local.x, y: content.bounds.height - local.y)
        let inside = Self.isCanvasPoint(point, content: content)
        guard inside else {
            if event.type == .leftMouseUp { isPanning = false }
            return
        }
        switch event.type {
        case .leftMouseDown:
            if state.compareMode == .split {
                let rect = splitImageRect(state: state, content: content)
                let dividerX = rect.minX + rect.width * state.splitPosition
                if abs(point.x - dividerX) <= 30 {
                    isDraggingSplit = true
                    isPanning = false
                    splitStartFraction = state.splitPosition
                    splitStartX = point.x
                    splitDisplayWidth = max(rect.width, 1)
                    return
                }
                // Away from the divider: allow normal image panning in split mode.
                isDraggingSplit = false
                isPanning = true
                panStart = point
                panStartOffset = state.pan
                return
            }
            isDraggingSplit = false
            guard state.zoom > 1.001 else {
                isPanning = false
                return
            }
            isPanning = true
            panStart = point
            panStartOffset = state.pan
        case .leftMouseDragged:
            if isDraggingSplit {
                let delta = (point.x - splitStartX) / max(splitDisplayWidth, 1)
                state.splitPosition = (splitStartFraction + delta).clamped(to: 0.02...0.98)
                return
            }
            guard isPanning else { return }
            let delta = CGSize(width: point.x - panStart.x, height: point.y - panStart.y)
            let canvasHeight = content.bounds.height - Theme.Layout.topBarHeight
            let canvasWidth = content.bounds.width - Theme.Layout.railWidth - 1
            let proposed = CGSize(
                width: panStartOffset.width + delta.width,
                height: panStartOffset.height - delta.height
            )
            let canvas = CGSize(width: canvasWidth, height: canvasHeight)
            if let image = state.previewImage {
                state.pan = canvasClampedPan(proposed, image: image, zoom: state.zoom, canvas: canvas)
            } else if let info = state.document?.info, info.pixelWidth > 0, info.pixelHeight > 0 {
                // Monitor events can arrive before the preview CGImage is published; clamp from
                // the document aspect ratio instead of dropping the drag.
                let aspect = CGFloat(info.pixelWidth) / CGFloat(info.pixelHeight)
                let available = CGSize(width: max(80, canvas.width - 64), height: max(80, canvas.height - 100))
                var fit = CGSize(width: available.width, height: available.width / aspect)
                if fit.height > available.height {
                    fit = CGSize(width: available.height * aspect, height: available.height)
                }
                let displayWidth = fit.width * state.zoom
                let displayHeight = fit.height * state.zoom
                let maxX = max(0, (displayWidth - canvas.width) / 2)
                let maxY = max(0, (displayHeight - canvas.height) / 2)
                state.pan = CGSize(
                    width: min(max(proposed.width, -maxX), maxX),
                    height: min(max(proposed.height, -maxY), maxY)
                )
            }
        case .leftMouseUp:
            isPanning = false
            isDraggingSplit = false
        default:
            break
        }
    }

    /// Displayed image rect in canvas coordinates (top-left origin), using the preview image when
    /// available and the document aspect otherwise.
    private func splitImageRect(state: AppState, content: NSView) -> CGRect {
        let canvas = CGSize(width: content.bounds.width - Theme.Layout.railWidth - 1,
                            height: content.bounds.height - Theme.Layout.topBarHeight)
        var fit = CGSize.zero
        if let image = state.previewImage {
            fit = canvasFitSize(image, in: canvas)
        } else if let info = state.document?.info, info.pixelWidth > 0, info.pixelHeight > 0 {
            let aspect = CGFloat(info.pixelWidth) / CGFloat(info.pixelHeight)
            let available = CGSize(width: max(80, canvas.width - 64), height: max(80, canvas.height - 100))
            fit = CGSize(width: available.width, height: available.width / aspect)
            if fit.height > available.height {
                fit = CGSize(width: available.height * aspect, height: available.height)
            }
        }
        let size = CGSize(width: fit.width * state.zoom, height: fit.height * state.zoom)
        let center = CGPoint(x: canvas.width / 2 + state.pan.width,
                             y: canvas.height / 2 + state.pan.height)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// Toggles canvas zoom for a double-click inside the canvas area. The event itself is not
    /// consumed (the caller returns it), so other gestures continue to work.
    func handleDoubleClick(_ event: NSEvent) {
        guard event.clickCount == 2,
              let state,
              state.hasDocument,
              let window,
              event.window === window,
              window.attachedSheet == nil,
              let content = window.contentView
        else { return }
        let local = content.convert(event.locationInWindow, from: nil)
        let global = CGPoint(x: local.x, y: content.bounds.height - local.y)
        guard Self.isCanvasPoint(global, content: content) else { return }
        doubleClickAction?()
    }

    /// Canvas hit area in window content coordinates (top-left origin): below the 60 pt top bar
    /// and left of the 328 pt adjustment rail. Using geometry directly avoids relying on a
    /// preference-callback frame that can still be zero when early clicks arrive.
    static func isCanvasPoint(_ point: CGPoint, content: NSView) -> Bool {
        let canvasWidth = content.bounds.width - Theme.Layout.railWidth - 1
        return point.x >= 0 && point.x < canvasWidth
            && point.y >= Theme.Layout.topBarHeight && point.y < content.bounds.height
    }

    /// Returns `nil` when the event was consumed by canvas zoom.
    func handleScroll(_ event: NSEvent) -> NSEvent? {
        guard let state,
              state.hasDocument,
              let window,
              event.window === window,
              window.attachedSheet == nil,
              let content = window.contentView
        else { return event }

        let local = content.convert(event.locationInWindow, from: nil)
        let global = CGPoint(x: local.x, y: content.bounds.height - local.y)
        guard Self.isCanvasPoint(global, content: content) else { return event }

        let raw = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        guard abs(raw) > 0.01 else { return event }

        let sensitivity: CGFloat = event.modifierFlags.contains(.option) ? 0.35 : 1
        let factor = exp(raw * 0.0022 * sensitivity)
        let oldZoom = state.zoom
        let newZoom = (oldZoom * factor).clamped(to: 1...4)
        guard abs(newZoom - oldZoom) > 0.0004 else { return nil }

        if newZoom <= 1.0001 {
            state.zoom = 1
            state.pan = .zero
            return nil
        }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        let ratio = newZoom / oldZoom
        let offset = CGPoint(
            x: global.x - center.x - state.pan.width,
            y: global.y - center.y - state.pan.height
        )
        let proposed = CGSize(
            width: state.pan.width + offset.x * (1 - ratio),
            height: state.pan.height + offset.y * (1 - ratio)
        )
        state.zoom = newZoom
        if let image = state.previewImage {
            state.pan = canvasClampedPan(proposed, image: image, zoom: newZoom, canvas: frame.size)
        }
        return nil
    }
}

// MARK: - Window access

struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class ProbeView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.onWindow = onWindow
        DispatchQueue.main.async {
            if let window = nsView.window { onWindow(window) }
        }
    }
}

// MARK: - Canvas frame preference

struct CanvasFramePreference: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}
