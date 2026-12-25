import AppKit
import MiniBoxCore
import Observation
import SwiftUI

/// How the full-screen presentation looks, and which templates the reader likes. Every choice is kept and changes the
/// screen at once.
@MainActor
@Observable
package final class PresentationPreferences {
    package enum Spacing: String, CaseIterable { case tight, normal, wide, widest
        package var title: String { switch self { case .tight: L("Junto"); case .normal: L("Normal"); case .wide: L("Amplo"); case .widest: L("Máximo") } }
        var factor: CGFloat { switch self { case .tight: 0.8; case .normal: 1; case .wide: 1.25; case .widest: 1.5 } }
    }

    package enum Face: String, CaseIterable { case system, rounded, serif
        package var title: String { switch self { case .system: L("Padrão"); case .rounded: L("Redonda"); case .serif: L("Serifada") } }
        var design: Font.Design { switch self { case .system: .default; case .rounded: .rounded; case .serif: .serif } }
    }

    package enum Colors: String, CaseIterable { case vivid, calm, dark, contrast
        package var title: String { switch self { case .vivid: L("Vivas"); case .calm: L("Calmas"); case .dark: L("Escuras"); case .contrast: L("Alto contraste") } }
        var palette: MiniBoxTheme.PresentationPalette {
            switch self { case .vivid: .vivid; case .calm: .calm; case .dark: .darkRoom; case .contrast: .contrast }
        }
    }

    /// Text stays still in all of them. This is about the drawings.
    package enum Motion: String, CaseIterable { case full, soft, still
        package var title: String { switch self { case .full: L("Cheio"); case .soft: L("Suave"); case .still: L("Nenhum", use: "motion") } }
    }

    /// How the subjects come. The first four play by themselves; in the last one the reader goes from window to window.
    package enum Form: String, CaseIterable { case folha, farol, builds, voice, still, windows
        package var title: String {
            switch self { case .folha: L("Resumo"); case .farol: L("Farol"); case .builds: L("Monta sozinho"); case .voice: L("Voz e desenho"); case .still: L("Página parada"); case .windows: L("Janelas") }
        }
        package var summary: String {
            switch self {
            case .folha: L("O essencial primeiro. O original, só quando você pede.")
            case .farol: L("Tudo na tela. A luz passa de uma ideia para outra.")
            case .builds: L("Uma ideia por vez, grande. Cada uma deixa o número embaixo.")
            case .voice: L("Você ouve a ideia e olha só o desenho. No fim, tudo escrito.")
            case .still: L("Tudo na tela, e nada se mexe.")
            case .windows: L("Você abre cada assunto, uma frase por vez.")
            }
        }
        var symbol: String {
            switch self { case .folha: "doc.text"; case .farol: "light.max"; case .builds: "square.stack.3d.up"; case .voice: "speaker.wave.2"; case .still: "doc.plaintext"; case .windows: "rectangle.grid.2x2" }
        }
    }

    package static let textRange: ClosedRange<Double> = 0.8...2
    package static let textStep = 0.1
    package private(set) var customStyles: [ReadingStyle] {
        didSet { defaults.set(try? JSONEncoder().encode(customStyles), forKey: Self.prefix + "styles") }
    }
    package var readingStyles: [ReadingStyle] { ReadingStyle.builtins + customStyles }
    package var defaultStyle: ReadingStyle {
        didSet { defaults.set(defaultStyle.id, forKey: Self.prefix + "style") }
    }

    package func saveStyle(_ style: ReadingStyle, replacing oldID: String?) {
        if let index = customStyles.firstIndex(where: { $0.id == oldID }) {
            customStyles[index] = style
            if defaultStyle.id == oldID { defaultStyle = style }
        } else {
            customStyles.append(style)
        }
    }

    package func removeStyle(_ style: ReadingStyle) {
        if defaultStyle == style { defaultStyle = .standard }
        customStyles.removeAll { $0.id == style.id }
    }

    private static let prefix = "minibox.prism.presentation."

    package var form: Form { didSet { defaults.set(form.rawValue, forKey: Self.prefix + "form") } }
    package var place: Place { didSet { defaults.set(place.rawValue, forKey: Self.prefix + "place") } }
    /// Where the reader left the window and the column, as a part of the display.
    var windowShare: CGRect? { didSet { defaults.set(windowShare.map(NSStringFromRect), forKey: Self.prefix + "windowShare") } }
    /// The reading and its small summary, where the reader left each of them. Nothing means the whole display and its middle.
    var readingPlace: VetoPlace { VetoPlace("read", defaults: defaults) }
    var summaryPlace: VetoPlace { VetoPlace("summary", defaults: defaults) }
    var sideShare: Double? { didSet { defaults.set(sideShare, forKey: Self.prefix + "sideShare") } }
    var sideIsLeft: Bool { didSet { defaults.set(sideIsLeft, forKey: Self.prefix + "sideIsLeft") } }
    package var text: Double { didSet { defaults.set(text, forKey: Self.prefix + "text") } }
    package var spacing: Spacing { didSet { defaults.set(spacing.rawValue, forKey: Self.prefix + "spacing") } }
    package var face: Face { didSet { defaults.set(face.rawValue, forKey: Self.prefix + "face") } }
    package var colors: Colors { didSet { defaults.set(colors.rawValue, forKey: Self.prefix + "colors") } }
    package var motion: Motion { didSet { defaults.set(motion.rawValue, forKey: VetoMotion.key) } }
    /// The suggested reply waits in the message box when the reading closes.
    package var leavesReply: Bool { didSet { defaults.set(leavesReply, forKey: Self.prefix + "leavesReply") } }
    package var reviewsReadings: Bool { didSet { defaults.set(reviewsReadings, forKey: Self.prefix + "reviewsReadings") } }
    /// Which Claude answers ⌥⇧O.
    package var onlineLevel: PresentationOnline.Level { didSet { defaults.set(onlineLevel.rawValue, forKey: Self.prefix + "onlineLevel") } }
    package var readsAloud: Bool { didSet { defaults.set(readsAloud, forKey: Self.prefix + "readsAloud") } }
    package var advances: Bool { didSet { defaults.set(advances, forKey: Self.prefix + "advances") } }
    package var opensByResting: Bool { didSet { defaults.set(opensByResting, forKey: Self.prefix + "opensByResting") } }
    /// The library: the templates the reader wants in each category.
    private(set) var library: [PresentationNature: Set<PresentationTemplate>] {
        didSet {
            let plain = Dictionary(uniqueKeysWithValues: library.map { ($0.key.rawValue, $0.value.map(\.rawValue).sorted()) })
            defaults.set(plain, forKey: Self.prefix + "library")
            defaults.set(PresentationTemplate.allCases.map(\.rawValue), forKey: Self.prefix + "libraryKnown")
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let styles = defaults.data(forKey: Self.prefix + "styles").flatMap { try? JSONDecoder().decode([ReadingStyle].self, from: $0) } ?? []
        customStyles = styles
        let id = defaults.string(forKey: Self.prefix + "style")
        leavesReply = defaults.object(forKey: Self.prefix + "leavesReply") as? Bool ?? true
        reviewsReadings = defaults.object(forKey: Self.prefix + "reviewsReadings") as? Bool ?? true
        onlineLevel = defaults.string(forKey: Self.prefix + "onlineLevel").flatMap(PresentationOnline.Level.init) ?? .best
        defaultStyle = (ReadingStyle.builtins + styles).first { $0.id == id } ?? .standard
        form = defaults.string(forKey: Self.prefix + "form").flatMap(Form.init) ?? .folha
        place = defaults.string(forKey: Self.prefix + "place").flatMap(Place.init) ?? .full
        windowShare = defaults.string(forKey: Self.prefix + "windowShare").map(NSRectFromString).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        sideShare = defaults.object(forKey: Self.prefix + "sideShare") as? Double
        sideIsLeft = defaults.bool(forKey: Self.prefix + "sideIsLeft")
        let size = defaults.double(forKey: Self.prefix + "text")
        text = Self.textRange.contains(size) ? size : 1
        spacing = defaults.string(forKey: Self.prefix + "spacing").flatMap(Spacing.init) ?? .normal
        face = defaults.string(forKey: Self.prefix + "face").flatMap(Face.init) ?? .system
        colors = defaults.string(forKey: Self.prefix + "colors").flatMap(Colors.init) ?? .vivid
        motion = defaults.string(forKey: VetoMotion.key).flatMap(Motion.init) ?? .soft
        readsAloud = defaults.bool(forKey: Self.prefix + "readsAloud")
        advances = defaults.bool(forKey: Self.prefix + "advances")
        opensByResting = defaults.bool(forKey: Self.prefix + "opensByResting")
        let kept = defaults.dictionary(forKey: Self.prefix + "library") as? [String: [String]] ?? [:]
        // A template that is newer than the saved choice was never refused, so it starts in use.
        let known = defaults.stringArray(forKey: Self.prefix + "libraryKnown") ?? ["sentence", "worlds", "wheel", "machine"]
        let new = Set(PresentationTemplate.allCases.filter { !known.contains($0.rawValue) })
        library = Self.everything.merging(
            kept.compactMap { key, values in
                PresentationNature(rawValue: key).map { nature in
                    (nature, Set(values.compactMap(PresentationTemplate.init)).union(new).filter { $0.categories.contains(nature) })
                }
            }.filter { !$0.1.isEmpty }, uniquingKeysWith: { $1 })
    }

    /// The Veto and the Apresentação app keep the same choices: a change made in one is here the next time the other opens.
    package func reload() {
        let now = PresentationPreferences(defaults: defaults)
        if customStyles != now.customStyles { customStyles = now.customStyles }
        if defaultStyle != now.defaultStyle { defaultStyle = now.defaultStyle }
        if onlineLevel != now.onlineLevel { onlineLevel = now.onlineLevel }
        if form != now.form { form = now.form }
        if place != now.place { place = now.place }
        if windowShare != now.windowShare { windowShare = now.windowShare }
        if sideShare != now.sideShare { sideShare = now.sideShare }
        if sideIsLeft != now.sideIsLeft { sideIsLeft = now.sideIsLeft }
        if text != now.text { text = now.text }
        if spacing != now.spacing { spacing = now.spacing }
        if face != now.face { face = now.face }
        if colors != now.colors { colors = now.colors }
        if motion != now.motion { motion = now.motion }
        if readsAloud != now.readsAloud { readsAloud = now.readsAloud }
        if advances != now.advances { advances = now.advances }
        if opensByResting != now.opensByResting { opensByResting = now.opensByResting }
        if library != now.library { library = now.library }
    }

    package func adoptSheetOnce() {
        let key = "minibox.veto.folha-ok"
        guard defaults.object(forKey: key) == nil else { return }
        form = .folha
        defaults.set(true, forKey: key)
    }

    package var isDefault: Bool {
        defaultStyle == .standard && form == .folha && place == .full && text == 1 && spacing == .normal && face == .system && colors == .vivid && motion == .soft && !readsAloud && !advances && !opensByResting
    }

    package func stepText(_ steps: Int) {
        let next = ((text + Double(steps) * Self.textStep) * 10).rounded() / 10
        text = min(max(next, Self.textRange.lowerBound), Self.textRange.upperBound)
    }

    package func reset() {
        defaultStyle = .standard
        form = .folha; place = .full; text = 1; spacing = .normal; face = .system; colors = .vivid; motion = .soft
        readsAloud = false; advances = false; opensByResting = false
    }

    // MARK: Library

    static var everything: [PresentationNature: Set<PresentationTemplate>] {
        Dictionary(uniqueKeysWithValues: PresentationNature.allCases.map { nature in
            (nature, Set(PresentationTemplate.allCases.filter { $0.categories.contains(nature) }))
        })
    }

    /// The categories a library card talks about: all of its own, or only the one picked above the cards.
    static func scope(_ template: PresentationTemplate, in category: PresentationNature?) -> [PresentationNature] {
        template.categories.filter { category == nil || $0 == category }
    }

    func uses(_ template: PresentationTemplate, in category: PresentationNature?) -> Bool {
        let scope = Self.scope(template, in: category)
        return !scope.isEmpty && scope.allSatisfy { library[$0]?.contains(template) == true }
    }

    /// A category is never left empty: its last template stays.
    func canRemove(_ template: PresentationTemplate, in category: PresentationNature?) -> Bool {
        Self.scope(template, in: category).contains { (library[$0]?.count ?? 0) > 1 }
    }

    func toggle(_ template: PresentationTemplate, in category: PresentationNature?) {
        let removes = uses(template, in: category)
        var next = library
        for nature in Self.scope(template, in: category) {
            if !removes { next[nature, default: []].insert(template) } else if next[nature, default: []].count > 1 { next[nature]?.remove(template) }
        }
        library = next
    }

    /// The reader's templates for a category. The one made for it comes first, the sentence last.
    func templates(for nature: PresentationNature) -> [PresentationTemplate] {
        let chosen = library[nature] ?? []
        return PresentationTemplate.allCases.filter { chosen.contains($0) && $0 != .sentence } + (chosen.contains(.sentence) ? [.sentence] : [])
    }

    /// The reading size of the whole Veto multiplies the choice made here, so both keep their meaning.
    package func style(global: CGFloat, reduceMotion: Bool = false) -> PresentationStyle {
        PresentationStyle(text: min(2.6, max(0.8, CGFloat(text) * max(1, global))), spacing: spacing.factor,
                          design: face.design, palette: colors.palette, motion: reduceMotion ? .still : motion, least: place == .full ? 0 : 0.6)
    }
}

/// What every view of the presentation draws with.
package struct PresentationStyle: Equatable {
    package var text: CGFloat = 1
    var spacing: CGFloat = 1
    var design: Font.Design = .default
    package var palette: MiniBoxTheme.PresentationPalette = .vivid
    package var motion: PresentationPreferences.Motion = .full
    /// The smallest design point. A window smaller than the display shows less, never letters too small to read.
    var least: CGFloat = 0
    /// The free border around the page, in design points.
    var border: CGFloat = 56
    /// Where the tools are: at the bottom of this page, in a window of their own, or this is that window.
    var tools = Tools.inside
    enum Tools { case inside, elsewhere, alone }

    /// Large letters are already large: they grow less than the small ones.
    package var large: CGFloat { pow(text, 0.62) }
    /// The controls grow with the text, but never push the presentation off the screen.
    package var control: CGFloat { min(1.35, max(1, text)) }
}

// MARK: - Letters

/// Measures text and breaks it into lines once. What is drawn is exactly what was measured, so a word has one place from
/// the moment it appears to the moment it leaves.
@MainActor
struct PresentationLetters {
    var design: Font.Design = .default

    struct Paragraph {
        struct Word { var text: String; var x: CGFloat; var line: Int; var width: CGFloat }
        struct Mark { var line: Int; var x: CGFloat; var width: CGFloat }
        var words: [Word] = []
        var marks: [Mark] = []
        var widths: [CGFloat] = []
        var size: CGFloat = 0
        var weight = NSFont.Weight.bold
        var lineHeight: CGFloat = 0
        /// False when it did not fit even at the smallest size.
        var fits = true
        var height: CGFloat { CGFloat(widths.count) * lineHeight }
        var width: CGFloat { widths.max() ?? 0 }
    }

    private struct Key: Hashable {
        var text: [String], mark: String, sizes: [CGFloat], box: CGSize, weight: CGFloat, leading: CGFloat, design: Font.Design
    }
    private static var paragraphs: [Key: [Paragraph]] = [:]
    private static var fonts: [String: NSFont] = [:]
    private static var lengths: [String: CGFloat] = [:]

    static func tracking(_ size: CGFloat) -> CGFloat { -0.022 * size * min(1, size / 40) }

    func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let key = "\(size)|\(weight.rawValue)|\(design)"
        if let known = Self.fonts[key] { return known }
        if Self.fonts.count > 600 { Self.fonts = [:] }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let system: NSFontDescriptor.SystemDesign = switch design { case .rounded: .rounded; case .serif: .serif; default: .default }
        let made = base.fontDescriptor.withDesign(system).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        Self.fonts[key] = made
        return made
    }

    func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        let key = "\(text)|\(size)|\(weight.rawValue)|\(design)"
        if let known = Self.lengths[key] { return known }
        if Self.lengths.count > 6_000 { Self.lengths = [:] }
        let width = (text as NSString).size(withAttributes: [.font: font(size, weight), .kern: Self.tracking(size)]).width
        Self.lengths[key] = width
        return width
    }

    /// One size for all the texts of a slot: the largest, from `size` down to `least`, at which each of them fits the box.
    func paragraphs(_ texts: [String], marks: [String] = [], size: CGFloat, least: CGFloat, weight: NSFont.Weight, box: CGSize,
                    leading: CGFloat = 1.08, balanced: Bool = false) -> [Paragraph] {
        let key = Key(text: texts + (balanced ? ["balanced"] : []), mark: marks.joined(separator: "|"), sizes: [size, least], box: box,
                      weight: weight.rawValue, leading: leading, design: design)
        if let known = Self.paragraphs[key] { return known }
        if Self.paragraphs.count > 800 { Self.paragraphs = [:] }
        var current = size, made: [Paragraph] = []
        while true {
            made = texts.map { lines($0, size: current, weight: weight, width: box.width, leading: leading) }
            let fits = made.allSatisfy { $0.fits && $0.height <= box.height + 0.5 }
            if fits || current <= least {
                if !fits { for index in made.indices { made[index].fits = false } }
                break
            }
            current = max(least, (current * 0.95).rounded(.down) < current ? (current * 0.95).rounded(.down) : current - 1)
        }
        for index in texts.indices {
            if balanced, made[index].widths.count > 1 {
                var low = made[index].width / CGFloat(made[index].widths.count), high = made[index].width
                for _ in 0..<12 {
                    let middle = (low + high) / 2
                    let tried = lines(texts[index], size: current, weight: weight, width: middle, leading: leading)
                    if tried.fits, tried.widths.count == made[index].widths.count { high = middle } else { low = middle }
                }
                let fits = made[index].fits
                made[index] = lines(texts[index], size: current, weight: weight, width: high, leading: leading)
                made[index].fits = fits
            }
            if marks.indices.contains(index) { mark(marks[index], in: &made[index]) }
        }
        Self.paragraphs[key] = made
        return made
    }

    func paragraph(_ text: String, mark: String = "", size: CGFloat, least: CGFloat = 13, weight: NSFont.Weight = .semibold, box: CGSize,
                   leading: CGFloat = 1.12, balanced: Bool = false) -> Paragraph {
        paragraphs([text], marks: [mark], size: size, least: min(least, size), weight: weight, box: box, leading: leading, balanced: balanced)[0]
    }

    private func lines(_ text: String, size: CGFloat, weight: NSFont.Weight, width: CGFloat, leading: CGFloat) -> Paragraph {
        var paragraph = Paragraph(size: size, weight: weight, lineHeight: size * leading)
        let space = self.width("a a", size, weight) - 2 * self.width("a", size, weight)
        var x: CGFloat = 0, line = 0
        // A value keeps its unit beside it.
        let joined = text.replacingOccurrences(of: "R$ ", with: "R$\u{00A0}")
        for word in joined.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let wide = self.width(String(word), size, weight)
            if wide > width + 0.5 { paragraph.fits = false }
            if x > 0, x + space + wide > width + 0.5 { line += 1; x = 0 }
            if x > 0 { x += space }
            paragraph.words.append(.init(text: String(word), x: x, line: line, width: wide))
            x += wide
            if paragraph.widths.count <= line { paragraph.widths.append(x) } else { paragraph.widths[line] = x }
        }
        return paragraph
    }

    /// Where the underline goes: only under the marked letters, not under the stop that follows them.
    private func mark(_ mark: String, in paragraph: inout Paragraph) {
        let wanted = mark.replacingOccurrences(of: "R$ ", with: "R$\u{00A0}").split(separator: " ").map(String.init)
        guard !wanted.isEmpty, paragraph.words.count >= wanted.count else { return }
        for start in 0...(paragraph.words.count - wanted.count) {
            let found = wanted.indices.allSatisfy { index in
                let word = paragraph.words[start + index].text.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()"))
                return word.compare(wanted[index].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()")), options: .caseInsensitive) == .orderedSame
            }
            guard found else { continue }
            for index in wanted.indices {
                let word = paragraph.words[start + index]
                let end = index == wanted.count - 1
                    ? width(String(word.text.reversed().drop { ".,;:!?)".contains($0) }.reversed()), paragraph.size, paragraph.weight) : word.width
                if let last = paragraph.marks.last, last.line == word.line {
                    paragraph.marks[paragraph.marks.count - 1].width = word.x + end - last.x
                } else {
                    paragraph.marks.append(.init(line: word.line, x: word.x, width: end))
                }
            }
            return
        }
    }
}

extension EnvironmentValues {
    @Entry var presentationStyle = PresentationStyle()
}
