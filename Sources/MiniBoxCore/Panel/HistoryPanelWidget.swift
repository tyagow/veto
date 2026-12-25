import Foundation

/// The last things that were opened, from every tool that keeps a history. Enter opens one again.
@MainActor
public final class HistoryPanelWidget: MiniBoxPanelWidget {
    public let id = "historico"
    public let name = L("Histórico")
    public let symbol = "clock.arrow.circlepath"
    public let tint = MiniBoxPanelTint.mint
    public let startsHidden: Bool
    private let find: @MainActor () -> [MiniBoxSearchResult]
    private var read: (at: ContinuousClock.Instant, content: MiniBoxPanelContent)?

    public convenience init(startsHidden: Bool = false) {
        self.init(startsHidden: startsHidden) { MiniBoxCommandSearch.shared.search(query: "", limit: .max) }
    }

    init(startsHidden: Bool, find: @escaping @MainActor () -> [MiniBoxSearchResult]) {
        self.startsHidden = startsHidden
        self.find = find
    }

    public func panelOpened() { read = nil }
    public func panelClosed() { read = nil }

    /// The panel asks many times each minute. The tools are asked again after 10 seconds.
    public func content() -> MiniBoxPanelContent {
        if let read, read.at.duration(to: .now) < .seconds(10) { return read.content }
        let content = Self.content(find(), now: Date())
        read = (.now, content)
        return content
    }

    static func content(_ found: [MiniBoxSearchResult], now: Date) -> MiniBoxPanelContent {
        let opened = found.filter { $0.date != nil }.sorted { $0.date! > $1.date! }
        let today = opened.filter { MiniBoxMoment.group($0.date!, now: now) == L("Hoje") }.count
        return MiniBoxPanelContent(
            number: "\(today)", phrase: today == 0 ? L("Nada aberto hoje.") : PanelText.count(today, L("item hoje."), L("itens hoje.")),
            lines: opened.prefix(12).map { item in
                let preview = item.preview?()
                let text = preview.map { preview in ([preview.lead] + preview.points.map { "- \($0)" }).joined(separator: "\n\n") } ?? item.title
                return MiniBoxPanelLine(id: item.id, title: PanelText.oneLine(item.title), detail: "\(item.category.title) · \(PanelText.ago(item.date!, now: now))", reading: text,
                                        move: MiniBoxPanelMove(title: L("Abrir de novo"), symbol: "arrow.up.forward.app", kind: .open(item.perform)))
            })
    }
}
