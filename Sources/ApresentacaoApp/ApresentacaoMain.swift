import AppKit
import MiniBoxBrainstorm
import MiniBoxCore
import MiniBoxPresentation
import MiniBoxPrompt
import PrismTool
import MiniBoxRefine
import SwiftUI

/// The app for text and ideas: the Chat, the Refinar and the presentation of MiniBox, and the brainstorm studio.
@main
@MainActor
final class ApresentacaoDelegate: NSObject, NSApplicationDelegate {
    /// The reading choices are the ones of MiniBox, and a change made here is a change there.
    private lazy var launcher = PresentationLauncher(stage: PresentationStageController(preferences: PresentationPreferences(defaults: MiniBoxNeighbor.defaults ?? .standard)))
    /// The same letters, colors and motion as the presentation.
    private lazy var studio = BrainstormStudio(preferences: launcher.stage.model.preferences)
    /// The templates and the history are the ones of MiniBox.
    private lazy var refine = RefinePanelController(store: RefineStore(defaults: MiniBoxNeighbor.defaults ?? .standard))
    /// Nil when there is no copy of the conversations: without it this app does not write in them.
    private lazy var chat: ChatWindow? = ConversationBackup.make() ? ChatWindow(presentation: launcher) { [unowned self] in settings.show() } : nil
    /// What was opened before, by day, with one field to find it.
    private let history = CommandPaletteController(showsHistory: true)
    /// The same big panel as MiniBox, with the blocks of this app. Its choices are its own.
    private lazy var panel = MiniBoxPanelController(widgetsKey: "apresentacao.painel.widgets") { [unowned self] in
        [ChatPanelWidget { [unowned self] in chat?.app }, HistoryPanelWidget()]
    }
    /// Makes a good prompt out of a loose one, and puts it back where it came from.
    private lazy var prompts = PromptDesk(keepsWork: true)
    /// The field of the start page. It looks in everything that has a date: readings, prompts, talks, chats and refined texts.
    private lazy var homeSearch = HomeSearch { [unowned self] in MiniBoxCommandSearch.shared.recall($0, limit: 30).map { opening(HomeItem($0), $0.category) } }
    /// Reads what the iPhone sends.
    private let phone = PhoneDesk.shared
    private lazy var shortcuts = Shortcuts { [unowned self] in run($0) }
    private lazy var dot = FloatingDot { [unowned self] in dotActions() }
    private lazy var settings: SettingsWindow = SettingsWindow(home: { [unowned self] in home($0) }) { [unowned self] page in
        SettingsView(shortcuts: shortcuts, look: launcher.stage.model.preferences, dot: dot, studio: studio, openTemplates: { [unowned self] in templates.show() },
                     back: { [unowned self] in settings.stage.fromHome ? { [unowned self] in settings.stage.fromHome = false; settings.stage.page = .home } : nil }, page: page)
    }
    /// The app that was in front when the start page opened: the one "Ler" reads, and where the reply goes.
    private var front: NSRunningApplication?

    private lazy var templates = MiniBoxShellWindow(title: L("Templates do Refinar"), key: "apresentacao.refine") { [unowned self] in
        AnyView(RefineTemplatesEditorView(store: refine.store) { [unowned self] in refine.openCapturingFrontmost() }.miniBoxDisplay())
    }
    private let guest = MiniBoxKnowledgeGuest(isOpen: { MiniBoxNeighbor.isRunning }) { item in
        MiniBoxAppLink.shared.send(MiniBoxAppMessage(.thing).with { $0.item = item }, to: MiniBoxAppLink.miniBox)
    }
    private var slackSettings: (any NSObjectProtocol)?

    static func main() {
        // Before anything reads a setting. The app writes the calm look each time it opens, so that key says it was open before.
        InterfaceLanguage.keepPortuguese(usedBefore: UserDefaults.standard.object(forKey: MiniBoxCalmLook.key) != nil)
        MiniBoxNeighbor.share()
        MiniBoxSharedSettings.defaults = MiniBoxNeighbor.defaults ?? .standard
        UserDefaults.standard.set(true, forKey: MiniBoxCalmLook.key)
        let app = NSApplication.shared
        VetoColor.current.apply()
        let delegate = ApresentacaoDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = editMenu()
        app.run()
    }

    private func run(_ action: ShortcutAction) {
        switch action {
        case .search:
            // The Chat brings its conversations to the list.
            _ = chat
            history.toggle()
        case .screen: launcher.present(.screen)
        case .clipboard: launcher.present(.clipboard)
        case .online: launcher.present(.screen, online: true)
        case .refine: refine.openCapturingFrontmost()
        case .studio: toggleStudio()
        case .prompt: prompts.toggle()
        case .talk: prompts.toggle(isTalk: true)
        case .chat: withChat { $0.triggerPrimaryAction() }
        case .explain: withChat { $0.analyzeSelectedText() }
        case .listen: withChat { $0.briefSelectedText() }
        case .voice: withChat { $0.talkAboutClipboard() }
        case .diagram: withChat { $0.drawClipboard() }
        case .anonymous: withChat { $0.openAnonymousChat() }
        case .assistant: withChat { $0.openAssistant() }
        case .dictate: refine.openCapturingFrontmost(startDictating: true)
        case .window, .slack, .copied, .radar, .reopen, .pause:
            withChat { app in app.additionalShortcuts.first { $0.id == action.inMiniBox?.action }?.perform() }
        }
    }

    private func withChat(_ run: (PrismMiniApp) -> Void) {
        guard let chat else {
            return ToastHUD.shared.show(title: L("O Chat não abriu"), subtitle: L("Não consegui copiar as conversas antes. Veja se há espaço no disco e abra o app de novo."),
                                        symbolName: "externaldrive.badge.exclamationmark", accent: MiniBoxTheme.signalAmber)
        }
        run(chat.app)
    }

    /// A question goes to the Chat, about what was on the iPhone. With none, it is the full reading.
    private func open(_ item: PhoneItem, isQuiet: Bool) {
        guard let ask = item.ask, !ask.isEmpty else {
            if isQuiet { return PhoneReadings.keep(name: item.name, text: item.text, picture: item.picture) }
            return launcher.present(fromPhone: item.name, text: item.text, picture: item.picture)
        }
        let id = "veto:iphone:" + UUID().uuidString
        withChat { $0.openChat(about: MiniBoxChatContext(id: id, sourceAppID: "presentation", sourceItemID: id, kind: .snapshot, title: item.name, body: item.text), asking: ask, isQuiet: isQuiet) }
    }

    /// One at a time: two stages on one display would cover each other.
    private func toggleStudio() {
        if launcher.stage.isVisible { launcher.stage.close() }
        studio.toggle()
    }

    /// What was being said is on disk, and the microphone closes with the app.
    func applicationWillTerminate(_ notification: Notification) { if studio.isOpen { studio.close() } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        phone.onOpen = { [unowned self] in open($0, isQuiet: $1) }
        phone.follow()
        let reading = launcher.stage.model
        reading.preferences.adoptSheetOnce()
        launcher.screenClipboard = {
            if let text = SelectedTextIngestor.captureClipboardText() { return text.text }
            return await SelectedTextIngestor.captureClipboardPicture()?.text
        }
        history.traceStill = { [weak reading] in reading?.preferences.motion == .still }
        reading.onReplyReading = { [unowned self] draft, source in
            let field = launcher.stage.takeReplyField()
            launcher.stage.close()
            refine.writeFromReading(draft: draft, source: source.lines.joined(separator: "\n"), name: source.name, field: field)
        }
        reading.onReplyDecided = { [unowned self] text, source in
            let field = launcher.stage.takeReplyField()
            launcher.stage.close()
            refine.useReply(text, name: source.name, field: field)
        }
        reading.onAskReading = { [unowned self] source in
            let id = launcher.stage.model.readingID
            // Each subject has a conversation of its own.
            let topic = launcher.stage.model.readSelection.map { ":\($0)" } ?? ""
            // What was already asked on the page goes along. Closing the stage clears it.
            let asked = launcher.stage.model.askedSoFar
            launcher.stage.close()
            let context = MiniBoxChatContext(id: "veto:ler:" + id + topic, sourceAppID: "presentation", sourceItemID: id,
                                             kind: .other, title: source.name, body: source.lines.joined(separator: "\n") + asked)
            withChat { $0.openChat(about: context) }
        }
        studio.onWrite = { [unowned self] plan in
            let pid = MiniBoxTextBridge.resolveExternalApplication()?.processIdentifier
            let id = studio.currentID
            studio.close()
            refine.presentAnswer(plan, sourcePID: pid, canPasteBack: pid != nil, backToPlan: { [weak self] in
                self?.studio.openPlan(id)
            })
        }
        reading.onThinkReading = { [unowned self] source in
            launcher.stage.close()
            studio.open(reading: source)
        }
        launcher.onStart = { [unowned self] in
            if studio.isOpen { studio.close() }
            chat?.app.stopCapture()
            // The order may have changed since the last reading.
            let pair = MiniBoxAIOrder.pair()
            (reading.reviewProfile, reading.secondProfile) = (pair?.first, pair?.second)
        }
        MiniBoxHandoff.shared.onRefineText = { [unowned self] in refine.presentAnswer($0, sourcePID: $1, canPasteBack: $2) }
        slackSettings = NotificationCenter.default.addObserver(forName: MiniBoxSlackTokenStore.openSettingsNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.show(at: .chat) }
        }
        launcher.registerSearch()
        history.onAsk = { [unowned self] item in
            withChat { $0.openChat(about: item.historyContext) }
        }
        refine.registerSearch()
        studio.registerSearch()
        prompts.registerSearch()
        // A long text is read from the disk after the first answer.
        MiniBoxCommandSearch.shared.onMore[ObjectIdentifier(homeSearch)] = { [weak self] in self?.homeSearch.more() }
        MiniBoxCommandSearch.shared.registerTextSize()
        connectMiniBox()
        MiniBoxCommandSearch.shared.registerProvider(id: "apresentacao.actions") { [unowned self] query in actions(query) }
        shortcuts.start()
        dot.center.traceCount = { [weak self] in await self?.guest.waiting() }
        dot.center.traceRecents = { [weak self] in
            self?.launcher.stage.model.warmUp()
            return self?.recentActions() ?? []
        }
        dot.start(following: launcher.stage.model, launcher: launcher)
        LoginStart.follow(MiniBoxNeighbor.url)
        // Opened by hand, it must be seen at once. At login, and after a build, only the dot is there.
        let isLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let isQuiet = isLogin || ProcessInfo.processInfo.arguments.contains("--quiet")
        if !Permissions.hasScreenRecordingPermission { settings.show(.welcome) }
        else if !isQuiet { showHome() }
        // A new build has new instructions, which the model never saw. Any other start leaves its memory alone.
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, known = "apresentacao.warmed"
        if let build, UserDefaults.standard.string(forKey: known) != build {
            UserDefaults.standard.set(build, forKey: known)
            launcher.stage.model.warmUp()
        }
    }

    /// What this app asks of MiniBox: a card in the Radar, the meeting of a conversation, and what the assistant may know.
    private func connectMiniBox() {
        let send: @MainActor (MiniBoxAppMessage) -> Void = { MiniBoxAppLink.shared.send($0, to: MiniBoxAppLink.miniBox) }
        MiniBoxHandoff.shared.onBroadcastToTicker = { entity in
            send(MiniBoxAppMessage(.radar, entity.details ?? entity.combinedText).with {
                $0.title = entity.title ?? entity.text
                $0.source = entity.sourceName
                $0.address = entity.urlString
                $0.channel = entity.channel
                $0.priority = entity.priority
                $0.minutes = entity.ttlMinutes
            })
        }
        for id in ["meetings", "ticker"] {
            MiniBoxChatSurface.shared.registerSource(id) { reference, seconds in
                send(MiniBoxAppMessage(.source).with { $0.reference = reference; $0.seconds = seconds })
                return true
            }
        }
        guest.register()
        if let chat { MiniBoxKnowledge.shared.register(chat.app.knowledgeSource()) }
        dot.center.ideas = { [unowned self] in chat?.app.screenIdeas() }
    }

    /// A message of MiniBox. Any other address does nothing.
    func application(_ application: NSApplication, open urls: [URL]) {
        for message in urls.compactMap({ MiniBoxAppLink.shared.take($0, as: MiniBoxAppLink.veto) }) { withChat { $0.receive(message) } }
    }

    /// Opening the app again is the way in when the dot is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHome()
        return false
    }

    // MARK: The start page

    private func showHome() {
        MiniBoxTextBridge.rememberFrontmostExternalApp()
        front = MiniBoxTextBridge.resolveExternalApplication()
        launcher.stage.model.warmUp()
        settings.show(.home)
    }

    private func home(_ stage: SettingsWindow.Stage) -> VetoHome {
        func keys(_ action: ShortcutAction) -> String { shortcuts.states[action] == .off ? "" : shortcuts.keys[action]?.displayString ?? "" }
        func leaving(_ run: @escaping () -> Void) -> () -> Void { { [unowned self] in settings.close(); run() } }
        func tool(_ action: ShortcutAction) -> VetoHome.Tool {
            VetoHome.Tool(id: action.rawValue, title: action.title, detail: action.detail, symbol: action.symbol, keys: keys(action)) { [unowned self] in
                // The marked text and the message box are of the app behind.
                behind { [weak self] in self?.run(action) }
            }
        }
        let app = front.flatMap { app in app.localizedName.flatMap { name in app.icon.map { (name: name, icon: $0) } } }
        return VetoHome(front: app, keys: (keys(.screen), keys(.clipboard), keys(.online)), recent: lately(14), tools: [.explain, .refine, .listen, .prompt, .talk, .chat].map(tool),
        canReadScreen: Permissions.hasScreenRecordingPermission,
        readScreen: { [unowned self] in behind { [weak self] in self?.launcher.present(.screen, fromDot: true) } },
        readOnline: { [unowned self] in behind { [weak self] in self?.launcher.present(.screen, fromDot: true, online: true) } },
        readCopied: leaving { [unowned self] in launcher.present(.clipboard, fromDot: true) },
        drop: { [unowned self] in launcher.present(dropped: $0); settings.close() },
        allow: { [unowned self] in settings.show(.welcome) },
        search: homeSearch,
        settings: { [unowned self] in settings.show(.settings) },
        close: { [unowned self] in settings.close() })
    }

    /// Readings, and what was made, in one line of time. A reading says what it asks; the search does not know that.
    private func lately(_ count: Int) -> [HomeItem] {
        let read = recent(count).map { opening(HomeItem($0), .presentation) }
        let made = MiniBoxCommandSearch.shared.recall("", limit: count * 4).filter { $0.category != .presentation }.prefix(count).map { opening(HomeItem($0), $0.category) }
        return Array((read + made).sorted { $0.opened > $1.opened }.prefix(count))
    }

    /// The start page leaves first. A prompt goes to the message box of the app behind, so that app comes back in front.
    private func opening(_ item: HomeItem, _ category: MiniBoxSearchCategory) -> HomeItem {
        var item = item
        if let phone = PhoneMark.read(item.place) { (item.title, item.place) = (phone, "iPhone") }
        let open = item.open
        item.open = { [unowned self] in if category == .prompt { behind(open) } else { settings.close(); open() } }
        return item
    }

    /// Works on the window behind the start page as if Veto had never been in front of it.
    private func behind(_ run: @escaping @MainActor () -> Void) {
        settings.close()
        let app = front
        Task { @MainActor in
            app?.activate()
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(40))
                if app == nil || NSWorkspace.shared.frontmostApplication == app { break }
            }
            run()
        }
    }

    /// The last readings. One made for the iPhone has no page on this Mac yet, but its conclusion is known.
    private func recent(_ count: Int) -> [PresentationRecent] {
        launcher.recent(count).map { item in
            guard let phone = PhoneMark.read(item.place) else { return item }
            var item = item
            (item.title, item.place) = (phone, "iPhone")
            return item
        }
    }

    /// What can be done, after what was opened.
    private func actions(_ query: String) -> [MiniBoxSearchResult] {
        dotActions().filter { $0.id != ShortcutAction.search.rawValue }.enumerated().compactMap { index, action in
            MiniBoxCommandSearch.matchScore(query: query, title: action.title, subtitle: action.detail).map {
                MiniBoxSearchResult(id: "action.\(action.id)", title: action.title, subtitle: action.detail, category: .action, symbolName: action.symbol,
                                    badge: action.shortcut.isEmpty ? nil : action.shortcut, score: $0 - index, perform: action.perform)
            }
        }
    }

    func dotActions() -> [MiniBoxCenterAction] {
        func keys(_ action: ShortcutAction) -> String { shortcuts.states[action] == .off ? "" : shortcuts.keys[action]?.displayString ?? "" }
        func present(_ kind: PresentationSource.Kind) -> @MainActor @Sendable () -> Void { { [unowned self] in launcher.present(kind, fromDot: true) } }
        func option(_ action: ShortcutAction, _ key: Character, color: Color = MiniBoxTheme.PlaceAccent.chat.color, perform: (@MainActor @Sendable () -> Void)? = nil) -> MiniBoxCenterAction {
            MiniBoxCenterAction(id: action.rawValue, title: action.title, detail: action.detail, key: key, symbol: action.symbol, color: color,
                                shortcut: keys(action), perform: perform ?? { [unowned self] in run(action) })
        }
        let reading = MiniBoxTheme.PlaceAccent.snapshot.color
        var result = [
            option(.search, "h"), option(.chat, "n"), option(.explain, "e"), option(.listen, "l"), option(.voice, "v"), option(.diagram, "d"), option(.anonymous, "o"),
            option(.screen, "t", color: reading, perform: present(.screen)),
            option(.clipboard, "c", perform: present(.clipboard)),
            option(.online, "i", color: reading) { [unowned self] in launcher.present(.screen, fromDot: true, online: true) },
            MiniBoxCenterAction(id: "selection", title: L("Ler o marcado"), detail: L("Lê só o que está marcado"), key: "m", symbol: "text.viewfinder",
                                color: MiniBoxTheme.PlaceAccent.meetings.color, perform: present(.selection)),
            option(.refine, "r"), option(.prompt, "g"), option(.talk, "b"), option(.studio, "u"),
            MiniBoxCenterAction(id: "panel", title: L("Painel"), detail: L("Chat e histórico em um monitor inteiro"), key: "p", symbol: "rectangle.inset.filled",
                                color: MiniBoxTheme.PlaceAccent.radar.color) { [unowned self] in panel.toggle() },
            option(.assistant, "s"),
            MiniBoxCenterAction(id: "settings", title: L("Ajustes"), detail: L("Letra, voz, atalhos e IA"), key: "a", symbol: "gearshape",
                                color: MiniBoxTheme.PlaceAccent.radar.color) { [unowned self] in settings.show() },
        ]
        // Every action is in sight, in the group of what the person has in hand.
        let groups = [("", ["screen", "online", "clipboard"]),
                      (L("Com o texto marcado"), ["explain", "refine", "listen", "diagram", "voice", "selection"]),
                      (L("Perguntar e pensar"), ["talk", "prompt", "chat", "studio", "anonymous"]),
                      (L("Veto"), ["assistant", "panel", "settings"]),
                      (L("Continuar de onde parou"), ["search"])]
        let order = groups.flatMap { group in group.1.map { (id: $0, group: group.0) } }
        for i in result.indices {
            guard let place = order.firstIndex(where: { $0.id == result[i].id }) else { continue }
            result[i].rank = place + 1
            result[i].group = order[place].group
            if result[i].id == ShortcutAction.refine.rawValue { result[i].short = L("Responder") }
            if result[i].id == ShortcutAction.prompt.rawValue { result[i].short = L("Prompt") }
            if result[i].id == "selection" { result[i].short = L("Ler") }
        }
        return result.sorted { ($0.rank ?? order.count + 1) < ($1.rank ?? order.count + 1) }
    }

    /// The two last readings, beside the search of the history.
    private func recentActions() -> [MiniBoxCenterAction] {
        recent(2).map { item in
            var action = MiniBoxCenterAction(id: "recent." + item.id.uuidString, title: item.title, detail: item.detail, key: "\0", symbol: "arrow.uturn.backward",
                                             color: MiniBoxTheme.PlaceAccent.chat.color, perform: item.open)
            action.group = L("Continuar de onde parou")
            action.ask = item.ask ?? ""
            return action
        }
    }

    /// Without a menu, ⌘V, ⌘W and ⌘Q do nothing in the settings window.
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        add(PresentationHost.name, [(L("Sair"), #selector(NSApplication.terminate), "q")])
        add(L("Editar"), [(L("Desfazer"), Selector(("undo:")), "z"), (L("Cortar"), #selector(NSText.cut), "x"), (L("Copiar"), #selector(NSText.copy), "c"),
                       (L("Colar"), #selector(NSText.paste), "v"), (L("Selecionar tudo"), #selector(NSText.selectAll), "a")])
        add(L("Janela"), [(L("Fechar"), #selector(NSWindow.performClose), "w")])
        return main
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") } // minibox-audit:ignore CRASH-001 -- unavailable: never made from a nib

    // AppKit sends menu actions on the main thread.
    @objc private func fire() {
        let run = run
        MainActor.assumeIsolated { run() }
    }
}
