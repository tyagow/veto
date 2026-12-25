import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxBrainstorm
@testable import PrismTool

@MainActor @Observable private final class WaitClock { var time: TimeInterval = 0 }

/// The same screen at an instant the test chooses.
private struct Timed<Content: View>: View {
    let clock: WaitClock
    let content: Content
    var body: some View { content.environment(\.vetoWait, .at(clock.time)) }
}

private struct WaitingChat: View {
    let chat: ChatCoordinator
    @FocusState var focus: Bool
    var body: some View {
        VetoAskSheet(owner: ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {}), focus: $focus, window: chat.main, proof: nil)
    }
}

@MainActor
struct VetoWaitingTests {
    private static func defaults() -> (String, UserDefaults) {
        let name = UUID().uuidString
        return (name, UserDefaults(suiteName: name)!)
    }

    /// The light moves, but no word and no box does.
    private func film(_ name: String, _ view: some View, form: VetoSheetForm = .cheia, sizes: [(CGSize, CGFloat, Bool)]) throws {
        for (screen, scale, dark) in sizes {
            let clock = WaitClock()
            let window = VetoTestWindow(Timed(clock: clock, content: view), screen: screen, form: form, scale: scale, dark: dark, singleColumn: form == .cheia)
            defer { window.window.contentView = nil }
            window.host.layoutSubtreeIfNeeded()
            // Only the clock may change its words.
            func places() -> [String: VetoProbeLog.Sample] { window.log.samples.filter { !$0.key.contains("wait.seconds") } }
            let before = places()
            #expect(!before.isEmpty)
            let frames = ProcessInfo.processInfo.environment["VETO_FILME"] == nil ? 3 : 150
            for frame in 0..<frames {
                clock.time = Double(frame) / (frames > 3 ? 15 : 0.5)
                window.host.layoutSubtreeIfNeeded()
                #expect(places() == before, "\(name) mudou de lugar no quadro \(frame)")
                if frames > 3 || frame == 2 { try window.photo("espera-\(name)-" + String(format: "%03d", frame)) }
            }
        }
    }

    private static let sizes: [(CGSize, CGFloat, Bool)] = [(CGSize(width: 1512, height: 982), 1, true), (CGSize(width: 1080, height: 1920), 1, false),
                                                           (CGSize(width: 1512, height: 982), 1.44, false)]

    @Test func readingSaysWhatItIsDoing() throws {
        let (name, defaults) = Self.defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in try await Task.sleep(for: .seconds(600)); return "" }, preferences: preferences)
        defer { model.stop() }
        model.beginCapture()
        #expect(model.waiting.current == 0 && model.waiting.title == "Buscando o texto")
        try film("captura", VetoReadSheet(model: model), sizes: [Self.sizes[0]])
        model.present(.init(kind: .window, name: "O e-mail inteiro", text: VetoScreen.mail))
        #expect(model.readingBusy && model.readingTitle.isEmpty)
        #expect(model.waiting.current == 1 && model.waiting.steps.count == 3 && model.waiting.steps[0].hasSuffix("palavras"))
        try film("leitura", VetoReadSheet(model: model), sizes: Self.sizes)
    }

    @Test func theListGrowsInPlace() async throws {
        let (name, defaults) = Self.defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = try await VetoScreen.lerCarregando.reading(defaults: defaults)
        #expect(model.readingBusy && model.readingCount == 2)
        try film("parcial", VetoReadSheet(model: model), sizes: [Self.sizes[0]])
        #expect(model.enteredRows == 2)
        model.beginCapture()
        #expect(model.enteredRows == 0)
        model.preferences.defaultStyle = .short
        try film("resumo", VetoReadSheet(model: model), form: .pequena, sizes: [Self.sizes[0]])
    }

    @Test func chatAndThinking() async throws {
        let chat = ChatCoordinator()
        var turn = PrismConversationTurn(prompt: "Qual é a taxa hoje?", markdown: "", status: "", isRunning: true, tier: .quickSummary)
        turn.steps = ["Procurando taxas", "Lendo exemplo.test"]
        chat.main.session.turns = [turn]
        try film("conversa", WaitingChat(chat: chat), sizes: [Self.sizes[0], Self.sizes[1]])

        let (name, defaults) = Self.defaults()
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let studio = VetoThinkTests.studio(defaults, folder: folder), session = studio.session
        defer { studio.close() }
        session.begin(with: nil)
        session.hear(VetoThinkTests.idea)
        #expect(session.status == .thinking)
        try film("pensar", VetoThinkSheet(stage: studio.stage, input: BrainstormTyping()), sizes: [Self.sizes[0]])
        session.stop()
    }

    @Test func smallSheets() throws {
        let write = VetoWriteContent(state: .reading("Lendo os arquivos"))
        try film("escrever", VetoWriteSheet(write, page: .constant(.base)) { _ in }, form: .meia, sizes: [Self.sizes[0]])
        try film("assistente", VetoAssistantSheet(assistant: nil, close: {}) { _ in }, sizes: [Self.sizes[0]])
        try film("desenho", VetoSheet(.pequena, header: VetoContextHeader("Perguntar") {}, footer: VetoFooter(nil)) { _ in
            VetoAskBlockView(part: VetoAskPart(block: .drawing, segment: 0), id: "d", open: {}, broken: { _, _ in })
        } place: { _ in EmptyView() }, form: .pequena, sizes: [Self.sizes[0]])
    }

    @Test func factsComeFromTheText() {
        let script = VetoReadingScript(VetoScreen.mail.components(separatedBy: "\n"), columns: 60)
        #expect(script.facts.map(\.value) == ["R$ 1.240.000", "2,9%", "R$ 35.960", "2,3%", "R$ 28.520", "R$ 7.440", "2,1%", "R$ 18.000",
                                              "47 minutos", "22 de janeiro", "2 dias"])
        let saving = script.facts[5]
        #expect(saving.before == "São" && saving.after == "a menos por mês, sem mudar nada")
        // Every word is still there, in order, and a value is never cut in two.
        func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }
        #expect(words(script.rows.map { $0.map(\.text).joined() }.joined(separator: " ")) == words(VetoScreen.mail))
        for (index, fact) in script.facts.enumerated() {
            #expect(script.rows[fact.row].contains { $0.fact == index && $0.text == fact.value })
        }
        #expect(script.rows.allSatisfy { $0.map(\.text).joined().count <= 64 })
        #expect(VetoReadingScript([], columns: 60).rows.isEmpty && VetoReadingScript(["", "  "], columns: 60).facts.isEmpty)
        #expect(VetoReadingScript(["Sem número nenhum aqui"], columns: 60).facts.isEmpty)
    }

    @Test func lightGoesRoundWithoutJumps() {
        for order in 0..<12 {
            for step in 0..<200 {
                let phase = VetoWave.phase(Double(step) * 0.05, period: 2, order: order)
                #expect(phase >= 0 && phase < 1)
            }
        }
    }
}
