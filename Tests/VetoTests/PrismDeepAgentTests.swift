import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool

@Suite("The deep agent")
struct PrismDeepAgentTests {
    @Test("Pi knows that a model has the maximum effort only when its server says so")
    func maximumIsDeclared() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "veto-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for efforts in [["low", "high", "xhigh"], ["low", "high"]] {
            let brain = MiniBoxPi.Brain(id: "m", base: "http://127.0.0.1:1/v1", seesImages: false, context: 1_000, efforts: efforts)
            try MiniBoxPi.writeModels(brain, maxTokens: 16_384, to: folder)
            let file = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "models.json"))) as? [String: Any]
            let splash = (file?["providers"] as? [String: Any])?["splash"] as? [String: Any], model = (splash?["models"] as? [[String: Any]])?.first
            #expect((model?["thinkingLevelMap"] as? [String: String])?["xhigh"] == (efforts.contains("xhigh") ? "xhigh" : nil))
            #expect(brain.effort(.xhigh) == (efforts.contains("xhigh") ? .xhigh : .high))
        }
    }

    @Test("A long task goes on while it says something, and ends when it goes silent")
    func silence() async throws {
        let talks = try await CLIProcess("/bin/sh").run(["-c", "for i in 1 2 3 4 5 6; do echo $i; sleep 0.7; done"], timeout: 60, silence: 3)
        #expect(talks.code == 0 && talks.text.contains("6"))
        let start = ContinuousClock.now
        await #expect(throws: URLError.self) { try await CLIProcess("/bin/sh").run(["-c", "echo 1; sleep 40"], timeout: 60, silence: 1) }
        #expect(ContinuousClock.now - start < .seconds(30))
    }

    /// Not a check: `VETO_PROFUNDO=http://…/v1` asks the real agent with a real model.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_PROFUNDO"] != nil)) func live() async throws {
        let name = "minibox.ai.order"
        let reader = try #require(MiniBoxAIOrder.server(name: "Outro Mac", address: ProcessInfo.processInfo.environment["VETO_PROFUNDO"]!, model: "", key: ""))
        UserDefaults.standard.register(defaults: [name: try JSONEncoder().encode([reader])])
        let question = ProcessInfo.processInfo.environment["VETO_PERGUNTA"] ?? "Quanto é 17 × 23?"
        let start = ContinuousClock.now
        let result = try await PrismLocalAgent.run(profile: .localDeepPiProfile(effort: .xhigh), user: question, image: nil, workspace: nil, start: start,
                                                   requireLookup: false, mode: .deepThink, onStep: { print("ETAPA \(ContinuousClock.now - start) \($0)") }, onPartial: { _ in })
        print("RESPOSTA em \(ContinuousClock.now - start), esforço \(result.profile.effort.rawValue)\n\(result.cleanedMarkdown)")
    }
}
