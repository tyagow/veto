import Testing

enum VetoScreen: String, CaseIterable, Sendable {
    case comecar
    case comecarLigada = "comecar-ligada"
    case comecarNegada = "comecar-negada"
    case ponto
    case pontoMenu = "ponto-menu"
    case pontoTrabalhando = "ponto-trabalhando"
    case pontoPronto = "ponto-pronto"
    case pontoErro = "ponto-erro"
    case explicar
    case ouvir
    case ouvirPausado = "ouvir-pausado"
    case leve
    case slop
    case trocado
    case buscar
    case buscarPalavra = "buscar-palavra"
    case buscarFrase = "buscar-frase"
    case buscarNada = "buscar-nada"
    case buscarVazio = "buscar-vazio"
    case lerEmail = "ler-email"
    case lerCurta = "ler-curta"
    case lerPlanilha = "ler-planilha"
    case lerConversa = "ler-conversa"
    case lerRelatorio = "ler-relatorio"
    case lerFoto = "ler-foto"
    case lerCarregando = "ler-carregando"
    case lerSemia = "ler-semia"
    case lerErro = "ler-erro"
    case escrever
    case escreverLendo = "escrever-lendo"
    case escreverLeve = "escrever-leve"
    case escreverFormato = "escrever-formato"
    case escreverSemprojeto = "escrever-semprojeto"
    case escreverFalta = "escrever-falta"
    case escreverPlano = "escrever-plano"
    case escreverColocado = "escrever-colocado"
    case escreverCopiou = "escrever-copiou"
    case pensar
    case pensarOpcoes = "pensar-opcoes"
    case pensarOuvindo = "pensar-ouvindo"
    case pensarEscolhida = "pensar-escolhida"
    case pensarPlano = "pensar-plano"
    case pensarSemia = "pensar-semia"
    case perguntar
    case perguntarEscrevendo = "perguntar-escrevendo"
    case perguntarOrigem = "perguntar-origem"
    case perguntarTabela = "perguntar-tabela"
    case perguntarAnonima = "perguntar-anonima"
    case perguntarErro = "perguntar-erro"
    case assistente
    case assistenteFechado = "assistente-fechado"
    case ajustesLeitura = "ajustes-leitura"
    case ajustesAtalhos = "ajustes-atalhos"
    case ajustesIa = "ajustes-ia"
    case ajustesAparencia = "ajustes-aparencia"
    case ajustesChat = "ajustes-chat"
    case ajustesVozes = "ajustes-vozes"
    case ajustesGeral = "ajustes-geral"

    var pendente: Bool {
        switch self {
        case .ponto, .pontoMenu, .pontoTrabalhando, .pontoPronto, .pontoErro: false
        case .lerEmail, .lerConversa, .lerPlanilha, .lerRelatorio, .lerFoto, .lerCurta, .lerCarregando, .lerSemia, .lerErro: false
        case .explicar, .ouvir, .ouvirPausado, .leve, .slop, .trocado: false
        case .escrever, .escreverLendo, .escreverLeve, .escreverFormato, .escreverSemprojeto, .escreverFalta,
             .escreverPlano, .escreverColocado, .escreverCopiou: false
        case .buscar, .buscarPalavra, .buscarFrase, .buscarNada, .buscarVazio: false
        case .pensar, .pensarOpcoes, .pensarOuvindo, .pensarEscolhida, .pensarPlano, .pensarSemia: false
        case .perguntar, .perguntarEscrevendo, .perguntarOrigem, .perguntarTabela, .perguntarAnonima, .perguntarErro,
             .assistente, .assistenteFechado: false
        case .comecar, .comecarLigada, .comecarNegada, .ajustesLeitura, .ajustesAtalhos, .ajustesIa,
             .ajustesAparencia, .ajustesChat, .ajustesVozes, .ajustesGeral: false
        }
    }
}

struct VetoScreenTests {
    @Test func prototypeIDs() {
        let expected = """
        comecar comecar-ligada comecar-negada ponto ponto-menu ponto-trabalhando
        ponto-pronto ponto-erro explicar ouvir ouvir-pausado leve
        slop trocado buscar buscar-palavra buscar-frase buscar-nada
        buscar-vazio ler-email ler-curta ler-planilha ler-conversa ler-relatorio
        ler-foto ler-carregando ler-semia ler-erro escrever escrever-lendo
        escrever-leve escrever-formato escrever-semprojeto escrever-falta escrever-plano escrever-colocado
        escrever-copiou pensar pensar-opcoes pensar-ouvindo pensar-escolhida pensar-plano
        pensar-semia perguntar perguntar-escrevendo perguntar-origem perguntar-tabela perguntar-anonima
        perguntar-erro assistente assistente-fechado ajustes-leitura ajustes-atalhos
        ajustes-ia ajustes-aparencia ajustes-chat ajustes-vozes
        ajustes-geral
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        #expect(VetoScreen.allCases.count == 58)
        #expect(Set(VetoScreen.allCases.map(\.rawValue)) == Set(expected))
        #expect(VetoScreen.allCases.filter(\.pendente).isEmpty)
        print("VetoScreen — pendentes: \(VetoScreen.allCases.filter(\.pendente).count)")
    }
}
