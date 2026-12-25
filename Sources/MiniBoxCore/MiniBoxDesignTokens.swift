import CoreGraphics
import SwiftUI

// The shared design tokens. Pure values and math only: no app logic (R02).

public extension MiniBoxTheme {
    /// The color of each place of MiniBox. Text on these fills uses dark ink.
    enum PlaceAccent {
        /// Radar: AIs call you. #FF8A64.
        public static let radar = SRGB(r: 1, g: 0.54, b: 0.39)
        /// Chat and Estúdio: you ask. #BBAAFF.
        public static let chat = SRGB(r: 0.733, g: 0.667, b: 1)
        /// SnapShot and Replay. #74CBE8.
        public static let snapshot = SRGB(r: 0.45, g: 0.80, b: 0.91)
        /// Reuniões: what was said. #FF99B8, a rose apart from the Radar's coral and the recording red.
        public static let meetings = SRGB(r: 1, g: 0.6, b: 0.72)
    }

    /// The springs and fades every view moves with. Pass nil instead when Reduce Motion is on.
    enum Motion {
        /// A place, a panel or a list settling into its new layout.
        public static let settle: Animation = .spring(response: 0.30, dampingFraction: 0.86)
        /// A small control that answers a click: a toggle, a selected pill.
        public static let pop: Animation = .spring(response: 0.24, dampingFraction: 0.78)
        /// Hover washes and focus rings.
        public static let hover: Animation = MiniBoxTheme.hoverAnimation
        /// Something that appears or leaves in place.
        public static let fade: Animation = .easeOut(duration: 0.14)
    }

    /// The big panel (⌥⇧G › Painel). Every pair of text and fill keeps 4.5:1 (`MiniBoxPanelTests`).
    struct Panel: Equatable, Sendable {
        /// The name and the chosen line on a dark card.
        public let bright: SRGB
        /// The band of the widget, and the ink on it.
        public let band, ink: SRGB

        public static let room = SRGB.bytes(8, 10, 15)
        public static let card = SRGB.bytes(19, 22, 30)
        public static let sideCard = SRGB.bytes(15, 18, 25)
        public static let bar = SRGB.bytes(11, 13, 19)
        public static let control = SRGB.bytes(33, 37, 48)
        public static let line = SRGB.bytes(52, 57, 70)
        public static let text = SRGB.bytes(237, 241, 247)
        public static let quiet = SRGB.bytes(184, 192, 206)
        public static let dark = SRGB.bytes(20, 21, 26)
        private static let cream = SRGB.bytes(255, 243, 226)

        public static func palette(_ tint: MiniBoxPanelTint) -> Panel {
            switch tint {
            case .amber: Panel(bright: SRGB.bytes(255, 196, 64), band: SRGB.bytes(255, 196, 64), ink: dark)
            case .violet: Panel(bright: PlaceAccent.chat, band: SRGB.bytes(44, 23, 73), ink: cream)
            case .coral: Panel(bright: PlaceAccent.radar, band: SRGB.bytes(255, 127, 94), ink: dark)
            case .mint: Panel(bright: SRGB.bytes(111, 240, 194), band: SRGB.bytes(111, 240, 194), ink: dark)
            case .blue: Panel(bright: PlaceAccent.snapshot, band: PlaceAccent.snapshot, ink: dark)
            case .rose: Panel(bright: PlaceAccent.meetings, band: PlaceAccent.meetings, ink: dark)
            }
        }
    }

    /// The full-screen presentation (⌥⇧P). Opaque on purpose: the desktop behind it would be one more thing to read.
    /// Each window is one flat color. Its ink keeps 4.5:1 on it (`PresentationStageTests`).
    struct PresentationPalette: Equatable, Sendable {
        /// A flat color, the ink on it, and the light shape drawn on it.
        public struct Surface: Equatable, Sendable {
            public let fill, ink, lite: SRGB
            /// Ink on the light shape, and on a shape filled with `ink`.
            public let onLite, onInk: SRGB
            /// A window as dark as the desk gets a line around it.
            public let edge: SRGB?

            public init(_ fill: SRGB, ink: SRGB, lite: SRGB, onLite: SRGB, onInk: SRGB, edge: SRGB? = nil) {
                self.fill = fill; self.ink = ink; self.lite = lite; self.onLite = onLite; self.onInk = onInk; self.edge = edge
            }
        }

        /// The first sentence, the desk under the windows, and one color per window.
        public let cover, desk: Surface
        public let windows: [Surface]
        /// Dois mundos: one side, the other side, and the ground each of them stands on.
        public let worlds: [Surface]
        public let grounds: [SRGB]
        /// Roda do tempo: a quiet petal, the stretch between two dates, what passed, now, what comes.
        public let wheel: Surface
        public let petal, stretch, past, now, next: SRGB
        /// Maquininha: the floor, the belt and its marks, the machines, and a lamp that is on.
        public let machine: Surface
        public let floor, belt, beltMark, lamp: SRGB
        public let machines: [SRGB]
        /// Panels, the original text and the buttons.
        public let paper, paperInk, raised, hairline: SRGB
        public let isLight: Bool

        public static let vivid = PresentationPalette(
            cover: Surface(.bytes(255, 246, 228), ink: dark, lite: .bytes(255, 196, 64), onLite: dark, onInk: white), desk: Surface(.bytes(15, 17, 22), ink: .bytes(255, 255, 255), lite: .bytes(255, 255, 255), onLite: dark, onInk: dark),
            windows: [flat(255, 127, 94), flat(165, 148, 255), flat(67, 217, 173), flat(255, 203, 71), flat(108, 192, 255)],
            worlds: [flat(255, 138, 107), flat(53, 214, 166)], grounds: [.bytes(226, 96, 63), .bytes(18, 166, 124)],
            wheel: night, petal: .bytes(90, 62, 134), stretch: .bytes(134, 98, 189), past: .bytes(255, 143, 208), now: .bytes(255, 210, 74), next: .bytes(111, 240, 194),
            machine: Surface(.bytes(255, 223, 107), ink: .bytes(27, 26, 58), lite: white, onLite: .bytes(27, 26, 58), onInk: white),
            floor: .bytes(244, 203, 69), belt: .bytes(57, 56, 107), beltMark: .bytes(85, 84, 154), lamp: .bytes(234, 255, 94), machines: bodies,
            paper: .bytes(251, 250, 246), paperInk: dark, raised: .bytes(236, 233, 224), hairline: .bytes(205, 201, 190), isLight: true)

        public static let calm = PresentationPalette(
            cover: Surface(.bytes(238, 231, 216), ink: dark, lite: .bytes(212, 192, 143), onLite: dark, onInk: .bytes(247, 243, 234)), desk: Surface(.bytes(38, 41, 48), ink: .bytes(244, 242, 236), lite: .bytes(244, 242, 236), onLite: dark, onInk: dark),
            windows: [soft(207, 162, 146), soft(176, 169, 206), soft(150, 194, 176), soft(212, 192, 143), soft(158, 187, 209)],
            worlds: [soft(207, 162, 146), soft(150, 194, 176)], grounds: [.bytes(186, 138, 121), .bytes(125, 171, 152)],
            wheel: Surface(.bytes(45, 41, 58), ink: .bytes(244, 240, 230), lite: .bytes(244, 240, 230), onLite: dark, onInk: dark),
            petal: .bytes(86, 80, 108), stretch: .bytes(124, 116, 150), past: .bytes(214, 168, 190), now: .bytes(226, 205, 140), next: .bytes(160, 208, 188),
            machine: soft(218, 203, 160), floor: .bytes(200, 184, 138), belt: .bytes(78, 78, 98), beltMark: .bytes(110, 110, 134), lamp: .bytes(240, 246, 178),
            machines: [.bytes(120, 146, 190), .bytes(196, 138, 122), .bytes(116, 166, 146), .bytes(154, 142, 190)],
            paper: .bytes(247, 244, 236), paperInk: dark, raised: .bytes(231, 227, 216), hairline: .bytes(201, 196, 184), isLight: true)

        public static let darkRoom = PresentationPalette(
            cover: deep(27, 28, 34, 255, 210, 98), desk: Surface(.bytes(11, 12, 15), ink: .bytes(236, 234, 228), lite: .bytes(236, 234, 228), onLite: dark, onInk: dark),
            windows: [deep(62, 33, 26, 255, 150, 122), deep(42, 36, 74, 178, 164, 255), deep(19, 53, 44, 88, 222, 182), deep(61, 48, 16, 255, 210, 98), deep(22, 46, 68, 124, 198, 255)],
            worlds: [deep(62, 33, 26, 255, 150, 122), deep(19, 53, 44, 88, 222, 182)], grounds: [.bytes(88, 46, 35), .bytes(26, 76, 62)],
            wheel: night, petal: .bytes(90, 62, 134), stretch: .bytes(134, 98, 189), past: .bytes(255, 143, 208), now: .bytes(255, 210, 74), next: .bytes(111, 240, 194),
            machine: deep(48, 42, 24, 255, 223, 107), floor: .bytes(66, 58, 34), belt: .bytes(88, 86, 140), beltMark: .bytes(120, 118, 180), lamp: .bytes(234, 255, 94), machines: bodies,
            paper: .bytes(28, 30, 36), paperInk: .bytes(240, 238, 232), raised: .bytes(46, 49, 58), hairline: .bytes(74, 78, 90), isLight: false)

        public static let contrast = PresentationPalette(
            cover: black(255, 216, 102), desk: Surface(.bytes(0, 0, 0), ink: white, lite: white, onLite: .bytes(0, 0, 0), onInk: .bytes(0, 0, 0)),
            windows: [black(255, 154, 128), black(195, 184, 255), black(92, 240, 196), black(255, 216, 102), black(143, 208, 255)],
            worlds: [black(255, 154, 128), black(92, 240, 196)], grounds: [.bytes(40, 40, 40), .bytes(40, 40, 40)],
            wheel: black(255, 216, 102), petal: .bytes(130, 130, 130), stretch: .bytes(190, 190, 190), past: .bytes(255, 160, 208), now: .bytes(255, 216, 102), next: .bytes(92, 240, 196),
            machine: black(255, 216, 102), floor: .bytes(34, 34, 34), belt: .bytes(84, 84, 84), beltMark: .bytes(190, 190, 190), lamp: .bytes(255, 255, 0), machines: bodies,
            paper: .bytes(0, 0, 0), paperInk: white, raised: .bytes(44, 44, 44), hairline: white, isLight: false)

        private static let dark = SRGB.bytes(20, 21, 26), white = SRGB.bytes(255, 255, 255)
        private static let bodies: [SRGB] = [.bytes(76, 125, 255), .bytes(255, 111, 85), .bytes(34, 185, 140), .bytes(165, 148, 255)]
        private static let night = Surface(.bytes(34, 17, 58), ink: .bytes(255, 243, 226), lite: .bytes(255, 243, 226), onLite: .bytes(34, 17, 58), onInk: .bytes(34, 17, 58))

        private static func flat(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Surface { Surface(.bytes(r, g, b), ink: dark, lite: white, onLite: dark, onInk: white) }
        private static func soft(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Surface {
            Surface(.bytes(r, g, b), ink: dark, lite: .bytes(247, 243, 234), onLite: dark, onInk: .bytes(247, 243, 234))
        }
        private static func deep(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ lr: UInt8, _ lg: UInt8, _ lb: UInt8) -> Surface {
            Surface(.bytes(r, g, b), ink: .bytes(246, 243, 236), lite: .bytes(lr, lg, lb), onLite: dark, onInk: dark)
        }
        private static func black(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Surface {
            Surface(.bytes(0, 0, 0), ink: white, lite: .bytes(r, g, b), onLite: .bytes(0, 0, 0), onInk: .bytes(0, 0, 0), edge: .bytes(r, g, b))
        }
    }

    /// The keyboard focus ring of every drawn control (`MiniBoxScaledControls.swift`, `.miniBoxFocusRing`).
    ///
    /// - `ring` is a pale sky blue, #8DC8FF. It keeps at least 3:1 (WCAG 2.4.11 and 1.4.11) against every glass and solid
    ///   surface a control sits on (`backgrounds`): 6.2:1 on the lightest one, the Radar pane top #2A3A6A. The system accent
    ///   is not used: its default blue #007AFF gives 2.8:1 on that pane.
    /// - `halo` is a 1 pt dark line just outside the ring (Obsidian dark ink, 10.8:1 against the ring), so the ring still
    ///   reads where clear glass shows a white desktop.
    /// - The ring stands `gap` off the control's edge and is `width` thick; both grow with `metrics.text`.
    enum Focus {
        public static let ringSRGB = SRGB(r: 0.553, g: 0.784, b: 1.0)
        public static let ring = ringSRGB.color
        public static let haloSRGB = Obsidian.RGB.darkInk
        public static let halo = haloSRGB.color
        /// Ring thickness at 1.0×.
        public static let width: CGFloat = 2
        /// Space between the control's edge and the ring at 1.0×.
        public static let gap: CGFloat = 1.5
        /// Halo thickness at 1.0×.
        public static let haloWidth: CGFloat = 1

        /// Every surface a drawn control sits on, as opaque sRGB: the Radar and window glass stops, the popover glass,
        /// the Teatro stage, cards and bands, the main window's glass cards and the Obsidian surfaces.
        public static var backgrounds: [(name: String, color: SRGB)] {
            VetoGlass.paneStops.enumerated().map { ("VetoGlass.paneStops[\($0.offset)]", $0.element.color) }
                + VetoGlass.popoverStops.enumerated().map { ("VetoGlass.popoverStops[\($0.offset)]", $0.element) }
                + [("VetoGlass.row", VetoGlass.rowSRGB),
                   ("TheaterGlass.stageTop", MiniBoxTheaterGlass.stageTop), ("TheaterGlass.stageMiddle", MiniBoxTheaterGlass.stageMiddle),
                   ("TheaterGlass.stageBottom", MiniBoxTheaterGlass.stageBottom), ("TheaterGlass.card", MiniBoxTheaterGlass.cardSRGB),
                   ("TheaterGlass.band", MiniBoxTheaterGlass.bandSRGB),
                   ("GlassShell.card", GlassShell.cardSRGB), ("GlassShell.selected", GlassShell.selectedSRGB)]
                + Obsidian.RGB.surfaces
        }
    }
}

// MARK: - Theater glass (moved here from MiniBoxVisualCanvasView.swift: it is a token set)

/// The Radar glass, opaque, so the stage reads the same over any desktop and from 1 m away.
/// Cards are deep navy glass; every Obsidian ink keeps its contrast on them (`VisualCanvasRenderTests`).
public enum MiniBoxTheaterGlass {
    public typealias SRGB = MiniBoxTheme.SRGB
    /// The three stops of the Radar pane, without the desktop behind them.
    public static let stageTop = SRGB(r: 0.118, g: 0.161, b: 0.298)     // #1E294C
    public static let stageMiddle = SRGB(r: 0.098, g: 0.102, b: 0.212)  // #191A36
    public static let stageBottom = SRGB(r: 0.055, g: 0.090, b: 0.153)  // #0E1727
    /// Readable glass panels on the stage.
    public static let cardSRGB = SRGB(r: 0.047, g: 0.078, b: 0.137)     // #0C1423
    public static let cardOpacity = 0.72
    /// Top bar and dock: a darker band so the controls stay calm.
    public static let bandSRGB = SRGB(r: 0.039, g: 0.059, b: 0.106)     // #0A0F1B
    public static let bandOpacity = 0.82
    /// Secondary text placed straight on the stage gradient.
    public static let stageMuted = SRGB(r: 0.81, g: 0.85, b: 0.92)      // #CFD9EB
    public static let ink = SRGB(r: 1, g: 1, b: 1)

    public static var stage: LinearGradient {
        LinearGradient(colors: [stageTop.color, stageMiddle.color, stageBottom.color], startPoint: .top, endPoint: .bottom)
    }
    /// The shared full-report canvas draws its own proof rail and block surfaces.
    public static var card: Color {
        MiniBoxCalmLook.isOn ? MiniBoxTheme.Calm.surface.color : cardSRGB.color.opacity(cardOpacity)
    }
    public static var band: Color { bandSRGB.color.opacity(bandOpacity) }
    public static var rim: LinearGradient {
        let colors: [Color] = MiniBoxCalmLook.isOn ? [.clear, .clear] : [.white.opacity(0.22), .white.opacity(0.05)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
    public static let hairline = Color.white.opacity(0.12)

    /// A card over the lightest stage stop, as the eye sees it: the worst case for light inks.
    public static var cardOnStage: SRGB { blend(cardSRGB, over: stageTop, opacity: cardOpacity) }
    public static var bandOnStage: SRGB { blend(bandSRGB, over: stageTop, opacity: bandOpacity) }

    static func blend(_ top: SRGB, over base: SRGB, opacity: Double) -> SRGB {
        SRGB(r: top.r * opacity + base.r * (1 - opacity),
             g: top.g * opacity + base.g * (1 - opacity),
             b: top.b * opacity + base.b * (1 - opacity))
    }
}

/// Where a floating panel or popover goes and how big it may get. It hangs from the control that opened it,
/// never covers the whole window, and keeps a margin from every edge. A place, not a panel, may fill the window.
public enum MiniBoxFloatingPanelLayout {
    /// How the panel meets the control that opened it.
    public enum Attachment: Sendable, Equatable {
        /// The panel starts at the control's top-left corner, so a search field grows into the panel.
        case over
        /// The panel opens to the right of a small icon, top edges aligned.
        case beside
        /// The panel opens under the control.
        case below
    }

    public static let margin: CGFloat = 12
    public static let gap: CGFloat = 8
    public static let minWidth: CGFloat = 300
    /// A panel never takes more than this share of its window's width or height.
    public static let maxWidthFraction: CGFloat = 0.62
    public static let maxHeightFraction: CGFloat = 0.72

    /// The panel's origin, its width and the most height it may use. The panel itself is only as tall as its content.
    /// With no anchor it hangs from the top-left margin.
    public static func frame(anchor: CGRect?, in container: CGSize, preferredWidth: CGFloat,
                             attachment: Attachment = .over) -> CGRect {
        let room = max(0, container.width - 2 * margin)
        let width = min(room, max(min(minWidth, room), min(preferredWidth, container.width * maxWidthFraction)))
        let anchor = anchor ?? CGRect(x: margin, y: margin, width: 0, height: 0)
        var origin: CGPoint
        switch attachment {
        case .over: origin = anchor.origin
        case .beside: origin = CGPoint(x: anchor.maxX + gap, y: anchor.minY)
        case .below: origin = CGPoint(x: anchor.minX, y: anchor.maxY + gap)
        }
        origin.x = min(max(origin.x, margin), max(margin, container.width - margin - width))
        origin.y = min(max(origin.y, margin), max(margin, container.height - margin - minHeight))
        let height = max(0, min(container.height * maxHeightFraction, container.height - margin - origin.y))
        return CGRect(x: origin.x, y: origin.y, width: width, height: height)
    }

    /// The shortest panel worth opening: a field and two rows.
    public static let minHeight: CGFloat = 160
}
