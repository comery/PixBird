import SwiftUI

/// Fixed-height footer under the queue. It is always present so the list never jumps when a
/// run starts or finishes: idle hint, live progress, or the completed summary.
struct BatchRunFooter: View {
    @ObservedObject var model: BatchModel

    var body: some View {
        HStack(spacing: 14) {
            if model.isRunning {
                runningContent
            } else if let summary = model.summary {
                summaryContent(summary)
            } else {
                idleContent
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(Color.white.opacity(0.022))
        .overlay(alignment: .top) { HLine() }
    }

    // MARK: Running

    private var runningContent: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    BatchSpinner(tint: Theme.accent, size: 8)
                    Text(L.f("batch.footer.processing", stepNumber, model.totalCount))
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(1.05)
                        .foregroundStyle(Theme.accent)
                }
                Text(model.currentFilename ?? L.t("batch.footer.preparing"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    Text("\(model.processedCount) / \(model.totalCount)")
                        .font(.pbMonoSmall)
                        .foregroundStyle(Theme.textTertiary)
                    Text(BatchMetrics.percentLabel(model.progress))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .frame(width: 38, alignment: .trailing)
                }
                progressBar
            }
            .frame(width: 186)

            PBButton(
                L.t("batch.cancel.button"),
                systemImage: "stop.fill",
                kind: .secondary,
                tooltip: L.t("batch.cancel.tooltip")
            ) {
                model.cancel()
            }
        }
    }

    private var stepNumber: Int {
        min(model.processedCount + 1, max(model.totalCount, 1))
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.09))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Theme.accent.opacity(0.7), Theme.accentBright],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(5, geo.size.width * model.progress))
                    .animation(.easeOut(duration: 0.28), value: model.progress)
            }
        }
        .frame(height: 5)
    }

    // MARK: Completed

    private func summaryContent(_ summary: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: summaryIcon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(summaryTint)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(summary)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(summary)
                Text(summaryDetail)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if model.lastOutputDirectory != nil {
                PBButton(
                    L.t("batch.footer.showInFinder"),
                    systemImage: "folder",
                    kind: .primary,
                    tooltip: L.t("batch.footer.showInFinder.tooltip")
                ) {
                    model.revealOutput()
                }
            }
        }
    }

    /// A cancelled run leaves unprocessed (waiting) photos behind; a completed run does not.
    /// The summary text itself is localized, so don't test it for the English word "Cancelled".
    private var lastRunWasCancelled: Bool {
        model.summary != nil && !model.isRunning && model.remainingCount > 0
    }

    private var summaryIcon: String {
        if model.failedCount > 0 { return "exclamationmark.triangle.fill" }
        if lastRunWasCancelled { return "stop.circle.fill" }
        return "checkmark.circle.fill"
    }

    private var summaryTint: Color {
        if model.failedCount > 0 { return Color(hex: 0xE0704F) }
        if lastRunWasCancelled { return Theme.textSecondary }
        return Color(hex: 0x63C08A)
    }

    private var summaryDetail: String {
        if let directory = model.lastOutputDirectory {
            return L.f("batch.footer.savedTo", (directory.path as NSString).abbreviatingWithTildeInPath)
        }
        return L.t("batch.footer.noFiles")
    }

    // MARK: Idle

    private var idleContent: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Theme.textTertiary)
            Text(idleHint)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if !model.items.isEmpty {
                Text(L.f("batch.footer.queued",
                          model.remainingCount,
                          BatchMetrics.sizeLabel(BatchMetrics.totalBytes(model.items))))
                    .font(.pbMonoSmall)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var idleHint: String {
        if model.items.isEmpty {
            return L.t("batch.footer.idle.empty")
        }
        if model.remainingCount == 0 {
            return L.t("batch.footer.idle.finished")
        }
        return L.t("batch.footer.idle.hint")
    }
}
