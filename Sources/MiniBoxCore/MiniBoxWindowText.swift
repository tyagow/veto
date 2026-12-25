import AppKit
import ApplicationServices

/// The words of a window as its app describes them through Accessibility: exact, whole, and also the part that is above
/// or below what fits on the screen. A photo of the same window only has what is in sight, with the mistakes of reading
/// letters from a picture. Nil when the app does not describe its text; then the photo is used.
package enum MiniBoxWindowText {
    package struct Reading: Equatable, Sendable {
        package var text: String
        /// Some of it is not on the screen now.
        package var goesBeyond: Bool
        /// A drawing or a photo takes a good part of the place, and the words alone do not tell it.
        package var hasPicture: Bool
    }

    /// One element of the window. `frame` has the top left corner as origin, as Accessibility gives it.
    struct Node: Sendable {
        var role: String
        var subrole = ""
        var frame = CGRect.zero
        var text = ""
        var children: [Node] = []
        /// How many letters under it are on the screen, and how many there are.
        var seen = 0
        var total = 0

        init(_ role: String, _ subrole: String = "", _ frame: CGRect = .zero, text: String = "", _ children: [Node] = []) {
            self.role = role; self.subrole = subrole; self.frame = frame; self.text = text; self.children = children
        }

        /// A browser gives a height of one point to what is out of sight, at the edge where it left.
        var isSeen: Bool { frame.height > 2 && frame.width > 1 }

        mutating func count(in window: CGRect) {
            for i in children.indices { children[i].count(in: window) }
            let own = text.trimmingCharacters(in: .whitespacesAndNewlines).count
            total = own + children.reduce(0) { $0 + $1.total }
            seen = (isSeen && window.intersects(frame) ? own : 0) + children.reduce(0) { $0 + $1.seen }
        }
    }

    /// Around what is on the screen. More than this is a book or a very old conversation, and reading it takes longer than it helps.
    static let limit = 24_000
    private static let least = 240
    nonisolated(unsafe) static var probe: ((Bool, [Node]) -> Void)?

    // MARK: Choosing

    /// The text of the column the person reads. `pointer` says which column, when it says something.
    static func reading(of window: Node, frame: CGRect, pointer: CGPoint?) -> Reading? {
        var root = window
        root.count(in: frame)
        guard root.seen >= least else { return nil }
        // Down to the column: the menus at the sides and the bars stay out.
        var path = [root]
        while let node = path.last {
            let pointed = pointer.flatMap { at in node.children.first { $0.frame.contains(at) && Double($0.seen) >= 0.2 * Double(node.seen) } }
            guard let next = pointed ?? node.children.max(by: { $0.seen < $1.seen }), !isContent(next), Double(next.seen) >= 0.5 * Double(node.seen), next.seen >= least else { break }
            path.append(next)
        }
        guard let deepest = path.last else { return nil }
        // Back up while it is still the same column: a title or the rest of a page belongs to it, another column does not.
        let column = bounds(deepest)
        var place = path.count - 1
        while place > 0, let wide = Optional(bounds(path[place - 1])), wide.width <= column.width * 1.12 + 24 { place -= 1 }
        let field = box(in: root, over: column, window: frame)
        // The first one with several pieces of text has the messages of a conversation, or the parts of a page.
        var node = path[place]
        for next in path[place...] { node = next; if next.children.count(where: { $0.total >= 40 }) > 1 { break } }
        var chosen = node.children.isEmpty ? [node] : node.children
        probe?(field, chosen)
        if field {
            // In a conversation, the messages in sight, each one whole. A short one before them is usually the question.
            // The last lines of an old answer at the edge do not bring all of it.
            let most = chosen.map(\.seen).max() ?? 0
            let seen = chosen.indices.filter { chosen[$0].seen > 0 && (chosen[$0].seen * 4 >= chosen[$0].total || chosen[$0].seen * 5 >= most) }
            if let first = seen.first, let last = seen.last {
                let before = chosen[..<first].lastIndex { $0.total > 0 }.flatMap { chosen[$0].total <= 1_200 ? $0 : nil }
                chosen = Array(chosen[(before ?? first)...last])
            }
        }
        let all = blocks(chosen)
        guard all.contains(where: \.isSeen) else { return nil }
        let kept = near(all)
        let text = kept.map(\.text).joined(separator: "\n")
        guard text.count >= least else { return nil }
        let area = max(1, column.width * frame.height)
        let pictures = pictures(in: node).reduce(0) { $0 + $1.width * $1.height }
        return Reading(text: text, goesBeyond: kept.contains { !$0.isSeen }, hasPicture: pictures / area > 0.22)
    }

    /// These hold the text itself. Going into one of them would leave out what is around it.
    private static func isContent(_ node: Node) -> Bool {
        ["AXStaticText", "AXHeading", "AXList", "AXTable", "AXRow", "AXCell", "AXLink"].contains(node.role) || node.subrole == "AXCodeStyleGroup" || node.subrole == "AXPreformattedStyleGroup"
    }

    /// Where the words in sight are.
    private static func bounds(_ node: Node) -> CGRect {
        var box = CGRect.null
        func add(_ node: Node) {
            guard node.seen > 0 else { return }
            if !node.text.isEmpty, node.isSeen { box = box.union(node.frame) }
            node.children.forEach(add)
        }
        add(node)
        return box
    }

    private static func pictures(in node: Node) -> [CGRect] {
        node.role == "AXImage" && node.isSeen ? [node.frame] : node.children.flatMap(pictures)
    }

    /// A wide box to write in, at the bottom of the same column: the window is a conversation.
    private static func box(in node: Node, over column: CGRect, window: CGRect) -> Bool {
        if node.role == "AXTextArea" {
            return node.frame.midY > window.minY + window.height * 0.55 && node.frame.width > column.width * 0.4 && node.frame.minX < column.maxX && node.frame.maxX > column.minX
        }
        return node.children.contains { box(in: $0, over: column, window: window) }
    }

    /// The whole text when it fits. If not, what is on the screen and as much as fits around it, more before than after.
    private static func near(_ all: [Block]) -> [Block] {
        guard all.reduce(0, { $0 + $1.text.count + 1 }) > limit, let first = all.firstIndex(where: \.isSeen), let last = all.lastIndex(where: \.isSeen) else { return all }
        var from = first, to = last, room = limit - all[first...last].reduce(0) { $0 + $1.text.count + 1 }
        while room > 0, from > 0 || to < all.count - 1 {
            let before = from > 0 ? all[from - 1].text.count + 1 : Int.max, after = to < all.count - 1 ? all[to + 1].text.count + 1 : Int.max
            if before != .max, before <= room { from -= 1; room -= before } else if after != .max, after <= room { to += 1; room -= after } else { break }
        }
        return Array(all[from...to])
    }

    // MARK: Writing it as text

    struct Block: Equatable { var text: String; var isSeen: Bool }

    private static let inline: Set<String> = ["AXStrongStyleGroup", "AXEmphasisStyleGroup", "AXCodeStyleGroup", "AXInsertStyleGroup", "AXDeleteStyleGroup",
                                              "AXSubscriptStyleGroup", "AXSuperscriptStyleGroup", "AXMark"]

    /// One block for each paragraph, heading, item or row, in the order of the page.
    static func blocks(_ nodes: [Node]) -> [Block] {
        var out: [Block] = [], line = "", seen = false, start = ""
        func end() {
            let clean = line.replacing(/[ \t\u{00A0}]+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { out.append(Block(text: start + clean, isSeen: seen)) }
            line = ""; seen = false; start = ""
        }
        func words(_ node: Node) -> String { node.text.isEmpty ? node.children.map(words).joined(separator: " ") : node.text }
        func anySeen(_ node: Node) -> Bool { node.seen > 0 || !node.text.isEmpty && node.isSeen || node.children.contains(where: anySeen) }
        func add(_ node: Node) {
            switch node.role {
            case "AXStaticText":
                let parts = node.text.components(separatedBy: .newlines)
                for (i, part) in parts.enumerated() {
                    if i > 0 { end() }
                    line += part
                    if node.isSeen { seen = true }
                }
            case "AXListMarker": break
            case "AXHeading":
                end(); start = "## "; node.children.forEach(add); if node.children.isEmpty { line += node.text; seen = node.isSeen }; end()
            case "AXList":
                end()
                for item in node.children { end(); start = "- "; add(item); end() }
            case "AXTable":
                end()
                for row in node.children where row.role == "AXRow" {
                    let cells = row.children.map { words($0).replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces) }
                    if cells.contains(where: { !$0.isEmpty }) { out.append(Block(text: cells.joined(separator: " | "), isSeen: anySeen(row))) }
                }
            case "AXLink": node.children.isEmpty ? line += node.text : node.children.forEach(add)
            default:
                // The words of an inline mark stay in their sentence. Any other group is a block of its own.
                if inline.contains(node.subrole) { node.children.forEach(add); return }
                let kept = start
                if !line.isEmpty { end() } else { start = kept }
                let first = out.count
                node.children.forEach(add)
                if !line.isEmpty { end() }
                // A card or a row of small pieces ("Vendas", "R$ 900", "+4%") says one thing, and in separate lines it says nothing.
                let pieces = out[min(first, out.count)...]
                if pieces.count > 1, pieces.reduce(0, { $0 + $1.text.count }) <= 90, !pieces.contains(where: { $0.text.hasPrefix("## ") || $0.text.contains(" | ") }),
                   !pieces.dropFirst().contains(where: { $0.text.hasPrefix("- ") }) {
                    out.replaceSubrange(first..., with: [Block(text: pieces.map(\.text).joined(separator: " · "), isSeen: pieces.contains(where: \.isSeen))])
                }
            }
        }
        nodes.forEach { add($0); end() }
        return out
    }

    // MARK: Asking the app

    private static let skipped: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXMenuBar", "AXMenu", "AXToolbar", "AXScrollBar", "AXCheckBox", "AXRadioButton",
                                               "AXTabGroup", "AXSlider", "AXIncrementor", "AXColumn", "AXSplitter", "AXTextField", "AXComboBox", "AXSearchField", "AXDisclosureTriangle"]

    /// `at` is in the coordinates of AppKit. `byPointer`: it is over what the person reads, and not over a button of this app.
    @MainActor
    package static func read(_ app: NSRunningApplication, at pointer: CGPoint, byPointer: Bool) async -> Reading? {
        guard !MiniBoxTextBridge.isRunningUnderTests, AXIsProcessTrusted(), !app.isTerminated, app != .current, !MiniBoxTextBridge.isSecretApp(app) else { return nil }
        let pid = app.processIdentifier, top = NSScreen.screens.first?.frame.maxY ?? 0, at = CGPoint(x: pointer.x, y: top - pointer.y)
        return await Task.detached(priority: .userInitiated) {
            let end = Date().addingTimeInterval(1.6)
            if let found = ask(pid, at: at, byPointer: byPointer, until: end) { return found }
            // An Electron app describes its page only to who asks, and takes a moment.
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.3)
            guard AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success else { return nil }
            while Date() < end {
                try? await Task.sleep(for: .milliseconds(250))
                if let found = ask(pid, at: at, byPointer: byPointer, until: end) { return found }
            }
            return nil
        }.value
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func rect(_ value: AnyObject?) -> CGRect {
        var box = CGRect.zero
        if let value, CFGetTypeID(value) == AXValueGetTypeID() { AXValueGetValue(value as! AXValue, .cgRect, &box) }
        return box
    }

    static func ask(_ pid: pid_t, at: CGPoint, byPointer: Bool, until end: Date) -> Reading? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var window = element(value(app, kAXFocusedWindowAttribute))
        if byPointer, let windows = value(app, kAXWindowsAttribute) as? [AXUIElement], let under = windows.first(where: { rect(value($0, "AXFrame")).contains(at) }),
           window.map({ rect(value($0, "AXFrame")).contains(at) }) != true { window = under }
        guard let window else { return nil }
        let frame = rect(value(window, "AXFrame"))
        guard frame.width > 200, frame.height > 120 else { return nil }
        // Straight to the page: a mail app takes seconds to describe its lists.
        var start = window
        let point = byPointer && frame.contains(at) ? at : CGPoint(x: frame.midX, y: frame.midY)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success {
            var next = hit
            for _ in 0..<60 {
                guard let current = next else { break }
                let role = value(current, kAXRoleAttribute) as? String
                if role == "AXTextArea", let text = terminal(current, in: frame) { return text }
                if role == "AXWebArea" { start = current; break }
                if role == "AXWindow" { break }
                next = element(value(current, kAXParentAttribute))
            }
        }
        var left = 9_000
        guard let tree = node(start, &left, until: end) else { return nil }
        return reading(of: tree, frame: frame, pointer: byPointer ? at : nil)
    }

    private static var names: CFArray { [kAXRoleAttribute, kAXSubroleAttribute, "AXFrame", kAXValueAttribute, kAXChildrenAttribute] as CFArray }

    /// Nil when the time ended: half of a page is worse than its photo.
    private static func node(_ element: AXUIElement, _ left: inout Int, until end: Date, depth: Int = 0) -> Node? {
        left -= 1
        guard left > 0, depth < 90, Date() < end else { return nil }
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
              let read = values as? [AnyObject], read.count == 5, let role = read[0] as? String else { return Node("AXUnknown") }
        var node = Node(role, read[1] as? String ?? "", rect(read[2]))
        if role == "AXStaticText" || role == "AXHeading" { node.text = read[3] as? String ?? "" }
        // What is being written, and the names of the controls, are not what the window says.
        guard role != "AXStaticText", role != "AXTextArea", !skipped.contains(role), node.subrole != "AXSecureTextField", let children = read[4] as? [AXUIElement] else { return node }
        if role == "AXTable" || !children.isEmpty { node.text = "" }
        for child in children {
            guard let next = Self.node(child, &left, until: end, depth: depth + 1) else { return nil }
            node.children.append(next)
        }
        return node
    }

    /// A terminal or an editor is one box with everything in it: what is on the screen, and what came before it.
    private static func terminal(_ element: AXUIElement, in window: CGRect) -> Reading? {
        let frame = rect(value(element, "AXFrame")).intersection(window)
        guard frame.width * frame.height > window.width * window.height * 0.3, let all = value(element, kAXValueAttribute) as? String else { return nil }
        var range = CFRange(location: 0, length: 0)
        if let seen = value(element, kAXVisibleCharacterRangeAttribute), CFGetTypeID(seen) == AXValueGetTypeID() { AXValueGetValue(seen as! AXValue, .cfRange, &range) }
        return terminal(all, seen: NSRange(location: range.location, length: range.length))
    }

    static func terminal(_ all: String, seen: NSRange) -> Reading? {
        let words = all as NSString
        let shown = seen.length > 0 && NSMaxRange(seen) <= words.length ? seen : NSRange(location: max(0, words.length - 4_000), length: min(4_000, words.length))
        let from = max(0, shown.location - 6_000), whole = words.lineRange(for: NSRange(location: from, length: NSMaxRange(shown) - from))
        // Empty lines and lines made only of a frame say nothing.
        let lines = words.substring(with: whole).components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "│┃║|").union(.whitespaces)) }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
        let text = lines.joined(separator: "\n")
        guard text.count >= least else { return nil }
        return Reading(text: text, goesBeyond: whole.location < shown.location, hasPicture: false)
    }
}
