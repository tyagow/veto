import SwiftUI

package struct VetoText: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout
    @Environment(\.vetoRegion) private var region
    private let text: Text
    private let source: String?
    private let role: VetoTextRole
    private let id: String
    private let weight: Font.Weight

    package init(_ value: String, role: VetoTextRole, id: String? = nil, weight: Font.Weight? = nil) {
        self.init(Text(verbatim: value), role: role, id: id ?? String(describing: role), weight: weight, source: value)
    }

    package init(_ text: Text, role: VetoTextRole, id: String, weight: Font.Weight? = nil, source: String? = nil) {
        self.source = source
        self.text = text
        self.role = role
        self.id = id
        let standard: Font.Weight = switch role {
        case .brand, .conclusion, .phrase: Font.Weight.bold
        case .primary, .value, .title: Font.Weight.semibold
        default: Font.Weight.regular
        }
        self.weight = weight ?? standard
    }

    package var body: some View {
        let points = role.points(form: layout?.form ?? .pequena, metrics: metrics, unit: layout?.unit ?? 1,
                                 wide: layout?.wide ?? false)
        text.font(MiniBoxScaleMetrics().font(points, weight: weight))
            .frame(maxWidth: region == .header && (role == .label || role == .value) ? .infinity : nil, alignment: .leading)
            .vetoProbe(id, region: region, role: role, points: points, source: source)
    }
}

private struct VetoFieldText: ViewModifier {
    var role = VetoTextRole.field
    var weight = Font.Weight.medium
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.vetoLayout) private var layout
    @Environment(\.vetoRegion) private var region
    func body(content: Content) -> some View {
        let points = role.points(form: layout?.form ?? .pequena, metrics: metrics, unit: layout?.unit ?? 1)
        content.font(MiniBoxScaleMetrics().font(points, weight: weight))
            .vetoProbe("field", region: region, role: role, points: points)
    }
}

extension View {
    package func vetoControlText() -> some View { modifier(VetoControlText()) }
    /// The size of an icon, which grows with the text beside it.
    package func vetoIcon(_ points: CGFloat, weight: Font.Weight = .regular) -> some View { modifier(VetoIcon(points: points, weight: weight)) }
    /// Text that keeps its columns, such as code, or a long note outside the reading roles.
    package func vetoPlainText(_ points: CGFloat, design: Font.Design = .default) -> some View { modifier(VetoPlainText(points: points, design: design)) }
    package func vetoFieldText(role: VetoTextRole = .field) -> some View { modifier(VetoFieldText(role: role)) }
    /// A text that is read and can be changed in its place: the same letters as the body.
    package func vetoReadingText() -> some View { modifier(VetoFieldText(role: .body, weight: .regular)) }
}

private struct VetoControlText: ViewModifier {
    @Environment(\.miniboxScale) private var metrics

    func body(content: Content) -> some View {
        content.font(metrics.font(20))
    }
}

extension Text {
    /// Words that a Canvas draws itself. The size already includes the choice of the person.
    package func vetoDrawn(_ points: CGFloat, weight: Font.Weight) -> Text { font(MiniBoxScaleMetrics().font(points, weight: weight)) }
    /// An icon inside a line of text. It stays a `Text`, so it wraps with the words.
    package func vetoInlineIcon(_ points: CGFloat, metrics: MiniBoxScaleMetrics) -> Text { font(metrics.font(points, weight: .semibold)) }
}

private struct VetoIcon: ViewModifier {
    @Environment(\.miniboxScale) private var metrics
    let points: CGFloat
    let weight: Font.Weight
    func body(content: Content) -> some View { content.font(metrics.iconFont(points, weight: weight)) }
}

private struct VetoPlainText: ViewModifier {
    @Environment(\.miniboxScale) private var metrics
    let points: CGFloat
    let design: Font.Design
    func body(content: Content) -> some View { content.font(metrics.font(points, design: design)) }
}
