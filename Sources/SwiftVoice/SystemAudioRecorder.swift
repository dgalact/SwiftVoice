import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit

@MainActor
final class SystemAudioRecorder {
    private var stream: SCStream?
    private var output: SystemAudioCaptureOutput?
    private(set) var isRecording = false
    /// Chunks handed to `onChunk` in the current or last session, including
    /// the final one written during `stop()`.
    private(set) var emittedChunkCount = 0

    func start(onChunk: @escaping @Sendable (URL) -> Void) async throws {
        guard !isRecording else { return }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        guard let display = content.displays.first else {
            throw SystemAudioRecordingError.noDisplay
        }

        emittedChunkCount = 0
        let captureOutput = SystemAudioCaptureOutput(onChunk: onChunk)
        let filter = SCContentFilter(
            display: display,
            excludingApplications: [],
            exceptingWindows: []
        )
        let configuration = SCStreamConfiguration()
        configuration.width = 2
        configuration.height = 2
        configuration.capturesAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.excludesCurrentProcessAudio = true

        let stream = SCStream(filter: filter, configuration: configuration, delegate: captureOutput)
        try stream.addStreamOutput(
            captureOutput,
            type: .audio,
            sampleHandlerQueue: captureOutput.queue
        )
        try await stream.startCapture()

        self.stream = stream
        self.output = captureOutput
        self.isRecording = true
    }

    /// Stops capture and flushes the last chunk. Returns false when no audio
    /// arrived at all. State is reset even when stopping fails.
    @discardableResult
    func stop() async throws -> Bool {
        guard isRecording, let stream, let output else { return false }
        isRecording = false
        self.stream = nil
        self.output = nil

        let stopError: Error?
        do {
            try await stream.stopCapture()
            stopError = nil
        } catch {
            stopError = error
        }
        let result = await output.finish()
        emittedChunkCount = result.chunkCount
        if let error = stopError ?? result.error { throw error }
        return result.receivedAudio
    }
}

/// Turns captured system audio into 16 kHz mono WAV chunks for Live Text.
/// All mutable state is touched only on `queue`.
private final class SystemAudioCaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "org.swiftvoice.systemaudio", qos: .userInitiated)
    private var receivedAudio = false
    private var captureError: Error?
    private var chunkCount = 0
    private let onChunk: @Sendable (URL) -> Void
    private var chunkSamples: [Int16] = []
    private var overlapSamples: [Int16] = []
    private var freshSampleCount = 0
    private var silenceSampleCount = 0
    private var chunkHasAudio = false

    private let outputSampleRate = 16_000
    private let minimumChunkSamples = 5 * 16_000
    private let maximumChunkSamples = 10 * 16_000
    private let minimumSilenceSamples = 5_600
    private let overlapSampleCount = 8_000
    private let speechRMSThreshold: Float = 0.006

    init(onChunk: @escaping @Sendable (URL) -> Void) {
        self.onChunk = onChunk
        super.init()
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio, sampleBuffer.isValid, captureError == nil else { return }
        receivedAudio = true
        do {
            try consumeForLiveText(sampleBuffer)
        } catch {
            captureError = error
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Delegate callbacks come on another queue than sample buffers.
        queue.async { [self] in
            if captureError == nil { captureError = error }
        }
    }

    struct Result: Sendable {
        var receivedAudio: Bool
        var chunkCount: Int
        var error: Error?
    }

    func finish() async -> Result {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if captureError == nil {
                    do {
                        try emitFinalChunkIfNeeded()
                    } catch {
                        captureError = error
                    }
                }
                continuation.resume(returning: Result(
                    receivedAudio: receivedAudio,
                    chunkCount: chunkCount,
                    error: captureError
                ))
            }
        }
    }

    private func consumeForLiveText(_ sampleBuffer: CMSampleBuffer) throws {
        guard let formatDescription = sampleBuffer.formatDescription,
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)
        else { return }
        let asbd = asbdPointer.pointee
        let channelCount = max(1, Int(asbd.mChannelsPerFrame))
        let frameCount = sampleBuffer.numSamples
        guard frameCount > 0 else { return }
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isNonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        // Only 32-bit float and 16-bit integer PCM are understood.
        let bytesPerSample = isFloat ? 4 : 2
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              Int(asbd.mBitsPerChannel) == bytesPerSample * 8
        else { return }

        var requiredSize = 0
        var blockBuffer: CMBlockBuffer?
        var status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &requiredSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, requiredSize > 0 else { return }

        let storage = UnsafeMutableRawPointer.allocate(
            byteCount: requiredSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { storage.deallocate() }
        let audioBufferList = storage.bindMemory(to: AudioBufferList.self, capacity: 1)
        status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferList,
            bufferListSize: requiredSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        // Never read past the data the buffers actually hold.
        let samplesPerBuffer = isNonInterleaved ? frameCount : frameCount * channelCount
        let usedBuffers = isNonInterleaved ? min(channelCount, buffers.count) : 1
        guard buffers.count >= usedBuffers,
              buffers.prefix(usedBuffers).allSatisfy({
                  $0.mData != nil && Int($0.mDataByteSize) >= samplesPerBuffer * bytesPerSample
              })
        else { return }
        var mono = [Float](repeating: 0, count: frameCount)

        if isFloat {
            for frame in 0..<frameCount {
                var sum: Float = 0
                if isNonInterleaved {
                    for channel in 0..<min(channelCount, buffers.count) {
                        guard let data = buffers[channel].mData else { continue }
                        sum += data.assumingMemoryBound(to: Float.self)[frame]
                    }
                } else if let data = buffers.first?.mData {
                    let samples = data.assumingMemoryBound(to: Float.self)
                    for channel in 0..<channelCount {
                        sum += samples[(frame * channelCount) + channel]
                    }
                }
                mono[frame] = sum / Float(channelCount)
            }
        } else {
            for frame in 0..<frameCount {
                var sum: Float = 0
                if isNonInterleaved {
                    for channel in 0..<min(channelCount, buffers.count) {
                        guard let data = buffers[channel].mData else { continue }
                        sum += Float(data.assumingMemoryBound(to: Int16.self)[frame]) / 32_768
                    }
                } else if let data = buffers.first?.mData {
                    let samples = data.assumingMemoryBound(to: Int16.self)
                    for channel in 0..<channelCount {
                        sum += Float(samples[(frame * channelCount) + channel]) / 32_768
                    }
                }
                mono[frame] = sum / Float(channelCount)
            }
        }

        let rms = sqrt(mono.reduce(Float.zero) { $0 + ($1 * $1) } / Float(frameCount))
        let factor = max(1, Int((asbd.mSampleRate / Double(outputSampleRate)).rounded()))
        var downsampled: [Int16] = []
        downsampled.reserveCapacity(frameCount / factor)
        for start in stride(from: 0, to: frameCount, by: factor) {
            let end = min(start + factor, frameCount)
            let average = mono[start..<end].reduce(Float.zero, +) / Float(end - start)
            let clamped = max(-1, min(1, average))
            downsampled.append(Int16(clamped * Float(Int16.max)))
        }

        chunkSamples.append(contentsOf: downsampled)
        freshSampleCount += downsampled.count
        if rms >= speechRMSThreshold {
            silenceSampleCount = 0
            chunkHasAudio = true
        } else {
            silenceSampleCount += downsampled.count
        }

        overlapSamples.append(contentsOf: downsampled)
        if overlapSamples.count > overlapSampleCount {
            overlapSamples.removeFirst(overlapSamples.count - overlapSampleCount)
        }

        let reachedPause = freshSampleCount >= minimumChunkSamples
            && silenceSampleCount >= minimumSilenceSamples
        let reachedMaximum = freshSampleCount >= maximumChunkSamples
        if reachedPause || reachedMaximum {
            try emitChunk(addOverlapToNext: reachedMaximum)
        }
    }

    private func emitFinalChunkIfNeeded() throws {
        guard freshSampleCount >= outputSampleRate / 2, chunkHasAudio else { return }
        try emitChunk(addOverlapToNext: false)
    }

    private func emitChunk(addOverlapToNext: Bool) throws {
        guard chunkHasAudio, !chunkSamples.isEmpty else {
            resetChunk(withOverlap: false)
            return
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftvoice-live-\(UUID().uuidString)")
            .appendingPathExtension("wav")
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Double(outputSampleRate),
            channels: 1,
            interleaved: true
        ),
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(chunkSamples.count)
        ) else {
            throw SystemAudioRecordingError.writerSetupFailed
        }
        buffer.frameLength = AVAudioFrameCount(chunkSamples.count)
        guard let destination = buffer.mutableAudioBufferList.pointee.mBuffers.mData else {
            throw SystemAudioRecordingError.writerSetupFailed
        }
        chunkSamples.withUnsafeBytes { source in
            destination.copyMemory(from: source.baseAddress!, byteCount: source.count)
        }
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
        do {
            try file.write(from: buffer)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        chunkCount += 1
        onChunk(url)
        resetChunk(withOverlap: addOverlapToNext)
    }

    private func resetChunk(withOverlap: Bool) {
        chunkSamples = withOverlap ? overlapSamples : []
        freshSampleCount = 0
        silenceSampleCount = 0
        chunkHasAudio = false
    }
}

enum SystemAudioRecordingError: LocalizedError {
    case noDisplay
    case writerSetupFailed

    var errorDescription: String? {
        switch self {
        case .noDisplay:
            return LocalizationManager.shared.string("err_system_no_display")
        case .writerSetupFailed:
            return LocalizationManager.shared.string("err_system_recording")
        }
    }
}
