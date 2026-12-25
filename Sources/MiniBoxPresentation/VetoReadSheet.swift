import SwiftUI
import MiniBoxCore

enum VetoReadLayer { case proof, original, reply }

extension PresentationStageModel {
    var shortReading: Bool { preferences.form == .folha && status == .empty && source?.lines.count == 1 && deck.themes.isEmpty }
    var compactReading: Bool {
        readLayer != .original && readLayer != .reply && (shortReading || (preferences.form == .folha && (source == nil ? preferences.defaultStyle : readingStyle).depth == .short && status != .empty))
    }
    /// The suggestion is a line of its own only when nobody waits for an answer. Otherwise the button already is what to do.
    var readingCount: Int { deck.themes.count + (answer.action.isEmpty || !answer.to.isEmpty || !answer.replies.isEmpty ? 0 : 1) }
    var initialSummary: String { deck.summary }
    var revised: Bool { review?.conclusion.isEmpty == false && !showingFirst }
    var visibleDeck: PresentationDeck { revised ? review?.deck ?? deck : deck }
    var readingTitle: String { visibleDeck.headline }
    var readingSummary: String { visibleDeck.summary }
    var readingText: String { source?.originalText ?? "" }
    var readingOrigin: String {
        let online = isOnline ? L(" · Online, com o Claude") : ""
        guard let source else { return (status == .capturing ? L("Capturando…") : L("Sem texto")) + online }
        return source.name + (source.clipboardStart != nil ? L(" + texto copiado") : "") + online
    }
    var readingBusy: Bool { status == .capturing || status == .thinking }
    /// Nothing on the page can be used yet.
    /// The small page still offers to tell when it ends, as long as there is no reply to use.
    var isWaiting: Bool { readingBusy && !isGrowing && (!isCoreWhole || compactReading && !showsReply) }
    /// The text is already here, so the reading can go on with the page out of the way.
    var canStepAside: Bool { status == .thinking && source != nil && onStepAside != nil }
    var waitTitle: String { canStepAside ? L("Avisar quando terminar") : L("Parar") }

    /// What is going on, in the order it happens. A step is done only when its result is here.
    var waiting: (title: String, steps: [String], current: Int) {
        let words = readingText.split(whereSeparator: \.isWhitespace).count
        let seen = words == 0 ? L("1 imagem") : "\(words) " + (words == 1 ? L("palavra") : L("palavras"))
        let part = partStatus.trimmingCharacters(in: CharacterSet(charactersIn: "… "))
        let reading = !part.isEmpty ? part : isOnline ? L("Lendo com o Claude") : L("Lendo")
        return (asksForBrowser ? L("Permita ao Veto ler o seu navegador") : !fetching.isEmpty ? L("Abrindo ") + fetching : source == nil ? L("Buscando o texto") : L("Separando o que importa"),
                [source == nil ? L("Buscando") : seen, reading, compactReading ? L("Montando o resumo") : L("Montando a lista")], source == nil ? 0 : 1)
    }
    var readingError: String? {
        if case .local(let reason) = status { return reason }
        return status == .empty && !shortReading ? emptyReason : nil
    }
    var readingSubject: String {
        let words = readingText.split(whereSeparator: \.isWhitespace).count
        return readingOrigin + " · \(words) " + (words == 1 ? L("palavra") : L("palavras"))
    }

    func readingLine(_ index: Int) -> (title: String, support: String, suggested: Bool) {
        if deck.themes.indices.contains(index) {
            let theme = deck.themes[index]
            return (theme.title, theme.line, false)
        }
        return (answer.action, L("Sugestão do Veto"), true)
    }

    var currentTopic: PresentationTheme? {
        guard let readSelection, deck.themes.indices.contains(readSelection) else { return nil }
        return deck.themes[readSelection]
    }

    var currentPoint: PresentationItem? {
        guard let readingPoint, let currentTopic, currentTopic.items.indices.contains(readingPoint) else { return nil }
        return currentTopic.items[readingPoint]
    }

    var pointSourceLine: Int? {
        guard let source, let line = currentPoint?.line, line > 0, line <= source.lines.count else { return nil }
        return line
    }

    var readingQuote: String {
        guard let source, let theme = currentTopic else { return "" }
        if let line = pointSourceLine { return source.excerpt([line]) }
        return source.excerpt(theme.lines.isEmpty ? source.evidence(for: theme) : theme.lines)
    }

    var readingBack: String {
        return currentPoint != nil ? L("Voltar ao tema") : isOnlySubject || hasCore && !showsDetails ? L("Resumo") : L("Todos os temas")
    }

    func markReading(_ index: Int) {
        guard (0..<readingCount).contains(index) else { return }
        keyboardTopic = nil
        readSelection = readSelection == index && readLayer == .proof ? nil : index
        readLayer = .proof
    }

    func leaveReading() {
        if readLayer == .reply { keepDecisions(); isTypingDecision = false }
        if readLayer != .proof { readLayer = .proof }
        else if asking.isOpen { asking.close() }
        else if showsDetails, readSelection == nil, hasCore, readTrail.last?.style?.depth != .short { showsDetails = false; keyboardTopic = nil }
        else if readingPoint != nil { readingPoint = nil }
        else if isOnlySubject { readSelection = nil; showsDetails = false; keyboardTopic = nil }
        else if let readSelection { self.readSelection = nil; keyboardTopic = hasCore && !showsDetails ? nil : readSelection }
        else { goBackReading() }
    }

    func readingAction() {
        if readLayer == .reply { finishDecisions(); return }
        if readLayer == .original { leaveReading(); return }
        if readSelection != nil { act(); return }
        if compactReading && !shortReading && !readingBusy && readingError == nil && !showsReply { openLonger(); return }
        if shortReading { leaveReading(); return }
        if isWaiting { if canStepAside { onStepAside?() } else { leaveReading() }; return }
        if let thing { onClose(); onOpen(thing.urls); return }
        if status == .empty { if lacksAccess { openAccess() } else { onSource(.screen) }; return }
        if readingError != nil { retry(); return }
        act()
    }

    /// What helps with this text: answer who wrote it, take the text out of a picture, or ask about it.
    var actionTitle: String {
        if showsReply, readyReply != nil { return target.map { L("Colocar no ") + $0 } ?? L("Copiar resposta") }
        if reply != nil { return answer.toWhom.map { L("Responder ") + $0 } ?? L("Responder") }
        return source?.image != nil ? L("Copiar como texto") : askTitle
    }
    var askTitle: String { currentTopic == nil ? L("Perguntar sobre isto") : L("Perguntar sobre este tema") }

    /// The whole text goes along. The name says which subject the question is about.
    func askReading() {
        guard var source else { return }
        if let currentTopic { source.name = currentTopic.title + " · " + source.name }
        onAskReading(source)
    }

    private func act() {
        guard let source else { return }
        if let reply {
            // On the first page the words are in view, so one press takes them. Elsewhere they are shown first.
            if showsReply, readyReply != nil { finishDecisions() }
            else if needsDecision { openDecisions() }
            else if let onReplyReading { onReplyReading(reply.text, source) } else { take(reply.text, L("Resposta copiada", use: "reply")) }
        } else if source.image != nil {
            take(readingText.isEmpty ? deck.themes.map(\.line).joined(separator: "\n") : readingText, L("Texto copiado"))
        } else { openAsking() }
    }

    func takeReadingKey(_ event: NSEvent) -> Bool {
        guard preferences.form == .folha else { return false }
        if readLayer == .reply, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) { return takeDecisionKey(event) }
        if readLayer != .reply, let taken = takeAskingKey(event) { return taken }
        let held = event.modifierFlags.intersection([.command, .option, .control])
        if held == .command, event.charactersIgnoringModifiers == "c" {
            if readLayer == .reply {
                if let text = event.window?.firstResponder as? NSTextView, text.selectedRange().length > 0 { return false }
                if let draft = replyDraft { take(draft.text, L("Resposta copiada", use: "reply")) }
                return true
            }
            if isAtCore, status == .ready { take(coreText, L("Resumo copiado")); return true }
            let summary = compactReading && !shortReading && readLayer != .original && status == .ready
            if readLayer == .proof, let item = currentPoint { take(item.copied, L("Trecho copiado")) }
            else if summary { take(hasCore ? coreText : readingSummary, L("Resumo copiado")) } else { take(readingText, L("Original copiado")) }
            return true
        }
        guard held.isEmpty else { return false }
        switch event.keyCode {
        case 53, 123: leaveReading()
        case 36, 76:
            guard !usesFocus else { return false }
            readingAction()
        case 124 where isAtCore: openDetails()
        case 125, 126:
            // The first page has nothing to choose from. Down goes on to the rest.
            if isAtCore { if event.keyCode == 125 { openDetails() }; return true }
            return moveReading(event.keyCode == 125)
        case 124:
            if compactReading && status == .ready { openLonger() }
            else if openProofLine() { return true }
            else if source != nil { readLayer = .original }
        default:
            if showsReply, let digit = Int(event.charactersIgnoringModifiers ?? ""), replyPicks.indices.contains(digit - 1) { pickReply(digit - 1); return true }
            guard readLayer != .original, !compactReading, !isAtCore, let digit = Int(event.charactersIgnoringModifiers ?? ""), digit > 0 else { return false }
            markReading(digit - 1)
            keyboardTopic = readSelection
        }
        return true
    }

    private func moveReading(_ down: Bool) -> Bool {
        if compactReading || readLayer == .original { return false }
        let step = down ? 1 : -1
        if let point = readingPoint, let topic = currentTopic, !topic.items.isEmpty {
            readingPoint = (point + step + topic.items.count) % topic.items.count
            return true
        }
        guard readingCount > 0, !moveProof(by: step) else { return true }
        let index = ((readSelection ?? (down ? -1 : 0)) + step + readingCount) % readingCount
        if index != readSelection { markReading(index); keyboardTopic = index }
        return true
    }
}

struct VetoReadSheet: View {
    let model: PresentationStageModel
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vetoWait) private var wait
    private var header: VetoContextHeader {
        // Keep the origin in place while the analysis discovers a possible deadline.
        let deadline = model.answer.deadline ?? ""
        let fields = [(L("Origem"), model.readingOrigin), (deadline.isEmpty ? " " : L("Prazo"), deadline)]
        return VetoContextHeader(model.source?.clipboardStart == nil ? L("Ler") : L("Tela + cópia"),
                                 context: fields, back: model.asking.isOpen || model.readSelection != nil || model.showsDetails && model.hasCore || !model.readTrail.isEmpty,
                                 close: model.leaveReading)
    }

    private var styleMenu: AnyView {
        let style = model.source == nil ? model.preferences.defaultStyle : model.readingStyle
        let selection = Binding(get: { style }, set: { next in
            model.changeDepth(next)
        })
        return AnyView(Menu {
            Picker(L("Estilo desta leitura"), selection: selection) {
                ForEach(model.preferences.readingStyles) { Text(verbatim: $0.name).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3").imageScale(.large)
                ViewThatFits(in: .horizontal) {
                    VetoText(style.name, role: .secondary, id: "style").fixedSize()
                    VetoText(L("Estilo"), role: .secondary, id: "style.short")
                }
            }.foregroundStyle(VetoTrace.palette(scheme).focus.color).frame(minHeight: 44)
        }.miniBoxDrawnMenu().disabled(model.source == nil)
            .miniBoxIconLabel(name: L("Trocar estilo de leitura")).accessibilityValue(style.name))
    }

    private var footer: VetoFooter {
        if model.asking.isOpen { return model.askingFooter() }
        if model.readSelection != nil {
            // The way back is at the top and in Esc. Here is what to do with the subject.
            var secondary = model.reply == nil ? [] : [VetoAction(model.askTitle) { model.openAsking() }]
            if !model.readingQuote.isEmpty { secondary.append(VetoAction(L("Copiar trecho original")) { model.take(model.readingQuote, L("Trecho copiado")) }) }
            return VetoFooter(VetoAction(model.actionTitle, perform: model.readingAction), secondary: secondary, note: model.decisionNote)
        }
        let title: String
        var note = ""
        var secondary: [VetoAction] = []
        if model.isWaiting {
            title = model.waitTitle
            if model.canStepAside { secondary = [VetoAction(L("Parar"), perform: model.leaveReading)] }
            // The page itself says it until the first words arrive.
            note = model.readingTitle.isEmpty ? "" : !model.partStatus.isEmpty ? model.partStatus : model.isAtCore ? L("Preparando os detalhes") : L("Montando a lista")
            if model.isAtCore && model.hasCore { secondary.append(VetoAction(L("Ver mais"), perform: model.openDetails)) }
        } else if model.status == .empty {
            title = model.lacksAccess ? L("Abrir a permissão") : L("Ler esta janela")
            secondary = [VetoAction(L("O que copiei")) { model.onSource(.clipboard) }]
        } else if model.readingError != nil {
            title = L("Tentar de novo")
            // The headline and the lines that arrived stay where they are. Only this place says what went wrong.
            // Its first sentence: the buttons beside it already are the way out, and two lines have to be enough.
            if model.hasPartialReading, let reason = model.readingError { note = reason.split(separator: ". ").first.map { $0.hasSuffix(".") ? String($0) : $0 + "." } ?? reason }
            // The list has "Original" at its top. The first page has no other way to it.
            secondary = [model.otherReader] + (model.isAtCore ? [VetoAction(L("Original")) { model.readLayer = .original }] : [])
        } else {
            title = model.actionTitle
            // The card above already counts the choices.
            note = model.isGrowing ? L("Buscando mais detalhes") : model.isAtCore && !model.detailsNote.isEmpty ? model.detailsNote : model.showsReply ? "" : model.isWriting && model.reply == nil ? L("Vendo se pede resposta") : model.decisionNote.isEmpty ? L("Digite para perguntar") : model.decisionNote
            let ask = VetoAction(L("Perguntar")) { model.openAsking() }
            let think = VetoAction(L("Pensar em opções")) { if let source = model.source { model.onThinkReading(source) } }
            if model.isAtCore {
                secondary = [VetoAction(L("Ver mais"), perform: model.openDetails)] + (model.reply != nil || model.source?.image != nil ? [ask] : [])
            } else if model.reply != nil {
                secondary = [think, ask]
            } else if model.source?.image != nil {
                secondary = [think]
            } else {
                secondary = [VetoAction(L("Copiar as linhas")) { model.take(model.deck.themes.map { [$0.title, $0.line, $0.terms].filter { !$0.isEmpty }.joined(separator: " · ") }.joined(separator: "\n"), L("Linhas copiadas")) }]
            }
        }
        return VetoFooter(VetoAction(title, perform: model.readingAction), secondary: secondary, note: note, isBusy: model.isWaiting || model.isGrowing, menu: styleMenu)
    }

    private func navigation(_ area: CGSize) -> some View {
        // The window has a place for both texts, and the text is long enough to be compared.
        let canCompare = VetoProof.helps(model.source) && VetoProofPlan.fits(area, text: metrics.text)
        let palette = VetoTrace.palette(scheme)
        return HStack(spacing: 18) {
            if model.hasCore {
                Button(action: model.leaveReading) { Label(L("Resumo"), systemImage: "chevron.left").vetoControlText().frame(minHeight: 44) }
                    .buttonStyle(VetoPress()).foregroundStyle(palette.focus.color).miniBoxIconLabel(name: L("Voltar ao resumo"), shortcut: "esc")
            }
            Spacer(minLength: 0)
            if canCompare {
                let label = model.wantsOriginalBeside ? L("Só a lista") : L("Comparar com o original")
                Button { model.wantsOriginalBeside.toggle() } label: {
                    VetoText(label, role: .secondary, id: "beside").frame(minHeight: 44)
                }.buttonStyle(VetoPress()).foregroundStyle(palette.ink.color).miniBoxIconLabel(name: label)
            }
            Button { model.readLayer = .original } label: {
                VetoText(L("Original"), role: .secondary, id: "open.original").frame(minHeight: 44)
            }.buttonStyle(VetoPress()).foregroundStyle(palette.focus.color)
                .miniBoxIconLabel(name: L("Abrir original"), shortcut: "→")
        }
    }

    private func markdown(proxy: ScrollViewProxy? = nil) -> some View {
        let palette = VetoTrace.palette(scheme)
        return MiniBoxMarkdownView(markdown: model.readingText, accent: palette.focus.color, scrollProxy: proxy,
                                   ink: palette.ink.color, muted: palette.quiet.color)
            .environment(\.miniboxScale, metrics.scaledText(by: 1.5))
    }

    private var document: some View {
        let back = VetoAction(L("Voltar"), perform: model.leaveReading)
        let copy = VetoAction(L("Copiar original")) { model.take(model.readingText, L("Original copiado")) }
        let title = VetoContextHeader(L("Original"), context: [(L("Origem"), model.readingSubject)],
                                      back: true, close: model.leaveReading)
        return VetoSheet(.cheia, header: title, footer: VetoFooter(back, secondary: [copy]), singleColumn: true) { _ in
            ScrollViewReader { proxy in
                VetoScroll("document") {
                    VStack(alignment: .leading, spacing: 24) {
                        if let image = model.picture { Image(nsImage: image).resizable().scaledToFit() }
                        markdown(proxy: proxy)
                    }
                    .frame(maxWidth: 860 * metrics.text, alignment: .leading)
                    .frame(maxWidth: .infinity).padding(.bottom, 32)
                }
            }
        } place: { _ in EmptyView() }
        .environment(\.vetoViewport, "document")
    }

    var body: some View {
        sheet.environment(\.vetoWait, still ? .still : wait)
            .overlay(alignment: .bottom) { VetoCopiedNote(text: model.copiedNote).padding(.bottom, 96 * metrics.text) }
    }

    private var still: Bool { model.preferences.motion == .still && wait == .live }

    @ViewBuilder private var sheet: some View {
        if model.readLayer == .original {
            document
        } else if model.readLayer == .reply {
            VetoDecideView(model: model)
        } else if let thing = model.thing {
            VetoThingSheet(model: model, thing: thing)
        } else if model.shortReading {
            VetoSheet(.pequena, header: VetoContextHeader(L("Ler"), context: [(L("Quem manda"), model.sourceName ?? ""), (L("Leitura"), L("Sem análise"))], close: model.leaveReading),
                      footer: VetoFooter(VetoAction(L("Fechar"), perform: model.leaveReading), secondary: [VetoAction(L("Original")) { model.readLayer = .original }, VetoAction(L("Ouvir"), perform: model.hearReading)], menu: styleMenu)) { _ in
                VetoScroll("short") {
                    VStack(alignment: .leading, spacing: 16) {
                        VetoText(L("Texto original"), role: .title)
                        VetoText(model.readingText, role: .support)
                        VetoText(L("Não consegui interpretar este trecho."), role: .body)
                    }
                }
            } place: { _ in EmptyView() }
        } else if model.compactReading {
            let title = model.showsReply ? model.actionTitle : model.readingBusy ? model.waitTitle : model.readingError == nil ? L("Ver mais") : L("Tentar de novo")
            let original = VetoAction(L("Original")) { model.readLayer = .original }
            let copy = VetoAction(L("Copiar")) { model.take(model.hasCore ? model.coreText : model.readingSummary, L("Resumo copiado")) }
            let ask = VetoAction(L("Perguntar")) { model.openAsking() }
            let more = VetoAction(L("Ver mais"), perform: model.openLonger)
            let stop = VetoAction(L("Parar"), perform: model.leaveReading)
            let actions = model.source == nil ? [] : model.status == .ready ? model.showsReply ? [more, ask] : [original, copy, ask]
                : model.readingError != nil ? [model.otherReader, original] : model.canStepAside && !model.showsReply ? [stop, original] : [original]
            VetoSheet(.pequena, header: VetoContextHeader(L("Resumo"), context: [(L("Origem"), model.readingOrigin)],
                                                         back: model.asking.isOpen || !model.readTrail.isEmpty, close: model.leaveReading),
                      footer: model.asking.isOpen ? model.askingFooter(isSmall: true) : VetoFooter(VetoAction(title, perform: model.readingAction), secondary: actions, menu: styleMenu)) { area in
                VetoScroll("summary") {
                    if let error = model.readingError {
                        VetoTrouble(model: model, reason: error)
                    } else if model.readingTitle.isEmpty {
                        VStack(alignment: .leading, spacing: 24) {
                            waiting(.title, area.left.size)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            if model.hasCore { VetoCoreView(model: model, isSmall: true) } else { VetoReadingMap(deck: model.visibleDeck) }
                            reviewNote
                        }
                    }
                }.overlay(alignment: .bottom) { VetoAskingPanel(model: model, area: area.left.size, isWhole: true) }
            } place: { _ in EmptyView() }
        } else {
            VetoSheet(.cheia, header: header, footer: footer, singleColumn: true) { area in
                VStack(alignment: .leading, spacing: 18) {
                    if model.readSelection != nil {
                        HStack {
                            Button(action: model.leaveReading) {
                                Label(model.readingBack, systemImage: "chevron.left").vetoControlText()
                            }.buttonStyle(VetoPress()).miniBoxIconLabel(name: model.readingBack)
                            Spacer()
                            Button(L("Original completo")) { model.readLayer = .original }
                                .buttonStyle(VetoPress()).vetoControlText()
                        }.foregroundStyle(VetoTrace.palette(scheme).focus.color).frame(minHeight: 44)
                    } else if !model.isAtCore {
                        // Its place is kept while the text is on its way, so nothing below moves when it comes.
                        navigation(area.left.size).frame(maxWidth: VetoProofPlan(area.left.size, text: metrics.text, for: model).list)
                            .opacity(model.source == nil ? 0 : 1).disabled(model.source == nil).accessibilityHidden(model.source == nil)
                    }
                    ScrollViewReader { proxy in
                        VetoScroll(model.readingPage) {
                            VStack(alignment: .leading, spacing: 22) {
                                if model.isAtCore, !model.readingTitle.isEmpty {
                                    VetoCoreView(model: model)
                                } else if model.readSelection == nil {
                                    if let error = model.readingError, !model.hasPartialReading {
                                        VetoTrouble(model: model, reason: error)
                                    } else if !model.readingTitle.isEmpty {
                                        opening.vetoArrive(isNew: model.enteredRows == 0)
                                    } else if model.readingBusy { waiting(.phrase, area.left.size) }
                                }
                                if !model.isAtCore { VetoReadingTopics(model: model) }
                                if model.readSelection == nil && !model.readingBusy { reviewNote }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 24 + VetoAskingPanel.covered(model, VetoProofPlan(area.left.size, text: metrics.text, for: model).reading(area.left.size, text: metrics.text), metrics))
                        }
                        .id(model.readingPage)
                        .onAppear { if let index = model.keyboardTopic, model.readSelection == nil { proxy.scrollTo(index) } }
                        .onChange(of: model.proofFocus.cursor) { _, index in if let index { proxy.scrollTo(index) } }
                    }
                }
                // The questions take the place of the list only, so the original can show what proves the answer.
                .overlay(alignment: .bottomLeading) {
                    let place = VetoProofPlan(area.left.size, text: metrics.text, for: model).reading(area.left.size, text: metrics.text)
                    VetoAskingPanel(model: model, area: place).frame(maxWidth: place.width)
                }
                .modifier(VetoProofBeside(model: model, size: area.left.size))
            } place: { _ in EmptyView() }
        }
    }

    /// One short statement to read at a glance. Whatever a model adds after it becomes supporting text.
    private var opening: some View {
        let parts = PresentationDeck.opening(model.readingTitle)
        return VStack(alignment: .leading, spacing: 10) {
            VetoText(parts.lead, role: parts.lead.count <= 90 ? .phrase : .title, id: "reading.headline")
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if !parts.rest.isEmpty {
                VetoText(parts.rest, role: .item, id: "reading.rest").foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 860 * metrics.text, alignment: .leading)
            }
        }
    }

    private func waiting(_ role: VetoTextRole, _ layout: CGSize?) -> some View {
        let now = model.waiting
        return VStack(alignment: .leading, spacing: 20) {
            VetoBusy(now.title, role: role, id: "reading.wait", speed: VetoSpeedLabel())
            // The small sheet has room for the text itself, which says more than the steps.
            if role == .phrase { VetoWaitSteps(now.steps, current: now.current) }
            if let area = layout {
                let beside = VetoProofPlan(area, text: metrics.text, for: model).beside != nil
                let width = min(area.width - 2, (beside ? 1480 : 1080) * metrics.text), full = role == .phrase
                VetoReadingScene(model: model, size: CGSize(width: width, height: full ? max(330 * metrics.text, area.height - 262 * metrics.text) : max(200 * metrics.text, area.height - 80 * metrics.text)),
                                 showsFacts: full)
                    // The light starts at the top when the text arrives.
                    .id(model.source == nil).padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var reviewNote: some View {
        if !model.reviewStatus.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VetoText(model.showingFirst ? L("Primeira leitura") : model.reviewStatus, role: .caption)
                    if model.review?.conclusion.isEmpty == false {
                        let label = model.showingFirst ? L("Ver revisão") : L("Ver primeira leitura")
                        Button { model.showingFirst.toggle() } label: {
                            VetoText(label, role: .secondary)
                        }.buttonStyle(VetoPress()).foregroundStyle(VetoTrace.palette(scheme).focus.color)
                            .miniBoxIconLabel(name: label)
                    }
                }
                if let review = model.review, !model.showingFirst {
                    ForEach(review.sources) { item in
                        Button { MiniBoxKnowledge.shared.open(item.id) } label: {
                            VetoText("\(MiniBoxKnowledge.shared.name(of: item.source)) · \(item.title)", role: .secondary, id: item.id)
                        }.buttonStyle(VetoPress()).foregroundStyle(VetoTrace.palette(scheme).focus.color)
                            .miniBoxIconLabel(name: L("Abrir ") + item.title)
                    }
                    if !review.query.isEmpty && review.sources.isEmpty {
                        VetoText(L("Sem confirmação adicional no MiniBox"), role: .caption)
                    }
                }
            }
        }
    }

}

/// It appears over the page and moves nothing. The words say what is on the clipboard now.
private struct VetoCopiedNote: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    private var motion = VetoMotion()

    init(text: String) { self.text = text }

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        ZStack {
            if !text.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark").vetoIcon(17, weight: .bold).accessibilityHidden(true)
                    VetoText(text, role: .primary, id: "copied")
                }
                .foregroundStyle(palette.background.color).padding(.horizontal, 22).padding(.vertical, 12)
                .background(palette.ink.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                .transition(.opacity)
            }
        }
        .animation(motion.animation, value: text).allowsHitTesting(false)
        .onChange(of: text) { if !text.isEmpty { AccessibilityNotification.Announcement(text).post() } }
    }
}

/// What was copied, by its name, and the one thing to do with it.
struct VetoThingSheet: View {
    let model: PresentationStageModel
    let thing: CopiedThing
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let action = thing.action.isEmpty ? VetoAction(L("Fechar"), perform: model.leaveReading) : VetoAction(thing.action, perform: model.readingAction)
        VetoSheet(.pequena, header: VetoContextHeader(L("O que você copiou"), close: model.leaveReading), footer: VetoFooter(action, secondary: [])) { _ in
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: symbol).vetoIcon(34).foregroundStyle(VetoTrace.palette(scheme).focus.color).accessibilityHidden(true)
                VetoText(thing.title, role: .phrase, id: "thing.title").fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                VetoText(thing.line, role: .body, id: "thing.line").foregroundStyle(VetoTrace.palette(scheme).quiet.color).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } place: { _ in EmptyView() }
    }

    private var symbol: String {
        switch thing.kind {
        case .link, .links: "link"
        case .secret: "lock"
        case .email: "envelope"
        case .phone: "phone"
        case .file: "doc"
        }
    }
}
