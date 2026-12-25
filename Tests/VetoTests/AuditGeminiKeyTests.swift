import Foundation
import Testing
@testable import MiniBoxCore

/// An address goes to caches, logs and error texts. A key does not travel in one.
@Suite struct AuditGeminiKeyTests {
    @Test func theKeyIsNotInTheAddress() throws {
        let request = try #require(MiniBoxModelCatalog.geminiModelsRequest(endpointURL: "https://generativelanguage.googleapis.com/v1beta", apiKey: "not-a-real-one"))
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models?pageSize=80")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "not-a-real-one")
    }
}
