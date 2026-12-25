import AppKit
import AVFoundation
import Carbon.HIToolbox
import MiniBoxBrainstorm
import MiniBoxCore
import MiniBoxPresentation
import MiniBoxPrompt
import MiniBoxRefine
import PrismTool
import ServiceManagement
import SwiftUI

// What each page of Ajustes has. One short sentence for each setting: what changes for the person.

// MARK: Reading and look

private extension PresentationPreferences.Form {
    var sentence: String {
        switch self {
        case .folha: "O essencial primeiro. O original, só quando você pede."
        case .farol: "Tudo na tela, e a luz passa de uma ideia para outra."
        case .builds: "Uma ideia grande por vez."
        case .voice: "Você ouve a ideia e olha só o desenho."
        case .still: "Tudo na tela, sem movimento."
        case .windows: "Você abre um assunto por vez."
        }
    }
}

private extension PresentationPreferences.Place {
    var sentence: String {
        switch self {
        case .full: "Cobre a tela inteira."
        case .window: "Abre no lugar e no tamanho que você deixou."
        case .side: "Uma coluna na borda, com o seu trabalho à vista."
        case .spread: "Cada assunto abre na sua própria janela."
        }
    }
}

private extension ReadingStyle.Depth {
    var sentence: String {
        switch self {
        case .short: "Só o essencial para decidir."
        case .standard: "Os fatos, do mais importante para o menos."
        case .deep: "Também as causas, os riscos e as alternativas."
        }
    }
}

struct ReadingGroups: View {
    @Bindable var look: PresentationPreferences
    let shortcuts: Shortcuts

    var body: some View {
        let online = shortcuts.keys[.online]?.displayString
        SettingsGroup("Como o Veto lê") {
            SettingsLine("Estilo de leitura", look.defaultStyle.depth.sentence, among: ReadingStyle.Depth.allCases.map(\.sentence)) {
                SettingsChoice("Estilo de leitura", selection: $look.defaultStyle, options: look.readingStyles) { $0.name }
            }
            SettingsLine("Como mostrar", look.form.sentence, among: PresentationPreferences.Form.allCases.map(\.sentence)) {
                SettingsChoice("Como mostrar", selection: $look.form, options: PresentationPreferences.Form.allCases) { $0.title }
            }
            SettingsSwitch("Deixar a resposta escrita", "Ao fechar, ela fica no campo da conversa. Você confere e envia.", isOn: $look.leavesReply)
            SettingsSwitch("Conferir a leitura", "O seu outro Mac revisa o texto enquanto você já lê.", isOn: $look.reviewsReadings)
            SettingsLine(online.map { "Claude no atalho \($0)" } ?? "Claude na leitura online",
                         "Envia a janela ao Claude e usa a sua assinatura. Se parecer haver uma senha, nada é enviado.") {
                SettingsChoice("Claude na leitura online", selection: $look.onlineLevel, options: PresentationOnline.Level.allCases) { $0.title }
            }
        }
        ReadingStylesGroup(look: look)
        HistoryGroup()
        // The standard page has nothing to play or to open by resting.
        if look.form != .folha {
            SettingsGroup("Durante a apresentação") {
                SettingsSwitch("Ler em voz alta", "O Veto fala o que está na tela.", isOn: $look.readsAloud)
                SettingsSwitch("Avançar sozinho", "Passa para a próxima ideia sem você clicar.", isOn: $look.advances)
                SettingsSwitch("Abrir parando o mouse", "Abre um assunto quando o mouse para em cima dele.", isOn: $look.opensByResting)
            }
        }
    }
}

struct ReadingStylesGroup: View {
    @Bindable var look: PresentationPreferences
    @State var editing = false
    @State private var editingID: String?
    @State private var name = ""
    @State private var instructions = ""
    @State private var depth = ReadingStyle.Depth.standard
    @State private var confirmRemoval = false

    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var wishes: String { instructions.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        look.readingStyles.contains { $0.id != editingID && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }
    }

    private func edit(_ style: ReadingStyle?) {
        editingID = style?.id
        name = style?.name ?? ""
        instructions = style?.instructions ?? ""
        depth = style?.depth ?? .standard
        editing = true
    }

    var body: some View {
        SettingsGroup("Seus estilos") {
            if editing {
                SettingsFieldLine("Nome", duplicate ? "Esse nome já está em uso." : "Até 24 caracteres.") {
                    SettingsField(title: "Nome do estilo", prompt: "Ex. Reuniões", text: $name)
                }
                SettingsLine("Quanto detalhe", depth.sentence, among: ReadingStyle.Depth.allCases.map(\.sentence)) {
                    SettingsChoice("Quanto detalhe", selection: $depth, options: ReadingStyle.Depth.allCases) { $0.rawValue }
                }
                SettingsFieldLine("O que mostrar primeiro", "Escreva como você pediria a uma pessoa.") {
                    SettingsField(title: "O que mostrar primeiro", prompt: "Ex. Priorize decisões, responsáveis e prazos.", text: $instructions, lines: 3...6)
                }
                SettingsRow {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        SettingsButton("Cancelar") { editing = false }
                        SettingsButton("Salvar estilo", kind: .prominent) {
                            look.saveStyle(ReadingStyle(name: title, depth: depth, instructions: wishes), replacing: editingID)
                            editing = false
                        }
                        .disabled(title.isEmpty || title.count > 24 || duplicate || wishes.isEmpty)
                    }
                }
            } else {
                ForEach(look.customStyles) { style in
                    SettingsLine(style.name, style.depth.sentence) {
                        HStack(spacing: 8) {
                            SettingsButton("Editar") { edit(style) }.accessibilityLabel("Editar \(style.name)")
                            SettingsButton("Excluir") { editingID = style.id; confirmRemoval = true }.accessibilityLabel("Excluir \(style.name)")
                        }
                    }
                }
                SettingsLine("Novo estilo", "Diga o que você quer ver primeiro em cada leitura.") {
                    SettingsButton("Criar estilo") { edit(nil) }
                }
                .confirmationDialog("Excluir este estilo de leitura?", isPresented: $confirmRemoval) {
                    Button("Excluir", role: .destructive) {
                        if let style = look.customStyles.first(where: { $0.id == editingID }) { look.removeStyle(style) }
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct LookGroups: View {
    @Bindable var look: PresentationPreferences
    @State private var color = VetoColor.current

    var body: some View {
        SettingsGroup("Em todo o Veto") {
            let size = MiniBoxDisplayScale.shared.preference.readingScale
            SettingsLine("Tamanho da letra", "Muda a leitura, as conversas e estes Ajustes.") {
                SettingsStepper(value: "\(Int((size * 100).rounded()))%",
                                less: ("Letra menor", size > MiniBoxDisplayScale.range.lowerBound, { step(-0.1) }),
                                more: ("Letra maior", size < MiniBoxDisplayScale.range.upperBound, { step(0.1) }))
            }
            choice("Claro ou escuro", "Seguir o Mac muda junto com o sistema.", $color, \.title).onChange(of: color) {
                VetoColor.current = color
                color.apply()
            }
            choice("Movimento", "Quanto as telas e os desenhos se mexem.", $look.motion, \.title)
        }
        SettingsGroup("Recomeçar") {
            SettingsLine("Voltar ao padrão", "O estilo, o jeito de mostrar e a apresentação voltam ao original.") {
                SettingsButton("Voltar") { look.reset() }.disabled(look.isDefault)
            }
        }
        // Last, so going back to the standard page moves nothing under the pointer.
        if look.form != .folha {
            SettingsGroup("Na apresentação") {
                SettingsLine("Onde aparece", look.place.sentence, among: PresentationPreferences.Place.allCases.map(\.sentence)) {
                    SettingsChoice("Onde aparece", selection: $look.place, options: PresentationPreferences.Place.allCases) { $0.title }
                }
                SettingsLine("Letra da apresentação") {
                    SettingsStepper(value: "\(Int((look.text * 100).rounded()))%",
                                    less: ("Letra menor", look.text > PresentationPreferences.textRange.lowerBound, { look.stepText(-1) }),
                                    more: ("Letra maior", look.text < PresentationPreferences.textRange.upperBound, { look.stepText(1) }))
                }
                choice("Tipo de letra", nil, $look.face, \.title)
                choice("Espaço entre as coisas", nil, $look.spacing, \.title)
                choice("Cores", nil, $look.colors, \.title)
            }
        }
    }

    private func step(_ change: Double) {
        let scale = MiniBoxDisplayScale.shared
        scale.set(readingScale: ((scale.preference.readingScale + change) * 10).rounded() / 10)
    }

    private func choice<Value: Hashable & CaseIterable>(_ title: String, _ detail: String?, _ value: Binding<Value>, _ name: KeyPath<Value, String>) -> some View {
        SettingsLine(title, detail) {
            SettingsChoice(title, selection: value, options: Array(Value.allCases)) { $0[keyPath: name] }
        }
    }
}

// MARK: Shortcuts

struct ShortcutGroup: View {
    let shortcuts: Shortcuts
    /// The rare ones wait behind a button: they made half of the list.
    @State var showsRare = false

    var body: some View {
        let rare = ShortcutAction.allCases.filter(ShortcutAction.rare.contains)
        SettingsGroup("Atalhos", note: "Clique em um atalho e aperte as teclas novas. Esc cancela e Apagar tira o atalho.") {
            ForEach(ShortcutAction.common) { ShortcutRow(action: $0, shortcuts: shortcuts) }
            if showsRare { ForEach(rare) { ShortcutRow(action: $0, shortcuts: shortcuts) } }
            else { SettingsLine("Outros \(rare.count) atalhos", "Para quem usa muito o Chat.") { SettingsButton("Mostrar") { showsRare = true } } }
        }
    }
}

struct ShortcutRow: View {
    let action: ShortcutAction
    let shortcuts: Shortcuts
    @State private var monitor: Any?
    @State private var warning: String?

    private var note: String? {
        if let warning { return warning }
        return switch shortcuts.states[action] {
        case .withMiniBox: "Com o \(MiniBoxNeighbor.name) aberto, é ele que responde a este atalho."
        case .refused: "O Mac não aceitou este atalho. Escolha outro."
        default: nil
        }
    }

    var body: some View {
        let keys = shortcuts.keys[action], isRecording = monitor != nil, isChanged = keys != action.standard && !isRecording
        SettingsLine(action.title, note ?? (action.detail.isEmpty ? nil : action.detail)) {
            HStack(spacing: 4) {
                SettingsButton("Padrão") { pick(action.standard) }
                    .help(action.standard.map { "Voltar para \($0.displayString)" } ?? "Tirar o atalho")
                    .opacity(isChanged ? 1 : 0).disabled(!isChanged).accessibilityHidden(!isChanged)
                Button { isRecording ? stop() : start() } label: {
                    let empty = Text(verbatim: "Criar")
                    ShortcutWords(keys: keys, isRecording: isRecording, empty: empty)
                }
                .buttonStyle(SettingsFace(kind: keys == nil && !isRecording ? .standard : .bare, isActive: isRecording))
                .padding(.trailing, keys == nil && !isRecording ? 0 : -8)
                .accessibilityLabel("Atalho de \(action.title)").accessibilityValue(isRecording ? "Aperte as teclas" : keys?.displayString ?? "Nenhum")
                .help(isRecording ? "Esc cancela. Apagar tira o atalho." : "Clique e aperte as teclas novas")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        warning = nil
        HotkeyManager.shared.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            record(event)
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        HotkeyManager.shared.setSuspended(false)
    }

    private func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (Int(event.keyCode), modifiers.isEmpty) {
        case (kVK_Escape, true): stop()
        case (kVK_Delete, true), (kVK_ForwardDelete, true): stop(); pick(nil)
        case (_, true): NSSound.beep()
        default: stop(); pick(HotkeyDescriptor(keyCode: event.keyCode, modifierFlags: modifiers))
        }
    }

    private func pick(_ keys: HotkeyDescriptor?) {
        if let keys, let owner = shortcuts.owner(of: keys, except: action) {
            warning = "\(keys.displayString) já é o atalho de “\(owner.title)”."
            return
        }
        warning = nil
        shortcuts.set(keys, for: action)
    }
}

/// The keys, "Criar" without them, or the request for new ones, which takes no more room than the keys had.
struct ShortcutWords: View {
    let keys: HotkeyDescriptor?
    let isRecording: Bool
    var empty = Text(verbatim: "Criar")

    var body: some View {
        ZStack(alignment: .trailing) {
            if keys != nil || isRecording { VetoText("Aperte agora…", role: .secondary, id: "recording").opacity(isRecording ? 1 : 0) }
            if !isRecording {
                if let keys { SettingsKeys(keys: keys) } else { VetoText(empty, role: .secondary, id: "none") }
            }
        }
        .lineLimit(1).fixedSize()
    }
}

// MARK: Permissions

/// macOS gives permissions per app, so this app needs its own even when MiniBox already has them.
struct PermissionGroup: View {
    let allowed: (VetoPermission) -> Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @State private var asked: Set<VetoPermission> = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            SettingsGroup("O que o Veto pode fazer neste Mac", note: "Você liga e desliga nos Ajustes do Sistema.") {
                ForEach(VetoPermission.allCases, id: \.self) { item in
                    let isOn = allowed(item), waits = asked.contains(item) && !isOn
                    SettingsLine(item.title, waits && item == .screen ? "Depois de ligar, feche e abra o Veto." : item.detail) {
                        if isOn {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill").vetoIcon(18 * metrics.room).foregroundStyle(VetoTrace.palette(scheme).focus.color)
                                VetoText("Ligada", role: .secondary, id: "enabled.\(item.rawValue)")
                            }.frame(minHeight: 44)
                        } else if waits { SettingsButton("Abrir Ajustes", action: item.settings) }
                        else { SettingsButton("Ligar", kind: .prominent) { asked.insert(item); item.request() } }
                    }
                }
            }
        }
    }
}

// MARK: Private AI

/// Who answers, from the first to the last. The next one takes the place of one that is off or slow.
struct AIOrderGroup: View {
    @State private var readers = MiniBoxAIOrder.readers()
    @State private var isOwn = MiniBoxAIOrder.saved() != nil
    @State private var found: [MiniBoxAIGroup]?
    /// What the last question or the last look said about each one.
    @State private var state: [String: String] = [:]
    @State private var draft: AIDraft?
    @Bindable private var fallback = MiniBoxAIFallbackStore.shared

    var body: some View {
        SettingsGroup("Quem responde", note: "O Veto usa a primeira da lista que responder. Se ela estiver desligada ou demorar, a próxima continua.") {
            ForEach(Array(readers.enumerated()), id: \.element.id) { index, reader in
                SettingsLine("\(index + 1). \(reader.name)", sentence(reader)) { controls(reader, index) }
            }
            SettingsLine("Adicionar", "Um programa ou servidor deste Mac, uma assinatura, uma chave guardada ou outro endereço.") { addition }
            if isOwn {
                SettingsLine("Lista automática", "Volta ao que o Veto acha sozinho: outro Mac seu, se houver, e depois este.") {
                    SettingsButton("Usar automática") { MiniBoxAIOrder.save([]); readers = MiniBoxAIOrder.readers(); isOwn = false; AIOrder.lead(readers[0]) }
                }
            }
            SettingsSwitch(MiniBoxAIFallbackStore.title, "O texto do Chat, do Explicar e do Ouvir vai para o provedor de nuvem que você conectou.", isOn: $fallback.isEnabled)
        }
        .task(id: readers.map(\.id)) { await look() }
        .task { found = await MiniBoxAIOrder.available() }
        if let draft { AIDraftGroup(draft: draft, keep: keep, close: { self.draft = nil }).id(draft.id) }
    }

    private func sentence(_ reader: MiniBoxAIReader) -> String {
        let place = !reader.isPrivate ? "Online: o texto sai do Mac" : MiniBoxPrivateEndpoint.isRemote(reader.profile) ? "Na sua rede" : "Neste Mac"
        let model = reader.profile.model
        return [model.isEmpty || model == "auto" ? nil : MiniBoxAIProfile.displayShortName(model), place, state[reader.id]].compactMap { $0 }.joined(separator: " · ")
    }

    private func controls(_ reader: MiniBoxAIReader, _ index: Int) -> some View {
        HStack(spacing: 0) {
            Button { move(index, by: -1) } label: { Image(systemName: "arrow.up").vetoIcon(14, weight: .semibold) }
                .buttonStyle(SettingsFace(kind: .bare)).disabled(index == 0).miniBoxIconLabel(name: "Subir \(reader.name)")
            Button { move(index, by: 1) } label: { Image(systemName: "arrow.down").vetoIcon(14, weight: .semibold) }
                .buttonStyle(SettingsFace(kind: .bare)).disabled(index == readers.count - 1).miniBoxIconLabel(name: "Descer \(reader.name)")
            Menu {
                Button("Testar") { test(reader) }.buttonStyle(.plain)
                Button("Editar…") { draft = AIDraft(reader) }.buttonStyle(.plain)
                Divider()
                Button("Tirar da lista", role: .destructive) { readers.remove(at: index); save() }.buttonStyle(.plain).disabled(readers.count == 1)
            } label: { Image(systemName: "ellipsis").vetoIcon(14, weight: .semibold) }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsFace(kind: .bare)).fixedSize()
                .miniBoxIconLabel(name: "Mais sobre \(reader.name)")
        }
    }

    private var addition: some View {
        Menu {
            ForEach(found ?? []) { group in
                Menu(group.name) {
                    ForEach(group.readers) { reader in
                        Button(reader.name) { readers.append(reader); save(); test(reader) }.disabled(readers.contains { $0.id == reader.id })
                    }
                }
            }
            if found == nil { Text("Procurando…") }
            Divider()
            Button("Outro endereço…") { draft = AIDraft() }.buttonStyle(.plain)
        } label: { VetoText("Escolher…", role: .secondary, id: "ai.add").lineLimit(1).fixedSize() }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsFace()).fixedSize()
            .accessibilityLabel("Adicionar uma IA")
    }

    private func move(_ index: Int, by step: Int) {
        guard readers.indices.contains(index + step) else { return }
        readers.swapAt(index, index + step)
        save()
    }

    private func keep(_ reader: MiniBoxAIReader) {
        if let index = readers.firstIndex(where: { $0.id == reader.id }) { readers[index] = reader } else { readers.append(reader) }
        draft = nil
        save()
        test(reader)
    }

    private func save() {
        MiniBoxAIOrder.save(readers)
        isOwn = true
        AIOrder.lead(readers[0])
    }

    /// Only the machines of the person are looked at without a click. A question to a service on the internet may cost money.
    private func look() async {
        for reader in readers where reader.isPrivate && state[reader.id] == nil {
            state[reader.id] = await MiniBoxPrivateEndpoint.isReachable(reader.profile.resolvedEndpointURL) ? "ligada" : "desligada agora"
        }
    }

    private func test(_ reader: MiniBoxAIReader) {
        state[reader.id] = "perguntando…"
        Task {
            switch await MiniBoxAIOrder.test(reader) {
            case .success(let seconds): state[reader.id] = "respondeu em \(seconds.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "pt_BR")))) s"
            case .failure(let error): state[reader.id] = "não respondeu: \(error.localizedDescription)"
            }
        }
    }
}

@MainActor
enum AIOrder {
    /// The quick answers and the audio of the Chat start with the first of the list. Its other routes stay as they are.
    static func lead(_ reader: MiniBoxAIReader, in store: PrismConfigStore = .shared) {
        var profile = reader.profile
        profile.effort = .low
        var table = store.routing
        // "Aprofundar" goes along until the person saves another AI for it.
        if table.agent == PrismRoutingTable.deeper(table.summary) { table.agent = PrismRoutingTable.deeper(profile) }
        table.summary = profile
        table.audioBrief = profile
        store.routing = table
    }
}

struct AIDraft: Identifiable {
    let id: String
    /// Nil for a new address.
    var reader: MiniBoxAIReader?
    var name = "", address = "", model = "", key = ""

    init() { id = UUID().uuidString }

    init(_ reader: MiniBoxAIReader) {
        id = reader.id
        self.reader = reader
        name = reader.name
        address = hasAddress ? reader.profile.resolvedEndpointURL : ""
        model = reader.profile.model == "auto" ? "" : reader.profile.model
    }

    var hasAddress: Bool { reader.map { $0.profile.backend == .openAICompatible } ?? true }

    /// Nil when the address is not one that can be used.
    var result: MiniBoxAIReader? {
        guard hasAddress else {
            guard var reader else { return nil }
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines), model = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { reader.name = name }
            reader.profile.model = model.isEmpty ? "auto" : model
            return reader
        }
        guard var made = MiniBoxAIOrder.server(name: name, address: address, model: model, key: key) else { return nil }
        if let reader {
            made.id = reader.id
            made.profile.effort = reader.profile.effort
            // The saved key stays with the address that it was made for.
            if key.isEmpty, reader.profile.resolvedEndpointURL == made.profile.resolvedEndpointURL {
                made.profile.apiKey = reader.profile.apiKey
                made.profile.apiKeyEnvVar = reader.profile.apiKeyEnvVar
            }
        }
        return made
    }
}

private struct AIDraftGroup: View {
    @State var draft: AIDraft
    let keep: (MiniBoxAIReader) -> Void
    let close: () -> Void
    @State private var isWrong = false

    var body: some View {
        SettingsGroup(draft.reader.map { "Editar \($0.name)" } ?? "Outro endereço") {
            SettingsFieldLine("Nome", "Como ela aparece no Veto.") { SettingsField(title: "Nome", prompt: "Ex. Mac do escritório", text: $draft.name) }
            if draft.hasAddress {
                SettingsFieldLine("Endereço", isWrong ? "Use https, ou http só para uma máquina da sua rede." : "Qualquer servidor compatível com a API da OpenAI.") {
                    SettingsField(title: "Endereço", prompt: "Ex. http://192.168.0.10:8001/v1", text: $draft.address)
                }
            }
            SettingsFieldLine("Modelo", "Deixe vazio para usar o que o servidor escolher.") { SettingsField(title: "Modelo", prompt: "Automático", text: $draft.model) }
            if draft.hasAddress {
                SettingsFieldLine("Chave", "Só se o servidor pedir. Ela fica neste Mac.") {
                    SettingsField(title: "Chave", prompt: draft.reader?.profile.apiKey.isEmpty == false ? "Colar outra chave" : "Sem chave", text: $draft.key, isSecret: true)
                }
            }
            SettingsLine("Pronto", "Salva e faz uma pergunta curta.") {
                HStack(spacing: 8) {
                    SettingsButton("Cancelar", action: close)
                    SettingsButton("Salvar e testar", kind: .prominent) { if let reader = draft.result { keep(reader) } else { isWrong = true } }
                }
            }
        }
    }
}

// MARK: Chat

struct ChatGroup: View {
    let openTemplates: () -> Void
    @Bindable private var folders = PrismWorkspaceStore.shared

    var body: some View {
        let folder = folders.defaultFolder
        SettingsGroup("Conversas") {
            SettingsLine("Pasta padrão", folder.map { "Toda conversa nova começa em \(PrismWorkspaceStore.shortDisplayPath($0))." } ?? "As conversas novas começam sem pasta.") {
                HStack(spacing: 8) {
                    if folder != nil { SettingsButton("Tirar") { folders.setDefaultFolder(nil) } }
                    SettingsButton(folder == nil ? "Escolher…" : "Trocar…", or: folder == nil ? "Trocar…" : "Escolher…", action: choose)
                }
            }
            SettingsSwitch("Deixar a IA mudar os arquivos", folders.autoActivatePiOnFolderAttach ? Self.edits : Self.reads, among: [Self.edits, Self.reads],
                           isOn: $folders.autoActivatePiOnFolderAttach)
            SlackLine()
        }
        SettingsGroup("Escrever a resposta") {
            SettingsLine("Modelos prontos", "Os jeitos de melhorar um texto, e os que você criou.") { SettingsButton("Abrir", action: openTemplates) }
        }
    }

    private static let edits = "Na pasta da conversa, ela pode ler e mudar tudo."
    private static let reads = "Na pasta da conversa, ela só lê até você liberar."

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Pasta padrão do Chat"
        panel.prompt = "Usar como padrão"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folders.defaultFolder.flatMap(PrismWorkspaceStore.validateDirectory)
        MiniBoxFilePicker.open(panel) { urls in if let url = urls.first { folders.setDefaultFolder(url.path) } }
    }
}

// MARK: Memory and history

struct MemoryGroup: View {
    @AppStorage(RefineMemory.isOnKey) private var remembers = true
    @State private var known: [RefineMemory.Project] = []
    /// The project whose facts are on the screen.
    @State private var open: String?

    var body: some View {
        SettingsGroup("Memória") {
            SettingsSwitch("Lembrar dos seus projetos", "Guarda só neste Mac os fatos que você já confirmou ao escrever uma resposta.", isOn: $remembers)
            ForEach(known) { project in
                let isOpen = open == project.id
                SettingsLine(project.name, project.facts.count == 1 ? "1 fato guardado" : "\(project.facts.count) fatos guardados") {
                    HStack(spacing: 8) {
                        SettingsButton(isOpen ? "Esconder" : "Ver", or: isOpen ? "Ver" : "Esconder") { open = isOpen ? nil : project.id }
                        SettingsButton("Apagar") { RefineMemory.shared.forget(project.id); known = RefineMemory.shared.projects() }
                            .accessibilityLabel("Apagar o que lembra de \(project.name)")
                    }
                }
                if isOpen { ForEach(project.facts) { fact in SettingsLine(fact.text, fact.source) { EmptyView() } } }
            }
        }
        .onAppear { known = RefineMemory.shared.projects() }
    }
}

struct HistoryGroup: View {
    @State private var keeps = PresentationHistory.shared.isOn
    @State private var count = Self.kept

    /// One switch and one button for everything that is kept, so nobody has to look for a second place.
    private static var kept: Int { PresentationHistory.shared.count + PromptDesk.keptCount }

    var body: some View {
        SettingsGroup("O que você já leu e criou") {
            SettingsSwitch("Guardar leituras e prompts", "Você reabre na hora o que leu, e continua uma prompt de onde parou.", isOn: $keeps)
                .onChange(of: keeps) { PresentationHistory.shared.isOn = keeps }
            SettingsLine(count == 1 ? "1 guardado" : "\(count) guardados", "Ficam as últimas 300 leituras e 200 prompts, só neste Mac.") {
                SettingsButton("Mandar para o Lixo") { PresentationHistory.shared.removeAll(); PromptDesk.trashAll(); count = Self.kept }.disabled(count == 0)
            }
        }
        .onAppear { count = Self.kept }
    }
}

// MARK: Voices

/// The voice of Ouvir, of the answers and of the presentation. MiniBox reads the Radar with the same one.
struct ReadingVoiceGroup: View {
    @Bindable private var voice = AudioBriefConfigStore.shared
    private var speech: SpeechEngine { .shared }

    var body: some View {
        SettingsGroup("Voz que lê", note: MiniBoxNeighbor.url == nil ? nil : "O \(MiniBoxNeighbor.name) lê o Radar com a mesma voz.") {
            SettingsLine("Tipo de voz", speech.lastError.map { "A última leitura falhou: \($0)" } ?? Self.sentence(voice.voiceProvider), among: Self.providers.map(Self.sentence)) {
                SettingsChoice("Tipo de voz", selection: $voice.voiceProvider, options: Self.providers) {
                    switch $0 { case .edgeNeural: "Natural"; case .openAI: "OpenAI"; case .macOSNative: "Do Mac" }
                }
            }
            SettingsLine("Voz em português", voice.voiceProvider == .edgeNeural ? "Escolha uma e ouça antes." : voice.spokenVoiceName(for: "pt-BR")) {
                HStack(spacing: 8) {
                    SettingsButton(isSpeaking ? "Parar" : "Ouvir", or: isSpeaking ? "Ouvir" : "Parar", action: hear)
                    if voice.voiceProvider == .edgeNeural {
                        SettingsChoice("Voz em português", selection: $voice.edgeVoicePTBR, options: AudioBriefVoiceCatalog.edgePTBR.map(\.id)) { id in
                            AudioBriefVoiceCatalog.edgePTBR.first { $0.id == id }.map { String($0.name.prefix { $0 != " " }) } ?? id
                        }
                    }
                }
            }
            SettingsLine("Velocidade") {
                SettingsChoice("Velocidade", selection: $voice.speedPreset, options: [.normal, .brisk, .fast]) {
                    switch $0 { case .normal: "Normal"; case .brisk: "Rápida"; case .fast: "Muito rápida" }
                }
            }
        }
    }

    private static let providers: [AudioBriefVoiceProvider] = [.edgeNeural, .openAI, .macOSNative]

    private static func sentence(_ provider: AudioBriefVoiceProvider) -> String {
        switch provider {
        case .edgeNeural: "Grátis. O texto lido vai para a Microsoft."
        case .openAI: "Paga, na sua conta. O texto lido vai para a OpenAI."
        case .macOSNative: "Mais robótica. Nada sai deste Mac."
        }
    }

    private var isSpeaking: Bool { speech.state == .speaking || speech.state == .synthesizing }

    private func hear() {
        if isSpeaking { speech.stop() } else { speech.speak(text: "Oi. É assim que eu leio para você.", language: "pt-BR", config: voice) }
    }
}

private extension MiniBoxTalkVoice.Choice {
    /// Without the name of the engine, which says nothing to the person.
    var name: String { self == .gemini ? "Gemini, ao vivo" : String(title.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces) }
    var sentence: String {
        switch self {
        case .off: "As respostas ficam só escritas."
        case .mac: "Mais robótica. Nada sai deste Mac."
        case .bossa, .tempo: "A sua voz vai para a OpenAI. Custa cerca de US$ 3 por hora."
        case .gemini: "A sua voz vai para o Google. Custa cerca de US$ 1 por hora."
        default: "Grátis. Só a frase falada vai para a Microsoft."
        }
    }
}

struct StudioVoiceGroup: View {
    let studio: BrainstormStudio

    var body: some View {
        let voice = studio.voice, canTry = voice.isOn && voice.choice.live == nil
        SettingsGroup("Voz que conversa com você", note: "As vozes ao vivo pedem uma chave sua e desligam depois de 1 minuto de silêncio.") {
            SettingsLine("Quem fala com você", voice.problem ?? voice.choice.sentence, among: MiniBoxTalkVoice.Choice.allCases.map(\.sentence)) {
                SettingsChoice("Quem fala com você", selection: Binding(get: { voice.choice }, set: { studio.choose($0) }), options: MiniBoxTalkVoice.Choice.allCases) { $0.name }
            }
            if canTry {
                SettingsLine("Ouvir esta voz", "Fala uma frase curta.") {
                    SettingsButton(voice.isBusy ? "Parar" : "Ouvir", or: voice.isBusy ? "Ouvir" : "Parar") {
                        if voice.isBusy { voice.stop() } else { voice.say("Oi. É assim que eu falo com você.") }
                    }
                }
            }
            // Asked for where it is needed, and only by the voices that need one.
            if let live = voice.choice.live { KeyLine(service: live).id(live) }
        }
    }
}

// MARK: Keys

private struct SlackLine: View {
    @State private var text = ""
    @State private var result: String?
    @State private var isTesting = false

    var body: some View {
        let slack = MiniBoxSlackTokenStore.shared, isOn = slack.isConfigured
        SettingsFieldLine("Chave do Slack", isTesting ? "Perguntando…" : result ?? (isOn ? "Conectado em \(slack.teamName ?? "Slack")." : "Para o Chat abrir os links do Slack que você cola.")) {
            SettingsField(title: "Chave do Slack", prompt: isOn ? "Colar outra chave" : "Colar a chave, que começa com xoxp- ou xoxb-", text: $text, isSecret: true).onSubmit(test)
        } control: {
            HStack(spacing: 8) {
                if isOn, text.isEmpty { SettingsButton("Apagar") { slack.clearToken(); result = "Apagada deste Mac." } }
                SettingsButton("Salvar e testar", action: test).disabled(isTesting || text.isEmpty)
            }
        }
    }

    private func test() {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isTesting, MiniBoxSlackTokenStore.looksLikeSlackToken(key) else { result = "Isso não parece uma chave do Slack."; return }
        isTesting = true
        Task {
            do {
                let auth = try await MiniBoxSlackClient.validateToken(key)
                try MiniBoxSlackTokenStore.shared.saveToken(key, auth: auth)
                text = ""
                result = "Conectado em \(auth.teamName)."
            } catch { result = "Não funcionou: \(error.localizedDescription)" }
            isTesting = false
        }
    }
}

/// The key of one company. The test asks for the page of the model, which costs nothing.
private struct KeyLine: View {
    let service: MiniBoxLiveService
    @State private var text = ""
    @State private var result: String?
    @State private var isTesting = false
    private var saved: String? { MiniBoxAIKeyVault.resolveKey(for: service.provider) }

    var body: some View {
        let has = saved != nil, title = service == .gemini ? "Chave do Google" : "Chave da OpenAI"
        SettingsFieldLine(title, isTesting ? "Perguntando…" : result ?? (has ? "Guardada neste Mac." : "Para a voz ao vivo \(service == .gemini ? "Gemini" : "Bossa ou Tempo").")) {
            SettingsField(title: title, prompt: has ? "Colar outra chave" : "Colar a chave", text: $text, isSecret: true).onSubmit(test)
        } control: {
            HStack(spacing: 8) {
                if has, text.isEmpty { SettingsButton("Apagar", action: remove) }
                SettingsButton(text.isEmpty && has ? "Testar" : "Salvar e testar", or: text.isEmpty && has ? "Salvar e testar" : "Testar", action: test).disabled(isTesting || text.isEmpty && !has)
            }
        }
    }

    private func remove() {
        MiniBoxAIKeyVault.shared.setSavedKey("", for: service.provider)
        result = saved == nil ? "Apagada." : "Apagada aqui. Ainda vale a chave guardada no \(MiniBoxNeighbor.name)."
    }

    private func test() {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isTesting, let key = new.isEmpty ? saved : new else { return }
        isTesting = true
        Task {
            let problem = await service.check(key: key)
            // A key that was refused is not kept. Without internet it is, because nothing says it is wrong.
            switch problem {
            case nil, .noAnswer: if !new.isEmpty { MiniBoxAIKeyVault.shared.setSavedKey(new, for: service.provider); text = "" }
            default: break
            }
            result = problem?.message ?? "Funciona, e tem acesso a \(service.model)."
            isTesting = false
        }
    }
}

// MARK: General

struct GeneralGroup: View {
    let dot: FloatingDot
    @Environment(\.colorScheme) private var scheme
    @State private var showsDot: Bool
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage(PhoneDesk.isOnKey) private var answersPhone = false
    @State private var problem: String?

    init(dot: FloatingDot) {
        self.dot = dot
        _showsDot = State(initialValue: dot.isVisible)
    }

    var body: some View {
        SettingsGroup("Neste Mac") {
            SettingsSwitch("Mostrar o botão flutuante", "Sem ele, abra o Veto de novo para chegar aqui.", isOn: $showsDot)
                .onChange(of: showsDot) { dot.isVisible = showsDot }
            SettingsSwitch("Abrir ao ligar o Mac", problem ?? "O Veto já fica pronto para os seus atalhos.", isOn: $opensAtLogin)
                .onChange(of: opensAtLogin) { setLogin() }
            SettingsSwitch("Responder ao iPhone", "O app do iPhone usa as IAs deste Mac. Ligado, qualquer programa deste Mac também pode, sem senha.", isOn: $answersPhone)
                .onChange(of: answersPhone) { PhoneDesk.shared.follow() }
            SettingsLine("Versão") {
                VetoText(PresentationHost.version, role: .secondary, id: "version").monospacedDigit().frame(minHeight: 44)
                    .foregroundStyle(VetoTrace.palette(scheme).quiet.color)
            }
        }
    }

    private func setLogin() {
        guard opensAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = error.localizedDescription
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
