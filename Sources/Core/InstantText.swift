import Foundation

// Instant commands: simple things, such as “open Safari”, “volume up” or “what’s 15% of 80”, that Wingsuit does itself
// at once, without asking Claude. What is typed or said only counts as one when all of it is understood, word by word;
// anything else goes to Claude. This file reads the words, InstantParser.swift makes commands of them, and
// InstantCommand.swift says what the commands are.

/// The languages instant commands are understood in, and answered in.
enum InstantLanguage: String, CaseIterable, Equatable, Sendable {
    case english, french

    /// For what a language identifier such as “fr-CA” stands for. Anything but French is answered in English.
    init(identifier: String) {
        self = identifier.lowercased().hasPrefix("fr") ? .french : .english
    }
}

/// Lists of phrases, written with “|” or a new line between them.
enum InstantLists {
    /// Each phrase as its words.
    static func phrases(_ list: String) -> [[String]] {
        list.split { $0 == "|" || $0 == "\n" }.map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
    }

    /// How many words the longest of `phrases` that `keys` start with has; nil if they start with none of them.
    static func start(_ phrases: [[String]], of keys: some Collection<String>) -> Int? {
        phrases.filter { keys.starts(with: $0) }.map(\.count).max()
    }
}

/// One word of a request, as the instant commands compare it.
struct InstantWord: Equatable {
    /// What stands between a word and the one before it.
    enum Gap: Int, Comparable {
        /// A space, or nothing at all.
        case none
        /// A comma, a colon or a dash.
        case comma
        /// The end of a sentence, or a new line.
        case sentence

        static func < (one: Gap, other: Gap) -> Bool { one.rawValue < other.rawValue }
    }

    /// How it is compared: lowercase, and without accents, but where one decides (see `InstantText.key`). “What’s” is two words,
    /// “what” and “s”, and “l’écran” is “l” and “ecran”.
    var key: String
    /// Where it is in the text.
    var range: Range<String.Index>
    var gap: Gap = .none
    /// A web address, such as “example.com” or “https://example.com/a”. Its key is the address, as it was written.
    var isAddress = false
}

enum InstantText {
    /// Longer than this, a text is no simple command.
    static let longestText = 240
    static let mostWords = 40

    /// The words of `text`. Quotation marks and marks that say nothing are left out; a mark that means something, such as
    /// “(” or an emoji, is a word of its own, which no command has.
    static func words(of text: String) -> [InstantWord] {
        var reader = Reader(text: text)
        reader.read()
        return joined(split(reader.words))
    }

    // MARK: Reading

    private struct Reader {
        let text: String
        var words: [InstantWord] = []
        var gap = InstantWord.Gap.none

        init(text: String) {
            self.text = text
        }

        mutating func read() {
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                if character.isWhitespace {
                    if character.isNewline { gap = max(gap, .sentence) }
                    index = text.index(after: index)
                    continue
                }
                let end = text[index...].firstIndex(where: \.isWhitespace) ?? text.endIndex
                read(chunk: index..<end)
                index = end
            }
        }

        private mutating func add(_ key: String, _ range: Range<String.Index>, isAddress: Bool = false) {
            words.append(InstantWord(key: key, range: range, gap: words.isEmpty ? .none : gap, isAddress: isAddress))
            gap = .none
        }

        /// Reads what stands between two spaces.
        private mutating func read(chunk: Range<String.Index>) {
            if let (address, range) = InstantText.address(in: text, chunk) {
                add(address, range, isAddress: true)
                closeAfterAddress(range.upperBound..<chunk.upperBound)
                return
            }
            if text[chunk].contains("@") { return add(text[chunk].lowercased(), chunk) }    // an email address: no command has one
            // “Open Safari -- then mute”
            if text[chunk].count > 1, text[chunk].allSatisfy(InstantText.dashes.contains) {
                gap = max(gap, .comma)
                return
            }

            var index = chunk.lowerBound
            while index < chunk.upperBound {
                let character = text[index]
                let next = text.index(after: index)
                if InstantText.isPartOfWord(character) {
                    let end = endOfWord(from: index, in: chunk)
                    add(InstantText.key(text[index..<end]), index..<end)
                    index = end
                    continue
                }
                switch character {
                case ",", ":":
                    gap = max(gap, .comma)
                case ".":
                    // “St. John’s” is one place.
                    if gap == .none, let last = words.last?.key, InstantText.shortWords.contains(last) { break }
                    gap = max(gap, .sentence)
                case "!", "?", "…", ";", "。", "！", "？":
                    gap = max(gap, .sentence)
                case _ where InstantText.dashes.contains(character):
                    switch dash(at: index, in: chunk) {
                    case .minus: add("-", index..<next)
                    case .separates: gap = max(gap, .comma)
                    case .joins: break
                    case .unclear: add(InstantText.unclearDash, index..<next)
                    }
                case "%":
                    add("percent", index..<next)
                case "²":
                    add("squared", index..<next)
                case "³":
                    add("cubed", index..<next)
                case "°":
                    add("degrees", index..<next)
                case "&":
                    add("and", index..<next)
                case "+":
                    // “Disney+” is Disney; elsewhere it adds.
                    if index == chunk.lowerBound || !text[text.index(before: index)].isLetter { add("+", index..<next) }
                case "$", "€", "£", "¥":
                    add("$", index..<next)
                default:
                    if !InstantText.saysNothing(character) { add(String(character), index..<next) }
                }
                index = next
            }
        }

        /// What a dash does.
        private enum Dash {
            /// It takes away: “100 - 37”, “-5”, “5*-3”.
            case minus
            /// It holds two words together, as in “peux-tu” and “5-minute”.
            case joins
            /// It stands between two things: “open Safari - then mute”.
            case separates
            /// It could be more than one of them, as in “5x-3”. Left out, it would change what is said without a word.
            case unclear
        }

        private func dash(at index: String.Index, in chunk: Range<String.Index>) -> Dash {
            let next = text.index(after: index)
            let before = index > chunk.lowerBound ? text[text.index(before: index)] : nil
            let after = next < chunk.upperBound ? text[next] : nil
            if before == nil, after == nil {
                var other = next
                while other < text.endIndex, text[other] == " " { other = text.index(after: other) }
                guard startsNumber(at: other) else { return .separates }
                // “100 - 37”, “5 x - 3”; but in “volume - 50”, who knows.
                guard let last = words.last?.key else { return .minus }
                return InstantNumbers.digits(last) != nil || InstantText.beforeMinus.contains(last) ? .minus : .unclear
            }
            guard let after else { return before?.isLetter == true ? .separates : .unclear }
            if startsNumber(at: next) {
                guard let before else { return .minus }
                return (before.isASCII && before.isNumber) || ")(+*×/÷^=%²³√$€£¥".contains(before) || InstantText.dashes.contains(before)
                    ? .minus : .unclear
            }
            guard after.isLetter else { return .unclear }
            guard let before else { return .separates }
            return InstantText.isPartOfWord(before) ? .joins : .unclear
        }

        /// Whether a number, or something else that can be taken away, starts here: “5”, “(”, “$5”, “-5”.
        private func startsNumber(at index: String.Index) -> Bool {
            guard index < text.endIndex else { return false }
            let character = text[index]
            if character.isASCII && character.isNumber || "(√$€£¥".contains(character) { return true }
            let next = text.index(after: index)
            guard character == "." || InstantText.dashes.contains(character), next < text.endIndex else { return false }
            return text[next].isASCII && text[next].isNumber
        }

        /// The marks after an address: “.” ends the sentence, “,” separates.
        private mutating func closeAfterAddress(_ rest: Range<String.Index>) {
            for character in text[rest] {
                if ".!?…;".contains(character) { gap = max(gap, .sentence) }
                if ",:".contains(character) { gap = max(gap, .comma) }
            }
        }

        /// Letters and digits; marks between two of them that belong inside, as in “3.5”, “1,000”, “10:30” and “node.js”.
        private func endOfWord(from start: String.Index, in chunk: Range<String.Index>) -> String.Index {
            var index = start
            while index < chunk.upperBound {
                let character = text[index]
                let next = text.index(after: index)
                if InstantText.isPartOfWord(character) {
                    index = next
                    continue
                }
                guard index > start, next < chunk.upperBound, InstantText.isPartOfWord(text[next]) else { return index }
                switch character {
                case ".":
                    break
                case ",", ":":
                    guard text[text.index(before: index)].isNumber, text[next].isNumber else { return index }
                default:
                    return index
                }
                index = next
            }
            return index
        }
    }

    /// Dashes of every length, and the minus sign.
    private static let dashes: Set<Character> = ["-", "–", "—", "‑", "−"]
    /// The word that stands for a dash which may mean one thing or another: no command has it.
    static let unclearDash = "–"
    /// And the one for a number that may be two: no command has it either.
    static let unclearNumber = "?"
    /// A dash on its own is a minus sign after these, when a number follows, and after a number.
    private static let beforeMinus: Set<String> = [
        ")", "(", "percent", "squared", "cubed", "+", "-", "*", "×", "÷", "/", "^", "=", "√", "$",
        "x", "plus", "minus", "times", "over", "by", "of", "fois", "moins", "par", "sur", "de", "power", "puissance",
    ]

    /// Letters, and the digits 0 to 9. Not “²” or “½”, which would pass for digits.
    private static func isPartOfWord(_ character: Character) -> Bool {
        character.isLetter || (character.isASCII && character.isNumber)
    }

    /// How a word is compared: lowercase, without accents.
    static func key(_ word: Substring) -> String {
        let lowercase = word.lowercased()
        // Words for which the accent decides: “un dé” rolls, while “de” is “of”; “là” ends a sentence, as “la” never does; and
        // “résume” sums up, rather than going on with the music.
        switch lowercase {
        case "dé", "dés": return "dice"
        case "là": return "là"
        case "résume", "résumé", "résumes", "résumez": return "resumer"
        default: break
        }
        return lowercase.replacingOccurrences(of: "œ", with: "oe")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Words written short, with a period that doesn't end a sentence.
    private static let shortWords: Set<String> = ["st", "ste", "mt", "ft", "dr", "mr", "mrs", "ms", "ave", "blvd"]

    /// Quotation marks, and marks nobody sees, such as those that say which way text runs.
    private static func saysNothing(_ character: Character) -> Bool {
        if "\"“”„«»‹›'‘’`´#¿¡_".contains(character) { return true }
        return character.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .format, .control, .nonspacingMark, .enclosingMark: return true
            default: return false
            }
        }
    }

    // MARK: Words written differently

    /// Written as one word, these are the same as two.
    private static let oneWordForTwo: [String: [String]] = [
        "whats": ["what", "s"], "hows": ["how", "s"], "wheres": ["where", "s"], "whens": ["when", "s"], "whos": ["who", "s"],
        "todays": ["today", "s"], "lets": ["let", "s"], "dont": ["don", "t"], "cest": ["c", "est"], "jaimerais": ["j", "aimerais"],
        "fullscreen": ["full", "screen"], "darkmode": ["dark", "mode"], "lightmode": ["light", "mode"],
        "screensaver": ["screen", "saver"], "alot": ["a", "lot"], "abit": ["a", "bit"],
    ]
    /// And these two the same as one.
    private static let twoWordsForOne: [String: String] = [
        "wi fi": "wifi", "e mail": "email", "e mails": "emails", "screen shot": "screenshot", "un mute": "unmute",
        "mac book": "macbook", "lap top": "laptop",
    ]
    /// Units often written right after a number, as in “5min”.
    private static let unitsAfterNumbers: Set<String> = [
        "s", "sec", "secs", "min", "mins", "mn", "m", "h", "hr", "hrs", "km", "cm", "mm", "mi", "ft", "in", "yd", "kg", "g", "mg",
        "lb", "lbs", "oz", "l", "ml", "cl", "dl", "mph", "kmh", "kph", "am", "pm", "gb", "mb", "tb", "kb", "f", "c", "x",
    ]

    private static func split(_ words: [InstantWord]) -> [InstantWord] {
        words.flatMap { word -> [InstantWord] in
            guard !word.isAddress else { return [word] }
            if let parts = oneWordForTwo[word.key] {
                return parts.enumerated().map { index, key in InstantWord(key: key, range: word.range, gap: index == 0 ? word.gap : .none) }
            }
            // “5min”, “2h30”
            guard let first = word.key.first, first.isNumber, word.key.contains(where: \.isLetter) else { return [word] }
            var parts: [String] = []
            for character in word.key {
                if let last = parts.last?.last, last.isLetter == character.isLetter {
                    parts[parts.count - 1].append(character)
                } else {
                    parts.append(String(character))
                }
            }
            guard parts.count <= 4, parts.allSatisfy({ part in part.first?.isLetter == true ? unitsAfterNumbers.contains(part) : true })
            else { return [word] }
            return parts.enumerated().map { index, key in InstantWord(key: key, range: word.range, gap: index == 0 ? word.gap : .none) }
        }
    }

    private static func joined(_ words: [InstantWord]) -> [InstantWord] {
        var result: [InstantWord] = []
        for word in words {
            if let last = result.last, word.gap == .none, !last.isAddress, let one = twoWordsForOne[last.key + " " + word.key] {
                result[result.count - 1] = InstantWord(key: one, range: last.range.lowerBound..<word.range.upperBound, gap: last.gap)
            } else {
                result.append(word)
            }
        }
        return result
    }

    // MARK: Web addresses

    /// The ends of web addresses people use. Those that are also the ends of file names, such as .zip or .md, are left
    /// out: “open notes.md” is about a file.
    static let addressEnds: Set<String> = [
        "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "io", "ai", "co", "me", "tv", "fm", "gg", "xyz", "dev",
        "online", "site", "store", "shop", "tech", "cloud", "blog", "news", "live", "world", "life", "today", "space", "page",
        "art", "design", "games", "game", "studio", "media", "social", "chat", "link", "so", "to", "ly", "gl", "gle", "run",
        "ca", "quebec", "us", "uk", "fr", "be", "ch", "de", "at", "es", "it", "nl", "pt", "se", "no", "dk", "fi", "ie", "eu",
        "cz", "gr", "ro", "hu", "ua", "tr", "ru", "jp", "kr", "cn", "tw", "hk", "sg", "in", "au", "nz", "mx", "br", "ar",
        "cl", "za", "il", "ae", "ma", "tn", "sn", "ci", "is", "lu", "lt", "lv", "ee", "bg", "hr", "si", "sk", "museum",
    ]

    /// The web address `chunk` of `text` holds, as it was written, and where; nil if it is none. Only http and https.
    static func address(in text: String, _ chunk: Range<String.Index>) -> (address: String, range: Range<String.Index>)? {
        var start = chunk.lowerBound, end = chunk.upperBound
        while start < end, "\"“”'‘’«»([{<".contains(text[start]) { start = text.index(after: start) }
        while end > start, ".,;:!?…\"“”'‘’«»)]}>".contains(text[text.index(before: end)]) { end = text.index(before: end) }
        guard start < end else { return nil }
        let written = text[start..<end]
        var rest = written
        var hasScheme = false
        if let colon = written.range(of: "://") {
            guard ["http", "https"].contains(written[..<colon.lowerBound].lowercased()) else { return nil }
            rest = written[colon.upperBound...]
            hasScheme = true
        }
        let host = rest.prefix { !"/?#:".contains($0) }.lowercased()
        let afterHost = rest.dropFirst(host.count)
        if let mark = afterHost.first, mark == ":" {
            // A port: “localhost:3000”.
            let port = afterHost.dropFirst().prefix { $0.isNumber }
            guard (1...5).contains(port.count) else { return nil }
            let after = afterHost.dropFirst(1 + port.count)
            guard after.isEmpty || "/?#".contains(after.first ?? " ") else { return nil }
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let areWords = labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        }
        guard areWords else { return nil }
        if host == "localhost" {
            // On its own it could be any word; with a port or a path, it is an address.
            return hasScheme || !afterHost.isEmpty ? (String(written), start..<end) : nil
        }
        guard labels.count >= 2, let last = labels.last else { return nil }
        // “Safari.app” is an app, “something.vercel.app” is a site.
        let isKnown = addressEnds.contains(String(last)) || (last == "app" && labels.count >= 3)
        // Written out in full, any end will do, as long as it is one: “https://example.zip”.
        guard isKnown || (hasScheme && last.count >= 2 && last.allSatisfy(\.isLetter)) else { return nil }
        return (String(written), start..<end)
    }
}
