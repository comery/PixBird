import AppKit
import SwiftUI

/// Process entry point. Command-line invocations (batch export, self test) never start the GUI.
@main
enum PixBirdMain {
    static func main() {
        if let exitCode = CLI.runIfNeeded() {
            exit(exitCode)
        }
        PixBirdApp.main()
    }
}

struct PixBirdApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppEnvironment.state

    var body: some Scene {
        Window("PixBird", id: "main") {
            ContentView()
                .environmentObject(state)
                .frame(
                    minWidth: 1040, idealWidth: 1340, maxWidth: .infinity,
                    minHeight: 680, idealHeight: 860, maxHeight: .infinity
                )
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1340, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L.t("menu.openPhoto")) {
                    state.presentOpenPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(L.t("menu.openPhotos")) {
                    state.presentOpenPhotosPanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button(L.t("menu.batchProcess")) {
                    state.openBatch()
                }
                .keyboardShortcut("b", modifiers: .command)

                Button(L.t("menu.batchApplyLook")) {
                    state.batchUsingCurrentAdjustments()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(!state.hasDocument)
            }
            CommandGroup(after: .saveItem) {
                Button(L.t("menu.exportPhoto")) {
                    state.presentExportPanel()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!state.hasDocument)

                Divider()

                Button(L.t("menu.closePhoto")) {
                    state.closeDocument()
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(!state.hasDocument)
            }
            CommandGroup(after: .toolbar) {
                Divider()
                Button(L.t("menu.photoLibrary")) { state.showHome() }
                    .keyboardShortcut("l", modifiers: .command)
                Button(L.t("menu.editor")) { state.showEditor() }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(!state.hasDocument)
                Button(L.t("menu.batchProcessShort")) { state.openBatch() }
                    .disabled(state.route == .batch)
            }
            CommandMenu("Image") {
                Button(L.t("menu.resetAll")) {
                    state.resetAdjustments()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!state.hasDocument)

                Button(L.t("menu.toggleBW")) {
                    state.toggleMonochrome()
                }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(!state.hasDocument)

                Divider()

                Button(L.t("menu.zoomIn")) { state.zoomIn() }
                    .keyboardShortcut("+", modifiers: .command)
                Button(L.t("menu.zoomOut")) { state.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button(L.t("menu.fit")) { state.zoomToFit() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
        Settings {
            SettingsView()
                .environmentObject(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let frameDefaultsKey = "PixBird.mainWindowFrame"
    private var observedWindow: NSWindow?
    private var targetFrame: NSRect?
    private var launchDate = Date()
    private var correctionCount = 0
    private var didStartFrameManagement = false
    private var frameSaveWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchDate = Date()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        styleWindows()

        // Bring the window forward once SwiftUI has created it (activation during
        // applicationDidFinishLaunching can happen before the window exists).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.isVisible {
                window.makeKeyAndOrderFront(nil)
            }
            self?.styleWindows()
        }

        startFrameManagement()

        // Test-support hook (also compiled into release): a deterministic window size for GUI
        // capture suites. It is opt-in via PIXBIRD_QA_WINDOW_SIZE and never set by normal use.
        if let spec = ProcessInfo.processInfo.environment["PIXBIRD_QA_WINDOW_SIZE"],
           case let parts = spec.split(separator: "x").map(String.init),
           parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
           width >= 1040, height >= 680 {
            for delay in [0.25, 0.7, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 400 }) else { return }
                    var frame = window.frame
                    frame.size = NSSize(width: width, height: height)
                    window.setFrame(frame, display: true)
                }
            }
        }

        // SwiftUI may re-apply its default size after we set the persisted frame during the first
        // layout pass. Re-apply the target once or twice while the window settles (only during the
        // first second of launch, so later user resizes are never fought).
        for delay in [0.35, 0.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let window = self.observedWindow ?? self.mainWindow(),
                      let target = self.targetFrame, window.frame != target else { return }
                window.setFrame(target, display: true)
            }
        }

        // GUI launch with photo paths (`PixBird photo.jpg`, or several for the batch screen).
        if !CLI.pendingOpenURLs.isEmpty {
            let urls = CLI.pendingOpenURLs
            CLI.pendingOpenURLs = []
            Task { @MainActor in
                AppEnvironment.state.openPhotos(urls: urls)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            // One photo opens the editor; several go straight to the batch screen.
            AppEnvironment.state.openPhotos(urls: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        for window in NSApp.windows where window.isVisible {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveWindowFrame()
    }

    // MARK: - Window frame management

    private func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }
    }

    private func startFrameManagement() {
        guard !didStartFrameManagement else { return }
        didStartFrameManagement = true
        if loadTargetFrame() == nil { targetFrame = nil }
        attachWhenWindowExists(attempt: 0)
    }

    private func attachWhenWindowExists(attempt: Int) {
        guard attempt < 40 else { return }
        if let window = mainWindow() {
            observedWindow = window
            if targetFrame == nil {
                targetFrame = savedFrame() ?? defaultFrame(for: window)
            }
            // Apply the persisted frame once at launch. macOS state restoration is not reliable
            // for this hidden-titlebar SwiftUI window, and the GUI tests (and users) expect the
            // saved/minimum frame to win over the 1340x860 default.
            if let targetFrame, window.frame != targetFrame {
                window.setFrame(targetFrame, display: false)
            }
            correctFrameIfOversized()
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResizeNotification,
                         NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
                center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.handleWindowChange()
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.attachWhenWindowExists(attempt: attempt + 1)
        }
    }

    private func loadTargetFrame() -> NSRect? {
        targetFrame = savedFrame()
        return targetFrame
    }

    private func savedFrame() -> NSRect? {
        guard let string = UserDefaults.standard.string(forKey: Self.frameDefaultsKey) else { return nil }
        let rect = NSRectFromString(string)
        guard rect.width >= 900, rect.height >= 600 else { return nil }
        return rect
    }

    private func defaultFrame(for window: NSWindow) -> NSRect {
        let size = NSSize(width: 1340, height: 860)
        guard let screen = window.screen ?? NSScreen.main else {
            return NSRect(origin: .zero, size: size)
        }
        let visible = screen.visibleFrame
        return NSRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func handleWindowChange() {
        guard let window = observedWindow else { return }
        if Date().timeIntervalSince(launchDate) < 6.0 {
            correctFrameIfOversized()
        }
        scheduleFrameSave()
    }

    /// SwiftUI's `Window` scene can re-size itself to fill the screen shortly after launch (and
    /// again when the app first becomes active). Snap back to the intended frame a bounded number
    /// of times; user resizes after launch are saved and never fought.
    private func correctFrameIfOversized() {
        guard correctionCount < 6, let window = observedWindow, let targetFrame else { return }
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let oversized = window.frame.width >= visible.width - 2 || window.frame.height >= visible.height - 2
        guard oversized else { return }
        window.setFrame(targetFrame, display: true)
        correctionCount += 1
    }

    private func scheduleFrameSave() {
        guard let window = observedWindow, window.frame.width > 400 else { return }
        targetFrame = window.frame
        frameSaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.saveWindowFrame()
        }
        frameSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: workItem)
    }

    private func saveWindowFrame() {
        guard let window = observedWindow ?? mainWindow(), window.frame.width > 400 else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.frameDefaultsKey)
    }

    // MARK: - Styling

    private func styleWindows() {
        for window in NSApp.windows {
            // Hidden titlebar + full-bleed content: background dragging can swallow clicks on
            // the custom top-bar controls, so dragging the window is left to the titlebar area.
            window.isMovableByWindowBackground = false
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(calibratedWhite: 0.06, alpha: 1)
            window.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
