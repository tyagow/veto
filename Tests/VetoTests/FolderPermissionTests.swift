import Foundation
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation
@testable import PrismTool

@MainActor
@Suite("A folder is only read until the person allows more")
struct FolderPermissionTests {
    private func with(_ work: (PrismCardSession, PrismWorkspaceStore, URL) throws -> Void) throws {
        let suite = "minibox.test.folder.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appending(path: "veto-folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        // A conversation without a question is never written to the disk.
        let session = PrismCardSession(ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"))
        try work(session, PrismWorkspaceStore(defaults: defaults), folder)
    }

    private static let pi = PrismProfile(backend: .piCLI, model: "default"), claude = PrismProfile(backend: .claudeCLI, model: "auto")

    @Test("Pi first in the order changes nothing: the click or the switch does")
    func whoMayEdit() throws {
        try with { session, store, folder in
            session.setWorkspacePath(folder.path)
            #expect(!session.canEditFolder(with: Self.pi, store: store) && !session.canEditFolder(with: Self.claude, store: store))
            session.activatePiFullPower(releasesFolder: false)
            #expect(!session.canEditFolder(with: Self.pi, store: store), "a card that opens the Chat with Pi is not a click of the person")
            session.activatePiFullPower()
            #expect(session.canEditFolder(with: Self.pi, store: store) && !session.canEditFolder(with: Self.claude, store: store))
            session.deactivateWorkspaceEditing()
            #expect(!session.canEditFolder(with: Self.pi, store: store))
            store.autoActivatePiOnFolderAttach = true
            #expect(session.canEditFolder(with: Self.pi, store: store) && session.canEditFolder(with: Self.claude, store: store))
            #expect(!session.canEditFolder(with: PrismProfile(backend: .splashLocal), store: store))
        }
    }

    /// The "program" is a line of shell that says the folder it got. No AI is started.
    @Test("A program of the terminal gets the folder only when it may change it")
    func whatItGets() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "veto-folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("x".utf8).write(to: folder.appending(path: "resumo-do-projeto.txt"))
        var program = PrismProfile(backend: .customCLI, model: "x")
        program.customCommand = #"echo "PASTA[${PRISM_WORKSPACE_DIR}] $(pwd)"; grep -c resumo-do-projeto "$PRISM_PROMPT_FILE" || true"#
        for edits in [false, true] {
            let answer = try await PrismHarnessRunner().run(tier: .agentAction, profile: program, selectedText: "", instruction: "Oi", workspacePath: folder.path,
                                                            allowsFolderEdits: edits, allowFallback: false).rawOutput
            #expect(answer.contains("PASTA[]") == !edits, "\(answer)")
            #expect(answer.contains(folder.lastPathComponent) == edits, "\(answer)")
            if !edits { #expect(answer.split(separator: "\n").last.flatMap { Int($0) } ?? 0 >= 1, "it still reads the list of the files: \(answer)") }
        }
    }
}
