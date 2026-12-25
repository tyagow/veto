import AppKit
import MiniBoxCore
import SwiftUI

extension PresentationPreferences {
    /// Where the presentation is. It is separate from how the subjects come: every form works in every place.
    package enum Place: String, CaseIterable { case full, window, side, spread
        package var title: String { switch self { case .full: L("Tela cheia"); case .window: L("Janela"); case .side: L("Ao lado"); case .spread: L("Espalhadas") } }
        package var summary: String {
            switch self {
            case .full: L("Cobre a tela inteira.")
            case .window: L("Uma janela. Arraste e mude o tamanho: ela abre do mesmo jeito na próxima vez.")
            case .side: L("Uma coluna na borda. O que você estava fazendo continua à vista.")
            case .spread: L("Cada assunto na sua própria janela. Elas abrem sozinhas, uma por vez.")
            }
        }
        var symbol: String {
            switch self { case .full: "rectangle.inset.filled"; case .window: "macwindow"; case .side: "sidebar.right"; case .spread: "rectangle.3.group" }
        }
    }
}

/// Where each window goes on one display. Pure math in the coordinates of AppKit, where up is more.
package enum PresentationPlacement {
    static let least = CGSize(width: 560, height: 440), leastCard = CGSize(width: 280, height: 190)
    private static let edge: CGFloat = 20, gap: CGFloat = 16

    /// A part of the display, so the same choice works on another one.
    static func share(of frame: CGRect, in screen: CGRect) -> CGRect {
        guard screen.width > 0, screen.height > 0 else { return .zero }
        return CGRect(x: (frame.minX - screen.minX) / screen.width, y: (frame.minY - screen.minY) / screen.height,
                      width: frame.width / screen.width, height: frame.height / screen.height)
    }

    static func window(_ saved: CGRect?, on screen: CGRect) -> CGRect {
        let size = CGSize(width: min(1_180, max(760, screen.width * 0.62)), height: min(860, max(560, screen.height * 0.74)))
        let frame = saved.map { CGRect(x: screen.minX + $0.minX * screen.width, y: screen.minY + $0.minY * screen.height, width: $0.width * screen.width, height: $0.height * screen.height) }
            ?? CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
        return MiniBoxWindowPlacement.fit(frame.integral, on: screen, minimum: least)
    }

    /// The whole height of the display, on one edge.
    static func side(_ share: CGFloat?, isLeft: Bool, on screen: CGRect) -> CGRect {
        let width = min(screen.width, max(least.width, (share.map { $0 * screen.width } ?? min(680, screen.width * 0.38)))).rounded()
        return CGRect(x: isLeft ? screen.minX : screen.maxX - width, y: screen.minY, width: width, height: screen.height)
    }

    /// The conclusion, above the windows of the subjects. Large letters need more room.
    package static func conclusion(text: CGFloat, on screen: CGRect) -> CGRect {
        let width = min(screen.width - 2 * edge, 1_040), height = min(screen.height * 0.25, 206 * pow(max(1, text), 0.6)).rounded()
        return CGRect(x: (screen.midX - width / 2).rounded(), y: screen.maxY - edge - height, width: width, height: height)
    }

    /// The place nearest to the window in the reader's hand.
    package static func nearest(_ frame: CGRect, in places: [CGRect]) -> Int? {
        places.indices.min { hypot(places[$0].midX - frame.midX, places[$0].midY - frame.midY) < hypot(places[$1].midX - frame.midX, places[$1].midY - frame.midY) }
    }

    /// Where a new window starts: it comes up from the tools, and pushes the others while it rises.
    package static func start(of place: CGRect, from base: CGRect) -> CGRect {
        place.offsetBy(dx: ((base.midX - place.midX) * 0.3).rounded(), dy: -min(180, place.height * 0.4).rounded())
    }

    /// The tools, in one bar at the bottom of the display.
    package static func tools(_ style: PresentationStyle, on screen: CGRect) -> CGRect {
        let width = min(screen.width - 2 * edge, 900 * style.control).rounded(), height = PresentationLayout(size: CGSize(width: width, height: 100), style: style.forTools).bar.height
        return CGRect(x: (screen.midX - width / 2).rounded(), y: screen.minY + edge, width: width, height: height)
    }

    /// One place for each subject, from left to right and down, between the conclusion and the tools. Of all the grids, the one with the
    /// largest windows that are a little wider than high. `total` is how many there will be: the size is the one for all
    /// of them from the start, so a new window moves the others and never changes their words.
    package static func cards(_ count: Int, of total: Int? = nil, under top: CGRect, over base: CGRect, on screen: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        let total = max(count, total ?? count)
        let area = CGRect(x: screen.minX + edge, y: base.maxY + gap, width: screen.width - 2 * edge, height: top.minY - base.maxY - 2 * gap)
        // A large display gets larger windows, not more empty space.
        let largest = CGSize(width: max(620, screen.width * 0.3), height: max(580, screen.height * 0.56))
        func size(_ columns: Int) -> CGSize {
            let rows = CGFloat((total + columns - 1) / columns), across = CGFloat(columns)
            return CGSize(width: min(largest.width, (area.width - gap * (across - 1)) / across), height: min(largest.height, (area.height - gap * (rows - 1)) / rows))
        }
        func score(_ size: CGSize) -> CGFloat { min(size.width, size.height * 1.3) }
        // Of two equal ones, the one with fewer rows: it is read from left to right.
        let columns = (1...total).max { score(size($0)) <= score(size($1)) } ?? 1, size = size(columns)
        let rows = CGFloat((count + columns - 1) / columns), above = (area.height - rows * (size.height + gap) + gap) / 2
        return (0..<count).map { index in
            let row = index / columns, inRow = min(columns, count - row * columns), wide = CGFloat(inRow) * (size.width + gap) - gap
            return CGRect(x: area.midX - wide / 2 + CGFloat(index % columns) * (size.width + gap), y: area.maxY - above - CGFloat(row + 1) * size.height - CGFloat(row) * gap,
                          width: size.width, height: size.height).integral
        }
    }
}

extension PresentationStyle {
    /// The tools in a window of their own keep one size on every display.
    var forTools: PresentationStyle {
        var style = self
        style.tools = .alone; style.least = 0.82; style.border = 22
        return style
    }
    /// A page with its tools somewhere else.
    var withoutTools: PresentationStyle {
        var style = self
        style.tools = .elsewhere
        return style
    }
}

// MARK: - One subject in its own window

struct PresentationCard: Equatable, Identifiable {
    var window: PresentationScreen.Window
    /// Its place among the others, from 1. A closed window does not change the numbers.
    var number: Int
    var id: Int { window.theme.id }
}

/// A subject in a window of its own: the sentence, and its points under it. All of it stays until the reader closes it; a
/// click opens the subject, with the words it came from.
struct PresentationCardView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: PresentationStageModel
    let card: PresentationCard
    let family: [PresentationScreen.Window]
    let onClose: () -> Void
    @State private var engine: PresentationEngine
    @State private var isMoving = true

    init(model: PresentationStageModel, card: PresentationCard, family: [PresentationScreen.Window], engine: PresentationEngine = PresentationEngine(), onClose: @escaping () -> Void) {
        self.model = model
        self.card = card
        self.family = family
        self.onClose = onClose
        _engine = State(initialValue: engine)
    }

    /// Its header already leaves room above the words.
    static func style(_ style: PresentationStyle) -> PresentationStyle {
        var style = style
        style.border = 32
        return style.withoutTools
    }

    static func screen(_ model: PresentationStageModel, _ card: PresentationCard, _ family: [PresentationScreen.Window]) -> PresentationScreen {
        PresentationScreen(layer: .theme, windows: [card.window], family: family, selected: card.id, beat: 0, picture: model.look)
    }

    private struct Change: Equatable { var card: PresentationCard, hasSight: Bool, style: PresentationStyle }

    var body: some View {
        let style = Self.style(model.preferences.style(global: metrics.text, reduceMotion: reduceMotion)), screen = Self.screen(model, card, family)
        let surface = PresentationEngine.surface(of: card.window, among: family, style.palette)
        VStack(spacing: 0) {
            header(surface, style)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !model.isShown || !isMoving)) { time in
                Canvas { context, size in
                    engine.show(screen, style: style)
                    engine.advance(to: time.date, size: size)
                    engine.draw(in: context)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.openCard(card) }
            .accessibilityElement()
            .accessibilityLabel(([card.window.beats.first?.text ?? ""] + card.window.theme.items.map(\.said)).filter { !$0.isEmpty }.joined(separator: " "))
            .accessibilityAction { model.openCard(card) }
        }
        .background(surface.fill.color)
        .environment(\.presentationStyle, style)
        .environment(\.colorScheme, style.palette.isLight ? .light : .dark)
        .task(id: Change(card: card, hasSight: model.hasSight, style: style)) {
            isMoving = true
            // The drawing ends its movement and then rests: several windows that move for nothing would tire and cost.
            try? await Task.sleep(for: style.motion == .full ? .seconds(6) : .milliseconds(700))
            if !Task.isCancelled { isMoving = false }
        }
    }

    private func header(_ surface: MiniBoxTheme.PresentationPalette.Surface, _ style: PresentationStyle) -> some View {
        let size = 17 * style.control, ink = surface.ink.color
        return HStack(spacing: 8) {
            Text("\(card.number)").font(style.font(size * 0.9, .bold)).monospacedDigit().foregroundStyle(surface.onInk.color)
                .frame(width: size * 1.6, height: size * 1.6).background(ink, in: Circle()).accessibilityHidden(true)
            Text(card.window.theme.title).font(style.font(size, .semibold)).lineLimit(1).truncationMode(.tail).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            icon("arrow.up.left.and.arrow.down.right", L("Abrir este assunto, com o texto de onde veio"), size, ink) { model.openCard(card) }
            icon("xmark", L("Fechar esta janela"), size, ink, action: onClose)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 4).frame(height: size * 2.6)
    }

    private func icon(_ symbol: String, _ name: String, _ size: CGFloat, _ ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(style(size)).foregroundStyle(ink.opacity(0.62)).frame(width: size * 2.1, height: size * 2.1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
        .miniBoxIconLabel(name: name)
    }

    private func style(_ size: CGFloat) -> Font { PresentationStyle().font(size * 0.85, .semibold) }
}
