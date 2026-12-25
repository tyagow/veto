import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@Suite("Chat Model Identity (Outro Mac · Q8_0) & Switcher Filtering (other Mac vs this Mac vs Pi)")
struct ChatModelIdentityAndSwitcherTests {

    @Test("Quantization tag and Outro Mac badge distinguish Q8_0 on the other Mac from Q4_K_M on Mac")
    func quantAndBadgeIdentity() {
        let q8ID = "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0"
        let q4ID = "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M"

        #expect(MiniBoxAIProfile.quantTag(q8ID) == "Q8_0")
        #expect(MiniBoxAIProfile.quantTag(q4ID) == "Q4_K_M")
        #expect(MiniBoxAIProfile.quantTag("claude-opus-5-5") == nil)
        #expect(MiniBoxAIProfile.displayShortName(q8ID) == "Qwen4 35B A3B · Q8_0")
        #expect(MiniBoxAIProfile.displayShortName("claude-opus-5-5") == "claude-opus-5-5")

        let m5Profile = MiniBoxAIProfile(
            backend: .openAICompatible,
            model: q8ID,
            effort: .xhigh,
            endpointURL: "http://100.64.0.8:8001/v1"
        )
        #expect(m5Profile.badgeLabel == "Outro Mac · Qwen4 35B A3B · Q8_0 · Máximo")
    }

    @Test("Calm composer labels separate Outro Mac, Neste Mac, and Pi CLI cleanly")
    @MainActor
    func calmComposerLabelsAndPrivacy() {
        let m5Profile = MiniBoxAIProfile(
            backend: .openAICompatible,
            model: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0",
            effort: .xhigh,
            endpointURL: "http://100.64.0.8:8001/v1"
        )
        let m5Label = ChatView.calmModelLabel(profile: m5Profile, tier: nil, isRemoteM5: true)
        #expect(m5Label == "Outro Mac · Qwen4 35B A3B · Q8_0")
        let m5Privacy = ChatView.calmPrivacy(route: .init(profile: m5Profile, allowsCloud: false, allowsTools: false), mode: .deep)
        #expect(m5Privacy.text == "Outro Mac")
        #expect(m5Privacy.symbol == "desktopcomputer")

        let macProfile = MiniBoxAIProfile(backend: .splashLocal, model: MiniBoxSplashTier.fast.defaultModelID, effort: .low)
        let macLabel = ChatView.calmModelLabel(profile: macProfile, tier: .fast, isRemoteM5: false)
        #expect(macLabel == "Neste Mac · Qwen4-35B-A3B · Q4_K_M")
        let m5Names = ChatView.calmPillNames(profile: m5Profile, tier: nil, label: m5Label)
        #expect(m5Names.full == "Outro Mac · Qwen4 35B A3B" && m5Names.short == "Qwen4 35B A3B")
        let macNames = ChatView.calmPillNames(profile: macProfile, tier: .fast, label: macLabel)
        #expect(macNames.full == "Rápida · 35B-A3B · Baixo" && macNames.short == "35B-A3B · Baixo")
        var direct = macProfile
        direct.effort = .off
        #expect(direct.badgeLabel.contains("Direto"))
        #expect(ChatView.calmPillNames(profile: direct, tier: .fast, label: macLabel).short == "35B-A3B · Direto")
        let macPrivacy = ChatView.calmPrivacy(route: .init(profile: macProfile, allowsCloud: false, allowsTools: false), mode: .fast)
        #expect(macPrivacy.text == "Neste Mac")
        #expect(macPrivacy.symbol == "cpu")

        let piProfile = MiniBoxAIProfile(backend: .piCLI, model: "default", effort: .low)
        let piLabel = ChatView.calmModelLabel(profile: piProfile, tier: nil, isRemoteM5: false)
        #expect(piLabel == "Pi · Padrão")
        let piPrivacy = ChatView.calmPrivacy(route: .init(profile: piProfile, allowsCloud: true, allowsTools: true), mode: .fast)
        #expect(piPrivacy.text == "Pi · CLI")
        #expect(piPrivacy.symbol == "terminal")
    }

    @Test("Model switcher separates Outro Mac, Neste Mac, Pi, CLIs, and Nuvem categories and searches quant tags")
    func switcherCategoriesAndQuantSearch() {
        var m5Row = PrismModelSwitcherSearch.Row(
            backend: .openAICompatible,
            model: .init(id: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0")
        )
        m5Row.isOwnServer = true
        let macRow = PrismModelSwitcherSearch.Row(tier: .fast)
        let piRow = PrismModelSwitcherSearch.Row(backend: .piCLI, model: .init(id: "default", displayName: "Pi Default"))
        let codexRow = PrismModelSwitcherSearch.Row(backend: .codexCLI, model: .init(id: "gpt-6.3-astra", displayName: "GPT-6.3 Astra"))
        let cloudRow = PrismModelSwitcherSearch.Row(backend: .anthropic, model: .init(id: "claude-opus-5-5", displayName: "Claude Opus 5.5"))

        let all = [m5Row, macRow, piRow, codexRow, cloudRow]

        #expect(m5Row.category == .otherMac)
        #expect(m5Row.quant == "Q8_0")
        #expect(macRow.category == .mac)
        #expect(macRow.quant == "Q4_K_M")
        #expect(piRow.category == .pi)
        #expect(codexRow.category == .cli)
        #expect(cloudRow.category == .cloud)

        #expect(PrismModelSwitcherSearch.filter(all, query: "", category: .otherMac).map(\.id) == [m5Row.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "", category: .mac).map(\.id) == [macRow.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "", category: .pi).map(\.id) == [piRow.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "", category: .cli).map(\.id) == [codexRow.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "", category: .cloud).map(\.id) == [cloudRow.id])

        // Quant search distinguishes Q8_0 on the other Mac from Q4_K_M on Mac
        #expect(PrismModelSwitcherSearch.filter(all, query: "q8", category: .all).map(\.id) == [m5Row.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "outro mac", category: .all).map(\.id) == [m5Row.id])
        #expect(PrismModelSwitcherSearch.filter(all, query: "pi", category: .all).map(\.id) == [piRow.id])
    }

    @Test("Profunda Pi Agêntico attaches to open workspace, prefers the other Mac, and falls back offline to local A3B Q4")
    @MainActor
    func localDeepPiAgentIdentityToolsAndSearch() throws {
        let deepPi = MiniBoxAIProfile.localDeepPiProfile(effort: .high)
        #expect(deepPi.isLocalDeepPiAgent)
        #expect(MiniBoxChatPrivacy.isPrivate(deepPi))
        #expect(MiniBoxChatPrivacy.label(deepPi) == "IA privada · Pi Agêntico (na sua rede ou neste Mac)")
        #expect(deepPi.badgeLabel == "Pi Agêntico · Alto")

        let route = MiniBoxChatPrivacy.route(.privateOnly, resolved: deepPi, explicit: nil)
        #expect(route.profile.isLocalDeepPiAgent)

        #expect(ChatView.calmModelLabel(profile: deepPi, tier: nil, isRemoteM5: false) == "Pi Agêntico")
        let privacy = ChatView.calmPrivacy(route: route, mode: .deep)
        #expect(privacy.text == "Pi Privado")
        #expect(privacy.symbol == "brain")

        // Brain resolution: Outro Mac Q8_0 when reachable, local Splash A3B Q4 when offline
        let m5Candidate = MiniBoxAIProfile(
            backend: .openAICompatible,
            model: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0",
            effort: .xhigh,
            endpointURL: "http://100.64.0.8:8001/v1"
        )
        let onlineBacking = PrismLocalAgent.resolveDeepBacking(
            effort: .high,
            timeoutSeconds: 240,
            remoteCandidate: m5Candidate,
            isRemoteReachable: true
        )
        #expect(onlineBacking.isRemote)
        #expect(onlineBacking.profile.resolvedEndpointURL == "http://100.64.0.8:8001/v1")
        #expect(onlineBacking.stepBanner == "Pi Agêntico · Outro Mac (Q8_0)")
        #expect(onlineBacking.maxTokens == 16_384 && onlineBacking.preferredEffort == .high)
        let deepest = PrismLocalAgent.resolveDeepBacking(effort: .xhigh, timeoutSeconds: 240, remoteCandidate: m5Candidate, isRemoteReachable: true)
        #expect(deepest.preferredEffort == .xhigh, "the maximum is not lowered on the other Mac")

        let offlineBacking = PrismLocalAgent.resolveDeepBacking(
            effort: .high,
            timeoutSeconds: 240,
            remoteCandidate: m5Candidate,
            isRemoteReachable: false
        )
        #expect(!offlineBacking.isRemote)
        #expect(offlineBacking.profile.backend == .splashLocal)
        #expect(offlineBacking.stepBanner == "Pi Agêntico · Neste Mac (A3B Q4)")
        #expect(offlineBacking.maxTokens == 12_288 && offlineBacking.preferredEffort == .high)

        // Workspace attachment: Pi runs directly inside the open Chat folder and loads AGENTS.md/CLAUDE.md
        let workspace = URL(fileURLWithPath: "/tmp/example-project")
        let scratch = URL(fileURLWithPath: "/tmp/veto-pi-scratch")
        let agentDir = URL(fileURLWithPath: "/tmp/veto-pi-agent")
        #expect(PrismLocalAgent.runDirectory(mode: .deepThink, workspace: workspace, scratchDir: scratch, agentDir: agentDir) == workspace)
        #expect(PrismLocalAgent.runDirectory(mode: .deepThink, workspace: nil, scratchDir: scratch, agentDir: agentDir) == scratch)
        #expect(PrismLocalAgent.shouldLoadContextFiles(mode: .deepThink, hasWorkspace: true))
        #expect(!PrismLocalAgent.shouldLoadContextFiles(mode: .deepThink, hasWorkspace: false))
        #expect(!PrismLocalAgent.shouldLoadContextFiles(mode: .lookup, hasWorkspace: true))

        let promptWithWS = PrismLocalAgent.systemPrompt(
            mode: .deepThink,
            requireLookup: false,
            workspacePath: workspace.path,
            isRemoteBrain: true
        )
        #expect(promptWithWS.contains("outro Mac da pessoa"))
        #expect(promptWithWS.contains(workspace.path))
        #expect(!promptWithWS.contains("bash") && !promptWithWS.contains("python"))

        let toolsNoWS = PrismLocalAgent.toolList(mode: .deepThink, hasWorkspace: false)
        #expect(toolsNoWS.allSatisfy { $0.hasPrefix("mcp__minibox__") })
        let toolsWithWS = PrismLocalAgent.toolList(mode: .deepThink, hasWorkspace: true)
        // A cloned folder can carry orders for the model. With only these, no order can change a file or start a program.
        #expect(Set(toolsWithWS.filter { !$0.hasPrefix("mcp__minibox__") }) == ["read", "ls", "find", "grep"])
        for limit in [onlineBacking.maxTokens, offlineBacking.maxTokens] {
            let budget = try #require(PrismLocalAgent.thinkingBudgets(maxTokens: limit)["high"])
            #expect(budget >= 9_000 && limit - budget >= 3_000, "a long thought, and still room for the answer")
        }

        let row = PrismModelSwitcherSearch.Row.localDeepPi
        #expect(row.category == .mac)
        #expect(row.quant == "Q8→Q4")
        #expect(PrismModelSwitcherSearch.filter([row], query: "profunda", category: .mac).map(\.id) == [row.id])
        #expect(PrismModelSwitcherSearch.filter([row], query: "", category: .pi).map(\.id) == [row.id])
        #expect(PrismModelSwitcherSearch.filter([row], query: "q8", category: .all).map(\.id) == [row.id])
        #expect(PrismModelSwitcherSearch.filter([row], query: "deep", category: .all).map(\.id) == [row.id])
    }
}
