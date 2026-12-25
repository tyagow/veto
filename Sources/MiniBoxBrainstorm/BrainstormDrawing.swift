import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// A diagram the AI made, only when it can really be drawn.
enum BrainstormDrawing {
    static func clean(_ raw: String) -> String? {
        var text = raw.replacingOccurrences(of: "\\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") { text = text.split(separator: "\n").dropFirst().joined(separator: "\n").replacingOccurrences(of: "```", with: "") }
        // On one line the steps come with ";".
        text = text.split(whereSeparator: { $0 == "\n" || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return diagram(text) == nil ? nil : text
    }

    static func diagram(_ text: String) -> MiniBoxDiagram? { text.isEmpty ? nil : MiniBoxDiagram(mermaid: text) }
}
