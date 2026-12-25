import SwiftUI

public enum MiniBoxCalmLook {
    public static let key = "minibox.veto.calm-look"
    public static var isOn: Bool { isEnabled(in: .standard) }

    public static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: key)
    }
}

public extension MiniBoxTheme {
    /// Vidro sóbrio. Only the large window backgrounds reveal the desktop.
    enum Calm {
        public static let studioStage = SRGB.bytes(22, 23, 26)
        public static let canvas = SRGB.bytes(30, 31, 34)
        public static let surface = SRGB.bytes(39, 40, 44)
        public static let raised = SRGB.bytes(51, 52, 57)
        public static let sidebarTint = SRGB.bytes(48, 50, 59)

        public enum WindowSurface: Sendable {
            case sidebar, canvas

            /// Darker glass tints leave room for wallpaper even when the blurred pixel is white.
            /// Interpolate in premultiplied sRGB so every slider position stays between the tested endpoints.
            public func tint(at level: Double) -> (color: SRGB, opacity: Double) {
                let glass = self == .sidebar ? SRGB.bytes(5, 10, 19) : SRGB.bytes(9, 14, 23)
                let solid = self == .sidebar ? Calm.sidebarTint : Calm.canvas
                let fraction = MiniBoxAppearanceMath.clamp(level)
                let opacity = fraction + (1 - fraction) * (self == .sidebar ? 0.77 : 0.82)
                return (MiniBoxAppearanceMath.blend(solid, over: glass, opacity: fraction / opacity), opacity)
            }
        }

        // Flatten the mock's white overlays so selected and hovered rows have a stable contrast.
        public static let rowHover = SRGB.bytes(56, 58, 66)
        public static let rowSelected = SRGB.bytes(65, 66, 74)
        public static let hairline = SRGB.bytes(61, 62, 67)
        public static let primary = SRGB.bytes(242, 242, 243)
        public static let secondary = SRGB.bytes(212, 215, 223)
        public static let tertiary = SRGB.bytes(183, 186, 194)

        /// System blue for fills and marks. Use the lighter ink for symbols and links on dark rows.
        public static let accent = SRGB.bytes(10, 132, 255)
        public static let onAccent = SRGB.bytes(1, 9, 19)
        public static let accentInk = SRGB.bytes(104, 186, 255)
        public static let recordingDot = SRGB.bytes(255, 85, 77)
        /// Status text only.
        public static let recording = SRGB.bytes(255, 154, 156)
        public static let warning = SRGB.bytes(255, 202, 98)
        public static let success = SRGB.bytes(100, 216, 140)

        public static let caption: CGFloat = 13
        public static let body: CGFloat = 15
        public static let title: CGFloat = 20
        public static let heading: CGFloat = 28
        public static let regular = Font.Weight.regular
        public static let emphasis = Font.Weight.semibold

        /// Almost straight corners: one size for what can be clicked and one for a window. See `miniBoxStraight()`.
        public static let corner: CGFloat = 4
        public static let windowCorner: CGFloat = 6
        public static let smallRadius = Radius.small
        public static let rowRadius: CGFloat = 7
        public static let centerWidth: CGFloat = 420
        public static let panelRadius: CGFloat = 10
        public static let sidebarWidth: CGFloat = 248
        public static let sidebarInset = Space.s4
        /// The section of a place beside the rail.
        public static let sectionWidth: CGFloat = 220
        public static let sectionInset = Space.s2
        public static let rowInset = Space.s3
        public static let rowGap = Space.s1
        public static let iconGap: CGFloat = 11
        public static let rowHeight: CGFloat = 40
        public static let buttonHeight: CGFloat = 36
        public static let headerHeight: CGFloat = 68
    }
}

public extension View {
    /// The look of the Estúdio for any window: flat graphite, one blue, almost straight corners, no boxes.
    func miniBoxStraight() -> some View { environment(\.miniBoxIsStraight, true) }

    func calmSidebarSelection(_ selected: Bool) -> some View {
        let calm = MiniBoxTheme.Calm.self
        return background(selected ? calm.rowSelected.color : .clear, in: RoundedRectangle(cornerRadius: calm.rowRadius))
            .overlay(alignment: .leading) {
                if selected { calm.accent.color.frame(width: 3, height: 24) }
            }
    }

    /// Do not leave a slice of a label or selection against the fixed footer.
    @ViewBuilder func calmSidebarVisibility(_ sidebar: Bool = true) -> some View {
        if sidebar {
            visualEffect { content, geometry in
                let viewport = geometry.bounds(of: .scrollView)
                let clipped = viewport.map { $0.minY > 0.5 || $0.maxY < geometry.size.height - 0.5 } ?? false
                return content.opacity(clipped ? 0 : 1)
            }
        } else {
            self
        }
    }
}

public extension EnvironmentValues {
    /// The shared button, field, switch and menu draw with the Calmo colors and almost straight corners.
    @Entry var miniBoxIsStraight = false

    /// The shell already draws the canvas. Keep cards, fields and other inset fills intact.
    @Entry var calmTranslucentCanvas = false
    @Entry var calmInteractions = false

    /// Set while the section lies over the page: a choice in it gives the page back.
    @Entry var calmCloseDrawer: (() -> Void)? = nil

    /// A place with a full-height inspector draws the window header above its center column.
    @Entry var calmPlaceHeader: AnyView? = nil
}

/// Layout stays with each place. Press, hover and keyboard feedback are shared.
public struct MiniBoxCalmButton: ButtonStyle {
    private let primary: Bool
    private let fill: Color

    /// `fill` is what the button shows at rest, for a button that must read as one beside a primary.
    public init(primary: Bool = false, fill: Color = .clear) { self.primary = primary; self.fill = fill }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.calmInteraction(pressed: configuration.isPressed, fill: fill, primary: primary)
    }
}

public extension View {
    func calmDrawnMenu() -> some View {
        menuStyle(.button).buttonStyle(MiniBoxCalmButton()).menuIndicator(.hidden)
    }

    func calmInteraction(pressed: Bool, fill: Color = .clear, primary: Bool = false) -> some View {
        modifier(CalmInteraction(pressed: pressed, fill: fill, primary: primary))
    }

    /// For compound rows whose hover also reveals actions.
    func calmRowHover(_ hovering: Bool) -> some View {
        background(hovering ? MiniBoxTheme.Calm.rowHover.color : .clear,
                   in: RoundedRectangle(cornerRadius: MiniBoxTheme.Calm.rowRadius))
            .calmAnimation(MiniBoxTheme.Motion.hover, value: hovering)
    }

    func calmAnimation<Value: Equatable>(_ motion: Animation, value: Value) -> some View {
        modifier(CalmAnimation(motion: motion, value: value))
    }
}

private struct CalmAnimation<Value: Equatable>: ViewModifier {
    let motion: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content.animation(reduce ? nil : motion, value: value)
    }
}

private struct CalmInteraction: ViewModifier {
    private typealias Calm = MiniBoxTheme.Calm
    let pressed: Bool
    let fill: Color
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hovering = false

    func body(content: Content) -> some View {
        let hot = enabled && hovering
        content.contentShape(Rectangle())
            .background(primary ? Calm.accent.color : pressed ? Calm.rowSelected.color : hot ? Calm.rowHover.color : fill,
                        in: RoundedRectangle(cornerRadius: Calm.rowRadius))
            .brightness(primary && hot ? 0.06 : 0)
            .miniBoxFocusRing(cornerRadius: Calm.rowRadius)
            .scaleEffect(pressed && !reduce ? 0.98 : 1)
            .calmAnimation(MiniBoxTheme.Motion.pop, value: pressed)
            .calmAnimation(MiniBoxTheme.Motion.hover, value: hot)
            .onHover { hovering = $0 }
    }
}

public struct CalmRecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    public init() {}

    public var body: some View {
        let dot = Circle().fill(MiniBoxTheme.Calm.recordingDot.color).accessibilityHidden(true)
        if reduce {
            dot
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                // One short ease per second: a calm breath without redrawing at the display rate for the whole call.
                dot.scaleEffect(0.9 + 0.1 * cos(tick.date.timeIntervalSinceReferenceDate.rounded() * .pi / 2))
                    .animation(.easeInOut(duration: 0.45), value: tick.date.timeIntervalSinceReferenceDate.rounded())
            }
        }
    }
}

public extension View {
    func calmToastTransition() -> some View {
        modifier(CalmToastTransition())
    }
}

private struct CalmToastTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content.transition(reduce ? .opacity : .offset(y: 12).combined(with: .opacity))
    }
}
