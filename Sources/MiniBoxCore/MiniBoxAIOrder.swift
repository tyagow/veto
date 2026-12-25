import Foundation
import os

/// One AI that can answer, wherever it runs: this Mac, another Mac, a program with a subscription or a server on the internet.
public struct MiniBoxAIReader: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    /// What the person calls it.
    public var name: String
    public var profile: MiniBoxAIProfile

    public init(id: String = UUID().uuidString, name: String, profile: MiniBoxAIProfile) { self.id = id; self.name = name; self.profile = profile }

    /// It runs on a machine of the person. Any other one takes the text out of the Mac.
    public var isPrivate: Bool { MiniBoxPrivateEndpoint.isPrivate(profile) }

    /// The programs of the terminal take words alone, except one. A server says no when its model has no eyes.
    var seesPictures: Bool { profile.backend == .claudeCLI || profile.backend.usesHTTP && profile.backend != .anthropic }

    /// The same place and the same model.
    func isSame(as other: MiniBoxAIProfile) -> Bool {
        profile.backend == other.backend && profile.resolvedEndpointURL == other.resolvedEndpointURL && (profile.model == other.model || [profile.model, other.model].contains("auto"))
    }
}

/// Who answers, in the order that the person chose. The first one that can answer does.
public enum MiniBoxAIOrder {
    public static let key = "minibox.ai.order"

    /// Nil when the person never chose. One that this version does not know is left out, and the others keep their places.
    public static func saved(in defaults: UserDefaults = .standard) -> [MiniBoxAIReader]? {
        struct Known: Decodable {
            let reader: MiniBoxAIReader?
            init(from decoder: any Decoder) { reader = try? MiniBoxAIReader(from: decoder) }
        }
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([Known].self, from: data) else { return nil }
        let readers = saved.compactMap(\.reader)
        return readers.isEmpty ? nil : readers
    }

    /// Empty goes back to what the Mac finds by itself.
    public static func save(_ readers: [MiniBoxAIReader], in defaults: UserDefaults = .standard) {
        guard !readers.isEmpty, let data = try? JSONEncoder().encode(readers) else { return defaults.removeObject(forKey: key) }
        defaults.set(data, forKey: key)
        MiniBoxAIHealth.shared.forget()
    }

    /// Without a choice: the other Mac of the person when there is one, then this Mac. Nothing goes to the internet without a choice.
    public static func readers(in defaults: UserDefaults = .standard) -> [MiniBoxAIReader] {
        if let saved = saved(in: defaults) { return saved }
        let here = MiniBoxAIReader(id: "here", name: L("Este Mac"), profile: MiniBoxAIProfile(backend: .splashLocal, model: MiniBoxSplashTier.fast.defaultModelID))
        guard let remote = MiniBoxPrivateEndpoint.preferredFlashProfile(defaults: defaults), MiniBoxPrivateEndpoint.isRemote(remote) else { return [here] }
        return [MiniBoxAIReader(id: "remote", name: L("Outro Mac"), profile: remote), here]
    }

    /// How the person calls the machine or the service that this profile uses.
    public static func name(of profile: MiniBoxAIProfile, in defaults: UserDefaults = .standard) -> String {
        let found = readers(in: defaults).first { $0.profile.backend == profile.backend && $0.profile.resolvedEndpointURL == profile.resolvedEndpointURL }
        return found?.name ?? (MiniBoxPrivateEndpoint.isRemote(profile) ? L("Outro Mac") : MiniBoxPrivateEndpoint.isPrivate(profile) ? L("Este Mac") : profile.backend.shortName)
    }

    /// Who takes the place of one that failed. `isPrivateOnly`: the text may not leave the machines of the person.
    public static func next(after failed: MiniBoxAIProfile, isPrivateOnly: Bool, in defaults: UserDefaults = .standard) -> MiniBoxAIReader? {
        let others = readers(in: defaults).filter { $0.profile.resolvedEndpointURL != failed.resolvedEndpointURL || $0.profile.backend != failed.backend }
            .filter { !isPrivateOnly || $0.isPrivate }
        return others.first { MiniBoxAIHealth.shared.isWell($0) } ?? others.first
    }

    /// Two machines of the person can read a long text at the same time, and the first one checks the result.
    public static func pair(in defaults: UserDefaults = .standard) -> (first: MiniBoxAIProfile, second: MiniBoxAIProfile)? {
        let own = readers(in: defaults).filter(\.isPrivate).map { reader in var profile = reader.profile; profile.effort = .off; return profile }
        return own.count > 1 ? (own[0], own[1]) : nil
    }

    /// Words that only the machines of the person get, such as the name of the person. Any other AI gets the same question without them.
    @TaskLocal public static var homeWords: [String] = []

    /// Asks the first one that can answer. `effort` is for the machines of the person; a service on the internet keeps its own.
    public static func complete(system: String, user: String, jpeg: Data? = nil, temperature: Double = 0.2, effort: MiniBoxAIEffort = .off,
                                readers: [MiniBoxAIReader]? = nil, onStatus: (@Sendable (String) -> Void)? = nil,
                                onPartial: (@Sendable (String) -> Void)? = nil) async throws -> (text: String, reader: MiniBoxAIReader) {
        let homeWords = homeWords
        return try await MiniBoxAIRelay(readers: readers ?? self.readers()).run(letters: system.count + user.count, jpeg: jpeg, onStatus: onStatus, onPartial: onPartial) { reader, jpeg, heard in
            var profile = reader.profile
            func leaving(_ text: String) -> String { reader.isPrivate ? text : homeWords.reduce(text) { $1.isEmpty ? $0 : $0.replacingOccurrences(of: $1, with: "") } }
            let system = leaving(system)
            // A key that was in the text does not leave with it.
            let user = reader.isPrivate ? user : redactLikelySecrets(leaving(user))
            if reader.isPrivate { profile.effort = effort }
            if profile.backend == .claudeCLI { return try await MiniBoxCLI.readWithClaude(profile, system: system, prompt: user, jpeg: jpeg, onPartial: heard) }
            return try await MiniBoxAIRunner.shared.complete(profile: profile, systemPrompt: system, userPrompt: user, imageJPEGData: jpeg, temperature: temperature,
                                                            enableThinking: reader.isPrivate ? effort != .off : nil, allowFallback: false, allowCloudFallback: !reader.isPrivate,
                                                            onStatus: onStatus, onPartial: heard).text
        }
    }
}

// MARK: What there is to choose from

public struct MiniBoxAIGroup: Identifiable, Sendable {
    public var name: String
    public var readers: [MiniBoxAIReader]
    public var id: String { name }
}

extension MiniBoxAIOrder {
    /// What this Mac can use now: the servers that answer, the programs that are installed and the companies with a saved key.
    @MainActor public static func available() async -> [MiniBoxAIGroup] {
        var own: [MiniBoxAIReader] = []
        if let remote = MiniBoxPrivateEndpoint.preferredFlashProfile(), MiniBoxPrivateEndpoint.isRemote(remote) {
            own.append(MiniBoxAIReader(id: "remote", name: name(of: remote), profile: remote))
        }
        for server in [MiniBoxAIBackend.splashLocal, .ollama, .lmStudio] {
            guard await MiniBoxPrivateEndpoint.isReachable(server.defaultEndpointURL, timeout: .milliseconds(400)) else { continue }
            let state = await MiniBoxModelCatalog.shared.refreshModels(for: server)
            guard state.source == .live else { continue }
            own += state.models.filter { $0.id != "auto" }.prefix(8).map { reader(server, $0.id, name: (server == .splashLocal ? L("Este Mac") : server.shortName) + " · " + MiniBoxAIProfile.shortName($0.id)) }
        }
        var found = own.isEmpty ? [] : [MiniBoxAIGroup(name: L("Na sua rede"), readers: own)]
        for cli in MiniBoxCLI.allCases where cli.executable() != nil {
            found.append(MiniBoxAIGroup(name: cli.backend.shortName + L(" · online, na sua assinatura"), readers: models(cli.backend)))
        }
        for company in [MiniBoxAIBackend.openAI, .anthropic, .gemini, .grok, .openRouter] {
            guard let provider = company.vaultProvider, !MiniBoxAIKeyVault.shared.savedKey(for: provider).isEmpty else { continue }
            found.append(MiniBoxAIGroup(name: company.shortName + L(" · online, pela sua chave (paga)"), readers: models(company)))
        }
        return found
    }

    private static func reader(_ backend: MiniBoxAIBackend, _ model: String, name: String) -> MiniBoxAIReader {
        MiniBoxAIReader(id: backend.rawValue + ":" + model, name: name, profile: MiniBoxAIProfile(backend: backend, model: model, effort: .low, timeoutSeconds: 120))
    }

    private static func models(_ backend: MiniBoxAIBackend) -> [MiniBoxAIReader] {
        let known = MiniBoxModelCatalog.curatedModels(for: backend)
        guard !known.isEmpty else { return [reader(backend, backend.defaultModel, name: backend.shortName)] }
        return known.prefix(5).map { reader(backend, $0.id, name: $0.id == "auto" ? backend.shortName : $0.displayName) }
    }

    /// Any server that speaks `/chat/completions`: another Mac, a company, or one of the person. Nil when it is not an address.
    public static func server(name: String, address: String, model: String, key: String) -> MiniBoxAIReader? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines), name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host else { return nil }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = MiniBoxAIProfile(backend: .openAICompatible, model: model.isEmpty ? "auto" : model, endpointURL: address,
                                       apiKey: key.trimmingCharacters(in: .whitespacesAndNewlines), timeoutSeconds: 120)
        // Words on the internet do not go without protection.
        guard url.scheme?.lowercased() == "https" || MiniBoxPrivateEndpoint.isPrivate(profile) else { return nil }
        return MiniBoxAIReader(name: name.isEmpty ? host : name, profile: profile)
    }

    /// One short question. The seconds until the whole answer.
    public static func test(_ reader: MiniBoxAIReader) async -> Result<Double, any Error> {
        let start = ContinuousClock.now
        do {
            _ = try await complete(system: "Responda somente: ok", user: "ok", readers: [reader])
            return .success((ContinuousClock.now - start) / .seconds(1))
        } catch { return .failure(error) }
    }
}

/// Who did not answer a moment ago, so the next question does not wait for it again.
final class MiniBoxAIHealth: Sendable {
    static let shared = MiniBoxAIHealth()
    private let ill = OSAllocatedUnfairLock(initialState: [String: ContinuousClock.Instant]())

    private func key(_ reader: MiniBoxAIReader) -> String { reader.profile.backend.rawValue + "|" + reader.profile.resolvedEndpointURL + "|" + reader.profile.model }

    func isWell(_ reader: MiniBoxAIReader, now: ContinuousClock.Instant = .now) -> Bool { ill.withLock { $0[key(reader)].map { $0 <= now } ?? true } }
    func recovered(_ reader: MiniBoxAIReader) { ill.withLock { $0[key(reader)] = nil } }
    func forget() { ill.withLock { $0 = [:] } }

    func failed(_ reader: MiniBoxAIReader, _ error: any Error, now: ContinuousClock.Instant = .now) {
        guard let rest = Self.rest(after: error) else { return }
        ill.withLock { $0[key(reader)] = now + rest }
    }

    /// A Mac that is off comes back soon. A key without money does not.
    static func rest(after error: any Error) -> Duration? {
        switch error {
        case is MiniBoxAIRelay.TooSlow: .seconds(120)
        case MiniBoxAIRunnerError.serverUnreachable, MiniBoxAIRunnerError.blockedByATS: .seconds(30)
        case MiniBoxAIRunnerError.missingAPIKey, MiniBoxAIRunnerError.executableNotFound: .seconds(300)
        case MiniBoxAIRunnerError.httpError(let code, _): [401, 402, 403, 404, 429].contains(code) ? .seconds(300) : code >= 500 ? .seconds(30) : nil
        case MiniBoxAIRunnerError.processFailed: .seconds(60)
        case is URLError: .seconds(30)
        default: nil
        }
    }
}

/// Goes down the order until one answers.
struct MiniBoxAIRelay: Sendable {
    typealias Ask = @Sendable (MiniBoxAIReader, _ jpeg: Data?, _ heard: @escaping @Sendable (String) -> Void) async throws -> String

    /// Connected, and still with no word after a long time: it is busy with something else.
    struct TooSlow: LocalizedError { var errorDescription: String? { L("Demorou demais para começar.") } }

    var readers: [MiniBoxAIReader]
    var health = MiniBoxAIHealth.shared
    /// How long the first word may take when another one is waiting to help.
    var patience: @Sendable (MiniBoxAIReader, _ letters: Int) -> Duration = { reader, letters in
        // A long text takes long to read. A program must start first, and a model on the internet may think first.
        .seconds((reader.isPrivate ? 12 : reader.profile.backend.usesHTTP ? 30 : 45) + letters / 2_500)
    }

    func run(letters: Int, jpeg: Data?, onStatus: (@Sendable (String) -> Void)? = nil, onPartial: (@Sendable (String) -> Void)? = nil, ask: @escaping Ask) async throws -> (text: String, reader: MiniBoxAIReader) {
        // One that was off a moment ago is still asked, but last. With a picture, the ones that can see come first.
        let sorted = readers.enumerated().sorted { a, b in rank(a.element, jpeg) == rank(b.element, jpeg) ? a.offset < b.offset : rank(a.element, jpeg) < rank(b.element, jpeg) }.map(\.element)
        var failure: any Error = MiniBoxAIRunnerError.serverUnreachable(L("Nenhuma IA escolhida"))
        for (index, reader) in sorted.enumerated() {
            let isLast = index == sorted.count - 1
            do {
                let text = try await first(within: isLast ? nil : patience(reader, letters)) { heard in
                    try await ask(reader, reader.seesPictures ? jpeg : nil) { partial in heard(); onPartial?(partial) }
                }
                health.recovered(reader)
                return (text, reader)
            } catch {
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                if case MiniBoxAIRunnerError.cancelled = error { throw error }
                // A picture that may not go to it says nothing about the AI.
                if case MiniBoxAIRunnerError.localFailed = error {} else { health.failed(reader, error) }
                failure = error
                if !isLast { onStatus?(L("\(reader.name) não respondeu. \(sorted[index + 1].name) assume.")) }
            }
        }
        throw failure
    }

    private func rank(_ reader: MiniBoxAIReader, _ jpeg: Data?) -> Int { (health.isWell(reader) ? 0 : 2) + (jpeg == nil || reader.seesPictures ? 0 : 1) }

    /// After the first word it may take the time it needs.
    private func first(within limit: Duration?, _ work: @escaping @Sendable (_ heard: @escaping @Sendable () -> Void) async throws -> String) async throws -> String {
        guard let limit else { return try await work {} }
        let isHeard = OSAllocatedUnfairLock(initialState: false)
        return try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await work { isHeard.withLock { $0 = true } } }
            group.addTask {
                try await Task.sleep(for: limit)
                if isHeard.withLock({ $0 }) { return nil }
                throw TooSlow()
            }
            defer { group.cancelAll() }
            while let result = try await group.next() { if let result { return result } }
            throw CancellationError()
        }
    }
}
