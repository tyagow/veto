import Foundation

// Two inventions that use only words of the text: a denied fact told as true, and what one person did given to another.
// The check in Portuguese does not have them. Both need a sentence of the text that says the contrary, almost word for word.

extension EnglishGrounding {
    /// A part of a sentence with its own verb.
    struct Clause: Sendable {
        var words: [Word] = []
        /// Where the subject is, when the clause has only "it" or "they": the clause before, or the sentences just before it.
        var subject: [Word] = []
        /// The whole sentence that it is in.
        var sentence: Range<Int> = 0..<0
        var isQuestion = false, isLimited = false, isWish = false

        var main: Set<String> { Set(words.filter(EnglishGrounding.counts).map { EnglishWords.root($0.plain) }) }
        var isDenied: Bool { words.contains(where: \.isNegation) }

        /// What tells one thing from another of the same kind: "Plan" is "a", "Option" is "2", "March" is "3". `main` has none of it.
        var picks: [String: Set<String>] {
            var out: [String: Set<String>] = [:]
            for (index, word) in words.enumerated() {
                if !word.number.isEmpty { out[EnglishWords.root(word.plain), default: []].insert(word.number) }
                if EnglishGrounding.orders.contains(word.plain) { out["", default: []].insert(word.plain) }
                if index > 0, word.text.count == 1, word.isCapital, word.plain != "i", !word.isStart { out[EnglishWords.root(words[index - 1].plain), default: []].insert(word.plain) }
            }
            return out
        }

        /// "Plan B" beside "Plan A". A mark that only one of the two has says nothing.
        func speaksOfAnother(than other: Clause) -> Bool {
            let theirs = other.picks
            return picks.contains { label, marks in theirs[label].map(marks.isDisjoint) == true }
        }
    }

    private static let orders: Set<String> = ["first", "second", "third", "last", "next", "other", "another"]

    private static func counts(_ word: Word) -> Bool { word.plain.count >= 2 && !word.isNegation && !EnglishWords.grammar.contains(word.plain) }
    private static let breaks: Set<String> = ["but", "because", "while", "although", "though", "so", "which", "since", "whereas", "when", "if"]
    private static let pronouns: Set<String> = ["it", "they", "he", "she", "this", "these", "that"]

    private static let repairs: Set<String> = ["fixed", "solved", "resolved", "repaired", "corrected", "patched", "changed", "updated", "now"]

    static func clauses(_ words: [Word]) -> [Clause] {
        var out: [Clause] = [], now = Clause(), first = 0
        func close() { if !now.words.isEmpty { out.append(now) }; now = Clause() }
        for word in words {
            if word.endsSentenceBefore {
                close()
                let isQuestion = word.before.contains("?"), isLimited = out[first...].contains { $0.words.contains { EnglishWords.limits.contains($0.plain) } }
                let isWish = out[first...].contains { $0.words.contains { ["if", "whether", "unless", "once", "until"].contains($0.plain) } }
                for i in out.indices[first...] { out[i].sentence = first..<out.count; out[i].isQuestion = isQuestion; out[i].isLimited = isLimited; out[i].isWish = isQuestion || isWish }
                first = out.count
            } else if word.before.contains(where: { ",;:()–—".contains($0) }) || breaks.contains(word.plain) || word.plain == "and" && now.words.count > 3 {
                close()
            }
            if !word.plain.isEmpty { now.words.append(word) }
        }
        for i in out.indices.dropFirst() where out[i].words.prefix(2).contains(where: { pronouns.contains($0.plain) }) {
            if out[i].sentence == out[i - 1].sentence { out[i].subject = out[i - 1].words; continue }
            // "Fix: I patched the token. It has not been deployed." A new line starts another subject.
            var place = i
            while place > 0, i - place < 5, out[place].words[0].before.contains("\n") == false { place -= 1; out[i].subject += out[place].words }
        }
        return out
    }

    /// False when the text says the contrary. Only for a whole sentence: a label such as "Fine for cancellation" states nothing.
    func holdsClaims(_ text: String) -> Bool {
        guard isEnglish else { return true }
        return Self.clauses(Self.words(text)).allSatisfy { $0.isQuestion || !isDenied($0) && !isSwapped($0) }
    }

    /// "The contract includes a fine" when the text says that it does not.
    private func isDenied(_ claim: Clause) -> Bool {
        let main = claim.main
        guard main.count >= 2, !claim.isDenied, !claim.words.contains(where: { EnglishWords.limits.contains($0.plain) || EnglishWords.modals.contains($0.plain) }) else { return false }
        return clauses.indices.contains { index in
            let clause = clauses[index]
            guard !clause.isQuestion, !clause.isLimited, !claim.speaksOfAnother(than: clause), let no = clause.words.firstIndex(where: \.isNegation),
                  !clause.words.contains(where: { EnglishWords.modals.contains($0.plain) }) else { return false }
            let after = clause.words[(no + 1)...].filter(Self.counts).map { EnglishWords.root($0.plain) }
            // What follows the "not" has to be said whole: "does not run on Sundays" does not deny "runs".
            guard let denied = after.first, Set(after).isSubset(of: main), main.isSubset(of: clause.main.union(names(beside: clause))) else { return false }
            guard !isRepaired(after: index, main) else { return false }
            // An order ("Approve the budget") and an aim ("to approve") do not say that it was done.
            if let place = claim.words.firstIndex(where: { EnglishWords.root($0.plain) == denied }), place == 0 || claim.words[place - 1].plain == "to" { return false }
            // Another sentence may say it: "In March the board approved the budget."
            return !clauses.contains { other in
                // "If you want me to merge and deploy" does not say that it was done.
                guard !other.isDenied, !other.isWish, !other.words.contains(where: { EnglishWords.modals.contains($0.plain) }), other.main.contains(denied) else { return false }
                if other.main.intersection(main).count >= 2 || other.main.isSubset(of: main) && other.words.count >= 3 { return true }
                // "Now it works" may speak of the same thing. "But it grew in Mexico" speaks of another place.
                return other.words.contains { Self.pronouns.contains($0.plain) } && !other.words.contains { $0.isCapital && !$0.isStart && !main.contains(EnglishWords.root($0.plain)) && !EnglishWords.isOrdinary($0.plain) }
            }
        }
    }

    /// "The login does not work in Safari. I fixed it." In another paragraph it has to be about the same thing.
    private func isRepaired(after index: Int, _ main: Set<String>) -> Bool {
        var isSameParagraph = true
        for clause in clauses[(index + 1)...].prefix(8) {
            if clause.words[0].before.contains("\n") { isSameParagraph = false }
            guard !clause.isDenied, !clause.isWish, clause.words.contains(where: { Self.repairs.contains($0.plain) }) else { continue }
            if isSameParagraph || !clause.main.isDisjoint(with: main) || clause.words.contains(where: { Self.pronouns.contains($0.plain) }) { return true }
        }
        return false
    }

    /// The subject may be outside the clause: "The landlord, Mr. Whitcombe, will not renew the lease."
    private func names(beside clause: Clause) -> Set<String> {
        let hasOwn = clause.words.first.map { $0.isCapital && !$0.isStart } == true
        let subject = !clause.subject.isEmpty || hasOwn ? clause.subject : clauses[clause.sentence].flatMap(\.words).filter(\.isCapital)
        return Set(subject.filter(Self.counts).map { EnglishWords.root($0.plain) })
    }

    /// "Marina approved the budget" when the text says that Bruno did, and never says it of Marina.
    private func isSwapped(_ claim: Clause) -> Bool {
        guard !claim.isDenied, let (verb, actors) = Self.deeds(claim.words).first, !actors.isEmpty else { return false }
        guard !clauses.contains(where: { Self.isEcho($0, of: actors) }) else { return false }
        let objects = claim.main.subtracting(actors.map(EnglishWords.root)).subtracting([verb])
        var hasOther = false
        for clause in clauses where clause.main.contains(verb) {
            let deeds = Self.deeds(clause.words).filter { $0.verb == verb }, sentence = clauses[clause.sentence]
            // Said without a name, or in a way that this does not understand: nothing is sure.
            guard let deed = deeds.first, !deed.actors.isEmpty, deed.actors.isDisjoint(with: actors) else { return false }
            // The same person may be in the sentence with another role. With a verb of their own they did another thing.
            if sentence.contains(where: { $0.words.contains { actors.contains($0.plain) } }),
               !sentence.contains(where: { Self.deeds($0.words).contains { $0.verb != verb && !$0.actors.isDisjoint(with: actors) } }) { return false }
            let said = sentence.reduce(into: Set<String>()) { $0.formUnion($1.main) }
            if objects.isEmpty || objects.count(where: said.contains) * 2 >= objects.count { hasOther = true }
        }
        return hasOther
    }

    /// "Disney did the same in June" and "Orbe did too": the verb is in another sentence, so what they did is not sure.
    private static func isEcho(_ clause: Clause, of actors: Set<String>) -> Bool {
        !clause.isDenied && clause.words.contains { ["did", "does", "do", "has", "have"].contains($0.plain) } && clause.words.contains { actors.contains($0.plain) }
            && !clause.words.contains { !$0.isCapital && counts($0) }
    }

    private static let helpers: Set<String> = ["has", "have", "had", "will", "already", "also", "just", "then", "still"]

    /// "Ana and Bruno approved" and "approved by Ana": the verb, and the names that do it.
    private static func deeds(_ words: [Word]) -> [(verb: String, actors: Set<String>)] {
        words.indices.compactMap { index in
            let word = words[index]
            guard counts(word), !word.isCapital, word.plain.hasSuffix("ed") || word.plain.hasSuffix("s") || EnglishWords.irregular[word.plain] != nil else { return nil }
            var actors = Set<String>()
            if let by = words[(index + 1)...].prefix(5).firstIndex(where: { $0.plain == "by" }) {
                actors = Set(words[(by + 1)...].prefix(while: \.isCapital).filter(isActor).map(\.plain))
            } else {
                var place = index - 1
                while place >= 0, helpers.contains(words[place].plain) { place -= 1 }
                while place >= 0, isActor(words[place]) || !actors.isEmpty && words[place].plain == "and" { if words[place].isCapital { actors.insert(words[place].plain) }; place -= 1 }
            }
            return (EnglishWords.root(word.plain), actors)
        }
    }

    private static func isActor(_ word: Word) -> Bool {
        word.isCapital && word.plain.count >= 3 && (EnglishWords.names.contains(word.plain) || !EnglishWords.isOrdinary(word.plain) && !(word.isStart && word.plain.hasSuffix("s")))
    }
}
