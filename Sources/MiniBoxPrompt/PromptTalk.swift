import MiniBoxCore
import SwiftUI

/// The question of now, with its answers. The first one is the recommendation, and says why.
struct TalkQuestion: View {
    let session: PromptSession
    let item: PromptQuestion
    @Environment(\.colorScheme) private var scheme
    private var motion = VetoMotion()

    init(session: PromptSession, item: PromptQuestion) { self.session = session; self.item = item }

    var body: some View {
        let colors = VetoTrace.palette(scheme), isFree = item.chosen.map { !item.answers.contains($0) } ?? false
        VStack(alignment: .leading, spacing: 12) {
            VetoText(item.text, role: .draft, id: item.id, weight: .semibold).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4).vetoArrive()
            ForEach(Array(item.answers.enumerated()), id: \.offset) { index, answer in
                let isOn = item.chosen == answer
                Button { session.answer(item, answer) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        VetoText("\(index + 1)", role: .item, id: item.id + ".key\(index)", weight: .semibold).monospacedDigit().foregroundStyle(isOn ? colors.focus.color : colors.quiet.color)
                        VStack(alignment: .leading, spacing: 4) {
                            VetoText(answer, role: .item, id: item.id + ".\(index)", weight: index == 0 ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                            if index == 0 { VetoText(item.why.isEmpty ? L("Recomendo") : L("Recomendo. ") + item.why, role: .caption, id: item.id + ".why").foregroundStyle(colors.quiet.color).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark").vetoIcon(18, weight: .semibold).foregroundStyle(colors.focus.color).opacity(isOn ? 1 : 0)
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                    .background(isOn ? colors.focus.color.opacity(0.12) : colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
                    .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(isOn ? colors.focus.color : colors.rule.color) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(VetoPress()).accessibilityAddTraits(isOn ? .isSelected : [])
                .opacity(item.isOpen || isOn ? 1 : 0.45).vetoArrive(index + 1)
            }
            // Said in other words: what was heard is shown, in the place of "Pular".
            ZStack(alignment: .leading) {
                Button { session.skip(item) } label: {
                    HStack(spacing: 14) {
                        VetoText("0", role: .item, id: item.id + ".key.skip", weight: .semibold).monospacedDigit()
                        VetoText(L("Pular e ficar com a 1"), role: .secondary, id: item.id + ".skip")
                    }.padding(.horizontal, 18).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(VetoPress()).foregroundStyle(colors.quiet.color).opacity(item.isOpen ? 1 : 0).disabled(!item.isOpen)
                if isFree { VetoText("“" + PromptSheet.tail(item.answer, 90) + "”", role: .secondary, id: item.id + ".free").foregroundStyle(colors.focus.color).padding(.horizontal, 18).lineLimit(2) }
            }.vetoArrive(item.answers.count + 1)
        }.animation(motion.animation, value: item.chosen)
    }
}

/// A few choices in one line, of which one is on.
private struct TalkChoice<Value: Hashable>: View {
    let items: [(value: Value, name: String, help: String)]
    let chosen: Value
    let id: String
    let choose: (Value) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var motion = VetoMotion()

    init(_ items: [(value: Value, name: String, help: String)], chosen: Value, id: String, choose: @escaping (Value) -> Void) {
        self.items = items; self.chosen = chosen; self.id = id; self.choose = choose
    }

    var body: some View {
        let colors = VetoTrace.palette(scheme)
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.value) { index, item in
                let isOn = item.value == chosen
                Button { choose(item.value) } label: {
                    VetoText(item.name, role: .secondary, id: "\(id).\(index)", weight: .medium).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(isOn ? colors.focus.color : colors.quiet.color)
                        .padding(.horizontal, metrics.text > 1.25 ? 9 : 10).frame(minHeight: 40)
                        .background(isOn ? colors.focus.color.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                        .contentShape(Rectangle())
                }
                .buttonStyle(VetoPress()).help("\(item.help) (⌘\(index + 1))").accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2).background(colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius + 2))
        .animation(motion.animation, value: chosen)
    }
}

/// The line above the talk. While it goes on: how far it goes, and the way out. At the end: what the person takes from it.
struct TalkDepth: View {
    let session: PromptSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        HStack(spacing: 12) {
            if session.isAtEnd {
                TalkChoice(PromptForm.allCases.map { ($0, $0.name, $0.help) }, chosen: session.form, id: "form") { session.show($0) }
                Spacer(minLength: 0)
            } else {
                TalkChoice(PromptLevel.allCases.map { ($0, $0.name, $0.help) }, chosen: session.level, id: "level") { session.go(to: $0) }.layoutPriority(1)
                Spacer(minLength: 0)
                // With a large letter it is beside the number of the question.
                if metrics.text <= 1.25, TalkStop.isUseful(session) { TalkStop(session: session) }
                else if session.questions.isEmpty, metrics.text <= 1.25 {
                    // The names come first. In a narrow window the number is in their help.
                    ViewThatFits(in: .horizontal) {
                        VetoText(L("Até \(session.level.most) perguntas"), role: .caption, id: "level.most").foregroundStyle(VetoTrace.palette(scheme).quiet.color).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
        }.frame(minHeight: 44)
    }
}

/// The first seconds. The person speaks before reading anything, so the one thing to show is that it hears.
struct TalkOpening: View {
    let session: PromptSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    private var face: (title: String, how: String) {
        if case .failed(let problem) = session.ear.state { return (problem.message, L("Você pode escrever aqui embaixo.")) }
        if session.isMicrophoneTaken { return (L("Outro app está usando o microfone"), L("Escreva aqui embaixo, ou aperte ⌘D para falar mesmo assim.")) }
        switch session.ear.state {
        case .starting: return (L("Ligando o microfone"), L("Já pode pensar no que vai dizer."))
        case .listening:
            return session.hearsNothing ? (L("Ainda não ouvi nada"), L("Veja se o microfone está ligado, ou escreva aqui embaixo.")) : (L("Pode falar"), L("Do seu jeito: solto, com erro e misturado. Eu arrumo."))
        default: return (L("Fale ou escreva do seu jeito"), L("Pode ser solto, com erro e misturado. Eu arrumo. ⌘D liga o microfone."))
        }
    }

    var body: some View {
        let colors = VetoTrace.palette(scheme), face = face
        VStack(alignment: .leading, spacing: metrics.text > 1.25 ? 8 : 14) {
            if session.isListening { TalkLevel(ear: session.ear, isLarge: true).padding(.bottom, metrics.text > 1.25 ? 0 : 4) }
            VetoText(face.title, role: .phrase, id: "begin." + face.title).fixedSize(horizontal: false, vertical: true)
            // With a large letter, the work that waits needs the room more than the advice.
            if metrics.text <= 1.25 || session.left == nil || face.title != L("Fale ou escreva do seu jeito") {
                VetoText(face.how, role: .support, id: "begin.how." + face.title).foregroundStyle(colors.quiet.color).fixedSize(horizontal: false, vertical: true)
            }
            if case .failed(let problem) = session.ear.state, let settings = problem.settings {
                Button { NSWorkspace.shared.open(settings) } label: { VetoText(L("Abrir os Ajustes do Sistema"), role: .secondary, id: "ear.settings").frame(minHeight: 44) }.buttonStyle(VetoPress()).foregroundStyle(colors.focus.color)
            }
            if let left = session.left {
                Button(action: session.goBack) {
                    VStack(alignment: .leading, spacing: 4) {
                        VetoText(L("Você parou aqui"), role: .caption, id: "left.when").foregroundStyle(colors.quiet.color)
                        VetoText("“" + PromptSheet.head(left.draft.replacing("\n", with: " "), 100) + "”", role: .secondary, id: "left").lineLimit(3)
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
                    .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(colors.rule.color) }
                    .contentShape(Rectangle())
                }.buttonStyle(VetoPress()).padding(.top, 10).help(L("Continuar de onde parou"))
            }
        }.vetoArrive()
    }
}

/// The way out, at any moment: what is in the prompt stays.
struct TalkStop: View {
    let session: PromptSession

    static func isUseful(_ session: PromptSession) -> Bool { !session.isOver && !session.isDone && (session.open != nil || session.status == .writing) }

    var body: some View {
        Button(action: session.finish) {
            VetoText(L("Parar"), role: .secondary, id: "level.stop", weight: .semibold).lineLimit(1).fixedSize().frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(VetoPress()).help(L("Fica com o que já está na prompt (⌘0)"))
    }
}

/// The end: ready to go, or one step further.
struct TalkEnd: View {
    let session: PromptSession
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = VetoTrace.palette(scheme), isCut = session.isDone || session.questions.count >= session.level.most
        VStack(alignment: .leading, spacing: 8) {
            VetoText(isCut ? L("Pronto") : L("Não falta nada"), role: .draft, id: "over", weight: .semibold)
            VetoText(session.isListening ? L("Diga “pode trocar”, ou fale o que mudar.") : L("É só trocar. Se quiser mudar algo, escreva."), role: .support, id: "over.how").foregroundStyle(colors.quiet.color)
            if session.room > 0 {
                Button(action: session.goDeeper) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            VetoText(session.level == .deep ? L("Perguntar mais") : L("Ir mais fundo"), role: .item, id: "over.more", weight: .semibold)
                            VetoText(L("Continuo daqui, com até \(session.room) \(session.room == 1 ? L("pergunta") : L("perguntas")) a mais"), role: .caption, id: "over.more.how").foregroundStyle(colors.quiet.color).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down").vetoIcon(18, weight: .semibold).foregroundStyle(colors.focus.color)
                    }
                    .multilineTextAlignment(.leading).padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                    .background(colors.place.color, in: RoundedRectangle(cornerRadius: VetoTrace.sheetRadius))
                    .overlay { RoundedRectangle(cornerRadius: VetoTrace.sheetRadius).strokeBorder(colors.rule.color) }
                    .contentShape(Rectangle())
                }.buttonStyle(VetoPress()).padding(.top, 12)
            }
        }.vetoArrive()
    }
}

/// Small bars that follow the voice, so the person sees that it hears.
struct TalkLevel: View {
    let ear: MiniBoxListener
    var isLarge = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var motion = VetoMotion()
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.45]

    init(ear: MiniBoxListener, isLarge: Bool = false) { self.ear = ear; self.isLarge = isLarge }

    var body: some View {
        let level = min(1, max(0, (ear.level - 0.25) * 1.8)), size: CGFloat = !isLarge ? 1 : metrics.text > 1.25 ? 1.5 : 2.4
        HStack(spacing: 4 * size) {
            ForEach(Self.shape.indices, id: \.self) { index in
                Capsule().fill(VetoTrace.palette(scheme).focus.color).frame(width: 4 * size, height: (5 + 23 * level * Self.shape[index]) * size)
            }
        }
        .frame(width: 40 * size, height: 30 * size, alignment: isLarge ? .leading : .center).animation(motion.animation == nil ? nil : .easeOut(duration: 0.12), value: level).accessibilityHidden(true)
    }
}
