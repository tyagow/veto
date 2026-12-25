import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

extension MiniBoxCenterModel {
    enum TabState: Equatable {
        case recording, paused, asking, warning, decisions(Int), processing, success, rest
    }

    var tabState: TabState {
        if status?.kind == .recording { return .recording }
        if status?.kind == .paused { return .paused }
        if status?.kind == .asking { return .asking }
        if badge > 0 { return .decisions(badge) }
        if warning != nil { return .warning }
        if status?.kind == .transcribing || working { return .processing }
        return flash == .success ? .success : .rest
    }

    /// Calmo keeps the recording visible even if another owner asks a question.
    static func calmStatus(_ activity: MiniBoxCenterActivity) -> MiniBoxCenterStatus? {
        let running = activity.statuses.filter { [.recording, .paused].contains($0.value.kind) }
        return running.min { ($0.value.kind.rank, $0.key) < ($1.value.kind.rank, $1.key) }?.value ?? activity.current
    }
}

struct CalmCenterTab: View {
    let model: MiniBoxCenterModel
    private var edge: Edge? { model.tabEdge }
    @Environment(\.miniboxScale) private var metrics
    private var scale: CGFloat { metrics.text }
    private var state: MiniBoxCenterModel.TabState {
        model.isOpen && model.subject == nil ? .rest : model.tabState
    }

    var body: some View {
        let radius = Calm.smallRadius
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: edge == .leading ? 0 : radius, bottomLeadingRadius: edge == .leading ? 0 : radius,
            bottomTrailingRadius: edge == .trailing ? 0 : radius, topTrailingRadius: edge == .trailing ? 0 : radius)
        Button(action: model.onPress) {
            HStack(spacing: 9 * scale) {
                switch state {
                case .recording, .paused:
                    if let status = model.status {
                        RecordingClock(status: status)
                        if state == .recording { CenterWave(levels: status.levels, compact: true) }
                    }
                case .decisions(let count):
                    Image(systemName: "dot.radiowaves.left.and.right")
                    Text(count == 1 ? L("1 decisão") : L("\(count) decisões"))
                case .asking:
                    Image(systemName: "questionmark")
                    Text(model.status?.label ?? "")
                case .warning: Image(systemName: "exclamationmark.triangle")
                case .processing:
                    Image(systemName: "hourglass")
                    if let share = model.status?.progress { Text(share, format: .percent.precision(.fractionLength(0))) }
                case .success: Image(systemName: "checkmark")
                case .rest:
                    Path { path in
                        path.move(to: CGPoint(x: 1, y: 3))
                        for point in [(7, 3), (12, 13), (17, 3), (23, 3), (13, 22), (10, 22)] {
                            path.addLine(to: CGPoint(x: point.0, y: point.1))
                        }
                        path.closeSubpath()
                    }
                    .transformEffect(CGAffineTransform(scaleX: 20 * scale / 24, y: 20 * scale / 24))
                    .frame(width: 20 * scale, height: 20 * scale)
                }
            }
            .font(metrics.font(Calm.body, weight: Calm.emphasis)).monospacedDigit()
            .foregroundStyle(ink)
            .padding(.horizontal, 14 * scale)
            .frame(minWidth: 48 * scale, minHeight: Calm.rowHeight * scale)
            .background(Calm.canvas.color)
            .overlay(shape.strokeBorder(Calm.hairline.color, lineWidth: 1))
            .overlay(alignment: edge == .leading ? .trailing : .leading) {
                if state == .rest || state == .decisions(model.badge) {
                    Calm.accentInk.color.frame(width: state == .rest ? 2 : 3)
                }
            }
            .clipShape(shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(MiniBoxCalmButton())
        .fixedSize()
        .miniBoxIconLabel(name: model.buttonName, side: edge == .leading ? .trailing : .leading)
    }

    private var ink: Color {
        switch state {
        case .decisions, .asking, .processing: Calm.accentInk.color
        case .warning: Calm.warning.color
        case .success: Calm.success.color
        default: Calm.primary.color
        }
    }
}

private struct RecordingClock: View {
    let status: MiniBoxCenterStatus
    var expanded = false
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let paused = status.kind == .paused
        if paused {
            Image(systemName: "pause.fill")
        } else {
            CalmRecordingDot().frame(width: 9 * metrics.text, height: 9 * metrics.text)
        }
        if expanded {
            Text(paused ? L("Pausada") : L("Gravando"))
            Spacer()
        }
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            Text(paused ? MiniBoxCenterStatus.clock(status.elapsed ?? 0) : status.sideText(at: tick.date))
                .monospacedDigit().font(metrics.font(expanded ? Calm.title : Calm.body, weight: Calm.emphasis))
        }
    }
}

private struct CenterWave: View {
    let levels: [Float]?
    var compact = false
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let levels, !levels.isEmpty, !still {
            Canvas { context, size in
                let count = compact ? 5 : 52
                let step = size.width / CGFloat(count)
                for index in 0..<count {
                    let sample = levels.count - count + index
                    let rms = sample < 0 ? 0 : levels[sample]
                    let height = max(2 * metrics.text, size.height * min(1, CGFloat(rms).squareRoot() * 1.6))
                    let rect = CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2, width: step * 0.57, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(Calm.smallRadius, rect.width / 2)), with: .color(compact ? Calm.primary.color : Calm.accentInk.color))
                }
            }
            .frame(width: compact ? 18 * metrics.text : nil, height: (compact ? 18 : 53) * metrics.text)
            .accessibilityLabel(L("Nível de áudio"))
        } else {
            HStack {
                Image(systemName: "waveform")
                if !compact { Text(L("Atividade da gravação")).font(metrics.font(Calm.caption)) }
            }
            .foregroundStyle(Calm.secondary.color)
            .accessibilityLabel(L("Atividade da gravação"))
        }
    }
}

struct CalmCenterCard: View {
    let model: MiniBoxCenterModel
    @Environment(\.miniboxScale) private var metrics
    @State private var expanded: Bool

    init(model: MiniBoxCenterModel, expanded: Bool = false) {
        self.model = model
        _expanded = State(initialValue: expanded)
    }
    private var scale: CGFloat { metrics.text }

    var body: some View {
        // A pending ForEach update can outlive the status (e.g. when the recording ends).
        let actions = model.actions
        let status = actions.indices.filter { actions[$0].id.hasPrefix("status.") }
        let fixed = actions.indices.filter { !status.contains($0) }
        let tiles = fixed.filter { if case .tile = actions[$0].placement { true } else { false } }
        let utilities = fixed.filter { actions[$0].placement == .utility }
        let more = fixed.filter { actions[$0].placement == .more }

        VStack(spacing: 0) {
            if !tiles.isEmpty {
                HStack(spacing: 10 * scale) {
                    ForEach(tiles, id: \.self) { index in
                        if case let .tile(name, symbol) = actions[index].placement {
                            action(actions[index], index, raised: true) {
                                VStack(spacing: 7 * scale) {
                                    Image(systemName: symbol).font(metrics.font(Calm.title))
                                    Text(name)
                                }
                                .frame(maxWidth: .infinity).frame(height: 83 * scale)
                                .overlay(alignment: .topTrailing) {
                                    let count = actions[index].badge
                                    if count > 0 {
                                        Text(count > 99 ? "99+" : "\(count)")
                                            .font(metrics.font(Calm.caption, weight: Calm.emphasis))
                                            .foregroundStyle(Calm.accentInk.color).padding(7 * scale)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 10 * scale)
            }
            HStack(spacing: 6 * scale) {
                ForEach(utilities, id: \.self) { index in
                    action(actions[index], index) {
                        label(actions[index], compactUtility: true)
                            .padding(.horizontal, 6 * scale)
                            .frame(maxWidth: .infinity)
                    }
                }
                if !more.isEmpty {
                    Calm.hairline.color
                        .frame(width: 1, height: 18 * scale)
                        .accessibilityHidden(true)
                    Button { expanded.toggle() } label: {
                        Image(systemName: expanded ? "chevron.up" : "ellipsis")
                            .frame(width: 32 * scale, height: Calm.rowHeight * scale)
                    }
                    .buttonStyle(CenterButton())
                    .foregroundStyle(Calm.tertiary.color)
                    .miniBoxIconLabel(name: expanded ? L("Ocultar outras ações") : L("Mais ações"))
                }
            }
            .frame(maxWidth: .infinity, minHeight: Calm.rowHeight * scale)
            if let warning = model.warning {
                Text(warning).font(metrics.font(Calm.caption)).foregroundStyle(Calm.warning.color)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8 * scale)
            }
            if let current = model.status {
                Calm.hairline.color.frame(height: 1).padding(.vertical, 16 * scale)
                if current.kind == .recording || current.kind == .paused {
                    HStack(spacing: 10 * scale) { RecordingClock(status: current, expanded: true) }
                        .font(metrics.font(Calm.body, weight: Calm.emphasis))
                        .padding(.horizontal, 6 * scale)
                        .miniBoxTooltip(current.label)
                    if current.kind == .recording {
                        CenterWave(levels: current.levels)
                            .padding(.horizontal, 5 * scale).padding(.top, 8 * scale)
                    }
                } else {
                    Text(current.sideText(at: .now)).miniBoxTooltip(current.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(horizontalSpacing: 8 * scale, verticalSpacing: 6 * scale) {
                    let columns = status.count > 3 ? 2 : max(1, status.count)
                    ForEach(Array(stride(from: 0, to: status.count, by: columns)), id: \.self) { start in
                        GridRow {
                            ForEach(status.dropFirst(start).prefix(columns), id: \.self) { index in
                                action(actions[index], index, raised: actions[index].key != "t") {
                                    label(actions[index]).padding(.horizontal, 7 * scale)
                                }
                            }
                        }
                    }
                }
                .font(metrics.font(Calm.caption, weight: Calm.emphasis))
                .padding(.top, 16 * scale)
            }
            if expanded && !more.isEmpty {
                Calm.hairline.color.frame(height: 1).padding(.vertical, 8 * scale)
            }
            ForEach(expanded ? more : [], id: \.self) { index in
                action(actions[index], index) { label(actions[index]).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6 * scale) }
            }
        }
        .font(metrics.font(Calm.body)).foregroundStyle(Calm.primary.color)
        .padding(18 * scale)
        .frame(width: Calm.centerWidth * scale)
        .background(Calm.canvas.color, in: RoundedRectangle(cornerRadius: Calm.panelRadius))
        .overlay(RoundedRectangle(cornerRadius: Calm.panelRadius).strokeBorder(Calm.hairline.color))
        .calmAnimation(MiniBoxTheme.Motion.settle, value: expanded)
        .onChange(of: model.hot) { _, index in
            if let index, more.contains(index) { expanded = true }
        }
    }

    private func label(_ item: MiniBoxCenterAction, compactUtility: Bool = false) -> some View {
        let transcript = item.id.hasPrefix("status.") && item.key == "t"
        let displayTitle = compactUtility && item.id == "snapshot" ? L("Capturar") : item.title
        return HStack(spacing: 6 * scale) {
            Image(systemName: item.symbol == "person.2.wave.2" ? "waveform" : transcript ? "doc.text" : item.symbol)
            if compactUtility {
                Text(displayTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Text(displayTitle)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(transcript ? Calm.tertiary.color : Calm.primary.color)
        .fontWeight(transcript ? Calm.regular : nil)
        .frame(minHeight: Calm.rowHeight * scale)
    }

    private func action(_ item: MiniBoxCenterAction, _ index: Int, raised: Bool = false, @ViewBuilder content: () -> some View) -> some View {
        let key = item.key == "\0" ? "" : String(item.key).uppercased()
        let hint = [item.detail, key, item.shortcut == key ? "" : item.shortcut].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            guard model.actions.indices.contains(index), model.actions[index].id == item.id else { return }
            model.onPick(index)
        } label: { content() }
            .buttonStyle(CenterButton(raised: raised, selected: model.hot == index))
            .onHover { inside in
                if inside { model.hot = index }
                else if model.hot == index { model.hot = nil }
            }
            .miniBoxIconLabel(name: item.isWaiting ? L("Pensando") : item.title, shortcut: hint)
            .accessibilityValue(item.badge > 0 ? "\(item.badge)" : "")
            .accessibilityHint(hint)
            .id(index)
    }
}

private struct CenterButton: ButtonStyle {
    var raised = false
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .calmInteraction(pressed: configuration.isPressed, fill: selected ? Calm.rowHover.color : raised ? Calm.surface.color : .clear)
    }
}

/// Keep the host alive until the exit transition finishes. Input has already
/// returned to the previous app when the controller asks the card to close.
struct CalmCardPresentation: View {
    let model: MiniBoxCenterModel
    let didClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var visible = false

    var body: some View {
        CalmCenterCard(model: model)
            .scaleEffect(visible || reduce ? 1 : 0.96)
            .opacity(visible ? 1 : 0)
            .onChange(of: model.isOpen, initial: true) { _, open in
                withAnimation(reduce ? nil : MiniBoxTheme.Motion.fade) {
                    visible = open
                } completion: {
                    if !open { didClose() }
                }
            }
    }
}
