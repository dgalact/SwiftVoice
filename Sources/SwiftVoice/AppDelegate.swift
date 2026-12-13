import AppKit
import ApplicationServices
import AVFoundation
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum RecordingMode {
        case pushToTalk
        case continuous
        case systemAudio
    }

    private let recorder = AudioRecorder()
    private let systemAudioRecorder = SystemAudioRecorder()
    private let transcriber = WhisperTranscriber()
    private let dictionaryStore = DictionaryStore()
    private let liveTranscriptionWindow = LiveTranscriptionWindowController()
    private var liveProcessingTask: Task<Void, Never>?
    private var livePreviewTask: Task<Void, Never>?
    private var settingsWindowController: SettingsWindowController?
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var permissionRetryTimer: Timer?
    private var isHotkeyKeyDown = false
    /// Set by the event tap when it swallows the push-to-talk key-down, so the
    /// matching key-up is swallowed too and nothing else is.
    private var pushToTalkKeyConsumed = false
    private var liveSessionID: UUID?
    private var liveChunksReceived = 0
    private var recordingMode: RecordingMode?
    private var lastTranscription: String?
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var microphoneMenuItem: NSMenuItem!
    private var toggleMenuItem: NSMenuItem!
    private var systemAudioMenuItem: NSMenuItem!
    private var copyLastTextMenuItem: NSMenuItem!
    private var showLiveTextMenuItem: NSMenuItem!
    private var settingsMenuItem: NSMenuItem!
    private var quitMenuItem: NSMenuItem!
    private var isBusy = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "SwiftVoiceIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
        buildMenu()
        LoginItemManager.applySavedPreference()
        requestPermissions()
        installPushToTalkWhenAuthorized()
        refreshConfigurationStatus()
        ParakeetEngine.shared.warmUpIfPossible()
        recorder.prewarm()

        LocalizationManager.shared.$language
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        HotkeyManager.shared.$hotkey
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        HotkeyManager.shared.$continuousHotkey
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLocalizedMenuTitles()
            }
            .store(in: &cancellables)

        HotkeyManager.shared.$systemAudioHotkey
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateLocalizedMenuTitles()
            }
            .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        WhisperServerManager.shared.stopImmediately()
        permissionRetryTimer?.invalidate()
        if let eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
        }
        eventTap = nil
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showSettings()
        return true
    }

    private var aboutMenuItem: NSMenuItem!

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = MenuBarIcon.make()
        statusItem.button?.image?.accessibilityDescription = "SwiftVoice"

        let loc = LocalizationManager.shared
        let menu = NSMenu()
        menu.delegate = self
        statusMenuItem = NSMenuItem(title: loc.string("menu_checking"), action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        microphoneMenuItem = NSMenuItem(title: loc.string("menu_mic_detecting"), action: nil, keyEquivalent: "")
        microphoneMenuItem.submenu = NSMenu()
        menu.addItem(microphoneMenuItem)
        menu.addItem(.separator())

        toggleMenuItem = NSMenuItem(
            title: "\(loc.string("menu_continuous_start")): \(HotkeyManager.shared.continuousHotkey.displayString)",
            action: #selector(toggleRecording),
            keyEquivalent: ""
        )
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        systemAudioMenuItem = NSMenuItem(
            title: "\(loc.string("menu_system_audio_start")): \(HotkeyManager.shared.systemAudioHotkey.displayString)",
            action: #selector(toggleSystemAudioRecording),
            keyEquivalent: ""
        )
        systemAudioMenuItem.target = self
        menu.addItem(systemAudioMenuItem)

        copyLastTextMenuItem = NSMenuItem(
            title: loc.string("menu_copy_last"),
            action: #selector(copyLastText),
            keyEquivalent: ""
        )
        copyLastTextMenuItem.target = self
        copyLastTextMenuItem.isEnabled = false
        menu.addItem(copyLastTextMenuItem)

        showLiveTextMenuItem = NSMenuItem(
            title: loc.string("menu_show_live_text"),
            action: #selector(showLiveText),
            keyEquivalent: ""
        )
        showLiveTextMenuItem.target = self
        showLiveTextMenuItem.isEnabled = false
        menu.addItem(showLiveTextMenuItem)

        menu.addItem(.separator())
        settingsMenuItem = NSMenuItem(
            title: loc.string("menu_settings"),
            action: #selector(showSettings),
            keyEquivalent: ","
        )
        settingsMenuItem.target = self
        menu.addItem(settingsMenuItem)

        quitMenuItem = NSMenuItem(title: loc.string("menu_quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitMenuItem)
        statusItem.menu = menu
        refreshMicrophoneMenu()
    }

    private func updateLocalizedMenuTitles() {
        let loc = LocalizationManager.shared
        settingsMenuItem?.title = loc.string("menu_settings")
        quitMenuItem?.title = loc.string("menu_quit")
        copyLastTextMenuItem?.title = loc.string("menu_copy_last")
        showLiveTextMenuItem?.title = loc.string("menu_show_live_text")
        if !recorder.isRecording && !systemAudioRecorder.isRecording && !isBusy {
            toggleMenuItem?.title = "\(loc.string("menu_continuous_start")): \(HotkeyManager.shared.continuousHotkey.displayString)"
            systemAudioMenuItem?.title = "\(loc.string("menu_system_audio_start")): \(HotkeyManager.shared.systemAudioHotkey.displayString)"
        }
        refreshMicrophoneMenu()
        refreshConfigurationStatus()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMicrophoneMenu()
    }

    private func requestPermissions() {
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func installPushToTalkWhenAuthorized() {
        if installPushToTalk() {
            permissionRetryTimer?.invalidate()
            permissionRetryTimer = nil
            return
        }

        permissionRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.installPushToTalk() else { return }
                self.permissionRetryTimer?.invalidate()
                self.permissionRetryTimer = nil
            }
        }
    }

    @discardableResult
    private func installPushToTalk() -> Bool {
        guard eventTap == nil, AXIsProcessTrusted() else {
            return eventTap != nil
        }

        let callback: CGEventTapCallBack = { proxy, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let eventTap = delegate.eventTap {
                    CGEvent.tapEnable(tap: eventTap, enable: true)
                }
                // Key-up events may have been lost while the tap was off.
                Task { @MainActor in delegate.resyncHeldHotkey() }
                return Unmanaged.passUnretained(event)
            }

            let hotkeyManager = HotkeyManager.shared
            guard !hotkeyManager.isCapturing else {
                return Unmanaged.passUnretained(event)
            }
            let hotkey = hotkeyManager.hotkey
            let continuousHotkey = hotkeyManager.continuousHotkey
            let systemAudioHotkey = hotkeyManager.systemAudioHotkey
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

            if type == .keyDown,
               code == 53,
               delegate.recordingMode == .continuous || delegate.recordingMode == .systemAudio {
                Task { @MainActor in delegate.stopToggleRecording() }
                return nil
            }

            if !systemAudioHotkey.isModifierOnly,
               type == .keyDown,
               code == systemAudioHotkey.keyCode,
               AppDelegate.modifiersMatch(event.flags, hotkey: systemAudioHotkey) {
                if !isRepeat {
                    Task { @MainActor in delegate.toggleSystemAudioRecording() }
                }
                return nil
            }

            if systemAudioHotkey.isModifierOnly,
               type == .flagsChanged,
               code == systemAudioHotkey.keyCode,
               AppDelegate.modifierIsPressed(code: code, flags: event.flags) {
                Task { @MainActor in delegate.toggleSystemAudioRecording() }
                return nil
            }

            if !continuousHotkey.isModifierOnly,
               type == .keyDown,
               code == continuousHotkey.keyCode,
               AppDelegate.modifiersMatch(event.flags, hotkey: continuousHotkey) {
                if !isRepeat {
                    Task { @MainActor in delegate.toggleContinuousRecording() }
                }
                return nil
            }

            if continuousHotkey.isModifierOnly,
               type == .flagsChanged,
               code == continuousHotkey.keyCode,
               AppDelegate.modifierIsPressed(code: code, flags: event.flags) {
                Task { @MainActor in delegate.toggleContinuousRecording() }
                return nil
            }

            if hotkey.isModifierOnly {
                if type == .flagsChanged, code == hotkey.keyCode {
                    // Left and right modifiers are told apart by their device
                    // bits, so pressing the other side does not end recording.
                    let isPressed = AppDelegate.modifierIsPressed(code: code, flags: event.flags)
                    Task { @MainActor in
                        delegate.handlePushToTalk(isPressed: isPressed)
                    }
                    return nil
                }
            } else {
                if type == .keyDown, code == hotkey.keyCode,
                   delegate.pushToTalkKeyConsumed
                    || AppDelegate.modifiersMatch(event.flags, hotkey: hotkey) {
                    delegate.pushToTalkKeyConsumed = true
                    Task { @MainActor in
                        delegate.handlePushToTalk(isPressed: true)
                    }
                    return nil
                } else if type == .keyUp, code == hotkey.keyCode, delegate.pushToTalkKeyConsumed {
                    // Only the release of a press we swallowed is ours; a
                    // plain Space typed while the hotkey is ⌥Space goes through.
                    delegate.pushToTalkKeyConsumed = false
                    Task { @MainActor in
                        delegate.handlePushToTalk(isPressed: false)
                    }
                    return nil
                }
            }

            return Unmanaged.passUnretained(event)
        }

        let mask = CGEventMask(
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue)
        )

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        eventTapSource = source
        return true
    }

    private func handlePushToTalk(isPressed: Bool) {
        guard isPressed != isHotkeyKeyDown else { return }
        isHotkeyKeyDown = isPressed

        if isPressed {
            guard !recorder.isRecording, !systemAudioRecorder.isRecording, !isBusy else { return }
            startRecording(mode: .pushToTalk)
        } else if recorder.isRecording, recordingMode == .pushToTalk {
            stopAndTranscribe()
        }
    }

    /// After the event tap was disabled by the system, key-ups may have been
    /// lost: release push-to-talk if its key is no longer held.
    private func resyncHeldHotkey() {
        guard isHotkeyKeyDown else { return }
        let hotkey = HotkeyManager.shared.hotkey
        let held: Bool
        if hotkey.isModifierOnly {
            held = Self.modifierIsPressed(
                code: hotkey.keyCode,
                flags: CGEventSource.flagsState(.hidSystemState)
            )
        } else {
            held = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(hotkey.keyCode))
        }
        if !held {
            pushToTalkKeyConsumed = false
            handlePushToTalk(isPressed: false)
        }
    }

    @objc private func toggleRecording() {
        toggleContinuousRecording()
    }

    private func toggleContinuousRecording() {
        guard !isBusy else { return }

        if recorder.isRecording, recordingMode == .continuous {
            stopAndTranscribe()
        } else if !recorder.isRecording && !systemAudioRecorder.isRecording {
            startRecording(mode: .continuous)
        }
    }

    private func stopToggleRecording() {
        // While system audio capture is still starting (isBusy), Esc must not
        // race the start task.
        guard !isBusy, recordingMode == .continuous || recordingMode == .systemAudio else { return }
        stopAndTranscribe()
    }

    @objc private func toggleSystemAudioRecording() {
        guard !isBusy else { return }

        if systemAudioRecorder.isRecording, recordingMode == .systemAudio {
            stopAndTranscribe()
        } else if !recorder.isRecording && !systemAudioRecorder.isRecording {
            startSystemAudioRecording()
        }
    }

    private func startSystemAudioRecording() {
        guard transcriber.isConfigured else {
            presentConfigurationError()
            return
        }

        isBusy = true
        liveProcessingTask = nil
        let sessionID = UUID()
        liveSessionID = sessionID
        liveChunksReceived = 0
        DictationOverlayManager.shared.liveText.reset()
        liveTranscriptionWindow.prepare(
            stopHint: HotkeyManager.shared.systemAudioHotkey.displayString
        )
        showLiveTextMenuItem.isEnabled = true
        setState(
            title: LocalizationManager.shared.string("live_loading"),
            symbol: "ellipsis.circle"
        )
        Task { [self] in
            do {
                guard let modelPath = UserDefaults.standard.string(forKey: Settings.modelPathKey),
                      !modelPath.isEmpty else {
                    throw DictationError.missingConfiguration
                }
                try await systemAudioRecorder.start { [weak self] url in
                    Task { @MainActor in
                        guard let self else {
                            try? FileManager.default.removeItem(at: url)
                            return
                        }
                        self.enqueueLiveChunk(url, modelPath: modelPath, session: sessionID)
                    }
                }
                recordingMode = .systemAudio
                toggleMenuItem.isEnabled = false
                systemAudioMenuItem.title = LocalizationManager.shared.string("menu_system_audio_stop")
                liveTranscriptionWindow.begin()
                DictationOverlayManager.shared.showRecording(recorder: recorder)
                setState(
                    title: LocalizationManager.shared.string("menu_system_audio_recording"),
                    symbol: "waveform.circle.fill"
                )
                try await WhisperServerManager.shared.start(modelPath: modelPath)
            } catch {
                _ = try? await systemAudioRecorder.stop()
                recordingMode = nil
                liveSessionID = nil
                await WhisperServerManager.shared.stop()
                showError("SwiftVoice", details: error.localizedDescription)
                liveTranscriptionWindow.finish()
                finishTranscriptionUI()
            }
            isBusy = false
        }
    }

    private var isDictationConfigured: Bool {
        switch DictationSettings.engine {
        case .parakeet: return ParakeetEngine.shared.isConfigured
        case .whisper: return transcriber.isConfigured
        }
    }

    private func startRecording(mode: RecordingMode) {
        guard isDictationConfigured else {
            presentConfigurationError()
            return
        }

        do {
            try recorder.start()
            DictationSounds.playStart()
            if DictationSettings.engine == .parakeet {
                ParakeetEngine.shared.warmUpIfPossible()
            }
            if DictationSettings.aiCleanupEnabled {
                TextCleanup.prewarm()
            }
            recordingMode = mode
            systemAudioMenuItem.isEnabled = false
            DictationOverlayManager.shared.liveText.reset()
            DictationOverlayManager.shared.showRecording(recorder: recorder)
            startLivePreview()
            let loc = LocalizationManager.shared
            if mode == .continuous {
                toggleMenuItem.title = loc.string("menu_continuous_stop")
            }
            setState(title: loc.string("menu_recording"), symbol: "waveform.circle.fill")
        } catch {
            showError(LocalizationManager.shared.string("err_rec_failed"), details: error.localizedDescription)
        }
    }

    private func stopAndTranscribe() {
        if recordingMode == .systemAudio {
            stopSystemAudioAndTranscribe()
            return
        }

        stopLivePreview()
        guard let recording = recorder.stop() else {
            recordingMode = nil
            DictationOverlayManager.shared.hide()
            finishTranscriptionUI()
            return
        }
        DictationSounds.playStop()
        recordingMode = nil
        transcribe(
            recording,
            dictionary: dictionaryStore.entries,
            preserveDiagnosticAudio: true,
            copyToPasteboard: false
        )
    }

    private func stopSystemAudioAndTranscribe() {
        guard systemAudioRecorder.isRecording else { return }
        recordingMode = nil
        isBusy = true
        toggleMenuItem.isEnabled = false
        systemAudioMenuItem.isEnabled = false
        DictationOverlayManager.shared.showTranscribing(recorder: recorder)
        let loc = LocalizationManager.shared
        setState(
            title: loc.string("menu_transcribing"),
            symbol: "ellipsis.circle"
        )

        Task {
            do {
                guard try await systemAudioRecorder.stop() else {
                    throw DictationError.emptyTranscription
                }
                liveTranscriptionWindow.showProcessing()
                // Wait until every chunk the recorder emitted (the final one
                // is written during stop) has been queued, then for the queue.
                let deadline = Date().addingTimeInterval(2)
                while liveChunksReceived < systemAudioRecorder.emittedChunkCount, Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                await liveProcessingTask?.value
                liveSessionID = nil
                let text = liveTranscriptionWindow.model.text
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw DictationError.emptyTranscription }

                let translatedText = await liveTranscriptionWindow.finishTranslation()
                let finalText = translatedText ?? text

                lastTranscription = finalText
                copyLastTextMenuItem.isEnabled = true
                copyTextToPasteboard(finalText)
                try await TextInjector.insert(finalText, restoreClipboard: false)
                liveTranscriptionWindow.finish()
                await WhisperServerManager.shared.stop()
                DictationOverlayManager.shared.hide()
                finishTranscriptionUI()
            } catch {
                liveSessionID = nil
                await WhisperServerManager.shared.stop()
                showError("SwiftVoice", details: error.localizedDescription)
                DictationOverlayManager.shared.hide()
                liveTranscriptionWindow.finish()
                finishTranscriptionUI()
            }
        }
    }

    private func enqueueLiveChunk(_ url: URL, modelPath: String, session: UUID) {
        // A chunk that arrives after its session ended must not start
        // whisper-server again.
        guard session == liveSessionID else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        liveChunksReceived += 1
        let previous = liveProcessingTask
        liveProcessingTask = Task { [weak self] in
            await previous?.value
            guard let self else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            defer { try? FileManager.default.removeItem(at: url) }
            guard session == liveSessionID else { return }
            do {
                let raw = try await WhisperServerManager.shared.transcribe(
                    audioURL: url,
                    modelPath: modelPath,
                    prompt: ""
                )
                let text = try transcriber.prepareServerResult(raw)
                liveTranscriptionWindow.append(text)
            } catch {
                liveTranscriptionWindow.model.status = error.localizedDescription
            }
        }
    }

    private func transcribe(
        _ recording: Recording,
        dictionary: [DictionaryEntry],
        preserveDiagnosticAudio: Bool,
        copyToPasteboard: Bool
    ) {
        isBusy = true
        toggleMenuItem.isEnabled = false
        systemAudioMenuItem.isEnabled = false
        DictationOverlayManager.shared.showTranscribing(recorder: recorder)
        let loc = LocalizationManager.shared
        setState(title: loc.string("menu_transcribing"), symbol: "ellipsis.circle")

        Task {
            do {
                guard recording.duration >= 0.5 else {
                    throw DictationError.recordingTooShort
                }
                if preserveDiagnosticAudio {
                    preserveDiagnosticRecording(recording.url)
                }
                let started = Date()
                let raw = try await recognize(recording.url, dictionary: dictionary)
                let recognized = Date()
                // Numbers last: fillers removed by the cleanup no longer split them
                // ("двадцать ээ пять"), and the AI cleanup sees the words, not "25000".
                let text = DictationSettings.formatNumbers(
                    await TextCleanup.clean(raw, useAI: DictationSettings.aiCleanupEnabled)
                )
                NSLog(
                    "SwiftVoice: %@ %.2fs audio, recognition %.2fs, cleanup %.2fs",
                    DictationSettings.engine.rawValue,
                    recording.duration,
                    recognized.timeIntervalSince(started),
                    Date().timeIntervalSince(recognized)
                )
                lastTranscription = text
                copyLastTextMenuItem.isEnabled = true
                DictationOverlayManager.shared.hide()
                if copyToPasteboard {
                    copyTextToPasteboard(text)
                }
                try await TextInjector.insert(text, restoreClipboard: !copyToPasteboard)
                setState(title: loc.string("menu_ready"), symbol: "checkmark.circle")
            } catch {
                reportDictationError(error)
            }

            try? FileManager.default.removeItem(at: recording.url)
            finishTranscriptionUI()
        }
    }

    /// While recording, re-recognizes the latest audio about every 0.4 s and
    /// shows it in the HUD. The inserted text still comes from the full
    /// recording after the hotkey is released.
    private func startLivePreview() {
        stopLivePreview()
        guard DictationSettings.engine == .parakeet,
              DictationSettings.livePreview,
              DictationOverlayManager.shared.isEnabled
        else { return }

        livePreviewTask = Task { [weak self] in
            var lastFrames = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self,
                      let audio = self.recorder.liveSnapshot(),
                      audio.totalFrames != lastFrames,
                      Double(audio.samples.count) >= audio.sampleRate * 0.5
                else { continue }
                lastFrames = audio.totalFrames
                let text = await ParakeetEngine.shared.previewTranscribe(
                    audio,
                    language: DictationSettings.language
                )
                guard !Task.isCancelled, self.recorder.isRecording,
                      let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty
                else { continue }
                let live = DictationOverlayManager.shared.liveText
                live.text = DictationSettings.formatNumbers(text)
                live.isTruncated = audio.isTruncated
            }
        }
    }

    private func stopLivePreview() {
        livePreviewTask?.cancel()
        livePreviewTask = nil
    }

    private func recognize(_ url: URL, dictionary: [DictionaryEntry]) async throws -> String {
        let language = DictationSettings.language
        switch DictationSettings.engine {
        case .whisper:
            return try await transcriber.transcribe(url, dictionary: dictionary, language: language)
        case .parakeet:
            let raw = try await ParakeetEngine.shared.transcribe(
                url,
                language: language,
                dictionary: dictionary
            )
            let text = WhisperTranscriber.normalize(
                raw.trimmingCharacters(in: .whitespacesAndNewlines),
                with: dictionary
            )
            guard !text.isEmpty else { throw DictationError.emptyTranscription }
            return text
        }
    }

    /// Dictation problems that need no user action are shown in the HUD
    /// instead of a modal alert; permission and setup problems stay modal.
    private func reportDictationError(_ error: Error) {
        switch error as? DictationError {
        case .recordingTooShort:
            DictationOverlayManager.shared.hide()
        case .emptyTranscription, .transcriptionFailed, .recordingFailed:
            DictationSounds.playError()
            DictationOverlayManager.shared.showMessage(
                error.localizedDescription,
                recorder: recorder
            )
        case .accessibilityPermissionMissing, .microphonePermissionMissing, .missingConfiguration:
            DictationOverlayManager.shared.hide()
            showError("SwiftVoice", details: error.localizedDescription)
        case nil:
            DictationSounds.playError()
            DictationOverlayManager.shared.showMessage(
                error.localizedDescription,
                recorder: recorder,
                duration: 4
            )
        }
    }

    private func finishTranscriptionUI() {
        let loc = LocalizationManager.shared
        isBusy = false
        toggleMenuItem.isEnabled = true
        systemAudioMenuItem.isEnabled = true
        toggleMenuItem.title = "\(loc.string("menu_continuous_start")): \(HotkeyManager.shared.continuousHotkey.displayString)"
        systemAudioMenuItem.title = "\(loc.string("menu_system_audio_start")): \(HotkeyManager.shared.systemAudioHotkey.displayString)"
        refreshConfigurationStatus()
    }

    @objc private func copyLastText() {
        guard let lastTranscription else { return }
        copyTextToPasteboard(lastTranscription)
    }

    @objc private func showLiveText() {
        liveTranscriptionWindow.present()
    }

    private func copyTextToPasteboard(_ text: String) {
        // Same-device only: dictated text does not go to Universal Clipboard.
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
    }

    /// The hotkey's modifiers must match exactly: ⌘⌥B is not ⌘B.
    nonisolated static func modifiersMatch(_ flags: CGEventFlags, hotkey: Hotkey) -> Bool {
        let required = hotkey.modifierFlags
        return required.contains(.command) == flags.contains(.maskCommand)
            && required.contains(.option) == flags.contains(.maskAlternate)
            && required.contains(.control) == flags.contains(.maskControl)
            && required.contains(.shift) == flags.contains(.maskShift)
    }

    /// Device-dependent modifier bits (IOKit NX_DEVICE*KEYMASK): tell the
    /// left key from the right one.
    nonisolated static func modifierIsPressed(code: UInt16, flags: CGEventFlags) -> Bool {
        let raw = flags.rawValue
        switch code {
        case 59: return raw & 0x0000_0001 != 0      // left control
        case 62: return raw & 0x0000_2000 != 0      // right control
        case 56: return raw & 0x0000_0002 != 0      // left shift
        case 60: return raw & 0x0000_0004 != 0      // right shift
        case 55: return raw & 0x0000_0008 != 0      // left command
        case 54: return raw & 0x0000_0010 != 0      // right command
        case 58: return raw & 0x0000_0020 != 0      // left option
        case 61: return raw & 0x0000_0040 != 0      // right option
        case 63: return flags.contains(.maskSecondaryFn)
        default: return false
        }
    }

    @objc private func showSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(dictionary: dictionaryStore)
        }
        settingsWindowController?.present()
    }

    /// Keeps the last dictation as latest.wav only when the user enabled it
    /// in Settings; otherwise removes any copy left by earlier versions. A
    /// failure here never costs the dictation itself.
    private func preserveDiagnosticRecording(_ sourceURL: URL) {
        let destination = DictationSettings.lastRecordingURL
        try? FileManager.default.removeItem(at: destination)
        guard DictationSettings.keepLastRecording else { return }
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: sourceURL, to: destination)
        } catch {
            NSLog("SwiftVoice: could not keep last recording: %@", error.localizedDescription)
        }
    }

    @objc private func selectModel() {
        let loc = LocalizationManager.shared
        let panel = NSOpenPanel()
        panel.title = loc.string("dlg_choose_model")
        panel.allowedContentTypes = []
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            UserDefaults.standard.set(url.path, forKey: Settings.modelPathKey)
            refreshConfigurationStatus()
        }
    }

    @objc private func selectInputDevice(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else { return }
        do {
            try AudioDevices.setDefaultInputDevice(AudioDeviceID(number.uint32Value))
            refreshMicrophoneMenu()
        } catch {
            showError("SwiftVoice", details: error.localizedDescription)
        }
    }

    private func refreshMicrophoneMenu() {
        let loc = LocalizationManager.shared
        let devices = AudioDevices.inputDevices()
        let active = AudioDevices.defaultInputDevice()
        microphoneMenuItem?.title = "\(loc.string("menu_mic_prefix")) \(active?.name ?? loc.string("menu_mic_unknown"))"

        let submenu = NSMenu()
        if devices.isEmpty {
            let empty = NSMenuItem(title: loc.string("menu_mic_unknown"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for device in devices {
                let item = NSMenuItem(
                    title: device.name,
                    action: #selector(selectInputDevice(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = NSNumber(value: device.id)
                item.state = device.id == active?.id ? .on : .off
                submenu.addItem(item)
            }
        }
        microphoneMenuItem?.submenu = submenu
    }

    private func refreshConfigurationStatus() {
        let loc = LocalizationManager.shared
        if isDictationConfigured {
            setState(title: loc.string("menu_ready"), symbol: "waveform.circle")
        } else {
            setState(title: loc.string("err_missing_config"), symbol: "exclamationmark.circle")
        }
    }

    private func setState(title: String, symbol: String) {
        statusMenuItem?.title = title
        statusItem?.button?.image = MenuBarIcon.make(isRecording: symbol == "waveform.circle.fill")
        statusItem?.button?.image?.accessibilityDescription = title
    }

    private func presentConfigurationError() {
        let loc = LocalizationManager.shared
        showError(
            "SwiftVoice",
            details: loc.string("err_missing_config")
        )
    }

    private func showError(_ message: String, details: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        alert.alertStyle = .warning
        alert.runModal()
    }
}

@MainActor
enum DictationSounds {
    static func playStart() { play("Tink") }
    static func playStop() { play("Pop") }
    static func playError() { play("Funk") }

    private static func play(_ name: String) {
        guard DictationSettings.playSounds, let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = 0.4
        sound.stop()
        sound.play()
    }
}
