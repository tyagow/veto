import Foundation

/// One piece of the big panel. It says what it shows; the panel draws it, moves it and reads the hand.
@MainActor
public protocol MiniBoxPanelWidget: AnyObject {
    /// Stays the same between builds, such as `radar`.
    var id: String { get }
    /// One or two words, such as "Radar".
    var name: String { get }
    var symbol: String { get }
    var tint: MiniBoxPanelTint { get }
    /// True for a widget that waits in "Personalizar" until the person puts it in the panel.
    var startsHidden: Bool { get }
    /// What the widget shows now. The panel calls it often, so it only reads what is already in memory.
    func content() -> MiniBoxPanelContent
    /// True while an answer is being written: the panel then asks for the content more often.
    var isWorking: Bool { get }
    func panelOpened()
    func panelClosed()
}

public extension MiniBoxPanelWidget {
    var isWorking: Bool { false }
    var startsHidden: Bool { false }
    func panelOpened() {}
    func panelClosed() {}
}

/// The colour family of a widget. The values live in `MiniBoxTheme.Panel`.
public enum MiniBoxPanelTint: String, CaseIterable, Sendable {
    case amber, violet, coral, mint, blue, rose
}

public struct MiniBoxPanelContent: Equatable {
    /// The one number that matters, such as "3".
    public var number: String
    /// The same thing as a short sentence, such as "3 pedem você."
    public var phrase: String
    public var note: String
    public var lines: [MiniBoxPanelLine]

    public init(number: String, phrase: String, note: String = "", lines: [MiniBoxPanelLine]) {
        self.number = number
        self.phrase = phrase
        self.note = note
        self.lines = lines
    }
}

public struct MiniBoxPanelLine: Identifiable, Equatable {
    public let id: String
    public var title: String
    public var detail: String
    /// The text of the enlarged view, in Markdown.
    public var reading: String
    public var move: MiniBoxPanelMove?

    public init(id: String, title: String, detail: String = "", reading: String = "", move: MiniBoxPanelMove? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.reading = reading
        self.move = move
    }
}

/// What a pinch, a click or Enter does on a line of the enlarged view.
public struct MiniBoxPanelMove: Equatable {
    public enum Kind {
        /// Shows something in another window. It changes nothing.
        case open(@MainActor () -> Void)
        /// Sends, approves or deletes. The panel always shows the question first, with "Não, voltar" chosen.
        case decide(MiniBoxPanelQuestion)
        /// Writes or speaks, and then sends the words.
        case write(hint: String, send: @MainActor (String) -> Void)
    }

    public let title: String
    public let symbol: String
    public let kind: Kind

    public init(title: String, symbol: String, kind: Kind) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
    }

    /// Two moves are the same when they look and ask the same. The closures do not count.
    public static func == (a: Self, b: Self) -> Bool {
        guard a.title == b.title, a.symbol == b.symbol else { return false }
        switch (a.kind, b.kind) {
        case (.open, .open): return true
        case let (.decide(x), .decide(y)): return x == y
        case let (.write(x, _), .write(y, _)): return x == y
        default: return false
        }
    }
}

public struct MiniBoxPanelQuestion: Equatable {
    public let title: String
    public let consequence: String
    /// The first option of the card. It changes nothing, and it is the one chosen when the card opens.
    public let dismiss: String
    public let choices: [MiniBoxPanelChoice]
    let onDismiss: (@MainActor () -> Void)?

    public init(title: String, consequence: String, dismiss: String = L("Não, voltar"), choices: [MiniBoxPanelChoice]) {
        self.init(title: title, consequence: consequence, dismiss: dismiss, choices: choices, onDismiss: nil)
    }

    init(title: String, consequence: String, dismiss: String, choices: [MiniBoxPanelChoice], onDismiss: (@MainActor () -> Void)?) {
        self.title = title
        self.consequence = consequence
        self.dismiss = dismiss
        self.choices = choices
        self.onDismiss = onDismiss
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.consequence == b.consequence && a.dismiss == b.dismiss && a.choices == b.choices
    }
}

public struct MiniBoxPanelChoice: Equatable, Identifiable {
    public let id: String
    public let title: String
    /// Returns one short sentence that says what happened, or nil when there is nothing to say.
    let perform: @MainActor () -> String?

    public init(id: String, title: String, perform: @escaping @MainActor () -> String?) {
        self.id = id
        self.title = title
        self.perform = perform
    }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.title == b.title }
}
