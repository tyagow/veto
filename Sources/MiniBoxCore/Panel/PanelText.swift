import Foundation

/// Short words that more than one widget uses.
public enum PanelText {
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        switch minutes {
        case 0: return "agora"
        case ..<60: return "há \(minutes) min"
        case ..<(60 * 24): return "há \(minutes / 60) h"
        default:
            let days = minutes / (60 * 24)
            return days == 1 ? "há 1 dia" : "há \(days) dias"
        }
    }

    /// "1 agente", "5 agentes".
    public static func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }

    public static func oneLine(_ text: String, limit: Int = 140) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > limit ? flat.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : flat
    }
}
