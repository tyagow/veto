import Foundation
import Vision

/// A key can be cut out of a text, and not out of a picture. One that shows a password stays on the machines of the person.
/// Everything that sends a picture passes here: the order of the person, one chosen AI, Claude Code and the Chat.
package enum MiniBoxPictureGuard {
    package static let kept = L("Parece haver uma senha ou chave aqui. A imagem não foi para uma IA online. Use uma IA deste Mac ou da sua rede.")

    package static func check(_ pictures: [Data], text: String, for profile: MiniBoxAIProfile) async throws {
        let pictures = pictures.filter { !$0.isEmpty }
        guard !pictures.isEmpty, !MiniBoxPrivateEndpoint.isPrivate(profile) else { return }
        // Who asks may have hidden the key in the words already, and the picture still shows it.
        var holds = text.contains("[REDACTED]") || holdsSecret(text)
        for picture in pictures where !holds { holds = holdsSecret(await words(in: picture)) }
        if holds { throw MiniBoxAIRunnerError.localFailed(kept) }
    }

    private static func holdsSecret(_ text: String) -> Bool { redactLikelySecrets(text) != text }

    static func words(in picture: Data) async -> String {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            // A password is not a word to correct.
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["pt-BR", "en-US"]
            try? VNImageRequestHandler(data: picture).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }
}
