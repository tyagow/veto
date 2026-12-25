import Foundation

// The words of a screen, a card or a meeting may have a key or a password. It goes out before any model reads them.

private let credentialPattern = try? NSRegularExpression(pattern:
    #"(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)|\b(?:Bearer|Basic)(?:\s|\\[nrt])+(?=[^\s"',;\\]*[\d=])[A-Za-z0-9._~+/=-]{8,}|\b(?:https?|wss?|ftp|postgres(?:ql)?|mysql|redis|mongodb(?:\+srv)?|amqp)://[^\s:/@]+:[^\s/@]+@|\b(?:sk-|ghp_|gho_|ghu_|ghs_|github_pat_|glpat-|xox[baprs]-|AKIA|ASIA|AIza|mbtp?_)[A-Za-z0-9_+./=-]+|(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|secret|password|passwd|pwd|senha|token|authorization)(?:\\?["'])?(?:\s|\\[nrt])*[:=](?:\s|\\[nrt])*(?:(?:Bearer|Basic|Token|ApiKey)(?:\s|\\[nrt])+)?(?:\\"(?:\\.|[^"\\])*(?:\\"|\z)|"(?:\\.|[^"\\])*(?:"|\z)|'(?:\\.|[^'\\])*(?:'|\z)|[^\s,;&{}\[\]"\\]+)|\bsenha\s+(?:é|eh)\s+[^\s\d]*\d[^\s]*"#
    // Said in a sentence: the word, then a verb or a sign, then a value with a number in it. "A senha deve ter 8 letras" is not one.
    + #"|\b(?:senha|password|passcode|passphrase)(?:[ \t]+(?:d[aeo]|n[ao]|for|of|to|agora|now)\b(?:[ \t]+[\p{L}-]+){0,4}?)?(?:[ \t]*:[ \t]*|[ \t]+(?:é|eh|is)[ \t]+)"#
    + #"["'“‘`]?(?!\d+(?:%|-\p{L}|[/.:,-]\d))(?=\S{4})[^\s\d]*\d\S*"#
    + #"|\bpin(?:[ \t]+d[aeo][ \t]+\p{L}+)?(?:[ \t]*:|[ \t]+(?:é|eh|is))?[ \t]+\d{4,8}\b|\bcv[vc](?:[ \t]*:|[ \t]+(?:é|eh|is))?[ \t]+\d{3,4}\b"#)

private let sensitiveContainerKeyPattern = try? NSRegularExpression(pattern:
    #"(?is)(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|credentials?|secret|password|passwd|pwd|token|authorization)(?:\\?["'])?(?:\s|\\[nrt])*[:=](?:\s|\\[nrt])*(?=[{\[])"#)

private let sensitiveKeyNamePattern = try? NSRegularExpression(pattern:
    #"(?i)(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|credentials?|secret|password|passwd|pwd|token|authorization)(?:\b|_)"#)

public func isSensitiveKeyLabel(_ label: String) -> Bool {
    guard let sensitiveKeyNamePattern else { return true }
    return sensitiveKeyNamePattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
}

/// Redacts entire JSON object/array values assigned to sensitive keys (e.g. `"secret": {"value": "..."}`,
/// including escaped embedded JSON like `"{\"secret\":{\"value\":\"abc}def\"}}"`)
/// so nested credentials can never survive scalar regex redaction.
private func redactSensitiveJSONContainers(_ value: String) -> String {
    guard let sensitiveContainerKeyPattern else { return "[REDACTED]" }
    var current = value
    var searchLocation = 0
    while searchLocation < (current as NSString).length {
        let ns = current as NSString
        let range = NSRange(location: searchLocation, length: ns.length - searchLocation)
        guard let match = sensitiveContainerKeyPattern.firstMatch(in: current, range: range),
              let startIdx = Range(match.range, in: current)?.lowerBound,
              let openIdx = Range(match.range, in: current)?.upperBound,
              openIdx < current.endIndex else {
            break
        }
        let isEscapedJSON = current[startIdx..<openIdx].contains("\\\"")
        let openChar = current[openIdx]
        let closeChar: Character = (openChar == "{") ? "}" : "]"
        var depth = 0
        var inDoubleQuote = false
        var inSingleQuote = false
        var idx = openIdx
        var endIdx = current.endIndex
        while idx < current.endIndex {
            let ch = current[idx]
            if ch == "\\" {
                // Count consecutive backslashes so escaped JSON delimiters (`\"` vs `\\\"`) are parsed accurately.
                var runEnd = idx
                var bsCount = 0
                while runEnd < current.endIndex && current[runEnd] == "\\" {
                    bsCount += 1
                    runEnd = current.index(after: runEnd)
                }
                if runEnd < current.endIndex {
                    let nextCh = current[runEnd]
                    if isEscapedJSON && nextCh == "\"" && !inSingleQuote {
                        // In JSON embedded as an escaped string, every literal backslash doubles twice (`\\\\`),
                        // so a real string delimiter has `4k + 1` backslashes (`\"`, `\\\\\"`, ...) whereas
                        // an escaped inner quote has `4k + 3` (`\\\"`, `\\\\\\\"`, ...).
                        if bsCount % 4 == 1 {
                            inDoubleQuote.toggle()
                        }
                        idx = current.index(after: runEnd)
                        continue
                    }
                    if bsCount % 2 == 1 {
                        // Odd backslash run escapes the following character (e.g. `\"`, `\'`, `\n`).
                        idx = current.index(after: runEnd)
                        continue
                    }
                }
                idx = runEnd
                continue
            }
            if inDoubleQuote {
                if !isEscapedJSON && ch == "\"" { inDoubleQuote = false }
            } else if inSingleQuote {
                if ch == "'" { inSingleQuote = false }
            } else if !isEscapedJSON && ch == "\"" {
                inDoubleQuote = true
            } else if ch == "'" {
                inSingleQuote = true
            } else if ch == openChar {
                depth += 1
            } else if ch == closeChar {
                depth -= 1
                if depth == 0 {
                    endIdx = current.index(after: idx)
                    break
                }
            }
            idx = current.index(after: idx)
        }
        current.replaceSubrange(startIdx..<endIdx, with: "[REDACTED]")
        let prefixNS = String(current[..<startIdx]) as NSString
        searchLocation = prefixNS.length + ("[REDACTED]" as NSString).length
    }
    return current
}

public func redactLikelySecrets(_ value: String) -> String {
    guard let credentialPattern else { return "[REDACTED]" }
    let containerRedacted = redactSensitiveJSONContainers(value)
    return credentialPattern.stringByReplacingMatches(in: containerRedacted, range: NSRange(containerRedacted.startIndex..., in: containerRedacted),
                                                        withTemplate: "[REDACTED]")
}
