import Foundation
import Testing
@testable import PrismTool

/// MiniBox and the app with the Chat keep one history in one folder. Two stores on the same folder are the two apps.
@Suite("Two apps, one history")
@MainActor
struct PrismSharedHistoryTests {
    private static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("minibox-two-apps-\(UUID().uuidString)", isDirectory: true)
    }

    private static func record(_ title: String, id: UUID = UUID(), turns: [PrismStoredTurn] = [], updatedAt: Date = Date()) -> PrismSessionRecord {
        PrismSessionRecord(id: id, title: title, sourceAppName: "Quick Chat", captureMethod: "Quick Chat", sourceText: title, turns: turns, updatedAt: updatedAt)
    }

    private static func turn(_ text: String) -> PrismStoredTurn { PrismStoredTurn(prompt: text, markdown: text, tier: .quickSummary) }

    @Test("a conversation of one app survives the next save of the other one")
    func bothKeepTheirOwn() {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let one = PrismSessionStore(rootDirectory: root), two = PrismSessionStore(rootDirectory: root)
        for number in 0..<10 {
            one.saveSession(Self.record("um \(number)"), imagePNGData: nil)
            two.saveSession(Self.record("dois \(number)"), imagePNGData: nil)
        }
        let after = PrismSessionStore(rootDirectory: root)
        #expect(after.index.count == 20)
        #expect(Set(after.index.map(\.title)).count == 20)
    }

    @Test("The bar finds a word that is only inside an old conversation, and a new one right after it is saved")
    func wordsInside() async {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrismSessionStore(rootDirectory: root)
        let old = Self.record("Orçamento", turns: [Self.turn("Quanto custa?"), Self.turn("A bomba d’água fica na Estação Aurora")], updatedAt: Date(timeIntervalSince1970: 1_000))
        store.saveSession(old, imagePNGData: nil)
        for number in 0..<45 { store.saveSession(Self.record("outra \(number)"), imagePNGData: nil) }
        var told = 0
        let bar = ChatTextResults(library: ChatSearchLibrary(folder: root.appendingPathComponent("sessions")), entries: { store.index }, onMore: { told += 1 })
        // Two searches at the same time, as a word and its synonym: neither one stops the other.
        #expect(bar.groups("estacao aurora").isEmpty && bar.groups("orcamento").isEmpty)
        await bar.settle()
        #expect(told == 2)
        #expect(bar.groups("Estação Aurora")[old.id]?.hits.first?.excerpt.contains("Estação Aurora") == true)
        #expect(bar.groups("orcamento")[old.id] != nil && bar.groups("a").isEmpty)
        let late = Self.record("Depois", turns: [Self.turn("Também na Estação Aurora")])
        store.saveSession(late, imagePNGData: nil)
        _ = bar.groups("estacao aurora")
        await bar.settle()
        #expect(Set(bar.groups("estacao aurora").keys) == [old.id, late.id])
    }

    @Test("Time of one search over the conversations of this Mac", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_REAL_CHATS"] != nil))
    func speed() async {
        let store = PrismSessionStore(rootDirectory: URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_REAL_CHATS"] ?? ""))
        let bar = ChatTextResults(library: ChatSearchLibrary(folder: store.rootDirectory.appendingPathComponent("sessions")), entries: { store.index }, onMore: {})
        for word in ["rede", "voz", "estacao"] {
            let spent = await ContinuousClock().measure { _ = bar.groups(word); await bar.settle() }
            print("SPEED \(store.index.count) conversations, \(bar.groups(word).count) found, \(spent)")
        }
    }

    @Test("pin, delete, restore and clear change only what they touch")
    func smallChanges() {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let one = PrismSessionStore(rootDirectory: root)
        let kept = Self.record("fica"), gone = Self.record("sai")
        one.saveSession(kept, imagePNGData: nil)
        one.saveSession(gone, imagePNGData: nil)
        let two = PrismSessionStore(rootDirectory: root)
        let late = Self.record("nova")
        one.saveSession(late, imagePNGData: nil)

        two.togglePin(id: kept.id)
        two.deleteSession(id: gone.id)
        var titles = Set(PrismSessionStore(rootDirectory: root).index.map(\.title))
        #expect(titles == ["fica", "nova"])

        one.restoreSession(gone, imagePNGData: nil)
        let disk = PrismSessionStore(rootDirectory: root).index
        titles = Set(disk.map(\.title))
        #expect(titles == ["fica", "nova", "sai"])
        #expect(disk.first { $0.id == kept.id }?.isPinned == true)

        two.clearUnpinned()
        titles = Set(PrismSessionStore(rootDirectory: root).index.map(\.title))
        #expect(titles == ["fica"])
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("sessions").path)) ?? []
        #expect(files == ["\(kept.id.uuidString).json"])
    }

    @Test("the same conversation, answered in both apps, keeps every answer")
    func sameConversation() throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), first = Self.turn("primeira")
        let one = PrismSessionStore(rootDirectory: root)
        one.saveSession(Self.record("conversa", id: id, turns: [first]), imagePNGData: nil)
        let two = PrismSessionStore(rootDirectory: root)
        _ = two.loadSession(id: id)

        let fromOne = Self.turn("do um"), fromTwo = Self.turn("do dois"), later = Self.turn("depois")
        one.saveSession(Self.record("conversa", id: id, turns: [first, fromOne]), imagePNGData: nil)
        two.saveSession(Self.record("conversa", id: id, turns: [first, fromTwo]), imagePNGData: nil)
        // The open conversation of the second app still does not have the turn of the first one in its memory.
        two.saveSession(Self.record("conversa", id: id, turns: [first, fromTwo, later]), imagePNGData: nil)

        let saved = try #require(PrismSessionStore(rootDirectory: root).loadSession(id: id))
        #expect(Set(saved.record.turns.map(\.markdown)) == ["primeira", "do um", "do dois", "depois"])
        #expect(saved.record.turns.count == 4)
    }

    @Test("an answer that was removed here does not come back from the disk")
    func removedTurnStaysRemoved() throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), first = Self.turn("primeira"), second = Self.turn("segunda")
        let one = PrismSessionStore(rootDirectory: root), two = PrismSessionStore(rootDirectory: root)
        one.saveSession(Self.record("conversa", id: id, turns: [first, second]), imagePNGData: nil)
        _ = two.loadSession(id: id)
        two.saveSession(Self.record("outro nome", id: id, turns: [first, second]), imagePNGData: nil)
        one.saveSession(Self.record("conversa", id: id, turns: [first]), imagePNGData: nil)
        let saved = try #require(PrismSessionStore(rootDirectory: root).loadSession(id: id))
        #expect(saved.record.turns.map(\.markdown) == ["primeira"])
    }

    @Test("the open app sees what the other one saved, without a click")
    func watchesTheFolder() async throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let open = PrismSessionStore(rootDirectory: root, watchesDisk: true)
        var changed: Set<UUID> = []
        open.onChangedElsewhere = { changed.formUnion($0) }
        let record = Self.record("do outro app")
        PrismSessionStore(rootDirectory: root).saveSession(record, imagePNGData: nil)
        for _ in 0..<100 where open.index.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(open.index.map(\.id) == [record.id])
        #expect(changed == [record.id])

        // Its own save is not news.
        changed = []
        open.saveSession(Self.record("daqui"), imagePNGData: nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(changed.isEmpty)
    }

    @Test("a broken list is built again from the conversations, and the broken file stays beside it")
    func brokenList() throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let one = PrismSessionStore(rootDirectory: root)
        one.saveSession(Self.record("uma"), imagePNGData: nil)
        one.saveSession(Self.record("outra"), imagePNGData: nil)
        try Data("[{".utf8).write(to: root.appendingPathComponent("index.json"))

        let again = PrismSessionStore(rootDirectory: root)
        #expect(Set(again.index.map(\.title)) == ["uma", "outra"])
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names.contains { $0.hasPrefix("index.broken-") })
        #expect(PrismSessionStore(rootDirectory: root).index.count == 2)
    }

    @Test("a list broken while the app is open does not empty the history")
    func brokenWhileOpen() throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let one = PrismSessionStore(rootDirectory: root)
        one.saveSession(Self.record("uma"), imagePNGData: nil)
        try Data("[{".utf8).write(to: root.appendingPathComponent("index.json"))
        one.saveSession(Self.record("outra"), imagePNGData: nil)
        #expect(PrismSessionStore(rootDirectory: root).index.count == 2)
    }

    @Test("two processes at the same time lose nothing")
    func parallelWriters() async throws {
        let root = Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrismSessionStore(rootDirectory: root)
        store.saveSession(Self.record("base"), imagePNGData: nil)
        // Another process holds the list for a moment. The save waits for it and keeps both.
        let lock = root.appendingPathComponent("index.lock").path
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        holder.arguments = ["-e", "use Fcntl ':flock'; $|=1; open(my $f,'+<',$ARGV[0]) or die; flock($f,LOCK_EX) or die; print qq(ok); select(undef,undef,undef,0.2);", lock]
        let out = Pipe()
        holder.standardOutput = out
        try holder.run()
        _ = out.fileHandleForReading.readData(ofLength: 2)
        let start = ContinuousClock.now
        store.saveSession(Self.record("esperou"), imagePNGData: nil)
        let waited = ContinuousClock.now - start
        holder.waitUntilExit()
        #expect(waited > .milliseconds(80))
        #expect(PrismSessionStore(rootDirectory: root).index.count == 2)
    }
}
