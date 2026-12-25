import AppKit
import Testing
@testable import MiniBoxCore

@MainActor
@Suite("The light of the dot")
struct OrbLightTests {
    @Test("Core Animation moves it, it takes no click, and a still one has no animation")
    func light() throws {
        let view = MiniBoxOrbLight.Light(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        view.spots = [.init(color: .cyan, diameter: 20, swing: CGSize(width: 5, height: 4), low: 0.6, lowScale: 0.9), .init(color: .blue, diameter: 10, rest: CGPoint(x: -4, y: 2))]
        view.layout()
        let lights = try #require(view.layer?.sublayers)
        #expect(Set(lights[0].animationKeys() ?? []) == ["x", "y", "breath", "size"])
        #expect(lights[0].animation(forKey: "x")?.repeatCount == .infinity)
        #expect(lights[1].animationKeys() == nil)
        #expect(lights[1].position == CGPoint(x: 16, y: 22))
        #expect(view.hitTest(CGPoint(x: 20, y: 20)) == nil)
    }
}
