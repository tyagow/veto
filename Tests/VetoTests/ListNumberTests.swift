import Testing
@testable import MiniBoxCore

/// An answer of an AI with numbered parts and a paragraph below each one showed "1." for all of them.
struct ListNumberTests {
    private func starts(_ text: String) -> [Int] {
        MiniBoxMarkdownParser.parse(text).compactMap { if case .list(true, _, let start) = $0 { start } else { nil } }
    }

    @Test func eachPartKeepsTheNumberOfTheText() {
        #expect(starts("1. Speed\nThe page is fast.\n\n2. Payments\nIt charged twice.\n\n10. Next") == [1, 2, 10])
    }

    @Test func oneListIsCountedFromItsFirstNumber() {
        #expect(MiniBoxMarkdownParser.parse("3. a\n3. b\n3. c") == [.list(ordered: true, items: ["a", "b", "c"], start: 3)])
        #expect(starts("1. a\n1. b") == [1])
        #expect(starts("99999999999999999999999. a") == [1])
    }
}
