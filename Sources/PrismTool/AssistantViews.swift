import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

private typealias Calm = MiniBoxTheme.Calm

/// The first screen of the assistant: what it reads, who answers, and four questions to start.
struct AssistantWelcome: View {
    let memory: AssistantMemory
    let ask: (String) -> Void
    let showMemory: () -> Void
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        VStack(spacing: metrics.space(16)) {
            VStack(spacing: metrics.space(8)) {
                Image(systemName: MiniBoxChatContext.Kind.assistant.symbol).font(metrics.iconFont(26, weight: .regular))
                    .foregroundStyle(Calm.accentInk.color).accessibilityHidden(true)
                Text(L("Fale comigo")).font(metrics.font(Calm.heading, weight: Calm.emphasis)).accessibilityAddTraits(.isHeader)
                Text(L("Leio o Radar, as reuniões, os agentes e as conversas a cada pergunta. Só uma IA privada responde."))
                    .foregroundStyle(Calm.secondary.color).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: metrics.space(6)) {
                ForEach(Assistant.suggestions, id: \.self) { question in
                    Button { ask(question) } label: {
                        Text(question).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(36))
                    }
                    .buttonStyle(CalmChatButton())
                    .background(Calm.surface.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
                    .overlay(RoundedRectangle(cornerRadius: Calm.rowRadius).strokeBorder(Calm.hairline.color))
                }
            }
            .frame(maxWidth: 380 * metrics.text)
            Button(action: showMemory) {
                Label(memory.facts.isEmpty && memory.profilePaths.isEmpty ? L("Conte quem você é") : L("O que sei sobre você"), systemImage: "person.text.rectangle")
                    .padding(.horizontal, metrics.space(8))
            }
            .buttonStyle(CalmChatButton()).font(metrics.font(Calm.caption)).foregroundStyle(Calm.accentInk.color)
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
    }
}

/// One fact waits for a yes. Nothing about the person is kept without a click.
struct AssistantProposal: View {
    let memory: AssistantMemory
    let fact: String
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        HStack(spacing: metrics.space(10)) {
            Image(systemName: "person.text.rectangle").foregroundStyle(Calm.accentInk.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.space(2)) {
                Text(L("Guardar sobre você?")).foregroundStyle(Calm.tertiary.color)
                Text(fact).font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: metrics.space(8))
            Button { memory.answerProposal(keep: false) } label: { Text(L("Não")).padding(.horizontal, metrics.space(10)) }
            Button { memory.answerProposal(keep: true) } label: {
                Text(L("Guardar")).font(metrics.font(Calm.caption, weight: Calm.emphasis)).foregroundStyle(Calm.accentInk.color).padding(.horizontal, metrics.space(10))
            }
        }
        .font(metrics.font(Calm.caption)).buttonStyle(CalmChatButton())
        .padding(.leading, metrics.space(12)).padding(.trailing, metrics.space(6)).padding(.vertical, metrics.space(8))
        .background(Calm.surface.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
        .overlay(RoundedRectangle(cornerRadius: Calm.rowRadius).strokeBorder(Calm.hairline.color))
        .accessibilityElement(children: .contain)
    }
}

/// Everything the assistant keeps about the person, in one place, and how to take each thing away.
struct AssistantMemoryPanel: View {
    let memory: AssistantMemory
    @State private var draft = ""
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                Text(L("O que sei sobre você")).font(metrics.font(Calm.title, weight: Calm.emphasis)).accessibilityAddTraits(.isHeader)
                Text(L("Fica só neste Mac. Só a IA privada lê.")).font(metrics.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
            }
            HStack(spacing: metrics.space(8)) {
                TextField("", text: $draft, prompt: Text(L("Escreva um fato sobre você")).foregroundColor(Calm.tertiary.color))
                    .textFieldStyle(.plain).onSubmit(add).accessibilityLabel(L("Escreva um fato sobre você"))
                Button(action: add) { Image(systemName: "plus").frame(width: metrics.controlHeight(28)) }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).count < 4).miniBoxIconLabel(name: L("Guardar este fato"))
            }
            .padding(.leading, metrics.space(10)).frame(minHeight: metrics.controlHeight(34))
            .background(Calm.surface.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
            .overlay(RoundedRectangle(cornerRadius: Calm.rowRadius).strokeBorder(Calm.hairline.color))
            if memory.facts.isEmpty {
                Text(L("Nada guardado. Escreva aqui em cima, ou diga na conversa: “lembre que prefiro reuniões à tarde”."))
                    .font(metrics.font(Calm.caption)).foregroundStyle(Calm.secondary.color).fixedSize(horizontal: false, vertical: true)
            } else if memory.facts.count > 6 {
                ScrollView { factRows }.frame(height: 260 * metrics.text)
            } else {
                factRows
            }
            Rectangle().fill(Calm.hairline.color).frame(height: 1)
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                Text(L("Arquivos do seu perfil")).font(metrics.font(Calm.caption, weight: Calm.emphasis)).foregroundStyle(Calm.secondary.color)
                ForEach(memory.profilePaths, id: \.self) { path in
                    row(URL(fileURLWithPath: path).lastPathComponent, symbol: "doc.text", remove: L("Parar de ler este arquivo")) { memory.removeProfile(path) }
                        .miniBoxTooltip(path)
                }
                Button(action: choose) { Label(L("Escolher arquivo de texto…"), systemImage: "folder").padding(.trailing, metrics.space(8)) }
                    .font(metrics.font(Calm.caption)).foregroundStyle(Calm.accentInk.color)
            }
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color).buttonStyle(CalmChatButton())
        .padding(metrics.space(16)).frame(width: 360 * metrics.text)
        .background(Calm.canvas.color)
    }

    private var factRows: some View {
        VStack(alignment: .leading, spacing: metrics.space(2)) {
            ForEach(memory.facts) { fact in
                row(fact.text, symbol: "person.text.rectangle", remove: L("Esquecer este fato")) { memory.forget(fact.id) }
            }
        }
    }

    private func row(_ text: String, symbol: String, remove: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
            Image(systemName: symbol).font(metrics.iconFont(11)).foregroundStyle(Calm.tertiary.color).accessibilityHidden(true)
            Text(text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button(action: action) { Image(systemName: "xmark").frame(width: metrics.controlHeight(28)) }.miniBoxIconLabel(name: remove)
                .foregroundStyle(Calm.tertiary.color)
        }
    }

    private func add() {
        if memory.remember(draft) != nil { draft = "" }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = true
        panel.message = L("O assistente lê estes arquivos a cada pergunta.")
        panel.prompt = L("Usar")
        if panel.runModal() == .OK { memory.addProfile(panel.urls) }
    }
}
