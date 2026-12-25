import MiniBoxCore
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

/// Shared form for creating or editing a Refine template (used in the floating panel and in Settings/Hub).
struct RefineTemplateFormView: View {
    @Environment(\.miniboxScale) private var metrics
    @State private var draft: RefineTemplate
    let onSave: (RefineTemplate) -> Void
    let onDelete: (() -> Void)?
    let onCancel: () -> Void

    private static let symbols = [
        "sparkles", "bubble.left.and.text.bubble.right", "gamecontroller.fill",
        "square.stack.3d.up.fill", "flame.fill", "wand.and.stars",
        "person.fill", "hammer.fill", "terminal.fill", "bolt.fill", "doc.text.fill", "star.fill"
    ]

    init(
        initial: RefineTemplate,
        onSave: @escaping (RefineTemplate) -> Void,
        onDelete: (() -> Void)? = nil,
        onCancel: @escaping () -> Void
    ) {
        _draft = State(initialValue: initial)
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(draft.isBuiltIn ? L("Editar template · \(draft.name)") : (draft.name.isEmpty ? L("Novo template") : L("Editar template")))
                    .font(metrics.font(Calm.body, weight: .semibold))
                Spacer()
                if let onDelete {
                    Button(L("Apagar"), role: .destructive, action: onDelete)
                        .buttonStyle(.plain)
                        .font(metrics.font(Calm.caption).weight(.medium))
                        .foregroundStyle(Calm.warning.color)
                }
            }
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(10))

            Rectangle().fill(Calm.hairline.color).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(12)) {
                    field(L("Nome")) {
                        TextField(L("Ex: Mensagem para o time, Prompt Higgsfield…"), text: $draft.name)
                            .textFieldStyle(.plain)
                    }
                    field(L("Resumo curto")) {
                        TextField(L("Ex: Direto ao ponto com decisão no topo"), text: $draft.tagline)
                            .textFieldStyle(.plain)
                    }
                    HStack(spacing: metrics.space(10)) {
                        VStack(alignment: .leading, spacing: metrics.space(4)) {
                            Text(L("Onde a IA roda")).font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                            MiniBoxMenuPicker(L("Onde a IA roda"), selection: $draft.enginePreference, options: [.auto, .fastLocal], showsTitle: false) { $0.title }
                        }
                        VStack(alignment: .leading, spacing: metrics.space(4)) {
                            Text(L("Entrega padrão")).font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                            MiniBoxMenuPicker(L("Entrega padrão"), selection: $draft.defaultDelivery, options: RefineDeliveryAction.allCases, showsTitle: false) { $0.title }
                        }
                    }

                    Toggle(L("Pensar um pouco antes de escrever (melhor para pedidos complexos)"), isOn: $draft.useShortThinking)
                        .font(metrics.font(Calm.body)).toggleStyle(.miniBoxLabeledSwitch)

                    VStack(alignment: .leading, spacing: metrics.space(4)) {
                        Text(L("Ícone")).font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color)
                        HStack(spacing: metrics.space(6)) {
                            ForEach(Self.symbols, id: \.self) { sym in
                                Button {
                                    draft.symbolName = sym
                                } label: {
                                    Image(systemName: sym)
                                        .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                                        .foregroundStyle(draft.symbolName == sym ? Calm.accentInk.color : Calm.secondary.color)
                                        .background(draft.symbolName == sym ? Calm.accentInk.color.opacity(0.18) : Calm.raised.color,
                                                    in: RoundedRectangle(cornerRadius: Calm.corner))
                                }
                                .buttonStyle(.plain)
                                .miniBoxIconLabel(name: L("Ícone \(sym)"))
                            }
                        }
                    }

                    field(L("Diretriz / Instrução do especialista")) {
                        TextEditor(text: $draft.systemPrompt)
                            .font(metrics.font(Calm.body))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                    }
                }
                .padding(metrics.space(14))
            }

            Rectangle().fill(Calm.hairline.color).frame(height: 1)

            HStack {
                Button(L("Cancelar"), action: onCancel).buttonStyle(.miniBoxSecondary)
                Spacer()
                Button(L("Salvar template")) { onSave(draft) }.buttonStyle(.miniBoxPrimary).disabled(!canSave)
            }
            .controlSize(.large)
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(10))
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text(label)
                .font(metrics.font(Calm.caption).weight(.medium))
                .foregroundStyle(Calm.secondary.color)
            content()
                .padding(metrics.space(8))
                .background(Calm.raised.color,
                            in: RoundedRectangle(cornerRadius: Calm.corner))
        }
    }
}

/// Full standalone / Settings management view for Veto Refinar templates and recent history.
public struct RefineTemplatesEditorView: View {
    @Bindable var store: RefineStore
    let onOpenQuickPanel: () -> Void
    @Environment(\.miniboxScale) private var metrics
    @State private var editing: RefineTemplate?

    public init(store: RefineStore = .shared, onOpenQuickPanel: @escaping () -> Void = {}) {
        self.store = store
        self.onOpenQuickPanel = onOpenQuickPanel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: "wand.and.stars")
                    .font(metrics.iconFont(16))
                    .foregroundStyle(Calm.accentInk.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Refinar · Templates"))
                        .font(metrics.font(16, weight: .semibold))
                    Text(L("Selecione ou copie texto em qualquer app e aperte ⌥⇧R para reestruturar e colar pronto."))
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.secondary.color)
                }
                Spacer(minLength: 0)
                Button(L("Testar agora (⌥⇧R)"), action: onOpenQuickPanel)
                    .buttonStyle(.plain)
                    .font(metrics.font(Calm.caption).weight(.semibold))
                    .foregroundStyle(Calm.primary.color)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(6))
                    .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.corner))

                Button {
                    editing = RefineTemplate(
                        name: "",
                        tagline: "",
                        symbolName: "sparkles",
                        category: .custom,
                        systemPrompt: ""
                    )
                } label: {
                    Label(L("Novo template"), systemImage: "plus")
                        .font(metrics.font(Calm.caption).weight(.semibold))
                        .foregroundStyle(Calm.onAccent.color)
                        .padding(.horizontal, metrics.space(12))
                        .padding(.vertical, metrics.space(6))
                        .background(Calm.accentInk.color, in: RoundedRectangle(cornerRadius: Calm.corner))
                }
                .buttonStyle(.plain)
            }
            .padding(metrics.space(16))

            Rectangle().fill(Calm.hairline.color).frame(height: 1)

            if let draft = editing {
                RefineTemplateFormView(
                    initial: draft,
                    onSave: { updated in
                        store.saveTemplate(updated)
                        editing = nil
                    },
                    onDelete: draft.isBuiltIn ? nil : {
                        store.deleteTemplate(id: draft.id)
                        editing = nil
                    },
                    onCancel: { editing = nil }
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.space(14)) {
                        templateSection(title: L("Templates fixos (atalhos 1–6)"), items: store.builtInTemplates)
                        if !store.customTemplates.isEmpty {
                            templateSection(title: L("Meus templates"), items: store.customTemplates)
                        }
                        HStack {
                            Button(L("Restaurar templates padrão")) { store.resetBuiltIns() }
                                .buttonStyle(.plain)
                                .font(metrics.font(Calm.caption))
                                .foregroundStyle(Calm.tertiary.color)
                            Spacer()
                        }
                        .padding(.top, metrics.space(4))
                    }
                    .padding(metrics.space(16))
                }
            }
        }
        .background(MiniBoxGlassAwareFill(page: Calm.canvas.color))
        .foregroundStyle(Calm.primary.color)
        .environment(\.colorScheme, .dark)
    }

    private func templateSection(title: String, items: [RefineTemplate]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            Text(title)
                .font(metrics.font(Calm.caption).weight(.semibold))
                .foregroundStyle(Calm.secondary.color)
            ForEach(items) { item in
                HStack(spacing: metrics.space(10)) {
                    if let slot = item.hotkeySlot {
                        KeycapPill("\(slot)", compact: true)
                    }
                    Image(systemName: item.symbolName)
                        .foregroundStyle(Calm.accentInk.color)
                        .frame(width: metrics.icon(18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(metrics.font(Calm.body, weight: .semibold))
                        Text(item.tagline)
                            .font(metrics.font(Calm.caption))
                            .foregroundStyle(Calm.secondary.color)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(item.enginePreference.shortLabel)
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.tertiary.color)
                    Button(L("Editar")) { editing = item }
                        .buttonStyle(.plain)
                        .font(metrics.font(Calm.caption).weight(.semibold))
                        .foregroundStyle(Calm.accentInk.color)
                        .padding(.horizontal, metrics.space(8))
                        .padding(.vertical, metrics.space(4))
                        .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.corner))
                }
                .padding(metrics.space(10))
                .background(Calm.surface.color,
                            in: RoundedRectangle(cornerRadius: Calm.windowCorner))
            }
        }
    }
}
