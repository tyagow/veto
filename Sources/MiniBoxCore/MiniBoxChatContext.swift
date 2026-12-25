import Foundation
import SwiftUI

/// Something from another app that a chat talks about: a meeting today; a Radar card, a Replay moment or a capture
/// later. The app that owns the thing builds it; the Chat reads it. Neither imports the other (R01).
public struct MiniBoxChatContext: Codable, Equatable, Sendable, Identifiable {
    /// What kind of thing it is. New kinds only add a case; old saved conversations keep decoding.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case meeting, radarCard, replayMoment, snapshot, assistant, other

        /// The word before the title on the context chip: "Reunião · Planejamento".
        public var noun: String {
            switch self {
            case .meeting: L("Reunião")
            case .radarCard: "Radar"
            case .replayMoment: "Replay"
            case .snapshot: L("Captura")
            case .assistant: L("Assistente")
            case .other: L("Contexto")
            }
        }

        public var symbol: String {
            switch self {
            case .meeting: "person.2.wave.2"
            case .radarCard: "dot.radiowaves.left.and.right"
            case .replayMoment: "clock.arrow.circlepath"
            case .snapshot: "camera.viewfinder"
            case .assistant: "brain.head.profile"
            case .other: "doc.text"
            }
        }

        /// What people said in a meeting, or everything the assistant knows about the person: a cloud model never reads
        /// it, not even one the person picked in that chat, and no other agent receives its text.
        public var isStrictlyPrivate: Bool { self == .meeting || self == .assistant }

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .other
        }
    }

    /// Who may read it. `privateOnly` never goes to a cloud provider unless the user picks one in that chat.
    public enum Privacy: String, Codable, Sendable {
        case privateOnly, standard

        public init(from decoder: Decoder) throws {
            // An unknown value is treated as the strict one.
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Privacy(rawValue: raw) ?? .privateOnly
        }
    }

    /// A place inside the thing that an answer can point at, such as one line of a meeting at 12:34.
    public struct Anchor: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var id: String
        /// What the answer writes between brackets: "12:34".
        public var label: String
        /// Seconds from the start, for things that have a timeline.
        public var seconds: TimeInterval?
        public var speaker: String?
        public var text: String?

        public init(id: String, label: String, seconds: TimeInterval? = nil, speaker: String? = nil, text: String? = nil) {
            self.id = id
            self.label = label
            self.seconds = seconds
            self.speaker = speaker
            self.text = text
        }
    }

    /// The small part saved with a conversation: enough for the chip and to open the thing again, never the body.
    public struct Reference: Codable, Equatable, Hashable, Sendable {
        public var id: String
        public var sourceAppID: String
        public var sourceItemID: String
        public var kind: Kind
        public var title: String
        public var privacy: Privacy

        public init(id: String, sourceAppID: String, sourceItemID: String, kind: Kind, title: String, privacy: Privacy) {
            self.id = id
            self.sourceAppID = sourceAppID
            self.sourceItemID = sourceItemID
            self.kind = kind
            self.title = title
            self.privacy = privacy
        }

        /// "Reunião · Planejamento do trimestre".
        public var chipTitle: String { kind == .assistant ? kind.noun : "\(kind.noun) · \(title)" }
    }

    /// Stable for the same thing, such as "meetings:20261215-140312-a1b2c3d4", so its conversation is found again.
    public var id: String
    public var sourceAppID: String
    public var sourceItemID: String
    public var kind: Kind
    public var title: String
    /// One line under the title: "Slack · 15 dez 2026, 14:03 · 31 min".
    public var subtitle: String?
    /// The text the model reads. For a meeting: the header and every line as "[12:34] Marina: …".
    public var body: String
    /// An existing summary to pair with excerpts when the full source would delay a reply.
    public var preparedNotes: String?
    public var anchors: [Anchor]
    /// Who made the body, such as "Transcrito neste Mac · Whisper large-v3-turbo".
    public var provenance: String?
    public var privacy: Privacy
    /// How to answer about it, added to the chat's instructions.
    public var instructions: String?
    /// First questions the panel offers.
    public var suggestions: [String]
    /// When the thing changed last, so a conversation can tell its text is older.
    public var updatedAt: Date?

    public init(id: String, sourceAppID: String, sourceItemID: String, kind: Kind, title: String, subtitle: String? = nil,
                body: String, anchors: [Anchor] = [], provenance: String? = nil, privacy: Privacy = .privateOnly,
                instructions: String? = nil, suggestions: [String] = [], updatedAt: Date? = nil) {
        self.id = id
        self.sourceAppID = sourceAppID
        self.sourceItemID = sourceItemID
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.anchors = anchors
        self.provenance = provenance
        self.privacy = privacy
        self.instructions = instructions
        self.suggestions = suggestions
        self.updatedAt = updatedAt
    }

    public var reference: Reference {
        Reference(id: id, sourceAppID: sourceAppID, sourceItemID: sourceItemID, kind: kind, title: title, privacy: privacy)
    }

    /// The anchor nearest before `seconds`, for a cite that does not fall exactly on a line.
    public func anchor(at seconds: TimeInterval) -> Anchor? {
        let timed = anchors.filter { $0.seconds != nil }
        return timed.last { ($0.seconds ?? 0) <= seconds + 0.5 } ?? timed.first
    }
}

// MARK: - Cites

/// Answers cite times as "[12:34]" or "[1:02:03]". The Chat turns them into links; a click goes back to that moment.
public enum MiniBoxChatCite {
    public static let scheme = "minibox-cite"

    public struct Match: Equatable, Sendable {
        public var range: Range<String.Index>
        public var label: String
        public var seconds: TimeInterval
    }

    /// Every "[mm:ss]" or "[h:mm:ss]" in the text, also the first time of a range such as "[12:34–13:10]".
    public static func matches(in text: String) -> [Match] {
        guard let regex = try? NSRegularExpression(pattern: #"\[((?:\d{1,2}:)?\d{1,2}:\d{2})(?:\s*[–-]\s*(?:\d{1,2}:)?\d{1,2}:\d{2})?\]"#) else {
            return []
        }
        let all = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: all).compactMap { result in
            guard let range = Range(result.range, in: text), let inner = Range(result.range(at: 1), in: text),
                  let seconds = seconds(String(text[inner])) else { return nil }
            return Match(range: range, label: String(text[inner]), seconds: seconds)
        }
    }

    /// "12:34" → 754; "1:02:03" → 3723. Nil for anything else, or seconds/minutes past 59.
    public static func seconds(_ label: String) -> TimeInterval? {
        let parts = label.split(separator: ":").map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let numbers = parts.compactMap { $0 }
        guard numbers.dropFirst().allSatisfy({ (0..<60).contains($0) }) else { return nil }
        return TimeInterval(numbers.reduce(0) { $0 * 60 + $1 })
    }

    /// Markdown with every cite as a link the Chat can catch: "[12:34](minibox-cite:754)".
    public static func linkified(_ markdown: String) -> String {
        var out = markdown
        for match in matches(in: markdown).reversed() {
            out.replaceSubrange(match.range, with: "[\(match.label)](\(scheme):\(Int(match.seconds)))")
        }
        return out
    }

    /// The seconds of a cite link, or nil for any other link.
    public static func seconds(from url: URL) -> TimeInterval? {
        guard url.scheme == scheme else { return nil }
        let value = url.absoluteString.dropFirst(scheme.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return Double(value)
    }
}

// MARK: - Privacy

/// A short, off-main probe shared by private chat and automatic notes.
private actor PrivateServerProbe {
    static let shared = PrivateServerProbe()
    private var last: (endpoint: String, available: Bool, expires: ContinuousClock.Instant)?

    func check(_ endpoint: String) async -> Bool {
        if let last, last.endpoint == endpoint, last.expires > .now { return last.available }
        let available = await MiniBoxPrivateEndpoint.isReachable(endpoint, timeout: .milliseconds(1_500))
        if !Task.isCancelled { last = (endpoint, available, .now + .seconds(60)) }
        return available
    }
}

public enum MiniBoxChatPrivacy {
    public struct Route: Equatable, Sendable {
        public var profile: MiniBoxAIProfile
        /// False: no cloud provider, not even as a fallback. A private server may still hand over to this Mac.
        public var allowsCloud: Bool
        /// Web search and other tools that send words out.
        public var allowsTools: Bool
    }

    public static func isReachable(_ endpoint: String) async -> Bool {
        await PrivateServerProbe.shared.check(endpoint)
    }

    /// Resolve before sending. Synchronous labels can use the last checked profile without starting network work.
    public static func checkedRoute(
        _ privacy: MiniBoxChatContext.Privacy?, resolved: MiniBoxAIProfile, explicit: MiniBoxAIProfile?,
        preferred: MiniBoxAIProfile? = MiniBoxPrivateEndpoint.preferredFlashProfile(),
        reachable: @Sendable (String) async -> Bool = MiniBoxChatPrivacy.isReachable
    ) async -> Route {
        guard privacy == .privateOnly, explicit == nil else {
            return route(privacy, resolved: resolved, explicit: explicit)
        }
        let local = resolved.backend == .splashLocal && MiniBoxPrivateEndpoint.isPrivate(resolved)
            ? resolved : MiniBoxPrivateEndpoint.localSplash(replacing: resolved)
        var selected = local
        if let preferred, MiniBoxPrivateEndpoint.isRemote(preferred), await reachable(preferred.resolvedEndpointURL) {
            selected = preferred
        }
        selected.effort = .off
        return route(privacy, resolved: selected, explicit: nil)
    }

    /// The route for one question.
    /// - `privateOnly` with no explicit choice: the resolved profile if it is a private server, else this Mac's Splash.
    /// - `privateOnly` with a profile the user picked in that chat: that profile, without any fallback or tool.
    /// - `standard`: unchanged.
    public static func route(_ privacy: MiniBoxChatContext.Privacy?, resolved: MiniBoxAIProfile,
                             explicit: MiniBoxAIProfile?) -> Route {
        guard privacy == .privateOnly else { return Route(profile: explicit ?? resolved, allowsCloud: true, allowsTools: true) }
        if let explicit { return Route(profile: explicit, allowsCloud: false, allowsTools: false) }
        if MiniBoxPrivateEndpoint.isPrivate(resolved) || resolved.backend == .splashLocal || resolved.isLocalDeepPiAgent {
            return Route(profile: resolved, allowsCloud: false, allowsTools: false)
        }
        return Route(profile: MiniBoxPrivateEndpoint.localSplash(replacing: resolved), allowsCloud: false, allowsTools: false)
    }

    /// True when the profile never leaves the Mac or the user's private network.
    public static func isPrivate(_ profile: MiniBoxAIProfile) -> Bool {
        // A local backend name is not enough: Ollama or LM Studio pointed at another host is not private.
        profile.backend == .splashLocal || profile.isLocalDeepPiAgent || MiniBoxPrivateEndpoint.isPrivate(profile)
    }

    /// "IA privada · neste Mac", "IA privada · Outro Mac (rede privada)", or the provider when the user chose the cloud.
    public static func label(_ profile: MiniBoxAIProfile) -> String {
        guard isPrivate(profile) else { return L("Nuvem · \(profile.backend.shortName) (você escolheu)") }
        if profile.isLocalDeepPiAgent { return L("IA privada · Pi Agêntico (na sua rede ou neste Mac)") }
        return MiniBoxPrivateEndpoint.isRemote(profile) ? L("IA privada · \(MiniBoxAIOrder.name(of: profile)) (rede privada)") : L("IA privada · neste Mac")
    }

    /// The pieces of a long body for a local model: whole lines, each piece at most `limit` characters.
    public static func chunks(_ body: String, limit: Int) -> [String] {
        guard body.count > limit, limit > 200 else { return [body] }
        var pieces: [String] = [], current = ""
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(line)
            if line.count > limit { line = String(line.prefix(limit - 1)) + "…" }
            if current.count + line.count + 1 > limit, !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current += current.isEmpty ? line : "\n" + line
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}

// MARK: - The one Chat, for every app

/// The Chat registers here; other apps ask it for an embedded chat about their thing, or open the thing in the Chat.
/// Apps that own things register how to open them again, so a conversation can go back to its meeting.
@MainActor
public final class MiniBoxChatSurface {
    public static let shared = MiniBoxChatSurface()

    /// What an embedded chat panel needs from the app that shows it.
    public struct PanelOptions {
        /// A cite was clicked: the app goes to that moment.
        public var onCite: @MainActor (TimeInterval, MiniBoxChatContext.Anchor?) -> Void
        public var isLive: Bool
        public init(isLive: Bool = false, onCite: @escaping @MainActor (TimeInterval, MiniBoxChatContext.Anchor?) -> Void) {
            self.isLive = isLive
            self.onCite = onCite
        }
    }

    public typealias PanelFactory = @MainActor (MiniBoxChatContext, PanelOptions) -> AnyView
    public typealias OpenInChat = @MainActor (MiniBoxChatContext) -> Bool
    public typealias OpenSource = @MainActor (MiniBoxChatContext.Reference, TimeInterval?) -> Bool

    private var panelFactory: PanelFactory?
    private var chatOpener: OpenInChat?
    private var sources: [String: OpenSource] = [:]

    public init() {}

    /// The Chat calls this once. A second call replaces the first.
    public func registerChat(panel: @escaping PanelFactory, openInChat: @escaping OpenInChat) {
        panelFactory = panel
        chatOpener = openInChat
    }

    public func unregisterChat() {
        panelFactory = nil
        chatOpener = nil
    }

    public var hasChat: Bool { panelFactory != nil }

    /// The embedded chat about `context`, or nil while the Chat is off.
    public func makePanel(_ context: MiniBoxChatContext, options: PanelOptions) -> AnyView? {
        panelFactory?(context, options)
    }

    @discardableResult
    public func openInChat(_ context: MiniBoxChatContext) -> Bool {
        chatOpener?(context) ?? false
    }

    /// The app with this id knows how to show its things again.
    public func registerSource(_ appID: String, open: @escaping OpenSource) {
        sources[appID] = open
    }

    public func unregisterSource(_ appID: String) {
        sources[appID] = nil
    }

    public func canOpen(_ reference: MiniBoxChatContext.Reference) -> Bool { sources[reference.sourceAppID] != nil }

    /// Goes back from a conversation to its meeting (or card, or moment), at `seconds` when given.
    @discardableResult
    public func openSource(_ reference: MiniBoxChatContext.Reference, at seconds: TimeInterval? = nil) -> Bool {
        sources[reference.sourceAppID]?(reference, seconds) ?? false
    }
}
