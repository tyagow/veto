import AppKit
import SwiftUI

private typealias Ink = MiniBoxTheme.Panel

/// The big panel: two looks of the same thing, the enlarged widget, the question card and one bar at the bottom.
/// Only the scene moves. Text fades in at its final place and keeps its size.
struct MiniBoxPanelView: View {
    let model: MiniBoxPanelModel
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let layout = MiniBoxPanelLayout(size: proxy.size, text: metrics.text)
            ZStack(alignment: .topLeading) {
                Ink.room.color
                Group {
                    if model.design == .stage { PanelStage(model: model, layout: layout) } else { PanelBands(model: model, layout: layout) }
                }
                .opacity(model.navigator.isOpen ? 0 : 1)
                .allowsHitTesting(!model.navigator.isOpen)
                .accessibilityHidden(model.navigator.isOpen)
                if model.cards.isEmpty { PanelEmpty(model: model, layout: layout) } else { opening(layout) }
                if model.navigator.isOpen, let card = model.card {
                    PanelOpen(model: model, card: card, layout: layout)
                        .transition(.panelText)
                }
                if let question = model.question {
                    PanelQuestion(model: model, question: question, layout: layout)
                        .transition(.opacity.animation(MiniBoxTheme.Motion.fade))
                }
                PanelBar(model: model, layout: layout)
                    .frame(width: layout.size.width, height: layout.barHeight)
                    .offset(y: layout.stage.height)
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: model.navigator.widget)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: model.navigator.isOpen)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    /// The card grows to the whole monitor, and the text of the widget appears on it after that.
    private func opening(_ layout: MiniBoxPanelLayout) -> some View {
        let isOpen = model.navigator.isOpen
        let home = model.design == .stage ? layout.card(offset: 0)
            : layout.band(model.navigator.widget, chosen: model.navigator.widget, count: model.cards.count)
        let frame = isOpen ? layout.stage : home
        let fill = model.design == .stage ? Ink.card : Ink.palette(model.card?.tint ?? .amber).band
        return RoundedRectangle(cornerRadius: isOpen || model.design == .bands ? 0 : layout.p(26), style: .continuous)
            .fill(fill.color)
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .opacity(isOpen ? 1 : 0)
            .allowsHitTesting(false)
    }
}

private extension AnyTransition {
    /// Text never slides. It waits for the scene and then appears in place.
    static var panelText: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.1)),
                    removal: .opacity.animation(.easeOut(duration: 0.06)))
    }
}

private extension View {
    func place(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height, alignment: .topLeading).offset(x: rect.minX, y: rect.minY)
    }
}

/// The colours of the text of a widget in one of the two looks.
private struct PanelColors {
    let name, text, quiet, rowFill, rowInk: Color

    init(_ tint: MiniBoxPanelTint, _ design: MiniBoxPanelDesign) {
        let palette = Ink.palette(tint)
        if design == .stage {
            name = palette.bright.color
            text = Ink.text.color
            quiet = Ink.quiet.color
            rowFill = palette.bright.color
            rowInk = Ink.dark.color
        } else {
            name = palette.ink.color
            text = palette.ink.color
            quiet = palette.ink.color
            rowFill = palette.ink.color
            rowInk = palette.band.color
        }
    }
}

// MARK: - Palco

private struct PanelStage: View {
    let model: MiniBoxPanelModel
    let layout: MiniBoxPanelLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let chosen = model.navigator.widget
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                let offset = MiniBoxPanelLayout.offset(of: index, chosen: chosen, count: model.cards.count)
                shape(card, index: index, offset: offset)
            }
            if let card = model.card {
                let frame = layout.card(offset: 0)
                let inner = frame.insetBy(dx: layout.p(34), dy: layout.p(34))
                PanelFront(model: model, card: card, layout: layout, colors: PanelColors(card.tint, .stage), phrase: 78, height: inner.height)
                    .place(inner)
                    .id(card.id)
                    .transition(.panelText)
            }
        }
    }

    private func shape(_ card: MiniBoxPanelModel.Card, index: Int, offset: Int) -> some View {
        let side = offset.signum()
        let frame = layout.card(offset: side)
        let isFront = offset == 0
        let shape = RoundedRectangle(cornerRadius: layout.p(26), style: .continuous)
        return shape
            .fill((isFront ? Ink.card : Ink.sideCard).color)
            .overlay(shape.strokeBorder(Ink.line.color, lineWidth: 1))
            .overlay(alignment: side < 0 ? .topLeading : .topTrailing) {
                VStack(alignment: side < 0 ? .leading : .trailing, spacing: 0) {
                    Text(card.name).font(.panel(layout.big(36), .bold)).foregroundStyle(Ink.palette(card.tint).bright.color)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text(card.content.number).font(.panel(layout.big(layout.isTall ? 130 : 210), .heavy)).foregroundStyle(Ink.text.color)
                        .monospacedDigit().minimumScaleFactor(0.5)
                }
                .lineLimit(1)
                .frame(maxWidth: frame.width - layout.sideOverlap - layout.p(layout.isTall ? 64 : 46), alignment: side < 0 ? .leading : .trailing)
                .padding(layout.p(32))
                .opacity(isFront ? 0 : 1)
            }
            .frame(width: frame.width, height: frame.height)
            .rotation3DEffect(.degrees(layout.isTall || isFront || reduceMotion ? 0 : Double(-side) * 26), axis: (0, 1, 0),
                              anchor: side < 0 ? .trailing : .leading, perspective: 0.45)
            .modifier(PanelLean(hand: model.hand, side: side, amount: layout.p(30)))
            .offset(x: frame.minX, y: frame.minY)
            .opacity(abs(offset) > 1 ? 0 : 1)
            .zIndex(Double(-abs(offset)))
            .contentShape(Rectangle())
            .onTapGesture { if isFront { model.send(.enter) } else { model.pick(widget: index) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(card.name): \(card.content.phrase)")
            .accessibilityAddTraits(.isButton)
            .accessibilityHidden(isFront)
    }
}

/// The card on the side of the lean comes closer, so the hand feels the answer before the choice moves.
private struct PanelLean: ViewModifier {
    let hand: MiniBoxPanelHand
    let side: Int
    let amount: CGFloat

    func body(content: Content) -> some View {
        let x = hand.lean.x
        let pull = x * Double(side) > 0 ? CGFloat(abs(x)) * amount : 0
        content.offset(x: CGFloat(-side) * pull)
    }
}

// MARK: - Faixas

private struct PanelBands: View {
    let model: MiniBoxPanelModel
    let layout: MiniBoxPanelLayout

    var body: some View {
        let chosen = model.navigator.widget
        ZStack(alignment: .topLeading) {
            ForEach(Array(model.cards.enumerated()), id: \.element.id) { index, card in
                band(card, index: index, isChosen: index == chosen)
            }
            if let card = model.card {
                let frame = layout.band(chosen, chosen: chosen, count: model.cards.count)
                let inner = CGRect(x: frame.minX + layout.p(36), y: frame.minY + layout.p(40),
                                   width: min(frame.width - layout.p(72), layout.p(1240)), height: frame.height - layout.p(60))
                PanelFront(model: model, card: card, layout: layout, colors: PanelColors(card.tint, .bands), phrase: 116, height: inner.height)
                    .place(inner)
                    .id(card.id)
                    .transition(.panelText)
            }
        }
    }

    private func band(_ card: MiniBoxPanelModel.Card, index: Int, isChosen: Bool) -> some View {
        let frame = layout.band(index, chosen: model.navigator.widget, count: model.cards.count)
        let palette = Ink.palette(card.tint)
        let stack = layout.isTall ? AnyLayout(HStackLayout(spacing: layout.p(20))) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return palette.band.color
            .overlay(alignment: .topLeading) {
                stack {
                    Text(card.name).font(.panel(layout.big(32), .bold))
                    Spacer(minLength: 0)
                    Text(card.content.number).font(.panel(layout.big(layout.isTall ? 110 : 170), .heavy)).monospacedDigit().minimumScaleFactor(0.45)
                }
                .lineLimit(1)
                .foregroundStyle(palette.ink.color)
                .padding(.horizontal, layout.p(36)).padding(.vertical, layout.p(layout.isTall ? 16 : 40))
                .opacity(isChosen ? 0 : 1)
            }
            .frame(width: frame.width + 1, height: frame.height + (layout.isTall ? 1 : 0))
            .clipped()
            .contentShape(Rectangle())
            .offset(x: frame.minX, y: frame.minY)
            .onTapGesture { if isChosen { model.send(.enter) } else { model.pick(widget: index) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(card.name): \(card.content.phrase)")
            .accessibilityAddTraits(.isButton)
            .accessibilityHidden(isChosen)
    }
}

// MARK: - The chosen widget

private struct PanelFront: View {
    let model: MiniBoxPanelModel
    let card: MiniBoxPanelModel.Card
    let layout: MiniBoxPanelLayout
    let colors: PanelColors
    let phrase: CGFloat
    let height: CGFloat

    private var headerHeight: CGFloat { layout.t(40) + layout.big(phrase * 1.12) + layout.t(38) + layout.p(36) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(card.name).font(.panel(layout.t(30), .bold)).foregroundStyle(colors.name)
                    .frame(height: layout.t(40), alignment: .leading)
                Text(card.content.phrase).font(.panel(layout.big(phrase), .heavy)).foregroundStyle(colors.text)
                    .minimumScaleFactor(0.45)
                    .frame(height: layout.big(phrase * 1.12), alignment: .leading)
                Text(card.content.note).font(.panel(layout.t(26), .medium)).foregroundStyle(colors.quiet)
                    .frame(height: layout.t(38), alignment: .leading)
            }
            .lineLimit(1)
            .padding(.horizontal, layout.p(22))
            .frame(height: headerHeight, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { model.send(.enter) }
            PanelRows(model: model, lines: card.content.lines, layout: layout, colors: colors, height: height - headerHeight)
        }
    }
}

private struct PanelRows: View {
    let model: MiniBoxPanelModel
    let lines: [MiniBoxPanelLine]
    let layout: MiniBoxPanelLayout
    let colors: PanelColors
    let height: CGFloat

    var body: some View {
        let rows = layout.rows(in: height)
        let chosen = model.navigator.line
        let start = MiniBoxPanelLayout.pageStart(line: chosen, rows: rows)
        let page = Array(lines.enumerated().dropFirst(start).prefix(rows))
        ZStack(alignment: .topLeading) {
            if !page.isEmpty {
                PanelRowLight(hand: model.hand, color: colors.rowFill, layout: layout, row: chosen - start, last: page.count - 1,
                              isQuiet: model.navigator.isReading)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(page, id: \.element.id) { index, line in row(line, index: index, isChosen: index == chosen) }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if lines.count > rows {
                Text(L("\(chosen + 1) de \(lines.count)")).font(.panel(layout.t(20), .semibold)).monospacedDigit()
                    .foregroundStyle(colors.quiet).offset(y: layout.t(26)).padding(.trailing, layout.p(22))
            }
        }
    }

    private func row(_ line: MiniBoxPanelLine, index: Int, isChosen: Bool) -> some View {
        let isLit = isChosen && !model.navigator.isReading
        return Button { model.pick(line: index) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(line.title).font(.panel(layout.t(29), .semibold)).foregroundStyle(isLit ? colors.rowInk : colors.text)
                Text(line.detail).font(.panel(layout.t(23), .medium)).foregroundStyle(isLit ? colors.rowInk : colors.quiet)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, layout.p(22))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: layout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The light behind the chosen line. The lines keep their place; the light slides and leans with the hand.
private struct PanelRowLight: View {
    let hand: MiniBoxPanelHand
    let color: Color
    let layout: MiniBoxPanelLayout
    let row: Int
    let last: Int
    let isQuiet: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lean = -hand.lean.y
        let canLean = lean < 0 ? row > 0 : row < last
        let shape = RoundedRectangle(cornerRadius: layout.p(14), style: .continuous)
        Group {
            if isQuiet { shape.strokeBorder(color, lineWidth: layout.p(2)) } else { shape.fill(color) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: layout.rowHeight - layout.p(8))
        .offset(y: CGFloat(row) * layout.rowHeight + layout.p(4))
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: row)
        // Less than the empty edge of the line, so that the light never uncovers the text.
        .offset(y: canLean ? CGFloat(lean) * layout.p(9) : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The enlarged widget

private struct PanelOpen: View {
    let model: MiniBoxPanelModel
    let card: MiniBoxPanelModel.Card
    let layout: MiniBoxPanelLayout
    @Environment(\.miniboxScale) private var metrics
    @FocusState private var isTyping: Bool

    var body: some View {
        let colors = PanelColors(card.tint, model.design)
        // The text is always light on dark, also when the list is on a bright band.
        let textColors = PanelColors(card.tint, .stage)
        let list = layout.openList
        let text = layout.openText
        ZStack(alignment: .topLeading) {
            if model.design == .bands { Ink.card.color.place(layout.openPane).accessibilityHidden(true) }
            Text(card.name).font(.panel(layout.t(32), .bold)).foregroundStyle(colors.name)
                .offset(x: list.minX + layout.p(22), y: layout.p(48))
            PanelRows(model: model, lines: card.content.lines, layout: layout, colors: colors, height: list.height).place(list)
            divider(textColors, list: list, text: text)
            if let line = model.line {
                reading(line, textColors).place(text)
            }
        }
    }

    /// Lit while up and down move the text.
    private func divider(_ colors: PanelColors, list: CGRect, text: CGRect) -> some View {
        let isLit = model.navigator.isReading
        let frame = layout.isTall
            ? CGRect(x: list.minX, y: text.minY - layout.p(26), width: list.width, height: layout.p(isLit ? 5 : 2))
            : CGRect(x: text.minX - layout.p(44), y: text.minY, width: layout.p(isLit ? 5 : 2), height: text.height)
        return Rectangle().fill(colors.rowFill.opacity(isLit ? 1 : 0.3)).place(frame).accessibilityHidden(true)
    }

    private func reading(_ line: MiniBoxPanelLine, _ colors: PanelColors) -> some View {
        VStack(alignment: .leading, spacing: layout.p(22)) {
            Text(line.title).font(.panel(layout.big(50), .bold)).foregroundStyle(colors.text)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) {
                MiniBoxMarkdownView(markdown: line.reading.isEmpty ? line.detail : line.reading, accent: colors.name)
                    .environment(\.miniboxScale, metrics.scaledText(by: layout.unit * 2.2))
                    .foregroundStyle(colors.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PanelScrollBridge(request: model.scroll.count, step: CGFloat(model.scroll.step) * layout.p(150)) {
                        if model.canScroll != $0 { model.canScroll = $0 }
                    })
            }
            .scrollIndicators(.automatic)
            .id(line.id)
            foot(line, colors)
        }
    }

    /// What the line offers stays at the bottom, at one place, however long the text is.
    @ViewBuilder private func foot(_ line: MiniBoxPanelLine, _ colors: PanelColors) -> some View {
        if let result = model.result {
            Text(result).font(.panel(layout.t(26), .semibold)).foregroundStyle(colors.text)
                .lineLimit(2).accessibilityAddTraits(.updatesFrequently)
        }
        if let move = line.move {
            HStack(spacing: layout.p(16)) {
                if case let .write(hint, _) = move.kind { field(hint) }
                Button { model.send(.enter) } label: {
                    Label(model.isListening ? L("Parar e conferir") : move.title, systemImage: model.isListening ? "stop.fill" : move.symbol)
                        .font(.panel(layout.t(26), .semibold)).lineLimit(1)
                        .foregroundStyle(colors.rowInk)
                        .padding(.horizontal, layout.p(26))
                        .frame(height: layout.p(20) + layout.t(44))
                        .background(RoundedRectangle(cornerRadius: layout.p(12), style: .continuous).fill(colors.rowFill))
                }
                .buttonStyle(.plain)
                .miniBoxTooltip(L("Enter, clique ou pinça"))
            }
        }
    }

    private func field(_ hint: String) -> some View {
        TextField("", text: Binding(get: { model.draft }, set: { model.draft = $0 }),
                  prompt: Text(hint).foregroundStyle(Ink.quiet.color))
            .textFieldStyle(.plain)
            .font(.panel(layout.t(26), .medium))
            .foregroundStyle(Ink.text.color)
            .focused($isTyping)
            .onSubmit { model.sendDraft() }
            .padding(.horizontal, layout.p(22))
            .frame(height: layout.p(20) + layout.t(44))
            .background(RoundedRectangle(cornerRadius: layout.p(12), style: .continuous).fill(Ink.dark.color))
            .overlay(RoundedRectangle(cornerRadius: layout.p(12), style: .continuous)
                .strokeBorder(isTyping ? Ink.text.color : Ink.line.color, lineWidth: layout.p(2)))
    }
}

/// Moves the text of the enlarged view one step, and tells if there is more text than room.
private struct PanelScrollBridge: NSViewRepresentable {
    let request: Int
    let step: CGFloat
    let onOverflow: @MainActor (Bool) -> Void

    final class Probe: NSView {
        var last = 0
        var onOverflow: @MainActor (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            measure()
        }

        override func layout() {
            super.layout()
            measure()
        }

        func measure() {
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil, let scroll = enclosingScrollView, let text = scroll.documentView else { return }
                onOverflow(text.frame.height > scroll.contentView.bounds.height + 4)
            }
        }

        func move(_ step: CGFloat) {
            guard let scroll = enclosingScrollView, let text = scroll.documentView else { return }
            let clip = scroll.contentView
            let room = max(0, text.frame.height - clip.bounds.height)
            let y = max(0, min(room, clip.bounds.origin.y + (text.isFlipped ? step : -step)))
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
                clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: y))
            }
            scroll.reflectScrolledClipView(clip)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.last = request
        probe.onOverflow = onOverflow
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.onOverflow = onOverflow
        probe.measure()
        guard probe.last != request else { return }
        probe.last = request
        probe.move(step)
    }
}

// MARK: - The question

private struct PanelQuestion: View {
    let model: MiniBoxPanelModel
    let question: MiniBoxPanelQuestion
    let layout: MiniBoxPanelLayout

    var body: some View {
        let isRow = question.choices.count == 1 && !layout.isTall
        let stack = isRow ? AnyLayout(HStackLayout(spacing: layout.p(18))) : AnyLayout(VStackLayout(spacing: layout.p(12)))
        ZStack {
            Ink.room.color.opacity(0.72).onTapGesture { model.send(.back) }
            VStack(alignment: .leading, spacing: 0) {
                Text(question.title).font(.panel(layout.big(50), .bold)).foregroundStyle(Ink.text.color).lineLimit(3)
                if !question.consequence.isEmpty {
                    Text(question.consequence).font(.panel(layout.t(28), .medium)).foregroundStyle(Ink.quiet.color)
                        .lineLimit(5).padding(.top, layout.p(14))
                }
                stack {
                    option(question.dismiss, index: 0)
                    ForEach(Array(question.choices.enumerated()), id: \.element.id) { index, choice in option(choice.title, index: index + 1) }
                }
                .padding(.top, layout.p(38))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(layout.p(52))
            .frame(width: min(layout.size.width - layout.p(80), layout.p(940)), alignment: .leading)
            .background(RoundedRectangle(cornerRadius: layout.p(22), style: .continuous).fill(Ink.card.color))
            .overlay(RoundedRectangle(cornerRadius: layout.p(22), style: .continuous).strokeBorder(Ink.line.color, lineWidth: layout.p(1.5)))
        }
        .frame(width: layout.size.width, height: layout.stage.height)
        .accessibilityAddTraits(.isModal)
    }

    private func option(_ title: String, index: Int) -> some View {
        let isChosen = model.navigator.choice == index
        let amber = Ink.palette(.amber).bright.color
        let shape = RoundedRectangle(cornerRadius: layout.p(14), style: .continuous)
        return Button { model.pick(choice: index) } label: {
            Text(title).font(.panel(layout.t(30), .bold)).lineLimit(2)
                .foregroundStyle(isChosen ? Ink.dark.color : Ink.text.color)
                .padding(.horizontal, layout.p(28))
                .frame(maxWidth: .infinity, minHeight: layout.optionHeight(count: question.choices.count + 1))
                .background(shape.fill(isChosen ? amber : Ink.control.color))
                .overlay(shape.strokeBorder(isChosen ? amber : Ink.line.color, lineWidth: layout.p(3)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Nothing was chosen. The panel says what to do, and Enter does it.
private struct PanelEmpty: View {
    let model: MiniBoxPanelModel
    let layout: MiniBoxPanelLayout

    var body: some View {
        VStack(spacing: layout.p(22)) {
            Text(L("O painel está vazio.")).font(.panel(layout.big(60), .bold)).foregroundStyle(Ink.text.color)
            Text(L("Aperte Enter, ou clique em Personalizar, e escolha o que aparece.")).font(.panel(layout.t(28), .medium)).foregroundStyle(Ink.quiet.color)
        }
        .multilineTextAlignment(.center)
        .frame(width: layout.size.width, height: layout.stage.height)
        .contentShape(Rectangle())
        .onTapGesture { model.customize() }
    }
}

// MARK: - The bar

private struct PanelBar: View {
    let model: MiniBoxPanelModel
    let layout: MiniBoxPanelLayout

    var body: some View {
        Group {
            if layout.isBarStacked {
                VStack(spacing: layout.p(14)) {
                    HStack(spacing: layout.p(24)) {
                        sign
                        Spacer(minLength: 0)
                        help.lineLimit(2).multilineTextAlignment(.trailing)
                    }
                    HStack(spacing: layout.p(10)) {
                        Spacer(minLength: 0)
                        controls
                    }
                }
            } else {
                HStack(spacing: layout.p(10)) {
                    sign
                    Spacer(minLength: layout.p(12))
                    help.lineLimit(1)
                    Spacer(minLength: layout.p(12))
                    controls
                }
            }
        }
        .padding(.horizontal, layout.p(28))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.bar.color)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line.color).frame(height: 1) }
    }

    private var sign: some View { PanelSign(hand: model.hand, isOpen: model.navigator.isOpen, layout: layout) }

    private var help: some View { Text(hint).font(.panel(layout.t(18), .medium)).foregroundStyle(Ink.quiet.color) }

    @ViewBuilder private var controls: some View {
        ForEach(MiniBoxPanelDesign.allCases, id: \.self) { design in
            button(design.name, symbol: design.symbol, tip: L("Desenho \(design.name) · Tab"), isOn: model.design == design) { model.design = design }
        }
        Rectangle().fill(Ink.line.color).frame(width: 1, height: layout.t(26)).padding(.horizontal, layout.p(4))
        button(L("Personalizar"), symbol: "slider.horizontal.3", tip: L("Escolher o que aparece e a ordem · P")) { model.customize() }
        button(L("Monitor"), symbol: "display.2", tip: L("Escolher o monitor · M")) { model.onMonitor() }
        button(L("Câmera"), symbol: model.hand.isCameraOn ? "video.fill" : "video.slash.fill",
               tip: model.hand.isCameraOn ? L("Desligar a câmera · C") : L("Ligar a câmera · C"), isOn: model.hand.isCameraOn) { model.onCamera() }
        button(L("Fechar"), symbol: "xmark", tip: L("Fechar o painel · Esc na primeira tela")) { model.onLeave() }
    }

    private var hint: String {
        if model.question != nil { return L("✌️ escolhe · 👌 confirma · ✊ volta") }
        if model.navigator.isReading { return L("✌️ cima e baixo: move o texto · esquerda: lista") }
        if model.navigator.isOpen { return model.canScroll ? L("✌️ cima e baixo: lista · direita: texto · ✊ volta") : L("✌️ cima e baixo: lista · 👌 usa · ✊ volta") }
        return L("✌️ move: escolhe · 👌 aumenta · ✊ fecha")
    }

    private func button(_ name: String, symbol: String, tip: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: layout.p(8), style: .continuous)
        return Button(action: action) {
            HStack(spacing: layout.p(8)) {
                Image(systemName: symbol)
                Text(name)
            }
            .font(.panel(layout.t(18), .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(isOn ? Ink.text.color : Ink.quiet.color)
            .padding(.horizontal, layout.p(13))
            .frame(minWidth: 28, minHeight: max(28, layout.p(8) + layout.t(32)))
            .background(shape.fill(isOn ? Ink.control.color : Ink.bar.color))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .miniBoxTooltip(tip)
    }
}

/// Direction, speed and state of the hand, always at the same place.
private struct PanelSign: View {
    let hand: MiniBoxPanelHand
    let isOpen: Bool
    let layout: MiniBoxPanelLayout

    var body: some View {
        let reading = hand.steering
        let side = layout.p(20) + layout.t(36)
        let travel = side * 0.33
        let tint = hand.isCameraOn ? MiniBoxSpatialHandMenuView.steeringTint(reading.phase) : Ink.quiet.color
        let words = Self.words(hand, isOpen: isOpen)
        let progress = max(hand.pinch >= 0.22 ? hand.pinch : 0, hand.fist)
        HStack(spacing: layout.p(14)) {
            ZStack {
                Circle().fill(Ink.control.color)
                Circle().strokeBorder(Ink.line.color, lineWidth: layout.p(3))
                Circle().inset(by: layout.p(1.5)).trim(from: 0, to: progress).rotation(.degrees(-90))
                    .stroke(hand.fist > 0 ? Ink.palette(.coral).bright.color : MiniBoxTheme.signalGreen, lineWidth: layout.p(4))
                Circle().fill(tint).frame(width: side * 0.26)
                    .offset(x: reading.phase == .off ? 0 : CGFloat(reading.x) * travel, y: reading.phase == .off ? 0 : CGFloat(-reading.y) * travel)
                    .opacity(reading.phase == .off ? 0.4 : 1)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(words.title).font(.panel(layout.t(20), .bold)).foregroundStyle(Ink.text.color)
                Text(words.detail).font(.panel(layout.t(17), .medium)).foregroundStyle(Ink.quiet.color).monospacedDigit()
            }
            .lineLimit(1)
            .frame(width: layout.t(290), alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    static func words(_ hand: MiniBoxPanelHand, isOpen: Bool) -> (title: String, detail: String) {
        if let problem = hand.problem { return (L("Sem câmera"), problem) }
        guard hand.isCameraOn else { return (L("Câmera desligada"), L("Use as setas ou o mouse")) }
        if hand.fist > 0 { return (isOpen ? L("Voltando…") : L("Fechando…"), L("Segure o punho mais um pouco")) }
        if hand.pinch >= 0.22 { return (L("Confirmando…"), L("Segure a pinça")) }
        return (MiniBoxSpatialHandMenuView.steeringWord(hand.steering),
                MiniBoxSpatialHandMenuView.steeringDetail(hand.steering, handDetected: hand.isSeen))
    }
}

private extension Font {
    /// The layout already applied the reading scale and the size of the monitor.
    static func panel(_ size: CGFloat, _ weight: Font.Weight) -> Font { MiniBoxScaleMetrics().font(size, weight: weight) }
}
