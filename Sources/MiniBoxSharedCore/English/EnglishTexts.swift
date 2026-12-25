/// The English of the interface, one table for each module. scripts/check-english.py finds what is missing or not used.
public enum EnglishTexts {
    public static let all: [String: String] = [
        apresentacaoApp, miniBoxPresentation, prismTool, miniBoxPrompt, miniBoxRefine, miniBoxBrainstorm, miniBoxCore, miniBoxSharedCore
    ].reduce(into: [:]) { all, table in all.merge(table) { first, _ in first } }
}
