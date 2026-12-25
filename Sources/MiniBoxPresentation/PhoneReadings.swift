import Foundation

/// What the iPhone borrows from this Mac: pages opened the way the Mac opens them, and one history for both.
package enum PhoneReadings {
    /// The whole text behind a link: a public page, GitHub and Slack with what this Mac has. It never touches the browser. Nil when it cannot be read: then the picture is used.
    package static func page(_ link: String) async -> (title: String, text: String)? {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme ?? ""), case .page(let page) = await LinkedPage.read(url, usesBrowser: false) else { return nil }
        return (page.title, page.text)
    }

    /// Opening it on the Mac makes the full reading.
    @MainActor package static func keep(name: String, text: String, picture: Data?) {
        PresentationHistory.shared.save(PresentationRecord(source: PresentationSource(kind: .screen, name: name, text: text, image: picture)))
    }
}
