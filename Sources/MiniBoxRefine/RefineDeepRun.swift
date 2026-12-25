import Foundation
import MiniBoxCore
import Observation

/// One "Com contexto": the agent reads the project of the window and writes another version of the draft. It goes on when the
/// panel closes, and never touches the light version nor the text of the person.
@MainActor
@Observable
public final class RefineDeepRun: Identifiable {
    public enum Status: Equatable { case working, ready, stopped, failed(String) }
    typealias Make = @Sendable (RefineEnginePreference?) async throws -> RefineContextEngine
    typealias Photo = @Sendable () async -> MiniBoxCapturedScreenContext?

    public let draft: String
    public private(set) var status = Status.working
    /// The project the person chose, for another try.
    public private(set) var chosenAgain: MiniBoxPlaceFinder.Project?
    /// What it is doing now, in one line.
    public private(set) var step = L("Lendo a janela")
    public private(set) var place: MiniBoxPlace?
    public private(set) var facts: [MiniBoxFact] = []
    public private(set) var missing: [String] = []
    /// Names and numbers that are in no source.
    public private(set) var unproven: [String] = []
    public private(set) var text = ""
    public private(set) var engineLabel = ""
    public private(set) var elapsedMs = 0
    /// The person saw the end of it.
    public var isSeen = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init(draft: String) { self.draft = draft }

    func start(window: MiniBoxWindowSeen?, chosen: MiniBoxPlaceFinder.Project?, style: String?, engine: RefineEnginePreference?,
               make: @escaping Make, photo: @escaping Photo, onEnd: @escaping @MainActor (RefineDeepRun) -> Void) {
        chosenAgain = chosen
        let start = ContinuousClock.now
        // It lives until its end, also when the panel closed.
        work = Task { [self] in
            do {
                let result = try await make(engine).run(draft: draft, window: window, chosen: chosen, style: style, photo: photo) { progress in
                    Task { @MainActor in self.take(progress) }
                }
                guard !Task.isCancelled else { return }
                (text, facts, missing, unproven, engineLabel) = (result.text, result.facts, result.missing, result.unproven, result.engineLabel)
                elapsedMs = RefineContextEngine.milliseconds(since: start)
                status = .ready
            } catch {
                guard !Task.isCancelled else { return }
                text = ""
                status = .failed(error.localizedDescription)
            }
            onEnd(self)
        }
    }

    public func stop() {
        guard status == .working else { return }
        work?.cancel()
        text = ""
        status = .stopped
    }

    /// Progress may arrive after the end.
    private func take(_ progress: RefineContextEngine.Progress) {
        guard status == .working else { return }
        switch progress {
        case .step(let step): self.step = step
        case .place(let place): self.place = place
        case .facts(let facts, let missing): (self.facts, self.missing) = (facts, missing)
        case .text(let text): self.text = text
        }
    }
}
