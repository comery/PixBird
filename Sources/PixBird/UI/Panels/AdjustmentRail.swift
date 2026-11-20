import SwiftUI

/// The right-hand adjustment rail: presets, live histogram, adjustment groups and photo info.
struct AdjustmentRail: View {
    @EnvironmentObject private var state: AppState

    @State private var showDenoise = true
    @State private var showLight = true
    @State private var showColour = true
    @State private var showDetail = true

    var body: some View {
        VStack(spacing: 0) {
            railHeader
            HLine()
            ZStack(alignment: .bottom) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        presets
                        sectionRule
                        if state.showHistogram {
                            HistogramView(histogram: state.histogram)
                            sectionRule
                        }
                        adjustments
                        sectionRule
                        footer
                    }
                    .padding(.bottom, 26)
                }

                LinearGradient(
                    colors: [Theme.panel.opacity(0), Theme.panel],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
            }
        }
        .frame(width: Theme.Layout.railWidth)
        .background(Theme.panel)
    }

    // MARK: Header

    private var railHeader: some View {
        HStack(spacing: 8) {
            Text(L.t("editor.rail.title"))
                .font(.pbSectionLabel)
                .tracking(1.4)
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 6)
            Text(currentLookName)
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(state.selectedPresetID == nil ? Theme.textTertiary : Theme.textSecondary)
                .lineLimit(1)
            PBIconButton(
                "arrow.counterclockwise",
                isEnabled: !state.adjustments.isNeutral,
                size: 24,
                tooltip: L.t("editor.rail.reset.tooltip")
            ) {
                state.resetAdjustments()
            }
        }
        .padding(.leading, Theme.Layout.railPadding)
        .padding(.trailing, 8)
        .frame(height: 44)
    }

    private var currentLookName: String {
        guard let id = state.selectedPresetID, let preset = Preset.preset(id: id) else {
            return L.t("editor.rail.custom")
        }
        return preset.localizedName
    }

    // MARK: Presets

    private var presets: some View {
        VStack(alignment: .leading, spacing: 0) {
            RailHeader(title: L.t("editor.rail.presets"))
            PresetGrid()
                .padding(.horizontal, Theme.Layout.railPadding)
                .padding(.top, 2)
                .padding(.bottom, 13)
        }
    }

    // MARK: Adjustment groups

    private var adjustments: some View {
        VStack(spacing: 0) {
            RailSection(L.t("editor.section.denoise"), isExpanded: $showDenoise) {
                if state.adjustments.denoiseMode == .neural, state.isNeuralDenoiseAvailable {
                    AIDenoiseBadge()
                }
            } content: {
                denoiseContent
            }

            sectionRule

            RailSection(L.t("editor.section.light"), isExpanded: $showLight) {
                ForEach(lightSliders, id: \.title) { slider($0) }
            }

            sectionRule

            RailSection(L.t("editor.section.colour"), isExpanded: $showColour) {
                ForEach(colourSliders, id: \.title) { slider($0) }
                monochromeRow
            }

            sectionRule

            RailSection(L.t("editor.section.detail"), isExpanded: $showDetail) {
                ForEach(detailSliders, id: \.title) { slider($0) }
            }
        }
    }

    // MARK: Denoise

    @ViewBuilder
    private var denoiseContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            DenoiseModeControl(
                selection: denoiseSelection,
                isNeuralAvailable: state.isNeuralDenoiseAvailable,
                onSelect: selectDenoise
            )
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.bottom, 4)

            if state.adjustments.denoiseMode == .neural {
                if state.isNeuralDenoiseAvailable {
                    slider(aiStrengthSlider, enabled: state.adjustments.denoiseEnabled)
                    slider(aiDetailSlider, enabled: state.adjustments.denoiseEnabled)
                    AIQualityControl(
                        selection: qualityBinding,
                        isStandardAvailable: state.isNeuralDenoiseAvailable,
                        isMaxAvailable: state.isNeuralMaxDenoiseAvailable,
                        isProAvailable: state.isNeuralProDenoiseAvailable
                    )
                    if state.adjustments.neuralQuality == .pro {
                        aiProCaption
                    }
                    if state.document?.info.isRAW == true {
                        RawBayerRow(
                            isOn: $state.useRawBayerAI,
                            isAvailable: state.isRawBayerAvailable
                        )
                    }
                    aiNote(isUnavailable: false)
                } else {
                    aiNote(isUnavailable: true)
                    slider(aiStrengthSlider, enabled: false)
                }
            } else {
                ForEach(denoiseSliders, id: \.title) { spec in
                    slider(spec, enabled: state.adjustments.denoiseEnabled)
                }
            }
        }
    }

    private var aiDetailSlider: RailSlider {
        RailSlider(
            title: L.t("editor.denoise.ai.detail"),
            range: 0...100,
            keyPath: \.detailPreserve,
            format: integerFormat
        )
    }

    private var aiStrengthSlider: RailSlider {
        RailSlider(
            title: L.t("editor.denoise.ai.strength"),
            range: 0...100,
            keyPath: \.neuralStrength,
            format: integerFormat
        )
    }

    private func aiNote(isUnavailable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isUnavailable ? "exclamationmark.triangle.fill" : "sparkles")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(isUnavailable ? Theme.textTertiary : Theme.accent.opacity(0.85))
                .padding(.top, 1.5)
            Text(isUnavailable ? L.t("editor.denoise.ai.unavailable.tooltip") : L.t("editor.denoise.ai.note"))
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1.5)
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.top, 2)
    }

    private var aiProCaption: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(Theme.accent.opacity(0.85))
                .padding(.top, 1.5)
            Text(L.t("editor.denoise.ai.pro.caption"))
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1.5)
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.top, 2)
    }

    private var denoiseSelection: DenoiseSelection {
        if !state.adjustments.denoiseEnabled { return .off }
        return state.adjustments.denoiseMode == .neural ? .ai : .fast
    }

    private func selectDenoise(_ selection: DenoiseSelection) {
        switch selection {
        case .off:
            if state.adjustments.denoiseEnabled {
                state.adjustments.denoiseEnabled = false
            }
        case .fast:
            if state.adjustments.denoiseMode != .fast {
                state.adjustments.denoiseMode = .fast
            }
            if !state.adjustments.denoiseEnabled {
                state.adjustments.denoiseEnabled = true
            }
        case .ai:
            guard state.isNeuralDenoiseAvailable else { return }
            if state.adjustments.denoiseMode != .neural {
                state.adjustments.denoiseMode = .neural
            }
            if !state.adjustments.denoiseEnabled {
                state.adjustments.denoiseEnabled = true
            }
        }
    }

    private var monochromeRow: some View {
        HStack(spacing: 8) {
            Text(L.t("editor.monochrome"))
                .font(.pbLabel)
                .foregroundStyle(state.adjustments.monochrome ? Theme.textPrimary : Theme.textSecondary)
            Spacer(minLength: 8)
            PBToggle(isOn: monochromeBinding)
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .frame(height: 28)
        .padding(.top, 2)
        .help(L.t("editor.monochrome.tooltip"))
    }

    private var sectionRule: some View {
        HLine()
            .padding(.horizontal, Theme.Layout.railPadding)
            .padding(.vertical, 4)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let info = state.document?.info {
                VStack(spacing: 5) {
                    infoRow(L.t("editor.info.dimensions"), "\(info.dimensionsLabel) px")
                    infoRow(L.t("editor.info.file"), fileSummary(info))
                    if let camera = info.cameraModel, !camera.isEmpty {
                        infoRow(L.t("editor.info.camera"), camera)
                    }
                    if let lens = info.lensModel, !lens.isEmpty {
                        infoRow(L.t("editor.info.lens"), lens)
                    }
                    if let captured = info.capturedAt {
                        infoRow(L.t("editor.info.captured"), captured.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            PBButton(
                L.t("editor.rail.resetAll"),
                systemImage: "arrow.counterclockwise",
                kind: .secondary,
                isEnabled: !state.adjustments.isNeutral,
                tooltip: L.t("editor.rail.resetAll.buttonTooltip")
            ) {
                state.resetAdjustments()
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Theme.Layout.railPadding)
        .padding(.top, 12)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    private func fileSummary(_ info: PhotoInfo) -> String {
        let ext = info.url.pathExtension.uppercased()
        let type = info.isRAW ? "RAW" : (ext.isEmpty ? L.t("editor.info.imageType") : ext)
        if info.fileSizeLabel.isEmpty { return type }
        return "\(type) · \(info.fileSizeLabel)"
    }

    // MARK: Bindings

    private var qualityBinding: Binding<NeuralQuality> {
        Binding(
            get: { state.adjustments.neuralQuality },
            set: { quality in
                guard isNeuralQualityAvailable(quality) else { return }
                if state.adjustments.neuralQuality != quality {
                    state.adjustments.neuralQuality = quality
                }
            }
        )
    }

    private func isNeuralQualityAvailable(_ quality: NeuralQuality) -> Bool {
        switch quality {
        case .standard: return state.isNeuralDenoiseAvailable
        case .max: return state.isNeuralMaxDenoiseAvailable
        case .pro: return state.isNeuralProDenoiseAvailable
        }
    }

    private var monochromeBinding: Binding<Bool> {
        Binding(
            get: { state.adjustments.monochrome },
            set: { state.adjustments.monochrome = $0 }
        )
    }

    private func binding(for spec: RailSlider) -> Binding<Double> {
        Binding(
            get: { state.adjustments[keyPath: spec.keyPath] },
            set: { state.adjustments[keyPath: spec.keyPath] = $0 }
        )
    }

    private func slider(_ spec: RailSlider, enabled: Bool = true) -> some View {
        PBSliderRow(
            title: spec.title,
            range: spec.range,
            neutralValue: Adjustments.neutral[keyPath: spec.keyPath],
            bipolar: spec.bipolar,
            step: spec.step,
            isEnabled: enabled,
            format: spec.format,
            value: binding(for: spec)
        )
    }

    // MARK: Slider catalogue

    private var denoiseSliders: [RailSlider] {
        [
            RailSlider(title: L.t("editor.slider.luminance"), range: 0...100, keyPath: \.luminanceNR,
                       format: integerFormat),
            RailSlider(title: L.t("editor.slider.chroma"), range: 0...100, keyPath: \.chromaNR,
                       format: integerFormat),
            RailSlider(title: L.t("editor.slider.detail"), range: 0...100, keyPath: \.detailPreserve,
                       format: integerFormat)
        ]
    }

    private var lightSliders: [RailSlider] {
        [
            RailSlider(title: L.t("editor.slider.exposure"), range: -4...4, keyPath: \.exposure, bipolar: true,
                       step: 0.01, format: exposureFormat),
            RailSlider(title: L.t("editor.slider.contrast"), range: -100...100, keyPath: \.contrast, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.highlights"), range: -100...100, keyPath: \.highlights, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.shadows"), range: -100...100, keyPath: \.shadows, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.whites"), range: -100...100, keyPath: \.whites, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.blacks"), range: -100...100, keyPath: \.blacks, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.clarity"), range: -100...100, keyPath: \.clarity, bipolar: true,
                       format: signedFormat)
        ]
    }

    private var colourSliders: [RailSlider] {
        [
            RailSlider(title: L.t("editor.slider.temp"), range: -100...100, keyPath: \.temperature, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.tint"), range: -100...100, keyPath: \.tint, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.vibrance"), range: -100...100, keyPath: \.vibrance, bipolar: true,
                       format: signedFormat),
            RailSlider(title: L.t("editor.slider.saturation"), range: -100...100, keyPath: \.saturation, bipolar: true,
                       format: signedFormat)
        ]
    }

    private var detailSliders: [RailSlider] {
        [
            RailSlider(title: L.t("editor.slider.amount"), range: 0...100, keyPath: \.sharpenAmount,
                       format: integerFormat),
            RailSlider(title: L.t("editor.slider.radius"), range: 0.5...3.0, keyPath: \.sharpenRadius,
                       step: 0.01, format: radiusFormat)
        ]
    }
}

// MARK: - Format helpers

private func integerFormat(_ value: Double) -> String {
    String(format: "%.0f", value)
}

private func signedFormat(_ value: Double) -> String {
    if abs(value) < 0.5 { return "0" }
    return String(format: "%+.0f", value)
}

private func exposureFormat(_ value: Double) -> String {
    if abs(value) < 0.005 { return "0.00" }
    return String(format: "%+.2f", value)
}

private func radiusFormat(_ value: Double) -> String {
    String(format: "%.2f", value)
}

private struct RailSlider {
    let title: String
    let range: ClosedRange<Double>
    let keyPath: WritableKeyPath<Adjustments, Double>
    var bipolar: Bool = false
    var step: Double = 1
    let format: (Double) -> String
}
