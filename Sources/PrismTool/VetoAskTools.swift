import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// An icon with its name beside it or in the tip.
struct VetoToolButton: View {
    let symbol: String
    let name: String
    var shortcut = ""
    var tip: String? = nil
    var label: String? = nil
    var isOn = false
    var isSuggested = false
    var isDisabled = false
    var tipSide: Edge = .top
    var hover: ((Bool) -> Void)? = nil
    let action: () -> Void
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        let shape = RoundedRectangle(cornerRadius: VetoTrace.buttonRadius)
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).vetoIcon(17, weight: .medium).frame(minWidth: 22 * metrics.text)
                if let label {
                    VetoText(label, role: .label, id: "tool." + name, weight: .medium).lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.horizontal, label == nil ? 8 : 11)
            .frame(minWidth: 40 * metrics.text, minHeight: 40 * metrics.text)
            .foregroundStyle(isOn ? palette.focus.color : isDisabled ? palette.quiet.color.opacity(0.5) : palette.ink.color)
            .background(isOn ? palette.focus.color.opacity(0.14) : .clear, in: shape)
            .overlay { if isSuggested { shape.strokeBorder(palette.focus.color) } }
            .contentShape(shape)
        }
        .buttonStyle(VetoPress()).disabled(isDisabled)
        .onHover { hover?($0) }
        .miniBoxIconLabel(name: tip ?? name, shortcut: shortcut, side: tipSide)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The conversation places at the left of the footer, in place of the old "Mais" list.
struct VetoAskPlaces: View {
    let owner: ChatView
    let window: ChatWindowState
    @Environment(\.vetoLayout) private var layout
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        // The width decides, never the buttons beside it: the icons stay in place when the answer arrives.
        let named = (layout?.footer.width ?? 0) / max(1, metrics.text) >= 1180
        HStack(spacing: 4) {
            place(L("Conversas"), "bubble.left.and.bubble.right", named: named, isOn: window.isDrawerOpen) { window.isDrawerOpen.toggle() }
            place(L("Buscar"), "magnifyingglass", tip: L("Buscar nas conversas"), key: "⌘F", named: named, action: owner.openSearch)
            place(L("Nova"), "square.and.pencil", tip: L("Nova conversa"), key: "⌘N", named: named, action: owner.newChat)
            place(L("Anônima"), "theatermasks", tip: L("Conversa anônima: não fica no histórico"), key: "⇧⌘N", named: named,
                  isOn: window.session.isEphemeral, action: owner.openAnonymous)
            place(L("Ajustes"), "gearshape", key: "⌘,", named: named) { owner.vetoSettings?() }
                .keyboardShortcut(",", modifiers: .command)
        }.fixedSize()
    }

    private func place(_ name: String, _ symbol: String, tip: String? = nil, key: String = "", named: Bool, isOn: Bool = false,
                       action: @escaping () -> Void) -> VetoToolButton {
        VetoToolButton(symbol: symbol, name: name, shortcut: key, tip: tip, label: named ? name : nil, isOn: isOn, action: action)
    }
}

/// The question field with every option under it, as in the MiniBox chat.
struct VetoAskComposer: View {
    let owner: ChatView
    var focus: FocusState<Bool>.Binding
    @Bindable var window: ChatWindowState
    /// The extra icons are away until the pointer rests on their button. A click keeps them, and Veto remembers it.
    static let extrasKey = "minibox.prism.veto.ask.extras.pinned"
    @AppStorage(Self.extrasKey) private var showsExtras = false
    @State private var peeks: Bool
    @State private var peekChange: Task<Void, Never>?
    private var motion = VetoMotion()
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme

    init(owner: ChatView, focus: FocusState<Bool>.Binding, window: ChatWindowState, peeks: Bool = false) {
        _peeks = State(initialValue: peeks)
        self.owner = owner
        self.focus = focus
        self.window = window
    }

    private var session: PrismCardSession { window.session }
    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    private var placeholder: String {
        if owner.voiceController.state.isListening || session.chatMode != .fast || window.hoveredTool?.hasPrefix("mode.") == true {
            return owner.commandPlaceholder
        }
        return session.turns.isEmpty ? L("Digite ou fale a sua pergunta") : L("Pergunte outra coisa")
    }

    var body: some View {
        @Bindable var session = session
        let empty = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let listening = owner.voiceController.state.isListening
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
        VStack(alignment: .leading, spacing: 8) {
            if !session.attachedImages.isEmpty { images }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(placeholder, text: $session.commandText, axis: .vertical).textFieldStyle(.plain)
                    .lineLimit(1...5).focused(focus).vetoFieldText()
                    .padding(.leading, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44 * metrics.text, alignment: .leading)
                    .onSubmit { if !empty { owner.submitCommand() } }
                if listening {
                    VetoToolButton(symbol: "globe", name: L("Trocar o idioma do ditado"), label: owner.voiceController.language.shortLabel) {
                        owner.voiceController.toggleLanguage()
                    }
                }
                round(listening ? "stop.fill" : "mic.fill", listening ? L("Parar de ouvir") : L("Ditar"), strong: listening, action: owner.toggleVoiceDictation)
                round("arrow.up", session.isRunning ? L("Enviar na fila") : L("Enviar"), key: "↩", strong: !empty, disabled: empty, action: owner.submitCommand)
            }
            tools
        }
        .padding(10)
        .background(palette.place.color, in: shape)
        .overlay { shape.strokeBorder(focus.wrappedValue ? palette.focus.color : palette.rule.color).allowsHitTesting(false) }
        .modifier(ChatComposerPanel(chat: owner))
    }

    private func round(_ symbol: String, _ name: String, key: String? = nil, strong: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).vetoIcon(18, weight: .semibold)
                .frame(width: 44 * metrics.text, height: 44 * metrics.text)
                .foregroundStyle(strong ? palette.onAction.color : disabled ? palette.quiet.color : palette.focus.color)
                .background(strong ? palette.action.color : palette.rule.color.opacity(0.6), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(VetoPress()).disabled(disabled).miniBoxIconLabel(name: name, shortcut: key)
    }

    /// Closed, only what is in use stays on screen, so an attached folder or instruction is never hidden.
    static func extras(_ groups: [[ChatActionItem]], open: Bool) -> [[ChatActionItem]] {
        groups.dropFirst().map { $0.filter { open || ($0.isOn && ["folder", "instructions", "skills"].contains($0.id)) } }.filter { !$0.isEmpty }
    }

    private var tools: some View {
        let groups = owner.composerActionGroups
        let modes = groups.first ?? []
        let extras = Self.extras(groups, open: showsExtras)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                group(modes, modes: true)
                toggle()
                ForEach(extras.indices, id: \.self) { group(extras[$0], modes: false) }
                Spacer(minLength: 0)
                model
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 14) {
                    group(modes, modes: true)
                    toggle()
                    Spacer(minLength: 0)
                    model
                }
                rest(extras)
            }
            VStack(alignment: .leading, spacing: 4) {
                group(modes, modes: true)
                HStack(spacing: 14) {
                    toggle(.leading)
                    model
                }
                rest(extras)
            }
        }
    }

    private func toggle(_ side: HorizontalAlignment = .center) -> some View {
        VetoToolButton(symbol: showsExtras ? "minus" : "plus", name: showsExtras ? L("Esconder os extras") : L("Manter os extras abertos"),
                       label: L("Extras"), isOn: peeks && !showsExtras, tipSide: .bottom, hover: peek) {
            peekChange?.cancel()
            withAnimation(motion.animation) {
                peeks = false
                showsExtras.toggle()
            }
        }
        .accessibilityValue(showsExtras ? L("Aberto") : L("Fechado"))
        // It floats over the field, so nothing on the page moves while the pointer only passes by.
        .overlay(alignment: .top) {
            // A line at the top edge of the button. The panel stands on it, so the button is never covered.
            Color.clear.frame(height: 0).overlay(alignment: Alignment(horizontal: side, vertical: .bottom)) {
                if peeks, !showsExtras { floating }
            }
        }
        .zIndex(1)
        .onDisappear { peekChange?.cancel() }
    }

    private var floating: some View {
        HStack(spacing: 14) {
            let all = Self.extras(owner.composerActionGroups, open: true)
            ForEach(all.indices, id: \.self) { group(all[$0], modes: false) }
        }
        .padding(6)
        .background(palette.background.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
        .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(palette.focus.color).allowsHitTesting(false) }
        // The gap belongs to the panel: the pointer can cross it without closing the icons.
        .padding(.bottom, 6).contentShape(Rectangle())
        .onHover(perform: peek)
        .fixedSize()
        .transition(.opacity)
    }

    /// A short wait on both sides: crossing the button opens nothing, and leaving it by a little closes nothing.
    private func peek(_ inside: Bool) {
        peekChange?.cancel()
        guard inside != peeks else { return }
        peekChange = Task {
            try? await Task.sleep(for: .milliseconds(inside ? 120 : 350))
            guard !Task.isCancelled else { return }
            withAnimation(motion.animation) { peeks = inside }
        }
    }

    @ViewBuilder private func rest(_ extras: [[ChatActionItem]]) -> some View {
        if !extras.isEmpty {
            FlowWrapRow(spacing: 14, alignment: .leading) {
                ForEach(extras.indices, id: \.self) { group(extras[$0], modes: false) }
            }
        }
    }

    private func group(_ items: [ChatActionItem], modes: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                // The chosen folder and instructions say their own name.
                let named = modes || (item.isOn && ["folder", "instructions"].contains(item.id))
                // The wand is already the Diagrama mode.
                VetoToolButton(symbol: item.id == "image-studio" ? "photo.artframe" : item.symbol, name: item.title, shortcut: item.hint, tip: item.helpText,
                               label: named ? String(item.title.prefix(22)) : nil,
                               isOn: item.isOn, isSuggested: item.isSuggested, isDisabled: item.isDisabled,
                               hover: { inside in
                                   if inside { window.hoveredTool = item.id } else if window.hoveredTool == item.id { window.hoveredTool = nil }
                               }, action: item.action)
            }
        }.fixedSize()
    }

    private var model: some View {
        let facts = owner.modelPillFacts
        return Button { window.showModelSwitcherPopover.toggle() } label: {
            HStack(spacing: 7) {
                if facts.isCloud { Image(systemName: "cloud").vetoIcon(14, weight: .medium) }
                else { Circle().fill(facts.isLoaded ? palette.focus.color : palette.quiet.color).frame(width: 8, height: 8) }
                VetoText(facts.short, role: .label, id: "model", weight: .medium).lineLimit(1)
                Image(systemName: "chevron.down").vetoIcon(11, weight: .semibold)
            }
            .foregroundStyle(palette.quiet.color)
            .padding(.horizontal, 11).frame(minHeight: 40 * metrics.text).contentShape(Rectangle())
        }
        .buttonStyle(VetoPress()).fixedSize()
        .miniBoxIconLabel(name: L("Modelo: \(facts.model) · \(facts.detail)") + (facts.isLoaded ? "" : L(" · ainda não carregado")) + L(" · trocar"), shortcut: "⌘M")
        .task(id: facts.isLocal && !session.isRunning) { if facts.isLocal && !session.isRunning { await owner.splash.refresh() } }
    }

    private var images: some View {
        FlowWrapRow(spacing: 8, alignment: .leading) {
            ForEach(session.attachedImages) { image in
                HStack(spacing: 4) {
                    Button { owner.expandSlackImage(image) } label: {
                        HStack(spacing: 8) {
                            if let picture = NSImage(data: image.pngData) {
                                Image(nsImage: picture).resizable().scaledToFill().frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                            } else { Image(systemName: "photo").frame(width: 40, height: 40) }
                            VetoText(String(image.label.prefix(28)), role: .label, id: "image.\(image.id)").lineLimit(1)
                        }.contentShape(Rectangle())
                    }.buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Ver \(image.label)"))
                    VetoToolButton(symbol: "xmark", name: L("Remover \(image.label)")) { session.removeAttachedImage(id: image.id) }
                }
                .background(palette.background.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
            }
        }
    }
}

/// The commands that "/" opens. The arrows and Enter already work in the field; this shows what they choose.
struct VetoAskCommands: View {
    let owner: ChatView
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        let matches = owner.slashMatches
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches.indices, id: \.self) { i in
                    let command = matches[i]
                    Button { owner.selectSlash(command) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: command.info.icon).vetoIcon(17).frame(width: 26 * metrics.text)
                                .foregroundStyle(palette.focus.color)
                            VetoText(command.id, role: .secondary, id: "slash." + command.id, weight: .semibold)
                                .frame(width: 110 * metrics.text, alignment: .leading)
                            VetoText(command.info.detail, role: .secondary, id: "slash.detail." + command.id).foregroundStyle(palette.quiet.color)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 42 * metrics.text)
                        .background(palette.focus.color.opacity(i == owner.slashIndex ? 0.14 : 0), in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).miniBoxIconLabel(name: command.info.detail, shortcut: command.id).accessibilityAddTraits(i == owner.slashIndex ? .isSelected : [])
                }
            }
            .padding(6)
            .background(palette.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
            .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(palette.rule.color).allowsHitTesting(false) }
        }
    }
}

/// What the MiniBox chat shows around an answer: where it came from, what it did and what to do next.
struct VetoAskTurnTools: View {
    let owner: ChatView
    let turn: PrismConversationTurn
    let isLatest: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let session = owner.window.session
        let items = owner.answerItems(turn).filter { !$0.id.hasSuffix(".lenses") }
        FlowWrapRow(spacing: 2, alignment: .leading) {
            ForEach(items) { item in
                VetoToolButton(symbol: item.symbol, name: item.title, shortcut: item.hint, isOn: item.isOn, isDisabled: item.isDisabled, action: item.action)
            }
            if let prompt = turn.displayPrompt ?? turn.prompt {
                VetoToolButton(symbol: "pencil", name: L("Editar a pergunta"), isDisabled: session.isRunning || session.hasDraft) {
                    session.commandText = prompt
                    owner.scheduleCommandFocus()
                }
            }
            if isLatest {
                Menu {
                    ForEach(PrismFollowUp.all.filter { !session.isPrivateContext || !$0.web }) { item in
                        Button(item.title) { owner.run(item) }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "text.bubble")
                        VetoText(L("Continuar"), role: .label, id: "follow.\(turn.id)", weight: .medium)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }.padding(.horizontal, 11).frame(minHeight: 40).contentShape(Rectangle())
                }
                .miniBoxDrawnMenu().fixedSize().disabled(session.isRunning).miniBoxIconLabel(name: L("Pedir algo sobre esta resposta"))
            }
            if let speed = turn.speedLabel {
                VetoText(speed, role: .label, id: "speed.\(turn.id)").monospacedDigit().foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                    .padding(.horizontal, 11).frame(minHeight: 40).miniBoxTooltip(turn.metrics ?? speed)
            }
        }
    }
}

struct VetoAskThinking: View {
    let turn: PrismConversationTurn
    @State private var expanded = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        let active = turn.isRunning && turn.thinkingDurationMs == nil
        let time = String(format: "%.1f s", Double(turn.thinkingDurationMs ?? 0) / 1000).replacingOccurrences(of: ".", with: ",")
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "brain")
                    if active { VetoLiveText(L("Pensando…"), role: .secondary, id: "thinking.\(turn.id)") }
                    else { VetoText(L("Raciocínio · ") + time, role: .secondary, id: "thinking.\(turn.id)") }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }.frame(minHeight: 40).contentShape(Rectangle())
            }.buttonStyle(VetoPress()).miniBoxIconLabel(name: expanded ? L("Ocultar o raciocínio") : L("Ver o raciocínio"))
            if expanded {
                ScrollView {
                    Text(verbatim: turn.thinkingText).vetoPlainText(18).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom).frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14).overlay(alignment: .leading) { palette.rule.color.frame(width: 2) }
            }
        }.foregroundStyle(palette.quiet.color)
    }
}

struct VetoAskSources: View {
    let sources: [PrismWebSource]
    let id: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var seen = Set<String>()
        let sites = sources.filter { seen.insert($0.domain).inserted }
        let palette = VetoTrace.palette(scheme)
        FlowWrapRow(spacing: 14, alignment: .leading) {
            HStack(spacing: 7) {
                Image(systemName: "globe")
                VetoText(L("Fontes"), role: .secondary, id: "sources." + id)
            }.foregroundStyle(palette.quiet.color).frame(minHeight: 32)
            ForEach(sites) { site in
                Button { if let url = URL(string: site.url) { NSWorkspace.shared.open(url) } } label: {
                    let name = Text(verbatim: site.domain).underline()
                    VetoText(name, role: .secondary, id: "source." + site.id).frame(minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(VetoPress()).miniBoxTooltip(site.title + "\n" + site.url)
            }
        }
    }
}
