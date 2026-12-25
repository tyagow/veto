import Foundation

public enum MiniBoxNumberKey {
    public static var pattern: Regex<Substring> { /\d+(?:[.,]\d+)*/ }

    /// "2.140" and "2140" are the same number; "5.3.1" is a name and stays as written.
    public static func value(_ token: Substring) -> Double? {
        let dots = token.filter { $0 == "." }.count, commas = token.filter { $0 == "," }.count
        if dots == 0, commas == 0 { return Double(token) }
        guard dots == 0 || commas == 0 else {
            let last = token.lastIndex { $0 == "." || $0 == "," }!
            let whole = token[..<last].filter(\.isNumber), fraction = token[token.index(after: last)...]
            return Double("\(whole).\(fraction)")
        }
        let groups = token.split { $0 == "." || $0 == "," }
        let thousands = groups.dropFirst().allSatisfy { $0.count == 3 } && groups[0].count <= 3 && groups[0] != "0"
        if thousands { return Double(groups.joined()) }
        return groups.count == 2 ? Double("\(groups[0]).\(groups[1])") : nil
    }

    public static func key(_ token: Substring) -> String { value(token).map { "\($0)" } ?? String(token) }

    public static func keys(in text: String) -> [String] { text.matches(of: pattern).map { key($0.output) } }
}
