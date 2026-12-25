import Foundation
import Observation
import SwiftUI

/// Something a tool is doing now that the person must see on the Central dot: a recording, a question, a long job.
/// Any tool sets it through `MiniBoxCenterActivity`; the Central draws it and offers its actions first.
public struct MiniBoxCenterStatus: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case recording, paused, asking, transcribing

        /// A question waits for an answer, so it comes before a recording; a long job comes last.
        var rank: Int {
            switch self {
            case .asking: 0
            case .recording: 1
            case .paused: 2
            case .transcribing: 3
            }
        }

        public var color: Color {
            switch self {
            case .recording: MiniBoxTheme.signalRed
            case .paused, .asking: MiniBoxTheme.signalAmber
            case .transcribing: MiniBoxTheme.PlaceAccent.chat.color
            }
        }
    }

    /// One action of the status. The Central shows these before its own actions.
    public struct Action: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String
        /// The letter that starts it while the Central has the keyboard. A letter the Central already uses is dropped.
        public let key: Character
        public let symbol: String
        public let tint: Color
        public let perform: @MainActor @Sendable () -> Void

        public init(id: String, title: String, detail: String = "", key: Character, symbol: String, tint: Color,
                    perform: @escaping @MainActor @Sendable () -> Void) {
            self.id = id
            self.title = title
            self.detail = detail
            self.key = key
            self.symbol = symbol
            self.tint = tint
            self.perform = perform
        }

        /// Closures are not compared: two actions with the same words are the same action.
        public static func == (lhs: Action, rhs: Action) -> Bool {
            lhs.id == rhs.id && lhs.title == rhs.title && lhs.detail == rhs.detail && lhs.key == rhs.key
                && lhs.symbol == rhs.symbol && lhs.tint == rhs.tint
        }
    }

    public var kind: Kind
    /// Short words for a screen reader and the Central: "Gravando · Slack", "Gravar esta chamada no Chrome?".
    public var label: String
    /// Nil uses the color of the kind.
    public var tint: Color?
    /// A recording counts its time from here.
    public var since: Date?
    /// The time recorded so far, for a status that does not count (paused).
    public var elapsed: TimeInterval?
    /// 0...1 for a job that knows how far it is. Nil draws a ring that only says "working".
    public var progress: Double?
    /// Recent normalized RMS samples, oldest first. Nil means no meter is available.
    public var levels: [Float]? = nil
    public var actions: [Action]

    public init(kind: Kind, label: String, tint: Color? = nil, since: Date? = nil, elapsed: TimeInterval? = nil,
                progress: Double? = nil, actions: [Action] = []) {
        self.kind = kind
        self.label = label
        self.tint = tint
        self.since = since
        self.elapsed = elapsed
        self.progress = progress
        self.actions = actions
    }

    public var color: Color { tint ?? kind.color }

    /// The words next to the dot: the time of a recording, "Pausada · 4:05", the question, or how far a job is.
    public func sideText(at now: Date) -> String {
        switch kind {
        case .recording:
            return Self.clock(since.map { now.timeIntervalSince($0) } ?? elapsed ?? 0)
        case .paused:
            return elapsed.map { L("Pausada · \(Self.clock($0))") } ?? L("Pausada")
        case .asking:
            return label
        case .transcribing:
            // Without a share the first words of the label say what runs: "Revisando falantes".
            let words = label.components(separatedBy: " · ").first ?? ""
            return progress.map { L("Transcrevendo · \(Int(($0 * 100).rounded()))%") } ?? (words.isEmpty ? L("Transcrevendo") : words)
        }
    }

    /// "4:05", "1:02:03".
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// Where tools tell the Central what they do now. The Central shows the most urgent status.
@MainActor @Observable
public final class MiniBoxCenterActivity {
    public static let shared = MiniBoxCenterActivity()

    public private(set) var statuses: [String: MiniBoxCenterStatus] = [:]
    /// The Central dot is on screen. A tool that keeps its own indicator shows it when this is false,
    /// so nothing records without something visible.
    public var isDotVisible = false
    /// Current screen frame of the floating Living Azure Orb (`nil` when hidden).
    public var orbFrame: CGRect?
    /// Visible frame of the display currently hosting the floating orb (`nil` when hidden).
    public var orbScreenVisibleFrame: CGRect?

    /// Requested only for ideas and chat turns. Never copy private text into the observable status.
    public typealias LiveChat = (context: MiniBoxChatContext, open: @MainActor @Sendable () -> Void)
    @ObservationIgnored public var liveChat: @MainActor () -> LiveChat? = { nil }
    public var isCalmCardVisible = false
    var calmDot = false
    public var needsAudioLevels: Bool { isCalmCardVisible || (isDotVisible && calmDot) }

    public init() {}

    /// Nil clears what this owner showed.
    public func set(_ status: MiniBoxCenterStatus?, for owner: String) {
        guard statuses[owner] != status else { return }
        statuses[owner] = status
    }

    /// The status the dot draws: a question first, then a recording, a pause, a long job.
    public var current: MiniBoxCenterStatus? {
        statuses.sorted { ($0.value.kind.rank, $0.key) < ($1.value.kind.rank, $1.key) }.first?.value
    }
}
