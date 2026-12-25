import SwiftUI
import MiniBoxCore

struct VetoLightSheet: View {
    let controller: RefinePanelController
    private var state: RefinePanelState { controller.state }

    private var title: String {
        state.activeTemplate?.id == "builtin-polish-sentence" ? "Cortar" : "Refinar"
    }

    private var footer: VetoFooter {
        if let result = state.delivery {
            var secondary: [VetoAction] = []
            if case .placed = result {
                secondary.append(VetoAction("Desfazer, ⌘Z") { controller.undoDelivery() })
            }
            return VetoFooter(VetoAction("Pronto", perform: controller.dismiss), secondary: secondary)
        }
        if state.isRunning { return VetoFooter(VetoAction("Parar", perform: controller.dismiss), isBusy: true) }
        if state.errorText != nil {
            // The text is still here, so a failed AI costs one key and not a new selection.
            guard !state.effectiveInput.isEmpty else { return VetoFooter(VetoAction("Fechar", perform: controller.dismiss)) }
            return VetoFooter(VetoAction("Tentar de novo", perform: controller.regenerate), secondary: [VetoAction("Fechar", perform: controller.dismiss)])
        }
        let paste = state.prefersPastePrimary
        let target = state.captured.sourceAppName
        let primary = target == "Mail" ? "Trocar no e-mail" : target.isEmpty ? "Trocar" : "Trocar em " + target
        var secondary: [VetoAction] = []
        if title != "Cortar" { secondary.append(VetoAction("Com os fatos") { controller.openDeep() }) }
        if paste { secondary.append(VetoAction("Copiar") { controller.copyAndClose() }) }
        return VetoFooter(VetoAction(paste ? primary : "Copiar", perform: controller.deliverPrimary), secondary: secondary)
    }

    private var summary: String {
        if case .placed = state.delivery { return "O texto marcado foi trocado" }
        if case .copied = state.delivery { return "O rascunho não mudou" }
        if title == "Cortar", !state.isRunning {
            let count = state.outputText.split(whereSeparator: \.isWhitespace).count
            return "De \(state.wordCount) para \(count) palavras"
        }
        return state.activeActionTitle
    }

    var body: some View {
        VetoSheet(.pequena, header: VetoContextHeader(title, context: [("No seu rascunho", summary)], close: controller.dismiss),
                  footer: footer) { _ in
            VetoScroll("result") {
                VStack(alignment: .leading, spacing: 16) {
                    switch state.delivery {
                    case .placed:
                        VetoText("[Trocado. Nada foi enviado]", role: .phrase, id: "placed")
                        VetoText("O texto antigo está guardado. ⌘Z traz de volta.", role: .support)
                    case .copied:
                        VetoText("[Só copiei]", role: .phrase, id: "copied")
                        VetoText("Clique no campo e cole com ⌘V.", role: .support)
                    case nil:
                        if let error = state.errorText { VetoText(error, role: .body, id: "error") }
                        else if state.isRunning && state.outputText.isEmpty {
                            VStack(alignment: .leading, spacing: 20) {
                                VetoBusy("Lendo…", role: .body, id: "reading")
                                VetoGhostLines(3)
                            }
                        }
                        else { VetoText(state.outputText, role: title == "Cortar" ? .phrase : .body).textSelection(.enabled) }
                    }
                }
            }
        } place: { _ in EmptyView() }
    }
}
