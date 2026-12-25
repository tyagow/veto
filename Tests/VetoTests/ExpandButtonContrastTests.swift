import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore

@Suite("Expandir button")
@MainActor
struct ExpandButtonContrastTests {
    /// The button lies on the visual itself. In the main window its circle was 5% white, so on a bright picture the
    /// near-white icon disappeared.
    @Test("The icon reads on the brightest picture, in the main window and in the detached one", arguments: [true, false])
    func readsOnBrightPicture(isGlass: Bool) throws {
        let view = ZStack { Color.white; MiniBoxExpandButton {} }.frame(width: 60, height: 60)
            .environment(\.miniboxIsGlassShell, isGlass).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let picture = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        // Inside the 30 pt circle, 5 pt under its top edge: the circle's own fill, above the icon.
        let fill = try #require(picture.colorAt(x: 60, y: 40)?.usingColorSpace(.sRGB))
        let outside = try #require(picture.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
        #expect(outside.redComponent > 0.98, "the sample picture is not white")
        let ink = try #require(NSColor(MiniBoxTheme.actionToken(for: .secondary).foregroundColor).usingColorSpace(.sRGB))
        let ratio = MiniBoxTheme.wcagContrastRatio(Self.srgb(ink), Self.srgb(fill))
        #expect(ratio >= 4.5, "\(isGlass ? "main" : "detached") window: \(ratio):1")
    }

    private static func srgb(_ color: NSColor) -> MiniBoxTheme.SRGB {
        .init(r: color.redComponent, g: color.greenComponent, b: color.blueComponent)
    }
}
