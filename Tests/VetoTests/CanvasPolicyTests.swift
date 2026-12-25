import Foundation
import Testing
import WebKit
@testable import PrismTool

/// The page is loaded by WebKit without a window. WebKit refuses each address before it leaves, and names it to the page.
@MainActor
@Suite("The page a model wrote reaches nothing outside")
struct CanvasPolicyTests {
    private static let probe = """
    <script>
      const refused = [];
      document.addEventListener('securitypolicyviolation', e => refused.push(e.effectiveDirective));
      new Image().src = 'https://fora.invalid/a.png';
      fetch('https://fora.invalid/b').catch(() => {});
      const s = document.createElement('script'); s.src = 'https://fora.invalid/c.js'; document.head.append(s);
      window.onload = () => setTimeout(() => { document.title = 'rodou ' + refused.sort().join(' '); }, 200);
    </script>
    """

    private func title(_ html: String) async throws -> String {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        view.loadHTMLString(html, baseURL: nil)
        let end = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < end {
            if let title = view.title, title.hasPrefix("rodou") { return title }
            try await Task.sleep(for: .milliseconds(50))
        }
        return view.title ?? ""
    }

    @Test("A script of the page runs, and its image, request and library are refused", arguments: [
        "<!DOCTYPE html><html><head>PROBE</head><body>x</body></html>", "PROBE<!DOCTYPE html><html><body>x</body></html>", "<div>x</div>PROBE",
    ])
    func refusal(page: String) async throws {
        let title = try await title(PrismVisualCanvasView.wrappedHTML(for: .html(page.replacingOccurrences(of: "PROBE", with: Self.probe))))
        #expect(title.hasPrefix("rodou"))
        for directive in ["connect-src", "img-src", "script-src"] { #expect(title.contains(directive), "\(directive): \(title)") }
    }

    @Test("Only a diagram may load a file, and only Mermaid")
    func library() {
        #expect(PrismVisualCanvasView.wrappedHTML(for: .mermaid("graph LR; A-->B")).hasPrefix(PrismVisualCanvasView.contentPolicy(for: .mermaid(""))))
        #expect(PrismVisualCanvasView.contentPolicy(for: .mermaid("")).contains("script-src 'unsafe-inline' https://cdn.jsdelivr.net/npm/mermaid@11/;"))
        for artifact in [PrismVisualArtifact.html(""), .svg("")] { #expect(!PrismVisualCanvasView.contentPolicy(for: artifact).contains("https:")) }
    }
}
