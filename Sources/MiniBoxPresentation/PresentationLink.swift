import MiniBoxCore
import SwiftUI

/// A text that is only a link to a Slack thread or to a YouTube video becomes what the link opens.
@MainActor
package enum PresentationLink {
    package static func isLink(_ text: String) -> Bool {
        MiniBoxSlackLink.isStandaloneLink(text) && MiniBoxSlackLink.parse(text) != nil || PrismYouTubeTranscriptFetcher.extractVideoID(from: text) != nil
    }

    /// The link itself when it cannot be read. Nil when nobody waits for it any more.
    package static func read(_ ingested: IngestedText, accent: Color? = nil, isWanted: @MainActor () -> Bool) async -> IngestedText? {
        do {
            let found: IngestedText
            if MiniBoxSlackLink.isStandaloneLink(ingested.text), let link = MiniBoxSlackLink.parse(ingested.text) {
                guard let token = MiniBoxSlackTokenStore.shared.currentToken() else {
                    askForSlack()
                    return ingested
                }
                ToastHUD.shared.show(title: L("Lendo thread do Slack…"), subtitle: link.channelID, symbolName: "bubble.left.and.bubble.right.fill",
                                     accent: accent ?? MiniBoxTheme.PlaceAccent.chat.color, duration: 3)
                let thread = try await MiniBoxSlackClient.fetchThread(for: link, token: token)
                found = IngestedText(text: thread.formattedForChat, sourceAppName: thread.sourceLabel, method: "Slack Thread")
            } else if let video = PrismYouTubeTranscriptFetcher.extractVideoID(from: ingested.text) {
                ToastHUD.shared.show(title: L("Lendo a legenda do YouTube…"), subtitle: video, symbolName: "play.rectangle.fill",
                                     accent: MiniBoxTheme.signalRed, duration: 3)
                let transcript = try await PrismYouTubeTranscriptFetcher.fetchTranscript(for: video)
                found = IngestedText(text: transcript.formattedForPrism, sourceAppName: transcript.author.map { "YouTube · \($0)" } ?? "YouTube",
                                     method: "YouTube Transcript")
            } else {
                return ingested
            }
            return isWanted() ? found : nil
        } catch {
            guard isWanted() else { return nil }
            ToastHUD.shared.show(title: L("Não consegui ler este link"), subtitle: error.localizedDescription, symbolName: "exclamationmark.triangle.fill",
                                 accent: MiniBoxTheme.signalAmber, duration: 4.5)
            return ingested
        }
    }

    private static func askForSlack() {
        ToastHUD.shared.show(title: L("Slack não conectado"), subtitle: L("Cole a sua chave em Configurações → Slack"), symbolName: "key.fill",
                             accent: MiniBoxTheme.signalAmber, actionTitle: L("Configurar Slack")) { MiniBoxSlackTokenStore.requestOpenSettings() }
    }
}
