import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// Every way to the Chat from other parts: an image of the SnapShot, a card of the Radar, the search, an agent. Each one becomes
/// a message. The app that has the Chat opens it here; MiniBox sends it to the Veto.
@MainActor
public enum ChatDoor {
    public typealias Open = @MainActor @Sendable (MiniBoxAppMessage) -> Void

    public static func register(open: @escaping Open) {
        registerHandoffs(open)
        registerTools(open)
        registerSearch(open)
        registerLatest(open)
    }

    // MARK: - From the other parts

    private static func registerHandoffs(_ open: @escaping Open) {
        let bus = MiniBoxHandoff.shared
        bus.onImageForAnalysis = { open(message($0)) }
        bus.onOpenQuickChatWithContext = { prompt, title, folder in
            open(MiniBoxAppMessage(.ask, prompt).with {
                $0.title = title?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                $0.folder = folder
            })
        }
        bus.registerEntityAction(MiniBoxEntityAction(id: "prism.open", targetAppID: "prism", title: L("Perguntar ao Chat"), symbolName: "diamond.fill",
                                                     acceptedKinds: [.text, .link]) { entity in
            let text = entity.combinedText
            if !text.isEmpty { open(MiniBoxAppMessage(.read, text).with { $0.source = entity.sourceName }) }
        })
        bus.registerEntityAction(MiniBoxEntityAction(id: "prism.vision", targetAppID: "prism", title: L("Perguntar ao Chat sobre a imagem"), symbolName: "sparkles",
                                                     acceptedKinds: [.image]) { entity in
            guard let png = entity.pngData, !png.isEmpty else { return }
            open(message(ImageHandoffPayload(pngData: png, pixelWidth: entity.pixelWidth ?? 0, pixelHeight: entity.pixelHeight ?? 0, sourceName: entity.sourceName)))
        })
        bus.registerEntityAction(MiniBoxEntityAction(id: "prism.audiobrief", targetAppID: "prism", title: L("Ouvir o resumo"), symbolName: "waveform",
                                                     acceptedKinds: [.text, .link]) { entity in
            let text = entity.combinedText
            if !text.isEmpty { open(MiniBoxAppMessage(.listen, text).with { $0.source = entity.sourceName }) }
        })
    }

    static func message(_ image: ImageHandoffPayload) -> MiniBoxAppMessage {
        MiniBoxAppMessage(.picture, image.ocrText ?? "").with {
            $0.picture = image.pngData
            $0.width = image.pixelWidth
            $0.height = image.pixelHeight
            $0.source = image.sourceName
            $0.instruction = image.initialInstruction
            $0.speaks = image.startVoiceListening
            $0.runs = true
        }
    }

    static func payload(_ message: MiniBoxAppMessage) -> ImageHandoffPayload? {
        message.picture.map {
            ImageHandoffPayload(pngData: $0, pixelWidth: message.width, pixelHeight: message.height, sourceName: message.source ?? "SnapShot",
                                initialInstruction: message.instruction, ocrText: message.text.isEmpty ? nil : message.text, startVoiceListening: message.speaks)
        }
    }

    // MARK: - From the agents

    private static func registerTools(_ open: @escaping Open) {
        func text(_ args: [String: Any], _ key: String) -> String? {
            let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        MiniBoxMCPRegistry.shared.register(MiniBoxMCPTool(
            name: "prism_open", ownerAppID: "prism",
            description: "Open the Chat on the user's screen with text or an AI report (optionally running an initial instruction like a diagram or De-Slop).",
            inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text or report to open in the Chat."},"source":{"type":"string","description":"Origin agent or app label (default: AI Agent)."},"instruction":{"type":"string","description":"Optional instruction to run immediately on the text."}},"required":["text"]}"#
        ) { json in
            let args = MiniBoxMCPRegistry.decodeArguments(json)
            guard let words = text(args, "text") else { return ("Error: 'text' is required.", true) }
            if NSApp != nil {
                open(MiniBoxAppMessage(.read, words).with { $0.source = text(args, "source") ?? "AI Agent"; $0.instruction = text(args, "instruction") })
            }
            return ("Opened in the Chat (\(words.count) chars).", false)
        })
        MiniBoxMCPRegistry.shared.register(MiniBoxMCPTool(
            name: "prism_latest", ownerAppID: "prism",
            description: "List the user's recent Chat conversations (titles, IDs, source apps, and saved per-item memories) so agents can build on what the user was just reading.",
            inputSchemaJSON: #"{"type":"object","properties":{"limit":{"type":"integer","description":"Maximum sessions to return (default 5, max 20)."},"query":{"type":"string","description":"Optional search filter."}}}"#
        ) { json in
            let args = MiniBoxMCPRegistry.decodeArguments(json)
            let limit = min(20, max(1, (args["limit"] as? Int) ?? 5)), dates = ISO8601DateFormatter()
            let rows: [[String: Any]] = PrismMiniApp.shareable(PrismSessionStore.shared.filteredIndex(query: text(args, "query") ?? "")).prefix(limit).map {
                ["id": $0.id.uuidString, "title": $0.title, "source": $0.sourceAppName, "preview": $0.preview, "memory_summary": $0.memorySummary,
                 "turns": $0.turnCount, "pinned": $0.isPinned, "updated_at": dates.string(from: $0.updatedAt)]
            }
            let data = try? JSONSerialization.data(withJSONObject: ["count": rows.count, "sessions": rows] as [String: Any], options: [.prettyPrinted])
            return (data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"sessions\":[]}", false)
        })
        MiniBoxMCPRegistry.shared.register(MiniBoxMCPTool(
            name: "audiobrief_speak", ownerAppID: "prism",
            description: "Deliver a 30-second spoken neural Audio Brief directly on the user's Mac speakers (great for verbally summarizing a completed long-running agent task or report).",
            inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text or report to condense and speak aloud."},"source":{"type":"string","description":"Sender/agent name (default: AI Agent)."},"direct_read":{"type":"boolean","description":"If true, speaks the exact text verbatim without LLM condensation (default: false)."}},"required":["text"]}"#
        ) { json in
            let args = MiniBoxMCPRegistry.decodeArguments(json), direct = args["direct_read"] as? Bool ?? false
            guard let words = text(args, "text") else { return ("Error: 'text' is required.", true) }
            open(MiniBoxAppMessage(.listen, words).with { $0.source = text(args, "source") ?? "AI Agent"; $0.isDirect = direct })
            return ("Started Audio Brief (\(direct ? "direct read" : "condensed"), \(words.count) chars).", false)
        })
    }

    // MARK: - From the search

    private static let textResults = ChatTextResults(
        library: ChatSearchLibrary(folder: PrismSessionStore.shared.rootDirectory.appendingPathComponent("sessions", isDirectory: true)),
        entries: { PrismSessionStore.shared.index }, onMore: { MiniBoxCommandSearch.shared.foundMore() })

    private static func registerSearch(_ open: @escaping Open) {
        MiniBoxCommandSearch.shared.registerProvider(id: "prism") { query in
            projects(query, open) + conversations(query, open) + questions(query, open)
        }
    }

    private static func projects(_ query: String, _ open: @escaping Open) -> [MiniBoxSearchResult] {
        PrismWorkspaceStore.shared.savedProjects.compactMap { project in
            let path = project.path, short = PrismWorkspaceStore.shortDisplayPath(path)
            return MiniBoxCommandSearch.matchScore(query: query, title: project.name, subtitle: short,
                                                   extra: "projeto project pasta folder workspace pi full power \(path)").map { score in
                MiniBoxSearchResult(id: "prism.project.\(project.id.uuidString)", title: "Quick Chat · \(project.name)", subtitle: "\(short) · Pi Full Power",
                                    category: .prism, symbolName: "folder.fill", accent: MiniBoxTheme.signalGreen, badge: L("Projeto"), score: score + 8) {
                    open(MiniBoxAppMessage(.ask).with { $0.folder = path })
                }
            }
        }
    }

    private static func conversations(_ query: String, _ open: @escaping Open) -> [MiniBoxSearchResult] {
        let inText = textResults.groups(query)
        return PrismSessionStore.shared.index.compactMap { item in
            let summary = item.memorySummary.isEmpty ? item.preview : item.memorySummary
            let lines = inText[item.id]?.hits.map(\.excerpt) ?? []
            let inTitle = MiniBoxCommandSearch.matchScore(query: query, title: item.title, subtitle: summary,
                                                          extra: "\(item.sourceAppName) \(item.memorySummary) \(item.preview)")
            // The words are only inside the conversation: after the titles, and the row shows the line.
            guard let score = inTitle ?? (lines.isEmpty ? nil : 52) else { return nil }
            let id = item.id.uuidString, origin = "\(item.sourceAppName) · \(item.turnCount) \(item.turnCount == 1 ? L("pergunta") : L("perguntas"))"
            return MiniBoxSearchResult(
                id: "prism.session.\(id)", title: item.title,
                subtitle: inTitle == nil ? "“\(lines[0])”" : origin + (item.memorySummary.isEmpty ? "" : " · \(item.memorySummary)"), category: .prism,
                symbolName: item.hasImage ? "photo.fill" : (item.hasVisual ? "wand.and.stars" : "bubble.left.fill"), accent: PrismMiniApp.indigoSRGB.color,
                badge: item.isPinned ? L("Fixada") : nil, score: score + (item.isPinned ? 6 : 0), date: item.updatedAt,
                preview: { MiniBoxSearchPreview(lead: item.title, points: lines.isEmpty ? [summary].filter { !$0.isEmpty } : lines, origin: origin) }
            ) { open(MiniBoxAppMessage(.conversation).with { $0.item = id }) }
        }
    }

    private static func questions(_ query: String, _ open: @escaping Open) -> [MiniBoxSearchResult] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return [] }
        let short = words.count > 56 ? String(words.prefix(54)).trimmingCharacters(in: .whitespaces) + "…" : words, accent = PrismMiniApp.indigoSRGB.color
        return [
            // A question should not reopen an old conversation that contains the same words.
            MiniBoxSearchResult(id: "prism.quickchat.ask", title: L("Perguntar ao Chat: “\(short)”"), subtitle: L("Resposta rápida numa conversa nova"), category: .action,
                                symbolName: "bubble.left.and.text.bubble.right.fill", accent: accent, badge: L("Rápido"),
                                score: words.hasSuffix("?") ? 120 : (words.count < 3 ? 79 : 18)) {
                open(MiniBoxAppMessage(.ask, words).with { $0.runs = true })
            },
            // The same words in the Chat's own search, with every line that has them.
            MiniBoxSearchResult(id: "prism.search.all", title: L("Buscar “\(short)” nas conversas"), subtitle: L("Todas as conversas, com o trecho que achou"),
                                category: .prism, symbolName: "text.magnifyingglass", accent: accent, badge: "⌘F", score: 16) {
                open(MiniBoxAppMessage(.search, words))
            },
            MiniBoxSearchResult(id: "prism.quickchat.web", title: L("Buscar na web: “\(short)”"), subtitle: L("Resposta curta com os links"), category: .action,
                                symbolName: "globe.americas.fill", accent: MiniBoxTheme.PlaceAccent.chat.color, badge: "Web", score: 16) {
                open(MiniBoxAppMessage(.ask, words).with { $0.runs = true; $0.isWeb = true })
            },
        ]
    }

    /// The last conversation of the day, for the quiet list of the dot.
    private static func registerLatest(_ open: @escaping Open) {
        MiniBoxCalmRadar.shared.registerProvider(id: "prism") {
            guard let latest = PrismSessionStore.shared.sortedIndex.first, Date().timeIntervalSince(latest.updatedAt) <= 86_400 else { return [] }
            let id = latest.id.uuidString, minutes = max(0, Int(Date().timeIntervalSince(latest.updatedAt))) / 60
            return [MiniBoxRadarSignal(id: "prism.latest.\(id)", appID: "prism",
                                       label: L("Última conversa · ") + (minutes == 0 ? L("agora") : minutes < 60 ? L("há \(minutes)m") : L("há \(minutes / 60)h")),
                                       detail: latest.title, symbolName: "diamond.fill", accent: PrismMiniApp.indigoSRGB.color, urgency: .calm) {
                open(MiniBoxAppMessage(.conversation).with { $0.item = id })
            }]
        }
    }
}

extension PrismMiniApp {
    /// Does what a message for the Chat asks. The message can come from this app or from MiniBox.
    public func receive(_ message: MiniBoxAppMessage) {
        switch message.kind {
        case .ask where message.runs:
            openQuickChat(initialPrompt: message.text, mode: message.isWeb ? .web : .fast, displayPrompt: message.isWeb ? "🌐 Web · \(message.text)" : nil)
        case .ask where message.text.isEmpty:
            openQuickChat(workspacePath: message.folder)
        case .ask:
            let title = message.title.flatMap { $0.isEmpty ? nil : $0.count > 76 ? $0.prefix(74).trimmingCharacters(in: .whitespaces) + "…" : $0 }
            // Security (P1): only a folder that was named, or the person's own pinned project. The text of a card never runs a tool by itself.
            let folder = message.folder.flatMap { PrismWorkspaceStore.validateDirectory($0) == nil ? nil : $0 } ?? PrismWorkspaceStore.shared.savedProjects.first?.path
            openQuickChat(initialPrompt: message.text, displayPrompt: title.map { "⚡ \($0)" }, workspacePath: folder, sessionTitle: title,
                          preferPiFullPower: true, autoRun: false)
        case .read:
            presentCard(for: message.text, source: message.source ?? PresentationHost.name, instruction: message.instruction)
        case .picture:
            guard let image = ChatDoor.payload(message) else { return }
            // Without a question the picture waits in an open conversation.
            if message.runs { analyzeImage(image) } else { showImage(image) }
        case .listen:
            briefText(message.text, source: message.source ?? PresentationHost.name, directRead: message.isDirect)
        case .conversation:
            if let id = message.item.flatMap(UUID.init) { openSavedSession(id: id) }
        case .search:
            searchConversations(message.text)
        case .context:
            if let context = message.context { openContextInChat(context) }
        case .radar, .thing, .source: break
        }
    }
}
