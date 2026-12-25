import Foundation

package enum VetoMarkFinder {
    package static func locate(_ needles: [String], in text: String) -> [Range<String.Index>] {
        let numbers = text.matches(of: MiniBoxNumberKey.pattern)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var marks: [Range<String.Index>] = []
        for needle in needles where !needle.isEmpty {
            let tokens = needle.matches(of: MiniBoxNumberKey.pattern)
            if tokens.count == 1, let token = tokens.first {
                let key = MiniBoxNumberKey.key(token.output)
                let before = String(needle[..<token.range.lowerBound])
                let after = String(needle[token.range.upperBound...])
                for number in numbers where MiniBoxNumberKey.key(number.output) == key {
                    let a = number.range.lowerBound, b = number.range.upperBound
                    guard let start = text.index(a, offsetBy: -before.count, limitedBy: text.startIndex),
                          let end = text.index(b, offsetBy: after.count, limitedBy: text.endIndex),
                          text[start..<a].compare(before, options: options) == .orderedSame,
                          text[b..<end].compare(after, options: options) == .orderedSame else { continue }
                    marks.append(start..<end)
                }
            } else {
                var rest = text.startIndex..<text.endIndex
                while let range = text.range(of: needle, options: options, range: rest), !range.isEmpty {
                    marks.append(range)
                    rest = range.upperBound..<text.endIndex
                }
            }
        }
        return marks.sorted { $0.lowerBound < $1.lowerBound }
    }
}
