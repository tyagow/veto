import AppKit
import MiniBoxBrainstorm
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI

/// The one window of Veto: the start page, Ajustes behind its button, and the first steps.
@MainActor
final class SettingsWindow {
    enum Page { case home, settings, welcome }

    @Observable
    final class Stage {
        var page = Page.home
        /// Ajustes was opened from the start page, so closing it goes back there.
        var fromHome = false
    }

    private let home: (Stage) -> VetoHome
    private let content: (SettingsView.Page) -> SettingsView
    let stage = Stage()
    private var window: NSWindow?

    init(home: @escaping (Stage) -> VetoHome, content: @escaping (SettingsView.Page) -> SettingsView) { self.home = home; self.content = content }

    /// The size at text size 1. It grows with the text and always leaves the edges of the display in sight.
    nonisolated static func frame(text: CGFloat, in visible: CGRect) -> CGRect {
        let grow = max(1, text), area = visible.insetBy(dx: 16, dy: 16)
        return MiniBoxWindowLayout.centered(CGSize(width: min(1040 * grow, area.width).rounded(.down), height: min(760 * grow, area.height).rounded(.down)), in: visible)
    }

    /// `part` is the page of Ajustes that somebody asked for. Without one, the page that was open stays.
    func show(_ page: Page = .settings, at part: SettingsView.Page? = nil) {
        let isVisible = window?.isVisible == true
        // Ajustes asked for while the start page is open: esc brings the start page back.
        stage.fromHome = page == .settings && isVisible && stage.page != .welcome && (stage.fromHome || stage.page == .home)
        stage.page = page
        let window = window ?? make()
        self.window = window
        if !isVisible || page == .home || part != nil {
            window.contentView = NSHostingView(rootView: VetoWindowRoot(home: home, settings: content(part ?? .reading), stage: stage))
            MiniBoxWindowDragInstaller.install(on: window)
        }
        // On the display of the pointer: with more than one, a window on another one looks like an app that did not open.
        MiniBoxWindowPolicy.shared.show(window)
        if page == .welcome { place(window.frame) }
    }

    func close() { window?.orderOut(nil) }

    func make() -> NSWindow {
        let window = MiniBoxPlacedWindow(contentRect: CGRect(x: 0, y: 0, width: 1040, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = PresentationHost.name
        MiniBoxWindowShellHost.prepare(window, followSystemAppearance: true)
        self.window = window
        // The policy says when the window needs a place, and it is always the middle of the display.
        MiniBoxWindowPolicy.shared.install(window, minimum: CGSize(width: 860, height: 560)) { [weak self] target, _ in self?.place(target) }
        window.appearance = nil
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        return window
    }

    /// `target` says which display; the size and the place on it are always the same.
    func place(_ target: CGRect) {
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) } ?? MiniBoxWindowPolicy.currentScreen
        guard let window, let visible = screen?.visibleFrame else { return }
        let text = MiniBoxDisplayScale.shared.metrics.room, frame = stage.page == .welcome ? visible : Self.frame(text: text, in: visible)
        window.minSize = CGSize(width: min(860 * text, frame.width), height: min(560 * text, frame.height))
        window.setFrame(frame, display: true)
    }
}

private struct VetoWindowRoot: View {
    let home: (SettingsWindow.Stage) -> VetoHome
    let settings: SettingsView
    let stage: SettingsWindow.Stage

    var body: some View {
        Group {
            switch stage.page {
            case .home: home(stage)
            case .settings: settings
            case .welcome:
                VetoWelcomeSheet(close: { stage.page = .home; settings.close() }, still: settings.look.motion == .still)
            }
        }
        .ignoresSafeArea()
        .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
    }
}

struct SettingsView: View {
    let shortcuts: Shortcuts
    @Bindable var look: PresentationPreferences
    let dot: FloatingDot
    let studio: BrainstormStudio
    let openTemplates: () -> Void
    /// Set when it was opened from the start page.
    var back: (() -> (() -> Void)?) = { nil }

    enum Page: CaseIterable {
        case reading, look, shortcuts, voices, ai, chat, general

        static let groups: [[Page]] = [[.reading, .look, .shortcuts], [.voices, .ai, .chat], [.general]]

        var title: String {
            switch self {
            case .reading: L("Leitura")
            case .look: L("Aparência")
            case .shortcuts: L("Atalhos")
            case .chat: L("Chat")
            case .voices: L("Vozes")
            case .ai: L("IA")
            case .general: L("Geral")
            }
        }
        var symbol: String {
            switch self {
            case .reading: "text.alignleft"
            case .look: "textformat.size"
            case .shortcuts: "keyboard"
            case .chat: "bubble.left.and.bubble.right"
            case .voices: "waveform"
            case .ai: "cpu"
            case .general: "gearshape"
            }
        }

        /// The one above or below in the list. The ends stay where they are.
        func moved(_ step: Int) -> Page {
            let all = Self.allCases, index = all.firstIndex(of: self)! + step
            return all.indices.contains(index) ? all[index] : self
        }
    }

    static let listWidth: CGFloat = 248
    @State var page = Page.reading
    @FocusState private var listFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoProbe) private var probe
    var permission: (VetoPermission) -> Bool = { $0.enabled }

    func close() { if let back = back() { back() } else { NSApp.keyWindow?.performClose(nil) } }

    var body: some View {
        let colors = VetoTrace.palette(scheme)
        GeometryReader { proxy in
            VStack(spacing: 0) {
                VetoContextHeader(L("Ajustes"), back: back() != nil, close: close)
                    .frame(height: 64 * metrics.room)
                    .environment(\.vetoRegion, .header)
                HStack(spacing: 0) {
                    VetoScroll("settings") { list }
                        .frame(width: Self.listWidth * metrics.room)
                        .environment(\.vetoRegion, .left)
                    colors.rule.color.frame(width: 1)
                    VetoScroll("settings.page") {
                        VStack(alignment: .leading, spacing: 32 * metrics.room) { groups }
                            .frame(maxWidth: 800 * metrics.room, alignment: .leading)
                            .padding(28)
                    }
                    .id(page)
                    .environment(\.vetoRegion, .place)
                }
            }
            .environment(\.vetoLayout, VetoSheetLayout(size: proxy.size, form: .pequena, text: metrics.text))
        }
        .background(colors.background.color)
        .foregroundStyle(colors.ink.color)
        .tint(colors.focus.color)
        .vetoMeasurements(probe)
        .onAppear { listFocused = true }
        .onExitCommand(perform: close)
    }

    // MARK: The list

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Page.groups, id: \.self) { group in
                if group != Page.groups.first {
                    VetoTrace.palette(scheme).rule.color.frame(height: 1).padding(.horizontal, 12).padding(.vertical, 8)
                }
                ForEach(group, id: \.self, content: item)
            }
        }
        .padding(12)
        .focusable().focusEffectDisabled().focused($listFocused)
        .onMoveCommand { direction in
            switch direction {
            case .up: page = page.moved(-1)
            case .down: page = page.moved(1)
            default: break
            }
        }
    }

    private func item(_ item: Page) -> some View {
        let colors = VetoTrace.palette(scheme), isOn = item == page
        return Button { page = item; listFocused = true } label: {
            let title = Text(verbatim: item.title)
            HStack(spacing: 10) {
                Image(systemName: item.symbol).vetoIcon(16 * metrics.room, weight: .medium)
                    .foregroundStyle(isOn ? colors.focus.color : colors.quiet.color)
                    .frame(width: 24 * metrics.room)
                VetoText(title, role: .secondary, id: "page." + item.title, weight: isOn ? .semibold : .regular).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: max(44, 40 * metrics.room), alignment: .leading)
        }
        .buttonStyle(SettingsListFace(isOn: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: The pages

    @ViewBuilder private var groups: some View {
        switch page {
        case .reading:
            ReadingGroups(look: look, shortcuts: shortcuts)
        case .look:
            LookGroups(look: look)
        case .shortcuts:
            ShortcutGroup(shortcuts: shortcuts)
        case .voices:
            ReadingVoiceGroup()
            StudioVoiceGroup(studio: studio)
        case .ai: AIOrderGroup()
        case .chat:
            ChatGroup(openTemplates: openTemplates)
            MemoryGroup()
        case .general:
            GeneralGroup(dot: dot)
            PermissionGroup(allowed: permission)
        }
    }
}

private struct SettingsListFace: ButtonStyle {
    let isOn: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control)
        configuration.label
            .background(isOn ? colors.focus.color.opacity(0.16) : colors.ink.color.opacity(hover || configuration.isPressed ? 0.06 : 0), in: shape)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}
