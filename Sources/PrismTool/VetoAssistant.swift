import SwiftUI
import MiniBoxCore
import MiniBoxPresentation

struct VetoAssistant {
    struct Request: Identifiable {
        let id, title, details, body: String
        let date: Date?
    }

    let requests: [Request]
    let note: String
    let open: @MainActor (String) -> Bool

    init(lines: [MiniBoxKnowledgeLine], items: [MiniBoxKnowledgeItem], open: @escaping @MainActor (String) -> Bool) {
        self.open = open
        note = lines.first?.text ?? "Nenhum pedido espera resposta."
        requests = lines.compactMap { line -> Request? in
            guard let id = line.itemID, line.text.hasPrefix("Espera resposta desde ") else { return nil }
            let item = items.first { $0.itemID == id }
            let title = item?.title ?? line.text
            let details = line.text.range(of: ": " + title).map { String(line.text[..<$0.lowerBound]) } ?? line.text
            return Request(id: id, title: title, details: details, body: item?.text ?? line.text, date: item?.date)
        }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    @MainActor static func read(_ knowledge: MiniBoxKnowledge = .shared) async -> Self? {
        guard let radar = knowledge.sources.first(where: { $0.id == "radar" }) else { return nil }
        let items = await radar.items()
        return Self(lines: radar.now(), items: items, open: radar.open)
    }
}

struct VetoAssistantSheet: View {
    let assistant: VetoAssistant?
    let close: () -> Void
    let ask: (VetoAssistant.Request?) -> Void
    @Environment(PresentationPreferences.self) private var preferences: PresentationPreferences?
    @State private var choice = 0
    @State private var clock = VetoBridgeClock()

    var body: some View {
        let items = assistant?.requests ?? []
        let selected = items.indices.contains(choice) ? choice : 0
        let unavailable = assistant?.note.hasPrefix("O MiniBox") == true
        let lead = assistant == nil ? "Lendo os pedidos…" : unavailable ? "Não sei agora" : items.isEmpty ? "Sem pedidos" : items.count == 1 ? "1 pedido" : "\(items.count) pedidos"
        let header = VetoContextHeader("Assistente", context: [("Precisa de você", lead), ("De onde", unavailable ? "MiniBox indisponível" : "Radar do MiniBox")], close: close)
        let primary: VetoAction = {
            if unavailable {
                return VetoAction("Abrir o MiniBox") {
                    if let url = MiniBoxAppLink.installed(MiniBoxAppLink.miniBox) {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init())
                    }
                }
            } else if items.isEmpty {
                return VetoAction("Fechar", perform: close)
            } else {
                return VetoAction("Abrir") { _ = assistant?.open(items[selected].id) }
            }
        }()
        VetoSheet(.cheia, header: header, footer: VetoFooter(primary, secondary: [VetoAction(items.isEmpty ? "Perguntar" : "Perguntar sobre isto") { ask(items.isEmpty ? nil : items[selected]) }])) { layout in
            VetoScroll("radar") {
                VStack(alignment: .leading, spacing: 12) {
                    if assistant == nil {
                        VetoBusy("Lendo os pedidos", role: .phrase, id: "loading")
                        ForEach(0..<4, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 14) {
                                VetoGhost(width: [460, 380, 500, 340][index], height: 24, order: index * 2)
                                VetoGhost(width: [600, 520, 560, 480][index], order: index * 2 + 1)
                            }.padding(.vertical, 20).opacity(1 - 0.2 * Double(index))
                        }
                    } else if let assistant, items.isEmpty {
                        VetoText(assistant.note, role: .phrase, id: "empty")
                    } else {
                        ForEach(items.indices, id: \.self) { index in
                            let item = items[index]
                            VetoLine(item.title, support: item.details, id: item.id, state: index == selected ? .on : .normal, bridge: clock.bridge) {
                                choice = index
                                clock.start(still: preferences?.motion == .still)
                            }.vetoArrive(index)
                        }
                    }
                }
            }
        } place: { _ in
            VetoProofPlace(count: items.count, selected: items.isEmpty ? nil : selected) { index in
                if let index {
                    VetoText(items[index].title, role: .title)
                    VetoQuote(items[index].body, origin: items[index].details)
                } else {
                    VetoText("Como funciona", role: .title)
                    VetoText("Os pedidos do Radar ficam aqui, do mais antigo ao mais novo. Abra um pedido para responder no MiniBox.", role: .body)
                }
            }
        }
        .onAppear { clock.start(still: true) }
        .onMoveCommand { direction in
            if direction == .down && !items.isEmpty { choice = min(items.count - 1, selected + 1) }
            if direction == .up { choice = max(0, selected - 1) }
        }
    }
}
