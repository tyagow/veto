import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

/// Native structured card for Slack threads inside Veto Chat.
struct ChatSlackThreadCard: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniboxIsGlassShell) private var isGlassShell
    let threads: [MiniBoxSlackThreadDisplay]
    var onCollapse: (() -> Void)? = nil
    var framed: Bool = true
    var calm: Bool = true
    var insight: MiniBoxSlackThreadInsight? = nil
    var isAnalyzingInsight: Bool = false
    var isRefreshing: Bool = false
    var isImageAttached: ((String) -> Bool)? = nil
    var onToggleImage: ((ChatAttachedImage) -> Void)? = nil
    var onExpandImage: ((ChatAttachedImage) -> Void)? = nil
    var onOpenImageStudio: ((ChatAttachedImage) -> Void)? = nil
    var onRefresh: (() -> Void)? = nil
    var preloadedImages: [String: MiniBoxSlackDownloadedImage] = [:]

    var body: some View {
        let content = VStack(alignment: .leading, spacing: metrics.space(16)) {
            ForEach(Array(threads.enumerated()), id: \.element.id) { threadIndex, thread in
                if threadIndex > 0 {
                    Divider()
                        .overlay(Calm.hairline.color.opacity(0.65))
                }
                singleThreadView(
                    thread,
                    showPulse: threadIndex == 0,
                    showCollapse: threadIndex == 0 ? onCollapse : nil,
                    showRefresh: threadIndex == 0 ? onRefresh : nil
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if framed {
            let shape = RoundedRectangle(
                cornerRadius: calm ? Calm.panelRadius : metrics.corner(MiniBoxTheme.Radius.card),
                style: .continuous
            )
            content
                .padding(.horizontal, metrics.space(16))
                .padding(.vertical, metrics.space(14))
                .background {
                    if calm {
                        shape.fill(Calm.surface.color)
                    } else {
                        shape.fill(MiniBoxGlassAwareFill(solid: ChatStyle.control, glass: MiniBoxTheme.GlassShell.card))
                    }
                }
                .overlay {
                    if calm {
                        shape.strokeBorder(Calm.hairline.color, lineWidth: 0.75)
                    } else {
                        shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75)
                    }
                }
        } else {
            content
        }
    }

    private func singleThreadView(
        _ thread: MiniBoxSlackThreadDisplay,
        showPulse: Bool,
        showCollapse: (() -> Void)?,
        showRefresh: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(spacing: metrics.space(8)) {
                Image(systemName: thread.isDirectOrGroup ? "person.2.fill" : "number")
                    .font(metrics.iconFont(11.5, weight: .semibold))
                    .foregroundStyle(Calm.accentInk.color)
                    .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                    .background(
                        Calm.accentInk.color.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous)
                    )

                Text(thread.channelName)
                    .font(metrics.font(Calm.body, weight: .semibold))
                    .foregroundStyle(Calm.primary.color)
                    .lineLimit(1)

                Text("· \(thread.messageCount) \(thread.messageCount == 1 ? L("mensagem") : L("mensagens"))")
                    .font(metrics.font(Calm.caption))
                    .monospacedDigit()
                    .foregroundStyle(Calm.tertiary.color)
                    .lineLimit(1)

                Spacer(minLength: metrics.space(8))

                if let showRefresh {
                    Button(action: showRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(metrics.iconFont(11.5, weight: .semibold))
                            .foregroundStyle(Calm.tertiary.color)
                            .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                            .opacity(isRefreshing ? 0.45 : 1)
                    }
                    .buttonStyle(CalmChatButton())
                    .disabled(isRefreshing)
                    .miniBoxIconLabel(name: isRefreshing ? L("Atualizando do Slack…") : L("Buscar novas respostas no Slack"))
                }

                if let url = thread.linkURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label(L("Abrir no Slack"), systemImage: "arrow.up.right.square")
                            .font(metrics.font(Calm.caption, weight: .medium))
                            .foregroundStyle(Calm.secondary.color)
                            .padding(.horizontal, metrics.space(8))
                    }
                    .buttonStyle(CalmChatButton())
                    .miniBoxIconLabel(name: L("Abrir thread no Slack"))
                }

                if let showCollapse {
                    Button(action: showCollapse) {
                        Image(systemName: "chevron.up")
                            .font(metrics.iconFont(11, weight: .semibold))
                            .foregroundStyle(Calm.tertiary.color)
                            .frame(width: metrics.controlHeight(26), height: metrics.controlHeight(26))
                    }
                    .buttonStyle(CalmChatButton())
                    .miniBoxIconLabel(name: L("Recolher thread do Slack"))
                }
            }

            if let purpose = thread.channelPurpose, !purpose.isEmpty {
                Text(Self.attributedBody(for: purpose))
                    .font(metrics.font(Calm.caption))
                    .foregroundStyle(Calm.tertiary.color)
                    .tint(Calm.accentInk.color)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(purpose)
            }

            if showPulse {
                if let insight {
                    insightPulseBanner(insight)
                } else if isAnalyzingInsight {
                    HStack(spacing: metrics.space(7)) {
                        ProgressView().controlSize(.mini)
                        Text(L("Lendo contexto com IA privada…"))
                            .font(metrics.font(12))
                            .foregroundStyle(Calm.tertiary.color)
                    }
                }
            }

            Calm.hairline.color.opacity(0.6)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: metrics.space(14)) {
                ForEach(Array(thread.messages.enumerated()), id: \.element.id) { idx, message in
                    if idx > 0 {
                        messageRow(
                            message,
                            channelName: thread.channelName,
                            showTargetBadge: thread.messages.count > 1
                        )
                        .padding(.leading, metrics.space(12))
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous)
                                .fill(message.isTargetMessage && thread.messages.count > 1 ? Calm.accentInk.color : Calm.hairline.color.opacity(0.9))
                                .frame(width: 2)
                        }
                        .padding(.leading, metrics.space(4))
                    } else {
                        messageRow(
                            message,
                            channelName: thread.channelName,
                            showTargetBadge: thread.messages.count > 1
                        )
                    }
                }
            }
        }
    }

    private func insightPulseBanner(_ insight: MiniBoxSlackThreadInsight) -> some View {
        let tint = Self.categoryTint(for: insight.category)
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(alignment: .top, spacing: metrics.space(8)) {
                Label(insight.category.labelPTBR, systemImage: insight.category.symbolName)
                    .font(metrics.font(11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(2))
                    .background(tint.opacity(0.14), in: Capsule())

                Text(insight.headline)
                    .font(metrics.font(12.5, weight: .medium))
                    .foregroundStyle(Calm.primary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let imageHint = insight.imageSuggestion, !imageHint.isEmpty {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: "photo")
                        .font(metrics.iconFont(10.5, weight: .medium))
                        .foregroundStyle(Calm.tertiary.color)
                    Text(imageHint)
                        .font(metrics.font(11.5))
                        .foregroundStyle(Calm.tertiary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, metrics.space(10))
        .padding(.vertical, metrics.space(8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Calm.raised.color.opacity(0.55),
            in: RoundedRectangle(cornerRadius: Calm.rowRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Calm.rowRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 0.75)
        )
    }

    private func messageRow(
        _ message: MiniBoxSlackMessageDisplay,
        channelName: String,
        showTargetBadge: Bool
    ) -> some View {
        let avatarTint = Self.avatarColor(for: message.authorName)
        let avatarSide = metrics.controlHeight(28)
        let imageFiles = message.files.filter { $0.isImage && $0.downloadURL != nil }
        let nonImageFiles = message.files.filter { !($0.isImage && $0.downloadURL != nil) }

        return HStack(alignment: .top, spacing: metrics.space(10)) {
            Text(message.initials)
                .font(metrics.font(11, weight: .semibold))
                .foregroundStyle(avatarTint)
                .frame(width: avatarSide, height: avatarSide)
                .background(
                    avatarTint.opacity(0.16),
                    in: RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous)
                )

            VStack(alignment: .leading, spacing: metrics.space(6)) {
                HStack(spacing: metrics.space(7)) {
                    Text(message.authorName)
                        .font(metrics.font(Calm.body, weight: .semibold))
                        .foregroundStyle(Calm.primary.color)
                        .lineLimit(1)

                    Text(message.clock)
                        .font(metrics.font(12))
                        .monospacedDigit()
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(1)

                    if message.isTargetMessage && showTargetBadge {
                        Text("Link")
                            .font(metrics.font(11, weight: .medium))
                            .foregroundStyle(Calm.accentInk.color)
                            .padding(.horizontal, metrics.space(7))
                            .padding(.vertical, metrics.space(1.5))
                            .background(Calm.accentInk.color.opacity(0.14), in: Capsule())
                    }
                }

                if !message.bodyText.isEmpty {
                    Text(Self.attributedBody(for: message.bodyText))
                        .font(metrics.font(Calm.body))
                        .foregroundStyle(Calm.secondary.color)
                        .lineSpacing(metrics.space(3))
                        .tint(Calm.accentInk.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(Array(message.quotes.enumerated()), id: \.offset) { _, quote in
                    Text(Self.attributedBody(for: quote))
                        .font(metrics.font(Calm.caption))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineSpacing(metrics.space(2))
                        .tint(Calm.accentInk.color)
                        .padding(.leading, metrics.space(10))
                        .overlay(alignment: .leading) {
                            Calm.hairline.color.frame(width: 2)
                        }
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !imageFiles.isEmpty {
                    VStack(alignment: .leading, spacing: metrics.space(12)) {
                        ForEach(imageFiles) { file in
                            SlackImageAttachmentView(
                                file: file,
                                channelName: channelName,
                                attached: isImageAttached?(file.id) ?? false,
                                preloaded: file.downloadURL.flatMap { preloadedImages[$0.absoluteString] },
                                onToggle: onToggleImage,
                                onExpand: onExpandImage,
                                onOpenStudio: onOpenImageStudio
                            )
                        }
                    }
                    .padding(.top, metrics.space(2))
                }

                if !nonImageFiles.isEmpty {
                    FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                        ForEach(nonImageFiles) { file in
                            HStack(spacing: metrics.space(5)) {
                                Image(systemName: file.isImage ? "photo" : "paperclip")
                                    .font(metrics.iconFont(10.5, weight: .medium))
                                    .foregroundStyle(Calm.accentInk.color)
                                Text(file.name)
                                    .font(metrics.font(12, weight: .medium))
                                    .foregroundStyle(Calm.primary.color)
                                    .lineLimit(1)
                                if let kind = file.kind, !kind.isEmpty {
                                    Text("· \(kind)")
                                        .font(metrics.font(11.5))
                                        .foregroundStyle(Calm.tertiary.color)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, metrics.space(8))
                            .padding(.vertical, metrics.space(4))
                            .background(
                                Calm.raised.color.opacity(0.8),
                                in: RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Calm.smallRadius, style: .continuous)
                                    .strokeBorder(Calm.hairline.color.opacity(0.75), lineWidth: 0.75)
                            )
                        }
                    }
                }

                if !message.reactions.isEmpty {
                    FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                        ForEach(message.reactions) { reaction in
                            HStack(spacing: metrics.space(4)) {
                                Text(reaction.symbol)
                                    .font(reaction.isCustomName ? metrics.font(11.5, weight: .medium) : metrics.font(12.5))
                                    .foregroundStyle(reaction.isCustomName ? Calm.secondary.color : Calm.primary.color)
                                Text("\(reaction.count)")
                                    .font(metrics.font(11.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Calm.tertiary.color)
                            }
                            .padding(.horizontal, metrics.space(8))
                            .padding(.vertical, metrics.space(3))
                            .background(Calm.raised.color.opacity(0.85), in: Capsule())
                            .overlay(Capsule().strokeBorder(Calm.hairline.color.opacity(0.8), lineWidth: 0.75))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func attributedBody(for rawBody: String) -> AttributedString {
        let markdown = MiniBoxSlackThreadDisplay.markdownBodyForDisplay(rawBody)
        var attr = (try? AttributedString(
            markdown: markdown,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(rawBody)

        let plain = String(attr.characters)
        if let mentionRegex = try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[]))@(?:[A-Za-zÀ-ÖØ-öø-ÿ0-9._-]+(?:\s+[A-ZÀ-Ö][A-Za-zÀ-ÖØ-öø-ÿ0-9._-]+)?|here|channel|everyone)"#) {
            let ns = plain as NSString
            let matches = mentionRegex.matches(in: plain, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                if let swiftRange = Range(match.range, in: plain),
                   let attrStart = AttributedString.Index(swiftRange.lowerBound, within: attr),
                   let attrEnd = AttributedString.Index(swiftRange.upperBound, within: attr),
                   attrStart < attrEnd {
                    attr[attrStart..<attrEnd].foregroundColor = Calm.accentInk.color
                }
            }
        }
        return attr
    }

    private static func categoryTint(for category: MiniBoxSlackThreadCategory) -> Color {
        switch category {
        case .decision: MiniBoxTheme.signalAmber
        case .metrics: Calm.accentInk.color
        case .incident: MiniBoxTheme.signalCritical
        case .actionForYou: MiniBoxTheme.vermilion
        case .alignment: MiniBoxTheme.PlaceAccent.chat.color
        case .social: MiniBoxTheme.signalGreen
        }
    }

    private static func avatarColor(for authorName: String) -> Color {
        let palette: [Color] = [
            Calm.accentInk.color,
            MiniBoxTheme.PlaceAccent.chat.color,
            MiniBoxTheme.signalGreen,
            MiniBoxTheme.signalAmber,
            MiniBoxTheme.PlaceAccent.meetings.color,
        ]
        var hash: UInt64 = 14695981039346656037
        for byte in authorName.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return palette[Int(hash % UInt64(palette.count))]
    }
}

private struct SlackImageAttachmentView: View {
    @Environment(\.miniboxScale) private var metrics
    let file: MiniBoxSlackAttachmentFileDisplay
    let channelName: String
    let attached: Bool
    let preloaded: MiniBoxSlackDownloadedImage?
    let onToggle: ((ChatAttachedImage) -> Void)?
    let onExpand: ((ChatAttachedImage) -> Void)?
    let onOpenStudio: ((ChatAttachedImage) -> Void)?

    @State private var loaded: MiniBoxSlackDownloadedImage?
    @State private var decodedImage: NSImage?
    @State private var isLoading = false
    @State private var failureMessage: String?
    @State private var reloadToken = 0

    private var activeImage: MiniBoxSlackDownloadedImage? { preloaded ?? loaded }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Calm.rowRadius, style: .continuous)
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            if let imageData = activeImage, let nsImage = decodedImage ?? NSImage(data: imageData.pngData) {
                let attachedPayload = ChatAttachedImage(
                    id: file.id,
                    label: file.name,
                    pngData: imageData.pngData,
                    pixelSize: CGSize(width: imageData.pixelWidth, height: imageData.pixelHeight),
                    sourceChannel: channelName
                )
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: metrics.space(440), maxHeight: metrics.space(240), alignment: .leading)
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            attached ? MiniBoxTheme.signalGreen : Calm.hairline.color.opacity(0.85),
                            lineWidth: attached ? 1.5 : 0.75
                        )
                    )
                    .onTapGesture(count: 2) { onExpand?(attachedPayload) }
                    .miniBoxIconLabel(name: file.name, shortcut: L("duplo clique para ampliar"))

                FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                    if let onToggle {
                        Button {
                            onToggle(attachedPayload)
                        } label: {
                            Label(
                                attached ? L("Na conversa") : L("Incluir na conversa"),
                                systemImage: attached ? "checkmark.circle.fill" : "plus.circle"
                            )
                            .font(metrics.font(12, weight: .medium))
                            .foregroundStyle(attached ? MiniBoxTheme.signalGreen : Calm.accentInk.color)
                            .padding(.horizontal, metrics.space(8))
                        }
                        .buttonStyle(CalmChatButton())
                        .miniBoxIconLabel(name: attached ? L("Remover imagem da conversa com a IA") : L("Enviar esta foto junto na conversa com a IA"))
                    }

                    if let onExpand {
                        Button {
                            onExpand(attachedPayload)
                        } label: {
                            Label(L("Expandir"), systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(metrics.font(12, weight: .medium))
                                .foregroundStyle(Calm.secondary.color)
                                .padding(.horizontal, metrics.space(8))
                        }
                        .buttonStyle(CalmChatButton())
                    }

                    if let onOpenStudio {
                        Button {
                            onOpenStudio(attachedPayload)
                        } label: {
                            Label(L("Estúdio"), systemImage: "wand.and.stars")
                                .font(metrics.font(12, weight: .medium))
                                .foregroundStyle(Calm.secondary.color)
                                .padding(.horizontal, metrics.space(8))
                        }
                        .buttonStyle(CalmChatButton())
                    }
                }
            } else if isLoading {
                HStack(spacing: metrics.space(8)) {
                    ProgressView().controlSize(.mini)
                    Text(L("Carregando foto \(file.name)…"))
                        .font(metrics.font(12))
                        .foregroundStyle(Calm.tertiary.color)
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(8))
                .background(Calm.raised.color.opacity(0.6), in: shape)
            } else if let failureMessage {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: "photo")
                        .font(metrics.iconFont(11, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.signalAmber)
                    Text("\(file.name) · \(failureMessage)")
                        .font(metrics.font(12))
                        .foregroundStyle(Calm.tertiary.color)
                        .lineLimit(2)
                    Button {
                        reloadToken += 1
                    } label: {
                        Label(L("Tentar carregar"), systemImage: "arrow.clockwise")
                            .font(metrics.font(11.5, weight: .medium))
                            .foregroundStyle(Calm.accentInk.color)
                            .padding(.horizontal, metrics.space(6))
                    }
                    .buttonStyle(CalmChatButton())
                }
                .padding(.horizontal, metrics.space(10))
                .padding(.vertical, metrics.space(6))
                .background(Calm.raised.color.opacity(0.6), in: shape)
            }
        }
        .onAppear {
            if decodedImage == nil, let activeImage {
                decodedImage = NSImage(data: activeImage.pngData)
            }
        }
        .onChange(of: preloaded) { _, next in
            if let next {
                decodedImage = NSImage(data: next.pngData)
            }
        }
        .task(id: "\(file.downloadURL?.absoluteString ?? "")#\(reloadToken)") {
            if let preloaded {
                if decodedImage == nil {
                    decodedImage = NSImage(data: preloaded.pngData)
                }
                return
            }
            guard loaded == nil,
                  let url = file.downloadURL else {
                return
            }
            guard let token = MiniBoxSlackTokenStore.shared.currentToken() else {
                failureMessage = L("sem chave conectada")
                return
            }
            isLoading = true
            failureMessage = nil
            defer { isLoading = false }
            do {
                let downloaded = try await MiniBoxSlackClient.downloadImage(from: url, token: token)
                loaded = downloaded
                decodedImage = NSImage(data: downloaded.pngData)
            } catch {
                failureMessage = error.localizedDescription
            }
        }
    }
}
