import SwiftUI
import AppKit
import Testing
@testable import MiniBoxCore

enum VetoFlickerProbe {
    static func pixels(_ image: CGImage) throws -> [UInt8] {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    static func blinks(_ before: [UInt8], _ frames: [[UInt8]], _ after: [UInt8]) -> Int {
        func apart(_ a: [UInt8], _ b: [UInt8], _ i: Int) -> Int {
            max(abs(Int(a[i]) - Int(b[i])), abs(Int(a[i+1]) - Int(b[i+1])), abs(Int(a[i+2]) - Int(b[i+2])))
        }
        return stride(from: 0, to: before.count, by: 4).count { at in
            apart(before, after, at) < 6 && frames.contains { apart($0, before, at) > 24 }
        }
    }
}

@MainActor
final class VetoTestWindow {
    let window: NSPanel
    let host: NSHostingView<AnyView>
    let log = VetoProbeLog()
    // Read the laid-out glyphs, including the actual ellipsis SwiftUI adds to a shortened label.
    private final class Labels { var cuts: [CGPoint] = [] }
    private let labels = Labels()
    let layout: VetoSheetLayout
    let scale: CGFloat
    let folder: String
    let dark: Bool
    var menu = false
    /// The card beside the dot has no header or footer: its whole area is one region.
    var card = false
    private(set) var comparisons = 0
    private(set) var shift: CGFloat = 0

    init<V: View>(_ content: V, screen: CGSize, form: VetoSheetForm, scale: CGFloat, dark: Bool, size proposed: CGSize? = nil, singleColumn: Bool = false,
                     wait: VetoWaitMotion = .still) {
        self.scale = scale
        self.dark = dark
        let size = proposed ?? form.size(on: screen, text: scale)
        let rect = CGRect(x: 0, y: 0, width: size.width.rounded(), height: size.height.rounded())
        layout = VetoSheetLayout(size: rect.size, form: form, text: scale, singleColumn: singleColumn)
        folder = "\(Int(screen.width))x\(Int(screen.height))-\(scale)-" + (dark ? "escuro" : "claro")
        let labels = self.labels
        let root = content.frame(width: rect.width, height: rect.height)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                if #available(macOS 15, *) {
                    GeometryReader { proxy in
                        let cuts = layouts.compactMap { $0.layout.isTruncated ? proxy[$0.origin] : nil }
                        Color.clear.onChange(of: cuts, initial: true) { _, values in labels.cuts = values }
                    }
                }
            }
            .environment(\.vetoProbe, log)
            .environment(\.vetoWait, wait)
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))
            .environment(\.colorScheme, dark ? .dark : .light)
        host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        window = NSPanel(contentRect: rect.offsetBy(dx: -12000, dy: 0), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
    }

    private func draw(at factor: CGFloat) throws -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let rect = host.bounds
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * factor),
                                                pixelsHigh: Int(rect.height * factor), bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                                bitsPerPixel: 0))
        rep.size = rect.size
        host.cacheDisplay(in: rect, to: rep)
        return rep
    }

    func hasDragHandle(in view: NSView) -> Bool {
        if String(describing: type(of: view)) == "RegionView" {
            let rect = host.convert(view.bounds, from: view)
            return rect.contains(CGPoint(x: layout.header.midX, y: layout.header.midY))
        }
        return view.subviews.contains { hasDragHandle(in: $0) }
    }

    func photo(_ name: String) throws {
        if VetoScreen(rawValue: name) != nil, scale != 1.25 {
            host.layoutSubtreeIfNeeded()
            // Also catch ellipses that came from the model, before SwiftUI laid out the text.
            for sample in log.samples.values where !sample.visible.isEmpty {
                guard let value = sample.source, value.hasSuffix("…") || value.hasSuffix("...") else { continue }
                let hasDigit = value.contains(where: \.isNumber)
                #expect(!hasDigit, "\(folder)/\(name) valor incompleto: \(value)")
            }
            #expect(labels.cuts.isEmpty, "\(folder)/\(name) cortado em \(labels.cuts)")
        }
        guard scale != 1.25, let path = ProcessInfo.processInfo.environment["VETO_FOTOS"] else { return }
        let dir = URL(filePath: path).appending(path: folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let image = try draw(at: 2)
        try #require(image.representation(using: .png, properties: [:])).write(to: dir.appending(path: name + ".png"))
    }

    func transition(opening: Bool = false, _ change: (Double) -> Void) throws {
        let start = comparisons
        var movement: CGFloat = 0
        var frames: [[UInt8]] = []
        let before = log.samples
        for step in 0...4 {
            try autoreleasepool {
                change(Double(step) / 4)
                let bitmap = try draw(at: 0.2)
                let image = try #require(bitmap.cgImage)
                frames.append(try VetoFlickerProbe.pixels(image))
                #expect(window.alphaValue == 1 && host.alphaValue == 1)
                movement = max(movement, try compare(before))
            }
        }
        shift = max(shift, movement)
        if ProcessInfo.processInfo.environment["VETO_RESULTADO"] != nil {
            print("VETO_SHIFT \(folder) \(opening ? "linha" : "estado") \(movement) \(comparisons - start)")
        }
        let first = frames.removeFirst(), last = frames.removeLast()
        let blinks = VetoFlickerProbe.blinks(first, frames, last)
        #expect(blinks * 100 <= first.count / 4, "\(folder) · \(blinks) pontos piscaram")
    }

    private func compare(_ before: [String: VetoProbeLog.Sample]) throws -> CGFloat {
        var movement: CGFloat = 0
        let samples = log.samples
        // Text is placed on whole pixels: half a point on a Retina display, a full point on any other.
        let pixel = max(0.5, 1 / window.backingScaleFactor)
        try #require(samples.values.contains { $0.role != nil }, "Sem quadros em \(folder)")
        for (id, sample) in samples {
            if let old = before[id] {
                let a = old.frame, b = sample.frame
                let delta = max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height))
                movement = max(movement, delta)
                comparisons += 1
                try #require(delta <= 0.5 && old.points == sample.points, "\(folder) \(id) \(a) → \(b)")
            }
            guard let role = sample.role, let pt = sample.points, !sample.visible.isEmpty else { continue }
            let minSize = role.points(form: layout.form, metrics: .init(text: scale), unit: layout.unit, wide: layout.wide)
            try #require(pt >= minSize, "\(id) \(pt) < \(minSize)")
            let header = menu ? CGRect(x: 0, y: 0, width: host.bounds.width, height: 60 * scale) : layout.header
            let footer = menu ? CGRect(x: 0, y: host.bounds.height - 42 * scale, width: host.bounds.width, height: 42 * scale) : layout.footer
            if card {
                try #require(host.bounds.insetBy(dx: -pixel, dy: -pixel).contains(sample.visible), "\(folder) \(id) \(sample.visible)")
                continue
            }
            let rect: CGRect = switch sample.region {
            case .header: header
            case .left: menu ? CGRect(x: 0, y: header.maxY, width: host.bounds.width, height: footer.minY - header.maxY) : layout.left
            case .place: layout.place
            case .original: layout.original ?? .zero
            case .footer: footer
            }
            try #require(rect.insetBy(dx: -pixel, dy: -pixel).contains(sample.visible),
                         "\(folder) \(layout.form) \(id) \(sample.visible) fora de \(rect)")
            if sample.region != .footer { try #require(!sample.visible.intersects(footer)) }
        }
        return movement
    }
}

@MainActor
struct VetoShiftTests {
    @Test func gallery() async throws {
        var total = 0
        var largest: CGFloat = 0
        for (w, h) in VetoSheetLayoutTests.screens {
            for form in VetoSheetForm.allCases {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let model = VetoGalleryModel()
                            let view = VetoSheetGallery(form: form, model: model)
                            let test = VetoTestWindow(view, screen: CGSize(width: w, height: h), form: form, scale: scale, dark: dark)
                            defer { test.window.contentView = nil }
                            try #require(test.hasDragHandle(in: test.host))
                            for i in 0..<test.layout.lineSlots {
                                try test.transition(opening: true) { model.selected = i; model.bridge = $0 }
                                if i == 1 { try test.photo("galeria-\(form)") }
                                try test.transition(opening: true) { model.bridge = 1 - $0; if $0 == 1 { model.selected = nil } }
                            }
                            try test.transition { model.waiting = $0 < 1; model.copied = $0 == 1 }
                            total += test.comparisons
                            largest = max(largest, test.shift)
                        }
                        await Task.yield()
                    }
                }
            }
        }
        #expect(total > 0)
        print("Galeria · abrir, fechar e trocar de estado: \(largest) pt · \(total) comparações")
    }
}
