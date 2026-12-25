import AppKit
@testable import MiniBoxCore
@testable import MiniBoxPresentation
import SwiftUI
import Testing

/// While an answer arrives the stage is drawn again many times. What is the same before and after one update must not
/// change on the way: a page that goes dark and comes back looks like it is loading again. Invented content only.
@Suite("The stage never blinks while it fills", .serialized)
@MainActor
struct PresentationFlickerTests {
    private static let size = CGSize(width: 1_600, height: 1_000)

    private final class NoVoice: PresentationVoice {
        override func say(_ text: String, then finished: @escaping () -> Void) -> Bool { false }
        override func stop() {}
        override func pause() {}
        override func goOn() {}
    }

    private static func pixels(_ engine: PresentationEngine) throws -> [UInt8] {
        let renderer = ImageRenderer(content: Canvas { context, _ in engine.draw(in: context) }.frame(width: size.width, height: size.height))
        renderer.scale = 0.2
        let image = try #require(renderer.cgImage), width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let made = bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        try #require(made).draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    /// How many points of the page are the same before and after, and still changed on the way.
    private static func blinks(_ before: [UInt8], _ frames: [[UInt8]], _ after: [UInt8]) -> Int {
        func apart(_ a: [UInt8], _ b: [UInt8], _ at: Int) -> Int { (0..<3).map { abs(Int(a[at + $0]) - Int(b[at + $0])) }.max() ?? 0 }
        return stride(from: 0, to: before.count, by: 4).count { at in apart(before, after, at) < 6 && frames.contains { apart($0, before, at) > 24 } }
    }

    /// Each thing that can change on the stage while the reader only looks: the conclusion, each subject, the end of the
    /// answer, and each step of what plays by itself.
    private static func updates(_ model: PresentationStageModel, _ send: (String) async -> Void, _ finish: () async -> Void, each: (String) throws -> Void) async throws {
        let answer = PresentationStageTests.answer
        try each("lendo")
        await send(String(answer[..<answer.range(of: "\"imagem\"")!.lowerBound]))
        try each("conclusão")
        var from = answer.startIndex, count = 0
        while let next = answer.range(of: "{\"titulo\"", range: from..<answer.endIndex) {
            if count > 0 { await send(String(answer[..<next.lowerBound])); try each("assunto \(count)") }
            count += 1
            from = next.upperBound
        }
        await finish()
        try each("pronto")
        if model.isShowing { for step in 1...4 { model.handle(.next); try each("passo \(step)") } }
        model.open(1)
        try each("assunto aberto")
        for beat in 1...2 { model.handle(.next); try each("frase \(beat)") }
    }

    @Test("What stays on the page does not blink when something arrives", arguments: PresentationPreferences.Form.allCases, [PresentationPreferences.Place.full, .spread])
    func still(_ form: PresentationPreferences.Form, _ place: PresentationPreferences.Place) async throws {
        let preferences = PresentationPreferences(defaults: UserDefaults(suiteName: "presentation-flicker-\(UUID().uuidString)")!)
        preferences.form = form
        preferences.place = place
        #expect(preferences.motion == .soft, "this is what a reader who changed nothing sees")
        let (parts, gate) = AsyncStream<String>.makeStream()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, onPartial in
            for await part in parts { onPartial(part) }
            return PresentationStageTests.answer
        }, preferences: preferences, voice: NoVoice())
        model.present(PresentationSource(kind: .clipboard, name: "Notas", text: PresentationStageTests.text, image: nil))
        let engine = PresentationEngine(), style = preferences.style(global: 1)
        var before: [UInt8]?, found: [String] = []
        func send(_ part: String) async {
            let old = model.deck
            gate.yield(part)
            for _ in 0..<2_000 where model.deck == old { try? await Task.sleep(for: .milliseconds(1)) }
        }
        try await Self.updates(model, send, { gate.finish(); await model.work?.value }) { name in
            // The app also makes the screen once for each change, not for each frame.
            let screen = model.screen(others: [])
            var frames: [[UInt8]] = []
            for index in 0..<90 {
                engine.show(screen, style: style)
                engine.step(1 / 60, size: Self.size)
                if index < 24, index % 3 == 0 { frames.append(try Self.pixels(engine)) }
            }
            let after = try Self.pixels(engine)
            if let before {
                let count = Self.blinks(before, frames, after)
                // Where one sentence takes the place of another, some points have ink in both: less than 1% of the
                // page. When everything blinked it was 7% to 17%.
                if count * 100 > after.count / 4 { found.append("\(name): \(count)") }
            }
            before = after
        }
        #expect(found.isEmpty, "\(form) \(place): \(found.joined(separator: ", "))")
    }
}
