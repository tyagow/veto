import AppKit
import MiniBoxCore
import SwiftUI

// `⌥⇧L` opens the Explicar card as a player: the same window, conversation and voice of `⌥⇧E`, without a summary to read.

/// Closes the player by itself after the audio. Time with the pointer over the card does not count.
struct ExplainCardAutoClose: Equatable {
    private(set) var remaining: Double?
    /// The person opened the script or started to talk, so the card waits.
    private(set) var isStopped = false

    mutating func stop() {
        isStopped = true
        remaining = nil
    }

    /// Returns true when the card must close. `delay` 0 is "nunca".
    mutating func step(_ elapsed: Double, delay: Int, hasEnded: Bool, isHeld: Bool) -> Bool {
        guard !isStopped, delay > 0, hasEnded, !isHeld else {
            remaining = nil
            return false
        }
        let left = (remaining ?? Double(delay)) - elapsed
        remaining = max(0, left)
        return left <= 0
    }
}

/// A click outside closes a card that was only a quick look. A card in use stays, and so does one on another monitor.
struct ExplainCardOutsideClick {
    var isOnCardDisplay: Bool
    var isPlayer = false
    var wasPlaced = false
    var hasAudio = false
    var isTalking = false

    var closes: Bool { isOnCardDisplay && !isPlayer && !wasPlaced && !hasAudio && !isTalking }
}

extension ExplainCardSizingEngine {
    static let playerMinimum = CGSize(width: 360, height: 120)

    static func playerSize(script: String?, answer: String?, turnCount: Int, effectiveScale: CGFloat, visibleFrame: CGRect) -> CGSize {
        let scale = max(0.8, effectiveScale), margin = ExplainCardPlacement.screenMargin * 2
        // The controls keep almost the same size with large letters. The words grow.
        let controls = 138 * (1 + (scale - 1) * 0.2)
        var height: CGFloat = 0
        if let script { height += scriptHeight(script) }
        if let answer {
            height += 142
            if turnCount > 0 { height += 120 + CGFloat(min(answer.count, 2400)) / 3 + CGFloat(max(0, turnCount - 1)) * 86 }
        }
        return CGSize(width: min(visibleFrame.width - margin, max(playerMinimum.width, min((444 * scale).rounded(), floor(visibleFrame.width * 0.62)))),
                      height: min(visibleFrame.height - margin, min((controls + height * scale).rounded(), floor(visibleFrame.height * 0.74))))
    }

    static func scriptHeight(_ script: String) -> CGFloat { min(230, 34 + CGFloat(script.count / 52 + 1) * 20) }
}

// MARK: - What can be changed while it plays

/// Speed, language, voice, copies and script of the spoken summary: one row for the player, the card and the Chat.
struct ExplainVoiceOptions: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    let voice: ExplainCardVoiceController
    private var palette: MiniBoxTheme.ExplainCardPalette { .init(scheme) }

    var body: some View {
        HStack(spacing: metrics.space(6)) {
            Button(action: voice.cycleSpeed) { label(voice.config.speedPreset.label) }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: L("Mudar a velocidade"), side: .top)
                .accessibilityValue(voice.config.speedPreset.label)
            Menu {
                Picker(L("Idioma do resumo"), selection: Binding(get: { voice.config.languageMode }, set: { voice.select($0) })) {
                    Text(L("Igual ao texto")).tag(AudioBriefLanguageMode.auto)
                    Text(L("Português")).tag(AudioBriefLanguageMode.portugueseBR)
                    Text(L("Inglês")).tag(AudioBriefLanguageMode.englishUS)
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                AudioBriefMenuLabel(title: languageName, ink: palette.primary.color)
            }
            .audioBriefMenuStyle()
            .accessibilityLabel(L("Idioma do resumo"))
            .frame(width: 96 * metrics.text)
            AudioBriefVoicePicker(config: voice.config, languageCode: voice.languageCode, ink: palette.primary.color, onSelection: voice.respeak)
                .frame(minWidth: metrics.controlHeight(60), maxWidth: .infinity)
            icon("square.and.arrow.up", L("Copiar o áudio em MP3"), enabled: voice.script != nil, action: voice.copyAudio)
            icon("doc.on.doc", L("Copiar o que é falado"), enabled: voice.script != nil, action: voice.copyScript)
            icon("text.alignleft", voice.showsScript ? L("Esconder o roteiro") : L("Mostrar o roteiro"), isOn: voice.showsScript,
                 enabled: voice.script != nil) { voice.showsScript.toggle() }
        }
        .frame(minHeight: metrics.controlHeight(28))
    }

    private var languageName: String {
        switch voice.config.languageMode {
        case .auto: L("Automático")
        case .portugueseBR: L("Português")
        case .englishUS: L("Inglês")
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(metrics.font(11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(palette.primary.color)
            .frame(width: metrics.controlHeight(40), height: metrics.controlHeight(24))
            .background(palette.inset, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small)))
            .contentShape(Rectangle())
    }

    private func icon(_ symbol: String, _ name: String, isOn: Bool = false, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(metrics.iconFont(11, weight: .semibold))
                .foregroundStyle(isOn ? palette.accent.color : palette.primary.color)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .background(isOn ? palette.accent.color.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .miniBoxIconLabel(name: name, side: .top)
    }
}

/// The words that the voice reads.
struct ExplainVoiceScript: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.colorScheme) private var scheme
    let script: String
    private var palette: MiniBoxTheme.ExplainCardPalette { .init(scheme) }

    var body: some View {
        ScrollView {
            Text(script)
                .font(metrics.font(13)).foregroundStyle(palette.primary.color).lineSpacing(metrics.space(4))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(metrics.space(10))
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control)))
    }
}

/// Close, with the time left drawn around it.
struct ExplainCardCloseRing: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double?
    let color: Color

    var body: some View {
        Circle().trim(from: 0, to: fraction ?? 0)
            .stroke(color, style: StrokeStyle(lineWidth: metrics.space(2), lineCap: .round))
            .rotationEffect(.degrees(-90))
            .animation(reduceMotion || fraction == nil ? nil : .linear(duration: 0.25), value: fraction)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
