import Foundation

/// What has been said lately that the name of a model may be about. “Use haiku” may answer “What style would you like?”, “use Opus” may be for the
/// script Claude writes, and “change to haiku”, right after a sonnet, asks for another poem. What to make of it is in `InstantRules`.
///
/// Told by the words alone, it can be wrong. In doubt, Claude gets them: it asks, or says how to change the model.
struct ModelTalk: Equatable {
    /// Of models, Claude's or others.
    var isAboutModels = false
    /// Of something automatic, which “switch to Auto” may be about.
    var isAboutAuto = false
    /// Of something Claude writes, or has written.
    var isAboutWriting = false
    /// Of a poem or a story, and not of the models called that.
    var isAboutPoems = false
    /// Of kinds of sound files, one of which is Opus.
    var isAboutAudio = false
    /// Claude has asked something that can still be answered.
    var hasAsked = false
    /// What it has asked is open, or leaves a choice, so that a name alone may be the answer. “Should I rename them all?” isn't.
    var asksWhich = false
    /// The models Claude has told the user how to switch to: “you can say ‘switch to Opus’”. Whoever then does means that.
    var toldToSay: Set<String> = []
}

extension ModelTalk {
    /// - Parameters:
    ///   - exchange: what was said and shown since the user last asked Claude for something, their own words included.
    ///   - question: what Claude has asked (`questions`), for as long as it can be answered; nil otherwise.
    ///   - told: what Claude has said since.
    ///   - isIdle: nothing is going on. Then only what Claude asked counts, and not all that was said before.
    init(exchange: String, question: String?, told: String, isIdle: Bool, offered: [ModelOption]) {
        let families = InstantModels.families(offered)
        let said = Said(exchange, families)
        let asked = question.map { Said($0, families) }
        // “Sonnet 5.6. Want me to look something up?” – “Switch to Opus.” But “Should I use one of them?” is about what was said before.
        let isAsked = asked.map { $0.mayBeAboutModels || ($0.refersBack && said.isAboutModels) } ?? false
        isAboutModels = isAsked || (said.isAboutModels && !(isIdle && asked != nil))
        isAboutAuto = said.says(InstantModels.autoWords)
        isAboutPoems = said.isAboutPoems
        isAboutWriting = said.isAboutPoems || said.says(Said.writing)
        isAboutAudio = said.says(Said.audio)
        hasAsked = question != nil
        asksWhich = question?.split(whereSeparator: \.isNewline).contains { Said(String($0), families).asksWhich } ?? false
        toldToSay = Said(told, families).toldToSay
    }

    /// All that `reply` asks, a line for each question, but for “anything else?”. Also what isn't its last sentence: “Which codec should I use?”
    /// often comes before a list.
    static func questions(in reply: String) -> String {
        var questions: [Substring] = [], start = reply.startIndex, index = reply.startIndex
        while index < reply.endIndex {
            let next = reply.index(after: index)
            let isAsking = reply[index] == "?" || reply[index] == "？"
            // The period in “Opus 5.6” ends nothing.
            if reply[index].isNewline || isAsking || (".!。！…".contains(reply[index]) && (next == reply.endIndex || reply[next].isWhitespace)) {
                if isAsking { questions.append(reply[start..<next]) }
                start = next
            }
            index = next
        }
        return questions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { DoneNotice.question(in: $0) != nil }.joined(separator: "\n")
    }
}

/// A text, and what it speaks of.
private struct Said {
    let text: String
    let words: [InstantWord]
    let keys: [String]
    /// What the models go by: “opus”.
    let families: Set<String>

    init(_ text: String, _ families: Set<String>) {
        self.text = text
        self.families = families
        words = InstantText.words(of: text)
        keys = words.map(\.key)
    }

    func says(_ those: Set<String>) -> Bool { keys.contains(where: those.contains) }
    private func key(_ index: Int) -> String { keys.indices.contains(index) ? keys[index] : "" }

    // MARK: Models

    /// Others that models are chosen in, or compared with. These four may be something else.
    private static let others = InstantModels.aiNames.subtracting(["claude", "cursor", "ai", "poe"]).union(["llm", "llms", "chatbot", "chatbots"])
    /// “Open Claude”, “the Claude app”: the app or the site, and not calling Claude by its name.
    private static let beforeApp: Set<String> = ["open", "opening", "launch", "in", "into", "inside", "on", "to", "with", "using", "ask", "asks", "app", "ouvre", "ouvrir", "lance",
                                                 "dans", "sur", "avec", "a", "application", "appli"]
    private static let afterApp: Set<String> = ["app", "ai", "code", "desktop", "editor", "window", "tab", "chat", "website", "site", "page"]

    private var namesOther: Bool {
        keys.indices.contains { index in
            if Self.others.contains(keys[index]) || words[index].isAddress && ["claude.", "anthropic.", "openai.", "cursor.com"].contains(where: keys[index].contains) { return true }
            return ["claude", "cursor"].contains(keys[index]) && (Self.beforeApp.contains(key(index - 1)) || Self.afterApp.contains(key(index + 1)))
                || keys[index] == "lm" && key(index + 1) == "studio"
        }
    }

    /// “AI”, but not the one in “j’ai ouvert”.
    private var saysAI: Bool {
        keys.contains("ia") || keys.indices.contains { keys[$0] == "ai" && (text[words[$0].range] == "AI" || InstantModels.modelWords.contains(key($0 + 1))) }
    }

    /// The name of a poem, meant as one: “a haiku”, “two sonnets”, “my last haiku”, but not “the Haiku model” or “Haiku 5.5”.
    private func isPoem(_ index: Int) -> Bool {
        guard !isModel(index) else { return false }
        return !families.contains(keys[index]) || Self.beforePoem.contains(key(index - 1)) || key(index - 1).first?.isNumber == true
    }
    private func isModel(_ index: Int) -> Bool {
        // “Sonnet 18” is one of Shakespeare's.
        let next = key(index + 1), isVersion = next.first?.isNumber == true && (next.count == 1 || next.contains("."))
        return isVersion || InstantModels.modelWords.contains(next) || ["claude", "model", "modele"].contains(key(index - 1))
    }
    private static let beforePoem: Set<String> = [
        "a", "an", "the", "my", "your", "his", "her", "this", "that", "one", "two", "three", "four", "five", "six", "ten", "some", "another", "every", "each", "first", "second",
        "third", "last", "next", "new", "short", "little", "funny",
        "un", "une", "le", "la", "les", "l", "d", "de", "mon", "ma", "ton", "ta", "son", "ce", "cet", "cette", "deux", "trois", "quatre", "cinq", "dix", "autre", "premier",
        "dernier", "petit", "court",
    ]

    /// Where the names of models are, and which of them are also those of poems.
    private var names: [(index: Int, family: String)] {
        keys.indices.compactMap { index in
            let word = keys[index]
            if families.contains(word) { return (index, word) }
            return word.hasSuffix("s") && families.contains(String(word.dropLast())) ? (index, String(word.dropLast())) : nil
        }
    }

    /// Whether it speaks of models: by name, or by the word, where it can't be a 3D model or one for a letter.
    var isAboutModels: Bool {
        namesOther || names.contains { !InstantModels.poems.contains($0.family) || !isPoem($0.index) }
            || (says(InstantModels.modelWords) && (saysAI || keys.contains("claude")))
    }

    /// The same of a question, where the word alone is enough: “Which model?”, “Which version of Claude?”
    var mayBeAboutModels: Bool { isAboutModels || says(InstantModels.modelWords) || saysAI || keys.contains("claude") }

    /// Whether a question takes up what was said before it: “Which of them?”, “Should I use that one?”
    var refersBack: Bool { says(Self.pointing) }
    private static let pointing: Set<String> = [
        "it", "that", "this", "them", "these", "those", "one", "ones", "either", "neither", "both", "other", "another", "same",
        "ca", "cela", "celui", "celle", "ceux", "celles", "autre", "autres", "deux", "meme",
    ]

    // MARK: Poems, and other things written

    private static let poetry: Set<String> = [
        "poem", "poems", "poetry", "verse", "verses", "stanza", "stanzas", "rhyme", "rhymes", "rhyming", "limerick", "limericks", "ballad",
        "ode", "odes", "lyrics", "couplet", "couplets", "quatrain", "quatrains", "acrostic", "story", "stories", "tale", "tales",
        "acrostiche", "paroles", "poeme", "poemes", "poesie", "strophe", "strophes", "rime", "rimes", "ballade", "histoire", "histoires", "conte", "contes",
    ]
    static let writing: Set<String> = [
        "write", "writes", "writing", "written", "wrote", "rewrite", "compose",
        "ecris", "ecrire", "ecrivez", "ecrit", "ecrite", "ecriture", "reecris", "reecrire", "redige", "rediger", "composer",
    ]
    static let audio: Set<String> = ["codec", "codecs", "mp3", "aac", "flac", "ogg", "wav", "m4a", "webm", "bitrate"]

    /// A name alone, as in “change to haiku”, is a poem's as long as nothing speaks of models.
    var isAboutPoems: Bool {
        if says(Self.poetry) { return true }
        let poems = names.filter { InstantModels.poems.contains($0.family) }
        return poems.contains { isPoem($0.index) }
            || (!poems.isEmpty && poems.count == names.count && !says(InstantModels.modelWords) && !keys.contains("claude") && !namesOther && !poems.contains { isModel($0.index) })
    }

    // MARK: Questions

    /// Whether one question can be answered with a name. So can “Should I export it as MP3?”: “use Opus”.
    var asksWhich: Bool {
        if offersHelp { return false }
        if says(Self.anywhere) || says(Self.choosing) { return true }
        return keys.indices.contains { index in
            let before = key(index - 1)
            // “Is that what you wanted?” is a yes or a no.
            if ["what", "how"].contains(keys[index]) { return !["that", "this", "it", "is", "these", "those", "s"].contains(before) }
            if keys[index] == "qu" { return key(index + 1) == "est" && key(index + 2) == "ce" }
            return Self.atTheStart.contains(keys[index]) && (index == 0 || index == 1 && Self.beforeStart.contains(before))
        }
    }
    private static let anywhere: Set<String> = ["which", "whose", "or", "quel", "quels", "quelle", "quelles", "quoi", "lequel", "laquelle", "lesquels", "lesquelles", "ou", "combien"]
    private static let choosing: Set<String> = [
        "use", "using", "export", "convert", "set", "switch", "turn", "choose", "pick",
        "utilise", "utiliser", "exporte", "exporter", "convertir", "convertisse", "active", "activer", "choisir", "choisisse", "passe", "passer",
    ]
    /// “Should I tell you when it is done?” asks something else, and “add a comment” is English.
    private static let atTheStart: Set<String> = ["who", "where", "when", "comment", "que", "qui", "quand"]
    private static let beforeStart: Set<String> = ["and", "so", "ok", "okay", "to", "for", "from", "with", "et", "alors", "bon", "a", "de", "pour", "avec"]

    /// “What can I do for you?”, “How can I help?”: no name of anything is the answer to that.
    private var offersHelp: Bool {
        guard keys.prefix(3).contains(where: ["what", "how", "que", "qu", "comment", "quoi"].contains) else { return false }
        let asked = Array(keys.reversed().drop(while: Self.afterOffer.contains).reversed())
        return Self.offers.contains { asked.count >= $0.count && Array(asked.suffix($0.count)) == $0 }
    }
    private static let afterOffer: Set<String> = ["today", "now", "next", "then", "else", "with", "maintenant", "ensuite", "hui", "aujourd", "d", "autre", "de"]
    private static let offers = InstantLists.phrases("""
        i help|i help you|can i do|can i do for you|could i do for you|like to do|want to do|me to do|what s
        t aider|vous aider|puis je faire|je peux faire|faire pour toi|faire pour vous|tu faire|vous faire|je fasse|on fait
        """)

    // MARK: What Claude told the user to say

    /// The models in “you can say ‘switch to Opus’”, but not in “Should I switch to Opus in the script?”
    var toldToSay: Set<String> {
        var told: Set<String> = []
        for index in keys.indices where Self.switching.contains(keys[index]) {
            // “Say something like ‘switch to Opus’”. But “I clicked ‘Switch to Opus’” is about what is on the screen.
            guard Self.saying.contains(key(index - 1)) || isQuoted(index) && keys[max(0, index - 4)..<index].contains(where: Self.saying.contains) else { continue }
            for word in keys[index...].dropFirst().prefix(5) where families.contains(word) || word == "auto" { told.insert(word) }
        }
        return told
    }
    private static let switching: Set<String> = ["switch", "change", "use", "go", "passe", "passer", "reviens", "utilise", "bascule"]
    private static let saying: Set<String> = ["say", "saying", "type", "typing", "dis", "dire", "disant", "tape", "ecris"]

    /// Whether a quotation begins with that word.
    private func isQuoted(_ index: Int) -> Bool {
        let before = text[..<words[index].range.lowerBound].reversed().drop { $0 == "\u{00A0}" || $0 == "\u{202F}" || $0 == " " }
        return before.first.map { "“\"«‘".contains($0) } ?? false
    }
}
