import Foundation
import MiniBoxCore

/// What "Com contexto" found and proved before, by project. Only facts with a file behind them: what was said in a conversation or
/// shown on a window is not kept. The list stays in one private file on this Mac, and before a fact is used again its file must
/// still say it.
public struct RefineMemory: Sendable {
    public struct Fact: Codable, Equatable, Sendable, Identifiable {
        public var text: String
        public var source: String
        public var quote: String
        public var date: Date
        public var id: String { source + "\n" + text }
    }

    public struct Project: Identifiable, Equatable, Sendable {
        public let folder: String
        public let facts: [Fact]
        public var id: String { folder }
        public var name: String { URL(filePath: folder).lastPathComponent }
    }

    public static let shared = RefineMemory(file: URL.applicationSupportDirectory.appending(path: "MiniBox/Refinar/memoria.json"))
    public static let isOnKey = "minibox.refine.remembers"
    static let maximum = 60
    /// More than these would hide what is new.
    static let recalled = 5

    let file: URL

    public static func isOn(in defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: isOnKey) as? Bool ?? true }

    // MARK: See and delete

    public func projects() -> [Project] {
        read().map { Project(folder: $0.key, facts: $0.value.sorted { $0.date > $1.date }) }.sorted { ($0.facts.first?.date ?? .distantPast) > ($1.facts.first?.date ?? .distantPast) }
    }

    public func forget(_ folder: String) { change { $0[folder] = nil } }
    public func forgetAll() { try? FileManager.default.removeItem(at: file) }

    // MARK: Use

    /// The facts with the words of the draft that their files still say. The ones that are no longer true are deleted.
    func recall(for draft: String, in folder: URL, allows: (URL) -> Bool) -> [MiniBoxFact] {
        let words = RefineContextEngine.leadWords(draft), key = Self.key(folder)
        guard !words.isEmpty, let known = read()[key] else { return [] }
        let near = known.compactMap { fact -> (fact: Fact, weight: Int)? in
            let plain = MiniBoxFacts.plain(fact.text + " " + fact.quote + " " + fact.source), weight = words.count { plain.contains($0) }
            return weight == 0 ? nil : (fact, weight)
        }.sorted { ($0.weight, $0.fact.date) > ($1.weight, $1.fact.date) }
        var found: [MiniBoxFact] = [], gone = Set<String>()
        for (fact, _) in near where found.count < Self.recalled {
            if let proved = MiniBoxFacts.prove((fact.text, fact.source, fact.quote), texts: [:], folder: folder, allows: allows) { found.append(proved) } else { gone.insert(fact.id) }
        }
        if !gone.isEmpty { change { $0[key]?.removeAll { gone.contains($0.id) } } }
        return found
    }

    func learn(_ facts: [MiniBoxFact], in folder: URL, now: Date = Date()) {
        let new = facts.filter { $0.file != nil }.map { Fact(text: $0.text, source: $0.source, quote: $0.quote, date: now) }
        guard !new.isEmpty else { return }
        change { book in
            // The same words of the same file are the same fact, also when the agent says it in another way.
            let quotes = Set(new.map { $0.source + MiniBoxFacts.plain($0.quote) })
            let old = (book[Self.key(folder)] ?? []).filter { !quotes.contains($0.source + MiniBoxFacts.plain($0.quote)) }
            book[Self.key(folder)] = Array((new + old).prefix(Self.maximum))
        }
    }

    // MARK: The file

    private static func key(_ folder: URL) -> String { folder.resolvingSymlinksInPath().path }

    private func read() -> [String: [Fact]] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [Fact]].self, from: $0) } ?? [:]
    }

    private static let turn = NSLock()

    private func change(_ edit: (inout [String: [Fact]]) -> Void) {
        Self.turn.withLock {
            var book = read()
            edit(&book)
            let files = FileManager.default, folder = file.deletingLastPathComponent()
            try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard let data = try? JSONEncoder().encode(book.filter { !$0.value.isEmpty }) else { return }
            let draft = folder.appending(path: UUID().uuidString)
            // Private from its first byte.
            guard files.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
            if (try? files.replaceItemAt(file, withItemAt: draft)) == nil { try? files.removeItem(at: draft) }
        }
    }
}
