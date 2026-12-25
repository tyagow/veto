import Foundation
import Observation

/// How fast a model writes now.
public struct MiniBoxTokenSpeed: Equatable, Sendable {
    public var perSecond: Double
    /// True when the server counted the tokens. Otherwise the count comes from the text that arrived.
    public var isMeasured: Bool

    public init(_ perSecond: Double, isMeasured: Bool) {
        self.perSecond = perSecond
        self.isMeasured = isMeasured
    }

    public var label: String {
        let number = perSecond < 10 ? String(format: "%.1f", perSecond).replacingOccurrences(of: ".", with: InterfaceLanguage.current == .english ? "." : ",") : String(Int(perSecond.rounded()))
        return (isMeasured ? "" : "≈ ") + number + " tok/s"
    }
}

/// Counts what a model sends. The time starts with its first words, so waiting for them does not make it look slow.
public struct MiniBoxTokenMeter: Sendable {
    /// A cautious mean for Portuguese and English. A server of these Macs sends one token at a time, and then the pieces count.
    private static let lettersPerToken = 4.0
    private var first: ContinuousClock.Instant?
    private var last: ContinuousClock.Instant?
    private var pieces = 0, letters = 0, before = 0.0
    private var said: Double?
    private var counted: Double?
    private var toldAt: ContinuousClock.Instant?

    public init() {}

    private var tokens: Double { max(Double(pieces), Double(letters) / Self.lettersPerToken) }

    public mutating func receive(_ text: String, at now: ContinuousClock.Instant = .now) {
        guard !text.isEmpty else { return }
        pieces += 1
        letters += text.count
        arrived(at: now)
    }

    /// For a source that sends the whole text so far each time.
    public mutating func receive(total: Int, at now: ContinuousClock.Instant = .now) {
        // A tool or a new round starts the text again. A few letters less are only spaces that were cut.
        if total < letters / 2 { self = Self() }
        guard total > letters else { return }
        letters = total
        arrived(at: now)
    }

    private mutating func arrived(at now: ContinuousClock.Instant) {
        if first == nil { first = now; before = tokens }
        last = now
    }

    /// The numbers of the server, when an event has them.
    public mutating func read(_ event: [String: Any]) {
        if let speed = Self.speed(in: event) { said = speed }
        let usage = event["usage"] as? [String: Any]
        if let count = (usage?["completion_tokens"] ?? usage?["output_tokens"]) as? NSNumber { counted = count.doubleValue }
    }

    public static func speed(in event: [String: Any]) -> Double? {
        let timings = event["timings"] as? [String: Any], usage = event["usage"] as? [String: Any]
        let speed = event["stream_tokens_per_second"] ?? timings?["predicted_per_second"]
            ?? timings?["stream_tokens_per_second"] ?? usage?["stream_tokens_per_second"]
        guard let value = (speed as? NSNumber)?.doubleValue, value.isFinite, value > 0 else { return nil }
        return value
    }

    /// Nothing while there is too little to measure, or when the whole answer came at once.
    public var speed: MiniBoxTokenSpeed? {
        if let said { return .init(said, isMeasured: true) }
        guard let first, let last else { return nil }
        let parts = (last - first).components, seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        let made = tokens - before
        guard seconds >= 0.25, made >= 4 else { return nil }
        // The count of a server also has thoughts that it does not send. Then it says nothing about this text.
        if let counted, counted > before, (0.5...2).contains((counted - before) / made) { return .init((counted - before) / seconds, isMeasured: true) }
        return .init(made / seconds, isMeasured: false)
    }

    /// The speed, when it is time to show a new one. A number that changes many times per second cannot be read.
    public mutating func news(at now: ContinuousClock.Instant = .now) -> MiniBoxTokenSpeed? {
        if let toldAt, now - toldAt < .milliseconds(400) { return nil }
        guard let speed else { return nil }
        toldAt = now
        return speed
    }

    /// Passes the text on, and says how fast it grows.
    public static func watching(_ onPartial: (@Sendable (String) -> Void)?, report: @escaping @Sendable (MiniBoxTokenSpeed) -> Void) -> @Sendable (String) -> Void {
        let box = Box()
        return { text in
            onPartial?(text)
            if let speed = box.receive(total: text.count) { report(speed) }
        }
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var meter = MiniBoxTokenMeter()
        func receive(total: Int) -> MiniBoxTokenSpeed? {
            lock.lock()
            defer { lock.unlock() }
            meter.receive(total: total)
            return meter.news()
        }
    }
}

/// A request that shows its own speed takes it here, and the others never see it. Outside the class of the main actor, which Swift 6.3 asks.
public enum MiniBoxTokenReport {
    @TaskLocal public static var sink: (@Sendable (MiniBoxTokenSpeed) -> Void)?
}

/// The speed of what is being written now, for any line of Veto that waits for an AI.
@MainActor
@Observable
public final class MiniBoxTokenPulse {
    public static let shared = MiniBoxTokenPulse()

    public private(set) var now: MiniBoxTokenSpeed?
    @ObservationIgnored private var rest: Task<Void, Never>?

    public init() {}

    /// Where the speed of this request goes. Ask for it in the task of the request: a pipe calls back outside of it.
    nonisolated static var sender: @Sendable (MiniBoxTokenSpeed) -> Void {
        MiniBoxTokenReport.sink ?? { speed in Task { @MainActor in shared.beat(speed) } }
    }

    /// It goes away when nothing is written any more.
    func beat(_ speed: MiniBoxTokenSpeed) {
        now = speed
        rest?.cancel()
        rest = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1_500))
            guard !Task.isCancelled else { return }
            self?.now = nil
        }
    }
}
