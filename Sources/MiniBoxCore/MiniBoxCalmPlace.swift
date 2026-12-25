import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

/// One header for every place: its name, what matters in it, and its tools.
/// In a narrow window the words of the tools leave first, then the summary. The name and the tools always stay.
public struct MiniBoxCalmPlaceHeader<Tools: View>: View {
    private let title: String
    private let long: String?
    private let short: String?
    private let tools: (Bool) -> Tools
    @Environment(\.miniboxScale) private var metrics

    /// `tools` receives whether its words fit.
    public init(_ title: String, long: String? = nil, short: String? = nil, @ViewBuilder tools: @escaping (Bool) -> Tools) {
        self.title = title
        self.long = long
        self.short = short ?? long
        self.tools = tools
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            line(long, named: true)
            line(short, named: true)
            line(short, named: false)
            line(nil, named: false)
        }
        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
        .frame(minHeight: metrics.controlHeight(Calm.buttonHeight))
    }

    private func line(_ summary: String?, named: Bool) -> some View {
        HStack(spacing: metrics.space(6)) {
            Text(title).font(metrics.font(Calm.title, weight: Calm.emphasis)).foregroundStyle(Calm.primary.color)
                .lineLimit(1).fixedSize(horizontal: named || summary != nil, vertical: true).accessibilityAddTraits(.isHeader)
            if let summary {
                Text(summary).monospacedDigit().lineLimit(1).fixedSize().contentTransition(.numericText())
                    .padding(.leading, metrics.space(4))
            }
            Spacer(minLength: metrics.space(8))
            tools(named)
        }
    }
}

/// A tool of a header: its symbol, and its word when there is room.
public struct MiniBoxCalmToolLabel: View {
    private let name: String
    private let symbol: String
    private let named: Bool
    @Environment(\.miniboxScale) private var metrics

    public init(_ name: String, _ symbol: String, named: Bool) { self.name = name; self.symbol = symbol; self.named = named }

    public var body: some View {
        let side = metrics.controlHeight(30)
        if named {
            HStack(spacing: metrics.space(6)) { Image(systemName: symbol); Text(name) }
                .fixedSize().padding(.horizontal, metrics.space(8)).frame(minHeight: side)
        } else {
            Image(systemName: symbol).frame(width: side, height: side)
        }
    }
}

/// The search of a place, at the top of its section or in its header.
public struct MiniBoxCalmSearchField: View {
    private let prompt: String
    @Binding private var text: String
    @FocusState private var focused: Bool
    @Environment(\.miniboxScale) private var metrics

    public init(_ prompt: String, text: Binding<String>) { self.prompt = prompt; _text = text }

    public var body: some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: "magnifyingglass").foregroundStyle(Calm.tertiary.color).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(Calm.tertiary.color))
                .textFieldStyle(.plain).foregroundStyle(Calm.primary.color).focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Calm.tertiary.color).contentShape(Rectangle()) }
                    .buttonStyle(.plain).miniBoxIconLabel(name: L("Limpar a busca"), shortcut: "Esc", side: .bottom)
            }
        }
        .font(metrics.font(Calm.caption))
        .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(34))
        .background(Calm.surface.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
        .overlay(RoundedRectangle(cornerRadius: Calm.rowRadius).strokeBorder(focused ? Calm.accent.color : Calm.hairline.color))
        .background {
            Button("") { focused = true }.keyboardShortcut("f", modifiers: .command).buttonStyle(.plain).opacity(0).accessibilityHidden(true)
        }
    }
}

/// The name of a group in a list, with how many it has.
public struct MiniBoxCalmGroupTitle: View {
    private let title: String
    private let count: Int?
    private let tint: Color
    @Environment(\.miniboxScale) private var metrics

    public init(_ title: String, count: Int? = nil, tint: Color = MiniBoxTheme.Calm.tertiary.color) { self.title = title; self.count = count; self.tint = tint }

    public var body: some View {
        HStack(spacing: metrics.space(6)) {
            Text(title).fontWeight(Calm.emphasis).foregroundStyle(tint)
            if let count { Text(count, format: .number).monospacedDigit().foregroundStyle(Calm.tertiary.color) }
        }
        .font(metrics.font(Calm.caption)).lineLimit(1).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// The button of a calm page. At rest it already reads as a button.
public struct MiniBoxCalmPageButton: ButtonStyle {
    private let primary: Bool
    private let quiet: Bool
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.isEnabled) private var enabled

    public init(primary: Bool = false, quiet: Bool = false) { self.primary = primary; self.quiet = quiet }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(metrics.font(Calm.caption, weight: primary ? Calm.emphasis : Calm.regular)).lineLimit(1)
            .foregroundStyle(primary ? Calm.onAccent.color : quiet ? Calm.secondary.color : Calm.primary.color)
            .padding(.horizontal, metrics.space(quiet ? 8 : 12)).frame(minHeight: metrics.controlHeight(30))
            .calmInteraction(pressed: configuration.isPressed, fill: quiet ? .clear : Calm.raised.color, primary: primary)
            .opacity(enabled ? 1 : 0.5)
    }
}
