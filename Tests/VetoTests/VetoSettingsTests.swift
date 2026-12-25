import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import ApresentacaoApp
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import MiniBoxBrainstorm

@MainActor
struct VetoSettingsTests {
    @Test func localColor() throws {
        let domain = "com.tiago.minibox"
        let key = "minibox.veto.cor"
        let defaults = UserDefaults.standard
        let prior = defaults.object(forKey: key)
        let shared = defaults.persistentDomain(forName: domain)?[key] as? String
        defer { defaults.set(prior, forKey: key) }
        for color in VetoColor.allCases {
            VetoColor.current = color
            #expect(defaults.string(forKey: key) == color.rawValue && VetoColor.current == color)
            #expect(defaults.persistentDomain(forName: domain)?[key] as? String == shared)
        }
    }

    @Test func windowIsNotTheWholeDisplay() {
        for visible in [CGRect(x: 0, y: 0, width: 1512, height: 944), CGRect(x: -2560, y: 300, width: 2560, height: 1415), CGRect(x: 0, y: 0, width: 1080, height: 1890)] {
            for text in [CGFloat(0.8), 1, 1.44, 2] {
                let frame = SettingsWindow.frame(text: text, in: visible)
                #expect(visible.insetBy(dx: 8, dy: 8).contains(frame))
                #expect(abs(frame.midX - visible.midX) <= 1 && abs(frame.midY - visible.midY) <= 1)
            }
        }
        #expect(SettingsWindow.frame(text: 1, in: CGRect(x: 0, y: 0, width: 1512, height: 944)).size == CGSize(width: 1040, height: 760))
        #expect(SettingsWindow.frame(text: 1.25, in: CGRect(x: 0, y: 0, width: 2560, height: 1415)).size == CGSize(width: 1300, height: 950))
    }

    /// The window is made and placed, and never shown.
    @Test func windowFollowsTheMacAndStaysInTheMiddle() throws {
        let stage = SettingsStage()
        defer { stage.end() }
        let settings = SettingsWindow(home: { _ in VetoHome(recent: []) }) { stage.view($0) }, window = settings.make()
        #expect(window.appearance == nil, "the choice of light or dark reaches this window")
        for screen in NSScreen.screens {
            settings.place(CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 10, height: 10))
            #expect(screen.visibleFrame.contains(window.frame) && window.frame != screen.visibleFrame)
            #expect(abs(window.frame.midX - screen.visibleFrame.midX) <= 1)
        }
        #expect(!window.isVisible)
    }

    @Test func arrowsWalkTheWholeList() {
        let pages = SettingsView.Page.allCases
        #expect(SettingsView.Page.groups.flatMap { $0 } == pages)
        #expect(Set(pages.map(\.title)).count == pages.count)
        for page in pages { #expect(NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil) != nil, "\(page.symbol)") }
        var walked = [SettingsView.Page.reading]
        while let last = walked.last, last.moved(1) != last { walked.append(last.moved(1)) }
        #expect(walked == pages && pages[0].moved(-1) == pages[0])
    }

    @Test func wordsOnControlsAreReadable() {
        for scheme in [ColorScheme.light, .dark] {
            let colors = VetoTrace.palette(scheme), fill = scheme == .dark ? colors.rule : colors.background
            for ink in [colors.ink, colors.quiet] { #expect(MiniBoxTheme.wcagContrastRatio(ink, fill) >= 4.5) }
            #expect(MiniBoxTheme.wcagContrastRatio(colors.bars, colors.place) >= 3)
        }
    }

    @Test func oneCapForEachKey() {
        #expect(SettingsKeys.caps(ShortcutAction.screen.standard!) == ["⌥", "⇧", "P"])
        #expect(SettingsKeys.caps(HotkeyDescriptor(keyCode: UInt16(kVK_Space), modifierFlags: [.control, .command])).count == 3)
    }
}

/// Everything Ajustes needs, with preferences of its own: no test changes a choice of the person.
@MainActor
private final class SettingsStage {
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let look: PresentationPreferences
    let shortcuts: Shortcuts
    let dot: FloatingDot
    let studio: BrainstormStudio

    init(shortcuts changes: [ShortcutAction: HotkeyDescriptor?] = [:]) {
        defaults = UserDefaults(suiteName: suite)!
        if !changes.isEmpty {
            let keys = ShortcutAction.allCases.compactMap { action in (changes[action] ?? action.standard).map { (action.rawValue, $0) } }
            defaults.set(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: keys)), forKey: "apresentacao.shortcuts")
            defaults.set(ShortcutAction.allCases.map(\.rawValue), forKey: "apresentacao.shortcuts.known")
        }
        look = PresentationPreferences(defaults: defaults)
        shortcuts = Shortcuts(defaults: defaults, taken: { [] }, run: { _ in })
        dot = FloatingDot(defaults: defaults, miniBox: nil, actions: { [] })
        studio = BrainstormStudio(preferences: look)
    }

    func end() { defaults.removePersistentDomain(forName: suite) }

    func view(_ page: SettingsView.Page) -> SettingsView {
        SettingsView(shortcuts: shortcuts, look: look, dot: dot, studio: studio, openTemplates: {}, page: page, permission: { $0 != .microphone })
    }

    func window(_ page: SettingsView.Page, screen: CGSize, scale: CGFloat, dark: Bool) -> VetoTestWindow {
        let visible = CGRect(x: 0, y: 0, width: screen.width, height: screen.height - 38)
        return VetoTestWindow(view(page), screen: screen, form: .pequena, scale: scale, dark: dark, size: SettingsWindow.frame(text: scale, in: visible).size)
    }
}

private extension VetoScreen {
    var settings: SettingsView.Page? {
        switch self {
        case .ajustesLeitura: .reading
        case .ajustesAparencia: .look
        case .ajustesAtalhos: .shortcuts
        case .ajustesChat: .chat
        case .ajustesVozes: .voices
        case .ajustesIa: .ai
        case .ajustesGeral: .general
        default: nil
        }
    }
}

extension VetoShiftTests {
    @Test func settingsArrowKeys() throws {
        let stage = SettingsStage()
        defer { stage.end() }
        let window = stage.window(.reading, screen: CGSize(width: 1512, height: 982), scale: 1, dark: true)
        defer { window.window.contentView = nil }
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.1)); window.host.layoutSubtreeIfNeeded() }
        func press(_ key: Int, _ character: Int) throws {
            let text = String(UnicodeScalar(UInt32(character))!)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(key)))
            window.window.sendEvent(event)
            settle()
        }
        func shows(_ group: String) -> Bool { window.log.samples.keys.contains { $0.contains("group." + group) } }
        settle()
        #expect(shows("Como o Veto lê"))
        try press(kVK_DownArrow, NSDownArrowFunctionKey)
        #expect(shows("Em todo o Veto"))
        try press(kVK_UpArrow, NSUpArrowFunctionKey)
        #expect(shows("Como o Veto lê"))
    }

    @Test func settingsPages() async throws {
        let stage = SettingsStage()
        defer { stage.end() }
        #expect(Set(VetoScreen.allCases.compactMap(\.settings)) == Set(SettingsView.Page.allCases))
        for screen in VetoScreen.allCases {
            guard let page = screen.settings else { continue }
            for (w, h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let window = stage.window(page, screen: CGSize(width: w, height: h), scale: scale, dark: dark)
                            defer { window.window.contentView = nil }
                            try window.photo(screen.rawValue)
                            let bounds = window.host.bounds.insetBy(dx: -0.5, dy: -0.5), side = SettingsView.listWidth * scale
                            #expect(window.log.samples.count > 15)
                            for (id, sample) in window.log.samples where sample.role != nil {
                                #expect(sample.frame.minX >= bounds.minX && sample.frame.maxX <= bounds.maxX, "\(window.folder) \(id) \(sample.frame)")
                                if sample.region == .left { #expect(sample.frame.maxX <= side, "\(id)") }
                                if sample.region == .place { #expect(sample.frame.minX >= side, "\(id)") }
                            }
                        }
                        await Task.yield()
                    }
                }
            }
        }
    }

    @Test func settingsCloudSwitch() {
        let stage = SettingsStage()
        defer { stage.end() }
        let window = stage.window(.ai, screen: CGSize(width: 1512, height: 982), scale: 1, dark: true)
        defer { window.window.contentView = nil }
        window.host.layoutSubtreeIfNeeded()
        #expect(window.log.samples.keys.contains { $0.contains(MiniBoxAIFallbackStore.title + ".detail") })
    }

    /// A new value stays in its place: no row, title or control moves.
    @Test func settingsValuesDoNotMoveTheRows() throws {
        let stage = SettingsStage(), look = stage.look
        defer { stage.end() }
        var compared = 0
        func check(_ page: SettingsView.Page, _ changes: [() -> Void]) throws {
            let window = stage.window(page, screen: CGSize(width: 1512, height: 982), scale: 1, dark: true)
            defer { window.window.contentView = nil }
            window.host.layoutSubtreeIfNeeded()
            let before = window.log.samples
            for change in changes {
                change()
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                window.host.layoutSubtreeIfNeeded()
                for (id, sample) in window.log.samples {
                    guard let old = before[id], !id.contains(".other"), !id.contains(".option") else { continue }
                    compared += 1
                    #expect(abs(old.frame.minY - sample.frame.minY) <= 0.5, "\(id) \(old.frame) → \(sample.frame)")
                    if !id.contains("step.value") { #expect(abs(old.frame.minX - sample.frame.minX) <= 0.5, "\(id) \(old.frame) → \(sample.frame)") }
                }
            }
        }
        try check(.reading, PresentationPreferences.Form.allCases.map { form in { look.form = form } } + ReadingStyle.builtins.map { style in { look.defaultStyle = style } }
            + PresentationOnline.Level.allCases.map { level in { look.onlineLevel = level } } + [{ look.readsAloud.toggle() }, { look.advances.toggle() }])
        try check(.look, PresentationPreferences.Place.allCases.map { place in { look.place = place } } + PresentationPreferences.Motion.allCases.map { motion in { look.motion = motion } }
            + PresentationPreferences.Colors.allCases.map { colors in { look.colors = colors } } + [{ look.stepText(-2) }, { look.stepText(9) }, { look.reset() }])
        #expect(compared > 100)
    }

    /// Read from the saved choice, so no shortcut of this Mac is taken by the test.
    @Test func settingsShortcutsKeepTheirPlace() throws {
        let plain = SettingsStage(), changed = SettingsStage(shortcuts: [.studio: nil, .listen: HotkeyDescriptor(keyCode: UInt16(kVK_ANSI_J), modifierFlags: [.command, .option])])
        defer { plain.end(); changed.end() }
        let screen = CGSize(width: 1512, height: 982)
        let a = plain.window(.shortcuts, screen: screen, scale: 1, dark: true), b = changed.window(.shortcuts, screen: screen, scale: 1, dark: true)
        defer { a.window.contentView = nil; b.window.contentView = nil }
        try b.photo("ajustes-atalhos-mudados")
        var compared = 0
        for action in ShortcutAction.common {
            let samples = [a, b].map { window in window.log.samples.first { $0.key.contains(".\(action.title).") && !$0.key.contains(".detail") }?.value }
            guard let first = samples[0], let second = samples[1] else { Issue.record("\(action.title)"); continue }
            #expect(first.frame == second.frame, "\(action.title)")
            compared += 1
        }
        #expect(compared == ShortcutAction.common.count)
        // The rare ones wait behind a button.
        #expect(!a.log.samples.keys.contains { $0.contains(".\(ShortcutAction.pause.title).") })
    }

    /// What only shows after a click: the form of a new style and a shortcut that waits for its keys.
    @Test func settingsPartsAfterAClick() throws {
        let stage = SettingsStage()
        defer { stage.end() }
        stage.look.saveStyle(ReadingStyle(name: "Reuniões", depth: .short, instructions: "Priorize decisões."), replacing: nil)
        // The end of the long pages, which the window shows only after a scroll. The groups of the other ways to show come with them.
        stage.look.form = .farol
        for screen in [VetoScreen.ajustesLeitura, .ajustesAparencia, .ajustesAtalhos] {
            let window = VetoTestWindow(stage.view(screen.settings!), screen: CGSize(width: 1512, height: 982), form: .pequena, scale: 1, dark: true,
                                        size: CGSize(width: 1040, height: 1700))
            defer { window.window.contentView = nil }
            try window.photo(screen.rawValue + "-inteira")
        }
        for dark in [false, true] {
            for scale in [CGFloat(1), 1.44] {
                let colors = VetoTrace.palette(dark ? .dark : .light), keys = ShortcutAction.screen.standard
                let view = VStack(alignment: .leading, spacing: 32) {
                    ReadingStylesGroup(look: stage.look, editing: true)
                    ReadingStylesGroup(look: stage.look)
                    HStack {
                        Button {} label: { ShortcutWords(keys: keys, isRecording: false) }.buttonStyle(SettingsFace(kind: .bare))
                        Button {} label: { ShortcutWords(keys: keys, isRecording: true) }.buttonStyle(SettingsFace(kind: .bare, isActive: true))
                        Button {} label: { ShortcutWords(keys: nil, isRecording: false) }.buttonStyle(SettingsFace())
                    }
                }
                .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(colors.ink.color).background(colors.background.color).vetoMeasurements(nil)
                let window = VetoTestWindow(view, screen: CGSize(width: 1512, height: 982), form: .pequena, scale: scale, dark: dark,
                                            size: CGSize(width: 790 * scale, height: 900 * scale))
                defer { window.window.contentView = nil }
                try window.photo("ajustes-depois-do-clique")
            }
        }
    }

    @Test func welcomeSheets() async throws {
        for screen in [VetoScreen.comecar, .comecarLigada, .comecarNegada] {
            let view = VetoWelcomeSheet(close: {}, allowed: { screen != .comecar && $0 == .screen },
                                        selected: screen == .comecar ? .screen : .field, asked: screen == .comecarNegada ? [.field] : [])
            for (w, h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let window = VetoTestWindow(view, screen: CGSize(width: w, height: h), form: .cheia, scale: scale, dark: dark)
                            defer { window.window.contentView = nil }
                            try window.transition { _ in }
                            try window.photo(screen.rawValue)
                            #expect(window.comparisons > 0)
                        }
                        await Task.yield()
                    }
                }
            }
        }
    }
}
