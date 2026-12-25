import CoreGraphics
import Foundation
import MiniBoxCore
@testable import MiniBoxRefine
import Testing

@Suite("Veto Refinar (MiniBoxRefine) — Templates, Engine, Persistence & Text Bridge")
struct RefineToolTests {

    @Test("Six built-in templates cover fixed 1..6 slots and store persists custom templates + capped history under minibox.refine.*")
    @MainActor
    func storePersistenceAndSearch() throws {
        #expect(RefineStore.templatesKey.hasPrefix("minibox.refine."))
        #expect(RefineStore.historyKey.hasPrefix("minibox.refine."))
        #expect(RefineStore.defaultEngineKey.hasPrefix("minibox.refine."))

        let suite = "com.tiago.minibox.test.refine.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RefineStore(defaults: defaults)
        #expect(store.builtInTemplates.count == 6)
        #expect(store.builtInTemplates.compactMap(\.hotkeySlot) == [1, 2, 3, 4, 5, 6])
        #expect(store.template(forSlot: 2)?.name.contains("Game Design") == true)
        #expect(store.template(forSlot: 4)?.name.contains("God-Mode") == true)

        // Add custom template ("Para o time")
        let custom = RefineTemplate(
            id: "custom-time",
            name: "Para o time",
            tagline: "Mensagem direta com decisão no topo",
            symbolName: "person.fill",
            category: .custom,
            systemPrompt: "Reescreva como mensagem curta e direta para o time destacando a decisão primeiro.",
            enginePreference: .fastLocal,
            defaultDelivery: .replaceOrCopy
        )
        store.saveTemplate(custom)
        #expect(store.customTemplates.count == 1)
        #expect(store.matchingTemplates(query: "para o time").map(\.id) == ["custom-time"])
        #expect(store.matchingTemplates(query: "game").map(\.id) == ["builtin-game-design-prompt"])

        // The history has a limit, with the newest first.
        let many = RefineStore.maxHistoryItems + 5
        for idx in 1...many {
            store.recordHistory(RefineHistoryItem(
                templateName: "Item \(idx)",
                templateSymbol: "sparkles",
                sourceAppName: "Slack",
                originalText: "orig \(idx)",
                refinedText: "ref \(idx)",
                engineLabel: "Outro Mac · Q8_0",
                elapsedMs: 1200
            ))
        }
        #expect(store.history.count == RefineStore.maxHistoryItems)
        #expect(store.history.first?.templateName == "Item \(many)")

        // Reload from same defaults suite
        let reloaded = RefineStore(defaults: defaults)
        #expect(reloaded.customTemplates.map(\.id) == ["custom-time"])
        #expect(reloaded.history.count == RefineStore.maxHistoryItems)

        // Deleting built-in is blocked; deleting custom succeeds
        reloaded.deleteTemplate(id: "builtin-clear-message")
        #expect(reloaded.builtInTemplates.count == 6)
        reloaded.deleteTemplate(id: "custom-time")
        #expect(reloaded.customTemplates.isEmpty)
    }

    @Test("RefineEngine follows the order of the AIs, builds output-only prompts, and sanitizes meta-chatter")
    func engineRoutingPromptsAndSanitization() {
        let m5 = MiniBoxAIProfile(
            backend: .openAICompatible,
            model: "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q8_0",
            effort: .xhigh,
            endpointURL: "http://100.64.0.8:8001/v1"
        )

        let other = MiniBoxAIReader(id: "far", name: "Escritório", profile: m5), here = MiniBoxAIReader(id: "here", name: "Este Mac", profile: MiniBoxAIProfile(backend: .splashLocal))
        let online = MiniBoxAIReader(id: "online", name: "Online", profile: MiniBoxAIProfile(backend: .openAICompatible, endpointURL: "https://exemplo.test/v1"))
        #expect(RefineEngine.readers(.deepM5, order: [other, online, here]).map(\.id) == ["far", "online", "here"], "the order of the person")
        #expect(RefineEngine.label(other) == "Escritório · Q8_0")
        #expect(RefineEngine.readers(.fastLocal, order: [other, online, here]).map(\.id) == ["here", "far"], "this Mac first, and nothing on the internet")
        #expect(RefineEngine.readers(.fastLocal, order: [online]).map(\.profile.backend) == [.splashLocal])

        // Prompt building (template, ad-hoc, and 1-line follow-up)
        let built = RefineEngine.buildPrompts(
            input: "oi gente vamo fechar amanha",
            template: RefineTemplate.builtIns[0]
        )
        #expect(built.system.contains("APENAS o texto ou prompt final"))
        #expect(built.user == "oi gente vamo fechar amanha")

        let followUp = RefineEngine.buildPrompts(
            input: "ideia bruta",
            template: RefineTemplate.builtIns[1],
            previousOutput: "versao 1",
            followUpAdjustment: "corta pela metade"
        )
        #expect(followUp.user.contains("versao 1"))
        #expect(followUp.user.contains("corta pela metade"))

        // Output sanitizer strips accidental preambles and outer markdown fences
        let noisy = "Claro! Aqui está o prompt refinado:\n\n```markdown\n## Core Loop\n- Jump and dash\n```"
        #expect(RefineEngine.sanitizeOutput(noisy) == "## Core Loop\n- Jump and dash")
    }

    @Test("MiniBoxTextBridge paste-back policy only enables auto-paste for editable external selections")
    func textBridgePasteBackSafety() {
        #expect(MiniBoxTextBridge.shouldAllowPasteBack(source: .selection, sourceAppPID: 4242, currentPID: 1000, focusedElementIsEditable: true) == true)
        #expect(MiniBoxTextBridge.shouldAllowPasteBack(source: .selection, sourceAppPID: 4242, currentPID: 1000, focusedElementIsEditable: false) == false)
        #expect(MiniBoxTextBridge.shouldAllowPasteBack(source: .selection, sourceAppPID: 1000, currentPID: 1000, focusedElementIsEditable: true) == false)
        #expect(MiniBoxTextBridge.shouldAllowPasteBack(source: .clipboard, sourceAppPID: 4242, currentPID: 1000, focusedElementIsEditable: true) == false)
        #expect(MiniBoxTextBridge.shouldAllowPasteBack(source: .empty, sourceAppPID: 4242, currentPID: 1000, focusedElementIsEditable: true) == false)

        let sel = MiniBoxCapturedSelection(text: "uma duas tres", source: .selection, sourceAppName: "Slack", sourceAppPID: 4242, canPasteBack: true)
        #expect(sel.wordCount == 3)
        #expect(sel.sourceSummary == "Da seleção · Slack")
    }

    @Test("Refinar positions relative to the mouse cursor across center, corners, edges, and reopens without referencing other windows")
    func cursorRelativePlacementAndClamping() throws {
        let mainFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let mainVisible = CGRect(x: 0, y: 40, width: 1440, height: 835)
        let screens = [(frame: mainFrame, visible: mainVisible)]

        // Center point places header cleanly under the pointer
        let centerPtr = CGPoint(x: 720, y: 520)
        let centerRes = try #require(RefinePanelController.cursorRelativeFrame(pointer: centerPtr, screens: screens))
        #expect(centerRes.screenIndex == 0)
        #expect(abs(centerRes.frame.midX - centerPtr.x) <= 1.0)
        #expect(abs(centerRes.frame.maxY - (centerPtr.y + RefinePanelController.cursorTopOffset)) <= 1.0)
        #expect(MiniBoxWindowPlacement.isWhole(centerRes.frame, on: [mainVisible]))

        // Reopen at a completely different spot on the same display tracks the new cursor strictly
        let leftPtr = CGPoint(x: 340, y: 660)
        let leftRes = try #require(RefinePanelController.cursorRelativeFrame(pointer: leftPtr, screens: screens))
        #expect(abs(leftRes.frame.midX - leftPtr.x) <= 1.0)
        #expect(leftRes.frame.midX != centerRes.frame.midX)

        // All corners & edges stay relative to the cursor while clamping safely inside visible area
        let edgePoints: [CGPoint] = [
            CGPoint(x: 5, y: 895),      // top-left corner
            CGPoint(x: 1435, y: 895),   // top-right corner
            CGPoint(x: 5, y: 5),        // bottom-left corner
            CGPoint(x: 1435, y: 5),     // bottom-right corner
            CGPoint(x: 720, y: 874),    // top edge under menubar
            CGPoint(x: 720, y: 42),     // bottom edge near dock
        ]
        for ptr in edgePoints {
            let edgeRes = try #require(RefinePanelController.cursorRelativeFrame(pointer: ptr, screens: screens))
            #expect(MiniBoxWindowPlacement.isWhole(edgeRes.frame, on: [mainVisible]), "Point \(ptr) clipped offscreen: \(edgeRes.frame)")
            let expectedHorizontalSide = ptr.x < mainVisible.midX ? edgeRes.frame.minX < mainVisible.midX : edgeRes.frame.maxX > mainVisible.midX
            #expect(expectedHorizontalSide)
        }
    }

    @Test("Refinar follows cursor onto negative-origin or secondary monitors regardless of where Radar or MiniBox live")
    func cursorRelativePlacementMultiMonitor() throws {
        let primary = (frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
                       visible: CGRect(x: 0, y: 40, width: 1728, height: 1052))
        let secondaryLeft = (frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                             visible: CGRect(x: -1920, y: 0, width: 1920, height: 1055))
        let screens = [primary, secondaryLeft]

        // Pointer on secondary display (-1920..0) opens strictly on that display around that pointer
        let secPointer = CGPoint(x: -1020, y: 640)
        let secRes = try #require(RefinePanelController.cursorRelativeFrame(pointer: secPointer, screens: screens))
        #expect(secRes.screenIndex == 1)
        #expect(abs(secRes.frame.midX - secPointer.x) <= 1.0)
        #expect(MiniBoxWindowPlacement.isWhole(secRes.frame, on: [secondaryLeft.visible]))

        // Moving pointer back to primary display shifts placement cleanly to primary
        let primPointer = CGPoint(x: 1200, y: 700)
        let primRes = try #require(RefinePanelController.cursorRelativeFrame(pointer: primPointer, screens: screens))
        #expect(primRes.screenIndex == 0)
        #expect(abs(primRes.frame.midX - primPointer.x) <= 1.0)
        #expect(MiniBoxWindowPlacement.isWhole(primRes.frame, on: [primary.visible]))
    }

    @Test("RefinePanelController uses non-activating Space-pinned presentation, stays open across app clicks, and never activates NSApp or switches desktops")
    func nonActivatingCurrentSpaceContract() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/MiniBoxRefine/RefinePanelController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        #expect(source.contains(".nonactivatingPanel"))
        #expect(!source.contains(".canJoinAllSpaces"))
        #expect(!source.contains("outsideClickMonitor"))
        #expect(source.contains(".moveToActiveSpace"))
        #expect(source.contains(".fullScreenAuxiliary"))
        #expect(source.contains(".ignoresCycle"))
        #expect(source.contains("orderOut"))
        #expect(!source.contains("NSApp.activate"))
        #expect(!source.contains("NSApp?.activate"))
        #expect(!source.contains("showHere("))
    }
}
