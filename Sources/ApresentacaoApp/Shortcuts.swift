import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import Observation
import PrismTool

enum ShortcutAction: String, CaseIterable, Identifiable {
    case search, chat, explain, listen, voice, diagram, anonymous, refine, prompt, talk, studio, screen, clipboard, online
    case assistant, window, slack, copied, radar, reopen, dictate, pause

    /// The ones that most people do not need.
    static let rare: Set<Self> = [.assistant, .window, .slack, .copied, .radar, .reopen, .dictate, .pause]

    /// The others, with what is used every day first.
    static let common: [Self] = [.screen, .clipboard, .online, .explain, .refine, .listen, .prompt, .talk, .chat, .search, .voice, .diagram, .anonymous, .studio]

    var id: String { rawValue }
    /// One name for each action: on the start page, on the dot and in Ajustes.
    var title: String {
        switch self {
        case .search: L("Buscar no histórico")
        case .chat: L("Perguntar")
        case .explain: L("Explicar")
        case .listen: L("Ouvir")
        case .voice: L("Voz")
        case .diagram: L("Diagrama")
        case .anonymous: L("Conversa anônima")
        case .refine: L("Escrever a resposta")
        case .prompt: L("Montar uma prompt")
        case .talk: L("Brainstorm por voz")
        case .studio: L("Pensar em opções")
        case .screen: L("Ler esta janela")
        case .clipboard: L("Ler o que copiei")
        case .online: L("Ler com o Claude")
        case .assistant: L("Assistente")
        case .window: L("Abrir ou esconder o Chat")
        case .slack: L("Ler o link do Slack que copiei")
        case .copied: L("Explicar o texto copiado")
        case .radar: L("Mandar o texto marcado para o Radar")
        case .reopen: L("Voltar à última conversa")
        case .dictate: L("Ditar e melhorar o texto")
        case .pause: L("Pausar ou continuar o áudio")
        }
    }
    /// What the person gets, in a few words. Empty when the name already says it.
    var detail: String {
        switch self {
        case .search: L("Volte ao que você já abriu")
        case .chat: L("Uma conversa nova com a IA")
        case .explain: L("Simplifica o texto marcado")
        case .listen: L("Resume e fala o texto marcado")
        case .voice: L("Fale sobre o texto ou a tela")
        case .diagram: L("Desenha o texto marcado")
        case .anonymous: L("Some quando você fecha")
        case .refine: L("Melhora o texto marcado")
        case .prompt: L("Arruma o que você escreveu")
        case .talk: L("Fale solto. Ele pergunta e escreve")
        case .studio: L("Compare caminhos e saia com um plano")
        case .screen: L("A janela sob o mouse, com a conclusão")
        case .clipboard: L("Texto, link, imagem ou arquivo")
        case .online: L("Online: a tela e a cópia saem do Mac")
        case .assistant: L("O que precisa de você")
        case .window, .slack, .copied, .radar, .reopen, .dictate, .pause: ""
        }
    }
    var symbol: String {
        switch self {
        case .search: "clock.arrow.circlepath"
        case .chat, .window: "bubble.left"
        case .explain, .copied: "text.magnifyingglass"
        case .listen: "waveform"
        case .voice, .dictate: "mic"
        case .diagram: "point.3.connected.trianglepath.dotted"
        case .anonymous: "theatermasks"
        case .refine: "wand.and.stars"
        case .prompt: "text.badge.checkmark"
        case .talk: "waveform.and.mic"
        case .studio: "lightbulb"
        case .screen: "rectangle.3.group"
        case .clipboard: "doc.on.clipboard"
        case .online: "cloud"
        case .assistant: "tray"
        case .slack: "link"
        case .radar: "dot.radiowaves.left.and.right"
        case .reopen: "arrow.uturn.backward"
        case .pause: "playpause"
        }
    }
    /// The keys of MiniBox for the same action, and ⌥⇧B, ⌥⇧M and ⌥⇧O, which only this app has.
    var standard: HotkeyDescriptor? {
        let modifiers = switch self {
        case .chat, .search: cmdKey | shiftKey
        case .window: optionKey | cmdKey
        case .copied, .radar: controlKey | shiftKey
        default: optionKey | shiftKey
        }
        let key = switch self {
        case .search: kVK_ANSI_K
        case .chat, .explain, .window, .copied: kVK_ANSI_E
        case .listen: kVK_ANSI_L
        case .voice: kVK_ANSI_V
        case .diagram: kVK_ANSI_D
        case .anonymous: kVK_ANSI_A
        case .refine: kVK_ANSI_R
        case .prompt: kVK_ANSI_M
        case .talk: kVK_ANSI_B
        case .screen: kVK_ANSI_P
        case .clipboard: kVK_ANSI_C
        case .online: kVK_ANSI_O
        case .slack: kVK_ANSI_S
        case .radar: kVK_ANSI_T
        case .studio, .assistant, .reopen, .dictate, .pause: -1
        }
        guard key >= 0 else { return nil }
        return HotkeyDescriptor(keyCode: UInt32(key), carbonModifiers: UInt32(modifiers))
    }
    /// The same action in MiniBox: its mini-app, and the name its shortcut is saved with.
    @MainActor var inMiniBox: (app: String, action: String)? {
        switch self {
        case .search: ("", MiniBoxCommandSearch.openPaletteActionID)
        case .chat: ("prism", "prism")
        case .explain: ("prism", PrismMiniApp.selectionActionID)
        case .listen: ("prism", PrismMiniApp.audioBriefActionID)
        case .voice: ("prism", PrismMiniApp.voiceChatActionID)
        case .diagram: ("prism", PrismMiniApp.diagramActionID)
        case .anonymous: ("prism", PrismMiniApp.anonymousActionID)
        case .refine: ("refine", "refine")
        case .studio, .talk, .prompt, .online: nil
        case .screen: ("prism", PrismMiniApp.presentationActionID)
        case .clipboard: ("prism", PrismMiniApp.presentationClipboardActionID)
        case .assistant: ("prism", PrismMiniApp.assistantActionID)
        case .window: ("prism", PrismMiniApp.toggleVisibilityActionID)
        case .slack: ("prism", PrismMiniApp.slackClipboardActionID)
        case .copied: ("prism", PrismMiniApp.clipboardActionID)
        case .radar: ("prism", PrismMiniApp.sendToTickerActionID)
        case .reopen: ("prism", PrismMiniApp.reopenHistoryActionID)
        case .dictate: ("refine", "refine.dictate")
        case .pause: ("prism", PrismMiniApp.audioToggleActionID)
        }
    }
}

@MainActor
@Observable
final class Shortcuts {
    enum State: Equatable { case ready, off, withMiniBox, refused }

    private(set) var keys: [ShortcutAction: HotkeyDescriptor] = [:]
    private(set) var states: [ShortcutAction: State] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let taken: @MainActor () -> Set<HotkeyDescriptor>
    @ObservationIgnored private let run: (ShortcutAction) -> Void
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private static let key = "apresentacao.shortcuts"
    /// The actions that existed when the choice was saved. One that came later starts with its standard keys.
    private static let knownKey = "apresentacao.shortcuts.known"

    init(defaults: UserDefaults = .standard,
         taken: @escaping @MainActor () -> Set<HotkeyDescriptor> = { MiniBoxNeighbor.isRunning ? MiniBoxNeighbor.shortcuts(in: MiniBoxNeighbor.defaults ?? .init()) : [] },
         run: @escaping (ShortcutAction) -> Void) {
        self.defaults = defaults
        self.taken = taken
        self.run = run
        // An action that is missing from a saved choice was left without a shortcut on purpose.
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: HotkeyDescriptor].self, from: $0) }
        let known = defaults.stringArray(forKey: Self.knownKey) ?? [ShortcutAction.screen.rawValue, ShortcutAction.clipboard.rawValue]
        for action in ShortcutAction.allCases { keys[action] = saved.flatMap { known.contains(action.rawValue) ? .some($0[action.rawValue]) : nil } ?? action.standard }
        // ⌥⇧B was of the options before the talk existed.
        if keys[.studio] == keys[.talk] { keys[.studio] = nil }
    }

    /// Registers now, and again whenever MiniBox opens, quits or may have changed its shortcuts.
    func start() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func set(_ hotkey: HotkeyDescriptor?, for action: ShortcutAction) {
        keys[action] = hotkey
        let plain = Dictionary(uniqueKeysWithValues: keys.map { ($0.key.rawValue, $0.value) })
        defaults.set(try? JSONEncoder().encode(plain), forKey: Self.key)
        defaults.set(ShortcutAction.allCases.map(\.rawValue), forKey: Self.knownKey)
        states[action] = nil
        refresh()
    }

    func owner(of hotkey: HotkeyDescriptor, except action: ShortcutAction) -> ShortcutAction? {
        keys.first { $0.key != action && $0.value == hotkey }?.key
    }

    func refresh() {
        let taken = taken()
        for action in ShortcutAction.allCases {
            let id = "apresentacao." + action.rawValue
            let next: State = keys[action].map { taken.contains($0) ? .withMiniBox : .ready } ?? .off
            guard let hotkey = keys[action], next == .ready else {
                HotkeyManager.shared.unregister(id: id)
                if states[action] != next { states[action] = next }
                continue
            }
            if states[action] == .ready { continue }
            let isOurs = HotkeyManager.shared.register(id: id, hotkey: hotkey) { [weak self] in self?.run(action) }
            states[action] = isOurs ? .ready : .refused
        }
    }
}
