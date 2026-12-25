import Foundation
import MiniBoxCore

/// What was copied, seen by rule and at once, before any model reads it. A link is a page to open, not a text to summarize,
/// and a password is nothing to read at all. Nil when it is a text.
package struct CopiedThing: Equatable, Sendable {
    package enum Kind: Equatable, Sendable { case link, links, secret, email, phone, file }

    package var kind: Kind
    /// What it is, in the words of a person: "Pull request 482".
    package var title: String
    /// Where it is from, or what was done with it.
    package var line = ""
    /// The only thing to do with it. Empty when there is none.
    package var action = ""
    package var urls: [URL] = []
    /// The page is safe to open, so its content is read in place of the link.
    package var readsPage = false

    package static func of(_ raw: String) -> CopiedThing? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4_000 else { return nil }
        if let found = links(text) { return found }
        guard !text.contains("\n") else { return nil }
        if text.wholeMatch(of: /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/) != nil, let url = URL(string: "mailto:" + text) {
            return .init(kind: .email, title: text, line: L("Endereço de e-mail"), action: L("Escrever e-mail"), urls: [url])
        }
        if text.wholeMatch(of: /(?:\+\d[\d\s().-]{8,18}|\(\d{2,3}\)\s?[\d\s-]{7,12})/) != nil, (10...14).contains(text.filter(\.isNumber).count),
           let url = URL(string: "tel:" + text.filter { $0.isNumber || $0 == "+" }) {
            return .init(kind: .phone, title: text, line: L("Telefone"), action: L("Ligar", use: "call"), urls: [url])
        }
        if let file = file(text) { return file }
        if isSecret(text) {
            return .init(kind: .secret, title: L("Parece uma senha ou chave"), line: L("Nada foi guardado nem enviado para uma IA."))
        }
        return nil
    }

    /// Why the page is not here, and the one thing that solves it.
    mutating func explain(_ outcome: LinkedPage.Outcome) {
        switch outcome {
        case .page: break
        case .signIn: line += L(". O navegador está sem o seu login neste site. Entre uma vez e chame o Veto de novo."); action = L("Entrar no navegador")
        case .forbidden:
            line += L(". O macOS não deixou o Veto ler o navegador. Ligue o Veto em Automação.")
            action = L("Abrir os Ajustes")
            urls = [URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!]
        case .locked: line += L(". Para o Veto ler, ligue no menu do navegador: \(Self.menu).")
        case .nothing: line += L(". Não consegui ler a página daqui.")
        }
    }

    /// Where the browser keeps the permission, in the language that it is in.
    static let menu = Locale.preferredLanguages.first?.hasPrefix("pt") == true ? "Ver > Desenvolvedor > Permitir JavaScript de eventos da Apple" : "View > Developer > Allow JavaScript from Apple Events"

    // MARK: Files and secrets

    private static func file(_ text: String) -> CopiedThing? {
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).replacingOccurrences(of: "\\ ", with: " ")
        guard bare.hasPrefix("/") || bare.hasPrefix("~/") || bare.hasPrefix("file://") else { return nil }
        let url = bare.hasPrefix("file://") ? URL(string: bare) : URL(filePath: (bare as NSString).expandingTildeInPath)
        var isFolder: ObjCBool = false
        guard let url, url.path.count > 1, FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
        return .init(kind: .file, title: url.lastPathComponent, line: (isFolder.boolValue ? L("Pasta em ") : L("Arquivo em ")) + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath,
                     action: L("Mostrar no Finder"), urls: [url])
    }

    /// One word that nobody reads: a known kind of key, or letters of both cases mixed with digits.
    private static func isSecret(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return text.count <= 300 && text.split(separator: " ").count <= 3 && redactLikelySecrets(text) != text }
        if redactLikelySecrets(text) != text { return true }
        guard (12...200).contains(text.count), !text.contains("/"), !text.contains(".") else { return false }
        let hasDigit = text.contains(where: \.isNumber), hasUpper = text.contains(where: \.isUppercase), hasLower = text.contains(where: \.isLowercase)
        let turns = zip(text, text.dropFirst()).filter { $0.isNumber != $1.isNumber || $0.isUppercase != $1.isUppercase }.count
        return hasDigit && hasUpper && hasLower && Double(turns) / Double(text.count) > 0.3
    }

    // MARK: Links

    /// The text is a link, with at most a few words around it, or a list of links and nothing else.
    private static func links(_ text: String) -> CopiedThing? {
        guard let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let found = finder.matches(in: text, range: NSRange(text.startIndex..., in: text)).filter { ["http", "https"].contains($0.url?.scheme?.lowercased() ?? "") }
        guard !found.isEmpty else { return nil }
        var around = text
        for match in found.reversed() { if let range = Range(match.range, in: around) { around.removeSubrange(range) } }
        let words = around.split { !$0.isLetter && !$0.isNumber }
        guard words.count <= 8 * found.count, words.count <= 24 else { return nil }
        var urls: [URL] = []
        for url in found.compactMap(\.url) where !urls.contains(url) { urls.append(url) }
        guard let first = urls.first, urls.count == 1 || words.count <= 2 * urls.count else { return nil }
        if urls.count > 1 {
            var hosts: [String] = []
            for name in urls.map(site) where !hosts.contains(name) { hosts.append(name) }
            return .init(kind: .links, title: L("\(urls.count) links"), line: hosts.prefix(4).joined(separator: " · "), action: urls.count <= 6 ? L("Abrir os \(urls.count)") : "", urls: urls)
        }
        let (what, place) = describe(first)
        var link = CopiedThing(kind: .link, title: what, line: place, action: L("Abrir no navegador"), urls: [first])
        if holdsKey(first) { link.line = place + L(". Tem uma chave de acesso, então o Veto não abriu.") }
        else if MiniBoxBrowserPage.isMeeting(first) { link.action = L("Entrar na reunião") }
        else { link.readsPage = !CopiedPage.isDownload(first) }
        return link
    }

    static func site(_ url: URL) -> String { (url.host ?? "").replacing(/^www\./, with: "") }

    /// What the address itself says, by the rules of the best-known sites.
    static func describe(_ url: URL) -> (what: String, place: String) {
        let host = site(url), parts = url.pathComponents.filter { $0 != "/" }
        func part(_ index: Int) -> String { parts.indices.contains(index) ? parts[index] : "" }
        switch host {
        case "github.com" where parts.count >= 2:
            let place = L("\(part(0))/\(part(1)) no GitHub")
            switch part(2) {
            case "pull" where !part(3).isEmpty: return (L("Pull request \(part(3))"), place)
            case "issues" where !part(3).isEmpty: return (L("Issue \(part(3))"), place)
            case "commit": return (L("Commit \(part(3).prefix(7))"), place)
            case "actions": return (L("Execução de testes"), place)
            case "releases": return (L("Versões publicadas"), place)
            case "blob", "tree": return (parts.last ?? L("Arquivo"), place)
            default: return (L("Repositório \(part(1))"), L("\(part(0)) no GitHub"))
            }
        case "docs.google.com":
            return (["document": L("Documento"), "spreadsheets": L("Planilha"), "presentation": L("Apresentação"), "forms": L("Formulário")][part(0)] ?? L("Arquivo"), "Google Docs")
        case "drive.google.com": return (L("Arquivo"), "Google Drive")
        case "mail.google.com": return (L("E-mail"), "Gmail")
        case "calendar.google.com", "calendar.app.google": return (L("Convite de agenda"), L("Google Agenda"))
        case "meet.google.com": return (L("Reunião \(part(0))"), "Google Meet")
        case "youtube.com", "youtu.be", "m.youtube.com": return (L("Vídeo"), "YouTube")
        case "claude.ai", "chatgpt.com", "gemini.google.com": return (L("Conversa ou página"), host)
        case _ where host.hasSuffix("zoom.us"): return (L("Reunião"), "Zoom")
        case _ where host.hasSuffix("slack.com"): return (L("Mensagem"), "Slack")
        case _ where host.hasSuffix("figma.com"): return (L("Desenho"), "Figma")
        case _ where host.hasSuffix("notion.so") || host.hasSuffix("notion.site"): return (named(parts.last), "Notion")
        case _ where host.hasSuffix("atlassian.net"): return (part(0) == "browse" ? L("Tarefa \(part(1))") : L("Página"), part(0) == "wiki" ? "Confluence" : "Jira")
        case _ where host == "linear.app": return (L("Tarefa \(part(2))"), "Linear")
        default: return (named(parts.last), host)
        }
    }

    /// "como-trocar-o-filtro.html" → "Como trocar o filtro". A code is not a name.
    private static func named(_ slug: String?) -> String {
        let bare = (slug?.removingPercentEncoding ?? "").replacing(/\.\w{2,5}$/, with: "")
        var words = bare.split { "-_+ ".contains($0) }.map(String.init)
        words.removeAll { $0.count >= 12 && $0.contains(where: \.isNumber) }
        guard words.count >= 2, words.contains(where: { $0.count >= 4 && $0.allSatisfy(\.isLetter) }) else { return L("Página") }
        let title = words.prefix(12).joined(separator: " ")
        return title.prefix(1).uppercased() + title.dropFirst()
    }

    /// Opening it could use it up or act in the name of the reader: a sign-in, a password reset, an invitation.
    static func holdsKey(_ url: URL) -> Bool {
        if url.user != nil { return true }
        let keys = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if keys.contains(where: { $0.name.lowercased().contains(/token|secret|passw|signature|^sig$|^code$|^key$|api_?key|otp|auth|ticket|invite|session/) }) { return true }
        if (keys.compactMap(\.value) + url.pathComponents).contains(where: { $0.count >= 40 && !$0.contains("-") && $0.contains(where: \.isNumber) && $0.contains(where: \.isLetter) }) && !url.path.contains("/commit/") { return true }
        return url.path.lowercased().contains(/\/(?:reset|verify|confirm|unsubscribe|magic|invite|invitation|login|signin|sign-in|logout|oauth|sso|activate|descadastr|cancelar|confirmar)(?:\/|-|$)/)
    }

    /// Asking for it with no sign-in only gives a door.
    static func needsLogin(_ url: URL) -> Bool {
        let host = site(url)
        return ["docs.google.com", "drive.google.com", "mail.google.com", "calendar.google.com", "meet.google.com", "claude.ai", "chatgpt.com", "gemini.google.com", "linear.app"].contains(host)
            || ["slack.com", "notion.so", "figma.com", "atlassian.net", "zoom.us"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// An address of this Mac or of a private network never gets a request from here.
    static func isPublic(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased().split(separator: ".").joined(separator: "."), host.contains("."), !host.contains(":") else { return false }
        // A name that ends in a number is an address: "0x7f.1" is 127.0.0.1.
        return host.split(separator: ".").last?.first?.isNumber != true && ![".local", ".internal", ".lan", ".home", ".ts.net", ".localhost"].contains(where: host.hasSuffix)
    }
}

/// The words of a public page. It is asked for only after the person pressed the shortcut on a copied link, with no cookies
/// and nothing about who asks.
enum CopiedPage {
    struct Page: Equatable, Sendable { var title: String; var text: String }

    /// A file to keep, and not a page.
    static func isDownload(_ url: URL) -> Bool { ["zip", "dmg", "mp4", "mov", "mp3", "png", "jpg", "jpeg", "gif", "pkg", "exe"].contains(url.pathExtension.lowercased()) }

    static func read(_ url: URL, timeout: TimeInterval = 8) async -> Page? {
        guard CopiedThing.isPublic(url), !isDownload(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,text/plain;q=0.9", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: Redirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let final = http.url, final == url || leads(to: final) else { return nil }
        let kind = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard kind.isEmpty || kind.contains("text/") || kind.contains("html") else { return nil }
        let bytes = data.prefix(1_500_000)
        guard let raw = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) else { return nil }
        if kind.contains("text/plain") || kind.contains("markdown") { return raw.count >= 80 ? Page(title: url.lastPathComponent, text: String(raw.prefix(24_000))) : nil }
        let page = parse(raw)
        return page.text.count >= 200 ? page : nil
    }

    /// A public page can lead to a private address or to a sign-in page. Neither is what was copied.
    static func leads(to url: URL) -> Bool { CopiedThing.isPublic(url) && !CopiedThing.holdsKey(url) }

    /// Stops before the request, not after it.
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            request.url.map(CopiedPage.leads) == true ? request : nil
        }
    }

    static func parse(_ html: String) -> Page {
        func first(_ pattern: Regex<(Substring, Substring)>) -> String { html.firstMatch(of: pattern).map { plain(String($0.output.1)) } ?? "" }
        let named = first(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/.ignoresCase())
        let title = named.isEmpty ? first(/<title[^>]*>([\s\S]*?)<\/title>/.ignoresCase()) : named
        var body = html
        for tag in ["article", "main"] {
            guard let block = element(tag) else { continue }
            let blocks = html.matches(of: block).map { String(html[$0.range]) }
            // In a conversation or a list each part is an article, and one of them alone is not the page.
            guard let longest = blocks.max(by: { $0.count < $1.count }) else { continue }
            let whole = longest.count * 10 >= blocks.reduce(0) { $0 + $1.count } * 7 ? longest : blocks.joined(separator: "\n")
            if plain(whole).count >= 400 { body = whole; break }
        }
        for tag in ["head", "script", "style", "noscript", "svg", "nav", "footer", "header", "aside", "form", "button", "template"] {
            if let block = element(tag) { body = body.replacing(block, with: " ") }
        }
        body = body.replacing(/<!--[\s\S]*?-->/, with: " ").replacing(/\s+/, with: " ")
            .replacing(/<h[1-3][^>]*>/.ignoresCase(), with: "\n\n## ").replacing(/<li[^>]*>/.ignoresCase(), with: "\n- ")
            .replacing(/<\/t[dh]>\s*<t[dh][^>]*>/.ignoresCase(), with: " | ")
            .replacing(/<br\s*\/?>|<\/(?:p|div|li|h[1-6]|tr|section|table|ul|ol|blockquote|pre)>/.ignoresCase(), with: "\n")
        let lines = body.split(separator: "\n").map { plain(String($0)) }.filter { line in
            // A menu is a run of one or two words. A sentence, a heading or an amount is the page.
            line.count >= 25 || line.count >= 4 && ".!?:;".contains(line.last ?? " ") || line.hasPrefix("## ") && line.count > 5 || line.contains(where: \.isNumber) && line.count >= 4
        }
        return Page(title: title, text: String(lines.joined(separator: "\n").prefix(24_000)))
    }

    private static func element(_ tag: String) -> Regex<AnyRegexOutput>? { try? Regex("<\(tag)[\\s>][\\s\\S]*?</\(tag)>").ignoresCase() }

    private static func plain(_ html: String) -> String {
        var text = html.replacing(/<[^>]+>/, with: " ")
        for (code, sign) in ["&nbsp;": " ", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&ldquo;": "“", "&rdquo;": "”"] {
            text = text.replacingOccurrences(of: code, with: sign)
        }
        text = text.replacing(/&#(x?)([0-9a-fA-F]{1,6});/) { match in
            UInt32(match.output.2, radix: match.output.1.isEmpty ? 10 : 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }.replacingOccurrences(of: "&amp;", with: "&")
        return text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }
}
