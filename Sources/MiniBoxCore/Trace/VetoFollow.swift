import AppKit
import SwiftUI

/// Decides if the page moves with an answer that is being written. The person decides, never the text: scrolling back or
/// pressing on the words means reading, and going to the end means following again.
package struct VetoFollowRule: Equatable, Sendable {
    /// So near the end that it counts as the end.
    package static let near: CGFloat = 40
    package private(set) var isOn = false

    package init() {}

    /// A new question, or "go to the end".
    package mutating func asked() { isOn = true }
    package mutating func reads() { isOn = false }
    /// An answer began by itself, for example after "try again".
    package mutating func began(distance: CGFloat) { if distance <= Self.near { isOn = true } }

    /// `step` is how far the person moved: more than zero is toward the end.
    package mutating func moved(_ step: CGFloat, distance: CGFloat) {
        if step < 0, distance > 1 { isOn = false } else if step > 0, distance <= Self.near { isOn = true }
    }

    /// The part of the way for one frame. It starts fast and lands softly, so a new line never jumps.
    package static func step(_ way: CGFloat, dt: TimeInterval) -> CGFloat {
        abs(way) <= 0.5 ? way : way * (1 - exp(-min(dt, 0.1) / 0.11))
    }
}

/// Moves one scroll view with the answer.
@MainActor
@Observable
package final class VetoFollower: NSObject {
    /// The end of the text is out of sight, below.
    package private(set) var isAway = false
    @ObservationIgnored package private(set) var rule = VetoFollowRule()
    @ObservationIgnored package private(set) var isWriting = false
    @ObservationIgnored package var isStill = false
    /// For tests, that have no display.
    @ObservationIgnored var isSeen: Bool?
    @ObservationIgnored private weak var scroll: NSScrollView?
    @ObservationIgnored private weak var tail: NSView?
    @ObservationIgnored private var isMine = false
    @ObservationIgnored private var seen = CGRect.null
    @ObservationIgnored private var height: CGFloat = 0
    /// The tools under the answer come after its last word.
    @ObservationIgnored private var follows = Date.distantPast
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval?
    @ObservationIgnored private var press: Any?

    package override init() { super.init() }

    /// A question was sent, or the person wants to be at the end.
    package func goToEnd() {
        rule.asked()
        follows = Date(timeIntervalSinceNow: 1.2)
        glide()
    }

    package func write(_ now: Bool) {
        guard now != isWriting else { return }
        isWriting = now
        if now { rule.began(distance: distance ?? .infinity) } else { follows = Date(timeIntervalSinceNow: 1.2) }
        glide()
    }

    /// `tail` ends where the text ends.
    package func attach(_ tail: NSView) {
        guard let host = tail.enclosingScrollView, let page = host.documentView else { return }
        self.tail = tail
        guard scroll !== host else { return look() }
        let center = NotificationCenter.default
        center.removeObserver(self)
        scroll = host
        seen = .null
        host.contentView.postsBoundsChangedNotifications = true
        page.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: host.contentView)
        center.addObserver(self, selector: #selector(grew), name: NSView.frameDidChangeNotification, object: page)
        if press == nil {
            press = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        }
        measure()
        look()
        glide()
    }

    package func detach() {
        NotificationCenter.default.removeObserver(self)
        press.map(NSEvent.removeMonitor)
        press = nil
        rest()
        scroll = nil
        tail = nil
    }

    private var distance: CGFloat? {
        guard let scroll, let page = scroll.documentView else { return nil }
        let visible = scroll.documentVisibleRect
        return page.isFlipped ? page.bounds.maxY - visible.maxY : visible.minY - page.bounds.minY
    }

    private func pressed(_ event: NSEvent) {
        guard let scroll, event.window === scroll.window else { return }
        press(at: scroll.contentView.convert(event.locationInWindow, from: nil))
    }

    /// Selecting a sentence, or holding a line with a press, must not have the text run away.
    package func press(at point: CGPoint) {
        guard let scroll, isWriting, scroll.contentView.bounds.contains(point) else { return }
        rule.reads()
        rest()
    }

    private func measure() {
        guard let scroll, let page = scroll.documentView else { return }
        seen = scroll.documentVisibleRect
        height = page.bounds.height
    }

    @objc private func moved() {
        guard let scroll, let page = scroll.documentView, let distance else { return }
        let visible = scroll.documentVisibleRect
        // With the same sizes and without this class, only the person moves the page.
        // A size comes back with a rounding error, so it is never compared as equal.
        let isSame = abs(seen.width - visible.width) < 0.5 && abs(seen.height - visible.height) < 0.5 && abs(height - page.bounds.height) < 0.5
        if !isMine, !seen.isNull, isSame {
            rule.moved((visible.minY - seen.minY) * (page.isFlipped ? 1 : -1), distance: distance)
            if !rule.isOn { rest() }
        }
        measure()
        look()
    }

    @objc private func grew() {
        measure()
        look()
        glide()
    }

    private func look() {
        guard let scroll, let tail, let page = scroll.documentView else { return }
        let end = tail.convert(tail.bounds, to: page), visible = scroll.documentVisibleRect
        let isAway = (page.isFlipped ? end.maxY - visible.maxY : visible.minY - end.minY) > VetoFollowRule.near
        // A view that is being laid out must not change another one.
        if isAway != self.isAway { DispatchQueue.main.async { [weak self] in if self?.isAway != isAway { self?.isAway = isAway } } }
    }

    // MARK: The movement

    private var isFollowing: Bool { rule.isOn && (isWriting || Date() < follows) }

    private func glide() {
        guard isFollowing, let scroll, let distance, distance > 0.5 else { return }
        // Behind another window there are no frames, and nobody to see them. The text is at the end when the person comes back.
        if isStill || !(isSeen ?? (scroll.window?.occlusionState.contains(.visible) == true)) {
            rest()
            return go(by: distance)
        }
        guard link == nil else { return }
        lastFrame = nil
        let link = scroll.displayLink(target: self, selector: #selector(frame))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = lastFrame.map { link.timestamp - $0 } ?? 1.0 / 60
        lastFrame = link.timestamp
        advance(by: dt)
    }

    /// One frame. At the end it stops asking for more.
    package func advance(by dt: TimeInterval) {
        guard isFollowing, let distance, distance > 0.5 else { return rest() }
        go(by: VetoFollowRule.step(distance, dt: dt))
    }

    private func go(by way: CGFloat) {
        guard let scroll, let page = scroll.documentView else { return }
        let clip = scroll.contentView
        var goal = clip.bounds
        goal.origin.y += page.isFlipped ? way : -way
        goal = clip.constrainBoundsRect(goal)
        isMine = true
        clip.scroll(to: goal.origin)
        scroll.reflectScrolledClipView(clip)
        isMine = false
        measure()
        look()
    }

    private func rest() {
        link?.invalidate()
        link = nil
        lastFrame = nil
    }
}

/// Put it behind the last text of a scroll view: it tells the follower where the text ends.
package struct VetoFollowTail: NSViewRepresentable {
    private let follower: VetoFollower
    package init(_ follower: VetoFollower) { self.follower = follower }

    package func makeNSView(context: Context) -> Tail { Tail(follower) }
    package func updateNSView(_ view: Tail, context: Context) { if view.window != nil { follower.attach(view) } }
    package static func dismantleNSView(_ view: Tail, coordinator: ()) {}

    package final class Tail: NSView {
        private weak var follower: VetoFollower?
        init(_ follower: VetoFollower) {
            self.follower = follower
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        package override func hitTest(_ point: NSPoint) -> NSView? { nil }
        package override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { follower?.attach(self) }
        }
    }
}

/// The way back to the end. It is there only while the end is out of sight.
package struct VetoFollowPill: View {
    private let follower: VetoFollower
    private let isWriting: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var motion = VetoMotion()

    package init(_ follower: VetoFollower, isWriting: Bool) {
        self.follower = follower
        self.isWriting = isWriting
    }

    package var body: some View {
        let palette = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: VetoTrace.buttonRadius)
        ZStack {
            if follower.isAway {
                Button(action: follower.goToEnd) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down").vetoIcon(14, weight: .semibold)
                        // Without an answer on its way, the arrow is enough.
                        if isWriting { VetoText(L("Acompanhar a resposta"), role: .label, id: "follow", weight: .medium) }
                    }
                    .padding(.horizontal, isWriting ? 14 : 0).frame(minWidth: 40 * metrics.text, minHeight: 40 * metrics.text)
                    .foregroundStyle(palette.focus.color)
                    .background(palette.place.color, in: shape)
                    .overlay { shape.strokeBorder(palette.focus.color.opacity(0.6)).allowsHitTesting(false) }
                    .contentShape(shape)
                }
                .buttonStyle(VetoPress()).miniBoxIconLabel(name: isWriting ? L("Acompanhar a resposta") : L("Ir para o fim"))
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .animation(motion.animation, value: follower.isAway)
    }
}
