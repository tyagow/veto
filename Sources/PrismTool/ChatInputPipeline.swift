import Foundation
import MiniBoxCore

/// Explicit lifecycle state for every turn inside a Veto Chat conversation.
public enum PrismTurnPhase: String, Equatable, Sendable {
    case pending
    case streaming
    case done
    case error
}

/// Normalized user input before creating a conversation turn or sending to an AI backend.
public struct ChatNormalizedInput: Equatable, Sendable {
    /// Clean `\n`-normalized text for model prompts and follow-ups (preserves multiline breaks).
    public let promptText: String
    /// Formatted representation for UI rendering (e.g., pretty-printed JSON block or Markdown).
    public let displayText: String
    /// True when the user bubble should render rich Markdown/code blocks instead of plain flat text.
    public let usesRichDisplay: Bool

    public init(promptText: String, displayText: String, usesRichDisplay: Bool) {
        self.promptText = promptText
        self.displayText = displayText
        self.usesRichDisplay = usesRichDisplay
    }
}

/// Single normalization and format-detection pipeline for pasted or typed Chat inputs.
public enum ChatInputNormalizer {
    /// Normalizes line endings, rejects empty/whitespace-only inputs, pretty-prints standalone JSON,
    /// and flags Markdown/structured text so no raw unformatted payload leaks to the bubble renderer.
    public static func normalize(_ raw: String) -> ChatNormalizedInput? {
        let unixLines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = unixLines.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let prettyJSON = prettyPrintedJSONBlockIfValid(trimmed) {
            return ChatNormalizedInput(
                promptText: trimmed,
                displayText: prettyJSON,
                usesRichDisplay: true
            )
        }

        let decodedShortcodes = MiniBoxSlackClient.decodeEmojiShortcodes(trimmed)
        let normalizedDisplay = decodedShortcodes
        return ChatNormalizedInput(
            promptText: trimmed,
            displayText: normalizedDisplay,
            usesRichDisplay: hasMarkdownFormatting(normalizedDisplay)
        )
    }

    /// True when `text` contains Markdown structure (headings, bold/italic, lists, blockquotes, links, inline code,
    /// tables, or fenced code blocks) that should render via `PrismRichMarkdownView` instead of plain `Text`.
    public static func hasMarkdownFormatting(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.contains("```")
            || trimmed.contains("~~~")
            || trimmed.contains("**")
            || trimmed.contains("~~") {
            return true
        }

        // Inline code: `code`
        if let codeRegex = try? NSRegularExpression(pattern: #"`[^`\n]+`"#),
           codeRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil {
            return true
        }

        // Markdown link: [label](url)
        if let linkRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]\(https?://[^)\s]+\)"#),
           linkRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) != nil {
            return true
        }

        // Block-level constructs on any line (headings, bullet/numbered lists, blockquotes, tables)
        let lines = trimmed.components(separatedBy: .newlines)
        let orderedRegex = try? NSRegularExpression(pattern: #"^\s*\d+\.\s+\S"#)
        for line in lines {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("# ") || l.hasPrefix("## ") || l.hasPrefix("### ")
                || l.hasPrefix("#### ") || l.hasPrefix("##### ") || l.hasPrefix("###### ") {
                return true
            }
            if l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("> ") || l == ">" {
                return true
            }
            if l.hasPrefix("|") && l.contains("|") && l.count >= 3 {
                return true
            }
            if let orderedRegex,
               orderedRegex.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil {
                return true
            }
        }

        return false
    }

    private static func prettyPrintedJSONBlockIfValid(_ text: String) -> String? {
        guard (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]")),
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              JSONSerialization.isValidJSONObject(object),
              let prettyData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let prettyString = String(data: prettyData, encoding: .utf8) else {
            return nil
        }
        return "```json\n\(prettyString)\n```"
    }
}
