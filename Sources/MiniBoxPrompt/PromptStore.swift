import Foundation
import MiniBoxCore
import MiniBoxPresentation

/// A prompt or a talk as it is kept on disk, only on this Mac. The conversation it was written for is not copied: only its name is.
struct PromptRecord: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var changed = Date()
    var app = "", project = "", conversation = ""
    var draft = "", prompt = ""
    var questions: [PromptQuestion] = []
    var changes: [String] = []
    var isTalk = false
    var level = PromptLevel.medium
    var isEnough = false
    /// When it was put in the other app, or copied. Nil when the window closed before that.
    var given: Date?

    init(id: UUID, work: PromptWriter.Work, given: Date?, at changed: Date = Date()) {
        self.id = id
        self.changed = changed
        (app, project, conversation) = (work.place.app, work.place.project, work.place.conversation)
        (draft, prompt, questions, changes) = (work.draft, work.prompt, work.questions, work.changes)
        (isTalk, level, isEnough) = (work.isTalk, work.level, work.isEnough)
        self.given = given
    }

    var work: PromptWriter.Work {
        PromptWriter.Work(draft: draft, place: PromptPlace(app: app, project: project, conversation: conversation), prompt: prompt, questions: questions, changes: changes,
                          isTalk: isTalk, level: level, isEnough: isEnough)
    }

    /// What goes to the disk. A password that was said or pasted stays in the window, and is never kept.
    var safe: PromptRecord {
        func clean(_ text: String) -> String { redactLikelySecrets(text).replacingOccurrences(of: "[REDACTED]", with: L("[senha não guardada]")) }
        var one = self
        (one.draft, one.prompt, one.changes) = (clean(draft), clean(prompt), changes.map(clean))
        one.questions = questions.map { item in
            var item = item
            (item.text, item.why, item.answers, item.chosen) = (clean(item.text), clean(item.why), item.answers.map(clean), item.chosen.map(clean))
            return item
        }
        return one
    }

    /// It was only looked at, maybe from another window.
    func isSame(as other: PromptRecord) -> Bool {
        var other = other
        (other.changed, other.app, other.project, other.conversation) = (changed, app, project, conversation)
        return safe == other.safe
    }

    /// The first line says what it asks for.
    var title: String {
        let lines = (prompt.isEmpty ? draft : prompt).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let line = lines.first { !$0.hasSuffix(":") } ?? lines.first ?? L("Sem texto")
        return line.count > 150 ? line.prefix(148).trimmingCharacters(in: .whitespaces) + "…" : line
    }
    var place: String { [project, conversation].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? app : [project, conversation].filter { !$0.isEmpty }.joined(separator: " · ") }
    /// What is still to do with it. Nil when it was used.
    var waits: String? {
        guard given == nil else { return nil }
        if prompt.isEmpty { return L("Só o que você disse está aqui. Continue de onde parou.") }
        if isTalk, !isEnough, let open = questions.first(where: \.isOpen) { return L("Parou na pergunta: \(open.text)") }
        return L("Pronta, e ainda não foi usada.")
    }
}

/// One file for each, so a window that is closed by mistake, a new build or a crash loses nothing.
struct PromptStore: Sendable {
    var folder: URL
    static let limit = 200

    static var standard: PromptStore { PromptStore(folder: URL.applicationSupportDirectory.appending(path: "MiniBox/Prompts", directoryHint: .isDirectory)) }

    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    func save(_ record: PromptRecord) throws {
        let files = FileManager.default, target = file(record.id), isNew = !files.fileExists(atPath: target.path)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(record.safe).write(to: target, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        if isNew { for old in all().dropFirst(Self.limit) { try? files.removeItem(at: file(old.id)) } }
    }

    /// Another one each time a file is written or removed.
    var stamp: Date? { (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date }

    var count: Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }.count }
    func trashAll() { for item in all() { trash(item.id) } }

    /// To the Trash, so a mistake can be undone.
    func trash(_ id: UUID) { try? FileManager.default.trashItem(at: file(id), resultingItemURL: nil) }

    func find(_ id: UUID) -> PromptRecord? { (try? Data(contentsOf: file(id))).flatMap { try? JSONDecoder().decode(PromptRecord.self, from: $0) } }

    /// The newest first. A file that cannot be read stays where it is and is left out.
    func all() -> [PromptRecord] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return found.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(PromptRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.changed > $1.changed }
    }

    /// The last one, when it was left in the middle and is still fresh in the head of the person.
    func unfinished(within time: TimeInterval = 12 * 3_600, now: Date = Date()) -> PromptRecord? {
        // Only the last file is opened: the window waits for this.
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let last = files.filter { $0.pathExtension == "json" }.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }.max { $0.1 < $1.1 }
        guard let last, let record = UUID(uuidString: last.0.deletingPathExtension().lastPathComponent).flatMap(find) else { return nil }
        return record.given == nil && now.timeIntervalSince(record.changed) < time ? record : nil
    }
}
