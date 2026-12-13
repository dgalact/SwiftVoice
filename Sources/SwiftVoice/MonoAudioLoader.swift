import AVFoundation
import Foundation

enum MonoAudioLoader {
    /// Reads any PCM file, averages all channels and resamples to 16 kHz mono Float32.
    /// Done here because the voice-processing input (e.g. 9 channels on MacBook
    /// microphones) is downmixed to silence by generic converters.
    static func load16kMono(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sourceFormat = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0,
              let source = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frames)
        else { return [] }
        try file.read(into: source)

        let channels = Int(sourceFormat.channelCount)
        let length = Int(source.frameLength)
        guard let monoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sourceFormat.sampleRate,
            channels: 1,
            interleaved: false
        ), let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: frames),
           let channelData = source.floatChannelData
        else { return [] }

        let output = mono.floatChannelData![0]
        let scale = 1 / Float(channels)
        for i in 0..<length {
            var sum: Float = 0
            for c in 0..<channels { sum += channelData[c][i] }
            output[i] = sum * scale
        }
        mono.frameLength = AVAudioFrameCount(length)

        if sourceFormat.sampleRate == 16_000 {
            return Array(UnsafeBufferPointer(start: output, count: length))
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: monoFormat, to: targetFormat)
        else { return [] }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue

        let capacity = AVAudioFrameCount(Double(length) * 16_000 / sourceFormat.sampleRate) + 1024
        guard let target = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return [] }
        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: target, error: &conversionError) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return mono
        }
        if status == .error, let conversionError { throw conversionError }
        return Array(UnsafeBufferPointer(start: target.floatChannelData![0], count: Int(target.frameLength)))
    }
}
