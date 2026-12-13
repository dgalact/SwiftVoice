import Foundation

enum ModelPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case largeV3Turbo = "large-v3-turbo"
    case largeV3 = "large-v3"
    case medium = "medium"
    case small = "small"
    case base = "base"
    case tiny = "tiny"
    case custom = "custom"

    var id: String { rawValue }

    var fileName: String {
        switch self {
        case .largeV3Turbo: return "ggml-large-v3-turbo.bin"
        case .largeV3: return "ggml-large-v3.bin"
        case .medium: return "ggml-medium.bin"
        case .small: return "ggml-small.bin"
        case .base: return "ggml-base.bin"
        case .tiny: return "ggml-tiny.bin"
        case .custom: return ""
        }
    }

    var downloadURL: URL? {
        guard !fileName.isEmpty else { return nil }
        return URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(fileName)")
    }

    var displayName: String {
        switch self {
        case .largeV3Turbo: return "Large v3 Turbo (~1.5 GB)"
        case .largeV3: return "Large v3 (~2.9 GB)"
        case .medium: return "Medium (~1.5 GB)"
        case .small: return "Small (~466 MB)"
        case .base: return "Base (~142 MB)"
        case .tiny: return "Tiny (~75 MB)"
        case .custom: return "Custom File…"
        }
    }

    var expectedURL: URL? {
        guard !fileName.isEmpty else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/SwiftVoice/models/\(fileName)")
    }

    var exists: Bool {
        guard let expectedURL else { return false }
        return FileManager.default.fileExists(atPath: expectedURL.path)
    }

    static func detectPreset(forPath path: String) -> ModelPreset {
        let name = (path as NSString).lastPathComponent
        for preset in ModelPreset.allCases where preset != .custom {
            if preset.fileName == name {
                return preset
            }
        }
        return path.isEmpty ? .largeV3Turbo : .custom
    }
}

@MainActor
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = ModelDownloader()

    @Published var isDownloading = false
    @Published var progress: Double = 0.0
    @Published var statusText = ""
    @Published var errorMessage: String?

    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var completionHandler: ((URL?) -> Void)?
    private var targetURL: URL?
    /// Delegate callbacks (and the multi-GB file move) run here, off the main thread.
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    override private init() {
        super.init()
    }

    func download(_ preset: ModelPreset, completion: @escaping (URL?) -> Void) {
        guard let remoteURL = preset.downloadURL, let destinationURL = preset.expectedURL else {
            completion(nil)
            return
        }

        guard !isDownloading else { return }

        isDownloading = true
        progress = 0.0
        statusText = "0%"
        errorMessage = nil
        completionHandler = completion
        targetURL = destinationURL

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: delegateQueue)
        self.session = session
        let task = session.downloadTask(with: remoteURL)
        // The destination travels with the task: delegate callbacks run off
        // the main actor and must not read main-actor state.
        task.taskDescription = destinationURL.path
        downloadTask = task
        task.resume()
    }

    func cancel() {
        session?.invalidateAndCancel()
        isDownloading = false
        progress = 0.0
        statusText = ""
        finish(with: nil)
    }

    /// Ends the current download and releases its session (a URLSession
    /// keeps its delegate alive until invalidated).
    private func finish(with url: URL?) {
        let completion = completionHandler
        completionHandler = nil
        downloadTask = nil
        targetURL = nil
        session?.finishTasksAndInvalidate()
        session = nil
        completion?(url)
    }

    private func isCurrent(_ task: URLSessionTask) -> Bool {
        downloadTask === task
    }

    // MARK: - URLSessionDownloadDelegate

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // `location` is deleted when this method returns, so the file is
        // moved here (off the main thread) to a unique staging name next to
        // the destination and only put in place if the download is still
        // the current one.
        let result: Result<URL, Error>
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            result = .failure(ModelDownloadError.httpStatus(http.statusCode))
        } else if let destination = downloadTask.taskDescription.map(URL.init(fileURLWithPath:)) {
            let staging = destination.deletingLastPathComponent()
                .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).partial")
            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try FileManager.default.moveItem(at: location, to: staging)
                result = .success(staging)
            } catch {
                result = .failure(error)
            }
        } else {
            result = .failure(CocoaError(.fileNoSuchFile))
        }

        Task { @MainActor in
            guard self.isCurrent(downloadTask), let targetURL = self.targetURL else {
                if case .success(let staging) = result {
                    try? FileManager.default.removeItem(at: staging)
                }
                return
            }
            do {
                let staging = try result.get()
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: staging)
                } else {
                    try FileManager.default.moveItem(at: staging, to: targetURL)
                }
                self.isDownloading = false
                self.progress = 1.0
                self.statusText = "100%"
                self.finish(with: targetURL)
            } catch {
                if case .success(let staging) = result {
                    try? FileManager.default.removeItem(at: staging)
                }
                self.isDownloading = false
                self.errorMessage = error.localizedDescription
                self.finish(with: nil)
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor in
            guard self.isCurrent(downloadTask) else { return }
            if totalBytesExpectedToWrite > 0 {
                let pct = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
                self.progress = pct
                let mbWritten = Double(totalBytesWritten) / (1024 * 1024)
                let mbTotal = Double(totalBytesExpectedToWrite) / (1024 * 1024)
                self.statusText = String(format: "%.0f%% (%.1f / %.1f MB)", pct * 100, mbWritten, mbTotal)
            } else {
                let mbWritten = Double(totalBytesWritten) / (1024 * 1024)
                self.statusText = String(format: "%.1f MB", mbWritten)
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        Task { @MainActor in
            guard self.isCurrent(task) else { return }
            if (error as NSError).code != NSURLErrorCancelled {
                self.errorMessage = error.localizedDescription
            }
            self.isDownloading = false
            self.finish(with: nil)
        }
    }
}

enum ModelDownloadError: LocalizedError {
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return "Model download failed: HTTP \(code)"
        }
    }
}
