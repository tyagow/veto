import Foundation
import Testing
@testable import PrismTool

/// A page on the internet can answer with the address of a router or of a program of this Mac. It never gets the request.
@Suite struct AuditRedirectTests {
    @Test func aRedirectToAPrivateAddressStopsBeforeTheRequest() throws {
        for address in ["http://127.0.0.1:4791/v1/ready", "http://192.168.0.1/reboot", "http://localhost:8000/", "http://printer.local/", "http://[::1]/", "file:///etc/hosts",
                        // The system reads these as addresses too: a dot at the end, and numbers in base 16.
                        "http://localhost./", "http://printer.local./", "http://0x7f.0.0.1/", "http://0x7f.1/", "http://127.0.0.0x1/"] {
            #expect(PublicRedirects.next(URLRequest(url: try #require(URL(string: address)))) == nil)
        }
        let page = URLRequest(url: try #require(URL(string: "https://www.example.com/page")))
        #expect(PublicRedirects.next(page) == page)
    }
}
