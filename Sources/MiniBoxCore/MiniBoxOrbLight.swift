import AppKit
import SwiftUI

/// The light that moves inside the dot, and the halo around it. Core Animation moves them, so a dot that rests costs this
/// app no work: before, the whole dot was drawn again 20 times a second.
struct MiniBoxOrbLight: NSViewRepresentable {
    /// A soft round light and the slow waves it follows.
    struct Spot: Equatable {
        var color: NSColor
        var middle: NSColor?
        var diameter: CGFloat
        /// Where it rests, from the center, down is positive.
        var rest = CGPoint.zero
        var swing = CGSize.zero
        /// Opacity and size at the lowest of the breath. 1 does not breathe.
        var low: Float = 1
        var lowScale: CGFloat = 1
        /// Full color up to here, from 0 to 1, and from there it fades.
        var solid = 0.0
    }

    /// Seconds of one wave: across, down and the breath. Different, so the path does not look repeated.
    static let waves = (x: 7.39, y: 5.71, breath: 5.46)
    let spots: [Spot]

    func makeNSView(context: Context) -> Light { Light() }
    func updateNSView(_ view: Light, context: Context) { view.spots = spots }

    final class Light: NSView {
        var spots: [Spot] = [] { didSet { if spots != oldValue { rebuild() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            setAccessibilityElement(false)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        /// The button under it gets the click and the hover.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); place() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { rebuild() } }

        private func rebuild() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            for spot in spots {
                let light = CAGradientLayer()
                light.type = .radial
                light.startPoint = CGPoint(x: 0.5, y: 0.5)
                light.endPoint = CGPoint(x: 1, y: 1)
                light.colors = [spot.color, spot.middle ?? spot.color, spot.color.withAlphaComponent(0)].map(\.cgColor)
                light.locations = [0, NSNumber(value: spot.middle == nil ? spot.solid : 0.5), 1]
                light.bounds = CGRect(x: 0, y: 0, width: spot.diameter, height: spot.diameter)
                layer?.addSublayer(light)
                if spot.swing != .zero {
                    light.add(Self.wave("position.x", spot.swing.width, MiniBoxOrbLight.waves.x, at: 0.55 + .pi / 2), forKey: "x")
                    light.add(Self.wave("position.y", spot.swing.height, MiniBoxOrbLight.waves.y, at: 1.05), forKey: "y")
                }
                if spot.low < 1 { light.add(Self.breath("opacity", from: spot.low), forKey: "breath") }
                if spot.lowScale < 1 { light.add(Self.breath("transform.scale", from: spot.lowScale), forKey: "size") }
            }
            place()
            CATransaction.commit()
        }

        private func place() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (light, spot) in zip(layer?.sublayers ?? [], spots) { light.position = CGPoint(x: bounds.midX + spot.rest.x, y: bounds.midY + spot.rest.y) }
            CATransaction.commit()
        }

        /// One whole turn of a sine, added to where the light is.
        private static func wave(_ key: String, _ size: CGFloat, _ seconds: Double, at phase: Double) -> CAAnimation {
            let wave = CAKeyframeAnimation(keyPath: key)
            wave.values = (0...32).map { Double(size) * sin(phase + 2 * .pi * Double($0) / 32) }
            wave.isAdditive = true
            return forever(wave, seconds)
        }

        private static func breath(_ key: String, from low: any BinaryFloatingPoint) -> CAAnimation {
            let breath = CABasicAnimation(keyPath: key)
            breath.fromValue = low
            breath.toValue = 1
            breath.autoreverses = true
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            return forever(breath, MiniBoxOrbLight.waves.breath / 2)
        }

        private static func forever(_ animation: CAAnimation, _ seconds: Double) -> CAAnimation {
            animation.duration = seconds
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            // A slow light needs few frames, and the display may rest between them.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 20)
            return animation
        }
    }
}
