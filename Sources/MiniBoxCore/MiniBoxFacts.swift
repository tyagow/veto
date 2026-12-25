import Foundation

/// A fact that an agent found, with the file and the exact words that prove it.
public struct MiniBoxFact: Equatable, Identifiable, Sendable {
    public var text: String
    /// A path inside the project, or "conversa", "janela" or "git".
    public var source: String
    public var line: Int?
    public var quote: String
    public var file: URL?

    public var id: String { source + "\n" + text }
    public var place: String { line.map { "\(source):\($0)" } ?? source }
}

/// The answer of the agent, and the proof of every fact in it.
package enum MiniBoxFacts {
    package static func parse(_ raw: String) -> (facts: [(text: String, file: String, quote: String)], missing: [String]) {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let all = (try? JSONSerialization.jsonObject(with: Data(raw[start...end].utf8))) as? [String: Any] else { return ([], []) }
        let facts = (all["fatos"] as? [[String: Any]] ?? []).compactMap { fact -> (text: String, file: String, quote: String)? in
            guard let text = fact["fato"] as? String, let file = fact["arquivo"] as? String, !text.isEmpty, !file.isEmpty else { return nil }
            return (text, file, fact["trecho"] as? String ?? "")
        }
        return (facts, (all["faltou"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty })
    }

    /// Letters and numbers only. The agent may change spaces, quotes and Markdown, never the words.
    package static func plain(_ text: String) -> String {
        var out = "", isSpace = true
        for letter in text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() {
            if letter.isLetter || letter.isNumber { out.append(letter); isSpace = false } else if !isSpace { out.append(" "); isSpace = true }
        }
        return isSpace ? String(out.dropLast()) : out
    }

    // Keep the unit and the period together: "2,3% por dia" is not "2,3% por ano".
    private static let quantity = #"(?i:(\d+(?:[.,]\d+)*|\boitav[oa]\b)[ºª°]?(?:\h*(%|minutos?\b|horas?\b|dias?\b))?(?:\h+por\h+(m[eê]s|ano|dia)\b)?)"#
    private static let numbers = try? NSRegularExpression(pattern: quantity)

    private struct Amount {
        let token, key, unit: String

        init?(_ match: NSTextCheckingResult, in text: String) {
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            token = String(text[range])
            key = MiniBoxNumberKey.key(token.lowercased().hasPrefix("oitav") ? "8" : text[range])
            var measure = Range(match.range(at: 2), in: text).map { text[$0].lowercased() } ?? ""
            if measure.hasSuffix("s") { measure.removeLast() }
            let period = Range(match.range(at: 3), in: text).map { " por " + plain(String(text[$0])) } ?? ""
            unit = measure + period
        }

        static func units(in text: String) -> [String: Set<String>] {
            guard let numbers else { return [:] }
            var result: [String: Set<String>] = [:]
            for match in numbers.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let amount = Amount(match, in: text) {
                    result[amount.key, default: []].insert(amount.unit)
                }
            }
            return result
        }

        func matches(_ units: Set<String>?) -> Bool {
            guard let units else { return false }
            return units == [""] || units.contains(unit)
        }
    }

    /// Nil when the source does not have the words of the quote, or when the fact has a number that is not in the source.
    package static func prove(_ fact: (text: String, file: String, quote: String), texts: [String: String], folder: URL?, allows: (URL) -> Bool) -> MiniBoxFact? {
        var name = fact.file.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'"))
        if let range = name.range(of: #"(:|#L)\d+.*$"#, options: .regularExpression) { name = String(name[..<range.lowerBound]) }
        var file: URL?
        let content: String
        if let key = texts.keys.first(where: { name == $0 || name.hasSuffix("/" + $0) || name == $0 + ".md" || name.hasSuffix("/" + $0 + ".md") }), let text = texts[key] {
            (name, content) = (key, text)
        } else {
            guard let folder else { return nil }
            let found = name.hasPrefix("/") ? URL(filePath: name) : folder.appending(path: name)
            guard allows(found), let size = try? found.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4_000_000,
                  let text = try? String(contentsOf: found, encoding: .utf8) else { return nil }
            (file, content) = (found.standardizedFileURL, text)
            let root = folder.resolvingSymlinksInPath().path + "/", path = found.resolvingSymlinksInPath().path
            name = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : found.lastPathComponent
        }
        let quote = plain(fact.quote), all = plain(content)
        guard let numbers, quote.count >= 8, all.contains(quote) else { return nil }
        let claims = numbers.matches(in: fact.text, range: NSRange(fact.text.startIndex..., in: fact.text))
        if !claims.isEmpty {
            let cited = Amount.units(in: fact.quote), available = Amount.units(in: content)
            for claim in claims {
                guard let amount = Amount(claim, in: fact.text) else { return nil }
                // A period elsewhere in the document cannot override the cited passage.
                guard amount.matches(available[amount.key]) else { return nil }
                if let units = cited[amount.key], !amount.matches(units) { return nil }
            }
        }
        return MiniBoxFact(text: fact.text, source: name, line: file == nil ? nil : line(of: fact.quote, in: content), quote: fact.quote, file: file)
    }

    package static func line(of quote: String, in content: String) -> Int? {
        let start = plain(quote).prefix(40)
        for (index, line) in content.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where plain(String(line)).contains(start) { return index + 1 }
        return nil
    }

    /// Numbers, file names and names of code in `text` that none of the sources has.
    package static func unproven(in text: String, sources: String) -> [String] {
        // The number of a list item says nothing.
        let body = text.replacingOccurrences(of: #"(?m)^[\s#*_>-]*\d+[.)][*_]*\s"#, with: "", options: .regularExpression)
        let units = Amount.units(in: sources), bare = plain(sources).filter { $0 != " " }
        var found: [String] = []
        let pattern = #"`[^`\n]{2,80}`|\#(quantity)|\b[A-Za-z_]+[a-z0-9][A-Z][A-Za-z0-9_]*\b|\b[\w/-]+\.(?:swift|md|ts|tsx|js|py|json|sh|yml|yaml|toml|html|css|sql)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for match in regex.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            if let amount = Amount(match, in: body) {
                if !amount.matches(units[amount.key]), !found.contains(amount.token) { found.append(amount.token) }
                continue
            }
            guard let range = Range(match.range, in: body) else { continue }
            let item = String(body[range]).trimmingCharacters(in: CharacterSet(charactersIn: "`")), piece = plain(item)
            let isKnown = piece.isEmpty || bare.contains(piece.filter { $0 != " " })
            if !isKnown, !found.contains(item) { found.append(item) }
        }
        return found
    }
}

