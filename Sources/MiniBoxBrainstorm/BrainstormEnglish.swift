import Foundation

/// The commands in English, for the interface in English, where the help teaches these words. The ones in Portuguese go on working.
extension BrainstormCommand {
    static func english(_ all: [String]) -> BrainstormCommand? {
        let words = all.filter { !["please", "okay", "ok", "now", "veto", "the", "so", "well"].contains($0) }
        let text = words.joined(separator: " ")
        if let found = englishFixed[text] { return found }
        for (verbs, make) in englishPairs {
            for verb in verbs where text.hasPrefix(verb + " ") {
                if let which = englishWhich(text.dropFirst(verb.count + 1).split(separator: " ").map(String.init)) { return make(which) }
            }
        }
        // "Join the first and the second"
        if let verb = words.first, ["join", "combine", "merge", "mix"].contains(verb) {
            let sides = words.dropFirst().split(whereSeparator: { ["and", "with"].contains($0) }).map { englishWhich(Array($0)) }
            if sides.count == 2, let first = sides[0], let second = sides[1], first != second { return .join(first, second) }
        }
        return nil
    }

    /// "The second one", "option two", "this one". Nil when there is any other word.
    static func englishWhich(_ all: [String]) -> Which? {
        var words = all.filter { $0 != "the" }
        if let first = words.first, ["option", "number"].contains(first) { words.removeFirst() } else if words.count == 2, ["one", "option"].contains(words[1]) { words.removeLast() }
        guard words.count == 1 else { return nil }
        switch words[0] {
        case "1", "one", "first": return .number(1)
        case "2", "two", "second": return .number(2)
        case "3", "three", "third": return .number(3)
        case "last": return .last
        case "this", "that": return .this
        default: return nil
        }
    }

    /// The refusal first: "I do not want" has "want".
    private static let englishPairs: [([String], @Sendable (Which) -> BrainstormCommand)] = [
        (["i don t want", "i do not want", "don t want", "i don t like", "i do not like", "drop", "remove", "discard", "refuse"], { .refuse($0) }),
        (["hide", "put away", "close"], { .putAway($0) }),
        (["i want", "i choose", "i pick", "i like", "i ll take", "choose", "pick", "take", "go with", "let s go with"], { .choose($0) }),
        (["open", "show me more of", "show more of", "tell me more about", "explain", "expand"], { .open($0) }),
    ]

    private static let englishFixed: [String: BrainstormCommand] = {
        var all: [String: BrainstormCommand] = [:]
        func add(_ command: BrainstormCommand, _ phrases: String...) { for phrase in phrases { all[phrase] = command } }
        add(.more, "more options", "other options", "more ideas", "other ideas", "i want more options", "none", "none of them", "none of these")
        add(.undo, "undo", "undo it", "undo that", "go back", "back")
        add(.redo, "redo", "redo it")
        add(.stop, "stop", "stop talking", "stop searching", "wait", "cancel")
        add(.mute, "stop listening", "turn off microphone", "mute", "pause")
        add(.clear, "clear table", "clear all", "clear screen", "close options")
        add(.showPlan, "plan", "show plan", "show me plan", "open plan", "see plan")
        add(.showTalk, "conversation", "show conversation", "open conversation", "show chat", "open chat", "chat")
        add(.voiceOn, "turn on voice", "voice on", "talk to me", "speak out loud")
        add(.voiceOff, "turn off voice", "voice off", "no voice")
        add(.showFolder, "open folder", "open folder in finder", "open in finder", "show in finder", "open this folder")
        add(.hideDrawing, "close drawing", "hide drawing", "remove drawing", "close diagram", "hide diagram")
        add(.tidy, "tidy windows", "tidy up windows", "tidy screen", "arrange windows")
        add(.hidePlan, "hide plan", "put away plan")
        add(.finish, "close plan", "finish plan", "plan is ready", "plan is done")
        add(.copyPlan, "copy plan", "copy all")
        add(.savePlan, "save plan", "save to file", "save to a file")
        add(.seeScreen, "look at my screen", "look at screen", "see my screen", "read my screen", "look at this window", "look here")
        add(.useCopy, "use what i copied", "use copied text", "paste what i copied", "read what i copied", "look at what i copied")
        add(.help, "help", "what can i say", "what are commands", "commands")
        add(.close, "close studio", "close brainstorm", "finish", "you can close", "close everything")
        return all
    }()
}
