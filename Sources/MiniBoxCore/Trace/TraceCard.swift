import SwiftUI

/// What opens beside the dot when the pointer rests on it: read the window in front, what the last readings concluded
/// and still ask, and the few actions used on marked text. Everything else is one step away, in the whole menu.
struct MiniBoxCenterTraceCard: View {
    static let width: CGFloat = 420
    /// Between the dot and the card, so the pointer crosses without closing it.
    static let gap: CGFloat = 6

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vetoProbe) private var probe
    @Environment(\.vetoWait) private var wait
    @State private var presented = false
    private var motion = VetoMotion()
    let model: MiniBoxCenterModel
    let showAll: () -> Void

    init(model: MiniBoxCenterModel, showAll: @escaping () -> Void) {
        self.model = model
        self.showAll = showAll
    }

    /// The actions of the card, from top to bottom. The arrows walk over these.
    struct Parts {
        var now: [Int] = [], main: Int?, ways: [Int] = [], recents: [Int] = [], tools: [Int] = [], last: Int?
        var order: [Int] { now + [main].compactMap { $0 } + ways + recents + tools + [last].compactMap { $0 } }
    }

    static func parts(_ actions: [MiniBoxCenterAction], face: MiniBoxCenterFace) -> Parts {
        var parts = Parts()
        parts.now = actions.indices.filter { actions[$0].id.hasPrefix("status.") }
        parts.main = actions.firstIndex { $0.id == face.clickID }
        parts.ways = actions.indices.filter { actions[$0].group.isEmpty && $0 != parts.main && !parts.now.contains($0) }
        parts.recents = actions.indices.filter { actions[$0].id.hasPrefix("recent.") }
        // Four on marked text, and the one that needs nothing marked at the end.
        let few = face.first.compactMap { id in actions.firstIndex { $0.id == id } }
        parts.tools = Array(few.prefix(4))
        parts.last = few.dropFirst(4).first
        return parts
    }

    static func move(_ hot: Int?, by key: UInt16, in order: [Int]) -> Int? {
        guard !order.isEmpty else { return nil }
        guard let place = hot.flatMap({ order.firstIndex(of: $0) }) else { return order.first }
        return order[(place + (key == 125 || key == 124 ? 1 : -1) + order.count) % order.count]
    }

    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    private func press(_ index: Int, @ViewBuilder _ label: (MiniBoxCenterAction, Bool) -> some View) -> some View {
        // The list can get shorter while the card is open.
        let action = model.actions.indices.contains(index) ? model.actions[index] : nil
        return Group {
            if let action {
                Button { model.onPick(index) } label: { label(action, model.hot == index).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .animation(motion.animation, value: model.hot == index)
                    .onHover { inside in if inside { model.hot = index } }
                    .accessibilityLabel(action.title).accessibilityHint(action.detail)
                    .accessibilityAddTraits(model.hot == index ? .isSelected : [])
            }
        }
    }

    private func icon(_ symbol: String, _ side: CGFloat) -> some View {
        Image(systemName: symbol).resizable().scaledToFit().frame(width: side * metrics.text, height: side * metrics.text)
    }

    private func tint(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control).fill(palette.focus.color.opacity(on ? 0.14 : 0))
    }

    private func hero(_ index: Int) -> some View {
        press(index) { action, hot in
            HStack(spacing: 14) {
                if let front = model.traceFront {
                    Image(nsImage: front.icon).resizable().scaledToFit().frame(width: 36 * metrics.text, height: 36 * metrics.text)
                } else { icon(action.symbol, 26) }
                VetoText(model.traceFront.map { L("Ler o ") + $0.name } ?? action.title, role: .title, id: "card.main")
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                VetoText(action.shortcut, role: .caption, id: "card.main.key", weight: .semibold)
            }
            .foregroundStyle(palette.onAction.color).padding(.horizontal, 16)
            .frame(height: 68 * metrics.text)
            .background {
                let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
                shape.fill(palette.action.color).overlay { shape.strokeBorder(palette.ink.color.opacity(hot ? 0.9 : 0), lineWidth: 2) }
            }
        }
    }

    private func line(_ index: Int, short: Bool = false) -> some View {
        press(index) { action, hot in
            HStack(spacing: 12) {
                icon(action.symbol, 18).foregroundStyle(palette.focus.color)
                VetoText(action.title, role: .secondary, id: "card." + action.id, weight: .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if !short { VetoText(action.shortcut, role: .caption, id: "card.key." + action.id).foregroundStyle(palette.quiet.color) }
            }
            .padding(.horizontal, 12).frame(height: 44 * metrics.text).background { tint(hot) }
        }
    }

    /// The conclusion and what it asks, without opening anything.
    private func recent(_ index: Int, isFirst: Bool) -> some View {
        press(index) { action, hot in
            VStack(alignment: .leading, spacing: 3) {
                VetoText(action.title, role: .secondary, id: "card." + action.id, weight: .semibold).lineLimit(isFirst ? 3 : 1)
                if isFirst, !action.ask.isEmpty {
                    VetoText(action.ask, role: .secondary, id: "card.ask." + action.id).foregroundStyle(palette.focus.color).lineLimit(3)
                }
                VetoText(action.detail, role: .caption, id: "card.detail." + action.id).foregroundStyle(palette.quiet.color).lineLimit(1)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8).background { tint(hot) }
        }
    }

    private func tool(_ index: Int) -> some View {
        press(index) { action, hot in
            VStack(spacing: 6) {
                icon(action.symbol, 20).foregroundStyle(palette.focus.color)
                VetoText(action.brief, role: .caption, id: "card." + action.id).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 64 * metrics.text).background { tint(hot) }
        }
    }

    private var all: some View {
        Button(action: showAll) {
            HStack(spacing: 12) {
                icon("square.grid.2x2", 18).foregroundStyle(palette.focus.color)
                VetoText(L("Todas as ações"), role: .secondary, id: "card.all", weight: .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).frame(height: 44 * metrics.text).contentShape(Rectangle())
        }.buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Todas as ações"), shortcut: "⌘F")
    }

    private func section(_ title: String, _ id: String) -> some View {
        VetoText(title, role: .caption, id: "card.section." + id, weight: .semibold).foregroundStyle(palette.quiet.color)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
    }

    private var rule: some View { palette.rule.color.frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6) }

    var body: some View {
        let parts = Self.parts(model.actions, face: model.face)
        let grown = presented || motion.animation == nil || wait != .live
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parts.now, id: \.self) { index in line(index) }
            if !parts.now.isEmpty { rule }
            if let main = parts.main { hero(main).padding(.bottom, 4) }
            ForEach(parts.ways, id: \.self) { index in line(index) }
            if !parts.recents.isEmpty {
                rule
                section(L("O que você já leu"), "read")
                ForEach(Array(parts.recents.enumerated()), id: \.element) { place, index in recent(index, isFirst: place == 0) }
            }
            if !parts.tools.isEmpty {
                rule
                section(L("Com o texto marcado"), "marked")
                HStack(spacing: 4) { ForEach(parts.tools, id: \.self) { index in tool(index) } }
            }
            rule
            HStack(spacing: 4) {
                if let last = parts.last { line(last, short: true) }
                all
            }
        }
        .foregroundStyle(palette.ink.color)
        .padding(12)
        .frame(width: Self.width * metrics.text)
        .background(palette.background.color)
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel).strokeBorder(palette.rule.color).allowsHitTesting(false) }
        .vetoMeasurements(probe)
        // One short fade that comes from the side of the dot.
        .offset(x: grown ? 0 : model.traceAnchor.x > 0.5 ? 10 : -10).opacity(grown ? 1 : 0)
        .onAppear { withAnimation(motion.animation == nil ? nil : .easeOut(duration: 0.14)) { presented = true } }
    }
}
