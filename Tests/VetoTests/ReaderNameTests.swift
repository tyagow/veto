import Foundation
import os
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

@Suite("The name of the person stays on the machines of the person", .serialized)
struct ReaderNameTests {
    private static let name = "Zuleica Quimera"
    private static let source = PresentationSource(kind: .window, name: "x", text: "O prazo é sexta.\nO valor é R$ 10.")

    @Test("Every program of the terminal and every service with a key counts as online, with any model")
    func whoIsOnline() {
        for backend in MiniBoxAIBackend.allCases where !backend.usesHTTP || backend.requiresAPIKey {
            for model in ["auto", MiniBoxAIProfile.localDeepPiModelID] {
                #expect(!MiniBoxAIReader(name: "x", profile: MiniBoxAIProfile(backend: backend, model: model)).isPrivate, "\(backend) \(model)")
            }
        }
        #expect(!MiniBoxAIReader(name: "x", profile: MiniBoxAIProfile(backend: .openAICompatible, model: "m", endpointURL: "https://api.example.com/v1")).isPrivate)
        #expect(MiniBoxAIReader(name: "x", profile: MiniBoxAIProfile(backend: .splashLocal, model: "m")).isPrivate)
    }

    /// A real program of the terminal, which keeps what it was given. The list has an AI that fails first, so the second one is proved too.
    @Test("The reading and the reply reach an online AI without the name")
    func theProgramNeverSeesIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "veto-name-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func program(_ id: String, _ end: String) -> MiniBoxAIReader {
            var profile = MiniBoxAIProfile(backend: .customCLI, model: id)
            profile.customCommand = "cat >> '\(folder.path)/\(id).txt'; \(end)"
            return MiniBoxAIReader(id: id + folder.lastPathComponent, name: id, profile: profile)
        }
        let list = [program("first", "exit 3"), program("second", #"echo '{"titulo":"T","temas":[{"titulo":"A","frase":"Um fato.","linhas":[1]}]}'"#)]
        let given = OSAllocatedUnfairLock(initialState: "")
        let complete: PresentationPlanner.Complete = { system, user, jpeg, onPartial in
            given.withLock { $0 += system + user }
            return try await MiniBoxAIOrder.complete(system: system, user: user, jpeg: jpeg, readers: list, onPartial: onPartial).text
        }
        var planner = PresentationPlanner(complete: complete)
        planner.reader = Self.name
        _ = try await planner.plan(Self.source) { _ in }
        _ = try await PresentationWriter(complete: complete, reader: Self.name).write(Self.source, deck: PresentationDeck()) { _ in }

        // Both questions had the name before the order chose who answers.
        #expect(given.withLock { $0.components(separatedBy: Self.name).count } == 3)
        for id in ["first", "second"] {
            let seen = try String(contentsOf: folder.appending(path: id + ".txt"), encoding: .utf8)
            #expect(seen.contains("O prazo é sexta."))
            #expect(!seen.contains(Self.name) && !seen.contains("se chama"), "\(id) got the name")
            // The one that failed is asked last from then on, so only the other one sees the reply too.
            if id == "second" { #expect(seen.contains("Você ajuda uma pessoa ocupada")) }
        }
    }
}
