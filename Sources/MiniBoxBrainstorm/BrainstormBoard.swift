import Foundation
import MiniBoxCore

/// What is on the table: the idea, at most three options, and the plan that grows from what was decided. Only values, so
/// every change can be taken back.
struct BrainstormBoard: Codable, Equatable, Sendable {
    static let most = 3

    struct Option: Codable, Equatable, Identifiable, Sendable {
        enum State: String, Codable { case open, chosen, refused, away }
        var id: Int
        var title: String
        var line: String
        var details: [String] = []
        var state = State.open
        /// It has a number that nobody said and the material does not have.
        var isGuess = false
        var said: String { line.isEmpty ? title : "\(title): \(line)" }
    }

    struct Line: Codable, Equatable, Identifiable, Sendable {
        var id: Int
        var text: String
        /// Written or changed by the person: the AI never touches it again.
        var isByHand = false
        var option: Int?
    }

    enum Part: String, CaseIterable, Codable { case decisions, steps, questions
        var title: String { switch self { case .decisions: L("Decidido"); case .steps: L("Próximos passos"); case .questions: L("Falta decidir") } }
    }

    var idea = ""
    /// The last thing the studio said, in one sentence.
    var say = ""
    /// All of them, with the ones that left the table: a refused option must not come back.
    var options: [Option] = []
    var plan: [Part: [Line]] = [:]
    private var last = 0
    /// Not in the talks that were saved before there were drawings.
    private var sketch: String?
    /// The drawing on the screen, in Mermaid. Empty when there is none.
    var drawing: String { get { sketch ?? "" } set { sketch = newValue.isEmpty ? nil : newValue } }

    /// What is on the table, in the order of its numbers: the first one is 1.
    var table: [Option] { options.filter { $0.state == .open } }
    /// A refusal stays in its slot until a new batch replaces those suggestions.
    var displayOptions: [Option] {
        let lastBatch = options.reversed().prefix { $0.state != .away }
        let inactive = lastBatch.filter { $0.state != .open }.prefix(Self.most - table.count)
        return options.filter { $0.state == .open || inactive.contains($0) }
    }
    var hasPlan: Bool { plan.values.contains { !$0.isEmpty } }
    func lines(_ part: Part) -> [Line] { plan[part] ?? [] }
    func option(at number: Int) -> Option? { table.indices.contains(number - 1) ? table[number - 1] : nil }

    private mutating func next() -> Int { last += 1; return last }
    private mutating func set(_ id: Int, _ state: Option.State) {
        if let index = options.firstIndex(where: { $0.id == id }) { options[index].state = state }
    }

    /// New options take the place of the ones on the table. These stay in the list, and "desfaz" brings them back.
    mutating func deal(_ drafts: [BrainstormDraft]) {
        guard !drafts.isEmpty else { return }
        for option in table { set(option.id, .away) }
        add(drafts)
    }

    /// While the talk is about the same thing, one or two new ones take the free places. The ones on the table keep their number.
    mutating func join(_ drafts: [BrainstormDraft]) {
        if table.count + drafts.count <= Self.most { add(drafts) } else { deal(drafts) }
    }

    private mutating func add(_ drafts: [BrainstormDraft]) {
        for draft in drafts.prefix(max(0, Self.most - table.count)) {
            options.append(Option(id: next(), title: draft.title, line: draft.line, isGuess: draft.isGuess))
        }
    }

    /// Two become one. The third one stays.
    mutating func join(_ first: Int, _ second: Int, as draft: BrainstormDraft) {
        set(first, .away)
        set(second, .away)
        add([draft])
    }

    mutating func choose(_ id: Int) {
        guard let option = options.first(where: { $0.id == id }), option.state != .chosen else { return }
        set(id, .chosen)
        append(option.said, to: .decisions, option: id)
    }

    mutating func refuse(_ id: Int) { set(id, .refused) }
    mutating func putAway(_ id: Int) { set(id, .away) }
    mutating func clearTable() { for option in table { set(option.id, .away) } }

    mutating func detail(_ id: Int, _ lines: [String]) {
        if let index = options.firstIndex(where: { $0.id == id }) { options[index].details = lines }
    }

    // MARK: Plan

    mutating func append(_ text: String, to part: Part, option: Int? = nil, isByHand: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !BrainstormFilter.isRepeated(text, in: lines(part).map(\.text)) else { return }
        plan[part, default: []].append(Line(id: next(), text: text, isByHand: isByHand, option: option))
    }

    /// What the AI now thinks the steps or the questions are. The lines of the person stay, in their place.
    mutating func suggest(_ texts: [String], for part: Part) {
        guard part != .decisions else { return }
        let kept = lines(part).filter(\.isByHand)
        var new: [Line] = []
        for text in texts where !BrainstormFilter.isRepeated(text, in: (kept + new).map(\.text)) {
            // The same words keep their id, so the line does not blink.
            new.append(lines(part).first { $0.text == text } ?? Line(id: next(), text: text))
        }
        plan[part] = kept + new
    }

    /// An empty text takes the line away. A decision that leaves gives its option back to nobody: it is only not decided.
    mutating func edit(_ id: Int, _ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for part in Part.allCases {
            guard let index = plan[part]?.firstIndex(where: { $0.id == id }), let line = plan[part]?[index] else { continue }
            if text.isEmpty {
                plan[part]?.remove(at: index)
                if let option = line.option { set(option, .away) }
            } else if text != line.text {
                plan[part]?[index].text = text
                plan[part]?[index].isByHand = true
            }
        }
    }

    /// The plan as text to copy, save or give to an agent.
    var markdown: String {
        var parts = ["# \(idea.isEmpty ? L("Plano") : idea)"]
        for part in Part.allCases where !lines(part).isEmpty {
            let marks = lines(part).enumerated().map { index, line in (part == .steps ? "\(index + 1). " : "- ") + line.text }
            parts.append("## \(part.title)\n" + marks.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n") + "\n"
    }
}

/// An option as the AI wrote it, before it has a place.
struct BrainstormDraft: Codable, Equatable, Sendable {
    var title: String
    var line: String
    var isGuess = false
}
