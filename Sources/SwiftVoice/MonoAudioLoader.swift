import AVFoundation
import Foundation

enum MonoAudioLoader {
    private static let chunkFrames: AVAudioFrameCount = 65_536

    /// Reads any PCM file in chunks, downmixes to mono and resamples to 16 kHz
    /// Float32. Done here because the voice-processing input (e.g. 9 channels on
    /// MacBook microphones) is downmixed to silence by generic converters.
    ///
    /// Downmix: channels are averaged only over channels that carry signal, so
    /// speech on one channel of a multichannel interface is not attenuated by
    /// the silent ones. Memory stays bounded to the mono 16 kHz result.
    static func load16kMono(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let sourceFormat = file.processingFormat
        guard file.length > 0,
              let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sourceFormat.sampleRate,
                channels: 1,
                interleaved: false
              ),
              let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16_000,
                channels: 1,
                interleaved: false
              )
        else { return [] }

        let activeChannels = try activeChannelIndices(file)
        file.framePosition = 0

        let needsResampling = sourceFormat.sampleRate != 16_000
        let converter = needsResampling ? AVAudioConverter(from: monoFormat, to: targetFormat) : nil
        converter?.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        if needsResampling && converter == nil { return [] }

        var result: [Float] = []
        result.reserveCapacity(Int(Double(file.length) * 16_000 / sourceFormat.sampleRate) + 1024)

        guard let readBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkFrames) else {
            return []
        }

        // Produces the next mono chunk, or nil at end of file.
        func nextMonoChunk() throws -> AVAudioPCMBuffer? {
            guard file.framePosition < file.length else { return nil }
            try file.read(into: readBuffer, frameCount: chunkFrames)
            let length = Int(readBuffer.frameLength)
            // A fresh buffer per chunk: the converter may still reference the previous one.
            guard length > 0, let input = readBuffer.floatChannelData,
                  let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: chunkFrames)
            else { return nil }
            let output = monoBuffer.floatChannelData![0]
            let scale = 1 / Float(activeChannels.count)
            for i in 0..<length {
                var sum: Float = 0
                for channel in activeChannels { sum += input[channel][i] }
                output[i] = sum * scale
            }
            monoBuffer.frameLength = AVAudioFrameCount(length)
            return monoBuffer
        }

        guard let converter else {
            while let chunk = try nextMonoChunk() {
                result.append(contentsOf: UnsafeBufferPointer(
                    start: chunk.floatChannelData![0],
                    count: Int(chunk.frameLength)
                ))
            }
            return result
        }

        let outputCapacity = AVAudioFrameCount(Double(chunkFrames) * 16_000 / sourceFormat.sampleRate) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            return []
        }

        var readError: Error?
        var reachedEnd = false
        // Loop until the converter has flushed its filter tail.
        while true {
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
                if reachedEnd {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    if let chunk = try nextMonoChunk() {
                        inputStatus.pointee = .haveData
                        return chunk
                    }
                } catch {
                    readError = error
                }
                reachedEnd = true
                inputStatus.pointee = .endOfStream
                return nil
            }
            if let readError { throw readError }
            if status == .error {
                throw conversionError ?? NSError(domain: "SwiftVoice.MonoAudioLoader", code: -1)
            }
            if outputBuffer.frameLength > 0 {
                result.append(contentsOf: UnsafeBufferPointer(
                    start: outputBuffer.floatChannelData![0],
                    count: Int(outputBuffer.frameLength)
                ))
            }
            if status == .endOfStream || (status == .inputRanDry && reachedEnd) {
                break
            }
        }
        return result
    }

    /// Resamples in-memory mono audio to 16 kHz (live preview).
    static func resampleTo16k(_ samples: [Float], sampleRate: Double) throws -> [Float] {
        guard !samples.isEmpty else { return [] }
        if sampleRate == 16_000 { return samples }
        guard let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: sourceFormat, to: targetFormat),
              let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count))
        else { return [] }
        samples.withUnsafeBufferPointer { pointer in
            input.floatChannelData![0].update(from: pointer.baseAddress!, count: samples.count)
        }
        input.frameLength = AVAudioFrameCount(samples.count)

        let capacity = AVAudioFrameCount(Double(samples.count) * 16_000 / sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return [] }
        var consumed = false
        var result: [Float] = []
        while true {
            output.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                if consumed {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                consumed = true
                inputStatus.pointee = .haveData
                return input
            }
            if status == .error {
                throw conversionError ?? NSError(domain: "SwiftVoice.MonoAudioLoader", code: -1)
            }
            if output.frameLength > 0 {
                result.append(contentsOf: UnsafeBufferPointer(
                    start: output.floatChannelData![0], count: Int(output.frameLength)))
            }
            if status == .endOfStream || (status == .inputRanDry && consumed) { break }
        }
        return result
    }

    /// Channels whose RMS is at least 1/100 of the loudest channel. Falls back
    /// to all channels for silent files.
    private static func activeChannelIndices(_ file: AVAudioFile) throws -> [Int] {
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        guard channels > 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames)
        else { return Array(0..<channels) }

        var energy = [Double](repeating: 0, count: channels)
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunkFrames)
            let length = Int(buffer.frameLength)
            guard length > 0, let data = buffer.floatChannelData else { break }
            for channel in 0..<channels {
                var sum: Double = 0
                for i in 0..<length { sum += Double(data[channel][i] * data[channel][i]) }
                energy[channel] += sum
            }
        }

        guard let loudest = energy.max(), loudest > 0 else { return Array(0..<channels) }
        // RMS ratio 1/100 corresponds to energy ratio 1/10 000 (-40 dB).
        let threshold = loudest / 10_000
        return energy.indices.filter { energy[$0] >= threshold }
    }
}
