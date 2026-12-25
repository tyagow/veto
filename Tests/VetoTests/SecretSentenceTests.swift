import Foundation
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

@Suite("A password said in a sentence, and an ordinary page about passwords")
struct SecretSentenceTests {
    private func holds(_ text: String) -> Bool { PresentationOnline.holdsSecret(PresentationSource(kind: .screen, name: "Janela", text: text)) }

    @Test(arguments: [
        "The password is hunter2", "Hi! The password for the staging site is Blue42sky, ok?", "A senha do wifi é casa1234", "Senha do wifi galpão: Tigre#2290",
        "a nova senha agora é casa1234", "PIN 4821", "O PIN do cartão é 4821", "CVV: 123", "password: hunter2", "curl with Bearer ya29.a0AbVbY6cQ",
    ]) func isHeld(_ text: String) { #expect(holds("Bom dia.\n" + text + "\nAté logo.")) }

    @Test(arguments: [
        "A senha deve ter 8 caracteres e 1 número.", "Your password must be at least 12 characters long.", "The password is required. You have 3 attempts.",
        "Troque a senha a cada 90 dias. A senha é obrigatória.", "Password security: 81% of breaches in 2024 used stolen passwords.", "Senhas vazadas: 1500 contas em 2024",
        "The password is 256-bit encrypted and is 100% safe.", "A senha expira em 25/12/2026 às 14:30.", "The next pin is 12 cm away. Spin 2024.", "Esqueceu a senha? Ligue 4004.",
        "Choose the Basic plan for $10.", "A basic understanding of Swift 6 is enough.",
    ]) func isOrdinary(_ text: String) { #expect(!holds(text)) }
}
