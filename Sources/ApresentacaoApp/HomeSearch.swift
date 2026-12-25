import Foundation
import MiniBoxCore
import MiniBoxPresentation
import Observation

/// One thing to come back to: a reading, a prompt, a brainstorm, a chat or a text that was refined.
struct HomeItem: Identifiable {
    var id: String
    var title: String
    /// What it still asks of the person.
    var ask: String?
    var kind: String, symbol: String
    var place: String
    var opened: Date
    var open: @MainActor () -> Void

    var day: String { MiniBoxMoment.group(opened) }
    var time: String { MiniBoxMoment.label(opened) }
    /// Without a heading for the day beside it.
    var when: String { day == L("Hoje") || day == L("Ontem") ? day + ", " + time : time }
    var from: String { [kind, place].filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension HomeItem {
    init(_ item: PresentationRecent) {
        self.init(id: "presentation." + item.id.uuidString, title: item.title, ask: item.ask, kind: L("Leitura"), symbol: "text.alignleft", place: item.place, opened: item.opened, open: item.open)
    }

    @MainActor
    init(_ found: MiniBoxSearchResult) {
        let isTalk = found.symbolName == "waveform.badge.mic"
        let kind = switch found.category { case .presentation: L("Leitura"); case .prompt: isTalk ? L("Brainstorm") : L("Prompt"); case .studio: L("Ideias"); case .prism: L("Conversa"); case .refine: L("Refinado"); default: found.category.rawValue }
        let symbol = switch found.category { case .presentation: "text.alignleft"; case .prism: "bubble.left"; case .refine: "wand.and.stars"; default: found.symbolName }
        // Only a prompt says in its first line that it still waits. Reading each file for the others would be slow.
        let lead = found.category == .prompt ? found.preview?()?.lead : nil
        let place = found.subtitle.hasPrefix(kind) ? found.subtitle.dropFirst(kind.count).trimmingCharacters(in: CharacterSet(charactersIn: " ·")) : found.subtitle
        self.init(id: found.id, title: found.title, ask: lead == found.title ? nil : lead, kind: kind, symbol: symbol, place: place, opened: found.date ?? .distantPast, open: found.perform)
    }
}

/// The one field of the start page. A subject or a time is enough, typed or said: "aquele da Orbe de ontem à tarde".
@MainActor
@Observable
final class HomeSearch {
    var query = "" { didSet { if query != oldValue { refresh() } } }
    private(set) var items: [HomeItem] = []
    /// The time that was understood, to show it.
    private(set) var when = ""
    /// The row that ↩ opens.
    var hot: Int?
    let ear: MiniBoxListener
    /// What was on the screen when the last sentence ended: "a segunda" is about that.
    @ObservationIgnored private var settled: (query: String, items: [HomeItem]) = ("", [])
    @ObservationIgnored private let find: @MainActor (String) -> [HomeItem]

    init(ear: MiniBoxListener = MiniBoxListener(), find: @escaping @MainActor (String) -> [HomeItem] = { _ in [] }) {
        self.ear = ear
        self.find = find
        ear.onSentence = { [weak self] in self?.hear($0) }
    }

    var isOn: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func refresh() {
        guard isOn else { items = []; when = ""; hot = nil; return }
        when = SearchRecall(query).when
        items = find(query)
        hot = items.isEmpty ? nil : 0
    }

    /// More was found for the same words: the chosen row stays chosen.
    func more() {
        guard isOn else { return }
        let id = hot.flatMap { items.indices.contains($0) ? items[$0].id : nil }
        refresh()
        if let id, let index = items.firstIndex(where: { $0.id == id }) { hot = index }
    }

    func clear() { query = ""; settled = ("", []); ear.stop() }

    func toggleListening() { if ear.isOn { ear.stop(keepsWords: true) } else { settled = (query, items); ear.start() } }

    func move(_ step: Int) {
        guard !items.isEmpty else { return }
        hot = min(items.count - 1, max(0, (hot ?? -1) + step))
    }

    func open() {
        guard let hot, items.indices.contains(hot) else { return }
        ear.stop()
        items[hot].open()
    }

    /// The words of now search at once. The ones that choose a row must not take the rows away.
    func hearing(_ words: String) {
        guard !words.isEmpty, settled.items.isEmpty || !Self.mayChoose(words) else { return }
        query = words
    }

    func hear(_ sentence: String) {
        if let index = Self.choice(sentence), settled.items.indices.contains(index) {
            query = settled.query
            items = settled.items
            hot = index
            return open()
        }
        query = sentence.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        settled = (query, items)
    }

    // MARK: "Abre a segunda"

    private static func words(_ text: String) -> [String] {
        MiniBoxCommandSearch.folded(text).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static let numbers = ["primeira": 0, "primeiro": 0, "1": 0, "segunda": 1, "segundo": 1, "2": 1, "terceira": 2, "terceiro": 2, "3": 2, "quarta": 3, "quarto": 3, "4": 3, "quinta": 4, "quinto": 4, "5": 4]
    private static let around: Set = ["abre", "abrir", "abra", "a", "o", "essa", "esse", "e", "quero"]
    /// In the interface in Portuguese these are words to look for.
    private static let englishNumbers = ["first": 0, "second": 1, "third": 2, "fourth": 3, "fifth": 4]
    private static let englishAround: Set = ["open", "the", "this", "that", "one", "number"]
    private static func number(_ word: String, _ language: InterfaceLanguage) -> Int? { numbers[word] ?? (language == .english ? englishNumbers[word] : nil) }
    private static func isAround(_ word: String, _ language: InterfaceLanguage) -> Bool { around.contains(word) || language == .english && englishAround.contains(word) }

    /// "segunda" alone is also a day of the week, so it needs one of the small words before it.
    static func choice(_ text: String, in language: InterfaceLanguage = .current) -> Int? {
        let words = words(text), found = words.compactMap { number($0, language) }, rest = words.filter { number($0, language) == nil }
        guard (1...5).contains(words.count), !rest.isEmpty, rest.allSatisfy({ isAround($0, language) }) else { return nil }
        return found.count == 1 ? found[0] : found.isEmpty && rest.contains { $0.hasPrefix("abr") || $0 == "open" } ? 0 : nil
    }

    static func mayChoose(_ text: String, in language: InterfaceLanguage = .current) -> Bool {
        words(text).allSatisfy { isAround($0, language) || number($0, language) != nil }
    }
}
