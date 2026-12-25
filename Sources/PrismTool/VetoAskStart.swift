import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// The empty question sheet: what was copied and the last conversations, one click away.
struct VetoAskStart: View {
    let owner: ChatView
    let window: ChatWindowState
    let showsRecent: Bool
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vetoChats) private var chats

    struct Recent: Identifiable, Equatable {
        let id: UUID
        let title: String
        let when: String
    }

    /// The list says "ontem" once, over its rows. Here each row stands alone, so it says its own day, and only that:
    /// the app it came from does not help to choose between four rows.
    nonisolated static func recent(_ groups: [ChatGroup], without hidden: Set<UUID> = [], limit: Int = 4) -> [Recent] {
        Array(groups.flatMap { group in
            group.rows.filter { !hidden.contains($0.id) }.map { row in
                let when = row.context == nil ? row.detail.components(separatedBy: " · ")[0] : row.detail
                return Recent(id: row.id, title: whole(row.title), when: group.title == L("Ontem") && !row.isDraft && row.context == nil ? L("ontem, ") + when : when)
            }
        }.prefix(limit))
    }

    /// A long title is cut by its letters, and half a number reads as another number: "R$ 18.2…" is not R$ 18.220.
    nonisolated static func whole(_ title: String) -> String {
        guard title.hasSuffix("…"), let last = title.split(separator: " ").last, last.contains(where: \.isNumber) else { return title }
        let rest = title.dropLast(last.count).trimmingCharacters(in: .whitespaces), bare = rest.hasSuffix("$") ? rest.split(separator: " ").dropLast().joined(separator: " ") : rest
        return bare.isEmpty ? title : bare + "…"
    }

    /// Every edit of the Image Studio saves a conversation named after the image. Nobody comes back to ask them something.
    nonisolated static func fromStudio(_ items: [PrismSessionSummary]) -> Set<UUID> {
        Set(items.filter { $0.captureMethod == "Estúdio de Imagem" }.map(\.id))
    }

    var body: some View {
        let palette = VetoTrace.palette(scheme)
        let recent = showsRecent ? Self.recent(chats ?? ChatGroup.make(from: owner.chat, window: window, calm: true), without: Self.fromStudio(PrismSessionStore.shared.sortedIndex)) : []
        VStack(alignment: .leading, spacing: 10) {
            // The clipboard is read on the click, never before it.
            FlowWrapRow(spacing: 10, alignment: .leading) {
                action(L("Resumir o que copiei"), "text.append", perform: owner.summarizeClipboard)
                action(L("Perguntar sobre o que copiei"), "doc.on.clipboard", perform: owner.useClipboard)
            }
            if !recent.isEmpty {
                VetoText(L("Continue de onde parou"), role: .caption, id: "recent").foregroundStyle(palette.quiet.color).padding(.top, 18)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(recent) { item in
                        Button { _ = owner.chat.open(item.id, in: window) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                VetoText(item.title, role: .item, id: "recent.\(item.id)").multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                VetoText(item.when, role: .secondary, id: "recent.when.\(item.id)").foregroundStyle(palette.quiet.color).fixedSize()
                            }
                            .padding(.vertical, 10).frame(minHeight: 48 * metrics.text).contentShape(Rectangle())
                        }
                        .buttonStyle(VetoPress())
                        .overlay(alignment: .top) { palette.rule.color.frame(height: 1) }
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    private func action(_ name: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        VetoToolButton(symbol: symbol, name: name, label: name, action: perform).fixedSize()
            .overlay { RoundedRectangle(cornerRadius: VetoTrace.buttonRadius).strokeBorder(VetoTrace.palette(scheme).rule.color).allowsHitTesting(false) }
    }
}

/// The conversations of a picture. Nil in the app, which shows the real ones.
private struct VetoChatsKey: EnvironmentKey { static var defaultValue: [ChatGroup]? { nil } }
extension EnvironmentValues {
    var vetoChats: [ChatGroup]? { get { self[VetoChatsKey.self] } set { self[VetoChatsKey.self] = newValue } }
}

extension ChatView {
    /// One click for "/clip". A link of a video or of Slack has no text of its own, so it is loaded first, as when it is dropped.
    func summarizeClipboard() {
        guard let clip = SelectedTextIngestor.captureClipboardText() else { return useClipboard() }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: clip.text) != nil || !MiniBoxSlackLink.extractAll(from: clip.text).links.isEmpty {
            return useClipboard()
        }
        session.updateIngestedSource(clip)
        session.run(tier: .quickSummary, instruction: nil, displayPrompt: L("Resuma o que copiei"), includeVault: true, queueIfBusy: true)
    }
}
