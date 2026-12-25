import AppKit
import PDFKit
import Foundation
import MiniBoxCore
import UniformTypeIdentifiers

public enum PrismSubtitleParser {
    /// Cleans `.srt` or `.vtt` subtitle transcripts into readable prose with periodic `[MM:SS]` markers,
    /// deduplicating rolling YouTube VTT cue lines.
    public static func parse(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastLineNormalized = ""
        var lastMarkerSecond = -999
        var currentCueSecond = 0

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // Skip WEBVTT headers, Kind/Language metadata, NOTE blocks, and SRT numeric indices
            if trimmed.hasPrefix("WEBVTT") || trimmed.hasPrefix("Kind:") || trimmed.hasPrefix("Language:") || trimmed.hasPrefix("NOTE") {
                continue
            }
            if Int(trimmed) != nil { continue }

            // Timestamp cue line: `00:01:23.450 --> 00:01:26.000` or `00:01:23,450 --> ...`
            if trimmed.contains("-->") {
                if let sec = parseCueStartSeconds(trimmed) {
                    currentCueSecond = sec
                }
                continue
            }

            // Strip inline VTT tags (`<00:01:23.000>`, `<c>`, `<i>`, etc.)
            let cleaned = trimmed
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            // Deduplicate rolling YouTube auto-caption lines
            let norm = cleaned.lowercased()
            if norm == lastLineNormalized { continue }
            lastLineNormalized = norm

            if currentCueSecond - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(formatTimestamp(seconds: currentCueSecond))]")
                lastMarkerSecond = currentCueSecond
            }
            currentWords.append(cleaned)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package static func formatTimestamp(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func parseCueStartSeconds(_ line: String) -> Int? {
        guard let startToken = line.components(separatedBy: "-->").first?.trimmingCharacters(in: .whitespaces) else {
            return nil
        }
        let base = startToken
            .replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: ".").first ?? startToken
        let parts = base.split(separator: ":").compactMap { Int($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        } else if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return nil
    }
}

public enum PrismDocumentLoader {
    public static let supportedExtensions: Set<String> = [
        "txt", "md", "markdown", "srt", "vtt", "json", "csv", "log",
        "swift", "py", "ts", "tsx", "js", "jsx", "go", "rs", "sql", "yaml", "yml", "xml", "html",
        "pdf", "rtf", "doc", "docx", "odt"
    ]

    public static var allowedContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .utf8PlainText, .text, .json, .sourceCode]
        for ext in ["md", "srt", "vtt", "csv", "log", "yaml"] {
            if let t = UTType(filenameExtension: ext) {
                types.append(t)
            }
        }
        return types
    }

    public static func loadIngestedText(from url: URL) throws -> IngestedText {
        let ext = url.pathExtension.lowercased()
        let raw: String = switch ext {
        // A scanned PDF has no text of its own, and then it is not read at all.
        case "pdf": PDFDocument(url: url)?.string ?? ""
        case "rtf", "doc", "docx", "odt": try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        default: try String(contentsOf: url, encoding: .utf8)
        }
        let content: String
        if ext == "srt" || ext == "vtt" {
            let parsed = PrismSubtitleParser.parse(raw)
            content = "# \(url.deletingPathExtension().lastPathComponent)\nSource file: \(url.lastPathComponent)\n\n\(parsed)"
        } else {
            content = raw
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return IngestedText(
            text: trimmed,
            sourceAppName: url.lastPathComponent,
            method: (ext == "srt" || ext == "vtt") ? "Transcript File" : L("File")
        )
    }
}
