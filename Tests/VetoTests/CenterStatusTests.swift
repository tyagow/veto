import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore

@MainActor
@Suite("Center: what a tool does now")
struct CenterStatusTests {
    private static func defaults() -> UserDefaults { UserDefaults(suiteName: "minibox.center.status.\(UUID().uuidString)")! }

    private static func action(_ id: String, _ key: Character, _ done: (@MainActor @Sendable () -> Void)? = nil) -> MiniBoxCenterStatus.Action {
        MiniBoxCenterStatus.Action(id: id, title: id, key: key, symbol: "circle", tint: .red) { done?() }
    }

    @Test("A question comes first, then a recording, a pause, a long job; clearing an owner removes its status")
    func priority() {
        let activity = MiniBoxCenterActivity()
        #expect(activity.current == nil)
        activity.set(MiniBoxCenterStatus(kind: .transcribing, label: "Transcrevendo"), for: "b")
        activity.set(MiniBoxCenterStatus(kind: .recording, label: "Gravando"), for: "a")
        #expect(activity.current?.kind == .recording)
        activity.set(MiniBoxCenterStatus(kind: .asking, label: "Gravar?"), for: "c")
        #expect(activity.current?.kind == .asking)
        activity.set(nil, for: "c")
        activity.set(nil, for: "a")
        #expect(activity.current?.kind == .transcribing)
        #expect(activity.statuses.count == 1)
    }

    @Test func meterFollowsVisibleCalmSurfaces() {
        let activity = MiniBoxCenterActivity()
        activity.isDotVisible = true
        #expect(!activity.needsAudioLevels)
        activity.calmDot = true
        #expect(activity.needsAudioLevels)
        activity.isDotVisible = false
        #expect(!activity.needsAudioLevels)
        activity.isCalmCardVisible = true
        #expect(activity.needsAudioLevels)
    }

    @Test("Calmo shows one state: recording (including pause) > needs you > processing > rest")
    func calmPriority() {
        let model = MiniBoxCenterModel()
        let activity = MiniBoxCenterActivity()
        #expect(model.tabState == .rest)
        activity.set(.init(kind: .transcribing, label: "Transcrevendo"), for: "job")
        model.status = MiniBoxCenterModel.calmStatus(activity)
        #expect(model.tabState == .processing)
        model.badge = 1
        #expect(model.tabState == .decisions(1))
        activity.set(.init(kind: .asking, label: "Gravar?"), for: "question")
        activity.set(.init(kind: .paused, label: "Pausada"), for: "call")
        model.status = MiniBoxCenterModel.calmStatus(activity)
        #expect(model.tabState == .paused)
        activity.set(.init(kind: .recording, label: "Gravando"), for: "call")
        model.status = MiniBoxCenterModel.calmStatus(activity)
        #expect(model.tabState == .recording)
        #expect(activity.current?.kind == .asking)
    }

    @Test("The words beside the dot: the time of a recording, the pause, the question, how far a job is")
    func sideText() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(MiniBoxCenterStatus(kind: .recording, label: "", since: start).sideText(at: start.addingTimeInterval(245)) == "4:05")
        #expect(MiniBoxCenterStatus(kind: .recording, label: "", since: start).sideText(at: start.addingTimeInterval(3723)) == "1:02:03")
        #expect(MiniBoxCenterStatus(kind: .paused, label: "", elapsed: 61).sideText(at: start) == "Pausada · 1:01")
        #expect(MiniBoxCenterStatus(kind: .asking, label: "Gravar esta chamada no Chrome?").sideText(at: start) == "Gravar esta chamada no Chrome?")
        #expect(MiniBoxCenterStatus(kind: .transcribing, label: "", progress: 0.42).sideText(at: start) == "Transcrevendo · 42%")
        #expect(MiniBoxCenterStatus(kind: .transcribing, label: "").sideText(at: start) == "Transcrevendo")
    }

    @Test("Two statuses with the same words are equal, whatever their closures")
    func equality() {
        let one = MiniBoxCenterStatus(kind: .recording, label: "Gravando", actions: [Self.action("stop", "x")])
        let two = MiniBoxCenterStatus(kind: .recording, label: "Gravando", actions: [Self.action("stop", "x") {}])
        #expect(one == two)
        #expect(one != MiniBoxCenterStatus(kind: .paused, label: "Gravando", actions: one.actions))
    }

    @Test("Opened at the pointer: status actions first, a letter the Central uses is dropped, ideas fill the places after them")
    func statusActionsFirst() async throws {
        let activity = MiniBoxCenterActivity()
        @MainActor final class Flag { var value = false }
        let stopped = Flag()
        activity.set(MiniBoxCenterStatus(kind: .recording, label: "Gravando · Slack", actions: [
            Self.action("pause", "u"), Self.action("stop", "x") { stopped.value = true }, Self.action("copy", "c"),
        ]), for: "meetings")
        let center = MiniBoxCenterController(defaults: Self.defaults(), activity: activity) {
            [MiniBoxCenterAction(id: "prism", title: "Chat vazio", detail: "", key: "c", symbol: "bubble.left.fill", color: .mint) {},
             MiniBoxCenterAction(id: "snapshot", title: "Capturar", detail: "", key: "s", symbol: "camera", color: .blue) {}]
        }
        center.pointer = { CGPoint(x: 400, y: 400) }
        let (ideas, idea) = AsyncStream<MiniBoxCenterAction>.makeStream()
        center.open(atPointer: "Editor", ideas: ideas)
        defer { center.close() }
        let model = center.model
        #expect(model.actions.map(\.id) == ["status.pause", "status.stop", "status.copy", "idea.1", "idea.2", "idea.3", "prism", "snapshot"])
        #expect(model.actions.map(\.key).prefix(3) == ["u", "x", "\0"], "c belongs to Chat vazio")
        #expect(model.actions.map(\.shortcut).prefix(3) == ["U", "X", ""], "the Central teaches the free letters")
        #expect(model.waiting == [3, 4, 5])
        idea.yield(MiniBoxCenterAction(id: "idea.1", title: "Resumir", detail: "", key: "1", symbol: "sparkles", color: .mint) {})
        idea.finish()
        for _ in 0..<200 where model.gone.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.actions[3].title == "Resumir")
        #expect(model.gone == [4, 5])
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
        #expect(center.handle(key))
        for _ in 0..<200 where !stopped.value { try await Task.sleep(for: .milliseconds(5)) }
        #expect(stopped.value, "x stops the recording from the keyboard")
    }

    @Test func pickOrdersCardOutBeforeAction() {
        let defaults = Self.defaults()
        defaults.set(true, forKey: MiniBoxCalmLook.key)
        let center = MiniBoxCenterController(defaults: defaults, activity: MiniBoxCenterActivity()) {
            [MiniBoxCenterAction(id: "ticker", title: "Radar", detail: "", key: "c", symbol: "bubble", color: .blue) {}]
        }
        center.openAccessibleMenu()
        #expect(center.model.isOpen && center.hasPresentedPanel)
        center.pick(0)
        #expect(!center.model.isOpen && !center.hasPresentedPanel, "The key-taking orbital panel must be stopped before the deferred action runs")
    }

    @Test("Without a status the Central is as before")
    func noStatus() {
        let center = MiniBoxCenterController(defaults: Self.defaults(), activity: MiniBoxCenterActivity()) {
            [MiniBoxCenterAction(id: "ticker", title: "Radar", detail: "", key: "r", symbol: "bubble.left.fill", color: .mint) {}]
        }
        center.pointer = { CGPoint(x: 400, y: 400) }
        center.open(atClick: true)
        defer { center.close() }
        #expect(center.model.actions.map(\.id) == ["ticker"])
        #expect(center.model.status == nil)
    }
}
