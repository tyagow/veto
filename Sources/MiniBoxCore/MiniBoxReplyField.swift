import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// The field of another app where an answer belongs: the message box of a chat, the body of an e-mail, the line of a
/// terminal. It is found through Accessibility, and the text is only written there. Nothing is ever sent.
@MainActor
public final class MiniBoxReplyField {
    /// What is known about a field before choosing one. Roles, names and places only, never what is written in it.
    public struct Candidate: Equatable, Sendable {
        public var role, subrole, name: String
        public var frame: CGRect
        public var isFocused: Bool

        public init(role: String, subrole: String = "", name: String = "", frame: CGRect, isFocused: Bool = false) {
            self.role = role; self.subrole = subrole; self.name = name; self.frame = frame; self.isFocused = isFocused
        }
    }

    private struct Element: @unchecked Sendable { let value: AXUIElement }

    public let appName: String
    package let pid: pid_t
    package var isAvailable: Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element.value, &owner) == .success && owner == pid
            && Self.attribute(element.value, kAXRoleAttribute) != nil
    }
    package var previousText: String { Self.attribute(element.value, kAXValueAttribute) as? String ?? "" }
    /// The name to show: "T3 Code (Beta)" is "T3 Code" to who uses it.
    package var shortName: String { appName.replacing(/\s*\([^)]*\)$/, with: "") }
    /// Nobody wrote in it yet. A field that does not say what it has counts as written.
    package var isEmpty: Bool {
        guard let value = Self.attribute(element.value, kAXValueAttribute) as? String else { return false }
        return Self.isBlank(value, placeholder: Self.attribute(element.value, "AXPlaceholderValue") as? String)
    }
    nonisolated static func isBlank(_ value: String, placeholder: String?) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value == placeholder?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private let element: Element
    /// The browser was asked to describe its page. It is told to stop when the field is no longer needed.
    private let wokePage: Bool

    private init(appName: String, pid: pid_t, element: Element, wokePage: Bool) {
        self.appName = appName; self.pid = pid; self.element = element; self.wokePage = wokePage
    }

    // MARK: Choosing

    /// The field a person would answer in. Nil when none of them looks like one: a wrong field is worse than no field.
    public nonisolated static func best(_ candidates: [Candidate], window: CGRect, near pointer: CGPoint? = nil) -> Int? {
        func score(_ field: Candidate) -> Double? {
            let name = field.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            func says(_ words: [String]) -> Bool { words.contains { name.contains($0) } }
            guard field.subrole != "AXSecureTextField", field.subrole != "AXSearchField", field.role != "AXSearchField",
                  field.frame.width >= 120, field.frame.height >= 12,
                  !says(["search", "busca", "pesquis", "address", "endereco", "url", "assunto", "subject", "password", "senha"]) else { return nil }
            let isArea = field.role == "AXTextArea"
            let isNamed = says(["message", "mensagem", "reply", "respon", "comment", "coment", "escrev", "write", "ask ", "pergunt", "prompt", "digite", "type a"])
            // An unnamed field counts only when the cursor was there, or when it is a box of text and not the page itself.
            guard field.isFocused || isNamed || isArea && field.frame.height < window.height * 0.6 else { return nil }
            var total = (field.isFocused ? 100 : 0) + (isNamed ? 60 : 0) + (isArea ? 30 : 0) as Double
            if window.height > 0 { total += 20 * Double(min(1, max(0, (field.frame.midY - window.minY) / window.height))) }
            // A thread beside a channel: the answer goes below what was selected.
            if let pointer, (field.frame.minX...field.frame.maxX).contains(pointer.x) { total += 40 }
            return total
        }
        return candidates.indices.compactMap { index in score(candidates[index]).map { (index, $0) } }.max { $0.1 < $1.1 }?.0
    }

    // MARK: Finding

    /// Looks for the field in the window the user works in. `pointer` is in AppKit coordinates.
    public static func find(in app: NSRunningApplication, near pointer: CGPoint) async -> MiniBoxReplyField? {
        guard !MiniBoxTextBridge.isRunningUnderTests, AXIsProcessTrusted(), !app.isTerminated, app != .current, !MiniBoxTextBridge.isSecretApp(app) else { return nil }
        let pid = app.processIdentifier, top = NSScreen.screens.first?.frame.maxY ?? 0, at = CGPoint(x: pointer.x, y: top - pointer.y)
        let found = await Task.detached(priority: .userInitiated) { () -> (Element, Bool)? in
            if let element = search(pid, near: at) { return (element, false) }
            // Chromium and Electron describe the page only to who asks, and need a moment for it.
            let root = AXUIElementCreateApplication(pid), key = wakeKey as CFString
            AXUIElementSetMessagingTimeout(root, 0.4)
            let electron = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
            let browser = !electron && (attribute(root, wakeKey) as? Bool) != true && AXUIElementSetAttributeValue(root, key, kCFBooleanTrue) == .success
            guard electron || browser else { return nil }
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(400))
                if let element = search(pid, near: at) { return (element, browser) }
            }
            if browser { AXUIElementSetAttributeValue(root, key, kCFBooleanFalse) }
            return nil
        }.value
        return found.map { MiniBoxReplyField(appName: app.localizedName ?? "", pid: pid, element: $0.0, wokePage: $0.1) }
    }

    private nonisolated static let wakeKey = "AXEnhancedUserInterface"

    private nonisolated static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private nonisolated static func isElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private nonisolated static func search(_ pid: pid_t, near pointer: CGPoint) -> Element? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard let window = isElement(attribute(app, kAXFocusedWindowAttribute)) else { return nil }
        let focused = isElement(attribute(app, kAXFocusedUIElementAttribute)), space = frame(window) ?? .zero
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
        // These never hold a field, and asking them costs time.
        let leaves: Set<String> = ["AXStaticText", "AXImage", "AXButton", "AXLink", "AXMenuBar", "AXMenu", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXScrollBar", "AXHeading"]
        var queue = [window], next = 0, fields: [(Candidate, AXUIElement)] = []
        let end = Date().addingTimeInterval(1.5)
        while next < queue.count, next < 6_000, Date() < end {
            let element = queue[next]
            next += 1
            AXUIElementSetMessagingTimeout(element, 0.25)
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                  let read = values as? [AnyObject], read.count == 5, let role = read[0] as? String else { continue }
            if ["AXTextArea", "AXTextField", "AXComboBox"].contains(role) {
                let isFocused = focused.map { CFEqual($0, element) } ?? false
                if canType(element, role), let box = rect(read[2], read[3]) {
                    let name = [kAXDescriptionAttribute, kAXTitleAttribute, "AXPlaceholderValue"].compactMap { attribute(element, $0) as? String }.joined(separator: " ")
                    fields.append((Candidate(role: role, subrole: read[1] as? String ?? "", name: String(name.prefix(160)), frame: box, isFocused: isFocused), element))
                }
            } else if !leaves.contains(role), let children = read[4] as? [AXUIElement] {
                queue += children
            }
        }
        return best(fields.map(\.0), window: space, near: pointer).map { Element(value: fields[$0].1) }
    }

    private nonisolated static func canType(_ element: AXUIElement, _ role: String) -> Bool {
        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue { return true }
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success && settable.boolValue && role == "AXTextArea"
    }

    private nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute) else { return nil }
        return rect(position, size)
    }

    private nonisolated static func rect(_ position: AnyObject, _ size: AnyObject) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var box = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &box.origin), AXValueGetValue(size as! AXValue, .cgSize, &box.size) else { return nil }
        return box
    }

    // MARK: Writing

    /// Puts the text at the cursor of the field. The text also stays on the clipboard, so nothing is lost when the app
    /// does not take it. False means: copied, but not written.
    public func write(_ text: String, hide: () -> Void) async -> Bool {
        MiniBoxTextBridge.copyToClipboard(text)
        hide()
        return await paste()
    }

    /// Leaves a draft in the field, only when it is empty and its app is the one in front. The clipboard comes back as it was.
    /// False means: nothing was written.
    package func leave(_ text: String) async -> Bool {
        guard isAvailable, isEmpty, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let kept = MiniBoxPasteboardCopy() else { return false }
        let count = MiniBoxPasteboardCopy.lend(text)
        defer { kept.restore(ifStill: count) }
        guard await paste() else { return false }
        // The app reads the clipboard a moment after the keys: it goes back only when the words are in the field.
        for _ in 0..<50 {
            if !isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return false
    }

    /// Puts the text in the place of all that is in the field, or of what is selected in it. The clipboard comes back as it was, and ⌘Z in the app
    /// brings the old text back. `isRight` is asked when the app is in front, before anything is touched. False means: the new text was not seen in the field.
    package func swap(_ text: String, onlySelection: Bool = false, ifStill isRight: @MainActor () -> Bool = { true }) async -> Bool {
        guard isAvailable, let kept = MiniBoxPasteboardCopy(), await reach(), isRight() else { return false }
        if !onlySelection, !isEmpty {
            MiniBoxTextBridge.postSyntheticKey(CGKeyCode(kVK_ANSI_A))
            try? await Task.sleep(for: .milliseconds(60))
        }
        // Between the two keys the person may have gone elsewhere, and there it would erase something else.
        guard hasCursor, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        let count = MiniBoxPasteboardCopy.lend(text)
        defer { kept.restore(ifStill: count) }
        guard MiniBoxTextBridge.postSyntheticKey(CGKeyCode(kVK_ANSI_V)) else { return false }
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(30))
            if Self.holds(previousText, text) { return true }
        }
        return false
    }

    /// The field may draw a list or a break in its own way: only the letters are compared.
    package nonisolated static func holds(_ value: String, _ text: String) -> Bool {
        func letters(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let wanted = letters(text)
        return !wanted.isEmpty && letters(value).contains(wanted.prefix(60))
    }

    private func paste() async -> Bool {
        guard await reach() else { return false }
        if hasSelection {
            // What was selected is what is being answered: it stays.
            MiniBoxTextBridge.postSyntheticKey(CGKeyCode(kVK_RightArrow), flags: [])
            try? await Task.sleep(for: .milliseconds(40))
        }
        return MiniBoxTextBridge.postSyntheticKey(CGKeyCode(kVK_ANSI_V))
    }

    /// Its app in front, and the cursor in it.
    private func reach() async -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        _ = app.activate(options: [])
        for _ in 0..<20 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { try? await Task.sleep(for: .milliseconds(25)) }
        // The keys of the shortcut must be up, or the app gets another one.
        for _ in 0..<40 where !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskAlternate, .maskShift, .maskControl, .maskCommand]) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let target = element.value
        if !hasCursor { AXUIElementSetAttributeValue(target, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
        for _ in 0..<12 where !hasCursor { try? await Task.sleep(for: .milliseconds(30)) }
        return hasCursor && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private var hasCursor: Bool {
        if Self.attribute(element.value, kAXFocusedAttribute) as? Bool == true { return true }
        let app = AXUIElementCreateApplication(pid)
        return Self.isElement(Self.attribute(app, kAXFocusedUIElementAttribute)).map { CFEqual($0, element.value) } ?? false
    }

    private var hasSelection: Bool {
        guard let value = Self.attribute(element.value, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) && range.length > 0
    }

    /// The field is not needed any more.
    public func release() {
        guard wokePage else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), Self.wakeKey as CFString, kCFBooleanFalse)
    }
}
