import Foundation

enum Settings {
    static let modelPathKey = "whisperModelPath"
}

struct WhisperTranscriber {
    private var executablePath: String? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/whisper-cli")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url.path : nil
    }

    private var modelPath: String? {
        guard let path = UserDefaults.standard.string(forKey: Settings.modelPathKey),
              !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    var isConfigured: Bool {
        guard let executablePath, let modelPath else { return false }
        return FileManager.default.isExecutableFile(atPath: executablePath)
            && FileManager.default.fileExists(atPath: modelPath)
    }

    func transcribe(
        _ audioURL: URL,
        dictionary: [DictionaryEntry],
        language: RecognitionLanguage = .auto
    ) async throws -> String {
        guard let executablePath, let modelPath, isConfigured else {
            throw DictationError.missingConfiguration
        }

        let prompt = dictionary
            .map(\.canonical)
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        let outputPrefix = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftvoice-output-\(UUID().uuidString)")
        let outputURL = outputPrefix.appendingPathExtension("txt")
        let errorURL = outputPrefix.appendingPathExtension("log")
        defer {
            try? FileManager.default.removeItem(at: outputURL)
            try? FileManager.default.removeItem(at: errorURL)
        }
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let errorHandle = try FileHandle(forWritingTo: errorURL)
        defer { try? errorHandle.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        var arguments = [
            "-m", modelPath,
            "-f", audioURL.path,
            "-l", language.whisperCode,
            "-otxt",
            "-of", outputPrefix.path,
            "-nt",
            "-np"
        ]
        if !prompt.isEmpty {
            arguments += ["--prompt", prompt]
        }
        process.arguments = arguments

        // The text goes to the -otxt file; stdout must not be an unread pipe,
        // which would block whisper-cli once its 64 KB buffer fills.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorHandle

        // The handler is set before run() so a fast exit cannot be missed.
        let (exits, exited) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in
            exited.yield()
            exited.finish()
        }
        try process.run()
        for await _ in exits {}

        guard process.terminationStatus == 0 else {
            let details = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? "неизвестная ошибка"
            throw DictationError.transcriptionFailed(details.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let rawText = try String(contentsOf: outputURL, encoding: .utf8)
        return try prepare(rawText, dictionary: dictionary)
    }

    func prepareServerResult(_ rawText: String) throws -> String {
        try prepare(rawText, dictionary: [])
    }

    private func prepare(_ rawText: String, dictionary: [DictionaryEntry]) throws -> String {
        let cleaned = rawText
            .replacingOccurrences(of: #"\[[^\]]+\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let text = Self.normalize(cleaned, with: dictionary)

        guard !text.isEmpty else {
            throw DictationError.emptyTranscription
        }
        return text
    }

    static func normalize(_ text: String, with dictionary: [DictionaryEntry]) -> String {
        var result = text
        for entry in dictionary where !entry.canonical.isEmpty {
            let variants = ([entry.canonical.lowercased()] + entry.aliases)
                .filter { !$0.isEmpty }
                .sorted { $0.count > $1.count }
            for variant in variants {
                let escaped = NSRegularExpression.escapedPattern(for: variant)
                let pattern = #"(?iu)(?<![\p{L}\p{N}])\#(escaped)(?![\p{L}\p{N}])"#
                result = result.replacingOccurrences(
                    of: pattern,
                    // "$100" or "C:\Users" must be inserted literally, not as a template.
                    with: NSRegularExpression.escapedTemplate(for: entry.canonical),
                    options: .regularExpression
                )
            }
        }
        return result
    }
}
