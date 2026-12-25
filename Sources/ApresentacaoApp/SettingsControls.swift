import AppKit
import MiniBoxCore
import SwiftUI

// The parts of Ajustes. One hierarchy everywhere: the title of the group, the title of the row, one quiet sentence under
// it, and the control at the right, centered on the row. Nothing changes its size when a value changes.

extension MiniBoxScaleMetrics {
    /// What is around the words grows with them, and never gets smaller than the standard size.
    var room: CGFloat { max(1, text) }
}

// MARK: Rows

/// A titled card. Each row draws the thin rule above itself, and the card hides the one of the first row.
struct SettingsGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let title: String
    private let note: String?
    private let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                VetoText(title, role: .title, id: "group." + title).accessibilityAddTraits(.isHeader)
                if let note { VetoText(note, role: .caption, id: "note." + title).foregroundStyle(colors.quiet.color) }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, -1)
                .background(colors.place.color)
                .clipShape(shape)
                .overlay { shape.strokeBorder(colors.rule.color).allowsHitTesting(false) }
        }
    }
}

struct SettingsRow<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 20 * metrics.room).padding(.vertical, 12 * metrics.room)
            .frame(maxWidth: .infinity, minHeight: 60 * metrics.room, alignment: .leading)
            .overlay(alignment: .top) {
                VetoTrace.palette(scheme).rule.color.frame(height: 1).padding(.leading, 20 * metrics.room)
            }
    }
}

/// The words at the left and the control at the right. `among` has every sentence this row can show: the row keeps the
/// height of the longest one.
struct SettingsWords<Control: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let detail: String?
    let among: [String]
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                VetoText(title, role: .item, id: title)
                if let detail {
                    ZStack(alignment: .topLeading) {
                        ForEach(among.filter { $0 != detail }, id: \.self) { VetoText($0, role: .caption, id: title + ".other").hidden() }
                        VetoText(detail, role: .caption, id: title + ".detail")
                    }
                    .foregroundStyle(VetoTrace.palette(scheme).quiet.color)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
    }
}

struct SettingsLine<Control: View>: View {
    private let words: SettingsWords<Control>

    init(_ title: String, _ detail: String? = nil, among: [String] = [], @ViewBuilder control: () -> Control) {
        words = SettingsWords(title: title, detail: detail, among: among, control: control)
    }

    var body: some View { SettingsRow { words } }
}

/// A row with a field, which takes the whole width under the words.
struct SettingsFieldLine<Field: View, Control: View>: View {
    private let words: SettingsWords<Control>
    private let field: Field

    init(_ title: String, _ detail: String, @ViewBuilder field: () -> Field, @ViewBuilder control: () -> Control = { EmptyView() }) {
        words = SettingsWords(title: title, detail: detail, among: [], control: control)
        self.field = field()
    }

    var body: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 8) { words; field }.padding(.vertical, 4)
        }
    }
}

struct SettingsSwitch: View {
    private let title: String
    private let detail: String?
    private let among: [String]
    @Binding private var isOn: Bool

    init(_ title: String, _ detail: String? = nil, among: [String] = [], isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.among = among
        _isOn = isOn
    }

    var body: some View {
        SettingsLine(title, detail, among: among) {
            Button(title) { isOn.toggle() }.buttonStyle(SettingsTrack(isOn: isOn))
                .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
        }
    }
}

// MARK: Controls

/// The one face of the buttons and of the menus: a quiet fill, comfortable room and a target of at least 44 pt.
struct SettingsFace: ButtonStyle {
    enum Kind { case standard, prominent, bare }
    var kind = Kind.standard
    var isActive = false

    func makeBody(configuration: Configuration) -> some View { Drawing(kind: kind, isActive: isActive, configuration: configuration) }

    private struct Drawing: View {
        let kind: Kind
        let isActive: Bool
        let configuration: ButtonStyleConfiguration
        @Environment(\.colorScheme) private var scheme
        @Environment(\.miniboxScale) private var metrics
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control)
            let strong = kind == .prominent && enabled
            let rest = kind == .bare || !enabled ? Color.clear : strong ? colors.action.color : SettingsFace.fill(scheme)
            configuration.label
                .foregroundStyle(strong ? colors.onAction.color : enabled ? colors.ink.color : colors.quiet.color)
                .padding(.horizontal, kind == .bare ? 8 : 14 * metrics.room)
                .frame(minWidth: 36 * metrics.room, minHeight: 36 * metrics.room)
                .background((strong ? colors.onAction : colors.ink).color.opacity(!enabled ? 0 : configuration.isPressed ? 0.14 : hover ? 0.07 : 0), in: shape)
                .background(rest, in: shape)
                .overlay {
                    shape.strokeBorder(isActive ? colors.focus.color : kind == .bare || strong ? .clear : colors.rule.color, lineWidth: isActive ? 2 : 1)
                }
                .miniBoxFocusRing(cornerRadius: MiniBoxTheme.Radius.control)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }

    static func fill(_ scheme: ColorScheme) -> Color {
        let colors = VetoTrace.palette(scheme)
        return scheme == .dark ? colors.rule.color : colors.background.color
    }
}

struct SettingsButton: View {
    private let titles: [String]
    private let index: Int
    private let kind: SettingsFace.Kind
    private let action: () -> Void

    /// `or` is the other title this button can have. It keeps the width of the longest one.
    init(_ title: String, or other: String? = nil, kind: SettingsFace.Kind = .standard, action: @escaping () -> Void) {
        titles = [title, other].compactMap { $0 }.sorted()
        index = titles.firstIndex(of: title) ?? 0
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VetoReserved(titles.count, selected: index, alignment: .center) { i in
                let title = Text(verbatim: titles[i])
                VetoText(title, role: .secondary, id: "button." + titles[i])
            }
            .lineLimit(1).fixedSize()
        }
        .buttonStyle(SettingsFace(kind: kind))
        .accessibilityLabel(titles[index])
    }
}

/// The chosen value and a chevron. It keeps the width of the longest option, so the row never moves.
struct SettingsChoice<Value: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private let title: String
    @Binding private var selection: Value
    private let options: [Value]
    private let label: (Value) -> String

    init(_ title: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { value in Text(label(value)).tag(value) }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            let value = Text(verbatim: label(selection))
            HStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    ForEach(options.filter { $0 != selection }, id: \.self) { VetoText(label($0), role: .secondary, id: title + ".option").hidden() }
                    VetoText(value, role: .secondary, id: title + ".choice")
                }
                .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").vetoIcon(12 * metrics.room, weight: .semibold)
                    .foregroundStyle(VetoTrace.palette(scheme).quiet.color)
            }
            .frame(minWidth: 172 * metrics.room)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SettingsFace()).fixedSize()
        .accessibilityLabel(title).accessibilityValue(label(selection))
    }
}

/// − 100% + in one control, as wide as a menu.
struct SettingsStepper: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    let value: String
    let less: (name: String, isOn: Bool, action: () -> Void)
    let more: (name: String, isOn: Bool, action: () -> Void)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control)
        HStack(spacing: 0) {
            step("minus", less)
            VetoText(value, role: .secondary, id: "step.value").monospacedDigit().lineLimit(1).fixedSize().frame(maxWidth: .infinity)
            step("plus", more)
        }
        .frame(width: 200 * metrics.room)
        .background {
            shape.fill(SettingsFace.fill(scheme)).overlay { shape.strokeBorder(VetoTrace.palette(scheme).rule.color) }
                .frame(height: 36 * metrics.room)
        }
    }

    private func step(_ symbol: String, _ side: (name: String, isOn: Bool, action: () -> Void)) -> some View {
        Button(action: side.action) { Image(systemName: symbol).vetoIcon(14 * metrics.room, weight: .semibold) }
            .buttonStyle(SettingsFace(kind: .bare)).disabled(!side.isOn).miniBoxIconLabel(name: side.name)
    }
}

/// The track of a switch. On is the action color, off is only an outline. The knob slides and does not bounce.
private struct SettingsTrack: ButtonStyle {
    let isOn: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    private var motion = VetoMotion()

    init(isOn: Bool) { self.isOn = isOn }

    func makeBody(configuration: Configuration) -> some View {
        let colors = VetoTrace.palette(scheme), height = 28 * metrics.room
        let track = RoundedRectangle(cornerRadius: height / 2, style: .circular)
        track.fill(isOn ? colors.action.color : SettingsFace.fill(scheme))
            .overlay { track.strokeBorder(isOn ? colors.action.color : colors.bars.color, lineWidth: 1.5) }
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(isOn ? colors.onAction.color : colors.bars.color).padding(5 * metrics.room)
            }
            .frame(width: 48 * metrics.room, height: height)
            .animation(motion.animation, value: isOn)
            .miniBoxFocusRing(cornerRadius: height / 2)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct SettingsField: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    @FocusState private var focused: Bool
    let title: String
    let prompt: String
    @Binding var text: String
    var isSecret = false
    var lines: ClosedRange<Int> = 1...1

    var body: some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.control)
        let hint = Text(verbatim: prompt).foregroundStyle(colors.quiet.color)
        Group {
            if isSecret { SecureField(title, text: $text, prompt: hint) }
            else { TextField(title, text: $text, prompt: hint, axis: lines.upperBound > 1 ? .vertical : .horizontal).lineLimit(lines) }
        }
        .textFieldStyle(.plain).labelsHidden().vetoPlainText(18)
        .focused($focused)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(colors.background.color, in: shape)
        .overlay { shape.strokeBorder(focused ? colors.focus.color : colors.rule.color, lineWidth: focused ? 2 : 1) }
        .accessibilityLabel(title)
    }
}

/// One key for each cap, as on the keyboard.
struct SettingsKeys: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics
    let keys: HotkeyDescriptor

    static func caps(_ keys: HotkeyDescriptor) -> [String] {
        let all = keys.displayString, modifiers = all.prefix { "⌃⌥⇧⌘".contains($0) }
        return modifiers.map(String.init) + [String(all.dropFirst(modifiers.count))]
    }

    var body: some View {
        let colors = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small)
        HStack(spacing: 5) {
            ForEach(Array(Self.caps(keys).enumerated()), id: \.offset) { _, cap in
                VetoText(cap, role: .caption, id: "cap", weight: .medium).lineLimit(1).fixedSize()
                    .padding(.horizontal, 6)
                    .frame(minWidth: 32 * metrics.room, minHeight: 32 * metrics.room)
                    .background(SettingsFace.fill(scheme), in: shape)
                    .overlay { shape.strokeBorder(colors.rule.color) }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(keys.displayString)
    }
}
