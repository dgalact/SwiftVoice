import CoreML
import FluidAudio
import Foundation

/// Fluid Speech Pro (FluidVoice Labs, CC BY 4.0): Parakeet TDT 0.6B v3 fine-tuned
/// with one extra encoder block, the decoder and joint of Parakeet Ultra.
/// https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-coreml
///
/// FluidAudio 0.18.7 has no entry for it and would fetch its own repository on
/// a failed load, so the files are downloaded here, at a pinned revision, and
/// loaded directly. The joint has no top-K outputs: the language filter and the
/// vocabulary bias are skipped by FluidAudio (the dictionary still applies).
enum FluidSpeechPro {
    static let repository = "FluidVoice-Labs/fluid-speech-pro-coreml"
    static let revision = "3b9d38a93d606f84011e5a0a669b7ea146375a22"

    /// Path and size of every file the model needs.
    private static let files: [(path: String, size: Int64)] = [
        ("Decoder.mlmodelc/analytics/coremldata.bin", 243),
        ("Decoder.mlmodelc/coremldata.bin", 491),
        ("Decoder.mlmodelc/metadata.json", 3_311),
        ("Decoder.mlmodelc/model.mil", 11_823),
        ("Decoder.mlmodelc/weights/weight.bin", 23_604_992),
        ("Encoder.mlmodelc/analytics/coremldata.bin", 243),
        ("Encoder.mlmodelc/coremldata.bin", 427),
        ("Encoder.mlmodelc/metadata.json", 2_758),
        ("Encoder.mlmodelc/model.mil", 621_903),
        ("Encoder.mlmodelc/weights/weight.bin", 613_088_448),
        ("JointDecision.mlmodelc/analytics/coremldata.bin", 243),
        ("JointDecision.mlmodelc/coremldata.bin", 462),
        ("JointDecision.mlmodelc/metadata.json", 2_728),
        ("JointDecision.mlmodelc/model.mil", 7_178),
        ("JointDecision.mlmodelc/weights/weight.bin", 12_642_764),
        ("Preprocessor.mlmodelc/analytics/coremldata.bin", 243),
        ("Preprocessor.mlmodelc/coremldata.bin", 429),
        ("Preprocessor.mlmodelc/metadata.json", 2_606),
        ("Preprocessor.mlmodelc/model.mil", 11_891),
        ("Preprocessor.mlmodelc/weights/weight.bin", 2_150_580),
        ("parakeet_vocab.json", 151_122),
        ("config.json", 646),
        ("LICENSE", 18_657),
        ("NOTICE", 451),
    ]

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SwiftVoice/models/fluid-speech-pro-coreml", isDirectory: true)
    }

    static var isDownloaded: Bool {
        files.allSatisfy { file in
            let url = directory.appendingPathComponent(file.path)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            return size.map { Int64($0) == file.size } ?? false
        }
    }

    /// Downloads into a staging folder and moves it into place only when every
    /// file has its expected size, so a broken download never looks complete.
    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let manager = FileManager.default
        let staging = directory.deletingLastPathComponent()
            .appendingPathComponent("fluid-speech-pro-coreml.download", isDirectory: true)
        try? manager.removeItem(at: staging)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)

        let total = files.reduce(Int64(0)) { $0 + $1.size }
        var done: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let remote = URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.path)")!
            let (temporary, response) = try await URLSession.shared.download(from: remote)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let target = staging.appendingPathComponent(file.path)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: temporary, to: target)
            let size = (try target.resourceValues(forKeys: [.fileSizeKey])).fileSize.map(Int64.init)
            guard size == file.size else { throw URLError(.cannotDecodeContentData) }
            done += file.size
            progress(Double(done) / Double(total))
        }

        try? manager.removeItem(at: directory)
        try manager.moveItem(at: staging, to: directory)
    }

    /// Loads the four Core ML models the way FluidAudio loads Parakeet Ultra,
    /// whose layout and tokenizer this model shares.
    static func loadModels() async throws -> AsrModels {
        let base = directory
        return try await Task.detached(priority: .userInitiated) {
            let configuration = AsrModels.defaultConfiguration()
            func load(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
                let modelConfiguration = MLModelConfiguration()
                modelConfiguration.computeUnits = units
                return try MLModel(
                    contentsOf: base.appendingPathComponent("\(name).mlmodelc"),
                    configuration: modelConfiguration
                )
            }
            let preprocessor = try load("Preprocessor", .cpuOnly)
            let encoder = try load("Encoder", configuration.computeUnits)
            let decoder = try load("Decoder", configuration.computeUnits)
            let joint = try load("JointDecision", configuration.computeUnits)

            let data = try Data(contentsOf: base.appendingPathComponent("parakeet_vocab.json"))
            guard let tokens = try JSONSerialization.jsonObject(with: data) as? [String: String] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var vocabulary: [Int: String] = [:]
            for (key, token) in tokens {
                if let id = Int(key) { vocabulary[id] = token }
            }

            return AsrModels(
                encoder: encoder,
                preprocessor: preprocessor,
                decoder: decoder,
                joint: joint,
                configuration: configuration,
                vocabulary: vocabulary,
                version: .ultra
            )
        }.value
    }
}
