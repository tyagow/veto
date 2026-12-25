import AppKit
import ApplicationServices
import Foundation
import SQLite3

/// A window as macOS describes it, read at the moment of the shortcut. The person may go to another window while the AI works.
public struct MiniBoxWindowSeen: Equatable, Sendable {
    public var app: String
    public var pid: pid_t?
    public var title: String
    /// The file of the window, or the folder of a terminal, when the app says it.
    public var document: URL?

    public init(app: String, pid: pid_t? = nil, title: String, document: URL? = nil) {
        self.app = app
        self.pid = pid
        self.title = title
        self.document = document
    }
}

/// Where a text is: the project folder, the conversation and the file. Every part comes from this Mac, never from a guess.
public struct MiniBoxPlace: Equatable, Sendable {
    public enum Clue: String, Equatable, Sendable { case title, document, screen, photo, person }

    public struct Message: Equatable, Sendable {
        public var role: String
        public var text: String
        public init(role: String, text: String) { self.role = role; self.text = text }
    }

    public var window: MiniBoxWindowSeen
    public var project: String?
    public var folder: URL?
    public var conversation: String?
    /// The conversation as T3 Code knows it, when only one has this name.
    public var thread: String?
    public var messages: [Message]
    public var file: URL?
    public var clue: Clue?
    /// What could not be read, in words for the person.
    public var missing: [String]

    public init(window: MiniBoxWindowSeen, project: String? = nil, folder: URL? = nil, conversation: String? = nil, messages: [Message] = [],
                file: URL? = nil, clue: Clue? = nil, missing: [String] = []) {
        self.window = window
        self.project = project
        self.folder = folder
        self.conversation = conversation
        self.messages = messages
        self.file = file
        self.clue = clue
        self.missing = missing
    }

    public var isKnown: Bool { folder != nil || file != nil }
}

/// Finds the place of a window without AI: T3 Code puts "project / conversation" in the title, and editors and terminals
/// tell macOS their file or folder. T3 Code's database is opened to read only.
public struct MiniBoxPlaceFinder: Sendable {
    public struct Project: Equatable, Sendable {
        public var name: String
        public var folder: URL
        public init(name: String, folder: URL) { self.name = name; self.folder = folder }
    }

    let database: URL
    let home: URL

    public init(database: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/userdata/statev2.sqlite"),
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.database = database
        self.home = home
    }

    public func find(_ window: MiniBoxWindowSeen) -> MiniBoxPlace {
        if let place = conversation(of: window) { return place }
        if let document = window.document, let place = place(of: document, window: window) { return place }
        var place = MiniBoxPlace(window: window)
        if let project = project(namedIn: window.title) { place.use(project, clue: .title) }
        return place
    }

    /// The project whose name is in the text of the window. Two names give none: choosing one would be a guess.
    public func project(namedIn text: String) -> Project? {
        let words = Self.folded(text)
        let found = projects().filter { project in
            [project.name, project.folder.lastPathComponent].contains { name in
                name.count > 3 && Self.contains(Self.folded(name), in: words)
            }
        }
        let folders = Set(found.map(\.folder.path))
        return folders.count == 1 ? found[0] : nil
    }

    public func projects() -> [Project] {
        rows("select title, workspace_root from projection_projects where deleted_at is null order by updated_at desc", []).compactMap { row in
            guard let name = row[0], let path = row[1], let folder = allowedFolder(URL(filePath: path)) else { return nil }
            return Project(name: name, folder: folder)
        }
    }

    private func conversation(of window: MiniBoxWindowSeen) -> MiniBoxPlace? {
        // The separator may also be inside a name, so the database joins the two names and not this code the title.
        let found = rows("""
            select p.title, p.workspace_root, t.thread_id, t.title, json_extract(t.payload_json, '$.worktreePath')
            from orchestration_v2_projection_threads t join projection_projects p on p.project_id = t.project_id
            where p.title || ' / ' || t.title = ? and t.deleted_at is null and p.deleted_at is null limit 3
            """, [window.title])
        guard let first = found.first, let name = first[0], let root = first[1] else { return nil }
        var place = MiniBoxPlace(window: window, project: name, clue: .title)
        let folders = Set(found.map { $0[4] ?? $0[1] ?? "" })
        place.folder = allowedFolder(URL(filePath: folders.count == 1 ? folders.first ?? root : root)) ?? allowedFolder(URL(filePath: root))
        guard found.count == 1, let thread = first[2] else {
            place.missing.append(L("Há mais de uma conversa com o nome desta janela, então não li nenhuma."))
            return place
        }
        place.conversation = first[3]
        place.thread = thread
        place.messages = rows("""
            select role, json_extract(payload_json, '$.text') from orchestration_v2_projection_messages
            where thread_id = ? order by created_at, message_id
            """, [thread]).compactMap { row in row[1].flatMap { $0.isEmpty ? nil : .init(role: row[0] ?? "", text: $0) } }
        return place
    }

    public struct Conversation: Equatable, Sendable {
        public var id, project, title: String
        public init(id: String, project: String, title: String) { self.id = id; self.project = project; self.title = title }
        /// What the title of the window is when this conversation is in front.
        public var windowTitle: String { project + " / " + title }
        /// Opens it in T3 Code.
        public func link(environment: String) -> URL? {
            let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            guard !environment.isEmpty, let id = id.addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
            return URL(string: "t3code://threads/\(environment)/\(id)")
        }
    }

    /// The conversations of T3 Code that a person speaks in, the newest first. One made by an agent for itself is not there.
    public func recentConversations(besides thread: String?, limit: Int = 25) -> [Conversation] {
        rows("""
            select t.thread_id, p.title, t.title from orchestration_v2_projection_threads t join projection_projects p on p.project_id = t.project_id
            where t.deleted_at is null and t.archived_at is null and p.deleted_at is null and t.thread_id <> ?
              and json_extract(t.payload_json, '$.lineage.parentThreadId') is null
            order by t.updated_at desc limit \(limit)
            """, [thread ?? ""]).compactMap { row in
            guard let id = row[0], let project = row[1], let title = row[2] else { return nil }
            return Conversation(id: id, project: project, title: title)
        }
    }

    /// The name of this Mac inside T3 Code.
    public var environment: String {
        ((try? String(contentsOf: database.deletingLastPathComponent().appending(path: "environment-id"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func place(of document: URL, window: MiniBoxWindowSeen) -> MiniBoxPlace? {
        var isFolder: ObjCBool = false
        guard document.isFileURL, FileManager.default.fileExists(atPath: document.path, isDirectory: &isFolder) else { return nil }
        let start = isFolder.boolValue ? document : document.deletingLastPathComponent()
        let folder = allowedFolder(Self.repository(above: start, home: home) ?? start)
        var place = MiniBoxPlace(window: window, project: folder?.lastPathComponent, folder: folder, clue: .document)
        if !isFolder.boolValue { place.file = document.resolvingSymlinksInPath() }
        return place.isKnown ? place : nil
    }

    /// A project folder is always inside the home folder and is never one that holds everything.
    public func allowedFolder(_ folder: URL) -> URL? {
        let folder = folder.resolvingSymlinksInPath(), home = home.resolvingSymlinksInPath()
        let parts = folder.pathComponents, base = home.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base else { return nil }
        let rest = parts.dropFirst(base.count)
        // A hidden folder has keys, sessions or caches.
        guard !rest.contains(where: { $0.hasPrefix(".") && $0 != ".worktrees" }) || rest.starts(with: [".t3", "worktrees"]) else { return nil }
        if rest.count == 1, ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications"].contains(rest.first ?? "") { return nil }
        guard rest.first != "Library" else { return nil }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue ? folder : nil
    }

    static func repository(above start: URL, home: URL) -> URL? {
        var folder = start.resolvingSymlinksInPath()
        let top = home.resolvingSymlinksInPath().path
        while folder.path.hasPrefix(top + "/") {
            if FileManager.default.fileExists(atPath: folder.appending(path: ".git").path) { return folder }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// As a whole name: "mini" is not in "minibox".
    static func contains(_ name: String, in text: String) -> Bool {
        var from = text.startIndex
        while let range = text.range(of: name, range: from..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if before.map({ $0.isLetter || $0.isNumber || $0 == "-" }) != true, after.map({ $0.isLetter || $0.isNumber || $0 == "-" }) != true { return true }
            from = range.upperBound
        }
        return false
    }

    private func rows(_ query: String, _ values: [String]) -> [[String?]] {
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 500)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() { sqlite3_bind_text(statement, Int32(index + 1), value, -1, copy) }
        var found: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            found.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } })
        }
        return found
    }
}

extension MiniBoxPlace {
    public mutating func use(_ project: MiniBoxPlaceFinder.Project, clue: Clue) {
        self.project = project.name
        folder = project.folder
        self.clue = clue
    }
}

extension MiniBoxTextBridge {
    /// The window in front, without its photo: its name and its file take a few milliseconds.
    public static func frontWindow() -> MiniBoxWindowSeen? {
        guard !isRunningUnderTests, AXIsProcessTrusted(), let app = resolveExternalApplication() else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var window: CFTypeRef?
        var seen = MiniBoxWindowSeen(app: app.localizedName ?? "", pid: app.processIdentifier, title: "")
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return seen }
        func text(_ name: String) -> String? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(window as! AXUIElement, name as CFString, &value) == .success ? value as? String : nil // minibox-audit:ignore CRASH-001 -- the type id is checked above
        }
        seen.title = text(kAXTitleAttribute) ?? ""
        seen.document = text(kAXDocumentAttribute).flatMap { $0.isEmpty ? nil : URL(string: $0) }.flatMap { $0.isFileURL ? $0 : nil }
        return seen
    }
}
