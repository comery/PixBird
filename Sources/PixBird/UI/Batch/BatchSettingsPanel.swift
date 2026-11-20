import SwiftUI

/// Right-hand batch settings rail: look, encoding, destination, filename and queue actions.
struct BatchSettingsPanel: View {
    @ObservedObject var model: BatchModel
    @EnvironmentObject private var state: AppState

    private let presetColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            railHeader
            HLine()
            ZStack(alignment: .bottom) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        presets
                        rule
                        encoding
                        rule
                        destination
                        filename
                        overwriteRow
                        rule
                        outputSummary
                        rule
                        actions
                    }
                    .padding(.bottom, 24)
                }
                .disabled(model.isRunning)
                .opacity(model.isRunning ? 0.72 : 1)

                LinearGradient(
                    colors: [Theme.panel.opacity(0), Theme.panel],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }

    // MARK: Header

    private var railHeader: some View {
        HStack(spacing: 8) {
            Text(L.t("batch.settings.title"))
                .font(.pbSectionLabel)
                .tracking(1.4)
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 6)
            if model.isRunning {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7.5, weight: .semibold))
                    Text(L.t("batch.settings.nextRun"))
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.8)
                }
                .foregroundStyle(Theme.textTertiary)
                .help(L.t("batch.settings.nextRun.tooltip"))
            } else {
                Text(currentLookName)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, Theme.Layout.railPadding)
        .padding(.trailing, 10)
        .frame(height: 44)
    }

    private var currentLookName: String {
        guard let id = model.settings.presetID, let preset = Preset.preset(id: id) else {
            return L.t("batch.settings.currentLook")
        }
        return preset.localizedName
    }

    // MARK: Presets

    private var presets: some View {
        VStack(alignment: .leading, spacing: 0) {
            RailHeader(title: L.t("batch.settings.presets"))
            LazyVGrid(columns: presetColumns, spacing: 6) {
                ForEach(Preset.builtIn) { preset in
                    presetTile(preset)
                }
                currentLookTile
            }
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.top, 2)
            .padding(.bottom, 12)
        }
    }

    private func presetTile(_ preset: Preset) -> some View {
        let isSelected = model.settings.presetID == preset.id
        return HoverButton(action: { model.settings.applyPreset(preset) }) { hover in
            VStack(spacing: 4) {
                Image(systemName: preset.symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(preset.localizedName)
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .foregroundStyle(tileText(isSelected: isSelected, hover: hover))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tileBackground(isSelected: isSelected, hover: hover))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(tileBorder(isSelected: isSelected, hover: hover), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help("\(preset.localizedName) — \(preset.localizedSummary)")
        .accessibilityLabel(preset.localizedName)
        .accessibilityValue(isSelected ? L.t("batch.a11y.selected") : "")
    }

    private var currentLookTile: some View {
        let isSelected = model.settings.presetID == nil
        return HoverButton(action: applyCurrentEditorLook) { hover in
            VStack(spacing: 4) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 12, weight: .medium))
                Text(L.t("batch.settings.currentLook"))
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .foregroundStyle(tileText(isSelected: isSelected, hover: hover))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tileBackground(isSelected: isSelected, hover: hover))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(tileBorder(isSelected: isSelected, hover: hover), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .help(L.t("batch.settings.currentLook.tooltip"))
        .accessibilityLabel(L.t("batch.settings.currentLook"))
        .accessibilityValue(isSelected ? L.t("batch.a11y.selected") : "")
    }

    private func applyCurrentEditorLook() {
        model.settings.presetID = state.selectedPresetID
        model.settings.adjustments = state.adjustments
    }

    private func tileText(isSelected: Bool, hover: Bool) -> Color {
        if isSelected { return Theme.accent }
        return hover ? Theme.textPrimary : Theme.textSecondary
    }

    private func tileBackground(isSelected: Bool, hover: Bool) -> Color {
        if isSelected { return Theme.accentSoft }
        return hover ? Color.white.opacity(0.075) : Color.white.opacity(0.035)
    }

    private func tileBorder(isSelected: Bool, hover: Bool) -> Color {
        if isSelected { return Theme.accentHairline }
        return hover ? Theme.hairlineStrong : Theme.hairline
    }

    // MARK: Encoding

    private var encoding: some View {
        VStack(alignment: .leading, spacing: 0) {
            RailHeader(title: L.t("batch.settings.format"))
            BatchSegmentedControl(
                options: ExportFormat.allCases.map {
                    BatchSegmentOption(
                        id: $0.rawValue,
                        title: $0.displayName,
                        tooltip: $0.supportsQuality
                            ? L.f("batch.settings.format.lossy", $0.displayName)
                            : L.f("batch.settings.format.lossless", $0.displayName)
                    )
                },
                selection: formatBinding
            )
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.bottom, 6)

            qualityRow
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var qualityRow: some View {
        if model.settings.format.supportsQuality {
            PBSliderRow(
                title: L.t("batch.settings.quality"),
                range: 0.4...1,
                neutralValue: 0.92,
                step: 0.01,
                format: { BatchMetrics.qualityLabel($0) },
                value: qualityBinding
            )
            .help(L.t("batch.settings.quality.tooltip"))
        } else {
            HStack(spacing: 8) {
                Text(L.t("batch.settings.quality"))
                    .font(.pbLabel)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 64, alignment: .leading)
                Text(L.t("batch.settings.lossless"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                Spacer(minLength: 0)
                Text("100%")
                    .font(.pbValue)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 42, alignment: .trailing)
            }
            .frame(height: 26)
            .padding(.horizontal, Theme.Layout.railPadding)
        }
    }

    // MARK: Destination

    private var destination: some View {
        VStack(alignment: .leading, spacing: 0) {
            RailHeader(title: L.t("batch.settings.destination"))
            BatchSegmentedControl(
                options: [
                    BatchSegmentOption(
                        id: "sources",
                        title: L.t("batch.settings.destination.sources"),
                        tooltip: L.t("batch.settings.destination.sources.tooltip")
                    ),
                    BatchSegmentOption(
                        id: "custom",
                        title: L.t("batch.settings.destination.custom"),
                        tooltip: L.t("batch.settings.destination.custom.tooltip")
                    )
                ],
                selection: destinationBinding
            )
            .padding(.horizontal, Theme.Layout.railPadding)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 9, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 1)
                Text(model.resolvedOutputFolderLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(model.resolvedOutputFolderLabel)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.top, 7)

            HStack(spacing: 8) {
                BatchRailButton(L.t("batch.settings.destination.choose"), systemImage: "folder.badge.plus") {
                    model.chooseDestinationFolder()
                }
                if model.settings.destinationFolder != nil {
                    PBIconButton(
                        "arrow.uturn.backward",
                        size: Theme.Layout.buttonHeight,
                        tooltip: L.t("batch.settings.destination.reset.tooltip")
                    ) {
                        model.useSourceFolders()
                    }
                }
            }
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.top, 7)
            .padding(.bottom, 12)
        }
    }

    // MARK: Filename

    private var filename: some View {
        VStack(alignment: .leading, spacing: 6) {
            RailHeader(title: L.t("batch.settings.filename"))
            TextField("-PixBird", text: suffixBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            model.settings.suffixWarning == nil
                                ? Theme.hairline
                                : Color(hex: 0xE0704F).opacity(0.6),
                            lineWidth: 1
                        )
                )
                .padding(.horizontal, Theme.Layout.railPadding)
                .help(L.t("batch.settings.filename.tooltip"))

            suffixHint
                .padding(.horizontal, Theme.Layout.railPadding)
        }
        .padding(.bottom, 10)
    }

    private var suffixHint: some View {
        HStack(alignment: .top, spacing: 5) {
            if let warning = model.settings.suffixWarning {
                // Core owns and localizes the suffix warnings (empty / cleaned / shortened).
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 8.5))
                    .padding(.top, 1)
                Text(warning)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(warning)
            } else if let preview = suffixPreview {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 8, weight: .semibold))
                    .padding(.top, 1)
                Text(preview)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(preview)
            } else {
                Text(L.f("batch.settings.filename.example", exampleFilename))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 9.5))
        .foregroundStyle(
            model.settings.suffixWarning == nil ? Theme.textTertiary : Color(hex: 0xE0704F)
        )
    }

    private var trimmedSuffix: String {
        model.settings.suffix.trimmingCharacters(in: .whitespaces)
    }

    private var exampleFilename: String {
        "daylight\(trimmedSuffix).\(model.settings.format.fileExtension)"
    }

    private var suffixPreview: String? {
        guard let first = model.items.first else { return nil }
        let base = first.url.deletingPathExtension().lastPathComponent
        return "\(base)\(trimmedSuffix).\(model.settings.format.fileExtension)"
    }

    // MARK: Overwrite

    private var overwriteRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L.t("batch.settings.overwrite"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(model.settings.overwriteExisting
                     ? L.t("batch.settings.overwrite.on")
                     : L.t("batch.settings.overwrite.off"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 6)
            PBToggle(isOn: overwriteBinding)
                .help(L.t("batch.settings.overwrite.tooltip"))
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.vertical, 10)
    }

    // MARK: Output summary

    private var outputSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(L.t("batch.settings.output"))
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 6)
                Text(model.settings.format.displayName)
                    .font(.pbMonoSmall)
                    .foregroundStyle(Theme.accent.opacity(0.85))
            }
            Text(outputSummaryMain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(outputSummaryDetail)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.028))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.vertical, 12)
    }

    private var outputSummaryMain: String {
        guard !model.items.isEmpty else { return L.t("batch.settings.output.empty") }
        var parts = [BatchMetrics.countLabel(model.totalCount), model.settings.format.displayName]
        if let mp = BatchMetrics.megapixelsLabel(model.items) {
            parts.append(mp)
        }
        return parts.joined(separator: " · ")
    }

    private var outputSummaryDetail: String {
        var parts: [String] = []
        if model.settings.format.supportsQuality {
            parts.append(L.f("batch.settings.output.quality", BatchMetrics.qualityLabel(model.settings.quality)))
        } else {
            parts.append(L.t("batch.settings.output.lossless"))
        }
        parts.append(trimmedSuffix.isEmpty
                     ? L.t("batch.settings.output.noSuffix")
                     : L.f("batch.settings.output.suffix", trimmedSuffix))
        parts.append(model.settings.destinationFolder == nil
                     ? L.t("batch.settings.output.nextToOriginals")
                     : L.t("batch.settings.output.customFolder"))
        parts.append(model.settings.overwriteExisting
                     ? L.t("batch.settings.output.overwriteOn")
                     : L.t("batch.settings.output.numberDuplicates"))
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 8) {
            BatchRailButton(
                L.t("batch.action.removeFinished"),
                systemImage: "checkmark.circle",
                isEnabled: hasFinishedItems && !model.isRunning
            ) {
                model.removeFinished()
            }
            BatchRailButton(
                L.t("batch.action.clearQueue"),
                systemImage: "trash",
                isEnabled: !model.items.isEmpty && !model.isRunning,
                destructive: true
            ) {
                model.clearQueue()
            }
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.top, 12)
    }

    private var hasFinishedItems: Bool {
        model.items.contains { $0.status == .done || $0.status == .failed }
    }

    private var rule: some View {
        HLine()
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.vertical, 2)
    }

    // MARK: Bindings

    private var formatBinding: Binding<String> {
        Binding(
            get: { model.settings.format.rawValue },
            set: { raw in
                guard let format = ExportFormat(rawValue: raw) else { return }
                model.settings.format = format
            }
        )
    }

    private var qualityBinding: Binding<Double> {
        Binding(
            get: { model.settings.quality },
            set: { model.settings.quality = min(max($0, 0.4), 1) }
        )
    }

    private var destinationBinding: Binding<String> {
        Binding(
            get: { model.settings.destinationFolder == nil ? "sources" : "custom" },
            set: { selection in
                if selection == "sources" {
                    model.useSourceFolders()
                } else if model.settings.destinationFolder == nil {
                    model.chooseDestinationFolder()
                }
            }
        )
    }

    private var suffixBinding: Binding<String> {
        Binding(
            get: { model.settings.suffix },
            set: { model.settings.suffix = $0 }
        )
    }

    private var overwriteBinding: Binding<Bool> {
        Binding(
            get: { model.settings.overwriteExisting },
            set: { model.settings.overwriteExisting = $0 }
        )
    }
}
