import Foundation
import Testing
@testable import MiniBoxCore

/// A model writes the links of an answer, and the text that it read may have told it which. A click opens the web, a meeting or an item of the Veto.
@Suite struct AuditAnswerLinkTests {
    private func links(_ text: String) -> [URL] { MiniBoxMarkdownParser.inline(text).runs.compactMap { $0.link } }

    @Test func aLinkToAProgramOrAFileIsOnlyWords() {
        for address in ["file:///Applications/Calculator.app", "shortcuts://run-shortcut?name=x", "ssh://host", "javascript:alert(1)", "/etc/hosts"] {
            #expect(links("Open [this](\(address)) now").isEmpty)
        }
        #expect(String(MiniBoxMarkdownParser.inline("Open [this](file:///etc/hosts) now").characters) == "Open this now")
    }

    @Test func aPageAnItemAndAMomentStayLinks() {
        for address in ["https://example.com/a", "http://example.com", "veto-item:radar:12", "minibox-cite:754", "mailto:ana@example.com"] {
            #expect(links("[this](\(address))").count == 1)
        }
    }
}
