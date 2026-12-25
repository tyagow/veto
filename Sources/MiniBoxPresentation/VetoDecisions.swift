import AppKit
import MiniBoxCore

/// A reply with the places that only the reader can fill. "[entra agora / fica para depois]" is a choice and "[data]" is a
/// blank. Choosing writes the reply, so deciding and answering are the same act. It never needs the model again.
struct VetoReplyDraft: Equatable, Sendable {
    struct Choice: Identifiable, Equatable, Sendable {
        let id: String
        /// What it is about, in the words of the reply itself.
        let subject: String
        /// Empty for a blank to write in.
        let options: [String]
        let hint: String
        var value: String?
        /// What is missing, said inside the sentence.
        var label: String {
            guard options.isEmpty else {
                let said = options.joined(separator: L(" ou "))
                return said.count > 48 || said.contains("[") ? L("sua escolha") : said
            }
            if hint == "conferir" { return L("confira o número") }
            // A question of the material says better than anything what to write: "quem revisa os 28 contratos até o dia 8".
            let said = hint.trimmingCharacters(in: CharacterSet(charactersIn: " ?.:"))
            guard said.count <= 90, !said.contains("[") else { return L("sua resposta") }
            let first = said.prefix { !$0.isWhitespace }
            return first.dropFirst().contains(where: \.isUppercase) ? said : said.prefix(1).lowercased() + said.dropFirst()
        }
        /// What the reply shows while it is open.
        var gap: String { options.isEmpty ? (hint == "conferir" ? L("confira") : hint) : L("sua escolha") }
    }

    enum Piece: Equatable, Sendable {
        case text(String)
        case choice(id: String, text: String, isOpen: Bool)
    }

    private(set) var pieces: [Piece] = []
    private(set) var choices: [Choice] = []

    var open: [Choice] { choices.filter { $0.value == nil } }
    /// "1 escolha sua" with options to pick, "1 informação sua" when only a name or a date is missing.
    func missing(_ count: Int) -> String {
        let isFact = choices.allSatisfy(\.options.isEmpty)
        return "\(count) " + (count == 1 ? (isFact ? L("informação sua") : L("escolha sua")) : (isFact ? L("informações suas") : L("escolhas suas")))
    }
    /// The words to send. An open place stays in brackets, so nobody mistakes it for an answer.
    var text: String {
        pieces.map { piece in
            switch piece {
            case .text(let text): text
            case .choice(let id, let text, let isOpen): isOpen ? "[\(choices.first { $0.id == id }?.hint ?? text)]" : text
            }
        }.joined()
    }

    init(_ text: String, picks: [String: String] = [:], path: String = "") {
        add(text, picks: picks, path: path)
    }

    private mutating func add(_ text: String, picks: [String: String], path: String) {
        var rest = Substring(text), order = 0
        while let start = rest.firstIndex(of: "["), let end = Self.close(of: start, in: rest) {
            let before = String(rest[..<start])
            if !before.isEmpty { pieces.append(.text(before)) }
            let hint = rest[rest.index(after: start)..<end].trimmingCharacters(in: .whitespaces)
            rest = rest[rest.index(after: end)...]
            guard !hint.isEmpty else { continue }
            let id = path + "\(order)"
            var options = Self.options(hint), lead = ""
            // "[valor da multa: fixo / por minuto]" names its own subject.
            if let first = options.first, let colon = first.firstRange(of: ": ") {
                lead = String(first[..<colon.lowerBound])
                options[0] = String(first[colon.upperBound...])
            }
            if options.isEmpty, hint.contains("[") {
                // "[multa: [a nossa / a deles]]" has one question, and it is the one inside.
                let inner = VetoReplyDraft(hint, picks: picks, path: id + ".")
                order += 1
                pieces += inner.pieces
                choices += inner.choices
                continue
            }
            order += 1
            let sentence = Self.sentence(before: pieces), startsSentence = sentence.isEmpty
            let value = picks[id].flatMap { options.isEmpty || options.contains($0) ? $0 : nil }
            choices.append(Choice(id: id, subject: Self.subject(lead.isEmpty ? sentence : lead, hint: hint, isChoice: !options.isEmpty), options: options, hint: hint, value: value))
            guard let value else {
                pieces.append(.choice(id: id, text: choices[choices.count - 1].subject, isOpen: true))
                continue
            }
            let said = startsSentence ? value.prefix(1).uppercased() + value.dropFirst() : value
            // "confirmo até [data]" asks one more thing, only when it was chosen.
            let inner = VetoReplyDraft(said, picks: picks, path: id + ".")
            if inner.choices.isEmpty { pieces.append(.choice(id: id, text: said, isOpen: false)) } else {
                pieces += inner.pieces.map { if case .text(let text) = $0 { .choice(id: id, text: text, isOpen: false) } else { $0 } }
                choices += inner.choices
            }
        }
        if !rest.isEmpty { pieces.append(.text(String(rest))) }
    }

    private static func close(of start: String.Index, in text: Substring) -> String.Index? {
        var depth = 0
        for index in text[start...].indices {
            if text[index] == "[" { depth += 1 } else if text[index] == "]" { depth -= 1; if depth == 0 { return index } }
        }
        return nil
    }

    /// A date such as 5/1 is not a choice: the bar has spaces around it.
    private static func options(_ hint: String) -> [String] {
        var parts = [""], depth = 0
        for word in hint.components(separatedBy: " ") {
            if word == "/" && depth == 0 { parts.append(""); continue }
            depth += word.count { $0 == "[" } - word.count { $0 == "]" }
            parts[parts.count - 1] += (parts[parts.count - 1].isEmpty ? "" : " ") + word
        }
        let found = parts.filter { !$0.isEmpty }
        return found.count > 1 ? found : []
    }

    /// What was said since the last full stop or line.
    private static func sentence(before pieces: [Piece]) -> String {
        let said = pieces.map { switch $0 { case .text(let text): text; case .choice(_, let text, _): text } }.joined()
        let line = said.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let start = line.matches(of: /[.!?]\s+/).last?.range.upperBound ?? line.startIndex
        return line[start...].trimmingCharacters(in: .whitespaces)
    }

    private static func subject(_ sentence: String, hint: String, isChoice: Bool) -> String {
        var subject = sentence.trimmingCharacters(in: CharacterSet(charactersIn: " :,-–"))
            .replacing(/^(?i:sobre|quanto|em relação)\s+(?i:às|aos|ao|à|as|os|a|o)?\s*(?=\S)/, with: "")
        if "[\(hint)]" == PresentationAnswer.gap { subject = L("Confira: ") + (subject.isEmpty ? L("o número") : subject.split(separator: " ").suffix(5).joined(separator: " ") + " …") }
        else if !isChoice { subject = hint }
        else if subject.isEmpty || subject.count > 70 { subject = nameless }
        return subject.prefix(1).uppercased() + subject.dropFirst()
    }

    /// The fact of the reading that weighs on this choice, so nobody has to go back to find it.
    static func fact(for choice: Choice, in deck: PresentationDeck) -> String {
        theme(for: choice, in: deck).map { $0.line.isEmpty ? $0.terms : $0.line } ?? ""
    }

    /// A question that names no subject borrows the one of the reading.
    static func title(of choice: Choice, in deck: PresentationDeck) -> String {
        choice.subject == nameless ? theme(for: choice, in: deck)?.title ?? nameless : choice.subject
    }
    private static let nameless = L("Sua escolha")

    private static func theme(for choice: Choice, in deck: PresentationDeck) -> PresentationTheme? {
        // The options speak in common words ("preciso", "fica"), so they only help when the question has no subject.
        let words = Set(PresentationSupport.stems(of: choice.subject == nameless || choice.options.isEmpty ? choice.hint : choice.subject))
        guard !words.isEmpty else { return nil }
        let scored = deck.themes.map { theme in (theme, words.intersection(PresentationSupport.stems(of: theme.title + " " + theme.line)).count) }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }
}

extension PresentationAnswer {
    /// "à IA", "a Helena": an assistant is a thing with an article, a person is a name.
    var toWhom: String? { to.split(separator: " ").first.map { $0 == "IA" ? L("à IA") : L("a ", use: "recipient") + $0 } }
    var forWhom: String? { to.split(separator: " ").first.map { $0 == "IA" ? L("para a IA") : L("para ") + $0 } }

    /// Two ways with the same name would look like one button twice: then each says when it fits.
    var wayNames: [String] {
        replies.enumerated().map { index, reply in
            guard replies.count(where: { $0.name == reply.name }) > 1 else { return reply.name }
            return reply.when.isEmpty ? L("Opção \(index + 1)") : reply.when.prefix(1).uppercased() + reply.when.dropFirst()
        }
    }
}

extension PresentationStageModel {
    var replyDraft: VetoReplyDraft? {
        guard let reply, !isWriting else { return nil }
        return VetoReplyDraft(reply.text, picks: decisions, path: "\(chosen):")
    }
    /// There is something to decide before answering: a place to fill, or more than one way to answer.
    var needsDecision: Bool { replyDraft.map { !$0.choices.isEmpty || answer.replies.count > 1 } ?? false }
    var decisionNote: String {
        guard readLayer != .reply, let draft = replyDraft, !draft.choices.isEmpty else { return "" }
        let open = draft.open.count
        return open == 0 ? L("Suas escolhas estão feitas") : draft.missing(open)
    }

    func openDecisions() {
        readLayer = .reply
        isTypingDecision = false
        focusOpenDecision()
    }

    /// `next` goes on to the one after the current, and around to the first. A blank that is alone gets its keys back.
    private func focusOpenDecision(next: Bool = false) {
        guard let draft = replyDraft else { return }
        if let here = draft.choices.firstIndex(where: { $0.id == decisionFocus }), draft.choices[here].value == nil {
            guard next else { return }
            if let after = (draft.choices[(here + 1)...] + draft.choices[..<here]).first(where: { $0.value == nil }) { decisionFocus = after.id }
            decisionAsks += 1
            return
        }
        decisionFocus = draft.open.first?.id ?? draft.choices.last?.id ?? ""
    }

    func decide(_ id: String, _ value: String?, moves: Bool = true) {
        decisions[id] = value
        decisionFocus = id
        if moves { keepDecisions() }
        guard moves, let draft = replyDraft, let here = draft.choices.firstIndex(where: { $0.id == id }) else { return }
        // Down the page first, then what was skipped above.
        if let next = draft.choices[(here + 1)...].first(where: { $0.value == nil }) ?? draft.open.first { decisionFocus = next.id }
    }

    func keepDecisions() { keep { $0.decisions = decisions.isEmpty ? nil : decisions; $0.way = chosen == 0 ? nil : chosen } }

    /// Closing or reading something else in the middle of a blank keeps what was written in it.
    func keepOpenDecisions() { if readLayer == .reply, replyDraft != nil { keepDecisions() } }

    func moveDecision(_ step: Int) {
        guard let choices = replyDraft?.choices, !choices.isEmpty else { return }
        let here = choices.firstIndex { $0.id == decisionFocus } ?? 0
        decisionFocus = choices[min(max(here + step, 0), choices.count - 1)].id
    }

    func finishDecisions() {
        guard let source, let draft = replyDraft else { return }
        guard draft.open.isEmpty else { focusOpenDecision(next: true); return }
        markReplied()
        if let onReplyDecided { onReplyDecided(draft.text, source) } else { take(draft.text, L("Resposta copiada", use: "reply")) }
    }

    func takeDecisionKey(_ event: NSEvent) -> Bool {
        if isTypingDecision {
            guard event.keyCode == 53 else { return false }
            isTypingDecision = false
            return true
        }
        switch event.keyCode {
        case 53, 123: leaveReading()
        case 36, 76:
            guard !usesFocus else { return false }
            finishDecisions()
        case 125: moveDecision(1)
        case 126: moveDecision(-1)
        default:
            guard let digit = Int(event.charactersIgnoringModifiers ?? ""), let choice = replyDraft?.choices.first(where: { $0.id == decisionFocus }),
                  choice.options.indices.contains(digit - 1) else { return false }
            decide(choice.id, choice.options[digit - 1])
        }
        return true
    }
}
