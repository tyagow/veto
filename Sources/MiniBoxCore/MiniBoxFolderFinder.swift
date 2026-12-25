import Foundation

/// Finds a folder from what a person says, also when the name was heard wrong, and lists what is in it. Only names are
/// read, never files. Hidden folders, the Library and the folders that macOS protects are left out, so it never asks for a permission.
public struct MiniBoxFolderFinder: Sendable {
    public struct Folder: Equatable, Identifiable, Sendable {
        public var name: String
        public var url: URL
        /// From 0 to 1: how much of what was said is in its name and in the names above it.
        public var score: Double
        public var id: String { url.path }
    }

    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public var name: String
        public var isFolder: Bool
        public var id: String { name }
    }

    public struct Place: Equatable, Sendable { var name: String, url: URL, words: [String], above: [String], depth: Int }

    public let places: [Place]
    private let home: String

    static let protected: Set<String> = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]
    private static let skipped: Set<String> = ["node_modules", "dist", "build", "Pods", "DerivedData", "venv", "__pycache__", "target", "vendor", "site-packages", "coverage"]

    /// Reads the names once. `projects` are the ones of T3 Code: a person says their title and not the name of the folder.
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, projects: [MiniBoxPlaceFinder.Project] = [], depth: Int = 4, most: Int = 6_000) {
        let files = FileManager.default, home = home.resolvingSymlinksInPath()
        self.home = home.path
        var found: [Place] = [], level = [(home, [String]())]
        for step in 0..<depth {
            var next: [(URL, [String])] = []
            for (folder, above) in level {
                let inside = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
                for url in inside {
                    let name = url.lastPathComponent
                    guard found.count < most, !Self.skipped.contains(name), step > 0 || !Self.protected.contains(name),
                          let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
                          kind.isDirectory == true, kind.isSymbolicLink != true, kind.isPackage != true else { continue }
                    // Its path starts as the one of the home, also where the disk gives another name for the same place.
                    let url = folder.appending(path: name, directoryHint: .isDirectory)
                    found.append(Place(name: name, url: url, words: Self.words(name), above: above, depth: step))
                    next.append((url, above + Self.words(name)))
                }
            }
            level = next
        }
        for project in projects { found.append(Place(name: project.name, url: project.folder, words: Self.words(project.name), above: Self.words(project.folder.deletingLastPathComponent().lastPathComponent), depth: 0)) }
        places = found
    }

    /// The best ones first, each folder one time.
    public func find(_ said: String, most: Int = 6) -> [Folder] {
        // A path that exists needs no search.
        let direct = said.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'.")), path = direct.hasPrefix("~") ? home + direct.dropFirst() : direct
        if path.hasPrefix(home + "/"), let place = places.first(where: { $0.url.path == path }) { return [Folder(name: place.name, url: place.url, score: 1)] }
        // One step deeper than the names that were read.
        let deep = URL(filePath: path).resolvingSymlinksInPath()
        if path.hasPrefix(home + "/"), (try? deep.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, !deep.path.dropFirst(home.count).contains("/."), !MiniBoxReadOnlyBox.isSecret(deep),
           places.contains(where: { deep.path.hasPrefix($0.url.path + "/") }) { return [Folder(name: deep.lastPathComponent, url: deep, score: 1)] }
        let words = Self.words(said).filter { !Self.empty.contains($0) }
        guard !words.isEmpty else { return [] }
        var best: [String: Folder] = [:]
        for place in places {
            // How much of the name was said, and how much of what was said is in the name or above it.
            let name = place.words.map { word in words.map { Self.likeness($0, word) }.max() ?? 0 }
            let mine = name.reduce(0, +) / Double(max(1, name.count))
            guard mine >= 0.5 else { continue }
            let heard = words.map { word in (place.words.map { Self.likeness(word, $0) }.max() ?? 0, 0.8 * (place.above.map { Self.likeness(word, $0) }.max() ?? 0)) }.map { max($0.0, $0.1) }
            let score = 0.62 * mine + 0.38 * heard.reduce(0, +) / Double(heard.count) - 0.01 * Double(place.depth)
            if score > best[place.url.path]?.score ?? 0.5 { best[place.url.path] = Folder(name: place.name, url: place.url, score: score) }
        }
        return best.values.sorted { ($0.score, $1.url.path) > ($1.score, $0.url.path) }.prefix(most).map { $0 }
    }

    /// The folders that a long speech may be about. Here most of the words are about something else, so what counts is how
    /// much of a name and of the folders above it was said, and not how much of the speech is in the name.
    public func near(_ speech: String, most: Int = 10) -> [Folder] {
        let words = Array(Set(Self.words(speech).filter { !Self.empty.contains($0) && !Self.common.contains($0) }))
        guard !words.isEmpty else { return [] }
        // The same word is in many names, and each measure costs.
        var seen: [String: (like: Double, word: String)] = [:]
        func said(_ word: String) -> (like: Double, word: String) {
            if let known = seen[word] { return known }
            let best = words.map { (like: Self.likeness($0, word), word: $0) }.max { $0.like < $1.like } ?? (0, "")
            seen[word] = best
            return best
        }
        // A number alone says little, but "traço dois" is how a person says the end of a name.
        let ends = Set(MiniBoxPlaceFinder.folded(speech).matches(of: /traco\s+([a-z0-9]+)/).map { Self.numbers[String($0.1)] ?? String($0.1) })
        func weight(_ word: String) -> Double { ends.contains(word) ? 1.4 : word.count < 3 ? 0.4 : 1 }
        var best: [String: Folder] = [:]
        for place in places {
            let whole = place.words.map(weight).reduce(0, +), mine = place.words.map { weight($0) * said($0).like }.reduce(0, +)
            // A name with only small words says nothing.
            guard whole >= 1, mine / whole >= 0.5 else { continue }
            // One word said counts one time: for the folder, or for the one above it.
            let used = Set(place.words.map { said($0).word }), above = place.above.filter { !used.contains(said($0).word) }.map { weight($0) * said($0).like }.max() ?? 0
            let score = mine * mine / whole + 0.6 * above - 0.1 * Double(place.depth)
            if score > best[place.url.path]?.score ?? 0 { best[place.url.path] = Folder(name: place.name, url: place.url, score: score) }
        }
        // Ten folders with the same name would hide all the others.
        var names: [String: Int] = [:]
        return best.values.sorted { ($0.score, $1.url.path) > ($1.score, $0.url.path) }
            // Much weaker than the first one is only noise.
            .filter { $0.score >= 0.4 * (best.values.map(\.score).max() ?? 0) }
            .filter { names[$0.name, default: 0] += 1; return names[$0.name]! <= 2 }.prefix(most).map { $0 }
    }

    /// Folders first, by name. Hidden ones and keys are left out.
    public static func items(in folder: URL, most: Int = 400) -> [Item] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let items: [Item] = found.filter { !MiniBoxReadOnlyBox.isSecret($0) }.map { (url: URL) -> Item in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            return Item(name: url.lastPathComponent, isFolder: values?.isDirectory == true)
        }
        let sorted = items.sorted { (a: Item, b: Item) -> Bool in
            a.isFolder == b.isFolder ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.isFolder
        }
        return Array(sorted.prefix(most))
    }

    public func short(_ url: URL) -> String { url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path }

    private static let empty: Set<String> = ["a", "o", "as", "os", "de", "da", "do", "das", "dos", "em", "no", "na", "que", "e", "la", "ai", "pasta", "pastas", "projeto", "folder", "dentro", "tem", "procura", "procurar", "ver", "meu", "minha", "um", "uma", "the", "of", "in", "my"]
    /// Words of any talk that are also names of folders.
    private static let common: Set<String> = ["para", "pra", "por", "com", "isso", "essa", "esse", "ele", "ela", "eles", "eu", "tu", "voce", "me", "te", "se", "ja", "nao", "sim", "mas", "mais", "como", "acho", "esta", "ta", "tudo", "nome", "lugar", "ali", "aqui", "agora", "1"]
    private static let numbers = ["um": "1", "dois": "2", "tres": "3", "quatro": "4", "cinco": "5"]

    /// "horizonte-3" and "horizonte traço três" are the same words.
    static func words(_ text: String) -> [String] {
        MiniBoxPlaceFinder.folded(text.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0 != "traco" }.map { numbers[$0] ?? $0 }
    }

    /// 1 is the same word, 0 another one. Speech to text changes letters and keeps the length, or loses how a long name
    /// starts: "zonte" is the end of "horizonte".
    static func likeness(_ one: String, _ two: String) -> Double {
        if one == two { return 1 }
        let whole = near(one, two)
        guard whole == 0, one.count >= 5, two.count >= one.count + 3 else { return whole }
        return 0.9 * near(one, String(two.suffix(one.count)))
    }

    private static func near(_ one: String, _ two: String) -> Double {
        let a = Array(one), b = Array(two), long = max(a.count, b.count)
        guard min(a.count, b.count) >= 3, Double(min(a.count, b.count)) / Double(long) >= 0.5 else { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var last = row[0]
            row[0] = i
            for j in 1...b.count { (last, row[j]) = (row[j], min(row[j] + 1, row[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1))) }
        }
        let same = 1 - Double(row[b.count]) / Double(long)
        return same >= 0.55 ? same : 0
    }
}
