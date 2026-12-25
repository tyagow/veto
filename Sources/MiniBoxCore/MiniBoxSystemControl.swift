import AppKit
import Carbon.HIToolbox
import CoreGraphics
import SwiftUI

/// System-wide Mac control actions exposed in the `Mac` layer of the Spatial Launcher Dock.
public enum MiniBoxSystemAction: String, CaseIterable, Sendable, Identifiable {
    case playPause
    case nextTrack
    case volumeDown
    case volumeUp
    case toggleMute
    case previousDesktop
    case nextDesktop
    case missionControl
    case switchApp

    public var id: String { rawValue }

    public var centerActionID: String { "mac.\(rawValue)" }

    public var title: String {
        switch self {
        case .playPause: L("Play / Pausar")
        case .nextTrack: L("Próxima")
        case .volumeDown: "Volume −"
        case .volumeUp: "Volume +"
        case .toggleMute: L("Mudo")
        case .previousDesktop: "Desktop ◀"
        case .nextDesktop: "Desktop ▶"
        case .missionControl: "Mission Control"
        case .switchApp: L("Trocar app")
        }
    }

    public var detail: String {
        switch self {
        case .playPause: L("Tocar ou pausar mídia")
        case .nextTrack: L("Avançar para a próxima faixa")
        case .volumeDown: L("Diminuir volume do Mac")
        case .volumeUp: L("Aumentar volume do Mac")
        case .toggleMute: L("Silenciar ou ativar som")
        case .previousDesktop: L("Mesa à esquerda")
        case .nextDesktop: L("Mesa à direita")
        case .missionControl: L("Todas as janelas e mesas")
        case .switchApp: L("Voltar ao app anterior")
        }
    }

    public var symbol: String {
        switch self {
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .volumeUp: "speaker.wave.3.fill"
        case .toggleMute: "speaker.slash.fill"
        case .previousDesktop: "arrow.left.to.line"
        case .nextDesktop: "arrow.right.to.line"
        case .missionControl: "rectangle.3.group"
        case .switchApp: "arrow.uturn.backward.circle"
        }
    }

    public var key: Character {
        switch self {
        case .playPause: "p"
        case .nextTrack: "n"
        case .volumeDown: "d"
        case .volumeUp: "u"
        case .toggleMute: "m"
        case .previousDesktop: "["
        case .nextDesktop: "]"
        case .missionControl: "w"
        case .switchApp: "a"
        }
    }

    public var isRepeatable: Bool {
        switch self {
        case .playPause, .nextTrack, .volumeDown, .volumeUp, .toggleMute, .previousDesktop, .nextDesktop:
            true
        case .missionControl, .switchApp:
            false
        }
    }

    public var accentColor: Color {
        switch self {
        case .playPause, .nextTrack:
            MiniBoxTheme.FloatingOrb.causticCyan
        case .volumeDown, .volumeUp:
            MiniBoxTheme.signalGreen
        case .toggleMute:
            MiniBoxTheme.Calm.warning.color
        case .previousDesktop, .nextDesktop:
            MiniBoxTheme.PlaceAccent.snapshot.color
        case .missionControl:
            MiniBoxTheme.PlaceAccent.chat.color
        case .switchApp:
            MiniBoxTheme.PlaceAccent.meetings.color
        }
    }
}

/// Dispatches macOS media keys, Space switching, Mission Control, and app switching for the Spatial Dock.
@MainActor
public enum MiniBoxSystemControl {
    private enum MediaKey {
        static let soundUp = 0
        static let soundDown = 1
        static let mute = 7
        static let play = 16
        static let next = 17
    }

    /// Test seam: when non-nil, `perform(_:)` routes actions here instead of posting `CGEvent`s or opening apps.
    public static var testExecutor: (@MainActor (MiniBoxSystemAction) -> Void)?

    public static func perform(_ action: MiniBoxSystemAction) {
        if let testExecutor {
            testExecutor(action)
            return
        }

        switch action {
        case .playPause:
            postMediaKey(MediaKey.play)
        case .nextTrack:
            postMediaKey(MediaKey.next)
        case .volumeDown:
            postMediaKey(MediaKey.soundDown)
        case .volumeUp:
            postMediaKey(MediaKey.soundUp)
        case .toggleMute:
            postMediaKey(MediaKey.mute)
        case .previousDesktop:
            postKeyCombo(keyCode: CGKeyCode(kVK_LeftArrow), flags: [.maskControl, .maskSecondaryFn])
        case .nextDesktop:
            postKeyCombo(keyCode: CGKeyCode(kVK_RightArrow), flags: [.maskControl, .maskSecondaryFn])
        case .missionControl:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .switchApp:
            postKeyCombo(keyCode: CGKeyCode(kVK_Tab), flags: .maskCommand)
        }
    }

    public nonisolated static func systemAction(forCenterActionID id: String) -> MiniBoxSystemAction? {
        guard id.hasPrefix("mac.") else { return nil }
        return MiniBoxSystemAction(rawValue: String(id.dropFirst(4)))
    }

    public static func makeCenterActions() -> [MiniBoxCenterAction] {
        MiniBoxSystemAction.allCases.map { action in
            MiniBoxCenterAction(
                id: action.centerActionID,
                title: action.title,
                detail: action.detail,
                key: action.key,
                symbol: action.symbol,
                color: action.accentColor,
                placement: .utility
            ) {
                MiniBoxSystemControl.perform(action)
            }
        }
    }

    private static func postMediaKey(_ key: Int) {
        for state in [0xA, 0xB] {
            let flags = NSEvent.ModifierFlags(rawValue: UInt(state << 8))
            let data1 = (key << 16) | (state << 8)
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    private static func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

public extension MiniBoxCenterAction {
    /// True when the action can be triggered repeatedly without closing the Spatial Dock (volume, track, desktop).
    var isRepeatable: Bool {
        MiniBoxSystemControl.systemAction(forCenterActionID: id)?.isRepeatable ?? false
    }
}
