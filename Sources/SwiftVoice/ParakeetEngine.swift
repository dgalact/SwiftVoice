import Combine
import FluidAudio
import Foundation

enum ParakeetModel: String, CaseIterable, Identifiable, Sendable {
    case v3
    case ultra

    var id: String { rawValue }

    var version: AsrModelVersion {
        switch self {
        case .v3: return .v3
        case .ultra: return .ultra
        }
    }

    var displayName: String {
        switch self {
        case .v3: return "Parakeet TDT 0.6B v3 (~480 MB)"
        case .ultra: return "Parakeet Ultra (~620 MB)"
        }
    }

    var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: version)
    }

    var isDownloaded: Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: version)
    }
}

/// Keeps a Parakeet model resident so dictation does not pay model load time.
@MainActor
final class ParakeetEngine: ObservableObject {
    static let shared = ParakeetEngine()

    @Published private(set) var isDownloading = false
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var loadedModel: ParakeetModel?

    private var manager: AsrManager?
    private var loadingTask: Task<AsrManager, Error>?
    private var loadingModel: ParakeetModel?
    private var vocabularySignature: [String] = []

    private init() {}

    var isConfigured: Bool {
        DictationSettings.parakeetModel.isDownloaded
    }

    /// Downloads (if needed) and loads the model; keeps it warm for later calls.
    @discardableResult
    func prepare(_ model: ParakeetModel = DictationSettings.parakeetModel) async throws -> AsrManager {
        if let manager, loadedModel == model {
            return manager
        }
        if let loadingTask, loadingModel == model {
            return try await loadingTask.value
        }

        unload()
        let needsDownload = !model.isDownloaded
        if needsDownload {
            isDownloading = true
            downloadProgress = 0
        }
        errorMessage = nil
        loadingModel = model

        let task = Task<AsrManager, Error> {
            let models = try await AsrModels.downloadAndLoad(
                version: model.version,
                progressHandler: { progress in
                    Task { @MainActor in
                        ParakeetEngine.shared.downloadProgress = progress.fractionCompleted
                    }
                }
            )
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            return manager
        }
        loadingTask = task

        do {
            let manager = try await task.value
            if loadingModel == model {
                self.manager = manager
                self.loadedModel = model
                self.vocabularySignature = []
                self.loadingTask = nil
                self.loadingModel = nil
            }
            isDownloading = false
            return manager
        } catch {
            if loadingModel == model {
                loadingTask = nil
                loadingModel = nil
            }
            isDownloading = false
            errorMessage = error.localizedDescription
            throw error
        }
    }

    /// Loads the selected model in the background if it is already on disk.
    func warmUpIfPossible() {
        guard DictationSettings.engine == .parakeet, isConfigured else { return }
        Task { try? await prepare() }
    }

    func unload() {
        loadingTask?.cancel()
        loadingTask = nil
        loadingModel = nil
        if let manager {
            Task { await manager.cleanup() }
        }
        manager = nil
        loadedModel = nil
        vocabularySignature = []
    }

    func transcribe(
        _ audioURL: URL,
        language: RecognitionLanguage,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        guard isConfigured || loadedModel == DictationSettings.parakeetModel else {
            throw DictationError.missingConfiguration
        }
        let manager = try await prepare()

        let terms = dictionary
            .map(\.canonical)
            .filter { !$0.isEmpty }
        if terms != vocabularySignature {
            let vocabulary = dictionary
                .filter { !$0.canonical.isEmpty }
                .map { CustomVocabularyTerm(text: $0.canonical, aliases: $0.aliases.isEmpty ? nil : $0.aliases) }
            await manager.setCustomVocabulary(vocabulary)
            vocabularySignature = terms
        }

        let samples = try await Task.detached(priority: .userInitiated) {
            try MonoAudioLoader.load16kMono(audioURL)
        }.value
        guard !samples.isEmpty else { throw DictationError.emptyTranscription }

        var state = TdtDecoderState.make()
        let result = try await manager.transcribe(
            samples,
            decoderState: &state,
            language: language.fluidLanguage
        )
        return result.text
    }
}

private extension RecognitionLanguage {
    var fluidLanguage: Language? {
        switch self {
        case .auto: return nil
        case .russian: return .russian
        case .ukrainian: return .ukrainian
        case .english: return .english
        }
    }
}
