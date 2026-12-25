import Observation
import SwiftUI

/// One thing the center can start. Each also has its own global shortcut, so the center teaches the shortcuts.
public struct MiniBoxCenterAction: Identifiable, Sendable {
    public let id: String
    package let title: String
    package let detail: String
    /// The one letter that starts it while the center has the keyboard.
    public let key: Character
    package let symbol: String
    let color: Color
    package let shortcut: String
    package var rank: Int?
    /// Where it stands in the menu of Veto. The first group is the big one.
    package var group = ""
    /// What a reading of the past still asks from the person.
    package var ask = ""
    /// One word for where there is only room for one.
    package var short: String?
    var brief: String { short ?? title }
    let badge: Int
    /// The catalog chooses the prominent actions. Other actions stay under Mais.
    public enum Placement: Sendable, Equatable {
        case tile(String, symbol: String), utility, more
    }
    let placement: Placement
    /// A place that is kept for an idea the private AI still writes.
    var isWaiting = false
    /// Optional 2nd-layer hover card shown cleanly beside the hovered satellite after a brief dwell.
    public var hoverPeek: (@MainActor @Sendable () -> MiniBoxCenterHoverPeek?)?
    package let perform: @MainActor @Sendable () -> Void

    static func waiting(_ index: Int) -> Self {
        var place = Self(id: "idea.\(index + 1)", title: "", detail: "", key: "\0", symbol: "sparkle", color: .mint) {}
        place.isWaiting = true
        return place
    }

    public init(id: String, title: String, detail: String, key: Character, symbol: String, color: Color,
                shortcut: String = "", badge: Int = 0, placement: Placement = .more,
                hoverPeek: (@MainActor @Sendable () -> MiniBoxCenterHoverPeek?)? = nil,
                perform: @escaping @MainActor @Sendable () -> Void) {
        self.id = id
        self.title = title
        self.detail = detail
        self.key = key
        self.symbol = symbol
        self.color = color
        self.shortcut = shortcut
        self.badge = badge
        self.placement = placement
        self.hoverPeek = hoverPeek
        self.perform = perform
    }
}

/// One provider status row inside a 2-level hover peek card anchored off a Center satellite.
public struct MiniBoxCenterPeekRow: Identifiable, Equatable, Sendable {
    public enum Tone: String, Equatable, Sendable {
        case ok
        case caution
        case critical
        case neutral
    }

    public let id: String
    public let symbol: String
    public let title: String
    public let subtitle: String
    public let statusText: String
    public let usedPercent: Double?
    public let tone: Tone
    public let onSelect: @MainActor @Sendable () -> Void

    public init(
        id: String,
        symbol: String,
        title: String,
        subtitle: String,
        statusText: String,
        usedPercent: Double? = nil,
        tone: Tone = .neutral,
        onSelect: @escaping @MainActor @Sendable () -> Void
    ) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.statusText = statusText
        self.usedPercent = usedPercent
        self.tone = tone
        self.onSelect = onSelect
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
            && lhs.symbol == rhs.symbol
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.statusText == rhs.statusText
            && lhs.usedPercent == rhs.usedPercent
            && lhs.tone == rhs.tone
    }
}

/// 2nd-level hover card model displayed next to a hovered satellite (e.g., AI provider quotas beside Contas IA).
public struct MiniBoxCenterHoverPeek: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let rows: [MiniBoxCenterPeekRow]
    public let footerTitle: String
    public let onOpenFull: @MainActor @Sendable () -> Void

    public init(
        title: String,
        subtitle: String,
        rows: [MiniBoxCenterPeekRow],
        footerTitle: String,
        onOpenFull: @escaping @MainActor @Sendable () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.rows = rows
        self.footerTitle = footerTitle
        self.onOpenFull = onOpenFull
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.rows == rhs.rows
            && lhs.footerTitle == rhs.footerTitle
    }
}

/// Determines with hysteresis when the floating orb should follow the cursor onto another display,
/// avoiding accidental teleports when grazing screen seams.
struct MiniBoxCenterScreenFollower: Equatable, Sendable {
    enum Decision: Equatable, Sendable {
        case stay
        case scheduleCheck(after: TimeInterval)
        case move(to: String)
    }

    private(set) var activeScreenKey: String?
    private(set) var pendingScreenKey: String?
    private(set) var pendingSince: TimeInterval?
    let dwellSeconds: TimeInterval

    init(dwellSeconds: TimeInterval = 0.22) {
        self.dwellSeconds = max(0, dwellSeconds)
    }

    mutating func syncCurrent(screenKey: String?) {
        activeScreenKey = screenKey
        pendingScreenKey = nil
        pendingSince = nil
    }

    mutating func observe(screenKey: String?, at now: TimeInterval, immediate: Bool = false) -> Decision {
        guard let screenKey else {
            pendingScreenKey = nil
            pendingSince = nil
            return .stay
        }
        if activeScreenKey == nil || immediate {
            let changed = activeScreenKey != screenKey
            activeScreenKey = screenKey
            pendingScreenKey = nil
            pendingSince = nil
            return changed ? .move(to: screenKey) : .stay
        }
        if screenKey == activeScreenKey {
            pendingScreenKey = nil
            pendingSince = nil
            return .stay
        }
        if pendingScreenKey != screenKey {
            pendingScreenKey = screenKey
            pendingSince = now
            if dwellSeconds <= 0 {
                activeScreenKey = screenKey
                pendingScreenKey = nil
                pendingSince = nil
                return .move(to: screenKey)
            }
            return .scheduleCheck(after: dwellSeconds)
        }
        let elapsed = max(0, now - (pendingSince ?? now))
        if elapsed >= dwellSeconds {
            activeScreenKey = screenKey
            pendingScreenKey = nil
            pendingSince = nil
            return .move(to: screenKey)
        }
        return .scheduleCheck(after: max(0.01, dwellSeconds - elapsed))
    }
}

/// Where the actions rest, for one place of the dot. All points are screen points, with y going up.
/// The form follows the free space: a ring in the open, a row at the top or bottom, a curved column at a side, a fan in a corner.
struct MiniBoxCenterLayout: Equatable {
    enum Form { case ring, row, column, fan }
    enum NameSide { case left, right, above, below }
    struct Slot: Equatable {
        let point: CGPoint
        let name: NameSide
    }

    let form: Form
    let dot: CGPoint
    let area: CGRect
    let scale: CGFloat
    /// The Center is drawn at the person's reading scale (`scale`), so its words use the same scale through the type API.
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }
    let slots: [Slot]

    static func dotSide(_ scale: CGFloat) -> CGFloat { 60 * scale }
    static func inset(_ scale: CGFloat) -> CGFloat { dotSide(scale) / 2 }
    static let nameLength: CGFloat = 288
    private static let restingName: CGFloat = 190

    var radius: CGFloat { 20 * scale }
    var ringRadius: CGFloat { max(66, CGFloat(slots.count) * 8.2) * scale }

    /// `lead` actions come first. A ring keeps them together at its top.
    init(count: Int, lead: Int = 1, dot: CGPoint, area: CGRect, scale: CGFloat) {
        self.dot = dot
        self.area = area
        self.scale = scale
        let pitch = 46 * scale, middle = CGFloat(count - 1) / 2, edge = 24 * scale, slotRadius = 20 * scale
        // Toward the larger free side.
        let inX: CGFloat = dot.x < area.midX ? 1 : -1, inY: CGFloat = dot.y < area.midY ? 1 : -1
        let ring = max(66, CGFloat(count) * 8.2) * scale
        let roomX = min(dot.x - area.minX, area.maxX - dot.x), roomY = min(dot.y - area.minY, area.maxY - dot.y)
        let minRowWidth = count > 1 ? CGFloat(count - 1) * slotRadius * 2.25 + edge * 2 : edge * 2
        let isOpenX = roomX >= ring + (28 + Self.restingName) * scale, isOpenY = roomY >= ring + 74 * scale
        let halfColumn = middle * pitch + edge
        /// Moves a line of actions back inside the screen.
        func shift(_ from: CGFloat, _ to: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            from < low ? low - from : to > high ? high - to : 0
        }
        func bend(_ offset: CGFloat) -> CGFloat { cos(offset / max(1, middle + 0.5) * .pi / 2) }

        if isOpenX, isOpenY {
            form = .ring
            slots = (0..<count).map { index in
                let angle = CGFloat.pi / 2 - (CGFloat(index) - CGFloat(max(1, lead) - 1) / 2) / CGFloat(count) * 2 * .pi
                let x = cos(angle), y = sin(angle)
                let name: NameSide = abs(x) < 0.3 ? (y > 0 ? .above : .below) : x > 0 ? .right : .left
                return Slot(point: CGPoint(x: dot.x + x * ring, y: dot.y + y * ring), name: name)
            }
        } else if isOpenX, area.width >= minRowWidth {
            form = .row
            let step = 62 * scale
            let fitStep = count > 1 ? min(step, max(slotRadius * 2.25, (area.width - edge * 2) / CGFloat(count - 1))) : step
            let fittedHalf = middle * fitStep + edge
            let move = shift(dot.x - fittedHalf, dot.x + fittedHalf, area.minX, area.maxX)
            slots = (0..<count).map { index in
                let offset = CGFloat(index) - middle
                return Slot(point: CGPoint(x: dot.x + offset * fitStep + move, y: dot.y + inY * (48 + 16 * bend(offset)) * scale),
                            name: inY > 0 ? .above : .below)
            }
        } else if roomY >= halfColumn * 0.6 {
            form = .column
            let fitPitch = count > 1 ? min(pitch, max(slotRadius * 2.25, (area.height - edge * 2) / CGFloat(count - 1))) : pitch
            let fittedHalf = middle * fitPitch + edge
            let move = shift(dot.y - fittedHalf, dot.y + fittedHalf, area.minY, area.maxY)
            slots = (0..<count).map { index in
                let offset = CGFloat(index) - middle
                return Slot(point: CGPoint(x: dot.x + inX * (50 + 24 * bend(offset)) * scale, y: dot.y - offset * fitPitch + move),
                            name: inX > 0 ? .right : .left)
            }
        } else {
            form = .fan
            let slotRadius = 20 * scale
            let fitPitch = count > 1 ? min(pitch, max(slotRadius * 2.25, (area.height - edge * 2) / CGFloat(count - 1))) : pitch
            let rawYs = (0..<count).map { dot.y + inY * CGFloat($0) * fitPitch }
            let minY = (rawYs.min() ?? dot.y) - edge
            let maxY = (rawYs.max() ?? dot.y) + edge
            let moveY = shift(minY, maxY, area.minY, area.maxY)
            slots = (0..<count).map { index in
                let turn = CGFloat(index) / CGFloat(max(1, count - 1)) * .pi / 2
                let rawX = dot.x + inX * (50 + 38 * cos(turn)) * scale
                let clampedX = min(area.maxX - edge, max(area.minX + edge, rawX))
                return Slot(point: CGPoint(x: clampedX, y: rawYs[index] + moveY),
                            name: inX > 0 ? .right : .left)
            }
        }
    }

    /// How far the pointer is from an action: the path from the dot, the icon, and its name all count.
    func distance(_ index: Int, to point: CGPoint) -> CGFloat {
        let slot = slots[index], length = Self.nameLength * 0.8 * scale
        let end: CGPoint = switch slot.name {
        case .left: CGPoint(x: slot.point.x - length, y: slot.point.y)
        case .right: CGPoint(x: slot.point.x + length, y: slot.point.y)
        case .above: CGPoint(x: slot.point.x, y: slot.point.y + 50 * scale)
        case .below: CGPoint(x: slot.point.x, y: slot.point.y - 50 * scale)
        }
        return min(Self.gap(point, dot, slot.point), Self.gap(point, slot.point, end))
    }

    func action(at point: CGPoint, now: Int? = nil) -> Int? {
        guard hypot(point.x - dot.x, point.y - dot.y) > 24 * scale else { return nil }
        let gaps = slots.indices.map { distance($0, to: point) }
        guard let best = gaps.indices.min(by: { gaps[$0] < gaps[$1] }), gaps[best] < 34 * scale else { return nil }
        // Between two actions the current one stays, so a trembling hand does not flicker.
        if let now, gaps.indices.contains(now), gaps[now] < gaps[best] + 5 * scale { return now }
        return best
    }

    func isNear(_ point: CGPoint) -> Bool {
        hypot(point.x - dot.x, point.y - dot.y) < 78 * scale || slots.indices.contains { distance($0, to: point) < 66 * scale }
    }

    private static func gap(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let x = b.x - a.x, y = b.y - a.y, length = x * x + y * y
        let t = length == 0 ? 0 : min(1, max(0, ((p.x - a.x) * x + (p.y - a.y) * y) / length))
        return hypot(p.x - a.x - t * x, p.y - a.y - t * y)
    }

    /// Computes a non-clipping screen rect (AppKit coords, y up) for a 2nd-level hover peek card beside `slot`.
    static func peekFrame(for slot: Slot, rowCount: Int, in area: CGRect, scale: CGFloat) -> CGRect {
        let margin = 14 * scale
        let safeArea = area.insetBy(dx: margin, dy: margin)
        let cardWidth = min(284 * scale, max(200, safeArea.width))
        let rows = CGFloat(max(1, min(6, rowCount)))
        let idealHeight = (94 + rows * 44) * scale
        let cardHeight = min(idealHeight, max(120, safeArea.height))
        let gapFromSlot: CGFloat = (slot.name == .left || slot.name == .right) ? 148 * scale : 36 * scale

        let spaceLeft = slot.point.x - safeArea.minX - gapFromSlot
        let spaceRight = safeArea.maxX - slot.point.x - gapFromSlot

        let rawX: CGFloat
        if slot.name == .left {
            rawX = spaceLeft >= cardWidth * 0.72
                ? slot.point.x - gapFromSlot - cardWidth
                : slot.point.x + gapFromSlot
        } else if slot.name == .right {
            rawX = spaceRight >= cardWidth * 0.72
                ? slot.point.x + gapFromSlot
                : slot.point.x - gapFromSlot - cardWidth
        } else {
            rawX = spaceRight >= cardWidth
                ? slot.point.x + 28 * scale
                : (spaceLeft >= cardWidth ? slot.point.x - 28 * scale - cardWidth : slot.point.x - cardWidth / 2)
        }

        let clampedX = min(safeArea.maxX - cardWidth, max(safeArea.minX, rawX))
        let rawY = slot.point.y - cardHeight / 2
        let clampedY = min(safeArea.maxY - cardHeight, max(safeArea.minY, rawY))
        return CGRect(x: clampedX, y: clampedY, width: cardWidth, height: cardHeight)
    }

    /// True while the pointer is inside the peek panel or gliding along the bridge corridor between `satellite` and `peekFrame`.
    static func isPointerInPeekCorridor(_ pointer: CGPoint, satellite: CGPoint, peekFrame: CGRect, scale: CGFloat) -> Bool {
        if peekFrame.insetBy(dx: -16 * scale, dy: -16 * scale).contains(pointer) {
            return true
        }
        let targetPoint = CGPoint(
            x: min(peekFrame.maxX, max(peekFrame.minX, satellite.x)),
            y: min(peekFrame.maxY, max(peekFrame.minY, satellite.y))
        )
        return gap(pointer, satellite, targetPoint) <= 44 * scale
    }
}

/// Every icon is a small weight on a spring. A new form, a moved dot or a moved pointer only changes where it is pulled,
/// so nothing ever jumps: the movement continues from where each icon is, at the speed it has.
struct MiniBoxCenterMotion {
    struct Drop: Equatable {
        var point: CGPoint
        var velocity = CGVector.zero
        /// 0 inside the dot, 1 at rest, more under the pointer.
        var size: CGFloat = 0
        var sizeVelocity: CGFloat = 0
        var name: CGFloat = 0
    }

    private(set) var drops: [Drop] = []
    private var age = 0.0

    mutating func start(_ count: Int, at dot: CGPoint) {
        drops = Array(repeating: Drop(point: dot), count: count)
        age = 0
    }

    /// Grows or shrinks the drop array in place so inline expansion ("Mais" / "Menos") blooms smoothly from the orb.
    mutating func resize(to count: Int, at dot: CGPoint) {
        if count == drops.count { return }
        if count < drops.count {
            drops = Array(drops.prefix(count))
        } else {
            drops.append(contentsOf: repeatElement(Drop(point: dot), count: count - drops.count))
        }
    }

    /// Moves everything by `time`. Returns false when all is at rest.
    mutating func step(_ time: Double, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?, isOpen: Bool, showsNames: Bool,
                       gone: Set<Int> = [], waiting: Set<Int> = [], isCalm: Bool = false) -> Bool {
        let time = min(time, 1.0 / 20), parts = 4
        age += time
        var moves = false
        for index in drops.indices where layout.slots.indices.contains(index) {
            let waits = isOpen && age < Double(index) * 0.013
            let lives = isOpen && !waits && !gone.contains(index)
            let goal = lives ? rest(index, layout, hot: isCalm ? nil : hot, pointer: pointer) : layout.dot
            let size = !lives ? 0 : waiting.contains(index) ? 0.58 : 1 + (isCalm ? 0 : lift(index, layout, hot: hot, pointer: pointer))
            var drop = drops[index]
            if isCalm {
                drop = Drop(point: goal, size: size, name: drop.name)
            } else {
                let speed = CGFloat(2 * Double.pi / (isOpen ? 0.30 : 0.19)), damping: CGFloat = isOpen ? 0.66 : 0.96
                let dt = CGFloat(time) / CGFloat(parts)
                for _ in 0..<parts {
                    drop.velocity.dx += (speed * speed * (goal.x - drop.point.x) - 2 * damping * speed * drop.velocity.dx) * dt
                    drop.velocity.dy += (speed * speed * (goal.y - drop.point.y) - 2 * damping * speed * drop.velocity.dy) * dt
                    drop.sizeVelocity += (speed * speed * (size - drop.size) - 2 * damping * speed * drop.sizeVelocity) * dt
                    drop.point.x += drop.velocity.dx * dt
                    drop.point.y += drop.velocity.dy * dt
                    drop.size += drop.sizeVelocity * dt
                }
            }
            let named = lives && showsNames && !waiting.contains(index) && drop.size > 0.65
            drop.name = min(1, max(0, drop.name + CGFloat(time / (named ? 0.15 : -0.08))))
            let isAtRest = hypot(goal.x - drop.point.x, goal.y - drop.point.y) < 0.08 && hypot(drop.velocity.dx, drop.velocity.dy) < 1
                && abs(size - drop.size) < 0.002 && drop.name == (named ? 1 : 0)
            if isAtRest { drop = Drop(point: goal, size: size, name: drop.name) }
            if !isAtRest || waits { moves = true }
            drops[index] = drop
        }
        return moves
    }

    /// The icon under the pointer leans to it. Its neighbours make room.
    private func rest(_ index: Int, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?) -> CGPoint {
        let home = layout.slots[index].point
        guard let hot, layout.slots.indices.contains(hot) else { return home }
        let center = layout.slots[hot].point, s = layout.scale
        if index == hot {
            guard let pointer else { return home }
            let x = pointer.x - home.x, y = pointer.y - home.y, far = max(1, hypot(x, y) / (40 * s))
            return CGPoint(x: home.x + x / far * 0.26, y: home.y + y / far * 0.26)
        }
        let x = home.x - center.x, y = home.y - center.y, length = max(1, hypot(x, y))
        let near = pointer == nil ? 1 : max(0, 1 - layout.distance(hot, to: pointer ?? center) / (40 * s))
        let push = 12 * s * exp(-(length - 46 * s) / (56 * s)) * near
        return CGPoint(x: home.x + x / length * push, y: home.y + y / length * push)
    }

    private func lift(_ index: Int, _ layout: MiniBoxCenterLayout, hot: Int?, pointer: CGPoint?) -> CGFloat {
        guard hot != nil else { return 0 }
        guard let pointer else { return index == hot ? 0.30 : 0 }
        let gap = layout.distance(index, to: pointer) / (30 * layout.scale)
        return 0.30 * exp(-gap * gap / 2)
    }
}

@MainActor @Observable
final class MiniBoxCenterModel {
    static let moreToggleActionID = "center.more"

    @ObservationIgnored var face = MiniBoxCenterFace.miniBox
    var actions: [MiniBoxCenterAction] = []
    var layout: MiniBoxCenterLayout?
    var drops: [MiniBoxCenterMotion.Drop] = []
    var isOpen = false
    var isHoveringDot = false
    var showsMore = false
    var traceWaiting: Int?
    var traceClosed = false
    /// The app the person has in front, which "Ler esta janela" reads.
    var traceFront: (name: String, icon: NSImage)?
    var traceColumns = 3
    /// The small card is open, and not the whole menu.
    var traceIsCard = false
    /// Where the menu grows from: the side of the dot.
    var traceAnchor = UnitPoint.bottom
    var traceSearch: String?
    var traceMatches: [Int] {
        guard let query = traceSearch?.trimmingCharacters(in: .whitespaces), !query.isEmpty else { return Array(actions.indices) }
        return actions.indices.filter { actions[$0].title.localizedStandardContains(query) || actions[$0].detail.localizedStandardContains(query) }
    }
    var isAccessibleOpen = false
    var hot: Int?
    var tabEdge: Edge?
    var activePeek: MiniBoxCenterHoverPeek?
    var peekAnchorIndex: Int?
    var peekFrame: CGRect?

    var warning: String?
    /// What a tool does now: a recording, a question, a long job. The dot draws it and the Central offers its actions first.
    var status: MiniBoxCenterStatus?
    var badge = 0 {
        didSet { if badge > oldValue { show(.attention) } }
    }
    enum Flash { case attention, success }
    private(set) var flash: Flash?
    @ObservationIgnored private var fade: Task<Void, Never>?
    private var jobs: Set<UUID> = []
    var working: Bool { !jobs.isEmpty }

    var buttonName: String {
        let state = [warning, status?.label, badge > 0 ? L("\(badge) esperando você") : nil,
                     working ? L("Pensando") : nil, flash == .success ? L("Concluído") : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }
        let action = isOpen ? (canPick(hot).map { actions[$0].title }
            ?? (actions.contains { $0.id == face.clickID } ? face.clickTitle : L("Fechar a Central")))
            : face.clickTitle + L(" · Passe o cursor para ações")
        return ([action] + state).joined(separator: " · ")
    }

    func signal(_ event: MiniBoxCenterController.Signal) {
        switch event {
        case .started(let id): jobs.insert(id)
        case .cancelled(let id): jobs.remove(id)
        case .finished(let id):
            if jobs.remove(id) != nil { show(.success) }
        }
    }

    private func show(_ effect: Flash) {
        fade?.cancel()
        flash = effect
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(effect == .attention ? 250 : 600))
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
    }

    /// The name of the app the center reads, when it opened at the pointer and not at the dot.
    var subject: String?
    /// Kept places that stayed empty.
    var gone: Set<Int> = []
    var waiting: Set<Int> { Set(actions.indices.filter { actions[$0].isWaiting }).subtracting(gone) }
    func canPick(_ index: Int?) -> Int? { index.flatMap { actions.indices.contains($0) && !actions[$0].isWaiting ? $0 : nil } }
    @ObservationIgnored var onPress: () -> Void = {}
    @ObservationIgnored var onPick: (Int) -> Void = { _ in }
    @ObservationIgnored var onPickPeekRow: (@escaping @MainActor @Sendable () -> Void) -> Void = { action in action() }
    @ObservationIgnored var onExpandAccessible: () -> Void = {}
}

private enum Ink {
    static let body = MiniBoxTheme.Obsidian.elevated
    static let lifted = MiniBoxTheme.Obsidian.raised
    static let radar = MiniBoxTheme.PlaceAccent.radar.color
    static let chat = MiniBoxTheme.PlaceAccent.chat.color
    static let orb = MiniBoxTheme.FloatingOrb.self
}

// MARK: - Living Azure Floating Orb

/// Organic animated azure orb: direct click opens Chat; hovering expands orbital actions around it.
/// Contrast rim + dark-sapphire shadow stay legible over both light wallpapers and dark IDEs.
struct MiniBoxCenterDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel
    let scale: CGFloat
    /// The Center is drawn at the person's reading scale (`scale`), so its words use the same scale through the type API.
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }

    private var active: Bool { (model.isOpen && model.subject == nil) || model.isHoveringDot }
    private var success: Bool { model.flash == .success }
    private var attention: Bool { model.flash == .attention }

    private var auraTint: Color {
        if success { return MiniBoxTheme.signalGreen }
        if let status = model.status { return status.color }
        if attention || model.badge > 0 { return Ink.radar }
        return Ink.orb.aura
    }

    var body: some View {
        let side = 42 * scale
        let hovered = active
        Button(action: model.onPress) {
            ZStack {
                ripple
                orbBody(side: side, hovered: hovered)
            }
            .frame(width: side, height: side)
            .scaleEffect(hovered && !reduceMotion ? 1.07 : 1.0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: hovered)
        .animation(.easeOut(duration: 0.2), value: success)
        .miniBoxIconLabel(name: model.buttonName)
        .accessibilityHint(model.face.clickHint + L(" Passe o cursor ou abra o menu de contexto para revelar todas as ações."))
        .accessibilityAction(named: L("Mostrar todas as ações")) {
            model.onExpandAccessible()
        }
    }

    /// The halo around the dot. It breathes, and it is wider and stronger under the pointer.
    private func halo(side: CGFloat, hovered: Bool) -> MiniBoxOrbLight.Spot {
        let strength = (hovered ? 0.46 : reduceMotion ? 0.29 : 0.36) * (model.status == nil ? 1.0 : 0.85)
        let diameter = side + (hovered ? 12 : 10) * scale, soft = (hovered ? 13 : 10) * scale
        let breathes = !hovered && !reduceMotion
        return .init(color: NSColor(auraTint).withAlphaComponent(strength), diameter: diameter + soft, low: breathes ? 0.61 : 1, lowScale: breathes ? 0.95 : 1,
                     solid: Double((diameter - soft) / (diameter + soft)))
    }

    /// The two lights inside the glass.
    private func caustics(side: CGFloat) -> [MiniBoxOrbLight.Spot] {
        let rest = reduceMotion ? CGPoint(x: -4.5 * scale, y: -5 * scale) : .zero
        let swing = reduceMotion ? .zero : CGSize(width: 5.5 * scale, height: 5 * scale)
        return [
            .init(color: NSColor(Ink.orb.causticCyan).withAlphaComponent(0.56), middle: NSColor(Ink.orb.coreBright).withAlphaComponent(0.28), diameter: side, rest: rest, swing: swing),
            .init(color: NSColor(Ink.orb.aura).withAlphaComponent(0.48), diameter: side * 0.9, rest: CGPoint(x: -rest.x * 0.65, y: -rest.y * 0.75 + 4 * scale),
                  swing: CGSize(width: -swing.width * 0.65, height: -swing.height * 0.75)),
        ]
    }

    private func orbBody(side: CGFloat, hovered: Bool) -> some View {
        ZStack {
            MiniBoxOrbLight(spots: [halo(side: side, hovered: hovered)]).accessibilityHidden(true)

            // Deep sapphire-cobalt glass sphere + living internal liquid-light caustics
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Ink.orb.coreBright, Ink.orb.coreMid, Ink.orb.coreDeep],
                            center: .topLeading,
                            startRadius: 2 * scale,
                            endRadius: side * 0.95
                        )
                    )

                MiniBoxOrbLight(spots: caustics(side: side)).accessibilityHidden(true)

                // Top-leading glass sheen
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(hovered ? 0.46 : 0.36), .white.opacity(0.06), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: side * 0.68, height: side * 0.36)
                    .offset(y: -side * 0.20)
            }
            .frame(width: side, height: side)
            .clipShape(Circle())
            .overlay(
                Circle().strokeBorder(Ink.orb.darkContrastRim.opacity(0.58), lineWidth: 1.0 * scale)
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Ink.orb.rimHighlight.opacity(hovered ? 0.95 : 0.72), auraTint.opacity(0.65), Ink.orb.coreDeep.opacity(0.9)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: (hovered ? 1.5 : 1.15) * scale
                    )
                    .padding(0.8 * scale)
            )
            .shadow(color: Ink.orb.darkContrastRim.opacity(0.50), radius: 5 * scale, y: 2.5 * scale)

            if success {
                Circle()
                    .strokeBorder(MiniBoxTheme.signalGreen, lineWidth: 2.2 * scale)
                    .padding(-1.5 * scale)
                    .shadow(color: MiniBoxTheme.signalGreen.opacity(0.7), radius: 3.5 * scale)
            }
            if model.working, model.status == nil {
                CenterWorkingRim(scale: scale, still: reduceMotion).transition(.identity)
            }
            if let status = model.status {
                CenterStatusRing(status: status, scale: scale, still: reduceMotion)
            }

            core
        }
        .overlay(alignment: .topTrailing) {
            if model.badge > 0, model.warning == nil, model.status == nil {
                Text(model.badge > 99 ? "99+" : "\(model.badge)")
                    .font(metrics.font(10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                    .padding(.horizontal, 5 * scale)
                    .frame(minWidth: 17 * scale, minHeight: 17 * scale)
                    .background(Ink.radar, in: Capsule())
                    .overlay(Capsule().strokeBorder(Ink.orb.darkContrastRim.opacity(0.85), lineWidth: 1 * scale))
                    .offset(x: 4.5 * scale, y: -3.5 * scale)
            }
        }
    }

    private var ripple: some View {
        let pulse = attention
        return Circle()
            .strokeBorder(Ink.radar, lineWidth: 2.2 * scale)
            .scaleEffect(reduceMotion || pulse ? 1.12 : (active ? 1.32 : 1.48))
            .opacity(pulse ? 0.95 : 0)
            .animation(pulse ? nil : .easeOut(duration: 0.62), value: pulse)
    }

    @ViewBuilder private var core: some View {
        if model.warning != nil {
            let token = MiniBoxTheme.actionToken(for: .warning)
            Image(systemName: "exclamationmark.triangle.fill")
                .font(metrics.iconFont(15, weight: .semibold))
                .foregroundStyle(token.foregroundColor)
                .frame(width: 28 * scale, height: 28 * scale)
                .background(token.backgroundColor, in: Circle())
        } else if let status = model.status {
            CenterStatusCore(status: status, scale: scale)
        } else if success {
            Image(systemName: "checkmark")
                .font(metrics.iconFont(15, weight: .bold))
                .foregroundStyle(.white)
        } else {
            Image(systemName: model.face.mark)
                .font(metrics.iconFont(15.5, weight: .semibold))
                .foregroundStyle(.white.opacity(active ? 1.0 : 0.92))
                .shadow(color: Ink.orb.darkContrastRim.opacity(0.45), radius: 2 * scale, y: 1 * scale)
        }
    }
}

/// The ring of a status. A recording breathes slowly (still with Reduce Motion), a pause and a question stay steady,
/// a long job fills a thin ring.
struct CenterStatusRing: View {
    let status: MiniBoxCenterStatus
    let scale: CGFloat
    let still: Bool
    @State private var breathing = false
    @State private var turning = false

    var body: some View {
        let color = status.color
        ZStack {
            switch status.kind {
            case .recording:
                Circle().strokeBorder(color, lineWidth: 2.6 * scale).padding(-2.5 * scale)
                    .opacity(breathing ? 0.45 : 1)
                    .shadow(color: color.opacity(breathing ? 0.15 : 0.55), radius: 4 * scale)
            case .paused, .asking:
                Circle().strokeBorder(color, lineWidth: 2.6 * scale).padding(-2.5 * scale)
            case .transcribing:
                Circle().strokeBorder(color.opacity(0.22), lineWidth: 1.6 * scale).padding(-2.5 * scale)
                Circle().inset(by: 0.8 * scale).trim(from: 0, to: max(0.04, min(1, status.progress ?? 0.3)))
                    .stroke(color, style: StrokeStyle(lineWidth: 1.6 * scale, lineCap: .round))
                    .rotationEffect(.degrees(turning ? 270 : -90))
                    .padding(-2.5 * scale)
            }
        }
        .onChange(of: still || status.kind != .recording, initial: true) { _, calm in
            withAnimation(calm ? nil : .easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                breathing = !calm
            }
        }
        // A job without a share (one long request) turns slowly instead of filling.
        .onChange(of: still || status.kind != .transcribing || status.progress != nil, initial: true) { _, calm in
            withAnimation(calm ? nil : .linear(duration: 2.4).repeatForever(autoreverses: false)) {
                turning = !calm
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The middle of the dot during a status: a red point while recording, a pause sign, a question mark on amber, a wave.
struct CenterStatusCore: View {
    let status: MiniBoxCenterStatus
    let scale: CGFloat
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }

    var body: some View {
        switch status.kind {
        case .recording:
            Circle().fill(status.color).frame(width: 14 * scale, height: 14 * scale)
                .shadow(color: status.color.opacity(0.65), radius: 3 * scale)
        case .paused:
            Image(systemName: "pause.fill").font(metrics.iconFont(13, weight: .bold)).foregroundStyle(status.color)
        case .asking:
            // Dark ink on amber (R18).
            Image(systemName: "questionmark").font(metrics.iconFont(14, weight: .heavy))
                .foregroundStyle(Ink.body)
                .frame(width: 24 * scale, height: 24 * scale).background(status.color, in: Circle())
        case .transcribing:
            Image(systemName: "waveform").font(metrics.iconFont(14, weight: .semibold)).foregroundStyle(.white)
        }
    }
}

/// The words next to the dot: the time of a recording, "Pausada", the question, how far a transcript is.
/// It takes no clicks: clicking the orb opens Chat; hovering opens the actions.
struct MiniBoxCenterStatusLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel
    let scale: CGFloat
    /// The label sits left of the dot, so its words end next to it.
    let leading: Bool
    var metrics: MiniBoxScaleMetrics { MiniBoxScaleMetrics(text: Double(scale)) }

    var body: some View {
        if let status = model.status, !model.isOpen {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6 * scale) {
                    if status.kind == .recording {
                        Circle().fill(status.color).frame(width: 7 * scale, height: 7 * scale)
                    }
                    Text(status.sideText(at: context.date))
                        .font(metrics.font(status.kind == .asking ? 12 : 12.5, weight: .semibold, design: status.kind == .asking ? .default : .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(leading ? .trailing : .leading)
                    if status.kind == .recording, let levels = status.levels, !levels.isEmpty, !reduceMotion {
                        Canvas { ctx, size in
                            let count = 5
                            let step = size.width / CGFloat(count)
                            for idx in 0..<count {
                                let sample = levels.count - count + idx
                                let rms = sample < 0 ? 0 : levels[sample]
                                let barH = max(2 * scale, size.height * min(1, CGFloat(rms).squareRoot() * 1.6))
                                let rect = CGRect(x: CGFloat(idx) * step, y: (size.height - barH) / 2, width: step * 0.58, height: barH)
                                ctx.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .color(Ink.orb.causticCyan))
                            }
                        }
                        .frame(width: 16 * scale, height: 14 * scale)
                    }
                }
                .padding(.horizontal, 10 * scale).padding(.vertical, 5 * scale)
                .background(Ink.orb.pillBackdrop.opacity(0.95), in: Capsule())
                .overlay(Capsule().strokeBorder(status.color.opacity(0.72), lineWidth: 1 * scale))
                .shadow(color: .black.opacity(0.38), radius: 5 * scale, y: 2 * scale)
                .frame(maxWidth: 226 * scale, alignment: leading ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .trailing : .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct CenterWorkingRim: View {
    let scale: CGFloat
    let still: Bool
    @State private var spinning = false

    var body: some View {
        Circle().trim(from: 0, to: 0.34)
            .stroke(
                LinearGradient(colors: [.white, Ink.orb.causticCyan], startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round)
            )
            .padding(-2.5 * scale)
            .shadow(color: Ink.orb.causticCyan.opacity(0.55), radius: 3 * scale)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onChange(of: still, initial: true) { _, calm in
                withAnimation(calm ? nil : .linear(duration: 2.0).repeatForever(autoreverses: false)) {
                    spinning = !calm
                }
            }
    }
}

// MARK: - Bloom (Spatial-Inspired Orbital Constellation)

/// Satellites bloom organically from the azure orb into the open screen shape, connected by an optical guide and beam.
struct MiniBoxCenterBloom: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: MiniBoxCenterModel

    var body: some View {
        if let layout = model.layout, model.drops.count == model.actions.count, layout.slots.count == model.actions.count {
            let points = model.drops.map { local($0.point, layout) }
            let openProgress = max(0, min(1, model.drops.first?.size ?? 0))
            ZStack(alignment: .topLeading) {
                orbitGuide(layout, progress: openProgress)
                if model.isOpen, !reduceMotion {
                    bloomHalo(layout, progress: openProgress)
                }
                if let subject = model.subject { hub(subject, layout) }
                if let hot = model.hot, points.indices.contains(hot), model.isOpen {
                    opticalTether(
                        layout,
                        to: points[hot],
                        targetDropSize: max(1, model.drops[hot].size),
                        color: model.actions[hot].color
                    )
                }
                ForEach(Array(model.actions.enumerated()), id: \.offset) { index, action in
                    row(action, index, layout, at: points[index])
                }
                if model.isOpen, let peek = model.activePeek, let frame = model.peekFrame {
                    MiniBoxCenterPeekCard(peek: peek, scale: layout.scale) { actionBlock in
                        model.onPickPeekRow(actionBlock)
                    }
                    .frame(width: frame.width, height: frame.height)
                    .position(
                        x: frame.midX - layout.area.minX,
                        y: layout.area.maxY - frame.midY
                    )
                    .zIndex(10)
                    .transition(.opacity)
                }
            }
            .frame(width: layout.area.width, height: layout.area.height)
        }
    }

    private func local(_ point: CGPoint, _ layout: MiniBoxCenterLayout) -> CGPoint {
        CGPoint(x: point.x - layout.area.minX, y: layout.area.maxY - point.y)
    }

    /// Subtle translucent sapphire constellation arc tying the satellites back to the floating orb.
    @ViewBuilder
    private func orbitGuide(_ layout: MiniBoxCenterLayout, progress: CGFloat) -> some View {
        let center = local(layout.dot, layout)
        let alpha = min(1, max(0, progress * 1.3))
        if alpha > 0.04 {
            ZStack {
                if layout.form == .ring {
                    Circle()
                        .strokeBorder(
                            Ink.orb.orbitTrack.opacity(0.28 * alpha),
                            style: StrokeStyle(lineWidth: 1.0 * layout.scale, dash: [3.5 * layout.scale, 5.5 * layout.scale])
                        )
                        .frame(width: layout.ringRadius * 2, height: layout.ringRadius * 2)
                        .position(center)

                    Circle()
                        .strokeBorder(Ink.orb.causticCyan.opacity(0.20 * alpha), lineWidth: 1.0 * layout.scale)
                        .frame(width: 58 * layout.scale, height: 58 * layout.scale)
                        .position(center)
                } else if layout.slots.count > 1 {
                    let slotPoints = layout.slots.map { local($0.point, layout) }
                    Path { path in
                        path.move(to: slotPoints[0])
                        for i in 1..<slotPoints.count {
                            let prev = slotPoints[i - 1]
                            let curr = slotPoints[i]
                            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                            path.addQuadCurve(to: mid, control: prev)
                        }
                        if let last = slotPoints.last {
                            path.addLine(to: last)
                        }
                    }
                    .stroke(
                        Ink.orb.orbitTrack.opacity(0.26 * alpha),
                        style: StrokeStyle(lineWidth: 1.1 * layout.scale, lineCap: .round, dash: [3.5 * layout.scale, 5 * layout.scale])
                    )
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The middle of a center that opened at the pointer: what it reads, and that it still thinks.
    private func hub(_ subject: String, _ layout: MiniBoxCenterLayout) -> some View {
        let size = model.drops.first?.size ?? 0, center = local(layout.dot, layout)
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [Ink.orb.causticCyan, Ink.orb.coreMid], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 12 * layout.scale, height: 12 * layout.scale)
                .shadow(color: Ink.orb.aura.opacity(0.75), radius: 5 * layout.scale)
            if !model.waiting.isEmpty, !reduceMotion {
                Image(systemName: "circle.dotted").font(layout.metrics.iconFont(24, weight: .medium)).foregroundStyle(Ink.orb.causticCyan)
                    .symbolEffect(.variableColor.iterative.reversing)
            }
            if layout.form == .ring, !subject.isEmpty {
                Text(subject).font(layout.metrics.font(10.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.white).padding(.horizontal, 8 * layout.scale).padding(.vertical, 3 * layout.scale)
                    .background(Ink.orb.pillBackdrop.opacity(0.95), in: Capsule())
                    .overlay(Capsule().strokeBorder(Ink.orb.orbitTrack.opacity(0.35), lineWidth: 0.75))
                    .frame(maxWidth: 112 * layout.scale).offset(y: 30 * layout.scale)
            }
        }
        .opacity(min(1, max(0, size * 1.8))).position(center)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Soft azure bloom wave that dissolves cleanly once satellites reach resting radius.
    private func bloomHalo(_ layout: MiniBoxCenterLayout, progress: CGFloat) -> some View {
        let center = local(layout.dot, layout)
        let ringSize = (40 + progress * 92) * layout.scale
        let fade = progress >= 0.92 ? 0 : max(0, min(1, 1 - progress / 0.92)) * 0.42
        return Circle()
            .stroke(
                LinearGradient(colors: [Ink.orb.causticCyan, Ink.orb.aura, Ink.chat], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.6 * layout.scale
            )
            .frame(width: ringSize, height: ringSize)
            .blur(radius: 1.2 * layout.scale)
            .opacity(fade)
            .position(center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Spatial-inspired dual-layer optical beam from the orb's perimeter toward the hovered satellite's rim.
    private func opticalTether(_ layout: MiniBoxCenterLayout, to endCenter: CGPoint, targetDropSize: CGFloat, color: Color) -> some View {
        let orbCenter = local(layout.dot, layout)
        let dx = endCenter.x - orbCenter.x
        let dy = endCenter.y - orbCenter.y
        let dist = max(1, hypot(dx, dy))
        let ux = dx / dist
        let uy = dy / dist
        let startInset: CGFloat = model.subject == nil ? 24 * layout.scale : 9 * layout.scale
        let endInset: CGFloat = layout.radius * targetDropSize + 5 * layout.scale
        let start = dist > startInset + 8 ? CGPoint(x: orbCenter.x + ux * startInset, y: orbCenter.y + uy * startInset) : orbCenter
        let end = dist > endInset + startInset + 6 ? CGPoint(x: endCenter.x - ux * endInset, y: endCenter.y - uy * endInset) : endCenter

        let isSideways = layout.form == .column || layout.form == .fan
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let slightBow: CGFloat = abs(dy) < 4 * layout.scale && abs(dx) > 4 * layout.scale ? -6 * layout.scale : 0
        let curve = Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: isSideways ? CGPoint(x: middle.x, y: start.y + slightBow) : CGPoint(x: start.x, y: middle.y),
                          control2: isSideways ? CGPoint(x: middle.x, y: end.y + slightBow) : CGPoint(x: end.x, y: middle.y))
        }
        return ZStack {
            curve
                .stroke(color.opacity(0.32), style: StrokeStyle(lineWidth: 6.5 * layout.scale, lineCap: .round))
                .blur(radius: 3.5 * layout.scale)
            curve
                .stroke(
                    LinearGradient(colors: [Ink.orb.causticCyan.opacity(0.75), color, .white.opacity(0.95)], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 2.0 * layout.scale, lineCap: .round)
                )
            Circle()
                .fill(Ink.orb.causticCyan)
                .frame(width: 5 * layout.scale, height: 5 * layout.scale)
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 0.7))
                .position(start)
        }
        .shadow(color: color.opacity(0.8), radius: 5 * layout.scale)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder
    private func row(_ action: MiniBoxCenterAction, _ index: Int, _ layout: MiniBoxCenterLayout, at point: CGPoint) -> some View {
        let drop = model.drops[index]
        let isHot = model.hot == index
        let isMoreToggle = action.id == MiniBoxCenterModel.moreToggleActionID
        let side = layout.slots[index].name
        let quick: Animation? = reduceMotion ? nil : MiniBoxTheme.Motion.pop
        // The name starts near its icon and slides out.
        let gap = (layout.radius * max(1, drop.size) + 8 * layout.scale) - (1 - drop.name) * 12 * layout.scale
        let isOtherHot = model.hot != nil && !isHot
        // With an odd action count two icons share the bottom of the ring. Grow their labels apart.
        let offset = layout.slots[index].point.x - layout.dot.x
        let paired = layout.form == .ring && side.isVertical && abs(offset) > 1
        let anchor = CGPoint(x: point.x + side.x * gap, y: point.y + side.y * gap)
        let area = CGRect(origin: .zero, size: layout.area.size)
        Button { model.onPick(index) } label: {
            bubble(action, isHot, isMoreToggle: isMoreToggle, layout: layout)
                .frame(width: layout.radius * 2, height: layout.radius * 2)
                .animation(quick, value: isHot)
                .scaleEffect(max(0.01, drop.size))
                .opacity(isOtherHot ? 0.84 : 1.0)
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: action.isWaiting ? L("Pensando") : action.title,
                          shortcut: action.key == "\0" ? nil : String(action.key).uppercased())
        .position(point)
        .zIndex(isHot ? 2 : 0)
        .accessibilityHint(action.detail)
        .accessibilityHidden(model.gone.contains(index))
        Color.clear.frame(width: 0, height: 0)
            .overlay(alignment: side.alignment) {
                label(action, isHot, isMoreToggle: isMoreToggle, layout: layout, isStacked: layout.form == .row)
                    .animation(quick, value: isHot)
                    .opacity(isOtherHot && side.isVertical && layout.form == .row ? 0.35 : (isOtherHot ? 0.82 : 1.0))
                    .animation(quick, value: isOtherHot)
                    .visualEffect { content, proxy in
                        let x = anchor.x - (1 - side.x) * proxy.size.width / 2
                        let y = anchor.y - (1 - side.y) * proxy.size.height / 2
                        let shift = paired ? (offset < 0 ? -0.5 : 0.5) * proxy.size.width : 0
                        let frame = CGRect(origin: CGPoint(x: x + shift, y: y), size: proxy.size)
                        let safe = FluidSpatialLayout.clamp(frame, to: area, margin: 8)
                        return content.offset(x: safe.minX - x, y: safe.minY - y)
                    }
            }
            .position(anchor)
            .opacity(drop.name)
            .zIndex(isHot ? 3 : 1)
            .accessibilityHidden(true)
    }

    private func bubble(_ action: MiniBoxCenterAction, _ isHot: Bool, isMoreToggle: Bool, layout: MiniBoxCenterLayout) -> some View {
        let accent = isMoreToggle ? Ink.orb.causticCyan : action.color
        return ZStack {
            if isHot {
                Circle()
                    .fill(accent.opacity(0.32))
                    .frame(width: layout.radius * 2.6, height: layout.radius * 2.6)
                    .blur(radius: 7 * layout.scale)
            }
            Circle().fill(isHot ? accent : Ink.orb.satelliteSurface.opacity(0.96))
            if isHot {
                Circle()
                    .fill(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .center))
            }
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: isHot
                            ? [.white.opacity(0.95), accent]
                            : [.white.opacity(0.28), accent.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: (isHot ? 1.8 : 1.1) * layout.scale
                )
            Image(systemName: action.symbol)
                .font(layout.metrics.iconFont(isMoreToggle ? 14 : 15.5, weight: .semibold))
                .foregroundStyle(isHot ? MiniBoxTheme.Obsidian.darkInk : accent)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isHot)
                .symbolEffect(.bounce, value: action.isWaiting && !reduceMotion)
        }
        .shadow(color: isHot ? accent.opacity(0.72) : Ink.orb.darkContrastRim.opacity(0.55),
                radius: (isHot ? 13 : 6) * layout.scale,
                y: (isHot ? 0 : 2.5) * layout.scale)
        .overlay(alignment: .topTrailing) {
            if action.badge > 0 {
                Text("\(action.badge)").font(layout.metrics.font(10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(MiniBoxTheme.Obsidian.darkInk).padding(.horizontal, 4.5 * layout.scale)
                    .frame(minWidth: 17 * layout.scale, minHeight: 17 * layout.scale)
                    .background(isHot ? Color.white : accent, in: Capsule())
                    .offset(x: 5 * layout.scale, y: -4 * layout.scale)
            }
        }
    }

    private func compactTitle(for action: MiniBoxCenterAction, isHot: Bool) -> String {
        guard !isHot else { return action.title }
        switch action.id {
        case "prism": return L("Chat")
        case "snapshot": return L("Capturar")
        case "prism.selection": return L("Explicar")
        case "prism.presentation": return L("Apresentar")
        case "prism.anonymous": return L("Anônimo")
        default: return action.title
        }
    }

    /// Clean caption pill beside each satellite; expands on hover to show description + shortcut keycap.
    private func label(_ action: MiniBoxCenterAction, _ isHot: Bool, isMoreToggle: Bool, layout: MiniBoxCenterLayout, isStacked: Bool) -> some View {
        let accent = isMoreToggle ? Ink.orb.causticCyan : action.color
        let title = compactTitle(for: action, isHot: isHot)
        let corner = Ink.orb.pillRadius * layout.scale
        return HStack(spacing: 9 * layout.scale) {
            VStack(alignment: isStacked && !isHot ? .center : .leading, spacing: 1.5 * layout.scale) {
                Text(isStacked && !isHot ? title.replacingFirstSpace : title)
                    .font(layout.metrics.font(isStacked && !isHot ? 11.5 : 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if isHot, !action.detail.isEmpty {
                    Text(action.detail)
                        .font(layout.metrics.font(11))
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                }
            }
            if !action.shortcut.isEmpty, isHot || !isStacked {
                Text(action.shortcut)
                    .font(layout.metrics.font(10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(isHot ? accent : MiniBoxTheme.Obsidian.faint)
                    .padding(.horizontal, isHot ? 6 * layout.scale : 0)
                    .padding(.vertical, isHot ? 2 * layout.scale : 0)
                    .background(isHot ? accent.opacity(0.16) : .clear, in: Capsule())
            }
        }
        .frame(maxWidth: MiniBoxCenterLayout.nameLength * layout.scale)
        .fixedSize()
        .padding(.horizontal, (isStacked && !isHot ? 8 : 11) * layout.scale)
        .padding(.vertical, (isHot ? 6.5 : 5) * layout.scale)
        .background(isHot ? Ink.orb.satelliteSurfaceHot.opacity(0.97) : Ink.orb.pillBackdrop.opacity(0.94),
                    in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(isHot ? accent.opacity(0.72) : .white.opacity(0.14), lineWidth: isHot ? 1.2 : 0.8)
        )
        .shadow(color: Ink.orb.darkContrastRim.opacity(0.55), radius: (isHot ? 10 : 6) * layout.scale, y: 2.5 * layout.scale)
    }
}

private extension String {
    var replacingFirstSpace: String {
        guard let space = firstIndex(of: " ") else { return self }
        return String(self[..<space]) + "\n" + self[index(after: space)...]
    }
}

private extension MiniBoxCenterLayout.NameSide {
    /// The name grows away from its icon.
    var alignment: Alignment {
        switch self { case .left: .trailing; case .right: .leading; case .above: .bottom; case .below: .top }
    }
    var x: CGFloat { self == .left ? -1 : self == .right ? 1 : 0 }
    /// Down is positive in a view.
    var y: CGFloat { self == .above ? -1 : self == .below ? 1 : 0 }
    var isVertical: Bool { self == .above || self == .below }
}

/// Translucent 2nd-level hover card anchored beside a satellite bubble (e.g. Contas IA quota peek).
public struct MiniBoxCenterPeekCard: View {
    public let peek: MiniBoxCenterHoverPeek
    public let scale: CGFloat
    public let onRunAction: (@escaping @MainActor @Sendable () -> Void) -> Void

    @State private var hoveredRowID: String?
    @State private var hoveredFooter = false

    public init(
        peek: MiniBoxCenterHoverPeek,
        scale: CGFloat = 1.0,
        onRunAction: @escaping (@escaping @MainActor @Sendable () -> Void) -> Void
    ) {
        self.peek = peek
        self.scale = scale
        self.onRunAction = onRunAction
    }

    private var metrics: MiniBoxScaleMetrics {
        MiniBoxScaleMetrics(text: Double(scale))
    }

    public var body: some View {
        let radius = MiniBoxTheme.Radius.card * scale
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let rowRadius = MiniBoxTheme.Radius.control * scale
        let rowShape = RoundedRectangle(cornerRadius: rowRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 6 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                Text(peek.title)
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 4 * scale)
                Text(peek.subtitle)
                    .font(metrics.font(10.5, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4 * scale)

            VStack(spacing: 4 * scale) {
                ForEach(peek.rows) { row in
                    let isHovered = hoveredRowID == row.id
                    Button {
                        onRunAction(row.onSelect)
                    } label: {
                        HStack(spacing: 8 * scale) {
                            Image(systemName: row.symbol)
                                .font(metrics.font(11.5, weight: .semibold))
                                .foregroundStyle(toneColor(row.tone))
                                .frame(width: 16 * scale)

                            VStack(alignment: .leading, spacing: 2 * scale) {
                                HStack(spacing: 4 * scale) {
                                    Text(row.title)
                                        .font(metrics.font(11.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 4 * scale)
                                    Text(row.statusText)
                                        .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(toneColor(row.tone))
                                        .lineLimit(1)
                                }

                                HStack(spacing: 6 * scale) {
                                    Text(row.subtitle)
                                        .font(metrics.font(10))
                                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if let pct = row.usedPercent {
                                        GeometryReader { barGeo in
                                            let fraction = max(0, min(1, pct / 100.0))
                                            ZStack(alignment: .leading) {
                                                Capsule(style: .continuous)
                                                    .fill(MiniBoxTheme.Obsidian.line)
                                                Capsule(style: .continuous)
                                                    .fill(toneColor(row.tone))
                                                    .frame(width: barGeo.size.width * fraction)
                                            }
                                        }
                                        .frame(width: 44 * scale, height: 4 * scale)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8 * scale)
                        .padding(.vertical, 5.5 * scale)
                        .background(
                            isHovered ? Ink.orb.satelliteSurfaceHot.opacity(0.95) : MiniBoxTheme.Obsidian.elevated.opacity(0.75),
                            in: rowShape
                        )
                        .overlay(
                            rowShape.strokeBorder(
                                isHovered ? toneColor(row.tone).opacity(0.6) : MiniBoxTheme.Obsidian.line,
                                lineWidth: 0.75
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hoveredRowID = inside ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID)
                    }
                }
            }

            Button {
                onRunAction(peek.onOpenFull)
            } label: {
                HStack(spacing: 6 * scale) {
                    Text(peek.footerTitle)
                        .font(metrics.font(11.5, weight: .semibold))
                    Spacer(minLength: 4 * scale)
                    Image(systemName: "arrow.right")
                        .font(metrics.font(10.5, weight: .semibold))
                }
                .foregroundStyle(MiniBoxTheme.Calm.accentInk.color)
                .padding(.horizontal, 8 * scale)
                .padding(.vertical, 5 * scale)
                .background(
                    hoveredFooter ? MiniBoxTheme.Calm.rowHover.color : MiniBoxTheme.Obsidian.raised.opacity(0.7),
                    in: rowShape
                )
            }
            .buttonStyle(.plain)
            .onHover { hoveredFooter = $0 }
        }
        .padding(10 * scale)
        .background(Ink.orb.pillBackdrop.opacity(0.96), in: shape)
        .overlay(shape.strokeBorder(Ink.orb.orbitTrack.opacity(0.5), lineWidth: 1.0))
        .shadow(color: Ink.orb.darkContrastRim.opacity(0.65), radius: 16 * scale, y: 4 * scale)
    }

    private func toneColor(_ tone: MiniBoxCenterPeekRow.Tone) -> Color {
        switch tone {
        case .ok: return MiniBoxTheme.signalGreen
        case .caution: return MiniBoxTheme.signalAmber
        case .critical: return MiniBoxTheme.signalCritical
        case .neutral: return MiniBoxTheme.Obsidian.muted
        }
    }
}
