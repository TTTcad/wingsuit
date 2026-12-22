import Foundation

/// Finds “Hey Wingsuit” in what speech recognition heard, and what was said after it.
///
/// Words are compared whole, without regard to case, accents or punctuation: a greeting
/// (“hey”, or the way recognition may write it, or one in another language) straight followed
/// by the name, which recognition may also write as “wing suit”, “wing-suit”, “wings suit”
/// or “wing suite”; and, after “hey” only, “wingsuits” or “wing suits”. “Wingsuit” alone does
/// not count, nor inside another word.
///
/// Someone calling Wingsuit starts with the words: they count only where they begin what is said
/// (see `Match.beginsWhatIsSaid`). Elsewhere they are talk about wingsuit flying, as in “parapente
/// et wingsuit dans les Alpes”, or about the app, as in “it's OK, Wingsuit will handle it”.
enum WakePhrase {
    /// A word of a transcript.
    struct Word: Equatable {
        /// How it is compared: lowercase, without accents.
        var key: String
        /// Where it is in the transcript.
        var range: Range<String.Index>
    }

    /// One time the words were said in a transcript.
    struct Match: Equatable {
        /// From the start of the greeting to the end of the name.
        var range: Range<String.Index>
        /// Where the greeting is among the transcript's words.
        var firstWord: Int
        /// Where the first word after the name is among them.
        var wordAfter: Int
        /// The words begin what is said, so they call Wingsuit: they come first in the transcript, or first after
        /// a pause or the end of a sentence, perhaps after a word or two like “um”. See `begins(at:in:text:startsMidway:)`.
        var beginsWhatIsSaid: Bool
        /// The greeting was “play”: see `misheardGreeting`.
        var isMisheard = false
        /// It was, and what has come after the name so far doesn't tell what was meant. When nothing more comes for this
        /// long, in seconds, the user has called Wingsuit.
        var secondsOfDoubt: Double?
        var isDoubtful: Bool { secondsOfDoubt != nil }
    }

    /// When “play” counts as the greeting it may have been.
    enum Misheard {
        /// Never. Whoever talks to Wingsuit already may well ask it to play something.
        case never
        /// Unless what comes after the name is something to play.
        case unlessPlayed
        /// Whatever comes after it: the user has called Wingsuit that way.
        case always
    }

    /// What comes before the name: “hey” and what recognition makes of it, also in French, Spanish,
    /// German, Dutch, the Scandinavian languages and Italian. Compared without accents: “hé” is “he”.
    static let greetings: Set<String> = ["hey", "hay", "hi", "he", "eh", "ey", "et", "ok", "okay", "oye", "hallo", "hej", "ehi"]
    /// What recognition on this Mac makes of “hey” with some voices, often to the very end, as in “Play Wingsuit open Safari”
    /// (recorded with made-up voices). It counts only where it begins what is said, and before the name itself, not
    /// its plural. As it can also mean just that, what comes after the name decides, or that nothing does.
    static let misheardGreeting = "play"
    /// What comes after the name when something is to be played, as in “play wingsuit videos” or “play wingsuit on YouTube”.
    static let playables: Set<String> = [
        "video", "videos", "vid", "vids", "clip", "clips", "footage", "movie", "movies", "film", "films", "documentary", "documentaries",
        "trailer", "trailers", "episode", "episodes", "stream", "streams", "podcast", "podcasts", "music", "song", "songs", "soundtrack",
        "playlist", "playlists", "album", "track", "tracks", "game", "games", "simulator", "race", "races", "racing", "flying", "flight",
        "flights", "jump", "jumps", "jumping", "by",
    ]
    /// The same after “on” and “for”, and perhaps “the” or “my”: “on YouTube” is where something is played, “on my desktop” isn't.
    static let playedOn: Set<String> = [
        "youtube", "spotify", "netflix", "hulu", "disney", "prime", "vimeo", "twitch", "tiktok", "soundcloud", "apple", "steam", "roblox", "tv",
        "television", "ps4", "ps5", "playstation", "xbox", "switch", "nintendo", "repeat", "loop", "shuffle", "speaker", "speakers", "headphones",
        "homepod", "stereo", "big", "phone", "ipad", "iphone",
    ]
    static let playedFor: Set<String> = ["me", "us", "him", "her", "them", "everyone", "everybody", "kids", "children", "fun"]
    private static let articles: Set<String> = ["the", "my", "a", "an", "our", "your", "this", "that"]
    /// Without another word for this long after “play Wingsuit”, in seconds, the user has called Wingsuit. In recordings, the
    /// next word of “play wingsuit videos” came 0.43 seconds after the name at the latest...
    static let secondsToBeSure = 0.6
    /// ...and recognition can write only the start of a word at first, such as “foot” for “footage”, for up to 0.59 seconds.
    static let secondsForAWord = 1.0
    /// The only greeting the name may follow as “wingsuits” or “wing suits”: after the others, as in “he wingsuits
    /// off the cliffs” or “hay wingsuits en la tienda”, that is the sport.
    static let greetingBeforePlural = "hey"

    /// Marks after which a new sentence begins, and so may the words: the end of one, a mark that opens a Spanish
    /// question or exclamation, a line break, or the mark of a pause after which recognition began again from
    /// nothing (see `SpokenText`).
    static let sentenceBreaks: Set<Character> = [".", "!", "?", "…", "¿", "¡", "。", "！", "？", "\n", SpokenText.pauseMark]
    /// At most this many of `fillersBefore` may come between such a beginning and the words.
    static let mostFillersBefore = 2

    /// The words of `text`: runs of letters and digits, with apostrophes inside them, as in “what's”.
    static func words(in text: String) -> [Word] {
        var words: [Word] = []
        var start: String.Index?
        var index = text.startIndex
        func close(at end: String.Index) {
            guard var first = start else { return }
            start = nil
            var last = end
            // An apostrophe belongs to a word only between letters.
            while first < last, isApostrophe(text[first]) { first = text.index(after: first) }
            while last > first, isApostrophe(text[text.index(before: last)]) { last = text.index(before: last) }
            guard first < last else { return }
            let key = text[first..<last].folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            words.append(Word(key: key, range: first..<last))
        }
        while index < text.endIndex {
            let character = text[index]
            if character.isLetter || character.isNumber || isApostrophe(character) {
                if start == nil { start = index }
            } else {
                close(at: index)
            }
            index = text.index(after: index)
        }
        close(at: text.endIndex)
        return words
    }

    /// Every time the words were said in `text`, in order, wherever they are; each says whether it begins what is said.
    /// - Parameter startsMidway: `text` starts in the middle of what was being said, as recognition that started over
    ///   does (see `WakeGate.startsMidway`): its first words begin nothing.
    /// - Parameter misheard: when “play” counts as a greeting, too.
    static func matches(in text: String, startsMidway: Bool = false, misheard: Misheard = .never) -> [Match] {
        let words = words(in: text)
        var found: [Match] = []
        var index = 0
        while index < words.count {
            let greeting = words[index].key
            let isMisheard = greeting == misheardGreeting && misheard != .never
            let length = greetings.contains(greeting) || isMisheard ? nameLength(in: words, at: index + 1, after: greeting) : 0
            let after = index + 1 + length
            let begins = length > 0 && begins(at: index, in: words, text: text, startsMidway: startsMidway)
            let meaning = isMisheard && length > 0 ? meaning(ofNameFollowedBy: words[after...]) : .called
            if length > 0, !isMisheard || (begins && (meaning != .played || misheard == .always)) {
                let doubt = meaning == .undecided ? (after < words.count ? secondsForAWord : secondsToBeSure) : nil
                found.append(Match(range: words[index].range.lowerBound..<words[after - 1].range.upperBound,
                                   firstWord: index, wordAfter: after, beginsWhatIsSaid: begins, isMisheard: isMisheard, secondsOfDoubt: doubt))
                index = after
            } else {
                index += 1
            }
        }
        return found
    }

    /// The first time the words were said where they begin what is said: the user called Wingsuit there.
    static func firstMatch(in text: String, startsMidway: Bool = false, misheard: Misheard = .never) -> Match? {
        matches(in: text, startsMidway: startsMidway, misheard: misheard).first(where: \.beginsWhatIsSaid)
    }

    /// What was said after the user called Wingsuit in `text` (see `firstMatch`), or nil if they did not.
    /// It starts with its first word, after the comma or the space in between. When the words were said
    /// twice in a row, as people do when they are not sure they were heard, it is what follows the second.
    static func request(in text: String, startsMidway: Bool = false) -> String? {
        guard let match = firstMatch(in: text, startsMidway: startsMidway) else { return nil }
        return requestText(after: match, in: text)
    }

    /// The same, after the last time the words were said, as in “Hey Wingsuit, what's the… hey Wingsuit, stop”.
    /// Once the user has called Wingsuit, the words said again further on call it again, wherever they are.
    static func requestAfterLast(in text: String, startsMidway: Bool = false) -> String? {
        let all = matches(in: text, startsMidway: startsMidway)
        guard let first = all.firstIndex(where: \.beginsWhatIsSaid), let match = all[first...].last else { return nil }
        return requestText(after: match, in: text)
    }

    /// A request as it is shown and sent: its first word starts with a capital, as a sentence does,
    /// unless it is written with capitals of its own, like “iPhone”.
    static func tidied(_ request: String) -> String {
        guard let first = words(in: request).first else { return request }
        let word = request[first.range]
        guard word == word.lowercased(), let letter = word.first, letter.isLetter else { return request }
        let start = first.range.lowerBound
        return request.replacingCharacters(in: start..<request.index(after: start), with: String(letter).uppercased())
    }

    // MARK: “Hey Wingsuit, stop”

    /// What was said after the words while Claude works.
    enum StopIntent: Equatable {
        /// “Stop”, or the like: Claude is stopped.
        case stop
        /// Nothing yet that tells, such as nothing at all, or only “please”.
        case undecided
        /// Something else, which is not acted on.
        case other
    }

    /// Words that mean “stop”: in English, French, Spanish, Portuguese, German and Italian.
    /// “Arrête” is “arrete” here, as accents do not count.
    static let stopWords: Set<String> = ["stop", "stopp", "cancel", "quit", "halt", "wait", "nevermind",
                                         "arrete", "annule", "basta", "para", "pare", "detente", "fermati"]
    /// Words that may come first, as in “please stop” or “can you stop”. Never one that turns it round, like “don't”.
    static let leadIns: Set<String> = ["please", "ok", "okay", "oh", "no", "just", "now", "um", "uh", "can", "could", "would", "will", "you"]
    /// At most this many of them.
    static let mostLeadIns = 4

    /// Whether `request`, what was said after the words, asks Claude to stop: it starts with a word
    /// for that, or with “never mind”, perhaps after a few words like “please”. What follows does
    /// not matter, as in “stop, that's wrong”.
    static func stopIntent(of request: String) -> StopIntent {
        let keys = words(in: request).map(\.key)
        var index = 0
        while index < keys.count, index < mostLeadIns, leadIns.contains(keys[index]) { index += 1 }
        guard index < keys.count else { return .undecided }
        if stopWords.contains(keys[index]) { return .stop }
        if keys[index] == "never" {
            guard index + 1 < keys.count else { return .undecided }
            return keys[index + 1] == "mind" ? .stop : .other
        }
        return .other
    }

    /// Words that may go with a word for “stop” without asking for anything more, as in “stop it”, “cancel that”
    /// or “arrête ça”.
    private static let stopFillers: Set<String> = ["never", "mind", "it", "that", "this", "ca"]

    /// Whether `request` only says to stop, as “stop”, “cancel that” or “never mind” do. “Stop the music”
    /// asks for something. Whether there is something to ask Claude depends on when it is said: see `asksNothing`.
    static func isOnlyStop(_ request: String) -> Bool {
        let keys = words(in: request).map(\.key)
        guard !keys.isEmpty, keys.count <= mostLeadIns + 2, stopIntent(of: request) == .stop else { return false }
        return keys.allSatisfy { stopWords.contains($0) || leadIns.contains($0) || stopFillers.contains($0) }
    }

    /// “Stop” counts when said this soon after the words while Claude works, in seconds...
    static let secondsForStopWord = 3.0
    /// ...or up to this much later, while the user is still talking then: words are made out a moment after they are said.
    static let moreSecondsForStopWord = 1.0

    /// Until when “stop” is waited for, on the same clock, once the words were heard at `heardAt` while Claude
    /// works. `talkingUntil`: until when the user may still be talking, judging from the speech-like sound heard last.
    static func stopWordDeadline(heardAt: Double, talkingUntil: Double?) -> Double {
        let usual = heardAt + secondsForStopWord
        return min(max(usual, talkingUntil ?? -.infinity), usual + moreSecondsForStopWord)
    }

    // MARK: Nothing to ask

    /// Ways of saying “never mind” in the languages Wingsuit listens in, word by word, compared as the words of a
    /// transcript are: “olvídalo” is “olvidalo”. Only wording that can mean nothing else: “cancel it” or “stop it”
    /// can be about what Claude has just done.
    static let neverMindPhrases: [[String]] = [
        ["never", "mind"], ["nevermind"], ["forget", "it"], ["forget", "about", "it"], ["forget", "that"],
        ["no", "thanks"], ["no", "thank", "you"],
        ["laisse", "tomber"], ["oublie"], ["oublie", "ca"], ["non", "merci"],
        ["olvidalo"], ["dejalo"], ["no", "importa"], ["no", "gracias"],
        ["esquece"], ["esquece", "isso"], ["deixa", "pra", "la"], ["deixa", "para", "la"], ["nao", "importa"],
        ["vergiss", "es"], ["vergiss", "das"], ["nein", "danke"],
        ["lascia", "perdere"], ["lascia", "stare"], ["non", "importa"], ["fa", "niente"], ["no", "grazie"],
        ["laat", "maar"], ["laat", "maar", "zitten"], ["vergeet", "het"], ["nee", "dank", "je"], ["nee", "bedankt"],
    ]
    /// Words that may come before, as in “oh, never mind”...
    static let neverMindLeadIns: Set<String> = ["oh", "ah", "um", "uh", "ok", "okay", "no", "nah", "actually", "well", "hmm",
                                                "bon", "pues", "ach", "allora", "nee"]
    /// ...or after, as in “never mind then”.
    static let neverMindEndings: Set<String> = ["then", "thanks", "please", "alors", "entonces", "dann", "allora", "dan"]

    /// Whether `request` only says “never mind”, or the like: there is nothing to ask Claude, however listening began.
    static func isNeverMind(_ request: String) -> Bool {
        let keys = words(in: request).map(\.key)
        var start = 0
        while true {
            for phrase in neverMindPhrases where keys.count >= start + phrase.count
                && Array(keys[start..<start + phrase.count]) == phrase
                && keys[(start + phrase.count)...].allSatisfy(neverMindEndings.contains) {
                return true
            }
            guard start < keys.count, start < mostLeadIns, neverMindLeadIns.contains(keys[start]) else { return false }
            start += 1
        }
    }

    /// “Hey Wingsuit, stop” heard this soon after Claude finished, in seconds, was meant to stop it.
    static let stopTooLate = 3.0

    /// Whether what was said, `request`, has nothing to ask Claude: “never mind”, or the like; or only “stop”,
    /// said after the words too late to stop Claude, as listening began `secondsAfterTurn` after it finished.
    /// Otherwise “stop it” or “cancel that” go to Claude, which knows what they are about, such as music it
    /// has just put on.
    /// - Parameters:
    ///   - saidWords: the user said “Hey Wingsuit” first.
    ///   - secondsAfterTurn: how long after Claude last finished listening began; nil if it never did.
    static func asksNothing(_ request: String, saidWords: Bool, secondsAfterTurn: Double?) -> Bool {
        if isNeverMind(request) { return true }
        guard saidWords, let seconds = secondsAfterTurn, seconds >= 0, seconds < stopTooLate else { return false }
        return isOnlyStop(request)
    }

    /// Words that may come before the words without being part of what is said, as in “um, hey Wingsuit” or
    /// “okay, hey Wingsuit”; also in French and Spanish.
    static let fillersBefore: Set<String> = ["um", "uh", "oh", "ah", "so", "and", "erm", "hmm", "well", "ok", "okay",
                                             "hey", "hi", "hello", "euh", "bon", "alors", "pues", "bueno"]

    /// What follows the words when `text` starts with them, as it may when the user calls Wingsuit out of
    /// habit while it already listens: after a press of the shortcut, or right after a reply. Nil when it
    /// does not start with them.
    static func afterLeadingWords(in text: String) -> String? {
        guard let match = firstMatch(in: text) else { return nil }
        let before = words(in: text).prefix(match.firstWord).map(\.key)
        guard before.count <= mostFillersBefore, before.allSatisfy(fillersBefore.contains) else { return nil }
        return requestText(after: match, in: text)
    }

    // MARK: Languages

    /// Whether the words can be made out in a language, given as an identifier such as “fr” or “sr-Latn”: in
    /// those written in the Latin alphabet. Recognition writes Japanese, Chinese, Korean and the like in their
    /// own scripts, without the spaces between words that the words are found by.
    static func canBeHeard(inLanguage identifier: String) -> Bool {
        guard let script = Locale.Language(identifier: identifier).script?.identifier else { return true }
        return script == "Latn"
    }

    // MARK: Helpers

    private enum Meaning { case called, played, undecided }

    /// What “play Wingsuit” means, by the words after it: is something to be played, or has “hey” been misheard?
    private static func meaning(ofNameFollowedBy rest: ArraySlice<Word>) -> Meaning {
        guard var word = rest.first?.key else { return .undecided }
        var playing = playables, isLast = rest.count == 1
        if word == "on" || word == "for" {
            playing = word == "on" ? playedOn : playedFor
            let further = rest.dropFirst().drop { articles.contains($0.key) }
            guard let deciding = further.first?.key else { return .undecided }
            word = deciding
            isLast = further.count == 1
        }
        if playing.contains(word) { return .played }
        // The last word may be only the start of one yet.
        return isLast && playing.contains { $0.hasPrefix(word) } ? .undecided : .called
    }

    /// How many words the name takes up from `index`, after `greeting`: 1 or 2, or 0 if it is not there.
    private static func nameLength(in words: [Word], at index: Int, after greeting: String) -> Int {
        guard index < words.count else { return 0 }
        let pluralCounts = greeting == greetingBeforePlural
        let first = words[index].key
        if first == "wingsuit" || first == "wingsuite" || (first == "wingsuits" && pluralCounts) { return 1 }
        guard first == "wing" || first == "wings", index + 1 < words.count else { return 0 }
        let second = words[index + 1].key
        return second == "suit" || second == "suite" || (second == "suits" && pluralCounts) ? 2 : 0
    }

    /// Whether words[`index`] begins what is said in `text`: it is the first word, or the first after a sentence break,
    /// with at most `mostFillersBefore` words like “um” in between. With `startsMidway`, the transcript's first word
    /// begins nothing, as it is wherever recognition happened to start.
    private static func begins(at index: Int, in words: [Word], text: String, startsMidway: Bool) -> Bool {
        var first = index
        while true {
            let gapStart = first > 0 ? words[first - 1].range.upperBound : text.startIndex
            if text[gapStart..<words[first].range.lowerBound].contains(where: sentenceBreaks.contains) { return true }
            guard first > 0 else { return !startsMidway }
            guard index - first < mostFillersBefore, fillersBefore.contains(words[first - 1].key) else { return false }
            first -= 1
        }
    }

    /// What was said after the words at `match`, one of the `matches` in `text`, as `request` gives it.
    static func requestText(after match: Match, in text: String) -> String {
        var rest = String(text[match.range.upperBound...]).trimmingLeadingSeparators()
        // Heard as “play” once, it may well be again.
        while let again = firstMatch(in: rest, misheard: match.isMisheard ? .unlessPlayed : .never), again.firstWord == 0 {
            rest = String(rest[again.range.upperBound...]).trimmingLeadingSeparators()
        }
        // The mark of a pause is a space in what was said. A line break is the user's own: they said “new line”.
        return rest.replacingOccurrences(of: String(SpokenText.pauseMark), with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isApostrophe(_ character: Character) -> Bool {
        character == "'" || character == "\u{2019}"
    }
}

private extension String {
    /// Without the spaces and punctuation at its start, such as the comma after “Hey Wingsuit”.
    /// Marks that open something, like “¿” or a quotation mark, stay.
    func trimmingLeadingSeparators() -> String {
        let opening: Set<Character> = ["¿", "¡", "\"", "“", "‘", "'", "«", "(", "[", "{"]
        return String(drop { $0.isWhitespace || ($0.isPunctuation && !opening.contains($0)) })
    }
}
