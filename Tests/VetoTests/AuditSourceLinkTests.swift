import Foundation
import Testing
@testable import PrismTool

/// The address of a source comes from a search result. A click on it opens a page of the web and nothing else of the Mac.
@Suite struct AuditSourceLinkTests {
    @Test func aSourceOpensOnlyAWebPage() {
        for address in ["file:///Applications/Calculator.app", "ssh://host", "shortcuts://run-shortcut?name=x", "javascript:alert(1)", ""] {
            #expect(PrismWebSource(title: "T", url: address).webPage == nil)
        }
        #expect(PrismWebSource(title: "T", url: "HTTPS://example.com/a").webPage != nil)
    }

    @Test func aWrappedSearchResultIsAWebPageToo() {
        #expect(PrismWebSearchService.unwrapDuckDuckGoURL("//duckduckgo.com/l/?uddg=file%3A%2F%2F%2FApplications%2FCalculator.app") == nil)
        #expect(PrismWebSearchService.unwrapDuckDuckGoURL("//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2F") == "https://example.com/")
    }
}
