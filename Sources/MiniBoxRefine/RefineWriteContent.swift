import SwiftUI
import MiniBoxCore

@MainActor protocol RefineReplyField: AnyObject {
    var pid: pid_t { get }
    var appName: String { get }
    var previousText: String { get }
    var isAvailable: Bool { get }
    func write(_ text: String, hide: () -> Void) async -> Bool
    func release()
}

extension MiniBoxReplyField: RefineReplyField {}

extension VetoWriteContent {
    @MainActor init(panel: RefinePanelState, formats: [RefineTemplate], choices: [MiniBoxPlaceFinder.Project]) {
        let run = panel.deep
        let light = !panel.showsDeep && panel.hasLight
        let state: State
        switch panel.delivery {
        case .placed: state = .placed
        case .copied: state = .copied
        case nil:
            if light {
                if let error = panel.errorText { state = .failed(error) }
                else { state = panel.isRunning ? .reading(L("Só o português")) : .ready }
            } else {
                switch run?.status {
                case .working: state = .reading(run?.step ?? L("Lendo a janela"))
                case .failed(let error): state = .failed(error)
                case .stopped: state = .failed(L("A leitura foi interrompida."))
                default: state = .ready
                }
            }
        }
        self.init(state: state)
        original = panel.effectiveInput
        previous = panel.previousText
        origin = panel.captured.sourceAppName
        isLight = light
        isPlan = panel.fromPlan
        unknownProject = !light && run?.place?.isKnown == false
        project = light ? L("Só o português") : run?.place?.project ?? (unknownProject ? L("Não achei pela janela") : "")
        self.formats = formats.map { .init(id: $0.id, title: $0.name) }
        projects = choices.map { .init(id: $0.folder.path, title: $0.name) }
        let facts = light ? [] : run?.facts ?? []
        missing = light ? [] : (run?.missing ?? []).filter { !$0.hasPrefix(L("Não descobri o projeto desta janela")) }
        unproven = light ? [] : run?.unproven ?? []
        proofs = facts.map { .init(id: $0.id, title: $0.text, quote: $0.quote, origin: $0.place) }
        let output = light ? panel.outputText : run?.text ?? ""
        let result = output.isEmpty ? original : output
        var lines = [String]()
        result.enumerateSubstrings(in: result.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence { lines.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        for (i, text) in lines.enumerated() where !text.isEmpty {
            let id = "sentence.\(i)"
            let first = marks.count
            for fact in facts {
                let values = fact.text.matches(of: MiniBoxNumberKey.pattern).map { String($0.output) }
                let names = fact.text.split(whereSeparator: { !$0.isLetter }).dropFirst().filter { $0.first?.isUppercase == true }.map(String.init)
                let matches = VetoMarkFinder.locate([fact.text, fact.quote] + values + names, in: text)
                for range in matches where !marks.contains(where: { $0.sentenceID == id && $0.range.overlaps(range) }) {
                    marks.append(.init(sentenceID: id, range: range, proofID: fact.id))
                }
            }
            let warning = first == marks.count && !VetoMarkFinder.locate(unproven, in: text).isEmpty
            sentences.append(.init(id: id, text: text, isVeto: warning))
        }
    }
}

struct RefineWriteView: View {
    let controller: RefinePanelController
    @Bindable var panel: RefinePanelState
    @State private var choices: [MiniBoxPlaceFinder.Project] = []

    var body: some View {
        VetoWriteSheet(VetoWriteContent(panel: panel, formats: controller.store.templates, choices: choices), page: $panel.writePage) {
            controller.writeAction($0, choices: choices)
        }.task { choices = MiniBoxPlaceFinder().projects() }
    }
}
