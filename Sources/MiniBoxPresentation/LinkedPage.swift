import Foundation
import MiniBoxCore

/// What a copied link opens, by the shortest way that works: GitHub answers by its own program, Slack by the key of the Settings, a public page is asked for with
/// nothing about who asks, and a page that wants a sign-in is read in the browser where the person already is.
enum LinkedPage {
    enum Outcome: Equatable, Sendable {
        case page(CopiedPage.Page)
        /// The browser is not signed in there.
        case signIn
        /// macOS does not let the Veto use the browser.
        case forbidden
        /// The browser does not let other apps read its pages.
        case locked
        case nothing
    }

    /// `onAsk`: macOS is about to ask whether the Veto may use the browser. `usesBrowser` is false when nobody is at the Mac to see a tab come and go.
    static func read(_ url: URL, usesBrowser: Bool = true, slackKey: @MainActor @Sendable () -> String? = { MiniBoxSlackTokenStore.shared.currentToken() }, onAsk: @MainActor @Sendable () -> Void = {}) async -> Outcome {
        guard !CopiedThing.holdsKey(url), !MiniBoxBrowserPage.isMeeting(url), !CopiedPage.isDownload(url) else { return .nothing }
        if CopiedThing.site(url) == "github.com", let page = await GitHubPage.read(url) { return .page(page) }
        if let page = await slack(url, key: slackKey) { return .page(page) }
        guard !Task.isCancelled else { return .nothing }
        let address = readable(url)
        if !CopiedThing.needsLogin(url) || address.host == "docs.google.com" && address != url, let page = await CopiedPage.read(address, timeout: 6) { return .page(page) }
        guard usesBrowser, !Task.isCancelled else { return .nothing }
        if await MiniBoxBrowserPage.willAsk(for: address) { await onAsk() }
        switch await MiniBoxBrowserPage.read(address, isDoor: isDoor, words: {
            let letters = CopiedPage.parse($0.html).text.count
            return asksToSignIn($0, letters: letters) ? MiniBoxBrowserPage.door : letters
        }) {
        case .forbidden: return .forbidden
        case .locked: return .locked
        case .unavailable: return .nothing
        case .page(let found): return outcome(found)
        }
    }

    /// A message with its conversation, by the key that the person put in the Settings. Nothing is marked as read there.
    private static func slack(_ url: URL, key: @MainActor @Sendable () -> String?) async -> CopiedPage.Page? {
        guard let link = MiniBoxSlackLink.parse(url.absoluteString), let key = await key(),
              let thread = try? await MiniBoxSlackClient.fetchThread(for: link, token: key) else { return nil }
        return .init(title: "", text: String(MiniBoxSlackClient.stripPrivateFileURLs(from: thread.formattedForChat).prefix(24_000)))
    }

    static func outcome(_ found: MiniBoxBrowserPage.Page) -> Outcome {
        let page = CopiedPage.parse(found.html)
        if asksToSignIn(found, letters: page.text.count) { return .signIn }
        // An error or a loading screen has a few words. A document can be that short.
        return page.text.count >= (found.url.host == "docs.google.com" ? 20 : 120) ? .page(page) : .nothing
    }

    /// The address of the same document as a plain page. The editors of Google draw the text, so there is none to read in them.
    static func readable(_ url: URL) -> URL {
        // The address of a message goes to the app of Slack. This one stays in the browser.
        if url.host?.hasSuffix(".slack.com") == true, url.path.hasPrefix("/archives/"), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.path = "/messages/" + url.path.dropFirst("/archives/".count)
            return parts.url ?? url
        }
        guard CopiedThing.site(url) == "docs.google.com", let found = url.path.firstMatch(of: /^(?:\/a\/[^\/]+)?\/(document|spreadsheets|presentation)(?:\/u\/\d+)?\/d\/([\w-]{20,})/) else { return url }
        let view = ["document": "mobilebasic", "spreadsheets": "htmlview", "presentation": "htmlpresent"][String(found.output.1)] ?? ""
        var parts = URLComponents(string: "https://docs.google.com/\(found.output.1)/d/\(found.output.2)/\(view)")
        // The page of a spreadsheet, and the account when there is more than one.
        let gid = url.absoluteString.firstMatch(of: /[#?&]gid=(\d+)/).map { URLQueryItem(name: "gid", value: String($0.output.1)) }
        let user = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "authuser" }
            ?? url.path.firstMatch(of: /\/u\/(\d+)\//).map { URLQueryItem(name: "authuser", value: String($0.output.1)) }
        let items = [gid, user].compactMap { $0 }
        if !items.isEmpty { parts?.queryItems = items }
        return parts?.url ?? url
    }

    /// A page that is only a door: an address of sign-in, or few words and a password to write.
    static func asksToSignIn(_ page: MiniBoxBrowserPage.Page, letters: Int) -> Bool {
        isDoor(page.url) || letters < 1_200 && page.html.contains(/<input[^>]+type=["']?password/.ignoresCase())
    }

    static func isDoor(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return ["accounts.google.com", "login.microsoftonline.com", "id.atlassian.com"].contains(host) || host.hasSuffix(".okta.com") || host.hasSuffix(".auth0.com")
            || url.path.lowercased().contains(/\/(?:login|signin|sign-in|sign_in|sso|oauth2?|authorize)(?:\/|$)/)
            || host.hasSuffix(".slack.com") && host != "app.slack.com" && !url.path.hasPrefix("/messages/") && !url.path.hasPrefix("/archives/")
    }
}

/// GitHub by the program that the person already signed in with. It gives the facts of a pull request in one second, with no
/// tab, also of a private repository. The key stays with it.
enum GitHubPage {
    static func read(_ url: URL, gh: String? = MiniBoxCLI.resolve("gh")) async -> CopiedPage.Page? {
        guard let gh, let ask = Ask(url) else { return nil }
        let command = CLIProcess(gh)
        func run(_ arguments: [String], _ environment: [String: String]? = nil) async -> String? {
            guard let result = try? await command.run(arguments, timeout: 8, environment: environment), result.code == 0, !result.text.isEmpty else { return nil }
            return result.text
        }
        if let text = await run(ask.arguments) { return ask.page(text) }
        // The repository may belong to another account of the same person. The active one stays as it is.
        guard !Task.isCancelled, let accounts = await run(["auth", "status", "--json", "hosts"]) else { return nil }
        for user in otherAccounts(accounts) {
            guard !Task.isCancelled, let key = await run(["auth", "token", "--hostname", "github.com", "--user", user]) else { continue }
            var environment = ProcessInfo.processInfo.environment
            environment["GH_TOKEN"] = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if let text = await run(ask.arguments, environment) { return ask.page(text) }
        }
        return nil
    }

    static func otherAccounts(_ json: String) -> [String] {
        struct Status: Decodable { struct Account: Decodable { var login: String; var active: Bool; var state: String? }; var hosts: [String: [Account]] }
        let status = try? JSONDecoder().decode(Status.self, from: Data(json.utf8))
        return (status?.hosts["github.com"] ?? []).filter { !$0.active && ($0.state ?? "success") == "success" }.map(\.login)
    }

    /// What to ask for each kind of address. Only reads.
    struct Ask: Equatable {
        enum Kind { case pull, issue, commit, run, file, repository }
        var kind: Kind
        var title: String
        var arguments: [String]

        init?(_ url: URL) {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2, parts[0...1].allSatisfy({ $0.wholeMatch(of: /[\w.-]+/) != nil && !$0.hasPrefix("-") }), !["settings", "orgs", "notifications", "marketplace", "topics", "search", "apps", "features", "login"].contains(parts[0]) else { return nil }
            let repository = parts[0] + "/" + parts[1]
            guard parts.count > 2 else {
                self.init(kind: .repository, title: repository, arguments: ["api", "repos/\(repository)/readme", "-H", "Accept: application/vnd.github.raw+json"])
                return
            }
            guard parts.count > 3 else { return nil }
            let number = parts[3]
            switch parts[2] {
            case "pull" where number.allSatisfy(\.isNumber):
                self.init(kind: .pull, title: L("Pull request \(number) de \(repository)"), arguments: ["pr", "view", number, "-R", "github.com/" + repository, "--json", "title,state,isDraft,author,body,additions,deletions,changedFiles,files,reviewDecision,mergeable,statusCheckRollup,comments,reviews"])
            case "issues" where number.allSatisfy(\.isNumber):
                self.init(kind: .issue, title: L("Issue \(number) de \(repository)"), arguments: ["issue", "view", number, "-R", "github.com/" + repository, "--json", "title,state,author,body,assignees,comments"])
            case "commit" where number.wholeMatch(of: /[0-9a-fA-F]{7,40}/) != nil:
                self.init(kind: .commit, title: L("Commit \(number.prefix(7)) de \(repository)"), arguments: ["api", "repos/\(repository)/commits/\(number)"])
            case "actions" where number == "runs" && parts.count > 4 && parts[4].allSatisfy(\.isNumber):
                self.init(kind: .run, title: L("Execução de testes de \(repository)"), arguments: ["run", "view", parts[4], "-R", "github.com/" + repository, "--json", "name,displayTitle,status,conclusion,headBranch,jobs"])
            case "blob" where parts.count > 4 && !unreadable.contains((parts.last! as NSString).pathExtension.lowercased()):
                let path = parts[4...].map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? $0 }.joined(separator: "/")
                self.init(kind: .file, title: parts.last!, arguments: ["api", "repos/\(repository)/contents/\(path)?ref=\(number)", "-H", "Accept: application/vnd.github.raw+json"])
            default: return nil
            }
        }

        private init(kind: Kind, title: String, arguments: [String]) { self.kind = kind; self.title = title; self.arguments = arguments }

        func page(_ text: String) -> CopiedPage.Page? {
            if kind == .file || kind == .repository { return .init(title: title, text: String(text.prefix(24_000))) }
            let decoder = JSONDecoder()
            guard let facts = try? decoder.decode(Facts.self, from: Data(text.utf8)) else { return nil }
            return .init(title: (facts.title ?? facts.displayTitle).map { "\(title): \($0)" } ?? title, text: String(facts.lines(kind).joined(separator: "\n").prefix(24_000)))
        }
    }

    private static let unreadable: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "ico", "pdf", "zip", "mp4", "mov", "woff", "woff2"]

    /// The fields that a person asks about, of any of the answers.
    private struct Facts: Decodable {
        struct Person: Decodable { var login: String? }
        struct Note: Decodable { var author: Person?; var body: String?; var state: String? }
        struct File: Decodable { var path: String?; var filename: String?; var additions: Int?; var deletions: Int? }
        struct Check: Decodable { var name: String?; var context: String?; var conclusion: String?; var state: String?; var status: String? }
        struct Job: Decodable { struct Step: Decodable { var name: String?; var conclusion: String? }; var name: String?; var conclusion: String?; var status: String?; var steps: [Step]? }
        struct Commit: Decodable { struct Author: Decodable { var name: String? }; var message: String?; var author: Author? }
        var title: String?, displayTitle: String?, name: String?, state: String?, status: String?, conclusion: String?, headBranch: String?
        var isDraft: Bool?, author: Person?, body: String?, additions: Int?, deletions: Int?, changedFiles: Int?
        var reviewDecision: String?, mergeable: String?
        var statusCheckRollup: [Check]?, comments: [Note]?, reviews: [Note]?, files: [File]?, assignees: [Person]?, jobs: [Job]?, commit: Commit?

        private static let words = ["OPEN": L("aberto"), "CLOSED": L("fechado sem juntar"), "MERGED": L("já juntado"), "APPROVED": L("aprovado"), "CHANGES_REQUESTED": L("pediram mudanças"), "REVIEW_REQUIRED": L("falta uma revisão"),
                                    "COMMENTED": L("comentou"), "DISMISSED": L("revisão retirada"), "PENDING": L("em andamento"), "FAILURE": L("falhou"), "SUCCESS": L("passou"), "CANCELLED": L("cancelado"), "SKIPPED": L("pulado"), "TIMED_OUT": L("passou do tempo"),
                                    "ERROR": L("falhou"), "IN_PROGRESS": L("em andamento"), "QUEUED": L("na fila"), "COMPLETED": L("terminou"), "NEUTRAL": L("passou"), "ACTION_REQUIRED": L("espera uma ação")]
        private func said(_ code: String?) -> String { code.map { Self.words[$0.uppercased()] ?? $0.lowercased() } ?? "" }

        func lines(_ kind: Ask.Kind) -> [String] {
            var out: [String] = []
            func add(_ name: String, _ value: String?) { if let value, !value.isEmpty { out.append("\(name): \(value)") } }
            add(L("Situação"), isDraft == true ? L("rascunho") : kind == .issue && state?.uppercased() == "CLOSED" ? L("fechada") : kind == .issue ? L("aberta", use: "issue") : said((conclusion?.isEmpty == false ? conclusion : nil) ?? state ?? status))
            add(L("Autor"), author?.login ?? commit?.author?.name)
            add(L("Responsáveis"), assignees?.compactMap(\.login).joined(separator: ", "))
            add(L("Revisão"), said(reviewDecision))
            if mergeable?.uppercased() == "CONFLICTING" { out.append(L("Tem conflito com a versão principal.")) }
            if let checks = statusCheckRollup, !checks.isEmpty {
                let results = checks.map { ($0.name ?? $0.context ?? L("Teste"), said($0.conclusion?.isEmpty == false ? $0.conclusion : $0.state ?? $0.status)) }
                let bad = results.filter { [L("falhou"), L("cancelado"), L("passou do tempo"), L("espera uma ação")].contains($0.1) }, waiting = results.filter { [L("em andamento"), L("na fila")].contains($0.1) }
                add(L("Testes"), L("\(results.count - bad.count - waiting.count) de \(results.count) passaram ou foram pulados") + (waiting.isEmpty ? "" : L(", \(waiting.count) em andamento")))
                for check in bad.prefix(12) { out.append("- \(check.0): \(check.1)") }
            }
            if let changedFiles { add(L("Tamanho"), L("\(changedFiles) \(changedFiles == 1 ? L("arquivo") : L("arquivos")), \(additions ?? 0) \(additions == 1 ? L("linha") : L("linhas")) a mais e \(deletions ?? 0) a menos")) }
            add(L("Ramo"), headBranch)
            if let text = body ?? commit?.message, !text.isEmpty { out += ["", L("## Descrição"), text.replacing(/<!--[\s\S]*?-->/, with: "")] }
            if let jobs, !jobs.isEmpty {
                out += ["", L("## Partes")]
                for job in jobs {
                    let broken = job.steps?.filter { $0.conclusion == "failure" }.compactMap(\.name).joined(separator: ", ") ?? ""
                    out.append("- \(job.name ?? L("Parte")): \(said(job.conclusion?.isEmpty == false ? job.conclusion : job.status))" + (broken.isEmpty ? "" : L(" em \(broken)")))
                }
            }
            for (name, notes) in [(L("Revisões"), reviews ?? []), (L("Comentários"), comments ?? [])] {
                let kept = notes.filter { $0.body?.isEmpty == false || ["APPROVED", "CHANGES_REQUESTED"].contains($0.state ?? "") }
                guard !kept.isEmpty else { continue }
                out += ["", "## " + name]
                // The last ones say where it stands.
                for note in kept.suffix(12) { out.append("\(note.author?.login ?? L("Alguém"))\(note.state.map { " (\(said($0)))" } ?? ""): \(note.body.map { String($0.prefix(1_500)) } ?? "")") }
            }
            if let files, !files.isEmpty {
                out += ["", L("## Arquivos")]
                for file in files.prefix(40) { out.append("- \(file.path ?? file.filename ?? ""): +\(file.additions ?? 0) -\(file.deletions ?? 0)") }
            }
            return out
        }
    }
}
