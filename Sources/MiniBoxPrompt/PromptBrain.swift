import Foundation
import MiniBoxCore
import MiniBoxPresentation

/// Who writes the prompt. The AI of the person's own Macs unless they choose another; any other that is not on a private server takes the conversation out of the Mac.
struct PromptBrain: Identifiable, Equatable, Codable, Sendable {
    var id: String
    var name: String
    /// The heading it stands under in the menu.
    var group: String
    /// Nil is the order of the person: the first one that answers.
    var profile: MiniBoxAIProfile?

    var isPrivate: Bool { profile.map(MiniBoxPrivateEndpoint.isPrivate) ?? MiniBoxAIOrder.readers().allSatisfy(\.isPrivate) }

    static let here = PromptBrain(id: "here", name: L("Automático"), group: L("A sua ordem, em Ajustes"))
    static let privately = L("Fica nos seus Macs")

    init(id: String, name: String, group: String, profile: MiniBoxAIProfile? = nil) { self.id = id; self.name = name; self.group = group; self.profile = profile }

    var complete: PromptWriter.Complete {
        guard let profile else { return PresentationPlanner().complete }
        let isPrivate = isPrivate
        return { system, user, jpeg, onPartial in
            // A key that was in the conversation does not leave with it.
            let user = isPrivate ? user : redactLikelySecrets(user)
            if profile.backend == .claudeCLI { return try await MiniBoxCLI.readWithClaude(profile, system: system, prompt: user, jpeg: jpeg, onPartial: onPartial) }
            return try await MiniBoxAIRunner.shared.complete(profile: profile, systemPrompt: system, userPrompt: user, imageJPEGData: jpeg, temperature: 0.2,
                                                            allowFallback: false, allowCloudFallback: !isPrivate, onPartial: onPartial).text
        }
    }

    /// The programs of the terminal take words alone, except one. A server takes a picture, and says no when its model has no eyes.
    var seesPictures: Bool { profile.map { $0.backend == .claudeCLI || !MiniBoxCLI.allCases.map(\.backend).contains($0.backend) } ?? true }

    /// The one that the iPhone asks for. One that is gone is the usual AI.
    @MainActor static func named(_ id: String?) async -> PromptBrain {
        guard let id, id != here.id else { return here }
        return await all().first { $0.id == id } ?? here
    }

    /// The order of the person first, then each AI that this Mac can use now.
    @MainActor static func all() async -> [PromptBrain] {
        [here] + (await MiniBoxAIOrder.available()).flatMap { group in group.readers.map { PromptBrain(id: $0.id, name: $0.name, group: group.name, profile: quick($0)) } }
    }

    private static func quick(_ reader: MiniBoxAIReader) -> MiniBoxAIProfile {
        var profile = reader.profile
        if reader.isPrivate { profile.effort = .off }
        return profile
    }

    // The choice is remembered without any key: the keys live in the vault only.
    private static let key = "apresentacao.prompt.brain"
    func remember(in defaults: UserDefaults) {
        var copy = self
        copy.profile?.apiKey = ""
        defaults.set(try? JSONEncoder().encode(copy), forKey: Self.key)
    }
    @MainActor static func remembered(in defaults: UserDefaults) -> PromptBrain {
        guard let saved = defaults.data(forKey: key).flatMap({ try? JSONDecoder().decode(PromptBrain.self, from: $0) }) else { return here }
        guard saved.id == "remote" else { return saved }
        // The address of the other Mac may have changed.
        return MiniBoxPrivateEndpoint.preferredFlashProfile().map { PromptBrain(id: "remote", name: saved.name, group: saved.group, profile: quick(MiniBoxAIReader(name: saved.name, profile: $0))) } ?? here
    }
}
