import SwiftUI
import MiniBoxCore
import MiniBoxPresentation

struct VetoThinkSheet: View {
    let stage: BrainstormStage
    @Bindable var input: BrainstormTyping
    private var session: BrainstormSession { stage.session }
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    @State private var draft = ""
    @State private var selected: Int?
    @State private var editing: BrainstormBoard.Line?
    private var motion = VetoMotion()

    private var options: [BrainstormBoard.Option] { session.board.displayOptions }
    private var current: BrainstormBoard.Option? {
        options.first { $0.id == selected } ?? options.first { $0.state == .chosen } ?? options.first { $0.state == .open } ?? options.first
    }
    private var problem: String? {
        if case .failed(let message) = session.status { return message }
        return nil
    }

    /// What it is doing now, when the person must wait.
    private var doing: String? {
        switch session.status {
        case .ready, .failed: nil
        case .reading: "Lendo a origem"
        case .thinking: "Pensando em opções"
        case .looking(let step): step
        }
    }

    private var header: VetoContextHeader {
        let question = session.board.idea.isEmpty ? session.record.turns.first(where: \.isPerson)?.text ?? "" : session.board.idea
        let context = session.record.sources.map(\.name).joined(separator: " · ")
        let back = session.showsHelp || session.showsTranscript || session.showsPlan || !session.board.drawing.isEmpty
        return VetoContextHeader("Pensar", context: [("A sua pergunta", question), ("De onde veio", context)],
                                 back: back, close: back ? stage.escape : session.onClose)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editing {
            session.edit(editing, text)
            self.editing = nil
        } else if !text.isEmpty {
            session.hear(text)
        } else if session.showsPlan { stage.writePlan() }
        else if let current, current.state == .open { session.choose(current) }
        draft = ""
        focused = false
    }

    private var footer: VetoFooter {
        let undo = VetoAction("Desfazer", perform: session.undo)
        let talk = VetoAction("Conversa") { session.showsTranscript = true }
        if session.showsTranscript || session.showsHelp || !session.board.drawing.isEmpty {
            return VetoFooter(VetoAction("Voltar", perform: stage.escape))
        }
        if session.isListening {
            return VetoFooter(VetoAction("Parar de ouvir", perform: stage.onMicrophone),
                              secondary: session.canUndo ? [undo] : [], note: listeningNote)
        }
        if session.showsPlan {
            return VetoFooter(VetoAction("Virar texto", perform: stage.writePlan), secondary: [
                VetoAction("Voltar às opções") { session.showsPlan = false },
                VetoAction("Copiar", perform: session.copyPlan), VetoAction("Salvar", perform: session.savePlan)
            ])
        }
        if problem != nil {
            return VetoFooter(VetoAction("Tentar de novo", perform: session.retry),
                              secondary: [VetoAction("Fechar", perform: session.onClose)])
        }
        if session.board.hasPlan {
            return VetoFooter(VetoAction("Ver o plano") { session.showsPlan = true },
                              secondary: session.canUndo ? [undo, talk] : [talk], note: "Escolhida por você")
        }
        if let current {
            let primary = current.state == .open ? VetoAction("Escolher esta") { session.choose(current) } :
                session.canUndoRefusal(current) ? undo : VetoAction("Mais opções", perform: session.more)
            return VetoFooter(primary, secondary: current.state == .open ? [VetoAction("Mais opções", perform: session.more), talk] : [talk],
                              note: doing ?? "Sugestões do Veto. Nada foi enviado", isBusy: doing != nil)
        }
        if session.status != .ready {
            return VetoFooter(VetoAction("Parar", perform: session.stop))
        }
        return VetoFooter(VetoAction("Pensar nisto", perform: send),
                          secondary: [VetoAction("Ajuda") { session.showsHelp = true }, VetoAction("Ler janela") { session.read(.window) }])
    }

    private var listeningNote: String {
        if session.live.isOn {
            let amount = session.live.cost
            return amount < 0.01 ? "Voz ao vivo" : "Voz ao vivo · cerca de US$ " + amount.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "pt_BR")))
        }
        return session.heard.isEmpty ? "Ouvindo neste Mac" : session.heard
    }

    private func field(_ height: CGFloat) -> some View {
        let listening = session.isListening
        let colors = VetoTrace.palette(scheme)
        let words = session.words.isEmpty ? session.heard : session.words
        return HStack(spacing: 12) {
            Button(action: stage.onMicrophone) {
                Image(systemName: listening ? "stop.fill" : "mic.fill")
                    .resizable().scaledToFit().frame(width: 22, height: 22).frame(width: 44, height: 44)
                    .foregroundStyle(listening ? VetoTrace.chrome.color : colors.onAction.color)
                    .background(listening ? VetoTrace.mint.color : colors.action.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
            }.buttonStyle(.plain).miniBoxIconLabel(name: listening ? "Parar de ouvir" : "Ouvir")
            TextField(listening ? (words.isEmpty ? "Escutando" : words) : session.showsPlan ? "Mude um passo do plano" : "Fale ou escreva uma ideia", text: $draft)
                .textFieldStyle(.plain).focused($focused).onSubmit(send)
                .frame(height: height).vetoFieldText()
            Button(action: send) {
                let label = Text(verbatim: editing == nil ? "Enviar ↩" : "Salvar ↩")
                VetoText(label, role: .secondary, id: "send").frame(minHeight: 44)
            }.buttonStyle(.plain).disabled(draft.isEmpty && editing == nil).opacity(draft.isEmpty && editing == nil ? 0 : 1)
        }
        .padding(.horizontal, 14).frame(height: height)
        .background(colors.place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(focused ? colors.focus.color : colors.rule.color) }
        .onChange(of: input.isOn) { focused = input.isOn }
        .onChange(of: focused) { input.isOn = focused }
    }

    private func option(_ item: BrainstormBoard.Option, index: Int) -> some View {
        let active = item.id == current?.id
        let colors = VetoTrace.palette(scheme)
        let refused = item.state == .refused
        let chosen = item.state == .chosen
        let key = "option.\(item.id)"
        return VStack(alignment: .leading, spacing: 12) {
            Button { selected = item.id } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VetoText(String(format: "%02d", index + 1), role: .caption, id: key + ".number", weight: .semibold)
                        Spacer()
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .symbolEffect(.bounce, options: .nonRepeating, value: active && motion.animation != nil)
                    }.foregroundStyle(active ? colors.focus.color : colors.quiet.color)
                    VetoText(item.title, role: .title, id: key + ".title")
                    VetoText(item.line, role: .body, id: key + ".body").foregroundStyle(colors.quiet.color)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(VetoPress()).multilineTextAlignment(.leading)
            .miniBoxIconLabel(name: "Ver detalhes de " + item.title)
            .accessibilityAddTraits(active ? .isSelected : [])
            HStack(spacing: 14) {
                if item.state == .open {
                    Button { selected = item.id; session.choose(item) } label: {
                        let label = Text("Quero esta")
                        VetoText(label, role: .secondary, id: key + ".choose").frame(minHeight: 44)
                    }.buttonStyle(.plain)
                    Button { selected = item.id; session.refuse(item) } label: {
                        let label = Text("Não quero")
                        VetoText(label, role: .secondary, id: key + ".refuse").frame(minHeight: 44)
                    }.buttonStyle(.plain)
                } else {
                    VetoText("Quero esta", role: .secondary, id: key + ".choose").frame(minHeight: 44).underline(chosen)
                    VetoText("Não quero", role: .secondary, id: key + ".refuse").frame(minHeight: 44).underline(refused)
                }
                if refused && session.canUndoRefusal(item) {
                    Button(action: session.undo) {
                        let label = Text("Desfazer")
                        VetoText(label, role: .secondary, id: key + ".undo").frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
        }
        .foregroundStyle(refused ? colors.quiet.color : colors.ink.color)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
                .fill(active ? colors.focus.color.opacity(0.1) : colors.place.color)
                .strokeBorder(active ? colors.focus.color : colors.rule.color)
                .animation(motion.animation, value: active)
        }
    }

    /// The places of the options that are on their way.
    private func ghosts(_ count: Int) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(0..<count, id: \.self) { index in
                VStack(alignment: .leading, spacing: 16) {
                    VetoGhost(width: 30, order: index * 2)
                    VetoGhost(width: 210, height: 24, order: index * 2)
                    VetoGhost(order: index * 2 + 1)
                    VetoGhost(width: 160, order: index * 2 + 2)
                }
                .padding(18).frame(maxWidth: .infinity, minHeight: 190 * metrics.text, alignment: .topLeading)
                .background(VetoTrace.palette(scheme).place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(VetoTrace.palette(scheme).rule.color) }
            }
        }.padding(.top, 12)
    }

    @ViewBuilder private var place: some View {
        if session.showsHelp {
            VetoText("O que posso falar?", role: .title)
            ForEach(BrainstormCommand.spoken, id: \.0) { phrase, effect in
                VetoText(phrase + " · " + effect, role: .body, id: phrase)
            }
        } else if session.showsTranscript {
            VetoText("Conversa", role: .title, id: "talk")
            ForEach(session.record.sources) { source in
                VetoQuote(source.text, origin: source.name)
                Button("Tirar da conversa") { session.remove(source) }.buttonStyle(.plain).vetoFieldText()
            }
            ForEach(Array(session.record.turns.enumerated()), id: \.offset) { i, turn in
                VetoText(turn.find?.text ?? turn.text, role: .body, id: "talk.\(i)")
                if let path = turn.find?.path {
                    Button("Abrir no Finder") { session.onOpen(path) }.buttonStyle(.plain).vetoFieldText()
                }
            }
        } else if let diagram = BrainstormDrawing.diagram(session.board.drawing) {
            VetoText("Desenho", role: .title)
            MiniBoxDiagramView(diagram, source: session.board.drawing, accent: VetoTrace.palette(scheme).focus.color, fillsSpace: true, plainCorner: 0)
                .frame(minHeight: 320)
        } else if session.showsPlan {
            ForEach(BrainstormBoard.Part.allCases, id: \.self) { part in
                VetoText(part.title, role: .title, id: part.rawValue)
                ForEach(session.board.lines(part)) { line in
                    Button {
                        editing = line
                        draft = line.text
                        stage.write()
                    } label: {
                        let label = Text(verbatim: line.text)
                        VetoText(label, role: .body, id: "plan.\(line.id)")
                            .multilineTextAlignment(.leading).frame(minHeight: 44)
                    }.buttonStyle(.plain).accessibilityHint("Editar esta linha do plano")
                }
            }
        } else if let problem {
            VetoText("O que dá para fazer sem IA", role: .title, id: "failure")
            VetoText(problem, role: .body, id: "problem")
        } else if case .failed(let reason) = session.ear.state {
            VetoText(reason.message, role: .body, id: "voice.problem")
            if let settings = reason.settings {
                Button("Abrir os Ajustes do Sistema") { NSWorkspace.shared.open(settings) }.buttonStyle(.plain).vetoFieldText()
            }
        } else if let item = current {
            if !item.details.isEmpty { VetoText(item.title, role: .title, id: "option.title.\(item.id)") }
            if !session.notice.isEmpty { VetoText(session.notice, role: .support, id: "notice") }
            if item.isGuess { VetoText("Estimativa do Veto", role: .caption) }
            ForEach(Array(item.details.enumerated()), id: \.offset) { index, line in
                VetoText(line, role: .body, id: "detail.\(item.id).\(index)")
            }
            if item.details.isEmpty && item.state == .open {
                Button { session.open(item) } label: {
                    let label = Text(verbatim: "Explicar esta opção")
                    VetoText(label, role: .secondary, id: "explain").frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        } else {
            if doing == nil || !session.record.sources.isEmpty { VetoText("De onde veio", role: .title) }
            ForEach(session.record.sources) { source in VetoQuote(source.text, origin: source.name) }
            if let last = session.offer.last {
                Button(action: session.goOn) {
                    let label = Text(verbatim: "Continuar “\(last)”")
                    VetoText(label, role: .item, id: "continue").frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
            if let copied = session.offer.copied {
                Button { session.read(.clipboard) } label: {
                    let label = Text(verbatim: "Usar “\(copied)”")
                    VetoText(label, role: .item, id: "clipboard").frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        }
    }

    var body: some View {
        let detail = session.showsHelp || session.showsTranscript || session.showsPlan || !session.board.drawing.isEmpty
        VetoSheet(.cheia, header: header, footer: footer, singleColumn: true) { layout in
            let size = CGSize(width: layout.header.width, height: layout.footer.maxY)
            let areas = BrainstormStage.places(options: 3, side: session.side, hasDrawing: !session.board.drawing.isEmpty,
                                               hasHelp: session.showsHelp, style: stage.preferences.style(global: metrics.text),
                                               on: CGRect(origin: .zero, size: size))
            VStack(spacing: 12) {
                VetoScroll("ideas") {
                    VStack(alignment: .leading, spacing: 12) {
                        if detail {
                            place
                        } else if problem != nil {
                            VetoText("[A sua ideia está guardada]", role: .phrase, id: "saved")
                            VetoText(session.record.title, role: .support, id: "idea")
                        } else if options.isEmpty {
                            if let doing { VetoBusy(doing, role: .phrase, id: "doing", speed: VetoSpeedLabel()) }
                            else { VetoText(session.answer.isEmpty ? "Por onde começamos?" : session.answer, role: .phrase, id: "begin") }
                            ForEach(Array(session.record.turns.enumerated()), id: \.offset) { i, turn in
                                VetoText(turn.find?.text ?? turn.text, role: .body, id: "turn.\(i)")
                            }
                            if doing != nil { ghosts(max(1, min(3, Int(layout.left.width / (320 * metrics.text))))) }
                        } else {
                            // What the options answer.
                            if session.notice.isEmpty, !session.answer.isEmpty { VetoText(session.answer, role: .phrase, id: "asks") }
                            let columns = max(1, min(3, options.count, Int(layout.left.width / (320 * metrics.text))))
                            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 16) {
                                ForEach(0..<((options.count + columns - 1) / columns), id: \.self) { row in
                                    GridRow {
                                        ForEach(0..<columns, id: \.self) { col in
                                            let index = row * columns + col
                                            if options.indices.contains(index) { option(options[index], index: index).vetoArrive(index) }
                                        }
                                    }
                                }
                            }
                        }
                        if !detail {
                            place
                        }
                    }
                }
                .id(detail)
                field(areas.bar.height)
            }
        } place: { _ in EmptyView() }
        .onChange(of: session.showsPlan) {
            if !session.showsPlan, editing != nil { draft = ""; editing = nil }
        }
        .onMoveCommand { direction in
            guard !focused, let current, let index = options.firstIndex(of: current) else { return }
            if direction == .down || direction == .right { selected = options[(index + 1) % options.count].id }
            if direction == .up || direction == .left { selected = options[(index + options.count - 1) % options.count].id }
        }
    }
}
