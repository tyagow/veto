import AppKit
import SwiftUI
import Foundation
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool

@MainActor
@Suite("⌥⇧E Explain Selection Card & Zero-Space-Switch Positioning")
struct ExplainSelectionCardTests {
    // A notebook + an ultrawide + a portrait monitor (with notch/menu bar insets)
    private let screens: [(frame: CGRect, visible: CGRect)] = [
        (
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visible: CGRect(x: 0, y: 0, width: 1512, height: 944)
        ),
        (
            frame: CGRect(x: -524, y: 982, width: 2560, height: 1080),
            visible: CGRect(x: -524, y: 982, width: 2560, height: 1055)
        ),
        (
            frame: CGRect(x: 2036, y: -67, width: 1080, height: 1920),
            visible: CGRect(x: 2036, y: -67, width: 1080, height: 1895)
        ),
    ]

    @Test("While the brief arrives the card shows its sentence, and never the JSON")
    func briefArrives() {
        let model = ExplainSelectionCardModel(), session = ChatCoordinator.blank(isEphemeral: true)
        model.session = session
        func shown(_ raw: String, prompt: String? = nil, running: Bool = true) -> String {
            session.turns = [PrismConversationTurn(prompt: prompt, markdown: raw, isRunning: running, tier: .quickSummary)]
            return model.shownAnswerText
        }
        #expect(shown("{").isEmpty && shown("```json\n{\n  \"needsYou\": true").isEmpty)
        #expect(shown(#"{"needsYou": true, "statusLabel": "Precisa de você""#).isEmpty, "the state alone says nothing")
        let half = #"{"statusLabel": "Precisa de você", "onlyThingThatMatters": "Troque os 3 \"modelos\" antes de apag"#
        #expect(shown(half) == #"**Precisa de você:** Troque os 3 "modelos" antes de apag"#)
        #expect(shown(half + "\\").hasSuffix("apag") && shown(half + "\\u00e").hasSuffix("apag"), "half of an escaped letter waits")
        let whole = half + #"ar.", "whatYouCanIgnore": "O preço.", "steps": []}"#
        let first = PrismCalmBriefParser.parse(whole)?.formattedMarkdown.components(separatedBy: "\n").first
        #expect(shown(whole) == first, "nothing moves when the rest comes")
        #expect(shown("{ a: 1 }", prompt: "Mostre um objeto") == "{ a: 1 }", "an answer that is code stays")
        #expect(shown("**Feito**", running: false) == "**Feito**")
    }

    @Test("The signs of a list and of a quote do not show in the card")
    func noSigns() {
        #expect(ExplainSelectionCardModel.withoutSigns("**A:** b\n\n- um\n- dois - três\n\n> *Pode ignorar:* c\n## Fim") == "**A:** b\n\n• um\n• dois - três\n\n*Pode ignorar:* c\nFim")
        #expect(ExplainSelectionCardModel.withoutSigns("**Forte** e -5 graus") == "**Forte** e -5 graus")
    }

    @Test("Multi-monitor placement keeps card inside cursor monitor and avoids notch/menu bar")
    func multiMonitorPlacementRespectsVisibleBounds() throws {
        let pointers = [
            CGPoint(x: 756, y: 500),
            CGPoint(x: 20, y: 960),
            CGPoint(x: 1500, y: 20),
            CGPoint(x: -480, y: 2020),
            CGPoint(x: 1980, y: 1020),
            CGPoint(x: 2080, y: 1800),
            CGPoint(x: 3090, y: -20),
        ]

        for scale in [1.0, 1.44] {
            for ptr in pointers {
                let res = try #require(
                    ExplainCardPlacement.resolveFrame(
                        scale: scale,
                        pointer: ptr,
                        selectionRect: nil,
                        screens: screens
                    )
                )
                let owner = screens[res.screenIndex]
                #expect(owner.frame.contains(ptr) || res.screenIndex == 0)
                #expect(owner.visible.contains(res.frame), "Card spilled outside visibleFrame at \(ptr) scale=\(scale)")
            }
        }
    }

    @Test("Selection rect places card cleanly below selection when room exists, and flips above near bottom")
    func selectionRectPlacementPrefersNonOverlappingSide() throws {
        // Middle of ultrawide -> places below without overlapping selection
        let midSelection = CGRect(x: 500, y: 1620, width: 280, height: 48)
        let belowRes = try #require(
            ExplainCardPlacement.resolveFrame(
                scale: 1.0,
                pointer: CGPoint(x: 640, y: 1640),
                selectionRect: midSelection,
                screens: screens
            )
        )
        #expect(belowRes.screenIndex == 1)
        #expect(belowRes.frame.maxY <= midSelection.minY)
        #expect(screens[1].visible.contains(belowRes.frame))

        // Near bottom of built-in LCD -> flips above selection cleanly
        let bottomSelection = CGRect(x: 620, y: 60, width: 260, height: 34)
        let aboveRes = try #require(
            ExplainCardPlacement.resolveFrame(
                scale: 1.44,
                pointer: CGPoint(x: 700, y: 75),
                selectionRect: bottomSelection,
                screens: screens
            )
        )
        #expect(aboveRes.screenIndex == 0)
        #expect(aboveRes.frame.minY >= bottomSelection.maxY)
        #expect(screens[0].visible.contains(aboveRes.frame))
    }

    @Test("Oversized or offscreen selection rect gracefully falls back to cursor screen")
    func giantSelectionFallsBackToPointer() throws {
        let giantSelection = CGRect(x: 2050, y: 0, width: 1050, height: 1750)
        let builtInPointer = CGPoint(x: 750, y: 480)
        let res = try #require(
            ExplainCardPlacement.resolveFrame(
                scale: 1.0,
                pointer: builtInPointer,
                selectionRect: giantSelection,
                screens: screens
            )
        )
        #expect(res.screenIndex == 0)
        #expect(screens[0].visible.contains(res.frame))
    }

    @Test("Full-screen space detection distinguishes native fullscreen apps from regular maximized windows")
    func fullScreenSpaceDetectionMath() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)

        // Native fullscreen window spans entire display including menu bar strip
        #expect(
            MiniBoxWindowPlacement.isFullScreenSpaceActive(
                screenFrame: display,
                visibleFrame: visible,
                externalTopLevelWindowFrames: [display]
            ) == true
        )

        // Regular maximized window leaves top menu bar free
        #expect(
            MiniBoxWindowPlacement.isFullScreenSpaceActive(
                screenFrame: display,
                visibleFrame: visible,
                externalTopLevelWindowFrames: [visible]
            ) == false
        )

        // Half-screen window
        let half = CGRect(x: 0, y: 0, width: 756, height: 944)
        #expect(
            MiniBoxWindowPlacement.isFullScreenSpaceActive(
                screenFrame: display,
                visibleFrame: visible,
                externalTopLevelWindowFrames: [half]
            ) == false
        )
    }

    @Test("MiniBoxShellWindow recreates existing off-Space window cleanly instead of jumping desktops")
    func mainWindowOffSpacePolicy() {
        #expect(MiniBoxShellWindow.shouldRecreateWindowForActiveSpace(hasWindow: false, isVisible: false, isOnActiveSpace: false) == false)
        #expect(MiniBoxShellWindow.shouldRecreateWindowForActiveSpace(hasWindow: true, isVisible: true, isOnActiveSpace: false) == true)
        #expect(MiniBoxShellWindow.shouldRecreateWindowForActiveSpace(hasWindow: true, isVisible: false, isOnActiveSpace: false) == true)
        #expect(MiniBoxShellWindow.shouldRecreateWindowForActiveSpace(hasWindow: true, isVisible: true, isOnActiveSpace: true) == false)
    }

    @Test("ExplainSelectionCard and MainWindow never activate NSApp or jump Spaces")
    func nonActivatingZeroSpaceSwitchSourceGuard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let explainSource = try String(
            contentsOf: root.appendingPathComponent("Sources/PrismTool/ExplainSelectionCard.swift"),
            encoding: .utf8
        )
        let forbiddenActivate = ["NSApp", "activate"].joined(separator: ".")
        let forbiddenShowHere = ["show", "Here"].joined()
        #expect(!explainSource.contains(forbiddenActivate))
        #expect(!explainSource.contains(forbiddenShowHere))
        #expect(explainSource.contains(".nonactivatingPanel"))
        #expect(explainSource.contains(".fullScreenAuxiliary"))
        #expect(explainSource.contains("hidesOnDeactivate = false"))
        #expect(explainSource.contains("showInActiveSpaceWithoutSwitching"))
        #expect(explainSource.contains("MiniBoxWindowDragInstaller.install("))

        let mainWindowSource = try String(
            contentsOf: root.appendingPathComponent("Sources/MiniBoxCore/MiniBoxShellWindow.swift"),
            encoding: .utf8
        )
        #expect(!mainWindowSource.contains(forbiddenActivate))
        #expect(mainWindowSource.contains(".nonactivatingPanel"))
        #expect(mainWindowSource.contains("hidesOnDeactivate = false"))
        #expect(mainWindowSource.contains(".fullScreenAuxiliary"))
    }

    private func makeSession(answer: String = "O texto explica como reduzir o tempo de espera.") -> PrismCardSession {
        let session = ChatCoordinator.blank()
        session.ingested = IngestedText(text: "Trecho original", sourceAppName: "Notas", method: "Accessibility")
        session.turns = [.init(prompt: nil, markdown: answer, isRunning: false, tier: .quickSummary)]
        return session
    }

    private func makeVoice(engine: SpeechEngine, defaults: UserDefaults, generate: ExplainCardVoiceController.Generate? = nil) -> ExplainCardVoiceController {
        let config = AudioBriefConfigStore(defaults: defaults)
        config.voiceProvider = .edgeNeural
        return ExplainCardVoiceController(engine: engine, config: config,
            generateBrief: generate ?? { text, _ in
                AudioBriefGenerationResult(script: "Resumo de \(text)", languageCode: "pt-BR", estimatedSeconds: 30,
                                           modelID: "local", latencyMs: 1, usedFallback: false)
            },
            synthesizeAudio: { _, _, _ in
                .init(data: Data([1, 2, 3]), fileURL: URL(fileURLWithPath: "/test/brief.mp3"), durationSeconds: 28)
            })
    }

    @Test func audioShortcutAndStreamingSource() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = makeSession(answer: "Resposta pela met")
        session.turns[0].isRunning = true
        let voice = makeVoice(engine: SpeechEngine(), defaults: defaults)
        session.summaryVoice = voice
        let card = ExplainSelectionCardController(chat: ChatCoordinator())
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        defer { card.dismiss() }
        var fallbackCount = 0
        PrismMiniApp.routeAudioBrief(card: card, isKeyCardActive: false) { fallbackCount += 1 }
        #expect(fallbackCount == 1 && voice.state == .idle)
        PrismMiniApp.routeAudioBrief(card: card, isKeyCardActive: true) { fallbackCount += 1 }
        await voice.generation?.value
        #expect(fallbackCount == 1 && !card.model.canUseAnswer)
        #expect(voice.asset?.record.originalText == session.ingested.text)
        #expect(voice.asset?.sourceTurnID == nil && !card.model.hasNewAnswer)
        session.turns[0].markdown = "### Resposta\n\n**Texto** completo.\nSegunda linha."
        session.turns[0].isRunning = false
        #expect(card.model.canUseAnswer && card.model.hasNewAnswer)
        #expect(card.model.voiceSource == session.turns[0].markdown)
        #expect(ExplainSelectionCardController.insertionText(session.turns[0]) == "Resposta\n\nTexto completo.\nSegunda linha.")
    }

    @Test func cancelGenerationRestoresReadyOrIdle() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = makeSession()
        var started = false
        let voice = makeVoice(engine: SpeechEngine(), defaults: defaults) { text, _ in
            if text == "Aguardar" {
                started = true
                try await Task.sleep(for: .seconds(10))
            }
            return AudioBriefGenerator.shared.makeFallbackBriefing(from: text)
        }
        func cancelInFlight() async throws {
            started = false
            voice.generate(text: "Aguardar", turnID: nil, session: session)
            let task = try #require(voice.generation)
            while !started && voice.generation != nil { await Task.yield() }
            voice.cancelGeneration()
            await task.value
            #expect(started && task.isCancelled && voice.generation == nil)
        }
        try await cancelInFlight()
        #expect(voice.state == .idle)
        voice.generate(text: session.ingested.text, turnID: nil, session: session)
        await voice.generation?.value
        let asset = try #require(voice.asset)
        try await cancelInFlight()
        #expect(voice.state == .ready(asset))
    }

    @Test func pinnedSessionSurvivesSweepUntilStopped() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let chat = ChatCoordinator()
        let card = ExplainSelectionCardController(chat: chat)
        let session = makeSession()
        let voice = makeVoice(engine: SpeechEngine(), defaults: defaults)
        session.summaryVoice = voice
        voice.keepAudioOnDismiss = true
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        card.triggerVoiceSummary()
        card.dismiss()
        #expect(chat.live[session.sessionID] === session)
        await voice.generation?.value
        voice.togglePlayback()
        chat.windowClosed()
        #expect(chat.session(id: session.sessionID)?.summaryVoice === voice)
        voice.togglePlayback()
        chat.windowClosed()
        #expect(chat.live[session.sessionID] === session)
        voice.stopPlayback()
        chat.windowClosed()
        #expect(!voice.isVoiceActive && chat.live[session.sessionID] == nil)
    }

    @Test func quickActionsKeepDraftAndShowShortLabels() {
        let card = ExplainSelectionCardController(chat: ChatCoordinator())
        for prompt in [ExplainCardPrompt.shorten, .translate] {
            let session = ChatCoordinator.blank(isEphemeral: true)
            session.turns = makeSession().turns
            card.model.session = session
            card.model.draft = "Ainda estou escrevendo"
            card.submitFollowUp(prompt)
            #expect(card.model.draft == "Ainda estou escrevendo")
            #expect(session.turns.last?.displayPrompt == (prompt == .shorten ? "Encurtar" : "Traduzir"))
            #expect(session.turns.last?.prompt == prompt.instruction)
            session.cancel()
        }
    }

    @Test func preparedVoiceAndChatHandoff() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = SpeechEngine()
        let voice = makeVoice(engine: engine, defaults: defaults)
        let session = makeSession()
        session.summaryVoice = voice
        let chat = ChatCoordinator()
        let panel = ExplainSelectionCardController(chat: chat, engine: engine)
        panel.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        #expect(voice.state == .idle)
        panel.model.prepareVoice()
        guard case .generating = voice.state else { Issue.record("Missing generation"); return }
        await voice.generation?.value
        let asset = try #require(voice.asset)
        #expect(voice.state == .ready(asset))
        #expect(asset.record.originalText == panel.model.latestAnswerText)
        #expect(engine.state == .idle)
        voice.togglePlayback()
        #expect(voice.state == .playing(asset, progress: 0, elapsedSeconds: 0))
        voice.togglePlayback()
        #expect(voice.state == .paused(asset, progress: 0, elapsedSeconds: 0))
        voice.togglePlayback()
        panel.openInMainChat()
        #expect(chat.main.session === session)
        #expect(session.summaryVoice === voice)
        #expect(session.audioFilePath == "/test/brief.mp3")
        #expect(session.audioSummaryScript == asset.record.script)
        #expect(session.audioSummaryDurationSeconds == 28)
        #expect(engine.activeOwnerID == voice.ownerID)
        #expect(voice.state == .playing(asset, progress: 0, elapsedSeconds: 0))
        #expect(engine.neuralAttemptCount == 0)
        voice.dismiss()
        #expect(voice.state == .idle)
        #expect(engine.state == .idle)
    }

    @Test func retryFollowUpAndDismissal() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = SpeechEngine()
        let panel = ExplainSelectionCardController(chat: ChatCoordinator(), engine: engine)
        let session = makeSession(answer: "")
        var attempts = 0
        let voice = makeVoice(engine: engine, defaults: defaults) { text, _ in
            attempts += 1
            if attempts == 1 { throw AudioBriefGeneratorError.emptyResponse }
            return AudioBriefGenerator.shared.makeFallbackBriefing(from: text)
        }
        session.summaryVoice = voice
        panel.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        panel.model.prepareVoice()
        await voice.generation?.value
        guard case .error = voice.state else { Issue.record("Missing retry"); return }
        panel.model.prepareVoice()
        await voice.generation?.value
        #expect(voice.asset?.record.originalText == session.ingested.text)
        session.turns.append(.init(prompt: "Encurtar", markdown: "Nova resposta", isRunning: false, tier: .quickSummary))
        #expect(panel.model.hasNewAnswer)
        panel.model.prepareVoice()
        await voice.generation?.value
        #expect(voice.asset?.record.originalText == "Nova resposta")
        #expect(!panel.model.hasNewAnswer)
        voice.togglePlayback()
        voice.keepAudioOnDismiss = true
        panel.dismiss()
        #expect(engine.activeOwnerID == voice.ownerID)
        panel.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        voice.keepAudioOnDismiss = false
        panel.dismiss()
        #expect(engine.state == .idle)
        #expect(voice.state == .idle)
        panel.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        panel.model.prepareVoice()
        let pending = try #require(voice.generation)
        panel.dismiss()
        await pending.value
        #expect(pending.isCancelled)
        #expect(voice.state == .idle)
        engine.playPreparedAudio(data: Data([1]), text: "Outro áudio", language: "pt-BR",
                                 config: AudioBriefConfigStore(defaults: defaults), ownerID: "other")
        voice.dismiss()
        #expect(engine.activeOwnerID == "other")
        engine.stop()
    }

    @Test func pinnedNativeBriefFinishesAfterDismissal() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = SpeechEngine()
        let config = AudioBriefConfigStore(defaults: defaults)
        config.voiceProvider = .macOSNative
        let voice = ExplainCardVoiceController(engine: engine, config: config, generateBrief: { text, _ in
            AudioBriefGenerator.shared.makeFallbackBriefing(from: text)
        }, synthesizeAudio: { _, _, _ in
            Issue.record("Native voice requested neural synthesis")
            throw NeuralVoiceError.emptyAudio
        })
        let session = makeSession()
        voice.keepAudioOnDismiss = true
        voice.generate(text: session.ingested.text, turnID: nil, session: session)
        voice.dismiss()
        await voice.generation?.value
        let asset = try #require(voice.asset)
        #expect(asset.audioData == nil && session.audioFilePath == nil)
        #expect(session.audioSummaryScript == asset.record.script)
        #expect(!voice.canSeek)
        #expect(engine.macVoiceUseCount == 0)
        voice.togglePlayback()
        #expect(engine.macVoiceUseCount == 1)
        #expect(engine.activeOwnerID == voice.ownerID)
        engine.stop()
    }

    // MARK: The player (`⌥⇧L`)

    @Test("A click on another monitor, or a card in use, never closes the card")
    func outsideClicks() async throws {
        #expect(ExplainCardOutsideClick(isOnCardDisplay: true).closes)
        #expect(!ExplainCardOutsideClick(isOnCardDisplay: false).closes)
        #expect(!ExplainCardOutsideClick(isOnCardDisplay: true, isPlayer: true).closes)
        #expect(!ExplainCardOutsideClick(isOnCardDisplay: true, wasPlaced: true).closes)
        #expect(!ExplainCardOutsideClick(isOnCardDisplay: true, hasAudio: true).closes)
        #expect(!ExplainCardOutsideClick(isOnCardDisplay: true, isTalking: true).closes)

        let card = ExplainSelectionCardController(chat: ChatCoordinator()), session = makeSession()
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        #expect(card.model.closes(clickOnCardDisplay: true) && !card.model.closes(clickOnCardDisplay: false))
        card.model.draft = "E o prazo?"
        #expect(!card.model.closes(clickOnCardDisplay: true))
        card.model.draft = ""
        card.model.wasPlaced = true
        #expect(!card.model.closes(clickOnCardDisplay: true))
        card.dismiss()
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        #expect(card.model.closes(clickOnCardDisplay: true), "Each new card starts as a quick look")
        card.dismiss()
    }

    @Test("The player closes by itself only after the audio, and waits for the person")
    func autoClose() {
        func run(_ close: inout ExplainCardAutoClose, seconds: Double, delay: Int = 5, ended: Bool = true, held: Bool = false) -> Bool {
            for _ in 0..<Int(seconds * 4) where close.step(0.25, delay: delay, hasEnded: ended, isHeld: held) { return true }
            return false
        }
        var close = ExplainCardAutoClose()
        #expect(!run(&close, seconds: 60, ended: false) && close.remaining == nil)
        #expect(!run(&close, seconds: 4) && close.remaining == 1)
        #expect(!run(&close, seconds: 60, held: true) && close.remaining == nil, "The pointer over the card holds it")
        #expect(!run(&close, seconds: 4.5) && close.remaining == 0.5, "It counts from the start again")
        #expect(run(&close, seconds: 0.5))
        var never = ExplainCardAutoClose()
        #expect(!run(&never, seconds: 600, delay: 0) && never.remaining == nil)
        var stopped = ExplainCardAutoClose()
        _ = run(&stopped, seconds: 2)
        stopped.stop()
        #expect(!run(&stopped, seconds: 600) && stopped.remaining == nil)
    }

    @Test("⌥⇧L plays at once, saves the text, and the conversation opens in the same card")
    func player() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let engine = SpeechEngine(), chat = ChatCoordinator()
        let card = ExplainSelectionCardController(chat: chat, engine: engine)
        let text = "Trecho para ouvir \(UUID())"
        let session = PrismCardSession(ingested: IngestedText(text: text, sourceAppName: "Notas", method: "Accessibility"))
        let voice = makeVoice(engine: engine, defaults: defaults)
        session.summaryVoice = voice
        card.listen(to: session, sourceBadge: "Notas", near: .zero)
        #expect(card.model.isPlayer && !card.model.isTalking && session.turns.isEmpty && voice.canReadNow)
        await voice.generation?.value
        let asset = try #require(voice.asset)
        #expect(voice.state == .playing(asset, progress: 0, elapsedSeconds: 0) && !voice.hasEnded)
        #expect(asset.record.originalText == text && card.isListening(to: text) && !card.isListening(to: "Outro"))
        #expect(PrismSessionStore.shared.index.contains { $0.id == session.sessionID }, "What was heard stays in the history")
        #expect(!card.model.closes(clickOnCardDisplay: true))

        // The same key pauses. The engine ends the audio. Then it can close.
        card.triggerVoiceSummary()
        #expect(voice.state == .paused(asset, progress: 0, elapsedSeconds: 0) && !voice.hasEnded)
        voice.stopPlayback()
        #expect(voice.hasEnded)

        voice.showsScript = true
        card.model.scriptChanged(isOpen: true)
        #expect(card.model.autoClose.isStopped)
        card.model.talk(true)
        #expect(card.model.isTalking && !voice.showsScript, "The script and the conversation use the same place")
        session.turns = [.init(prompt: "Qual é o prazo?", markdown: "Sexta-feira.", isRunning: false, tier: .quickSummary)]
        #expect(card.model.hasNewAnswer)
        card.model.prepareVoice()
        await voice.generation?.value
        #expect(voice.asset?.record.originalText == "Sexta-feira." && voice.ownsPlayback, "The answer can be heard too")
        session.turns.append(.init(prompt: "E depois?", markdown: "Na", isRunning: true, tier: .quickSummary))
        #expect(!card.model.hasNewAnswer, "Nothing new to hear while the answer is written")
        session.turns.removeLast()

        // `⌥⇧E` on the same text goes on in the full card, with the audio.
        card.present(session: session, sourceBadge: "Notas", near: .zero, selectionRect: nil)
        #expect(!card.model.isPlayer && voice.ownsPlayback && voice.showsStrip)
        card.dismiss()
        #expect(engine.state == .idle && voice.state == .idle)
    }

    @Test("Without the local AI, the player reads the text and says why it is not a summary")
    func voiceNotice() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var works = false
        let voice = makeVoice(engine: SpeechEngine(), defaults: defaults) { text, config in
            var result = AudioBriefGenerator.shared.makeFallbackBriefing(from: text)
            if !works { result = ExplainCardVoiceController.excerpt(text, config, because: "A IA local não respondeu.") }
            return result
        }
        voice.generate(text: "Texto em português para ouvir com calma.", turnID: nil, session: makeSession())
        await voice.generation?.value
        #expect(voice.asset != nil && voice.notice == "A IA local não respondeu. Este é o começo do texto original.")
        works = true
        voice.generate(text: "Outro texto em português para ouvir.", turnID: nil, session: makeSession())
        await voice.generation?.value
        #expect(voice.asset != nil && voice.notice == nil)
    }

    @Test("Speed, voice, language and direct reading change the same audio")
    func playerOptions() async throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var summaries = 0, isSlow = false
        let voice = makeVoice(engine: SpeechEngine(), defaults: defaults) { text, config in
            summaries += 1
            if isSlow { try await Task.sleep(for: .seconds(10)) }
            return .init(script: "Resumo \(summaries)", languageCode: config.languageMode.resolveLanguageCode(for: text), estimatedSeconds: 9,
                         modelID: "local", latencyMs: 1, usedFallback: false)
        }
        let session = makeSession()
        voice.generate(text: "Texto em português para ouvir com calma.", turnID: nil, session: session, autoplay: true)
        await voice.generation?.value
        #expect(voice.script == "Resumo 1" && voice.ownsPlayback && summaries == 1)
        let speed = voice.config.speedPreset
        voice.cycleSpeed()
        #expect(voice.config.speedPreset == speed.next && voice.ownsPlayback && summaries == 1)
        voice.respeak()
        await voice.generation?.value
        #expect(voice.script == "Resumo 1" && voice.ownsPlayback && summaries == 1, "Another voice reads the same words")
        voice.select(.englishUS)
        await voice.generation?.value
        #expect(voice.script == "Resumo 2" && voice.languageCode == "en-US" && voice.ownsPlayback)
        isSlow = true
        voice.generate(text: "Primeira frase do texto. Segunda frase.", turnID: nil, session: session, autoplay: true)
        #expect(voice.canReadNow)
        voice.readNow()
        await voice.generation?.value
        #expect(voice.script?.hasPrefix("Primeira frase") == true && voice.asset?.record.usedFallback == true && voice.ownsPlayback)
        voice.dismiss()
    }

    @Test("The player is small, grows under itself and fits every monitor")
    func playerSizes() {
        for display in screens.map(\.visible) {
            for scale in [1.0, 1.44] {
                func size(_ script: String?, _ answer: String?, _ turns: Int = 0) -> CGSize {
                    ExplainCardSizingEngine.playerSize(script: script, answer: answer, turnCount: turns, effectiveScale: scale, visibleFrame: display)
                }
                let closed = size(nil, nil), script = size(String(repeating: "palavra ", count: 40), nil), talk = size(nil, ""), answered = size(nil, "Sexta.", 1)
                #expect(closed.height <= 150 * scale && closed.height < script.height && closed.height < talk.height && talk.height < answered.height)
                #expect(closed.width == script.width && closed.width == answered.width, "Only the height changes, so the player stays where it is")
                let frame = ExplainCardSizingEngine.fit(topLeft: CGPoint(x: display.minX + 60, y: display.maxY - 40), size: closed, visible: display,
                                                        minimum: ExplainCardSizingEngine.playerMinimum)
                #expect(frame.size == closed && display.contains(frame))
                #expect(display.contains(ExplainCardSizingEngine.fit(topLeft: CGPoint(x: frame.minX, y: frame.maxY), size: size(nil, String(repeating: "a", count: 9000), 9), visible: display)))
            }
        }
    }

    @Test("A text that was only heard is explained in the same conversation")
    func explainAfterListening() {
        let chat = ChatCoordinator()
        let ingested = IngestedText(text: "Texto ouvido \(UUID())", sourceAppName: "Notas", method: "Accessibility")
        let heard = PrismCardSession(ingested: ingested)
        heard.persistToStore()
        let explained = chat.conversation(about: ingested)
        explained.cancel()
        #expect(explained.sessionID == heard.sessionID)
        #expect(explained.turns.count == 1)
    }

    @Test func sizingAndStreaming() {
        let visible = screens[0].visible
        func size(_ count: Int, _ display: CGRect, turns: Int = 1, voice: Bool = false) -> CGSize {
            ExplainCardSizingEngine.size(sourceText: "", answerMarkdown: String(repeating: "a", count: count),
                turnCount: turns, hasVoiceStrip: voice, isSourceExpanded: false, hasQuickActions: true,
                effectiveScale: 1, visibleFrame: display)
        }
        let collapsed = ExplainCardSizingEngine.size(sourceText: String(repeating: "x", count: 3000),
            answerMarkdown: String(repeating: "a", count: 200), turnCount: 1, hasVoiceStrip: false,
            isSourceExpanded: false, hasQuickActions: true, effectiveScale: 1, visibleFrame: visible)
        #expect(collapsed == CGSize(width: 444, height: 316))
        let short = size(140, visible), medium = size(510, visible)
        #expect((400...455).contains(short.width) && (260...330).contains(short.height))
        #expect((500...580).contains(medium.width) && (380...520).contains(medium.height))
        #expect(size(140, visible, voice: true).height > short.height)
        #expect(size(140, visible, turns: 2).width > medium.width)
        for display in screens.map(\.visible) + [CGRect(x: 0, y: 0, width: 1280, height: 720)] {
            let huge = size(12000, display)
            #expect(huge.width == min(700, floor(display.width * 0.62)))
            #expect(huge.height == floor(display.height * 0.74))
        }
        let frame = CGRect(origin: CGPoint(x: 120, y: 430), size: short)
        let grown = ExplainCardSizingEngine.growth(from: frame, toward: medium, visible: visible, hasUserResized: false)
        #expect(grown.size == medium && grown.maxY == frame.maxY && grown.minX == frame.minX)
        #expect(ExplainCardSizingEngine.growth(from: grown, toward: short, visible: visible, hasUserResized: false) == grown)
        #expect(ExplainCardSizingEngine.growth(from: frame, toward: medium, visible: visible, hasUserResized: true) == frame)
        #expect(ExplainCardSizingEngine.growth(from: frame, toward: size(210, visible), visible: visible, hasUserResized: false) == frame)
    }

    @Test func resizeThresholdResetAndSelectionPriority() throws {
        let model = ExplainSelectionCardModel()
        let size = CGSize(width: 444, height: 316)
        model.resizeStart = size
        let clicked = model.finishResize(at: size)
        #expect(!clicked && !model.hasUserResized)
        model.resizeStart = size
        let changed = model.finishResize(at: CGSize(width: 446, height: 316))
        #expect(changed && model.hasUserResized)
        let selection = CGRect(x: 350, y: 700, width: 200, height: 30)
        let anchored = try #require(MiniBoxWindowPlacement.nearSelectionOrCursor(size: size, pointer: .zero,
            selectionRect: selection, screens: screens)).frame
        var saved = ExplainCardGeometryStore.Geometry(manualSize: size, fontZoomStep: 1,
            lastOriginOffset: CGPoint(x: 250, y: -60))
        let visible = screens[0].visible
        #expect(saved.initialFrame(anchored: anchored, visible: visible, selectionRect: nil).intersects(selection))
        #expect(saved.initialFrame(anchored: anchored, visible: visible, selectionRect: selection) == anchored)
        #expect(!anchored.intersects(selection))
        saved.resetSize()
        #expect(saved.manualSize == nil && saved.lastOriginOffset == nil && saved.fontZoomStep == 1)
    }

    @Test func geometryAndZoom() throws {
        let suite = "minibox.test.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ExplainCardGeometryStore(defaults: defaults)
        let key = store.key(.selection, display: screens[1].frame)
        let model = ExplainSelectionCardModel()
        model.setZoom(8)
        #expect(model.fontZoomStep == 4 && model.zoomFactor == 1.4)
        store.save(.init(manualSize: CGSize(width: 1800, height: 950), fontZoomStep: model.fontZoomStep,
                         lastOriginOffset: CGPoint(x: 120, y: -22)), key: key)
        let restored = store.load(key)
        #expect(restored.fontZoomStep == 4 && restored.lastOriginOffset == CGPoint(x: 120, y: -22))
        #expect(store.load(store.key(.clipboard, display: screens[1].frame)).manualSize == nil)
        #expect(store.load(store.key(.selection, display: screens[2].frame)).fontZoomStep == 0)
        let small = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let fit = ExplainCardSizingEngine.fit(topLeft: .zero, size: try #require(restored.manualSize), visible: small)
        #expect(small.insetBy(dx: 14, dy: 14).contains(fit))
        model.setZoom(-9)
        #expect(model.fontZoomStep == -2 && model.zoomFactor == 0.8)
        model.setZoom(0)
        #expect(model.zoomFactor == 1)
    }

    @Test func adaptiveContrast() {
        for scheme in [ColorScheme.light, .dark] {
            let palette = MiniBoxTheme.ExplainCardPalette(scheme)
            let backdrop = MiniBoxAppearanceMath.blend(palette.surface, over: scheme == .light ? .gray(0) : .gray(1), opacity: 0.92)
            for ink in [palette.primary, palette.secondary, palette.accent] {
                #expect(MiniBoxTheme.wcagContrastRatio(ink, backdrop) >= 4.5)
            }
        }
    }

    @Test func largeCardGrowsInPlaceAndStays() {
        let model = ExplainSelectionCardModel()
        model.session = makeSession()
        model.open(asPlayer: false)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let normal = model.idealSize(scale: 1, visible: visible)
        #expect(model.closes(clickOnCardDisplay: true))
        model.enlarge(true)
        let large = model.idealSize(scale: 1, visible: visible)
        #expect(large.width > normal.width && large.height > normal.height)
        #expect(!model.closes(clickOnCardDisplay: true))
        // Large letters on a small screen: the card never leaves it.
        let tight = CGRect(x: 0, y: 0, width: 800, height: 600)
        let fitted = model.idealSize(scale: 1.44, visible: tight)
        #expect(fitted.width <= tight.width && fitted.height <= tight.height)
        model.enlarge(false)
        #expect(model.idealSize(scale: 1, visible: visible) == normal)
        model.enlarge(true)
        model.open(asPlayer: false)
        #expect(!model.isLarge)
    }

    #if DEBUG
    @Test func renderExplainPreviews() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["MINIBOX_RENDER_PREVIEWS"] == "1" else { return }
        let directory = URL(fileURLWithPath: env["MINIBOX_PREVIEW_DIR"] ?? FileManager.default.temporaryDirectory.path, isDirectory: true)
        let suite = "minibox.preview.explain.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let short = "O cache guarda dados usados com frequência. Na próxima consulta, o app pode reutilizá-los sem esperar outra resposta do servidor."
        let long = """
        ## Por que a primeira consulta demora mais?

        \(short)

        Na primeira visita, o navegador precisa baixar os arquivos da página. Na segunda, parte deles já está disponível no computador.

        **Quais dados vale a pena guardar?**

        - Arquivos estáticos, como ícones, fontes e imagens.
        - Resultados de consultas que mudam pouco durante o dia.
        - Preferências de leitura que você usa em todas as telas.

        **Quando atualizar o cache?**

        Se um dado muda com frequência, use um prazo de validade curto ou descarte a cópia assim que chegar uma atualização.

        Por exemplo, a foto de um produto pode ficar disponível por dias. Já a quantidade em estoque precisa acompanhar cada compra, para evitar vender algo que acabou.

        ## Como medir o resultado?

        Compare o tempo de carregamento na primeira abertura e na visita seguinte. Observe também se a página exibe as mudanças assim que os dados de origem são atualizados.
        """
        let rich = """
        ## Cache de consultas

        Guarde o resultado por **cinco minutos** antes de consultar o servidor de novo.

        ```swift
        let validade = 5 * 60
        ```

        | Consulta | Tempo |
        | --- | --- |
        | Primeira | 420 ms |
        | Com cache | 12 ms |
        """
        for (name, scale) in [("player_generating", 1.0), ("player", 1), ("player_light", 1), ("player", 1.44), ("player_closing", 1), ("player_script", 1),
                              ("player_talk", 1), ("player_answer", 1), ("player_answer_light", 1), ("player_answer", 1.44), ("voice_options", 1), ("voice_script", 1), ("short", 1.0), ("long", 1), ("long", 1.44), ("voice_generating", 1),
                              ("voice_generating", 1.44), ("voice_ready", 1), ("voice_ready", 1.44), ("light", 1), ("light_rich", 1), ("large", 1), ("large", 1.44)] {
            let model = ExplainSelectionCardModel()
            let isLight = name.contains("light")
            let session = makeSession(answer: name == "long" ? long : name == "light_rich" ? rich : short)
            if name.hasPrefix("player") { session.turns = name.contains("answer") ? [.init(prompt: "Quando o cache é atualizado?", markdown: short, isRunning: false, tier: .quickSummary)] : [] }
            model.session = session
            model.sourceBadge = "Notas"
            model.canInsertAtCursor = true
            let voice = makeVoice(engine: SpeechEngine(), defaults: defaults)
            session.summaryVoice = voice
            model.open(asPlayer: name.hasPrefix("player"))
            if name.hasPrefix("voice") || name == "light" || name.hasPrefix("player") {
                model.prepareVoice()
                if !name.hasSuffix("generating") { await voice.generation?.value }
            }
            voice.showsOptions = name == "voice_options"
            voice.showsScript = name.hasSuffix("script")
            if name.contains("talk") || name.contains("answer") { model.talk(true) }
            if name == "player_closing" { voice.stopPlayback(); _ = model.autoClose.step(3, delay: 10, hasEnded: true, isHeld: false) }
            if name == "large" { model.enlarge(true) }
            let size = model.idealSize(scale: scale, visible: screens[0].visible)
            let view = ExplainSelectionCardView(model: model, onSubmitFollowUp: {}, onStop: {}, onOpenInChat: {}, onDismiss: {})
                .frame(width: size.width, height: size.height)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))
                .environment(\.miniboxShellNativeBlur, false)
                .environment(\.miniboxAppearanceLevel, 1)
                .environment(\.colorScheme, isLight ? .light : .dark)
            // ImageRenderer cannot paint AppKit's field, drag handle and scroll view.
            // Lay out the real host offscreen, without ordering a window or taking focus.
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            let bounds = NSRect(origin: .zero, size: size)
            let window = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
            window.contentView = host
            host.frame = bounds
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: bounds))
            host.cacheDisplay(in: bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let file = "explain_card_\(name)_\(scale == 1 ? "1x" : "144x").png"
            try png.write(to: directory.appendingPathComponent(file), options: .atomic)
            voice.dismiss()
        }
    }
    #endif
}
