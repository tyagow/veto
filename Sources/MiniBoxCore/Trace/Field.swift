import SwiftUI

@MainActor
package protocol VetoDictation: AnyObject {
    var state: MiniBoxVoiceDictationState { get }
    var onTranscript: (@MainActor (String, Bool) -> Void)? { get set }
    func startListening()
    func stopListening(commitFinal: Bool)
}

extension MiniBoxVoiceDictationController: VetoDictation {}

package struct VetoField: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Binding private var text: String
    private let placeholder: String
    private let voice: (any VetoDictation)?
    private let send: (() -> Void)?
    private let sendTitle: String
    private let focus: FocusState<Bool>.Binding?
    @FocusState private var localFocus: Bool

    package init(_ placeholder: String, text: Binding<String>, voice: (any VetoDictation)? = nil,
                 focus: FocusState<Bool>.Binding? = nil, sendTitle: String = L("Enviar ↩"), send: (() -> Void)? = nil) {
        self.placeholder = placeholder
        _text = text
        self.voice = voice
        self.focus = focus
        self.send = send
        self.sendTitle = sendTitle
    }

    func toggleVoice() {
        guard let voice else { return }
        if voice.state.isListening || voice.state == .requestingPermission {
            voice.stopListening(commitFinal: true)
        } else {
            let prior = text
            voice.onTranscript = { [binding = $text] words, _ in
                binding.wrappedValue = [prior, words].filter { !$0.isEmpty }.joined(separator: " ")
            }
            voice.startListening()
        }
    }

    package var body: some View {
        let p = VetoTrace.palette(scheme)
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 12) {
            if let voice {
                Button(action: toggleVoice) {
                    Image(systemName: voice.state.isListening ? "stop.fill" : "mic.fill")
                        .resizable().scaledToFit().frame(width: 22, height: 22)
                        .frame(width: 44, height: 44)
                        .background(voice.state.isListening ? VetoTrace.mint.color : p.action.color,
                                    in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                        .foregroundStyle(voice.state.isListening ? VetoTrace.chrome.color : p.onAction.color)
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: voice.state.isListening ? L("Parar de ouvir") : L("Ditar"))
            }
            TextField(placeholder, text: $text).textFieldStyle(.plain)
                .focused(focus ?? $localFocus)
                .frame(height: 60 * metrics.text).vetoFieldText()
                .onSubmit { if !empty { send?() } }
            if let send {
                Button(action: send) {
                    VetoReserved(2, selected: empty ? 0 : 1) { index in
                        let title = Text(verbatim: index == 0 ? "" : sendTitle)
                        VetoText(title, role: .secondary, id: "send.\(index)", weight: .semibold)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(empty)
            }
        }
        .frame(height: 60 * metrics.text)
        .padding(.horizontal, 12)
        .background(p.place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder((focus?.wrappedValue ?? localFocus) ? p.focus.color : p.rule.color) }
    }
}
