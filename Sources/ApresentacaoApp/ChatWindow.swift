import AppKit
import MiniBoxCore
import MiniBoxPresentation
import PrismTool
import SwiftUI

/// The Chat of MiniBox in a window of this app: the same module, the same frame and the same conversations.
@MainActor
final class ChatWindow {
    let app: PrismMiniApp
    private let shell: MiniBoxShellWindow

    init(presentation: PresentationLauncher, openSettings: @escaping () -> Void) {
        let app = PrismMiniApp(presentation: presentation, hasImageStudio: false)
        self.app = app
        shell = MiniBoxShellWindow(title: L("Chat"), key: "apresentacao.chat") { AnyView(ChatWindowView(app: app, openSettings: openSettings)) }
        app.onOpenMainWindow = { [weak self] in self?.show() }
        // A click in another app never closes the quick answer: only the person does.
        app.keepsCardOpen = true
    }

    private let place = VetoPlace("chat")

    var window: NSWindow? { shell.window }
    func show() {
        let screen = MiniBoxWindowPolicy.currentScreen
        let wasOpen = window?.isVisible == true && window?.screen == screen && window?.isOnActiveSpace == true, before = window
        // Read first: showing the window already moves it, and the new place would be kept.
        let kept = screen.flatMap { place.frame(on: $0.visibleFrame, minimum: MiniBoxShellWindow.minimum) }
        shell.show()
        if let window, window !== before { follow(window) }
        window?.appearance = nil
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(button)?.isHidden = true
        }
        if !wasOpen, let screen { window?.setFrame(kept ?? screen.visibleFrame, display: true) }
    }

    /// It stays where it is let go, also when a part of it is off the display.
    private func follow(_ window: NSWindow) {
        MiniBoxWindowPolicy.shared.letGo(window, follow: place.follow)
        MiniBoxWindowDragInstaller.install(on: window, policy: place.dragging())
    }
}

struct ChatWindowView: View {
    let app: PrismMiniApp
    let openSettings: () -> Void

    var body: some View {
        app.vetoChat(settings: openSettings).ignoresSafeArea()
            .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
    }
}

/// A copy of the conversations, made one time before this app writes in them.
enum ConversationBackup {
    private static let madeKey = "apresentacao.chat.backup"

    /// False when there are conversations and the copy did not work. Then the Chat stays closed: nothing is at risk.
    static func make(of conversations: URL = PrismSessionStore.defaultRootDirectory, in folder: URL = .applicationSupportDirectory.appending(path: "Veto-backups"),
                     defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let files = FileManager.default
        if let made = defaults.string(forKey: madeKey), files.fileExists(atPath: made) { return true }
        guard files.fileExists(atPath: conversations.path) else { return true }
        let day = now.formatted(.iso8601.year().month().day()), copy = folder.appending(path: "Conversas-\(day)-\(Int(now.timeIntervalSince1970))")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: conversations, to: copy)
        } catch { return false }
        defaults.set(copy.path, forKey: madeKey)
        return true
    }
}
