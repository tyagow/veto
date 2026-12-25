import Foundation
import Testing

/// MiniBox and the Veto are two apps, and each says its own name in the text a person reads (Text, labels, buttons, help,
/// menu titles, subtitles, toasts, alerts). It says the name of the other only to send the person there, and those lines are
/// listed here. Type names, bundle ids, UserDefaults keys, file paths, HTTP headers, MCP server names and agent protocol text
/// keep the internal name and are not scanned. The iPhone app is still called Veto.
@Suite("Names: each app says its own")
struct VetoVisibleNameGuardTests {
    /// Lines that open a string a person reads.
    static let visibleContext = try! NSRegularExpression(pattern: #"""
    (\b(Text|Label|Button|Toggle|TextField|SecureField|Section|Picker|MenuEntry|ActionMenuItem|NSMenuItem|Failure)\(\s*(title:\s*)?(L\()?"|\.(help|accessibilityLabel|accessibilityHint|navigationTitle)\(\s*(L\()?"|ToastHUD\.shared\.show\(|\b(messageText|informativeText|toolTip|placeholderString|description\.name)\s*=|\b(title|subtitle|placeholder|prompt|message|detail|caption|hint|headline)\s*:\s*(L\()?"|addButton\(withTitle:|InstallationError\.failures\(|modelCatalogState\s*=)
    """#)
    /// The name as a word in the literal text (identifiers like MiniBoxTheme inside \( ) are removed first).
    static let miniBox = try! NSRegularExpression(pattern: #"MiniBox(?![A-Za-z])"#)
    static let veto = try! NSRegularExpression(pattern: #"\bVeto(?![A-Za-z])"#)
    /// The modules that only the app Veto shows.
    static let ofTheVeto: Set<String> = ["ApresentacaoApp", "MiniBoxBrainstorm", "MiniBoxPrompt", "MiniBoxPresentation", "PrismTool", "MiniBoxRefine"]
    static let interpolation = try! NSRegularExpression(pattern: #"\\\((?:[^()]|\([^()]*\))*\)"#)
    static let literal = try! NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)

    /// Words that send the person to the other app, or name the iPhone app.
    static let toTheOther = ["app Veto", "Abra o Veto", "no Veto", "ao Veto", "do Veto", "no MiniBox", "o MiniBox", "do MiniBox"]
    static let triple = String(repeating: "\"", count: 3)

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func says(_ word: NSRegularExpression, _ literalText: String) -> Bool {
        let range = NSRange(literalText.startIndex..., in: literalText)
        let plain = interpolation.stringByReplacingMatches(in: literalText, range: range, withTemplate: "")
        return matches(word, plain)
    }

    /// Visible lines of one source that say the name. A multi-line literal counts when its opening line is visible.
    static func offenders(in source: String, saying word: NSRegularExpression = miniBox) -> [String] {
        var found: [String] = []
        var openBlock: Bool?
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let visible = openBlock {
                if visible, says(word, line) { found.append(line) }
                if line.contains(Self.triple) { openBlock = nil }
                continue
            }
            if line.hasPrefix("//") { continue }
            if line.hasSuffix(Self.triple), line.components(separatedBy: Self.triple).count == 2 {
                openBlock = matches(visibleContext, line)
                continue
            }
            guard matches(visibleContext, line) else { continue }
            let ns = line as NSString
            let hit = literal.matches(in: line, range: NSRange(location: 0, length: ns.length))
                .contains { says(word, ns.substring(with: $0.range(at: 1))) }
            if hit { found.append(line) }
        }
        return found
    }

    @Test("A module of one app says the name of the other only to send the person there")
    func ownName() throws {
        let sources = Self.root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0, offenders: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            scanned += 1
            let relative = url.path.replacingOccurrences(of: sources.path + "/", with: "")
            // The updater is in the core, and it updates only the Veto.
            let isOfTheVeto = url.lastPathComponent == "MiniBoxUpdater.swift" || Self.ofTheVeto.contains(String(relative.prefix { $0 != "/" }))
            let other = isOfTheVeto ? Self.miniBox : Self.veto
            for line in Self.offenders(in: try String(contentsOf: url, encoding: .utf8), saying: other) where !Self.toTheOther.contains(where: line.contains) {
                offenders.append("\(relative): \(line)")
            }
        }
        #expect(scanned > 100, "scanned only \(scanned) Swift files; the Sources path is wrong")
        #expect(offenders.isEmpty, "Text with the name of the other app:\n\(offenders.joined(separator: "\n"))")
    }

    /// What is in the core shows in both apps, so it asks for the name (MiniBoxHost) instead of writing one.
    @Test("The shared core writes no name, except in what only MiniBox shows")
    func coreName() throws {
        let core = Self.root.appendingPathComponent("Sources/MiniBoxCore")
        let files = try #require(FileManager.default.enumerator(at: core, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" && url.lastPathComponent != "MiniBoxUpdater.swift" {
            offenders += Self.offenders(in: try String(contentsOf: url, encoding: .utf8)).map { "\(url.lastPathComponent): \($0)" }
        }
        #expect(offenders.isEmpty, "Use MiniBoxHost.name:\n\(offenders.joined(separator: "\n"))")
    }

    @Test("The scan catches visible lines and skips internal ones")
    func scannerCatchesSamples() {
        let visible = [
            #"Text("MiniBox").font(.headline)"#,
            #"Text(L("MiniBox")).font(.headline)"#,
            #"MenuEntry(title: "Sair do MiniBox", symbol: "power")"#,
            #"subtitle: "Vale para todo o MiniBox","#,
            #".help("Abrir o MiniBox")"#,
            #"ToastHUD.shared.show("O MiniBox salvou")"#,
            "alert.informativeText = \"\"\"\nO MiniBox precisa dela.\n\"\"\""
        ]
        for sample in visible { #expect(Self.offenders(in: sample).count == 1, "missed: \(sample)") }
        let internalLines = [
            #".appendingPathComponent("MiniBox", isDirectory: true)"#,
            #"request.setValue("MiniBox", forHTTPHeaderField: "X-Title")"#,
            #"Text("\(MiniBoxTheme.name) pronto")"#,
            #"title: "Veto", subtitle: "tudo do Veto num lugar só""#,
            "// Text(\"MiniBox\") in a comment"
        ]
        for sample in internalLines { #expect(Self.offenders(in: sample).isEmpty, "false hit: \(sample)") }
    }
}
