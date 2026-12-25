import AppKit
import CryptoKit
import Foundation
import MiniBoxCore
import MiniBoxPresentation
import Observation
import SwiftUI

// MARK: - Deterministic Content Fingerprinting

public enum PrismContentFingerprint {
    /// Normalizes `sourceText` (trims + collapses consecutive whitespace to `" "`) and computes
    /// a deterministic 64-character lowercase hex SHA-256 fingerprint across text, image, system context, and extra key.
    /// Returns `""` when both normalized text and image are empty.
    public static func make(
        sourceText: String,
        imagePNGData: Data? = nil,
        systemContextID: String? = nil,
        extraKey: String? = nil
    ) -> String {
        let normalizedText = normalizeWhitespace(sourceText)
        let hasImage = imagePNGData.map { !$0.isEmpty } ?? false
        guard !normalizedText.isEmpty || hasImage else { return "" }

        var hasher = SHA256()
        hasher.update(data: Data("v1|text:".utf8))
        hasher.update(data: Data(normalizedText.utf8))
        hasher.update(data: Data("|img:".utf8))
        if let imagePNGData, !imagePNGData.isEmpty {
            let imageHash = hexString(SHA256.hash(data: imagePNGData))
            hasher.update(data: Data(imageHash.utf8))
        } else {
            hasher.update(data: Data("none".utf8))
        }
        hasher.update(data: Data("|sys:".utf8))
        hasher.update(data: Data((systemContextID ?? "none").utf8))
        hasher.update(data: Data("|extra:".utf8))
        hasher.update(data: Data((extraKey ?? "").utf8))
        return hexString(hasher.finalize())
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func hexString(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Lightweight Per-Item Memory & Reusable System Contexts

/// Persistent lightweight memory attached to a single Prism session/item.
/// Automatically injected into follow-up prompts so returning to an item days later preserves continuity.
public struct PrismItemMemory: Codable, Equatable, Sendable {
    public var summary: String
    public var notes: [String]
    public var updatedAt: Date

    public init(summary: String = "", notes: [String] = [], updatedAt: Date = Date()) {
        self.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        summary.isEmpty && notes.isEmpty
    }

    public var noteCount: Int {
        notes.count + (summary.isEmpty ? 0 : 1)
    }

    // Only direct user instructions can create these editable notes. Keep the existing item store.
    static let pinned = "📌 "

    static func preference(_ prompt: String) -> (key: String, value: String)? {
        guard prompt.count <= 240, !prompt.contains(where: \.isNewline), !prompt.contains("?") else { return nil }
        let text = prompt.replacingOccurrences(of: #"(?i)^(?:correção|correcao|corrigindo|lembre):\s*"#,
                                              with: "", options: .regularExpression)
        let key: String, value: String
        if text.lowercased().hasPrefix("prefiro respostas ") {
            key = "formato"
            value = text
        } else {
            let pair = text.components(separatedBy: "=")
            guard text != prompt, pair.count == 2 else { return nil }
            key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            value = pair[1].trimmingCharacters(in: .whitespaces)
        }
        guard !key.isEmpty, key.count <= 48, !value.isEmpty else { return nil }
        return (key, value)
    }

    mutating func remember(_ prompt: String) {
        guard let (key, value) = Self.preference(prompt) else { return }
        let prefix = Self.pinned + key + " = "
        notes.removeAll { $0.localizedStandardRange(of: prefix)?.lowerBound == $0.startIndex }
        if let oldest = notes.lastIndex(where: { $0.hasPrefix(Self.pinned) }),
           notes.filter({ $0.hasPrefix(Self.pinned) }).count >= 12 { notes.remove(at: oldest) }
        notes.insert(prefix + value, at: 0)
        updatedAt = Date()
    }

    func promptBlock(for question: String, privateChat: Bool) -> String? {
        var context = self
        let pins = notes.filter { $0.hasPrefix(Self.pinned) }
        guard !pins.isEmpty else { return promptBlock() }
        context.notes.removeAll { $0.hasPrefix(Self.pinned) }
        let selected = pins.filter { note in
            guard privateChat, let key = note.dropFirst(Self.pinned.count).components(separatedBy: " = ").first else { return false }
            return key == "formato" || question.localizedStandardContains(key)
        }
        guard !selected.isEmpty else { return context.promptBlock() }
        return [context.promptBlock(), "Preferências atuais do usuário nesta conversa. Substituem versões anteriores.\n"
                + selected.joined(separator: "\n")].compactMap { $0 }.joined(separator: "\n\n")
    }

    /// Formats a compact, token-efficient memory block for prompt injection.
    public func promptBlock() -> String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !summary.isEmpty {
            lines.append("Summary: \(summary)")
        }
        if !notes.isEmpty {
            lines.append("Remembered facts & decisions:")
            for note in notes.prefix(12) {
                lines.append("- \(note)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Lightweight loadable system context ("Carregar Sistema") — can be a curated preset,
/// custom inline instructions, or a local file (`CLAUDE.md`, `README.md`, spec, persona).
public struct PrismSystemContext: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var instructions: String
    public var sourceFilePath: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        instructions: String,
        sourceFilePath: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceFilePath = sourceFilePath
    }

    public var isFileBacked: Bool {
        sourceFilePath != nil
    }

    public var shortLabel: String {
        if let path = sourceFilePath {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return name
    }

    public static let maxLoadedFileCharacters = 16_000

    /// Loads a local text/markdown/spec file safely (capped at 16KB to keep prompts fast & lightweight).
    public static func loadFromFile(url: URL) throws -> PrismSystemContext {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped: String
        if trimmed.count > maxLoadedFileCharacters {
            capped = String(trimmed.prefix(maxLoadedFileCharacters)) + "\n\n[truncated for lightweight context]"
        } else {
            capped = trimmed
        }
        return PrismSystemContext(
            id: "file:\(url.path)",
            name: url.lastPathComponent,
            instructions: capped,
            sourceFilePath: url.path
        )
    }

    /// Built-in crisp system presets ready to load in 1 click.
    public static let builtInPresets: [PrismSystemContext] = [
        PrismSystemContext(
            id: "preset.staff-engineer",
            name: "Staff Engineer",
            instructions: """
            Act as a pragmatic Staff Software Engineer. Focus on architecture trade-offs, failure modes, performance bottlenecks, edge cases, and crisp concrete diffs or next steps. Skip generic textbook advice.
            """
        ),
        PrismSystemContext(
            id: "preset.exec-deslop",
            name: "Executive De-Slop",
            instructions: """
            Strip all filler and corporate phrasing. Surface only: (1) decisions requiring my call, (2) hard numbers/facts/dates, and (3) hidden risks or missing assumptions. Keep responses tight and scannable.
            """
        ),
        PrismSystemContext(
            id: "preset.ptbr-clear",
            name: "PT-BR Claro",
            instructions: """
            Responda sempre em português brasileiro natural, direto e cristalino — mesmo que o texto de entrada esteja em inglês. Use frases curtas, analogias simples quando ajudar e destaque o que realmente importa.
            """
        ),
        PrismSystemContext(
            id: "preset.product-strategy",
            name: "Product & Strategy",
            instructions: """
            Analyze from a sharp product builder perspective: user pain, highest-leverage 20% slice, scope cuts, positioning, and clear risks. Be opinionated and concrete.
            """
        )
    ]
}

// MARK: - Serializable Turn & Session Records

public struct PrismStoredTurn: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let prompt: String?
    public let displayPrompt: String?
    public var markdown: String
    public var visualKind: PrismVisualKind?
    public var visualSource: String?
    public var visualCaption: String?
    public var deSlopReport: DeSlopReport?
    public var calmBrief: PrismCalmBrief?
    public var webSources: [PrismWebSource]?
    public var metrics: String?
    public var error: String?
    public let tier: PrismTier
    public var localAgent: Bool?

    public init(
        id: UUID = UUID(),
        prompt: String?,
        displayPrompt: String? = nil,
        markdown: String,
        visualKind: PrismVisualKind? = nil,
        visualSource: String? = nil,
        visualCaption: String? = nil,
        deSlopReport: DeSlopReport? = nil,
        calmBrief: PrismCalmBrief? = nil,
        webSources: [PrismWebSource]? = nil,
        metrics: String? = nil,
        error: String? = nil,
        tier: PrismTier
    ) {
        self.id = id
        self.prompt = prompt
        self.displayPrompt = displayPrompt
        self.markdown = markdown
        self.visualKind = visualKind
        self.visualSource = visualSource
        self.visualCaption = visualCaption
        self.deSlopReport = deSlopReport
        self.calmBrief = calmBrief
        self.webSources = webSources
        self.metrics = metrics
        self.error = error
        self.tier = tier
    }

    public var visualArtifact: PrismVisualArtifact? {
        guard let visualKind, let visualSource, !visualSource.isEmpty else { return nil }
        return PrismVisualArtifact.make(kind: visualKind, source: visualSource)
    }
}

/// 1-click quick filter categories for Prism session history (Rail & Hub).
public enum PrismSessionFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case chat
    case youtube
    case transcript
    case screenshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L("Tudo")
        case .chat: return L("Conversa")
        case .youtube: return "YouTube"
        case .transcript: return L("Transcrição")
        case .screenshot: return L("Imagem")
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .chat: return "bubble.left.and.text.bubble.right.fill"
        case .youtube: return "play.rectangle.fill"
        case .transcript: return "doc.text.fill"
        case .screenshot: return "photo.fill"
        }
    }
}

/// Tiny index entry kept in `index.json` so listing/searching hundreds of sessions stays < 2ms.
public struct PrismSessionSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var sourceAppName: String
    public var captureMethod: String
    public var wordCount: Int
    public var preview: String
    public let createdAt: Date
    public var updatedAt: Date
    public var turnCount: Int
    public var hasImage: Bool
    public var hasVisual: Bool
    public var audioFilePath: String?
    public var memorySummary: String
    public var memoryNoteCount: Int
    public var systemContextName: String?
    public var isPinned: Bool
    public var contentFingerprint: String?
    public var modelBadge: String?
    public var workspacePath: String?
    /// The meeting (or card, or moment) the conversation is about, for the chip in the list.
    public var contextReference: MiniBoxChatContext.Reference?

    public init(
        id: UUID,
        title: String,
        sourceAppName: String,
        captureMethod: String = "",
        wordCount: Int = 0,
        preview: String,
        createdAt: Date,
        updatedAt: Date,
        turnCount: Int,
        hasImage: Bool,
        hasVisual: Bool,
        audioFilePath: String? = nil,
        memorySummary: String = "",
        memoryNoteCount: Int = 0,
        systemContextName: String? = nil,
        isPinned: Bool = false,
        contentFingerprint: String? = nil,
        modelBadge: String? = nil,
        workspacePath: String? = nil,
        contextReference: MiniBoxChatContext.Reference? = nil
    ) {
        self.id = id
        self.title = title
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
        self.wordCount = wordCount
        self.preview = preview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.turnCount = turnCount
        self.hasImage = hasImage
        self.hasVisual = hasVisual
        self.audioFilePath = audioFilePath
        self.memorySummary = memorySummary
        self.memoryNoteCount = memoryNoteCount
        self.systemContextName = systemContextName
        self.isPinned = isPinned
        self.contentFingerprint = contentFingerprint
        self.modelBadge = modelBadge
        self.workspacePath = workspacePath
        self.contextReference = contextReference
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceAppName, captureMethod, wordCount, preview
        case createdAt, updatedAt, turnCount, hasImage, hasVisual
        case audioFilePath, memorySummary, memoryNoteCount, systemContextName, isPinned
        case contentFingerprint, modelBadge, workspacePath, contextReference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        sourceAppName = try c.decode(String.self, forKey: .sourceAppName)
        captureMethod = try c.decodeIfPresent(String.self, forKey: .captureMethod) ?? ""
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount) ?? 0
        preview = try c.decode(String.self, forKey: .preview)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        turnCount = try c.decode(Int.self, forKey: .turnCount)
        hasImage = try c.decode(Bool.self, forKey: .hasImage)
        hasVisual = try c.decode(Bool.self, forKey: .hasVisual)
        audioFilePath = try c.decodeIfPresent(String.self, forKey: .audioFilePath)
        memorySummary = try c.decodeIfPresent(String.self, forKey: .memorySummary) ?? ""
        memoryNoteCount = try c.decodeIfPresent(Int.self, forKey: .memoryNoteCount) ?? 0
        systemContextName = try c.decodeIfPresent(String.self, forKey: .systemContextName)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        contentFingerprint = try c.decodeIfPresent(String.self, forKey: .contentFingerprint)
        modelBadge = try c.decodeIfPresent(String.self, forKey: .modelBadge)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        contextReference = try c.decodeIfPresent(MiniBoxChatContext.Reference.self, forKey: .contextReference)
    }

    public var isChat: Bool {
        if isYouTube || isScreenshot { return false }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        return method == "quick chat"
            || src == "quick chat"
            || src == "scratchpad"
    }

    public var isYouTube: Bool {
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        let prev = preview.lowercased()
        return method.contains("youtube")
            || src.hasPrefix("youtube")
            || src.contains("youtube ·")
            || prev.contains("youtube.com/watch")
            || prev.contains("youtu.be/")
    }

    public var isScreenshot: Bool {
        if hasImage { return true }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        return method.contains("vision") || method.contains("screenshot") || src == "snapshot"
    }

    public var isTranscript: Bool {
        if isYouTube { return true }
        let method = captureMethod.lowercased()
        let src = sourceAppName.lowercased()
        if method.contains("transcript") || method.contains("subtitle") || method.contains("srt") || method.contains("vtt") || method.contains("file") {
            return true
        }
        if src.hasSuffix(".srt") || src.hasSuffix(".vtt") || src.hasSuffix(".txt") || src.hasSuffix(".md") {
            return true
        }
        return wordCount >= 600
    }

    public func matches(_ filter: PrismSessionFilter) -> Bool {
        switch filter {
        case .all: return true
        case .chat: return isChat
        case .youtube: return isYouTube
        case .transcript: return isTranscript
        case .screenshot: return isScreenshot
        }
    }

    public var audioFileURL: URL? {
        guard let audioFilePath, !audioFilePath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: audioFilePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

public extension PrismProfile {
    /// Returns a copy safe to persist in `sessions/<id>.json` with any inline secret `apiKey` stripped.
    func sanitizedForSessionStorage() -> PrismProfile {
        var copy = self
        copy.apiKey = ""
        return copy
    }
}

/// Full session document stored lazily in `sessions/<id>.json`.
public struct PrismSessionRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var sourceAppName: String
    public var captureMethod: String
    public var sourceText: String
    public var imageFileName: String?
    public var imagePixelWidth: Double?
    public var imagePixelHeight: Double?
    public var turns: [PrismStoredTurn]
    public var memory: PrismItemMemory
    public var systemContext: PrismSystemContext?
    public var audioFilePath: String?
    public var selectedTier: PrismTier
    public var chatMode: PrismChatMode?
    public var profileOverride: PrismProfile?
    public var workspacePath: String?
    public let createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var isTickerDraft: Bool
    /// The meeting (or card, or moment) the conversation is about. Nil for every conversation saved before it.
    public var contextReference: MiniBoxChatContext.Reference?

    public init(
        id: UUID = UUID(),
        title: String,
        sourceAppName: String,
        captureMethod: String,
        sourceText: String,
        imageFileName: String? = nil,
        imagePixelWidth: Double? = nil,
        imagePixelHeight: Double? = nil,
        turns: [PrismStoredTurn] = [],
        memory: PrismItemMemory = PrismItemMemory(),
        systemContext: PrismSystemContext? = nil,
        audioFilePath: String? = nil,
        selectedTier: PrismTier = .quickSummary,
        chatMode: PrismChatMode? = nil,
        profileOverride: PrismProfile? = nil,
        workspacePath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        isTickerDraft: Bool = false,
        contextReference: MiniBoxChatContext.Reference? = nil
    ) {
        self.id = id
        self.title = title
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
        self.sourceText = sourceText
        self.imageFileName = imageFileName
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
        self.turns = turns
        self.memory = memory
        self.systemContext = systemContext
        self.audioFilePath = audioFilePath
        self.selectedTier = selectedTier
        self.chatMode = chatMode
        self.profileOverride = profileOverride?.sanitizedForSessionStorage()
        self.workspacePath = workspacePath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.isTickerDraft = isTickerDraft
        self.contextReference = contextReference
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceAppName, captureMethod, sourceText
        case imageFileName, imagePixelWidth, imagePixelHeight
        case turns, memory, systemContext, audioFilePath
        case selectedTier, chatMode, profileOverride, workspacePath, createdAt, updatedAt, isPinned, isTickerDraft
        case contextReference
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        sourceAppName = try c.decode(String.self, forKey: .sourceAppName)
        captureMethod = try c.decodeIfPresent(String.self, forKey: .captureMethod) ?? ""
        sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText) ?? ""
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        imagePixelWidth = try c.decodeIfPresent(Double.self, forKey: .imagePixelWidth)
        imagePixelHeight = try c.decodeIfPresent(Double.self, forKey: .imagePixelHeight)
        turns = try c.decodeIfPresent([PrismStoredTurn].self, forKey: .turns) ?? []
        memory = try c.decodeIfPresent(PrismItemMemory.self, forKey: .memory) ?? PrismItemMemory()
        systemContext = try c.decodeIfPresent(PrismSystemContext.self, forKey: .systemContext)
        audioFilePath = try c.decodeIfPresent(String.self, forKey: .audioFilePath)
        selectedTier = try c.decodeIfPresent(PrismTier.self, forKey: .selectedTier) ?? .quickSummary
        chatMode = try c.decodeIfPresent(PrismChatMode.self, forKey: .chatMode)
        profileOverride = try c.decodeIfPresent(PrismProfile.self, forKey: .profileOverride)?.sanitizedForSessionStorage()
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isTickerDraft = try c.decodeIfPresent(Bool.self, forKey: .isTickerDraft) ?? false
        contextReference = try c.decodeIfPresent(MiniBoxChatContext.Reference.self, forKey: .contextReference)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(sourceAppName, forKey: .sourceAppName)
        try c.encode(captureMethod, forKey: .captureMethod)
        try c.encode(sourceText, forKey: .sourceText)
        try c.encodeIfPresent(imageFileName, forKey: .imageFileName)
        try c.encodeIfPresent(imagePixelWidth, forKey: .imagePixelWidth)
        try c.encodeIfPresent(imagePixelHeight, forKey: .imagePixelHeight)
        try c.encode(turns, forKey: .turns)
        try c.encode(memory, forKey: .memory)
        try c.encodeIfPresent(systemContext, forKey: .systemContext)
        try c.encodeIfPresent(audioFilePath, forKey: .audioFilePath)
        try c.encode(selectedTier, forKey: .selectedTier)
        try c.encodeIfPresent(chatMode, forKey: .chatMode)
        try c.encodeIfPresent(profileOverride?.sanitizedForSessionStorage(), forKey: .profileOverride)
        try c.encodeIfPresent(workspacePath, forKey: .workspacePath)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(isPinned, forKey: .isPinned)
        if isTickerDraft {
            try c.encode(true, forKey: .isTickerDraft)
        }
        try c.encodeIfPresent(contextReference, forKey: .contextReference)
    }

    public func makeSummary(contentFingerprint: String? = nil) -> PrismSessionSummary {
        let firstAnswer = turns.first(where: { !$0.markdown.isEmpty })?.markdown
            ?? ""
        let previewSource = !memory.summary.isEmpty
            ? memory.summary
            : (!firstAnswer.isEmpty ? firstAnswer : sourceText)
        let compactPreview = previewSource
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let computedWordCount = sourceText.split(whereSeparator: \.isWhitespace).count

        return PrismSessionSummary(
            id: id,
            title: title,
            sourceAppName: sourceAppName,
            captureMethod: captureMethod,
            wordCount: computedWordCount,
            preview: String(compactPreview.prefix(150)),
            createdAt: createdAt,
            updatedAt: updatedAt,
            turnCount: turns.count,
            hasImage: imageFileName != nil,
            hasVisual: turns.contains(where: { $0.visualArtifact != nil }),
            audioFilePath: audioFilePath,
            memorySummary: memory.summary,
            memoryNoteCount: memory.noteCount,
            systemContextName: systemContext?.shortLabel,
            isPinned: isPinned,
            contentFingerprint: contentFingerprint,
            modelBadge: profileOverride?.badgeLabel,
            workspacePath: workspacePath,
            contextReference: contextReference
        )
    }

    /// Extracts the real video title when `sourceText` was formatted by `PrismYouTubeTranscriptFetcher`
    /// (`# <Video Title>\nChannel: ...`). Keeps saved YouTube videos recognizable in history.
    public static func extractYouTubeTitle(from sourceText: String) -> String? {
        let lines = sourceText.components(separatedBy: .newlines).prefix(6)
        guard let first = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              first.hasPrefix("# ") else {
            return nil
        }
        let hasYouTubeMeta = lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("URL: https://www.youtube.com/watch") || trimmed.hasPrefix("Channel:")
        }
        guard hasYouTubeMeta else { return nil }
        let cleaned = String(first.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 3 else { return nil }
        if cleaned.count > 68 {
            return String(cleaned.prefix(66)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return cleaned
    }

    /// Extracts a concise channel/thread title when `sourceText` was formatted by `MiniBoxSlackClient`.
    public static func extractSlackTitle(from sourceText: String) -> String? {
        let lines = sourceText.components(separatedBy: .newlines)
        guard let first = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              first.hasPrefix("# Slack · ") else {
            return nil
        }
        let hasLinkLine = lines.prefix(6).contains {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("Link: https://") || trimmed.hasPrefix("Link: slack://")
        }
        guard hasLinkLine else { return nil }
        let baseHeader = String(first.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)

        // Include a short preview of the first message body when available.
        let bodySnippet: String? = lines.dropFirst().first { raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return !line.isEmpty
                && !line.hasPrefix("Link:")
                && !line.hasPrefix("Mensagens:")
                && !line.hasPrefix("Canal:")
                && !line.hasPrefix("[")
        }
        let combined: String
        if let bodySnippet, !bodySnippet.isEmpty {
            let cleanedBody = bodySnippet.replacingOccurrences(of: "**", with: "")
            combined = "\(baseHeader) — \(cleanedBody)"
        } else {
            combined = baseHeader
        }
        if combined.count > 68 {
            return String(combined.prefix(66)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return combined
    }

    public static func deriveTitle(
        sourceText: String,
        firstMarkdown: String = "",
        sourceAppName: String,
        hasImage: Bool
    ) -> String {
        // Always prefer the real YouTube video title when present in the transcript header
        if let ytTitle = extractYouTubeTitle(from: sourceText) {
            return ytTitle
        }
        if let slackTitle = extractSlackTitle(from: sourceText) {
            return slackTitle
        }
        // Try first clean TL;DR or non-empty line
        let candidate = !firstMarkdown.isEmpty ? firstMarkdown : sourceText
        let lines = candidate.components(separatedBy: .newlines)
        for rawLine in lines {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            line = line.replacingOccurrences(of: "**TL;DR:**", with: "")
            line = line.replacingOccurrences(of: "TL;DR:", with: "")
            line = line.replacingOccurrences(of: "**", with: "")
            line = line.replacingOccurrences(of: "## ", with: "")
            line = line.replacingOccurrences(of: "# ", with: "")
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            if line.count >= 4 {
                if line.count > 58 {
                    return String(line.prefix(56)).trimmingCharacters(in: .whitespaces) + "…"
                }
                return line
            }
        }
        return hasImage ? L("Imagem · \(sourceAppName)") : L("Nota · \(sourceAppName)")
    }
}

// MARK: - Scalable 2-Tier Disk Store (`index.json` + lazy `sessions/<id>.json` + `images/<id>.png`)

@MainActor
@Observable
public final class PrismSessionStore {
    public static let shared = PrismSessionStore(defaults: MiniBoxSharedSettings.defaults, watchesDisk: true)

    public nonisolated static let maxIndexedSessions = 500
    public nonisolated static let maxRecentSystemContexts = 8
    private static let recentSystemsKey = "minibox.prism.recentSystemContexts"

    public private(set) var index: [PrismSessionSummary] = []
    public private(set) var recentSystemContexts: [PrismSystemContext] = []

    public let rootDirectory: URL
    private let defaults: UserDefaults

    // Two apps of the same person keep one history: MiniBox and the app with the Chat. Each one changes only what it
    // touched, in the list that is on the disk at that moment.
    /// Conversations that another app changed or deleted while this one was open.
    @ObservationIgnored var onChangedElsewhere: ((Set<UUID>) -> Void)?
    /// The turns this app has read or written. A turn on the disk that is not here came from the other app.
    @ObservationIgnored private var seenTurns: [UUID: Set<UUID>] = [:]
    @ObservationIgnored private var turnsFromElsewhere: [UUID: [PrismStoredTurn]] = [:]
    @ObservationIgnored private var ownWrites: [URL: Date] = [:]
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?

    public nonisolated static var defaultRootDirectory: URL { PrismYouTubeTranscriptCache.defaultRootDirectory }

    private var indexURL: URL { rootDirectory.appendingPathComponent("index.json", isDirectory: false) }
    private var sessionsDirectory: URL { rootDirectory.appendingPathComponent("sessions", isDirectory: true) }
    private var imagesDirectory: URL { rootDirectory.appendingPathComponent("images", isDirectory: true) }

    /// Swapped in tests.
    @ObservationIgnored var forgetVideo: (String) -> Void = { video in
        Task { await PrismYouTubeTranscriptCache.shared.remove(videoID: video) }
    }

    public init(
        rootDirectory: URL = PrismSessionStore.defaultRootDirectory,
        defaults: UserDefaults = .standard,
        watchesDisk: Bool = false
    ) {
        self.rootDirectory = rootDirectory
        self.defaults = defaults
        loadIndex()
        loadRecentSystemContexts()
        if watchesDisk { watchDisk() }
    }

    public var sortedIndex: [PrismSessionSummary] { Self.sorted(index) }

    private static func sorted(_ index: [PrismSessionSummary]) -> [PrismSessionSummary] {
        index.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func filteredIndex(
        query: String,
        filter: PrismSessionFilter = .all
    ) -> [PrismSessionSummary] {
        let categoryMatches = filter == .all
            ? sortedIndex
            : sortedIndex.filter { $0.matches(filter) }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return categoryMatches }
        return categoryMatches.filter { item in
            item.title.lowercased().contains(q)
                || item.preview.lowercased().contains(q)
                || item.sourceAppName.lowercased().contains(q)
                || item.captureMethod.lowercased().contains(q)
                || item.memorySummary.lowercased().contains(q)
                || (item.systemContextName?.lowercased().contains(q) ?? false)
                || (item.modelBadge?.lowercased().contains(q) ?? false)
                || (item.workspacePath?.lowercased().contains(q) ?? false)
        }
    }

    public func count(for filter: PrismSessionFilter) -> Int {
        if filter == .all { return index.count }
        return index.reduce(0) { $0 + ($1.matches(filter) ? 1 : 0) }
    }

    /// Finds the newest completed cached session matching the deterministic content fingerprint in O(N) over `sortedIndex`.
    public func findCachedSession(
        sourceText: String,
        imagePNGData: Data? = nil,
        systemContextID: String? = nil,
        isAnswered: Bool = true
    ) -> PrismSessionSummary? {
        let fingerprint = PrismContentFingerprint.make(
            sourceText: sourceText,
            imagePNGData: imagePNGData,
            systemContextID: systemContextID
        )
        guard !fingerprint.isEmpty else { return nil }
        return sortedIndex.first { summary in
            (summary.turnCount > 0) == isAnswered && summary.contentFingerprint == fingerprint
        }
    }

    /// Saves a session document lazily to `sessions/<id>.json` (and PNG image to `images/<id>.png`)
    /// and updates the lightweight `index.json`. Returns `true` only when the session file was written to disk.
    @discardableResult
    public func saveSession(_ record: PrismSessionRecord, imagePNGData: Data? = nil) -> Bool {
        ensureDirectories()

        var recordToSave = record
        if let png = imagePNGData, !png.isEmpty {
            let fileName = "\(record.id.uuidString).png"
            let imageURL = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            if !FileManager.default.fileExists(atPath: imageURL.path) {
                try? png.write(to: imageURL, options: .atomic)
            }
            recordToSave.imageFileName = fileName
        }

        let sessionURL = sessionsDirectory.appendingPathComponent("\(recordToSave.id.uuidString).json", isDirectory: false)
        keepTurnsFromElsewhere(in: &recordToSave, at: sessionURL)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let wroteSessionFile: Bool
        do {
            let data = try encoder.encode(recordToSave)
            try data.write(to: sessionURL, options: .atomic)
            ownWrites[sessionURL] = Self.modified(sessionURL)
            wroteSessionFile = true
        } catch {
            wroteSessionFile = false
        }
        guard wroteSessionFile else { return false }

        let summary = recordToSave.makeSummary(
            contentFingerprint: resolvedFingerprint(for: recordToSave, imagePNGData: imagePNGData)
        )
        updateIndex { index in
            if let idx = index.firstIndex(where: { $0.id == recordToSave.id }) {
                index[idx] = summary
            } else {
                index.insert(summary, at: 0)
            }

            // Prune oldest non-pinned sessions cleanly if we ever exceed cap
            if index.count > Self.maxIndexedSessions {
                let overflow = Self.sorted(index).filter { !$0.isPinned }.dropFirst(Self.maxIndexedSessions - index.filter(\.isPinned).count)
                for old in overflow {
                    deleteSessionFilesOnly(id: old.id)
                    index.removeAll(where: { $0.id == old.id })
                }
            }
        }
        MiniBoxCalmRadar.shared.notifyChanged()
        return true
    }

    /// Restores a previously deleted session record (and optional screenshot PNG) back to disk and index.
    public func restoreSession(_ record: PrismSessionRecord, imagePNGData: Data? = nil) {
        ensureDirectories()

        var recordToRestore = record
        if let png = imagePNGData, !png.isEmpty {
            let fileName = record.imageFileName ?? "\(record.id.uuidString).png"
            let imageURL = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            try? png.write(to: imageURL, options: .atomic)
            recordToRestore.imageFileName = fileName
        }

        let sessionURL = sessionsDirectory.appendingPathComponent("\(recordToRestore.id.uuidString).json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(recordToRestore) {
            try? data.write(to: sessionURL, options: .atomic)
            ownWrites[sessionURL] = Self.modified(sessionURL)
            seenTurns[recordToRestore.id] = Set(recordToRestore.turns.map(\.id))
        }

        let summary = recordToRestore.makeSummary(
            contentFingerprint: resolvedFingerprint(for: recordToRestore, imagePNGData: imagePNGData)
        )
        updateIndex { index in
            index.removeAll { $0.id == recordToRestore.id }
            index = Self.sorted(index + [summary])
        }
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    /// Lazy-loads the full session record and optional screenshot PNG only when selected.
    public func loadSession(id: UUID) -> (record: PrismSessionRecord, imagePNGData: Data?)? {
        let sessionURL = sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(PrismSessionRecord.self, from: data) else {
            return nil
        }
        seenTurns[id] = Set(record.turns.map(\.id))
        turnsFromElsewhere[id] = nil
        ownWrites[sessionURL] = Self.modified(sessionURL)

        var pngData: Data? = nil
        if let imageFileName = record.imageFileName {
            let imgURL = imagesDirectory.appendingPathComponent(imageFileName, isDirectory: false)
            pngData = try? Data(contentsOf: imgURL)
        }
        return (record, pngData)
    }

    public func togglePin(id: UUID) {
        if let loaded = loadSession(id: id) {
            var updated = loaded.record
            updated.isPinned.toggle()
            saveSession(updated)
            return
        }
        if index.contains(where: { $0.id == id }) {
            updateIndex { index in
                if let idx = index.firstIndex(where: { $0.id == id }) { index[idx].isPinned.toggle() }
            }
            MiniBoxCalmRadar.shared.notifyChanged()
        }
    }

    public func deleteSession(id: UUID) {
        deleteSessionFilesOnly(id: id)
        updateIndex { $0.removeAll { $0.id == id } }
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func clearUnpinned() {
        updateIndex { index in
            for item in index where !item.isPinned { deleteSessionFilesOnly(id: item.id) }
            index.removeAll { !$0.isPinned }
        }
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    /// Remembers a recently loaded system file or custom system context for 1-click reuse across items.
    public func rememberSystemContext(_ context: PrismSystemContext) {
        loadRecentSystemContexts()
        var updated = recentSystemContexts.filter { $0.id != context.id }
        updated.insert(context, at: 0)
        if updated.count > Self.maxRecentSystemContexts {
            updated = Array(updated.prefix(Self.maxRecentSystemContexts))
        }
        recentSystemContexts = updated
        if let encoded = try? JSONEncoder().encode(recentSystemContexts) {
            defaults.set(encoded, forKey: Self.recentSystemsKey)
        }
    }

    public func removeRecentSystemContext(id: String) {
        loadRecentSystemContexts()
        recentSystemContexts.removeAll(where: { $0.id == id })
        if let encoded = try? JSONEncoder().encode(recentSystemContexts) {
            defaults.set(encoded, forKey: Self.recentSystemsKey)
        }
    }

    /// Records a standalone AudioBrief (e.g. from `⌥⇧L`) into unified Prism session history
    /// so the user can later open it in Prism to inspect, ask questions, or draw diagrams!
    @discardableResult
    public func recordAudioBriefSession(
        originalText: String,
        sourceAppName: String,
        spokenScript: String,
        audioFilePath: String?,
        languageBadge: String
    ) -> PrismSessionRecord {
        let title = PrismSessionRecord.deriveTitle(
            sourceText: originalText,
            firstMarkdown: spokenScript,
            sourceAppName: sourceAppName,
            hasImage: false
        )
        let turn = PrismStoredTurn(
            prompt: "Audio Brief (\(languageBadge))",
            displayPrompt: "Audio Brief · \(languageBadge)",
            markdown: spokenScript,
            metrics: "AudioBrief · \(languageBadge)",
            tier: .quickSummary
        )
        let memory = PrismItemMemory(summary: spokenScript, notes: [])
        let record = PrismSessionRecord(
            title: title,
            sourceAppName: sourceAppName,
            captureMethod: "Audio Brief",
            sourceText: originalText,
            turns: [turn],
            memory: memory,
            audioFilePath: audioFilePath,
            selectedTier: .quickSummary
        )
        saveSession(record)
        return record
    }

    /// Records a silent Ticker Stream distillation (`⌃⇧T`) into Prism history so videos,
    /// transcripts, and notes streamed to the Ticker HUD are never lost and can be reopened in Prism.
    @discardableResult
    public func recordTickerStreamSession(
        originalText: String,
        sourceAppName: String,
        captureMethod: String,
        headline: String,
        details: String,
        channel: String,
        ttlMinutes: Int
    ) -> PrismSessionRecord {
        let derivedTitle = PrismSessionRecord.extractYouTubeTitle(from: originalText)
            ?? (headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? PrismSessionRecord.deriveTitle(sourceText: originalText, sourceAppName: sourceAppName, hasImage: false)
                : headline)
        let formattedMarkdown = """
        **\(headline)**

        \(details)
        """
        let turn = PrismStoredTurn(
            prompt: L("Resumir para o Radar (#\(channel) · \(ttlMinutes) min)"),
            displayPrompt: L("Mandado ao Radar · #\(channel)"),
            markdown: formattedMarkdown,
            metrics: "Radar · \(ttlMinutes) min",
            tier: .quickSummary
        )
        let memory = PrismItemMemory(summary: headline, notes: [])
        let record = PrismSessionRecord(
            title: derivedTitle,
            sourceAppName: sourceAppName,
            captureMethod: captureMethod,
            sourceText: originalText,
            turns: [turn],
            memory: memory,
            selectedTier: .quickSummary
        )
        saveSession(record)
        return record
    }

    public func attachAudioFile(_ url: URL, toSessionID id: UUID) {
        if let loaded = loadSession(id: id) {
            var updated = loaded.record
            updated.audioFilePath = url.path
            updated.updatedAt = Date()
            saveSession(updated)
        }
    }

    // MARK: - Persistence Internals

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    private func deleteSessionFilesOnly(id: UUID) {
        let sessionURL = sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        let imageURL = imagesDirectory.appendingPathComponent("\(id.uuidString).png", isDirectory: false)
        // The words of a video are also in the file of transcripts. JSON writes "/" as "\/".
        if let saved = try? String(contentsOf: sessionURL, encoding: .utf8) {
            for video in Set(saved.matches(of: #/youtube\.com\\?/watch\?v=([A-Za-z0-9_\-]{11})/#).map { String($0.output.1) }) { forgetVideo(video) }
        }
        try? FileManager.default.removeItem(at: sessionURL)
        try? FileManager.default.removeItem(at: imageURL)
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL) else {
            index = []
            return
        }
        guard var decoded = Self.decodeIndex(data) else {
            // The list is broken, the conversations are not. Keep the broken file beside it and read the list again from them.
            let aside = rootDirectory.appendingPathComponent("index.broken-\(Int(Date().timeIntervalSince1970)).json", isDirectory: false)
            try? FileManager.default.moveItem(at: indexURL, to: aside)
            index = indexFromFiles()
            persistIndex()
            return
        }
        // One-time lightweight metadata backfill for older index entries missing captureMethod / wordCount
        var didBackfill = false
        for i in decoded.indices where decoded[i].captureMethod.isEmpty {
            if let record = readRecord(id: decoded[i].id) {
                decoded[i].captureMethod = record.captureMethod
                decoded[i].wordCount = record.sourceText.split(whereSeparator: \.isWhitespace).count
                if let ytTitle = PrismSessionRecord.extractYouTubeTitle(from: record.sourceText) {
                    decoded[i].title = ytTitle
                }
                didBackfill = true
            }
        }
        index = decoded
        ownWrites[indexURL] = Self.modified(indexURL)
        if didBackfill {
            persistIndex()
        }
    }

    private func readRecord(id: UUID) -> PrismSessionRecord? {
        let url = sessionsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(PrismSessionRecord.self, from: $0) }
    }

    private func indexFromFiles() -> [PrismSessionSummary] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessionsDirectory.path)) ?? []
        return Self.sorted(names.compactMap { name in
            guard name.hasSuffix(".json"), let record = UUID(uuidString: String(name.dropLast(5))).flatMap({ readRecord(id: $0) }) else { return nil }
            return record.makeSummary(contentFingerprint: resolvedFingerprint(for: record, imagePNGData: nil))
        })
    }

    private static func decodeIndex(_ data: Data) -> [PrismSessionSummary]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([PrismSessionSummary].self, from: data)
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Changes the list that is on the disk now, not the one this app read before. The other app waits for its turn.
    private func updateIndex(_ change: (inout [PrismSessionSummary]) -> Void) {
        ensureDirectories()
        let lock = open(rootDirectory.appendingPathComponent("index.lock", isDirectory: false).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // A change takes milliseconds. After half a second the other app is stuck, and a saved answer is worth more than the wait.
        if lock >= 0 { for _ in 0..<50 where flock(lock, LOCK_EX | LOCK_NB) != 0 { usleep(10_000) } }
        defer { if lock >= 0 { close(lock) } }
        let changed = readChangesFromElsewhere()
        change(&index)
        persistIndex()
        if !changed.isEmpty { onChangedElsewhere?(changed) }
    }

    private func persistIndex() {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(index) {
            try? data.write(to: indexURL, options: .atomic)
            ownWrites[indexURL] = Self.modified(indexURL)
        }
    }

    // MARK: - The other app

    /// Takes the list of the disk when another app wrote it. Returns the conversations that are different there.
    private func readChangesFromElsewhere() -> Set<UUID> {
        let written = Self.modified(indexURL)
        guard let written, written != ownWrites[indexURL], let data = try? Data(contentsOf: indexURL), let disk = Self.decodeIndex(data) else { return [] }
        ownWrites[indexURL] = written
        let before = Dictionary(index.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(disk.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        index = disk
        return Set(before.keys).union(after.keys).filter { id in
            guard let old = before[id], let new = after[id] else { return true }
            // The disk keeps whole seconds.
            return old.turnCount != new.turnCount || old.title != new.title || old.isPinned != new.isPinned
                || abs(old.updatedAt.timeIntervalSince(new.updatedAt)) > 1.5
        }
    }

    func refreshFromDisk() {
        let changed = readChangesFromElsewhere()
        guard !changed.isEmpty else { return }
        MiniBoxCalmRadar.shared.notifyChanged()
        onChangedElsewhere?(changed)
    }

    /// An atomic write renames a file into the folder, and the folder says so.
    private func watchDisk() {
        ensureDirectories()
        let folder = open(rootDirectory.path, O_EVTONLY | O_CLOEXEC)
        guard folder >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refreshFromDisk() } }
        source.setCancelHandler { close(folder) }
        source.resume()
        watcher = source
    }

    /// The same conversation can be open in both apps. Saving it here never takes away an answer that came there.
    private func keepTurnsFromElsewhere(in record: inout PrismSessionRecord, at url: URL) {
        let id = record.id
        let own = Set(record.turns.map(\.id))
        if let written = Self.modified(url), written != ownWrites[url], let disk = readRecord(id: id) {
            turnsFromElsewhere[id] = disk.turns.filter { !own.contains($0.id) && seenTurns[id]?.contains($0.id) != true }
        }
        seenTurns[id, default: []].formUnion(own)
        record.turns += (turnsFromElsewhere[id] ?? []).filter { !own.contains($0.id) }
    }

    private func resolvedFingerprint(for record: PrismSessionRecord, imagePNGData: Data?) -> String? {
        let hasCompletedValidTurn = record.turns.contains { turn in
            turn.error == nil && !turn.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // A text that was only heard has no turn yet. It is found again to go on in the same conversation.
        guard hasCompletedValidTurn || record.turns.isEmpty else { return nil }
        let effectiveImageData: Data?
        if let png = imagePNGData, !png.isEmpty {
            effectiveImageData = png
        } else if let fileName = record.imageFileName {
            let url = imagesDirectory.appendingPathComponent(fileName, isDirectory: false)
            effectiveImageData = try? Data(contentsOf: url)
        } else {
            effectiveImageData = nil
        }
        let fp = PrismContentFingerprint.make(
            sourceText: record.sourceText,
            imagePNGData: effectiveImageData,
            systemContextID: record.systemContext?.id
        )
        return fp.isEmpty ? nil : fp
    }

    private func loadRecentSystemContexts() {
        guard let data = defaults.data(forKey: Self.recentSystemsKey),
              let decoded = try? JSONDecoder().decode([PrismSystemContext].self, from: data) else {
            recentSystemContexts = []
            return
        }
        recentSystemContexts = decoded
    }
}
