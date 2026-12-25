import Foundation
import MiniBoxCore

/// What can be done by voice without the AI. Only a sentence that is nothing but the command counts: the same words
/// inside a longer thought are part of the thought.
enum BrainstormCommand: Equatable {
    enum Which: Equatable { case number(Int), this, last }

    case choose(Which), refuse(Which), putAway(Which), open(Which), join(Which, Which)
    case more, undo, redo, stop, mute, clear
    case showPlan, hidePlan, finish, copyPlan, savePlan
    case seeScreen, useCopy, help, close
    case showTalk, voiceOn, voiceOff, showFolder, hideDrawing, tidy

    /// What the help shows, in the order a talk goes.
    static let spoken: [(String, String)] = [
        (L("“Quero a segunda”"), L("entra no plano")), (L("“Não quero a terceira”"), L("sai e não volta")), (L("“Abre a primeira”"), L("mostra mais dela")),
        (L("“Junta a primeira com a segunda”"), L("vira uma só")), (L("“Mais opções”"), L("troca as que estão na mesa")), (L("“Desfaz”"), L("volta um passo")),
        (L("“Olha a minha tela”"), L("a foto da janela entra na conversa")), (L("“Usa o que eu copiei”"), L("o texto copiado entra na conversa")),
        (L("“Procura a pasta do site novo”"), L("acha a pasta neste Mac e mostra o que tem")), (L("“O que tem nesse projeto?”"), L("lê os arquivos da pasta e responde")),
        (L("“Abre a pasta no Finder”"), L("mostra a última pasta vista")), (L("“Faz um desenho disso”"), L("um diagrama na tela")), (L("“Liga a voz”"), L("ele fala as respostas")),
        (L("“Mostra a conversa”"), L("tudo o que foi dito, escrito")), (L("“Mostra o plano”"), L("abre o plano ao lado")), (L("“Fecha o plano”"), L("termina, para copiar ou salvar")), (L("“Arruma as janelas”"), L("ajusta a folha à tela")), (L("“Para de ouvir”"), L("desliga o microfone")),
    ]

    private static let numbers: [String: Int] = [
        "1": 1, "um": 1, "uma": 1, "primeira": 1, "primeiro": 1, "2": 2, "dois": 2, "duas": 2, "segunda": 2, "segundo": 2,
        "3": 3, "tres": 3, "terceira": 3, "terceiro": 3,
    ]
    /// Words that carry no meaning at the start or the end of a command.
    private static let noise: Set<String> = ["ok", "ta", "bom", "entao", "ai", "agora", "por", "favor", "eu", "veto", "ei", "olha", "acho", "que", "pode", "so", "isso", "sim", "beleza", "la"]
    private static let small: Set<String> = ["a", "o", "as", "os", "da", "do", "de", "com", "na", "no", "e", "opcao", "numero", "ideia", "janela", "card", "essa", "minha", "meu", "me", "eu", "mim"]

    /// "A primeira e a terceira", inside a longer sentence. "Um" and "duas" are too common to count there.
    static func ordinals(_ text: String) -> [Int] {
        words(text).compactMap { word in
            if InterfaceLanguage.current == .english, let index = ["first", "second", "third"].firstIndex(of: word) { return index + 1 }
            return ["primeir", "segund", "terceir"].firstIndex { word.hasPrefix($0) && word.count == $0.count + 1 }.map { $0 + 1 }
        }
    }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func parse(_ text: String, options: [BrainstormBoard.Option] = []) -> BrainstormCommand? {
        let all = words(text)
        guard !all.isEmpty, all.count <= 12 else { return nil }
        if all.count == 4, all[0] == "tira", all[1] == "a", ["do", "da"].contains(all[2]) {
            let matches = options.indices.filter { Self.words(options[$0].title).contains(all[3]) }
            if matches.count == 1, let i = matches.first { return .refuse(.number(i + 1)) }
        }
        if InterfaceLanguage.current == .english, let found = english(all) { return found }
        let exact = all.joined(separator: " ")
        if let found = fixed[exact] { return found }
        var words = all
        while let first = words.first, noise.contains(first), words.count > 1 { words.removeFirst() }
        while let last = words.last, ["ai", "agora", "favor", "por", "entao", "ta"].contains(last), words.count > 1 { words.removeLast() }
        if let found = fixed[words.joined(separator: " ")] { return found }

        // With and without the small words: "pode ser a primeira" starts with one.
        for bare in [exact, words.joined(separator: " ")] { for (verbs, make) in pairs {
            for verb in verbs where bare.hasPrefix(verb + " ") {
                let rest = bare.dropFirst(verb.count + 1).split(separator: " ").map(String.init)
                // "junta a primeira com a segunda"
                if make == nil {
                    let found = rest.compactMap { numbers[$0] }, others = rest.filter { numbers[$0] == nil && !small.contains($0) }
                    if found.count == 2, found[0] != found[1], others.isEmpty { return .join(.number(found[0]), .number(found[1])) }
                } else if let make, let which = which(rest) {
                    return make(which)
                }
            }
        } }
        // "a segunda não", "essa não"
        if words.last == "nao", let which = which(Array(words.dropLast())) { return .refuse(which) }
        return nil
    }

    /// "A segunda", as an answer to "qual?".
    static func which(_ text: String) -> Which? {
        if InterfaceLanguage.current == .english, let found = englishWhich(words(text)) { return found }
        return which(words(text).filter { !noise.contains($0) })
    }

    private static func which(_ words: [String]) -> Which? {
        guard !words.isEmpty, words.count <= 4 else { return nil }
        if words.contains("ultima") || words.contains("ultimo"), words.allSatisfy({ small.contains($0) || $0.hasPrefix("ultim") }) { return .last }
        let found = words.compactMap { numbers[$0] }, others = words.filter { numbers[$0] == nil && !small.contains($0) }
        if found.count == 1, others.isEmpty { return .number(found[0]) }
        return found.isEmpty && others.allSatisfy({ these.contains($0) }) && words.contains(where: { these.contains($0) }) ? .this : nil
    }
    private static let these: Set<String> = ["essa", "esse", "esta", "este", "dessa", "desse", "desta", "deste", "ela", "dela"]

    /// The longer verb first. Nil joins two.
    private static let pairs: [([String], (@Sendable (Which) -> BrainstormCommand)?)] = [
        (["nao quero", "nao gostei", "nao gosto", "descarta", "elimina", "recuso", "apaga", "esquece", "tira", "remove"], { .refuse($0) }),
        (["fecha", "guarda", "esconde"], { .putAway($0) }),
        (["quero", "gostei", "gosto", "escolho", "escolhe", "escolher", "fico", "fica", "ficamos", "vamos", "vou", "vai", "aceito", "prefiro", "pega", "pode ser", "decide"], { .choose($0) }),
        (["abre mais", "fala mais", "explica melhor", "mostra mais", "abre", "abrir", "detalha", "explica", "mostra", "aprofunda"], { .open($0) }),
        (["junta", "juntar", "une", "mistura", "combina"], nil),
    ]

    private static let fixed: [String: BrainstormCommand] = {
        var all: [String: BrainstormCommand] = [:]
        func add(_ command: BrainstormCommand, _ phrases: String...) { for phrase in phrases { all[phrase] = command } }
        add(.more, "mais opcoes", "mais opcao", "outras opcoes", "outras", "outra opcao", "mais ideias", "outras ideias", "me da mais", "me da mais opcoes", "da mais opcoes", "quero mais opcoes", "quero outras opcoes", "quero ver outras", "nenhuma", "nenhuma dessas", "nenhuma delas", "nao gostei de nenhuma")
        add(.undo, "desfaz", "desfazer", "desfaca", "volta", "voltar", "volta um passo", "volta atras", "volta a anterior", "volta isso")
        add(.redo, "refaz", "refazer", "avanca")
        add(.stop, "para de falar", "para de procurar", "para", "pare", "pera", "espera", "cancela", "calma", "para tudo")
        add(.mute, "para de ouvir", "para de escutar", "desliga o microfone", "fecha o microfone", "pausa", "pausa a escuta", "silencio", "nao me ouve")
        add(.clear, "limpa a mesa", "limpa tudo", "limpa a tela", "fecha todas", "fecha as opcoes")
        add(.showPlan, "plano", "o plano", "mostra o plano", "mostrar o plano", "abre o plano", "abrir o plano", "ver o plano", "quero ver o plano", "cade o plano", "como esta o plano")
        add(.showTalk, "conversa", "a conversa", "mostra a conversa", "mostrar a conversa", "abre a conversa", "abre o chat", "mostra o chat", "chat", "volta para a conversa")
        add(.voiceOn, "liga a voz", "ligar a voz", "fala comigo", "fala em voz alta", "quero ouvir voce", "ativa a voz")
        add(.voiceOff, "desliga a voz", "desligar a voz", "sem voz", "fica mudo", "nao precisa falar")
        add(.showFolder, "abre a pasta", "abre a pasta no finder", "abre no finder", "mostra no finder", "abre essa pasta", "abre essa pasta no finder")
        add(.hideDrawing, "fecha o desenho", "tira o desenho", "esconde o desenho", "fecha o diagrama", "tira o diagrama")
        add(.tidy, "arruma as janelas", "arrumar as janelas", "arruma a tela", "organiza as janelas", "organiza a tela", "junta as janelas")
        add(.hidePlan, "esconde o plano", "guarda o plano", "tira o plano")
        add(.finish, "fecha o plano", "fechar o plano", "fechamos o plano", "termina o plano", "finaliza o plano", "o plano esta pronto", "plano fechado", "fechou o plano")
        add(.copyPlan, "copia o plano", "copiar o plano", "copia tudo")
        add(.savePlan, "salva o plano", "salvar o plano", "salva em arquivo")
        add(.seeScreen, "olha a minha tela", "olha minha tela", "olha a tela", "ve a minha tela", "ve a tela", "le a minha tela", "le a tela", "olha aqui", "olha isso aqui", "olha essa janela", "olha esta janela")
        add(.useCopy, "usa o que eu copiei", "usa o que copiei", "usa o texto copiado", "cola o que eu copiei", "pega o que eu copiei", "le o que eu copiei", "olha o que eu copiei")
        add(.help, "ajuda", "o que eu posso falar", "o que posso falar", "quais sao os comandos", "comandos")
        add(.close, "fecha o estudio", "fechar o estudio", "fecha o brainstorm", "encerra", "encerrar", "pode fechar", "fecha tudo")
        return all
    }()
}
