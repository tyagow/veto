import AppKit
import MiniBoxCore
import Observation

/// What the reader is on. It stays on the last line after the pointer leaves, so the original can be read in peace.
@MainActor @Observable
final class VetoProofFocus {
    enum Target: Equatable { case topic(Int), unused(Int) }

    var target: Target?
    /// The passage of the original under the pointer.
    var line: Int?
    /// The line the arrows are on. Nil as soon as the pointer chooses.
    private(set) var cursor: Int?
    /// The original is on the page, beside the list or under it.
    var hasPlace = false
    @ObservationIgnored private var pointer = CGPoint.zero
    @ObservationIgnored private var kept: (source: PresentationSource, themes: [PresentationTheme], proof: VetoProof)?

    func reset() {
        if target != nil { target = nil }
        if line != nil { line = nil }
        if cursor != nil { cursor = nil }
        kept = nil
    }

    func move(to index: Int) {
        pointer = NSEvent.mouseLocation
        cursor = index
        target = .topic(index)
    }

    /// A subject that opens takes the arrows along, so they never point at another line than the lit one.
    func follow(_ index: Int) {
        if cursor != nil { cursor = index }
        target = .topic(index)
    }

    /// The arrows can bring another line under a pointer that did not move. That is not a choice.
    func point(at index: Int) {
        if cursor != nil, NSEvent.mouseLocation == pointer { return }
        cursor = nil
        if target != .topic(index) { target = .topic(index) }
    }

    func proof(_ source: PresentationSource, _ themes: [PresentationTheme]) -> VetoProof {
        if let kept, kept.source.lines == source.lines {
            if kept.themes == themes { return kept.proof }
            var proof = kept.proof
            proof.read(themes, in: source)
            self.kept = (source, themes, proof)
            return proof
        }
        let proof = VetoProof(source, themes)
        kept = (source, themes, proof)
        return proof
    }
}

extension PresentationStageModel {
    var proof: VetoProof? { source.map { proofFocus.proof($0, deck.themes) } }

    /// The proof of what is on screen: the open point, the open subject, or the line under the pointer.
    var proofEvidence: VetoProof.Evidence? {
        guard let proof else { return nil }
        if let turn = askedProof {
            let lines = turn.answer.lines.isEmpty ? turn.isRunning ? turn.nearest : [] : turn.answer.lines
            if turn.answer.outcome != .unproven, !turn.answer.text.isEmpty, !turn.answer.lines.isEmpty { return proof.evidence(for: [turn.answer.text], lines: lines) }
            // Nothing is marked. The text only goes to the place nearest to the question.
            var near = VetoProof.Evidence()
            near.best = lines.min()
            return turn.isRunning && near.best == nil ? nil : near
        }
        if let point = currentPoint, let topic = currentTopic {
            return proof.evidence(for: [point.label, point.value, point.sentence, point.context, point.note], lines: point.line > 0 ? [point.line] : topic.lines)
        }
        let index: Int? = if let readSelection { readSelection } else if case .topic(let index) = proofFocus.target { index } else { nil }
        guard let index else { return nil }
        // The suggestion of the Veto is a line of the list, and it is not in the text.
        return proof.themes.indices.contains(index) ? proof.themes[index] : .init()
    }

    /// The original is in sight now. The summary and the reply have no place for it.
    var showsProof: Bool { proofFocus.hasPlace && !compactReading && readLayer == .proof }

    /// The question whose answer is open. While it is, the original belongs to it.
    var askedProof: VetoTurn? {
        guard asking.isOpen, let turn = asking.turns.first(where: { $0.id == asking.shown }) else { return nil }
        if case .failed = turn.state { return nil }
        return turn
    }

    /// A line of the list is lit when the original beside it shows its words, or when the passage under the pointer is one of its own.
    func isLit(_ index: Int) -> Bool {
        guard showsProof else { return false }
        if let line = proofFocus.line { return proof?.readers(of: line).contains(index) == true }
        guard askedProof == nil else { return false }
        return proofFocus.target == .topic(index)
    }

    func moveProof(by step: Int) -> Bool {
        guard showsProof, readSelection == nil, readingCount > 0 else { return false }
        let now: Int? = if case .topic(let index) = proofFocus.target { index } else { nil }
        proofFocus.move(to: ((now ?? (step > 0 ? -1 : 0)) + step + readingCount) % readingCount)
        return true
    }

    /// The arrow goes into the line it is on, as the sign at its end shows.
    func openProofLine() -> Bool {
        guard showsProof, readSelection == nil, let index = proofFocus.cursor else { return false }
        markReading(index)
        return true
    }
}
