import Foundation
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// A link that wants a sign-in: which way it takes, and what is said when no way works.
@MainActor struct LinkedPageTests {
    private func url(_ text: String) -> URL { URL(string: text)! }

    @Test func aGoogleDocumentIsAskedForAsAPlainPage() {
        let id = "1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms"
        func read(_ path: String) -> String { LinkedPage.readable(url("https://docs.google.com/" + path)).absoluteString.replacingOccurrences(of: "https://docs.google.com/", with: "") }
        #expect(read("document/d/\(id)/edit?usp=sharing") == "document/d/\(id)/mobilebasic")
        #expect(read("spreadsheets/d/\(id)/edit#gid=42") == "spreadsheets/d/\(id)/htmlview?gid=42")
        #expect(read("presentation/u/1/d/\(id)/edit") == "presentation/d/\(id)/htmlpresent?authuser=1")
        #expect(read("a/empresa.com/document/d/\(id)/edit") == "document/d/\(id)/mobilebasic")
        #expect(LinkedPage.readable(url("https://exemplo.com/document/d/\(id)/edit")).host == "exemplo.com")
        #expect(read("forms/d/e/\(id)/viewform") == "forms/d/e/\(id)/viewform")
    }

    @Test func aMessageOfSlackStaysInTheBrowser() {
        #expect(LinkedPage.readable(url("https://acme.slack.com/archives/C01ABC/p1700000000123456?thread_ts=1700000000.1&cid=C01ABC")).absoluteString == "https://acme.slack.com/messages/C01ABC/p1700000000123456?thread_ts=1700000000.1&cid=C01ABC")
        #expect(LinkedPage.asksToSignIn(.init(html: "", url: url("https://acme.slack.com/?redir=x")), letters: 5_000) && !LinkedPage.asksToSignIn(.init(html: "", url: url("https://app.slack.com/client/T1/C1")), letters: 900))
    }

    @Test func theSamePageInAnotherTabIsFound() {
        func same(_ one: String, _ other: String) -> Bool { MiniBoxBrowserPage.same(url(one), url(other)) }
        #expect(same("https://www.exemplo.com/a/?utm_source=x&b=1#parte", "https://exemplo.com/a?b=1"))
        #expect(same("https://exemplo.com/a?b=1&c=2", "https://exemplo.com/a?c=2&b=1"))
        #expect(!same("https://exemplo.com/a?b=1", "https://exemplo.com/a?b=2") && !same("http://localhost:3000/a", "http://localhost:4000/a"))
        #expect(!same("https://mail.google.com/mail/u/0/#inbox/abc", "https://mail.google.com/mail/u/0/#inbox/def"))
        #expect(MiniBoxBrowserPage.isMeeting(url("https://meet.google.com/abc-defg-hij")) && !MiniBoxBrowserPage.isMeeting(url("https://docs.google.com/x")))
    }

    /// Each window is of one profile, and only one of them is signed in.
    @Test func theWindowThatKnowsTheSiteIsAskedFirst() {
        let work = [url("https://docs.google.com/a"), url("https://acme.slack.com/x")], home = [url("https://mail.google.com/b")], other = [url("https://exemplo.com")], call = [url("https://meet.google.com/abc"), url("https://jornal.com")]
        func order(_ address: String) -> [Int] { MiniBoxBrowserPage.order([call, other, home, work], active: [call[0], other[0], home[0], work[0]], for: url(address)) }
        #expect(order("https://docs.google.com/document/d/1") == [3, 2, 1, 0])
        #expect(order("https://jornal.com/y") == [0, 1, 2, 3] && order("https://loja.com/y") == [1, 2, 3, 0])
    }

    @Test func aDoorIsNotThePage() {
        func outcome(_ address: String, _ body: String) -> LinkedPage.Outcome { LinkedPage.outcome(.init(html: "<html><head><title>Plano</title></head><body>\(body)</body></html>", url: url(address))) }
        let words = String(repeating: "<p>A entrega de janeiro depende da revisão da Renata até sexta.</p>", count: 4)
        #expect(outcome("https://accounts.google.com/v3/signin/identifier", words) == .signIn)
        #expect(outcome("https://exemplo.com/login?next=/plano", words) == .signIn)
        #expect(outcome("https://exemplo.com/plano", "<p>Entre com a sua conta para continuar aqui.</p><input name=p type=\"password\">") == .signIn)
        #expect(outcome("https://exemplo.com/plano", "<p>oi</p>") == .nothing)
        #expect(outcome("https://exemplo.com/plano", "<p>Falhou ao buscar os dados. Abra o console para ver mais.</p>") == .nothing)
        #expect(outcome("https://docs.google.com/document/d/1/mobilebasic", "<p>Comprar o caderno novo na sexta.</p>") != .nothing)
        guard case .page(let page) = outcome("https://exemplo.com/plano", words) else { Issue.record("a página não veio"); return }
        #expect(page.title == "Plano" && page.text.hasPrefix("A entrega de janeiro"))
    }

    @Test func whatIsSaidWhenThePageDoesNotCome() throws {
        var link = try #require(CopiedThing.of("https://docs.google.com/document/d/1/edit"))
        #expect(link.readsPage && link.title == "Documento" && link.line == "Google Docs")
        link.explain(.signIn)
        #expect(link.action == "Entrar no navegador" && link.line.contains("Entre uma vez") && link.urls.first?.host == "docs.google.com")
        var shut = try #require(CopiedThing.of("https://docs.google.com/document/d/2/edit"))
        shut.explain(.locked)
        #expect(shut.action == "Abrir no navegador" && shut.line.hasPrefix("Google Docs. Para o Veto ler, ligue no menu do navegador: ") && shut.line.contains("JavaScript"))
        link.explain(.forbidden)
        #expect(link.action == "Abrir os Ajustes" && link.urls.first?.scheme == "x-apple.systempreferences")
        #expect(CopiedThing.of("https://meet.google.com/abc-defg-hij")?.action == "Entrar na reunião")
        #expect(CopiedThing.of("http://localhost:3000/painel")?.readsPage == true)
    }

    // MARK: GitHub

    @Test func eachAddressOfGitHubHasItsQuestion() {
        func ask(_ path: String) -> GitHubPage.Ask? { GitHubPage.Ask(url("https://github.com/" + path)) }
        #expect(ask("acme/loja/pull/482/files")?.kind == .pull && ask("acme/loja/pull/482")?.arguments.prefix(5) == ["pr", "view", "482", "-R", "github.com/acme/loja"])
        #expect(ask("acme/loja/issues/7")?.kind == .issue && ask("acme/loja/commit/a6a92a6a")?.kind == .commit)
        #expect(ask("acme/loja/actions/runs/123/job/9")?.arguments[2] == "123")
        #expect(ask("acme/loja/blob/main/docs/Meu%20guia.md")?.arguments[1] == "repos/acme/loja/contents/docs/Meu%20guia.md?ref=main")
        for path in ["acme", "acme/loja/pull/new", "acme/loja/issues", "settings/tokens", "acme/loja/blob/main/foto.png", "-x/loja", "acme/loja/commit/--hostname"] { #expect(ask(path) == nil, "\(path)") }
    }

    @Test func aPullRequestBecomesItsFacts() throws {
        let ask = try #require(GitHubPage.Ask(url("https://github.com/acme/loja/pull/482")))
        let page = try #require(ask.page("""
        {"title":"Troca o frete","state":"OPEN","isDraft":false,"author":{"login":"renata"},"body":"O frete grátis começa em R$ 200.<!-- modelo -->","additions":87,"deletions":29,"changedFiles":6,"mergeable":"CONFLICTING",
        "reviewDecision":"CHANGES_REQUESTED","statusCheckRollup":[{"name":"testes","conclusion":"FAILURE","status":"COMPLETED"},{"name":"estilo","conclusion":"SUCCESS"},{"context":"site","state":"PENDING"}],
        "comments":[],"reviews":[{"author":{"login":"luiz"},"state":"CHANGES_REQUESTED","body":"Falta o caso do Norte."}],"files":[{"path":"frete.swift","additions":80,"deletions":20}]}
        """))
        #expect(page.title == "Pull request 482 de acme/loja: Troca o frete")
        #expect(page.text.hasPrefix("Situação: aberto\nAutor: renata\nRevisão: pediram mudanças\nTem conflito com a versão principal.\nTestes: 1 de 3 passaram ou foram pulados, 1 em andamento\n- testes: falhou\nTamanho: 6 arquivos, 87 linhas a mais e 29 a menos"))
        #expect(page.text.contains("## Descrição\nO frete grátis começa em R$ 200.") && !page.text.contains("modelo"))
        #expect(page.text.contains("luiz (pediram mudanças): Falta o caso do Norte.") && page.text.contains("- frete.swift: +80 -20"))
        #expect(ask.page("não é json") == nil)
    }

    @Test func theOtherAccountsAreAskedToo() {
        let status = #"{"hosts":{"github.com":[{"login":"empresa","active":true,"state":"success"},{"login":"pessoal","active":false,"state":"success"},{"login":"velha","active":false,"state":"error"}]}}"#
        #expect(GitHubPage.otherAccounts(status) == ["pessoal"] && GitHubPage.otherAccounts("x") == [])
    }

    /// Real pages, only in a browser started for the test: VETO_CHROME=pid VETO_LOGIN="url url". Never the browser of the person.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_CHROME"] != nil)) func realPages() async throws {
        let pid = try #require(pid_t(ProcessInfo.processInfo.environment["VETO_CHROME"] ?? ""))
        for address in (ProcessInfo.processInfo.environment["VETO_LOGIN"] ?? "").split(separator: " ").map({ url(String($0)) }) {
            let start = Date(), found = await MiniBoxBrowserPage.read(LinkedPage.readable(address), in: pid, timeout: 18, isDoor: LinkedPage.isDoor, words: {
                let letters = CopiedPage.parse($0.html).text.count
                return LinkedPage.asksToSignIn($0, letters: letters) ? MiniBoxBrowserPage.door : letters
            })
            let time = String(format: "%.1f", -start.timeIntervalSinceNow)
            guard case .page(let raw) = found else { print("LOGIN \(address.host ?? "") · \(time) s · \(found)"); continue }
            let outcome = LinkedPage.outcome(raw)
            let said = if case .page(let page) = outcome { "\(page.text.count) letras · \(page.title.prefix(60))" } else { "\(outcome)" }
            print("LOGIN \(address.host ?? "") · \(time) s · \(said)")
        }
    }
}
