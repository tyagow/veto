import CoreGraphics
import Foundation
import MiniBoxCore
import SwiftUI

// The two moments when a reading has nothing to show: it still works, or it cannot.

extension PresentationStageModel {
    struct AsideNews: Equatable {
        var title: String, line: String, isDone: Bool
        init(title: String, line: String, isDone: Bool) { self.title = title; self.line = line; self.isDone = isDone }
        init(problem: String) { self.init(title: L("Não terminei de ler"), line: problem, isDone: false) }
        init(_ deck: PresentationDeck, origin: String) {
            let line = deck.ask ?? deck.core?.first ?? ""
            self.init(title: deck.headline.isEmpty ? L("A leitura está pronta") : deck.headline, line: line.isEmpty ? origin : line, isDone: true)
        }
    }

    /// What the reader is told while the page is out of sight: the conclusion itself, and not that there is one.
    /// The first page is whole before its list, so the news does not wait for the list.
    var asideNews: AsideNews? {
        guard isAside else { return nil }
        if let readingError { return AsideNews(problem: readingError) }
        // One line that no AI understood is an end too.
        if shortReading { return AsideNews(problem: L("Não consegui interpretar este trecho.")) }
        return isCoreWhole || status == .ready ? AsideNews(coreDeck, origin: readingOrigin) : nil
    }

    /// This very text is on the stage, read or being read by the same side.
    func isReading(_ source: PresentationSource) -> Bool {
        self.source == source && (record?.online ?? false) == isOnline && (status == .thinking || status == .ready)
    }

    /// The photo failed because macOS did not allow it. Trying again does nothing, so the button opens the place that solves it.
    var lacksAccess: Bool { status == .empty && emptyReason == PresentationSource.missing(.screen, canSeeScreen: false) }
    func openAccess() {
        onClose()
        onOpen([URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!])
    }

    /// The other side that can read this text, when the one that was asked did not answer.
    var otherReader: VetoAction {
        VetoAction(isOnline ? L("Ler com as suas IAs") : L("Ler com o Claude")) { self.retry(online: !self.isOnline) }
    }
}

extension VetoReadingScript {
    /// The first sentences of a text that say an amount, a date or a time, each one once and without its marks.
    static func sentences(_ lines: [String], limit: Int) -> [String] {
        var known: Set<String> = [], found: [String] = []
        for line in lines.prefix(240).compactMap(VetoProof.shown) {
            line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, stop in
                let sentence = (sentence ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " \t#-*•"))
                let values = VetoReadingScript([sentence], columns: .max).facts.map(\.value)
                if values.contains(where: { !known.contains($0) }) { found.append(sentence) }
                known.formUnion(values)
                stop = found.count == limit
            }
            if found.count == limit { break }
        }
        return found
    }
}

/// No AI answered. The page says why in one line and still gives what the text itself has: its first subjects, or the
/// sentences with its amounts and dates, found by rule on this Mac.
struct VetoTrouble: View {
    let model: PresentationStageModel
    let reason: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    /// The large page has the subjects of the text under it. The small one has only this.
    private var found: [String] {
        guard model.status != .empty, model.compactReading || model.deck.themes.isEmpty, let lines = model.source?.lines else { return [] }
        return VetoReadingScript.sentences(lines, limit: 4)
    }

    var body: some View {
        let palette = VetoTrace.palette(scheme), parts = PresentationDeck.opening(reason), found = found
        VStack(alignment: .leading, spacing: 28 * metrics.text) {
            VStack(alignment: .leading, spacing: 8 * metrics.text) {
                VetoText(parts.lead, role: parts.lead.count <= 70 ? .phrase : .title, id: "trouble").fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !parts.rest.isEmpty {
                    VetoText(parts.rest, role: .body, id: "trouble.rest").foregroundStyle(palette.quiet.color).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    VetoText(L("Enquanto isso, o que o texto diz"), role: .caption, id: "trouble.facts", weight: .semibold)
                        .foregroundStyle(palette.quiet.color).padding(.bottom, 12)
                    ForEach(Array(found.enumerated()), id: \.offset) { index, sentence in
                        VetoText(Text(VetoCoreView.marked(sentence)), role: .item, id: "trouble.\(index)", weight: .regular, source: sentence)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12 * metrics.text)
                            .overlay(alignment: .top) { palette.rule.color.frame(height: 1).accessibilityHidden(true) }
                    }
                }
            }
        }
    }
}
