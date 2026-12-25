import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool

@MainActor
struct VetoPlaceTests {
    private let area = CGRect(x: 0, y: 0, width: 1512, height: 945)

    private func defaults() -> (UserDefaults, () -> Void) {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    @Test func itOpensWhereItWasLeft() {
        let (defaults, clean) = defaults()
        defer { clean() }
        let place = VetoPlace("teste", defaults: defaults)
        #expect(place.frame(on: area) == nil)
        // A third of it is off the display, on purpose.
        let left = CGRect(x: 1100, y: -200, width: 900, height: 700)
        place.keep(left, on: area)
        #expect(place.frame(on: area) == left)
        // On another display it has the same place and share, and its header can be taken.
        let small = CGRect(x: 1512, y: 100, width: 1280, height: 720), there = place.frame(on: small)!
        #expect(there.width >= 640 && there.height >= 480 && there.maxX - small.minX > 160 && small.maxX - there.minX >= 160)
        place.keep(area, on: area)
        #expect(VetoPlace.covers(place.frame(on: area)!, area))
        place.forget()
        #expect(place.frame(on: area) == nil)
    }

    @Test func onlyALostHeaderComesBack() {
        let half = CGRect(x: 1200, y: -300, width: 900, height: 700)
        #expect(VetoPlace.reachable(half, on: [area]) == half)
        for lost in [CGRect(x: 3000, y: 100, width: 900, height: 700), CGRect(x: -890, y: 100, width: 900, height: 700), CGRect(x: 100, y: 940, width: 900, height: 700), CGRect(x: 100, y: -690, width: 900, height: 700)] {
            let back = VetoPlace.reachable(lost, on: [area])
            let header = CGRect(x: back.minX, y: back.maxY - 44, width: back.width, height: 44).intersection(area)
            #expect(back.size == lost.size && header.width >= 160 && header.height >= 43, "\(lost) → \(back)")
        }
        // Between two displays nothing moves.
        let across = CGRect(x: 1100, y: 100, width: 900, height: 700)
        #expect(VetoPlace.reachable(across, on: [area, area.offsetBy(dx: 1512, dy: 0)]) == across)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    /// A press on the header of a window that covers the display, a move, and the release.
    @Test func theWholeDisplayBecomesAWindowInTheHand() {
        _ = NSApplication.shared
        let (defaults, clean) = defaults()
        defer { clean() }
        let place = VetoPlace("mao", defaults: defaults), panel = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: Color.clear.miniBoxWindowDragHandle())
        panel.contentView?.layoutSubtreeIfNeeded()
        var ended = 0
        var policy = MiniBoxWindowDragPolicy(onEnd: { place.keep($0.frame, on: area); ended += 1 })
        policy.pickUp = { VetoPlace.covers($0.frame, area) ? VetoPlace.free(on: area.size) : nil }
        let drag = MiniBoxWindowDrag.shared, before = drag.pointer
        var pointer = CGPoint(x: 1200, y: 920)
        drag.pointer = { pointer }
        defer { drag.pointer = before; panel.close() }
        MiniBoxWindowDragInstaller.install(on: panel, policy: policy)
        #expect(!drag.handle(mouse(.leftMouseDown, pointer, in: panel)))
        pointer.x += 10
        #expect(drag.handle(mouse(.leftMouseDragged, pointer, in: panel)))
        #expect(panel.frame.size == VetoPlace.free(on: area.size) && panel.frame.contains(pointer))
        #expect(abs(panel.frame.maxY - pointer.y - 25) <= 1, "O cabeçalho fica na mão")
        let picked = panel.frame
        pointer.x -= 700
        pointer.y -= 300
        #expect(drag.handle(mouse(.leftMouseDragged, pointer, in: panel)))
        #expect(panel.frame.origin == CGPoint(x: picked.minX - 700, y: picked.minY - 300))
        #expect(drag.handle(mouse(.leftMouseUp, pointer, in: panel)) && ended == 1)
        #expect(place.frame(on: area) == panel.frame)
        // The next move keeps its size.
        pointer = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - 20)
        _ = drag.handle(mouse(.leftMouseDown, CGPoint(x: panel.frame.width / 2, y: panel.frame.height - 20), in: panel))
        pointer.x += 40
        #expect(drag.handle(mouse(.leftMouseDragged, pointer, in: panel)) && panel.frame.size == picked.size)
        _ = drag.handle(mouse(.leftMouseUp, pointer, in: panel))
    }

    /// The process of the tests has no window on screen.
    private final class Shown: NSPanel { override var isVisible: Bool { true } }

    @Test func aWindowLetGoIsNotPulledBack() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main).visibleFrame
        let window = Shown(contentRect: CGRect(x: screen.maxX - 300, y: screen.minY + 100, width: 720, height: 560), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let policy = MiniBoxWindowPolicy.shared
        policy.install(window, key: nil, minimum: CGSize(width: 640, height: 480))
        #expect(!policy.isLetGo(window))
        var kept: CGRect?
        policy.letGo(window) { kept = $0.frame }
        #expect(policy.isLetGo(window))
        let half = CGRect(x: screen.maxX - 300, y: screen.minY + 100, width: 720, height: 560)
        window.setFrame(half, display: false)
        policy.settle(window)
        #expect(window.frame == half && kept == half)
    }

    @Test func theReadingGoesBackToItsPlace() async {
        let (defaults, clean) = defaults()
        defer { clean() }
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in VetoScreen.partial }, preferences: preferences)
        let stage = PresentationStageController(model: model)
        model.present(PresentationSource(kind: .clipboard, name: "Clipboard", text: "# Contrato\n\n**Orbe**\n\n    Confirmar renovação"))
        await model.work?.value
        // The small summary keeps its size and goes where it was left.
        let first = stage.readingFrame(in: area), moved = first.offsetBy(dx: -300, dy: 40)
        preferences.summaryPlace.keep(moved, on: area)
        let again = stage.readingFrame(in: area)
        #expect(abs(again.minX - moved.minX) <= 1 && abs(again.maxY - moved.maxY) <= 1 && again.size == first.size)
        // The large reading grows from there, and leaves the rest of the display in sight.
        model.readLayer = .original
        let large = stage.readingFrame(in: area)
        #expect(!VetoPlace.covers(large, area) && area.contains(large) && large.width > again.width)
        // Its own place wins, also when that is the whole display.
        preferences.readingPlace.keep(area, on: area)
        #expect(VetoPlace.covers(stage.readingFrame(in: area), area))
    }

    @Test func theQuickCardOfVetoStays() {
        let chat = ChatCoordinator(), card = ExplainSelectionCardController(chat: chat)
        let session = ChatCoordinator.blank()
        session.ingested = IngestedText(text: "O prazo é 22 de janeiro.", sourceAppName: "Notas", method: "Accessibility")
        card.model.staysOpen = true
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        #expect(!card.model.closes(clickOnCardDisplay: true))
        card.dismiss()
    }

    /// The reading as a window among the others.
    @Test func smallReadings() async throws {
        for (size, dark) in [(CGSize(width: 1058, height: 756), true), (CGSize(width: 720, height: 560), false)] {
            let (defaults, clean) = defaults()
            defer { clean() }
            let model = try await VetoScreen.lerCarregando.reading(defaults: defaults)
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: size, form: .cheia, scale: 1, dark: dark, size: size, singleColumn: true)
            defer { window.window.contentView = nil }
            try window.photo("leitura-janela-\(Int(size.width))")
        }
    }

    /// What one frame costs with a long answer. The fastest one: the others also measure what else the Mac does.
    @Test func aFrameIsCheap() {
        let text = String(repeating: VetoFlowingTests.answer, count: 20)
        var pen = VetoPen(at: text.count - 600)
        var frames = 0, best = Duration.seconds(60)
        while !pen.isDone(text), frames < 30 {
            let start = ContinuousClock.now
            _ = VetoAskPart.parts(PrismRichMarkdownParser.parse(pen.write(text, by: 1.0 / 30), isRunning: true))
            best = min(best, ContinuousClock.now - start)
            frames += 1
        }
        print("VETO_QUADRO \(text.count) letras: \(best)")
        #expect(best < .milliseconds(60))
    }
}
