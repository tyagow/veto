import SwiftUI

package struct VetoWriteContent: Sendable {
    package struct Sentence: Identifiable, Sendable {
        package let id, text: String
        package let isVeto: Bool
        package init(id: String, text: String, isVeto: Bool = false) {
            self.id = id
            self.text = text
            self.isVeto = isVeto
        }
    }
    package struct Mark: Sendable {
        package let sentenceID: String
        package let range: Range<String.Index>
        package let proofID: String
        package init(sentenceID: String, range: Range<String.Index>, proofID: String) {
            self.sentenceID = sentenceID
            self.range = range
            self.proofID = proofID
        }
    }
    package struct Proof: Identifiable, Sendable {
        package let id, title, quote, origin: String
        package init(id: String, title: String, quote: String, origin: String) {
            self.id = id
            self.title = title
            self.quote = quote
            self.origin = origin
        }
    }
    package struct Format: Identifiable, Sendable {
        package let id, title: String
        package init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }
    package enum State: Sendable, Equatable { case reading(String), ready, placed, copied, failed(String) }
    package var sentences: [Sentence] = []
    package var marks: [Mark] = []
    package var proofs: [Proof] = []
    package var missing: [String] = []
    package var unproven: [String] = []
    package var formats: [Format] = []
    package var state: State
    package var original = "", previous = "", project = "", origin = ""
    package var projects: [Format] = []
    package var isLight = false, isPlan = false, unknownProject = false

    package init(state: State) { self.state = state }

    package func proofIndex(_ url: URL) -> Int? {
        guard url.scheme == "veto-proof", let index = Int(url.path), proofs.indices.contains(index) else { return nil }
        return index
    }
}

package enum VetoWritePage: Equatable {
    case base, format, projects, proof(Int), missing(Int)
}

package enum VetoWriteEvent {
    case close, stop, deliver, copy, undo, light, retry, contextual, backToPlan
    case project(String), format(String), draft(String), complete(String, String)
}

package struct VetoWriteSheet: View {
    let content: VetoWriteContent
    @Binding var page: VetoWritePage
    let action: (VetoWriteEvent) -> Void
    @State private var field = ""
    @State private var voice = MiniBoxVoiceDictationController()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    package init(_ content: VetoWriteContent, page: Binding<VetoWritePage>, action: @escaping (VetoWriteEvent) -> Void) {
        self.content = content
        _page = page
        self.action = action
    }

    private var placing: Bool { content.state == .placed || content.state == .copied }
    private var waiting: Bool { if case .reading = content.state { true } else { false } }
    private var needDraft: Bool { content.original.isEmpty && content.sentences.isEmpty && !waiting }

    private var header: VetoContextHeader {
        VetoContextHeader(L("Escrever"), context: [(L("De onde"), content.origin), (L("Projeto"), content.project)],
                          back: page != .base && !placing) {
            if page == .base || placing { action(.close) } else { page = .base }
        }
    }

    private var footer: VetoFooter {
        switch content.state {
        case .placed:
            return VetoFooter(VetoAction(L("Pronto")) { action(.close) }, secondary: [VetoAction(L("Desfazer, ⌘Z")) { action(.undo) }])
        case .copied:
            return VetoFooter(VetoAction(L("Pronto")) { action(.close) })
        case .failed:
            return VetoFooter(VetoAction(L("Tentar de novo")) { action(.retry) }, secondary: [VetoAction(L("Usar sem ler")) { action(.light) }])
        case .reading:
            return VetoFooter(VetoAction(L("Parar")) { action(.stop) }, secondary: [VetoAction(L("Usar sem ler")) { action(.light) }])
        case .ready:
            if needDraft { return VetoFooter(VetoAction(L("Ler com contexto")) { submit() }) }
            if case .missing = page { return VetoFooter(VetoAction(L("Completar")) { submit() }) }
            let format = VetoAction([L("Formato"), L("Ver as origens")], index: page == .format ? 1 : 0) { page = page == .format ? .base : .format }
            let primary = VetoAction(content.origin == "Mail" ? L("Colocar no e-mail") : L("Colocar")) { action(.deliver) }
            var others = [format, VetoAction(L("Copiar")) { action(.copy) }]
            if content.isLight { others.insert(VetoAction(L("Com os fatos")) { action(.contextual) }, at: 0) }
            if content.isPlan { others.insert(VetoAction(L("Voltar ao plano")) { action(.backToPlan) }, at: 0) }
            return VetoFooter(primary, secondary: others)
        }
    }

    private func submit() {
        let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if voice.state.isListening { voice.stopListening(commitFinal: false) }
        if case .missing(let index) = page, content.missing.indices.contains(index) {
            action(.complete(content.missing[index], text))
        } else { action(.draft(text)) }
        field = ""
        page = .base
    }

    private func sentence(_ line: VetoWriteContent.Sentence) -> some View {
        var text = AttributedString(line.text)
        // Work backwards so nonbreaking spaces in amounts preserve the earlier source ranges.
        let marks = content.marks.filter { $0.sentenceID == line.id }.sorted { $0.range.lowerBound > $1.range.lowerBound }
        for mark in marks {
            guard let index = content.proofs.firstIndex(where: { $0.id == mark.proofID }), let range = Range(mark.range, in: text) else { continue }
            var fact = AttributedString(line.text[mark.range].replacingOccurrences(of: "R$ ", with: "R$\u{00a0}"))
            fact.link = URL(string: "veto-proof:\(index)")
            let selected = page == .proof(index)
            let palette = VetoTrace.palette(scheme)
            if selected { fact.backgroundColor = palette.focus.color.opacity(0.14) }
            fact.foregroundColor = palette.focus.color
            fact.underlineStyle = .single
            text.replaceSubrange(range, with: fact)
        }
        if line.isVeto { text = AttributedString("[ ") + text + AttributedString(" ]") }
        return VetoText(Text(text), role: .draft, id: line.id, source: line.text)
            .tint(VetoTrace.palette(scheme).focus.color)
            .lineSpacing(6 * metrics.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var draft: some View {
        VetoScroll("draft") {
            VStack(alignment: .leading, spacing: 24) {
                if needDraft {
                    if let error = voice.state.errorMessage { VetoText(error, role: .support, id: "microphone.error") }
                    VetoField(L("Escreva ou dite"), text: $field, voice: voice).onSubmit(submit)
                } else {
                    if waiting && content.sentences.isEmpty { VetoGhostLines(4) }
                    ForEach(content.sentences) { sentence($0) }
                }
                if !placing && !waiting {
                    ForEach(content.missing.indices, id: \.self) { index in
                        Button { page = .missing(index); field = "" } label: {
                            let label = Text(verbatim: content.missing[index])
                            VetoText(label, role: .item, id: "missing.\(index)").padding(8)
                                .overlay { Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 6])) }
                        }.buttonStyle(VetoPress())
                    }
                }
            }
        }.environment(\.openURL, OpenURLAction { url in
            guard let index = content.proofIndex(url) else { return .discarded }
            page = page == .proof(index) ? .base : .proof(index)
            return .handled
        })
    }

    @ViewBuilder private func list(_ entries: [VetoWriteContent.Format], choose: @escaping (String) -> Void) -> some View {
        ForEach(entries) { entry in
            Button { page = .base; choose(entry.id) } label: {
                let label = Text(verbatim: entry.title).underline()
                VetoText(label, role: .item, id: entry.id).frame(minHeight: 44, alignment: .leading)
            }.buttonStyle(VetoPress())
        }
    }

    @ViewBuilder private var base: some View {
        switch content.state {
        case .placed:
            VetoText(L("Colocado. Nada foi enviado"), role: .title, id: "placed")
            VetoText(L("Confira e envie por lá."), role: .body, id: "review")
            if !content.previous.isEmpty { VetoQuote(content.previous, origin: L("Rascunho anterior")) }
        case .copied:
            VetoText(L("Não deu para colocar. Está copiado"), role: .title, id: "copied")
            VetoText(L("Cole com ⌘V no campo certo."), role: .body, id: "paste")
        case .failed(let reason):
            VetoText(L("Não terminei de escrever"), role: .title, id: "failure")
            VetoText(reason, role: .body, id: "reason")
        case .reading(let step):
            VetoBusy(step, role: .title, id: "progress", speed: VetoSpeedLabel())
            ForEach(0..<3, id: \.self) { index in
                VetoGhost(height: 48, order: index * 2, radius: MiniBoxTheme.Radius.control)
            }
        case .ready:
            if needDraft {
                VetoText(L("O que você quer escrever?"), role: .title, id: "empty")
            } else {
                if !content.unproven.isEmpty {
                    VetoText(L("Confira"), role: .title, id: "unproven")
                    VetoText(content.unproven.joined(separator: " · "), role: .body, id: "verify")
                }
                if content.unknownProject {
                    Button { page = .projects } label: {
                        let label = Text(verbatim: L("Escolher projeto")).underline()
                        VetoText(label, role: .item, id: "choose").frame(minHeight: 44)
                    }.buttonStyle(VetoPress())
                }
                if content.proofs.isEmpty {
                    VetoQuote(content.original, origin: content.isPlan ? L("Seu plano") : L("Seu rascunho"))
                } else {
                    VetoText(L("De onde veio"), role: .title, id: "sources")
                    ForEach(content.proofs.indices, id: \.self) { index in
                        let proof = content.proofs[index]
                        Button { page = .proof(index) } label: {
                            let label = Text(verbatim: proof.title)
                            HStack(spacing: 12) {
                                Image(systemName: "link").foregroundStyle(VetoTrace.palette(scheme).focus.color)
                                VetoText(label, role: .item, id: "proof.\(index)")
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                            }.padding(.horizontal, 10).frame(minHeight: 48)
                            .background(VetoTrace.palette(scheme).background.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                        }.buttonStyle(VetoPress())
                    }
                }
            }
        }
    }

    private var selected: Int? {
        if placing || waiting { return nil }
        switch page {
        case .format: return 0
        case .projects: return 1
        case .missing: return 2
        case .proof(let i): return content.proofs.indices.contains(i) ? i + 3 : nil
        case .base: return nil
        }
    }

    package var body: some View {
        VetoSheet(.meia, header: header, footer: footer) { _ in
            draft
        } place: { _ in
            VetoProofPlace(count: 3 + content.proofs.count, selected: selected) { index in
                switch index {
                case 0:
                    VetoText(L("Em que formato?"), role: .title)
                    list(content.formats) { action(.format($0)) }
                case 1:
                    VetoText(L("De que projeto é este texto?"), role: .title)
                    if content.projects.isEmpty { VetoText(L("Não encontrei projetos neste Mac."), role: .body) }
                    list(content.projects) { action(.project($0)) }
                case 2:
                    if case .missing(let i) = page, content.missing.indices.contains(i) {
                        VetoText(content.missing[i], role: .title)
                        if let error = voice.state.errorMessage { VetoText(error, role: .support, id: "microphone.error") }
                        VetoField(L("Responda"), text: $field, voice: voice).onSubmit(submit)
                    }
                case .some(let i):
                    let proof = content.proofs[i - 3]
                    VetoText(proof.title, role: .title)
                    VetoQuote(proof.quote, marks: VetoMarkFinder.locate([proof.title], in: proof.quote), origin: proof.origin)
                case nil: base
                }
            }
        }
        .onChange(of: page) { if voice.state.isListening { voice.stopListening(commitFinal: false) } }
        .onDisappear { if voice.state.isListening { voice.stopListening(commitFinal: false) } }
    }
}
