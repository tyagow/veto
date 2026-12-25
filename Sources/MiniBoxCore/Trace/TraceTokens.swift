import SwiftUI

package enum VetoTrace {
    package static let spacing: [CGFloat] = [4, 8, 12, 16, 24, 28, 44]
    package static let buttonRadius = MiniBoxTheme.Radius.control
    package static let sheetRadius = MiniBoxTheme.Radius.card
    package static let duration: TimeInterval = 0.16

    package struct Palette: Sendable {
        package let background, place, ink, quiet, bars, focus, mark, action, onAction, rule: MiniBoxTheme.SRGB
    }

    package static let chrome = MiniBoxTheme.SRGB.bytes(17, 20, 25)
    package static let mint = MiniBoxTheme.SRGB.bytes(112, 227, 193)
    package static let onChrome = MiniBoxTheme.SRGB.bytes(237, 241, 247)
    package static let label = MiniBoxTheme.SRGB.bytes(173, 181, 195)
    package static let onMark = MiniBoxTheme.SRGB.bytes(7, 24, 19)

    package static func palette(_ scheme: ColorScheme) -> Palette {
        if scheme == .dark {
            return Palette(background: .bytes(20, 23, 29), place: .bytes(28, 32, 40), ink: onChrome,
                           quiet: label, bars: .bytes(119, 132, 152), focus: mint,
                           mark: mint, action: mint, onAction: onMark, rule: .bytes(53, 59, 68))
        }
        let teal = MiniBoxTheme.SRGB.bytes(5, 93, 76)
        return Palette(background: .bytes(255, 255, 255), place: .bytes(241, 245, 247), ink: chrome,
                       quiet: .bytes(78, 93, 109), bars: .bytes(103, 118, 139), focus: teal,
                       mark: .bytes(160, 239, 213), action: teal, onAction: .bytes(255, 255, 255), rule: .bytes(210, 220, 225))
    }
}

/// Keep the display preference in sync with PresentationPreferences across Veto windows.
package struct VetoMotion: DynamicProperty {
    package static let key = "minibox.prism.presentation.motion"
    @AppStorage(Self.key, store: UserDefaults(suiteName: "com.tiago.minibox")) private var level = "soft"
    @Environment(\.accessibilityReduceMotion) private var reduced

    package init() {}
    package var animation: Animation? {
        if reduced || level == "still" { return nil }
        return level == "full" ? .smooth(duration: 0.32) : .easeOut(duration: 0.18)
    }
}

package enum VetoTextRole: CaseIterable, Sendable {
    case label, value, brand, conclusion, phrase, support, item, title, body, caption, draft, field, primary, secondary

    package func points(form: VetoSheetForm, metrics: MiniBoxScaleMetrics, unit: CGFloat, wide: Bool = false) -> CGFloat {
        let text = max(1, metrics.text)
        let full = form == .cheia, small = form == .pequena
        switch self {
        case .label: return 15 * text
        case .value, .secondary: return 18 * text
        case .brand: return 22 * text
        case .conclusion: return max(44, 0.85 * (wide ? 78 : 74) * unit * pow(text, 0.62))
        case .phrase: return full ? max(44, 46 * unit * pow(text, 0.8)) : (small ? 28 : 24) * text
        case .support: return full ? max(24, 30 * unit * min(text, 2.1)) : 20 * text
        case .item: return (full ? 22 : 20) * text
        case .title: return full ? max(28, 30 * unit * text) : (small ? 22 : 24) * text
        case .body: return full ? max(24, 25 * unit * text) : (small ? 20 : 22) * text
        case .caption: return (small ? 16 : 18) * text
        case .draft: return (form == .meia ? 30 : 24) * text
        case .field: return (small ? 22 : 26) * text
        case .primary: return 20 * text
        }
    }
}
