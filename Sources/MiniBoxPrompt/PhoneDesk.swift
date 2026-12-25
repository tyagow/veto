import Foundation
import MiniBoxCore
import MiniBoxPresentation
import Network
import VetoReading

/// What the iPhone puts on the screen of this Mac.
public struct PhoneItem: Sendable {
    public var name: String
    public var text: String
    public var picture: Data?
    /// What the person wants to know about it.
    public var ask: String?
}

/// The conclusion that the iPhone showed stays with the reading on this Mac, in the name of where it came from.
/// Without it the list of readings had only the first line of the screen.
public enum PhoneMark {
    private static let start = "iPhone: ", limit = 150

    static func write(_ essence: VetoEssence) -> String {
        let facts = essence.points.prefix(2).map { point in
            let line = point.line.trimmingCharacters(in: .whitespacesAndNewlines), big = point.big.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.isEmpty ? big : big + ": " + line
        }.filter { !$0.isEmpty }
        // The second fact only comes when it fits.
        let words = facts.reduce("") { $0.isEmpty ? $1 : $0.count + $1.count > limit ? $0 : $0 + (".!?".contains($0.last ?? " ") ? " " : ". ") + $1 }
        return words.isEmpty ? "iPhone" : start + words
    }

    /// Nil when it is the name of another place.
    public static func read(_ name: String) -> String? {
        name.hasPrefix(start) && name.count > start.count ? String(name.dropFirst(start.count)) : nil
    }
}

/// Reads for the iPhone. It listens on this Mac only; Tailscale brings the iPhone to it.
/// Any reader of `PromptBrain` can answer: the AI of this Mac, a program with a subscription or a saved key.
@MainActor
public final class PhoneDesk {
    public static let port: UInt16 = 4791
    /// Off until the person turns it on in Ajustes: any program of this Mac could ask it, without a password.
    public nonisolated static let isOnKey = "veto.phone.isOn"
    public static let shared = PhoneDesk()
    private var listener: NWListener?
    private var isWanted = false
    /// Swapped in tests.
    var read: @Sendable (VetoInput, @escaping @Sendable (VetoNews) -> Void) async -> Void = { await PhoneDesk.answer($0, send: $1) }

    /// Shows it here. `isQuiet`: no window, because the microphone is open and the display may be shared.
    public var onOpen: (@MainActor (PhoneItem, _ isQuiet: Bool) -> Void)?
    var isInCall: @MainActor () -> Bool = { PresentationVoice.microphoneIsOpen() }

    public init() {}

    /// Opens or closes the door, as the person chose.
    public func follow(_ defaults: UserDefaults = .standard) { defaults.bool(forKey: Self.isOnKey) ? start() : stop() }
    var isOpen: Bool { listener != nil }

    /// The names this Mac has for itself, and the one that Tailscale gives it: `tailscale serve` hands the request over with that name.
    /// A page that makes its own name point here still says its own name.
    nonisolated static func accepts(host: String?, port: UInt16) -> Bool {
        guard let host = host?.lowercased() else { return false }
        if ["127.0.0.1:\(port)", "localhost:\(port)"].contains(host) { return true }
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count <= 2 && parts[0].hasSuffix(".ts.net") && parts.dropFirst().allSatisfy { UInt16($0) != nil }
    }

    public func start(port: UInt16 = PhoneDesk.port) {
        isWanted = true
        guard listener == nil else { return }
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        options.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: options) else { return }
        self.listener = listener
        let read = read
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global(qos: .userInitiated))
            Task.detached { await PhoneLine(connection, port: port).serve(read: read) { [weak self] in await self?.open($0) ?? .away } }
        }
        listener.stateUpdateHandler = { [weak self] state in
            // The other copy of the app still has the port, or the Mac woke up: try again.
            guard case .failed = state else { return }
            Task { @MainActor in
                self?.listener?.cancel(); self?.listener = nil
                try? await Task.sleep(for: .seconds(5))
                if self?.isWanted == true { self?.start(port: port) }
            }
        }
        listener.start(queue: .global(qos: .userInitiated))
    }

    public func stop() { isWanted = false; listener?.cancel(); listener = nil }

    /// The iPhone has its answer at once. The page may take seconds.
    private func open(_ input: VetoInput) -> VetoOnMac {
        guard let onOpen else { return .away }
        let isQuiet = isInCall()
        Task {
            var (input, name, _) = await Self.whole(input)
            if input.text.isEmpty, let jpeg = input.jpeg { input.text = await VetoWords.inside(jpeg) }
            if name == "iPhone", let first = input.text.split(separator: "\n").first(where: { $0.count > 12 }) { name = String(first.prefix(60)) }
            onOpen(PhoneItem(name: name, text: input.text, picture: input.jpeg, ask: input.ask), isQuiet)
        }
        return isQuiet ? .kept : .open
    }

    /// The whole page when there is a link that can be read.
    private nonisolated static func whole(_ input: VetoInput) async -> (input: VetoInput, name: String, source: String) {
        var input = input
        guard input.text.isEmpty, let link = input.link, let page = await PhoneReadings.page(link) else { return (input, "iPhone", "Tela") }
        input.text = page.text
        return (input, page.title.isEmpty ? URL(string: link)?.host() ?? "iPhone" : page.title, "Página inteira")
    }

    /// The module of the iPhone has only the Portuguese words.
    private nonisolated static var noPoints: String {
        InterfaceLanguage.current == .english ? "It answered with no points." : VetoReaderError.empty.words
    }

    nonisolated static func answer(_ input: VetoInput, keeps: Bool = true, send: @escaping @Sendable (VetoNews) -> Void) async {
        let brain = await PromptBrain.named(input.reader)
        var (input, _, source) = await whole(input)
        let picture = input.jpeg
        if !input.text.isEmpty { input.jpeg = nil }
        // The AI of this Mac answers three times sooner to words than to a picture, and not every other reader has eyes.
        if let jpeg = input.jpeg, brain == .here || !brain.seesPictures {
            let words = await VetoWords.inside(jpeg)
            if words.split(whereSeparator: \.isWhitespace).count >= 25 || !brain.seesPictures { input.text = words; input.jpeg = nil }
        }
        send(VetoNews(source: source, reader: brain.name))
        do {
            let text = input.text
            let raw = try await brain.complete(VetoPrompt.system + InterfaceLanguage.current.answerRule, VetoPrompt.user(text: text, link: input.link, hasImage: input.jpeg != nil, ask: input.ask), input.jpeg) { partial in
                if let essence = VetoEssence.parse(partial)?.grounded(in: text) { send(VetoNews(essence: essence)) }
            }
            guard let essence = VetoEssence.parse(raw)?.grounded(in: text), !essence.points.isEmpty else { return send(VetoNews(problem: noPoints)) }
            send(VetoNews(essence: essence))
            if keeps { await PhoneReadings.keep(name: PhoneMark.write(essence), text: text, picture: picture) }
        } catch { send(VetoNews(problem: brain.name + ": " + ((error as? LocalizedError)?.errorDescription ?? L("não respondeu.")))) }
    }
}

/// One request of the iPhone.
private actor PhoneLine {
    private static let largest = 40_000_000
    private let connection: NWConnection
    private let port: UInt16
    init(_ connection: NWConnection, port: UInt16) { self.connection = connection; self.port = port }

    func serve(read: @escaping @Sendable (VetoInput, @escaping @Sendable (VetoNews) -> Void) async -> Void, open: @Sendable (VetoInput) async -> VetoOnMac) async {
        defer { connection.cancel() }
        guard let ask = await receive() else { return }
        // A page open in a browser of this Mac says where it is from. The iPhone does not.
        guard ask.headers["origin"] == nil, PhoneDesk.accepts(host: ask.headers["host"], port: port) else { return await finish("403 Forbidden") }
        switch (ask.method, ask.path) {
        case ("GET", "/v1/ready"): await finish("200 OK", body: Data("{}".utf8))
        case ("GET", "/v1/readers"):
            let readers = await PromptBrain.all().map { VetoMacReader(id: $0.id, name: $0.name, group: $0.group) }
            await finish("200 OK", body: (try? JSONEncoder().encode(readers)) ?? Data())
        case ("POST", "/v1/open"):
            guard let input = try? JSONDecoder().decode(VetoInput.self, from: ask.body) else { return await finish("400 Bad Request") }
            switch await open(input) {
            case .open: await finish("200 OK")
            case .kept: await finish("202 Accepted")
            case .away: await finish("503 Service Unavailable")
            }
        case ("POST", "/v1/read"):
            guard let input = try? JSONDecoder().decode(VetoInput.self, from: ask.body) else { return await finish("400 Bad Request") }
            await send(Data("HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8))
            let (lines, line) = AsyncStream<VetoNews>.makeStream()
            let work = Task { await read(input) { line.yield($0) }; line.finish() }
            var last: VetoNews?
            for await news in lines where news != last {
                last = news
                // The iPhone closed the card: the reader stops too.
                guard let data = try? JSONEncoder().encode(news), await send(data + Data("\n".utf8)) else { work.cancel(); return }
            }
            await send(nil)
        default: await finish("404 Not Found")
        }
    }

    private func finish(_ status: String, body: Data = Data()) async {
        await send(Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body)
        await send(nil)
    }

    @discardableResult private func send(_ data: Data?) async -> Bool {
        await withCheckedContinuation { done in
            connection.send(content: data, contentContext: data == nil ? .finalMessage : .defaultMessage, isComplete: data == nil, completion: .contentProcessed { done.resume(returning: $0 == nil) })
        }
    }

    private struct Ask { var method: String, path: String, headers: [String: String], body: Data }

    private func receive() async -> Ask? {
        var data = Data(), head: (Ask, start: Int, length: Int)?
        while data.count < Self.largest {
            if head == nil, let end = data.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
                guard first.count >= 2 else { return nil }
                let pairs = lines.dropFirst().compactMap { line in line.firstIndex(of: ":").map { (line[..<$0].lowercased(), line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces)) } }
                let headers = Dictionary(pairs, uniquingKeysWith: { $1 })
                let length = headers["content-length"].map { Int($0) ?? -1 } ?? 0
                guard (0..<Self.largest).contains(length) else { await finish("400 Bad Request"); return nil }
                head = (Ask(method: String(first[0]), path: String(first[1]), headers: headers, body: Data()), end.upperBound, length)
            }
            if let (ask, start, length) = head, data.count - start >= length {
                var ask = ask
                ask.body = Data(data[start..<start + length])
                return ask
            }
            let piece: Data? = await withCheckedContinuation { done in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { piece, _, _, _ in done.resume(returning: piece) }
            }
            guard let piece, !piece.isEmpty else { return nil }
            data += piece
        }
        return nil
    }
}
