import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct MiniBoxExtractedTaskDraft: Codable, Equatable, Sendable {
    public let title: String
    public let promisedTo: String?
    public let dueText: String?

    public init(title: String, promisedTo: String? = nil, dueText: String? = nil) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let person = promisedTo?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.promisedTo = (person?.isEmpty == false && person?.lowercased() != "null") ? person : nil
        let due = dueText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.dueText = (due?.isEmpty == false && due?.lowercased() != "null") ? due : nil
    }
}

/// Pure AI prompt builder, model planner, vision image compressor, and resilient JSON parser
/// for extracting actionable tasks & commitments across apps, voice dictation, and screenshots.
public enum MiniBoxTaskExtractor {
    public static func resolvePlan(
        hasImage: Bool,
        remoteCandidate: MiniBoxAIProfile? = MiniBoxPrivateEndpoint.preferredFlashProfile()
    ) -> (primary: MiniBoxAIProfile, fallback: MiniBoxAIProfile?) {
        let fastTier = MiniBoxSplashTier.fast
        let localProfile = MiniBoxAIProfile(
            backend: .splashLocal,
            model: fastTier.defaultModelID,
            effort: .off,
            endpointURL: fastTier.endpointURL,
            timeoutSeconds: 60
        )

        var remoteProfile: MiniBoxAIProfile?
        if var remote = remoteCandidate, MiniBoxPrivateEndpoint.isRemote(remote) {
            remote.effort = .off
            remote.timeoutSeconds = 90
            remoteProfile = remote
        }

        if hasImage, let remoteProfile {
            return (remoteProfile, localProfile)
        }
        return (localProfile, remoteProfile)
    }

    public static func buildPrompts(
        rawText: String?,
        sourceAppName: String,
        hasImage: Bool
    ) -> (system: String, user: String) {
        let system = """
        Você extrai tarefas, pedidos e combinados pessoais de mensagens, ditados por voz ou capturas de tela.
        Responda EXCLUSIVAMENTE com JSON válido no formato exato:
        {"tasks":[{"title":"Verbo no infinitivo + ação curta (máx 70 chars)","promisedTo":"Nome da pessoa ou null","dueText":"Prazo curto (ex: Hoje, Amanhã, Qui, 18/12) ou null"}]}

        Regras obrigatórias:
        - Extraia de 1 a 5 tarefas concretas que o usuário precisa fazer, responder ou entregou como promessa.
        - Comece cada `title` com um verbo direto ("Revisar orçamento Q3", "Mandar o contrato", "Responder o fornecedor").
        - Coloque o nome da pessoa envolvida em `promisedTo` apenas se estiver claro no texto/imagem (senão `null`).
        - Coloque prazo curto em `dueText` apenas se houver data/dia mencionado (senão `null`).
        - Remova saudações, hesitações de fala e ruído; preserve o idioma original (PT-BR ou EN).
        - NUNCA escreva texto antes ou depois do JSON.
        """

        let cleanedText = rawText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let appNote = sourceAppName.isEmpty ? "" : "Origem: \(sourceAppName)\n"
        if hasImage {
            let hintLine = cleanedText.isEmpty ? "" : "\nObservação do usuário: \(cleanedText)"
            return (system, "\(appNote)Leia esta captura de tela e extraia os pedidos ou tarefas para o usuário em JSON.\(hintLine)")
        }
        return (system, "\(appNote)\(cleanedText)")
    }

    public static func parseDrafts(from rawResponse: String, fallbackText: String?) -> [MiniBoxExtractedTaskDraft] {
        var jsonCandidate = rawResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if jsonCandidate.hasPrefix("```") {
            let lines = jsonCandidate.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 2, lines.first?.hasPrefix("```") == true {
                let inner = lines.dropFirst().drop(while: { _ in false })
                let trimmedLines = (inner.last?.trimmingCharacters(in: .whitespaces) == "```") ? Array(inner.dropLast()) : Array(inner)
                jsonCandidate = trimmedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let extracted = decodeFlexibleJSON(jsonCandidate), !extracted.isEmpty {
            return Array(extracted.prefix(6))
        }

        // Fallback if the model output contained prose around a JSON object/array.
        if let start = jsonCandidate.firstIndex(of: "{"), let end = jsonCandidate.lastIndex(of: "}") {
            let slice = String(jsonCandidate[start...end])
            if let extracted = decodeFlexibleJSON(slice), !extracted.isEmpty {
                return Array(extracted.prefix(6))
            }
        }
        if let start = jsonCandidate.firstIndex(of: "["), let end = jsonCandidate.lastIndex(of: "]") {
            let slice = String(jsonCandidate[start...end])
            if let extracted = decodeFlexibleJSON(slice), !extracted.isEmpty {
                return Array(extracted.prefix(6))
            }
        }

        // Guaranteed single-task fallback so user captures are never silently lost.
        if let fallback = fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
            let singleLine = fallback
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            let clipped = singleLine.count > 90 ? String(singleLine.prefix(87)) + "…" : singleLine
            return [MiniBoxExtractedTaskDraft(title: clipped)]
        }

        return []
    }

    private struct FlexibleTaskRow: Decodable {
        let title: String?
        let text: String?
        let task: String?
        let promisedTo: String?
        let owner: String?
        let person: String?
        let dueText: String?
        let due: String?

        var asDraft: MiniBoxExtractedTaskDraft? {
            let rawTitle = [title, text, task]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            guard let rawTitle else { return nil }
            let rawPerson = [promisedTo, owner, person].compactMap { $0 }.first
            let rawDue = [dueText, due].compactMap { $0 }.first
            return MiniBoxExtractedTaskDraft(title: rawTitle, promisedTo: rawPerson, dueText: rawDue)
        }
    }

    private struct FlexibleEnvelope: Decodable {
        let tasks: [FlexibleTaskRow]?
        let items: [FlexibleTaskRow]?
        let actionItems: [FlexibleTaskRow]?
    }

    private static func decodeFlexibleJSON(_ raw: String) -> [MiniBoxExtractedTaskDraft]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(FlexibleEnvelope.self, from: data) {
            let rows = envelope.tasks ?? envelope.items ?? envelope.actionItems ?? []
            let drafts = rows.compactMap(\.asDraft)
            if !drafts.isEmpty { return drafts }
        }
        if let array = try? decoder.decode([FlexibleTaskRow].self, from: data) {
            let drafts = array.compactMap(\.asDraft)
            if !drafts.isEmpty { return drafts }
        }
        if let single = try? decoder.decode(FlexibleTaskRow.self, from: data), let draft = single.asDraft {
            return [draft]
        }
        return nil
    }

    /// Compresses a `CGImage` to JPEG bounded by `maxEdge` pixels for fast private Vision extraction.
    public static func optimizeImageForVision(_ image: CGImage, maxEdge: CGFloat = 1600) -> Data? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0 else { return nil }

        let targetImage: CGImage
        if max(width, height) > maxEdge {
            let scale = maxEdge / max(width, height)
            let targetW = max(1, Int((width * scale).rounded()))
            let targetH = max(1, Int((height * scale).rounded()))
            let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return nil
            }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            guard let scaled = ctx.makeImage() else { return nil }
            targetImage = scaled
        } else {
            targetImage = image
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        CGImageDestinationAddImage(dest, targetImage, options)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}

/// Cross-module direct task capture orchestrator living in `MiniBoxCore` (R01/R02 pure).
/// Accepts selections, clipboard text, voice transcripts, screenshots, Replay frames, and Meeting commitments,
/// runs private AI extraction in the background, saves straight to `MiniBoxTaskStore`, and shows a 1-click `Hoje` toast.
@MainActor
public final class MiniBoxTaskCaptureService {
    public static let shared = MiniBoxTaskCaptureService()

    /// Wired by `TickerMiniApp` so triggering `⌥⇧T` with no selection/clipboard opens the lightweight voice pill.
    public var onRequestVoicePill: (@MainActor () -> Void)?

    private init() {}

    /// Captures selected text from the frontmost app (or clipboard fallback), or opens voice pill when empty.
    public func captureFromSelectionOrClipboard(store: MiniBoxTaskStore = .shared) {
        Task { @MainActor [weak self] in
            let captured = await MiniBoxTextBridge.captureFrontmostSelectionOrClipboard()
            guard !captured.isEmpty else {
                if let voiceHandler = self?.onRequestVoicePill {
                    voiceHandler()
                } else {
                    ToastHUD.shared.show(
                        title: L("Nada selecionado ou copiado"),
                        subtitle: L("Selecione um pedido ou aperte ⌥⇧N para ditar por voz"),
                        symbolName: "checklist",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
                return
            }
            let source: MiniBoxTaskSource = captured.source == .selection ? .selection : .clipboard
            self?.extractAndSaveText(
                captured.text,
                source: source,
                sourceAppName: captured.sourceAppName,
                store: store
            )
        }
    }

    public func captureFromVoiceTranscript(_ transcript: String, store: MiniBoxTaskStore = .shared) {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        extractAndSaveText(cleaned, source: .voice, sourceAppName: L("Voz"), store: store)
    }

    public func captureFromText(
        _ rawText: String,
        source: MiniBoxTaskSource = .clipboard,
        sourceAppName: String,
        store: MiniBoxTaskStore = .shared
    ) {
        extractAndSaveText(rawText, source: source, sourceAppName: sourceAppName, store: store)
    }

    public func captureFromImage(
        _ image: CGImage,
        source: MiniBoxTaskSource = .screenshot,
        sourceAppName: String = "SnapShot",
        hintText: String? = nil,
        store: MiniBoxTaskStore = .shared
    ) {
        guard let jpegData = MiniBoxTaskExtractor.optimizeImageForVision(image) else {
            ToastHUD.shared.show(
                title: L("Não consegui preparar a captura"),
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }

        ToastHUD.shared.show(
            title: L("Extraindo tarefa da imagem…"),
            subtitle: sourceAppName,
            symbolName: "checklist",
            accent: MiniBoxTheme.Focus.ring
        )

        Task { @MainActor in
            let attachmentID = UUID()
            let savedAttachmentPath = store.saveAttachment(jpegData: jpegData, for: attachmentID)
            let plan = MiniBoxTaskExtractor.resolvePlan(hasImage: true)
            let prompts = MiniBoxTaskExtractor.buildPrompts(rawText: hintText, sourceAppName: sourceAppName, hasImage: true)

            let drafts: [MiniBoxExtractedTaskDraft]
            do {
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: plan.primary,
                    systemPrompt: prompts.system,
                    userPrompt: prompts.user,
                    imageJPEGData: jpegData,
                    temperature: 0.15,
                    disableThinking: true,
                    enableThinking: false,
                    allowFallback: true,
                    allowCloudFallback: false,
                    privateFallback: plan.fallback
                )
                drafts = MiniBoxTaskExtractor.parseDrafts(
                    from: result.text,
                    fallbackText: hintText ?? L("Revisar captura de \(sourceAppName)")
                )
            } catch {
                let fallbackTitle = hintText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? hintText!
                    : L("Revisar captura (\(sourceAppName))")
                drafts = [MiniBoxExtractedTaskDraft(title: fallbackTitle)]
            }

            let created = drafts.map { draft in
                MiniBoxTask(
                    title: draft.title,
                    promisedTo: draft.promisedTo,
                    dueText: draft.dueText,
                    status: .inbox,
                    source: source,
                    sourceAppName: sourceAppName,
                    originalContext: hintText,
                    attachmentPath: savedAttachmentPath
                )
            }
            store.addBatch(created)
            presentSavedToast(for: created, store: store)
        }
    }

    @discardableResult
    public func addDirectTask(
        title: String,
        promisedTo: String? = nil,
        dueText: String? = nil,
        source: MiniBoxTaskSource = .manual,
        sourceAppName: String = "",
        originalContext: String? = nil,
        promoteToToday: Bool = false,
        showToast: Bool = true,
        store: MiniBoxTaskStore = .shared
    ) -> MiniBoxTask? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let task = MiniBoxTask(
            title: cleaned,
            promisedTo: promisedTo,
            dueText: dueText,
            status: promoteToToday ? .today : .inbox,
            source: source,
            sourceAppName: sourceAppName,
            originalContext: originalContext
        )
        store.add(task)
        if showToast {
            presentSavedToast(for: [task], store: store)
        }
        return task
    }

    // MARK: - Background AI Extraction

    private func extractAndSaveText(
        _ rawText: String,
        source: MiniBoxTaskSource,
        sourceAppName: String,
        store: MiniBoxTaskStore
    ) {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        ToastHUD.shared.show(
            title: L("Salvando em Tarefas…"),
            subtitle: sourceAppName.isEmpty ? source.label : sourceAppName,
            symbolName: "checklist",
            accent: MiniBoxTheme.Focus.ring
        )

        Task { @MainActor in
            let plan = MiniBoxTaskExtractor.resolvePlan(hasImage: false)
            let prompts = MiniBoxTaskExtractor.buildPrompts(rawText: cleaned, sourceAppName: sourceAppName, hasImage: false)

            let drafts: [MiniBoxExtractedTaskDraft]
            do {
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: plan.primary,
                    systemPrompt: prompts.system,
                    userPrompt: prompts.user,
                    temperature: 0.15,
                    disableThinking: true,
                    enableThinking: false,
                    allowFallback: true,
                    allowCloudFallback: false,
                    privateFallback: plan.fallback
                )
                drafts = MiniBoxTaskExtractor.parseDrafts(from: result.text, fallbackText: cleaned)
            } catch {
                drafts = MiniBoxTaskExtractor.parseDrafts(from: "", fallbackText: cleaned)
            }

            let created = drafts.map { draft in
                MiniBoxTask(
                    title: draft.title,
                    promisedTo: draft.promisedTo,
                    dueText: draft.dueText,
                    status: .inbox,
                    source: source,
                    sourceAppName: sourceAppName,
                    originalContext: cleaned
                )
            }
            store.addBatch(created)
            presentSavedToast(for: created, store: store)
        }
    }

    private func presentSavedToast(for created: [MiniBoxTask], store: MiniBoxTaskStore) {
        guard let first = created.first else { return }
        let ids = created.map(\.id)
        let title = created.count == 1 ? first.title : L("\(created.count) tarefas salvas em Tarefas")
        let metaParts = [first.promisedTo, first.dueText, created.count == 1 ? first.sourceDisplay : nil]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        let subtitle = created.count == 1
            ? (metaParts.isEmpty ? L("Radar › Tarefas") : metaParts.joined(separator: " · "))
            : created.prefix(2).map(\.title).joined(separator: " · ")

        let allToday = created.allSatisfy { $0.status == .today }
        if allToday {
            ToastHUD.shared.show(
                title: title,
                subtitle: subtitle,
                symbolName: "checkmark.circle.fill",
                accent: MiniBoxTheme.signalGreen
            )
        } else {
            let todayHandler: @MainActor () -> Void = { [weak store] in
                store?.promoteToToday(ids)
                ToastHUD.shared.show(
                    title: ids.count == 1 ? L("No foco de Hoje") : L("\(ids.count) tarefas no foco de Hoje"),
                    symbolName: "star.fill",
                    accent: MiniBoxTheme.Focus.ring
                )
            }
            ToastHUD.shared.show(
                title: title,
                subtitle: subtitle,
                symbolName: "checkmark.circle.fill",
                accent: MiniBoxTheme.signalGreen,
                actionTitle: L("Hoje"),
                onAction: todayHandler
            )
        }
    }
}
