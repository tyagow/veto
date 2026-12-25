import AppKit
import ApplicationServices

/// A page as the person sees it in their own browser, where they are already signed in. No password, cookie or key goes
/// through here: the browser opens the page and says the words that are in it. Nothing is saved: a page saved by the browser
/// shows up as a download, one for each look at it.
///
/// A page that is already open in any tab is only read. Any other opens in a tab at the back, which is closed at the end.
package enum MiniBoxBrowserPage {
    package struct Page: Equatable, Sendable {
        package var html: String
        package var url: URL
        package init(html: String, url: URL) { self.html = html; self.url = url }
    }
    package enum Outcome: Equatable, Sendable {
        case page(Page)
        /// The person said no to the question of macOS, now or before.
        case forbidden
        /// The browser itself does not let other apps read its pages. The person turns that on in its menu, once for each profile.
        case locked
        /// No browser that takes these commands is open, or the page did not come.
        case unavailable
    }

    /// Browsers that share the commands of Chrome.
    static let known = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "org.chromium.Chromium", "com.google.Chrome.beta", "com.google.Chrome.canary"]

    /// The person may have more than one profile, each with its own sign-ins, and a window belongs to one of them. The window that
    /// already has this site is asked first, and another one when the page is a door. `isDoor` knows it by the address.
    /// `words` counts the letters a person would read: a page may still be filling itself after the browser says that it loaded.
    package static func read(_ url: URL, timeout: TimeInterval = 18, isDoor: @escaping @Sendable (URL) -> Bool, words: @escaping @Sendable (Page) -> Int) async -> Outcome {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let browser = await browser(for: url) else { return .unavailable }
        return await read(url, in: browser, timeout: timeout, isDoor: isDoor, words: words)
    }

    /// macOS will ask the person before the first page, so the screen can say what the question is about. Nothing is asked here.
    package static func willAsk(for url: URL) async -> Bool {
        guard let browser = await browser(for: url) else { return false }
        return await Task.detached { Commands(pid: browser).permission(asking: false) == OSStatus(errAEEventWouldRequireUserConsent) }.value
    }

    /// The browser that opens links on this Mac, when it takes the commands. The one with windows: tests of other tools run hidden copies of it.
    @MainActor
    private static func browser(for url: URL) async -> pid_t? {
        guard let home = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap(Bundle.init(url:))?.bundleIdentifier, known.contains(home) else { return nil }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: home).filter { $0.activationPolicy == .regular && !$0.isTerminated }.map(\.processIdentifier)
        guard running.count > 1 else { return running.first }
        let shown = Set((CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { window -> pid_t? in
            guard window[kCGWindowLayer as String] as? Int == 0, let box = window[kCGWindowBounds as String] as? [String: CGFloat], (box["Height"] ?? 0) > 200 else { return nil }
            return window[kCGWindowOwnerPID as String] as? pid_t
        })
        return running.first(where: shown.contains) ?? running.first
    }

    static func read(_ url: URL, in pid: pid_t, timeout: TimeInterval, isDoor: @escaping @Sendable (URL) -> Bool, words: @escaping @Sendable (Page) -> Int) async -> Outcome {
        let browser = Commands(pid: pid)
        // Asks the person once, by macOS. After that it answers at once.
        guard await Task.detached(priority: .userInitiated, operation: { browser.permission(asking: true) == noErr }).value else { return .forbidden }
        let front = await FrontKeeper(besides: pid)
        let work = Task.detached(priority: .userInitiated) { await visit(url, browser, timeout: timeout, isDoor: isDoor, words: words) }
        let outcome = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        await front.end()
        return outcome
    }

    private static func visit(_ url: URL, _ browser: Commands, timeout: TimeInterval, isDoor: @Sendable (URL) -> Bool, words: @Sendable (Page) -> Int) async -> Outcome {
        let windows = browser.windows().map { (window: $0, tabs: browser.tabs($0)) }
        for (_, tabs) in windows {
            guard let tab = tabs.first(where: { same($0.url, url) })?.tab else { continue }
            if let page = browser.page(tab), words(page) >= some { return .page(page) }
            break
        }
        let end = Date().addingTimeInterval(timeout)
        let order = order(windows.map { $0.tabs.map(\.url) }, active: windows.map { browser.activeURL($0.window) }, for: url)
        // Asked before any tab opens: one that cannot be read would only come and go.
        let open = order.filter { !browser.isLocked(windows[$0].window) }
        guard let first = order.first else { return .unavailable }
        guard !open.isEmpty, open.contains(first) || !windows[first].tabs.contains(where: { $0.url.host == url.host }) else { return .locked }
        var shut: Page?
        for index in open.prefix(3) where Date() < end && !Task.isCancelled {
            guard let tab = browser.openBehind(url, in: windows[index].window) else { continue }
            let (page, isShut) = await load(tab, browser, until: end, isDoor: isDoor, words: words)
            browser.close(tab)
            // Almost nothing, after a door in another profile: the door is what explains it.
            guard isShut else { return (page.map(words) ?? 0 < some ? shut ?? page : page).map(Outcome.page) ?? .unavailable }
            shut = page ?? shut
        }
        return Task.isCancelled ? .unavailable : shut.map(Outcome.page) ?? .unavailable
    }

    /// Which window to ask first: the one with this site, then one with its family of sites, and one with a meeting in front last.
    static func order(_ tabs: [[URL]], active: [URL?], for url: URL) -> [Int] {
        func family(_ url: URL) -> String { (url.host?.lowercased() ?? "").split(separator: ".").suffix(2).joined(separator: ".") }
        func rank(_ index: Int) -> Int {
            if tabs[index].contains(where: { $0.host == url.host }) { return 0 }
            if isMeeting(active[index]) { return 3 }
            return tabs[index].contains { family($0) == family(url) } ? 1 : 2
        }
        return tabs.indices.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    private static func load(_ tab: NSAppleEventDescriptor, _ browser: Commands, until end: Date, isDoor: @Sendable (URL) -> Bool, words: @Sendable (Page) -> Int) async -> (page: Page?, isShut: Bool) {
        let start = Date()
        var last: Page?, count = 0, quiet = 0, shutSince: Date?
        while Date() < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(150))
            // A sign-in that solves itself passes by the door and leaves.
            if let place = browser.url(tab), isDoor(place) {
                let since = shutSince ?? Date()
                shutSince = since
                if -since.timeIntervalSinceNow > 1.5 { return (Page(html: "", url: place), true) }
                continue
            }
            shutSince = nil
            // Some pages never say that they ended: a video or a chat keeps them loading.
            let loaded = browser.isLoading(tab) == false
            guard !Task.isCancelled, loaded || -start.timeIntervalSinceNow > 3 else { continue }
            guard let page = browser.page(tab) else { continue }
            let now = words(page)
            // Half of a page has few words too. While it loads, only a lot of text that stopped growing is the page.
            if now >= plenty, loaded || now == count { return (page, false) }
            if now == door, count == door { return (page, true) }
            quiet = loaded && now == count ? quiet + 1 : 0
            last = page; count = now
            if quiet >= (now >= some ? 1 : 8) { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return (Task.isCancelled ? nil : last, false)
    }

    /// Letters: the least that is a page, and what no loading screen has.
    package static let some = 200
    private static let plenty = 1_500
    /// In place of the letters: this is only a page to sign in.
    package static let door = -1

    // MARK: Which page is it

    /// The same page, whatever the campaign marks and the place where it was scrolled to. A "#" that is a route is part of the page.
    package static func same(_ one: URL, _ other: URL) -> Bool { key(one) == key(other) }

    private static func key(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        if parts.fragment?.contains("/") != true, parts.fragment?.contains("=") != true { parts.fragment = nil }
        parts.queryItems = parts.queryItems?.filter { !$0.name.lowercased().hasPrefix("utm_") && !["fbclid", "gclid", "usp", "authuser"].contains($0.name.lowercased()) }.sorted { $0.name < $1.name }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return (parts.host ?? "").lowercased().replacing(/^www\./, with: "") + (parts.port.map { ":\($0)" } ?? "") + parts.path + "?" + (parts.query ?? "") + "#" + (parts.fragment ?? "")
    }

    package static func isMeeting(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == "meet.google.com" || host.hasSuffix("zoom.us") || host == "teams.microsoft.com" || host == "teams.live.com" || host.hasSuffix("whereby.com")
    }
}

/// A browser comes to the front by itself when a tab goes to an address. The app that was in front gets its place back at once.
@MainActor private final class FrontKeeper {
    private var observer: NSObjectProtocol?

    init(besides pid: pid_t) {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != pid else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == pid else { return }
            front.activate()
        }
    }

    func end() async {
        guard let observer else { return }
        self.observer = nil
        try? await Task.sleep(for: .milliseconds(250))
        NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
}

/// The few commands of the browser that are used here. They go to one process: more than one copy of it may be running.
private struct Commands: @unchecked Sendable {
    typealias Item = NSAppleEventDescriptor
    let pid: pid_t

    func permission(asking: Bool) -> OSStatus {
        guard let target = Item(processIdentifier: pid).aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, asking)
    }

    func windows() -> [Item] {
        let all = get(object("cwin", "indx", Item(descriptorType: Self.code("abso"), data: withUnsafeBytes(of: Self.code("all ")) { Data($0) }) ?? .null(), .null()))
        return list(all).filter { get(property("mode", of: $0))?.stringValue != "incognito" }
    }

    func tabs(_ window: Item) -> [(tab: Item, url: URL)] {
        let every = object("CrTb", "indx", Item(descriptorType: Self.code("abso"), data: withUnsafeBytes(of: Self.code("all ")) { Data($0) }) ?? .null(), window)
        let tabs = list(get(every)), urls = list(get(property("URL ", of: every)))
        guard tabs.count == urls.count else { return [] }
        return zip(tabs, urls).compactMap { tab, url in url.stringValue.flatMap(URL.init(string:)).map { (tab, $0) } }
    }

    func activeURL(_ window: Item) -> URL? { url(property("acTa", of: window)) }
    func url(_ tab: Item) -> URL? { get(property("URL ", of: tab))?.stringValue.flatMap(URL.init(string:)) }
    func isLoading(_ tab: Item) -> Bool? { get(property("ldng", of: tab))?.booleanValue }

    /// The tab that was in front goes back there before the new one goes anywhere.
    func openBehind(_ url: URL, in window: Item) -> Item? {
        guard let active = get(property("acTI", of: window)),
              let end = record([("kobj", window), ("kpos", Item(enumCode: Self.code("end ")))]).coerce(toDescriptorType: Self.code("insl")),
              let tab = send("core", "crel", [("kocl", Item(typeCode: Self.code("CrTb"))), ("insh", end)]) else { return nil }
        set(property("acTI", of: window), active)
        set(property("URL ", of: tab), Item(string: url.absoluteString))
        return tab
    }

    /// The words of the page and what marks them, from a copy that loads nothing. A <meta> can have 3 MB of switches of the site.
    static let look = """
    (()=>{const d=document.implementation.createHTMLDocument('').importNode(document.documentElement,true);\
    d.querySelectorAll('script,style,svg,link,template,noscript,iframe').forEach(e=>e.remove());\
    d.querySelectorAll('meta').forEach(e=>{if((e.content||'').length>2000)e.remove()});\
    return d.outerHTML.slice(0,6000000)})()
    """

    func page(_ tab: Item) -> MiniBoxBrowserPage.Page? {
        guard let html = run(Self.look, in: tab).text, !html.isEmpty, let url = url(tab) else { return nil }
        return .init(html: html, url: url)
    }

    /// Twelve is what the browser says when its menu does not allow it.
    func isLocked(_ window: Item) -> Bool { run("1", in: property("acTa", of: window)).error == 12 }

    private func run(_ script: String, in tab: Item) -> (text: String?, error: Int32) {
        let (reply, error) = ask("CrSu", "ExJa", [("----", tab), ("JvSc", Item(string: script))])
        return (reply?.paramDescriptor(forKeyword: Self.code("----"))?.stringValue, error)
    }

    func close(_ tab: Item) { _ = send("core", "delo", [("----", tab)], answers: false) }

    // MARK: Apple events

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
    private func list(_ item: Item?) -> [Item] { item.map { $0.numberOfItems > 0 && $0.descriptorType == Self.code("list") ? (1...$0.numberOfItems).compactMap($0.atIndex) : [] } ?? [] }
    private func get(_ item: Item) -> Item? { send("core", "getd", [("----", item)]) }
    private func set(_ item: Item, _ value: Item) { _ = send("core", "setd", [("----", item), ("data", value)], answers: false) }
    private func property(_ name: String, of item: Item) -> Item { object("prop", "prop", Item(typeCode: Self.code(name)), item) }

    private func record(_ fields: [(String, Item)]) -> Item {
        let record = Item.record()
        for (key, value) in fields { record.setDescriptor(value, forKeyword: Self.code(key)) }
        return record
    }

    private func object(_ kind: String, _ form: String, _ which: Item, _ container: Item) -> Item {
        record([("want", Item(typeCode: Self.code(kind))), ("form", Item(enumCode: Self.code(form))), ("seld", which), ("from", container)]).coerce(toDescriptorType: Self.code("obj ")) ?? .null()
    }

    /// Nil when it failed. A command with no answer gives an empty one.
    private func send(_ suite: String, _ name: String, _ fields: [(String, Item)], answers: Bool = true) -> Item? {
        let (reply, error) = ask(suite, name, fields)
        guard let reply, error == 0 else { return nil }
        return reply.paramDescriptor(forKeyword: Self.code("----")) ?? (answers ? nil : .null())
    }

    private func ask(_ suite: String, _ name: String, _ fields: [(String, Item)]) -> (Item?, error: Int32) {
        let event = Item(eventClass: Self.code(suite), eventID: Self.code(name), targetDescriptor: Item(processIdentifier: pid),
                         returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, value) in fields { event.setParam(value, forKeyword: Self.code(key)) }
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 4) else { return (nil, -1) }
        return (reply, reply.paramDescriptor(forKeyword: Self.code("errn"))?.int32Value ?? 0)
    }
}
