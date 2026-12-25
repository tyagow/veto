import Foundation
@testable import MiniBoxSharedCore
import Testing

@Suite("The language of the interface")
struct InterfaceLanguageTests {
    private let table = [
        "Abrir": "Open",
        "Voltar": "Back",
        "Voltar#reset": "Reset",
        "{1} guardados": "{1} saved",
        "{1} de {2}": "{2} has {1}",
        "Nome: {1}, {1} vez": "Name: {1}",
        "Chave {x}": "Key {x} {9} {"
    ]

    private func english(_ text: ShownText, use: String? = nil) -> String { text.shown(in: .english, use: use, table: table) }

    @Test("Each language shows its own text")
    func bothLanguages() {
        #expect(english("Abrir") == "Open")
        #expect(ShownText("Abrir").shown(in: .portuguese, table: table) == "Abrir")
        #expect(InterfaceLanguage.english.locale.identifier == "en_US" && InterfaceLanguage.portuguese.locale.identifier == "pt_BR")
        #expect(InterfaceLanguage.english.speechCode == "en-US" && InterfaceLanguage.portuguese.speechCode == "pt-BR")
        // An instruction in Portuguese stays as it was.
        #expect(InterfaceLanguage.portuguese.answerRule.isEmpty && InterfaceLanguage.english.answerRule.contains("English"))
    }

    @Test("A text with no translation shows the Portuguese one, with its arguments")
    func missing() {
        #expect(english("Fechar") == "Fechar")
        #expect(english("Fechar \(3) janelas") == "Fechar 3 janelas")
        #expect(english("") == "")
    }

    @Test("The arguments go to the place that the English text gives them")
    func arguments() {
        let count = 12
        #expect(english("\(count) guardados") == "12 saved")
        #expect(ShownText("\(count) guardados").shown(in: .portuguese, table: table) == "12 guardados")
        #expect(english("\("três") de \("Ana")") == "Ana has três")
        // An argument with the mark of an argument stays as the person wrote it.
        #expect(english("\("{2}") de \("{1}")") == "{1} has {2}")
        #expect(english("Chave {x}") == "Key {x} {9} {")
        #expect(english("Nome: \("Ana"), \(1) vez") == "Nome: Ana, 1 vez")
        #expect(english("\("") guardados") == " saved")
        // The tests run in Portuguese.
        let grouped: ShownText = "\(grouped: 1_234) guardados"
        #expect(grouped.key == "{1} guardados" && grouped.arguments == [InterfaceLanguage.current == .english ? "1,234" : "1.234"])
    }

    @Test("One Portuguese text can have two meanings")
    func meanings() {
        #expect(english("Voltar") == "Back")
        #expect(english("Voltar", use: "reset") == "Reset")
        #expect(english("Voltar", use: "other") == "Back")
        #expect(ShownText("Voltar").shown(in: .portuguese, use: "reset", table: table) == "Voltar")
    }

    @Test("The choice of the person wins. Without one the interface follows the Mac")
    func choice() {
        #expect(InterfaceLanguage.resolve(nil, mac: ["pt-BR", "en-US"]) == .portuguese)
        #expect(InterfaceLanguage.resolve(nil, mac: ["pt-PT"]) == .portuguese)
        #expect(InterfaceLanguage.resolve(nil, mac: ["en-US", "pt-BR"]) == .english)
        #expect(InterfaceLanguage.resolve(nil, mac: ["ja-JP"]) == .english)
        #expect(InterfaceLanguage.resolve(nil, mac: []) == .english)
        #expect(InterfaceLanguage.resolve("system", mac: ["pt-BR"]) == .portuguese)
        #expect(InterfaceLanguage.resolve("en", mac: ["pt-BR"]) == .english)
        #expect(InterfaceLanguage.resolve("pt-BR", mac: ["en-US"]) == .portuguese)
        // A value this version does not know.
        #expect(InterfaceLanguage.resolve("fr", mac: ["pt-BR"]) == .portuguese)
    }

    @Test("The tests run in Portuguese, on a Mac in any language", .enabled(if: ProcessInfo.processInfo.environment["VETO_INTERFACE_LANGUAGE"] == nil))
    func current() {
        #expect(InterfaceLanguage.current == .portuguese)
        #expect(L("Abrir") == "Abrir" && L("\(2) guardados") == "2 guardados")
    }

    @Test("A saved text is found in the language it was saved in")
    func eachLanguage() {
        #expect(inEachLanguage("Abrir") == ["Abrir", "Open"])
    }

    @Test("The English table keeps every argument, leaves nothing empty and uses no dash as punctuation")
    func wholeTable() {
        func marks(_ text: String) -> Set<String> { Set(text.matches(of: /\{\d+\}/).map { String($0.output) }) }
        #expect(EnglishTexts.all.count > 2_900)
        for (key, english) in EnglishTexts.all {
            #expect(!english.isEmpty || key.isEmpty, "\(key)")
            #expect(marks(key) == marks(english), "\(key)")
            #expect(!english.contains(" — ") && !english.contains(" – "), "\(key)")
        }
    }

    @Test("Who used the app when it was only in Portuguese keeps it, one time")
    func keepsPortuguese() {
        #expect(InterfaceLanguage.firstChoice(saved: nil, usedBefore: true) == .portuguese)
        #expect(InterfaceLanguage.firstChoice(saved: nil, usedBefore: false) == .system)
        // The next openings, and a choice of the person, change nothing.
        #expect(["system", "en", "pt-BR"].allSatisfy { InterfaceLanguage.firstChoice(saved: $0, usedBefore: true) == nil })
    }
}
