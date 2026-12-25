import AppKit
import MiniBoxCore
import SwiftUI

/// A reading ended while its page was out of sight. The card says the conclusion, so many times nothing has to be opened.
struct VetoNewsCard: View {
    let news: PresentationStageModel.AsideNews
    let open: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        let palette = VetoTrace.palette(scheme), shape = RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating, style: .continuous)
        HStack(alignment: .center, spacing: 16) {
            // The whole of the words opens it: a large target, and nothing to aim at.
            Button(action: open) {
                HStack(alignment: .center, spacing: 16) {
                    VetoMark().fill(palette.focus.color).frame(width: 26 * metrics.text, height: 26 * metrics.text).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        VetoText(news.title, role: .body, id: "news.title", weight: .semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if !news.line.isEmpty {
                            VetoText(news.line, role: .secondary, id: "news.line").foregroundStyle(palette.quiet.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    VetoText(L("Abrir"), role: .primary, id: "news.open").foregroundStyle(palette.onAction.color)
                        .padding(.horizontal, 18).frame(minHeight: 44 * metrics.text)
                        .background(palette.action.color, in: RoundedRectangle(cornerRadius: VetoTrace.buttonRadius))
                }.contentShape(Rectangle())
            }.buttonStyle(VetoPress()).accessibilityLabel(L("Abrir a leitura: ") + news.title).accessibilityHint(news.line)
            Button(action: close) {
                Image(systemName: "xmark").vetoIcon(15, weight: .semibold).foregroundStyle(palette.quiet.color)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(VetoPress()).miniBoxIconLabel(name: L("Deixar para depois"))
        }
        .foregroundStyle(palette.ink.color)
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 14)
        .frame(width: Self.width(metrics.text)).fixedSize(horizontal: false, vertical: true)
        .background(palette.background.color, in: shape)
        .overlay { shape.strokeBorder(palette.rule.color, lineWidth: 1).allowsHitTesting(false) }
    }

    static func width(_ text: CGFloat) -> CGFloat { 640 * text }
}

/// Its window: over the others, at the bottom of the display with the pointer, never with the keyboard. It leaves by itself,
/// but not while the pointer is on it. The reading stays in the dot and in the history.
@MainActor
final class VetoNewsWindow {
    static let time: Duration = .seconds(12)
    private var panel: NSPanel?
    private var leaving: Task<Void, Never>?

    func show(_ news: PresentationStageModel.AsideNews, atTop: Bool = false, open: @escaping @MainActor () -> Void) {
        close()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let view = VetoNewsCard(news: news, open: { [weak self] in self?.close(); open() }, close: { [weak self] in self?.close() })
            .environment(\.miniboxScale, MiniBoxDisplayScale.shared.metrics)
        let host = PresentationHostingView(rootView: view), size = NSHostingView(rootView: view).fittingSize, area = screen.visibleFrame
        let panel = NSPanel(contentRect: Self.frame(size, in: area, atTop: atTop),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        MiniBoxWindowShellHost.prepare(panel, followSystemAppearance: true)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = L("Leitura pronta")
        panel.level = .statusBar
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel)
        panel.orderFrontRegardless()
        self.panel = panel
        AccessibilityNotification.Announcement(news.title).post()
        leaveSoon()
    }

    /// Whole on the display also when a large letter makes the card wider than it.
    static func frame(_ size: CGSize, in area: CGRect, atTop: Bool) -> CGRect {
        MiniBoxWindowPlacement.clamp(CGRect(x: (area.midX - size.width / 2).rounded(), y: atTop ? area.maxY - 40 - size.height : area.minY + 40, width: size.width, height: size.height), into: area)
    }

    private func leaveSoon() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.time)
            // The pointer itself is asked: the app is not in front, so the card is not told that somebody is on it.
            while !Task.isCancelled, self?.panel?.frame.contains(NSEvent.mouseLocation) == true { try? await Task.sleep(for: .seconds(2)) }
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        leaving?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }
}
