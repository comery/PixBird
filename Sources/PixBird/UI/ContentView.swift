import SwiftUI
import UniformTypeIdentifiers

/// Root layout: routes between the library home page, the batch screen and the editor, and owns
/// the global drop target, the error alert and the debug QA hooks.
struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.openSettings) private var openSettings
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            switch state.route {
            case .home:
                HomeView()
            case .batch:
                BatchView(model: state.batch)
            case .cull:
                CullView(model: state.cull)
            case .editor:
                editor
            }
        }
        .background(Theme.window)
        .environment(\.locale, state.language.locale)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            state.handleDrop(providers: providers)
        }
        .alert(
            L.t("error.alertTitle"),
            isPresented: Binding(
                get: { state.errorMessage != nil },
                set: { if !$0 { state.errorMessage = nil } }
            )
        ) {
            Button(L.t("error.ok"), role: .cancel) { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
        .onAppear {
            applyUIQAStateIfNeeded()
        }
        .onChange(of: state.document?.info.filename) { _, _ in
            applyUIQAStateIfNeeded()
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            TopBar()
            HStack(spacing: 0) {
                CanvasView(isDropTargeted: $isDropTargeted)
                if state.hasDocument {
                    VLine()
                    AdjustmentRail()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.22), value: state.hasDocument)
        }
    }

    /// Debug-only hook used by `scripts/test_gui.sh` to reach UI states without Accessibility
    /// permissions (synthetic input events cannot be injected here). Ignored in release builds.
    private func applyUIQAStateIfNeeded() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        guard let raw = environment["PIXBIRD_UI_QA"], !raw.isEmpty else { return }

        if raw == "batch" || raw.hasPrefix("batch:") {
            let files = (environment["PIXBIRD_QA_FILES"] ?? "")
                .split(separator: ":")
                .map { URL(fileURLWithPath: String($0)) }
            state.openBatch(with: files)
            return
        }
        if raw == "home" {
            state.showHome()
            return
        }
        if raw == "cull" || raw.hasPrefix("cull:") {
            state.openCull()
            if let folder = environment["PIXBIRD_QA_FOLDER"], !folder.isEmpty {
                state.cull.importFolder(URL(fileURLWithPath: folder, isDirectory: true))
            }
            return
        }
        if raw == "settings" {
            openSettings()
            return
        }
        if raw.hasPrefix("lang:") {
            if let language = AppLanguage(rawValue: String(raw.dropFirst("lang:".count))) {
                state.setLanguage(language)
            }
            return
        }

        guard state.hasDocument else { return }

        if raw.hasPrefix("ai") {
            // QA hook: ai[:preset][:max] — e.g. "ai", "ai:clean", "ai:clean:max".
            var presetID: String?
            var quality: NeuralQuality?
            for component in raw.split(separator: ":").map(String.init).dropFirst() {
                if let parsed = NeuralQuality(rawValue: component) {
                    quality = parsed
                } else if component == "rawbayer" {
                    state.useRawBayerAI = true
                } else if Preset.preset(id: component) != nil {
                    presetID = component
                }
            }
            if let presetID, let preset = Preset.preset(id: presetID) {
                state.applyPreset(preset)
            }
            state.adjustments.denoiseEnabled = true
            state.adjustments.denoiseMode = .neural
            if let quality {
                state.adjustments.neuralQuality = quality
            }
            return
        }

        var state_ = raw
        if state_.hasPrefix("split") {
            state.compareMode = .split
            state_ = String(state_.dropFirst("split".count))
            if state_.hasPrefix(":") { state_ = String(state_.dropFirst()) }
            if state_.hasPrefix("zoom") {
                state.setZoom(2)
                state_ = String(state_.dropFirst("zoom".count))
                if state_.hasPrefix(":") { state_ = String(state_.dropFirst()) }
            }
        } else if state_.hasPrefix("preset:") {
            state_ = String(state_.dropFirst("preset:".count))
        } else if state_.hasPrefix("zoom") {
            state.setZoom(2)
            state_ = String(state_.dropFirst("zoom".count))
            if state_.hasPrefix(":") { state_ = String(state_.dropFirst()) }
        } else {
            return
        }
        if !state_.isEmpty, let preset = Preset.preset(id: state_) {
            state.applyPreset(preset)
        }
        #endif
    }
}
