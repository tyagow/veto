import Foundation
import MiniBoxCore

/// A talk as it is kept on disk: one file for each, only for this user of the Mac.
struct BrainstormRecord: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var started = Date()
    var changed = Date()
    var board = BrainstormBoard()
    var sources: [BrainstormSource] = []
    var turns: [BrainstormThinker.Turn] = []

    var isEmpty: Bool { board == BrainstormBoard() && turns.isEmpty && sources.isEmpty }
    var title: String { board.idea.isEmpty ? turns.first { $0.isPerson }?.text ?? sources.first?.name ?? L("Sem nome") : board.idea }
}

struct BrainstormStore: Sendable {
    var folder: URL

    static var standard: BrainstormStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        return BrainstormStore(folder: base.appending(path: "MiniBox/Brainstorm", directoryHint: .isDirectory))
    }

    private func url(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    func save(_ record: BrainstormRecord) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let target = url(record.id)
        try encoder.encode(record).write(to: target, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    /// To the Trash, so a mistake can be undone.
    func trash(_ id: UUID) { try? FileManager.default.trashItem(at: url(id), resultingItemURL: nil) }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }

    /// The newest first. A file that cannot be read stays where it is and is left out.
    func all() -> [BrainstormRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return found.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(BrainstormRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.changed > $1.changed }
    }
}
