import Foundation

// What the user says or types while Claude works on a request, and what it comes to: it stops Claude,
// answers the question on screen, or goes to Claude as part of the same request.

/// What something said or typed while Claude works comes to.
enum SaidWhileWorking: Equatable {
    case nothing
    /// “Stop”, “cancel”, “never mind” and the like, and nothing else: as the Stop button.
    case stop
    /// “Yes” or “go ahead”, to the question on screen.
    case allow
    /// “No” or “don’t”, to the question on screen.
    case dontAllow
    /// Nearly a yes, and nothing Claude doesn't know: “yes, send it”, when it asks to send something. That allows
    /// nothing, but it is no “no” either: the question stays, and the chat says how to answer it.
    case almostAllow
    /// Anything else: Claude takes it into account. A question on screen is not allowed then.
    case addition(String)

    /// `question`: what Claude asks, if its question is on screen. Without one, “yes” is no answer.
    static func of(_ words: String, question: String?) -> SaidWhileWorking {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .nothing }
        // First, as “no thanks” to a question is a no, and nothing more.
        if question != nil, let allowed = ApprovalPhrase.answer(in: words) { return allowed ? .allow : .dontAllow }
        if onlyStops(words) { return .stop }
        if let question, ApprovalPhrase.isAlmostYes(words, to: question) { return .almostAllow }
        return .addition(words)
    }

    /// How long a quiet ends listening after `words`, when they can mean nothing but to stop, such as “stop” or “arrête
    /// tout”: nobody should have to wait for the usual pause then. Nil: the usual pause. So also after “okay”, “no”,
    /// “cancel” or “wait”, which people say while they think of the rest, as in “okay… but change the subject first”.
    /// Claude gives way all the while, so that costs nothing.
    static func quietThatEnds(_ words: String) -> Double? {
        onlyStops(words) && fromStop(words) != nil ? 1.2 : nil
    }

    /// Whether `words` only say to stop, or never mind: “stop”, “cancel that”, “arrête tout”. “Stop the music” asks
    /// for something. And “wait” is how a correction often begins, as in “no, wait… the other one”: alone, it is for
    /// Claude as well.
    static func onlyStops(_ words: String) -> Bool {
        let keys = WakePhrase.words(in: words).map(\.key).filter { $0 != wait }
        let said = keys.joined(separator: " ")
        if WakePhrase.isOnlyStop(said) || WakePhrase.isNeverMind(said) { return true }
        // With a word that goes with stopping, such as “stop everything” or “stop, Claude”.
        let rest = keys.filter { !stopCompanions.contains($0) }
        return rest.count < keys.count && WakePhrase.isOnlyStop(rest.joined(separator: " "))
    }

    private static let wait = "wait"

    /// Words that go with “stop” without asking for anything more.
    private static let stopCompanions: Set<String> = [
        "everything", "there", "here", "right", "immediately", "claude", "wingsuit", "working",
        "tout", "toi", "vous", "la", "maintenant", "s'il", "s\u{2019}il", "te", "plait",
        "todo", "ya", "por", "favor", "alles", "sofort", "bitte", "tutto", "tudo", "agora",
    ]

    /// Whether `words`, which the user began to say while Claude was working, are about nothing any more now that it is
    /// done: “stop” or “wait”, or an answer to its question that was on screen then.
    static func cameTooLate(_ words: String, answersQuestion: Bool) -> Bool {
        let keys = WakePhrase.words(in: words).map(\.key)
        let onlyWaits = keys.contains(wait) && keys.allSatisfy { $0 == wait || WakePhrase.leadIns.contains($0) }
        return onlyWaits || onlyStops(words) || (answersQuestion && ApprovalPhrase.answer(in: words) != nil)
    }

    /// What was said, from “stop” on, if it begins with that or another word that means nothing else, as in “stop, that's
    /// wrong”; nil otherwise. After “Hey Wingsuit”, it isn't waited for the end of that: see `StopHeard`. A word that as often
    /// starts something to add, as in “cancel the second one”, stops Claude only when nothing else is said (`onlyStops`): it
    /// gives way meanwhile anyway.
    static func fromStop(_ words: String) -> Substring? {
        // Called once more, what follows counts: “use the… hey Wingsuit, stop”.
        let latest = WakePhrase.matches(in: words).last.map { WakePhrase.requestText(after: $0, in: words) } ?? words
        let all = WakePhrase.words(in: latest)
        let said = all.drop { WakePhrase.leadIns.contains($0.key) || beforeStop.contains($0.key) }
        guard all.count - said.count <= WakePhrase.mostLeadIns, let first = said.first, onlyMeansStop.contains(first.key) else { return nil }
        return latest[first.range.lowerBound...]
    }

    private static let onlyMeansStop: Set<String> = ["stop", "stopp", "halt", "arrete", "basta", "detente", "fermati"]
    /// These can come before it too, besides the words that may come first after “Hey Wingsuit”: “Claude, stop”, “wait, stop”.
    private static let beforeStop: Set<String> = [wait, "claude", "wingsuit"]
}

/// The ways to answer Claude's question out loud. Only the whole of what was said counts: “yes”, or “yes, go ahead”,
/// but not “yes, but to Sam instead”.
enum ApprovalPhrase {
    /// True for yes, false for no, nil for anything else.
    static func answer(in words: String) -> Bool? {
        let keys = keys(in: words)
        guard !keys.isEmpty, keys.count <= mostWords else { return nil }
        if isMadeUp(of: yes, keys) { return true }
        if isMadeUp(of: no, keys) { return false }
        return nil
    }

    /// Whether `words` are nearly a yes, and tell Claude nothing that isn't in its `question`: “sounds good”, “yes, send it to
    /// Sam”, or “send it”, to “Send this email to Sam”. “Yes, to Alex” tells it something, and so does “yes, but…”.
    static func isAlmostYes(_ words: String, to question: String) -> Bool {
        let keys = keys(in: words)
        guard !keys.contains(where: turnsItRound.contains) else { return false }
        let asked = self.keys(in: question).map(stem)
        if isMadeUp(of: yes + agrees, keys, passingOver: { addsNothing.contains($0) || asked.contains(stem($0)) }) { return true }
        // Without a yes, only what Claude asks to do says as much, as in “send it”: “to Sam” can mean to nobody else.
        guard let verb = asked.first else { return false }
        return isMadeUp(of: [[verb]], keys.map { stem($0) == verb ? verb : $0 }, passingOver: addsNothing.contains)
    }

    private static func keys(in words: String) -> [String] {
        WakePhrase.words(in: words).map { $0.key.replacingOccurrences(of: "\u{2019}", with: "'") }
    }

    /// Enough of a word to know it by in another form: “send” in “sending”, “envoyer” in “envoie” and “l'envoyer”.
    private static func stem(_ word: String) -> String {
        let parts = word.split(separator: "'", maxSplits: 1)
        return String((parts.count == 2 && parts[0].count <= 2 ? parts[1] : word[...]).prefix(4))
    }

    /// Longer than this, it says something else.
    private static let mostWords = 10

    /// Compared word by word, as the words of a transcript are: without regard to case and accents. In the languages
    /// Wingsuit listens in.
    static let yes: [[String]] = phrases("""
        yes, yeah, yep, yup, ok, okay, o k, sure, allow, allow it, go ahead, go for it, do it, please do, continue, proceed
        oui, ouais, vas-y, vasy, allez-y, d'accord, fais-le, fais ça, c'est bon
        sí, vale, claro, adelante, hazlo, de acuerdo
        ja, klar, mach das, mach es, in ordnung
        va bene, vai, fallo, d'accordo
        sim, pode, pode fazer, faz isso
        doe maar, ga je gang
        はい, うん, 네, 예, 응, 好, 好的, 是, 是的, 可以
        """)
    static let no: [[String]] = phrases("""
        no, nope, nah, not now, no way, don't, dont, do not, don't do it, don't do that, do not do it, do not do that
        don't allow, don't allow it, do not allow, do not allow it
        non, ne fais pas ça, ne le fais pas, fais pas ça, pas ça, pas maintenant, surtout pas
        no lo hagas, nein, nicht, non farlo, não, não faça isso, nee, niet doen
        いいえ, だめ, 아니요, 아니, 不, 不要, 不行, 别
        """)
    /// These can go with an answer, and are none by themselves.
    private static let polite: [[String]] = phrases("""
        please, thanks, thank you, merci, s'il te plaît, s'il vous plaît, por favor, gracias, bitte, danke
        per favore, grazie, obrigado, obrigada, graag, bedankt
        Claude, Wingsuit, hey, um, umm, uh, erm, hmm, oh, ah, well, euh, bon, pues
        """)

    /// These agree as well, but allow nothing: not all of them mean the same in every language, or every tone of voice.
    private static let agrees: [[String]] = phrases("""
        sounds good, looks good, good, great, fine, perfect, right, correct, absolutely, definitely, of course, go, please
        bien sûr, ça marche, bien, parfait, por supuesto, está bien, bueno, perfecto, natürlich, gut, genau, richtig
        certo, bene, perfetto, tudo bem, bem, perfeito, prima, goed
        """)
    /// Beside one of those, or a yes, these tell Claude nothing.
    private static let addsNothing: Set<String> = [
        "it", "this", "that", "these", "them", "the", "a", "i", "i'm", "me", "my", "we", "you", "your", "can", "may", "could", "should",
        "want", "said", "is", "it's", "that's", "all", "very", "now", "and", "then", "to",
        "le", "la", "les", "ca", "c'est", "tu", "vous", "je", "j'ai", "dit", "peux", "pouvez", "veux", "tout", "tres", "et",
        "lo", "los", "las", "el", "eso", "esto", "puedes", "quiero", "he", "dicho", "muy", "y",
        "es", "das", "die", "ist", "du", "ich", "kannst", "habe", "gesagt", "sehr", "und",
        "il", "li", "puoi", "voglio", "ho", "detto", "molto", "e",
        "o", "os", "as", "isso", "eu", "disse", "muito", "het", "dat", "kunt", "ik", "zei", "en",
    ]
    /// With one of these, it is no yes, or a yes with a “but”, also when the word is in the question.
    private static let turnsItRound: Set<String> = [
        "no", "not", "don't", "dont", "never", "but", "instead", "without", "except", "only",
        "non", "pas", "mais", "sans", "sauf", "seulement", "pero", "sin", "solo", "nunca", "nicht", "kein", "keine", "aber", "ohne", "nur",
        "senza", "nao", "mas", "sem", "niet", "geen", "maar", "zonder", "alleen",
    ]

    /// The phrases of a list, parted by commas and line breaks, each as the words of a transcript are compared.
    private static func phrases(_ list: String) -> [[String]] {
        list.split(whereSeparator: { $0 == "," || $0.isNewline }).map { WakePhrase.words(in: String($0)).map(\.key) }
            .filter { !$0.isEmpty }
    }

    /// Whether all of `keys` are phrases of `list`, one after another, at least one, perhaps with polite words around them,
    /// and with words that `passingOver` says don't count.
    private static func isMadeUp(of list: [[String]], _ keys: [String], passingOver: (String) -> Bool = { _ in false }) -> Bool {
        // How far the phrases can reach, word by word: with only polite words so far, and with an answer among them.
        var polites = [true] + Array(repeating: false, count: keys.count)
        var answers = Array(repeating: false, count: keys.count + 1)
        for start in keys.indices where polites[start] || answers[start] {
            func reaches(_ phrase: [String]) -> Int? {
                let end = start + phrase.count
                return end <= keys.count && Array(keys[start..<end]) == phrase ? end : nil
            }
            for end in list.compactMap(reaches) { answers[end] = true }
            for end in polite.compactMap(reaches) + (passingOver(keys[start]) ? [start + 1] : []) {
                if polites[start] { polites[end] = true }
                if answers[start] { answers[end] = true }
            }
        }
        return answers[keys.count]
    }
}

/// Whether Claude may go on, or gives way to the user, who is saying or typing something to it.
///
/// From when Wingsuit listens to the user until their words are known, and while they type in the chat, Claude starts
/// nothing on the Mac: an action it was about to start waits. If nothing comes of it, the action goes ahead as if nothing
/// had happened. In another app in the background, Claude goes on while they type: it has no need of their keyboard, and
/// hears what they have to say once they send it. Times are in seconds, on any clock that only goes forward.
struct Floor: Equatable {
    /// An action waits at most this long for someone who goes on talking or typing. Then Claude is told so instead.
    static let longestWait = 12.0
    /// Someone who pressed a key in the chat, or clicked in its text field, less than this long ago is still at it: they may
    /// be thinking how to put it.
    static let typingLingers = 12.0
    /// Someone who has just opened the chat with the shortcut may only be looking how Claude is doing.
    static let openingLingers = 5.0
    /// Someone who pressed the shortcut has something to say. By this much later, Wingsuit listens, or the chat has the keyboard.
    static let pressLingers = 0.6

    /// The user is talking to Wingsuit, or their last words are being worked out.
    private(set) var isTalking = false
    /// Words were made out.
    private(set) var hasWords = false
    /// When the user last pressed a key in the chat, or clicked in its text field; nil while it doesn't have the keyboard,
    /// and once what was typed has gone.
    private(set) var typedAt: Double?
    /// They have opened the chat, which has the keyboard, and done nothing in it since: perhaps only to see how Claude is doing.
    private(set) var onlyLooks = false
    private var pressedAt: Double?

    // MARK: Talking

    /// The shortcut was pressed, and it can't be told yet what for: holding it talks, and a tap opens the chat.
    mutating func shortcutPressed(at time: Double) {
        pressedAt = time
    }

    mutating func talkingBegan() {
        isTalking = true
    }

    /// What is heard so far; also starts it, as words can come in before the start of listening is told.
    mutating func heard(words: Bool) {
        isTalking = true
        if words { hasWords = true }
    }

    mutating func talkingEnded() {
        isTalking = false
        hasWords = false
    }

    // MARK: Typing

    /// The chat has the keyboard, or is about to get it, and the user did something in it.
    mutating func typed(at time: Double) {
        typedAt = max(typedAt ?? time, time)
        onlyLooks = false
    }

    /// The chat was opened with the shortcut, and nothing has been done in it yet.
    mutating func opened(at time: Double) {
        let looks = typedAt == nil || onlyLooks
        typed(at: time - (Self.typingLingers - Self.openingLingers))
        onlyLooks = looks
    }

    /// The chat no longer has the keyboard, or what was typed has gone to Claude, or the user has decided otherwise.
    mutating func typingEnded() {
        typedAt = nil
        onlyLooks = false
    }

    /// The user is in the chat's text field, however long ago they did something there: the keyboard is theirs.
    var isInTextField: Bool { typedAt != nil }

    /// They did something there only lately, and may still be at it.
    func isTyping(at now: Double) -> Bool {
        typedAt.map { now - $0 < Self.typingLingers } ?? false
    }

    // MARK: What it means for an action

    /// The user is saying or typing something at `now`, or about to. `sharesKeyboard`: what would wait needs the keyboard or the
    /// screen they have before them. What Claude does in another app in the background needs neither: only talking holds that up.
    func isTaken(at now: Double, sharesKeyboard: Bool = true) -> Bool {
        isTalking || (sharesKeyboard && isTyping(at: now)) || pressedAt.map { now - $0 < Self.pressLingers } ?? false
    }

    enum Verdict: Equatable {
        /// It waits: look again soon.
        case wait
        /// It goes ahead.
        case goAhead
        /// It has waited long enough, and there is something for Claude: it is not done, and Claude is told that the user
        /// is still at it.
        case tellClaude
    }

    /// What becomes at `now` of an action that waits since `since`, for `longest` at most.
    func verdict(waitingSince since: Double, now: Double, longest: Double = Floor.longestWait, sharesKeyboard: Bool = true) -> Verdict {
        guard isTaken(at: now, sharesKeyboard: sharesKeyboard) else { return .goAhead }
        if now - since < longest { return .wait }
        // Sound without any words may only be the room. Someone in the text field is there to say something.
        return hasWords || (!isTalking && isInTextField) ? .tellClaude : .goAhead
    }
}
