import Foundation
import Network
import Testing
@testable import MiniBoxPrompt

@MainActor
@Suite("The door of the iPhone", .serialized)
struct PhoneDoorTests {
    /// The bytes as they are: URLSession would correct them.
    private func ask(_ port: UInt16, _ head: String) async throws -> String {
        let line = NWConnection(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: .tcp)
        line.start(queue: .global())
        defer { line.cancel() }
        line.send(content: Data((head + "\r\n\r\n").utf8), completion: .contentProcessed { _ in })
        return await withCheckedContinuation { done in
            line.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                done.resume(returning: String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")[0])
            }
        }
    }

    @Test("It stays closed until the person opens it")
    func closed() throws {
        let suite = "minibox.test.phone.\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = PhoneDesk()
        desk.follow(defaults)
        #expect(!desk.isOpen)
    }

    @Test("A page that points its own name here is refused, and so is a length that cannot be")
    func refusals() async throws {
        let desk = PhoneDesk(), port = UInt16.random(in: 42_000...48_000)
        desk.start(port: port)
        defer { desk.stop() }
        #expect(desk.isOpen)
        var first = ""
        for _ in 0..<40 where !first.contains("200") {
            first = try await ask(port, "GET /v1/ready HTTP/1.1\r\nHost: 127.0.0.1:\(port)")
            if !first.contains("200") { try await Task.sleep(for: .milliseconds(50)) }
        }
        #expect(first == "HTTP/1.1 200 OK")
        #expect(try await ask(port, "GET /v1/ready HTTP/1.1\r\nHost: pagina.exemplo:\(port)") == "HTTP/1.1 403 Forbidden")
        #expect(try await ask(port, "GET /v1/ready HTTP/1.1") == "HTTP/1.1 403 Forbidden")
        for length in ["-1", "-9223372036854775808", "99999999999", "99999999999999999999999", "x"] {
            #expect(try await ask(port, "POST /v1/open HTTP/1.1\r\nHost: localhost:\(port)\r\nContent-Length: \(length)") == "HTTP/1.1 400 Bad Request", "\(length)")
        }
        #expect(try await ask(port, "GET /v1/ready HTTP/1.1\r\nHost: localhost:\(port)") == "HTTP/1.1 200 OK", "it is still there")
    }

    @Test("The names of this Mac", arguments: [
        ("127.0.0.1:4791", true), ("LOCALHOST:4791", true), ("mac.tail1234.ts.net", true), ("mac.tail1234.ts.net:8443", true),
        ("127.0.0.1", false), ("127.0.0.1:80", false), ("ts.net.exemplo:4791", false), ("mac.ts.net.exemplo", false), ("exemplo:1:mac.ts.net", false), ("", false),
    ])
    func names(host: String, expected: Bool) { #expect(PhoneDesk.accepts(host: host, port: 4791) == expected) }
}
