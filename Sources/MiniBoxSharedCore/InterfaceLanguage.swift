import Foundation

/// The language of what a person sees. The language of the texts that the person reads or writes is another thing.
public enum InterfaceLanguage: String, CaseIterable, Sendable {
    /// Follows the Mac: Portuguese on a Mac in Portuguese, English on any other.
    case system
    case portuguese = "pt-BR"
    case english = "en"

    public static let key = "veto.interfaceLanguage"

    /// Read one time, so no text changes while the app is open. Always `.portuguese` or `.english`.
    /// The tests compare the texts in Portuguese, so they run in Portuguese on any Mac.
    /// `VETO_INTERFACE_LANGUAGE=en` opens the app, or the tests, in another language.
    public static let current: InterfaceLanguage = {
        let process = ProcessInfo.processInfo
        let isTesting = process.processName.contains("xctest") || process.processName == "swiftpm-testing-helper"
        let saved = process.environment["VETO_INTERFACE_LANGUAGE"] ?? (isTesting ? portuguese.rawValue : UserDefaults.standard.string(forKey: key))
        return resolve(saved, mac: Locale.preferredLanguages)
    }()

    public static func resolve(_ saved: String?, mac: [String]) -> InterfaceLanguage {
        switch saved.flatMap(InterfaceLanguage.init(rawValue:)) ?? .system {
        case .portuguese: .portuguese
        case .english: .english
        case .system: mac.first?.lowercased().hasPrefix("pt") == true ? .portuguese : .english
        }
    }

    /// The choice of the person, for the settings. It counts when the app opens again.
    public static var chosen: InterfaceLanguage {
        get { UserDefaults.standard.string(forKey: key).flatMap(InterfaceLanguage.init(rawValue:)) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// The app was only in Portuguese before it had this choice. Who used it then keeps it, also on a Mac in another language.
    /// Runs before any text is shown. It writes one time, so a choice of the person is never changed.
    public static func keepPortuguese(usedBefore: Bool) {
        guard let first = firstChoice(saved: UserDefaults.standard.string(forKey: key), usedBefore: usedBefore) else { return }
        chosen = first
    }

    /// Nil when there is a choice already.
    static func firstChoice(saved: String?, usedBefore: Bool) -> InterfaceLanguage? { saved == nil ? (usedBefore ? .portuguese : .system) : nil }

    /// Each language by its own name, so a person finds theirs in any interface.
    public var name: String {
        switch self { case .system: L("Automático"); case .portuguese: L("Português"); case .english: "English" }
    }

    /// Goes after an instruction that asks for an answer in Portuguese. Empty in Portuguese, so that instruction stays as it was.
    /// The code reads the field names and the fixed words of an answer, so these stay in Portuguese.
    public var answerRule: String {
        guard self == .english else { return "" }
        return """


        LANGUAGE OF THE ANSWER: English. This replaces every rule above that asks for Portuguese. Write every text that a person reads in short, plain English.
        Keep exactly as they are above: the names of the fields and of the marks (such as "essencia", "temas", "PARA:", "RESPOSTA:"), the fixed values of a field (such as "tarefa", "cartoes", "ninguém"), "IA" as the name of an assistant, the gap [conferir], and the sentence "O texto não diz isso." when the rules ask for it.
        """
    }

    /// For the dates, the numbers and the currency that the interface shows.
    public var locale: Locale { Locale(identifier: self == .english ? "en_US" : "pt_BR") }

    /// For a voice of the Mac and for the speech that it understands.
    public var speechCode: String { self == .english ? "en-US" : "pt-BR" }
}

/// The text to show. It takes the Portuguese one, which is also the key of the English table:
/// `L("Abrir")`, `L("\(count) guardados")`. Without a translation it gives the Portuguese text, never an empty one.
/// `use` separates two meanings of one Portuguese text. The table has it after the text: "Voltar#reset".
public func L(_ text: ShownText, use: String? = nil) -> String {
    text.shown(in: .current, use: use)
}

/// The same text in each language. For a text that the app also saves and compares later: it may have been saved in another language.
public func inEachLanguage(_ text: ShownText) -> [String] {
    [InterfaceLanguage.portuguese, .english].map { text.shown(in: $0) }
}

/// A text with its arguments apart. `"\(count) guardados"` has the key "{1} guardados".
public struct ShownText: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let portuguese: String
    public let arguments: [String]

    public init(stringLiteral value: String) {
        key = value
        portuguese = value
        arguments = []
    }

    public init(stringInterpolation words: Words) {
        key = words.key
        portuguese = words.portuguese
        arguments = words.arguments
    }

    public struct Words: StringInterpolationProtocol {
        var key = "", portuguese = "", arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            key += literal
            portuguese += literal
        }

        public mutating func appendInterpolation<Value>(_ value: Value) {
            let text = String(describing: value)
            arguments.append(text)
            key += "{\(arguments.count)}"
            portuguese += text
        }

        /// `\(grouped: 1234)` gives 1.234 in Portuguese and 1,234 in English. SwiftUI does it by itself only in a text that it translates.
        public mutating func appendInterpolation(grouped value: Int) {
            appendInterpolation(value.formatted(.number.locale(InterfaceLanguage.current.locale)))
        }
    }

    public func shown(in language: InterfaceLanguage, use: String? = nil, table: [String: String] = EnglishTexts.all) -> String {
        guard language == .english, let english = use.flatMap({ table[key + "#" + $0] }) ?? table[key] else { return portuguese }
        guard !arguments.isEmpty else { return english }
        // Each {n} of the table, one time from the start to the end, so a "{1}" inside an argument stays as it is.
        var result = "", rest = english[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            if let number = Int(rest[rest.index(after: open)..<close]), arguments.indices.contains(number - 1) {
                result += arguments[number - 1]
            } else {
                result += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}
