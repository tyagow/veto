import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool

private struct FlowingChat: View {
    let chat: ChatCoordinator
    @FocusState var focus: Bool
    var body: some View {
        VetoAskSheet(owner: ChatView(chat: chat, window: chat.main, calm: true, vetoSettings: {}), focus: $focus, window: chat.main, proof: nil)
    }
}

@MainActor
struct VetoFlowingTests {
    private final class Page: NSView { override var isFlipped: Bool { true } }

    private func page(height: CGFloat) -> (NSWindow, NSScrollView, NSView, VetoFollower) {
        let window = NSWindow(contentRect: CGRect(x: -9000, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 300)), page = Page(frame: CGRect(x: 0, y: 0, width: 400, height: height)), tail = NSView(frame: page.bounds)
        tail.autoresizingMask = [.width, .height]
        page.addSubview(tail)
        scroll.documentView = page
        window.contentView = scroll
        let follower = VetoFollower()
        follower.isSeen = true
        follower.attach(tail)
        return (window, scroll, page, follower)
    }

    private func end(_ scroll: NSScrollView) -> CGFloat { scroll.documentView!.frame.height - scroll.documentVisibleRect.maxY }
    private func run(_ follower: VetoFollower) { for _ in 0..<120 { follower.advance(by: 1.0 / 60) } }

    @Test func thePageGoesWithTheAnswerAndStopsForTheReader() {
        let (window, scroll, page, follower) = page(height: 300)
        defer { follower.detach(); window.contentView = nil }
        follower.write(true)
        #expect(follower.rule.isOn)
        page.setFrameSize(CGSize(width: 400, height: 900))
        // It does not jump: one frame does only a part of the way.
        follower.advance(by: 1.0 / 60)
        #expect(end(scroll) > 400 && end(scroll) < 600)
        run(follower)
        #expect(end(scroll) < 1)

        // The person goes back to read. New text does not move the page.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 350))
        #expect(!follower.rule.isOn)
        page.setFrameSize(CGSize(width: 400, height: 1400))
        run(follower)
        #expect(scroll.documentVisibleRect.minY == 350)

        // At the end again, it follows again.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 1090))
        #expect(follower.rule.isOn)
        page.setFrameSize(CGSize(width: 400, height: 2000))
        run(follower)
        #expect(end(scroll) < 1)

        // A press on the text holds it. The button goes to the end.
        follower.press(at: CGPoint(x: 100, y: scroll.contentView.bounds.midY))
        page.setFrameSize(CGSize(width: 400, height: 2500))
        run(follower)
        #expect(end(scroll) > 400)
        follower.goToEnd()
        run(follower)
        #expect(end(scroll) < 1)
    }

    @Test func aNewWindowSizeIsNotTheReader() {
        let (window, scroll, page, follower) = page(height: 900)
        defer { follower.detach(); window.contentView = nil }
        follower.goToEnd()
        follower.write(true)
        run(follower)
        window.setContentSize(CGSize(width: 400, height: 200))
        page.setFrameSize(CGSize(width: 400, height: 1200))
        run(follower)
        #expect(follower.rule.isOn && end(scroll) < 1)
        // An answer that begins while the person reads above does not pull the page.
        follower.write(false)
        scroll.contentView.scroll(to: .zero)
        follower.write(true)
        run(follower)
        #expect(scroll.documentVisibleRect.minY == 0)
    }

    @Test func wordsComeWholeAndNeverStayBehind() {
        let text = "A taxa caiu para **2,3% ao mês** e vale a [proposta nova](https://exemplo.test/a b) agora.\n\n- um item\n- **outro item** aqui\n\n```swift\nlet a = [1, 2]\n```\nFim."
        let words = Set(text.split(whereSeparator: \.isWhitespace).flatMap { [String($0), $0 + "**"] })
        for count in 0...text.count {
            let shown = VetoPen.whole(text, upTo: count)
            #expect(shown.ranges(of: "**").count.isMultiple(of: 2), "\(count)")
            let links = shown.ranges(of: "[proposta").count
            #expect(links == shown.ranges(of: "(https://exemplo.test/a b)").count, "\(count): \(shown)")
            #expect(shown.split(whereSeparator: \.isWhitespace).allSatisfy { words.contains(String($0)) }, "\(count): \(shown)")
        }
        var pen = VetoPen()
        let long = String(repeating: "palavra solta ", count: 300)
        var frames = 0, before = 0
        while !pen.isDone(long), frames < 200 {
            let shown = pen.write(long, by: 1.0 / 30)
            #expect(shown.count >= before)
            before = shown.count
            frames += 1
        }
        // 4.200 letters that came at once are on screen in less than two seconds.
        #expect(pen.isDone(long) && frames < 60, "\(frames)")
        #expect(pen.write("curto", by: 1) == "curto")
    }

    @Test func speedStartsWithTheFirstWord() {
        let start = ContinuousClock.now
        var meter = MiniBoxTokenMeter()
        #expect(meter.speed == nil)
        for i in 0...50 { meter.receive("abcd", at: start + .seconds(9) + .milliseconds(20 * i)) }
        #expect(abs((meter.speed?.perSecond ?? 0) - 50) < 0.5 && meter.speed?.label == "≈ 50 tok/s")
        let first = meter.news(at: start + .seconds(20)), soon = meter.news(at: start + .milliseconds(20_100)), later = meter.news(at: start + .milliseconds(20_500))
        #expect(first != nil && soon == nil && later != nil)
        meter.read(["timings": ["predicted_per_second": 47.4]])
        #expect(meter.speed?.label == "47 tok/s")
        // A whole answer at once says nothing about the speed.
        var whole = MiniBoxTokenMeter()
        whole.receive(String(repeating: "a", count: 900), at: start)
        #expect(whole.speed == nil)
        #expect(MiniBoxTokenSpeed(4.26, isMeasured: false).label == "≈ 4,3 tok/s")
        // The text so far, in larger pieces, and then a new round.
        var total = MiniBoxTokenMeter()
        for i in 0...10 { total.receive(total: 100 * (i + 1), at: start + .milliseconds(100 * i)) }
        #expect(abs((total.speed?.perSecond ?? 0) - 250) < 1)
        total.receive(total: 10, at: start + .seconds(9))
        #expect(total.speed == nil)
    }

    @Test func aRequestCanKeepItsSpeed() async {
        let pulse = MiniBoxTokenPulse()
        #expect(pulse.now == nil)
        pulse.beat(.init(30, isMeasured: true))
        #expect(pulse.now?.perSecond == 30)
        final class Box: @unchecked Sendable { var speed: MiniBoxTokenSpeed? }
        let box = Box()
        MiniBoxTokenPulse.$report.withValue({ box.speed = $0 }) { MiniBoxTokenPulse.sender(.init(12, isMeasured: false)) }
        #expect(box.speed?.perSecond == 12)
    }

    static let answer = """
    A proposta nova é melhor: a taxa cai de 2,9% para 2,3% ao mês.

    ## O que muda
    - **Economia:** R$ 7.440 a menos por mês.
    - **Prazo:** o contrato passa de 12 para 24 meses.
    - **Risco:** a multa de saída é de R$ 18.000.

    Vale aceitar se você fica mais de 3 meses com eles. Antes disso, a multa é maior que a economia. Peça para tirar a multa do contrato, porque o concorrente não tem essa regra.

    """

    private static func turn(_ question: String, _ text: String, running: Bool) -> PrismConversationTurn {
        var turn = PrismConversationTurn(prompt: question, markdown: text, status: running ? "Escrevendo…" : "", isRunning: running, tier: .quickSummary)
        turn.speed = running ? .init(42, isMeasured: false) : .init(47, isMeasured: true)
        return turn
    }

    private func scroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.documentView.map({ $0.frame.height > 200 }) == true, scroll.frame.height > 150 { return scroll }
        return view.subviews.lazy.compactMap { scroll(in: $0) }.first
    }

    private func wait(_ window: VetoTestWindow, _ seconds: Double) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            try await Task.sleep(for: .milliseconds(5))
            // The clock of the frames lives in the run loop.
            Self.turnLoop()
            window.host.layoutSubtreeIfNeeded()
        }
    }

    private static func turnLoop(_ seconds: Double = 0.03) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    /// The real chat, in windows that a person made smaller, while an answer comes.
    @Test func theChatFollowsItsAnswer() async throws {
        for (size, dark) in [(CGSize(width: 1100, height: 760), true), (CGSize(width: 760, height: 560), false), (CGSize(width: 1512, height: 945), true)] {
            let chat = ChatCoordinator()
            chat.main.session.turns = [Self.turn("Vale a pena trocar?", Self.answer, running: false)]
            let window = VetoTestWindow(FlowingChat(chat: chat), screen: size, form: .cheia, scale: 1, dark: dark, size: size, singleColumn: true, wait: .live)
            defer { window.window.contentView = nil }
            try await wait(window, 0.3)
            try window.photo("chat-1-pronta-\(Int(size.width))")

            let session = chat.main.session
            session.turns.append(Self.turn("E se eu ficar só 2 meses?", "", running: true))
            try await wait(window, 0.8)
            let page = try #require(scroll(in: window.host))
            // The question is at the top, with the space for its answer below.
            #expect(end(page) < 2, "\(size): \(end(page))")
            let top = page.documentVisibleRect.minY
            session.turns[1].markdown = "Então não vale. A multa de R$ 18.000 come toda a economia de dois meses, que é de "
            try await wait(window, 0.25)
            try window.photo("chat-2-escrevendo-\(Int(size.width))")
            #expect(abs(page.documentVisibleRect.minY - top) < 2, "O começo da resposta não move a página")
            for _ in 0..<4 { session.turns[1].markdown += Self.answer; try await wait(window, 0.2) }
            try await wait(window, 1.5)
            #expect(end(page) < 40, "\(size): \(end(page))")
            try window.photo("chat-3-no-fim-\(Int(size.width))")

            // The person reads above.
            page.contentView.scroll(to: CGPoint(x: 0, y: top + 60))
            session.turns[1].markdown += Self.answer
            try await wait(window, 0.8)
            #expect(abs(page.documentVisibleRect.minY - top - 60) < 1)
            try window.photo("chat-4-lendo-\(Int(size.width))")
            session.turns[1].isRunning = false
            session.turns[1].speed = .init(47, isMeasured: true)
            try await wait(window, 0.8)
            #expect(abs(page.documentVisibleRect.minY - top - 60) < 1)
            try window.photo("chat-5-terminou-\(Int(size.width))")
        }
    }
}
