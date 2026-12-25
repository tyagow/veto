import Foundation
import MiniBoxCore

// What the reader is told, one sentence at a time, and which day a date is. Pure data: nothing here draws.

/// One press of Continuar: the sentence, the words under the line, and the item the drawing shows.
struct PresentationBeat: Equatable, Sendable {
    var text: String
    /// Part of `text` that is underlined.
    var mark = ""
    /// The last item the drawing has reached. Nil before the first one.
    var item: Int?
    /// 1-based lines of the source that say it.
    var lines: [Int] = []
    var isAction = false
}

extension PresentationTheme {
    /// All of it at once, for a window that shows one subject whole. The title is already over it.
    var whole: PresentationBeat {
        PresentationBeat(text: line, mark: Self.mark(in: line, among: items.map(\.value)), item: nature == .imagem || items.isEmpty ? nil : items.count - 1, lines: lines)
    }

    func beats(_ template: PresentationTemplate) -> [PresentationBeat] {
        var beats: [PresentationBeat] = []
        let lead = PresentationBeat(text: line.isEmpty ? title : line, mark: Self.mark(in: line, among: items.map(\.value)), lines: lines)
        func add(_ items: some Sequence<Int>) {
            for index in items {
                let item = self.items[index], text = item.said
                beats.append(PresentationBeat(text: text, mark: Self.mark(in: text, among: [item.value]), item: index,
                                              lines: item.line > 0 ? [item.line] : lines))
            }
        }
        // The title was already read on the closed window: alone it is not worth one more press.
        let saysMore = !line.isEmpty && line.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
        let opening = saysMore || !items.contains { !$0.sentence.isEmpty } ? [lead] : []
        switch (template, nature) {
        case (.worlds, _):
            // The first side alone, then the other one, then each other difference on that side.
            beats = (0..<(rows.count + 1)).map { PresentationBeat(text: "", item: $0, lines: lines) }
            for index in beats.indices { beats[index].text = said(beat: index) }
        case (.wheel, _):
            add(items.indices)
        case (.reason, _), (.next, _), (.page, _):
            add(items.indices)
            for index in beats.indices { beats[index].text = items[index].explained }
            return beats
        case (.machine, _), (_, .passos), (_, .lista), (_, .tarefa), (_, .conceito), (_, .decisao):
            beats = opening
            add(items.indices)
        case (_, .comparacao):
            // The drawing already says every value: only the sentence and the largest one.
            let top = largest.flatMap { !items[$0].sentence.isEmpty && items[$0].sentence != line ? $0 : nil }
            beats = top == nil ? [lead] : opening
            if let top { add([top]) }
        case (_, .causa), (_, .numeros), (_, .tempo):
            if items.isEmpty { beats = [lead] } else { add(items.indices) }
        case (_, .imagem):
            // The whole picture first, then each thing that was read in it: the camera goes there.
            beats = [lead]
            add(items.indices)
        }
        if !action.isEmpty {
            beats.append(PresentationBeat(text: action, mark: Self.mark(in: action, among: items.map(\.value)),
                                          item: template == .worlds ? rows.count : items.indices.last, lines: lines, isAction: true))
        }
        return beats
    }

    /// What VoiceOver and the voice say about a moment of Dois mundos.
    private func said(beat: Int) -> String {
        let side = Self.side(beat: beat), shown = Self.rowsShown(beat: beat)
        return items[side].label + ". " + rows.prefix(shown).map { "\($0.label): \($0.values[side])" }.joined(separator: ". ")
    }

    static func side(beat: Int) -> Int { beat == 0 ? 0 : 1 }
    static func rowsShown(beat: Int) -> Int { max(1, beat) }

    var largest: Int? {
        let values = items.map { PresentationNumber.measure($0.value)?.value ?? -.infinity }
        return values.indices.max { values[$0] < values[$1] }
    }

    /// Whole things that can be shown one by one. Money and percentages are amounts, not things.
    var isCountable: Bool {
        isComparable && items.allSatisfy { item in
            guard let measure = PresentationNumber.measure(item.value) else { return false }
            return measure.value == measure.value.rounded() && !measure.unit.contains { "$€£%".contains($0) }
        }
    }

    /// Every value is the same kind of measure, so drawings of different sizes tell the truth.
    var isComparable: Bool {
        let measures = items.compactMap { PresentationNumber.measure($0.value) }
        return items.count >= 2 && measures.count == items.count && Set(measures.map(\.unit)).count == 1
            && measures.allSatisfy { $0.value >= 0 } && measures.contains { $0.value > 0 }
    }

    /// A value the sentence repeats word by word, or the first number with the word after it.
    static func mark(in text: String, among values: [String]) -> String {
        for value in values where value.count >= 2 {
            if let range = text.range(of: value, options: [.caseInsensitive, .diacriticInsensitive]) { return String(text[range]) }
        }
        guard let match = text.firstMatch(of: /(?:R\$\s?|US\$\s?|\$|€\s?)?\d+(?:[.,:\/]\d+)*(?:\s?%|\s(?:de\s)?\p{L}+)?/) else { return "" }
        return String(match.output)
    }
}

extension PresentationItem {
    /// The deadline and who waits. Both are facts of the source, or they are not there.
    var facts: [(name: String, value: String)] {
        var due = value
        for word in ["até o dia ", "até ", "dia "] + (InterfaceLanguage.current == .english ? ["until ", "by "] : []) where due.lowercased().hasPrefix(word) { due = String(due.dropFirst(word.count)); break }
        // "Envie o resumo ao Caio" already says who waits.
        let name = who.split(separator: " ").last.map(String.init) ?? "", isSaid = !name.isEmpty && said.localizedCaseInsensitiveContains(name)
        return [(L("Até"), due), (L("Para", use: "waiting"), isSaid ? "" : who)].filter { !$0.1.isEmpty }
    }

    /// A task said whole, for the voice: the reason, what to do, and until when.
    var explained: String {
        let due = facts.map { "\($0.name) \($0.value)." }
        return ([context, said].filter { !$0.isEmpty }.map { $0.last.map(".!?…".contains) == true ? $0 : $0 + "." } + due).joined(separator: " ")
    }

    /// The sentence of the model, or the same facts without one.
    var said: String {
        if !sentence.isEmpty { return sentence }
        if !value.isEmpty { return label.isEmpty ? value : "\(label): \(value)" }
        return note.isEmpty || label.count + note.count > 70 ? label : "\(label): \(note)"
    }
}

// MARK: - Dates

/// The day a text names, as a number of days. A date without a year takes the year that keeps the items in order.
enum PresentationDate {
    struct Parts: Equatable { var day: Int?, month: Int?, year: Int? }

    private static let months = ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"]
    private static let others = ["feb": 2, "apr": 4, "may": 5, "aug": 8, "sep": 9, "oct": 10, "dec": 12]

    private static let shown = InterfaceLanguage.current == .english ? ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"] : months

    static func name(_ month: Int) -> String { shown[(month - 1 + 12) % 12] }

    static func parts(_ text: String) -> Parts? {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        if let match = folded.firstMatch(of: /\b(\d{4})-(\d{2})-(\d{2})\b/) {
            return checked(Parts(day: Int(match.output.3), month: Int(match.output.2), year: Int(match.output.1)))
        }
        if let match = folded.firstMatch(of: /\b(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?\b/) {
            let year = match.output.3.flatMap { Int($0) }.map { $0 < 100 ? $0 + 2_000 : $0 }
            return checked(Parts(day: Int(match.output.1), month: Int(match.output.2), year: year))
        }
        var found = Parts()
        for word in folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            if let number = Int(word) {
                if (1_000...2_999).contains(number) { found.year = number } else if found.day == nil { found.day = number }
            } else if found.month == nil, word.count >= 3 {
                let head = String(word.prefix(3))
                let full = ["janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro",
                            "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
                guard word.count == 3 || full.contains(String(word)) else { continue }
                found.month = months.firstIndex(of: head).map { $0 + 1 } ?? others[head]
            }
        }
        if found.month == nil { found.day = nil }
        return found.month == nil && found.year == nil ? nil : checked(found)
    }

    private static func checked(_ parts: Parts) -> Parts? {
        if let month = parts.month, !(1...12).contains(month) { return nil }
        if let day = parts.day, !(1...31).contains(day) { return nil }
        return parts
    }

    /// Days since a fixed start, one per text, in order. Nil when one of them is not a date or they go back in time.
    static func days(_ texts: [String]) -> [Int]? {
        let parts = texts.map(parts)
        guard parts.allSatisfy({ $0 != nil }) else { return nil }
        let known = parts.compactMap { $0! }
        var year = known.lazy.compactMap(\.year).first ?? 2_000
        var out: [Int] = []
        for part in known {
            if let own = part.year { year = own }
            var day = number(year, part.month ?? 1, part.day ?? 1)
            if part.year == nil, let last = out.last, day < last {
                year += 1
                day = number(year, part.month ?? 1, part.day ?? 1)
            }
            if let last = out.last, day < last { return nil }
            out.append(day)
        }
        return out
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func number(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    static func month(ofDay day: Int) -> (year: Int, month: Int, day: Int) {
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(day) * 86_400 + 3_600))
        return (parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }
}
