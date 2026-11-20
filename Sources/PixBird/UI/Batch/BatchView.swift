import SwiftUI
import UniformTypeIdentifiers

/// Batch import / processing screen.
///
/// Left: the queue with thumbnails, metadata, colour-coded status and a fixed footer that
/// switches between idle hint, live progress and the completed summary.
/// Right: the output settings rail (look, format, quality, destination, filename, actions).
struct BatchView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var model: BatchModel

    @State private var isDropTargeted = false
    @State private var isOverflowHovering = false
    @State private var didAutoStartForQA = false

    var body: some View {
        VStack(spacing: 0) {
            header
            HLine()
            HStack(spacing: 0) {
                queueColumn
                VLine()
                BatchSettingsPanel(model: model)
                    .frame(width: Theme.Layout.railWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .tint(Theme.accent)
        .onAppear {
            model.prepareForPresentation()
            autoStartForUIQAIfNeeded()
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay { dropOverlay }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            PBIconButton(
                "chevron.left",
                size: 28,
                tooltip: L.t("batch.back.tooltip")
            ) {
                state.showHome()
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(L.t("batch.title"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    PBChip(
                        BatchMetrics.countLabel(model.totalCount),
                        foreground: model.totalCount > 0 ? Theme.accent : Theme.textSecondary,
                        background: model.totalCount > 0 ? Theme.accentSoft : Color.white.opacity(0.06),
                        border: model.totalCount > 0 ? Theme.accentHairline : .clear
                    )
                }
                Text(headerSubtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            overflowMenu

            PBButton(
                L.t("batch.addPhotos.button"),
                systemImage: "plus",
                kind: .secondary,
                tooltip: model.isRunning
                    ? L.t("batch.addPhotos.tooltip.nextRun")
                    : L.t("batch.addPhotos.tooltip.queue")
            ) {
                model.addFromPanel()
            }

            if model.isRunning {
                PBButton(
                    L.t("batch.cancel.button"),
                    systemImage: "stop.fill",
                    kind: .secondary,
                    tooltip: L.t("batch.cancel.tooltip")
                ) {
                    model.cancel()
                }
            } else {
                PBButton(
                    L.t("batch.start.button"),
                    systemImage: "play.fill",
                    kind: .primary,
                    isEnabled: model.canStart,
                    tooltip: startTooltip
                ) {
                    model.start()
                }
            }
        }
        .padding(.leading, Theme.Layout.leftInset)
        .padding(.trailing, 14)
        .frame(height: Theme.Layout.topBarHeight)
        .background(Theme.window)
    }

    private var headerSubtitle: String {
        if model.isRunning {
            return L.f("batch.header.processing", model.processedCount, model.totalCount)
        }
        if !model.items.isEmpty {
            if model.remainingCount == 0 {
                return L.f("batch.header.allFinished", model.totalCount)
            }
            let total = BatchMetrics.sizeLabel(BatchMetrics.totalBytes(model.items))
            return L.f("batch.header.queued", model.remainingCount, total)
        }
        return L.t("batch.header.tagline")
    }

    private var startTooltip: String {
        if model.items.isEmpty { return L.t("batch.start.tooltip.empty") }
        if model.remainingCount == 0 { return L.t("batch.start.tooltip.allFinished") }
        let key = model.remainingCount == 1
            ? "batch.start.tooltip.count.one"
            : "batch.start.tooltip.count.other"
        return L.f(key, model.remainingCount)
    }

    private var overflowMenu: some View {
        Menu {
            Button(L.t("batch.action.removeFinished")) { model.removeFinished() }
                .disabled(!hasFinishedItems || model.isRunning)
            Button(L.t("batch.action.clearQueue")) { model.clearQueue() }
                .disabled(model.items.isEmpty || model.isRunning)
            Divider()
            Button(L.t("batch.menu.showOutputInFinder")) { model.revealOutput() }
                .disabled(model.lastOutputDirectory == nil)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOverflowHovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOverflowHovering ? Color.white.opacity(0.07) : .clear)
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L.t("batch.menu.queueActions"))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isOverflowHovering = hovering }
        }
    }

    private var hasFinishedItems: Bool {
        model.items.contains { $0.status == .done || $0.status == .failed }
    }

    // MARK: - Queue

    private var queueColumn: some View {
        VStack(spacing: 0) {
            queueMetaBar
            HLine()
            if model.items.isEmpty {
                BatchEmptyState(isDropTargeted: isDropTargeted) {
                    model.addFromPanel()
                }
            } else {
                queueList
            }
            BatchRunFooter(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queueMetaBar: some View {
        HStack(spacing: 7) {
            Text(L.t("batch.queue.title"))
                .font(.pbSectionLabel)
                .tracking(1.3)
                .foregroundStyle(Theme.textTertiary)
            if model.totalCount > 0 {
                separatorDot
                Text(BatchMetrics.countLabel(model.totalCount))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                separatorDot
                Text(BatchMetrics.sizeLabel(BatchMetrics.totalBytes(model.items)))
                    .font(.pbMonoSmall)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 8)
            Text(model.isRunning
                 ? L.t("batch.queue.addingJoinsNextRun")
                 : L.t("batch.queue.processedOneAtATime"))
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var separatorDot: some View {
        Circle()
            .fill(Theme.textTertiary.opacity(0.5))
            .frame(width: 2.5, height: 2.5)
    }

    private var queueList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        HLine()
                            .padding(.leading, 104)
                    }
                    BatchQueueRow(
                        item: item,
                        isRunning: model.isRunning,
                        onRemove: { model.remove(item) },
                        onReveal: {
                            if let output = item.outputURL {
                                NSWorkspace.shared.activateFileViewerSelecting([output])
                            }
                        }
                    )
                }
            }
            .padding(.bottom, 6)
        }
    }

    // MARK: - Drop

    private var dropOverlay: some View {
        Group {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        Theme.accent.opacity(0.85),
                        style: StrokeStyle(lineWidth: 2, dash: [9, 6])
                    )
                    .padding(14)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in fileProviders {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { object, _ in
                if let url = object as URL? {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            lock.lock(); let collected = urls; lock.unlock()
            model.add(urls: collected.sorted { $0.path < $1.path })
        }
        return true
    }

    // MARK: - Debug QA hook

    /// Debug-only: `PIXBIRD_UI_QA=batch-run` (argv files) or `PIXBIRD_UI_QA=batch:run`
    /// (queue from `PIXBIRD_QA_FILES`) auto-starts the batch once the queue is populated,
    /// so the screenshot harness can capture running and completed states.
    private func autoStartForUIQAIfNeeded() {
        #if DEBUG
        guard !didAutoStartForQA else { return }
        let raw = ProcessInfo.processInfo.environment["PIXBIRD_UI_QA"] ?? ""
        guard raw == "batch-run" || raw == "batch:run" else { return }
        didAutoStartForQA = true
        Task { @MainActor in
            // The queue can be populated a moment after the route changes.
            for _ in 0..<50 {
                if !model.items.isEmpty { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard model.canStart else { return }
            // Let the first frame and thumbnails settle before the run begins.
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard model.canStart else { return }
            model.start()
        }
        #endif
    }
}
