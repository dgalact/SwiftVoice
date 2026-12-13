import Foundation

enum SpeechEngine: String, CaseIterable, Identifiable, Sendable {
    case parakeet
    case whisper

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .parakeet: return "Parakeet (Core ML, Neural Engine)"
        case .whisper: return "whisper.cpp (Metal)"
        }
    }
}

enum RecognitionLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto
    case russian = "ru"
    case ukrainian = "uk"
    case english = "en"

    var id: String { rawValue }

    /// Value for whisper.cpp `-l` / `language`.
    var whisperCode: String { rawValue }

    func displayName(_ loc: LocalizationManager) -> String {
        switch self {
        case .auto: return loc.string("val_auto_detect")
        case .russian: return "Русский"
        case .ukrainian: return "Українська"
        case .english: return "English"
        }
    }
}

enum TextInsertionMode: String, CaseIterable, Identifiable, Sendable {
    case paste
    case type

    var id: String { rawValue }
}

enum DictationSettings {
    static let engineKey = "speechEngine"
    static let parakeetModelKey = "parakeetModel"
    static let languageKey = "recognitionLanguage"
    static let insertionModeKey = "textInsertionMode"
    static let soundsKey = "playDictationSounds"
    static let aiCleanupKey = "aiCleanupEnabled"
    static let echoCancellationKey = "echoCancellationEnabled"
    static let livePreviewKey = "livePreviewEnabled"
    static let keepLastRecordingKey = "keepLastRecording"
    static let numbersAsDigitsKey = "numbersAsDigits"

    /// On by default: Russian and Ukrainian numbers spoken as words are written as digits.
    static var numbersAsDigits: Bool {
        UserDefaults.standard.object(forKey: numbersAsDigitsKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: numbersAsDigitsKey)
    }

    static func formatNumbers(_ text: String) -> String {
        numbersAsDigits ? NumberNormalizer.normalize(text) : text
    }

    /// Off by default: the last dictation is kept on disk only when the user
    /// asks for it to diagnose recognition problems.
    static var keepLastRecording: Bool {
        UserDefaults.standard.bool(forKey: keepLastRecordingKey)
    }

    static var lastRecordingURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SwiftVoice/latest.wav")
    }

    /// Show recognized text in the HUD while speaking (Parakeet only).
    static var livePreview: Bool {
        UserDefaults.standard.object(forKey: livePreviewKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: livePreviewKey)
    }

    /// Off by default: Apple voice processing adds several seconds to recording start.
    static var echoCancellation: Bool {
        UserDefaults.standard.bool(forKey: echoCancellationKey)
    }

    static var engine: SpeechEngine {
        UserDefaults.standard.string(forKey: engineKey).flatMap(SpeechEngine.init) ?? .parakeet
    }

    static var parakeetModel: ParakeetModel {
        UserDefaults.standard.string(forKey: parakeetModelKey).flatMap(ParakeetModel.init) ?? .v3
    }

    static var language: RecognitionLanguage {
        UserDefaults.standard.string(forKey: languageKey).flatMap(RecognitionLanguage.init) ?? .auto
    }

    static var insertionMode: TextInsertionMode {
        UserDefaults.standard.string(forKey: insertionModeKey).flatMap(TextInsertionMode.init) ?? .paste
    }

    static var playSounds: Bool {
        UserDefaults.standard.object(forKey: soundsKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: soundsKey)
    }

    static var aiCleanupEnabled: Bool {
        UserDefaults.standard.bool(forKey: aiCleanupKey)
    }
}
