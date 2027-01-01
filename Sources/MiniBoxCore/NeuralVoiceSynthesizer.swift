import Foundation

public enum NeuralVoiceError: Error, LocalizedError, Sendable {
    case edgeTTSUnavailable
    case missingOpenAIAPIKey
    case synthesisFailed(String)
    case emptyAudio
    case cancelled

    /// The service dropped the line, and the new tries are already spent.
    public var wasDropped: Bool {
        if case .synthesisFailed(let detail) = self { NeuralVoiceSynthesizer.wasDropped(detail) } else { false }
    }

    public var errorDescription: String? {
        switch self {
        case .edgeTTSUnavailable:
            return "Neither edge-tts nor uv was found on this Mac. Install uv (brew install uv) or switch to macOS Offline."
        case .missingOpenAIAPIKey:
            return "No OpenAI API key configured. Add it in AudioBrief Settings or set OPENAI_API_KEY."
        case .synthesisFailed(let detail):
            return "Voice synthesis failed: \(detail)"
        case .emptyAudio:
            return "Voice provider returned empty audio."
        case .cancelled:
            return "Voice synthesis cancelled."
        }
    }
}

public struct EdgeTTSInvocation: Equatable, Sendable {
    public let executablePath: String
    public let baseArguments: [String]
    public let displayLabel: String

    public init(executablePath: String, baseArguments: [String], displayLabel: String) {
        self.executablePath = executablePath
        self.baseArguments = baseArguments
        self.displayLabel = displayLabel
    }
}

/// Synthesizes high-quality neural MP3 speech via Microsoft Edge Neural (`edge-tts` / `uv`, free, zero key)
/// or OpenAI TTS (`gpt-4o-mini-tts` / `tts-1`).
public actor NeuralVoiceSynthesizer {
    public static let shared = NeuralVoiceSynthesizer()

    private var isWarmingEdgeVenv = false

    public init() {}

    /// Persistent warm venv path for fast `edge-tts` launches without cold `uv run --with` resolution.
    public nonisolated static var warmEdgeVenvDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/minibox/edge-tts-venv", isDirectory: true)
    }

    public nonisolated static var warmEdgeBinaryPath: String {
        warmEdgeVenvDirectory.appendingPathComponent("bin/edge-tts").path
    }

    /// Discovers a runnable `edge-tts` binary (warm cache venv first, direct CLI second, `uv run` fallback third).
    public nonisolated static func discoverEdgeTTS() -> EdgeTTSInvocation? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        // 0. Fastest path: persistent warm MiniBox venv (~150ms launch vs ~1.5s cold `uv run`)
        let warmBin = warmEdgeBinaryPath
        if fm.isExecutableFile(atPath: warmBin) {
            return EdgeTTSInvocation(
                executablePath: warmBin,
                baseArguments: [],
                displayLabel: "edge-tts (warm cache)"
            )
        }

        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let pathDirs = envPath.split(separator: ":").map(String.init)

        let commonDirs = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.cargo/bin",
            "\(home)/Library/Python/3.13/bin",
            "\(home)/Library/Python/3.12/bin",
            "\(home)/Library/Python/3.11/bin",
            "/usr/bin"
        ]
        let searchDirs = orderedUnique(pathDirs + commonDirs)

        // 1. Prefer direct `edge-tts` CLI if installed
        for dir in searchDirs {
            let candidate = "\(dir)/edge-tts"
            if fm.isExecutableFile(atPath: candidate) {
                return EdgeTTSInvocation(
                    executablePath: candidate,
                    baseArguments: [],
                    displayLabel: "edge-tts (\(candidate))"
                )
            }
        }

        // 2. Use `uv run --no-project --with edge-tts edge-tts` (zero-setup fallback)
        for dir in searchDirs {
            let candidate = "\(dir)/uv"
            if fm.isExecutableFile(atPath: candidate) {
                return EdgeTTSInvocation(
                    executablePath: candidate,
                    baseArguments: ["run", "--no-project", "--with", "edge-tts", "edge-tts"],
                    displayLabel: "uv + edge-tts"
                )
            }
        }

        return nil
    }

    /// Quietly prepares `~/.cache/minibox/edge-tts-venv` in the background when running through `uv`,
    /// so subsequent Audio Briefs launch `edge-tts` directly without `uv` resolution overhead.
    private func warmEdgeVenvInBackgroundIfNeeded(uvPath: String) {
        guard !isWarmingEdgeVenv else { return }
        guard !FileManager.default.isExecutableFile(atPath: Self.warmEdgeBinaryPath) else { return }
        isWarmingEdgeVenv = true
        let venvDir = Self.warmEdgeVenvDirectory
        let pythonPath = venvDir.appendingPathComponent("bin/python").path

        Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager.default
            try? fm.createDirectory(at: venvDir.deletingLastPathComponent(), withIntermediateDirectories: true)

            let venvResult = try? await Self.runDetachedProcess(
                executablePath: uvPath,
                arguments: ["venv", "--quiet", venvDir.path]
            )
            if venvResult?.exitCode == 0 {
                _ = try? await Self.runDetachedProcess(
                    executablePath: uvPath,
                    arguments: ["pip", "install", "--quiet", "--python", pythonPath, "edge-tts"]
                )
            }
            if let synthesizer = self {
                await synthesizer.finishWarmingEdgeVenv()
            }
        }
    }

    private func finishWarmingEdgeVenv() {
        isWarmingEdgeVenv = false
    }

    private nonisolated static func runDetachedProcess(
        executablePath: String,
        arguments: [String]
    ) async throws -> (exitCode: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = Pipe()
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(data: errData, encoding: .utf8) ?? "")
    }

    /// Any program of this Mac can read the arguments of another one, so the text goes by the input and is not here.
    nonisolated static func edgeArguments(base: [String], voiceID: String, mediaPath: String) -> [String] {
        base + ["--voice", voiceID, "--file", "/dev/stdin", "--write-media", mediaPath]
    }

    /// Synthesizes MP3 audio using Microsoft Edge Neural voices (free, no account required).
    public func synthesizeEdgeNeural(
        text: String,
        voiceID: String
    ) async throws -> Data {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw NeuralVoiceError.emptyAudio }
        guard let invocation = Self.discoverEdgeTTS() else {
            throw NeuralVoiceError.edgeTTSUnavailable
        }

        try Task.checkCancellation()

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-audiobrief-\(UUID().uuidString).mp3")
        let subtitles = tempFile.deletingPathExtension().appendingPathExtension("srt")
        defer { for file in [tempFile, subtitles] { try? FileManager.default.removeItem(at: file) } }

        let args = Self.edgeArguments(base: invocation.baseArguments, voiceID: voiceID, mediaPath: tempFile.path)
            + ["--write-subtitles", subtitles.path]

        let result = try await Self.asked {
            try await runProcess(
                executablePath: invocation.executablePath,
                arguments: args,
                input: cleaned
            )
        }

        try Task.checkCancellation()

        guard result.exitCode == 0 else {
            throw NeuralVoiceError.synthesisFailed(Self.reason(result.stderr) ?? "exit code \(result.exitCode)")
        }

        guard let data = try? Data(contentsOf: tempFile), !data.isEmpty else {
            throw NeuralVoiceError.emptyAudio
        }

        if invocation.displayLabel == "uv + edge-tts" {
            warmEdgeVenvInBackgroundIfNeeded(uvPath: invocation.executablePath)
        }

        // Without the subtitles the audio is whole all the same, and the letters guess the place.
        guard let said = try? String(contentsOf: subtitles, encoding: .utf8) else { return data }
        return SpokenTimes(subtitles: said, text: cleaned).written(into: data)
    }

    /// Synthesizes MP3 audio using OpenAI TTS (`gpt-4o-mini-tts` or `tts-1`).
    public func synthesizeOpenAI(
        text: String,
        voiceID: String,
        model: String = "gpt-4o-mini-tts",
        apiKey: String
    ) async throws -> Data {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw NeuralVoiceError.emptyAudio }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw NeuralVoiceError.missingOpenAIAPIKey }

        guard let url = URL(string: "https://api.openai.com/v1/audio/speech") else {
            throw NeuralVoiceError.synthesisFailed("Invalid OpenAI speech endpoint.")
        }

        var payload: [String: Any] = [
            "model": model,
            "voice": voiceID,
            "input": cleaned,
            "response_format": "mp3"
        ]
        if model.hasPrefix("gpt-4o") {
            payload["instructions"] = "Speak in a calm, crisp, articulate executive briefing voice with natural pacing."
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw NeuralVoiceError.cancelled
        } catch {
            throw NeuralVoiceError.synthesisFailed(error.localizedDescription)
        }

        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse else {
            throw NeuralVoiceError.synthesisFailed("No HTTP response from OpenAI TTS.")
        }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NeuralVoiceError.synthesisFailed("HTTP \(http.statusCode): \(body.prefix(180))")
        }
        guard !data.isEmpty else {
            throw NeuralVoiceError.emptyAudio
        }

        return data
    }

    // MARK: - Subprocess Execution

    struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stderr: String
    }

    /// The free service takes a new text and drops the line before the first sound, about 1 time in 4 on a bad day (01/01/2027).
    nonisolated static func wasDropped(_ words: String) -> Bool {
        words.contains("before sending any audio") || words.contains("No audio was received")
    }

    /// Up to 3 times for a line that was dropped. Any other failure says its reason at once.
    nonisolated static func asked(_ times: Int = 3, pause: Duration = .milliseconds(450), _ ask: @Sendable () async throws -> ProcessOutput) async throws -> ProcessOutput {
        for _ in 1..<times {
            let result = try await ask()
            guard result.exitCode != 0, wasDropped(result.stderr) else { return result }
            try await Task.sleep(for: pause)
        }
        return try await ask()
    }

    /// The last line of a Python failure is its sentence. What comes before are lines of code.
    nonisolated static func reason(_ stderr: String) -> String? {
        guard var line = stderr.split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
        if let name = line.range(of: ": "), !line[..<name.lowerBound].contains(" ") { line = line[name.upperBound...] }
        return String(line.prefix(220))
    }

    private func runProcess(executablePath: String, arguments: [String], input: String) async throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory

        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(home)/.cargo/bin"
        env["PATH"] = extraPath + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env["PYTHONUTF8"] = "1"
        process.environment = env

        let stderrPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = stdoutPipe
        let stdinPipe = Pipe()
        process.standardInput = stdinPipe
        let writer = stdinPipe.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { proc in
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: ProcessOutput(exitCode: proc.terminationStatus, stderr: errStr))
                }
                do {
                    try process.run()
                    // A long text fills the pipe, so it does not wait here.
                    DispatchQueue.global().async {
                        try? writer.write(contentsOf: Data(input.utf8))
                        try? writer.close()
                    }
                } catch {
                    continuation.resume(throwing: NeuralVoiceError.synthesisFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private nonisolated static func orderedUnique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items where !item.isEmpty {
            if seen.insert(item).inserted {
                result.append(item)
            }
        }
        return result
    }
}
