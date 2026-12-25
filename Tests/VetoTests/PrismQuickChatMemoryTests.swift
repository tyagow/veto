import Foundation
import MiniBoxCore
import os
@testable import MiniBoxPresentation
@testable import PrismTool
import Testing

@Suite("Prism Quick Chat Model/Harness Switcher & Long-Term Memory")
struct PrismQuickChatMemoryTests {
    @Test("A corrected preference survives reopening this item without leaking to another")
    func correctedPreference() throws {
        var memory = PrismItemMemory()
        memory.remember("Prefiro respostas em listas.")
        memory.remember("Corrigindo: prefiro respostas em prosa.")
        memory.remember("Lembre: Jacarandá = lote 72")
        let saved = try JSONDecoder().decode(PrismItemMemory.self, from: JSONEncoder().encode(memory))
        let block = try #require(saved.promptBlock(for: "Resuma", privateChat: true))
        #expect(block.contains("prosa") && !block.contains("listas") && !block.contains("72"))
        #expect(saved.promptBlock(for: "Como vai o Jacarandá?", privateChat: true)?.contains("72") == true)
        #expect(saved.promptBlock(for: "Resuma", privateChat: false) == nil)
        #expect(PrismItemMemory().promptBlock(for: "Resuma", privateChat: true) == nil)
    }

    @Test("Source answers cannot manufacture a reference or quote an absent decision")
    func evidenceMustExist() throws {
        let check = try #require(PrismGrounding(question: "Qual foi a decisão final?",
                                               source: "Proposta para dia 4.\n[02:33] Correção aprovada para dia 9."))
        #expect(check.answer("2")?.hasSuffix("[02:33] Correção aprovada para dia 9.") == true)
        #expect(check.answer("0")?.contains("Não encontrei confirmação") == true)
        #expect(check.answer("2,3") == nil)
        #expect(check.answer("1, dia 9") == nil)
    }

    @Test("The app plist permits local HTTP and the build script passes bash syntax validation")
    func localHTTPPlist() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/build.sh")
        let bash = Process()
        bash.executableURL = URL(fileURLWithPath: "/bin/bash")
        bash.arguments = ["-n", script.path]
        try bash.run()
        bash.waitUntilExit()
        #expect(bash.terminationStatus == 0)

        let source = try String(contentsOf: script, encoding: .utf8)
        let start = try #require(source.range(of: "<?xml"))
        let end = try #require(source.range(of: "</plist>"))
        let plist = try PropertyListSerialization.propertyList(from: Data(source[start.lowerBound..<end.upperBound].utf8), format: nil)
        let ats = try #require((plist as? [String: Any])?["NSAppTransportSecurity"] as? [String: Bool])
        #expect(ats["NSAllowsArbitraryLoads"] == true)
        // With this key present macOS ignores NSAllowsArbitraryLoads and blocks plain HTTP to a private network with -1022.
        #expect(ats["NSAllowsLocalNetworking"] == nil)
    }

    @Test("A replaced, cancelled or abandoned request never stays running and never loses its question")
    @MainActor
    func interruptedRuns() throws {
        func chat() -> PrismCardSession {
            PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"))
        }
        func storedPrompts(_ session: PrismCardSession) -> [String?] {
            PrismSessionStore.shared.loadSession(id: session.sessionID)?.record.turns.map(\.prompt) ?? []
        }
        // No await before each cancel, so no request leaves this test.
        let session = chat()
        session.run(instruction: "Primeira")
        #expect(session.isRunning && storedPrompts(session) == ["Primeira"])
        session.run(instruction: "Segunda")
        #expect(session.turns.map(\.isRunning) == [false, true])
        #expect(session.turns[0].isInterrupted && session.turns[0].prompt == "Primeira")
        session.turns[1].markdown = "Resposta parcial"
        session.cancel()
        #expect(!session.isRunning && session.turns[1].isInterrupted)
        #expect(session.turns[1].error == nil && session.turns[1].markdown == "Resposta parcial")
        #expect(storedPrompts(session) == ["Primeira", "Segunda"])

        let abandoned = chat()
        abandoned.run(instruction: "Antes do primeiro token")
        abandoned.cancel()
        #expect(!abandoned.isRunning)
        let record = try #require(PrismSessionStore.shared.loadSession(id: abandoned.sessionID)?.record)
        let restored = PrismCardSession(record: record, imagePNGData: nil)
        #expect(restored.turns.map(\.prompt) == ["Antes do primeiro token"])
        #expect(restored.turns.allSatisfy { $0.isInterrupted && !$0.isRunning })
    }

    @Test("An empty chat is never saved, even with a folder attached")
    @MainActor
    func emptyChatStaysOffDisk() {
        let session = PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"))
        session.setWorkspacePath(FileManager.default.temporaryDirectory.path, autoEnableFullPower: false)
        #expect(session.workspacePath != nil && !session.persistToStore())
        #expect(PrismSessionStore.shared.loadSession(id: session.sessionID) == nil)
    }

    private final class FlashServer: URLProtocol, @unchecked Sendable {
        static let attempts = OSAllocatedUnfairLock(initialState: 0)
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            guard let url = request.url else { return }
            let cold = url.path.hasPrefix("/cold/") && Self.attempts.withLock {
                $0 += 1
                return $0 == 1
            }
            let stream = request.httpBodyStream ?? InputStream(data: request.httpBody ?? Data())
            stream.open()
            defer { stream.close() }
            let payload = try? JSONSerialization.jsonObject(with: stream) as? [String: Any]
            let effort = payload?["reasoning_effort"] as? String ?? "missing"
            let key = request.value(forHTTPHeaderField: "Authorization") == nil ? "anonymous" : "authenticated"
            let response = HTTPURLResponse(url: url, statusCode: cold ? 503 : 200, httpVersion: nil, headerFields: nil)!
            let body: String
            if url.host == "claude.invalid" {
                let limited = url.path == "/limited/messages"
                #expect(url.path == "/v1/messages" || limited)
                #expect(request.httpMethod == "POST" && request.timeoutInterval > 30)
                #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
                #expect(payload?["model"] as? String == (limited ? "claude-opus-5-6" : "claude-sonnet-5-6"))
                #expect(payload?["max_tokens"] as? Int == 16_000)
                #expect(payload?["temperature"] == nil && payload?["thinking"] == nil)
                #expect(payload?["top_p"] == nil && payload?["top_k"] == nil)
                #expect(payload?["stream"] as? Bool == true)
                #expect((payload?["messages"] as? [[String: Any]])?.last?["role"] as? String == "user")
                body = """
                data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Resposta"}}

                data: {"type":"message_delta","delta":{"stop_reason":"\(limited ? "max_tokens" : "end_turn")"}}

                data: {"type":"message_stop"}

                """
            } else {
                body = cold ? "loading model" : """
                data: {"choices":[{"delta":{"content":"\(effort) \(key)"}}]}

                data: [DONE]

                """
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func flashRunner(suite: String? = nil) -> PrismHarnessRunner {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FlashServer.self]
        return PrismHarnessRunner(remoteSession: URLSession(configuration: configuration), defaults: suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard)
    }

    /// Nothing listens on port 9 of this Mac, and FlashServer takes the place of the cloud.
    @Test("A local AI that fails says so, and the cloud answers only when the switch is on")
    func localFailure() async throws {
        let suite = "minibox.test.fallback.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let local = PrismProfile(backend: .openAICompatible, model: "local", effort: .low, endpointURL: "http://127.0.0.1:9/v1")
        let cloud = PrismProfile(backend: .openAICompatible, model: "nuvem", effort: .low, endpointURL: "https://nuvem.invalid/v1")
        MiniBoxAIOrder.save([MiniBoxAIReader(id: "local", name: "Este Mac", profile: local), MiniBoxAIReader(id: "nuvem", name: "Nuvem", profile: cloud)], in: defaults)

        let started = OSAllocatedUnfairLock(initialState: [String]())
        for allowFallback in [true, false] {
            do {
                _ = try await flashRunner(suite: suite).run(tier: .quickSummary, profile: local, selectedText: "Teste", allowFallback: allowFallback,
                                                        onStatus: { status in started.withLock { $0.append(status) } })
                Issue.record("the cloud answered with the switch off")
            } catch PrismRunnerError.localFailed(let message) {
                #expect(message.hasPrefix("A IA local não respondeu: 127.0.0.1:9") && message.contains("O texto não foi para a nuvem."))
                #expect(message.contains(MiniBoxAIFallbackStore.title) == allowFallback, "the switch does not help a conversation that never leaves")
                #expect(!message.contains("\u{2014}"))
            }
        }
        #expect(!started.withLock { $0 }.contains { $0.contains("Nuvem") })
        await #expect(throws: AudioBriefGeneratorError.self) { try await AudioBriefGenerator().generateBriefing(from: "Teste", profile: local) }

        defaults.set(true, forKey: MiniBoxAIFallbackStore.enabledKey)
        let result = try await flashRunner(suite: suite).run(tier: .quickSummary, profile: local, selectedText: "Teste")
        #expect(result.usedFallback && result.profile.resolvedEndpointURL == cloud.resolvedEndpointURL)
    }

    @Test("Veto chat sends a supported Sonnet 5.6 request and accepts end_turn")
    func directSonnet56() async throws {
        // The in-memory URLProtocol intercepts every request. The sentinel bypasses credential lookup.
        let profile = PrismProfile(backend: .anthropic, model: "claude-sonnet-5-6",
                                   endpointURL: "https://claude.invalid/v1", apiKey: "unused", timeoutSeconds: 20)
        let result = try await flashRunner().run(tier: .quickSummary, profile: profile, selectedText: "Teste",
                                                instruction: "Continue", priorTurns: [("A", "B")], allowFallback: false)
        #expect(result.cleanedMarkdown == "Resposta" && !result.usedFallback)
    }

    @Test("Veto chat cannot report a partial Opus 5.6 stream as complete")
    func directOpus56Limit() async throws {
        let profile = PrismProfile(backend: .anthropic, model: "claude-opus-5-6",
                                   endpointURL: "https://claude.invalid/limited", apiKey: "unused")
        await #expect {
            _ = try await flashRunner().run(tier: .quickSummary, profile: profile, selectedText: "Teste", allowFallback: false)
        } throws: { error in
            error.localizedDescription.contains("limite de saída")
        }
    }

    @Test("A cold HTTP 503 retries the same endpoint before fallback")
    func coldStartRetry() async throws {
        FlashServer.attempts.withLock { $0 = 0 }
        let statuses = OSAllocatedUnfairLock(initialState: [String]())
        let profile = PrismProfile(backend: .openAICompatible, model: "Qwen3.8-Flash", effort: .high,
                                   endpointURL: "http://100.64.0.42:8001/cold/v1")
        let result = try await flashRunner().run(
            tier: .quickSummary, profile: profile, selectedText: "Test",
            onStatus: { status in statuses.withLock { $0.append(status) } }
        )
        #expect(FlashServer.attempts.withLock { $0 } == 2)
        #expect(statuses.withLock { $0 }.contains("Modelo aquecendo (tentativa 1/3)…"))
        #expect(!result.usedFallback && result.fallbackReason == nil)
        #expect(result.cleanedMarkdown == "high anonymous")
    }

    @Test("Raw chat sends xhigh reasoning effort to remote Qwen without a key")
    func remoteFlashEffort() async throws {
        let profile = PrismProfile(backend: .openAICompatible, model: "example/Qwen3.8-Flash-Next-GGUF:IQ3_S",
                                   effort: .xhigh, endpointURL: "http://100.64.0.42:8001/v1")
        let result = try await flashRunner().runRawChat(
            profile: profile, systemPrompt: "Test", userPrompt: "Hello", allowFallback: false
        )
        #expect(result.text == "xhigh anonymous")
    }

    @Test("PrismSessionRecord persists and reloads profileOverride, and legacy JSON decodes with profileOverride == nil")
    @MainActor
    func profileOverridePersistenceAndLegacyDecode() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-profile-override-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let defaults = UserDefaults(suiteName: "prism-profile-override-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let customProfile = PrismProfile(
            backend: .codexCLI,
            model: "gpt-6.2-sol",
            effort: .high
        )
        let turn = PrismStoredTurn(
            prompt: "Compare Redis vs Postgres for queues",
            markdown: "Use Postgres SKIP LOCKED for durability.",
            tier: .quickSummary
        )
        let record = PrismSessionRecord(
            title: "Queue Architecture",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [turn],
            memory: PrismItemMemory(summary: "Decided on Postgres queue", notes: ["Avoid extra Redis ops"]),
            selectedTier: .quickSummary,
            profileOverride: customProfile
        )

        store.saveSession(record)

        // Reload from disk and verify profileOverride & summary metadata survived intact
        let reloaded = try #require(store.loadSession(id: record.id)?.record)
        #expect(reloaded.profileOverride == customProfile)
        #expect(reloaded.profileOverride?.backend == .codexCLI)
        #expect(reloaded.profileOverride?.model == "gpt-6.2-sol")
        #expect(reloaded.profileOverride?.effort == .high)

        let summary = try #require(store.index.first(where: { $0.id == record.id }))
        #expect(summary.modelBadge == customProfile.badgeLabel)
        #expect(store.filteredIndex(query: "gpt-6.2-sol", filter: .chat).map(\.id) == [record.id])

        // Legacy JSON missing profileOverride & modelBadge must decode cleanly with nil defaults
        let legacyRecordJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy Chat",
          "sourceAppName": "Quick Chat",
          "captureMethod": "Quick Chat",
          "sourceText": "Old note",
          "turns": [],
          "memory": {
            "summary": "",
            "notes": [],
            "updatedAt": "2026-06-01T12:00:00Z"
          },
          "selectedTier": "summary",
          "createdAt": "2026-06-01T12:00:00Z",
          "updatedAt": "2026-06-01T12:00:00Z",
          "isPinned": false
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode(PrismSessionRecord.self, from: Data(legacyRecordJSON.utf8))
        #expect(decodedLegacy.profileOverride == nil)
        #expect(decodedLegacy.title == "Legacy Chat")

        let legacySummaryJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy Summary",
          "sourceAppName": "Quick Chat",
          "preview": "Hello world",
          "createdAt": "2026-06-01T12:00:00Z",
          "updatedAt": "2026-06-01T12:00:00Z",
          "turnCount": 2,
          "hasImage": false,
          "hasVisual": false
        }
        """
        let decodedLegacySummary = try decoder.decode(PrismSessionSummary.self, from: Data(legacySummaryJSON.utf8))
        #expect(decodedLegacySummary.modelBadge == nil)
        #expect(decodedLegacySummary.isChat == true)
    }

    @Test("PrismCardSession.setProfileOverride switches harness, model, and effort without clearing turns, sessionID, or memory")
    @MainActor
    func switchingProfileOverridePreservesLiveSessionState() {
        let initialTurn = PrismStoredTurn(
            prompt: "Draft release plan",
            markdown: "Phase 1: Build, Phase 2: Verify.",
            tier: .quickSummary
        )
        let secondTurn = PrismStoredTurn(
            prompt: "Add rollback criteria",
            markdown: "Rollback if error rate > 1%.",
            tier: .quickSummary
        )
        let memory = PrismItemMemory(
            summary: "Release plan with 1% rollback threshold",
            notes: ["Owner: Ana", "Target: Friday"]
        )
        let record = PrismSessionRecord(
            title: "Release Plan",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [initialTurn, secondTurn],
            memory: memory,
            selectedTier: .quickSummary,
            profileOverride: PrismProfile(backend: .splashLocal, model: "auto", effort: .low)
        )

        let session = PrismCardSession(record: record, imagePNGData: nil)
        let originalSessionID = session.sessionID
        let originalTurns = session.turns
        let originalMemory = session.memory

        #expect(session.profileOverride?.backend == .splashLocal)
        #expect(session.effectiveProfile.backend == .splashLocal)

        // Switch mid-chat from local Splash to Codex CLI with high effort
        let codexHigh = PrismProfile(backend: .codexCLI, model: "gpt-6.2-sol", effort: .high)
        session.setProfileOverride(codexHigh)

        #expect(session.sessionID == originalSessionID)
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)
        #expect(session.profileOverride == codexHigh)
        #expect(session.effectiveProfile == codexHigh)

        // Switching chat modes acts as a real preset: clears manual profileOverride so the mode's engine actually runs.
        session.setChatMode(.web)
        #expect(session.profileOverride == nil)
        #expect(session.effectiveProfile == PrismConfigStore.shared.routing[PrismChatMode.web.routingTier])
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)

        // Re-applying a manual override keeps it until another mode preset is chosen (or explicitly preserved).
        session.setProfileOverride(codexHigh)
        #expect(session.profileOverride == codexHigh)
        session.setChatMode(.visual, clearsOverride: false)
        #expect(session.profileOverride == codexHigh)
        #expect(session.effectiveProfile == codexHigh)

        session.setChatMode(.deep)
        #expect(session.profileOverride == nil)
        #expect(session.effectiveProfile == PrismConfigStore.shared.routing[PrismChatMode.deep.routingTier])

        // Switch again to Anthropic Claude with xhigh effort
        let claudeXHigh = PrismProfile(backend: .anthropic, model: "claude-opus-4-6", effort: .xhigh)
        session.setProfileOverride(claudeXHigh)

        #expect(session.sessionID == originalSessionID)
        #expect(session.turns.count == 2)
        #expect(session.memory.notes == ["Owner: Ana", "Target: Friday"])
        #expect(session.effectiveProfile == claudeXHigh)

        // Reset back to automatic global routing
        session.setProfileOverride(nil)
        #expect(session.profileOverride == nil)
        #expect(session.effectiveProfile == PrismConfigStore.shared.routing[session.chatMode.routingTier])
        #expect(session.turns == originalTurns)
        #expect(session.memory == originalMemory)
    }

    @Test("PrismSessionFilter.chat accurately filters Quick Chat & Scratchpad sessions and maxIndexedSessions is 500")
    @MainActor
    func chatSessionFilteringAndLongTermCap() {
        #expect(PrismSessionStore.maxIndexedSessions == 500)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-chat-filter-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let defaults = UserDefaults(suiteName: "prism-chat-filter-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let quickChat = PrismSessionRecord(
            title: "Swift Concurrency Notes",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [PrismStoredTurn(prompt: "Explain Sendable", markdown: "Sendable ensures thread safety.", tier: .quickSummary)]
        )
        let scratchpad = PrismSessionRecord(
            title: "Brainstorm Scratchpad",
            sourceAppName: "Scratchpad",
            captureMethod: "Manual Input",
            sourceText: "Rough ideas for Q3 roadmap"
        )
        let youtube = PrismSessionRecord(
            title: "WWDC Session",
            sourceAppName: "YouTube · Apple",
            captureMethod: "YouTube Transcript",
            sourceText: "# WWDC Session\nChannel: Apple\nURL: https://www.youtube.com/watch?v=dQw4w9WgXcQ\n\n[00:00] Welcome"
        )
        let transcript = PrismSessionRecord(
            title: "Podcast Transcript",
            sourceAppName: "episode99.srt",
            captureMethod: "Subtitle File (.srt)",
            sourceText: "[00:01] Episode 99 intro."
        )
        let screenshot = PrismSessionRecord(
            title: "UI Screenshot",
            sourceAppName: "SnapShot",
            captureMethod: "SnapShot Vision",
            sourceText: "",
            imageFileName: "shot.png"
        )
        let selection = PrismSessionRecord(
            title: "Slack Thread",
            sourceAppName: "Slack",
            captureMethod: "Selection",
            sourceText: "Can we deploy tomorrow morning?"
        )

        store.saveSession(quickChat)
        store.saveSession(scratchpad)
        store.saveSession(youtube)
        store.saveSession(transcript)
        store.saveSession(screenshot, imagePNGData: Data([0x89, 0x50, 0x4E, 0x47]))
        store.saveSession(selection)

        #expect(store.count(for: .all) == 6)
        #expect(store.count(for: .chat) == 2)
        #expect(Set(store.filteredIndex(query: "", filter: .chat).map(\.id)) == Set([quickChat.id, scratchpad.id]))
        #expect(store.filteredIndex(query: "", filter: .youtube).map(\.id) == [youtube.id])
        #expect(Set(store.filteredIndex(query: "", filter: .transcript).map(\.id)) == Set([youtube.id, transcript.id]))
        #expect(store.filteredIndex(query: "", filter: .screenshot).map(\.id) == [screenshot.id])
    }

    @Test("Prompt and multi-turn payload builders preserve 8 prior turns and persistent memory across harness switches")
    func multiTurnContinuityAndPersistentMemoryAcrossHarnesses() {
        let priorTurns: [(question: String, answer: String)] = (1...10).map { i in
            ("Question #\(i)", "Answer #\(i)")
        }
        let memoryBlock = PrismItemMemory(
            summary: "Designing a modular macOS chat engine",
            notes: ["Always preserve turn history across model switches"]
        ).promptBlock()

        // 1. CLI / single-prompt builder preserves the latest 8 prior turns (turns 3..10) + persistent memory
        let cliPrompt = PrismPromptBuilder.userPrompt(
            selectedText: "",
            instruction: "Now propose the testing strategy.",
            priorTurns: priorTurns,
            hasImage: false,
            itemMemoryBlock: memoryBlock
        )
        #expect(cliPrompt.contains("PERSISTENT MEMORY FOR THIS ITEM:"))
        #expect(cliPrompt.contains("Designing a modular macOS chat engine"))
        #expect(cliPrompt.contains("Always preserve turn history across model switches"))
        #expect(!cliPrompt.contains("Question #1\n"))
        #expect(!cliPrompt.contains("Question #2\n"))
        for idx in 3...10 {
            #expect(cliPrompt.contains("Question #\(idx)"))
            #expect(cliPrompt.contains("Answer #\(idx)"))
        }

        // 2. OpenAI / Anthropic multi-turn builder preserves Turn 0 + the latest 8 intermediate turns (turns 3..10) + memory
        let openAIMessages = PrismMultimodalPayloadBuilder.openAIMultiTurnMessages(
            system: "You are Prism.",
            selectedText: "",
            instruction: "Now propose the testing strategy.",
            priorTurns: priorTurns,
            imagePNGData: nil,
            itemMemoryBlock: memoryBlock
        )
        // system (1) + turn0 user/assistant (2) + 8 intermediate user/assistant pairs (16) + latest user (1) = 20
        #expect(openAIMessages.count == 20)

        let messageContents = openAIMessages.compactMap { $0["content"] as? String }
        #expect(messageContents.contains("Question #1"))
        #expect(!messageContents.contains("Question #2"))
        for idx in 3...10 {
            #expect(messageContents.contains("Question #\(idx)"))
            #expect(messageContents.contains("Answer #\(idx)"))
        }
        let lastUserMessage = messageContents.last ?? ""
        #expect(lastUserMessage.contains("Now propose the testing strategy."))
        #expect(lastUserMessage.contains("PERSISTENT MEMORY FOR THIS ITEM:"))
        #expect(lastUserMessage.contains("Always preserve turn history across model switches"))
    }

    @Test("P0-6: PrismSessionRecord strips inline apiKey on save/encode/decode while runtime execution resolves key from routing")
    @MainActor
    func sessionStorageNeverPersistsInlineAPIKey() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-secret-scrub-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let defaults = UserDefaults(suiteName: "prism-secret-scrub-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let fakeSecret = "inline-secret-token-for-unit-test-98765"
        var rawProfile = PrismProfile(
            backend: .openAI,
            model: "gpt-5.2",
            effort: .high,
            endpointURL: "https://api.openai.com/v1",
            apiKeyEnvVar: "OPENAI_API_KEY",
            apiKey: fakeSecret,
            customCommand: "",
            timeoutSeconds: 120
        )

        // 1. Direct init & save strips apiKey and never writes it to sessions/<id>.json
        var record = PrismSessionRecord(
            title: "Secret Scrub Chat",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [PrismStoredTurn(prompt: "Hi", markdown: "Hello", tier: .quickSummary)],
            profileOverride: rawProfile
        )
        #expect(record.profileOverride?.apiKey == "")
        // Even if someone mutates record.profileOverride.apiKey directly before saving, encode(to:) still strips it
        record.profileOverride?.apiKey = fakeSecret
        store.saveSession(record)

        let sessionFileURL = tempDir
            .appendingPathComponent("sessions", isDirectory: true)
            .appendingPathComponent("\(record.id.uuidString).json", isDirectory: false)
        let rawDiskJSON = try String(contentsOf: sessionFileURL, encoding: .utf8)
        #expect(!rawDiskJSON.contains(fakeSecret))

        let reloaded = try #require(store.loadSession(id: record.id)?.record)
        #expect(reloaded.profileOverride?.apiKey == "")
        #expect(reloaded.profileOverride?.backend == .openAI)
        #expect(reloaded.profileOverride?.model == "gpt-5.2")
        #expect(reloaded.profileOverride?.effort == .high)
        #expect(reloaded.profileOverride?.timeoutSeconds == 120)

        // 2. Legacy session JSON that contained a persisted apiKey is scrubbed on decode
        let legacyWithSecretJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy With Key",
          "sourceAppName": "Quick Chat",
          "captureMethod": "Quick Chat",
          "sourceText": "",
          "turns": [],
          "memory": { "summary": "", "notes": [], "updatedAt": "2026-06-01T12:00:00Z" },
          "selectedTier": "summary",
          "profileOverride": {
            "backend": "openai",
            "model": "gpt-5.2-mini",
            "effort": "medium",
            "endpointURL": "https://api.openai.com/v1",
            "apiKeyEnvVar": "OPENAI_API_KEY",
            "apiKey": "\(fakeSecret)",
            "customCommand": "",
            "timeoutSeconds": 90
          },
          "createdAt": "2026-06-01T12:00:00Z",
          "updatedAt": "2026-06-01T12:00:00Z",
          "isPinned": false
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode(PrismSessionRecord.self, from: Data(legacyWithSecretJSON.utf8))
        #expect(decodedLegacy.profileOverride?.apiKey == "")
        #expect(decodedLegacy.profileOverride?.model == "gpt-5.2-mini")

        // 3. Runtime execution profile hydrates matching backend inline key from PrismConfigStore without mutating override
        let originalRouting = PrismConfigStore.shared.routing
        defer { PrismConfigStore.shared.routing = originalRouting }
        PrismConfigStore.shared.routing.summary = rawProfile

        let session = PrismCardSession(record: reloaded, imagePNGData: nil)
        rawProfile.apiKey = fakeSecret
        session.setProfileOverride(rawProfile)
        #expect(session.profileOverride?.apiKey == "")
        let runtimeProfile = session.resolvedExecutionProfile(for: .quickSummary)
        #expect(runtimeProfile.apiKey == fakeSecret)
        #expect(runtimeProfile.model == "gpt-5.2")

        // 4. P0-6 Pass-2: A custom endpoint on the same backend MUST NOT hydrate an API key belonging to another endpoint
        let differentEndpointProfile = PrismProfile(
            backend: .openAI,
            model: "gpt-5.2",
            effort: .high,
            endpointURL: "https://other-gateway.example/v1",
            apiKeyEnvVar: "OPENAI_API_KEY",
            apiKey: "",
            customCommand: "",
            timeoutSeconds: 120
        )
        session.setProfileOverride(differentEndpointProfile)
        let unhydrated = session.resolvedExecutionProfile(for: .quickSummary)
        #expect(unhydrated.apiKey.isEmpty)

        // 5. P0-6 Pass-3: Distinct query/fragment or percent-encoded path on same host MUST NOT inherit inline key
        let queryEndpointProfile = PrismProfile(
            backend: .openAI,
            model: "gpt-5.2",
            effort: .high,
            endpointURL: "https://api.openai.com/v1?tenant=evil",
            apiKeyEnvVar: "OPENAI_API_KEY",
            apiKey: "",
            customCommand: "",
            timeoutSeconds: 120
        )
        session.setProfileOverride(queryEndpointProfile)
        #expect(session.resolvedExecutionProfile(for: .quickSummary).apiKey.isEmpty)
    }

    @Test("P1-6: PrismSessionRecord persists chatMode (.web) across reload and falls back to selectedTier for legacy records")
    @MainActor
    func chatModeRoundTripsAcrossReload() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-chatmode-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let defaults = UserDefaults(suiteName: "prism-chatmode-\(UUID().uuidString)") ?? .standard
        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let record = PrismSessionRecord(
            title: "Web Research Session",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [PrismStoredTurn(prompt: "Latest Swift 6 news", markdown: "Summary", tier: .quickSummary)],
            selectedTier: .quickSummary,
            chatMode: .web
        )
        store.saveSession(record)

        let reloaded = try #require(store.loadSession(id: record.id)?.record)
        #expect(reloaded.chatMode == .web)
        #expect(reloaded.selectedTier == .quickSummary)

        let restoredSession = PrismCardSession(record: reloaded, imagePNGData: nil)
        #expect(restoredSession.chatMode == .web)

        // Legacy record with chatMode == nil falls back cleanly to PrismChatMode(tier: selectedTier)
        let legacyRecord = PrismSessionRecord(
            title: "Legacy Visual Session",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            selectedTier: .visualCanvas,
            chatMode: nil
        )
        let legacyRestored = PrismCardSession(record: legacyRecord, imagePNGData: nil)
        #expect(legacyRestored.chatMode == .visual)
    }

    @Test("P1-7: Background distill never clobbers concurrent manual memory edits while still appending new notes")
    @MainActor
    func concurrentManualMemoryEditIsPreservedDuringDistill() {
        let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
        let record = PrismSessionRecord(
            title: "Long Architecture Chat",
            sourceAppName: "Quick Chat",
            captureMethod: "Quick Chat",
            sourceText: "",
            turns: [
                PrismStoredTurn(prompt: "Q1", markdown: "A1", tier: .quickSummary),
                PrismStoredTurn(prompt: "Q2", markdown: "A2", tier: .quickSummary),
                PrismStoredTurn(prompt: "Q3", markdown: "A3", tier: .quickSummary)
            ],
            memory: PrismItemMemory(
                summary: "Original auto summary",
                notes: ["Existing fact"],
                updatedAt: initialDate
            )
        )
        let session = PrismCardSession(record: record, imagePNGData: nil)

        // Snapshot taken before async distill starts
        let snapshotTimestamp = session.memory.updatedAt
        let snapshotSummary = session.memory.summary

        // User manually edits summary while distill is in flight
        session.updateMemorySummary("My hand-crafted summary that must survive")

        // Stale async distill finishes and tries to merge
        let didMutate = session.applyDistilledMemory(
            summary: "Auto-generated summary that should NOT overwrite manual edit",
            notes: ["Existing fact", "New distilled decision"],
            expectedMemoryUpdatedAt: snapshotTimestamp,
            expectedSummary: snapshotSummary
        )

        #expect(didMutate == true)
        #expect(session.memory.summary == "My hand-crafted summary that must survive")
        #expect(session.memory.notes == ["Existing fact", "New distilled decision"])

        // When no concurrent edit happened, distill updates the summary normally
        let freshTimestamp = session.memory.updatedAt
        let freshSummary = session.memory.summary
        let freshNotes = session.memory.notes
        let updated = session.applyDistilledMemory(
            summary: "Updated crisp summary",
            notes: ["Another decision"],
            expectedMemoryUpdatedAt: freshTimestamp,
            expectedSummary: freshSummary,
            expectedNotes: freshNotes
        )
        #expect(updated == true)
        #expect(session.memory.summary == "Updated crisp summary")
        #expect(session.memory.notes == ["Existing fact", "New distilled decision", "Another decision"])

        // P1-7 Pass-2: A note deleted while distillation was running MUST NOT be restored, and no-op returns false
        let preDeleteTimestamp = session.memory.updatedAt
        let preDeleteSummary = session.memory.summary
        let preDeleteNotes = session.memory.notes
        session.removeMemoryNote(at: 0) // deletes "Existing fact"
        let afterDelete = session.applyDistilledMemory(
            summary: "Updated crisp summary",
            notes: ["Existing fact", "Brand new note"],
            expectedMemoryUpdatedAt: preDeleteTimestamp,
            expectedSummary: preDeleteSummary,
            expectedNotes: preDeleteNotes
        )
        #expect(afterDelete == true)
        #expect(!session.memory.notes.contains("Existing fact"))
        #expect(session.memory.notes.contains("Brand new note"))

        // Re-applying identical distilled payload is a no-op and returns false (checkpoint must not advance)
        let noopResult = session.applyDistilledMemory(
            summary: session.memory.summary,
            notes: ["Brand new note"],
            expectedMemoryUpdatedAt: session.memory.updatedAt,
            expectedSummary: session.memory.summary,
            expectedNotes: session.memory.notes
        )
        #expect(noopResult == false)
    }
}
