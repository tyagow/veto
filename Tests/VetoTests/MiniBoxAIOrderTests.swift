import Foundation
import os
import Testing
@testable import MiniBoxCore

@Suite("The order of the AIs")
struct MiniBoxAIOrderTests {
    private static let far = MiniBoxAIReader(id: "far", name: "Outro Mac", profile: MiniBoxAIProfile(backend: .openAICompatible, model: "a", endpointURL: "http://192.168.0.10:8001/v1"))
    private static let here = MiniBoxAIReader(id: "here", name: "Este Mac", profile: MiniBoxAIProfile(backend: .splashLocal, model: "b"))
    private static let online = MiniBoxAIReader(id: "online", name: "Online", profile: MiniBoxAIProfile(backend: .openAICompatible, model: "c", endpointURL: "https://exemplo.test/v1"))
    private static let cli = MiniBoxAIReader(id: "cli", name: "Assinatura", profile: MiniBoxAIProfile(backend: .codexCLI, model: "d"))

    private let asked = OSAllocatedUnfairLock(initialState: [String]())
    private let health = MiniBoxAIHealth()

    private func run(_ readers: [MiniBoxAIReader], jpeg: Data? = nil, patience: Duration = .seconds(20), onStatus: (@Sendable (String) -> Void)? = nil,
                     answer: @escaping @Sendable (MiniBoxAIReader, Data?, @Sendable (String) -> Void) async throws -> String) async throws -> String {
        try await MiniBoxAIRelay(readers: readers, health: health, patience: { _, _ in patience }).run(letters: 10, jpeg: jpeg, onStatus: onStatus) { [asked] reader, jpeg, heard in
            asked.withLock { $0.append(reader.id) }
            return try await answer(reader, jpeg, heard)
        }.reader.id
    }
    private var order: [String] { asked.withLock { $0 } }

    @Test("The text of a local AI that failed goes to the cloud only after the person turns it on")
    @MainActor func cloudIsAChoice() throws {
        let suite = "minibox.test.fallback.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ollama = MiniBoxAIProfile(backend: .ollama, model: "x", endpointURL: "http://mac-da-sala.local:11434/v1")
        let store = MiniBoxAIFallbackStore(defaults: defaults)
        #expect(!store.isEnabled && MiniBoxAIFallbackStore.activeFallbackProfile(defaults: defaults) == nil)
        for local in [Self.far.profile, Self.here.profile, ollama] { #expect(!MiniBoxAIFallbackStore.allowsCloud(after: local, defaults: defaults)) }
        #expect(MiniBoxAIFallbackStore.allowsCloud(after: Self.online.profile, defaults: defaults), "it was already online by choice")
        store.isEnabled = true
        #expect(MiniBoxAIFallbackStore(defaults: defaults).isEnabled && MiniBoxAIFallbackStore.activeFallbackProfile(defaults: defaults) != nil)
        #expect(MiniBoxAIFallbackStore.allowsCloud(after: Self.here.profile, defaults: defaults))
        store.isEnabled = false
        #expect(MiniBoxAIFallbackStore.activeFallbackProfile(defaults: defaults) == nil)
    }

    @Test("The first one answers, and nobody else is asked")
    func first() async throws {
        #expect(try await run([Self.far, Self.here]) { _, _, _ in "ok" } == "far")
        #expect(order == ["far"])
    }

    @Test("One that is off gives its place, says so, and is not waited for in the next question")
    func fallback() async throws {
        let said = OSAllocatedUnfairLock(initialState: [String]())
        let answer: @Sendable (MiniBoxAIReader, Data?, @Sendable (String) -> Void) async throws -> String = { reader, _, _ in
            if reader.id == "far" { throw MiniBoxAIRunnerError.serverUnreachable("x") }
            return "ok"
        }
        #expect(try await run([Self.far, Self.here], onStatus: { text in said.withLock { $0.append(text) } }, answer: answer) == "here")
        #expect(said.withLock { $0 } == ["Outro Mac não respondeu. Este Mac assume."])
        #expect(try await run([Self.far, Self.here], answer: answer) == "here")
        #expect(order == ["far", "here", "here"])
        #expect(!health.isWell(Self.far) && health.isWell(Self.far, now: .now + .seconds(31)), "it is asked again after a short time")
    }

    @Test("One saved entry that this version does not know does not throw away the order of the person")
    func unknownEntry() throws {
        let suite = "minibox.tests.order.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = Data(#"[{"id":"a","name":"Outro Mac","profile":{"backend":"openai_http","endpointURL":"http://100.64.0.2:8001/v1"}},{"id":"b","name":"Novo","profile":{"backend":"not_yet"}},{"id":"c","name":"Este Mac","profile":{"backend":"splash"}}]"#.utf8)
        defaults.set(data, forKey: MiniBoxAIOrder.key)
        #expect(MiniBoxAIOrder.saved(in: defaults)?.map(\.name) == ["Outro Mac", "Este Mac"])
        defaults.set(Data(#"[{"id":"b","name":"Novo","profile":{"backend":"not_yet"}}]"#.utf8), forKey: MiniBoxAIOrder.key)
        #expect(MiniBoxAIOrder.saved(in: defaults) == nil, "nothing left: the automatic order")
    }

    @Test("Everybody off: each one is asked one time, and the error of the last one is the answer")
    func nobody() async throws {
        await #expect(throws: MiniBoxAIRunnerError.self) { try await run([Self.far, Self.here]) { _, _, _ in throw MiniBoxAIRunnerError.serverUnreachable("x") } }
        #expect(order == ["far", "here"])
    }

    @Test("A first word that does not come gives the place; after the first word it may take its time")
    func slow() async throws {
        #expect(try await run([Self.far, Self.here], patience: .milliseconds(60)) { reader, _, _ in
            if reader.id == "far" { try await Task.sleep(for: .seconds(30)) }
            return "ok"
        } == "here")
        health.forget()
        #expect(try await run([Self.far, Self.here], patience: .milliseconds(60)) { _, _, heard in
            heard("a")
            try await Task.sleep(for: .milliseconds(200))
            return "ok"
        } == "far")
    }

    @Test("The last one has no limit")
    func last() async throws {
        #expect(try await run([Self.here], patience: .milliseconds(20)) { _, _, _ in try await Task.sleep(for: .milliseconds(120)); return "ok" } == "here")
    }

    @Test("A picture goes first to one that can see, and never to one that cannot")
    func pictures() async throws {
        let seen = OSAllocatedUnfairLock(initialState: [String: Bool]())
        let answer: @Sendable (MiniBoxAIReader, Data?, @Sendable (String) -> Void) async throws -> String = { reader, jpeg, _ in
            seen.withLock { $0[reader.id] = jpeg != nil }
            return "ok"
        }
        #expect(try await run([Self.cli, Self.here], jpeg: Data([1]), answer: answer) == "here")
        #expect(try await run([Self.cli], jpeg: Data([1]), answer: answer) == "cli")
        #expect(seen.withLock { $0 } == ["here": true, "cli": false])
    }

    @Test("Closing the window stops the question and does not ask the next one")
    func cancel() async throws {
        let task = Task { try await run([Self.far, Self.here]) { _, _, _ in try await Task.sleep(for: .seconds(30)); return "ok" } }
        while order.isEmpty { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(order == ["far"] && health.isWell(Self.far))
    }

    @Test("How long one rests depends on what happened")
    func rest() {
        #expect(MiniBoxAIHealth.rest(after: MiniBoxAIRunnerError.httpError(429, "")) == .seconds(300))
        #expect(MiniBoxAIHealth.rest(after: MiniBoxAIRunnerError.httpError(503, "")) == .seconds(30))
        #expect(MiniBoxAIHealth.rest(after: MiniBoxAIRunnerError.httpError(400, "")) == nil, "the question was bad, not the AI")
        #expect(MiniBoxAIHealth.rest(after: MiniBoxAIRelay.TooSlow()) == .seconds(120))
    }

    @Test("Without a choice nothing goes to the internet; a choice is kept in its order")
    func choice() throws {
        let name = "minibox.tests." + UUID().uuidString, own = try #require(UserDefaults(suiteName: name))
        defer { own.removePersistentDomain(forName: name) }
        #expect(MiniBoxAIOrder.saved(in: own) == nil && MiniBoxAIOrder.readers(in: own).map(\.name) == ["Este Mac"])
        MiniBoxAIOrder.save([Self.online, Self.here], in: own)
        #expect(MiniBoxAIOrder.readers(in: own) == [Self.online, Self.here])
        #expect(MiniBoxAIOrder.next(after: Self.here.profile, isPrivateOnly: true, in: own) == nil, "a private text does not go to the internet")
    }
}
