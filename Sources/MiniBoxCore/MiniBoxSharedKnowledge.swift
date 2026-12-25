import Foundation

/// What MiniBox knows now, for the private assistant of the Veto. It goes in a file that only this user can read, and the Veto
/// deletes it as soon as it has read it.
public struct MiniBoxKnowledgeReport: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let lines: [MiniBoxKnowledgeLine]
        public let items: [MiniBoxKnowledgeItem]
    }
    public let parts: [Part]

    static let ask = Notification.Name("com.tiago.minibox.knowledge.ask")
    static let ready = Notification.Name("com.tiago.minibox.knowledge.ready")

    static func file(_ id: UUID, in folder: URL) -> URL { folder.appending(path: "knowledge-\(id.uuidString).json") }
}

/// The side that knows: it answers each question of the Veto with one report.
@MainActor
public final class MiniBoxKnowledgeHost {
    private let knowledge: MiniBoxKnowledge
    private let folder: URL
    private let center: NotificationCenter
    private var observer: (any NSObjectProtocol)?

    public init(knowledge: MiniBoxKnowledge = .shared, folder: URL = MiniBoxAppLink.standardFolder, center: NotificationCenter = DistributedNotificationCenter.default()) {
        self.knowledge = knowledge
        self.folder = folder
        self.center = center
    }

    public func start() {
        guard observer == nil else { return }
        observer = center.addObserver(forName: MiniBoxKnowledgeReport.ask, object: nil, queue: .main) { [weak self] note in
            // Only an id comes in, so nobody can choose where the file goes.
            guard let id = (note.object as? String).flatMap(UUID.init) else { return }
            Task { @MainActor in await self?.answer(id) }
        }
    }

    func answer(_ id: UUID) async {
        knowledge.prepare()
        var parts: [MiniBoxKnowledgeReport.Part] = []
        for source in knowledge.sources { parts.append(.init(id: source.id, name: source.name, lines: source.now(), items: await source.items())) }
        let report = MiniBoxKnowledgeReport(parts: parts), file = MiniBoxKnowledgeReport.file(id, in: folder), folder = folder
        let isSaved = await Task.detached {
            guard let data = try? JSONEncoder().encode(report) else { return false }
            return MiniBoxAppLink.savePrivately(data, at: file, in: folder)
        }.value
        if isSaved { post(id) }
    }

    private func post(_ id: UUID) {
        if let center = center as? DistributedNotificationCenter {
            center.postNotificationName(MiniBoxKnowledgeReport.ready, object: id.uuidString, userInfo: nil, deliverImmediately: true)
        } else { center.post(name: MiniBoxKnowledgeReport.ready, object: id.uuidString) }
    }
}

/// The side that asks. Its sources look like any other source of the assistant, and each one says so when MiniBox is closed.
@MainActor
public final class MiniBoxKnowledgeGuest {
    private let folder: URL
    private let center: NotificationCenter
    private let patience: Duration
    private let isOpen: @MainActor () -> Bool
    private let show: @MainActor (_ id: String) -> Void
    private var report: MiniBoxKnowledgeReport?
    private var reading: Task<Void, Never>?

    /// The parts of MiniBox, also while it is closed.
    static let parts = [("radar", "Radar"), ("meetings", "Reuniões"), ("fleet", "Agentes"), ("accounts", "Contas IA")]
    /// The name above is also the key of the source, and the word that the model answers.
    private static func shown(_ id: String, _ name: String) -> String {
        switch id { case "meetings": L("Reuniões"); case "fleet": L("Agentes"); case "accounts": L("Contas IA"); default: name }
    }

    public init(folder: URL = MiniBoxAppLink.standardFolder, center: NotificationCenter = DistributedNotificationCenter.default(), patience: Duration = .seconds(4),
                isOpen: @escaping @MainActor () -> Bool, show: @escaping @MainActor (String) -> Void) {
        self.folder = folder
        self.center = center
        self.patience = patience
        self.isOpen = isOpen
        self.show = show
    }

    public func register(to knowledge: MiniBoxKnowledge = .shared) {
        for (id, name) in Self.parts {
            knowledge.register(MiniBoxKnowledgeSource(id: id, name: name, prepare: { [weak self] in
                // The first source asks for all of them.
                if id == Self.parts[0].0 { self?.ask() }
            }, now: { [weak self] in self?.lines(id, name) ?? [] }, items: { [weak self] in
                await self?.reading?.value
                return self?.part(id)?.items ?? []
            }, open: { [weak self] item in
                self?.show(id + ":" + item)
                return true
            }))
        }
    }

    private func part(_ id: String) -> MiniBoxKnowledgeReport.Part? { report?.parts.first { $0.id == id } }

    private func lines(_ id: String, _ name: String) -> [MiniBoxKnowledgeLine] {
        if let report { return report.parts.first { $0.id == id }?.lines ?? [] }
        let name = Self.shown(id, name)
        return [MiniBoxKnowledgeLine(isOpen() ? L("O MiniBox não respondeu. Não há dados de \(name) agora.") : L("O MiniBox está fechado. Não há dados de \(name) agora."))]
    }

    public func waiting(in id: String = "radar") async -> Int? {
        guard isOpen() else { return nil }
        ask()
        await reading?.value
        return part(id)?.items.count { item in
            item.text.split(separator: "\n").contains(Substring(MiniBoxKnowledgeItem.waitingMark))
        } ?? 0
    }

    private func ask() {
        reading?.cancel()
        report = nil
        guard isOpen() else { reading = nil; return }
        reading = Task { [weak self] in await self?.read() }
    }

    private func read() async {
        let id = UUID(), file = MiniBoxKnowledgeReport.file(id, in: folder), (answers, answer) = AsyncStream<Void>.makeStream()
        let observer = center.addObserver(forName: MiniBoxKnowledgeReport.ready, object: nil, queue: .main) { note in
            if note.object as? String == id.uuidString { answer.yield(); answer.finish() }
        }
        let clock = Task { [patience] in
            try? await Task.sleep(for: patience)
            answer.finish()
        }
        if let center = center as? DistributedNotificationCenter {
            center.postNotificationName(MiniBoxKnowledgeReport.ask, object: id.uuidString, userInfo: nil, deliverImmediately: true)
        } else { center.post(name: MiniBoxKnowledgeReport.ask, object: id.uuidString) }
        for await _ in answers { break }
        clock.cancel()
        center.removeObserver(observer)
        let found = await Task.detached { () -> MiniBoxKnowledgeReport? in
            defer { try? FileManager.default.removeItem(at: file) }
            return MiniBoxAppLink.readPrivate(file).flatMap { try? JSONDecoder().decode(MiniBoxKnowledgeReport.self, from: $0) }
        }.value
        if !Task.isCancelled { report = found }
    }
}
