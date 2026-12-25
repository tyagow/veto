import Foundation
import Testing
@testable import ApresentacaoApp
@testable import MiniBoxCore
@testable import PrismTool

@MainActor
@Suite("Aprofundar follows the first AI of the person")
struct DeeperRouteTests {
    private func routes(_ start: PrismRoutingTable?, first reader: MiniBoxAIReader?) throws -> PrismRoutingTable {
        let suite = "minibox.test.routes.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        if let start { defaults.set(try JSONEncoder().encode(start), forKey: PrismConfigStore.routingStorageKey) }
        if let reader { AIOrder.lead(reader, in: PrismConfigStore(defaults: defaults)) }
        return PrismConfigStore(defaults: defaults).routing
    }

    @Test("Without a choice it stays on this Mac, also for someone who had the old default saved")
    func neverACloud() throws {
        let old = PrismProfile(backend: .codexCLI, model: "gpt-6-luna", effort: .medium)
        for start in [nil, PrismRoutingTable(), PrismRoutingTable(agent: old)] {
            let table = try routes(start, first: nil)
            #expect(table.agent.backend == .splashLocal && table.agent.effort == .medium)
        }
    }

    @Test("It moves with the first of the list, and an AI saved for it stays")
    func follows() throws {
        let far = try #require(MiniBoxAIOrder.server(name: "", address: "http://192.168.0.20:8001/v1", model: "novo", key: ""))
        let near = try #require(MiniBoxAIOrder.server(name: "", address: "http://192.168.0.10:8001/v1", model: "outro", key: ""))
        let moved = try routes(nil, first: far)
        #expect(moved.agent.model == "novo" && moved.agent.effort == .medium)
        #expect(try routes(moved, first: near).agent.model == "outro")
        let chosen = PrismProfile(backend: .claudeCLI, model: "claude-opus-5-6", effort: .high)
        #expect(try routes(PrismRoutingTable(agent: chosen), first: far).agent == chosen)
    }
}
