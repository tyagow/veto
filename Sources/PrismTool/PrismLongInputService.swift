import Foundation
import MiniBoxCore
import MiniBoxPresentation

// MARK: - Subtitle (.srt / .vtt) & Document Loader

// MARK: - Smart Long-Text Chunker & Keyword Window Retriever (Zero Lost Middle!)

public struct PrismTextChunk: Equatable, Sendable {
    public let index: Int
    public let total: Int
    public let text: String
}

public enum PrismLongTextChunker {
    public static let maxChunkCount = 10

    /// Splits a large document or podcast transcript into balanced paragraph-aligned chunks
    /// so Map-Reduce covers 100% of the content without silently dropping the middle.
    public static func splitIntoChunks(
        _ text: String,
        targetChunkChars: Int,
        maxChunks: Int = maxChunkCount
    ) -> [PrismTextChunk] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let safeTarget = max(1_000, targetChunkChars)

        // If the document is huge, widen chunk target slightly to respect `maxChunks` while covering everything.
        let effectiveTarget = max(safeTarget, (trimmed.count + maxChunks - 1) / max(1, maxChunks))

        let paragraphs = trimmed.components(separatedBy: "\n\n")
        var rawChunks: [String] = []
        var current = ""

        for para in paragraphs {
            let p = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty else { continue }

            if current.isEmpty {
                if p.count <= effectiveTarget {
                    current = p
                } else {
                    // Split oversized single paragraph along sentence/whitespace boundaries
                    for piece in splitOversizedBlock(p, maxChars: effectiveTarget) {
                        rawChunks.append(piece)
                    }
                }
            } else if current.count + 2 + p.count <= effectiveTarget {
                current += "\n\n" + p
            } else {
                rawChunks.append(current)
                if p.count <= effectiveTarget {
                    current = p
                } else {
                    current = ""
                    for piece in splitOversizedBlock(p, maxChars: effectiveTarget) {
                        rawChunks.append(piece)
                    }
                }
            }
        }
        if !current.isEmpty {
            rawChunks.append(current)
        }

        // Coalesce if slightly over maxChunks
        while rawChunks.count > maxChunks && rawChunks.count >= 2 {
            let tail = rawChunks.removeLast()
            rawChunks[rawChunks.count - 1] += "\n\n" + tail
        }

        let total = rawChunks.count
        return rawChunks.enumerated().map { idx, body in
            PrismTextChunk(index: idx + 1, total: total, text: body)
        }
    }

    private static func splitOversizedBlock(_ block: String, maxChars: Int) -> [String] {
        var pieces: [String] = []
        var remaining = block[...]
        while remaining.count > maxChars {
            let cutIdx = remaining.index(remaining.startIndex, offsetBy: maxChars)
            let slice = remaining[..<cutIdx]
            if let lastSpace = slice.lastIndex(where: { $0.isWhitespace }) {
                pieces.append(String(remaining[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines))
                remaining = remaining[remaining.index(after: lastSpace)...]
            } else {
                pieces.append(String(slice))
                remaining = remaining[cutIdx...]
            }
        }
        let tail = String(remaining).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { pieces.append(tail) }
        return pieces
    }

    /// For follow-up questions on a huge document/transcript that exceeds `maxCharacters`:
    /// keeps the title/intro header plus the highest-scoring keyword excerpts from ANYWHERE in the document (including the middle!).
    public static func relevantContext(
        from fullText: String,
        query: String,
        maxCharacters: Int
    ) -> (text: String, wasFiltered: Bool) {
        guard fullText.count > maxCharacters, maxCharacters > 2_000 else {
            return (fullText, false)
        }

        let keywords = extractQueryKeywords(query)
        guard !keywords.isEmpty else {
            let windowed = PrismContextBudget.windowedText(fullText, maxCharacters: maxCharacters)
            return (windowed.text, windowed.wasTruncated)
        }

        // Preserve top header (title/metadata/intro ~15% of budget, capped at 3000 chars)
        let headerLimit = min(3_000, maxCharacters / 6)
        let header = String(fullText.prefix(headerLimit))

        // Slice entire document into ~2,200-char windows and rank by keyword match frequency + diversity
        let windows = splitIntoChunks(fullText, targetChunkChars: 2_200, maxChunks: 200)
        let scored: [(PrismTextChunk, Int)] = windows.map { win in
            let lower = win.text.lowercased()
            var score = 0
            var matchedUnique = 0
            for kw in keywords {
                if lower.contains(kw) {
                    matchedUnique += 1
                    score += 3
                }
            }
            score += matchedUnique * 2
            return (win, score)
        }

        let positive = scored.filter { $0.1 > 0 }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.index < rhs.0.index
        }

        guard !positive.isEmpty else {
            let windowed = PrismContextBudget.windowedText(fullText, maxCharacters: maxCharacters)
            return (windowed.text, windowed.wasTruncated)
        }

        var budgetLeft = maxCharacters - header.count - 300
        var chosen: [PrismTextChunk] = []
        for (chunk, _) in positive {
            if chunk.text.count + 40 <= budgetLeft {
                chosen.append(chunk)
                budgetLeft -= (chunk.text.count + 40)
            }
            if budgetLeft < 800 { break }
        }

        // Restore chronological document order for clean reading
        chosen.sort { $0.index < $1.index }

        let excerpts = chosen.map { chunk in
            "[Excerpt \(chunk.index)/\(chunk.total)]\n\(chunk.text)"
        }.joined(separator: "\n\n---\n\n")

        let combined = """
        \(header)

        [... Retrieved \(chosen.count) most relevant sections from \(fullText.count)-char source matching your question ...]

        \(excerpts)
        """
        return (combined, true)
    }

    private static func extractQueryKeywords(_ query: String) -> [String] {
        let stopWords: Set<String> = [
            "the", "and", "for", "that", "this", "with", "from", "what", "about", "they", "have", "were",
            "como", "para", "sobre", "quais", "qual", "isso", "esse", "essa", "eles", "elas", "disse", "fala", "falou", "mais", "muito"
        ]
        let tokens = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        var seen: Set<String> = []
        return tokens.filter { token in
            token.count >= 3 && !stopWords.contains(token) && seen.insert(token).inserted
        }
    }
}

// MARK: - Prism → Ticker Stream Distiller (⌃⇧T)

public struct PrismTickerDistillation: Equatable, Sendable {
    public let headline: String
    public let details: String
    public let priority: String
    public let channel: String

    public init(headline: String, details: String, priority: String = "normal", channel: String = "prism-radar") {
        self.headline = headline
        self.details = details
        self.priority = priority
        self.channel = channel
    }
}

public enum PrismTickerDistiller {
    public static func distill(
        text: String,
        sourceAppName: String,
        profile: PrismProfile
    ) async -> PrismTickerDistillation {
        let budgeted = PrismContextBudget.windowedText(
            text,
            maxCharacters: profile.backend.isLocal ? 24_000 : 80_000
        ).text

        let system = """
        Distill the user's selected text into a crisp Veto Radar item in the SAME language as the input.
        Return ONLY valid JSON (no markdown fences, no commentary):
        {
          "headline": "Single razor-sharp 1-line headline <= 115 characters capturing the core fact/action",
          "details": "2 to 4 concise bullet points (starting with '- ') with concrete numbers, decisions, or context",
          "priority": "normal | urgent | breaking",
          "channel": "short-kebab-topic (e.g. prism-radar, incident, deploy, decision, podcast)"
        }
        Use "breaking" only for active outages/security incidents/critical blockers; "urgent" for time-sensitive actions; otherwise "normal".
        """

        let user = "SOURCE APP: \(sourceAppName)\n\nCONTENT:\n\"\"\"\n\(budgeted)\n\"\"\""
        if let result = try? await MiniBoxAIRunner.shared.complete(
            profile: profile,
            systemPrompt: system,
            userPrompt: user,
            temperature: 0.2,
            disableThinking: true,
            allowFallback: true
        ), let parsed = parse(raw: result.text, fallbackSource: text) {
            return parsed
        }
        return fallback(from: text)
    }

    public static func parse(raw: String, fallbackSource: String) -> PrismTickerDistillation? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip <think> blocks if present
        if let start = cleaned.range(of: "<think>"),
           let end = cleaned.range(of: "</think>", range: start.upperBound..<cleaned.endIndex) {
            cleaned.removeSubrange(start.lowerBound..<end.upperBound)
        }
        guard let firstBrace = cleaned.firstIndex(of: "{"),
              let lastBrace = cleaned.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }

        struct Wire: Decodable {
            let headline: String?
            let details: String?
            let priority: String?
            let channel: String?
        }

        let jsonSlice = String(cleaned[firstBrace...lastBrace])
        guard let data = jsonSlice.data(using: .utf8),
              let wire = try? JSONDecoder().decode(Wire.self, from: data) else {
            return nil
        }

        let rawHeadline = (wire.headline ?? "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawHeadline.isEmpty else { return nil }
        let headline = rawHeadline.count > 130 ? String(rawHeadline.prefix(127)) + "…" : rawHeadline

        let rawDetails = (wire.details ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let details = rawDetails.isEmpty ? String(fallbackSource.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines) : rawDetails

        let normPriority: String = {
            switch (wire.priority ?? "normal").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "breaking", "critical": return "breaking"
            case "urgent", "high": return "urgent"
            default: return "normal"
            }
        }()

        let rawChannel = (wire.channel ?? "prism-radar")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let channel = rawChannel.isEmpty ? "prism-radar" : rawChannel

        return PrismTickerDistillation(
            headline: headline,
            details: details,
            priority: normPriority,
            channel: channel
        )
    }

    public static func fallback(from text: String) -> PrismTickerDistillation {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let first = lines.first ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        let headline = first.count > 120 ? String(first.prefix(117)) + "…" : first
        let details = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        return PrismTickerDistillation(
            headline: headline,
            details: details,
            priority: "normal",
            channel: "prism-radar"
        )
    }
}
