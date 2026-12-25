import AVFoundation

/// The best voice installed on this Mac for a language. The Chat and the presentation use the same choice.
package enum SystemVoice {
    /// Novelty macOS system voices we avoid when automatically selecting the best offline voice.
    package static let novelties: Set<String> = [
        "Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles",
        "Cellos", "Deranged", "Eddy", "Flo", "Good News", "Grandma",
        "Grandpa", "Hysterical", "Jester", "Junior", "Kathy", "Organ",
        "Ralph", "Reed", "Rocko", "Sandy", "Shelley", "Superstar",
        "Trinoids", "Whisper", "Wobble", "Zarvox"
    ]

    package static func best(
        forLanguage languageCode: String,
        preferredIdentifier: String? = nil
    ) -> AVSpeechSynthesisVoice? {
        let normalizedTarget = languageCode.lowercased()
        let baseLang = String(normalizedTarget.split(separator: "-").first ?? Substring(normalizedTarget))

        if let preferredIdentifier,
           !preferredIdentifier.isEmpty,
           let preferred = AVSpeechSynthesisVoice(identifier: preferredIdentifier) {
            let prefBase = String(preferred.language.lowercased().split(separator: "-").first ?? "")
            if prefBase == baseLang || baseLang.isEmpty {
                return preferred
            }
        }

        let installed = AVSpeechSynthesisVoice.speechVoices()
        let exactMatches = installed.filter { $0.language.lowercased() == normalizedTarget }
        if let bestExact = pickHighestQuality(from: exactMatches) {
            return bestExact
        }

        let familyMatches = installed.filter { $0.language.lowercased().hasPrefix(baseLang) }
        if let bestFamily = pickHighestQuality(from: familyMatches) {
            return bestFamily
        }

        return AVSpeechSynthesisVoice(language: languageCode)
            ?? AVSpeechSynthesisVoice(language: "en-US")
            ?? installed.first
    }

    private static func pickHighestQuality(from voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        guard !voices.isEmpty else { return nil }
        let natural = voices.filter { !novelties.contains($0.name) }
        let pool = natural.isEmpty ? voices : natural

        return pool.sorted { lhs, rhs in
            let lRank = rank(lhs)
            let rRank = rank(rhs)
            if lRank != rRank { return lRank > rRank }

            let preferredNames = ["Samantha", "Ava", "Zoe", "Evan", "Luciana", "Felipe", "Joana", "Daniel"]
            let lFav = preferredNames.firstIndex(of: lhs.name) ?? Int.max
            let rFav = preferredNames.firstIndex(of: rhs.name) ?? Int.max
            if lFav != rFav { return lFav < rFav }

            return lhs.name < rhs.name
        }.first
    }

    package static func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
        switch voice.quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }
}
