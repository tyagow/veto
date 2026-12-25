import AppKit
import MiniBoxCore
import MiniBoxPresentation
import SwiftUI
import UniformTypeIdentifiers

/// What waits to be read in the copy. Only its kind is looked at: the words may be private and this display may be shared.
enum HomeCopy: Equatable {
    case none, text, link, picture, file, secret

    init(_ types: [NSPasteboard.PasteboardType]) {
        func has(_ names: NSPasteboard.PasteboardType...) -> Bool { names.contains(where: types.contains) }
        self = if has(.init("org.nspasteboard.ConcealedType")) { .secret } else if has(.fileURL) { .file } else if has(.URL) { .link }
            else if has(.string, .rtf, .html) { .text } else if has(.png, .tiff, .pdf) { .picture } else { .none }
    }

    static var now: HomeCopy { HomeCopy(NSPasteboard.general.types ?? []) }

    var detail: String {
        switch self {
        case .none: L("Nada copiado ainda. Copie algo, ou solte aqui um arquivo")
        case .text: L("Tem um texto copiado. Aperte ⌘V, ou solte outro aqui")
        case .link: L("Tem um link copiado. Aperte ⌘V, ou solte outro aqui")
        case .picture: L("Tem uma imagem copiada. Aperte ⌘V, ou solte outra aqui")
        case .file: L("Tem um arquivo copiado. Aperte ⌘V, ou solte outro aqui")
        case .secret: L("O que está copiado é uma senha. O Veto não lê")
        }
    }
}

/// The first page of Veto: what can be read now, what else it does with a marked text or with the voice, and everything that
/// was read, asked or made, with what it concluded and still asks. One field finds it by a subject or by a time. Opening the app is for this, so Ajustes is one button here and not the place it opens on.
struct VetoHome: View {
    struct Tool: Identifiable {
        let id: String, title: String, detail: String, symbol: String, keys: String
        let run: () -> Void
    }

    /// The app that was in front before Veto, which is the one to read.
    var front: (name: String, icon: NSImage)?
    var keys: (screen: String, clipboard: String, online: String) = ("", "", "")
    let recent: [HomeItem]
    var tools: [Tool] = []
    var canReadScreen = true
    var readScreen: () -> Void = {}
    var readOnline: () -> Void = {}
    var readCopied: () -> Void = {}
    var drop: (NSPasteboard) -> Void = { _ in }
    var allow: () -> Void = {}
    var search = HomeSearch()
    var settings: () -> Void = {}
    var close: () -> Void = {}

    @State var copy = HomeCopy.now
    @State var hot: Int?
    @State var isTarget = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoProbe) private var probe

    private var palette: VetoTrace.Palette { VetoTrace.palette(scheme) }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header.frame(height: 64 * metrics.room).environment(\.vetoRegion, .header)
                VetoScroll("home") {
                    let isNarrow = proxy.size.width < 780 * metrics.room
                    VStack(alignment: .leading, spacing: 28 * metrics.room) {
                        if search.isOn { found } else {
                            if !canReadScreen { missing }
                            VStack(spacing: 12) {
                                ways(narrow: isNarrow)
                                if !tools.isEmpty { others(columns: isNarrow ? 2 : 3) }
                            }
                            readings
                        }
                    }
                    .frame(maxWidth: 1080 * metrics.room, alignment: .leading)
                    .padding(28).frame(maxWidth: .infinity)
                }
                .environment(\.vetoRegion, .place)
            }
            .environment(\.vetoLayout, VetoSheetLayout(size: proxy.size, form: .pequena, text: metrics.text))
        }
        .background(palette.background.color)
        .foregroundStyle(palette.ink.color)
        .background {
            Group {
                // The card shows it. With words in the field, the same keys paste there.
                if !search.isOn { Button(L("Colar"), action: readCopied).keyboardShortcut("v", modifiers: .command).buttonStyle(.plain) }
                Button(L("Buscar")) { fieldFocused = true }.keyboardShortcut("f", modifiers: .command).buttonStyle(.plain)
                Button(L("Falar"), action: search.toggleListening).keyboardShortcut("d", modifiers: .command).buttonStyle(.plain)
            }.opacity(0).accessibilityHidden(true)
        }
        .overlay { if isTarget { dropping } }
        .onDrop(of: [.fileURL, .url, .image, .text], isTargeted: $isTarget) { _ in
            drop(NSPasteboard(name: .drag))
            return true
        }
        .vetoMeasurements(probe)
        // The cursor waits in the field: the person writes, or dictates with any app, with no click before.
        .onAppear { search.clear(); fieldFocused = true }
        .onChange(of: search.ear.words) { _, words in search.hearing(words) }
        .onDisappear { search.ear.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in search.ear.stop() }
        // Something may have been copied while this page waited behind.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in copy = .now }
        .onExitCommand(perform: leave)
    }

    /// The first press takes the search away, and the second closes.
    private func leave() { if search.isOn || search.ear.isOn { search.clear() } else { close() } }

    private func move(_ step: Int) {
        guard !search.isOn else { return search.move(step) }
        let next = (hot ?? -1) + step
        hot = next < 0 ? nil : min(recent.count - 1, next)
    }

    private func enter() {
        if search.isOn { return search.open() }
        if let hot, recent.indices.contains(hot) { recent[hot].open() } else { readScreen() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            VetoMark().fill(palette.focus.color).frame(width: 28 * metrics.room, height: 28 * metrics.room)
            VetoText(L("Veto"), role: .brand).foregroundStyle(palette.ink.color).padding(.leading, 4).fixedSize()
            Spacer(minLength: 12)
            field
            quiet(L("Ajustes"), "gearshape", key: ",", settings)
            Button(action: close) { Image(systemName: "xmark").vetoIcon(15, weight: .medium).frame(width: 44, height: 44) }
                .buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Fechar"), shortcut: "esc")
        }
        .foregroundStyle(palette.quiet.color)
        .padding(.leading, 28).padding(.trailing, 16)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { palette.rule.color.frame(height: 1) }
        .miniBoxWindowDragHandle()
    }

    private var field: some View {
        let isListening = search.ear.isOn
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").vetoIcon(16, weight: .medium)
            TextField(isListening ? L("Diga o assunto ou quando foi") : L("Assunto, ou quando foi"), text: Bindable(search).query)
                .textFieldStyle(.plain).focused($fieldFocused).vetoFieldText(role: .secondary).foregroundStyle(palette.ink.color)
                .onSubmit(enter)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.escape) { leave(); return .handled }
                .accessibilityLabel(L("Buscar no que você já leu, perguntou ou criou"))
            if search.isOn, !isListening {
                Button { search.clear() } label: { Image(systemName: "xmark.circle.fill").vetoIcon(15).frame(width: 32, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).miniBoxIconLabel(name: L("Limpar a busca"))
            }
            Button(action: search.toggleListening) {
                Image(systemName: isListening ? "stop.fill" : "mic").vetoIcon(16, weight: .medium)
                    .foregroundStyle(isListening ? VetoTrace.chrome.color : palette.focus.color)
                    .frame(width: 36, height: 32)
                    .background(isListening ? VetoTrace.mint.color : .clear, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).miniBoxIconLabel(name: isListening ? L("Parar de ouvir (⌘D)") : L("Buscar falando (⌘D)"))
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(minWidth: 220, maxWidth: 440 * metrics.room).frame(height: 44)
        .background(palette.place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(search.isOn || isListening ? palette.focus.color : palette.rule.color) }
        .layoutPriority(1)
    }

    private func quiet(_ title: String, _ symbol: String, key: KeyEquivalent, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).vetoIcon(16, weight: .medium)
                VetoText(title, role: .secondary, id: "header." + title).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(VetoPress()).keyboardShortcut(key, modifiers: .command).layoutPriority(2)
    }

    // MARK: What can be read now

    private var missing: some View {
        HStack(spacing: 16) {
            Image(systemName: "hand.raised").vetoIcon(20, weight: .medium).foregroundStyle(palette.focus.color)
            VetoText(L("Falta a permissão para ler a tela. O que você copiar já funciona."), role: .secondary, id: "missing")
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: allow) {
                VetoText(L("Ligar"), role: .secondary, id: "missing.allow", weight: .semibold).padding(.horizontal, 16).frame(minHeight: 44)
            }.buttonStyle(VetoPress())
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(palette.place.color, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
    }

    @ViewBuilder private func ways(narrow: Bool) -> some View {
        let first = HomeCard(title: front.map { L("Ler o ") + $0.name } ?? L("Ler a janela da frente"), detail: L("A janela que está atrás desta"), keys: keys.screen,
                             symbol: "rectangle.3.group", icon: front?.icon, isMain: true, action: readScreen)
        let copied = HomeCard(title: L("Ler o que copiei"), detail: copy.detail, keys: keys.clipboard,
                              symbol: "doc.on.clipboard", action: readCopied)
        let online = HomeCard(title: L("Ler com o Claude"), detail: L("A mesma janela. A tela e a cópia saem do Mac"), keys: keys.online,
                              symbol: "cloud", action: readOnline)
        if narrow {
            // One under the other, they would take the place of the readings.
            VStack(spacing: 12) { first; HStack(spacing: 12) { copied; online }.fixedSize(horizontal: false, vertical: true) }
        } else {
            HStack(spacing: 12) { first; copied; online }.fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What each one does is written under its name: the keys alone teach nobody.
    private func others(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            ForEach(tools) { HomeTool(tool: $0) }
        }
    }

    // MARK: Coming back

    private var readings: some View {
        VStack(alignment: .leading, spacing: 12) {
            VetoText(L("Continue de onde parou"), role: .title, id: "readings").accessibilityAddTraits(.isHeader)
            if recent.isEmpty {
                VetoText(L("A sua primeira leitura aparece aqui, já com a conclusão. Abra um texto longo em qualquer app e aperte \(keys.screen)."),
                         role: .body, id: "readings.none").foregroundStyle(palette.quiet.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // The day is a heading, because it is what the person remembers.
                let days = recent.reduce(into: [String]()) { if $0.last != $1.day { $0.append($1.day) } }
                ForEach(days, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        VetoText(day, role: .caption, id: "day." + day, weight: .semibold).foregroundStyle(palette.quiet.color).accessibilityAddTraits(.isHeader)
                        rows(Array(recent.enumerated()).filter { $0.element.day == day }, hot: hot, hasDay: false) { hot = $0 }
                    }.padding(.top, day == days.first ? 0 : 8)
                }
            }
        }
    }

    /// In the place of the cards: what was asked for is all there is to see.
    private var found: some View {
        VStack(alignment: .leading, spacing: 12) {
            let count = search.items.count
            if count > 0 || !search.when.isEmpty { VetoText([search.when, count == 0 ? "" : count == 1 ? L("1 encontrado") : L("\(count) encontrados")].filter { !$0.isEmpty }.joined(separator: " · "), role: .caption, id: "found.\(count)." + search.when, weight: .semibold)
                .foregroundStyle(palette.quiet.color).accessibilityAddTraits(.isHeader) }
            if search.items.isEmpty {
                VetoText(L("Não achei nada assim"), role: .title, id: "found.none")
                VetoText(L("Tente só uma palavra do assunto, ou só o dia: “ontem à tarde”, “semana passada”."), role: .body, id: "found.none.how").foregroundStyle(palette.quiet.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                rows(Array(search.items.enumerated()), hot: search.hot, hasDay: true) { if let index = $0 { search.hot = index } }
                if search.ear.isOn { VetoText(L("Diga “abre a primeira”, ou outra busca."), role: .caption, id: "found.say").foregroundStyle(palette.quiet.color) }
            }
        }
    }

    private func rows(_ items: [(offset: Int, element: HomeItem)], hot: Int?, hasDay: Bool, hover: @escaping (Int?) -> Void) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.element.id) { index, item in
                if index != items.first?.offset { palette.rule.color.frame(height: 1).padding(.horizontal, 20) }
                row(item, index, isHot: hot == index, hasDay: hasDay, hover: hover)
            }
        }
        .background(palette.place.color)
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(palette.rule.color).allowsHitTesting(false) }
    }

    /// The conclusion is the row. What it still asks comes under it, so an old reading needs no opening to be useful.
    private func row(_ item: HomeItem, _ index: Int, isHot: Bool, hasDay: Bool, hover: @escaping (Int?) -> Void) -> some View {
        Button(action: item.open) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Image(systemName: item.symbol).vetoIcon(16, weight: .medium).foregroundStyle(palette.quiet.color).frame(width: 22 * metrics.room)
                VStack(alignment: .leading, spacing: 4) {
                    VetoText(item.title, role: .item, id: "recent.\(index)", weight: .semibold).lineLimit(2)
                    if let ask = item.ask, !ask.isEmpty {
                        VetoText(ask, role: .secondary, id: "recent.\(index).ask").foregroundStyle(palette.focus.color).lineLimit(2)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    VetoText(item.kind + " · " + (hasDay ? item.when : item.time), role: .caption, id: "recent.\(index).when").monospacedDigit().lineLimit(1)
                    VetoText(item.place, role: .caption, id: "recent.\(index).place").lineLimit(1).truncationMode(.tail)
                }
                .foregroundStyle(palette.quiet.color)
                .frame(width: 204 * metrics.room, alignment: .trailing)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(palette.focus.color.opacity(isHot ? 0.12 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { hover(index) } else if isHot { hover(nil) } }
        .accessibilityLabel(item.title).accessibilityValue([item.ask ?? "", item.from, item.when].filter { !$0.isEmpty }.joined(separator: ". "))
    }

    // MARK: Around it

    private var dropping: some View {
        ZStack {
            palette.background.color.opacity(0.94)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc").vetoIcon(40, weight: .medium).foregroundStyle(palette.focus.color)
                VetoText(L("Solte para ler"), role: .phrase, id: "drop")
            }
            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(palette.focus.color, lineWidth: 2).padding(12)
        }
        .allowsHitTesting(false)
    }
}

private struct HomeCard: View {
    let title: String, detail: String, keys: String, symbol: String
    var icon: NSImage?
    var isMain = false
    let action: () -> Void
    @State private var hover = false
    private var motion = VetoMotion()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    init(title: String, detail: String, keys: String, symbol: String, icon: NSImage? = nil, isMain: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.detail = detail; self.keys = keys; self.symbol = symbol; self.icon = icon; self.isMain = isMain; self.action = action
    }

    var body: some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
        let ink = isMain ? colors.onAction.color : colors.ink.color
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    if let icon { Image(nsImage: icon).resizable().scaledToFit().frame(width: 32 * metrics.room, height: 32 * metrics.room) }
                    else { Image(systemName: symbol).vetoIcon(24, weight: .medium).foregroundStyle(isMain ? ink : colors.focus.color) }
                    Spacer(minLength: 8)
                    VetoText(keys, role: .caption, id: "way.key." + symbol, weight: .semibold).foregroundStyle(isMain ? ink : colors.quiet.color)
                }
                .frame(height: 36 * metrics.room)
                Spacer(minLength: 12)
                VetoText(title, role: .item, id: "way." + symbol, weight: .semibold).lineLimit(1)
                VetoText(detail, role: .caption, id: "way.detail." + symbol).foregroundStyle(isMain ? ink : colors.quiet.color)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }
            .foregroundStyle(ink).padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                shape.fill(isMain ? colors.action.color : colors.place.color)
                    .overlay { if !isMain { shape.fill(colors.focus.color.opacity(hover ? 0.12 : 0)) } }
                    .overlay { shape.strokeBorder(isMain ? colors.ink.color.opacity(hover ? 0.9 : 0) : hover ? colors.focus.color : colors.rule.color, lineWidth: isMain ? 2 : 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(motion.animation, value: hover)
        .onHover { hover = $0 }
        .accessibilityLabel(title).accessibilityHint(detail)
    }
}

/// One thing to do with a marked text or with the voice.
private struct HomeTool: View {
    let tool: VetoHome.Tool
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
        Button(action: tool.run) {
            HStack(spacing: 14) {
                Image(systemName: tool.symbol).vetoIcon(18, weight: .medium).foregroundStyle(colors.focus.color).frame(width: 24 * metrics.room)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        VetoText(tool.title, role: .secondary, id: "tool." + tool.id, weight: .semibold)
                        Spacer(minLength: 0)
                        if !tool.keys.isEmpty { VetoText(tool.keys, role: .caption, id: "tool.key." + tool.id).foregroundStyle(colors.quiet.color).layoutPriority(1) }
                    }
                    VetoText(tool.detail, role: .caption, id: "tool.detail." + tool.id).foregroundStyle(colors.quiet.color)
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60 * metrics.room, alignment: .leading)
            .background {
                shape.fill(colors.place.color)
                    .overlay { shape.fill(colors.focus.color.opacity(hover ? 0.12 : 0)) }
                    .overlay { shape.strokeBorder(hover ? colors.focus.color : colors.rule.color) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(tool.title).accessibilityHint(tool.detail)
    }
}
