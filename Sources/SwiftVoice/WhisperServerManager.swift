import Darwin
import Foundation

@MainActor
final class WhisperServerManager {
    static let shared = WhisperServerManager()

    private var process: Process?
    private var loadedModelPath: String?
    private var ready = false
    private var port = 0

    private init() {}

    func start(modelPath: String) async throws {
        try await ensureRunning(modelPath: modelPath)
    }

    /// Stops the server without blocking the main thread: SIGTERM, then
    /// SIGKILL if it has not exited after 3 s.
    func stop() async {
        guard let process = detachProcess() else { return }
        await Self.terminate(process)
    }

    /// For app termination, where there is no time to wait.
    func stopImmediately() {
        guard let process = detachProcess(), process.isRunning else { return }
        process.terminate()
    }

    private func detachProcess() -> Process? {
        let current = process
        process = nil
        loadedModelPath = nil
        ready = false
        return current
    }

    private nonisolated static func terminate(_ process: Process) async {
        guard process.isRunning else { return }
        process.terminate()
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(100))
            if !process.isRunning { return }
        }
        kill(process.processIdentifier, SIGKILL)
    }

    func transcribe(audioURL: URL, modelPath: String, prompt: String) async throws -> String {
        try await ensureRunning(modelPath: modelPath)

        let boundary = "SwiftVoice-\(UUID().uuidString)"
        var body = Data()
        appendField("language", value: "auto", boundary: boundary, to: &body)
        appendField("response_format", value: "text", boundary: boundary, to: &body)
        if !prompt.isEmpty {
            appendField("prompt", value: prompt, boundary: boundary, to: &body)
        }
        try appendFile(audioURL, boundary: boundary, to: &body)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: endpoint(path: "/inference"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 30 * 60

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let details = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw DictationError.transcriptionFailed(details)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func ensureRunning(modelPath: String) async throws {
        if let process, process.isRunning, loadedModelPath == modelPath {
            try await waitUntilReady(process)
            return
        }
        await stop()

        let serverURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/whisper-server")
        guard FileManager.default.isExecutableFile(atPath: serverURL.path) else {
            throw DictationError.missingConfiguration
        }

        // A port the system just handed out instead of a predictable one, so
        // another local process is unlikely to be listening there already.
        port = try Self.freeLoopbackPort()

        let process = Process()
        process.executableURL = serverURL
        process.arguments = [
            "-m", modelPath,
            "-l", "auto",
            "--host", "127.0.0.1",
            "--port", String(port),
            "--no-timestamps"
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        self.loadedModelPath = modelPath
        self.ready = false

        try await waitUntilReady(process)
    }

    private func waitUntilReady(_ process: Process) async throws {
        for _ in 0..<600 {
            // stop() or a restart with another model replaced the process.
            guard self.process === process else { throw CancellationError() }
            if ready { return }
            if !process.isRunning {
                await stop()
                throw DictationError.transcriptionFailed("whisper-server stopped while loading the model")
            }
            // /health answers 200 {"status":"ok"} only once the model is
            // loaded (503 while loading), so a foreign server is not mistaken
            // for ours by an arbitrary 2xx-4xx reply.
            var request = URLRequest(url: endpoint(path: "/health"))
            request.timeoutInterval = 0.5
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               String(decoding: data, as: UTF8.self).contains("\"ok\""),
               self.process === process {
                ready = true
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        if self.process === process {
            await stop()
        }
        throw DictationError.transcriptionFailed("Timed out while loading the Whisper model")
    }

    private static func freeLoopbackPort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DictationError.transcriptionFailed("socket() failed") }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                bind(fd, generic, length) == 0 && getsockname(fd, generic, &length) == 0
            }
        }
        guard bound else { throw DictationError.transcriptionFailed("No free local port for whisper-server") }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    private func endpoint(path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    private func appendField(_ name: String, value: String, boundary: String, to body: inout Data) {
        let part = "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n"
            + "\(value)\r\n"
        body.append(part.data(using: .utf8)!)
    }

    private func appendFile(_ url: URL, boundary: String, to body: inout Data) throws {
        let header = "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n"
            + "Content-Type: audio/wav\r\n\r\n"
        body.append(header.data(using: .utf8)!)
        body.append(try Data(contentsOf: url))
        body.append("\r\n".data(using: .utf8)!)
    }
}
