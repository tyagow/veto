import AppKit
import CoreImage
import MiniBoxCore
import SwiftUI
@preconcurrency import Vision

/// The words that are written in a picture and where each one is. Boxes go from 0 to 1, from the top left corner.
struct PresentationSight: Sendable {
    struct Word: Equatable, Sendable { var text: String; var box: CGRect; var line: Int }

    var words: [Word] = []
    /// What stands in front, in the size of the picture. Only looked for in a photo.
    var subject: CGImage?

    /// Nearly no words: nothing can be pointed at, so the picture moves as a whole.
    var isPhoto: Bool { words.count < 4 }

    /// Reads the picture on this Mac. Nothing is stored or sent.
    static func read(_ image: CGImage) async -> PresentationSight {
        var sight = await MiniBoxVision.run { words(in: image) }
        if sight.isPhoto, !Task.isCancelled { sight.subject = await MiniBoxVision.run { subject(of: image) } }
        return sight
    }

    private static func words(in image: CGImage) -> PresentationSight {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["pt-BR", "en-US"]
        // A correction would change names and numbers that have to be found as they are written.
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var sight = PresentationSight()
        for (line, observation) in (request.results ?? []).enumerated() {
            guard let text = observation.topCandidates(1).first else { continue }
            for piece in text.string.split(whereSeparator: \.isWhitespace) {
                guard let box = try? text.boundingBox(for: piece.startIndex..<piece.endIndex)?.boundingBox else { continue }
                sight.words.append(Word(text: String(piece), box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height), line: line))
            }
        }
        return sight
    }

    private static func subject(of image: CGImage) -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: image)
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let cut = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false) else { return nil }
        let picture = CIImage(cvPixelBuffer: cut)
        return CIContext().createCGImage(picture, from: picture.extent)
    }

    // MARK: Finding what was read

    /// Where the picture says this item. Nil when it is not there, or when it could be in more than one place:
    /// the whole picture is better than a wrong place.
    func place(of item: PresentationItem) -> CGRect? {
        // "1 dia | R$ 240,00" is a row of a table: the place is the name and every cell that is found next to it.
        let cells = item.value.split { "|;".contains($0) }.map { PresentationItem(label: item.label, value: String($0)) }
        guard cells.count > 1, !item.label.isEmpty else { return place(label: item.label, value: item.value) }
        return cells.compactMap { place(label: $0.label, value: $0.value) }.reduce(nil) { $0?.union($1) ?? $1 }
    }

    private func place(label: String, value: String) -> CGRect? {
        let labels = places(of: label), values = places(of: value)
        let pairs = labels.flatMap { label in values.compactMap { value in Self.gap(label.box, value.box).map { (box: around(label.box, value.box), gap: $0) } } }
            .sorted { $0.gap < $1.gap }
        if let best = pairs.first {
            let isAlone = pairs.dropFirst().allSatisfy { $0.gap > best.gap * 1.3 + 0.01 || $0.box == best.box }
            if isAlone { return best.box }
        }
        if let label = Self.only(labels) { return label }
        // A bare number can also be a mark of a scale. With a unit it says itself what it is.
        guard labels.isEmpty, value.contains(where: \.isLetter) || value.contains(where: { "%$€£".contains($0) }) else { return nil }
        return Self.only(values)
    }

    private struct Found { var box: CGRect; var isWholeLine: Bool }

    /// The one place, or the one that is a label of its own when the same words are also inside a longer line.
    private static func only(_ found: [Found]) -> CGRect? {
        if found.count == 1 { return found[0].box }
        let alone = found.filter(\.isWholeLine)
        return alone.count == 1 ? alone[0].box : nil
    }

    /// Both boxes and what stands between them. A name under a bar and the number over it are narrower than the bar, so
    /// the place grows to the sides, but never to half of the way to the next name.
    private func around(_ label: CGRect, _ value: CGRect) -> CGRect {
        let both = label.union(value)
        guard both.height - label.height - value.height > 2 * label.height else { return both }
        let row = words.map(\.box).filter { min($0.maxY, label.maxY) - max($0.minY, label.minY) > 0.4 * min($0.height, label.height) }
        let free = row.compactMap { $0.minX >= label.maxX ? $0.minX - label.maxX : $0.maxX <= label.minX ? label.minX - $0.maxX : nil }.min() ?? 0
        return both.union(label.insetBy(dx: -0.4 * free, dy: 0)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// How far apart two boxes are when they share a row or a column, or nearly touch. Nil when they have nothing to do with each other.
    private static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat? {
        let x = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX)), y = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
        let sharesColumn = min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.4 * min(a.width, b.width)
        let sharesRow = min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.4 * min(a.height, b.height)
        guard sharesColumn || sharesRow || hypot(x, y) < 0.04 else { return nil }
        return hypot(x, y)
    }

    /// Every run of words in one line that says exactly this text.
    private func places(of text: String) -> [Found] {
        let wanted = Self.plain(text)
        guard !wanted.isEmpty else { return [] }
        var found: [Found] = []
        for start in words.indices {
            var run = "", end = start
            while end < words.count, words[end].line == words[start].line, run.count < wanted.count {
                run += Self.plain(words[end].text)
                end += 1
            }
            guard run == wanted, !Self.plain(words[start].text).isEmpty else { continue }
            let box = words[start..<end].map(\.box).reduce(words[start].box) { $0.union($1) }
            let starts = start == 0 || words[start - 1].line != words[start].line
            found.append(Found(box: box, isWholeLine: starts && (end == words.count || words[end].line != words[start].line)))
        }
        return found
    }

    /// Letters and digits only, so "R$ 23,10" is found as "R$23,10" and a dot at the end does not matter. A minus and a
    /// decimal mark between digits change the number, so they stay.
    static func plain(_ text: String) -> String {
        let folded = Array(text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased())
        return String(folded.indices.compactMap { index -> Character? in
            let character = folded[index]
            if character.isLetter || character.isNumber || "%$€£+".contains(character) { return character }
            guard index + 1 < folded.count, folded[index + 1].isNumber else { return nil }
            if "-−".contains(character) { return index == 0 || !(folded[index - 1].isNumber || folded[index - 1].isLetter) ? "-" : nil }
            return ".,".contains(character) && index > 0 && folded[index - 1].isNumber ? "," : nil
        })
    }
}

/// One picture of the source, and what this Mac found in it. The words arrive a moment after the picture.
@MainActor
final class PresentationLook {
    let image: NSImage
    let pixels: CGImage?
    var sight: PresentationSight?

    init?(_ data: Data) {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        self.image = image
        pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

// MARK: - Drawing

/// A camera over the picture. The frame stands still. Inside it the camera goes to what the sentence says, and stops.
final class PresentationPictureDrawing: PresentationDrawing {
    private let look: PresentationLook
    private let picture: Image
    private var subject: Image?
    private var places: [CGRect?]?
    /// The middle of what the camera sees, and how close it is. Closeness is a logarithm, so near and far feel the same.
    private var x = PresentationPictureDrawing.weight(0.5), y = PresentationPictureDrawing.weight(0.5), near = PresentationPictureDrawing.weight(0)
    /// The light on the place, which travels with the camera.
    private var lightX = PresentationPictureDrawing.weight(0.5), lightY = PresentationPictureDrawing.weight(0.5)
    private var lightW = PresentationPictureDrawing.weight(1), lightH = PresentationPictureDrawing.weight(1)
    private var lit = PresentationWeight(0, 60, 15.5)

    private static func weight(_ value: CGFloat) -> PresentationWeight { PresentationWeight(value, 34, 11.6) }

    init(_ theme: PresentationTheme, _ look: PresentationLook) {
        self.look = look
        picture = look.pixels.map { Image(decorative: $0, scale: 1) } ?? Image(nsImage: look.image)
        super.init(theme)
    }

    /// Where the camera is, for the test that it stops.
    var camera: (x: CGFloat, y: CGFloat, zoom: CGFloat) { (x.x, y.x, exp(near.x)) }
    var isStill: Bool { [x, y, near, lightX, lightY, lightW, lightH, lit].allSatisfy { $0.x == $0.to && $0.v == 0 } }

    func place(_ item: Int) -> CGRect? {
        if places == nil, let sight = look.sight { places = items.map(sight.place) }
        return places.flatMap { $0.indices.contains(item) ? $0[item] : nil }
    }

    static func frame(_ size: CGSize, in area: CGRect) -> CGRect {
        let scale = min(area.width / size.width, area.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: area.midX - fitted.width / 2, y: area.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    /// Close enough to read, far enough to see what is around it. Never so close that the picture gets blurred.
    static func zoom(on place: CGRect, frame: CGSize, pixels: CGFloat) -> CGFloat {
        let fits = min(1 / max(0.001, place.width * 1.35), 1 / max(0.001, place.height * 1.45))
        let sharp = max(1.5, pixels * 1.3 / max(1, frame.width))
        let zoom = min(fits, sharp, 3)
        return zoom < 1.15 ? 1 : zoom
    }

    override func step(_ m: PresentationMoment) {
        let place = m.isOpen ? self.place(m.item) : nil
        if let place {
            let frame = Self.frame(look.image.size, in: m.home)
            let zoom = m.still ? 1 : Self.zoom(on: place, frame: frame.size, pixels: CGFloat(look.pixels?.width ?? 0))
            // The edge of the picture never comes inside the frame.
            let half = 0.5 / zoom
            x.to = presentationClamp(place.midX, half, 1 - half)
            y.to = presentationClamp(place.midY, half, 1 - half)
            near.to = log(zoom)
            (lightX.to, lightY.to, lightW.to, lightH.to) = (place.midX, place.midY, place.width, place.height)
            if lit.x < 0.02 { (lightX.x, lightY.x, lightW.x, lightH.x) = (place.midX, place.midY, place.width, place.height) }
        } else {
            (x.to, y.to, near.to) = (0.5, 0.5, 0)
        }
        // The light waits until the camera is nearly there. Between two places it stays on and goes along.
        lit.to = place == nil ? 0 : lit.to == 1 || m.still || abs(near.x - near.to) < 0.12 ? 1 : 0
        for path in [\.x, \.y, \.near, \.lightX, \.lightY, \.lightW, \.lightH, \.lit] as [ReferenceWritableKeyPath<PresentationPictureDrawing, PresentationWeight>] { self[keyPath: path].step(m.dt, still: m.still) }
    }

    override func draw(_ pen: PresentationPen, _ m: PresentationMoment) {
        let frame = Self.frame(look.image.size, in: m.area), shape = Path(roundedRect: frame, cornerRadius: MiniBoxTheme.Radius.floating * m.u)
        // A photo opens a little closer, its subject closer still, and both settle on the whole picture.
        let isPhoto = look.sight?.isPhoto == true
        let drift = isPhoto && m.isOpen && !m.still ? 1 - presentationRamp(m.age, 0.2, 6) : 0
        // The edge may not come inside the frame: while the spring swings it is held there too.
        let zoom = max(1, exp(near.x)) * (1 + 0.1 * drift), half = 0.5 / zoom
        let center = CGPoint(x: presentationClamp(x.x, half, 1 - half), y: presentationClamp(y.x, half, 1 - half))
        func seen(_ rect: CGRect) -> CGRect {
            CGRect(x: frame.midX + (rect.minX - center.x) * frame.width * zoom, y: frame.midY + (rect.minY - center.y) * frame.height * zoom,
                   width: rect.width * frame.width * zoom, height: rect.height * frame.height * zoom)
        }
        let inside = pen.clipped(shape), whole = seen(CGRect(x: 0, y: 0, width: 1, height: 1))
        inside.context.draw(picture, in: whole)
        if drift > 0.001, let subject = cutout() {
            inside.context.draw(subject, in: whole.insetBy(dx: -whole.width * 0.025 * drift, dy: -whole.height * 0.025 * drift))
        }
        if lit.x > 0.004 {
            let around = 12 * m.u, box = seen(CGRect(x: lightX.x - lightW.x / 2, y: lightY.x - lightH.x / 2, width: lightW.x, height: lightH.x))
                .insetBy(dx: -around, dy: -around).intersection(frame.insetBy(dx: 5 * m.u, dy: 5 * m.u))
            if !box.isNull {
                let ring = Path(roundedRect: box, cornerRadius: min(14 * m.u, min(box.width, box.height) / 2), style: .continuous)
                var rest = Path(frame); rest.addPath(ring)
                // On the way it passes over things the sentence does not say: it only opens where it stops.
                let way = abs(lightX.x - lightX.to) + abs(lightY.x - lightY.to) + abs(lightW.x - lightW.to) + abs(lightH.x - lightH.to)
                let there = 1 - presentationRamp(way, 0.015, 0.14)
                inside.faded(lit.x * 0.42).context.fill(rest, with: .color(.black), style: FillStyle(eoFill: true))
                inside.faded(lit.x * 0.42 * (1 - there)).fill(ring, .black)
                // Two lines, so it is seen on a light picture and on a dark one.
                inside.faded(lit.x * there).stroke(ring, .black, 9 * m.u)
                inside.faded(lit.x * there).stroke(ring, pen.palette.now.color, 5 * m.u)
            }
        }
        if !isPhoto, !m.still, m.isOpen, m.age < 2, lit.x < 0.01 {
            let x = frame.minX + frame.width * (m.age - 0.4) / 1.2, width = frame.width * 0.22
            inside.faded(0.35).context.fill(Path(CGRect(x: x - width, y: frame.minY, width: width, height: frame.height)), with: .linearGradient(
                Gradient(colors: [pen.palette.now.color.opacity(0), pen.palette.now.color]), startPoint: CGPoint(x: x - width, y: 0), endPoint: CGPoint(x: x, y: 0)))
        }
        pen.stroke(shape, pen.ink, 5 * m.u)
    }

    private func cutout() -> Image? {
        if subject == nil { subject = look.sight?.subject.map { Image(decorative: $0, scale: 1) } }
        return subject
    }
}
