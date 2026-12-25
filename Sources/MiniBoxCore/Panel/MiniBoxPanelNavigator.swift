import Foundation

/// Where the choice is in the big panel. The hand, the mouse and the keys all give the same six commands.
public struct MiniBoxPanelNavigator: Equatable, Sendable {
    public enum Command: Equatable, Sendable { case left, right, up, down, enter, back }

    public enum Effect: Equatable, Sendable {
        case none
        /// The light moved.
        case moved
        /// A widget filled the screen, or went back to its place.
        case opened, closed
        /// The text moves one step: -1 up, +1 down.
        case scroll(Int)
        /// The line does what it offers. A line that decides only opens its question.
        case act
        /// The question closes: without an answer, or with the choice at this place.
        case dismissed, chose(Int)
        /// The panel closes.
        case leave
    }

    /// What is on the screen now.
    public struct Room: Equatable, Sendable {
        public var widgets: Int
        public var lines: Int
        public var canAct: Bool
        public var choices: Int
        /// After the last widget comes the first one.
        public var wraps: Bool
        /// The text of the chosen line is longer than its place.
        public var canScroll: Bool

        public init(widgets: Int, lines: Int, canAct: Bool = false, choices: Int = 0, wraps: Bool = false, canScroll: Bool = false) {
            self.widgets = widgets
            self.lines = lines
            self.canAct = canAct
            self.choices = choices
            self.wraps = wraps
            self.canScroll = canScroll
        }
    }

    public internal(set) var widget = 0
    public internal(set) var line = 0
    public internal(set) var isOpen = false
    /// Up and down move the text, not the line.
    public internal(set) var isReading = false
    /// nil without a question. 0 is the answer that changes nothing.
    public internal(set) var choice: Int?

    public init() {}

    public mutating func ask() { choice = 0 }

    /// The content changed: the choice stays on something that exists.
    public mutating func settle(in room: Room) {
        widget = max(0, min(room.widgets - 1, widget))
        line = max(0, min(room.lines - 1, line))
        if !room.canScroll { isReading = false }
    }

    public mutating func apply(_ command: Command, in room: Room) -> Effect {
        if choice != nil { return applyToQuestion(command, in: room) }
        guard room.widgets > 0 else { return command == .back ? .leave : .none }
        return isOpen ? applyOpen(command, in: room) : applyHome(command, in: room)
    }

    private mutating func applyHome(_ command: Command, in room: Room) -> Effect {
        switch command {
        case .left, .right:
            let next = widget + (command == .right ? 1 : -1)
            let placed = room.wraps ? (next + room.widgets) % room.widgets : max(0, min(room.widgets - 1, next))
            guard placed != widget else { return .none }
            widget = placed
            line = 0
            return .moved
        case .up, .down:
            return moveLine(command, in: room)
        case .enter:
            isOpen = true
            isReading = false
            return .opened
        case .back:
            return .leave
        }
    }

    private mutating func applyOpen(_ command: Command, in room: Room) -> Effect {
        switch command {
        case .left:
            guard isReading else { return .none }
            isReading = false
            return .moved
        case .right:
            guard !isReading, room.canScroll else { return .none }
            isReading = true
            return .moved
        case .up, .down:
            return isReading ? .scroll(command == .down ? 1 : -1) : moveLine(command, in: room)
        case .enter:
            return room.canAct ? .act : .none
        case .back:
            isOpen = false
            isReading = false
            return .closed
        }
    }

    private mutating func applyToQuestion(_ command: Command, in room: Room) -> Effect {
        let current = choice ?? 0
        switch command {
        case .left, .up, .right, .down:
            let next = max(0, min(room.choices, current + (command == .right || command == .down ? 1 : -1)))
            guard next != current else { return .none }
            choice = next
            return .moved
        case .enter:
            choice = nil
            return current == 0 ? .dismissed : .chose(current - 1)
        case .back:
            choice = nil
            return .dismissed
        }
    }

    private mutating func moveLine(_ command: Command, in room: Room) -> Effect {
        let next = max(0, min(room.lines - 1, line + (command == .down ? 1 : -1)))
        guard next != line else { return .none }
        line = next
        return .moved
    }
}

/// On which monitor the panel is. It remembers the choice by the identity of the monitor, not by its place.
public struct MiniBoxPanelPlace: Equatable, Sendable {
    public struct Display: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let frame: CGRect

        public init(id: String, name: String, frame: CGRect) {
            self.id = id
            self.name = name
            self.frame = frame
        }
    }

    /// The monitor the person picked. It stays when that monitor is off.
    public private(set) var chosen: String?
    /// The monitor that shows the panel. nil: the panel is closed, or it waits for its monitor.
    public private(set) var current: String?
    public private(set) var isWaiting = false

    public init(chosen: String? = nil) { self.chosen = chosen }

    /// Returns the monitor to open on.
    public mutating func open(on displays: [Display], pointer: String?) -> Display? {
        isWaiting = false
        let target = displays.first { $0.id == chosen } ?? displays.first { $0.id == pointer } ?? displays.first
        current = target?.id
        return target
    }

    public mutating func choose(_ id: String) {
        chosen = id
        current = id
        isWaiting = false
    }

    public mutating func close() {
        current = nil
        isWaiting = false
    }

    /// Monitors were turned on, off or moved. A panel without its monitor waits for it and does not cover another one.
    public mutating func displaysChanged(_ displays: [Display]) -> Display? {
        guard current != nil || isWaiting else { return nil }
        if let mine = displays.first(where: { $0.id == chosen }) {
            current = mine.id
            isWaiting = false
            return mine
        }
        if let same = displays.first(where: { $0.id == current }) { return same }
        current = nil
        isWaiting = true
        return nil
    }
}
