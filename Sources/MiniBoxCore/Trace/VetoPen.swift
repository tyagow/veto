import Foundation

/// Writes an answer at an even pace. A model sends words in small bursts; here they flow, and are never more than a moment
/// behind what arrived. Only whole words come out, so a word never changes line while it is written.
package struct VetoPen: Equatable, Sendable {
    /// How many letters are on screen.
    package private(set) var count = 0
    package init(at count: Int = 0) { self.count = count }

    package func isDone(_ text: String) -> Bool { count >= text.count }

    package mutating func write(_ text: String, by dt: TimeInterval) -> String {
        let total = text.count
        // The model took a tool, or its text was corrected.
        if count > total { count = total }
        let behind = total - count
        guard behind > 0 else { return text }
        let ahead = max(80 * dt, Double(behind) * (1 - exp(-min(dt, 0.25) / 0.16)))
        count = min(total, count + max(1, Int(ahead.rounded(.up))))
        return count == total ? text : Self.whole(text, upTo: count)
    }

    /// The text up to a place where nothing is cut in two: a word, a link or a bold part.
    package static func whole(_ text: String, upTo count: Int) -> String {
        var cut = text.index(text.startIndex, offsetBy: min(count, text.count))
        guard cut < text.endIndex else { return text }
        if !text[cut].isWhitespace { cut = text[..<cut].lastIndex(where: \.isWhitespace) ?? text.startIndex }
        let start = text[..<cut].lastIndex(where: \.isNewline).map(text.index(after:)) ?? text.startIndex
        let end = text[cut...].firstIndex(where: \.isNewline) ?? text.endIndex
        // Code is shown as it is.
        guard text[..<start].ranges(of: "```").count.isMultiple(of: 2), !text[start..<end].hasPrefix("```") else { return String(text[..<cut]) }
        for link in text[start..<end].matches(of: /\[[^\]\n]*\]\([^)\n]*\)/) where link.range.lowerBound < cut && cut < link.range.upperBound {
            cut = link.range.upperBound
        }
        // A link that did not arrive whole waits.
        if let open = text[start..<cut].lastIndex(of: "["), text[open..<end].wholeMatch(of: /\[[^\]\n]{0,300}(\](\([^)\n]{0,900})?)?/) != nil { cut = open }
        var shown = String(text[..<cut])
        if !text[start..<cut].ranges(of: "**").count.isMultiple(of: 2) {
            if shown.hasSuffix("**") { shown.removeLast(2) } else { shown += "**" }
        }
        return shown
    }
}
