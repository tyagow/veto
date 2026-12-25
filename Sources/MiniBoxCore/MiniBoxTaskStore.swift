import Foundation
import Observation

public enum MiniBoxTaskSource: String, Codable, CaseIterable, Equatable, Sendable {
    case selection
    case clipboard
    case voice
    case screenshot
    case replay
    case meeting
    case manual

    public var label: String {
        switch self {
        case .selection: return L("Seleção")
        case .clipboard: return "Clipboard"
        case .voice: return L("Voz")
        case .screenshot: return L("Print")
        case .replay: return "Replay"
        case .meeting: return L("Reunião")
        case .manual: return "Manual"
        }
    }

    public var symbolName: String {
        switch self {
        case .selection: return "text.cursor"
        case .clipboard: return "doc.on.clipboard"
        case .voice: return "mic"
        case .screenshot: return "camera"
        case .replay: return "clock.arrow.circlepath"
        case .meeting: return "person.2.wave.2"
        case .manual: return "pencil"
        }
    }
}

public enum MiniBoxTaskStatus: String, Codable, CaseIterable, Equatable, Sendable {
    case inbox
    case today
    case done
}

public struct MiniBoxTask: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var promisedTo: String?
    public var dueText: String?
    public var snoozedUntil: Date?
    public var status: MiniBoxTaskStatus
    public var source: MiniBoxTaskSource
    public var sourceAppName: String
    public var originalContext: String?
    public var attachmentPath: String?
    public let createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        promisedTo: String? = nil,
        dueText: String? = nil,
        snoozedUntil: Date? = nil,
        status: MiniBoxTaskStatus = .inbox,
        source: MiniBoxTaskSource = .manual,
        sourceAppName: String = "",
        originalContext: String? = nil,
        attachmentPath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.promisedTo = Self.cleanOptional(promisedTo)
        self.dueText = Self.cleanOptional(dueText)
        self.snoozedUntil = snoozedUntil
        self.status = status
        self.source = source
        self.sourceAppName = sourceAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.originalContext = Self.cleanOptional(originalContext)
        self.attachmentPath = Self.cleanOptional(attachmentPath)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
    }

    private static func cleanOptional(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    public func isSnoozed(at now: Date = Date()) -> Bool {
        status != .done && (snoozedUntil.map { $0 > now } ?? false)
    }

    public func isOpen(at now: Date = Date()) -> Bool {
        status != .done && !isSnoozed(at: now)
    }

    public func isTodayFocus(at now: Date = Date()) -> Bool {
        status == .today && !isSnoozed(at: now)
    }

    public var sourceDisplay: String {
        sourceAppName.isEmpty ? source.label : sourceAppName
    }
}

/// Persistent personal task & commitment store (`tasks.json`), intentionally isolated from AI agent alerts (`board.json`)
/// so clearing or archiving agent notifications never removes personal tasks or promises.
@MainActor
@Observable
public final class MiniBoxTaskStore {
    public static let shared = MiniBoxTaskStore()

    public private(set) var tasks: [MiniBoxTask] = []
    public private(set) var lastUndoDescription: String?

    @ObservationIgnored private let storageURL: URL
    @ObservationIgnored private let attachmentsDirectory: URL
    @ObservationIgnored private var undoStack: [(description: String, snapshot: [MiniBoxTask])] = []

    public init(storageURL: URL? = nil, attachmentsDirectory: URL? = nil) {
        let baseDir: URL
        if let storageURL {
            baseDir = storageURL.deletingLastPathComponent()
            self.storageURL = storageURL
        } else {
            let env = ProcessInfo.processInfo.environment
            let isTest = env["XCTestConfigurationFilePath"] != nil
                || env["SWIFT_TESTING_ENABLED"] != nil
                || NSClassFromString("XCTestCase") != nil
            if isTest {
                baseDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("minibox-test-tasks-\(UUID().uuidString)", isDirectory: true)
            } else {
                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                baseDir = appSupport.appendingPathComponent("MiniBox", isDirectory: true)
            }
            self.storageURL = baseDir.appendingPathComponent("tasks.json", isDirectory: false)
        }
        self.attachmentsDirectory = attachmentsDirectory
            ?? baseDir.appendingPathComponent("task-attachments", isDirectory: true)
        load()
    }

    // MARK: - Queries

    public func todayTasks(at now: Date = Date()) -> [MiniBoxTask] {
        tasks.filter { $0.isTodayFocus(at: now) }
    }

    public func inboxTasks(at now: Date = Date()) -> [MiniBoxTask] {
        tasks.filter { $0.isOpen(at: now) && $0.status == .inbox }
    }

    public func openTasks(at now: Date = Date()) -> [MiniBoxTask] {
        tasks.filter { $0.isOpen(at: now) }
    }

    public func snoozedTasks(at now: Date = Date()) -> [MiniBoxTask] {
        tasks.filter { $0.isSnoozed(at: now) }
    }

    public var completedTasks: [MiniBoxTask] {
        tasks
            .filter { $0.status == .done }
            .sorted { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
    }

    public func openCount(at now: Date = Date()) -> Int {
        tasks.reduce(0) { $0 + ($1.isOpen(at: now) ? 1 : 0) }
    }

    public func todayCount(at now: Date = Date()) -> Int {
        tasks.reduce(0) { $0 + ($1.isTodayFocus(at: now) ? 1 : 0) }
    }

    public struct PersonBucket: Identifiable, Equatable, Sendable {
        public let name: String
        public let key: String
        public let count: Int
        public var id: String { key }
    }

    public func peopleBuckets(at now: Date = Date()) -> [PersonBucket] {
        var counts: [String: (name: String, count: Int)] = [:]
        for task in openTasks(at: now) {
            guard let person = task.promisedTo, !person.isEmpty else { continue }
            let key = person.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            if var existing = counts[key] {
                existing.count += 1
                counts[key] = existing
            } else {
                counts[key] = (name: person, count: 1)
            }
        }
        return counts.map { PersonBucket(name: $0.value.name, key: $0.key, count: $0.value.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    public func matchesPerson(_ task: MiniBoxTask, personKey: String) -> Bool {
        guard let person = task.promisedTo else { return false }
        let normalized = person.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        return normalized == personKey
    }

    // MARK: - Mutations

    public func add(_ task: MiniBoxTask) {
        guard !task.title.isEmpty else { return }
        tasks.insert(task, at: 0)
        persist()
    }

    public func addBatch(_ newTasks: [MiniBoxTask]) {
        let valid = newTasks.filter { !$0.title.isEmpty }
        guard !valid.isEmpty else { return }
        tasks.insert(contentsOf: valid, at: 0)
        persist()
    }

    public func saveAttachment(jpegData: Data, for id: UUID = UUID()) -> String? {
        guard !jpegData.isEmpty else { return nil }
        do {
            try FileManager.default.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
            let url = attachmentsDirectory.appendingPathComponent("\(id.uuidString).jpg", isDirectory: false)
            try jpegData.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }

    public func toggleToday(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var task = tasks[index]
        guard task.status != .done else { return }
        task.status = (task.status == .today) ? .inbox : .today
        task.snoozedUntil = nil
        task.updatedAt = Date()
        tasks[index] = task
        persist()
    }

    public func promoteToToday(_ ids: [UUID]) {
        let idSet = Set(ids)
        var changed = false
        for index in tasks.indices where idSet.contains(tasks[index].id) {
            if tasks[index].status != .today || tasks[index].snoozedUntil != nil {
                tasks[index].status = .today
                tasks[index].snoozedUntil = nil
                tasks[index].completedAt = nil
                tasks[index].updatedAt = Date()
                changed = true
            }
        }
        if changed { persist() }
    }

    public func toggleComplete(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var task = tasks[index]
        if task.status == .done {
            task.status = .inbox
            task.completedAt = nil
        } else {
            pushUndo(description: L("Concluída: \(task.title)"))
            task.status = .done
            task.snoozedUntil = nil
            task.completedAt = Date()
        }
        task.updatedAt = Date()
        tasks[index] = task
        persist()
    }

    public func snooze(_ id: UUID, until date: Date) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        pushUndo(description: L("Adiada: \(tasks[index].title)"))
        tasks[index].snoozedUntil = date
        if tasks[index].status == .today {
            tasks[index].status = .inbox
        }
        tasks[index].updatedAt = Date()
        persist()
    }

    public func unsnooze(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].snoozedUntil = nil
        tasks[index].updatedAt = Date()
        persist()
    }

    public func update(_ id: UUID, title: String, promisedTo: String?, dueText: String?) {
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].title = cleanedTitle
        let cleanPerson = promisedTo?.trimmingCharacters(in: .whitespacesAndNewlines)
        tasks[index].promisedTo = (cleanPerson?.isEmpty == false) ? cleanPerson : nil
        let cleanDue = dueText?.trimmingCharacters(in: .whitespacesAndNewlines)
        tasks[index].dueText = (cleanDue?.isEmpty == false) ? cleanDue : nil
        tasks[index].updatedAt = Date()
        persist()
    }

    public func delete(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let removed = tasks[index]
        pushUndo(description: L("Removida: \(removed.title)"))
        tasks.remove(at: index)
        persist()
    }

    public func clearCompleted() {
        let hadDone = tasks.contains { $0.status == .done }
        guard hadDone else { return }
        pushUndo(description: L("Concluídas removidas"))
        tasks.removeAll { $0.status == .done }
        persist()
    }

    @discardableResult
    public func undoLastAction() -> Bool {
        guard let entry = undoStack.popLast() else { return false }
        tasks = entry.snapshot
        lastUndoDescription = undoStack.last?.description
        persist()
        return true
    }

    public func dismissUndoBanner() {
        lastUndoDescription = nil
    }

    // MARK: - Persistence & Helpers

    private func pushUndo(description: String) {
        undoStack.append((description: description, snapshot: tasks))
        if undoStack.count > 12 {
            undoStack.removeFirst()
        }
        lastUndoDescription = description
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else {
            tasks = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([MiniBoxTask].self, from: data) {
            tasks = decoded
        } else {
            tasks = []
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(tasks)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Best effort; keep in-memory state intact.
        }
    }
}
