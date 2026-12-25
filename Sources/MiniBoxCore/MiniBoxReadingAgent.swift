import Foundation

/// An agent that looks for facts in allowed folders and only reads. It is Pi with the private AI, inside `MiniBoxReadOnlyBox`.
package struct MiniBoxReadingAgent: Sendable {
    package var folders: [URL]
    package var files: [URL] = []
    /// Texts that are not files, such as a conversation. They become files of the agent, by name.
    package var notes: [String: String] = [:]
    package var seconds = 120
    /// How many times it may look before it must answer. The model does not count by itself.
    package var rounds: Int?

    package init(folders: [URL], files: [URL] = [], notes: [String: String] = [:], seconds: Int = 120, rounds: Int? = nil) {
        self.folders = folders
        self.files = files
        self.notes = notes
        self.seconds = seconds
        self.rounds = rounds
    }

    package static var isInstalled: Bool { MiniBoxCLI.resolve("pi") != nil }

    /// The first machine of the person that answers. Never a cloud.
    package static func brain(thisMacOnly: Bool) async throws -> (profile: MiniBoxAIProfile, isHere: Bool) {
        for reader in thisMacOnly ? [] : MiniBoxAIOrder.readers() where reader.isPrivate {
            if reader.profile.backend == .splashLocal { break }
            if await MiniBoxPrivateEndpoint.isReachable(reader.profile.resolvedEndpointURL, timeout: .milliseconds(1_500)) { return (reader.profile, !MiniBoxPrivateEndpoint.isRemote(reader.profile)) }
        }
        return (MiniBoxAIProfile(backend: .splashLocal, model: MiniBoxSplashTier.fast.defaultModelID, endpointURL: MiniBoxSplashTier.fast.endpointURL), true)
    }

    package func ask(_ question: String, rules: String, with profile: MiniBoxAIProfile, effort: MiniBoxAIEffort = .low,
                     onStep: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        guard let pi = MiniBoxCLI.resolve("pi") else { throw MiniBoxPi.Failure(L("Para buscar no projeto, instale o Pi neste Mac.")) }
        guard MiniBoxPrivateEndpoint.isPrivate(profile) else { throw MiniBoxPi.Failure(L("Selecione um modelo privado.")) }
        let isHere = profile.backend == .splashLocal
        if isHere { try await MiniBoxSplashTierManager.shared.beginInference(for: MiniBoxSplashTier.from(profile: profile)) }
        defer { if isHere { Task { await MiniBoxSplashTierManager.shared.endInference() } } }
        let brain = try await MiniBoxPi.brain(isHere ? MiniBoxAIRunner.shared.resolvedSplashProfile(profile) : profile)

        let own = FileManager.default.temporaryDirectory.appending(path: "veto-reader-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: own) }
        try MiniBoxPi.writeModels(brain, maxTokens: 4096, to: own)
        for (name, text) in notes { try Data(text.utf8).write(to: own.appending(path: name)) }

        let limiter = own.appending(path: "rounds.js")
        if let rounds { try Data(Self.limiter(rounds).utf8).write(to: limiter) }

        let start = Self.program(of: pi)
        var box = MiniBoxReadOnlyBox(folders: folders, files: files, own: own, installs: start.installs, programs: [URL(filePath: start.program)],
                                     endpoint: URL(string: brain.base))
        for tool in ["rg", "fd"] {
            guard let found = MiniBoxCLI.resolve(tool) else { continue }
            box.programs.append(URL(filePath: found))
            box.installs.append(URL(filePath: MiniBoxReadOnlyBox.real(URL(filePath: found))))
        }
        let arguments = start.arguments + MiniBoxPi.arguments(brain, folder: own, effort: brain.effort(effort), tools: ["read", "grep", "find", "ls"], system: rules)
            + ["--no-context-files", "--no-mcp"] + (rounds == nil ? [] : ["--extension", limiter.path])
        let command = box.command(start.program, arguments)
        // The keys in the environment of the app stay out.
        let environment = ["HOME": NSHomeDirectory(), "TMPDIR": own.path, "LANG": "en_US.UTF-8"]
        var answer = "", isComplete = false
        let notesList = notes.keys.sorted().map { "\($0): \(own.appending(path: $0).path)" }.joined(separator: "\n")
        let result = try await CLIProcess(command.binary).run(
            command.arguments, input: notesList.isEmpty ? question : question + "\n\nOUTROS ARQUIVOS PARA LER:\n" + notesList, timeout: seconds,
            directory: folders.first ?? own, environment: environment, onLine: { line in
                switch MiniBoxPi.Event(line: line) {
                case .toolStarted(let name, let arguments): onStep(Self.label(name, arguments))
                case .answerStarted: answer = ""
                case .text(let more): answer += more
                case .answerEnded(let whole): isComplete = whole
                case .toolEnded, nil: break
                }
            })
        guard result.code == 0, isComplete, !answer.isEmpty else { throw MiniBoxPi.Failure(L("A busca no projeto não terminou. Confira se a IA particular está ligada.")) }
        return answer
    }

    /// A small extension of Pi. The notice goes at the end of the last results, so the server keeps what it has already read.
    static func limiter(_ rounds: Int) -> String {
        """
        export default function (pi) {
          const notice = "As consultas acabaram. Responda agora, no formato pedido, com o que já tem.";
          let round = 0;
          pi.on("turn_start", () => { round += 1; });
          pi.on("tool_call", () => round > \(rounds) ? { block: true, reason: notice } : undefined);
          pi.on("tool_result", (event) => round === \(rounds) ? { content: [...event.content, { type: "text", text: "\\n" + notice }] } : undefined);
        }
        """
    }

    /// Pi is a script of Node. Node is started by its real path, so the cage needs no shell.
    static func program(of pi: String) -> (program: String, arguments: [String], installs: [URL]) {
        let script = MiniBoxReadOnlyBox.real(URL(filePath: pi))
        func install(_ path: String) -> URL {
            // The folder that holds `node_modules`, with what Pi itself needs.
            guard let range = path.range(of: "/node_modules/") else { return URL(filePath: path).deletingLastPathComponent() }
            return URL(filePath: String(path[..<range.lowerBound]))
        }
        guard script.hasSuffix(".js") || script.hasSuffix(".mjs"), let node = MiniBoxCLI.resolve("node") else { return (script, [], [install(script)]) }
        let program = MiniBoxReadOnlyBox.real(URL(filePath: node))
        return (program, [script], [install(script), URL(filePath: program).deletingLastPathComponent().deletingLastPathComponent()])
    }

    static func label(_ tool: String, _ arguments: [String: String]) -> String {
        let name = arguments["path"].map { URL(filePath: $0).lastPathComponent } ?? ""
        let words = (arguments["pattern"] ?? "").replacingOccurrences(of: "\\", with: "").split(separator: "|").prefix(2).joined(separator: ", ")
        switch tool {
        case "read": return L("Lendo \(name)")
        case "grep", "find": return words.isEmpty ? L("Procurando no projeto") : L("Procurando \(words.prefix(40))")
        default: return name.isEmpty || name == "." ? L("Vendo as pastas do projeto") : L("Vendo a pasta \(name)")
        }
    }
}
