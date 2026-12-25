import AppKit
import ImageIO
import MiniBoxCore
import UniformTypeIdentifiers

/// A presentation as it is kept on disk, only on this Mac: what was read and what the AI made of it. The picture
/// is in a file of its own.
package struct PresentationRecord: Codable, Equatable, Identifiable, Sendable {
    package var id = UUID()
    var opened = Date()
    var source: PresentationSource
    var hasPicture = false
    /// Nil when the AI had not answered yet: opening it asks again.
    var deck: PresentationDeck?
    var answer: PresentationAnswer?
    var style: ReadingStyle?
    /// Claude made it. Nil in older entries: those never left the Mac.
    var online: Bool?
    /// What the reader already chose for the reply, and when the reply was used. Closing in the middle loses nothing.
    var decisions: [String: String]?
    /// Which way to answer was picked. Nil is the first one.
    var way: Int?
    var replied: Date?
    // Older readings still open from history, but a fresh shortcut should use the current synthesis.
    static let currentSynthesis = 8
    var synthesisVersion: Int? = Self.currentSynthesis

    init(id: UUID = UUID(), opened: Date = Date(), source: PresentationSource, deck: PresentationDeck? = nil, answer: PresentationAnswer? = nil) {
        self.id = id
        self.opened = opened
        self.source = source
        hasPicture = source.image != nil
        self.deck = deck
        self.answer = answer
    }

    /// How many choices the reply still waits for. Zero when it was already used.
    var openChoices: Int {
        guard replied == nil, let replies = answer?.replies, !replies.isEmpty else { return 0 }
        let way = way.flatMap { replies.indices.contains($0) ? $0 : nil } ?? 0
        return VetoReplyDraft(replies[way].text, picks: decisions ?? [:], path: "\(way):").open.count
    }

    var title: String {
        if let essence = deck?.essence, !essence.isEmpty { return essence }
        return source.lines.first { $0.count > 3 } ?? (hasPicture ? L("Imagem") : L("Sem texto"))
    }
}

/// Every presentation that was opened, to go back to it. The two apps of this Mac read and write the same folder.
@MainActor
package final class PresentationHistory {
    package static let shared = PresentationHistory(folder: URL.applicationSupportDirectory.appending(path: "MiniBox/Presentations", directoryHint: .isDirectory),
                                                    defaults: MiniBoxSharedSettings.defaults)
    static let keepsKey = "minibox.presentation.keepsHistory"
    static let limit = 300

    private struct Entry {
        var record: PresentationRecord
        var changed: Date
        /// Without accents and capital letters, as bytes: a search over long texts stays instant.
        var words: Data
    }

    private let folder: URL
    private let defaults: UserDefaults
    private var entries: [UUID: Entry] = [:]
    private var scanned: ContinuousClock.Instant?

    init(folder: URL, defaults: UserDefaults) {
        self.folder = folder
        self.defaults = defaults
    }

    package var isOn: Bool {
        get { defaults.object(forKey: Self.keepsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.keepsKey) }
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
    private func pictureFile(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".picture") }

    // MARK: Writing

    /// Writes it again each time more of it is known. The picture never changes, so it is written one time.
    func save(_ record: PresentationRecord) {
        guard isOn else { return }
        var kept = record
        let picture = record.source.image
        kept.source.image = nil
        do {
            let files = FileManager.default, target = file(kept.id)
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(kept).write(to: target, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            entries[kept.id] = entry(kept, changed: Self.changed(target) ?? Date())
        } catch { return }
        guard let picture, !FileManager.default.fileExists(atPath: pictureFile(kept.id).path) else { return }
        let target = pictureFile(kept.id)
        Task.detached(priority: .utility) {
            try? PresentationHistory.small(picture).write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        prune()
    }

    /// A photo of a large display has many megabytes. This one is still sharp on the whole screen.
    nonisolated static func small(_ picture: Data, longest: Int = 2_400, enough: Int = 900_000) -> Data {
        guard picture.count > enough, let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary) else { return picture }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return picture }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(target) && out.length < picture.count ? out as Data : picture
    }

    private func prune() {
        refresh(force: true)
        for record in all.dropFirst(Self.limit) {
            entries[record.id] = nil
            for url in [file(record.id), pictureFile(record.id)] { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// To the Trash, so a mistake can be undone.
    func remove(_ id: UUID) {
        entries[id] = nil
        for url in [file(id), pictureFile(id)] where FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    }

    package func removeAll() {
        refresh(force: true)
        for id in entries.keys { remove(id) }
    }

    // MARK: Reading

    package var count: Int { refresh(force: true); return entries.count }

    /// The newest first.
    var all: [PresentationRecord] {
        refresh()
        return entries.values.map(\.record).sorted { $0.opened > $1.opened }
    }

    /// The same text was presented before: what the AI said then is still right.
    func find(_ source: PresentationSource, style: ReadingStyle = .standard, online: Bool = false) -> PresentationRecord? {
        guard isOn, source.image == nil else { return nil }
        return all.first { $0.synthesisVersion == PresentationRecord.currentSynthesis && !$0.hasPicture && $0.source.lines == source.lines && ($0.style ?? .standard) == style && ($0.online ?? false) == online }
    }

    /// With its picture.
    package func open(_ id: UUID) -> PresentationRecord? {
        refresh(force: true)
        guard var record = entries[id]?.record else { return nil }
        if record.hasPicture { record.source.image = try? Data(contentsOf: pictureFile(id)) }
        return record
    }

    private static func changed(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func entry(_ record: PresentationRecord, changed: Date) -> Entry {
        let deck = record.deck
        let words = [record.source.name, deck?.essence ?? ""] + (deck?.themes.flatMap { [$0.title, $0.line] } ?? []) + record.source.lines
        return Entry(record: record, changed: changed, words: Data(MiniBoxCommandSearch.folded(words.joined(separator: "\n")).utf8))
    }

    /// Reads only the files that changed. A file that cannot be read stays where it is and is left out.
    private func refresh(force: Bool = false) {
        if !force, let scanned, scanned.duration(to: .now) < .seconds(1) { return }
        scanned = .now
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var seen = Set<UUID>()
        for url in files where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), let changed = Self.changed(url) else { continue }
            seen.insert(id)
            if entries[id]?.changed == changed { continue }
            guard let data = try? Data(contentsOf: url), let record = try? JSONDecoder().decode(PresentationRecord.self, from: data) else { entries[id] = nil; continue }
            entries[id] = entry(record, changed: changed)
        }
        for id in entries.keys where !seen.contains(id) { entries[id] = nil }
    }

    // MARK: Search

    /// What it is about comes first. Then every word of the text that was read, with the line where it is.
    func results(_ query: String, open: @escaping @MainActor (UUID) -> Void) -> [MiniBoxSearchResult] {
        let words = MiniBoxCommandSearch.folded(query).split(whereSeparator: \.isWhitespace).map { Data($0.utf8) }
        return all.compactMap { record in
            let title = record.title, subjects = record.deck?.themes.map(\.title) ?? []
            var score = MiniBoxCommandSearch.matchScore(query: query, title: title, subtitle: record.source.name, extra: subjects.joined(separator: " "))
            var detail = ([record.source.name] + subjects.prefix(3)).filter { !$0.isEmpty }.joined(separator: " · ")
            if score == nil, let text = entries[record.id]?.words, words.allSatisfy({ text.range(of: $0) != nil }) {
                score = 52
                let first = MiniBoxCommandSearch.folded(query).split(separator: " ").first.map(String.init) ?? ""
                if let line = record.source.lines.first(where: { MiniBoxCommandSearch.folded($0).contains(first) }) { detail = "“\(line.prefix(110))”" }
            }
            guard let score else { return nil }
            return MiniBoxSearchResult(id: "presentation.\(record.id)", title: title, subtitle: detail, category: .presentation, symbolName: record.source.kind.symbol,
                                       score: score, date: record.opened, preview: { [weak self] in self?.preview(record.id) }, remove: { [weak self] in self?.remove(record.id) }) { open(record.id) }
        }
    }

    private func preview(_ id: UUID) -> MiniBoxSearchPreview? {
        guard let record = entries[id]?.record else { return nil }
        let themes = record.deck?.themes ?? [], when = "\(MiniBoxMoment.group(record.opened)), \(MiniBoxMoment.label(record.opened))"
        let points = themes.isEmpty ? Array(record.source.lines.prefix(6)) : themes.prefix(5).map { $0.line.isEmpty ? $0.title : "\($0.title): \($0.line)" }
        return MiniBoxSearchPreview(lead: record.title, points: points.filter { $0 != record.title }, origin: [record.source.name, when].filter { !$0.isEmpty }.joined(separator: " · "),
                                    picture: record.hasPicture ? NSImage(byReferencing: pictureFile(id)) : nil)
    }
}
