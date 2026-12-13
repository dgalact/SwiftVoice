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
    /// Identifies the current load; results of superseded loads are discarded.
    private var loadID = UUID()
    private var vocabularySignature: [String] = []
    /// Transcriptions in flight per manager; such a manager is cleaned up only
    /// after its last transcription finishes.
    private var activeTranscriptions: [ObjectIdentifier: Int] = [:]
    private var managersAwaitingCleanup: [ObjectIdentifier: AsrManager] = [:]
    /// AsrManager is an actor with suspension points inside `transcribe`, so
    /// overlapping calls could interleave; every call is queued behind the last.
    private var queueTail: Task<Void, Never>?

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
        let id = UUID()
        loadID = id
        let needsDownload = !model.isDownloaded
        isDownloading = needsDownload
        downloadProgress = 0
        errorMessage = nil
        loadingModel = model

        let task = Task<AsrManager, Error> {
            let models = try await AsrModels.downloadAndLoad(
                version: model.version,
                progressHandler: { progress in
                    Task { @MainActor in
                        let engine = ParakeetEngine.shared
                        guard engine.loadID == id else { return }
                        engine.downloadProgress = progress.fractionCompleted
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
            guard loadID == id else {
                // Superseded by another model or unloaded while loading.
                await manager.cleanup()
                throw CancellationError()
            }
            self.manager = manager
            self.loadedModel = model
            self.vocabularySignature = []
            self.loadingTask = nil
            self.loadingModel = nil
            isDownloading = false
            return manager
        } catch {
            if loadID == id {
                loadingTask = nil
                loadingModel = nil
                isDownloading = false
                if !(error is CancellationError) {
                    errorMessage = error.localizedDescription
                }
            }
            throw error
        }
    }

    /// Loads the selected model in the background if it is already on disk.
    func warmUpIfPossible() {
        guard DictationSettings.engine == .parakeet, isConfigured else { return }
        Task { try? await prepare() }
    }

    func unload() {
        loadID = UUID()
        loadingTask?.cancel()
        loadingTask = nil
        loadingModel = nil
        isDownloading = false
        if let manager {
            cleanUpWhenIdle(manager)
        }
        manager = nil
        loadedModel = nil
        vocabularySignature = []
    }

    private func cleanUpWhenIdle(_ manager: AsrManager) {
        let key = ObjectIdentifier(manager)
        if activeTranscriptions[key, default: 0] > 0 {
            managersAwaitingCleanup[key] = manager
        } else {
            Task { await manager.cleanup() }
        }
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
        let key = ObjectIdentifier(manager)
        activeTranscriptions[key, default: 0] += 1
        defer { finishTranscription(key) }

        let entries = dictionary.filter { !$0.canonical.isEmpty }
        let signature = entries.map { ([$0.canonical] + $0.aliases).joined(separator: "\u{1F}") }
        var vocabulary: [CustomVocabularyTerm]?
        if signature != vocabularySignature, manager === self.manager {
            vocabulary = entries.map {
                CustomVocabularyTerm(text: $0.canonical, aliases: $0.aliases.isEmpty ? nil : $0.aliases)
            }
            vocabularySignature = signature
        }

        let samples = try await Task.detached(priority: .userInitiated) {
            try MonoAudioLoader.load16kMono(audioURL)
        }.value
        guard !samples.isEmpty else { throw DictationError.emptyTranscription }

        return try await runSerially(
            manager: manager,
            samples: samples,
            language: language,
            vocabulary: vocabulary
        )
    }

    /// Recognizes the audio captured so far for the live preview. Never loads
    /// a model: returns nil when none is resident.
    func previewTranscribe(_ audio: LiveAudio, language: RecognitionLanguage) async -> String? {
        guard let manager, loadedModel == DictationSettings.parakeetModel else { return nil }
        let samples: [Float]
        do {
            samples = try await Task.detached(priority: .userInitiated) {
                try MonoAudioLoader.resampleTo16k(audio.samples, sampleRate: audio.sampleRate)
            }.value
        } catch {
            return nil
        }
        guard samples.count >= 8_000 else { return nil }

        let key = ObjectIdentifier(manager)
        activeTranscriptions[key, default: 0] += 1
        defer { finishTranscription(key) }
        return try? await runSerially(manager: manager, samples: samples, language: language)
    }

    private func runSerially(
        manager: AsrManager,
        samples: [Float],
        language: RecognitionLanguage,
        vocabulary: [CustomVocabularyTerm]? = nil
    ) async throws -> String {
        let previous = queueTail
        let fluidLanguage = language.fluidLanguage
        let task = Task<String, Error> {
            await previous?.value
            // Vocabulary changes only between transcriptions, never during one.
            if let vocabulary {
                await manager.setCustomVocabulary(vocabulary)
            }
            var state = TdtDecoderState.make()
            let result = try await manager.transcribe(
                samples,
                decoderState: &state,
                language: fluidLanguage
            )
            return result.text
        }
        queueTail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func finishTranscription(_ key: ObjectIdentifier) {
        activeTranscriptions[key, default: 1] -= 1
        if activeTranscriptions[key] == 0 {
            activeTranscriptions[key] = nil
            if let pending = managersAwaitingCleanup.removeValue(forKey: key) {
                Task { await pending.cleanup() }
            }
        }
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
