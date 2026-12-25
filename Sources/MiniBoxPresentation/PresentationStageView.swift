import MiniBoxCore
import SwiftUI

/// The full-screen presentation (⌥⇧P, ⌥⇧C). One canvas draws every window, so they can grow into each other; the buttons, the
/// original text and the panels are ordinary views over it. Words never move: each one appears where it stays.
struct PresentationStageView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: PresentationStageModel
    @State private var engine = PresentationEngine()
    @State private var settling = true
    @State private var resting: Resting?

    /// With each subject in its own window, the page and the tools are two windows.
    enum Part { case all, page, tools }
    let part: Part

    init(model: PresentationStageModel, part: Part = .all) {
        self.model = model
        self.part = part
    }

    /// For pictures of the stage: the same view over an engine that was already stepped.
    init(model: PresentationStageModel, engine: PresentationEngine, part: Part = .all) {
        self.model = model
        self.part = part
        _engine = State(initialValue: engine)
    }

    /// The pointer that has stopped over something that opens.
    private struct Resting: Equatable { var target: Target; var at: CGPoint }
    private enum Target: Hashable { case window(Int), idea(Int), button(PresentationButton), close, option(Int), copy, write }

    private var isStill: Bool { reduceMotion || model.preferences.motion == .still }

    static func style(_ style: PresentationStyle, _ part: Part) -> PresentationStyle {
        switch part { case .all: style; case .page: style.withoutTools; case .tools: style.forTools }
    }

    var body: some View {
        let style = Self.style(model.preferences.style(global: metrics.text, reduceMotion: reduceMotion), part)
        GeometryReader { geometry in
            let layout = PresentationLayout(size: geometry.size, style: style)
            let controls = Self.controls(model, layout, style)
            let screen = model.screen(others: controls.others)
            ZStack(alignment: .topLeading) {
                if part == .tools {
                    style.palette.cover.fill.color
                } else {
                    canvas(screen, style, geometry.size)
                    windows(screen, layout)
                    ideas(screen, layout, style)
                }
                if part != .tools, model.isAtEnd { PresentationClosing(model: model, layout: layout, frames: PresentationClosing.frames(model, layout, style)).transition(.opacity) }
                if part != .tools, model.layer == .original { paper(layout, style) }
                if part != .page { bar(controls, layout, style) }
                if part != .tools { panels(layout, style) }
                if let resting { ring(resting, style, layout) }
            }
            .onContinuousHover { phase in hover(phase, targets(screen, controls, layout, style)) }
            .environment(\.presentationLayout, layout)
        }
        .environment(\.presentationStyle, style)
        .environment(\.colorScheme, style.palette.isLight ? .light : .dark)
        .task(id: Change(model, style)) {
            settling = true
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { settling = false }
        }
        .onChange(of: model.form) { if part != .tools { model.replay() } }
        .onChange(of: model.spoken) { if part != .tools, !model.preferences.readsAloud { AccessibilityNotification.Announcement(model.spoken).post() } }
        .animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: model.panel)
        .animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: model.layer == .original)
        .animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: model.isAtEnd)
    }

    /// What makes a stage without motion draw again.
    private struct Change: Equatable {
        var step: Int?, form: PresentationPreferences.Form, isVoiced: Bool
        var layer: PresentationLayer, isAtEnd: Bool, selected: Int?, beat: Int, themes: Int, essence: String, hasSight: Bool, style: PresentationStyle
        @MainActor init(_ model: PresentationStageModel, _ style: PresentationStyle) {
            step = model.showStep; form = model.form; isVoiced = model.isVoiced
            layer = model.layer; isAtEnd = model.isAtEnd; selected = model.selected; beat = model.beat; themes = model.deck.themes.count; essence = model.essence; hasSight = model.hasSight; self.style = style
        }
    }

    private func canvas(_ screen: PresentationScreen, _ style: PresentationStyle, _ size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !model.isShown || model.panel == .library || style.motion != .full && !settling)) { time in
            Canvas { context, size in
                engine.show(screen, style: style)
                engine.advance(to: time.date, size: size)
                engine.draw(in: context)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(drag(size))
        .onTapGesture { if model.panel != nil { model.panel = nil } else if model.isPlaying { model.togglePause() } else if model.layer != .original { model.next() } }
        .accessibilityElement()
        .accessibilityLabel(model.spoken)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityAction { model.next() }
        .accessibilityAdjustableAction { direction in if direction == .increment { model.next() } else { model.back() } }
    }

    /// The edge of Dois mundos follows the hand. Letting go leaves it on the nearest side.
    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard model.layer == .theme, let id = model.selected, let worlds = engine.edge(of: id) else { return }
                worlds.held = value.location.x / max(1, size.width)
            }
            .onEnded { _ in
                guard let id = model.selected, let worlds = engine.edge(of: id), let held = worlds.held else { return }
                worlds.turned = held < 0.5 ? 1 : 0
                worlds.held = nil
            }
    }

    // MARK: Windows under the pointer

    private static func frames(_ screen: PresentationScreen, _ layout: PresentationLayout) -> [(id: Int, frame: CGRect)] {
        if screen.show != nil { return [] }
        let ids = screen.windows.map(\.theme.id)
        switch screen.layer {
        case .essence: return screen.isAtEnd ? [] : Array(zip(ids, PresentationEngine.seeds(ids.count, layout))).map { ($0, $1) }
        case .windows: return Array(zip(ids, layout.tiles(ids.count))).map { ($0, $1) }
        case .theme, .original: return Array(zip(ids.filter { $0 != screen.selected }, screen.others)).map { ($0, $1) }
        }
    }

    /// While it plays a click anywhere holds it. When it stands still, an idea opens.
    @ViewBuilder private func ideas(_ screen: PresentationScreen, _ layout: PresentationLayout, _ style: PresentationStyle) -> some View {
        if let show = screen.show, !model.isPlaying || model.isPaused {
            ForEach(Self.places(screen, show, layout, style), id: \.index) { index, frame in
                let idea = show.ideas[index]
                Button { model.openIdea(index) } label: { Color.clear.overlay { Text("\(idea.name). \(idea.text)").opacity(0) }.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.floating)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .accessibilityHint(L("Abre este assunto"))
            }
        }
    }

    private static func places(_ screen: PresentationScreen, _ show: PresentationShow, _ layout: PresentationLayout, _ style: PresentationStyle) -> [(index: Int, frame: CGRect)] {
        let frames = show.frames(screen.essence, mark: screen.essenceMark, note: screen.under, layout, PresentationLetters(design: style.design))
        return show.ideas.indices.filter { show.light(of: $0, isStrong: false) > 0 }.map { ($0, frames.rect($0, show.place(of: $0))) }
    }

    private func windows(_ screen: PresentationScreen, _ layout: PresentationLayout) -> some View {
        ForEach(Self.frames(screen, layout), id: \.id) { id, frame in
            let theme = screen.windows.first { $0.theme.id == id }?.theme, title = theme?.title ?? ""
            Group {
                // A large window already shows its title. A small one says it under the pointer.
                if screen.layer == .windows { windowButton(id, title) } else { windowButton(id, title).miniBoxIconLabel(name: title) }
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .accessibilityHint(theme?.line ?? "")
            .accessibilityAddTraits(model.seen.contains(id) ? .isSelected : [])
        }
    }

    /// The canvas draws the window. This is its place for the pointer, the keyboard and VoiceOver.
    private func windowButton(_ id: Int, _ title: String) -> some View {
        Button { model.open(id) } label: { Color.clear.overlay { Text(title).opacity(0) }.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.floating)
    }

    private func targets(_ screen: PresentationScreen, _ controls: PresentationLayout.Controls, _ layout: PresentationLayout, _ style: PresentationStyle) -> [(Target, CGRect)] {
        guard model.panel == nil else { return [] }
        var closing: [(Target, CGRect)] = []
        if model.isAtEnd {
            let frames = PresentationClosing.frames(model, layout, style)
            closing = frames.options.enumerated().map { (.option($0.offset), $0.element) } + [(.copy, frames.copy)] + (frames.write.map { [(.write, $0)] } ?? [])
        }
        var ideas: [(Target, CGRect)] = []
        if let show = screen.show, !model.isPlaying || model.isPaused { ideas = Self.places(screen, show, layout, style).map { (.idea($0.index), $0.frame) } }
        let tools: [(Target, CGRect)] = part == .page ? [] : controls.buttons.map { (.button($0.key), $0.value) } + [(.close, layout.close)]
        if part == .tools { return tools }
        return ideas + closing + tools + Self.frames(screen, layout).map { (.window($0.id), $0.frame) }
    }

    private func hover(_ phase: HoverPhase, _ targets: [(Target, CGRect)]) {
        guard case .active(let point) = phase, model.usesPointer else {
            engine.hovered = nil
            if resting != nil { resting = nil }
            return
        }
        engine.pointer = point
        let target = targets.first { $0.1.contains(point) }?.0
        switch target {
        case .window(let id): engine.hovered = id
        case .idea(let index): engine.hovered = model.ideas.indices.contains(index) ? model.ideas[index].theme.id : nil
        default: engine.hovered = nil
        }
        guard model.preferences.opensByResting, let target else {
            if resting != nil { resting = nil }
            return
        }
        if resting?.target != target { resting = Resting(target: target, at: point) } else { resting?.at = point }
    }

    /// Opening without a click: the ring closes around the pointer, and what is under it opens once.
    private func ring(_ resting: Resting, _ style: PresentationStyle, _ layout: PresentationLayout) -> some View {
        PresentationRestingRing(size: 84 * layout.u).id(resting.target)
            .offset(x: resting.at.x - 42 * layout.u, y: resting.at.y - 42 * layout.u)
            .allowsHitTesting(false).accessibilityHidden(true)
            .task(id: resting.target) {
                try? await Task.sleep(for: .milliseconds(1_300))
                guard !Task.isCancelled else { return }
                switch resting.target {
                case .window(let id): model.open(id)
                case .idea(let index): model.openIdea(index)
                case .button(let button): press(button)
                case .close: model.onClose()
                case .option(let index): model.choose(index)
                case .copy: model.copy()
                case .write: model.write()
                }
            }
    }

    // MARK: Controls

    static func title(_ button: PresentationButton, _ model: PresentationStageModel) -> String {
        switch button {
        case .back: L("Voltar")
        case .go: model.isAtEnd ? L("Fechar") : model.isPlaying && !model.isPaused ? L("Pausar") : L("Continuar")
        case .all: L("Os \(model.deck.themes.count) assuntos")
        case .source: model.source?.lines.isEmpty == false ? L("De onde veio") : L("Ver a imagem")
        case .reading: L("Leitura")
        case .library: L("Biblioteca")
        case .another: L("Outra forma")
        case .answer: model.copyTitle
        }
    }

    static func controls(_ model: PresentationStageModel, _ layout: PresentationLayout, _ style: PresentationStyle) -> PresentationLayout.Controls {
        var buttons: [PresentationButton] = model.layer == .essence && !model.isAtEnd ? [] : [.back]
        if model.isShowing {
            if model.hasMore { buttons.append(.all) }
        } else
        if model.isAtEnd {
            // The last slide has its own buttons, next to the words.
        } else if model.layer >= .theme, let theme = model.theme {
            if model.options(for: theme).count > 1, model.layer == .theme { buttons.append(.another) }
            buttons.append(.source)
        } else {
            buttons.append(.library)
        }
        buttons.append(.reading)
        // The answer is one click away on every slide.
        if model.canFinish, !model.isAtEnd { buttons.append(.answer) }
        if model.canGoOn { buttons.append(.go) }
        let letters = PresentationLetters(design: style.design), size = Self.size(layout)
        // The widest words a button can have, so it keeps its width when they change.
        let widths = buttons.map { button -> (PresentationButton, CGFloat) in
            let words = button == .go ? [L("Continuar")] : button == .answer ? PresentationStageModel.copyTitles : [title(button, model)]
            return (button, (words.map { letters.width($0, size, .semibold) }.max() ?? 0) + layout.bar.height * 0.62)
        }
        return layout.controls(widths, others: model.layer >= .theme ? model.deck.themes.count - 1 : 0)
    }

    static func size(_ layout: PresentationLayout) -> CGFloat { layout.bar.height * 0.37 }

    private func press(_ button: PresentationButton) {
        switch button {
        case .back: model.back()
        case .go: model.isAtEnd ? model.onClose() : model.isPlaying ? model.togglePause() : model.next()
        case .all: model.showAll()
        case .answer: model.copy()
        case .source: model.showSource()
        case .reading: model.panel = model.panel == .reading ? nil : .reading
        case .library: model.panel = .library
        case .another: model.another()
        }
    }

    private func bar(_ controls: PresentationLayout.Controls, _ layout: PresentationLayout, _ style: PresentationStyle) -> some View {
        let surface = PresentationEngine.strip(model.layer, style.palette)
        return ZStack(alignment: .topLeading) {
            ForEach([PresentationButton.back, .all, .another, .library, .source, .reading, .answer, .go], id: \.self) { button in
                if let frame = controls.buttons[button] {
                    let isOn = button == .reading && model.panel == .reading || button == .source && model.layer == .original
                    PresentationPill(title: Self.title(button, model), look: button == .go ? .main : isOn ? .on : .plain, surface: surface, size: Self.size(layout)) { press(button) }
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .transition(.opacity)
                }
            }
            left(controls, layout, surface)
            Button { model.onClose() } label: {
                Image(systemName: "xmark").font(style.font(layout.bar.height * 0.32, .semibold)).foregroundStyle(surface.ink.color)
                    .frame(width: layout.close.width, height: layout.close.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
            .miniBoxIconLabel(name: L("Fechar a apresentação"))
            .offset(x: layout.close.minX, y: layout.close.minY)
        }
        .animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: model.layer)
        .animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: model.isAtEnd)
    }

    /// Which sentence of all of them is on the screen.
    private var progress: (count: Int, now: Int)? {
        if model.layer == .theme, let theme = model.theme { return (model.beats(of: theme).count, model.beat) }
        if model.isShowing, let step = model.showStep { return (model.ideas.count + 2, step) }
        return nil
    }

    /// Between the button that closes and the ones on the right: how it is shown, and how far it is. What has no room leaves.
    private func left(_ controls: PresentationLayout.Controls, _ layout: PresentationLayout, _ surface: MiniBoxTheme.PresentationPalette.Surface) -> some View {
        let start = ([controls.buttons[.back]].compactMap { $0 } + controls.others).map(\.maxX).max() ?? layout.controlsStart
        let right = controls.buttons.filter { $0.key != .back }.values.map(\.minX).min() ?? layout.bar.maxX, size = Self.size(layout)
        let hasMenu = model.layer == .essence && !model.isAtEnd
        func dots() -> some View {
            progress.map { PresentationProgressDots(count: $0.count, now: $0.now, size: size * 0.42, ink: surface.ink.color).animation(isStill ? nil : MiniBoxTheme.Motion.fade, value: $0.now) }
        }
        func line(_ hasTitle: Bool, _ hasDots: Bool) -> some View {
            HStack(spacing: 0) {
                if hasMenu {
                    PresentationModeMenu(model: model, showsTitle: hasTitle, size: size, surface: surface)
                    if case .local = model.status { PresentationChip(title: L("Tentar de novo"), symbol: "arrow.clockwise") { model.retry() } }
                }
                if hasDots { Spacer(minLength: size); dots(); Spacer(minLength: size) }
            }
        }
        return ViewThatFits(in: .horizontal) {
            if hasMenu, model.status == .empty {
                sourceChips(PresentationSource.Kind.allCases)
                sourceChips(PresentationSource.Kind.allCases.filter { $0 != model.source?.kind })
                sourceChips([])
            } else {
                line(true, true)
                line(false, true)
                line(false, false)
            }
        }
        .frame(width: max(10, right - start), height: layout.bar.height, alignment: .leading)
        .offset(x: start, y: layout.bar.minY)
    }

    private func sourceChips(_ kinds: [PresentationSource.Kind]) -> some View {
        HStack(spacing: 8) {
            ForEach(kinds, id: \.self) { kind in
                PresentationChip(title: kind.title, symbol: kind.symbol, selected: model.source?.kind == kind) { model.onSource(kind) }
            }
        }
    }

    // MARK: Over the stage

    private func paper(_ layout: PresentationLayout, _ style: PresentationStyle) -> some View {
        let used = engine.usedByOpen(layout), frame = layout.paper(used: used ?? 0)
        return PresentationPaper(model: model, sentence: used == nil ? model.spoken : "", room: frame.height / (layout.u * style.text))
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .transition(.opacity)
    }

    @ViewBuilder private func panels(_ layout: PresentationLayout, _ style: PresentationStyle) -> some View {
        switch model.panel {
        case .reading:
            let room = layout.bar.minY - layout.margin - 16
            PresentationReadingPanel(model: model, room: room)
                .frame(width: layout.size.width - 2 * layout.margin, height: room, alignment: .bottomTrailing)
                .offset(x: layout.margin, y: layout.margin)
                .transition(.opacity)
        case .library:
            PresentationLibrary(model: model).transition(.opacity)
        case nil: EmptyView()
        }
    }
}

extension EnvironmentValues {
    @Entry var presentationLayout = PresentationLayout(size: CGSize(width: 1_600, height: 1_000), style: PresentationStyle())
}

extension PresentationStyle {
    package func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { MiniBoxScaleMetrics().font(size, weight: weight, design: design) }
}

extension PresentationSource.Kind {
    var title: String { switch self { case .screen: L("Foto da tela"); case .clipboard: L("Copiado"); case .selection: L("Seleção"); case .window: L("Janela da frente") } }
    var symbol: String { switch self { case .screen: "display"; case .clipboard: "doc.on.clipboard"; case .selection: "text.cursor"; case .window: "macwindow" } }
}

// MARK: - Controls

/// A button on the line of controls. Plain words, so the line stays quiet. Only Continuar is filled.
struct PresentationPill: View {
    enum Look { case main, on, plain }
    @Environment(\.presentationStyle) private var style
    let title: String, look: Look
    let surface: MiniBoxTheme.PresentationPalette.Surface
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control), ink = surface.ink.color
        Button(action: action) {
            Text(title).font(style.font(size, look == .plain ? .medium : .semibold)).lineLimit(1).contentTransition(.opacity).minimumScaleFactor(0.7)
                .foregroundStyle(look == .main ? surface.onInk.color : ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Group {
                        switch look {
                        case .main: shape.fill(ink).opacity(hovering ? 0.88 : 1)
                        case .on: shape.fill(ink.opacity(0.16))
                        case .plain: shape.fill(ink.opacity(hovering ? 0.1 : 0))
                        }
                    }
                    .padding(.vertical, size * 0.4)
                }
                // The whole height of the line can be pressed.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
        .onHover { hovering = $0 }
    }
}

/// How far the reader is: one small dot for each sentence, and the one being read is longer.
struct PresentationProgressDots: View {
    let count: Int, now: Int, size: CGFloat, ink: Color

    var body: some View {
        HStack(spacing: size * 0.8) {
            ForEach(0..<max(1, count), id: \.self) { index in
                Capsule().fill(ink.opacity(index == now ? 1 : index < now ? 0.55 : 0.22)).frame(width: index == now ? size * 2.6 : size, height: size)
            }
        }
        .fixedSize()
        .accessibilityElement().accessibilityLabel(L("Frase \(min(now, count - 1) + 1) de \(count)"))
    }
}

struct PresentationChip: View {
    @Environment(\.presentationStyle) private var style
    let title: String
    var symbol: String?
    var selected = false
    /// Without it, only the symbol is drawn and the title is the tip.
    var showsTitle = true
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if showsTitle {
                Button(action: action) { face { Text(title).lineLimit(1) } }
            } else {
                Button(action: action) { face { EmptyView() } }.miniBoxIconLabel(name: title)
            }
        }
        .buttonStyle(.plain).fixedSize()
        .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func face(@ViewBuilder _ words: @escaping () -> some View) -> some View {
        PresentationChipFace(symbol: symbol, selected: selected, hovering: hovering, words: words)
    }
}

/// How and where it is shown: one quiet button instead of one for each choice. The symbol is the place, the word is the form.
private struct PresentationModeMenu: View {
    @Environment(\.presentationStyle) private var style
    let model: PresentationStageModel
    let showsTitle: Bool, size: CGFloat
    let surface: MiniBoxTheme.PresentationPalette.Surface
    @State private var hovering = false

    var body: some View {
        @Bindable var preferences = model.preferences
        // Spread out there is one form: a window for each subject.
        let title = model.isSpread ? preferences.place.title : preferences.form.title
        Menu {
            Picker(L("Onde aparece"), selection: $preferences.place) {
                ForEach(PresentationPreferences.Place.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            if !model.isSpread {
                Picker(L("Como mostrar"), selection: Binding { preferences.form } set: { model.choose($0) }) {
                    ForEach(PresentationPreferences.Form.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: size * 0.45) {
                Image(systemName: preferences.place.symbol).accessibilityHidden(true)
                if showsTitle { Text(title).lineLimit(1) }
                Image(systemName: "chevron.down").font(style.font(size * 0.6, .bold)).accessibilityHidden(true)
            }
            .font(style.font(size, .medium)).foregroundStyle(surface.ink.color)
            .padding(.horizontal, size * 0.7).frame(height: size * 1.9)
            .background(surface.ink.color.opacity(hovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
            .contentShape(Rectangle())
        }
        .miniBoxDrawnMenu().fixedSize()
        .onHover { hovering = $0 }
        .miniBoxIconLabel(name: L("Onde aparece e como mostrar"))
        .accessibilityValue("\(preferences.place.title), \(title)")
    }
}

private struct PresentationChipFace<Words: View>: View {
    @Environment(\.presentationStyle) private var style
    @Environment(\.presentationLayout) private var layout
    var symbol: String?
    var selected = false
    var hovering = false
    @ViewBuilder let words: () -> Words

    var body: some View {
        let palette = style.palette
        return HStack(spacing: 7) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            words()
        }
        .font(style.font(16 * style.control, .semibold))
        .foregroundStyle((selected ? palette.paper : palette.paperInk).color)
        .padding(.horizontal, 14 * style.control)
        // On the line of controls of a small window it is never higher than the line.
        .frame(height: min(36 * style.control, layout.bar.height - 2))
        .background((selected ? palette.paperInk : hovering ? palette.hairline : palette.raised).color.opacity(hovering && palette == .contrast && !selected ? 0.35 : 1), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
        .contentShape(Rectangle())
    }
}

private struct PresentationRestingRing: View {
    @Environment(\.presentationStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGFloat
    @State private var part: CGFloat = 0

    var body: some View {
        ZStack {
            Circle().stroke(style.palette.paperInk.color.opacity(0.6), lineWidth: size * 0.16)
            Circle().trim(from: 0, to: reduceMotion ? 1 : part).stroke(style.palette.paper.color, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .padding(size * 0.1).frame(width: size, height: size)
        .onAppear { withAnimation(reduceMotion ? nil : .linear(duration: 1.15).delay(0.15)) { part = 1 } }
    }
}

// MARK: - The original words

/// The source under the sentence that came from it. Only the lines that say it can be read at first; the others are bars
/// in their own place, and a click uncovers one.
private struct PresentationPaper: View {
    @Environment(\.presentationStyle) private var style
    @Environment(\.presentationLayout) private var layout
    let model: PresentationStageModel
    /// Shown here when the drawing had it and the paper covers the drawing.
    let sentence: String
    /// Its height in design points of the reader's letters. With little room only the words that matter stay.
    let room: CGFloat
    @State private var uncovered: Set<Int> = []
    @State private var readsAll = false

    private var lines: [String] { model.source?.lines ?? [] }
    private var marked: Set<Int> {
        guard let theme = model.theme else { return [] }
        let beats = model.beats(of: theme), own = beats.indices.contains(model.beat) ? beats[model.beat].lines : []
        return Set(own.isEmpty ? theme.lines : own)
    }

    var body: some View {
        let palette = style.palette, size = 25 * layout.u * style.text, pad = 34 * layout.u * style.spacing
        VStack(alignment: .leading, spacing: 14 * layout.u * style.spacing) {
            if !sentence.isEmpty {
                Text(sentence).font(style.font(min(size * 1.7, 54 * layout.u * style.large), .bold)).fixedSize(horizontal: false, vertical: true)
            }
            if !lines.isEmpty {
                HStack(alignment: .center) {
                    Text(marked.isEmpty ? L("O texto original") : marked.count == 1 ? L("O trecho que diz isso") : L("Os \(marked.count) trechos que dizem isso"))
                        .font(style.font(size * 0.86, .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    PresentationChip(title: readsAll ? L("Só o trecho") : L("Ler tudo"), symbol: readsAll ? "text.line.first.and.arrowtriangle.forward" : "text.alignleft") { readsAll.toggle() }
                }
            }
            let isTall = layout.size.height > layout.size.width
            (isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: pad)) : AnyLayout(HStackLayout(alignment: .top, spacing: pad))) {
                if !lines.isEmpty { text(size) }
                if let picture = model.picture, showsPicture { image(picture) }
            }
            if let why = model.theme?.why, !why.isEmpty, room > 340 {
                VStack(alignment: .leading, spacing: 12 * layout.u) {
                    Rectangle().fill(palette.paperInk.color).frame(height: 3)
                    Text(L("Por que importa: ")).font(style.font(size, .bold)) + Text(why).font(style.font(size, .medium))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(palette.paperInk.color)
        .padding(.horizontal, pad * 1.3).padding(.vertical, pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.paper.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating))
        .overlay { if !palette.isLight || model.isOnPage { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating).strokeBorder(palette.hairline.color, lineWidth: 3) } }
        .accessibilityElement(children: .contain)
        .onChange(of: model.beat) { uncovered = [] }
        .onChange(of: model.selected) { uncovered = [] }
    }

    /// The picture is there for the subject that came from it, or when the reader asks for everything.
    private var showsPicture: Bool { lines.isEmpty || model.theme?.nature == .imagem || readsAll && !isTight }

    private func text(_ size: CGFloat) -> some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(listed, id: \.self) { index in line(index, size).id(Self.anchor(index + 1)) }
                }
                // Lines longer than this are hard to come back from.
                .frame(maxWidth: size * 42, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: Place(beat: model.beat, selected: model.selected, isTight: isTight, readsAll: readsAll)) {
                show(scroller)
                // Once more when the lines have their final height.
                try? await Task.sleep(for: .milliseconds(60))
                if !Task.isCancelled { show(scroller) }
            }
        }
    }

    private struct Place: Equatable { var beat: Int, selected: Int?, isTight: Bool, readsAll: Bool }
    /// With large letters there is room only for the lines that say it.
    private var isTight: Bool { room <= 420 }
    private var listed: [Int] { isTight && !readsAll && !marked.isEmpty ? lines.indices.filter { marked.contains($0 + 1) } : Array(lines.indices) }

    /// The rows also answer to their index, so a passage needs a name that no row has.
    private static func anchor(_ line: Int) -> String { "trecho-\(line)" }

    private func show(_ scroller: ScrollViewProxy) {
        if let first = marked.min() { scroller.scrollTo(Self.anchor(first), anchor: isTight ? .top : UnitPoint(x: 0, y: 0.25)) }
    }

    /// The words are always laid out, so uncovering them moves nothing.
    private func line(_ index: Int, _ size: CGFloat) -> some View {
        let isMarked = marked.contains(index + 1), isOpen = isMarked || readsAll || uncovered.contains(index), palette = style.palette
        let hue = model.theme.map { markColor($0) } ?? palette.cover
        return Text(lines[index]).font(style.font(size, isMarked ? .semibold : .regular)).lineSpacing(size * 0.22 * style.spacing)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isMarked ? hue.onInkFill : palette.paperInk.color)
            .opacity(isOpen ? 1 : 0)
            .padding(.vertical, size * 0.2 * style.spacing).padding(.horizontal, size * 0.5)
            .background(alignment: .leading) {
                if isMarked { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).fill(hue.markFill) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if !isOpen {
                    GeometryReader { geometry in
                        Capsule().fill(palette.paperInk.color.opacity(0.18))
                            .frame(width: min(geometry.size.width * 0.97, max(size * 3, CGFloat(lines[index].count) * size * 0.5)), height: size * 0.42)
                            .frame(maxHeight: .infinity, alignment: .leading).padding(.leading, size * 0.5)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !isOpen { uncovered.insert(index) } else if uncovered.contains(index) { uncovered.remove(index) } }
            .textSelection(.disabled)
            .accessibilityLabel(lines[index])
            .accessibilityAddTraits(isMarked ? .isSelected : [])
    }

    /// The color of the window the reader came from.
    private func markColor(_ theme: PresentationTheme) -> MiniBoxTheme.PresentationPalette.Surface {
        switch model.template(for: theme) {
        case .worlds: style.palette.worlds[0]
        case .machine: style.palette.machine
        case .wheel: .init(style.palette.now, ink: style.palette.wheel.onLite, lite: style.palette.now, onLite: style.palette.wheel.onLite, onInk: style.palette.wheel.onLite)
        case .sentence, .reason, .next, .page: style.palette.windows[3]
        }
    }

    private func image(_ picture: NSImage) -> some View {
        Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).accessibilityLabel(model.deck.image?.summary ?? L("A imagem"))
    }
}

private extension MiniBoxTheme.PresentationPalette.Surface {
    /// A marker pen over the original words: dark windows mark with their light color.
    var markFill: Color { (fill.relativeLuminance > 0.2 ? fill : lite).color }
    var onInkFill: Color { (fill.relativeLuminance > 0.2 ? ink : onLite).color }
}

// MARK: - Reading

/// Letters, colors, motion, voice. Every change shows on the stage behind it at once.
private struct PresentationReadingPanel: View {
    @Environment(\.presentationStyle) private var style
    let model: PresentationStageModel
    let room: CGFloat

    var body: some View {
        @Bindable var preferences = model.preferences
        let palette = style.palette
        ViewThatFits(in: .vertical) {
            rows(preferences)
            ScrollView(.vertical) { rows(preferences) }.frame(height: room)
        }
        .frame(maxWidth: 560 * style.control)
        .background(palette.paper.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating).strokeBorder(palette.hairline.color, lineWidth: 2))
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .onChange(of: preferences.readsAloud) { model.speak() }
        .onChange(of: preferences.advances) { model.speak() }
    }

    private func rows(_ preferences: PresentationPreferences) -> some View {
        VStack(alignment: .leading, spacing: 18 * style.control) {
            row(L("Onde aparece")) {
                FlowWrapRow(spacing: 8, alignment: .leading) {
                    ForEach(PresentationPreferences.Place.allCases, id: \.self) { place in
                        PresentationChip(title: place.title, symbol: place.symbol, selected: place == preferences.place) { preferences.place = place }
                    }
                }
                Text(preferences.place.summary).font(style.font(16 * style.control)).fixedSize(horizontal: false, vertical: true)
            }
            row(L("Como mostrar")) {
                FlowWrapRow(spacing: 8, alignment: .leading) {
                    ForEach(PresentationPreferences.Form.allCases, id: \.self) { form in
                        PresentationChip(title: form.title, symbol: form.symbol, selected: form == preferences.form) { preferences.form = form }
                    }
                }
                Text(preferences.form.summary).font(style.font(16 * style.control)).fixedSize(horizontal: false, vertical: true)
            }
            row(L("Ler de onde")) {
                FlowWrapRow(spacing: 8, alignment: .leading) {
                    ForEach(PresentationSource.Kind.allCases, id: \.self) { kind in
                        PresentationChip(title: kind.title, symbol: kind.symbol, selected: model.source?.kind == kind) { model.panel = nil; model.onSource(kind) }
                    }
                }
            }
            row(L("Tamanho da letra")) {
                HStack(spacing: 10) {
                    PresentationChip(title: L("Menor", use: "text"), symbol: "minus") { preferences.stepText(-1) }
                        .disabled(preferences.text <= PresentationPreferences.textRange.lowerBound)
                    Text("\(Int((preferences.text * 100).rounded()))%").font(style.font(20 * style.control, .bold)).monospacedDigit().frame(minWidth: 72 * style.control)
                    PresentationChip(title: L("Maior", use: "text"), symbol: "plus") { preferences.stepText(1) }
                        .disabled(preferences.text >= PresentationPreferences.textRange.upperBound)
                }
            }
            row(L("Espaço entre as coisas")) { choices(PresentationPreferences.Spacing.allCases, preferences.spacing, \.title) { preferences.spacing = $0 } }
            row(L("Tipo de letra")) { choices(PresentationPreferences.Face.allCases, preferences.face, \.title) { preferences.face = $0 } }
            row(L("Cores")) { choices(PresentationPreferences.Colors.allCases, preferences.colors, \.title) { preferences.colors = $0 } }
            row(L("Movimento dos desenhos")) { choices(PresentationPreferences.Motion.allCases, preferences.motion, \.title) { preferences.motion = $0 } }
            row(L("Sem usar as mãos")) {
                FlowWrapRow(spacing: 8, alignment: .leading) {
                    PresentationChip(title: L("Ler em voz alta"), symbol: preferences.readsAloud ? "checkmark" : "speaker.wave.2", selected: preferences.readsAloud) { preferences.readsAloud.toggle() }
                    PresentationChip(title: L("Avançar sozinho"), symbol: preferences.advances ? "checkmark" : "play", selected: preferences.advances) { preferences.advances.toggle() }
                    PresentationChip(title: L("Abrir parando o mouse"), symbol: preferences.opensByResting ? "checkmark" : "cursorarrow.rays", selected: preferences.opensByResting) { preferences.opensByResting.toggle() }
                }
            }
            if !preferences.isDefault { PresentationChip(title: L("Voltar ao padrão"), symbol: "arrow.uturn.backward") { preferences.reset() } }
        }
        .foregroundStyle(style.palette.paperInk.color)
        .padding(26).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(style.font(17 * style.control, .semibold))
            content()
        }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private func choices<Value: Hashable>(_ values: [Value], _ current: Value, _ title: KeyPath<Value, String>,
                                          pick: @escaping (Value) -> Void) -> some View {
        FlowWrapRow(spacing: 8, alignment: .leading) {
            ForEach(values, id: \.self) { value in
                PresentationChip(title: value[keyPath: title], selected: value == current) { pick(value) }
            }
        }
    }
}
