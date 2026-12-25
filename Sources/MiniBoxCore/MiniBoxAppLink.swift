import AppKit
import Foundation

/// What one app of this Mac asks the other one to do. It may have private text or a picture, so it goes in a file that only
/// this user can read, and never in an address.
public struct MiniBoxAppMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        // To the Veto: a question, a text, a picture, words to hear, one saved conversation, a search in them, and a thing to talk about.
        case ask, read, picture, listen, conversation, search, context
        // To MiniBox: a card for the Radar, one thing to show, and the meeting of a conversation.
        case radar, thing, source
    }

    public var kind: Kind
    public var text: String
    public var title: String?
    /// The app the text came from.
    public var source: String?
    /// What to do with the text or with the picture.
    public var instruction: String?
    public var folder: String?
    public var isWeb = false
    /// The question is sent at once. When false it waits in the field.
    public var runs = false
    /// The Chat opens listening.
    public var speaks = false
    /// The exact words are read, without a summary.
    public var isDirect = false
    public var picture: Data?
    public var width = 0
    public var height = 0
    /// The id of a conversation or of one thing of the other app.
    public var item: String?
    public var address: String?
    public var channel: String?
    public var priority: String?
    public var minutes: Int?
    public var context: MiniBoxChatContext?
    public var reference: MiniBoxChatContext.Reference?
    public var seconds: TimeInterval?

    public init(_ kind: Kind, _ text: String = "") {
        self.kind = kind
        self.text = text
    }

    public func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }
}

/// Takes a message to the other app and opens that app when it is closed.
@MainActor
public final class MiniBoxAppLink {
    public struct App: Equatable, Sendable {
        public let bundleID: String
        public let scheme: String
        public let name: String
    }

    public static let miniBox = App(bundleID: "com.tiago.minibox", scheme: "minibox", name: "MiniBox")
    public static let veto = App(bundleID: "com.tiago.apresentacao", scheme: "veto", name: "Veto")
    public static let host = "link"
    public static let shared = MiniBoxAppLink()

    /// A message that nobody took is old after this time, and nobody may use it any more.
    nonisolated static let life: TimeInterval = 120
    nonisolated static let sizeLimit = 60_000_000
    public nonisolated static let standardFolder = URL.applicationSupportDirectory.appending(path: "MiniBox/Link", directoryHint: .isDirectory)
    let folder: URL
    private let find: @MainActor (App) -> URL?
    private let open: @MainActor (_ address: URL, _ app: URL, _ comesForward: Bool) -> Void

    public init(folder: URL = MiniBoxAppLink.standardFolder,
                find: @escaping @MainActor (App) -> URL? = MiniBoxAppLink.installed,
                open: @escaping @MainActor (URL, URL, Bool) -> Void = MiniBoxAppLink.openAddress) {
        self.folder = folder
        self.find = find
        self.open = open
    }

    /// The copy that runs now, then the one in Applications: a build folder may have another copy with the same id.
    public static func installed(_ app: App) -> URL? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.bundleURL { return running }
        return best(of: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID))
    }

    nonisolated static func best(of copies: [URL]) -> URL? { copies.first { $0.path.hasPrefix("/Applications/") } ?? copies.first }

    public static func openAddress(_ address: URL, in app: URL, comesForward: Bool) {
        let how = NSWorkspace.OpenConfiguration()
        how.activates = comesForward
        NSWorkspace.shared.open([address], withApplicationAt: app, configuration: how) { _, _ in }
    }

    public func has(_ app: App) -> Bool { find(app) != nil }

    /// False when the other app is not on this Mac, and then the person sees why.
    @discardableResult
    public func send(_ message: MiniBoxAppMessage, to app: App) -> Bool {
        guard let place = find(app) else {
            ToastHUD.shared.show(title: L("O \(app.name) não está neste Mac"), subtitle: L("Instale o \(app.name) para usar isto"), symbolName: "app.dashed",
                                 accent: MiniBoxTheme.signalAmber)
            return false
        }
        do {
            let id = try write(message)
            guard let address = URL(string: "\(app.scheme)://\(Self.host)/\(id.uuidString)") else { return false }
            open(address, place, ![.listen, .radar].contains(message.kind))
            return true
        } catch {
            ToastHUD.shared.show(title: L("Não consegui falar com o \(app.name)"), subtitle: error.localizedDescription, symbolName: "exclamationmark.triangle",
                                 accent: MiniBoxTheme.signalAmber)
            return false
        }
    }

    func write(_ message: MiniBoxAppMessage, now: Date = Date()) throws -> UUID {
        clean(now: now)
        let id = UUID(), data = try JSONEncoder().encode(message)
        guard Self.savePrivately(data, at: file(id), in: folder) else { throw CocoaError(.fileWriteUnknown) }
        return id
    }

    /// The message of an address, one time only. An address without a file of this folder does nothing, so a web page cannot
    /// make the app do something.
    public func take(_ address: URL, as app: App, now: Date = Date()) -> MiniBoxAppMessage? {
        guard address.scheme?.lowercased() == app.scheme, address.host()?.lowercased() == Self.host,
              let id = UUID(uuidString: address.lastPathComponent) else { return nil }
        let file = file(id)
        defer { try? FileManager.default.removeItem(at: file) }
        return Self.readPrivate(file, now: now).flatMap { try? JSONDecoder().decode(MiniBoxAppMessage.self, from: $0) }
    }

    /// Only this user can read the file and its folder.
    nonisolated static func savePrivately(_ data: Data, at file: URL, in folder: URL) -> Bool {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return files.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    /// Nil for a link, a file of another user, one that is too big, or an old one.
    nonisolated static func readPrivate(_ file: URL, now: Date = Date()) -> Data? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: file.path), facts[.type] as? FileAttributeType == .typeRegular,
              facts[.ownerAccountID] as? Int == Int(getuid()), (facts[.size] as? Int ?? .max) <= sizeLimit,
              let made = facts[.modificationDate] as? Date, now.timeIntervalSince(made) < life else { return nil }
        return try? Data(contentsOf: file)
    }

    func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    /// Private words do not stay on the disk when the other app did not take them.
    private func clean(now: Date) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let made = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(made) >= Self.life { try? FileManager.default.removeItem(at: file) }
        }
    }
}
