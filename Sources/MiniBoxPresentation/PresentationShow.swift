import CoreGraphics
import MiniBoxCore
import SwiftUI

// The presentation that plays by itself: the conclusion, up to three ideas, and the whole page at the end. The reader
// touches nothing.

/// One idea on screen: a short name, the sentence that says it, and the value that the sentence states.
struct PresentationIdea: Equatable {
    /// The subject that opens from it, and the item of it when the text has only one subject.
    var subject: Int
    var item: Int?
    var name: String
    var text: String
    var value = ""
    /// What its drawing shows. Its number is the subject's, or one of its own for an item.
    var theme: PresentationTheme

    static let most = 3

    static func list(from deck: PresentationDeck) -> [PresentationIdea] {
        if deck.themes.count == 1, let only = deck.themes.first, only.items.count >= 2 {
            return only.items.prefix(most).enumerated().map { index, item in
                var part = only
                part.id = 1_000 + index
                part.title = item.label.isEmpty ? only.title : item.label
                part.items = item.value.isEmpty && only.nature != .imagem ? [] : [item]
                part.nature = only.nature == .imagem ? .imagem : item.value.isEmpty ? .conceito : .numeros
                part.rows = []
                return PresentationIdea(subject: only.id, item: index, name: part.title, text: item.said, value: item.value, theme: part)
            }
        }
        return deck.themes.prefix(most).map { theme in
            let text = sentence(of: theme, besides: deck.essence)
            return PresentationIdea(subject: theme.id, name: theme.title, text: text, value: value(of: theme, in: text), theme: theme)
        }
    }

    /// What has to be done is the request itself. Any other subject is its own sentence. Never the conclusion again.
    private static func sentence(of theme: PresentationTheme, besides conclusion: String) -> String {
        let said = theme.items.filter { !$0.sentence.isEmpty }.map(\.said)
        let order = theme.nature == .tarefa ? said + [theme.line] : [theme.line] + said
        func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        return (order + [theme.action]).first { !$0.isEmpty && !same($0, conclusion) && !same($0, theme.title) } ?? (theme.line.isEmpty ? theme.title : theme.line)
    }

    /// Only a value that cannot be read wrong: the sentence states it, or it is the largest one and says whose it is.
    private static func value(of theme: PresentationTheme, in text: String) -> String {
        if theme.nature == .comparacao, theme.isComparable, let top = theme.largest { return "\(theme.items[top].label) \(theme.items[top].value)" }
        if theme.nature == .tarefa, let due = theme.items.first(where: { $0.said == text })?.value, !due.isEmpty { return due }
        let mark = PresentationTheme.mark(in: text, among: theme.items.map(\.value))
        if !mark.isEmpty, mark.count <= 22 { return mark }
        if theme.nature == .decisao, theme.items.count > 1 { return L("\(theme.items.count) opções") }
        // With its own name beside it a value says the same here as in the source.
        guard let last = theme.items.last(where: { !$0.value.isEmpty && !$0.label.isEmpty }), last.label.count + last.value.count <= 26 else { return "" }
        return "\(last.label) \(last.value)"
    }
}

/// Where the presentation that plays by itself is now.
struct PresentationShow: Equatable {
    enum Place: Equatable { case band, big, slot }

    var form: PresentationPreferences.Form
    var ideas: [PresentationIdea] = []
    /// 0 is the conclusion alone, then one for each idea, and one more for the whole page.
    var step = 0
    /// False while the voice says the idea: then only the drawing is there.
    var hasWords = true
    /// The ideas are in windows of their own: here is only the conclusion, with all the room.
    var isAlone = false

    var isWhole: Bool { step > ideas.count || form == .still }
    /// The idea the light is on.
    var current: Int? { !isWhole && step > 0 ? step - 1 : nil }

    func place(of index: Int) -> Place {
        guard !isWhole, form == .builds || form == .voice else { return .band }
        return index < step - 1 ? .slot : .big
    }

    /// How visible an idea is. What was read gets quieter and never leaves.
    func light(of index: Int, isStrong: Bool) -> CGFloat {
        if isWhole || index == current { return 1 }
        if form == .farol { return index < step - 1 ? (isStrong ? 0.8 : 0.66) : (isStrong ? 0.5 : 0.3) }
        return index < step - 1 ? 1 : 0
    }

    func isLit(_ index: Int) -> Bool { isWhole || index < step }

    // MARK: Pace

    /// Seconds to read a text without hurry: 12 characters a second, and one second to find it.
    static func pace(_ text: String) -> Double { max(3, Double(text.count) / 12 + 1) }
    /// Time to look at the drawing, and for the move to the next idea.
    static let rest = 2.0, move = 0.85
}

// MARK: - Places

extension PresentationShow {
    struct Frames {
        var conclusion: PresentationLetters.Paragraph
        var conclusionAt: CGPoint
        /// Everything under the conclusion, or beside it on a very wide display.
        var area: CGRect
        var bands: [CGRect]
        var big: CGRect
        var slots: [CGRect]

        func rect(_ index: Int, _ place: Place) -> CGRect {
            switch place { case .band: bands[index]; case .big: big; case .slot: slots[index] }
        }
    }

    /// Nothing here depends on the step, so going on moves no word.
    @MainActor
    func frames(_ conclusion: String, mark: String = "", note: String = "", _ layout: PresentationLayout, _ letters: PresentationLetters) -> Frames {
        let body = layout.body, u = layout.u, isTall = layout.size.height > layout.size.width
        let box = layout.isWide ? CGSize(width: body.width * 0.27, height: body.height * 0.8)
            : CGSize(width: body.width, height: body.height * (isTall ? 0.17 : 0.23))
        if isAlone {
            let room = CGSize(width: body.width, height: max(40 * u, body.height - layout.label * 2.2))
            let words = letters.paragraph(conclusion, mark: mark, size: 84 * u * layout.large, least: 20, weight: .heavy, box: room, leading: 1.07)
            return Frames(conclusion: words, conclusionAt: body.origin, area: body, bands: [body], big: body, slots: [body])
        }
        let words = letters.paragraph(conclusion, mark: mark, size: (layout.isWide ? 78 : 74) * u * layout.large, least: 22, weight: .heavy, box: box, leading: 1.07)
        let under = note.isEmpty ? 0 : Self.note(note, layout, letters).height + 14 * u
        let top = body.minY + words.height + under + 30 * u * layout.spacing
        let area = layout.isWide ? CGRect(x: body.minX + body.width * 0.3, y: body.minY, width: body.width * 0.7, height: body.height)
            : CGRect(x: body.minX, y: top, width: body.width, height: max(160 * u, body.maxY - top))
        let count = max(1, ideas.count), gap = 18 * u * layout.spacing
        let high = min((area.height - gap * CGFloat(count - 1)) / CGFloat(count), area.width * (isTall ? 0.72 : 0.42))
        let bands = (0..<count).map { CGRect(x: area.minX, y: area.minY + CGFloat($0) * (high + gap), width: area.width, height: high) }
        let low = min(area.height * 0.34, 158 * u * layout.large), wide = (area.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let slots = (0..<count).map { CGRect(x: area.minX + CGFloat($0) * (wide + gap), y: area.maxY - low, width: wide, height: low) }
        return Frames(conclusion: words, conclusionAt: body.origin, area: area, bands: bands,
                      big: CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - low - gap), slots: slots)
    }

    @MainActor
    static func note(_ text: String, _ layout: PresentationLayout, _ letters: PresentationLetters) -> PresentationLetters.Paragraph {
        letters.paragraph(text, size: layout.label * 0.86, least: 14, weight: .medium, box: CGSize(width: layout.isWide ? layout.body.width * 0.27 : layout.body.width, height: layout.label * 3))
    }

    /// Words on the left, drawing on the right; on a window that is not wide, one over the other.
    static func parts(_ size: CGSize, _ place: Place, _ hasWords: Bool, _ layout: PresentationLayout) -> (words: CGRect, art: CGRect) {
        let pad = (place == .big ? 44 : place == .band ? 30 : 24) * layout.u, inside = CGRect(origin: .zero, size: size).insetBy(dx: pad, dy: pad * 0.72)
        guard place != .slot else { return (inside, inside) }
        // A drawing much taller than wide would lie on the floor of its window.
        func art(_ rect: CGRect) -> CGRect { rect.insetBy(dx: 0, dy: max(0, rect.height - rect.width * 0.72) / 2) }
        guard hasWords else { return (.zero, art(inside)) }
        if size.width > size.height * 1.7 {
            let wide = inside.width * (place == .big ? 0.52 : 0.46), space = 34 * layout.u
            return (CGRect(x: inside.minX, y: inside.minY, width: inside.width - wide - space, height: inside.height),
                    art(CGRect(x: inside.maxX - wide, y: inside.minY, width: wide, height: inside.height)))
        }
        let words = inside.height * 0.42
        return (CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: words),
                art(CGRect(x: inside.minX, y: inside.minY + words + 14 * layout.u, width: inside.width, height: inside.height - words - 14 * layout.u)))
    }

    struct Words { var name, text: PresentationLetters.Paragraph; var nameAt, textAt: CGPoint }

    /// All ideas in one size, so none of them shouts.
    @MainActor
    func words(_ index: Int, _ place: Place, in size: CGSize, _ layout: PresentationLayout, _ letters: PresentationLetters) -> Words {
        let box = Self.parts(size, place, true, layout).words, u = layout.u
        let nameSize = min(layout.label * (place == .big ? 1.15 : 1), size.height * 0.17), gap = 6 * u
        let names = letters.paragraphs(ideas.map(\.name), size: nameSize, least: 13, weight: .semibold,
                                       box: CGSize(width: box.width, height: place == .slot ? box.height * 0.5 : nameSize * 2.4))
        let nameHigh = names.map(\.height).max() ?? 0, room = CGSize(width: box.width, height: max(10, box.height - nameHigh - gap))
        let said = place == .slot ? ideas.map(\.value) : ideas.map(\.text)
        let texts = letters.paragraphs(said, size: (place == .big ? 64 : 46) * u * layout.large, least: 14, weight: .bold, box: room, leading: 1.14, balanced: true)
        let name = names[index], text = texts[index], high = name.height + gap + (said[index].isEmpty ? -gap : text.height)
        let top = box.minY + max(0, (box.height - high) / 2)
        return Words(name: name, text: text, nameAt: CGPoint(x: box.minX, y: top), textAt: CGPoint(x: box.minX, y: top + name.height + gap))
    }
}
