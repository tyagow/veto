import Foundation
import SwiftUI

/// Category badge for results shown in the unified MiniBox Command Palette (`⌘K` / `⌘⇧K`).
public enum MiniBoxSearchCategory: String, CaseIterable, Identifiable, Sendable {
    case action = "Ações"
    case prism = "Chat"
    case screenshot = "Capturas"
    case ticker = "Radar"
    case presentation = "Apresentações"
    case refine = "Refinados"
    case prompt = "Prompts"
    case studio = "Estúdio"

    public var id: String { rawValue }

    /// The name on the screen. The raw value is the same in every language.
    public var title: String {
        switch self {
        case .action: L("Ações")
        case .prism: "Chat"
        case .screenshot: L("Capturas")
        case .ticker: "Radar"
        case .presentation: L("Apresentações")
        case .refine: L("Refinados")
        case .prompt: "Prompts"
        case .studio: L("Estúdio")
        }
    }

    public var symbolName: String {
        switch self {
        case .action: return "bolt.fill"
        case .prism: return "bubble.left.fill"
        case .screenshot: return "camera.viewfinder"
        case .ticker: return "dot.radiowaves.left.and.right"
        case .presentation: return "rectangle.3.group"
        case .refine: return "wand.and.stars"
        case .prompt: return "text.badge.checkmark"
        case .studio: return "lightbulb"
        }
    }
}

/// One searchable result item returned by any mini-app for the MiniBox Command Palette.
@MainActor
public struct MiniBoxSearchResult: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: MiniBoxSearchCategory
    public let symbolName: String
    public let accent: Color
    public let badge: String?
    public let score: Int
    /// When the person opened it. The newest comes first.
    public let date: Date?
    /// Read only for the result that is selected.
    public let preview: (@MainActor () -> MiniBoxSearchPreview?)?
    /// Takes it out of the history. Nil when it is not from there.
    public let remove: (@MainActor () -> Void)?
    /// A choice that is tried more than one time, like the size of the text: the bar stays open and shows the effect.
    public let staysOpen: Bool
    public let perform: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: MiniBoxSearchCategory,
        symbolName: String,
        accent: Color = MiniBoxTheme.vermilion,
        badge: String? = nil,
        score: Int = 50,
        date: Date? = nil,
        preview: (@MainActor () -> MiniBoxSearchPreview?)? = nil,
        remove: (@MainActor () -> Void)? = nil,
        staysOpen: Bool = false,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.symbolName = symbolName
        self.accent = accent
        self.badge = badge
        self.score = score
        self.date = date
        self.preview = preview
        self.remove = remove
        self.staysOpen = staysOpen
        self.perform = perform
    }
}

/// Decoupled search provider registry living in `MiniBoxCore` (Rule R01/R02).
/// Every mini-app registers a lightweight query closure so the Command Palette searches across
/// Prism sessions/memories, SnapShot captures, Ticker headlines, and actions with zero coupling.
@MainActor
public final class MiniBoxCommandSearch {
    public static let shared = MiniBoxCommandSearch()

    public static let openPaletteActionID = "minibox.command-palette"

    private var providers: [String: @MainActor (String) -> [MiniBoxSearchResult]] = [:]
    private var moreChoices: [String: @MainActor () -> [MiniBoxSearchResult]] = [:]

    /// A provider that reads the disk answers at once with what it knows. When it has more, it says so and the open bar asks again.
    public var onMore: [ObjectIdentifier: @MainActor () -> Void] = [:]

    init() {}

    public func foundMore() { onMore.values.forEach { $0() } }

    /// `choices`: what can be done but is not listed before the person types. A phrase can still mean one of them.
    public func registerProvider(
        id: String,
        choices: (@MainActor () -> [MiniBoxSearchResult])? = nil,
        search: @escaping @MainActor (String) -> [MiniBoxSearchResult]
    ) {
        providers[id] = search
        moreChoices[id] = choices
    }

    /// Everything that can be done, always in the same order.
    func choices() -> [MiniBoxSearchResult] {
        let all = (providers.values.flatMap { $0("") } + moreChoices.values.flatMap { $0() }).filter { $0.category == .action && $0.date == nil }
        return Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { old, _ in old }).values.sorted { $0.id < $1.id }
    }

    /// "Letra maior", "Letra menor" and the normal size, in every app that has the bar.
    public func registerTextSize(_ scale: MiniBoxDisplayScale = .shared) {
        let choices: @MainActor () -> [MiniBoxSearchResult] = {
            let size = scale.preference.readingScale, now = L("Agora em \(Int((size * 100).rounded()))%")
            return [("bigger", L("Letra maior"), "textformat.size.larger", size + 0.1), ("smaller", L("Letra menor"), "textformat.size.smaller", size - 0.1), ("normal", L("Letra no tamanho normal"), "textformat.size", 1)].map { id, title, symbol, next in
                MiniBoxSearchResult(id: "text.\(id)", title: title, subtitle: now, category: .action, symbolName: symbol, staysOpen: true) {
                    scale.set(readingScale: (next * 100).rounded() / 100)
                }
            }
        }
        registerProvider(id: "minibox.text", choices: choices) { query in
            guard query.count >= 2 else { return [] }
            return choices().filter { Self.matchScore(query: query, title: $0.title, extra: "texto fonte zoom aumentar diminuir tamanho") != nil }
        }
    }

    public func unregisterProvider(id: String) {
        providers.removeValue(forKey: id)
        moreChoices.removeValue(forKey: id)
    }

    public func search(query: String, category: MiniBoxSearchCategory? = nil, limit: Int = 40) -> [MiniBoxSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var all: [MiniBoxSearchResult] = []
        for provider in providers.values {
            all.append(contentsOf: provider(trimmed))
        }
        if let category {
            all = all.filter { $0.category == category }
        }
        all.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.date != rhs.date { return lhs.date ?? .distantPast > rhs.date ?? .distantPast }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        return Array(all.prefix(limit))
    }

    /// Higher is better, nil is no match. Accents and capital letters do not count.
    public static func matchScore(query: String, title: String, subtitle: String = "", extra: String = "") -> Int? {
        let query = folded(query)
        if query.isEmpty { return 50 }
        let title = folded(title), subtitle = folded(subtitle), extra = folded(extra)
        if title == query { return 100 }
        if title.hasPrefix(query) { return 90 }
        if title.contains(query) { return 80 }
        if subtitle.contains(query) { return 65 }
        if extra.contains(query) { return 55 }
        let words = query.split(separator: " ")
        guard words.count > 1 else { return nil }
        let all = "\(title) \(subtitle) \(extra)"
        return words.allSatisfy { all.contains($0) } ? 60 : nil
    }

    public nonisolated static func folded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
