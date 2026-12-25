import AppKit

/// What is on the clipboard, to put it back after a paste that the person did not ask the clipboard for.
@MainActor
struct MiniBoxPasteboardCopy {
    /// Other clipboard tools skip what carries this mark.
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    /// Nil when something on it cannot be read: then it could not be put back, so nobody should take its place.
    init?(_ board: NSPasteboard = .general) {
        var items: [[(NSPasteboard.PasteboardType, Data)]] = []
        for item in board.pasteboardItems ?? [] {
            let kept = item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            guard !kept.isEmpty || item.types.isEmpty else { return nil }
            items.append(kept)
        }
        guard !items.isEmpty || (board.types ?? []).isEmpty else { return nil }
        self.items = items
    }

    /// Takes the clipboard for a moment. The answer is the count to compare with before `restore`.
    static func lend(_ text: String, on board: NSPasteboard = .general) -> Int {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transient)
        board.clearContents()
        board.writeObjects([item])
        return board.changeCount
    }

    /// Something copied meanwhile is newer than what was kept, so it stays.
    func restore(on board: NSPasteboard = .general, ifStill count: Int) {
        guard board.changeCount == count else { return }
        board.clearContents()
        let back = items.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !back.isEmpty { board.writeObjects(back) }
    }
}
