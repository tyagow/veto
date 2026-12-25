import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

extension ChatView {
    func calmCommandBar(listening: Bool) -> some View {
        let groups = composerActionGroups
        let shape = RoundedRectangle(cornerRadius: Calm.panelRadius)
        let hasText = !session.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            if session.contextReference == nil, session.hasSource {
                Button { session.showSourcePreview.toggle() } label: {
                    Label(sourceLabel, systemImage: sourceSymbol).lineLimit(1)
                }.help(L("Ver o original: ") + sourceLabel)
            }
            if isAssistant, let fact = AssistantMemory.shared.proposal {
                AssistantProposal(memory: .shared, fact: fact).transition(.opacity)
            }
            if session.isEphemeral {
                HStack {
                    Label(L("Conversa anônima · some ao fechar a janela"), systemImage: "theatermasks")
                    Spacer()
                    Button(L("Encerrar e apagar"), action: chat.endAnonymous).buttonStyle(CalmChatButton())
                }
            }
            MiniBoxContextBar(draft: commandTextBinding, showsPicker: false)
            if let message = voiceController.state.errorMessage {
                HStack {
                    Text(message).foregroundStyle(Calm.warning.color)
                    Spacer()
                    Button(L("Fechar")) { voiceController.clearError() }.buttonStyle(CalmChatButton())
                }
            }
            if listening || voiceController.state == .requestingPermission {
                HStack {
                    PrismVoiceWaveform(level: voiceController.audioLevel, isListening: listening, calm: true)
                    Text(listening ? L("Ouvindo…") : L("Aguardando permissão…"))
                    Button(voiceController.language.shortLabel) { voiceController.toggleLanguage() }.help(L("Trocar o idioma do ditado"))
                    Spacer()
                    Button(L("Parar o ditado"), action: toggleVoiceDictation).buttonStyle(CalmChatButton())
                }
            }
            VStack(spacing: metrics.space(10)) {
                if session.turns.isEmpty, !isAssistant, let reference = session.contextReference {
                    calmContext(reference)
                }
                if !session.attachedImages.isEmpty {
                    attachedImagesStrip
                }
                TextField("", text: commandTextBinding, prompt: Text(commandPlaceholder)
                    .foregroundColor(Calm.tertiary.color), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($isCommandFocused)
                    .accessibilityLabel(L("Escreva uma mensagem")).onSubmit { submitCommand() }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: metrics.controlHeight(28), alignment: .leading)
                    .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
                // One row: the model, what it does, what it reads, what comes in, then the microphone and the send button.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(10)) {
                        calmModelPill
                        CalmComposerTools(groups: groups, hovered: $window.hoveredTool)
                        Spacer(minLength: 0)
                        calmSendControls(listening: listening, hasText: hasText)
                    }
                    VStack(alignment: .leading, spacing: metrics.space(6)) {
                        FlowWrapRow(spacing: metrics.space(8), alignment: .leading) {
                            ForEach(groups.indices, id: \.self) { CalmComposerTools(groups: [groups[$0]], hovered: $window.hoveredTool) }
                        }
                        HStack(spacing: metrics.space(10)) {
                            calmModelPill
                            Spacer(minLength: 0)
                            calmSendControls(listening: listening, hasText: hasText)
                        }
                    }
                }
            }
            .padding(.leading, metrics.space(14)).padding(.trailing, metrics.space(10))
            .padding(.top, metrics.space(12)).padding(.bottom, metrics.space(8))
            .background(Calm.surface.color, in: shape)
            .overlay(shape.strokeBorder(listening ? Calm.recording.color : isCommandFocused ? Calm.tertiary.color : Calm.rowSelected.color))
            .modifier(ChatComposerPanel(chat: self))
        }
        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color).buttonStyle(CalmChatButton())
        .frame(maxWidth: readingWidth).padding(.horizontal, metrics.space(16)).padding(.bottom, metrics.space(32))
    }

    func calmMenuItems(_ items: [ChatActionItem]) -> some View {
        ForEach(items) { item in
            Button(action: item.action) {
                let suffix = item.hint.isEmpty ? "" : " · " + item.hint
                Label(item.helpText + suffix, systemImage: item.isOn ? "checkmark" : item.symbol)
            }.disabled(item.isDisabled).miniBoxIconLabel(name: item.helpText, shortcut: item.hint)
        }
    }

    func calmContext(_ reference: MiniBoxChatContext.Reference) -> some View {
        HStack(spacing: metrics.space(8)) {
            Button { MiniBoxChatSurface.shared.openSource(reference) } label: {
                HStack {
                    Image(systemName: reference.kind == .meeting ? "waveform" : reference.kind.symbol).foregroundStyle(Calm.accentInk.color)
                    Text(reference.chipTitle).lineLimit(1)
                }
            }
            .disabled(!MiniBoxChatSurface.shared.canOpen(reference)).help(L("Abrir \(reference.chipTitle)"))
            Button {
                // Keep the old turns and their privacy policy together, even for a still-empty long meeting.
                let fresh = ChatCoordinator.blank()
                fresh.startInDefaultFolder(chat.folders)
                chat.show(fresh, in: window)
                scheduleCommandFocus()
            } label: {
                Image(systemName: "xmark").frame(width: metrics.controlHeight(28))
            }
            .miniBoxIconLabel(name: L("Remover contexto e iniciar nova conversa"))
        }
        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color).buttonStyle(CalmChatButton())
        .padding(.leading, metrics.space(10)).padding(.vertical, metrics.space(2))
        .overlay(RoundedRectangle(cornerRadius: Calm.smallRadius).strokeBorder(Calm.hairline.color))
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func calmSendControls(listening: Bool, hasText: Bool) -> some View {
        HStack(spacing: metrics.space(6)) {
            if !session.isRunning {
                Button(action: toggleVoiceDictation) {
                    Image(systemName: listening ? "stop.fill" : "mic.fill").font(metrics.iconFont(13, weight: .medium))
                        .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                        .foregroundStyle(listening ? Calm.recording.color : Calm.secondary.color)
                }
                .buttonStyle(MiniBoxCalmButton())
                .miniBoxIconLabel(name: listening ? L("Parar o ditado") : L("Ditar"), shortcut: "⌥⇧V")
            } else {
                calmRoundButton("stop.fill", L("Parar"), isOn: true) { session.cancel() }
            }
            if !session.isRunning || hasText {
                calmRoundButton("arrow.up", session.isRunning ? L("Enviar na fila") : L("Enviar"), shortcut: "Enter",
                                isOn: hasText, action: submitCommand).disabled(!hasText)
            }
        }
        .fixedSize()
    }

    private func calmRoundButton(_ symbol: String, _ name: String, shortcut: String? = nil, isOn: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(metrics.iconFont(13, weight: .bold))
                .foregroundStyle(isOn ? Calm.onAccent.color : Calm.tertiary.color)
                .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                .background(isOn ? Calm.accent.color : Calm.raised.color, in: Circle())
                .miniBoxFocusRing(cornerRadius: metrics.controlHeight(30) / 2)
                .contentShape(Circle())
        }
        .buttonStyle(ChatPressStyle())
        .miniBoxIconLabel(name: name, shortcut: shortcut)
    }

    /// The model that answers, and where it runs. Amber means that the text leaves this network.
    /// The model that answers next, for the pill of the MiniBox and Veto chats.
    var modelPillFacts: (model: String, full: String, short: String, detail: String, isCloud: Bool, isLoaded: Bool, isLocal: Bool) {
        let route = session.privacyRoute(for: session.chatMode.routingTier)
        let profile = route.profile
        let mode = session.isPrivateContext && session.chatMode == .web ? PrismChatMode.fast : session.chatMode
        let local = profile.backend == .splashLocal
        let managed = local && MiniBoxSplashTier.allCases.contains { $0.endpointURL == profile.resolvedEndpointURL }
        let tier = MiniBoxSplashTier.from(profile: profile) ?? (managed && profile.model == "auto" ? splash.activeTier : nil)
        let model = Self.calmModelLabel(profile: profile, tier: tier, isRemoteM5: MiniBoxPrivateEndpoint.isRemote(profile))
        let privacy = Self.calmPrivacy(route: route, mode: mode)
        let names = Self.calmPillNames(profile: profile, tier: tier, label: model)
        let isCloud = privacy.symbol == "cloud"
        let isLoaded = !managed || (tier != nil && splash.activeTier == tier)
        return (model, names.full, names.short, privacy.detail, isCloud, isLoaded, local)
    }

    private var calmModelPill: some View {
        let (model, fullName, shortName, detail, isCloud, isLoaded, local) = modelPillFacts
        return Button { window.showModelSwitcherPopover.toggle() } label: {
            HStack(spacing: metrics.space(6)) {
                if isCloud {
                    Image(systemName: "cloud").font(metrics.iconFont(11, weight: .semibold)).foregroundStyle(Calm.warning.color)
                } else {
                    Circle().fill(isLoaded ? Calm.success.color : Calm.tertiary.color).frame(width: 7, height: 7)
                }
                ViewThatFits(in: .horizontal) {
                    Text(fullName).fixedSize()
                    Text(shortName).lineLimit(1).truncationMode(.tail)
                }
                Image(systemName: "chevron.down").font(metrics.iconFont(9, weight: .semibold)).foregroundStyle(Calm.tertiary.color)
            }
            .font(metrics.font(Calm.caption)).foregroundStyle(isCloud ? Calm.warning.color : Calm.primary.color)
            .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(28))
            .background(Calm.raised.color, in: Capsule())
            .overlay { if window.showModelSwitcherPopover { Capsule().strokeBorder(Calm.accentInk.color) } }
            .contentShape(Capsule())
        }
        .buttonStyle(ChatPressStyle())
        // The ideal width lets the whole row fit. The whole name of the model is always in the tip.
        .frame(minWidth: 0, idealWidth: metrics.space(150), alignment: .leading)
        .layoutPriority(1)
        .accessibilityLabel(L("Modelo: \(model). \(detail)"))
        .miniBoxTooltip("\(model) · \(detail)" + (isLoaded ? "" : L(" · ainda não carregado")) + L(" · trocar (⌘M)"), side: .top)
        .task(id: local && !session.isRunning) { if local && !session.isRunning { await splash.refresh() } }
    }

    /// What fits in the pill. The kind of file (Q4_K_M) and the place stay in the tip: the dot already says private.
    static func calmPillNames(profile: PrismProfile, tier: MiniBoxSplashTier?, label: String) -> (full: String, short: String) {
        if let tier, profile.backend == .splashLocal {
            let size = tier.shortBadge.components(separatedBy: " · ").last ?? tier.displayName
            let short = "\(size) · \(profile.effort.label)"
            return ("\(tier.tierName) · \(short)", short)
        }
        var parts = label.components(separatedBy: " · ")
        if parts.count > 1, let tag = PrismProfile.quantTag(profile.model), parts.last == tag { parts.removeLast() }
        return (parts.joined(separator: " · "), parts.last ?? label)
    }

    static func calmModelLabel(profile: PrismProfile, tier: MiniBoxSplashTier?, isRemoteM5: Bool) -> String {
        if profile.isLocalDeepPiAgent {
            return L("Pi Agêntico")
        }
        if isRemoteM5 {
            let name = profile.model == "auto" ? L("Servidor") : PrismProfile.displayShortName(profile.model)
            return MiniBoxAIOrder.name(of: profile) + " · " + name
        }
        if profile.backend == .piCLI {
            let name = profile.model == "auto" || profile.model == "default" ? L("Padrão") : PrismProfile.displayShortName(profile.model)
            return "Pi · " + name
        }
        if let tier {
            let quant = PrismProfile.quantTag(tier.defaultModelID).map { " · \($0)" } ?? ""
            return L("Neste Mac · \(tier.displayName)\(quant)")
        }
        if profile.model == "auto" {
            return profile.backend.shortName
        }
        return PrismProfile.displayShortName(profile.model)
    }

    static func calmPrivacy(route: MiniBoxChatPrivacy.Route, mode: PrismChatMode) -> (text: String, symbol: String, detail: String) {
        if mode == .web && route.allowsTools { return ("Web", "globe", L("Pesquisa na web")) }
        if route.profile.isLocalDeepPiAgent {
            return (L("Pi Privado"), "brain", MiniBoxChatPrivacy.label(route.profile))
        }
        if MiniBoxPrivateEndpoint.isRemote(route.profile) {
            return (MiniBoxAIOrder.name(of: route.profile), "desktopcomputer", MiniBoxChatPrivacy.label(route.profile))
        }
        if MiniBoxChatPrivacy.isPrivate(route.profile) {
            return (L("Neste Mac"), "cpu", MiniBoxChatPrivacy.label(route.profile))
        }
        if route.profile.backend == .piCLI {
            return ("Pi · CLI", "terminal", "Pi CLI")
        }
        if !route.profile.backend.usesHTTP {
            let cli = "CLI · " + route.profile.backend.shortName
            return (cli, "terminal", route.profile.backend.displayName)
        }
        let cloud = L("Nuvem · ") + route.profile.backend.shortName
        return (cloud, "cloud", route.allowsCloud ? cloud : MiniBoxChatPrivacy.label(route.profile))
    }
}

/// The tools of the composer as icons that are always on screen, in groups with a gap between them. The name of each one
/// comes with the pointer, and the one in use is lit.
struct CalmComposerTools: View {
    let groups: [[ChatActionItem]]
    @Binding var hovered: String?
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        HStack(spacing: metrics.space(12)) {
            ForEach(groups.indices, id: \.self) { index in
                HStack(spacing: 0) { ForEach(groups[index]) { button($0) } }
            }
        }
        .fixedSize()
    }

    private func button(_ item: ChatActionItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: Calm.rowRadius)
        return Button(action: item.action) {
            Image(systemName: item.symbol).font(metrics.iconFont(13.5, weight: .medium))
                .foregroundStyle(item.isOn || item.isSuggested ? Calm.accentInk.color : Calm.tertiary.color)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .background(item.isOn ? Calm.rowSelected.color : .clear, in: shape)
        }
        .buttonStyle(MiniBoxCalmButton())
        .disabled(item.isDisabled)
        .miniBoxIconLabel(name: item.helpText, shortcut: item.hint)
        .accessibilityAddTraits(item.isOn ? .isSelected : [])
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
    }
}
