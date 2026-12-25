import AppKit
import MiniBoxCore
import SwiftUI

/// What the stage shows now. The engine moves from what it drew last to this.
struct PresentationScreen {
    struct Window: Equatable {
        var theme: PresentationTheme
        var template: PresentationTemplate
        var beats: [PresentationBeat]
        /// Everything in it can be read at once: the sentence, and its points under it. Nothing to go on to.
        var isPlain = false
    }

    /// One bar for each line of the source: how long it is, and the windows that came from it.
    struct Bar: Equatable { var length: CGFloat; var window: Int? }

    var layer = PresentationLayer.essence
    /// The last slide is made of views: here only its ground is drawn.
    var isAtEnd = false
    /// False for an example, which has no controls.
    var hasBar = false
    var essence = ""
    var essenceMark = ""
    /// Smaller words under the first sentence.
    var under = ""
    var windows: [Window] = []
    /// All the subjects, when this is the window of one of them: each keeps the color it has among the others.
    var family: [Window] = []
    var selected: Int?
    var beat = 0
    var seen: Set<Int> = []
    var bars: [Bar] = []
    var picture: PresentationLook?
    var isThinking = false
    /// Where the controls put the small windows.
    var others: [CGRect] = []
    /// The presentation that plays by itself. It takes the place of the first screen.
    var show: PresentationShow?

    var current: Window? { selected.flatMap { id in windows.first { $0.theme.id == id } } }
}

/// Draws the whole stage, frame by frame. Shapes have weight and travel; words only appear where they will stay.
@MainActor
final class PresentationEngine {
    private final class Pane {
        var window: PresentationScreen.Window
        var drawing: PresentationDrawing
        var x: PresentationWeight, y: PresentationWeight, w: PresentationWeight, h: PresentationWeight
        var open = PresentationWeight(0, 70, 16)
        var small = PresentationWeight(1, 110, 19)
        var lift = PresentationWeight(0, 200, 20)
        var age: CGFloat = 9
        var beatAge: CGFloat = 9
        var beat = -1
        var see: CGFloat = 0
        var isOpen = false
        /// Its part in the presentation that plays by itself: the drawing, how visible it is, and since when it is lit.
        var sketch: PresentationDrawing?
        var idea: Int?
        var place = PresentationShow.Place.band
        var shown = PresentationWeight(0, 120, 22)
        var light = PresentationWeight(1, 46, 13.5)
        var art = PresentationWeight(1, 150, 24)
        var litAge: CGFloat = 0
        /// Since when it is on the stage, and since when its words and its drawing are in the place where they are now.
        var born: CGFloat = 0
        var fresh: CGFloat = 0
        var spot: Spot?

        init(_ window: PresentationScreen.Window, _ drawing: PresentationDrawing, at rect: CGRect) {
            self.window = window
            self.drawing = drawing
            func weight(_ value: CGFloat) -> PresentationWeight { PresentationWeight(value, 88, 16.5) }
            x = weight(rect.minX); y = weight(rect.minY); w = weight(rect.width); h = weight(rect.height)
        }

        func aim(_ rect: CGRect) { x.to = rect.minX; y.to = rect.minY; w.to = rect.width; h.to = rect.height }
        var rect: CGRect { CGRect(x: x.x, y: y.x, width: max(1, w.x), height: max(1, h.x)) }
        var isSettled: Bool { [x, y, w, h].allSatisfy { abs($0.x - $0.to) < 0.6 && abs($0.v) < 9 } }
    }

    /// Where the words and the drawing of a window are. Another one means that they left from here and come there.
    private struct Spot: Equatable { var isOpen, isSmall, hasWords: Bool; var place: PresentationShow.Place? }

    /// The sentence on screen, and the one that is leaving in the same place.
    private struct Caption { var text = ""; var mark = ""; var key = ""; var age: CGFloat = 9; var old: (text: PresentationLetters.Paragraph, at: CGPoint, color: Color, age: CGFloat)? }

    private(set) var screen = PresentationScreen()
    private var style = PresentationStyle()
    private var panes: [Int: Pane] = [:]
    private var cover = PresentationWeight(1, 60, 16)
    private var caption = Caption()
    private var now: CGFloat = 0
    private var frame: CGFloat = 0
    private var last: Date?
    private var size = CGSize.zero
    var pointer: CGPoint?
    var hovered: Int?
    /// Where words were drawn in the last frame, for the test that nothing moves.
    private(set) var drawnCaption: (text: String, at: CGPoint, size: CGFloat)?
    private(set) var drawnIdeas: [Int: (text: String, at: CGPoint, size: CGFloat, fits: Bool)] = [:]
    /// The bars of the source leave when the ideas come.
    private var waiting = PresentationWeight(1, 60, 16)

    private var still: Bool { style.motion != .full }

    // MARK: What changes

    func show(_ next: PresentationScreen, style: PresentationStyle) {
        screen = next
        self.style = style
    }

    func drawing(of id: Int) -> PresentationDrawing? { panes[id]?.drawing }
    func edge(of id: Int) -> PresentationWorlds? { drawing(of: id) as? PresentationWorlds }

    /// Moves time on by what passed since the last frame. Without motion everything is already in its place.
    func advance(to date: Date, size: CGSize) {
        let passed = last.map { date.timeIntervalSince($0) } ?? 1 / 60
        last = date
        // The stage is drawn only for a moment after each change. Where nothing travels a slow display takes longer steps,
        // so that what is coming always arrives before the drawing rests.
        step(min(still && passed < 0.25 ? 0.1 : 0.034, max(0, passed)), size: size)
    }

    func step(_ seconds: Double, size: CGSize) {
        let dt = CGFloat(seconds), isNew = self.size != size
        self.size = size
        frame = dt
        now += dt
        let layout = PresentationLayout(size: size, style: style), tiles = layout.tiles(screen.windows.count)
        let ideas = screen.show?.ideas ?? lastIdeas
        if let show = screen.show { lastIdeas = show.ideas }
        // An item of a text with one subject is a window only here.
        let parts = ideas.filter { idea in !screen.windows.contains { $0.theme.id == idea.theme.id } }.map { PresentationScreen.Window(theme: $0.theme, template: .sentence, beats: []) }
        let frames = screen.show.map { self.frames($0, layout) }
        let ids = Set((screen.windows + parts).map(\.theme.id))
        waiting.to = ideas.isEmpty ? 1 : 0
        waiting.step(dt, still: still)
        panes = panes.filter { ids.contains($0.key) }
        cover.to = screen.layer == .essence ? 1 : 0
        cover.step(dt, still: still)
        var other = 0
        // A stage that begins inside a subject, like an example in the library, has nothing to come from.
        let beginsOpen = isNew && panes.isEmpty && screen.layer >= .theme
        if beginsOpen { cover.x = 0 }
        for (index, window) in (screen.windows + parts).enumerated() {
            let id = window.theme.id, idea = ideas.firstIndex { $0.theme.id == id }, isOpen = screen.layer >= .theme && screen.selected == id
            let target: CGRect, isSmall: Bool
            if isOpen {
                target = CGRect(origin: .zero, size: size); isSmall = false
            } else if let show = screen.show, let frames, let idea {
                target = frames.rect(idea, show.place(of: idea)); isSmall = false
            } else if screen.show != nil {
                // Subjects that are not an idea wait under the edge.
                target = CGRect(x: size.width / 2 - 60 * layout.u, y: size.height + 30 * layout.u, width: 120 * layout.u, height: 75 * layout.u); isSmall = true
            } else if index >= screen.windows.count {
                target = panes[id].map { CGRect(x: $0.x.to, y: $0.y.to, width: $0.w.to, height: $0.h.to) } ?? .zero; isSmall = false
            } else if screen.layer == .essence {
                let seed = Self.seed(index, layout)
                target = screen.isAtEnd ? seed.offsetBy(dx: 0, dy: size.height - seed.minY + 20) : seed; isSmall = true
            } else if screen.layer == .windows {
                target = tiles[index]; isSmall = false
            } else {
                target = screen.others.indices.contains(other) ? screen.others[other] : CGRect(x: layout.bar.minX, y: size.height + 20, width: layout.bar.height, height: layout.bar.height)
                other += 1; isSmall = true
            }
            let pane: Pane
            if let known = panes[id] {
                pane = known
                if pane.window.theme != window.theme || pane.window.template != window.template || pane.window.isPlain != window.isPlain {
                    pane.drawing = .make(window.theme, window.template, picture: screen.picture, isPlain: window.isPlain)
                    pane.age = 9
                }
                pane.window = window
            } else {
                // A new window grows out of its own middle.
                pane = Pane(window, .make(window.theme, window.template, picture: screen.picture, isPlain: window.isPlain), at: CGRect(x: target.midX, y: target.midY, width: 1, height: 1))
                if screen.show != nil { pane.small.x = isSmall ? 1 : 0; pane.light.x = 0; pane.shown.x = idea == nil ? 0 : 1 }
                panes[id] = pane
            }
            light(pane, idea, index >= screen.windows.count, dt)
            let spot = Spot(isOpen: isOpen, isSmall: isSmall, hasWords: idea == nil || hasWords(pane), place: idea == nil ? nil : pane.place)
            if pane.spot != spot { pane.spot = spot; pane.fresh = 0 }
            if isOpen { pane.born = 9 }
            pane.aim(target)
            if beginsOpen { pane.open.x = isOpen ? 1 : 0; pane.small.x = isSmall ? 1 : 0 }
            if isNew { (pane.x.x, pane.y.x, pane.w.x, pane.h.x) = (pane.x.to, pane.y.to, pane.w.to, pane.h.to) }
            if isOpen, !pane.isOpen { pane.age = 0 }
            if isOpen, pane.beat != screen.beat || !pane.isOpen { pane.beatAge = 0; pane.beat = screen.beat }
            pane.isOpen = isOpen
            pane.open.to = isOpen ? 1 : 0
            pane.small.to = isSmall ? 1 : 0
            pane.lift.to = hovered == id && !isOpen ? 1 : 0
            pane.age += dt
            pane.beatAge += dt
            pane.born += dt
            pane.fresh += dt
            for path in [\Pane.x, \.y, \.w, \.h, \.open, \.small, \.lift, \.shown, \.art] as [ReferenceWritableKeyPath<Pane, PresentationWeight>] { pane[keyPath: path].step(dt, still: still) }
            // Light does not travel, so it also comes and goes softly where nothing moves.
            pane.light.step(dt, still: style.motion == .still)
            let ready = pane.isSettled && pane.open.x.rounded() == pane.open.to && abs(pane.open.x - pane.open.to) < 0.003
            pane.see = !ready ? 0 : still ? 1 : min(1, pane.see + dt * 5)
            pane.drawing.step(moment(pane, layout))
            if pane.idea != nil, let sketch = pane.sketch, pane.shown.x > 0.01 { sketch.step(sketchMoment(pane, layout)) }
        }
        speak(dt, layout)
    }

    // MARK: What plays by itself

    private var lastIdeas: [PresentationIdea] = []

    /// The light, and the drawing that begins when the light comes.
    private func light(_ pane: Pane, _ idea: Int?, _ isPart: Bool, _ dt: CGFloat) {
        guard let show = screen.show, let idea else {
            pane.shown.to = 0
            pane.light.to = isPart ? 0 : 1
            if !isPart { pane.light.x = 1 }
            return
        }
        let theme = show.ideas[idea].theme
        if pane.sketch == nil || pane.sketch?.theme != theme {
            pane.sketch = .make(theme, .sentence, picture: screen.picture)
            pane.litAge = 0
        }
        let place = show.place(of: idea)
        pane.idea = idea
        pane.place = place
        // Its color comes out of nothing too. A window whose turn is later would show for a moment on its way to dark.
        if pane.shown.to == 0, style.motion == .soft { pane.light.x = 0; pane.light.v = 0 }
        pane.shown.to = 1
        pane.art.to = place == .slot ? 0 : 1
        pane.light.to = show.light(of: idea, isStrong: style.palette == .contrast)
        // The next big idea waits until the one before has left its place.
        if place == .big, idea == show.current, pane.litAge < 0.3, !still { pane.light.to = 0 }
        pane.litAge = show.isLit(idea) ? (show.form == .still ? 9 : pane.litAge + dt) : 0
    }

    func frames(_ show: PresentationShow, _ layout: PresentationLayout) -> PresentationShow.Frames {
        show.frames(screen.essence, mark: screen.essenceMark, note: screen.under, layout, letters)
    }

    private func ideaSurface(_ index: Int) -> MiniBoxTheme.PresentationPalette.Surface { style.palette.windows[[0, 3, 4][index % 3]] }

    private func hasWords(_ pane: Pane) -> Bool { pane.place != .big || screen.show?.hasWords ?? true }

    private func sketchMoment(_ pane: Pane, _ layout: PresentationLayout) -> PresentationMoment {
        let rect = pane.rect, target = CGSize(width: pane.w.to, height: pane.h.to)
        // On its way to a small place the drawing keeps the shape it had.
        let place = pane.place == .slot ? .big : pane.place, hasWords = hasWords(pane)
        let area = PresentationShow.parts(rect.size, place, hasWords, layout).art, home = pane.place == .slot ? area : PresentationShow.parts(target, place, hasWords, layout).art
        // Very large letters are for the sentence: here they would leave no room for the drawing.
        let part = layout.part(min(place == .band ? 0.78 : hasWords ? 1 : 1.25, home.height * 0.15 / layout.label)), theme = pane.sketch?.theme
        // A choice is shown open: nobody has chosen yet.
        let isOpenQuestion = theme?.nature == .decisao || theme?.nature == .imagem && pane.idea.map { screen.show?.ideas[$0].item == nil } == true
        let isLit = pane.litAge > 0, last = (theme?.items.count ?? 0) - 1
        return PresentationMoment(window: rect.size, area: area, home: home, caption: .zero, open: 1, item: isLit && !isOpenQuestion ? last : -1, beat: 0, isOpen: true,
                                  age: pane.litAge, beatAge: pane.litAge, see: pane.see * presentationClamp(pane.art.x), now: now, dt: frame,
                                  still: still || screen.show?.form == .still, layout: part, pointer: nil)
    }

    private func idea(_ pen: PresentationPen, _ pane: Pane, _ layout: PresentationLayout, _ soft: CGFloat) {
        guard let show = screen.show, let index = pane.idea, show.ideas.indices.contains(index), hasWords(pane), pane.light.to > 0 else { return }
        let target = CGSize(width: pane.w.to, height: pane.h.to), words = show.words(index, pane.place, in: target, layout, letters)
        let opacity = pane.see * soft
        pen.paragraph(words.name, at: words.nameAt, color: pen.ink, opacity: opacity)
        pen.paragraph(words.text, at: words.textAt, color: pen.ink, opacity: opacity)
        if opacity > 0.01 {
            drawnIdeas[index] = (words.text.words.map(\.text).joined(separator: " "), CGPoint(x: pane.x.to + words.textAt.x, y: pane.y.to + words.textAt.y), words.text.size, words.text.fits && words.name.fits)
        }
    }

    private static func seed(_ index: Int, _ layout: PresentationLayout) -> CGRect {
        let side = 52 * layout.u * layout.text.squareRoot(), y = layout.body.maxY - side
        return CGRect(x: layout.margin + CGFloat(index) * (side + 14 * layout.u), y: y, width: side, height: side)
    }

    /// Where the small windows sit under the first sentence, for the pointer.
    static func seeds(_ count: Int, _ layout: PresentationLayout) -> [CGRect] { (0..<count).map { seed($0, layout) } }

    // MARK: The sentence

    private func sentence(of window: PresentationScreen.Window, beat: Int) -> String { window.beats.indices.contains(beat) ? window.beats[beat].text : "" }

    private func usesCaption(_ pane: Pane, _ layout: PresentationLayout) -> Bool {
        switch pane.window.template {
        case .sentence, .machine: true
        case .worlds, .reason, .next, .page: false
        case .wheel: (pane.drawing as? PresentationWheel)?.needsCaption(layout, letters) ?? false
        }
    }

    private var letters: PresentationLetters { PresentationLetters(design: style.design) }

    /// All the sentences of a subject, in one size. The tallest one decides where the drawing starts.
    private func captions(_ window: PresentationScreen.Window, _ layout: PresentationLayout) -> [PresentationLetters.Paragraph] {
        let box = layout.caption(window.template)
        return letters.paragraphs(window.beats.map(\.text), marks: window.beats.map(\.mark), size: layout.captionSize, least: max(25 * style.least, 19 * layout.u * max(1, style.text)),
                                  weight: .bold, box: box.size, leading: 1.09, balanced: true)
    }

    private func used(_ pane: Pane, _ layout: PresentationLayout) -> CGFloat {
        usesCaption(pane, layout) ? captions(pane.window, layout).map(\.height).max() ?? 0 : 0
    }

    /// The height the open subject keeps for its sentences.
    func usedByOpen(_ layout: PresentationLayout) -> CGFloat? {
        guard let id = screen.selected, let pane = panes[id] else { return nil }
        return usesCaption(pane, layout) ? used(pane, layout) : nil
    }

    private func essence(_ layout: PresentationLayout) -> PresentationLetters.Paragraph {
        let width = size.width > size.height ? size.width * 0.56 : layout.body.width
        let under = screen.under.isEmpty ? 0 : layout.label * 4.4
        return letters.paragraph(screen.essence, mark: screen.essenceMark, size: 124 * layout.u * pow(style.text, 0.45), least: 22, weight: .heavy,
                                 box: CGSize(width: width, height: layout.body.height - 110 * layout.u - under), leading: 1.06)
    }

    private func speak(_ dt: CGFloat, _ layout: PresentationLayout) {
        caption.age += dt
        caption.old?.age += dt
        let text: String, mark: String, key: String
        switch screen.layer {
        case .essence: (text, mark, key) = (screen.essence, screen.essenceMark, "essence")
        case .windows: (text, mark, key) = ("", "", "windows")
        case .theme, .original:
            let beat = screen.current.flatMap { $0.beats.indices.contains(screen.beat) ? $0.beats[screen.beat] : nil }
            (text, mark, key) = (beat?.text ?? "", beat?.mark ?? "", "\(screen.selected ?? -1)")
        }
        guard text != caption.text || key != caption.key else { return }
        if let drawn = placed(layout) { caption.old = (drawn.text, drawn.at, drawn.color, 0) }
        caption.text = text; caption.mark = mark; caption.key = key; caption.age = 0
        caption.old?.age = 0
        lastPlaced = place(layout)
    }

    private struct Placed { var text: PresentationLetters.Paragraph; var at: CGPoint; var color: Color; var underline: Color }
    private var lastPlaced: Placed?
    private func placed(_ layout: PresentationLayout) -> Placed? { lastPlaced }

    private func place(_ layout: PresentationLayout) -> Placed? {
        switch screen.layer {
        case .essence:
            let cover = style.palette.cover
            if screen.essence.isEmpty { return nil }
            if let show = screen.show {
                let frames = frames(show, layout)
                return Placed(text: frames.conclusion, at: frames.conclusionAt, color: cover.ink.color, underline: cover.lite.color)
            }
            return Placed(text: essence(layout), at: layout.body.origin, color: cover.ink.color, underline: cover.lite.color)
        case .windows: return nil
        case .theme, .original:
            guard let window = screen.current, let pane = panes[window.theme.id], usesCaption(pane, layout), window.beats.indices.contains(screen.beat) else { return nil }
            let surface = surface(of: pane.window)
            return Placed(text: captions(window, layout)[screen.beat], at: layout.caption(window.template).origin, color: surface.ink.color, underline: surface.lite.color)
        }
    }

    // MARK: Colors

    /// Each window has one color for as long as it lives. Neighbours never share one.
    func surface(of window: PresentationScreen.Window) -> MiniBoxTheme.PresentationPalette.Surface {
        Self.surface(of: window, among: screen.family.isEmpty ? screen.windows : screen.family, style.palette)
    }

    static func surface(of window: PresentationScreen.Window, among windows: [PresentationScreen.Window], _ palette: MiniBoxTheme.PresentationPalette) -> MiniBoxTheme.PresentationPalette.Surface {
        switch window.template {
        case .worlds: return palette.worlds[0]
        case .wheel: return palette.wheel
        case .machine: return palette.machine
        case .reason, .next, .page: return palette.cover
        case .sentence:
            let taken = Set(windows.map(\.template))
            // Coral belongs to Dois mundos and yellow to the Maquininha when they are on screen.
            let free = palette.windows.indices.filter { !($0 == 0 && taken.contains(.worlds)) && !($0 == 3 && taken.contains(.machine)) }
            let order = windows.filter { $0.template == .sentence }.firstIndex { $0.theme.id == window.theme.id } ?? 0
            return palette.windows[free[order % free.count]]
        }
    }

    // MARK: Drawing

    private func moment(_ pane: Pane, _ layout: PresentationLayout) -> PresentationMoment {
        let rect = pane.rect, open = presentationClamp(pane.open.x), small = layout.miniature(in: rect.size), template = pane.window.template
        let captioned = usesCaption(pane, layout)
        let home = template == .wheel && !captioned ? layout.body : layout.drawing(template, used: captioned ? used(pane, layout) : 0)
        let beats = pane.window.beats, beat = beats.indices.contains(pane.beat) ? beats[pane.beat] : nil
        return PresentationMoment(
            window: rect.size,
            area: CGRect(x: presentationLerp(small.minX, home.minX, open), y: presentationLerp(small.minY, home.minY, open),
                         width: max(2, presentationLerp(small.width, home.width, open)), height: max(2, presentationLerp(small.height, home.height, open))),
            home: home, caption: layout.caption(template), open: open, item: pane.isOpen ? beat?.item ?? -1 : -1, beat: pane.isOpen ? pane.beat : 0, isOpen: pane.isOpen,
            age: pane.age, beatAge: pane.beatAge, see: pane.isOpen && screen.layer != .original ? pane.see : 0, isCovered: screen.layer == .original, now: now, dt: frame, still: still, layout: layout, pointer: pointer)
    }

    /// Lets the movement end before the first picture.
    func settle(size: CGSize) { for _ in 0..<60 { step(1 / 30, size: size) } }
    var isFresh: Bool { size == .zero }

    func draw(in context: GraphicsContext) {
        guard size.width > 1 else { return }
        let layout = PresentationLayout(size: size, style: style), palette = style.palette
        let desk = PresentationPen(context: context, letters: letters, palette: palette, surface: palette.desk)
        let full = CGRect(origin: .zero, size: size)
        desk.fill(Path(full), desk.fill)
        let covered = presentationClamp(cover.x)
        if covered > 0.002 {
            let pen = desk.on(palette.cover)
            pen.faded(covered).fill(Path(full), pen.fill)
            source(pen.faded(presentationRamp(covered, 0.5, 1) * (screen.show == nil ? 1 : presentationClamp(waiting.x))), layout)
        }
        drawnIdeas = [:]
        // Where the ideas will rest, so the empty part of the page is not a surprise.
        if let show = screen.show, show.form == .builds || show.form == .voice, !show.isWhole, !show.ideas.isEmpty {
            let pen = desk.on(palette.cover).faded(0.06 * covered * (1 - presentationClamp(waiting.x)))
            for slot in frames(show, layout).slots { pen.fill(Path(roundedRect: slot, cornerRadius: layout.corner, style: .continuous), pen.ink) }
        }
        // From the desk up: closed windows, the one that is closing, the open one, and the small ones over it.
        func height(_ pane: Pane) -> CGFloat { pane.isOpen ? 2 : pane.open.x > 0.02 ? 1 + pane.open.x / 2 : pane.small.x > 0.5 && screen.show == nil ? 3 : pane.place == .slot && !pane.isSettled ? 1 : 0 }
        let known = Set(screen.windows.map(\.theme.id))
        let parts = panes.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map(\.value)
        let order = (screen.windows.compactMap { panes[$0.theme.id] } + parts).enumerated().sorted { (height($0.element), $0.offset) < (height($1.element), $1.offset) }.map(\.element)
        for pane in order where height(pane) < 3 { self.pane(pane, desk, layout) }
        if screen.hasBar, screen.layer >= .theme {
            let shape = Path(roundedRect: layout.strip, cornerRadius: layout.strip.height * 0.36, style: .continuous)
            desk.fill(shape, Self.strip(screen.layer, palette).fill.color)
            if !palette.isLight { desk.stroke(shape, palette.hairline.color, 1) }
        }
        for pane in order where height(pane) >= 3 { self.pane(pane, desk, layout) }
        sentence(desk, layout)
    }

    /// The line of controls has the color of the page, and the color of the desk while all the windows are out.
    static func strip(_ layer: PresentationLayer, _ palette: MiniBoxTheme.PresentationPalette) -> MiniBoxTheme.PresentationPalette.Surface {
        layer == .windows ? palette.desk : palette.cover
    }

    /// Without travel what is new comes out of nothing. Only that: all the rest stays as it is, or the whole page would
    /// blink each time something arrives.
    private func arrival(_ age: CGFloat) -> CGFloat { style.motion == .soft ? presentationRamp(age, 0, 0.3) : 1 }

    private func pane(_ pane: Pane, _ desk: PresentationPen, _ layout: PresentationLayout) {
        let soft = arrival(pane.fresh)
        let open = presentationClamp(pane.open.x), small = presentationClamp(pane.small.x)
        let rect = pane.rect.insetBy(dx: -5 * layout.u * pane.lift.x, dy: -5 * layout.u * pane.lift.x)
        guard rect.width > 1.5, rect.minY < size.height, pane.light.x > 0.004 else { return }
        let order = screen.windows.firstIndex { $0.theme.id == pane.window.theme.id } ?? 0, shown = presentationClamp(pane.shown.x)
        let surface = surface(of: pane.window), corner = presentationLerp(presentationLerp(layout.corner, min(rect.width, rect.height) * 0.26, small), 0, open)
        let shape = Path(roundedRect: CGRect(origin: .zero, size: rect.size), cornerRadius: corner, style: .continuous)
        var context = desk.context
        context.translateBy(x: rect.minX, y: rect.minY)
        context.opacity *= presentationClamp(pane.light.x) * arrival(pane.born)
        let pen = PresentationPen(context: context, letters: letters, palette: style.palette, surface: surface)
        pen.fill(shape, pen.fill)
        // The light page would be lost on the light first screen, so it is small in its own color.
        let isChip = pane.window.template.isPage && surface.edge == nil
        if isChip { pen.faded(presentationRamp(small, 0.2, 0.8)).fill(shape, pen.lite) }
        if shown > 0.004, let index = pane.idea {
            let own = pen.on(ideaSurface(index))
            own.faded(shown).fill(shape, own.fill)
            if let edge = own.surface.edge { own.faded(shown).stroke(shape.strokedInside(6 * layout.u), edge.color, 6 * layout.u) }
            let art = shown * presentationClamp(pane.art.x)
            if art > 0.01 { pane.sketch?.draw(own.clipped(shape).faded(art * soft), sketchMoment(pane, layout)) }
            idea(own.clipped(shape), pane, layout, soft)
            if shown > 0.98 { return }
        }
        let inside = pen.clipped(shape), visible = (1 - presentationRamp(small, 0, 0.35)) * (1 - shown)
        if visible > 0.01 {
            let moment = moment(pane, layout)
            pane.drawing.draw(inside.faded(visible * (screen.layer == .original && pane.isOpen ? pane.drawing.behindPaper : 1) * max(0.02, soft)), moment)
        }
        if let edge = surface.edge, open < 0.98 { pen.stroke(shape.strokedInside(6 * layout.u), edge.color, 6 * layout.u) }
        let isSeen = screen.seen.contains(pane.window.theme.id), settled = pane.see * soft
        if screen.layer == .windows, open < 0.02, small < 0.02 {
            title(inside, pane, order, isSeen, settled, layout)
        } else if small > 0.6 {
            if surface.edge == nil, screen.layer >= .theme || !style.palette.isLight {
                // On a stage of any color the small window keeps its outline.
                pen.faded(presentationRamp(small, 0.6, 1)).stroke(shape.strokedInside(2.5 * layout.u), (style.palette.isLight ? style.palette.paperInk : surface.lite).color, 2.5 * layout.u)
            }
            let words = isSeen ? "✓" : "\(order + 1)"
            pen.label(words, in: CGRect(origin: .zero, size: rect.size).insetBy(dx: 4, dy: 4), size: rect.height * 0.5, weight: .bold,
                      color: isChip ? surface.onLite.color : nil, opacity: presentationRamp(small, 0.6, 1) * pane.see)
        }
    }

    /// The titles of all windows share one size, so none of them shouts.
    private func title(_ pen: PresentationPen, _ pane: Pane, _ order: Int, _ isSeen: Bool, _ opacity: CGFloat, _ layout: PresentationLayout) {
        let tile = CGSize(width: pane.w.to, height: pane.h.to), box = layout.title(in: tile)
        let words = letters.paragraph(pane.window.theme.title, size: 46 * layout.u * pow(style.text, 0.8), least: 16, weight: .bold, box: box.size, leading: 1.08)
        pen.paragraph(words, at: box.origin, color: pen.ink, opacity: opacity)
        let radius = 20 * layout.u * min(1.4, style.text), at = CGPoint(x: tile.width - radius - 20 * layout.u, y: radius + 20 * layout.u)
        let badge = pen.faded(opacity)
        badge.circle(at, radius, pen.ink)
        badge.label(isSeen ? "✓" : "\(order + 1)", in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2), size: radius * 1.1, weight: .bold, color: pen.surface.onInk.color)
    }

    private func sentence(_ desk: PresentationPen, _ layout: PresentationLayout) {
        if let old = caption.old, old.age < 0.16, style.motion != .still {
            desk.paragraph(old.text, at: old.at, color: old.color, opacity: 1 - presentationRamp(old.age, 0, 0.14))
        }
        drawnCaption = nil
        guard let placed = place(layout) else { return }
        lastPlaced = placed
        drawnCaption = (caption.text, placed.at, placed.text.size)
        // The words wait for the window to be there: a sentence over a moving edge cannot be read.
        let wait: CGFloat = screen.layer == .essence ? 0.1 : (screen.current.flatMap { panes[$0.theme.id] }?.age ?? 9) < caption.age + 0.05 ? 0.34 : 0.12
        let time = caption.age - wait, count = CGFloat(placed.text.words.count)
        let each = min(0.06, 0.5 / max(1, count))
        desk.paragraph(placed.text, at: placed.at, color: placed.color, underline: placed.underline,
                       grow: still ? 1 : presentationRamp(time, 0.25, 0.8 + each * count), opacity: arrival(caption.age),
                       reveal: { [still] index in still ? 1 : presentationRamp(time, CGFloat(index) * each, CGFloat(index) * each + 0.3) })
        if screen.layer == .essence, !screen.under.isEmpty {
            let isNote = screen.show.map { !$0.ideas.isEmpty } == true
            let wide = isNote ? layout.body.width : min(placed.text.width * 1.2, size.width > size.height ? size.width * 0.56 : layout.body.width)
            let words = isNote ? PresentationShow.note(screen.under, layout, letters) : letters.paragraph(screen.under, size: layout.label * 1.2, least: 16, weight: .semibold, box: CGSize(width: max(wide, 420 * layout.u), height: layout.label * 4.4))
            desk.paragraph(words, at: CGPoint(x: placed.at.x, y: placed.at.y + placed.text.height + (isNote ? 14 * layout.u : 26 * layout.u * style.spacing)), color: placed.color,
                           opacity: still ? 1 : presentationRamp(time, 0.5, 0.9))
        }
    }

    /// The source as a page of bars. While the model reads, a light goes down the page; then each bar takes the color of
    /// the window that came from it.
    private func source(_ pen: PresentationPen, _ layout: PresentationLayout) {
        guard size.width > size.height, !screen.bars.isEmpty else { return }
        let above = screen.show.map { layout.isWide ? 0 : frames($0, layout).area.minY - layout.body.minY } ?? 70 * layout.u
        let area = CGRect(x: size.width * 0.68, y: layout.body.minY + above, width: size.width * 0.32 - layout.margin, height: layout.body.height - above)
        let count = CGFloat(screen.bars.count), step = min(area.height / count, 46 * layout.u), top = area.midY - step * count / 2
        let reading = (now * 0.42).truncatingRemainder(dividingBy: 1.25) * count
        for (index, bar) in screen.bars.enumerated() {
            let y = top + CGFloat(index) * step
            let shape = Path(roundedRect: CGRect(x: area.minX, y: y, width: max(step * 0.6, area.width * bar.length), height: step * 0.6), cornerRadius: step * 0.3)
            let window = bar.window.flatMap { id in screen.windows.first { $0.theme.id == id } }
            let near = screen.isThinking && !still ? max(0, 1 - abs(CGFloat(index) - reading) / max(2, count * 0.12)) : 0
            if let window {
                let color = surface(of: window)
                pen.fill(shape, (color.edge ?? (style.palette.isLight && !window.template.isPage ? color.fill : color.lite)).color)
            } else {
                pen.faded(0.28 + 0.72 * near).fill(shape, pen.ink)
            }
        }
    }
}

private extension Path {
    /// The same shape with room for a line inside its edge.
    func strokedInside(_ width: CGFloat) -> Path {
        let box = boundingRect
        guard box.width > width * 2, box.height > width * 2 else { return self }
        return applying(CGAffineTransform(translationX: box.midX, y: box.midY).scaledBy(x: (box.width - width) / box.width, y: (box.height - width) / box.height)
            .translatedBy(x: -box.midX, y: -box.midY))
    }
}
