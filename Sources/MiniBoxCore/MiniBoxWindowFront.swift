import AppKit

@MainActor
public extension NSWindow {
    /// Shows this window on the desktop that the user looks at, also over an app in full screen.
    ///
    /// When an app becomes active, macOS goes to the desktop of its windows. MiniBox must never move the user to
    /// another desktop, so the window detaches from any old Space, joins the active Space just while activating,
    /// and unpins right after so it stays on this Space wherever the user leaves or drags it.
    func showHere(restoreFullScreenPrimary: Bool = false) {
        let wasOffSpace = isVisible && !isOnActiveSpace
        if isMiniaturized { deminiaturize(nil) }
        if wasOffSpace || (isVisible && !isOnActiveSpace) { orderOut(nil) }
        let keepEverySpace = collectionBehavior.contains(.canJoinAllSpaces)
        prepareForCurrentSpace()
        if !keepEverySpace {
            collectionBehavior.remove(.moveToActiveSpace)
            collectionBehavior.insert(.canJoinAllSpaces)
        }
        orderFrontRegardless()
        makeMain()
        makeKey()
        NSApp?.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        if !keepEverySpace {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.collectionBehavior.remove([.canJoinAllSpaces, .moveToActiveSpace])
                if restoreFullScreenPrimary {
                    self.collectionBehavior.remove([.fullScreenAuxiliary, .fullScreenNone, .fullScreenDisallowsTiling])
                    self.collectionBehavior.insert([.fullScreenPrimary, .fullScreenAllowsTiling])
                } else {
                    self.collectionBehavior.remove([.fullScreenPrimary, .fullScreenNone])
                    self.collectionBehavior.insert(.fullScreenAuxiliary)
                }
            }
        }
    }

    /// Shows a window or non-activating panel strictly on the currently active Space (including over native Full-Screen
    /// Spaces) WITHOUT calling `NSApp.activate`, preventing macOS from ever switching back to another desktop Space.
    func showInActiveSpaceWithoutSwitching(
        level targetLevel: NSWindow.Level? = nil,
        keepEverySpace: Bool = false,
        ignoresCycle: Bool = false,
        claimKey: Bool = true
    ) {
        if isMiniaturized { deminiaturize(nil) }
        if isVisible && !isOnActiveSpace { orderOut(nil) }
        collectionBehavior.remove([.fullScreenPrimary, .managed, .fullScreenNone, .fullScreenDisallowsTiling])
        if keepEverySpace {
            collectionBehavior.remove(.moveToActiveSpace)
            collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
        } else {
            collectionBehavior.remove(.canJoinAllSpaces)
            collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary, .fullScreenAllowsTiling])
        }
        if ignoresCycle {
            collectionBehavior.insert(.ignoresCycle)
        }
        if let targetLevel {
            self.level = targetLevel
        }
        orderFrontRegardless()
        if claimKey {
            makeKey()
        }
        if !keepEverySpace {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible else { return }
                self.collectionBehavior.remove(.moveToActiveSpace)
                self.collectionBehavior.insert(.fullScreenAuxiliary)
            }
        }
    }

    internal func prepareForCurrentSpace() {
        if !collectionBehavior.contains(.canJoinAllSpaces) {
            collectionBehavior.remove([.fullScreenPrimary, .managed])
            collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
        }
    }
}

/// Forwards standard macOS text editing shortcuts (`⌘C`/`⌘V`/`⌘X`/`⌘A`/`⌘Z`/`⇧⌘Z`) inside non-activating
/// panels when `NSApp` intentionally avoids becoming active (so full-screen Spaces never switch).
@MainActor
public enum MiniBoxNonActivatingKeyHelper {
    public static func handleStandardEditShortcut(_ event: NSEvent, from window: NSWindow) -> Bool {
        guard NSApp?.isActive != true, event.type == .keyDown else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if mods == .command {
            switch chars {
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: window)
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: window)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: window)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: window)
            case "z": return NSApp.sendAction(Selector(("undo:")), to: nil, from: window)
            default: return false
            }
        }
        if mods == [.command, .shift], chars == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: window)
        }
        return false
    }
}
