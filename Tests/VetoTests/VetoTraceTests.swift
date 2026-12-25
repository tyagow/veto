import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

struct VetoTraceContrastTests {
    @Test func contrast() {
        for scheme in [ColorScheme.light, .dark] {
            let p = VetoTrace.palette(scheme)
            let contrast = MiniBoxTheme.wcagContrastRatio
            for bg in [p.background, p.place] {
                for ink in [p.ink, p.quiet] { #expect(contrast(ink, bg) >= 4.5) }
                for graphic in [p.bars, p.focus, scheme == .light ? VetoTrace.chrome : VetoTrace.mint] {
                    #expect(contrast(graphic, bg) >= 3)
                }
            }
            #expect(contrast(p.action, p.onAction) >= 5.3)
            #expect(contrast(VetoTrace.onMark, p.mark) >= 4.5)
            #expect(contrast(VetoTrace.onChrome, VetoTrace.chrome) >= 4.5)
            #expect(contrast(VetoTrace.label, VetoTrace.chrome) >= 4.5)
            #expect(contrast(VetoTrace.mint, VetoTrace.chrome) >= 3)
        }
    }
}

struct VetoSheetLayoutTests {
    static let screens = [(1512, 982), (1512, 823), (2560, 1440), (2560, 1080), (1080, 1920)]
    static let scales: [CGFloat] = [1, 1.25, 1.44]

    @Test func regionsAndSlots() {
        for (w, h) in Self.screens {
            for scale in Self.scales {
                for form in VetoSheetForm.allCases {
                    let size = form.size(on: CGSize(width: w, height: h), text: scale)
                    let m = VetoSheetLayout(size: size, form: form, text: scale)
                    #expect(m.lineSlots >= 3 && m.lineSlots <= 5)
                    #expect(CGFloat(m.lineSlots) * (m.rowHeight + 12) - 12 <= m.left.height)
                    #expect((m.original != nil) == (size.width >= 2000))
                    if form == .cheia && h > w { #expect(m.place.minY >= m.left.maxY) }
                    for area in [m.left, m.place, m.original].compactMap({ $0 }) where !area.isEmpty {
                        #expect(area.minY >= m.header.maxY && area.maxY <= m.footer.minY)
                    }
                    print("VAGAS \(w)x\(h) \(scale) \(form) \(m.lineSlots) \(m.rowHeight) \(m.left.height)")
                }
            }
        }
    }
}

struct VetoTypeScaleTests {
    @Test func sameDisplay() {
        for (w, h) in VetoSheetLayoutTests.screens {
            let size = CGSize(width: w, height: h)
            var last = 5
            for scale in VetoSheetLayoutTests.scales {
                let layout = VetoSheetLayout(size: size, form: .cheia, text: scale)
                let old = PresentationLayout(size: size, style: PresentationStyle(text: scale))
                let metrics = MiniBoxScaleMetrics(text: scale)
                for form in VetoSheetForm.allCases {
                    func points(_ role: VetoTextRole) -> CGFloat {
                        role.points(form: form, metrics: metrics, unit: layout.unit, wide: layout.wide)
                    }
                    for (role, minimum) in zip(VetoTextRole.allCases, [15,18,22,44,24,20,20,22,20,16,22,22,20,18]) {
                        #expect(points(role) >= CGFloat(minimum))
                    }
                    if form == .cheia {
                        #expect(points(.phrase) >= 46 * old.u * pow(scale, 0.8))
                        #expect(points(.support) >= old.label)
                        #expect(points(.conclusion) >= 0.85 * (old.isWide ? 78 : 74) * old.u * old.large)
                        #expect(layout.rowHeight >= 2 * 1.12 * points(.phrase) + 1.35 * points(.support))
                    }
                }
                #expect(layout.lineSlots <= last)
                last = layout.lineSlots
            }
        }
    }
}

struct VetoTextLintTests {
    // MiniBox owns these surfaces, including TickerTool's renderer for VetoPresentation.
    private static let miniBoxModules: Set<String> = [
        "MiniBoxApp", "MiniBoxCatalog", "AIAccountsTool", "AgentFleetTool", "DiskSweepTool",
        "MeetingsTool", "SnapShotTool", "TickerTool"
    ]

    private func violations(in path: String, source: String) -> [String] {
        let components = path.split(separator: "/")
        guard let module = components.first, let file = components.last,
              !Self.miniBoxModules.contains(String(module)), path != "MiniBoxCore/Trace/Text.swift",
              path.hasPrefix("MiniBoxCore/Trace/") || file.hasPrefix("Veto") || source.contains("VetoText(")
        else { return [] }
        return source.components(separatedBy: .newlines).enumerated().compactMap { i, line in
            line.contains(".font(") ? "\(path):\(i + 1)" : nil
        }
    }

    @Test func newVetoViewCannotSetItsOwnFont() {
        let path = "MiniBoxRefine/Views/VetoNew.swift"
        let body = #"Text("Orbe").font(.title)"#
        #expect(violations(in: path, source: body) == [path + ":1"])
        #expect(violations(in: "TickerTool/VetoPresentationView.swift", source: body).isEmpty)
        #expect(violations(in: "PrismTool/ChatView.swift", source: "VetoText(…).font(.body)").count == 1)
    }

    @Test func noDirectFonts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appending(path: "Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var violations: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let path = file.path.replacingOccurrences(of: sources.path + "/", with: "")
            let source = try String(contentsOf: file, encoding: .utf8)
            violations += self.violations(in: path, source: source)
        }
        #expect(violations.isEmpty, "Use VetoText — \(violations.joined(separator: ", "))")
    }
}

struct VetoMarkFinderTests {
    @Test func wholeNumbersAndNames() {
        let text = "Pátio 12,3% e Orbe 2,3% custam R$ 7.440."
        let ranges = VetoMarkFinder.locate(["patio", "2,3%", "R$ 7440"], in: text)
        #expect(ranges.map { String(text[$0]) } == ["Pátio", "2,3%", "R$ 7.440"])
        #expect(VetoMarkFinder.locate(["2,3"], in: "12,3").isEmpty)
    }
}
