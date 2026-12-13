@preconcurrency import AVFoundation
import Combine
import Foundation

@MainActor
final class AudioRecorder: ObservableObject {
    private var audioEngine: AVAudioEngine?
    private var tapState: AudioTapState?
    private var startTime: Date?
    private(set) var recordingURL: URL?
    @Published var audioLevel: Float = 0.0
    @Published var isRecording = false

    /// Engine kept prepared between dictations (only without voice processing),
    /// so pressing the hotkey does not pay engine setup time.
    private var preparedEngine: AVAudioEngine?
    private var preparedDeviceID: UInt32?
    private var configurationObserver: NSObjectProtocol?
    /// Set when the device configuration changed during a recording.
    private var preparedEngineIsStale = false

    /// Builds the input engine ahead of the first dictation.
    func prewarm() {
        guard !isRecording,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              !wantsVoiceProcessing else { return }
        _ = try? reusableEngine()
    }

    private var wantsVoiceProcessing: Bool {
        DictationSettings.echoCancellation && !AudioDevices.isCurrentInputBluetoothOrHeadset()
    }

    private func reusableEngine() throws -> AVAudioEngine {
        let deviceID = AudioDevices.defaultInputDevice().map { UInt32($0.id) }
        if let preparedEngine, preparedDeviceID == deviceID, !preparedEngineIsStale,
           Self.formatMatchesHardware(preparedEngine) {
            return preparedEngine
        }
        discardPreparedEngine()
        let engine = AVAudioEngine()
        _ = engine.inputNode
        engine.prepare()
        preparedEngine = engine
        preparedDeviceID = deviceID
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isRecording {
                    // Rebuilt once the current recording is stopped.
                    self.preparedEngineIsStale = true
                } else {
                    self.discardPreparedEngine()
                }
            }
        }
        return engine
    }

    private func discardPreparedEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        preparedEngine?.stop()
        preparedEngine = nil
        preparedDeviceID = nil
        preparedEngineIsStale = false
    }

    /// A prepared engine whose input format no longer matches the hardware
    /// (for example AirPods switching to the headset profile) must not be reused:
    /// installing a tap with a stale format raises an Objective-C exception.
    private static func formatMatchesHardware(_ engine: AVAudioEngine) -> Bool {
        let hardware = engine.inputNode.inputFormat(forBus: 0)
        let output = engine.inputNode.outputFormat(forBus: 0)
        return hardware.sampleRate > 0
            && hardware.sampleRate == output.sampleRate
            && hardware.channelCount == output.channelCount
    }

    func start() throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw DictationError.microphonePermissionMissing
        }

        stopEngine()
        let requestedAt = Date()

        let engine: AVAudioEngine
        if wantsVoiceProcessing {
            // Voice processing (echo cancellation) takes seconds to initialize
            // and changes the input format, so it gets a fresh engine each time.
            discardPreparedEngine()
            engine = AVAudioEngine()
            try? engine.inputNode.setVoiceProcessingEnabled(true)
        } else {
            engine = try reusableEngine()
        }
        let inputNode = engine.inputNode

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftvoice-\(UUID().uuidString)")
            .appendingPathExtension("wav")

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            discardPreparedEngine()
            throw DictationError.recordingFailed
        }

        let file = try AVAudioFile(forWriting: url, settings: inputFormat.settings)
        let tapState = AudioTapState(file: file, requestedAt: requestedAt)
        let tapHandler = Self.makeTapHandler(state: tapState) { [weak self] level in
            Task { @MainActor [weak self] in
                self?.audioLevel = level
            }
        }

        do {
            // macOS 27 variant that reports a failed tap instead of raising.
            try inputNode.__installTap(
                onBus: 0,
                bufferSize: 1024,
                format: inputFormat,
                error: (),
                block: tapHandler
            )
        } catch {
            tapState.finish()
            try? FileManager.default.removeItem(at: url)
            discardPreparedEngine()
            throw error
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            tapState.finish()
            try? FileManager.default.removeItem(at: url)
            discardPreparedEngine()
            throw error
        }

        self.audioEngine = engine
        self.tapState = tapState
        self.recordingURL = url
        self.startTime = Date()
        self.isRecording = true
    }

    /// Recent audio of the running recording, for the live preview.
    func liveSnapshot() -> LiveAudio? {
        guard isRecording else { return nil }
        return tapState?.liveSnapshot()
    }

    /// Always ends the recording, even when the system already stopped the
    /// engine (device change mid-dictation); what was captured is returned.
    func stop() -> Recording? {
        guard isRecording else { return nil }

        isRecording = false
        let duration = startTime.map { Date().timeIntervalSince($0) } ?? 0

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            tapState?.finish()
            releaseEngine(engine)
        } else {
            tapState?.finish()
        }

        self.audioEngine = nil
        self.tapState = nil
        self.audioLevel = 0.0

        guard let recordingURL else { return nil }
        self.recordingURL = nil
        return Recording(url: recordingURL, duration: duration)
    }

    private func releaseEngine(_ engine: AVAudioEngine) {
        let wasRunning = engine.isRunning
        engine.stop()
        if engine === preparedEngine {
            if wasRunning && !preparedEngineIsStale {
                engine.prepare()
            } else {
                discardPreparedEngine()
            }
        } else {
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
    }

    private func stopEngine() {
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            releaseEngine(engine)
        }
        audioEngine = nil
        tapState?.finish()
        tapState = nil
        isRecording = false
        audioLevel = 0.0
    }

    nonisolated private static func makeTapHandler(
        state: AudioTapState,
        updateLevel: @escaping @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            state.process(buffer: buffer, updateLevel: updateLevel)
        }
    }
}

private final class AudioTapState: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.swiftvoice.audiowrite", qos: .userInitiated)
    private var file: AVAudioFile?
    private let requestedAt: Date
    private var loggedFirstBuffer = false

    /// Mono copy of the most recent audio for the live preview, bounded to
    /// `liveWindowSeconds`. Guarded by `liveLock` (written on the audio thread).
    private let liveLock = NSLock()
    private var liveSamples: [Float] = []
    private var liveSampleRate: Double = 0
    private var liveTotalFrames = 0
    static let liveWindowSeconds: Double = 20

    init(file: AVAudioFile, requestedAt: Date) {
        self.file = file
        self.requestedAt = requestedAt
    }

    func process(buffer: AVAudioPCMBuffer, updateLevel: @Sendable (Float) -> Void) {
        if !loggedFirstBuffer {
            loggedFirstBuffer = true
            NSLog(
                "SwiftVoice: first audio %.3fs after hotkey, %d ch",
                Date().timeIntervalSince(requestedAt),
                Int(buffer.format.channelCount)
            )
        }
        if let channelData = buffer.floatChannelData?[0] {
            let frameLength = Int(buffer.frameLength)
            var sum: Float = 0.0
            for index in 0..<frameLength {
                let sample = channelData[index]
                sum += sample * sample
            }
            let rms = sqrt(sum / Float(max(1, frameLength)))
            updateLevel(max(0.0, min(1.0, rms * 6.0)))
        }

        appendLive(buffer)

        guard let bufferCopy = buffer.copy() as? AVAudioPCMBuffer else { return }
        queue.async { [weak self] in
            guard let file = self?.file else { return }
            try? file.write(from: bufferCopy)
        }
    }

    private func appendLive(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let channels = Int(buffer.format.channelCount)
        let length = Int(buffer.frameLength)
        guard channels > 0, length > 0 else { return }
        var mono = [Float](repeating: 0, count: length)
        let scale = 1 / Float(channels)
        for channel in 0..<channels {
            let samples = data[channel]
            for i in 0..<length { mono[i] += samples[i] * scale }
        }

        liveLock.lock()
        defer { liveLock.unlock() }
        liveSampleRate = buffer.format.sampleRate
        liveSamples.append(contentsOf: mono)
        liveTotalFrames += length
        let limit = Int(liveSampleRate * Self.liveWindowSeconds)
        if liveSamples.count > limit + 48_000 {
            liveSamples.removeFirst(liveSamples.count - limit)
        }
    }

    /// Latest audio (at most the live window) and whether older audio was dropped.
    func liveSnapshot() -> LiveAudio? {
        liveLock.lock()
        defer { liveLock.unlock() }
        guard liveSampleRate > 0, !liveSamples.isEmpty else { return nil }
        let limit = Int(liveSampleRate * Self.liveWindowSeconds)
        let samples = liveSamples.count > limit ? Array(liveSamples.suffix(limit)) : liveSamples
        return LiveAudio(
            samples: samples,
            sampleRate: liveSampleRate,
            totalFrames: liveTotalFrames,
            isTruncated: liveTotalFrames > samples.count
        )
    }

    func finish() {
        // Runs on the writer queue so in-flight writes finish and no block
        // reads `file` while it is released.
        queue.sync { file = nil }
    }
}

struct LiveAudio: Sendable {
    let samples: [Float]
    let sampleRate: Double
    let totalFrames: Int
    let isTruncated: Bool
}

struct Recording {
    let url: URL
    let duration: TimeInterval
}

enum DictationError: LocalizedError {
    case recordingFailed
    case microphonePermissionMissing
    case recordingTooShort
    case missingConfiguration
    case transcriptionFailed(String)
    case emptyTranscription
    case accessibilityPermissionMissing

    var errorDescription: String? {
        let loc = LocalizationManager.shared
        switch self {
        case .recordingFailed:
            return loc.string("err_rec_failed")
        case .microphonePermissionMissing:
            return loc.string("err_mic_perm")
        case .recordingTooShort:
            return loc.string("err_rec_short")
        case .missingConfiguration:
            return loc.string("err_missing_config")
        case let .transcriptionFailed(details):
            return "\(loc.string("err_transcription_failed")) \(details)"
        case .emptyTranscription:
            return loc.string("err_empty_transcription")
        case .accessibilityPermissionMissing:
            return loc.string("err_acc_perm")
        }
    }
}
