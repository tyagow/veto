import Foundation
import Testing
import WebKit
@testable import PrismTool

@Suite("What a terminal AI and a page may do without the permission of the person")
struct TerminalSandboxTests {
    private let folder = URL(filePath: "/tmp/pasta")

    @Test("Codex only reads, also with a picture and when it goes deeper")
    func codex() throws {
        for tier in PrismTier.allCases {
            for picture in [nil, "/tmp/i.png"] {
                let args = PrismHarnessRunner.buildCodexCLIArguments(tier: tier, model: "auto", effort: "low", workspaceURL: nil, outFilePath: "/tmp/o", imageFilePath: picture)
                let at = try #require(args.firstIndex(of: "--sandbox")), exec = try #require(args.firstIndex(of: "exec"))
                #expect(args[at + 1] == "read-only" && at > exec && args.last == "-")
                #expect(args.contains("-i") == (picture != nil) && args.contains("--search") == (tier == .agentAction))
            }
        }
        #expect(!PrismHarnessRunner.buildCodexCLIArguments(tier: .agentAction, model: "m", effort: "low", workspaceURL: folder, outFilePath: "/tmp/o", imageFilePath: nil).contains("read-only"))
    }

    @Test("Antigravity keeps its sandbox until it has a folder that it may change")
    func antigravity() {
        #expect(PrismHarnessRunner.buildAntigravityCLIArguments(model: "auto", prompt: "Oi", workspaceURL: nil).contains("--sandbox"))
        let edits = PrismHarnessRunner.buildAntigravityCLIArguments(model: "m", prompt: "Oi", workspaceURL: folder)
        #expect(!edits.contains("--sandbox") && edits.contains(folder.path) && edits.last == "-p=Oi")
    }

    @Test("The question has the short path of the folder, without the name of the account")
    func shortPath() throws {
        let snapshot = try #require(PrismWorkspaceStore.buildReadOnlyContextSnapshot(for: NSHomeDirectory() + "/Library"))
        let isShort = snapshot.contains("Directory: ~/Library") && !snapshot.contains(NSHomeDirectory())
        #expect(isShort)
        let pi = PrismHarnessRunner.buildPiCLIArguments(tier: .agentAction, profile: PrismProfile(backend: .piCLI), system: "", user: "Oi", workspaceURL: URL(filePath: NSHomeDirectory() + "/Library"))
        #expect(!pi.joined(separator: " ").contains(NSHomeDirectory()))
    }

    @Test("A page of an AI has no WebRTC, and neither has a frame that it makes")
    @MainActor func noCalls() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(PrismVisualCanvasView.noCalls)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 200), configuration: config)
        view.loadHTMLString(PrismVisualCanvasView.wrappedHTML(for: .html("""
        <!DOCTYPE html><html><body><script>
        const f = document.createElement('iframe'); document.body.append(f);
        document.title = 'rodou ' + typeof RTCPeerConnection + ' ' + typeof f.contentWindow.RTCPeerConnection;
        </script></body></html>
        """)), baseURL: nil)
        let end = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < end, view.title?.hasPrefix("rodou") != true { try await Task.sleep(for: .milliseconds(50)) }
        #expect(view.title == "rodou undefined undefined")
    }
}
