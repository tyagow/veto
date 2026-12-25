import MiniBoxCore
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

/// Floating two-step UI for Veto Refinar (`⌥⇧R`).
struct RefinePanelView: View {
    let controller: RefinePanelController
    @Bindable var store: RefineStore
    @Bindable var state: RefinePanelState

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @FocusState private var inputFocused: Bool

    var body: some View {
        if state.stage == .result && (state.writing || state.showsDeep) {
            RefineWriteView(controller: controller, panel: state)
        } else if state.stage == .result {
            VetoLightSheet(controller: controller)
        } else {
            otherStages
        }
    }

    private var otherStages: some View {
        let shape = RoundedRectangle(cornerRadius: Calm.windowCorner)
        return VStack(spacing: 0) {
            headerBar
            Rectangle().fill(Calm.hairline.color).frame(height: 1)
            switch state.stage {
            case .pick:
                pickStage
            case .result:
                EmptyView()
            case .history:
                historyStage
            case .editor(let draft):
                inlineEditorStage(draft)
            }
        }
        .font(metrics.font(Calm.body))
        .foregroundStyle(Calm.primary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Calm.canvas.color, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Calm.hairline.color, lineWidth: 1))
        .miniBoxStraight()
        .environment(\.colorScheme, .dark)
        .onAppear {
            if state.isEditingInput {
                inputFocused = true
            } else {
                searchFocused = true
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: metrics.space(8)) {
            Image(systemName: "wand.and.stars")
                .foregroundStyle(Calm.accentInk.color)
            Text(L("Refinar"))
                .font(metrics.font(Calm.body, weight: .semibold))
            Text("·")
                .foregroundStyle(Calm.tertiary.color)
            Text(state.captured.sourceSummary)
                .font(metrics.font(Calm.caption).weight(.medium))
                .foregroundStyle(Calm.secondary.color)
                .lineLimit(1)
            if state.wordCount > 0 {
                Text("\(state.wordCount) \(state.wordCount == 1 ? L("palavra") : L("palavras"))")
                    .font(metrics.font(Calm.caption))
                    .foregroundStyle(Calm.tertiary.color)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            engineMenu
            Button {
                state.stage = state.stage == .history ? .pick : .history
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                    .foregroundStyle(state.stage == .history ? Calm.accentInk.color : Calm.secondary.color)
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: L("Histórico recente (\(store.history.count))"), side: .bottom)

            Button {
                controller.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                    .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.corner))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: L("Fechar"), shortcut: "Esc", side: .bottom)
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.vertical, metrics.space(10))
        .miniBoxWindowDragHandle()
    }

    private var engineMenu: some View {
        MiniBoxMenuPicker(L("Onde a IA roda"), selection: Binding(get: { state.engineOverride == .fastLocal ? .fastLocal : nil }, set: {
            state.engineOverride = $0
            store.globalEngineOverride = $0
        }), options: [nil, .fastLocal] as [RefineEnginePreference?], showsTitle: false) { (choice: RefineEnginePreference?) in choice == nil ? L("IA automática") : L("Neste Mac") }
    }

    // MARK: - Step 1: Pick Template / Dictate / Ad-hoc

    private var pickStage: some View {
        let filtered = store.matchingTemplates(query: state.query)
        let builtIns = filtered.filter(\.isBuiltIn)
        let customs = filtered.filter { !$0.isBuiltIn }
        let trimmedQuery = state.query.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 0) {
            sourceInputStrip
            Rectangle().fill(Calm.hairline.color).frame(height: 1)

            // Search / ad-hoc instruction bar
            HStack(spacing: metrics.space(8)) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Calm.secondary.color)
                TextField(
                    "",
                    text: $state.query,
                    prompt: Text(L("Aperte 0–6, busque template ou digite uma instrução livre…"))
                        .foregroundStyle(Calm.tertiary.color)
                )
                .textFieldStyle(.plain)
                .font(metrics.font(Calm.body, weight: .medium))
                .focused($searchFocused)
                .onSubmit {
                    if let exact = filtered.first, trimmedQuery.isEmpty || filtered.count == 1 {
                        controller.triggerTemplate(exact)
                    } else if !trimmedQuery.isEmpty {
                        controller.triggerAdHoc(trimmedQuery)
                    }
                }
                if !trimmedQuery.isEmpty {
                    Button {
                        state.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Calm.tertiary.color)
                            .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: L("Limpar busca"))
                }
                Button {
                    state.stage = .editor(RefineTemplate(
                        name: "",
                        tagline: "",
                        symbolName: "sparkles",
                        category: .custom,
                        systemPrompt: ""
                    ))
                } label: {
                    Label(L("Novo"), systemImage: "plus")
                        .font(metrics.font(Calm.caption).weight(.semibold))
                        .foregroundStyle(Calm.secondary.color)
                        .padding(.horizontal, metrics.space(8))
                        .padding(.vertical, metrics.space(4))
                        .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.corner))
                }
                .buttonStyle(.plain)
                .help(L("Criar template customizado"))
            }
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(10))

            if let error = state.errorText {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Calm.warning.color)
                    Text(error)
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.warning.color)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, metrics.space(14))
                .padding(.bottom, metrics.space(6))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(4)) {
                    contextRow
                    if !trimmedQuery.isEmpty {
                        adHocRow(instruction: trimmedQuery)
                    }

                    if !builtIns.isEmpty {
                        sectionTitle(L("Templates rápidos"))
                        ForEach(builtIns) { template in
                            templateRow(template)
                        }
                    }

                    if !customs.isEmpty {
                        sectionTitle(L("Meus templates"))
                        ForEach(customs) { template in
                            templateRow(template)
                        }
                    }
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.bottom, metrics.space(10))
            }

            Rectangle().fill(Calm.hairline.color).frame(height: 1)
            HStack(spacing: metrics.space(12)) {
                Text(L("0 com contexto"))
                Text("·")
                Text(L("1–6 abrir preview"))
                Text("·")
                Text(L("⇧1–6 modo Turbo"))
                Text("·")
                Text(L("⌘D ditar"))
                Spacer(minLength: 0)
                Text(L("Esc fechar"))
            }
            .font(metrics.font(Calm.caption))
            .foregroundStyle(Calm.tertiary.color)
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(8))
        }
    }

    private var sourceInputStrip: some View {
        let listening = state.voice.state.isListening
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            if state.isEditingInput || state.effectiveInput.isEmpty || listening {
                HStack(alignment: .top, spacing: metrics.space(8)) {
                    TextField(
                        "",
                        text: $state.inputText,
                        prompt: Text(listening ? L("Pode falar sua ideia…") : L("Cole, digite ou dite o texto para refinar…"))
                            .foregroundStyle(Calm.tertiary.color),
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(metrics.font(Calm.body))
                    .lineLimit(2...5)
                    .focused($inputFocused)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: metrics.space(4)) {
                        dictateButton(listening: listening)
                        if !state.effectiveInput.isEmpty && !listening {
                            Button(L("Pronto")) {
                                state.isEditingInput = false
                                searchFocused = true
                            }
                            .buttonStyle(.plain)
                            .font(metrics.font(Calm.caption).weight(.semibold))
                            .foregroundStyle(Calm.accentInk.color)
                        }
                    }
                }
            } else {
                HStack(spacing: metrics.space(8)) {
                    Text(state.effectiveInput.replacingOccurrences(of: "\n", with: " "))
                        .font(metrics.font(Calm.body))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        state.isEditingInput = true
                        inputFocused = true
                    } label: {
                        Image(systemName: "pencil")
                            .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                            .foregroundStyle(Calm.secondary.color)
                    }
                    .buttonStyle(.plain)
                    .miniBoxIconLabel(name: L("Editar texto de entrada"))
                    dictateButton(listening: listening)
                }
            }
            if let voiceErr = state.voice.state.errorMessage {
                Text(voiceErr)
                    .font(metrics.font(Calm.caption))
                    .foregroundStyle(Calm.warning.color)
            }
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.vertical, metrics.space(9))
        .background(Calm.raised.color.opacity(0.65))
    }

    private func dictateButton(listening: Bool) -> some View {
        Button {
            state.toggleDictation()
        } label: {
            HStack(spacing: metrics.space(4)) {
                Image(systemName: listening ? "stop.fill" : "mic.fill")
                    .foregroundStyle(listening ? Calm.recording.color : Calm.accentInk.color)
                if listening {
                    Text(L("Parar"))
                        .font(metrics.font(Calm.caption).weight(.semibold))
                        .foregroundStyle(Calm.recording.color)
                }
            }
            .padding(.horizontal, metrics.space(listening ? 8 : 6))
            .frame(minWidth: metrics.controlHeight(26), minHeight: metrics.controlHeight(26))
            .background((listening ? Calm.recording.color : Calm.accentInk.color).opacity(0.14), in: RoundedRectangle(cornerRadius: Calm.corner))
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: listening ? L("Parar ditado") : L("Ditar ideia por voz"), shortcut: "⌘D")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(metrics.font(Calm.caption, weight: .semibold))
            .foregroundStyle(Calm.tertiary.color)
            .padding(.horizontal, metrics.space(8))
            .padding(.top, metrics.space(6))
            .padding(.bottom, metrics.space(2))
    }

    /// The first choice: it needs no format, because the project says what matters.
    private var contextRow: some View {
        let run = controller.deepOfThisDraft
        return Button { controller.openDeep() } label: {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: "folder.badge.gearshape").foregroundStyle(Calm.accentInk.color).frame(width: metrics.icon(18))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Com contexto")).font(metrics.font(Calm.body, weight: .semibold)).foregroundStyle(Calm.primary.color)
                    Text(run == nil ? L("Acha o projeto desta janela, lê os arquivos e a conversa, e escreve com o que achou. Só lê.")
                         : run?.status == .working ? L("Está trabalhando. Clique para ver.") : L("Está pronto. Clique para ver."))
                        .font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if run?.status == .working { ProgressView().controlSize(.mini) }
                KeycapPill("0", compact: true)
            }
            .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(8))
            .background(Calm.accentInk.color.opacity(0.12), in: RoundedRectangle(cornerRadius: Calm.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).miniBoxFocusRing(cornerRadius: Calm.corner).padding(.top, metrics.space(6))
    }

    private func adHocRow(instruction: String) -> some View {
        Button {
            controller.triggerAdHoc(instruction)
        } label: {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .foregroundStyle(Calm.accentInk.color)
                    .frame(width: metrics.icon(18))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Aplicar instrução livre"))
                        .font(metrics.font(Calm.body, weight: .semibold))
                        .foregroundStyle(Calm.primary.color)
                    Text("“\(instruction)”")
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.secondary.color)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                KeycapPill("⏎", compact: true)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(8))
            .background(Calm.accentInk.color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: Calm.corner))
            .overlay(RoundedRectangle(cornerRadius: Calm.corner)
                .strokeBorder(Calm.accentInk.color.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private func templateRow(_ template: RefineTemplate) -> some View {
        RefineTemplateListRow(
            template: template,
            onRun: { controller.triggerTemplate(template, turbo: false) },
            onTurbo: { controller.triggerTemplate(template, turbo: true) },
            onEdit: { state.stage = .editor(template) }
        )
    }

    // MARK: - History Stage

    private var historyStage: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    state.stage = .pick
                } label: {
                    Label(L("Voltar"), systemImage: "chevron.left")
                        .font(metrics.font(Calm.caption).weight(.medium))
                        .foregroundStyle(Calm.secondary.color)
                }
                .buttonStyle(.plain)
                Spacer()
                Text(L("Histórico"))
                    .font(metrics.font(Calm.caption).weight(.semibold))
                    .foregroundStyle(Calm.secondary.color)
                Spacer()
                if !store.history.isEmpty {
                    Button(L("Limpar")) { store.clearHistory() }
                        .buttonStyle(.plain)
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.tertiary.color)
                }
            }
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(9))
            Rectangle().fill(Calm.hairline.color).frame(height: 1)

            if store.history.isEmpty {
                VStack(spacing: metrics.space(6)) {
                    Image(systemName: "clock")
                        .font(metrics.iconFont(20))
                        .foregroundStyle(Calm.tertiary.color)
                    Text(L("Nenhum refinamento salvo ainda"))
                        .foregroundStyle(Calm.secondary.color)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(6)) {
                        ForEach(store.history) { item in
                            HStack(alignment: .top, spacing: metrics.space(10)) {
                                Image(systemName: item.templateSymbol)
                                    .foregroundStyle(Calm.accentInk.color)
                                    .frame(width: metrics.icon(16))
                                VStack(alignment: .leading, spacing: metrics.space(3)) {
                                    HStack(spacing: metrics.space(6)) {
                                        Text(item.templateName)
                                            .font(metrics.font(Calm.caption, weight: .semibold))
                                        Text("· \(item.engineLabel)")
                                            .font(metrics.font(Calm.caption))
                                            .foregroundStyle(Calm.tertiary.color)
                                    }
                                    Text(item.refinedText.replacingOccurrences(of: "\n", with: " "))
                                        .font(metrics.font(Calm.caption))
                                        .foregroundStyle(Calm.secondary.color)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 0)
                                Button(L("Copiar")) { controller.copyAndClose(item.refinedText) }.buttonStyle(.miniBoxSecondary)
                            }
                            .padding(metrics.space(10))
                            .background(Calm.raised.color.opacity(0.55),
                                        in: RoundedRectangle(cornerRadius: Calm.corner))
                        }
                    }
                    .padding(metrics.space(12))
                }
            }
        }
    }

    // MARK: - Inline Template Editor

    private func inlineEditorStage(_ initial: RefineTemplate) -> some View {
        RefineTemplateFormView(
            initial: initial,
            onSave: { updated in
                store.saveTemplate(updated)
                state.stage = .pick
            },
            onDelete: initial.isBuiltIn ? nil : {
                store.deleteTemplate(id: initial.id)
                state.stage = .pick
            },
            onCancel: {
                state.stage = .pick
            }
        )
    }
}

private struct RefineTemplateListRow: View {
    let template: RefineTemplate
    let onRun: () -> Void
    let onTurbo: () -> Void
    let onEdit: () -> Void
    @Environment(\.miniboxScale) private var metrics
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Calm.corner)
        HStack(spacing: metrics.space(6)) {
            Button(action: onRun) {
                HStack(spacing: metrics.space(10)) {
                    if let slot = template.hotkeySlot {
                        KeycapPill("\(slot)", compact: true)
                    }
                    Image(systemName: template.symbolName)
                        .foregroundStyle(template.category == .prompts ? Calm.accentInk.color : Calm.accentInk.color)
                        .frame(width: metrics.icon(18))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(template.name)
                            .font(metrics.font(Calm.body, weight: .semibold))
                            .foregroundStyle(Calm.primary.color)
                            .lineLimit(1)
                        Text(template.tagline)
                            .font(metrics.font(Calm.caption))
                            .foregroundStyle(Calm.secondary.color)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(7))
                .contentShape(shape)
            }
            .buttonStyle(.plain)

            if hovering {
                Button(action: onTurbo) {
                    Image(systemName: "bolt.fill")
                        .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                        .foregroundStyle(Calm.warning.color)
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: L("Modo Turbo (refinar e colar sem preview)"))

                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                        .foregroundStyle(Calm.secondary.color)
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: L("Editar template \(template.name)"))
            }
        }
        .background(hovering ? Calm.rowHover.color : .clear, in: shape)
        .onHover { hovering = $0 }
    }
}
