import AppKit
@testable import MiniBoxCore
@testable import MiniBoxPresentation
import SwiftUI
import Testing

/// The presentation in a window, in a column, and with each subject in a window of its own. Invented content only.
@Suite("Where the presentation is", .serialized)
@MainActor
struct PresentationPlaceTests {
    typealias Place = PresentationPreferences.Place
    /// The free part of a laptop, a large display, one on its side, and a small one.
    nonisolated static let areas = [CGRect(x: 0, y: 60, width: 1_512, height: 890), CGRect(x: -2_560, y: 0, width: 2_560, height: 1_415),
                                    CGRect(x: 1_512, y: -300, width: 1_080, height: 1_895), CGRect(x: 0, y: 0, width: 1_280, height: 720)]

    private static func model(_ place: Place, _ answer: String = PresentationStageTests.answer, form: PresentationPreferences.Form = .farol, image: Data? = nil) async -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-place-\(UUID().uuidString)")!)
        preferences.place = place
        preferences.form = form
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in answer }, preferences: preferences)
        model.present(PresentationStageTests.source(image: image))
        await model.work?.value
        await model.sightWork?.value
        return model
    }

    // MARK: Measures

    @Test("Every window is whole on its display, and none covers another", arguments: areas)
    func frames(_ area: CGRect) {
        for text in [0.8, 1, 1.6, 2.6] as [CGFloat] {
            let top = PresentationPlacement.conclusion(text: text, on: area)
            let base = PresentationPlacement.tools(PresentationStyle(text: text, least: 0.6), on: area)
            #expect(area.contains(top) && top.width >= 900 && top.height >= 160)
            #expect(area.contains(base) && base.minY - area.minY <= 20 && abs(base.midX - area.midX) <= 1 && base.height >= 44, "the tools are at the bottom of the display")
            for count in 1...7 {
                let frames = PresentationPlacement.cards(count, under: top, over: base, on: area)
                #expect(frames.count == count)
                for (index, frame) in frames.enumerated() {
                    #expect(area.contains(frame) && !frame.intersects(top) && !frame.intersects(base), "\(count) on \(area.size): \(frame)")
                    #expect(frame.width >= PresentationPlacement.leastCard.width && frame.height >= 190, "\(count) on \(area.size): \(frame.size)")
                    #expect(!frames[..<index].contains { $0.intersects(frame) })
                    // From left to right and down, so the numbers are in the order of reading.
                    if index > 0 { #expect(frame.minX > frames[index - 1].minX || frame.maxY < frames[index - 1].minY + 1) }
                }
            }
        }
        for isLeft in [true, false] {
            let side = PresentationPlacement.side(nil, isLeft: isLeft, on: area)
            #expect(area.contains(side) && side.height == area.height && side.width < area.width * 0.66 && (isLeft ? side.minX == area.minX : side.maxX == area.maxX))
        }
    }

    @Test("The window opens at the same part of any display, and a lost one comes back")
    func window() {
        let here = Self.areas[0], there = Self.areas[1], frame = CGRect(x: 756, y: 60, width: 756, height: 890)
        #expect(PresentationPlacement.window(PresentationPlacement.share(of: frame, in: here), on: here) == frame)
        let moved = PresentationPlacement.window(PresentationPlacement.share(of: frame, in: here), on: there)
        #expect(there.contains(moved) && moved.maxX == there.maxX && moved.width == 1_280)
        for lost in [CGRect(x: 4, y: 4, width: 0.5, height: 0.5), CGRect(x: -2, y: 0, width: 0.1, height: 0.1), CGRect(x: 0, y: 0, width: 9, height: 9)] {
            let found = PresentationPlacement.window(lost, on: here)
            #expect(here.contains(found) && found.width >= PresentationPlacement.least.width)
        }
    }

    @Test("The choice is kept, and it is the same in both apps")
    func kept() {
        let defaults = UserDefaults(suiteName: "presentation-place-\(UUID().uuidString)")!
        let one = PresentationPreferences(defaults: defaults), other = PresentationPreferences(defaults: defaults)
        #expect(one.place == .full && one.isDefault)
        one.place = .side; one.sideIsLeft = true; one.sideShare = 0.4; one.windowShare = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
        other.reload()
        #expect(other.place == .side && other.sideIsLeft && other.sideShare == 0.4 && other.windowShare == CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6) && !other.isDefault)
        other.reset()
        #expect(other.place == .full && other.isDefault)
    }

    // MARK: Spread out

    @Test("After the conclusion the windows open by themselves, one by one, and stay")
    func spread() async {
        let model = await Self.model(.spread)
        #expect(model.isPlaying && model.cards.isEmpty && model.show?.isAlone == true && !model.needsRoom)
        for step in 1...3 {
            model.handle(.next)
            #expect(model.cards.map(\.number) == Array(1...step) && model.spoken == model.ideas[step - 1].text)
        }
        let cards = model.cards
        #expect(cards.map(\.window.theme.title) == ["Escolher a transportadora", "Atraso na migração", "Entregas por oficina"])
        model.handle(.next)
        #expect(!model.isPlaying && model.cards == cards && model.hasMore)
        model.showAll()
        #expect(model.layer == .essence && model.cards.count == model.deck.themes.count && Array(model.cards.prefix(3)) == cards && !model.hasMore)
        model.handle(.next)
        #expect(model.isAtEnd && model.needsRoom && model.cards.count == model.deck.themes.count, "the answer does not take them away")
        model.handle(.back)
        model.clear()
        #expect(model.cards.isEmpty && model.family.isEmpty)
    }

    @Test("A window shows its subject whole, a click opens it, and a closed window stays closed")
    func oneCard() async throws {
        let model = await Self.model(.spread)
        model.handle(.next); model.handle(.next)
        let card = try #require(model.cards.last)
        #expect(card.window.isPlain && card.window.beats.map(\.text) == [card.window.theme.line])
        model.closeCard(card)
        #expect(model.cards.map(\.number) == [1])
        model.handle(.next)
        #expect(model.cards.map(\.number) == [1, 3])
        model.openCard(model.cards[0])
        #expect(model.layer == .theme && model.theme?.id == model.cards[0].id && model.needsRoom && model.cards.count == 2)
        model.handle(.close)
        #expect(model.layer == .essence && !model.needsRoom && model.cards.map(\.number) == [1, 3])
        model.replay()
        #expect(model.cards.isEmpty && model.showStep == 0)
    }

    @Test("A text with one subject gives each of its points a window")
    func points() async {
        let answer = """
        {"essencia":"A loja abre mais tarde na segunda.","imagem":null,"temas":[{"titulo":"Horário","frase":"A loja muda o horário.","natureza":"lista","itens":[{"rotulo":"Abertura","valor":"10h","fala":"Na segunda abre às 10h.","linha":1},{"rotulo":"Motivo","valor":"","fala":"O piso vai ser trocado.","linha":2}],"quadro":[],"porque":"","acao":"","linhas":[1,2]}]}
        """
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-place-\(UUID().uuidString)")!)
        preferences.place = .spread; preferences.form = .still
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in answer }, preferences: preferences)
        model.present(PresentationSource(kind: .clipboard, name: "Notas", text: "Na segunda a loja abre às 10h.\nO piso vai ser trocado."))
        await model.work?.value
        #expect(model.cards.map { $0.window.beats.map(\.text) } == [["Na segunda abre às 10h."], ["O piso vai ser trocado."]], "standing still, all of them are there at once")
        model.openCard(model.cards[1])
        #expect(model.layer == .theme && model.spoken == "O piso vai ser trocado.")
    }

    @Test("Changing the place in the middle keeps the subjects and the place in the text")
    func change() async {
        let model = await Self.model(.full, form: .builds)
        model.handle(.next); model.handle(.next)
        #expect(model.showStep == 2 && model.cards.isEmpty)
        model.preferences.place = .spread
        model.placeChanged()
        #expect(model.showStep == 2 && model.cards.count == 2)
        model.preferences.place = .side
        model.placeChanged()
        #expect(model.showStep == 2 && model.cards.isEmpty && model.show?.ideas.count == 3)
        model.showAll()
        #expect(model.layer == .windows)
        model.preferences.place = .spread
        model.placeChanged()
        #expect(model.layer == .essence && model.cards.count == 2)
    }

    // MARK: They make room for each other

    @Test("The size is the one for all of them from the start, so a new window moves the others and changes no words", arguments: areas)
    func room(_ area: CGRect) {
        let top = PresentationPlacement.conclusion(text: 1, on: area), base = PresentationPlacement.tools(PresentationStyle(least: 0.6), on: area)
        for total in 1...7 {
            let all = PresentationPlacement.cards(total, under: top, over: base, on: area)
            for open in 1...total {
                let frames = PresentationPlacement.cards(open, of: total, under: top, over: base, on: area)
                #expect(frames.count == open && frames.allSatisfy { abs($0.width - all[0].width) <= 1 && abs($0.height - all[0].height) <= 1 && area.contains($0) && !$0.intersects(top) && !$0.intersects(base) })
                for (index, frame) in frames.enumerated() { #expect(PresentationPlacement.nearest(frame.offsetBy(dx: 30, dy: -20), in: frames) == index) }
            }
            #expect(PresentationPlacement.start(of: all[0], from: base).size == all[0].size)
        }
        #expect(PresentationPlacement.nearest(.zero, in: []) == nil)
    }

    @Test("A window arrives softly, stays, and can change its mind midway", arguments: [0, 0.22])
    func glide(_ bounce: Double) {
        let from = CGRect(x: 0, y: 0, width: 400, height: 300), goal = CGRect(x: 600, y: 200, width: 500, height: 320)
        var glide = PresentationGlide(from, to: goal, wait: 0.05), last = from, most: CGFloat = 0, time = 0.0
        glide.step(0.04, bounce: bounce)
        #expect(glide.frame == from, "it waits for the push")
        while !glide.isAtRest, time < 3 {
            glide.step(1 / 60, bounce: bounce); time += 1 / 60
            most = max(most, abs(glide.frame.minX - last.minX)); last = glide.frame
            #expect(glide.frame.width <= 500 && glide.frame.minX <= 600 + (bounce > 0 ? 24 : 0))
            if time > 0.15, time < 0.17 { glide.goal = PresentationGlide.numbers(goal.offsetBy(dx: 0, dy: 40)) }
        }
        #expect(glide.frame == goal.offsetBy(dx: 0, dy: 40) && time < 1.5 && most < 90, "\(time) s, \(most) points in one frame")
    }

    // MARK: Text

    @Test("In every window the sentence fits and can be read", arguments: areas)
    func cardText(_ area: CGRect) async throws {
        for text in [1, 1.6] as [CGFloat] {
            let model = await Self.model(.spread, form: .still)
            model.showAll()
            let cards = model.cards, frames = PresentationPlacement.cards(cards.count, under: PresentationPlacement.conclusion(text: text, on: area), over: PresentationPlacement.tools(PresentationStyle(text: text, least: 0.6), on: area), on: area)
            let style = PresentationCardView.style(PresentationStyle(text: text, least: 0.6))
            for card in cards {
                let size = CGSize(width: frames[card.number - 1].width, height: frames[card.number - 1].height - 39), engine = PresentationEngine()
                let screen = PresentationCardView.screen(model, card, model.family)
                for _ in 0..<40 { engine.show(screen, style: style); engine.step(1 / 30, size: size) }
                PresentationStageTests.draw(engine, size)
                if let drawn = engine.drawnCaption, !drawn.text.isEmpty { #expect(drawn.size >= 14 && drawn.text == card.window.theme.line) }
            }
        }
    }

    @Test("In a window and in a column the controls stay on it and apart, and their words can be read")
    func controls() async {
        for size in [PresentationPlacement.least, CGSize(width: 680, height: 890), CGSize(width: 1_000, height: 660), CGSize(width: 900, height: 44)] {
            let model = await Self.model(size.height == 44 ? .spread : .window)
            for text in [0.8, 1, 1.4] as [CGFloat] {
                let isTools = size.height == 44, plain = PresentationStyle(text: text, least: 0.6), style = isTools ? plain.forTools : plain
                let size = isTools ? PresentationPlacement.tools(plain, on: Self.areas[0]).size : size, layout = PresentationLayout(size: size, style: style)
                for open in isTools ? [false] : [false, true] {
                    if open { model.open(0) } else { model.handle(.shallower) }
                    let controls = PresentationStageView.controls(model, layout, style)
                    let frames = [layout.close] + Array(controls.buttons.values) + controls.others
                    #expect(controls.buttons[.go] != nil && controls.buttons[.answer] != nil && PresentationStageView.size(layout) >= 11)
                    for (index, frame) in frames.enumerated() {
                        #expect(CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(size) \(text) \(open) \(frame)")
                        #expect(!frames[..<index].contains { $0.insetBy(dx: 1, dy: 1).intersects(frame) }, "\(size) \(text) \(open)")
                    }
                }
            }
        }
    }

    // MARK: Pictures for review

    @Test("Draws the places for review", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PLACE_RENDERS"] != nil))
    func renders() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_PLACE_RENDERS"]!)
        func picture(_ view: some View, _ size: CGSize) async throws -> NSImage {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)), bounds = NSRect(origin: .zero, size: size)
            host.sizingOptions = []
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: bitmap)
            let image = NSImage(size: size)
            image.addRepresentation(bitmap)
            return image
        }
        func stage(_ model: PresentationStageModel, _ size: CGSize, _ part: PresentationStageView.Part = .all) async throws -> NSImage {
            let engine = PresentationEngine(), style = PresentationStageView.style(model.preferences.style(global: 1), part), layout = PresentationLayout(size: size, style: style)
            let screen = model.screen(others: PresentationStageView.controls(model, layout, style).others)
            for _ in 0..<240 { engine.show(screen, style: style); engine.step(1 / 60, size: size) }
            return try await picture(PresentationStageView(model: model, engine: engine, part: part), size)
        }
        func save(_ image: NSImage, _ name: String) throws {
            let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        for (name, area) in zip(["laptop", "grande", "alta", "pequena"], Self.areas) {
            for (kind, more) in [("3", false), ("todos", true)] {
                let model = await Self.model(.spread, form: .still, image: try PresentationStageTests.chart())
                if more { model.showAll() }
                let top = PresentationPlacement.conclusion(text: 1, on: area), family = model.family
                let base = PresentationPlacement.tools(model.preferences.style(global: 1), on: area)
                let frames = PresentationPlacement.cards(family.count, under: top, over: base, on: area), canvas = NSImage(size: area.size)
                var parts = [(top, try await stage(model, top.size, .page)), (base, try await picture(PresentationStageView(model: model, part: .tools), base.size))]
                for card in model.cards {
                    let frame = frames[card.number - 1], engine = PresentationEngine(), screen = PresentationCardView.screen(model, card, family)
                    for _ in 0..<240 { engine.show(screen, style: PresentationCardView.style(model.preferences.style(global: 1))); engine.step(1 / 60, size: CGSize(width: frame.width, height: frame.height - 39)) }
                    parts.append((frame, try await picture(PresentationCardView(model: model, card: card, family: family, engine: engine) {}, frame.size)))
                }
                canvas.lockFocus()
                NSColor(white: 0.35, alpha: 1).setFill()
                CGRect(origin: .zero, size: area.size).fill()
                for (frame, image) in parts { image.draw(in: frame.offsetBy(dx: -area.minX, dy: -area.minY)) }
                canvas.unlockFocus()
                try save(canvas, "espalhadas-\(name)-\(kind)")
            }
        }
        for (name, size) in [("janela", CGSize(width: 937, height: 658)), ("minima", PresentationPlacement.least), ("coluna", CGSize(width: 575, height: 890))] {
            for form in [PresentationPreferences.Form.farol, .builds, .windows] {
                let model = await Self.model(.window, form: form)
                if form != .windows { model.handle(.next); model.handle(.next) }
                try save(try await stage(model, size), "\(name)-\(form.rawValue)-1")
                if form == .windows { model.handle(.next); try save(try await stage(model, size), "\(name)-\(form.rawValue)-2") }
                if form == .farol {
                    model.open(0)
                    try save(try await stage(model, size), "\(name)-assunto")
                    model.handle(.deeper)
                    try save(try await stage(model, size), "\(name)-origem")
                    model.handle(.close); model.handle(.close)
                    model.handle(.settings)
                    try save(try await stage(model, size), "\(name)-leitura")
                    model.panel = nil
                    let last = await PresentationStageTests.answered()
                    last.preferences.place = .window
                    last.finish()
                    try save(try await stage(last, size), "\(name)-fim")
                }
            }
        }
    }
}
