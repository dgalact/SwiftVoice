import AppKit
import SwiftUI

@MainActor
final class DictationOverlayManager {
    static let shared = DictationOverlayManager()
    static let enabledKey = "showDictationOverlay"

    private var panel: NSPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var hideTask: Task<Void, Never>?
    private var panelWidth: CGFloat = 220
    private var generation = 0

    var isEnabled: Bool {
        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    private init() {}

    func showRecording(recorder: AudioRecorder) {
        guard isEnabled else {
            // Do not leave an earlier notice on screen during a new dictation.
            hide()
            return
        }
        panelWidth = 220
        presentView(AnyView(DictationOverlayView(recorder: recorder, state: .recording)))
    }

    func showTranscribing(recorder: AudioRecorder) {
        guard isEnabled else {
            // Do not leave an earlier notice on screen during a new dictation.
            hide()
            return
        }
        panelWidth = 220
        presentView(AnyView(DictationOverlayView(recorder: recorder, state: .transcribing)))
    }

    /// Short non-modal notice that disappears by itself. Shown even when the
    /// recording HUD is turned off, because it replaces modal alerts.
    func showMessage(_ text: String, isError: Bool = true, recorder: AudioRecorder, duration: TimeInterval = 2.5) {
        panelWidth = 380
        presentView(AnyView(DictationOverlayView(recorder: recorder, state: .message(text, isError: isError))))
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        guard let panel else { return }
        let hidingGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0.0
        } completionHandler: {
            MainActor.assumeIsolated {
                // A newer show request may have arrived during the fade-out.
                guard DictationOverlayManager.shared.generation == hidingGeneration else { return }
                panel.orderOut(nil)
            }
        }
    }

    private func presentView(_ view: AnyView) {
        hideTask?.cancel()
        hideTask = nil
        generation += 1
        if panel == nil {
            createPanel()
        }

        guard let panel else { return }
        if hostingView == nil {
            let hosting = NSHostingView(rootView: view)
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            hostingView = hosting
        } else {
            hostingView?.rootView = view
        }

        updatePanelPosition()
        panel.alphaValue = 0.0
        panel.orderFront(nil)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1.0
        }
    }

    private func createPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.panel = panel
    }

    private func updatePanelPosition() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let screenFrame = screen.visibleFrame
        let panelHeight: CGFloat = panelWidth > 220 ? 64 : 44
        let x = screenFrame.midX - (panelWidth / 2)
        // Position near top of screen (just below menu bar / notch)
        let y = screenFrame.maxY - panelHeight - 16
        panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: panelHeight), display: true)
    }
}
