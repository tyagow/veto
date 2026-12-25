import Foundation
import Testing
@testable import PrismTool

/// The words of a video are kept in a second file. Deleting the conversation takes them from there too.
@MainActor @Suite struct AuditDeletedVideoTests {
    @Test func deletingAConversationForgetsItsVideo() {
        let root = FileManager.default.temporaryDirectory.appending(path: "audit-video-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PrismSessionStore(rootDirectory: root)
        var forgotten: [String] = []
        store.forgetVideo = { forgotten.append($0) }
        let video = PrismSessionRecord(title: "V", sourceAppName: "YouTube", captureMethod: "Link",
                                       sourceText: "# V\nURL: https://www.youtube.com/watch?v=abc-DEF_123\n\nwords")
        let plain = PrismSessionRecord(title: "P", sourceAppName: "Mail", captureMethod: "Link", sourceText: "no video here")
        store.saveSession(video)
        store.saveSession(plain)
        store.deleteSession(id: plain.id)
        #expect(forgotten.isEmpty)
        store.deleteSession(id: video.id)
        #expect(forgotten == ["abc-DEF_123"])
    }
}
