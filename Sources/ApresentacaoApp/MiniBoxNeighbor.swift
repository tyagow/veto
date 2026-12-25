import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import ServiceManagement

/// MiniBox on the same Mac. Both apps are the same core, so they have the same settings.
@MainActor
enum MiniBoxNeighbor {
    static let bundleID = "com.tiago.minibox"
    static let routesKey = "minibox.prism.routingTable"
    private static let copiedKey = "apresentacao.importedFromVeto"

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    /// The same copy the link talks to. A build folder may have an older MiniBox, and that one says it still has the Chat.
    static var url: URL? { MiniBoxAppLink.installed(MiniBoxAppLink.miniBox) }

    /// The name a person sees on the neighbor: the one its own bundle says, so a rename there needs no change here.
    static var name: String { name(of: url) }

    static func name(of app: URL?) -> String {
        let info = app.flatMap { NSDictionary(contentsOf: $0.appending(path: "Contents/Info.plist")) }
        return (info?["CFBundleDisplayName"] ?? info?["CFBundleName"]) as? String ?? "MiniBox"
    }

    /// MiniBox gave the Chat, the Refinar and the presentation to this app, and its bundle says so. Their keys are free also while
    /// it is open. A MiniBox from before that still answers to them.
    static func hasChat(in app: URL? = url) -> Bool {
        let info = app.flatMap { NSDictionary(contentsOf: $0.appending(path: "Contents/Info.plist")) }
        return info?["ChatIsInVeto"] as? Bool != true
    }

    static var defaults: UserDefaults? { UserDefaults(suiteName: bundleID) }

    /// The shortcuts MiniBox answers to. When both apps are open, it keeps them: one press must never open two stages.
    static func shortcuts(in saved: UserDefaults, hasChat: Bool = hasChat()) -> Set<HotkeyDescriptor> {
        var found = Set<HotkeyDescriptor>()
        let cleared = Set(saved.stringArray(forKey: "minibox.clearedHotkeys") ?? [])
        if let data = saved.data(forKey: "minibox.customHotkeys"),
           let custom = try? JSONDecoder().decode([String: HotkeyDescriptor].self, from: data) {
            found.formUnion(custom.filter { !cleared.contains($0.key) && (hasChat || !movedHere($0.key)) }.values)
        }
        let off = Set(saved.stringArray(forKey: "minibox.disabledAppIDs") ?? [])
        for action in ShortcutAction.allCases {
            guard let its = action.inMiniBox, hasChat || its.app.isEmpty, !off.contains(its.app),
                  let keys = MiniAppRegistry.persistedHotkey(forActionID: its.action, defaultHotkey: action.standard, defaults: saved) else { continue }
            found.insert(keys)
        }
        return found
    }

    /// An old choice of keys for something that is in this app now.
    private static func movedHere(_ action: String) -> Bool { ["prism", "refine"].contains { action == $0 || action.hasPrefix($0 + ".") } }

    /// Every shared part reads its settings from here: text size, transparency, look, voice and the private AI. What the
    /// MiniBox has saved counts in this app too, also when it changes later. Nothing is copied.
    static func share(with own: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier, from other: String = bundleID) {
        // The first version kept copies, and a copy would hide the setting of MiniBox.
        if own.bool(forKey: copiedKey) {
            for key in domain.flatMap({ own.persistentDomain(forName: $0) })?.keys.filter({ $0.hasPrefix("minibox.") }) ?? [] { own.removeObject(forKey: key) }
            own.removeObject(forKey: copiedKey)
        }
        own.addSuite(named: other)
    }
}

/// The Chat, the Refinar and their shortcuts were in MiniBox, which opens with the Mac. After they moved here, they must still be
/// there after a restart. This happens one time, and only next to a MiniBox that gave them away: on another Mac the person decides.
@MainActor
enum LoginStart {
    static let doneKey = "apresentacao.opensAtLogin.followed"

    @discardableResult
    static func follow(_ miniBox: URL?, in own: UserDefaults = .standard, isOn: () -> Bool = { SMAppService.mainApp.status == .enabled },
                       turnOn: () throws -> Void = { try SMAppService.mainApp.register() }) -> Bool {
        guard miniBox != nil, !MiniBoxNeighbor.hasChat(in: miniBox), !own.bool(forKey: doneKey) else { return false }
        if !isOn() { do { try turnOn() } catch { return false } }
        own.set(true, forKey: doneKey)
        return true
    }
}
