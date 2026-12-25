import MiniBoxCore
import SwiftUI

/// The prompt on the left, already good to use. What could change it on the right.
struct PromptSheet: View {
    let session: PromptSession
    var desk: PromptDesk?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @FocusState private var focus: Place?
    @State private var words = ""
    @State private var showsDraft = false
    /// ↩ in the field also reaches the main button. What was just typed must be read before anything is given.
    @State private var typed = ContinuousClock.now - .seconds(1)
    private var motion = VetoMotion()
    private enum Place { case prompt, field }

    init(session: PromptSession, desk: PromptDesk? = nil) { self.session = session; self.desk = desk }

    private var colors: VetoTrace.Palette { VetoTrace.palette(scheme) }
    /// With a large letter the footer has room for one button.
    private var isTight: Bool { metrics.text > 1.25 }
    private var isBusy: Bool { session.status == .writing || session.status == .looking }
    private var app: String { desk?.appName.isEmpty == false ? desk?.appName ?? "" : session.place.app.replacing(/\s*\([^)]*\)$/, with: "") }

    // MARK: Header and footer

    private var header: VetoContextHeader {
        let place = session.place
        return VetoContextHeader(session.isTalk ? "Brainstorm" : "Prompt", context: [(L("Vai para"), session.status == .looking ? L("Vendo onde você está") : place.name.isEmpty ? app.isEmpty ? L("Onde você colar") : app : place.name)]) { desk?.close() }
    }

    private var footer: VetoFooter {
        let menu = AnyView(brainMenu)
        var problem = ""
        if case .failed(let why) = session.status { problem = why }
        if !problem.isEmpty, session.isFirst {
            // What was said is still worth more in the message box than here.
            return VetoFooter(VetoAction(L("Tentar de novo"), perform: session.retry), secondary: session.isSpoken ? [VetoAction(L("Usar como está")) { desk?.deliverDraft() }] : [], menu: menu)
        }
        if session.isFirst, session.status == .looking || session.status == .waiting {
            let hasWords = !session.draft.isEmpty || !session.ear.words.isEmpty
            if hasWords, session.isSpoken || session.isListening {
                return VetoFooter(VetoAction(L("Já falei tudo  ↩")) { if !isJustTyped { session.saidAll() } }, menu: menu)
            }
            if !hasWords, session.left != nil {
                return VetoFooter(VetoAction(L("Continuar a anterior  ↩")) { if !isJustTyped { session.goBack() } }, menu: menu)
            }
        }
        guard !session.isFirst else {
            let count = session.draft.split(whereSeparator: \.isWhitespace).count
            return VetoFooter(nil, note: session.status == .writing && count > 120 ? L("Lendo as suas \(count) palavras") : session.status == .looking ? L("Lendo a conversa") : session.status == .writing ? session.isTalk ? L("Pensando no que você disse") : L("Escrevendo a prompt") : session.brain.isPrivate ? L("Nada é enviado") : L("Online: a conversa vai para \(session.brain.name)"), isBusy: isBusy, menu: menu)
        }
        let others = [problem.isEmpty ? VetoAction(L("Copiar")) { desk?.copy() } : VetoAction(L("Tentar de novo"), perform: session.retry),
                      session.past.isEmpty && !session.isTalk ? VetoAction([L("O que eu disse"), L("A prompt")], index: showsDraft ? 1 : 0) { showsDraft.toggle() } : VetoAction(L("Desfazer"), perform: session.undo)]
        let verb = desk?.isNew == true ? L("Colocar") : L("Trocar")
        // ⌘↩ works also while the cursor is in the text.
        return VetoFooter(VetoAction((app.isEmpty ? verb : verb + L(" no ") + app) + "  ⌘↩", perform: give), secondary: isTight ? [] : others,
                          note: isBusy ? session.isGivenWhenReady ? L("Troco ao terminar") : session.isTalk && !session.isDone ? L("Pensando na próxima") : L("Mudando") : session.notice, isBusy: isBusy, menu: menu)
    }

    private var brainMenu: some View {
        Menu {
            if isTight, !session.isFirst {
                Button { desk?.copy() } label: { Text(verbatim: L("Copiar")) }
                if session.past.isEmpty, !session.isTalk { Button { showsDraft.toggle() } label: { Text(verbatim: showsDraft ? L("A prompt") : L("O que eu disse")) } }
                else { Button(action: session.undo) { Text(verbatim: L("Desfazer")) } }
                if !session.isTalk { ForEach(PromptTouch.allCases, id: \.self) { touch in Button { session.press(touch) } label: { Text(verbatim: touch.name) } } }
            }
            if session.isTalk, let voice = session.voiceName {
                Button(action: session.toggleSpeaking) {
                    if session.speaks { Label(L("Falar as perguntas · \(voice)"), systemImage: "checkmark") } else { Text(verbatim: L("Falar as perguntas · \(voice)")) }
                }
            }
            let groups = session.brains.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            ForEach(groups, id: \.self) { group in
                Section(group) {
                    ForEach(session.brains.filter { $0.group == group }) { brain in
                        Button { session.choose(brain) } label: {
                            if brain.id == session.brain.id { Label(brain.name, systemImage: "checkmark") } else { Text(verbatim: brain.name) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isTight ? "ellipsis.circle" : session.brain.isPrivate ? "lock" : "cloud").vetoIcon(isTight ? 24 : 15)
                if !isTight { VetoText(session.brain.name, role: .secondary, id: "brain").lineLimit(1) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .miniBoxIconLabel(name: L("Escolher a IA. Agora: ") + session.brain.name + (session.brain.isPrivate ? L(". A conversa fica nos seus Macs.") : L(". A conversa sai deste Mac.")))
    }

    /// The AI did not answer the first time: what was said is shown, to try again.
    private var hasNothing: Bool { if case .failed = session.status { session.prompt.isEmpty } else { false } }

    // MARK: The prompt

    @ViewBuilder private var main: some View {
        if case .failed(let why) = session.status, session.prompt.isEmpty {
            VetoScroll("failed") {
                VStack(alignment: .leading, spacing: 16) {
                    VetoText(why, role: .phrase, id: "failed")
                    VetoText(L("O que você disse está guardado:"), role: .support, id: "kept")
                    VetoText(session.draft, role: .body, id: "draft").textSelection(.enabled)
                }
            }
        } else if showsDraft {
            VetoScroll("draft") {
                VStack(alignment: .leading, spacing: 12) {
                    VetoText(L("O que você disse"), role: .caption, id: "said").foregroundStyle(colors.quiet.color)
                    VetoText(Text(said), role: .body, id: "draft").textSelection(.enabled)
                }
            }
        } else if session.prompt.isEmpty {
            VetoScroll("start") { start }
        } else if session.isFirst {
            VetoScroll("prompt") { VetoText(session.prompt, role: .body, id: "prompt") }
        } else {
            editor
        }
    }

    /// The draft, with what was left out marked.
    private var said: AttributedString {
        var text = AttributedString(([session.draft] + session.changes.filter { change in !PromptTouch.allCases.contains { $0.request == change } }).joined(separator: "\n\n"))
        for passage in session.change.missing {
            guard let range = text.range(of: passage) else { continue }
            text[range].backgroundColor = colors.focus.color.opacity(0.22)
        }
        return text
    }

    /// The text of now. A list and the decisions are read, and the prompt can be changed by hand.
    @ViewBuilder private var editor: some View {
        if session.form == .prompt { promptEditor }
        else if session.output.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                VetoBusy(L("Fazendo a lista"), role: .secondary, id: "listing")
                VetoGhostLines(4)
            }.frame(maxHeight: .infinity, alignment: .top)
        } else {
            VetoScroll("output") { VetoText(session.output, role: .body, id: "output." + session.form.rawValue).textSelection(.enabled) }
        }
    }

    private var promptEditor: some View {
        TextEditor(text: Bindable(session).prompt).vetoReadingText().scrollContentBackground(.hidden).focused($focus, equals: .prompt)
            .padding(.leading, -5).accessibilityLabel(L("A prompt. Você pode mudar o texto."))
            .opacity(isBusy && !session.isTalk ? 0.72 : 1).animation(motion.animation, value: isBusy)
    }

    // MARK: The talk

    /// The end of what is being said: the words of now are always in sight.
    static func head(_ text: String, _ most: Int) -> String {
        guard text.count > most else { return text }
        let cut = text.prefix(most)
        return (cut.lastIndex(where: \.isWhitespace).map { cut[..<$0] } ?? cut) + "…"
    }
    static func tail(_ text: String, _ most: Int) -> String { text.count > most ? "…" + text.suffix(most).drop { !$0.isWhitespace } : text }

    /// One question, large and always in the same place. What was already answered is under it, in one line each, and can be opened again.
    @ViewBuilder private var talk: some View {
        let shown = session.shown, before = session.questions.filter { !$0.isOpen && $0.id != shown?.id }
        TalkDepth(session: session)
        VetoScroll("talk") {
            VStack(alignment: .leading, spacing: 18) {
                if let shown {
                    VStack(alignment: .leading, spacing: 6) {
                        let number = (session.questions.firstIndex(of: shown) ?? 0) + 1
                        HStack {
                            VetoText(L("Pergunta \(number) de \(isTight ? "" : L("até "))\(session.level.most)"), role: .caption, id: "talk.count").monospacedDigit().lineLimit(1).foregroundStyle(colors.quiet.color)
                            Spacer(minLength: 0)
                            if isTight { TalkStop(session: session) }
                        }
                        TalkQuestion(session: session, item: shown).id(shown.id)
                    }
                } else if session.isOver || session.isDone && !session.isFirst {
                    TalkEnd(session: session)
                } else if session.status == .writing {
                    VetoText(Self.tail(session.draft, 180), role: .support, id: "talk.said").foregroundStyle(colors.quiet.color)
                    VetoGhostLines(2)
                    VetoGhost(height: 58, order: 2, radius: VetoTrace.sheetRadius)
                    VetoGhost(height: 58, order: 3, radius: VetoTrace.sheetRadius)
                } else {
                    let said = [session.draft, session.ear.words].filter { !$0.isEmpty }.joined(separator: "\n")
                    if said.isEmpty { start } else { VetoText(Self.tail(said, 420), role: .draft, id: "said.live") }
                }
                if !before.isEmpty {
                    // The last one first: it is beside what is being read.
                    VStack(alignment: .leading, spacing: 0) { ForEach(before.reversed()) { answeredLine($0) } }
                }
            }
        }
    }

    private func answeredLine(_ item: PromptQuestion) -> some View {
        Button { session.reopen(item) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "checkmark").vetoIcon(14, weight: .semibold).foregroundStyle(colors.focus.color)
                VetoText(item.answer, role: .secondary, id: item.id + ".done").lineLimit(1)
                VetoText(item.text, role: .caption, id: item.id + ".asked").foregroundStyle(colors.quiet.color).lineLimit(1).layoutPriority(-1)
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(VetoPress()).help(L("Responder de novo"))
    }

    @ViewBuilder private var grown: some View {
        if session.prompt.isEmpty, session.status != .writing { side } else {
            VStack(alignment: .leading, spacing: 12) {
                VetoText(!session.isAtEnd ? L("A sua prompt até agora") : session.form == .prompt ? L("A sua prompt") : session.form == .decisions ? L("O que ficou decidido") : L("O que fazer"), role: .caption, id: "grown." + session.form.rawValue).foregroundStyle(colors.quiet.color)
                if session.prompt.isEmpty { VetoGhostLines(4, order: 2) }
                else if session.isFirst { VetoScroll("grown") { VetoText(session.prompt, role: .body, id: "prompt") } }
                else { editor }
                if case .failed(let why) = session.status { VetoText(why + L(" A prompt de antes continua aqui."), role: .secondary, id: "failed.change") }
            }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var start: some View {
        let said = [session.draft, session.ear.words].filter { !$0.isEmpty }.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 18) {
            if session.status == .writing {
                // The end of a long draft: what is being made stays in sight.
                VetoText(Self.tail(session.draft, 260), role: .body, id: "draft.waiting").foregroundStyle(colors.quiet.color)
                VetoGhostLines(4)
            } else if !said.isEmpty {
                VetoText(Self.tail(said, 600), role: .body, id: "said.live")
            } else if session.status == .looking, !session.isTalk, !session.isListening {
                VetoBusy(L("Lendo a conversa"), role: .title, id: "looking")
                VetoGhostLines(4)
            } else {
                TalkOpening(session: session)
            }
        }
    }

    /// The message is about something else. It is said before anything else, because sending it here would be the mistake.
    @ViewBuilder private var elsewhere: some View {
        if let other = session.other {
            VStack(alignment: .leading, spacing: 6) {
                VetoText(L("Parece ser de outra conversa"), role: .title, id: "other")
                VetoText(other.project + " · " + other.title, role: .body, id: "other.name").lineLimit(2)
                HStack(spacing: 20) {
                    Button { desk?.deliver(to: other) } label: { VetoText(L("Levar para lá"), role: .secondary, id: "other.go", weight: .semibold).frame(minHeight: 44) }
                        .foregroundStyle(colors.focus.color).help(L("Abre a outra conversa e deixa a prompt no campo. Nada é enviado."))
                    Button(action: session.stayHere) { VetoText(L("É desta mesmo"), role: .secondary, id: "other.stay").frame(minHeight: 44) }
                }.buttonStyle(VetoPress())
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading)
            .background(colors.focus.color.opacity(0.1), in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
            .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(colors.focus.color) }
        }
    }

    /// The large meter is on the screen, so the small one would say the same thing again.
    private var isOpening: Bool { session.draft.isEmpty && session.ear.words.isEmpty && session.isFirst }

    private var field: some View {
        let isListening = session.isListening
        return HStack(spacing: 12) {
            Button(action: session.toggleListening) {
                Image(systemName: isListening ? "stop.fill" : "mic.fill").resizable().scaledToFit().frame(width: 20, height: 20).frame(width: 44, height: 44)
                    .foregroundStyle(isListening ? VetoTrace.chrome.color : colors.onAction.color)
                    .background(isListening ? VetoTrace.mint.color : colors.action.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
            }.buttonStyle(.plain).miniBoxIconLabel(name: isListening ? L("Parar de ouvir (⌘D)") : L("Falar (⌘D)"))
            let heard = session.isTalk && session.questions.isEmpty ? "" : session.ear.words
            TextField(isListening ? heard.isEmpty ? L("Ouvindo") : Self.tail(heard, Int(42 / metrics.text)) : session.isTalk && session.open != nil ? isTight ? L("Responda") : L("Ou do seu jeito") : session.prompt.isEmpty ? L("Escreva aqui") : L("Mudar algo"), text: $words)
                .textFieldStyle(.plain).focused($focus, equals: .field).vetoFieldText()
                .onSubmit(submit)
            if isListening { if !isOpening { TalkLevel(ear: session.ear) } }
            else if !isTight, words.isEmpty { VetoText("⌘D", role: .caption, id: "field.key").foregroundStyle(colors.quiet.color).padding(.trailing, 8).accessibilityHidden(true) }
        }
        .padding(.horizontal, 10).frame(height: 62 * metrics.text)
        .background(colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
        .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(focus == .field ? colors.focus.color : colors.rule.color) }
    }

    private func submit() {
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        typed = .now
        session.say(words)
        words = ""
    }

    private var isJustTyped: Bool { ContinuousClock.now - typed <= .milliseconds(400) }

    private func give() {
        guard !isJustTyped else { return }
        // Something is written in the field and was not read yet.
        if !words.isEmpty { submit() }
        desk?.deliver()
    }

    // MARK: What changed

    /// What the person would look for by reading everything again: the words that were corrected, and what is missing.
    @ViewBuilder private var changed: some View {
        let change = session.change
        if change.before >= 12, session.status == .ready || session.status == .writing {
            VStack(alignment: .leading, spacing: 4) {
                VetoText(L("De \(change.before) para \(change.after) palavras"), role: .caption, id: "change.count").monospacedDigit().foregroundStyle(colors.quiet.color)
                ForEach(change.swaps.prefix(4), id: \.self) { swap in
                    Button { session.putBack(swap) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VetoText(swap.from, role: .secondary, id: "swap.from." + swap.from).strikethrough().foregroundStyle(colors.quiet.color)
                            VetoText(swap.to, role: .secondary, id: "swap.to." + swap.to, weight: .semibold)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.uturn.backward").vetoIcon(14, weight: .semibold).foregroundStyle(colors.quiet.color)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(VetoPress()).help(L("Pôr de volta “\(swap.from)”")).accessibilityLabel(L("Troquei \(swap.from) por \(swap.to). Pôr de volta."))
                }
                ForEach(change.missing.prefix(2), id: \.self) { passage in
                    VStack(alignment: .leading, spacing: 4) {
                        VetoText(L("Ficou de fora"), role: .caption, id: "missing.title." + passage, weight: .semibold).foregroundStyle(colors.focus.color)
                        VetoText("“" + Self.head(passage, 110) + "”", role: .secondary, id: "missing." + passage).fixedSize(horizontal: false, vertical: true)
                        Button { session.restore(passage) } label: {
                            VetoText(L("Pôr de volta"), role: .secondary, id: "missing.back." + passage, weight: .semibold).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(VetoPress()).foregroundStyle(colors.focus.color)
                    }.padding(.top, 8)
                }
            }.vetoArrive()
        }
    }

    /// What is asked for most, with one touch. Pressed again, it goes back.
    @ViewBuilder private var touches: some View {
        // With a large letter they are in the menu: the prompt itself needs the lines.
        if !session.isTalk, !session.isFirst, !showsDraft, !isTight {
            ViewThatFits(in: .horizontal) { row(hasKeys: true); row(hasKeys: false) }
        }
    }

    private func row(hasKeys: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(PromptTouch.allCases.enumerated()), id: \.element) { index, touch in
                let isOn = session.isOn(touch)
                Button { session.press(touch) } label: {
                    HStack(spacing: 6) {
                        VetoText(touch.name, role: .caption, id: "touch.\(touch.rawValue)", weight: .medium)
                        if hasKeys { VetoText("⌘\(index + 1)", role: .caption, id: "touch.key.\(index)").foregroundStyle(colors.quiet.color) }
                    }
                    .lineLimit(1).fixedSize().foregroundStyle(isOn ? colors.focus.color : colors.ink.color)
                    .padding(.horizontal, 11).frame(minHeight: 44)
                    .background(isOn ? colors.focus.color.opacity(0.14) : colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                    .overlay { RoundedRectangle(cornerRadius: VetoTrace.buttonRadius).strokeBorder(isOn ? colors.focus.color : colors.rule.color) }
                    .contentShape(Rectangle())
                }.buttonStyle(VetoPress()).help(L("\(touch.name) (⌘\(index + 1)). Aperte de novo para voltar.")).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    // MARK: The questions

    private func question(_ item: PromptQuestion, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VetoText(item.text, role: .item, id: item.id, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(item.answers.enumerated()), id: \.offset) { index, answer in
                let isOn = item.answer == answer
                Button { session.answer(item, answer) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: isOn ? "largecircle.fill.circle" : "circle").vetoIcon(16).foregroundStyle(isOn ? colors.focus.color : colors.quiet.color)
                        VStack(alignment: .leading, spacing: 2) {
                            VetoText(answer, role: .secondary, id: item.id + ".\(index)").fixedSize(horizontal: false, vertical: true)
                            if index == 0 {
                                VetoText(item.why.isEmpty ? L("Recomendo") : L("Recomendo. ") + item.why, role: .caption, id: item.id + ".why").foregroundStyle(colors.quiet.color).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        if isFirst { VetoText("\(index + 1)", role: .caption, id: item.id + ".key\(index)").foregroundStyle(colors.quiet.color) }
                    }.multilineTextAlignment(.leading).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(VetoPress()).accessibilityAddTraits(isOn ? .isSelected : [])
            }
            if item.isOpen {
                Button { session.skip(item) } label: {
                    HStack {
                        VetoText(L("Pular"), role: .caption, id: item.id + ".skip")
                        Spacer(minLength: 0)
                        if isFirst { VetoText("0", role: .caption, id: item.id + ".key.skip") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                    .buttonStyle(VetoPress()).foregroundStyle(colors.quiet.color)
            }
        }
    }

    @ViewBuilder private var side: some View {
        let shown = session.questions.filter { !$0.isSkipped }
        VetoScroll("questions") {
            VStack(alignment: .leading, spacing: 22) {
                changed
                if session.draft.count > PromptWriter.mostLetters, !session.isFirst { VetoText(L("O texto é muito longo. Li o começo e o fim."), role: .secondary, id: "draft.cut").foregroundStyle(colors.quiet.color) }
                if case .failed(let why) = session.status, !session.isFirst { VetoText(why + L(" A prompt de antes continua aqui."), role: .body, id: "failed.change") }
                if !shown.isEmpty {
                    VetoText(L("Já respondi por você. Mude se quiser."), role: .caption, id: "questions").foregroundStyle(colors.quiet.color)
                    ForEach(shown) { question($0, isFirst: $0.id == session.open?.id) }
                } else if session.status == .ready {
                    VetoText(L("Nada a perguntar"), role: .title, id: "none")
                    VetoText(L("A prompt está clara. É só trocar."), role: .body, id: "none.how").foregroundStyle(colors.quiet.color)
                } else if session.status == .writing {
                    VetoText(L("Vendo se falta algo"), role: .caption, id: "questions.wait").foregroundStyle(colors.quiet.color)
                    VetoGhostLines(3, order: 2)
                } else if session.status == .looking {
                    VetoText(L("Lendo a conversa"), role: .caption, id: "reading").foregroundStyle(colors.quiet.color)
                    VetoGhostLines(3, order: 2)
                } else if let last = session.place.messages.last(where: { $0.role != "user" && !$0.text.isEmpty }) {
                    VetoText(L("Já li esta conversa. Ela parou aqui:"), role: .caption, id: "read").foregroundStyle(colors.quiet.color)
                    VetoText(PromptPlace.plain(last.text), role: .body, id: "last")
                } else if session.status == .waiting {
                    VetoText(session.place.screen.isEmpty ? L("Não achei uma conversa nesta janela. A prompt começa do zero.") : L("Li o que está nesta janela."), role: .body, id: "read.none")
                }
                if case .failed(let problem) = session.ear.state, !session.isFirst || hasNothing {
                    VetoText(problem.message, role: .body, id: "ear")
                    if let settings = problem.settings {
                        Button { NSWorkspace.shared.open(settings) } label: { VetoText(L("Abrir os Ajustes do Sistema"), role: .secondary, id: "ear.settings").frame(minHeight: 44) }.buttonStyle(VetoPress())
                    }
                }
            }.padding(22)
        }
    }

    var body: some View {
        VetoSheet(.meia, header: header, footer: footer) { _ in
            VStack(alignment: .leading, spacing: 14) {
                elsewhere
                Group { if session.isTalk, !hasNothing { VStack(alignment: .leading, spacing: 14) { talk } } else { main } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                touches
                field
            }
        } place: { _ in if session.isTalk { grown } else { side } }
        .onChange(of: session.status) { old, new in
            if new == .waiting { focus = .field }
            if old == .looking { showsDraft = false }
        }
    }
}
