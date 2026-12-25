import AppKit
import MiniBoxCore
import SwiftUI

private typealias Calm = MiniBoxTheme.Calm

extension EnvironmentValues {
    @Entry var studioHasPlaceHeader = false
}

extension ChatImageStudioState {
    var documentTitle: String {
        original.flatMap { library?.item($0.id)?.title } ?? sourceLabel
    }
}

struct ImageStudioPlaceHeader: View {
    let place: ImageStudioPlaceModel

    var body: some View {
        if let state = place.state {
            ImageStudioCalmHeader(state: state)
        }
    }
}

struct StudioCalmButton: ButtonStyle {
    var primary = false
    var selected = false

    @Environment(\.miniboxScale) private var m

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(m.font(Calm.body, weight: primary ? Calm.emphasis : Calm.regular))
            .foregroundStyle(primary ? Calm.onAccent.color : selected ? Calm.accentInk.color : Calm.primary.color)
            .padding(.horizontal, primary ? m.space(15) : 0)
            .frame(minWidth: m.controlHeight(Calm.buttonHeight), minHeight: m.controlHeight(Calm.buttonHeight))
            .calmInteraction(pressed: configuration.isPressed, fill: selected ? Calm.raised.color : .clear, primary: primary)
    }
}

struct ImageStudioCalmHeader: View {
    @Environment(\.miniboxScale) private var m
    @Bindable var state: ChatImageStudioState

    var body: some View {
        HStack(spacing: m.space(12)) {
            if state.library != nil {
                Button { state.isLibraryPeeking.toggle() } label: { Image(systemName: "folder") }
                    .miniBoxIconLabel(name: L("Biblioteca"), shortcut: "⌃⌘B", side: .bottom)
                    .keyboardShortcut("b", modifiers: [.command, .control])
            }
            if let version = state.selectedVersion {
                Calm.hairline.color.frame(width: 1, height: m.space(20))
                Button { state.renamingDocument = true } label: {
                    HStack {
                        if state.isSelectedFavorite { Image(systemName: "star.fill").accessibilityLabel(L("Favorita")) }
                        Text(state.documentTitle).font(m.font(Calm.title, weight: Calm.emphasis)).truncationMode(.middle)
                    }
                }
                .miniBoxTooltip(state.documentTitle + (state.isSelectedFavorite ? L(" · Favorita") : "") + L(" · Renomear documento"), side: .bottom)
                if let size = ChatImageStudioState.pixelSize(of: version.imageData) {
                    Text("\(Int(size.width)) × \(Int(size.height)) px")
                        .font(m.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 0)
                if state.canCompare, state.cropRect == nil {
                    let comparing = state.isComparingBeforeAfter || state.pro.isSideBySide
                    Button {
                        state.selectTool(.select)
                        state.toggleCompareMode(state.pro.isSideBySide ? .sideBySide : .beforeAfter)
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label(comparing ? L("Sair da comparação") : L("Comparar"), systemImage: "rectangle.split.2x1").fixedSize()
                            Image(systemName: "rectangle.split.2x1")
                        }
                        .font(m.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
                        .padding(.horizontal, m.space(12)).frame(minHeight: m.controlHeight(Calm.buttonHeight))
                        .background(Calm.raised.color, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
                    }
                    .layoutPriority(1)
                    .miniBoxIconLabel(name: comparing ? L("Sair da comparação") : L("Comparar"), side: .bottom)
                }
                Button { state.calmExporting.toggle() } label: { Image(systemName: "square.and.arrow.up") }
                    .keyboardShortcut("e", modifiers: .command).disabled(state.isApplyingEdit)
                    .miniBoxIconLabel(name: L("Salvar e exportar"), shortcut: "⌘E", side: .bottom)
            } else {
                Text(L("Estúdio")).font(m.font(Calm.title, weight: Calm.emphasis))
                    .foregroundStyle(Calm.primary.color).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(StudioCalmButton()).lineLimit(1)
    }
}

struct ImageStudioCalmVersions: View {
    @Environment(\.miniboxScale) private var m
    let state: ChatImageStudioState
    let cache: ImageStudioThumbnailCache
    let conversation: () -> Void
    var close: (() -> Void)?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: m.space(Calm.rowGap)) {
                    HStack {
                        Text(L("Versões")).fontWeight(Calm.emphasis)
                        Spacer()
                        Text("\(state.versions.count)").font(m.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
                        if let close {
                            Button(action: close) { Image(systemName: "xmark") }.miniBoxIconLabel(name: L("Fechar o Estúdio"), side: .bottom)
                        }
                    }.frame(minHeight: m.controlHeight(Calm.rowHeight)).padding(.bottom, m.space(6))
                    ForEach(state.versions) { version in row(version).id(version.id) }
                    Calm.hairline.color.frame(height: 1).padding(.vertical, m.space(12))
                    Button(action: conversation) {
                        HStack(spacing: m.space(12)) {
                            Image(systemName: "bubble.left")
                            Text(L("Conversa")).fontWeight(Calm.emphasis)
                            Spacer()
                            Image(systemName: "chevron.right").font(m.font(Calm.caption))
                        }.frame(height: m.controlHeight(Calm.rowHeight)).contentShape(Rectangle())
                    }.disabled(state.selectedVersion == nil && close == nil).help(L("Abrir a conversa · ⌃⌘C"))
                }.padding(m.space(18))
            }
            .calmAnimation(MiniBoxTheme.Motion.fade, value: state.versions.map(\.id))
            .onChange(of: state.selectedVersionID, initial: true) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .buttonStyle(MiniBoxCalmButton()).foregroundStyle(Calm.primary.color).font(m.font(Calm.body))
        .background(Calm.surface.color)
        .overlay(alignment: .leading) { Calm.hairline.color.frame(width: 1) }
    }

    private func row(_ version: ImageStudioVersion) -> some View {
        let selected = version.id == state.selectedVersion?.id
        let name = version.isOriginal ? "Original" : state.library?.item(version.id)?.title ?? version.label
        return Button { state.select(version.id) } label: {
            HStack(spacing: m.space(14)) {
                StudioThumbnail(source: state.library.flatMap { lib in lib.item(version.id).map { .library(lib, $0) } }
                                ?? .data(version.id, version.imageData), cache: cache)
                    .frame(width: m.space(80), height: m.space(50))
                    .clipShape(RoundedRectangle(cornerRadius: Calm.smallRadius))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: Calm.smallRadius).strokeBorder(Calm.accent.color, lineWidth: 1.5)
                        }
                    }
                VStack(alignment: .leading, spacing: m.space(5)) {
                    Text(name).fontWeight(selected ? Calm.emphasis : Calm.regular).lineLimit(1)
                    Text(version.createdAt, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(m.font(Calm.caption)).foregroundStyle(Calm.tertiary.color)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, m.space(12)).frame(minHeight: m.space(78))
            .background(selected ? Calm.raised.color : .clear, in: RoundedRectangle(cornerRadius: Calm.rowRadius))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help([name, ChatImageStudioView.engineName(version), version.prompt].compactMap { $0 }.joined(separator: " · "))
        .contextMenu {
            if !selected {
                Button(L("Comparar com esta versão")) {
                    state.selectTool(.select)
                    state.compareVersionID = version.id
                    state.pro.isSideBySide = false
                    state.isComparingBeforeAfter = true
                }.buttonStyle(MiniBoxCalmButton())
            }
        }
    }
}

enum StudioCancelTarget: CaseIterable {
    case export, resize, crop, generation, library

    func shortcut(export: Bool, resize: Bool, crop: Bool, generation: Bool, library: Bool) -> KeyboardShortcut? {
        let target: Self? = export ? .export : resize ? .resize : crop ? .crop : generation ? .generation : library ? .library : nil
        return self == target ? .cancelAction : nil
    }
}

/// The three drawing tools share a 20 pt grid and a 1.5 pt outline.
struct StudioToolIcon: View {
    let tool: ImageStudioTool
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        Path { path in
            switch tool {
            case .select:
                path.addLines([CGPoint(x: 4, y: 2), CGPoint(x: 16, y: 10), CGPoint(x: 11, y: 11),
                               CGPoint(x: 14, y: 17), CGPoint(x: 11, y: 18), CGPoint(x: 8, y: 12), CGPoint(x: 4, y: 16)])
                path.closeSubpath()
            case .magic:
                path.addLines([CGPoint(x: 2, y: 15), CGPoint(x: 13, y: 4), CGPoint(x: 16, y: 7), CGPoint(x: 5, y: 18)])
                path.closeSubpath()
                path.addLines([CGPoint(x: 10, y: 7), CGPoint(x: 13, y: 10)])
                for center in [CGPoint(x: 5, y: 5), CGPoint(x: 16, y: 14)] {
                    path.addLines([CGPoint(x: center.x - 2, y: center.y), CGPoint(x: center.x + 2, y: center.y)])
                    path.addLines([CGPoint(x: center.x, y: center.y - 2), CGPoint(x: center.x, y: center.y + 2)])
                }
            default:
                path.move(to: CGPoint(x: 6, y: 11))
                path.addQuadCurve(to: CGPoint(x: 18, y: 2), control: CGPoint(x: 15, y: 1))
                path.addQuadCurve(to: CGPoint(x: 9, y: 14), control: CGPoint(x: 18, y: 6))
                path.closeSubpath()
                path.addCurve(to: CGPoint(x: 2, y: 18), control1: CGPoint(x: 2, y: 11), control2: CGPoint(x: 5, y: 16))
                path.addQuadCurve(to: CGPoint(x: 9, y: 14), control: CGPoint(x: 9, y: 19))
            }
        }
        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        .frame(width: 20, height: 20).scaleEffect(metrics.text)
    }
}
