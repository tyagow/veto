import SwiftUI
import MiniBoxCore

@MainActor @Observable
final class VetoGalleryModel {
    var selected: Int?
    var bridge = 0.0
    var waiting = false
    var copied = false
}

struct VetoSheetGallery: View {
    let form: VetoSheetForm
    let model: VetoGalleryModel
    let lines = [
        ("Renove com a Orbe", "É o que a Helena recomenda. Sair custa R$ 18.000."),
        ("R$ 7.440 a menos por mês", "A taxa cai de 2,9% para 2,3%. Nada muda do seu lado."),
        ("Sem multa por queda", "Foram 3 quedas em novembro. A maior durou 47 minutos."),
        ("Até sexta, 22 de janeiro", "O Jurídico precisa de 2 dias antes disso."),
        ("Responda hoje e peça a multa", "Sugestão do Veto. Não está no e-mail.")
    ]
    let quote = "Hoje a taxa é de 2,9%, o que dá R$ 35.960. A proposta nova é de 2,3%, ou R$ 28.520. São R$ 7.440 a menos por mês."
    private var header: VetoContextHeader {
        VetoContextHeader(form == .cheia ? "Ler" : form == .meia ? "Escrever" : "Explicar", context: [
            ("Quem pede", "Helena Prado"), ("O que pede", "Renovar com a Orbe?"), ("Até quando", "Sexta, 22")
        ]) { model.selected = nil }
    }
    private var footer: VetoFooter {
        VetoFooter(VetoAction(form == .cheia ? "Responder à Helena" : "Colocar") {},
                   secondary: [VetoAction(["Copiar", "Copiado"], index: model.copied ? 1 : 0) { model.copied.toggle() }],
                   note: form == .cheia ? "Texto do e-mail" : "")
    }

    var body: some View {
        VetoSheet(form, header: header, footer: footer, original: AnyView(
            VetoScroll("original") {
                VetoQuote(quote, marks: VetoMarkFinder.locate(["R$ 7.440"], in: quote), origin: "E-mail da Helena")
            }
        )) { m in
            VStack(alignment: .leading, spacing: 12) {
                ForEach(0..<m.lineSlots, id: \.self) { i in
                    VetoLine(lines[i].0, support: lines[i].1, id: "row\(i)", isVeto: i == 4,
                             state: model.waiting ? .waiting : model.selected == i ? .on : .normal,
                             bridge: model.bridge) { model.selected = model.selected == i ? nil : i }
                }
            }
        } place: { m in
            VetoProofPlace(count: m.lineSlots, selected: model.selected) { i in
                if let i {
                    VetoText(lines[i].0, role: .title)
                    switch i {
                    case 1:
                        VetoBars([.init("Hoje, 2,9%", value: "R$ 35.960", fraction: 1),
                                  .init("Orbe, 2,3%", value: "R$ 28.520", fraction: 0.793)])
                    case 2: VetoTable([["Quedas", "Maior"], ["3", "47 minutos"]])
                    case 3: VetoDays([("Qua. 20", "Jurídico"), ("Sex. 22", "Resposta")])
                    default: VetoItems([("Saída", "R$ 18.000"), ("Troca", "8º mês")])
                    }
                    Spacer(minLength: 0)
                    let text = i == 1 ? quote : lines[i].1
                    VetoQuote(text, marks: VetoMarkFinder.locate(["R$ 7.440"], in: text), origin: "E-mail da Helena")
                } else {
                    VetoText("A Helena recomenda renovar com a Orbe.", role: form == .cheia ? .conclusion : .title)
                    VetoQuote(quote, origin: "E-mail da Helena")
                }
            }
        }
    }
}
