import CoreGraphics
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

// MARK: - Slack Link Parsing & Extraction

/// Parsed Slack message or thread permalink (`.slack.com/archives/...`, `app.slack.com/client/...`, or `slack://channel?...`).
public struct MiniBoxSlackLink: Equatable, Hashable, Sendable {
    public let rawURL: String
    public let workspaceHost: String?
    public let channelID: String
    public let messageTS: String
    public let threadTS: String?

    public var rootTS: String { threadTS ?? messageTS }

    public var canonicalURLString: String {
        let host = workspaceHost ?? "slack.com"
        let cleanTS = messageTS.replacingOccurrences(of: ".", with: "")
        var base = "https://\(host)/archives/\(channelID)/p\(cleanTS)"
        if let threadTS, threadTS != messageTS {
            base += "?thread_ts=\(threadTS)&cid=\(channelID)"
        }
        return base
    }

    public static func parse(_ raw: String) -> MiniBoxSlackLink? {
        let candidate = unwrapSlackToken(raw)
        guard !candidate.isEmpty, let components = URLComponents(string: candidate) else {
            return nil
        }

        let scheme = (components.scheme ?? "").lowercased()
        let queryItems = components.queryItems ?? []

        // 1. Native deep link: slack://channel?team=T...&id=C...&message=1734456789.123456[&thread_ts=...]
        if scheme == "slack" {
            guard (components.host ?? "").lowercased() == "channel" else { return nil }
            guard let channel = queryValue("id", in: queryItems), isValidChannelID(channel) else { return nil }
            let rawMsg = queryValue("message", in: queryItems) ?? queryValue("ts", in: queryItems)
            guard let msg = rawMsg.flatMap(normalizeTimestamp) else { return nil }
            let thread = queryValue("thread_ts", in: queryItems).flatMap(normalizeTimestamp)
            return MiniBoxSlackLink(
                rawURL: candidate,
                workspaceHost: nil,
                channelID: channel,
                messageTS: msg,
                threadTS: thread
            )
        }

        guard scheme == "https" || scheme == "http", let host = components.host?.lowercased(),
              host == "slack.com" || host.hasSuffix(".slack.com") else {
            return nil
        }

        let parts = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        // 2. Standard web/archive link: /archives/<CHANNEL>/p<DIGITS>[?thread_ts=<TS>&cid=<CHANNEL>]
        if parts.count >= 3, parts[0] == "archives" {
            let channel = parts[1].uppercased()
            let pSegment = parts[2]
            guard isValidChannelID(channel), let msg = parsePermalinkTS(pSegment) else {
                return nil
            }
            let thread = queryValue("thread_ts", in: queryItems).flatMap(normalizeTimestamp)
            let resolvedHost = (host == "app.slack.com" || host == "slack.com") ? nil : host
            return MiniBoxSlackLink(
                rawURL: candidate,
                workspaceHost: resolvedHost,
                channelID: channel,
                messageTS: msg,
                threadTS: thread
            )
        }

        // 3. Client route: /client/<TEAM>/<CHANNEL>/thread/<CHANNEL>-<TS>
        if parts.count >= 5, parts[0] == "client", parts[3] == "thread" {
            let channel = parts[2].uppercased()
            let slug = parts[4]
            guard isValidChannelID(channel),
                  let dash = slug.lastIndex(of: "-"),
                  let ts = normalizeTimestamp(String(slug[slug.index(after: dash)...])) else {
                return nil
            }
            return MiniBoxSlackLink(
                rawURL: candidate,
                workspaceHost: nil,
                channelID: channel,
                messageTS: ts,
                threadTS: nil
            )
        }

        return nil
    }

    /// Scans `text` for Slack permalinks (including `<url|label>` markup) and returns deduplicated links + remaining text.
    public static func extractAll(from text: String) -> (links: [MiniBoxSlackLink], remainingText: String) {
        let pattern = #"<(?:https?://[^>\s]*slack\.com/[^>\s]+|slack://[^>\s]+)>|(?:https?://[^\s<>]*slack\.com/[^\s<>]+|slack://[^\s<>]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return ([], text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return ([], text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        struct DedupeKey: Hashable {
            let channelID: String
            let messageTS: String
            let threadTS: String?
        }

        var links: [MiniBoxSlackLink] = []
        var seen: Set<DedupeKey> = []
        var rangesToRemove: [NSRange] = []

        for match in matches {
            let rawToken = nsText.substring(with: match.range)
            // Trim trailing sentence punctuation on bare URLs; drop glued `.` / `,` alongside the URL so prose stays clean.
            let strippedLength: Int
            let tokenForParse: String
            if rawToken.hasPrefix("<") && rawToken.hasSuffix(">") {
                tokenForParse = rawToken
                strippedLength = match.range.length
            } else {
                var clean = rawToken
                while let last = clean.last, ".,);]!?\"'".contains(last) {
                    clean.removeLast()
                }
                tokenForParse = clean
                let removed = String(rawToken.dropFirst(clean.count))
                let gluedPunctuationOnly = !removed.isEmpty && removed.allSatisfy { ".,;".contains($0) }
                strippedLength = gluedPunctuationOnly ? match.range.length : (clean as NSString).length
            }
            guard let parsed = parse(tokenForParse) else { continue }
            rangesToRemove.append(NSRange(location: match.range.location, length: strippedLength))
            let key = DedupeKey(channelID: parsed.channelID, messageTS: parsed.messageTS, threadTS: parsed.threadTS)
            if seen.insert(key).inserted {
                links.append(parsed)
            }
        }

        guard !links.isEmpty else {
            return ([], text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let mutable = NSMutableString(string: text)
        for range in rangesToRemove.reversed() {
            mutable.replaceCharacters(in: range, with: "")
        }
        let cleanedRemaining = (mutable as String)
            .components(separatedBy: .newlines)
            .map { line in
                line.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return (links, cleanedRemaining)
    }

    public static func isStandaloneLink(_ text: String) -> Bool {
        let extracted = extractAll(from: text)
        return extracted.links.count == 1 && extracted.remainingText.isEmpty
    }

    // MARK: Helpers

    private static func unwrapSlackToken(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("<") && s.hasSuffix(">") && s.count >= 2 {
            s.removeFirst()
            s.removeLast()
            if let pipe = s.firstIndex(of: "|") {
                s = String(s[..<pipe])
            }
        }
        while let last = s.last, ".,);]!?\"'".contains(last) {
            s.removeLast()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func queryValue(_ name: String, in items: [URLQueryItem]) -> String? {
        items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isValidChannelID(_ channel: String) -> Bool {
        guard channel.count >= 7, let first = channel.first, ["C", "G", "D"].contains(first) else {
            return false
        }
        return channel.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    private static func parsePermalinkTS(_ segment: String) -> String? {
        guard segment.hasPrefix("p") || segment.hasPrefix("P") else { return nil }
        let digits = String(segment.dropFirst())
        guard digits.count >= 12, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let splitIdx = digits.index(digits.endIndex, offsetBy: -6)
        return "\(digits[..<splitIdx]).\(digits[splitIdx...])"
    }

    private static func normalizeTimestamp(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              (8...12).contains(parts[0].count),
              (3...9).contains(parts[1].count),
              parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Slack Errors & Auth Metadata

public enum MiniBoxSlackError: Error, LocalizedError, Equatable, Sendable {
    case missingToken
    case invalidURL
    case invalidAuth
    case missingScope(String)
    case channelAccessDenied
    case messageNotFound
    case rateLimited(Int)
    case apiError(String)
    case network(String)

    public var needsSettingsAction: Bool {
        switch self {
        case .missingToken, .invalidAuth, .missingScope: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return L("Nenhuma chave do Slack configurada. Adicione em Ajustes → Chat → Slack.")
        case .invalidURL:
            return L("Esse link não parece uma mensagem ou thread válida do Slack.")
        case .invalidAuth:
            return L("A chave do Slack foi recusada ou expirou. Atualize em Ajustes → Chat → Slack.")
        case .missingScope(let needed):
            let hint = needed.isEmpty ? "" : L(" (falta permissão: \(needed))")
            return L("A chave do Slack não tem permissão para ler esse histórico\(hint).")
        case .channelAccessDenied:
            return L("Sem acesso ao canal dessa mensagem (em canais privados ou DMs, use uma chave pessoal xoxp- ou convide o app).")
        case .messageNotFound:
            return L("Não encontrei essa mensagem ou thread no Slack.")
        case .rateLimited(let seconds):
            return L("O Slack pediu uma pausa (\(seconds)s) por excesso de chamadas. Tente novamente já já.")
        case .apiError(let code):
            return L("O Slack retornou um erro (\(code)).")
        case .network(let detail):
            return L("Não consegui falar com o Slack (\(detail)).")
        }
    }
}

public struct MiniBoxSlackAuthInfo: Equatable, Sendable {
    public let teamName: String
    public let userName: String
    public let userID: String?
    public let tokenKind: String
    public let scopes: [String]

    public var readAccessSummaryPTBR: String? {
        let lower = Set(scopes.map { $0.lowercased() })
        var parts: [String] = []
        if lower.contains("channels:history") {
            parts.append(L("canais públicos"))
        }
        if lower.contains("groups:history") {
            parts.append(L("privados"))
        }
        if lower.contains("im:history") || lower.contains("mpim:history") {
            parts.append("DMs")
        }
        guard !parts.isEmpty else { return nil }
        let joined: String
        switch parts.count {
        case 1: joined = parts[0]
        case 2: joined = parts.joined(separator: L(" e "))
        default: joined = parts.dropLast().joined(separator: ", ") + L(" e ") + (parts.last ?? "")
        }
        return L("lê \(joined)")
    }

    public init(teamName: String, userName: String, userID: String? = nil, tokenKind: String, scopes: [String] = []) {
        self.teamName = teamName
        self.userName = userName
        self.userID = userID
        self.tokenKind = tokenKind
        self.scopes = scopes
    }
}

// MARK: - Secure Token Store (MiniBoxProtectedSecretStore)

@MainActor
@Observable
public final class MiniBoxSlackTokenStore {
    public static let shared = MiniBoxSlackTokenStore()
    public static let openSettingsNotification = Notification.Name("minibox.slack.openSettings")

    private static let service = "com.tiago.minibox.slack"
    private static let account = "user-token"
    private static let teamNameKey = "minibox.slack.teamName"
    private static let userNameKey = "minibox.slack.userName"
    private static let tokenKindKey = "minibox.slack.tokenKind"
    private static let readSummaryKey = "minibox.slack.readSummary"

    public private(set) var isConfigured: Bool = false
    public private(set) var teamName: String?
    public private(set) var userName: String?
    public private(set) var tokenKind: String?
    public private(set) var readSummary: String?

    @ObservationIgnored private let secretStore: MiniBoxProtectedSecretStore
    @ObservationIgnored private let defaults: UserDefaults

    public init(secretStore: MiniBoxProtectedSecretStore? = nil, defaults: UserDefaults? = nil) {
        if let secretStore, let defaults {
            self.secretStore = secretStore
            self.defaults = defaults
        } else {
            let env = ProcessInfo.processInfo.environment
            let isTest = env["XCTestConfigurationFilePath"] != nil
                || env["SWIFT_TESTING_ENABLED"] != nil
                || NSClassFromString("XCTestCase") != nil
            if isTest {
                let rawTmp = FileManager.default.temporaryDirectory.path
                let realTmp = realpath(rawTmp, nil).map { ptr in
                    defer { free(ptr) }
                    return URL(fileURLWithPath: String(cString: ptr), isDirectory: true)
                } ?? FileManager.default.temporaryDirectory
                let testSecrets = realTmp
                    .appendingPathComponent("minibox-test-slack-secrets-\(UUID().uuidString)", isDirectory: true)
                self.secretStore = secretStore ?? MiniBoxProtectedSecretStore(directoryURL: testSecrets)
                self.defaults = defaults ?? (UserDefaults(suiteName: "minibox.test.slack.\(UUID().uuidString)") ?? .standard)
            } else {
                self.secretStore = secretStore ?? .shared
                self.defaults = defaults ?? .standard
            }
        }
        reloadMetadata()
    }

    public static func requestOpenSettings() {
        NotificationCenter.default.post(name: openSettingsNotification, object: nil)
    }

    public func currentToken() -> String? {
        guard let raw = secretStore.read(service: Self.service, account: Self.account) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func saveToken(_ rawToken: String, auth: MiniBoxSlackAuthInfo? = nil) throws {
        let cleaned = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            clearToken()
            return
        }
        try secretStore.save(token: cleaned, service: Self.service, account: Self.account)

        let kind = auth?.tokenKind ?? Self.detectTokenKind(cleaned)
        defaults.set(kind, forKey: Self.tokenKindKey)
        if let auth {
            defaults.set(auth.teamName, forKey: Self.teamNameKey)
            defaults.set(auth.userName, forKey: Self.userNameKey)
            if let summary = auth.readAccessSummaryPTBR {
                defaults.set(summary, forKey: Self.readSummaryKey)
            } else {
                defaults.removeObject(forKey: Self.readSummaryKey)
            }
        } else {
            defaults.removeObject(forKey: Self.teamNameKey)
            defaults.removeObject(forKey: Self.userNameKey)
            defaults.removeObject(forKey: Self.readSummaryKey)
        }
        reloadMetadata()
    }

    public func updateAuthMetadata(_ auth: MiniBoxSlackAuthInfo) {
        defaults.set(auth.teamName, forKey: Self.teamNameKey)
        defaults.set(auth.userName, forKey: Self.userNameKey)
        defaults.set(auth.tokenKind, forKey: Self.tokenKindKey)
        if let summary = auth.readAccessSummaryPTBR {
            defaults.set(summary, forKey: Self.readSummaryKey)
        } else {
            defaults.removeObject(forKey: Self.readSummaryKey)
        }
        reloadMetadata()
    }

    public func clearToken() {
        secretStore.delete(service: Self.service, account: Self.account)
        defaults.removeObject(forKey: Self.teamNameKey)
        defaults.removeObject(forKey: Self.userNameKey)
        defaults.removeObject(forKey: Self.tokenKindKey)
        defaults.removeObject(forKey: Self.readSummaryKey)
        reloadMetadata()
    }

    public func reloadMetadata() {
        let hasToken = currentToken() != nil
        isConfigured = hasToken
        if hasToken {
            teamName = defaults.string(forKey: Self.teamNameKey)
            userName = defaults.string(forKey: Self.userNameKey)
            tokenKind = defaults.string(forKey: Self.tokenKindKey)
            readSummary = defaults.string(forKey: Self.readSummaryKey)
        } else {
            teamName = nil
            userName = nil
            tokenKind = nil
            readSummary = nil
        }
    }

    public nonisolated static func detectTokenKind(_ token: String) -> String {
        let lower = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("xoxp-") { return "xoxp" }
        if lower.hasPrefix("xoxb-") { return "xoxb" }
        if lower.hasPrefix("xoxa-") { return "xoxa" }
        if lower.hasPrefix("xoxr-") { return "xoxr" }
        return "custom"
    }

    public nonisolated static func looksLikeSlackToken(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 20, !trimmed.contains(where: \.isWhitespace) else { return false }
        let lower = trimmed.lowercased()
        return lower.hasPrefix("xoxp-") || lower.hasPrefix("xoxb-") || lower.hasPrefix("xoxa-") || lower.hasPrefix("xoxr-")
    }
}

// MARK: - Slack Thread Models & API Client

public struct MiniBoxSlackMessage: Equatable, Sendable, Identifiable {
    public let id: String
    public let ts: String
    public let authorID: String?
    public let authorName: String
    public let timestamp: Date?
    public let formattedText: String
    public let isTargetMessage: Bool

    public init(
        id: String,
        ts: String,
        authorID: String?,
        authorName: String,
        timestamp: Date?,
        formattedText: String,
        isTargetMessage: Bool
    ) {
        self.id = id
        self.ts = ts
        self.authorID = authorID
        self.authorName = authorName
        self.timestamp = timestamp
        self.formattedText = formattedText
        self.isTargetMessage = isTargetMessage
    }
}

public struct MiniBoxSlackThread: Equatable, Sendable {
    public let link: MiniBoxSlackLink
    public let channelName: String
    public let channelPurpose: String?
    public let participants: [String]
    public let messages: [MiniBoxSlackMessage]
    public let formattedForChat: String

    public var sourceLabel: String {
        "Slack · \(channelName)"
    }

    public var title: String {
        let snippet = messages.first?.formattedText
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if snippet.isEmpty {
            return sourceLabel
        }
        let clipped = snippet.count > 42 ? String(snippet.prefix(40)).trimmingCharacters(in: .whitespaces) + "…" : snippet
        return "\(sourceLabel) — \(clipped)"
    }
}

public actor MiniBoxSlackUserCache {
    public static let shared = MiniBoxSlackUserCache()

    private var names: [String: String] = [:]

    public init() {}

    public func name(for userID: String) -> String? {
        names[userID]
    }

    public func set(_ displayName: String, for userID: String) {
        names[userID] = displayName
    }
}

// MARK: - Structured Display Model for Chat

public struct MiniBoxSlackReactionDisplay: Identifiable, Equatable, Sendable {
    public let id: String
    public let symbol: String
    public let count: Int
    public let isCustomName: Bool

    public init(id: String, symbol: String, count: Int, isCustomName: Bool) {
        self.id = id
        self.symbol = symbol
        self.count = count
        self.isCustomName = isCustomName
    }
}

public struct MiniBoxSlackAttachmentFileDisplay: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: String?
    public let isImage: Bool
    public let downloadURL: URL?

    public init(id: String, name: String, kind: String?, isImage: Bool = false, downloadURL: URL? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isImage = isImage
        self.downloadURL = downloadURL
    }
}

public struct MiniBoxSlackDownloadedImage: Equatable, Sendable {
    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(pngData: Data, pixelWidth: Int, pixelHeight: Int) {
        self.pngData = pngData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public actor MiniBoxSlackImageCache {
    public static let shared = MiniBoxSlackImageCache()

    private var entries: [String: MiniBoxSlackDownloadedImage] = [:]
    private var order: [String] = []
    private let maxEntries = 24

    public init() {}

    public func image(for urlString: String) -> MiniBoxSlackDownloadedImage? {
        entries[urlString]
    }

    public func set(_ image: MiniBoxSlackDownloadedImage, for urlString: String) {
        if entries[urlString] == nil {
            order.append(urlString)
        }
        entries[urlString] = image
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
}

public struct MiniBoxSlackMessageDisplay: Identifiable, Equatable, Sendable {
    public let id: String
    public let authorName: String
    public let initials: String
    public let clock: String
    public let isTargetMessage: Bool
    public let bodyText: String
    public let quotes: [String]
    public let files: [MiniBoxSlackAttachmentFileDisplay]
    public let reactions: [MiniBoxSlackReactionDisplay]

    public init(
        id: String,
        authorName: String,
        initials: String,
        clock: String,
        isTargetMessage: Bool,
        bodyText: String,
        quotes: [String],
        files: [MiniBoxSlackAttachmentFileDisplay],
        reactions: [MiniBoxSlackReactionDisplay]
    ) {
        self.id = id
        self.authorName = authorName
        self.initials = initials
        self.clock = clock
        self.isTargetMessage = isTargetMessage
        self.bodyText = bodyText
        self.quotes = quotes
        self.files = files
        self.reactions = reactions
    }
}

public struct MiniBoxSlackThreadDisplay: Identifiable, Equatable, Sendable {
    public static let questionSeparator = "\n\n<!--veto-slack-question-->\n"

    public let id: String
    public let channelName: String
    public let isDirectOrGroup: Bool
    public let linkURL: URL?
    public let channelPurpose: String?
    public let participants: [String]
    public let messageCount: Int
    public let messages: [MiniBoxSlackMessageDisplay]

    public init(
        id: String,
        channelName: String,
        isDirectOrGroup: Bool,
        linkURL: URL?,
        channelPurpose: String?,
        participants: [String],
        messageCount: Int,
        messages: [MiniBoxSlackMessageDisplay]
    ) {
        self.id = id
        self.channelName = channelName
        self.isDirectOrGroup = isDirectOrGroup
        self.linkURL = linkURL
        self.channelPurpose = channelPurpose
        self.participants = participants
        self.messageCount = messageCount
        self.messages = messages
    }

    public static func composeTurnDisplay(threadsMarkdown: String, userQuestion: String?) -> String {
        let base = threadsMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let question = userQuestion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !question.isEmpty else {
            return base
        }
        return base + questionSeparator + question
    }

    public static func splitTurnDisplay(_ displayPrompt: String) -> (threads: [MiniBoxSlackThreadDisplay], userQuestion: String?) {
        if let range = displayPrompt.range(of: questionSeparator) {
            let threadPart = String(displayPrompt[..<range.lowerBound])
            let questionPart = String(displayPrompt[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = parse(from: threadPart)
            if parsed.isEmpty {
                return ([], displayPrompt.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return (parsed, questionPart.isEmpty ? nil : questionPart)
        }
        let parsed = parse(from: displayPrompt)
        if parsed.isEmpty {
            return ([], nil)
        }
        return (parsed, nil)
    }

    public static func parse(from formattedText: String) -> [MiniBoxSlackThreadDisplay] {
        let trimmed = formattedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let blocks = trimmed.components(separatedBy: "\n\n---\n\n")
        var parsedThreads: [MiniBoxSlackThreadDisplay] = []
        for (blockIdx, rawBlock) in blocks.enumerated() {
            if let thread = parseSingleBlock(rawBlock, fallbackIndex: blockIdx) {
                parsedThreads.append(thread)
            }
        }
        return parsedThreads
    }

    private static func parseSingleBlock(_ rawBlock: String, fallbackIndex: Int) -> MiniBoxSlackThreadDisplay? {
        let lines = rawBlock.components(separatedBy: .newlines)
        guard let headerRaw = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              headerRaw.hasPrefix("# Slack · ") else {
            return nil
        }

        let channelName = String(headerRaw.dropFirst("# Slack · ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channelName.isEmpty else { return nil }
        let isDirectOrGroup = channelName.hasPrefix("DM") || channelName.hasPrefix("Mensagem") || channelName.hasPrefix("Grupo")
            || channelName.hasPrefix("Direct Message") || channelName.hasPrefix("Group (")

        var linkURL: URL?
        var participants: [String] = []
        var declaredCount: Int?
        var channelPurpose: String?
        var index = 1

        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                index += 1
                break
            }
            if line.hasPrefix("Link:") {
                let rawURL = String(line.dropFirst("Link:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                linkURL = URL(string: rawURL)
            } else if line.hasPrefix("Mensagens:") {
                let after = String(line.dropFirst("Mensagens:".count))
                let parts = after.components(separatedBy: " · Participantes:")
                if let countStr = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let countVal = Int(countStr) {
                    declaredCount = countVal
                }
                if parts.count > 1 {
                    participants = parts[1]
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                }
            } else if line.hasPrefix("Canal:") {
                let rawPurpose = String(line.dropFirst("Canal:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanedPurpose = cleanLegacyMarkup(rawPurpose)
                channelPurpose = cleanedPurpose.isEmpty ? nil : cleanedPurpose
            } else {
                break
            }
            index += 1
        }

        guard linkURL != nil || declaredCount != nil else { return nil }

        let headerRegex = try? NSRegularExpression(pattern: #"^\[([^\]]+)\]\s+\*\*(.+?)\*\*(\s+\(mensagem do link\))?:\s*$"#)
        var messages: [MiniBoxSlackMessageDisplay] = []
        var currentHeader: (clock: String, author: String, isTarget: Bool)?
        var currentBodyLines: [String] = []

        func flushMessage() {
            guard let header = currentHeader else { return }
            let msgIndex = messages.count
            let parsed = parseMessageBody(lines: currentBodyLines, msgIndex: msgIndex)
            let msgID = "\(linkURL?.absoluteString ?? channelName)-\(msgIndex)-\(header.clock)-\(header.author)"
            messages.append(
                MiniBoxSlackMessageDisplay(
                    id: msgID,
                    authorName: header.author,
                    initials: authorInitials(for: header.author),
                    clock: header.clock,
                    isTargetMessage: header.isTarget,
                    bodyText: parsed.bodyText,
                    quotes: parsed.quotes,
                    files: parsed.files,
                    reactions: parsed.reactions
                )
            )
            currentHeader = nil
            currentBodyLines = []
        }

        while index < lines.count {
            let line = lines[index]
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let headerRegex,
               let match = headerRegex.firstMatch(in: trimmedLine, range: NSRange(location: 0, length: (trimmedLine as NSString).length)) {
                flushMessage()
                let ns = trimmedLine as NSString
                let clock = ns.substring(with: match.range(at: 1))
                let author = ns.substring(with: match.range(at: 2))
                let isTarget = match.range(at: 3).location != NSNotFound
                currentHeader = (clock, author, isTarget)
            } else if currentHeader != nil {
                currentBodyLines.append(line)
            }
            index += 1
        }
        flushMessage()

        guard !messages.isEmpty else { return nil }

        return MiniBoxSlackThreadDisplay(
            id: (linkURL?.absoluteString ?? channelName) + "#\(fallbackIndex)",
            channelName: channelName,
            isDirectOrGroup: isDirectOrGroup,
            linkURL: linkURL,
            channelPurpose: channelPurpose,
            participants: participants,
            messageCount: declaredCount ?? messages.count,
            messages: messages
        )
    }

    private static func parseMessageBody(
        lines: [String],
        msgIndex: Int
    ) -> (bodyText: String, quotes: [String], files: [MiniBoxSlackAttachmentFileDisplay], reactions: [MiniBoxSlackReactionDisplay]) {
        var working = lines
        while working.first?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            working.removeFirst()
        }
        while working.last?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            working.removeLast()
        }

        var reactions: [MiniBoxSlackReactionDisplay] = []
        if let last = working.last?.trimmingCharacters(in: .whitespacesAndNewlines),
           last.hasPrefix("Reações:") {
            let rawList = String(last.dropFirst("Reações:".count))
            reactions = parseReactionsLine(rawList, msgIndex: msgIndex)
            working.removeLast()
        }

        var files: [MiniBoxSlackAttachmentFileDisplay] = []
        while let last = working.last?.trimmingCharacters(in: .whitespacesAndNewlines),
              isAttachmentOnlyLine(last) {
            let extracted = extractFiles(from: last, msgIndex: msgIndex, startOffset: files.count)
            files.insert(contentsOf: extracted, at: 0)
            working.removeLast()
        }

        var quoteGroups: [String] = []
        var activeQuote: [String] = []
        var bodyLines: [String] = []

        func flushQuote() {
            guard !activeQuote.isEmpty else { return }
            let joined = cleanLegacyMarkup(activeQuote.joined(separator: "\n"))
            if !joined.isEmpty { quoteGroups.append(joined) }
            activeQuote = []
        }

        for rawLine in working {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                let inner = trimmed == ">" ? "" : String(trimmed.dropFirst(2))
                activeQuote.append(inner)
            } else {
                flushQuote()
                bodyLines.append(rawLine)
            }
        }
        flushQuote()

        while bodyLines.last?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
            bodyLines.removeLast()
        }

        let bodyText = cleanLegacyMarkup(bodyLines.joined(separator: "\n"))
        return (bodyText, quoteGroups, files, reactions)
    }

    private static func isAttachmentOnlyLine(_ line: String) -> Bool {
        guard line.contains("[Anexo:") || line.contains("[Imagem:") else { return false }
        let stripped = line.replacingOccurrences(of: #"\[(?:Anexo|Imagem):[^\]]+\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty
    }

    private static func extractFiles(from line: String, msgIndex: Int, startOffset: Int) -> [MiniBoxSlackAttachmentFileDisplay] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(Anexo|Imagem):\s*([^\]]+)\]"#) else { return [] }
        let ns = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        return matches.enumerated().compactMap { idx, match in
            let tag = ns.substring(with: match.range(at: 1))
            let rawInner = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawInner.isEmpty else { return nil }

            let isImageTag = (tag == "Imagem")
            var labelPart = rawInner
            var downloadURL: URL?

            if isImageTag, let pipeRange = rawInner.range(of: "|", options: .backwards) {
                let candidateURL = String(rawInner[pipeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: candidateURL), MiniBoxSlackClient.isAllowedSlackFileURL(url) {
                    downloadURL = url
                    labelPart = String(rawInner[..<pipeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            if labelPart.hasSuffix(")"), let openParen = labelPart.lastIndex(of: "("), openParen > labelPart.startIndex {
                let prefixSpaceIdx = labelPart.index(before: openParen)
                if labelPart[prefixSpaceIdx] == " " {
                    let name = String(labelPart[..<prefixSpaceIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let kind = String(labelPart[labelPart.index(after: openParen)..<labelPart.index(before: labelPart.endIndex)])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        return MiniBoxSlackAttachmentFileDisplay(
                            id: "file-\(msgIndex)-\(startOffset + idx)-\(name)-\(downloadURL?.absoluteString ?? "")",
                            name: name,
                            kind: kind.isEmpty ? nil : kind,
                            isImage: isImageTag,
                            downloadURL: downloadURL
                        )
                    }
                }
            }
            return MiniBoxSlackAttachmentFileDisplay(
                id: "file-\(msgIndex)-\(startOffset + idx)-\(labelPart)-\(downloadURL?.absoluteString ?? "")",
                name: labelPart,
                kind: nil,
                isImage: isImageTag,
                downloadURL: downloadURL
            )
        }
    }

    private static func parseReactionsLine(_ rawList: String, msgIndex: Int) -> [MiniBoxSlackReactionDisplay] {
        let countRegex = try? NSRegularExpression(pattern: #"^(.*?)\s*[×x](\d+)$"#, options: [.caseInsensitive])
        let items = rawList.components(separatedBy: " · ")
        var result: [MiniBoxSlackReactionDisplay] = []
        for (idx, item) in items.enumerated() {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            var symbolToken = trimmed
            var count = 1
            if let countRegex,
               let match = countRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) {
                let ns = trimmed as NSString
                symbolToken = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                count = Int(ns.substring(with: match.range(at: 2))) ?? 1
            }
            let decoded = MiniBoxSlackClient.decodeEmojiShortcodes(symbolToken)
            let isCustom = decoded.hasPrefix(":") && decoded.hasSuffix(":") && decoded.count >= 3
            let finalSymbol = isCustom ? String(decoded.dropFirst().dropLast()) : decoded
            guard !finalSymbol.isEmpty else { continue }
            result.append(MiniBoxSlackReactionDisplay(
                id: "rx-\(msgIndex)-\(idx)-\(finalSymbol)",
                symbol: finalSymbol,
                count: max(1, count),
                isCustomName: isCustom
            ))
        }
        return result
    }

    private static func cleanLegacyMarkup(_ text: String) -> String {
        var result = text
        if let linkLabelRegex = try? NSRegularExpression(pattern: #"<(https?://[^|>\s]+)\|([^>]+)>"#) {
            result = linkLabelRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "[$2]($1)"
            )
        }
        if let bareLinkRegex = try? NSRegularExpression(pattern: #"<(https?://[^>\s]+)>"#) {
            result = bareLinkRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "$1"
            )
        }
        return MiniBoxSlackClient.decodeEmojiShortcodes(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func authorInitials(for name: String) -> String {
        let words = name
            .replacingOccurrences(of: "@", with: "")
            .split(whereSeparator: { $0.isWhitespace || $0 == "." || $0 == "_" || $0 == "-" })
            .map(String.init)
            .filter { !$0.isEmpty }
        if words.count >= 2, let first = words.first?.first, let last = words.last?.first {
            return String([first, last]).uppercased()
        }
        if let firstWord = words.first, let first = firstWord.first {
            return String(first).uppercased()
        }
        return "?"
    }

    /// Converts Slack mrkdwn (`*bold*`, `~strike~`) outside code spans and URLs into clean inline Markdown.
    public static func markdownBodyForDisplay(_ slackText: String) -> String {
        guard !slackText.isEmpty else { return "" }
        let protectedRegex = try? NSRegularExpression(
            pattern: #"```[\s\S]*?```|`[^`\n]+`|\[[^\]]+\]\([^)]+\)|https?://[^\s<>)]+"#,
            options: []
        )
        let ns = slackText as NSString
        let matches = protectedRegex?.matches(in: slackText, range: NSRange(location: 0, length: ns.length)) ?? []
        var result = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let plainChunk = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                result += transformInlineSlackFormatting(plainChunk)
            }
            result += ns.substring(with: match.range)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            let tail = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
            result += transformInlineSlackFormatting(tail)
        }
        return result
    }

    private static func transformInlineSlackFormatting(_ segment: String) -> String {
        var output = segment
        // Bold: *text* -> **text** (without touching **already bold** or bullets `* item`)
        if let boldRegex = try? NSRegularExpression(pattern: #"(?<![\w*])\*([^\s*\n](?:[^\n*]*?[^\s*\n])?)\*(?![\w*])"#) {
            output = boldRegex.stringByReplacingMatches(
                in: output,
                range: NSRange(location: 0, length: (output as NSString).length),
                withTemplate: "**$1**"
            )
        }
        // Strikethrough: ~text~ -> ~~text~~
        if let strikeRegex = try? NSRegularExpression(pattern: #"(?<![\w~])~([^\s~\n](?:[^\n~]*?[^\s~\n])?)~(?![\w~])"#) {
            output = strikeRegex.stringByReplacingMatches(
                in: output,
                range: NSRange(location: 0, length: (output as NSString).length),
                withTemplate: "~~$1~~"
            )
        }
        return output
    }
}

public enum MiniBoxSlackClient {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private static let defaultTransport: Transport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MiniBoxSlackError.network(L("resposta inválida"))
        }
        return (data, http)
    }

    private final class SlackFileRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            var redirected = request
            if let nextURL = redirected.url, MiniBoxSlackClient.isAllowedSlackFileURL(nextURL) {
                if let auth = task.originalRequest?.value(forHTTPHeaderField: "Authorization") {
                    redirected.setValue(auth, forHTTPHeaderField: "Authorization")
                }
            } else {
                // Never forward the Slack OAuth Bearer token across external CDN/S3 redirects.
                redirected.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            completionHandler(redirected)
        }
    }

    public static func isAllowedSlackFileURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        return host == "slack.com" || host.hasSuffix(".slack.com")
    }

    public static func stripPrivateFileURLs(from text: String) -> String {
        guard text.contains("[Imagem:"),
              let regex = try? NSRegularExpression(pattern: #"\[Imagem:\s*([^\]|]+?)\s*\|\s*https://[^\]\s]+\]"#) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: "[Imagem: $1]"
        )
    }

    /// Downloads an image hosted on Slack using Bearer authentication while stripping auth headers across off-host redirects.
    public static func downloadImage(
        from url: URL,
        token: String,
        transport: Transport? = nil,
        cache: MiniBoxSlackImageCache = .shared
    ) async throws -> MiniBoxSlackDownloadedImage {
        guard isAllowedSlackFileURL(url) else {
            throw MiniBoxSlackError.invalidURL
        }
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw MiniBoxSlackError.missingToken }

        let key = url.absoluteString
        if let cached = await cache.image(for: key) {
            return cached
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: HTTPURLResponse
        do {
            if let transport {
                (data, response) = try await transport(request)
            } else {
                let session = URLSession(configuration: .ephemeral, delegate: SlackFileRedirectDelegate(), delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let (rawData, rawResponse) = try await session.data(for: request)
                guard let http = rawResponse as? HTTPURLResponse else {
                    throw MiniBoxSlackError.network(L("resposta inválida"))
                }
                (data, response) = (rawData, http)
            }
        } catch let slackError as MiniBoxSlackError {
            throw slackError
        } catch {
            throw MiniBoxSlackError.network(error.localizedDescription)
        }

        if response.statusCode == 429 {
            let retryAfter = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "5") ?? 5
            throw MiniBoxSlackError.rateLimited(max(1, retryAfter))
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw MiniBoxSlackError.invalidAuth
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MiniBoxSlackError.network("HTTP \(response.statusCode)")
        }

        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let prefixText = String(data: data.prefix(256), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if contentType.contains("text/html") || prefixText.hasPrefix("<!doctype") || prefixText.hasPrefix("<html") {
            throw MiniBoxSlackError.missingScope("files:read")
        }

        guard data.count <= 15_728_640 else {
            throw MiniBoxSlackError.network(L("imagem grande demais (> 15 MB)"))
        }

        guard let normalized = normalizePNGImage(from: data) else {
            throw MiniBoxSlackError.network(L("não consegui abrir essa imagem do Slack"))
        }

        await cache.set(normalized, for: key)
        return normalized
    }

    public static func normalizePNGImage(from rawData: Data, maxEdge: CGFloat = 1920) -> MiniBoxSlackDownloadedImage? {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            return nil
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let propW = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let propH = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let rawMax = max(propW, propH)
        let capEdge = max(1, Int(maxEdge.rounded()))
        let thumbMax = rawMax > 0 ? min(capEdge, rawMax) : capEdge

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbMax,
        ]

        let targetImage: CGImage
        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
           thumb.width > 0, thumb.height > 0 {
            targetImage = thumb
        } else {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            let width = CGFloat(cgImage.width)
            let height = CGFloat(cgImage.height)
            guard width > 0, height > 0 else { return nil }

            if max(width, height) > maxEdge {
                let scale = maxEdge / max(width, height)
                let targetW = max(1, Int((width * scale).rounded()))
                let targetH = max(1, Int((height * scale).rounded()))
                let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                guard let ctx = CGContext(
                    data: nil,
                    width: targetW,
                    height: targetH,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else {
                    return nil
                }
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
                guard let scaled = ctx.makeImage() else { return nil }
                targetImage = scaled
            } else {
                targetImage = cgImage
            }
        }

        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, targetImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }

        return MiniBoxSlackDownloadedImage(
            pngData: mutable as Data,
            pixelWidth: targetImage.width,
            pixelHeight: targetImage.height
        )
    }

    public static func validateToken(
        _ token: String,
        transport: Transport? = nil
    ) async throws -> MiniBoxSlackAuthInfo {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw MiniBoxSlackError.missingToken }

        let send = transport ?? defaultTransport
        let (payload, headers) = try await callSlackJSON(
            method: "auth.test",
            query: [],
            token: cleanToken,
            transport: send
        )
        return parseAuthInfo(from: payload, headers: headers, token: cleanToken)
    }

    public static func fetchThread(
        for link: MiniBoxSlackLink,
        token: String,
        transport: Transport? = nil,
        userCache: MiniBoxSlackUserCache? = nil
    ) async throws -> MiniBoxSlackThread {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw MiniBoxSlackError.missingToken }

        let send = transport ?? defaultTransport
        let cache = userCache ?? .shared

        // 1. Fetch thread replies using link.rootTS, discovering real parent thread_ts if needed.
        var rawMessages = try await fetchRepliesSequence(
            channelID: link.channelID,
            threadTS: link.rootTS,
            token: cleanToken,
            transport: send
        )

        let needsParentLookup: Bool = {
            if rawMessages.isEmpty { return true }
            if link.threadTS == nil,
               rawMessages.count == 1,
               let discoveredThreadTS = rawMessages[0].threadTS,
               discoveredThreadTS != link.rootTS {
                return true
            }
            return false
        }()

        if needsParentLookup,
           let parentTS = try? await discoverParentThreadTS(
               channelID: link.channelID,
               messageTS: link.messageTS,
               token: cleanToken,
               transport: send
           ),
           !parentTS.isEmpty,
           parentTS != link.rootTS {
            let expanded = try await fetchRepliesSequence(
                channelID: link.channelID,
                threadTS: parentTS,
                token: cleanToken,
                transport: send
            )
            if !expanded.isEmpty {
                rawMessages = expanded
            }
        } else if rawMessages.isEmpty {
            // Single standalone message might only be returned cleanly by conversations.history if replies errored.
            rawMessages = try await fetchSingleMessageFallback(
                channelID: link.channelID,
                messageTS: link.messageTS,
                token: cleanToken,
                transport: send
            )
        }

        guard !rawMessages.isEmpty else {
            throw MiniBoxSlackError.messageNotFound
        }

        // Deduplicate by ts and keep chronological order.
        var seenTS: Set<String> = []
        let orderedRaw = rawMessages.filter { seenTS.insert($0.ts).inserted }
            .sorted { compareTimestamps($0.ts, $1.ts) }

        // 2. Resolve channel metadata (fail-soft if missing channels:read / groups:read / im:read).
        let channelMeta = await fetchChannelMeta(
            channelID: link.channelID,
            token: cleanToken,
            transport: send
        )

        // 3. Collect unique user IDs (authors, mentions, DM peer) and resolve display names via cache + users.info.
        var userIDs: [String] = []
        var seenUsers: Set<String> = []
        func recordUser(_ id: String?) {
            guard let id, !id.isEmpty, id.hasPrefix("U") || id.hasPrefix("W"), seenUsers.insert(id).inserted else { return }
            userIDs.append(id)
        }
        recordUser(channelMeta.dmUserID)
        for msg in orderedRaw {
            recordUser(msg.userID)
            for mentioned in extractMentionUserIDs(from: msg.text) {
                recordUser(mentioned)
            }
        }

        var resolvedNames: [String: String] = [:]
        var uncachedIDs: [String] = []
        for uid in userIDs {
            if let cached = await cache.name(for: uid) {
                resolvedNames[uid] = cached
            } else {
                uncachedIDs.append(uid)
            }
        }

        for uid in uncachedIDs.prefix(40) {
            if let fetchedName = await fetchUserDisplayName(userID: uid, token: cleanToken, transport: send) {
                resolvedNames[uid] = fetchedName
                await cache.set(fetchedName, for: uid)
            }
        }

        // 4. Build final channel label & clean messages.
        let cleanedPurpose = channelMeta.purpose.flatMap { raw in
            let formatted = formatMrkdwn(raw, userNames: resolvedNames)
            return formatted.isEmpty ? nil : formatted
        }
        let channelDisplayName: String = {
            if channelMeta.isIM {
                let peer = channelMeta.dmUserID.flatMap { resolvedNames[$0] } ?? channelMeta.name
                return peer.map { L("DM com \($0)") } ?? L("Mensagem Direta")
            }
            if channelMeta.isMPIM {
                return channelMeta.name.map { L("Grupo (\($0))") } ?? L("Grupo (\(link.channelID))")
            }
            if let name = channelMeta.name, !name.isEmpty {
                return "#\(name)"
            }
            return "#\(link.channelID)"
        }()

        let messages: [MiniBoxSlackMessage] = orderedRaw.map { raw in
            let authorName: String = {
                if let uid = raw.userID, let name = resolvedNames[uid] { return name }
                if let fallback = raw.usernameFallback, !fallback.isEmpty { return fallback }
                if let uid = raw.userID { return "@\(uid)" }
                return "Bot / App"
            }()

            var bodyParts: [String] = []
            let mainText = formatMrkdwn(raw.text, userNames: resolvedNames)
            if !mainText.isEmpty {
                bodyParts.append(mainText)
            }
            for att in raw.attachments {
                let cleaned = formatMrkdwn(att, userNames: resolvedNames)
                if !cleaned.isEmpty {
                    bodyParts.append("> \(cleaned.replacingOccurrences(of: "\n", with: "\n> "))")
                }
            }
            if !raw.files.isEmpty {
                bodyParts.append(raw.files.joined(separator: " "))
            }
            if !raw.reactions.isEmpty {
                bodyParts.append("Reações: \(raw.reactions.joined(separator: " · "))")
            }

            let combined = bodyParts.isEmpty ? L("(sem texto)") : bodyParts.joined(separator: "\n")
            return MiniBoxSlackMessage(
                id: raw.ts,
                ts: raw.ts,
                authorID: raw.userID,
                authorName: authorName,
                timestamp: timestampToDate(raw.ts),
                formattedText: combined,
                isTargetMessage: raw.ts == link.messageTS
            )
        }

        var participants: [String] = []
        var seenParticipants: Set<String> = []
        for msg in messages {
            if seenParticipants.insert(msg.authorName).inserted {
                participants.append(msg.authorName)
            }
        }

        let formatted = formatThreadForChat(
            link: link,
            channelDisplayName: channelDisplayName,
            purpose: cleanedPurpose,
            participants: participants,
            messages: messages
        )

        return MiniBoxSlackThread(
            link: link,
            channelName: channelDisplayName,
            channelPurpose: cleanedPurpose,
            participants: participants,
            messages: messages,
            formattedForChat: formatted
        )
    }

    // MARK: - Private Sendable DTOs & Synchronous JSON Parsers

    private struct RawSlackMessage: Sendable {
        let ts: String
        let threadTS: String?
        let userID: String?
        let usernameFallback: String?
        let text: String
        let attachments: [String]
        let files: [String]
        let reactions: [String]
    }

    private struct RepliesPage: Sendable {
        let messages: [RawSlackMessage]
        let nextCursor: String?
    }

    private struct ChannelMeta: Sendable {
        let name: String?
        let isIM: Bool
        let isMPIM: Bool
        let dmUserID: String?
        let purpose: String?
    }

    private static func callSlackJSON(
        method: String,
        query: [(String, String)],
        token: String,
        transport: Transport
    ) async throws -> (Data, [String: String]) {
        var components = URLComponents(string: "https://slack.com/api/\(method)")!
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        guard let url = components.url else {
            throw MiniBoxSlackError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let slackError as MiniBoxSlackError {
            throw slackError
        } catch {
            throw MiniBoxSlackError.network(error.localizedDescription)
        }

        if response.statusCode == 429 {
            let retryAfter = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "5") ?? 5
            throw MiniBoxSlackError.rateLimited(max(1, retryAfter))
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw MiniBoxSlackError.invalidAuth
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MiniBoxSlackError.network("HTTP \(response.statusCode)")
        }

        if let error = checkSlackAPIError(in: data) {
            throw error
        }

        var normalizedHeaders: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let k = key as? String, let v = value as? String {
                normalizedHeaders[k.lowercased()] = v
            }
        }
        return (data, normalizedHeaders)
    }

    private static func checkSlackAPIError(in data: Data) -> MiniBoxSlackError? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return MiniBoxSlackError.network(L("JSON inválido"))
        }
        if obj["ok"] as? Bool == true {
            return nil
        }
        let code = (obj["error"] as? String ?? "unknown_error").lowercased()
        switch code {
        case "invalid_auth", "not_authed", "token_revoked", "token_expired", "account_inactive":
            return .invalidAuth
        case "missing_scope":
            let needed = (obj["needed"] as? String) ?? ""
            return .missingScope(needed)
        case "not_in_channel", "is_archived", "restricted_action":
            return .channelAccessDenied
        case "channel_not_found":
            return .channelAccessDenied
        case "thread_not_found", "message_not_found":
            return .messageNotFound
        case "ratelimited":
            return .rateLimited(5)
        default:
            return .apiError(code)
        }
    }

    private static func parseAuthInfo(
        from data: Data,
        headers: [String: String],
        token: String
    ) -> MiniBoxSlackAuthInfo {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let team = (obj["team"] as? String) ?? "Slack"
        let user = (obj["user"] as? String) ?? (obj["bot_id"] as? String) ?? "conectado"
        let userID = obj["user_id"] as? String
        let scopes = (headers["x-oauth-scopes"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return MiniBoxSlackAuthInfo(
            teamName: team,
            userName: user,
            userID: userID,
            tokenKind: MiniBoxSlackTokenStore.detectTokenKind(token),
            scopes: scopes
        )
    }

    private static func fetchRepliesSequence(
        channelID: String,
        threadTS: String,
        token: String,
        transport: Transport
    ) async throws -> [RawSlackMessage] {
        var collected: [RawSlackMessage] = []
        var cursor: String?
        var pageCount = 0

        repeat {
            var query: [(String, String)] = [
                ("channel", channelID),
                ("ts", threadTS),
                ("limit", "200"),
                ("inclusive", "true"),
            ]
            if let cursor, !cursor.isEmpty {
                query.append(("cursor", cursor))
            }

            do {
                let (data, _) = try await callSlackJSON(
                    method: "conversations.replies",
                    query: query,
                    token: token,
                    transport: transport
                )
                let page = parseMessagesPage(data: data)
                collected.append(contentsOf: page.messages)
                cursor = page.nextCursor
                pageCount += 1
            } catch MiniBoxSlackError.messageNotFound where collected.isEmpty {
                return []
            }
        } while cursor != nil && pageCount < 5

        return collected
    }

    private static func discoverParentThreadTS(
        channelID: String,
        messageTS: String,
        token: String,
        transport: Transport
    ) async throws -> String? {
        let query: [(String, String)] = [
            ("channel", channelID),
            ("latest", messageTS),
            ("oldest", messageTS),
            ("inclusive", "true"),
            ("limit", "1"),
        ]
        let (data, _) = try await callSlackJSON(
            method: "conversations.history",
            query: query,
            token: token,
            transport: transport
        )
        let page = parseMessagesPage(data: data)
        return page.messages.first?.threadTS ?? page.messages.first?.ts
    }

    private static func fetchSingleMessageFallback(
        channelID: String,
        messageTS: String,
        token: String,
        transport: Transport
    ) async throws -> [RawSlackMessage] {
        let query: [(String, String)] = [
            ("channel", channelID),
            ("latest", messageTS),
            ("oldest", messageTS),
            ("inclusive", "true"),
            ("limit", "1"),
        ]
        let (data, _) = try await callSlackJSON(
            method: "conversations.history",
            query: query,
            token: token,
            transport: transport
        )
        return parseMessagesPage(data: data).messages
    }

    private static func parseMessagesPage(data: Data) -> RepliesPage {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return RepliesPage(messages: [], nextCursor: nil)
        }
        let rawList = obj["messages"] as? [[String: Any]] ?? []
        let parsed: [RawSlackMessage] = rawList.compactMap { item in
            guard let ts = item["ts"] as? String, !ts.isEmpty else { return nil }
            let threadTS = item["thread_ts"] as? String
            let userID = (item["user"] as? String) ?? (item["bot_profile"] as? [String: Any])?["name"] as? String
            let usernameFallback = (item["username"] as? String)
                ?? ((item["bot_profile"] as? [String: Any])?["name"] as? String)
            let text = item["text"] as? String ?? ""

            var attachments: [String] = []
            if let attList = item["attachments"] as? [[String: Any]] {
                for att in attList {
                    let parts = [
                        att["pretext"] as? String,
                        att["title"] as? String,
                        att["text"] as? String,
                    ]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        attachments.append(parts.joined(separator: "\n"))
                    } else if let fallback = att["fallback"] as? String, !fallback.isEmpty {
                        attachments.append(fallback)
                    }
                }
            }

            var files: [String] = []
            if let fileList = item["files"] as? [[String: Any]] {
                for file in fileList {
                    let name = (file["title"] as? String) ?? (file["name"] as? String) ?? "arquivo"
                    let ftype = (file["pretty_type"] as? String) ?? (file["filetype"] as? String)
                    let mimeType = (file["mimetype"] as? String)?.lowercased()
                    let rawTypeLower = (file["filetype"] as? String)?.lowercased()
                    let isImage = (mimeType?.hasPrefix("image/") == true)
                        || ["png", "jpg", "jpeg", "webp", "gif", "heic", "tiff", "bmp"].contains(rawTypeLower ?? "")
                    let rawDownloadURL = (file["url_private_download"] as? String)
                        ?? (file["url_private"] as? String)
                        ?? (file["thumb_1024"] as? String)
                        ?? (file["thumb_720"] as? String)

                    if isImage,
                       let urlString = rawDownloadURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                       let url = URL(string: urlString),
                       MiniBoxSlackClient.isAllowedSlackFileURL(url) {
                        if let ftype, !ftype.isEmpty {
                            files.append("[Imagem: \(name) (\(ftype)) | \(url.absoluteString)]")
                        } else {
                            files.append("[Imagem: \(name) | \(url.absoluteString)]")
                        }
                    } else if let ftype, !ftype.isEmpty {
                        files.append("[Anexo: \(name) (\(ftype))]")
                    } else {
                        files.append("[Anexo: \(name)]")
                    }
                }
            }

            var reactions: [String] = []
            if let reactionList = item["reactions"] as? [[String: Any]] {
                for reaction in reactionList {
                    if let name = reaction["name"] as? String, let count = reaction["count"] as? Int, count > 0 {
                        let shortcode = ":\(name):"
                        let decoded = MiniBoxSlackClient.decodeEmojiShortcodes(shortcode)
                        let symbol = decoded == shortcode ? shortcode : decoded
                        reactions.append("\(symbol) ×\(count)")
                    }
                }
            }

            return RawSlackMessage(
                ts: ts,
                threadTS: threadTS,
                userID: userID,
                usernameFallback: usernameFallback,
                text: text,
                attachments: attachments,
                files: files,
                reactions: reactions
            )
        }

        let meta = obj["response_metadata"] as? [String: Any]
        let cursor = (meta?["next_cursor"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return RepliesPage(messages: parsed, nextCursor: (cursor?.isEmpty == false) ? cursor : nil)
    }

    private static func fetchChannelMeta(
        channelID: String,
        token: String,
        transport: Transport
    ) async -> ChannelMeta {
        guard let (data, _) = try? await callSlackJSON(
            method: "conversations.info",
            query: [("channel", channelID)],
            token: token,
            transport: transport
        ),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let channel = obj["channel"] as? [String: Any] else {
            return ChannelMeta(name: nil, isIM: false, isMPIM: false, dmUserID: nil, purpose: nil)
        }
        let name = channel["name"] as? String
        let isIM = channel["is_im"] as? Bool ?? false
        let isMPIM = channel["is_mpim"] as? Bool ?? false
        let dmUserID = channel["user"] as? String
        let purpose = ((channel["purpose"] as? [String: Any])?["value"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = ((channel["topic"] as? [String: Any])?["value"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPurpose = (topic?.isEmpty == false) ? topic : ((purpose?.isEmpty == false) ? purpose : nil)
        return ChannelMeta(name: name, isIM: isIM, isMPIM: isMPIM, dmUserID: dmUserID, purpose: resolvedPurpose)
    }

    private static func fetchUserDisplayName(
        userID: String,
        token: String,
        transport: Transport
    ) async -> String? {
        guard let (data, _) = try? await callSlackJSON(
            method: "users.info",
            query: [("user", userID)],
            token: token,
            transport: transport
        ),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let user = obj["user"] as? [String: Any] else {
            return nil
        }
        let profile = user["profile"] as? [String: Any]
        let candidates = [
            profile?["display_name"] as? String,
            profile?["real_name"] as? String,
            user["real_name"] as? String,
            user["name"] as? String,
        ]
        return candidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private static func extractMentionUserIDs(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"<@([UW][A-Z0-9]+)(?:\|[^>]+)?>"#) else {
            return []
        }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }

    private static func formatMrkdwn(_ raw: String, userNames: [String: String]) -> String {
        var result = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")

        // Mentions: <@U12345> or <@U12345|fallback>
        if let mentionRegex = try? NSRegularExpression(pattern: #"<@([UW][A-Z0-9]+)(?:\|([^>]+))?>"#) {
            let mutable = NSMutableString(string: result)
            let matches = mentionRegex.matches(in: result, range: NSRange(location: 0, length: mutable.length))
            for match in matches.reversed() {
                let ns = mutable as NSString
                let uid = ns.substring(with: match.range(at: 1))
                let fallback = match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)) : nil
                let label = userNames[uid] ?? fallback ?? uid
                mutable.replaceCharacters(in: match.range, with: "@\(label)")
            }
            result = mutable as String
        }

        // Channel links: <#C123|ops>
        if let channelRegex = try? NSRegularExpression(pattern: #"<#[CG][A-Z0-9]+\|([^>]+)>"#) {
            result = channelRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "#$1"
            )
        }

        // Subteam mentions: <!subteam^S123|@eng>
        if let teamRegex = try? NSRegularExpression(pattern: #"<!subteam\^[A-Z0-9]+\|([^>]+)>"#) {
            result = teamRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "$1"
            )
        }

        result = result
            .replacingOccurrences(of: "<!here>", with: "@here")
            .replacingOccurrences(of: "<!channel>", with: "@channel")
            .replacingOccurrences(of: "<!everyone>", with: "@everyone")

        // Hyperlinks: <https://...|Label> -> [Label](https://...) and <https://...> -> https://...
        if let linkLabelRegex = try? NSRegularExpression(pattern: #"<(https?://[^|>\s]+)\|([^>]+)>"#) {
            result = linkLabelRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "[$2]($1)"
            )
        }
        if let bareLinkRegex = try? NSRegularExpression(pattern: #"<(https?://[^>\s]+)>"#) {
            result = bareLinkRegex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "$1"
            )
        }

        return decodeEmojiShortcodes(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let emojiShortcodes: [String: String] = [
        "rolling_on_the_floor_laughing": "\u{1F923}",
        "rofl": "\u{1F923}",
        "confetti_ball": "\u{1F38A}",
        "tada": "\u{1F389}",
        "thumbsup": "\u{1F44D}",
        "+1": "\u{1F44D}",
        "thumbsdown": "\u{1F44E}",
        "-1": "\u{1F44E}",
        "white_check_mark": "\u{2705}",
        "heavy_check_mark": "\u{2714}\u{FE0F}",
        "x": "\u{274C}",
        "warning": "\u{26A0}\u{FE0F}",
        "fire": "\u{1F525}",
        "rocket": "\u{1F680}",
        "eyes": "\u{1F440}",
        "pray": "\u{1F64F}",
        "clap": "\u{1F44F}",
        "heart": "\u{2764}\u{FE0F}",
        "100": "\u{1F4AF}",
        "smile": "\u{1F604}",
        "grin": "\u{1F601}",
        "joy": "\u{1F602}",
        "slightly_smiling_face": "\u{1F642}",
        "wink": "\u{1F609}",
        "thinking_face": "\u{1F914}",
        "sweat_smile": "\u{1F605}",
        "raised_hands": "\u{1F64C}",
        "muscle": "\u{1F4AA}",
        "wave": "\u{1F44B}",
        "star": "\u{2B50}",
        "sparkles": "\u{2728}",
        "bulb": "\u{1F4A1}",
        "pushpin": "\u{1F4CC}",
        "calendar": "\u{1F4C5}",
        "memo": "\u{1F4DD}",
        "link": "\u{1F517}",
        "lock": "\u{1F512}",
        "key": "\u{1F511}",
        "bell": "\u{1F514}",
        "megaphone": "\u{1F4E3}",
        "chart_with_upwards_trend": "\u{1F4C8}",
        "bug": "\u{1F41B}",
        "wrench": "\u{1F527}",
        "hammer_and_wrench": "\u{1F6E0}\u{FE0F}",
        "package": "\u{1F4E6}",
        "hourglass": "\u{231B}",
        "alarm_clock": "\u{23F0}",
        "coffee": "\u{2615}",
        "beer": "\u{1F37A}",
        "beers": "\u{1F37B}",
        "partying_face": "\u{1F973}",
        "sunglasses": "\u{1F60E}",
        "ok_hand": "\u{1F44C}",
        "point_right": "\u{1F449}",
        "arrow_right": "\u{27A1}\u{FE0F}",
        "checkered_flag": "\u{1F3C1}",
        "trophy": "\u{1F3C6}",
        "moneybag": "\u{1F4B0}",
        "dart": "\u{1F3AF}",
        "zap": "\u{26A1}",
        "boom": "\u{1F4A5}",
        "cry": "\u{1F622}",
        "sob": "\u{1F62D}",
        "exploding_head": "\u{1F92F}",
        "shrug": "\u{1F937}",
        "saluting_face": "\u{1FAE1}",
        "melting_face": "\u{1FAE0}",
        "handshake": "\u{1F91D}",
        "blue_heart": "\u{1F499}",
        "green_heart": "\u{1F49A}",
        "yellow_heart": "\u{1F49B}",
        "purple_heart": "\u{1F49C}",
        "orange_heart": "\u{1F9E1}",
        "red_circle": "\u{1F534}",
        "large_green_circle": "\u{1F7E2}",
        "large_yellow_circle": "\u{1F7E1}",
        "question": "\u{2753}",
        "exclamation": "\u{2757}",
        "ship": "\u{1F6A2}",
        "shipit": "\u{1F680}",
        "construction": "\u{1F6A7}",
        "rotating_light": "\u{1F6A8}",
        "smiling_face_with_3_hearts": "\u{1F970}",
        "heart_eyes": "\u{1F60D}",
        "blush": "\u{1F60A}",
        "grinning": "\u{1F600}",
        "laughing": "\u{1F606}",
        "christmas_tree": "\u{1F384}",
        "santa": "\u{1F385}",
        "gift": "\u{1F381}",
        "snowflake": "\u{2744}\u{FE0F}",
        "thank_you": "\u{1F64F}",
        "thanks": "\u{1F64F}",
    ]

    /// Decodes standard Slack `:shortcode:` emoji tokens using ASCII-safe Unicode mappings,
    /// leaving unknown workspace custom emoji names untouched for structured reaction chips.
    public static func decodeEmojiShortcodes(_ text: String) -> String {
        guard text.contains(":") else { return text }
        var output = text.replacingOccurrences(
            of: #":skin-tone-[2-6]:"#,
            with: "",
            options: .regularExpression
        )
        guard let regex = try? NSRegularExpression(pattern: #":([A-Za-z0-9_+-]+):"#) else {
            return output
        }
        let mutable = NSMutableString(string: output)
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: mutable.length))
        for match in matches.reversed() {
            let ns = mutable as NSString
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            if let emoji = emojiShortcodes[name] {
                mutable.replaceCharacters(in: match.range, with: emoji)
            }
        }
        output = mutable as String
        return output
    }

    private static func compareTimestamps(_ lhs: String, _ rhs: String) -> Bool {
        if let a = Double(lhs), let b = Double(rhs), a != b {
            return a < b
        }
        return lhs < rhs
    }

    private static func timestampToDate(_ ts: String) -> Date? {
        guard let seconds = Double(ts) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func formatThreadForChat(
        link: MiniBoxSlackLink,
        channelDisplayName: String,
        purpose: String?,
        participants: [String],
        messages: [MiniBoxSlackMessage]
    ) -> String {
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "pt_BR")
        timeFormatter.dateFormat = "dd/MM HH:mm"

        var header: [String] = [
            "# Slack · \(channelDisplayName)",
            "Link: \(link.canonicalURLString)",
            "Mensagens: \(messages.count) · Participantes: \(participants.joined(separator: ", "))",
        ]
        if let purpose, !purpose.isEmpty {
            header.append("Canal: \(purpose)")
        }

        var blocks: [String] = [header.joined(separator: "\n")]
        for msg in messages {
            let clock = msg.timestamp.map { timeFormatter.string(from: $0) } ?? msg.ts
            let marker = msg.isTargetMessage && messages.count > 1 ? " (mensagem do link)" : ""
            blocks.append("[\(clock)] **\(msg.authorName)**\(marker):\n\(msg.formattedText)")
        }
        return blocks.joined(separator: "\n\n")
    }
}
