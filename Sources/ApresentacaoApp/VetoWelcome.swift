import SwiftUI
import AppKit
import AVFoundation
import MiniBoxCore

enum VetoColor: String, CaseIterable {
    case sistema, claro, escuro
    static let key = "minibox.veto.cor"

    var title: String { switch self { case .sistema: "Seguir o Mac"; case .claro: "Claro"; case .escuro: "Escuro" } }
    static var current: VetoColor {
        get { VetoColor(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .sistema }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    @MainActor func apply() {
        switch self {
        case .sistema: NSApp.appearance = nil
        case .claro: NSApp.appearance = NSAppearance(named: .aqua)
        case .escuro: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum VetoPermission: Int, CaseIterable {
    case screen, field, microphone
    var title: String { switch self { case .screen: "Ler a tela"; case .field: "Colocar o texto"; case .microphone: "Ouvir a sua voz" } }
    var detail: String {
        switch self {
        case .screen: "Para ler a janela que você escolher."
        case .field: "Para escrever no e-mail por você."
        case .microphone: "Opcional. Para ditar em vez de digitar."
        }
    }
    var action: String { switch self { case .screen: "Ligar a leitura da tela"; case .field: "Ligar a escrita"; case .microphone: "Ligar o microfone" } }
    var explanation: String {
        switch self {
        case .screen: "O Veto lê a janela sob o mouse quando você pede. Depois de ligar a Gravação de Tela, feche e abra o Veto."
        case .field: "A Acessibilidade deixa o Veto colocar a resposta no campo em que você estava. Sem ela, você pode copiar e colar o texto."
        case .microphone: "O microfone só abre quando você pede. O som vira texto neste Mac. Só uma voz ao vivo, se você escolher uma, recebe o som."
        }
    }

    @MainActor var enabled: Bool {
        switch self {
        case .screen: Permissions.hasScreenRecordingPermission
        case .field: Permissions.hasAccessibilityPermission
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    @MainActor func request() {
        switch self {
        case .screen: _ = Permissions.requestScreenRecordingPermission()
        case .field: _ = Permissions.requestAccessibilityPermission()
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
            } else { settings() }
        }
    }

    @MainActor func settings() {
        switch self {
        case .screen: Permissions.openScreenRecordingSettings()
        case .field: Permissions.openAccessibilitySettings()
        case .microphone: if let url = MiniBoxListener.Problem.microphoneDenied.settings { NSWorkspace.shared.open(url) }
        }
    }
}

struct VetoWelcomeSheet: View {
    let close: () -> Void
    var still = false
    var allowed: (VetoPermission) -> Bool = { $0.enabled }
    @State var selected = VetoPermission.screen
    @State var asked: Set<VetoPermission> = []
    @State private var clock = VetoBridgeClock()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let missing = VetoPermission.allCases.filter { !allowed($0) }
            let denied = asked.contains(selected) && missing.contains(selected)
            let label = missing.count == 1 ? "1 permissão" : "\(missing.count) permissões"
            let header = VetoContextHeader("Começar", context: [("O que é", "Lê e escreve por cima de qualquer app"), ("Quanto falta", label)], close: close)
            let action = denied ? "Abrir os Ajustes do Sistema" : allowed(selected) ? (missing.isEmpty ? "Pronto" : "Continuar") : selected.action
            let primary = VetoAction(action) {
                if denied { selected.settings() }
                else if !allowed(selected) { asked.insert(selected); selected.request() }
                else if let next = missing.first { selected = next }
                else { close() }
            }
            let footer = VetoFooter(primary, secondary: [VetoAction(denied ? "Usar sem ela" : "Agora não", perform: close)], note: "Dá para mudar depois, em Ajustes")
            VetoSheet(.cheia, header: header, footer: footer) { _ in
                VetoScroll("permissions") {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(VetoPermission.allCases, id: \.self) { item in
                            let support = allowed(item) ? "Ligada" : asked.contains(item) ? "Desligada. O resto continua a funcionar." : item.detail
                            VetoLine(item.title, support: support, id: item.title, state: item == selected ? .on : .normal, bridge: clock.bridge) {
                                selected = item
                                clock.start(still: still)
                            }
                        }
                    }
                }
            } place: { _ in
                VetoProofPlace(count: VetoPermission.allCases.count, selected: selected.rawValue) { index in
                    if let index, let item = VetoPermission(rawValue: index) {
                        VetoText(asked.contains(item) && missing.contains(item) ? "O que muda sem esta permissão" : item.title,
                                 role: .title, id: "permission.\(index)")
                        VetoText(item.explanation, role: .body, id: "details.\(index)")
                    }
                }
            }
            .onChange(of: missing) {
                if !missing.contains(selected), let next = missing.first { selected = next }
            }
        }
        .onAppear { clock.start(still: true) }
        .onExitCommand(perform: close)
    }
}
