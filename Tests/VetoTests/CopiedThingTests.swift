import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// Before any model: what is it that was copied?
@MainActor struct CopiedThingTests {
    private func kind(_ text: String) -> CopiedThing.Kind? { CopiedThing.of(text)?.kind }

    @Test func aLinkIsALinkAndNotAText() throws {
        let link = try #require(CopiedThing.of(" https://blog.exemplo.com.br/como-trocar-a-corrente.html\n"))
        #expect(link.kind == .link && link.title == "Como trocar a corrente" && link.line == "blog.exemplo.com.br" && link.readsPage)
        #expect(CopiedThing.of("Olha isso: https://exemplo.com/a-nova-regra-do-frete")?.readsPage == true)
        #expect(CopiedThing.of("[Regra nova](https://exemplo.com/a-nova-regra-do-frete)")?.urls == [URL(string: "https://exemplo.com/a-nova-regra-do-frete")!])
        let two = try #require(CopiedThing.of("https://exemplo.com/um\nhttps://outro.com/dois"))
        #expect(two.kind == .links && two.title == "2 links" && two.line == "exemplo.com · outro.com" && two.action == "Abrir os 2")
        // A text that has a link is still a text.
        #expect(kind("A Renata respondeu que o contrato novo começa em janeiro e que o valor continua o mesmo de antes. Veja em https://exemplo.com/contrato") == nil)
    }

    @Test func knownSitesAreCalledByName() {
        func said(_ url: String) -> String { let (what, place) = CopiedThing.describe(URL(string: url)!); return what + " · " + place }
        #expect(said("https://github.com/acme/app/pull/482/files") == "Pull request 482 · acme/app no GitHub")
        #expect(said("https://docs.google.com/spreadsheets/d/1abc/edit#gid=0") == "Planilha · Google Docs")
        #expect(said("https://acme.atlassian.net/browse/ACME-215") == "Tarefa ACME-215 · Jira")
        #expect(said("https://exemplo.com/p/8f3a9c2b1d4e5f6a7b8c") == "Página · exemplo.com")
    }

    /// Opening one of these could spend it, or act in the name of the reader.
    @Test func aLinkWithAKeyIsNeverOpenedAlone() {
        for url in ["https://app.exemplo.com/reset-password?token=abc", "https://exemplo.com/verify/9a8b", "https://exemplo.com/unsubscribe?u=1", "https://ana:segredo@exemplo.com/x",
                    "https://exemplo.com/s/9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a", "https://meet.google.com/abc-defg-hij", "https://acme.zoom.us/j/123", "https://exemplo.com/instalador.dmg"] {
            #expect(CopiedThing.of(url)?.readsPage != true, "\(url)")
        }
    }

    @Test func aPasswordGoesNowhere() {
        #expect(kind("xK9mP2vQ7nR4wT8z") == .secret)
        #expect(kind("AKIAIOSFODNN7EXAMPLE") == .secret || kind("AKIAIOSFODNN7EXAMPLE") == nil)
        for text in ["PresentationStageModel", "8f3a9c2b-1d4e-5f6a-7b8c-9d0e1f2a3b4c", "eb90b2fb", "Bom dia, tudo bem?", "R$ 1.240,00", "123.456.789-09", "Sources/MiniBoxCore/Trace/Header.swift", "23/12/2026"] {
            #expect(kind(text) == nil, "\(text)")
        }
    }

    @Test func aPasswordNeverGoesAlongWithTheWindow() async {
        let window = PresentationSource(kind: .screen, name: "Chat", text: "A Renata perguntou: qual é a senha do servidor de testes?")
        for text in ["xK9mP2vQ7nR4wT8z", "https://exemplo.com/a-nova-regra-do-frete", "renata@exemplo.com.br"] {
            let asked = Asked(), whole = await window.includingClipboard(text) { _, copied in asked.add(copied); return true }
            #expect(whole == window && asked.all.isEmpty, "\(text)")
        }
    }

    @Test func otherThingsHaveTheirOwnAction() throws {
        #expect(CopiedThing.of("renata@exemplo.com.br")?.action == "Escrever e-mail")
        #expect(CopiedThing.of("+55 11 98765-4321")?.urls == [URL(string: "tel:+5511987654321")!])
        let folder = try #require(CopiedThing.of(NSTemporaryDirectory()))
        #expect(folder.kind == .file && folder.action == "Mostrar no Finder" && folder.line.hasPrefix("Pasta em"))
        #expect(kind("/nao/existe/arquivo.txt") == nil)
    }

    @Test func aPageBecomesItsWords() {
        let html = """
        <html><head><title>Frete &amp; prazo</title><script>var a = "não";</script></head><body><nav><a>Início</a><a>Contato</a></nav>
        <article><h2>O que muda</h2><p>O frete passa a ser <b>grátis</b> acima de R$&nbsp;200 a partir de janeiro.</p><ul><li>Vale para o Sul e o Sudeste do pa&#237;s</li></ul>
        <table><tr><td>Prazo</td><td>3 dias</td></tr></table>\(String(repeating: "<p>Este texto só dá corpo ao artigo para o teste.</p>", count: 9))</article><footer>Todos os direitos reservados à empresa</footer></body></html>
        """
        let page = CopiedPage.parse(html)
        #expect(page.title == "Frete & prazo")
        #expect(page.text.hasPrefix("## O que muda\nO frete passa a ser grátis acima de R$ 200 a partir de janeiro.\n- Vale para o Sul e o Sudeste do país\nPrazo | 3 dias"))
        #expect(!page.text.contains("Contato") && !page.text.contains("direitos") && !page.text.contains("var a"))
    }

    @Test func aConversationKeepsEveryTurn() {
        let turns = (1...6).map { "<article><h6>Pessoa</h6><p>Esta é a fala número \($0), com o pedido e a resposta que ela recebeu no mesmo dia.</p><p>Sim.</p></article>" }.joined()
        let page = CopiedPage.parse("<html><head><title>Conversa</title></head><body><main>\(turns)</main></body></html>")
        #expect((1...6).allSatisfy { page.text.contains("fala número \($0),") } && page.text.contains("\nSim.") && !page.text.contains("Pessoa") && !page.text.contains("Conversa"))
    }

    @Test func aRedirectNeverReachesAPrivateAddressOrASignInPage() {
        for url in ["http://192.168.0.1/", "http://localhost/x", "http://mac.local/x", "https://exemplo.com/login?next=/x"] { #expect(!CopiedPage.leads(to: URL(string: url)!), "\(url)") }
        #expect(CopiedPage.leads(to: URL(string: "https://www.exemplo.com/a-nova-regra")!))
    }

    /// Public pages, only when asked and never by the browser: VETO_REDE="url url".
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_REDE"] != nil)) func realPages() async {
        for address in (ProcessInfo.processInfo.environment["VETO_REDE"] ?? "").split(separator: " ") {
            let start = Date(), page = await CopiedPage.read(URL(string: String(address))!)
            print("PÁGINA \(address) · \(String(format: "%.1f", -start.timeIntervalSinceNow)) s · \(page?.text.count ?? 0) letras · \(page?.title ?? "não abriu")\n\(page?.text.prefix(700) ?? "")\n---")
            guard ProcessInfo.processInfo.environment["VETO_AO_VIVO"] != nil, let page else { continue }
            let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let preferences = PresentationPreferences(defaults: defaults)
            preferences.form = .folha
            let model = PresentationStageModel(preferences: preferences), begun = Date()
            let launcher = PresentationLauncher(stage: PresentationStageController(model: model), read: { _, _ in IngestedText(text: String(address), sourceAppName: "Clipboard", method: "Clipboard") }, isOpen: { _ in false })
            launcher.readPage = { _, _ in .page(page) }
            launcher.present(.clipboard)
            await launcher.reading?.value
            await model.work?.value
            launcher.stage.hide()
            print("RESUMO \(String(format: "%.1f", -begun.timeIntervalSinceNow)) s · \(model.source?.name ?? "") · \(model.readingTitle)\n  \((model.deck.core ?? []).joined(separator: "\n  "))")
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: 1512, height: 982), form: .pequena, scale: 1, dark: true)
            try? window.photo("pagina-\(URL(string: String(address))!.lastPathComponent)")
            window.window.contentView = nil
            model.stop()
        }
    }

    // MARK: The whole way, with no network

    private func open(_ text: String, page: CopiedPage.Page?) async -> (PresentationStageModel, asked: [String]) {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = PresentationPreferences(defaults: defaults), asked = Asked(), report = VetoCoreTests.report
        preferences.form = .folha
        let model = PresentationStageModel(planner: PresentationPlanner { _, user, _, _ in asked.add(user); return report }, preferences: preferences)
        let launcher = PresentationLauncher(stage: PresentationStageController(model: model), read: { _, _ in IngestedText(text: text, sourceAppName: "Clipboard", method: "Clipboard") }, isOpen: { _ in false })
        launcher.readPage = { _, _ in page.map(LinkedPage.Outcome.page) ?? .nothing }
        launcher.present(.clipboard)
        await launcher.reading?.value
        await model.work?.value
        launcher.stage.hide()
        return (model, asked.all)
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock(); private var texts: [String] = []
        func add(_ text: String) { lock.withLock { texts.append(text) } }
        var all: [String] { lock.withLock { texts } }
    }

    @Test func aCopiedLinkReadsThePage() async {
        let (model, asked) = await open("https://exemplo.com/a-nova-regra-do-frete", page: .init(title: "A nova regra", text: "O frete passa a ser grátis acima de R$ 200 a partir de janeiro."))
        #expect(model.thing == nil && model.source?.name == "exemplo.com" && model.source?.originalText.contains("grátis acima") == true)
        #expect(asked.first?.contains("grátis acima") == true && asked.first?.contains("https://") == false)
        model.stop()
    }

    @Test func aPageThatDoesNotOpenSaysSoAndAPasswordIsNotRead() async {
        let (closed, asked) = await open("https://exemplo.com/a-nova-regra-do-frete", page: nil)
        #expect(closed.thing?.title == "A nova regra do frete" && closed.thing?.line == "exemplo.com. Não consegui ler a página daqui." && asked.isEmpty && closed.source == nil)
        var opened: [URL] = []
        closed.onOpen = { opened = $0 }
        closed.readingAction()
        #expect(opened == [URL(string: "https://exemplo.com/a-nova-regra-do-frete")!])
        let (secret, none) = await open("xK9mP2vQ7nR4wT8z", page: nil)
        #expect(secret.thing?.kind == .secret && none.isEmpty && secret.source == nil && !secret.thing!.title.contains("xK9"))
    }

    @Test func pages() throws {
        for (index, (text, outcome)) in [("https://exemplo.com/a-nova-regra-do-frete", LinkedPage.Outcome.nothing), ("xK9mP2vQ7nR4wT8z", nil), ("https://app.exemplo.com/reset-password?token=abc", nil),
                                         ("https://acme.slack.com/archives/C01ABC/p1700000000123456", .signIn), ("https://docs.google.com/document/d/1/edit", .forbidden)].enumerated() {
            let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let preferences = PresentationPreferences(defaults: defaults)
            preferences.form = .folha
            let model = PresentationStageModel(preferences: preferences)
            var thing = try #require(CopiedThing.of(text))
            if let outcome { thing.explain(outcome) }
            model.show(thing)
            let window = VetoTestWindow(VetoReadSheet(model: model), screen: CGSize(width: 1512, height: 982), form: .pequena, scale: 1, dark: true)
            defer { window.window.contentView = nil }
            try window.photo("copiado-\(index)")
        }
    }

    @Test func aPasswordInASentenceDoesNotGoWithTheWindow() async {
        let window = PresentationSource(kind: .screen, name: "Chat", text: "Qual é a senha do wifi do galpão?")
        for copy in ["A senha do wifi é casa1234", "Senha do wifi galpão: Tigre#2290", "Abc12345!", "PIN 4821", "4111 1111 1111 1111"] {
            let asked = Asked(), together = await window.includingClipboard(copy) { _, copied in asked.add(copied); return true }
            #expect(together.lines == window.lines, "\(copy)")
            #expect(asked.all.isEmpty, "\(copy)")
        }
        let plain = await window.includingClipboard("O wifi do galpão caiu às 14h e volta amanhã") { _, _ in true }
        #expect(plain.lines != window.lines)
    }
}
