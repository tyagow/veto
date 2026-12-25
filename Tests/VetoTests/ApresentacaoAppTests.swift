import AppKit
@testable import ApresentacaoApp
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxRefine
@testable import PrismTool
import SwiftUI
import Testing

/// The app Veto: the Chat, the Refinar, the presentation and the studio.
@MainActor
@Suite("Veto app", .serialized)
struct ApresentacaoAppTests {
    private func store(_ name: String = UUID().uuidString) throws -> UserDefaults { try #require(UserDefaults(suiteName: "apresentacao.tests." + name)) }

    private func keys(_ code: UInt32) -> HotkeyDescriptor { HotkeyDescriptor(keyCode: code, carbonModifiers: ShortcutAction.screen.standard!.carbonModifiers) }

    private func stage() -> PresentationStageController {
        // A model that never answers: these tests are about what opens and what closes.
        let planner = PresentationPlanner { _, _, _, _ in try await Task.sleep(for: .seconds(60)); return "" }
        return PresentationStageController(model: PresentationStageModel(planner: planner, preferences: PresentationPreferences(defaults: UserDefaults(suiteName: "apresentacao.tests.look")!)))
    }

    private func text(_ text: String) -> IngestedText { IngestedText(text: text, sourceAppName: "Notas", method: "teste") }

    @Test("The shortcuts are the ones of MiniBox")
    func standardShortcuts() {
        #expect(ShortcutAction.screen.standard?.displayString == "⌥⇧P")
        #expect(ShortcutAction.clipboard.standard?.displayString == "⌥⇧C")
        #expect(ShortcutAction.refine.standard?.displayString == "⌥⇧R")
        #expect(ShortcutAction.online.standard?.displayString == "⌥⇧O")
    }

    @Test("What an older MiniBox answers to: its defaults, its changes, and nothing it turned off")
    func olderShortcuts() throws {
        let saved = try store()
        let shared = Set(ShortcutAction.allCases.filter { $0.inMiniBox != nil }.compactMap(\.standard))
        #expect(MiniBoxNeighbor.shortcuts(in: saved, hasChat: true) == shared && shared.count == 14)

        saved.set(try JSONEncoder().encode(["prism.presentation": keys(40)]), forKey: "minibox.customHotkeys")
        #expect(MiniBoxNeighbor.shortcuts(in: saved, hasChat: true) == shared.subtracting([ShortcutAction.screen.standard!]).union([keys(40)]))

        saved.set(ShortcutAction.allCases.compactMap { $0.inMiniBox?.action }, forKey: "minibox.clearedHotkeys")
        #expect(MiniBoxNeighbor.shortcuts(in: saved, hasChat: true).isEmpty)

        let off = try store()
        off.set(["prism", "refine"], forKey: "minibox.disabledAppIDs")
        #expect(MiniBoxNeighbor.shortcuts(in: off, hasChat: true) == [.cmdShiftK], "the search belongs to no mini-app")
    }

    @Test("A MiniBox without the Chat leaves its keys free, also an old choice of them")
    func freeShortcuts() throws {
        let saved = try store()
        #expect(MiniBoxNeighbor.shortcuts(in: saved, hasChat: false) == [.cmdShiftK])
        saved.set(try JSONEncoder().encode(["prism.quick-chat": keys(40), "refine": keys(41), "snapshot": keys(42)]), forKey: "minibox.customHotkeys")
        #expect(MiniBoxNeighbor.shortcuts(in: saved, hasChat: false) == [.cmdShiftK, keys(42)])

        let app = FileManager.default.temporaryDirectory.appending(path: "split-\(UUID().uuidString).app"), contents = app.appending(path: "Contents")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        #expect(MiniBoxNeighbor.hasChat(in: nil) && MiniBoxNeighbor.hasChat(in: app))
        try (["ChatIsInVeto": true] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        #expect(!MiniBoxNeighbor.hasChat(in: app))
        // The Veto opens with the Mac from then on. Turned off by hand later, it stays off.
        let own = try #require(UserDefaults(suiteName: "login-\(UUID().uuidString)"))
        var turnedOn = 0
        #expect(!LoginStart.follow(nil, in: own, isOn: { false }) { turnedOn += 1 } && turnedOn == 0)
        #expect(LoginStart.follow(app, in: own, isOn: { false }) { turnedOn += 1 } && turnedOn == 1)
        #expect(!LoginStart.follow(app, in: own, isOn: { false }) { turnedOn += 1 } && turnedOn == 1)
    }

    @Test("The texts call the neighbor by the name its own bundle shows")
    func neighborName() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "name-\(UUID().uuidString).app"), contents = app.appending(path: "Contents")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        #expect(MiniBoxNeighbor.name(of: nil) == "MiniBox" && MiniBoxNeighbor.name(of: app) == "MiniBox")
        try (["CFBundleName": "Outro", "CFBundleDisplayName": "Caixa"] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        #expect(MiniBoxNeighbor.name(of: app) == "Caixa")
    }

    @Test("While MiniBox is open it keeps the shortcut; when it closes the shortcut comes here")
    func sharesShortcuts() throws {
        let defaults = try store()
        final class Veto { var keys: Set<HotkeyDescriptor> = [] }
        let veto = Veto()
        veto.keys = [keys(111), keys(103)]
        let shortcuts = Shortcuts(defaults: defaults, taken: { veto.keys }, run: { _ in })
        // The other actions stay without keys: a test must not take a shortcut of this Mac.
        let others = ShortcutAction.allCases.filter { ![.screen, .clipboard].contains($0) }
        for action in others { shortcuts.set(nil, for: action) }
        func states(_ screen: Shortcuts.State, _ clipboard: Shortcuts.State) -> [ShortcutAction: Shortcuts.State] {
            Dictionary(uniqueKeysWithValues: others.map { ($0, .off) }).merging([.screen: screen, .clipboard: clipboard]) { $1 }
        }
        shortcuts.set(keys(111), for: .screen)
        shortcuts.set(keys(103), for: .clipboard)
        #expect(shortcuts.states == states(.withMiniBox, .withMiniBox))
        veto.keys = []
        shortcuts.refresh()
        #expect(shortcuts.states == states(.ready, .ready))
        shortcuts.set(nil, for: .screen)
        shortcuts.set(nil, for: .clipboard)
        #expect(shortcuts.states == states(.off, .off))
        // A shortcut that was removed stays removed the next time.
        #expect(Shortcuts(defaults: defaults, taken: { [] }, run: { _ in }).keys.isEmpty)
    }

    @Test("A choice saved before the talk existed still gives the talk its shortcut")
    func newShortcut() throws {
        let defaults = try store()
        defaults.set(try JSONEncoder().encode(["clipboard": keys(103)]), forKey: "apresentacao.shortcuts")
        let found = Shortcuts(defaults: defaults, taken: { [] }, run: { _ in }).keys
        #expect(found[.screen] == nil)
        #expect(found[.clipboard] == keys(103))
        #expect(found[.talk]?.displayString == "⌥⇧B" && found[.studio] == nil)
    }

    @Test("The icon of the installed app is the mark that the windows show")
    func iconIsTheMark() throws {
        let script = try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../scripts/generate-icon.swift").standardizedFileURL, encoding: .utf8)
        let line = try #require(script.split(separator: "\n").first { $0.contains("let pieces:") }).split(separator: "=", maxSplits: 1)[1]
        let drawn = line.matches(of: /\(([\d.]+), ([\d.]+)\)/).map { CGPoint(x: Double($0.output.1)!, y: Double($0.output.2)!) }
        var mark: [CGPoint] = []
        VetoMark().path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).forEach { switch $0 { case .move(let to), .line(let to): mark.append(to); default: break } }
        #expect(drawn == mark && mark.count == 9)
    }

    @Test("The settings of MiniBox count here, also when they change, and an old copy does not hide them")
    func sharesSettings() throws {
        let vetoName = "apresentacao.tests." + UUID().uuidString, ownName = "apresentacao.tests." + UUID().uuidString
        let veto = try #require(UserDefaults(suiteName: vetoName)), own = try #require(UserDefaults(suiteName: ownName))
        defer { own.removeSuite(named: vetoName); veto.removePersistentDomain(forName: vetoName); own.removePersistentDomain(forName: ownName) }
        own.set(true, forKey: "apresentacao.importedFromVeto")
        own.set(0.0, forKey: MiniBoxAppearance.levelKey)
        own.set("fica", forKey: "apresentacao.shortcuts")
        veto.set(1.0, forKey: MiniBoxAppearance.levelKey)
        let remote = MiniBoxAIProfile(backend: .openAICompatible, model: "flash", endpointURL: "http://192.168.0.10:8001/v1")
        veto.set(try JSONEncoder().encode(["visual": remote]), forKey: MiniBoxNeighbor.routesKey)
        MiniBoxNeighbor.share(with: own, domain: ownName, from: vetoName)
        #expect(MiniBoxAppearance(defaults: own, followsSystem: false).level == 1)
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(defaults: own)?.resolvedEndpointURL == "http://192.168.0.10:8001/v1")
        #expect(own.string(forKey: "apresentacao.shortcuts") == "fica")

        // An order of this app alone, and back to the one of MiniBox, which never changes.
        let other = try #require(MiniBoxAIOrder.server(name: "Escritório", address: "http://192.168.0.20:8001/v1", model: "", key: ""))
        MiniBoxAIOrder.save([other], in: own)
        #expect(MiniBoxAIOrder.readers(in: own) == [other])
        #expect(MiniBoxAIOrder.readers(in: veto).first?.profile.resolvedEndpointURL == "http://192.168.0.10:8001/v1")
        MiniBoxAIOrder.save([], in: own)
        #expect(MiniBoxAIOrder.readers(in: own).map(\.name) == ["Outro Mac", "Este Mac"])
    }

    @Test("The first of the list answers the quick questions of the Chat, and its other routes stay as they are")
    func keepsRoutes() throws {
        let own = try store()
        let agent = PrismProfile(backend: .openAICompatible, model: "agente", effort: .high, endpointURL: "http://192.168.0.10:8001/v1")
        own.set(try JSONEncoder().encode(PrismRoutingTable(summary: agent, visual: agent, agent: agent)), forKey: MiniBoxNeighbor.routesKey)
        AIOrder.lead(try #require(MiniBoxAIOrder.server(name: "", address: "http://192.168.0.20:8001/v1", model: "novo", key: "")), in: PrismConfigStore(defaults: own))
        let table = PrismConfigStore(defaults: own).routing
        #expect(table.summary.model == "novo" && table.audioBrief.model == "novo" && table.summary.effort == .low)
        #expect(table.visual == agent && table.agent == agent)
    }

    @Test("An edit keeps the saved key only while the address is the same")
    func draftKey() throws {
        let saved = try #require(MiniBoxAIOrder.server(name: "Servidor", address: "https://exemplo.test/v1", model: "m", key: "segredo"))
        var draft = AIDraft(saved)
        #expect(draft.key.isEmpty, "the key is never shown again")
        draft.name = "Outro nome"
        #expect(draft.result?.id == saved.id && draft.result?.name == "Outro nome" && draft.result?.profile.apiKey == "segredo")
        draft.address = "https://outro.test/v1"
        #expect(draft.result?.profile.apiKey.isEmpty == true)
        draft.address = "http://outro.test/v1"
        #expect(draft.result == nil)
    }

    /// macOS closes an app that asks for one of these without saying why.
    @Test("The app says why it uses the screen, the microphone, the voice and the camera")
    func permissions() throws {
        let script = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts/build.sh"), encoding: .utf8)
        for key in ["ScreenCapture", "Microphone", "SpeechRecognition", "Camera", "LocalNetwork"] { #expect(script.contains("<key>NS\(key)UsageDescription</key>"), "\(key)") }
        // The dictation runs only on this Mac (MiniBoxDictationPrivacyTests), and the words of macOS and of the welcome say the same.
        #expect(!script.contains("servidores") && script.contains("O som vira texto neste Mac."))
        #expect(VetoPermission.microphone.explanation.contains("O som vira texto neste Mac."))
    }

    @Test("The conversations are copied one time before the Chat writes, and without a copy the Chat stays closed")
    func backup() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appending(path: "chat-backup-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let conversations = root.appending(path: "Prism"), folder = root.appending(path: "Veto-backups"), defaults = try store()
        // Nothing to copy yet.
        #expect(ConversationBackup.make(of: conversations, in: folder, defaults: defaults))
        #expect(!files.fileExists(atPath: folder.path))

        let store = PrismSessionStore(rootDirectory: conversations)
        store.saveSession(PrismSessionRecord(title: "antiga", sourceAppName: "Quick Chat", captureMethod: "Quick Chat", sourceText: "antiga"), imagePNGData: nil)
        #expect(ConversationBackup.make(of: conversations, in: folder, defaults: defaults))
        store.clearUnpinned()
        #expect(ConversationBackup.make(of: conversations, in: folder, defaults: defaults))
        let copies = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(copies.count == 1)
        // The copy opens, with what was there before.
        #expect(PrismSessionStore(rootDirectory: try #require(copies.first)).index.map(\.title) == ["antiga"])

        // A file where the folder must be: the copy is not possible.
        let blocked = root.appending(path: "arquivo")
        try Data().write(to: blocked)
        #expect(!ConversationBackup.make(of: conversations, in: blocked, defaults: try self.store()))
    }

    @Test("A fact and a folder kept in one app survive the next change of the other one")
    func sharesMemory() throws {
        let both = try store()
        let here = AssistantMemory(defaults: both), there = AssistantMemory(defaults: both)
        here.remember("Prefiro respostas curtas")
        there.remember("Trabalho em Lisboa")
        #expect(Set(AssistantMemory(defaults: both).facts.map(\.text)) == ["Prefiro respostas curtas", "Trabalho em Lisboa"])
        let one = PrismWorkspaceStore(defaults: both), two = PrismWorkspaceStore(defaults: both)
        one.pinProject(path: "/usr")
        two.pinProject(path: "/tmp")
        #expect(PrismWorkspaceStore(defaults: both).savedProjects.count == 2)
    }

    @Test("A reading choice made in one app is there when the other one presents")
    func sharesReading() async throws {
        let both = try store()
        let here = PresentationPreferences(defaults: both), there = PresentationPreferences(defaults: both)
        there.text = 1.4
        there.colors = .contrast
        #expect(here.text == 1)
        let planner = PresentationPlanner { _, _, _, _ in try await Task.sleep(for: .seconds(60)); return "" }
        let launcher = PresentationLauncher(stage: PresentationStageController(model: PresentationStageModel(planner: planner, preferences: here))) { _, _ in nil }
        launcher.present(.clipboard)
        #expect(here.text == 1.4 && here.colors == .contrast)
        launcher.stage.close()
    }

    @Test("A newer capture of MiniBox ends the one of the presentation")
    func stopsReading() async {
        let stage = stage()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let launcher = PresentationLauncher(stage: stage) { _, _ in
            for await _ in gate { break }
            return self.text("Chegou tarde")
        }
        var starts = 0
        launcher.onStart = { starts += 1 }
        launcher.present(.screen)
        let late = launcher.reading
        launcher.stopReading()
        open.yield()
        await late?.value
        #expect(starts == 1 && stage.model.source == nil)
        stage.close()
    }

    @Test("Only a text that is one link is read as a link")
    func links() {
        #expect(PresentationLink.isLink("https://youtu.be/dQw4w9WgXcQ"))
        #expect(PresentationLink.isLink("https://empresa.slack.com/archives/C0123456789/p1700000000000100"))
        #expect(!PresentationLink.isLink("Veja https://youtu.be/dQw4w9WgXcQ quando puder"))
        #expect(!PresentationLink.isLink("Um texto qualquer"))
    }

    @Test("An address on the internet needs https; one on the own network does not")
    func addresses() {
        #expect(MiniBoxAIOrder.server(name: "", address: "http://100.65.1.2:8001/v1", model: "", key: "")?.isPrivate == true)
        #expect(MiniBoxAIOrder.server(name: "", address: "https://api.exemplo.test/v1", model: "m", key: "k")?.isPrivate == false)
        #expect(MiniBoxAIOrder.server(name: "", address: "http://api.exemplo.test/v1", model: "m", key: "k") == nil)
        #expect(MiniBoxAIOrder.server(name: "", address: "qualquer coisa", model: "", key: "") == nil)
    }

    @Test("The same request closes the stage, another one changes what is shown")
    func toggles() async {
        let stage = stage()
        let launcher = PresentationLauncher(stage: stage, read: { kind, _ in self.text("Texto de \(kind.rawValue)") },
                                            isOpen: { _ in stage.model.source != nil })
        launcher.present(.screen)
        await launcher.reading?.value
        #expect(stage.model.source?.kind == .screen)
        launcher.present(.clipboard)
        await launcher.reading?.value
        #expect(stage.model.source?.kind == .clipboard)
        launcher.present(.clipboard)
        #expect(stage.model.source == nil && launcher.reading == nil)
    }

    @Test("⌥⇧O reads the screen with Claude, and ⌥⇧P after it is private again")
    func onlineShortcut() async {
        let stage = stage()
        let launcher = PresentationLauncher(stage: stage, read: { _, _ in self.text("Uma senha: password=abc12345xyz") }, isOpen: { _ in stage.model.source != nil })
        launcher.present(.screen, online: true)
        #expect(stage.model.isOnline && stage.model.readingOrigin.contains("Online"))
        await launcher.reading?.value
        #expect(stage.model.source?.kind == .screen && stage.model.readingError == PresentationOnline.secret)
        launcher.present(.screen)
        await launcher.reading?.value
        #expect(!stage.model.isOnline && !stage.model.readingOrigin.contains("Online") && stage.model.status == .thinking)
        launcher.present(.screen)
        #expect(stage.model.source == nil)
    }

    @Test("A stage closed while it reads does not come back")
    func closedWhileReading() async {
        let stage = stage()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let launcher = PresentationLauncher(stage: stage) { _, _ in
            for await _ in gate { break }
            return self.text("Chegou tarde")
        }
        launcher.present(.screen)
        let late = launcher.reading
        stage.close()
        open.yield()
        await late?.value
        #expect(stage.model.source == nil)
    }

    @Test("Nothing to read says why, with the name of this app")
    func missing() async {
        #expect(PresentationSource.missing(.screen, canSeeScreen: false).contains("O Veto precisa"))
        let stage = stage()
        let launcher = PresentationLauncher(stage: stage) { _, _ in nil }
        launcher.present(.clipboard)
        await launcher.reading?.value
        #expect(stage.model.status == .empty)
        stage.close()
    }

    @Test("The dot is the one of MiniBox with only the options of this app")
    func dotOptions() throws {
        let app = ApresentacaoDelegate()
        let defaults = try store()
        let dot = FloatingDot(defaults: defaults, miniBox: nil) { app.dotActions() }
        dot.center.pointer = { CGPoint(x: 400, y: 400) }
        dot.center.open()
        defer { dot.center.close() }
        // Every action is in sight, with the readings first.
        #expect(dot.center.model.actions.map(\.id) == ["screen", "online", "clipboard", "explain", "refine", "listen", "diagram", "voice", "selection",
                                                        "talk", "prompt", "chat", "studio", "anonymous", "assistant", "panel", "settings", "search"])
        let all = app.dotActions()
        #expect(Set(all.map(\.key)).count == all.count)
        #expect(Set(all.map(\.id)).isSuperset(of: ShortcutAction.allCases.filter { !ShortcutAction.rare.contains($0) }.map(\.rawValue)))
        #expect(dot.center.model.buttonName.hasPrefix("Ler esta janela"))
        #expect(MiniBoxCenterModel().buttonName == "Abrir o Radar · Passe o cursor para ações")
    }

    @Test("The first place of the dot never covers the dot of MiniBox; after that it stays where it was left")
    func dotPlace() throws {
        for y in [nil, 0.0, 0.1, 0.5, 1.0] as [Double?] {
            let place = FloatingDot.beside(x: 0.3, y: y)
            #expect(place.x == 0.3 && (0...1).contains(place.y) && abs(place.y - (y ?? 0.6)) > 0.15)
        }
        let own = try store(), other = try store()
        other.set(0.5, forKey: "minibox.center.y")
        _ = FloatingDot(defaults: own, miniBox: other) { [] }
        #expect(abs(own.double(forKey: "minibox.center.y") - 0.34) < 0.001)
        own.set(0.9, forKey: "minibox.center.y")
        _ = FloatingDot(defaults: own, miniBox: other) { [] }
        #expect(own.double(forKey: "minibox.center.y") == 0.9)
    }

    @Test("The light turns while the AI works and ends with it")
    func dotWorks() throws {
        let dot = FloatingDot(defaults: try store(), miniBox: nil) { [] }
        let model = PresentationStageModel(preferences: PresentationPreferences(defaults: try store()))
        dot.isVisible = false
        dot.start(following: model)
        defer { dot.center.stopMonitoring() }
        dot.show(.thinking)
        #expect(dot.center.model.working)
        dot.show(.ready)
        #expect(!dot.center.model.working && dot.center.model.flash == .success)
    }

    @Test("From the dot, the front window is the subject")
    func frontWindowFirst() {
        let windows = [MiniBoxTextBridge.ScreenWindow(app: "Frente", frame: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
                       MiniBoxTextBridge.ScreenWindow(app: "Outra", frame: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))]
        let pieces: [MiniBoxTextBridge.ReadPiece] = [(CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.02), "da frente"),
                                                     (CGRect(x: 0.7, y: 0.5, width: 0.1, height: 0.02), "da outra")]
        #expect(MiniBoxTextBridge.screenText(pieces, windows: windows, pointer: CGPoint(x: 0.99, y: 0.4)).app == "Outra")
        #expect(MiniBoxTextBridge.screenText(pieces, windows: windows, pointer: CGPoint(x: -1, y: -1)).app == "Frente")
    }

    @Test("Writes a PNG of the Chat window", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_RENDER_PREVIEWS"] == "1"))
    func chatPreview() async throws {
        let env = ProcessInfo.processInfo.environment
        let directory = URL(fileURLWithPath: env["MINIBOX_PREVIEW_DIR"] ?? FileManager.default.temporaryDirectory.path, isDirectory: true)
        UserDefaults.standard.set(true, forKey: MiniBoxCalmLook.key)
        defer { UserDefaults.standard.removeObject(forKey: MiniBoxCalmLook.key) }
        let app = PrismMiniApp(presentation: PresentationLauncher { _, _ in nil }, hasImageStudio: false), size = CGSize(width: 1_120, height: 740)
        let host = NSHostingView(rootView: ChatWindowView(app: app, openSettings: {}).frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(700))
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("chat-window.png"))
    }
}
