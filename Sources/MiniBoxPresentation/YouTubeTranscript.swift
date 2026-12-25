import Foundation
import MiniBoxCore

// MARK: - YouTube URL Detection & Native Transcript Fetcher (Zero Dependencies)

public struct PrismYouTubeTranscript: Equatable, Codable, Sendable {
    public let videoID: String
    public let title: String
    public let author: String?
    public let durationSeconds: Int?
    public let languageCode: String?
    public let transcriptText: String
    public let watchURL: URL

    public init(
        videoID: String,
        title: String,
        author: String? = nil,
        durationSeconds: Int? = nil,
        languageCode: String? = nil,
        transcriptText: String,
        watchURL: URL? = nil
    ) {
        self.videoID = videoID
        self.title = title
        self.author = author
        self.durationSeconds = durationSeconds
        self.languageCode = languageCode
        self.transcriptText = transcriptText
        self.watchURL = watchURL ?? URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
    }

    public var formattedDuration: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let hours = durationSeconds / 3600
        let mins = (durationSeconds % 3600) / 60
        let secs = durationSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    public var formattedForPrism: String {
        var meta: [String] = []
        if let author, !author.isEmpty { meta.append("Channel: \(author)") }
        if let dur = formattedDuration { meta.append("Duration: \(dur)") }
        if let lang = languageCode, !lang.isEmpty { meta.append("Captions: \(lang)") }
        meta.append("URL: \(watchURL.absoluteString)")

        return """
        # \(title)
        \(meta.joined(separator: " | "))

        \(transcriptText)
        """
    }
}

public enum PrismYouTubeError: Error, LocalizedError, Sendable {
    case invalidURL
    case fetchFailed(String)
    case noCaptionsAvailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Not a valid YouTube URL."
        case .fetchFailed(let detail):
            return "Could not load YouTube video: \(detail)"
        case .noCaptionsAvailable:
            return "No transcript/captions were found for this YouTube video."
        }
    }
}

public actor PrismYouTubeTranscriptCache {
    public static let shared = PrismYouTubeTranscriptCache()
    public nonisolated static let maxEntries = 32

    private struct Entry: Codable, Sendable {
        let transcript: PrismYouTubeTranscript
        let updatedAt: Date
    }

    /// The folder of the saved conversations of the Veto, where this file always was.
    public nonisolated static var defaultRootDirectory: URL {
        // Never allow unit test runs (`swift test` / `xctest`) to pollute the user's real Prism history!
        let env = ProcessInfo.processInfo.environment
        let procName = ProcessInfo.processInfo.processName.lowercased()
        let isRunningTests = env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || procName.contains("xctest")
            || procName.contains("testing-helper")
            || procName.hasSuffix("packagetests")
        if isRunningTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("minibox-prism-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("Prism", isDirectory: true)
    }

    private let fileURL: URL
    private var entries: [String: Entry] = [:]
    private var didLoad = false

    public init(
        fileURL: URL = defaultRootDirectory
            .appendingPathComponent("youtube-transcript-cache.json", isDirectory: false)
    ) {
        self.fileURL = fileURL
    }

    public func transcript(for videoID: String) -> PrismYouTubeTranscript? {
        guard !videoID.isEmpty else { return nil }
        loadIfNeeded()
        return entries[videoID]?.transcript
    }

    public func store(_ transcript: PrismYouTubeTranscript) {
        guard !transcript.videoID.isEmpty else { return }
        loadIfNeeded()
        entries[transcript.videoID] = Entry(transcript: transcript, updatedAt: Date())
        if entries.count > Self.maxEntries {
            let keepIDs = Set(
                entries
                    .sorted { $0.value.updatedAt > $1.value.updatedAt }
                    .prefix(Self.maxEntries)
                    .map(\.key)
            )
            entries = entries.filter { keepIDs.contains($0.key) }
        }
        persist()
    }

    public func remove(videoID: String) {
        guard !videoID.isEmpty else { return }
        loadIfNeeded()
        if entries.removeValue(forKey: videoID) != nil {
            persist()
        }
    }

    public func clear() {
        didLoad = true
        entries.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = [:]
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([String: Entry].self, from: data)) ?? [:]
    }

    private func persist() {
        let parent = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

public enum PrismYouTubeTranscriptFetcher {
    /// Returns the 11-char YouTube video ID if `raw` is a standalone YouTube URL (or URL with brief surrounding whitespace/quotes).
    public static func extractVideoID(from raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'"))
        guard !trimmed.isEmpty, trimmed.count <= 260, !trimmed.contains("\n") else {
            return nil
        }

        let normalized = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
            ? trimmed
            : (trimmed.contains("youtube.com/") || trimmed.contains("youtu.be/") ? "https://\(trimmed)" : "")
        guard !normalized.isEmpty,
              let url = URL(string: normalized),
              let host = url.host?.lowercased() else {
            return nil
        }

        let candidateID: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            candidateID = url.pathComponents.dropFirst().first
        } else if host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.first == "watch",
               let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
               let v = items.first(where: { $0.name == "v" })?.value {
                candidateID = v
            } else if let first = parts.first, ["live", "shorts", "embed", "v"].contains(first), parts.count >= 2 {
                candidateID = parts[1]
            } else {
                candidateID = nil
            }
        } else {
            candidateID = nil
        }

        guard let id = candidateID, isValidVideoID(id) else { return nil }
        return id
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
    }

    /// Fetches title, metadata, and timestamped transcript for a YouTube video (disk cache first, then native HTTP, then `yt-dlp` fallback if installed).
    public static func fetchTranscript(for videoID: String, isSaved: Bool = true) async throws -> PrismYouTubeTranscript {
        guard isValidVideoID(videoID) else { throw PrismYouTubeError.invalidURL }

        if let cached = await PrismYouTubeTranscriptCache.shared.transcript(for: videoID) {
            return cached
        }

        let fetched: PrismYouTubeTranscript
        do {
            fetched = try await fetchNative(videoID: videoID)
        } catch let nativeError {
            if let ytdlpResult = try? await fetchViaYTDLP(videoID: videoID) {
                fetched = ytdlpResult
            } else {
                throw nativeError
            }
        }
        if isSaved { await PrismYouTubeTranscriptCache.shared.store(fetched) }
        return fetched
    }

    // MARK: - Stage 1: Native Swift Watch Page + Innertube IOS/ANDROID Player + Caption Parser

    private static func fetchNative(videoID: String) async throws -> PrismYouTubeTranscript {
        guard let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)") else {
            throw PrismYouTubeError.invalidURL
        }

        var req = URLRequest(url: watchURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9,pt-BR;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue("CONSENT=YES+cb.20210328-17-p0.en+FX+417", forHTTPHeaderField: "Cookie")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            throw PrismYouTubeError.fetchFailed("HTTP error loading watch page")
        }

        // Primary: YouTube Innertube Player API (IOS client returns reliable non-empty timedtext captions)
        if let apiKey = extractInnertubeAPIKey(from: html) {
            let clients: [(name: String, version: String, ua: String)] = [
                ("IOS", "20.10.4", "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)"),
                ("ANDROID", "20.10.38", "com.google.android.youtube/20.10.38 (Linux; U; Android 14)")
            ]
            for client in clients {
                if let result = try? await fetchViaInnertube(
                    videoID: videoID,
                    apiKey: apiKey,
                    clientName: client.name,
                    clientVersion: client.version,
                    userAgent: client.ua,
                    watchURL: watchURL
                ) {
                    return result
                }
            }
        }

        // Fallback: Embedded watch-page ytInitialPlayerResponse
        guard let playerJSON = extractBalancedJSON(in: html, afterMarker: "ytInitialPlayerResponse = ")
            ?? extractBalancedJSON(in: html, afterMarker: "var ytInitialPlayerResponse = "),
              let jsonData = playerJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw PrismYouTubeError.fetchFailed("Could not locate player metadata")
        }

        return try await fetchCaptionTrack(
            fromPlayerRoot: root,
            videoID: videoID,
            watchURL: watchURL,
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"
        )
    }

    public static func extractInnertubeAPIKey(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #""INNERTUBE_API_KEY"\s*:\s*"([^"]+)""#) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let key = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private static func fetchViaInnertube(
        videoID: String,
        apiKey: String,
        clientName: String,
        clientVersion: String,
        userAgent: String,
        watchURL: URL
    ) async throws -> PrismYouTubeTranscript {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?key=\(apiKey)") else {
            throw PrismYouTubeError.invalidURL
        }
        let payload: [String: Any] = [
            "videoId": videoID,
            "context": [
                "client": [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US"
                ]
            ]
        ]

        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PrismYouTubeError.fetchFailed("Innertube \(clientName) returned error")
        }

        return try await fetchCaptionTrack(
            fromPlayerRoot: root,
            videoID: videoID,
            watchURL: watchURL,
            userAgent: userAgent
        )
    }

    private static func fetchCaptionTrack(
        fromPlayerRoot root: [String: Any],
        videoID: String,
        watchURL: URL,
        userAgent: String
    ) async throws -> PrismYouTubeTranscript {
        let details = root["videoDetails"] as? [String: Any]
        let title = (details?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "YouTube Video \(videoID)"
        let author = details?["author"] as? String
        let lengthSec = (details?["lengthSeconds"] as? String).flatMap(Int.init)

        guard let captions = root["captions"] as? [String: Any],
              let renderer = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
              let tracks = renderer["captionTracks"] as? [[String: Any]],
              !tracks.isEmpty else {
            throw PrismYouTubeError.noCaptionsAvailable
        }

        let bestTrack = pickBestCaptionTrack(tracks)
        guard let baseURLString = bestTrack?["baseUrl"] as? String,
              let baseURL = URL(string: baseURLString) else {
            throw PrismYouTubeError.noCaptionsAvailable
        }
        let langCode = bestTrack?["languageCode"] as? String

        // 1. Try direct XML timedtext first (IOS Innertube URLs return full XML reliably)
        var xmlReq = URLRequest(url: baseURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        xmlReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let (xmlData, xmlResp) = try? await URLSession.shared.data(for: xmlReq),
           let xmlHTTP = xmlResp as? HTTPURLResponse,
           (200..<300).contains(xmlHTTP.statusCode),
           let xmlString = String(data: xmlData, encoding: .utf8) {
            let parsedXML = parseTimedTextXML(xmlString)
            if !parsedXML.isEmpty {
                return PrismYouTubeTranscript(
                    videoID: videoID,
                    title: title,
                    author: author,
                    durationSeconds: lengthSec,
                    languageCode: langCode,
                    transcriptText: parsedXML,
                    watchURL: watchURL
                )
            }
        }

        // 2. Fallback to fmt=json3
        var json3Components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var qItems = json3Components?.queryItems ?? []
        qItems.removeAll { $0.name == "fmt" }
        qItems.append(URLQueryItem(name: "fmt", value: "json3"))
        json3Components?.queryItems = qItems

        if let json3URL = json3Components?.url {
            var capReq = URLRequest(url: json3URL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
            capReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let (capData, capResp) = try? await URLSession.shared.data(for: capReq),
               let capHTTP = capResp as? HTTPURLResponse,
               (200..<300).contains(capHTTP.statusCode),
               let parsed = parseJSON3Transcript(data: capData),
               !parsed.isEmpty {
                return PrismYouTubeTranscript(
                    videoID: videoID,
                    title: title,
                    author: author,
                    durationSeconds: lengthSec,
                    languageCode: langCode,
                    transcriptText: parsed,
                    watchURL: watchURL
                )
            }
        }

        throw PrismYouTubeError.noCaptionsAvailable
    }

    private static func pickBestCaptionTrack(_ tracks: [[String: Any]]) -> [String: Any]? {
        // Prefer manual captions over auto-generated ASR, and prefer pt/en when multiple exist
        let scored = tracks.map { track -> ([String: Any], Int) in
            let kind = (track["kind"] as? String)?.lowercased() ?? ""
            let lang = (track["languageCode"] as? String)?.lowercased() ?? ""
            var score = 0
            if kind != "asr" { score += 50 }
            if lang == "pt-br" || lang == "pt" { score += 25 }
            else if lang.hasPrefix("en") { score += 20 }
            return (track, score)
        }
        return scored.max(by: { $0.1 < $1.1 })?.0
    }

    /// Extracts a balanced JSON object `{...}` starting right after `marker` in an HTML string.
    public static func extractBalancedJSON(in text: String, afterMarker marker: String) -> String? {
        guard let markerRange = text.range(of: marker) else { return nil }
        var idx = markerRange.upperBound
        while idx < text.endIndex && text[idx] != "{" {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex else { return nil }

        let start = idx
        var depth = 0
        var inString = false
        var escaped = false

        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    /// Parses YouTube's `fmt=json3` timed-text JSON into clean paragraphs with periodic `[MM:SS]` markers.
    public static func parseJSON3Transcript(data: Data) -> String? {
        struct Wire: Decodable {
            struct Event: Decodable {
                struct Seg: Decodable { let utf8: String? }
                let tStartMs: Int?
                let segs: [Seg]?
            }
            let events: [Event]?
        }

        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              let events = wire.events else { return nil }

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastMarkerSecond = -999

        for ev in events {
            guard let segs = ev.segs else { continue }
            let joined = segs.compactMap(\.utf8).joined()
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { continue }

            let sec = max(0, (ev.tStartMs ?? 0) / 1000)
            if sec - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(formatTimestamp(seconds: sec))]")
                lastMarkerSecond = sec
            }
            currentWords.append(joined)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        let result = paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// Parses YouTube's XML caption track (`<text start="12.3">...</text>`) into timestamped paragraphs.
    public static func parseTimedTextXML(_ xml: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<text[^>]*start="([0-9.]+)"[^>]*>(.*?)</text>"#, options: [.dotMatchesLineSeparators]) else {
            return ""
        }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastMarkerSecond = -999

        for m in matches {
            guard m.numberOfRanges >= 3 else { continue }
            let sec = Int(Double(ns.substring(with: m.range(at: 1))) ?? 0)
            let rawBody = decodeHTMLEntities(ns.substring(with: m.range(at: 2)))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawBody.isEmpty else { continue }

            if sec - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(formatTimestamp(seconds: sec))]")
                lastMarkerSecond = sec
            }
            currentWords.append(rawBody)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Stage 2: Optional `yt-dlp` Fallback (if installed on the user's Mac)

    private static func fetchViaYTDLP(videoID: String) async throws -> PrismYouTubeTranscript {
        let candidates = [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/yt-dlp").path
        ]
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw PrismYouTubeError.noCaptionsAvailable
        }

        let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-yt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binary)
            proc.currentDirectoryURL = tmpDir
            proc.arguments = [
                "--skip-download",
                "--write-sub",
                "--write-auto-sub",
                "--sub-lang", "pt,pt-BR,en,en-US",
                "--sub-format", "vtt",
                "--print", "%(title)s\t%(uploader)s\t%(duration)s",
                "-o", "video.%(ext)s",
                watchURL.absoluteString
            ]
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()

            let metaOut = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let metaParts = metaOut.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\t")
            let title = metaParts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube Video \(videoID)"
            let author = metaParts.count > 1 && !metaParts[1].isEmpty ? metaParts[1] : nil
            let duration = metaParts.count > 2 ? Int(metaParts[2]) : nil

            let files = (try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)) ?? []
            guard let vttURL = files.first(where: { $0.pathExtension.lowercased() == "vtt" }),
                  let rawVTT = try? String(contentsOf: vttURL, encoding: .utf8) else {
                throw PrismYouTubeError.noCaptionsAvailable
            }

            let clean = PrismSubtitleParser.parse(rawVTT)
            guard !clean.isEmpty else { throw PrismYouTubeError.noCaptionsAvailable }

            return PrismYouTubeTranscript(
                videoID: videoID,
                title: title,
                author: author,
                durationSeconds: duration,
                languageCode: nil,
                transcriptText: clean,
                watchURL: watchURL
            )
        }.value
    }

    public static func formatTimestamp(seconds: Int) -> String {
        PrismSubtitleParser.formatTimestamp(seconds: seconds)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        // YouTube timedtext XML frequently double-escapes entities (e.g. `It&amp;#39;s`), so decode in two passes.
        var s = text
        for _ in 0..<2 {
            s = s
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&#x27;", with: "'")
        }
        return s
    }
}
