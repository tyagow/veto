import AppKit
import CoreGraphics
import Foundation
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool
import SwiftUI
import Testing

/// The camera over the picture. Every picture here is drawn by the test.
@Suite("Presentation picture", .serialized)
@MainActor
struct PresentationPictureTests {
    private static func word(_ text: String, _ x: CGFloat, _ y: CGFloat, line: Int, width: CGFloat = 0.08) -> PresentationSight.Word {
        .init(text: text, box: CGRect(x: x, y: y, width: width, height: 0.04), line: line)
    }

    private static func near(_ a: CGFloat?, _ b: CGFloat) -> Bool { a.map { abs($0 - b) < 0.001 } ?? false }

    private static func png(_ size: CGSize, _ paint: @escaping (NSRect) -> Void) throws -> Data {
        let image = NSImage(size: size, flipped: false) { paint($0); return true }
        let tiff = try #require(image.tiffRepresentation), bitmap = try #require(NSBitmapImageRep(data: tiff))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    /// A hill, a sky and a ball: no word at all.
    private static func photo() throws -> Data {
        try png(CGSize(width: 1200, height: 800)) { rect in
            NSGradient(starting: .systemTeal, ending: .white)?.draw(in: rect, angle: 90)
            NSColor.systemGreen.setFill(); NSBezierPath(ovalIn: NSRect(x: -200, y: -500, width: 1700, height: 800)).fill()
            NSColor.systemRed.setFill(); NSBezierPath(ovalIn: NSRect(x: 520, y: 220, width: 260, height: 260)).fill()
        }
    }

    private static func model(_ image: Data, _ answer: String = PresentationStageTests.answer) async -> PresentationStageModel {
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-picture-\(UUID().uuidString)")!)
        preferences.form = .windows
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in answer }, preferences: preferences)
        model.present(PresentationSource(kind: .clipboard, name: "imagem", text: "", image: image))
        await model.work?.value
        await model.sightWork?.value
        return model
    }

    private static func run(_ engine: PresentationEngine, _ model: PresentationStageModel, _ seconds: Double, style: PresentationStyle = PresentationStyle(),
                            _ size: CGSize = PresentationStageTests.screens[0], each: () -> Void = {}) {
        let screen = model.screen(others: [])
        for _ in 0..<Int(seconds * 60) {
            engine.show(screen, style: style)
            engine.step(1 / 60, size: size)
            each()
        }
    }

    // MARK: Finding

    @Test("The names and numbers of a chart are found where they are written")
    func finds() async throws {
        let look = try #require(PresentationLook(try PresentationStageTests.chart()))
        let sight = await PresentationSight.read(try #require(look.pixels))
        #expect(!sight.isPhoto && sight.subject == nil)
        for (index, bar) in [("Norte", "120"), ("Sul", "310"), ("Leste", "190"), ("Oeste", "75")].enumerated() {
            let place = try #require(sight.place(of: PresentationItem(label: bar.0, value: bar.1)), "\(bar.0) \(sight.words.map(\.text))")
            let middle = (CGFloat(80 + index * 200) + 60) / 900
            #expect(abs(place.midX - middle) < 0.05, "\(bar.0) at \(place)")
            #expect(place.width > 0.11 && place.width < 0.22, "about as wide as the bar, and never over the next one: \(place)")
            #expect(place.minY >= 0 && place.maxY <= 1 && place.maxY > 0.88, "the name is under the bar: \(place)")
        }
        #expect(sight.place(of: PresentationItem(label: "Centro", value: "400")) == nil)
    }

    @Test("A doubt shows the whole picture, never a wrong place")
    func doubts() {
        // A table: the same number in two rows, a name that is also in the title, and a scale.
        let sight = PresentationSight(words: [
            Self.word("Vendas", 0.1, 0.05, line: 0), Self.word("Sul", 0.2, 0.05, line: 0),
            Self.word("Norte", 0.1, 0.3, line: 1), Self.word("75", 0.6, 0.3, line: 2),
            Self.word("Sul", 0.1, 0.5, line: 3), Self.word("75", 0.6, 0.5, line: 4),
            Self.word("Total", 0.1, 0.7, line: 5), Self.word("R$", 0.6, 0.7, line: 6), Self.word("1.250,00", 0.69, 0.7, line: 6),
            Self.word("Meta", 0.1, 0.9, line: 7), Self.word("Meta", 0.8, 0.12, line: 8), Self.word("100", 0.02, 0.62, line: 9),
        ])
        func place(_ label: String, _ value: String = "") -> CGRect? { sight.place(of: PresentationItem(label: label, value: value)) }
        #expect(Self.near(place("Norte", "75")?.midY, 0.32), "the number in the same row")
        #expect(Self.near(place("Sul", "75")?.midY, 0.52))
        #expect(place("sul")?.minY == 0.5, "the label, not the title that has the same word")
        #expect(Self.near(place("TOTAL:", "R$1.250,00")?.maxX, 0.77))
        #expect(place("Valor somado", "R$ 1.250,00")?.minX == 0.6, "a value with a unit says itself what it is")
        #expect(place("Meta") == nil, "two places")
        #expect(Self.near(place("Norte", "75 | 999")?.width, 0.58) && Self.near(place("Total", "R$ 1.250,00 | 75")?.height, 0.04), "the row of a table")
        #expect(place("Oeste", "100") == nil, "a bare number can be a mark of the scale")
        #expect(Self.near(place("Norte", "999")?.width, 0.08), "only the name is there")
        #expect(place("Nor", "") == nil && place("", "") == nil)
        #expect(PresentationSight.plain("-12%") != PresentationSight.plain("12%") && PresentationSight.plain("3,5") != PresentationSight.plain("35"))
    }

    // MARK: Moving

    @Test("One sentence for each thing that was read, after the whole picture")
    func beats() async throws {
        let model = await Self.model(try PresentationStageTests.chart())
        let theme = try #require(model.deck.themes.first)
        #expect(theme.nature == .imagem && model.beats(of: theme).map(\.item) == [nil, 0, 1, 2, 3])
        #expect(model.beats(of: theme).dropFirst().map(\.text) == ["Norte: 120", "Sul: 310", "Leste: 190", "Oeste: 75"])
    }

    @Test("The camera goes to what is said, stops there, and the sentence never moves", arguments: PresentationStageTests.screens)
    func travels(_ size: CGSize) async throws {
        let model = await Self.model(try PresentationStageTests.chart()), engine = PresentationEngine(), id = try #require(model.deck.themes.first?.id)
        #expect(model.hasSight)
        model.open(id)
        Self.run(engine, model, 3, size)
        let drawing = try #require(engine.drawing(of: id) as? PresentationPictureDrawing)
        #expect(drawing.camera == (0.5, 0.5, 1), "the whole picture first")
        var places: Set<String> = [], seen: [CGFloat] = []
        for beat in 1...4 {
            model.open(id, beat: beat)
            Self.run(engine, model, 0.4, size)
            #expect(!drawing.isStill, "it travels")
            Self.run(engine, model, 2, size)
            #expect(drawing.isStill, "it stands still while the sentence is read")
            let camera = drawing.camera, place = try #require(drawing.place(beat - 1)), half = 0.5 / camera.zoom
            #expect(camera.zoom >= 1 && camera.zoom <= 3)
            #expect(camera.zoom > 1.3 || place.height > 0.5, "only the tall bar needs the whole picture: \(place)")
            #expect(place.minX >= camera.x - half - 0.001 && place.maxX <= camera.x + half + 0.001, "the place is inside the frame")
            #expect(place.minY >= camera.y - half - 0.001 && place.maxY <= camera.y + half + 0.001)
            #expect(camera.x - half >= -0.001 && camera.x + half <= 1.001 && camera.y - half >= -0.001 && camera.y + half <= 1.001)
            seen.append(camera.x)
            PresentationStageTests.draw(engine, size)
            let caption = try #require(engine.drawnCaption)
            places.insert("\(caption.at) \(caption.size)")
        }
        #expect(seen == seen.sorted() && seen.first! < seen.last!)
        #expect(places.count == 1, "\(places)")
        model.open(id, beat: 0)
        Self.run(engine, model, 3, size)
        #expect(drawing.camera == (0.5, 0.5, 1) && drawing.isStill, "and back to the whole picture")
    }

    @Test("Without motion the whole picture stays, and only the mark changes")
    func withoutMotion() async throws {
        let model = await Self.model(try PresentationStageTests.chart()), engine = PresentationEngine(), id = try #require(model.deck.themes.first?.id)
        for motion in [PresentationPreferences.Motion.soft, .still] {
            var style = PresentationStyle()
            style.motion = motion
            for beat in 0...4 {
                model.open(id, beat: beat)
                Self.run(engine, model, 0.05, style: style) {
                    let drawing = engine.drawing(of: id) as? PresentationPictureDrawing
                    #expect(drawing?.camera.zoom == 1 && drawing?.isStill == true)
                }
            }
        }
    }

    @Test("A picture with no words is shown whole, and nothing is pointed at")
    func photos() async throws {
        let model = await Self.model(try Self.photo()), engine = PresentationEngine(), id = try #require(model.deck.themes.first?.id)
        #expect(model.look?.sight?.isPhoto == true)
        model.open(id, beat: 2)
        Self.run(engine, model, 8)
        let drawing = try #require(engine.drawing(of: id) as? PresentationPictureDrawing)
        #expect(drawing.place(1) == nil && drawing.camera == (0.5, 0.5, 1) && drawing.isStill)
        PresentationStageTests.draw(engine, PresentationStageTests.screens[0])
    }

    @Test("Closing forgets what was found, also when it arrives late")
    func forgets() async throws {
        let model = await Self.model(try PresentationStageTests.chart())
        #expect(model.look?.sight != nil)
        model.clear()
        #expect(model.look == nil && !model.hasSight && model.sightWork == nil)
        model.present(PresentationSource(kind: .clipboard, name: "imagem", text: "", image: try PresentationStageTests.chart()))
        let late = model.sightWork
        model.clear()
        await late?.value
        #expect(model.look == nil && !model.hasSight)
    }

    /// An invented chart and an invented table, read by the real private model and found by this Mac.
    @Test("What the private model reads is found in the picture", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PRESENTATION_LIVE"] != nil))
    func live() async throws {
        let table = try Self.png(CGSize(width: 1100, height: 620)) { rect in
            NSColor.white.setFill(); rect.fill()
            let rows = [["Serviço", "Prazo", "Preço"], ["Troca de óleo", "1 dia", "R$ 240,00"], ["Freios", "2 dias", "R$ 890,00"], ["Suspensão", "4 dias", "R$ 1.750,00"], ["Pintura", "9 dias", "R$ 3.200,00"]]
            for (row, cells) in rows.enumerated() {
                for (column, text) in cells.enumerated() {
                    (text as NSString).draw(at: NSPoint(x: 60 + column * 360, y: 520 - row * 110), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
                }
            }
        }
        for image in [try PresentationStageTests.chart(), table] {
            let deck = try await PresentationPlanner().plan(PresentationSource(kind: .clipboard, name: "imagem", text: "", image: image)) { _ in }
            let look = try #require(PresentationLook(image)), theme = try #require(deck.themes.first { $0.nature == .imagem })
            let sight = await PresentationSight.read(try #require(look.pixels))
            let found = theme.items.filter { sight.place(of: $0) != nil }.count
            print("LIVE picture:", theme.beats(.sentence).map(\.text), "| found", found, "of", theme.items.count,
                  theme.items.map { item in sight.place(of: item).map { String(format: "%@ %.2f,%.2f %.2fx%.2f", item.label, $0.minX, $0.minY, $0.width, $0.height) } ?? "\(item.label): -" })
            #expect(found * 2 >= theme.items.count && found > 0)
        }
    }

    // MARK: Pictures for review

    @Test("Draws the camera for review", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PICTURE_RENDERS"] != nil))
    func renders() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_PICTURE_RENDERS"]!)
        func save(_ name: String, _ engine: PresentationEngine, _ model: PresentationStageModel, _ size: CGSize) throws {
            let renderer = ImageRenderer(content: Canvas { context, _ in engine.draw(in: context) }.frame(width: size.width, height: size.height))
            renderer.scale = 0.6
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
        if ProcessInfo.processInfo.environment["MINIBOX_PICTURE_FILM"] != nil {
            let model = await Self.model(try PresentationStageTests.chart()), engine = PresentationEngine(), id = try #require(model.deck.themes.first?.id), size = PresentationStageTests.screens[0]
            model.handle(.next)
            Self.run(engine, model, 2, size)
            var frame = 0
            for (beat, frames) in [(0, 54), (1, 66), (2, 66), (3, 66), (4, 75)] {
                model.open(id, beat: beat)
                for _ in 0..<frames {
                    for _ in 0..<2 { engine.show(model.screen(others: []), style: PresentationStyle()); engine.step(1 / 60, size: size) }
                    try save(String(format: "film-%04d", frame), engine, model, size)
                    frame += 1
                }
            }
            return
        }
        for (name, image) in [("grafico", try PresentationStageTests.chart()), ("foto", try Self.photo())] {
            for (index, size) in PresentationStageTests.screens.enumerated() {
                let model = await Self.model(image), engine = PresentationEngine(), id = try #require(model.deck.themes.first?.id)
                model.handle(.next)
                Self.run(engine, model, 2, size)
                model.open(id)
                Self.run(engine, model, 1.2, size)
                try save("\(name)-\(index)-0a", engine, model, size)
                Self.run(engine, model, 7, size)
                try save("\(name)-\(index)-0b", engine, model, size)
                for beat in 1...2 {
                    model.open(id, beat: beat)
                    for step in 1...4 {
                        Self.run(engine, model, step == 4 ? 2 : 0.2, size)
                        try save("\(name)-\(index)-\(beat)\(step)", engine, model, size)
                    }
                }
            }
        }
    }
}
