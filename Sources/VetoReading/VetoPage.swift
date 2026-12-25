import Foundation

/// The words of a public page, for when the Mac is not there to open it.
public enum VetoPage {
    public static func text(html: String) -> String {
        var text = html
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "form", "aside", "template"] {
            text = text.replacingOccurrences(of: "<\(tag)\\b[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // The article alone, when the page says where it is.
        if let found = text.range(of: "<(article|main)\\b[\\s\\S]*</\\1>", options: [.regularExpression, .caseInsensitive]), text[found].count > 1_500 { text = String(text[found]) }
        text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<(br|/p|/div|/li|/h[1-6]|/tr)\\b[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (code, letter) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&rsquo;": "’", "&mdash;": ",", "&amp;": "&"] {
            text = text.replacingOccurrences(of: code, with: letter)
        }
        return text.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Nil when the page has too few words to be the text: a sign-in, an error or a page that a program draws.
    public static func read(_ url: URL, session: URLSession = .shared) async -> String? {
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000 else { return nil }
        let words = text(html: String(decoding: data, as: UTF8.self))
        return words.count >= 400 ? words : nil
    }
}
