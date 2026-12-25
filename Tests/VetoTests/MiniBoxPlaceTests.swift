import Foundation
import SQLite3
import Testing
@testable import MiniBoxCore

/// A home folder with two projects and a copy of the tables of T3 Code.
private struct FakeHome {
    let home: URL
    let finder: MiniBoxPlaceFinder

    init() throws {
        home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "place-\(UUID().uuidString)")
        for path in ["code/lantern/.git", "code/lantern/Sources", "code/notes-app", ".t3/userdata", ".t3/worktrees/lantern-2", ".ssh", "Documents"] {
            try FileManager.default.createDirectory(at: home.appending(path: path), withIntermediateDirectories: true)
        }
        try Data("let a = 1".utf8).write(to: home.appending(path: "code/lantern/Sources/Main.swift"))
        let database = home.appending(path: ".t3/userdata/statev2.sqlite")
        var db: OpaquePointer?
        sqlite3_open(database.path, &db)
        let code = home.appending(path: "code").path
        sqlite3_exec(db, """
            create table projection_projects (project_id, title, workspace_root, updated_at, deleted_at);
            create table orchestration_v2_projection_threads (thread_id, project_id, title, payload_json, deleted_at);
            create table orchestration_v2_projection_messages (message_id, thread_id, role, payload_json, created_at);
            insert into projection_projects values ('p1','Lantern','\(code)/lantern','2',null),('p2','Notes App','\(code)/notes-app','1',null),('p3','Home','\(home.path)','0',null);
            insert into orchestration_v2_projection_threads values ('t1','p1','Fix / light','{"worktreePath":null}',null),
              ('t2','p1','Twin','{}',null),('t3','p1','Twin','{}',null),('t4','p1','Old','{}','yes'),('t5','p3','Root','{}',null),
              ('t6','p1','Branch','{"worktreePath":"\(home.path)/.t3/worktrees/lantern-2"}',null);
            insert into orchestration_v2_projection_messages values ('b','t1','assistant','{"text":"Done"}','2'),('a','t1','user','{"text":"Please fix"}','1'),('c','t2','user','{"text":"other"}','1'),('d','t1','user','{"text":""}','3');
            """, nil, nil, nil)
        sqlite3_close(db)
        finder = MiniBoxPlaceFinder(database: database, home: home)
    }

    func close() { try? FileManager.default.removeItem(at: home) }
    func place(_ title: String, document: String? = nil) -> MiniBoxPlace {
        finder.find(MiniBoxWindowSeen(app: "App", title: title, document: document.map { home.appending(path: $0) }))
    }
}

@Suite("MiniBoxPlace")
struct MiniBoxPlaceTests {
    @Test("the title of T3 Code gives the project, its folder and only that conversation, in order")
    func conversation() throws {
        let fake = try FakeHome(); defer { fake.close() }
        let place = fake.place("Lantern / Fix / light")
        #expect(place.project == "Lantern" && place.conversation == "Fix / light" && place.clue == .title)
        #expect(place.folder?.lastPathComponent == "lantern")
        #expect(place.messages.map(\.text) == ["Please fix", "Done"])
    }

    @Test("two conversations with one name: the project is known, and none of the two is read")
    func twins() throws {
        let fake = try FakeHome(); defer { fake.close() }
        let place = fake.place("Lantern / Twin")
        #expect(place.folder?.lastPathComponent == "lantern" && place.messages.isEmpty && place.conversation == nil && place.missing.count == 1)
    }

    @Test("a conversation in its own copy of the project gives that copy")
    func worktree() throws {
        let fake = try FakeHome(); defer { fake.close() }
        #expect(fake.place("Lantern / Branch").folder?.lastPathComponent == "lantern-2")
    }

    @Test("a file gives its project, and a terminal gives its folder")
    func documents() throws {
        let fake = try FakeHome(); defer { fake.close() }
        let file = fake.place("Main.swift", document: "code/lantern/Sources/Main.swift")
        #expect(file.folder?.lastPathComponent == "lantern" && file.file?.lastPathComponent == "Main.swift" && file.clue == .document)
        #expect(fake.place("zsh", document: "code/notes-app").folder?.lastPathComponent == "notes-app")
    }

    @Test("a folder that holds everything, or keys, is never allowed")
    func tooWide() throws {
        let fake = try FakeHome(); defer { fake.close() }
        for path in ["", "Documents", ".ssh", ".t3/userdata", "code/nothing"] { #expect(fake.finder.allowedFolder(fake.home.appending(path: path)) == nil, "\(path)") }
        #expect(fake.finder.allowedFolder(URL(filePath: "/etc")) == nil)
        #expect(fake.place("Home / Root").folder == nil)
    }

    @Test("a project is recognized by its whole name, and two names give none")
    func names() throws {
        let fake = try FakeHome(); defer { fake.close() }
        #expect(fake.finder.project(namedIn: "lantern — main.swift")?.name == "Lantern")
        #expect(fake.finder.project(namedIn: "Lanterns of the world") == nil)
        #expect(fake.finder.project(namedIn: "Lantern and Notes App") == nil)
        #expect(!fake.place("Inbox").isKnown)
    }

    @Test("without T3 Code nothing breaks")
    func noDatabase() {
        let finder = MiniBoxPlaceFinder(database: URL(filePath: "/nothing"), home: URL(filePath: "/nowhere"))
        #expect(finder.projects().isEmpty && !finder.find(MiniBoxWindowSeen(app: "", title: "a / b")).isKnown)
    }
}

@Suite("MiniBoxReadOnlyBox")
struct MiniBoxReadOnlyBoxTests {
    /// Real programs, started by macOS inside the cage.
    @Test("macOS itself refuses what is not allowed: another folder, a link out, a key, a write, the network and another program")
    func cage() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "cage \"x\" \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["project", "other", "own"] { try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true) }
        for (path, text) in ["project/a.txt": "inside", "project/.env": "KEY", "project/server.PEM": "KEY", "other/b.txt": "outside"] {
            try Data(text.utf8).write(to: root.appending(path: path))
        }
        try FileManager.default.createSymbolicLink(at: root.appending(path: "project/link.txt"), withDestinationURL: root.appending(path: "other/b.txt"))
        let programs = ["/bin/cat", "/usr/bin/touch", "/usr/bin/nc", "/bin/ls"].map { URL(filePath: $0) }
        let box = MiniBoxReadOnlyBox(folders: [root.appending(path: "project")], own: root.appending(path: "own"), programs: programs, endpoint: URL(string: "http://127.0.0.1:1/v1"))
        func run(_ program: String, _ arguments: String...) async throws -> (code: Int32, text: String) {
            let command = box.command(program, arguments)
            return try await CLIProcess(command.binary).run(command.arguments, timeout: 10, includeErrors: true)
        }
        let inside = try await run("/bin/cat", root.path + "/project/a.txt")
        #expect(inside.code == 0 && inside.text == "inside")
        for path in ["other/b.txt", "project/link.txt", "project/.env", "project/server.PEM"] {
            let refused = try await run("/bin/cat", root.path + "/" + path)
            #expect(refused.code != 0 && refused.text.contains("not permitted"), "\(path): \(refused.text)")
        }
        let home = try await run("/bin/ls", NSHomeDirectory() + "/.ssh")
        #expect(home.code != 0)
        let write = try await run("/usr/bin/touch", root.path + "/project/new.txt")
        #expect(write.code != 0 && !FileManager.default.fileExists(atPath: root.path + "/project/new.txt"))
        let own = try await run("/usr/bin/touch", root.path + "/own/new.txt")
        #expect(own.code == 0)
        let network = try await run("/usr/bin/nc", "-z", "-w", "2", "127.0.0.1", "22")
        #expect(network.code != 0)
        let other = try await run("/usr/bin/env")
        #expect(other.code != 0)
    }

    @Test("the app and the cage agree on what can be read")
    func agreement() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "agree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "p/.git"), withIntermediateDirectories: true)
        for path in ["p/a.md", "p/.env.local", "p/.git/config", "p/credentials.json", "p2.md"] { try Data("x".utf8).write(to: root.appending(path: path)) }
        let box = MiniBoxReadOnlyBox(folders: [root.appending(path: "p")], own: root, programs: [])
        #expect(box.allows(root.appending(path: "p/a.md")))
        for path in ["p/.env.local", "p/.git/config", "p/credentials.json", "p2.md", "p/../p2.md"] { #expect(!box.allows(root.appending(path: path)), "\(path)") }
    }
}
