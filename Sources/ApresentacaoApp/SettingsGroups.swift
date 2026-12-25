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
        case .folha: L("O essencial primeiro. O original, só quando você pede.")
        case .farol: L("Tudo na tela, e a luz passa de uma ideia para outra.")
        case .builds: L("Uma ideia grande por vez.")
        case .voice: L("Você ouve a ideia e olha só o desenho.")
        case .still: L("Tudo na tela, sem movimento.")
        case .windows: L("Você abre um assunto por vez.")
        }
    }
}

private extension PresentationPreferences.Place {
    var sentence: String {
        switch self {
        case .full: L("Cobre a tela inteira.")
        case .window: L("Abre no lugar e no tamanho que você deixou.")
        case .side: L("Uma coluna na borda, com o seu trabalho à vista.")
        case .spread: L("Cada assunto abre na sua própria janela.")
        }
    }
}

private extension ReadingStyle.Depth {
    var sentence: String {
        switch self {
        case .short: L("Só o essencial para decidir.")
        case .standard: L("Os fatos, do mais importante para o menos.")
        case .deep: L("Também as causas, os riscos e as alternativas.")
        }
    }
}

struct ReadingGroups: View {
    @Bindable var look: PresentationPreferences
    let shortcuts: Shortcuts

    var body: some View {
        let online = shortcuts.keys[.online]?.displayString
        SettingsGroup(L("Como o Veto lê")) {
            SettingsLine(L("Estilo de leitura"), look.defaultStyle.depth.sentence, among: ReadingStyle.Depth.allCases.map(\.sentence)) {
                SettingsChoice(L("Estilo de leitura"), selection: $look.defaultStyle, options: look.readingStyles) { $0.name }
            }
            SettingsLine(L("Como mostrar"), look.form.sentence, among: PresentationPreferences.Form.allCases.map(\.sentence)) {
                SettingsChoice(L("Como mostrar"), selection: $look.form, options: PresentationPreferences.Form.allCases) { $0.title }
            }
            SettingsSwitch(L("Deixar a resposta escrita"), L("Ao fechar, ela fica no campo da conversa. Você confere e envia."), isOn: $look.leavesReply)
            SettingsSwitch(L("Conferir a leitura"), L("O seu outro Mac revisa o texto enquanto você já lê."), isOn: $look.reviewsReadings)
            SettingsLine(online.map { L("Claude no atalho \($0)") } ?? L("Claude na leitura online"),
                         L("Envia a janela ao Claude e usa a sua assinatura. Se parecer haver uma senha, nada é enviado.")) {
                SettingsChoice(L("Claude na leitura online"), selection: $look.onlineLevel, options: PresentationOnline.Level.allCases) { $0.title }
            }
        }
        ReadingStylesGroup(look: look)
        HistoryGroup()
        // The standard page has nothing to play or to open by resting.
        if look.form != .folha {
            SettingsGroup(L("Durante a apresentação")) {
                SettingsSwitch(L("Ler em voz alta"), L("O Veto fala o que está na tela."), isOn: $look.readsAloud)
                SettingsSwitch(L("Avançar sozinho"), L("Passa para a próxima ideia sem você clicar."), isOn: $look.advances)
                SettingsSwitch(L("Abrir parando o mouse"), L("Abre um assunto quando o mouse para em cima dele."), isOn: $look.opensByResting)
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
        SettingsGroup(L("Seus estilos")) {
            if editing {
                SettingsFieldLine(L("Nome"), duplicate ? L("Esse nome já está em uso.") : L("Até 24 caracteres.")) {
                    SettingsField(title: L("Nome do estilo"), prompt: L("Ex. Reuniões"), text: $name)
                }
                SettingsLine(L("Quanto detalhe"), depth.sentence, among: ReadingStyle.Depth.allCases.map(\.sentence)) {
                    SettingsChoice(L("Quanto detalhe"), selection: $depth, options: ReadingStyle.Depth.allCases) { $0.title }
                }
                SettingsFieldLine(L("O que mostrar primeiro"), L("Escreva como você pediria a uma pessoa.")) {
                    SettingsField(title: L("O que mostrar primeiro"), prompt: L("Ex. Priorize decisões, responsáveis e prazos."), text: $instructions, lines: 3...6)
                }
                SettingsRow {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        SettingsButton(L("Cancelar")) { editing = false }
                        SettingsButton(L("Salvar estilo"), kind: .prominent) {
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
                            SettingsButton(L("Editar")) { edit(style) }.accessibilityLabel(L("Editar \(style.name)"))
                            SettingsButton(L("Excluir")) { editingID = style.id; confirmRemoval = true }.accessibilityLabel(L("Excluir \(style.name)"))
                        }
                    }
                }
                SettingsLine(L("Novo estilo"), L("Diga o que você quer ver primeiro em cada leitura.")) {
                    SettingsButton(L("Criar estilo")) { edit(nil) }
                }
                .confirmationDialog(L("Excluir este estilo de leitura?"), isPresented: $confirmRemoval) {
                    Button(L("Excluir"), role: .destructive) {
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
        SettingsGroup(L("Em todo o Veto")) {
            let size = MiniBoxDisplayScale.shared.preference.readingScale
            SettingsLine(L("Tamanho da letra"), L("Muda a leitura, as conversas e estes Ajustes.")) {
                SettingsStepper(value: "\(Int((size * 100).rounded()))%",
                                less: (L("Letra menor"), size > MiniBoxDisplayScale.range.lowerBound, { step(-0.1) }),
                                more: (L("Letra maior"), size < MiniBoxDisplayScale.range.upperBound, { step(0.1) }))
            }
            choice(L("Claro ou escuro"), L("Seguir o Mac muda junto com o sistema."), $color, \.title).onChange(of: color) {
                VetoColor.current = color
                color.apply()
            }
            choice(L("Movimento"), L("Quanto as telas e os desenhos se mexem."), $look.motion, \.title)
        }
        SettingsGroup(L("Recomeçar")) {
            SettingsLine(L("Voltar ao padrão"), L("O estilo, o jeito de mostrar e a apresentação voltam ao original.")) {
                SettingsButton(L("Voltar", use: "reset")) { look.reset() }.disabled(look.isDefault)
            }
        }
        // Last, so going back to the standard page moves nothing under the pointer.
        if look.form != .folha {
            SettingsGroup(L("Na apresentação")) {
                SettingsLine(L("Onde aparece"), look.place.sentence, among: PresentationPreferences.Place.allCases.map(\.sentence)) {
                    SettingsChoice(L("Onde aparece"), selection: $look.place, options: PresentationPreferences.Place.allCases) { $0.title }
                }
                SettingsLine(L("Letra da apresentação")) {
                    SettingsStepper(value: "\(Int((look.text * 100).rounded()))%",
                                    less: (L("Letra menor"), look.text > PresentationPreferences.textRange.lowerBound, { look.stepText(-1) }),
                                    more: (L("Letra maior"), look.text < PresentationPreferences.textRange.upperBound, { look.stepText(1) }))
                }
                choice(L("Tipo de letra"), nil, $look.face, \.title)
                choice(L("Espaço entre as coisas"), nil, $look.spacing, \.title)
                choice(L("Cores"), nil, $look.colors, \.title)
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
        SettingsGroup(L("Atalhos"), note: L("Clique em um atalho e aperte as teclas novas. Esc cancela e Apagar tira o atalho.")) {
            ForEach(ShortcutAction.common) { ShortcutRow(action: $0, shortcuts: shortcuts) }
            if showsRare { ForEach(rare) { ShortcutRow(action: $0, shortcuts: shortcuts) } }
            else { SettingsLine(L("Outros \(rare.count) atalhos"), L("Para quem usa muito o Chat.")) { SettingsButton(L("Mostrar")) { showsRare = true } } }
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
        case .withMiniBox: L("Com o \(MiniBoxNeighbor.name) aberto, é ele que responde a este atalho.")
        case .refused: L("O Mac não aceitou este atalho. Escolha outro.")
        default: nil
        }
    }

    var body: some View {
        let keys = shortcuts.keys[action], isRecording = monitor != nil, isChanged = keys != action.standard && !isRecording
        SettingsLine(action.title, note ?? (action.detail.isEmpty ? nil : action.detail)) {
            HStack(spacing: 4) {
                SettingsButton(L("Padrão")) { pick(action.standard) }
                    .help(action.standard.map { L("Voltar para \($0.displayString)") } ?? L("Tirar o atalho"))
                    .opacity(isChanged ? 1 : 0).disabled(!isChanged).accessibilityHidden(!isChanged)
                Button { isRecording ? stop() : start() } label: {
                    let empty = Text(verbatim: L("Criar"))
                    ShortcutWords(keys: keys, isRecording: isRecording, empty: empty)
                }
                .buttonStyle(SettingsFace(kind: keys == nil && !isRecording ? .standard : .bare, isActive: isRecording))
                .padding(.trailing, keys == nil && !isRecording ? 0 : -8)
                .accessibilityLabel(L("Atalho de \(action.title)")).accessibilityValue(isRecording ? L("Aperte as teclas") : keys?.displayString ?? L("Nenhum"))
                .help(isRecording ? L("Esc cancela. Apagar tira o atalho.") : L("Clique e aperte as teclas novas"))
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
            warning = L("\(keys.displayString) já é o atalho de “\(owner.title)”.")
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
    var empty = Text(verbatim: L("Criar"))

    var body: some View {
        ZStack(alignment: .trailing) {
            if keys != nil || isRecording { VetoText(L("Aperte agora…"), role: .secondary, id: "recording").opacity(isRecording ? 1 : 0) }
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
            SettingsGroup(L("O que o Veto pode fazer neste Mac"), note: L("Você liga e desliga nos Ajustes do Sistema.")) {
                ForEach(VetoPermission.allCases, id: \.self) { item in
                    let isOn = allowed(item), waits = asked.contains(item) && !isOn
                    SettingsLine(item.title, waits && item == .screen ? L("Depois de ligar, feche e abra o Veto.") : item.detail) {
                        if isOn {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill").vetoIcon(18 * metrics.room).foregroundStyle(VetoTrace.palette(scheme).focus.color)
                                VetoText(L("Ligada"), role: .secondary, id: "enabled.\(item.rawValue)")
                            }.frame(minHeight: 44)
                        } else if waits { SettingsButton(L("Abrir Ajustes"), action: item.settings) }
                        else { SettingsButton(L("Ligar"), kind: .prominent) { asked.insert(item); item.request() } }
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
        SettingsGroup(L("Quem responde"), note: L("O Veto usa a primeira da lista que responder. Se ela estiver desligada ou demorar, a próxima continua.")) {
            ForEach(Array(readers.enumerated()), id: \.element.id) { index, reader in
                SettingsLine("\(index + 1). \(reader.name)", sentence(reader)) { controls(reader, index) }
            }
            SettingsLine(L("Adicionar"), L("Um programa ou servidor deste Mac, uma assinatura, uma chave guardada ou outro endereço.")) { addition }
            if isOwn {
                SettingsLine(L("Lista automática"), L("Volta ao que o Veto acha sozinho: outro Mac seu, se houver, e depois este.")) {
                    SettingsButton(L("Usar automática")) { MiniBoxAIOrder.save([]); readers = MiniBoxAIOrder.readers(); isOwn = false; AIOrder.lead(readers[0]) }
                }
            }
            SettingsSwitch(MiniBoxAIFallbackStore.title, L("O texto do Chat, do Explicar e do Ouvir vai para o provedor de nuvem que você conectou."), isOn: $fallback.isEnabled)
        }
        .task(id: readers.map(\.id)) { await look() }
        .task { found = await MiniBoxAIOrder.available() }
        if let draft { AIDraftGroup(draft: draft, keep: keep, close: { self.draft = nil }).id(draft.id) }
    }

    private func sentence(_ reader: MiniBoxAIReader) -> String {
        let place = !reader.isPrivate ? L("Online: o texto sai do Mac") : MiniBoxPrivateEndpoint.isRemote(reader.profile) ? L("Na sua rede") : L("Neste Mac")
        let model = reader.profile.model
        return [model.isEmpty || model == "auto" ? nil : MiniBoxAIProfile.displayShortName(model), place, state[reader.id]].compactMap { $0 }.joined(separator: " · ")
    }

    private func controls(_ reader: MiniBoxAIReader, _ index: Int) -> some View {
        HStack(spacing: 0) {
            Button { move(index, by: -1) } label: { Image(systemName: "arrow.up").vetoIcon(14, weight: .semibold) }
                .buttonStyle(SettingsFace(kind: .bare)).disabled(index == 0).miniBoxIconLabel(name: L("Subir \(reader.name)"))
            Button { move(index, by: 1) } label: { Image(systemName: "arrow.down").vetoIcon(14, weight: .semibold) }
                .buttonStyle(SettingsFace(kind: .bare)).disabled(index == readers.count - 1).miniBoxIconLabel(name: L("Descer \(reader.name)"))
            Menu {
                Button(L("Testar")) { test(reader) }.buttonStyle(.plain)
                Button(L("Editar…")) { draft = AIDraft(reader) }.buttonStyle(.plain)
                Divider()
                Button(L("Tirar da lista"), role: .destructive) { readers.remove(at: index); save() }.buttonStyle(.plain).disabled(readers.count == 1)
            } label: { Image(systemName: "ellipsis").vetoIcon(14, weight: .semibold) }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsFace(kind: .bare)).fixedSize()
                .miniBoxIconLabel(name: L("Mais sobre \(reader.name)"))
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
            if found == nil { Text(L("Procurando…")) }
            Divider()
            Button(L("Outro endereço…")) { draft = AIDraft() }.buttonStyle(.plain)
        } label: { VetoText(L("Escolher…"), role: .secondary, id: "ai.add").lineLimit(1).fixedSize() }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsFace()).fixedSize()
            .accessibilityLabel(L("Adicionar uma IA"))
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
            state[reader.id] = await MiniBoxPrivateEndpoint.isReachable(reader.profile.resolvedEndpointURL) ? L("ligada") : L("desligada agora")
        }
    }

    private func test(_ reader: MiniBoxAIReader) {
        state[reader.id] = L("perguntando…")
        Task {
            switch await MiniBoxAIOrder.test(reader) {
            case .success(let seconds): state[reader.id] = L("respondeu em \(seconds.formatted(.number.precision(.fractionLength(1)).locale(InterfaceLanguage.current.locale))) s")
            case .failure(let error): state[reader.id] = L("não respondeu: \(error.localizedDescription)")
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
        SettingsGroup(draft.reader.map { L("Editar \($0.name)") } ?? L("Outro endereço")) {
            SettingsFieldLine(L("Nome"), L("Como ela aparece no Veto.")) { SettingsField(title: L("Nome"), prompt: L("Ex. Mac do escritório"), text: $draft.name) }
            if draft.hasAddress {
                SettingsFieldLine(L("Endereço"), isWrong ? L("Use https, ou http só para uma máquina da sua rede.") : L("Qualquer servidor compatível com a API da OpenAI.")) {
                    SettingsField(title: L("Endereço"), prompt: L("Ex. http://192.168.0.10:8001/v1"), text: $draft.address)
                }
            }
            SettingsFieldLine(L("Modelo"), L("Deixe vazio para usar o que o servidor escolher.")) { SettingsField(title: L("Modelo"), prompt: L("Automático"), text: $draft.model) }
            if draft.hasAddress {
                SettingsFieldLine(L("Chave"), L("Só se o servidor pedir. Ela fica neste Mac.")) {
                    SettingsField(title: L("Chave"), prompt: draft.reader?.profile.apiKey.isEmpty == false ? L("Colar outra chave") : L("Sem chave"), text: $draft.key, isSecret: true)
                }
            }
            SettingsLine(L("Pronto"), L("Salva e faz uma pergunta curta.")) {
                HStack(spacing: 8) {
                    SettingsButton(L("Cancelar"), action: close)
                    SettingsButton(L("Salvar e testar"), kind: .prominent) { if let reader = draft.result { keep(reader) } else { isWrong = true } }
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
        SettingsGroup(L("Conversas")) {
            SettingsLine(L("Pasta padrão"), folder.map { L("Toda conversa nova começa em \(PrismWorkspaceStore.shortDisplayPath($0)).") } ?? L("As conversas novas começam sem pasta.")) {
                HStack(spacing: 8) {
                    if folder != nil { SettingsButton(L("Tirar")) { folders.setDefaultFolder(nil) } }
                    SettingsButton(folder == nil ? L("Escolher…") : L("Trocar…"), or: folder == nil ? L("Trocar…") : L("Escolher…"), action: choose)
                }
            }
            SettingsSwitch(L("Deixar a IA mudar os arquivos"), folders.autoActivatePiOnFolderAttach ? Self.edits : Self.reads, among: [Self.edits, Self.reads],
                           isOn: $folders.autoActivatePiOnFolderAttach)
            SlackLine()
        }
        SettingsGroup(L("Escrever a resposta")) {
            SettingsLine(L("Modelos prontos"), L("Os jeitos de melhorar um texto, e os que você criou.")) { SettingsButton(L("Abrir"), action: openTemplates) }
        }
    }

    private static let edits = L("Na pasta da conversa, ela pode ler e mudar tudo.")
    private static let reads = L("Na pasta da conversa, ela só lê até você liberar.")

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = L("Pasta padrão do Chat")
        panel.prompt = L("Usar como padrão")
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
        SettingsGroup(L("Memória")) {
            SettingsSwitch(L("Lembrar dos seus projetos"), L("Guarda só neste Mac os fatos que você já confirmou ao escrever uma resposta."), isOn: $remembers)
            ForEach(known) { project in
                let isOpen = open == project.id
                SettingsLine(project.name, project.facts.count == 1 ? L("1 fato guardado") : L("\(project.facts.count) fatos guardados")) {
                    HStack(spacing: 8) {
                        SettingsButton(isOpen ? L("Esconder") : L("Ver"), or: isOpen ? L("Ver") : L("Esconder")) { open = isOpen ? nil : project.id }
                        SettingsButton(L("Apagar")) { RefineMemory.shared.forget(project.id); known = RefineMemory.shared.projects() }
                            .accessibilityLabel(L("Apagar o que lembra de \(project.name)"))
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
        SettingsGroup(L("O que você já leu e criou")) {
            SettingsSwitch(L("Guardar leituras e prompts"), L("Você reabre na hora o que leu, e continua uma prompt de onde parou."), isOn: $keeps)
                .onChange(of: keeps) { PresentationHistory.shared.isOn = keeps }
            SettingsLine(count == 1 ? L("1 guardado") : L("\(count) guardados"), L("Ficam as últimas 300 leituras e 200 prompts, só neste Mac.")) {
                SettingsButton(L("Mandar para o Lixo")) { PresentationHistory.shared.removeAll(); PromptDesk.trashAll(); count = Self.kept }.disabled(count == 0)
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
        SettingsGroup(L("Voz que lê"), note: MiniBoxNeighbor.url == nil ? nil : L("O \(MiniBoxNeighbor.name) lê o Radar com a mesma voz.")) {
            SettingsLine(L("Tipo de voz"), speech.lastError.map { L("A última leitura falhou: \($0)") } ?? Self.sentence(voice.voiceProvider), among: Self.providers.map(Self.sentence)) {
                SettingsChoice(L("Tipo de voz"), selection: $voice.voiceProvider, options: Self.providers) {
                    switch $0 { case .edgeNeural: L("Natural"); case .openAI: L("OpenAI"); case .macOSNative: L("Do Mac") }
                }
            }
            SettingsLine(L("Voz em português"), voice.voiceProvider == .edgeNeural ? L("Escolha uma e ouça antes.") : voice.spokenVoiceName(for: language.speechCode)) {
                HStack(spacing: 8) {
                    SettingsButton(isSpeaking ? L("Parar") : L("Ouvir"), or: isSpeaking ? L("Ouvir") : L("Parar"), action: hear)
                    if voice.voiceProvider == .edgeNeural {
                        SettingsChoice(L("Voz em português"), selection: language == .english ? $voice.edgeVoiceENUS : $voice.edgeVoicePTBR, options: voices.map(\.id)) { id in
                            voices.first { $0.id == id }.map { String($0.name.prefix { $0 != " " }) } ?? id
                        }
                    }
                }
            }
            SettingsLine(L("Velocidade")) {
                SettingsChoice(L("Velocidade"), selection: $voice.speedPreset, options: [.normal, .brisk, .fast]) {
                    switch $0 { case .normal: L("Normal"); case .brisk: L("Rápida"); case .fast: L("Muito rápida") }
                }
            }
        }
    }

    private static let providers: [AudioBriefVoiceProvider] = [.edgeNeural, .openAI, .macOSNative]

    private static func sentence(_ provider: AudioBriefVoiceProvider) -> String {
        switch provider {
        case .edgeNeural: L("Grátis. O texto lido vai para a Microsoft.")
        case .openAI: L("Paga, na sua conta. O texto lido vai para a OpenAI.")
        case .macOSNative: L("Mais robótica. Nada sai deste Mac.")
        }
    }

    /// The voice to choose here is the one that reads the language of the interface.
    private var language: InterfaceLanguage { .current }
    private var voices: [NeuralVoicePreset] { language == .english ? AudioBriefVoiceCatalog.edgeENUS : AudioBriefVoiceCatalog.edgePTBR }

    private var isSpeaking: Bool { speech.state == .speaking || speech.state == .synthesizing }

    private func hear() {
        if isSpeaking { speech.stop() } else { speech.speak(text: L("Oi. É assim que eu leio para você."), language: language.speechCode, config: voice) }
    }
}

private extension MiniBoxTalkVoice.Choice {
    /// Without the name of the engine, which says nothing to the person.
    var name: String { self == .gemini ? L("Gemini, ao vivo") : String(title.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces) }
    var sentence: String {
        switch self {
        case .off: L("As respostas ficam só escritas.")
        case .mac: L("Mais robótica. Nada sai deste Mac.")
        case .bossa, .tempo: L("A sua voz vai para a OpenAI. Custa cerca de US$ 3 por hora.")
        case .gemini: L("A sua voz vai para o Google. Custa cerca de US$ 1 por hora.")
        default: L("Grátis. Só a frase falada vai para a Microsoft.")
        }
    }
}

struct StudioVoiceGroup: View {
    let studio: BrainstormStudio

    var body: some View {
        let voice = studio.voice, canTry = voice.isOn && voice.choice.live == nil
        SettingsGroup(L("Voz que conversa com você"), note: L("As vozes ao vivo pedem uma chave sua e desligam depois de 1 minuto de silêncio.")) {
            SettingsLine(L("Quem fala com você"), voice.problem ?? voice.choice.sentence, among: MiniBoxTalkVoice.Choice.allCases.map(\.sentence)) {
                SettingsChoice(L("Quem fala com você"), selection: Binding(get: { voice.choice }, set: { studio.choose($0) }), options: MiniBoxTalkVoice.Choice.allCases) { $0.name }
            }
            if canTry {
                SettingsLine(L("Ouvir esta voz"), L("Fala uma frase curta.")) {
                    SettingsButton(voice.isBusy ? L("Parar") : L("Ouvir"), or: voice.isBusy ? L("Ouvir") : L("Parar")) {
                        if voice.isBusy { voice.stop() } else { voice.say(L("Oi. É assim que eu falo com você.")) }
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
        SettingsFieldLine(L("Chave do Slack"), isTesting ? L("Perguntando…") : result ?? (isOn ? L("Conectado em \(slack.teamName ?? "Slack").") : L("Para o Chat abrir os links do Slack que você cola."))) {
            SettingsField(title: L("Chave do Slack"), prompt: isOn ? L("Colar outra chave") : L("Colar a chave, que começa com xoxp- ou xoxb-"), text: $text, isSecret: true).onSubmit(test)
        } control: {
            HStack(spacing: 8) {
                if isOn, text.isEmpty { SettingsButton(L("Apagar")) { slack.clearToken(); result = L("Apagada deste Mac.") } }
                SettingsButton(L("Salvar e testar"), action: test).disabled(isTesting || text.isEmpty)
            }
        }
    }

    private func test() {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isTesting, MiniBoxSlackTokenStore.looksLikeSlackToken(key) else { result = L("Isso não parece uma chave do Slack."); return }
        isTesting = true
        Task {
            do {
                let auth = try await MiniBoxSlackClient.validateToken(key)
                try MiniBoxSlackTokenStore.shared.saveToken(key, auth: auth)
                text = ""
                result = L("Conectado em \(auth.teamName).")
            } catch { result = L("Não funcionou: \(error.localizedDescription)") }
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
        let has = saved != nil, title = service == .gemini ? L("Chave do Google") : L("Chave da OpenAI")
        SettingsFieldLine(title, isTesting ? L("Perguntando…") : result ?? (has ? L("Guardada neste Mac.") : L("Para a voz ao vivo \(service == .gemini ? "Gemini" : L("Bossa ou Tempo"))."))) {
            SettingsField(title: title, prompt: has ? L("Colar outra chave") : L("Colar a chave"), text: $text, isSecret: true).onSubmit(test)
        } control: {
            HStack(spacing: 8) {
                if has, text.isEmpty { SettingsButton(L("Apagar"), action: remove) }
                SettingsButton(text.isEmpty && has ? L("Testar") : L("Salvar e testar"), or: text.isEmpty && has ? L("Salvar e testar") : L("Testar"), action: test).disabled(isTesting || text.isEmpty && !has)
            }
        }
    }

    private func remove() {
        MiniBoxAIKeyVault.shared.setSavedKey("", for: service.provider)
        result = saved == nil ? L("Apagada.") : L("Apagada aqui. Ainda vale a chave guardada no \(MiniBoxNeighbor.name).")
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
            result = problem?.message ?? L("Funciona, e tem acesso a \(service.model).")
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
    @State private var language = InterfaceLanguage.chosen
    @AppStorage(PhoneDesk.isOnKey) private var answersPhone = false
    @State private var problem: String?

    init(dot: FloatingDot) {
        self.dot = dot
        _showsDot = State(initialValue: dot.isVisible)
    }

    var body: some View {
        SettingsGroup(L("Neste Mac")) {
            SettingsLine("Idioma / Language", L("Vale quando você abrir o Veto de novo.")) {
                SettingsChoice("Idioma / Language", selection: $language, options: InterfaceLanguage.allCases) { $0.name }
            }
            .onChange(of: language) { InterfaceLanguage.chosen = language }
            SettingsSwitch(L("Mostrar o botão flutuante"), L("Sem ele, abra o Veto de novo para chegar aqui."), isOn: $showsDot)
                .onChange(of: showsDot) { dot.isVisible = showsDot }
            SettingsSwitch(L("Abrir ao ligar o Mac"), problem ?? L("O Veto já fica pronto para os seus atalhos."), isOn: $opensAtLogin)
                .onChange(of: opensAtLogin) { setLogin() }
            SettingsSwitch(L("Responder ao iPhone"), L("O app do iPhone usa as IAs deste Mac. Ligado, qualquer programa deste Mac também pode, sem senha."), isOn: $answersPhone)
                .onChange(of: answersPhone) { PhoneDesk.shared.follow() }
            SettingsLine(L("Versão")) {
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
