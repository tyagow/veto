import SwiftUI
import AppKit
import Testing
@testable import ApresentacaoApp
@testable import MiniBoxPresentation
@testable import MiniBoxCore

@MainActor
struct VetoDotTests {
    @Test func readingStatusAndHiddenResult() {
        let activity = MiniBoxCenterActivity()
        let dot = FloatingDot(defaults: UserDefaults(suiteName: UUID().uuidString)!, miniBox: nil, activity: activity) { [] }
        var steps: [String] = []
        func apply(_ status: PresentationStageModel.Status, visible: Bool = true) {
            dot.update(status, source: "Orbe", visible: visible, stop: { steps.append("stop") },
                       retry: { steps.append("retry") }, reveal: { steps.append("reveal") })
        }
        apply(.capturing)
        #expect(activity.current?.label == "Lendo a janela")
        apply(.thinking)
        #expect(activity.current?.label == "Lendo · Orbe")
        activity.current?.actions.first?.perform()
        apply(.local("sem IA"))
        #expect(activity.current?.label == "Não terminei de ler")
        activity.current?.actions.first?.perform()
        apply(.ready)
        #expect(activity.current == nil)
        apply(.ready, visible: false)
        #expect(activity.current?.label == "A leitura de Orbe está pronta")
        #expect(activity.current?.actions.first?.title == "Abrir ↩")
        activity.current?.actions.first?.perform()
        #expect(steps == ["stop", "retry", "reveal"])
        dot.clearResult()
        #expect(activity.current == nil)
        apply(.ready, visible: false)
        apply(.empty, visible: false)
        #expect(activity.current == nil)
    }

    @Test func radarCount() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let center = NotificationCenter()
        let known = MiniBoxKnowledge()
        known.register(MiniBoxKnowledgeSource(id: "radar", name: "Radar", now: { [] }, items: {
            (0..<5).map { i in
                MiniBoxKnowledgeItem(source: "radar", itemID: String(i), title: "Orbe", date: .now,
                                     text: i < 3 ? "Enviado por Orbe.\nEspera resposta." : "Respondido")
            }
        }, open: { _ in false }))
        let host = MiniBoxKnowledgeHost(knowledge: known, folder: folder, center: center)
        host.start()
        defer { withExtendedLifetime(host) {} }
        let guest = MiniBoxKnowledgeGuest(folder: folder, center: center, isOpen: { true }, show: { _ in })
        let closed = MiniBoxKnowledgeGuest(folder: folder, center: center, isOpen: { false }, show: { _ in })
        #expect(await guest.waiting() == 3)
        #expect(await closed.waiting() == nil)
    }

    @Test(.timeLimit(.minutes(20))) func menuAndClick() async throws {
        let app = ApresentacaoDelegate()
        let actions = app.dotActions()
        // Nothing is hidden: the reading first, then each group in its rows.
        let groups = MiniBoxCenterTraceMenu.groups(actions, columns: 3)
        #expect(actions.compactMap(\.rank) == Array(1...18) && groups.count == 5)
        #expect(groups.flatMap(\.rows).flatMap { $0 } == Array(actions.indices))
        #expect(groups[0].title.isEmpty && groups[0].rows == [[0, 1, 2]] && actions[0].id == "screen" && actions[1].id == "online")
        #expect(groups[1].rows.count == 2 && groups[4].rows == [[17]])
        func go(_ from: Int, _ key: UInt16) -> Int? { MiniBoxCenterTraceMenu.move(from, by: key, in: actions, columns: 3) }
        #expect(go(1, 125) == 4 && go(4, 126) == 1 && go(0, 123) == 17 && go(17, 124) == 0)
        // One wide tile at the end is under every column, and goes back to the middle.
        #expect(go(16, 125) == 17 && go(17, 126) == 15 && go(17, 125) == 1)
        #expect(MiniBoxCenterFace.miniBox.drawing == .orbit)
        #expect(FloatingDot.face.drawing == .trace)
        let (calls, callback) = AsyncStream<Int>.makeStream()
        defer { callback.finish() }
        var events = calls.makeAsyncIterator()
        var count = 0
        var read = MiniBoxCenterAction(id: "screen", title: "Ler esta janela", detail: "", key: "t",
                                       symbol: "rectangle", color: .primary) { count += 1; callback.yield(count) }
        read.rank = 1
        let center = MiniBoxCenterController(face: FloatingDot.face) { [read] in [read] }
        center.pointer = { CGPoint(x: 400, y: 400) }
        center.pressed()
        #expect(await events.next() == 1)
        center.hover(true)
        await center.intent?.value
        defer { center.stopMonitoring() }
        #expect(center.model.isOpen && center.model.hot == 0 && center.model.drops.isEmpty)
        // Resting on the dot opens the card. ⌘F brings every action, in the same window.
        #expect(center.model.traceIsCard)
        let find = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                               characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        try #require(center.handle(find))
        #expect(!center.model.traceIsCard && center.model.traceSearch == "" && center.model.isOpen)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                              isARepeat: false, keyCode: 36))
        center.model.traceSearch = "inexistente"
        #expect(center.model.traceMatches.isEmpty)
        try #require(center.handle(key))
        #expect(center.model.isOpen && count == 1)
        center.model.traceSearch = "janela"
        #expect(center.model.traceMatches == [0])
        try #require(center.handle(key))
        #expect(await events.next() == 2)
        #expect(count == 2)
    }
}

extension VetoScreen {
    @MainActor static var recents: [MiniBoxCenterAction] {
        [("Renovar com a Orbe", "Mail · há 5 min"), ("Plano do Pix", "Notas · ontem")].enumerated().map { index, item in
            var action = MiniBoxCenterAction(id: "recent.\(index)", title: item.0, detail: item.1, key: "\0", symbol: "arrow.uturn.backward", color: .primary) {}
            action.group = "Continuar de onde parou"
            if index == 0 { action.ask = "Diga se aceita 12% ou se pede 8% por dois anos." }
            return action
        }
    }

    @MainActor
    func dotModel(_ actions: [MiniBoxCenterAction]) -> MiniBoxCenterModel? {
        let model = MiniBoxCenterModel()
        model.face = FloatingDot.face
        switch self {
        case .ponto: break
        case .pontoMenu:
            model.actions = MiniBoxCenterTraceMenu.ordered(actions + Self.recents, status: [])
            model.traceFront = ("Mail", NSWorkspace.shared.icon(forFile: "/System/Applications/Mail.app"))
            model.isOpen = true
            model.hot = 0
        case .pontoPronto, .pontoErro, .pontoTrabalhando:
            let activity = MiniBoxCenterActivity()
            let dot = FloatingDot(defaults: UserDefaults(suiteName: UUID().uuidString)!, miniBox: nil, activity: activity) { [] }
            let status: PresentationStageModel.Status = self == .pontoPronto ? .ready :
                self == .pontoErro ? .local("Sem IA") : .thinking
            dot.update(status, source: "Orbe", visible: false, stop: {}, retry: {}, reveal: {})
            model.status = activity.current
        default: return nil
        }
        return model
    }
}

/// The card beside the dot. Texts here are made up.
@MainActor
struct VetoDotCardTests {
    private func model(status: Bool = false, recents: Int = 2) throws -> MiniBoxCenterModel {
        let model = try #require(VetoScreen.pontoMenu.dotModel(ApresentacaoDelegate().dotActions()))
        let stop = MiniBoxCenterAction(id: "status.stop", title: "Parar", detail: "", key: "x", symbol: "stop", color: .primary) {}
        model.actions = MiniBoxCenterTraceMenu.ordered(ApresentacaoDelegate().dotActions() + VetoScreen.recents.prefix(recents), status: status ? [stop] : [])
        model.traceIsCard = true
        return model
    }

    @Test func fewActionsInTheOrderOfTheEye() throws {
        let model = try model(status: true), parts = MiniBoxCenterTraceCard.parts(model.actions, face: FloatingDot.face)
        let ids = parts.order.map { model.actions[$0].id }
        #expect(ids == ["status.stop", "screen", "online", "clipboard", "recent.0", "recent.1", "explain", "refine", "prompt", "listen", "chat"])
        #expect(MiniBoxCenterTraceCard.move(parts.order[1], by: 125, in: parts.order) == parts.order[2])
        #expect(MiniBoxCenterTraceCard.move(parts.order[0], by: 126, in: parts.order) == parts.order.last)
        #expect(MiniBoxCenterTraceCard.move(nil, by: 125, in: parts.order) == parts.order[0] && MiniBoxCenterTraceCard.move(nil, by: 125, in: []) == nil)
    }

    @Test func cardAtEachSize() throws {
        for scale in VetoSheetLayoutTests.scales {
            for dark in [false, true] {
                for (name, status, recents) in [("ponto-cartao", false, 2), ("ponto-cartao-lendo", true, 1), ("ponto-cartao-novo", false, 0)] {
                    try autoreleasepool {
                        let model = try model(status: status, recents: recents)
                        let card = MiniBoxCenterTraceCard(model: model) {}
                        let size = NSHostingView(rootView: card.environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))).fittingSize
                        #expect(abs(size.width - 420 * scale) < 1 && size.height < 640 * scale, "\(name) \(scale) \(size)")
                        let window = VetoTestWindow(card, screen: CGSize(width: 1512, height: 982), form: .pequena, scale: scale, dark: dark, size: size)
                        defer { window.window.contentView = nil }
                        window.card = true
                        // The pointer goes over every action and nothing moves.
                        let order = MiniBoxCenterTraceCard.parts(model.actions, face: model.face).order
                        for i in order { try window.transition(opening: true) { if $0 > 0 { model.hot = i } } }
                        model.hot = order.first
                        try window.photo(name)
                    }
                }
            }
        }
        for (name, hover) in [("ponto-parado", false), ("ponto-tocado", true)] {
            let model = MiniBoxCenterModel()
            model.face = FloatingDot.face
            model.isHoveringDot = hover
            let window = VetoTestWindow(MiniBoxCenterTraceDot(model: model, still: { true }), screen: CGSize(width: 1512, height: 982), form: .pequena, scale: 1, dark: true, size: CGSize(width: 80, height: 80))
            defer { window.window.contentView = nil }
            try window.photo(name)
        }
    }
}

extension VetoShiftTests {
    @Test func dotMenu() async throws {
        let app = ApresentacaoDelegate()
        let actions = app.dotActions()
        var comparisons = 0
        for (w, h) in VetoSheetLayoutTests.screens {
            for scale in VetoSheetLayoutTests.scales {
                for dark in [false, true] {
                    try autoreleasepool {
                        let model = try #require(VetoScreen.pontoMenu.dotModel(actions))
                        let screen = CGSize(width: w, height: h)
                        let size = MiniBoxCenterTraceMenu.size(model.actions, in: screen, scale: scale)
                        model.traceColumns = MiniBoxCenterTraceMenu.columns(in: screen, scale: scale)
                        let menu = MiniBoxCenterTraceMenu(model: model) {}
                        let test = VetoTestWindow(menu, screen: screen, form: .pequena, scale: scale, dark: dark, size: size)
                        defer { test.window.contentView = nil }
                        test.menu = true
                        // One key press is one transition. A highlight traversing four rows is four actions.
                        @MainActor func move() throws {
                            for i in [1, 2, 3, 4, 3, 2, 1, 0] {
                                try test.transition(opening: true) { if $0 > 0 { model.hot = i } }
                            }
                        }
                        try move()
                        try test.transition { model.traceWaiting = $0 == 1 ? 3 : 0 }
                        try test.photo("ponto-menu")
                        try test.transition { model.traceClosed = $0 == 1; model.traceWaiting = nil }
                        model.traceClosed = false
                        model.traceSearch = "texto"
                        try test.photo("ponto-busca")
                        #expect(model.traceMatches.count >= 3)
                        model.traceSearch = nil
                        comparisons += test.comparisons

                        guard scale != 1.25 else { return }
                        @MainActor func shot<V: View>(_ name: String, _ content: V, _ size: CGSize) throws {
                            let photo = VetoTestWindow(content, screen: screen, form: .pequena, scale: scale, dark: dark, size: size)
                            defer { photo.window.contentView = nil }
                            try photo.photo(name)
                        }
                        for state in [VetoScreen.ponto, .pontoTrabalhando, .pontoPronto, .pontoErro] {
                            let dot = try #require(state.dotModel(actions))
                            try shot(state.rawValue, HStack(spacing: 0) {
                                MiniBoxCenterTraceDot(model: dot, still: { true })
                                if dot.status != nil {
                                    MiniBoxCenterTraceStatus(model: dot).frame(width: 440 * scale, height: 64 * scale)
                                }
                            }, CGSize(width: state == .ponto ? 80 : 80 + 440 * scale, height: 80 * scale))
                        }
                        try shot("minibox-orbit", MiniBoxCenterDot(model: MiniBoxCenterModel(), scale: scale),
                                 CGSize(width: 130, height: 130))
                    }
                    await Task.yield()
                }
            }
        }
        print("Menu · seleção e contagem do Radar · \(comparisons) comparações")
    }
}
