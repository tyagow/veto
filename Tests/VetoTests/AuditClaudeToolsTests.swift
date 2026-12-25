import Foundation
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// `--tools` names only the built-in tools of Claude Code. The MCP servers of the person come in beside them unless they are refused.
@Suite struct AuditClaudeToolsTests {
    @Test func aChatWithNoFolderToChangeLoadsNoMCPServer() {
        for tier in [PrismTier.agentAction, .quickSummary] {
            let args = PrismHarnessRunner.buildClaudeCLIArguments(tier: tier, profile: PrismProfile(backend: .claudeCLI), system: "S", workspaceURL: nil)
            #expect(args.contains("--strict-mcp-config") && args.contains("--tools"))
        }
        let edits = PrismHarnessRunner.buildClaudeCLIArguments(tier: .agentAction, profile: PrismProfile(backend: .claudeCLI), system: "S",
                                                               workspaceURL: URL(fileURLWithPath: "/tmp/project"))
        #expect(!edits.contains("--strict-mcp-config") && !edits.contains("--tools"))
    }

    @Test func aPlainQuestionLoadsNoMCPServer() {
        #expect(MiniBoxCLI.plainClaudeArguments(system: "S").contains("--strict-mcp-config"))
    }
}
