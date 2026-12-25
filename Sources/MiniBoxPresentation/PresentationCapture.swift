import CoreGraphics
import MiniBoxCore

/// The app that shows the presentation.
package enum PresentationHost {
    package static let name = L("Veto")
    /// scripts/build-apresentacao.sh reads it from here.
    package static let version = "2.4.0"
}

extension PresentationSource {
    /// What was read, as a source. The copy has no app of its own.
    package init(_ read: IngestedText, as kind: Kind) {
        self.init(kind: kind, name: read.sourceAppName == "Clipboard" ? L("o que você copiou") : read.sourceAppName,
                  text: read.text, image: read.imagePNGData, imageSize: read.imagePixelSize)
    }

    /// Why there is nothing to show, and what to do about it.
    @MainActor
    package static func missing(_ kind: Kind, canSeeScreen: Bool = CGPreflightScreenCaptureAccess()) -> String {
        switch kind {
        case .screen, .window:
            canSeeScreen ? L("Não consegui a foto desta vez. Tente de novo.")
                : L("O \(PresentationHost.name) precisa de permissão: Ajustes do Sistema → Privacidade → Gravação de Tela.")
        case .clipboard: L("Nada copiado. Copie um texto ou uma imagem e aperte ⌥⇧C.")
        case .selection: L("Nenhum texto marcado. Marque um texto, ou escolha abaixo de onde ler.")
        }
    }
}
