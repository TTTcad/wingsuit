import Foundation

/// What instant commands are read by, besides the words themselves.
struct InstantContext {
    var apps = InstantApps.none
    /// The Claude models to choose from.
    var models = ModelCatalog.choices(listed: [], auto: .fallback)
    /// Where the user is, such as “CA”: shops have a site for each country, and holidays differ.
    var region = "US"
    /// The language to answer in when the words don't tell, as “volume 30” doesn't.
    var language = InstantLanguage.english
    /// How the user's Mac writes numbers and dates in each language.
    var locale: (InstantLanguage) -> Locale = { Locale(identifier: $0 == .french ? "fr_FR" : "en_US") }
    /// The words were said rather than typed, and recognition may have written a short command wrong: see `InstantMisheard`.
    var isSpoken = false
    /// What was done right here just before, if that is what “undo that” and “close it” are about now: see `InstantAfterwards`.
    var justDone: InstantJustDone?

    func numbers(_ language: InstantLanguage) -> InstantNumberFormat {
        InstantNumberFormat(locale: locale(language), language: language)
    }
}

/// Tells whether a request is, as a whole, something simple Wingsuit does itself, and what.
///
/// Every word must be understood, and the words must come to one thing only: anything left over, or in doubt, is for
/// Claude. A wrong instant action is worse than a slower right one.
enum InstantParser {
    static func parse(_ text: String, knowing context: InstantContext) -> InstantRequest? {
        guard text.count <= InstantText.longestText else { return nil }
        let words = InstantText.words(of: text)
        guard !words.isEmpty, words.count <= InstantText.mostWords else { return nil }
        let reading = InstantReading(text: text, words: words, context: context)
        // Before anything else, as “annule ça” would stop Claude.
        if let justDone = context.justDone, let request = reading.request(about: justDone) { return request }
        // “Stop”, “cancel that”, “never mind”, as after “Hey Wingsuit”: whether there is something to stop is for `InstantRules`.
        if WakePhrase.isOnlyStop(text) {
            return InstantRequest(commands: [.wingsuit(.stop)], language: context.language)
        }
        if let request = reading.request() { return request }
        guard context.isSpoken, context.language == .english, let meant = InstantMisheard.command(for: text, words.map(\.key)) else { return nil }
        // What it is written as could go on: “cause I said so”.
        return InstantRequest(commands: [meant], language: .english, mayGoOn: true, isGuess: true)
    }

    /// Gets the tables ready, so that the first request doesn't wait for them. Any thread will do.
    static func warmUp() {
        let context = InstantContext(apps: InstantApps([InstantApp(bundleID: "com.apple.Safari", name: "Safari")]))
        for text in ["open Safari", "quit Safary", "open nothing at all and turn the volume up to 30", "what time is it in Tokyo",
                     "how long until Christmas", "what day is Christmas", "what’s 5 plus 3", "5 miles in kilometers",
                     "open Wi-Fi settings", "search YouTube for cats", "directions to the airport", "go to example.com",
                     "set a timer for 5 minutes", "ouvre les téléchargements", "show me the calendar", "close Safary", "go to Box", "open Safary",
                     "search for the budget file", "1,125 x 8", "how long since Friday", "Google Maps", "show the pictures", "open Notes and search"] {
            _ = parse(text, knowing: context)
        }
        _ = InstantAfterwards.wish(["undo"])
    }
}

/// One text being read.
private final class InstantReading {
    let text: String
    let words: [InstantWord]
    let context: InstantContext

    init(text: String, words: [InstantWord], context: InstantContext) {
        self.text = text
        self.words = Self.withDecimals(words, context)
        self.context = context
    }

    /// Words that are only English, and only French, in what is said with a number.
    private static let englishNumberWords = englishSumWords.union([
        "s", "is", "are", "how", "much", "many", "set", "turn", "open", "calculate", "convert", "pounds", "feet", "inches", "ounces", "cups",
        "miles", "liters", "meters", "dollars", "between", "and",
    ]).subtracting(["to"])    // which is a terabyte in French
    private static let frenchNumberWords = frenchSumWords.union([
        "c", "est", "combien", "quel", "quelle", "font", "fait", "ca", "mets", "monte", "baisse", "ouvre", "calcule", "convertis", "livres",
        "pieds", "pouces", "onces", "tasses", "milles", "litres", "metres", "kilos", "et", "entre", "un", "une", "le", "la", "les",
    ])

    /// “1,125” is a thousand and more in English, and a little over one in French, where the comma is always the decimal mark.
    /// Where the words don't tell the language, the way the user's Mac writes numbers does.
    private static func withDecimals(_ words: [InstantWord], _ context: InstantContext) -> [InstantWord] {
        guard words.contains(where: { InstantNumbers.withPoint($0.key) != nil }) else { return words }
        let french = words.filter { frenchNumberWords.contains($0.key) }.count, english = words.filter { englishNumberWords.contains($0.key) }.count
        let language = french == english ? context.language : french > english ? InstantLanguage.french : .english
        guard language == .french || context.locale(language).decimalSeparator == "," else { return words }
        return words.indices.map { index in
            var word = words[index]
            guard let written = InstantNumbers.withPoint(word.key) else { return word }
            // “12,500 $”: money has no thousandths, but at the pump it does.
            let isMoney = [index - 1, index + 1].contains { words.indices.contains($0) && moneyWords.contains(words[$0].key) }
            word.key = isMoney ? InstantText.unclearNumber : written
            return word
        }
    }
    private static let moneyWords: Set<String> = ["$", "dollar", "dollars", "euro", "euros"]

    /// Part of the text that is a command, or a few that belong together.
    struct Part {
        var commands: [InstantCommand]
        var language: InstantLanguage?
        /// The verb goes for what follows as well: “open Notes and Safari”.
        var verb: InstantVerb?
        /// It holds words of the user's own, such as what to search for. Whatever follows them may be more of them.
        var isFreeText = false
        var mayGoOn = false
        var pointsBack = false
        /// It ends in a word that seldom ends anything, and is whole all the same: “open Find My”.
        var endsLikeThis = false
        var namesNothing = false
        var leavesOutWhat = false
        var wordCount = 0
        /// The word it is, when it is only one.
        var onlyWord: String?
        var model: InstantModelWords?
    }

    // MARK: Several commands

    func request() -> InstantRequest? {
        // “Open Safari and…”: there is more to come.
        if let last = words.last?.key, Self.goesOn.contains(last) { return nil }
        guard let parts = overAndOver() ?? sequence(pieces(of: words.indices), after: nil, room: InstantRequest.mostCommands) ?? withoutJoiners(),
              let commands = combined(parts), !commands.isEmpty, commands.count <= InstantRequest.mostCommands, isOneLanguage(parts) else { return nil }
        let language = Self.languageTold(by: parts) ?? parts.compactMap(\.language).first ?? context.language
        let saysWhose = words.contains { ["wingsuit", "yourself", "toi"].contains($0.key) }
        return InstantRequest(commands: commands, language: language, mayGoOn: parts.last?.mayGoOn ?? false,
                              pointsBack: parts.contains(where: \.pointsBack),
                              mayMeanAnotherChat: commands.contains(.wingsuit(.showChat)) && !saysWhose,
                              namesNothing: parts.contains(where: \.namesNothing), leavesOutWhat: parts.last?.leavesOutWhat ?? false,
                              joinsOn: words.first.map { Self.joinsOn.contains($0.key) } == true || Self.goesAlong.contains(words.last?.key ?? "")
                                  || words.suffix(2).map(\.key) == ["as", "well"],
                              agreesFirst: agreesFirst, model: parts.compactMap(\.model).first)
    }

    /// Whether a “yes” or an “okay” is among the polite words left out before a command.
    private var agreesFirst: Bool {
        // Not at the end: “turn the volume down, okay?” agrees to nothing.
        let said = 0..<stripped(words.indices, end: .loose).upperBound
        // The whole as well: “go ahead and…” would be two pieces.
        return ([said] + pieces(of: said)).contains { piece in
            var agrees = false
            _ = strippedStart(piece) { agrees = agrees || Self.agreeing.contains($0.joined(separator: " ")) }
            return agrees
        }
    }

    /// Of `politeStarts`, those that say yes. “Okay Wingsuit” only calls it.
    private static let agreeing: Set<String> = ["yes", "yeah", "yep", "sure", "ok", "okay", "alright", "all right", "right", "go ahead and", "oui", "ouais", "d accord", "vas y"]

    /// Words that go on from something, at the start and at the end: “and the date”, “the date too”.
    private static let joinsOn: Set<String> = ["and", "also", "et", "aussi"]
    private static let goesAlong: Set<String> = ["too", "also", "aussi"]

    /// The language of the longer parts: a single word tells little.
    private static func languageTold(by parts: [Part]) -> InstantLanguage? { parts.first { $0.language != nil && $0.onlyWord == nil }?.language }

    /// Whether no single word seems to be from the other language: it is more likely the start of something else, as in “open
    /// Safari and capture…”, or no command at all, as “copies” is on a Mac in English.
    private func isOneLanguage(_ parts: [Part]) -> Bool {
        let told = Self.languageTold(by: parts)
        return parts.allSatisfy { part in
            guard let word = part.onlyWord, let language = part.language, language != told ?? context.language else { return true }
            return told == nil && !Self.wordsOfBoth.contains(word)
        }
    }

    /// Commands of one word in one language that are words in the other, too: in French all but the last, which is “résume” there.
    private static let wordsOfBoth: Set<String> = [
        "actualise", "actualises", "capture", "copier", "copies", "coupe", "couper", "coupes", "defile", "defiler", "defiles", "descends", "lecture",
        "passe", "passer", "passes", "precedent", "recharge", "recharger", "recharges", "resume",
    ]

    /// “Undo undo”: the same again, as often as it is said. Only what one does over and over.
    private func overAndOver() -> [Part]? {
        guard (2...InstantRequest.mostCommands).contains(words.count), let first = words.first, words.allSatisfy({ $0.key == first.key }),
              let once = part(0..<1), once.commands.count == 1, once.commands[0].adjusted(by: .normal) != nil else { return nil }
        return words.map { _ in once }
    }

    /// Words that join two commands.
    private static let joiners: [[String]] = [
        ["and", "then", "also"], ["and", "after", "that"], ["and", "then"], ["and", "also"], ["after", "that"], ["and"], ["then"],
        ["also"], ["followed", "by"],
        ["et", "puis"], ["et", "ensuite"], ["et", "apres"], ["et", "aussi"], ["et"], ["puis"], ["ensuite"], ["apres", "ca"],
    ]
    /// What may stand for something Claude said. “This” is on the screen.
    private static let pronouns: Set<String> = ["it", "that", "ca", "cela"]
    /// Nobody stops after these.
    private static let goesOn: Set<String> = ["and", "then", "or", "but", "et", "puis", "ou", "mais"]
    /// Nor after these, unless they are the end of a name or a unit: “mute the…”, “coupe le…”. Left out, as they are where a
    /// command is compared with others, half a sentence would be a whole one, and what comes after them would be lost.
    /// “Là” isn't one: it ends a sentence politely.
    private static let neverLast: Set<String> = InstantNames.fillers.union([
        "your", "his", "her", "their", "its", "some", "any", "every", "each", "of", "to", "for", "from", "with", "by", "into", "onto", "than",
        "as", "about",
        "ton", "ta", "tes", "sa", "ses", "votre", "vos", "leur", "leurs", "ce", "cet", "cette", "ces", "que", "qu", "dans", "pour", "par",
        "avec", "vers", "chez", "jusqu",
    ])
    /// Nor after these, in words of their own: “search for cats on…”.
    private static let expectsMore: Set<String> = [
        "on", "in", "for", "to", "the", "a", "an", "of", "with", "from", "at", "about", "by", "is", "are", "my",
        "sur", "dans", "pour", "de", "du", "des", "le", "la", "les", "l", "d", "avec", "un", "une", "par", "chez", "est", "au", "aux",
    ]
    /// These put one thing after another, whatever the things are.
    private static let sequencers: Set<String> = ["then", "after", "also", "followed", "puis", "ensuite", "apres", "aussi"]

    private func joiner(at index: Int, before end: Int) -> Int {
        for joiner in Self.joiners where index + joiner.count <= end {
            if zip(index..., joiner).allSatisfy({ words[$0].key == $1 }) { return joiner.count }
        }
        return 0
    }

    /// Words that begin another command where the “and” went missing, as it often does out loud.
    private static let startsAnother: Set<String> = [
        "open", "launch", "go", "close", "quit", "switch", "set", "turn", "mute", "unmute", "play", "pause", "take", "lock", "show",
        "hide", "scroll", "minimize", "maximize",
        "ouvre", "lance", "va", "ferme", "quitte", "mets", "monte", "baisse", "coupe", "prends", "verrouille", "affiche", "cache",
    ]

    /// “Open Safari go to YouTube”: only between commands that are whole by themselves, and of more than a word each.
    private func withoutJoiners() -> [Part]? {
        let cut = pieces(of: words.indices, alsoBefore: Self.startsAnother)
        guard cut.count > pieces(of: words.indices).count, let parts = sequence(cut, after: nil, room: InstantRequest.mostCommands),
              parts.allSatisfy({ $0.wordCount >= 2 && !$0.isFreeText }) else { return nil }
        return parts
    }

    /// The text cut at every comma, period and joining word: “open Safari | set the volume to 30”. `verbs`: and before these.
    private func pieces(of range: Range<Int>, alsoBefore verbs: Set<String> = []) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var start = range.lowerBound, index = range.lowerBound
        while index < range.upperBound {
            if words[index].gap >= .comma || verbs.contains(Self.frenchVerbs[words[index].key] ?? words[index].key), index > start {
                pieces.append(start..<index)
                start = index
            }
            let length = joiner(at: index, before: range.upperBound)
            if length > 0 {
                if index > start { pieces.append(start..<index) }
                index += length
                start = index
                continue
            }
            index += 1
        }
        if start < range.upperBound { pieces.append(start..<range.upperBound) }
        return pieces
    }

    /// The commands the pieces come to, each made of as many pieces as it takes; nil unless all of them are understood.
    private func sequence(_ pieces: [Range<Int>], after before: Part?, room: Int) -> [Part]? {
        guard let first = pieces.first else { return [] }
        guard room > 0, pieces.count <= 10 else { return nil }
        for count in stride(from: pieces.count, through: 1, by: -1) {
            let range = first.lowerBound..<pieces[count - 1].upperBound
            var found = part(range)
            // “… and Safari”, after “open Notes”.
            if found == nil, count == 1, let verb = before?.verb, !endsInTheMiddle(stripped(range, end: .loose)) {
                found = object(stripped(range, end: .loose), after: verb, isCarriedOn: true)
            }
            guard let found else {
                // Only polite words, such as “please”, between two commas.
                if count == 1, stripped(range, end: .loose).isEmpty { return sequence(Array(pieces.dropFirst()), after: before, room: room) }
                continue
            }
            // After words of the user's own, a single word may be one more of them: “search for cut and paste”.
            if before?.isFreeText == true, found.wordCount < 2 { return nil }
            if let rest = sequence(Array(pieces.dropFirst(count)), after: found, room: room - found.commands.count) { return [found] + rest }
        }
        return nil
    }

    /// The commands put together: a site after a browser opens in that browser, and what makes no sense together, or could
    /// go wrong, is left to Claude.
    private func combined(_ parts: [Part]) -> [InstantCommand]? {
        // “Open Claude and switch to Opus”: the one in there, which is for Claude.
        if let model = parts.firstIndex(where: { $0.model?.isWingsuits == false }),
           parts[..<model].flatMap(\.commands).contains(where: Self.showsOtherModels) { return nil }
        var commands: [InstantCommand] = []
        for next in parts.flatMap(\.commands) {
            guard let last = commands.last else {
                commands.append(next)
                continue
            }
            // “Open Safari and go to YouTube” means the page, and not the app the user has made of it.
            var command = next
            if case .app(.open, let app) = next, InstantBrowsers.isWebApp(app.bundleID), Self.isWhereSitesOpen(last) {
                guard let site = InstantSites.named(InstantNames.squashed(app.name), region: context.region) else { return nil }
                command = .website(site, .usual)
            }
            switch (last, command) {
            // Nobody sees what comes after the screen is off or locked.
            case (.display(let display), _) where display.endsTheShow:
                return nil
            // “Open Safari and search for cats”: there, and not in the user's own browser, which may be another.
            case (.app(.open, let app), .website(let site, .usual)) where InstantBrowsers.isBrowser(app.bundleID):
                commands[commands.count - 1] = .website(site, .named(app))
            case (.app(.open, let app), .search(let search, .usual)) where InstantBrowsers.isBrowser(app.bundleID):
                commands[commands.count - 1] = .search(search, .named(app))
            case (.browser, .website), (.browser, .search):
                commands[commands.count - 1] = command
            // “Open YouTube and search for cats”: on YouTube.
            case (.website(let site, let browser), .search(let search, .usual)) where search.isUsualEngine:
                guard let engine = engine(of: site.name) else { return nil }
                commands[commands.count - 1] = .search(InstantSearch(words: search.words, engine: engine), browser)
            // “Open Spotify and search for…”: inside it, which is for Claude, unless it is somewhere to look things up.
            case (.app(.open, let app), .search(let search, .usual)) where search.isUsualEngine:
                guard app.bundleID == InstantMediaApps.spotifyID || InstantBrowsers.isWebApp(app.bundleID),
                      let engine = engine(of: app.bundleID == InstantMediaApps.spotifyID ? "Spotify" : app.name) else { return nil }
                commands[commands.count - 1] = .search(InstantSearch(words: search.words, engine: engine), .usual)
            // A new tab, and then where to go in it: pages open in a tab of their own anyway.
            case (.page(.newTab), .website(let site, .usual)):
                commands[commands.count - 1] = .website(site, .inFront)
            case (.page(.newTab), .search(let search, .usual)):
                commands[commands.count - 1] = .search(search, .inFront)
            // In a new window it would open beside the page the window starts with.
            case (.page(.newWindow), .website), (.page(.newWindow), .search),
                 (.page(.newPrivateWindow), .website), (.page(.newPrivateWindow), .search):
                return nil
            // A player that is only opening doesn't hear “play” yet, and a page has a button of its own: something else would play.
            case (.app(.open, let app), .media)
                where InstantMediaApps.isPlayer(app.bundleID) || InstantBrowsers.isBrowser(app.bundleID) || InstantBrowsers.isWebApp(app.bundleID):
                return nil
            case (.website, .media), (.search, .media), (.browser, .media):
                return nil
            // “Close this tab and the next one”: not the next song.
            case (_, .media(.nextIfPlaying)), (_, .media(.previousIfPlaying)), (.media(.nextIfPlaying), _), (.media(.previousIfPlaying), _):
                return nil
            default:
                commands.append(command)
            }
        }
        return commands
    }

    /// Whether what it shows may have models of its own to choose from: an AI app, a code editor, a terminal or any page.
    private static func showsOtherModels(_ command: InstantCommand) -> Bool {
        switch command {
        case .browser, .website, .search: return true
        case .page(let action):
            switch action {
            case .newTab, .reopenTab, .nextTab, .previousTab, .tab, .newWindow, .newPrivateWindow, .refresh, .back, .forward: return true
            default: return false
            }
        case .app(.open, let app): return InstantModels.areChosen(in: app)
        default: return false
        }
    }

    /// Whether a website named after it is to open there: in a browser, a new tab or a new window.
    private static func isWhereSitesOpen(_ command: InstantCommand) -> Bool {
        switch command {
        case .browser, .page(.newTab), .page(.newWindow), .page(.newPrivateWindow): return true
        case .app(.open, let app): return InstantBrowsers.isBrowser(app.bundleID)
        default: return false
        }
    }

    private func engine(of site: String) -> InstantEngine? {
        InstantEngine.named(InstantText.words(of: site).map(\.key).joined(separator: " "), region: context.region, language: context.language)
    }

    // MARK: “Undo that”, “now close it”

    /// What the words ask for if they are, as a whole, about what was just done right here.
    func request(about justDone: InstantJustDone) -> InstantRequest? {
        var wishes: [(wish: InstantAfterwards.Wish, language: InstantLanguage)] = [], isWhole = true
        // “No. Undo that, please.”
        for piece in pieces(of: withoutSecondThoughts(words.indices)) {
            var range = withoutSecondThoughts(piece), times = 1
            // “Undo undo”
            if range.count > 1, Set(keys(range)).count == 1 { (range, times) = (range.lowerBound..<(range.lowerBound + 1), range.count) }
            guard let last = range.last else { continue }
            // “Ferme-le” is all there is to say. “Ferme le…” may well go on; it is that, too, once nothing more has come for a while.
            let isJoined = last > range.lowerBound && hasDash(between: words[last - 1], words[last])
            if Self.neverLast.contains(words[last].key), !isJoined {
                guard ["le", "la"].contains(words[last].key) else { return nil }
                isWhole = false
            }
            let written = keys(range)
            guard let found = InstantAfterwards.wish(written) ?? InstantAfterwards.wish(written.map { Self.frenchVerbs[$0] ?? $0 }) else { return nil }
            // “Undo what you just did”, “put everything back”: while Claude works, that is what Claude did.
            if justDone.claudeWorks, written.contains(where: ["you", "tu", "everything", "things", "tout"].contains) { return nil }
            wishes += Array(repeating: found, count: times)
        }
        guard let first = wishes.first, wishes.count <= InstantRequest.mostCommands, words.last.map({ Self.goesOn.contains($0.key) }) == false else { return nil }

        if first.wish == .close {
            guard justDone.opened, wishes.count == 1 else { return nil }
            return InstantRequest(commands: [.closeOpened], language: first.language, leavesOutWhat: !isWhole, agreesFirst: agreesFirst)
        }
        guard !justDone.steps.isEmpty || justDone.isAllBack else { return nil }
        for (index, one) in wishes.enumerated() {
            guard case .putBack(let saysThat, let kind) = one.wish, saysThat || justDone.undoIsThis else { return nil }
            // “Put the volume back”, after Dark Mode was turned on, is about something else.
            if let kind, !justDone.steps.indices.contains(index) || !justDone.steps[index].contains(kind) { return nil }
        }
        let steps = wishes.indices.map { justDone.steps.indices.contains($0) ? justDone.steps[$0] : [] }
        // “Put it back…” may go on with “to 50”.
        let mayGoOn = ["back", "revert"].contains(words[withoutSecondThoughts(words.indices)].last?.key ?? "")
        return InstantRequest(commands: [.putBack(steps)], language: first.language, mayGoOn: mayGoOn, leavesOutWhat: !isWhole, agreesFirst: agreesFirst)
    }

    private func hasDash(between one: InstantWord, _ next: InstantWord) -> Bool {
        // “Cest” is two words in the same place.
        one.range.upperBound < next.range.lowerBound && ["-", "‑", "–"].contains(text[one.range.upperBound..<next.range.lowerBound])
    }

    /// Without polite words at either end, nor “no” and “oops” before it.
    private func withoutSecondThoughts(_ range: Range<Int>) -> Range<Int> {
        var range = stripped(range, end: .loose)
        while let phrase = InstantAfterwards.secondThoughts.first(where: { $0.count <= range.count && isPhrase($0, at: range.lowerBound) }) {
            range = stripped((range.lowerBound + phrase.count)..<range.upperBound, end: .loose)
        }
        return range
    }

    // MARK: Polite words

    private enum End {
        /// Only what can be nothing but politeness: “search for what to do now, please” keeps its “now”.
        case strict
        /// Also “now”, “quickly” and the like.
        case loose
    }

    /// Longest first, so that “can you please” goes before “can you”.
    private static let politeStarts: [[String]] = sorted("""
        please|pls|plz|kindly|just|quickly|quick|now|then|and|also|so|well|um|uh|umm|uhh|erm|hmm|oh|ah|yo|hey|hi|hello|ok|okay|alright
        all right|right|yes|yeah|yep|sure
        hey wingsuit|ok wingsuit|okay wingsuit|hi wingsuit|hello wingsuit|wingsuit|hey claude|claude|hey there|good morning
        good evening
        can you|could you|would you|will you|can u|could u|can we|could we|can you just|could you just|would you please
        would you kindly|you can|you could|do me a favor and|do me a favour and
        i want you to|i need you to|i would like you to|i d like you to|i d love you to|i want to|i wanna|i d like to|i would like to
        i need to|i have to|let s|let us|go ahead and|go on and|try to|time to
        s il te plait|s il vous plait|stp|svp|he|salut|bonjour|bonsoir|allo|bon|alors|euh|bah|ben|ouais|oui|maintenant|ensuite|puis|et
        aussi|allez|vas y|vite|d accord
        peux tu|tu peux|pourrais tu|tu pourrais|pouvez vous|vous pouvez|pourriez vous|vous pourriez|peut on|on peut|tu veux bien
        veux tu|veux tu bien|voudrais tu
        est ce que tu peux|est ce que tu pourrais|est ce que vous pouvez|est ce que vous pourriez|est ce qu on peut
        est ce que tu veux bien
        je veux que tu|je voudrais que tu|j aimerais que tu|je veux que vous|je voudrais que vous|j aimerais que vous|je veux
        je voudrais|j aimerais|je souhaite|je souhaiterais
        j ai besoin de|j ai besoin que tu|il faut que tu|il faudrait que tu|il faut|merci de|veuillez|essaie de
        """)
    private static let politeEndsStrict: [[String]] = sorted("""
        please|pls|plz|thanks|thank you|thanks a lot|thank you very much|thank you so much|many thanks|for me|for me please|if you can
        if you could|if you would|if you don t mind
        wingsuit|claude|will you|would you|could you|can you|would you please
        s il te plait|s il vous plait|stp|svp|merci|merci beaucoup|merci bien|pour moi|si tu peux|si vous pouvez|si possible
        if possible|tu peux|veux tu
        """)
    private static let politeEndsLoose: [[String]] = politeEndsStrict + sorted("""
        now|right now|right away|straight away|immediately|asap|quickly|real quick|really quick|quick|fast|okay|ok|too|as well|also
        then|already|at once|today|instead
        maintenant|tout de suite|immediatement|vite|rapidement|d accord|aussi|alors|là|donc|hein|hop|sur le champ
        """)

    private static func sorted(_ lines: String) -> [[String]] {
        InstantLists.phrases(lines).sorted { $0.count > $1.count }
    }

    private func keys(_ range: Range<Int>) -> [String] { words[range].map(\.key) }

    /// Without “please”, “can you” and the like at either end.
    private func stripped(_ range: Range<Int>, end: End) -> Range<Int> {
        var range = strippedStart(range)
        let ends = end == .strict ? Self.politeEndsStrict : Self.politeEndsLoose
        while let phrase = ends.first(where: { $0.count <= range.count && isPhrase($0, at: range.upperBound - $0.count) }) {
            range = range.lowerBound..<(range.upperBound - phrase.count)
            if range.isEmpty { break }
        }
        return range
    }

    /// Whether the words from `start` on are `phrase`.
    private func isPhrase(_ phrase: [String], at start: Int) -> Bool {
        zip(start..., phrase).allSatisfy { words[$0].key == $1 }
    }

    /// `leftOut`: called with each phrase that is.
    private func strippedStart(_ range: Range<Int>, leftOut: ([String]) -> Void = { _ in }) -> Range<Int> {
        var range = range, isPolite = false
        while !range.isEmpty {
            if let phrase = Self.politeStarts.first(where: { $0.count <= range.count && isPhrase($0, at: range.lowerBound) }) {
                leftOut(phrase)
                range = (range.lowerBound + phrase.count)..<range.upperBound
                isPolite = true
            } else if isPolite, range.count > 1, ["me", "m", "nous"].contains(words[range.lowerBound].key),
                      Self.frenchVerbs[words[range.lowerBound + 1].key] != nil {
                // “Peux-tu m’ouvrir Safari ?”
                range = (range.lowerBound + 1)..<range.upperBound
            } else {
                break
            }
        }
        return range
    }

    // MARK: One command

    /// What was made of each part already: longer sentences are tried cut up in several ways.
    private var known: [Range<Int>: Part?] = [:]

    private func part(_ whole: Range<Int>) -> Part? {
        if let part = known[whole] { return part }
        var part = read(whole)
        if let found = part, InstantBareWords.nameNothing(keys(whole), for: found.commands) {
            part?.namesNothing = true
            if InstantBareWords.pointBack(keys(whole), for: found.commands) { part?.pointsBack = true }
        }
        known[whole] = .some(part)
        return part
    }

    private func read(_ whole: Range<Int>) -> Part? {
        let loose = stripped(whole, end: .loose)
        guard !loose.isEmpty else { return nil }
        // A sentence that ends in the middle is two things.
        func isOneSentence(_ range: Range<Int>) -> Bool { !words[range].dropFirst().contains { $0.gap == .sentence } }
        guard isOneSentence(loose) else { return nil }
        let strict = stripped(whole, end: .strict)
        // As it stands first: “hide Wingsuit” and “Wingsuit settings” are not calling Wingsuit.
        var found: Part?
        for range in [whole, strippedStart(whole), loose] where found == nil && isOneSentence(range) { found = endsInTheMiddle(range) ? nil : phrase(range) }
        if found == nil, isOneSentence(strict) { found = timer(strict) ?? search(strict) }
        // Before apps, whose names may sound like a model's.
        if found == nil { found = model(strippedStart(whole)) }
        if found == nil { found = unlessInTheMiddle(loose, verbAndObject(loose) ?? placedApp(loose) ?? question(loose) ?? settingsPage(loose)) }
        // “Open Claude” names the app: it isn't calling Claude.
        if found == nil, loose.upperBound < whole.upperBound { found = unlessInTheMiddle(whole, verbAndObject(strippedStart(whole))) }
        guard var found else { return nil }
        found.wordCount = loose.count
        if loose.count == 1 { found.onlyWord = words[loose.lowerBound].key }
        found.pointsBack = pointsBack(loose, found.commands)
        return found
    }

    /// Whether what counts is still to come, as in “mute the…”.
    private func endsInTheMiddle(_ range: Range<Int>) -> Bool { range.last.map { Self.neverLast.contains(words[$0].key) } ?? false }

    /// What was made of `range`, unless that is half a sentence.
    private func unlessInTheMiddle(_ range: Range<Int>, _ found: Part?) -> Part? {
        guard let found, found.endsLikeThis || !endsInTheMiddle(range) else { return nil }
        return found
    }

    /// “Undo it”, “copy that”; and “resume”, which may be what Claude was stopped at rather than the music.
    private func pointsBack(_ range: Range<Int>, _ commands: [InstantCommand]) -> Bool {
        let keys = InstantNames.core(keys(range))
        if commands == [.media(.play)] { return Set(keys).subtracting(Self.pronouns).isSubset(of: ["resume", "unpause", "reprends"]) }
        return commands.contains(where: \.isDoneToSomething) && keys.contains(where: Self.pronouns.contains)
    }

    // MARK: Phrases

    /// Forms of French verbs, by the one the phrases are written with: “peux-tu ouvrir”, “ouvrez”, “je veux que tu ouvres”.
    private static let frenchVerbs: [String: String] = {
        let forms = """
            ouvre ouvrir ouvrez ouvres|lance lancer lancez lances|demarre demarrer demarrez demarres|ferme fermer fermez fermes
            quitte quitter quittez quittes
            va aller vas ailles|montre montrer montrez montres|affiche afficher affichez affiches|cache cacher cachez caches
            masque masquer masquez masques
            mets mettre mettez mettes met|monte monter montez montes|baisse baisser baissez baisses
            augmente augmenter augmentez augmentes|hausse hausser haussez hausses
            diminue diminuer diminuez diminues|reduis reduire reduisez reduises|coupe couper coupez coupes
            remets remettre remettez remettes|active activer activez actives
            desactive desactiver desactivez desactives|passe passer passez passes|reviens revenir revenez reviennes
            retourne retourner retournez retournes
            cherche chercher cherchez cherches|recherche rechercher recherchez recherches|trouve trouver trouvez trouves
            minimise minimiser minimisez minimises
            maximise maximiser maximisez maximises|agrandis agrandir agrandissez agrandisses|centre centrer centrez centres
            deplace deplacer deplacez deplaces
            copie copier copiez copies|colle coller collez colles|annule annuler annulez annules
            retablis retablir retablissez retablisses|enregistre enregistrer enregistrez enregistres
            sauvegarde sauvegarder sauvegardez sauvegardes|imprime imprimer imprimez imprimes
            actualise actualiser actualisez actualises|rafraichis rafraichir rafraichissez rafraichisses
            recharge recharger rechargez recharges|verrouille verrouiller verrouillez verrouilles|eteins eteindre eteignez eteignes
            allume allumer allumez allumes|rallume rallumer rallumez rallumes
            joue jouer jouez joues|arrete arreter arretez arretes|reprends reprendre reprenez reprennes|saute sauter sautez sautes
            defile defiler defilez defiles
            descends descendre descendez descendes|remonte remonter remontez remontes|prends prendre prenez prennes
            fais faire faites fasses|zoome zoomer zoomez zoomes|dezoome dezoomer dezoomez dezoomes
            selectionne selectionner selectionnez selectionnes|convertis convertir convertissez convertisses
            calcule calculer calculez calcules|rappelle rappeler rappelez rappelles
            regle regler reglez regles|enleve enlever enlevez enleves|rouvre rouvrir rouvrez rouvres
            reouvre reouvrir reouvrez reouvres|bascule basculer basculez bascules
            change changer changez changes|relance relancer relancez relances|continue continuer continuez continues
            recommence recommencer recommencez recommences|rejoue rejouer rejouez rejoues
            sors sortir sortez sortes|rends rendre rendez rendes|ajuste ajuster ajustez ajustes|insere inserer inserez inseres
            commence commencer commencez commences|donne donner donnez donnes
            dis dire dites dises|choisis choisir choisissez choisisses|tire tirer tirez tires|envoie envoyer envoyez envoies
            place placer placez places|stoppe stopper stoppez stoppes
            visite visiter visitez visites|navigue naviguer naviguez navigues|programme programmer programmez programmes
            cree creer creez crees|supprime supprimer supprimez supprimes|utilise utiliser utilisez utilises|repasse repasser repassez repasses
            previens prevenir prevenez previennes|avertis avertir avertissez avertisses|reveille reveiller reveillez reveilles
            amene amener amenez amenes|utilise utiliser utilisez utilises
            efface effacer effacez effaces|oublie oublier oubliez oublies|reactive reactiver reactivez reactives
            redemarre redemarrer redemarrez redemarres|barre barrer barrez barres
            """
        var table: [String: String] = [:]
        for group in forms.split(whereSeparator: { $0 == "\n" || $0 == "|" }) {
            let all = group.split(separator: " ").map(String.init)
            guard let first = all.first else { continue }
            for form in all { table[form] = first }
        }
        return table
    }()

    private struct Core {
        var keys: [String]
        var numbers: [Decimal]
    }

    /// The words that count, with `#` for each number, and `##` for “second” and the like. More than one way to read them
    /// is possible: “one” may be a number, or part of “go back one page”.
    private func cores(_ range: Range<Int>) -> [Core] {
        func read(countingWords: Bool) -> Core {
            var core = Core(keys: [], numbers: [])
            var index = range.lowerBound
            while index < range.upperBound {
                let word = words[index], isArticle = ["a", "an", "un", "une"].contains(word.key)
                let next = index + 1 < range.upperBound ? words[index + 1].key : ""
                // “Roll a d20”
                let number = word.key.dropFirst()
                if word.key.hasPrefix("d"), !number.isEmpty, number.allSatisfy(\.isNumber), let sides = Decimal(string: String(number)) {
                    core.keys += ["#", "sided", "die"]
                    core.numbers.append(sides)
                    index += 1
                    continue
                }
                if !isArticle || ["hundred", "thousand"].contains(next), let (value, count) = InstantNumbers.read(words[index..<range.upperBound]),
                   countingWords || count > 1 || !["one", "un", "une"].contains(word.key) || index + 1 < range.upperBound && next == "percent" {
                    // In French, “monte le son à 50” is not “monte le son de 50”.
                    if index > range.lowerBound {
                        if words[index - 1].key == "a" { core.keys.append("to") }
                        if words[index - 1].key == "de" { core.keys.append("by") }
                    }
                    core.keys.append("#")
                    core.numbers.append(value)
                    index += count
                    if index < range.upperBound, words[index].key == "percent" { index += 1 }
                    else if index + 1 < range.upperBound, ["per", "pour"].contains(words[index].key), words[index + 1].key == "cent" { index += 2 }
                    continue
                }
                if countingWords, let place = InstantNumbers.ordinal(word.key) {
                    core.keys.append("##")
                    core.numbers.append(Decimal(place))
                } else if !InstantNames.fillers.contains(word.key) {
                    core.keys.append(word.key)
                }
                index += 1
            }
            if core.keys.isEmpty { core.keys = keys(range) }
            return core
        }
        let plain = read(countingWords: false), counted = read(countingWords: true)
        return plain.keys == counted.keys ? [plain] : [plain, counted]
    }

    /// How much, wherever it stands: “turn it up a bit”, “un peu plus fort”.
    private static let amounts: [([String], InstantAmount)] = {
        let bit = """
            bit|little|little bit|tiny bit|bit more|little more|little bit more|tad|touch|slightly|notch|smidge|hair|just bit
            just little|just little bit|peu|petit peu|legerement|tout petit peu|poil|chouia|encore peu
            """
        let lot = """
            lot|lots|way|much|whole lot|lot more|way more|much more|significantly|really|far
            beaucoup|vraiment|bien|nettement|tres|pas mal
            """
        let same = "more|some more|again|even|still|one more time|once more|encore|davantage|encore fois|encore une fois|de nouveau"
        func all(_ list: String, _ amount: InstantAmount) -> [([String], InstantAmount)] {
            InstantLists.phrases(list).map { ($0, amount) }
        }
        return (all(bit, .bit) + all(lot, .lot) + all(same, .normal)).sorted { $0.0.count > $1.0.count }
    }()

    private func phrase(_ range: Range<Int>) -> Part? {
        for core in cores(range) where core.keys.count <= InstantPhrases.longest {
            if let found = lookUp(core) { return isAboutThat(found, range) ? Part(commands: [found.command], language: found.language ?? language(of: range)) : nil }
            // “Turn it up a bit”: the same without “a bit”.
            for (words, amount) in Self.amounts {
                guard words.count < core.keys.count, let start = position(of: words, in: core.keys) else { continue }
                var rest = core
                rest.keys.removeSubrange(start..<(start + words.count))
                guard let found = lookUp(rest), let command = found.command.adjusted(by: amount) else { continue }
                return isAboutThat(found, range) ? Part(commands: [command], language: found.language ?? language(of: range)) : nil
            }
        }
        return nil
    }

    /// Phrases are compared without their articles, which tell some of them apart: “show me the chat” isn't “montre-moi un
    /// chat”, which is a cat, and “open a tab” isn't “open the tab”.
    private func isAboutThat(_ found: InstantPhrases.Found, _ range: Range<Int>) -> Bool {
        var isAny = false, isOneOfThem = false
        // “Open Le Chat”: a name in French, rather than the chat.
        if let language = found.language, let other = InstantLanguage.allCases.first(where: { $0 != language }),
           range.contains(where: { Self.smallWords[other]?.contains(words[$0].key) == true }) { return false }
        // “The copy…”, “my print” and “la coupe” are things, and the start of something about them. “A screenshot” is asked for.
        let counting = range.filter { !InstantNames.fillers.contains(words[$0].key) }
        func begins(with article: InstantArticle) -> Bool {
            InstantLanguage.allCases.contains { InstantArticle(words[range.lowerBound].key, in: $0) == article }
        }
        let asksForOne = found.command == .system(.screenshot) && begins(with: .any)
        if let first = counting.first, first > range.lowerBound, !asksForOne {
            if counting.count == 1 {
                switch found.command {
                case .answer(.battery): break    // “ma batterie”
                case .answer: if begins(with: .my) { return false }    // “the time”, but not “my date”
                case .media(.nextIfPlaying) where found.language == .french, .media(.previousIfPlaying) where found.language == .french: break    // “la suivante”
                default: return false
                }
            } else if Self.imperatives.contains(words[first].key) || Self.frenchVerbs[words[first].key] != nil {
                return false
            }
        }
        for index in range {
            let next = index + 1 < range.upperBound ? words[index + 1].key : ""
            // “A bit”, “a hundred”
            if Self.countingWords.contains(next) || isFrenchTo(index, before: range.upperBound) { continue }
            let languages = found.language.map { [$0] } ?? InstantLanguage.allCases
            switch languages.lazy.compactMap({ InstantArticle(self.words[index].key, in: $0) }).first {
            // “De la musique”, “du son”
            case .any?: isAny = isAny || !["de", "d", "du"].contains(words[index].key)
            case .the?, .my?: isOneOfThem = true
            case nil, InstantArticle.none?: break
            }
        }
        if isAny { return found.command.mayBeAnyOne }
        return !isOneOfThem || !found.command.isNew
    }

    /// “À 50”, which isn't the English “a”.
    private func isFrenchTo(_ index: Int, before end: Int) -> Bool {
        words[index].key == "a" && !Self.countingWords.contains(index + 1 < end ? words[index + 1].key : "") && InstantNumbers.read(words[(index + 1)..<end]) != nil
    }

    /// Small words of one language that are none in the other.
    private static let smallWords: [InstantLanguage: Set<String>] = [
        .english: ["the", "an", "my", "our"],
        .french: ["le", "la", "les", "l", "un", "une", "des", "du", "de", "mon", "ma", "mes", "notre", "nos", "au", "aux"],
    ]

    /// The language of what is said the same way in both, as its small words tell: “un screenshot”, “volume à 50”.
    private func language(of range: Range<Int>) -> InstantLanguage? {
        if range.contains(where: { isFrenchTo($0, before: range.upperBound) }) { return .french }
        return InstantLanguage.allCases.first { language in range.contains { Self.smallWords[language]?.contains(words[$0].key) == true } }
    }

    /// Verbs that phrases in English begin with, and that are nouns as well after “the”: “the search page”, “the save file”.
    private static let imperatives: Set<String> = Set("""
        capture change check close copy cut find hit jump launch lock move mute open paste pause pick place play press print record redo refresh reload
        replay reset restart restore resume roll run save scroll search select send set show silence skip snap start stop switch take tile toss turn undo
        unmute use view zoom
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// What an amount or a number begins with, after “a”.
    private static let countingWords: Set<String> = [
        "bit", "little", "tiny", "lot", "lots", "tad", "touch", "notch", "smidge", "hair", "whole", "hundred", "thousand", "half", "quarter",
        "peu", "petit", "tout", "poil", "chouia",
    ]

    private func position(of words: [String], in keys: [String]) -> Int? {
        guard let first = words.first, words.count <= keys.count else { return nil }
        return (0...(keys.count - words.count)).first { keys[$0] == first && keys[$0...].starts(with: words) }
    }

    private func lookUp(_ core: Core) -> InstantPhrases.Found? {
        if let found = InstantPhrases.command(for: core.keys, numbers: core.numbers) { return found }
        guard let first = core.keys.first, let verb = Self.frenchVerbs[first] else { return nil }
        var keys = core.keys
        if verb != first {
            keys[0] = verb
            if let found = InstantPhrases.command(for: keys, numbers: core.numbers), found.language != .english { return found }
        }
        // “Mets-moi de la musique”, but not “coupe-moi”
        guard keys.count > 2, keys[1] == "moi" else { return nil }
        keys.remove(at: 1)
        return InstantPhrases.command(for: keys, numbers: core.numbers).flatMap { $0.language == .english ? nil : $0 }
    }

    // MARK: Timers

    private static let timerWords: Set<String> = ["timer", "timers", "countdown", "minuteur", "minuterie", "chrono", "chronometre"]
    private static let frenchTimerWords: Set<String> = [
        "minuteur", "minuterie", "rappelle", "rappeler", "rappelez", "previens", "reveille", "avertis", "dans", "de", "pour", "annule",
        "arrete", "mets",
    ]
    private static let cancelWords: Set<String> = [
        "cancel", "stop", "clear", "remove", "end", "kill", "delete", "dismiss", "annule", "annuler", "arrete", "arreter", "stoppe",
        "supprime", "enleve", "coupe",
    ]
    private static let remindStarts = InstantLists.phrases("""
        remind me|wake me|wake me up|alert me|notify me|ping me
        rappelle moi|rappeler moi|rappelez moi|me rappeler|previens moi|avertis moi|reveille moi|fais moi penser
        """)
    private static let timerStarts = InstantLists.phrases("""
        set|start|create|make|put on|give me|add|begin|run|launch|set up|i need
        mets|lance|demarre|cree|fais|regle|programme|mets moi|lance moi|mettre|lancer
        """)
    /// Between the length of time and what it is for.
    private static let remindLinks = InstantLists.phrases("to|that|about|that i need to|that i have to|de|d|que|qu|a propos de|pour")
    private static let timerLinks = InstantLists.phrases("for|to|called|named|to remind me to|pour|appele")

    private func timer(_ range: Range<Int>) -> Part? {
        let keys = keys(range)
        func isTimer(_ index: Int) -> Bool { index < keys.count && Self.timerWords.contains(keys[index]) }
        /// A length of time from `start` on, and how many words it takes.
        func duration(from start: Int) -> (seconds: Double, count: Int)? {
            start < range.upperBound ? InstantNumbers.duration(words[start..<range.upperBound]) : nil
        }
        let language: InstantLanguage = keys.contains(where: Self.frenchTimerWords.contains) ? .french : .english

        // “Cancel the timer”
        if let first = keys.first, Self.cancelWords.contains(first) {
            let rest = keys.dropFirst().filter { !InstantNames.fillers.contains($0) && !["all", "current", "running", "tous", "toutes"].contains($0) }
            guard rest.count == 1, let last = rest.first else { return nil }
            // “Delete my reminders” may be about those in the Reminders app: they are only canceled here.
            let isReminder = ["reminder", "reminders", "rappel", "rappels"].contains(last) && ["cancel", "stop", "annule", "annuler", "arrete"].contains(first)
            guard Self.timerWords.contains(last) || isReminder else { return nil }
            return Part(commands: [.timer(.cancel)], language: language)
        }

        /// What comes after the length of time: nothing, or what it is for.
        func finish(_ index: Int, seconds: Double, linkedBy links: [[String]]) -> Part? {
            guard seconds >= 1, seconds <= 24 * 3600 else { return nil }
            if index == range.upperBound { return Part(commands: [.timer(.start(seconds: seconds, label: ""))], language: language) }
            let rest = index..<range.upperBound
            guard let link = InstantLists.start(links, of: self.keys(rest)), rest.count > link,
                  let label = freeText((rest.lowerBound + link)..<rest.upperBound, isLabel: true) else { return nil }
            return Part(commands: [.timer(.start(seconds: seconds, label: label))], language: language, isFreeText: true)
        }

        // “Remind me in 20 minutes to check the oven”, “remind me to check the oven in 20 minutes”.
        if let start = InstantLists.start(Self.remindStarts, of: keys) {
            let after = range.lowerBound + start
            if after < range.upperBound, ["in", "dans", "after", "apres"].contains(words[after].key) {
                guard let (seconds, count) = duration(from: after + 1) else { return nil }
                var reminder = finish(after + 1 + count, seconds: seconds, linkedBy: Self.remindLinks)
                reminder?.leavesOutWhat = after + 1 + count == range.upperBound
                return reminder
            }
            // The time comes last.
            guard after < range.upperBound, ["to", "about", "that", "de", "d", "que"].contains(words[after].key),
                  let link = (after + 1..<range.upperBound).last(where: { ["in", "dans"].contains(words[$0].key) }),
                  let (seconds, count) = duration(from: link + 1), link + 1 + count == range.upperBound, link > after + 1,
                  seconds >= 1, seconds <= 24 * 3600, let label = freeText((after + 1)..<link, isLabel: true) else { return nil }
            return Part(commands: [.timer(.start(seconds: seconds, label: label))], language: language, isFreeText: true)
        }

        var index = range.lowerBound
        if let start = InstantLists.start(Self.timerStarts, of: keys) { index += start }
        while index < range.upperBound, ["a", "an", "the", "my", "new", "un", "une", "le", "nouveau"].contains(words[index].key),
              duration(from: index) == nil { index += 1 }
        // “… timer for 5 minutes”
        if index < range.upperBound, isTimer(index - range.lowerBound) {
            index += 1
            if index < range.upperBound, ["for", "of", "to", "at", "de", "d", "pour", "a", "sur"].contains(words[index].key),
               duration(from: index) == nil { index += 1 }
            guard let (seconds, count) = duration(from: index) else { return nil }
            return finish(index + count, seconds: seconds, linkedBy: Self.timerLinks)
        }
        // “… 5-minute timer”
        guard let (seconds, count) = duration(from: index), isTimer(index + count - range.lowerBound) else { return nil }
        return finish(index + count + 1, seconds: seconds, linkedBy: Self.timerLinks)
    }

    // MARK: Words of the user's own

    /// Words that begin another thing to do. After “and”, in what to search for, they put it in doubt what is meant.
    private static let actionVerbs: Set<String> = Set("""
        open close quit launch start stop play pause go click type press select copy paste cut save send email text call message tell
        show give make create write draft add put move find pick choose
        book buy order compare summarize summarise translate read list download upload share post reply delete remove set turn change
        switch check get bring take print search look let keep use pull sort
        fill sign log watch listen explain count calculate convert ask remind mute unmute lock hide maximize minimize scroll zoom undo
        redo order pay submit rename
        ouvre ferme lance mets montre envoie ecris cree fais trouve choisis achete reserve compare resumer traduis lis donne dis ajoute
        copie colle clique tape va regarde garde telecharge partage
        supprime commence joue prends imprime explique cherche affiche quitte coupe baisse monte rappelle verrouille
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// A question looked up as it was asked may well have an “and close it” in it.
    private static let questionWords: Set<String> = [
        "how", "what", "why", "when", "where", "who", "which", "whose", "is", "are", "does", "do", "did", "can", "should", "will",
        "comment", "pourquoi", "quand", "ou", "qui", "que", "quel", "quelle", "quels", "quelles", "combien", "est",
    ]
    /// Things of the user's own, or on their screen: looking for them is for Claude.
    private static let ownWords: Set<String> = [
        "my", "mine", "our", "this", "these", "those", "here", "mon", "ma", "mes", "notre", "nos", "ce", "cet", "cette", "ces", "ici",
    ]
    private static let localThings: Set<String> = [
        "file", "files", "folder", "folders", "document", "documents", "email", "emails", "mail", "mails", "message", "messages",
        "note", "contact", "contacts", "screenshot", "screenshots", "attachment", "attachments",
        "it", "that", "them", "him", "her", "something", "fichier", "fichiers", "dossier", "dossiers", "courriel", "courriels",
        "ca", "cela", "eux", "lui",
    ]
    /// What the search is about when it ends in one of these, or says “the” before it, is on the Mac or on the screen:
    /// “the budget file”, “the photo of the dog”, “the word hello”.
    private static let thingsHere: Set<String> = Set("""
        file files folder folders document documents doc email emails mail mails message messages note notes contact contacts screenshot
        screenshots attachment attachments download downloads photo photos picture pictures image images video videos recording recordings memo
        memos pdf pdfs spreadsheet spreadsheets presentation presentations slide slides invoice invoices receipt receipts contract contracts
        report reports resume resumer letter letters essay essays homework assignment assignments budget transcript transcripts backup backups installer
        installers project projects tab tabs window windows button buttons link links icon icons menu setting settings option options word words
        phrase sentence sentences paragraph paragraphs cell column row text error errors password passwords conversation conversations chat
        chats thread threads reply replies app apps page pages appointment appointments meeting meetings reminder reminders bookmark bookmarks
        fichier fichiers dossier dossiers courriel courriels capture captures telechargement telechargements enregistrement enregistrements
        facture factures recu recus contrat contrats rapport rapports lettre lettres devoir devoirs travail travaux tableur feuille feuilles
        onglet onglets fenetre fenetres bouton boutons lien liens icone icones reglage reglages mot mots phrases paragraphe paragraphes erreur
        erreurs rappel rappels reunion reunions signet signets projet projets sauvegarde sauvegardes application applications cellule colonne
        ligne texte piece pieces
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Of those, the ones nobody looks for on the web, with or without “the”: “search for budget file”.
    private static let filesHere: Set<String> = [
        "file", "files", "folder", "folders", "document", "documents", "email", "emails", "screenshot", "screenshots", "attachment", "attachments",
        "downloads", "fichier", "fichiers", "dossier", "dossiers", "courriel", "courriels", "telechargements",
    ]
    /// What may come right after the thing itself: “the file named budget”, “la photo de profil”.
    private static let afterThings: Set<String> = [
        "of", "from", "for", "in", "on", "with", "about", "to", "by", "at", "that", "which", "i", "we", "you", "he", "she", "they", "named", "called",
        "titled", "saying", "where", "who", "whose", "de", "d", "du", "des", "pour", "dans", "sur", "avec", "que", "qui", "qu", "a", "au", "aux", "par",
        "nomme", "appele", "intitule", "ou", "dont",
    ]
    /// Where on the Mac something is looked for: “… on the screen”, “… dans la page”.
    private static let placesHere: Set<String> = Set("""
        screen page document doc file folder app application program window tab text code chat conversation email mail message note notes
        spreadsheet sheet table list presentation slide slides project workspace sidebar menu settings history downloads desktop mac macbook computer
        laptop disk drive finder site website webpage article pdf inbox
        ecran fichier dossier appli logiciel fenetre onglet texte courriel feuille tableau liste diapo diapos projet reglages parametres historique
        telechargements bureau ordinateur ordi disque
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Whether what `range` says to look for is on this Mac, or on the screen: that is for Claude, and looking for it on the
    /// web would tell a search engine about it.
    private func isHere(_ range: Range<Int>) -> Bool {
        let keys = keys(range), last = keys.count - 1
        // “How to move a file to another folder” is asked of the web all the same.
        if ["how", "why", "comment", "pourquoi"].contains(keys[0]) { return false }
        // “… on the screen”, “… in the document”. But “games on Mac” are everywhere.
        let link = (1..<max(last, 1)).last { index in
            ["on", "in", "inside", "within", "at", "dans", "sur"].contains(keys[index]) || (keys[index] == "a" && ["l", "la"].contains(keys[index + 1]))
        }
        if let link, Self.placesHere.contains(keys[last]) {
            let between = keys[(link + 1)..<last]
            if between.isEmpty ? ["screen", "page", "document", "file", "ecran"].contains(keys[last])
                : between.allSatisfy({ InstantNames.fillers.contains($0) || ["this", "that", "ce", "cet", "cette", "open", "current"].contains($0) }) { return true }
        }
        if keys.contains(where: Self.aboutWords.contains) { return false }
        if Self.filesHere.contains(keys[last]) { return true }
        // “The budget file from last year”: the thing itself, with “the” before it.
        var isTheOne = false, isTheBest = false
        for (index, key) in keys.enumerated() {
            if ["the", "le", "la", "les", "l"].contains(key) {
                (isTheOne, isTheBest) = (true, false)
            } else if isTheOne, Self.thingsHere.contains(key), index == last || Self.afterThings.contains(keys[index + 1]) || ["word", "words", "mot", "mots"].contains(key) {
                // “The best app for drawing” isn't one the user has.
                if !isTheBest || Self.filesHere.contains(key) { return true }
            } else if Self.afterThings.contains(key) {
                isTheOne = false
            } else if ["best", "top", "most", "cheapest", "worst", "meilleur", "meilleure", "meilleurs", "meilleures"].contains(key) {
                isTheBest = true
            }
        }
        return false
    }

    /// “The meaning of the word ubiquitous” is about the word, wherever it stands.
    private static let aboutWords: Set<String> = [
        "definition", "meaning", "synonym", "synonyms", "antonym", "antonyms", "spelling", "pronunciation", "translation", "etymology", "plural",
        "signification", "synonyme", "synonymes", "traduction", "orthographe", "prononciation", "pluriel",
    ]

    /// The words of `range` as they were written, if they are all there is: nil when another command may begin in them, or
    /// when they are about something only Claude can find. `isAnywhere`: nothing says where to look, so it may be here.
    private func freeText(_ range: Range<Int>, isLabel: Bool = false, isAnywhere: Bool = false) -> String? {
        guard !range.isEmpty, range.count <= 16, !Self.expectsMore.contains(words[range.upperBound - 1].key) else { return nil }
        let keys = keys(range), isQuestion = Self.questionWords.contains(keys[0])
        // “Today’s…”, but not “Levi’s”.
        if keys.count > 1, keys[keys.count - 1] == "s", ["today", "tomorrow", "yesterday", "tonight", "it", "what", "who", "that"].contains(keys[keys.count - 2]) { return nil }
        if !isLabel, !isQuestion {
            if keys.contains(where: Self.ownWords.contains) { return nil }
            if let first = keys.first(where: { !InstantNames.fillers.contains($0) }), Self.localThings.contains(first) { return nil }
        }
        if isAnywhere, isHere(range) { return nil }
        for index in range.dropFirst() {
            let length = joiner(at: index, before: range.upperBound)
            guard length > 0 || words[index].gap >= .comma else { continue }
            let start = index + length
            guard start < range.upperBound else { return nil }
            if length > 0, words[index..<start].contains(where: { Self.sequencers.contains($0.key) }) { return nil }
            // “… and open Notes” is another command.
            if sequence(pieces(of: start..<range.upperBound), after: nil, room: InstantRequest.mostCommands) != nil { return nil }
            let word = words[start].key
            if !isQuestion, Self.actionVerbs.contains(word) || Self.frenchVerbs[word].map(Self.actionVerbs.contains) == true { return nil }
        }
        var start = words[range.lowerBound].range.lowerBound, end = words[range.upperBound - 1].range.upperBound
        // Marks that belong to the words: “C#”, “#wingsuit”, and quotation marks around some of them, but not around all.
        while end < text.endIndex, "#+*".contains(text[end]) { end = text.index(after: end) }
        if start > text.startIndex, text[text.index(before: start)] == "#" { start = text.index(before: start) }
        let quotes: Set<Character> = ["\"", "“", "”", "«", "»"]
        if text[start..<end].contains(where: quotes.contains) {
            if start > text.startIndex, quotes.contains(text[text.index(before: start)]) { start = text.index(before: start) }
            if end < text.endIndex, quotes.contains(text[end]) { end = text.index(after: end) }
        }
        let written = text[start..<end]
        let tidy = written.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return tidy.isEmpty ? nil : tidy
    }

    // MARK: Looking things up

    private func search(_ range: Range<Int>) -> Part? {
        directions(range) ?? lookUpSomewhere(range)
    }

    private static let directionStarts: [([[String]], InstantLanguage)] = [
        (InstantLists.phrases("""
            directions|get directions|get me directions|give me directions|show me directions|show directions|find directions
            open directions|find me directions|get the directions|driving directions|get driving directions
            """), .english),
        (InstantLists.phrases("""
            itineraire|l itineraire|un itineraire|directions|donne moi l itineraire|montre moi l itineraire|affiche l itineraire
            trouve l itineraire|cherche l itineraire|ouvre l itineraire|trouve moi un itineraire|donne moi un itineraire
            """), .french),
    ]

    /// What one also gets directions for, which is no place: “directions to bake a cake”. Not verbs that places are often called
    /// after, as in “post office” and “train station”.
    private static let recipeVerbs: Set<String> = Set("""
        make create use set change turn write add download upload remove delete cut get go find take put open close move send bake cook boil roast grill
        fry brew build assemble install fix repair connect reset replace clean wash paint draw sew knit crochet fold tie solve program code update apply
        register vote grow learn do become reach complete finish win unlock craft tame
        faire creer utiliser regler changer ecrire ajouter telecharger enlever supprimer couper aller trouver prendre mettre ouvrir fermer cuisiner cuire
        preparer construire assembler installer reparer brancher reinitialiser remplacer nettoyer laver peindre dessiner coudre tricoter plier resoudre
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// “Directions to get to the airport”: to the airport.
    private static let waysThere = InstantLists.phrases("get to|go to|aller a|aller au|aller aux|me rendre a|me rendre au|se rendre a|se rendre au")

    private func directions(_ range: Range<Int>) -> Part? {
        let keys = keys(range)
        for (starts, language) in Self.directionStarts {
            let links = language == .english ? (to: Set(["to"]), from: Set(["from"]))
                : (to: Set(["vers", "pour", "a", "au", "jusqu"]), from: Set(["de", "depuis", "d"]))
            guard let start = InstantLists.start(starts, of: keys), start < keys.count else { continue }
            var place = range.lowerBound + start
            var from: String?
            if links.from.contains(words[place].key) {
                // “… from A to B”
                guard let link = (place + 1..<range.upperBound).first(where: { links.to.contains(words[$0].key) }), link > place + 1,
                      link + 1 < range.upperBound, let start = freeText((place + 1)..<link) else { continue }
                from = start
                place = link
            }
            guard links.to.contains(words[place].key) else { continue }
            place += 1
            // “jusqu’à”
            if place < range.upperBound, words[place - 1].key == "jusqu", ["a", "au"].contains(words[place].key) { place += 1 }
            place += InstantLists.start(Self.waysThere, of: self.keys(place..<range.upperBound)) ?? 0
            guard place < range.upperBound else { return nil }
            var end = range.upperBound
            // “… on Google Maps” is where they go anyway.
            for link in ["on", "in", "sur", "dans"] where end - place > 3 && isPhrase([link, "google", "maps"], at: end - 3) { end -= 3 }
            if from == nil, language == .english, let link = (place + 1..<end).last(where: { words[$0].key == "from" }), link + 1 < end {
                guard let start = freeText((link + 1)..<end) else { return nil }
                from = start
                end = link
            }
            // A place may well be called “Cook”, but not “bake a cake”.
            if end - place > 1, Self.recipeVerbs.contains(words[place].key) { return nil }
            guard let to = freeText(place..<end) else { return nil }
            return Part(commands: [.search(InstantSearch(words: to, engine: .directions, from: from), .usual)], language: language, isFreeText: true)
        }
        return nil
    }

    private struct Start {
        let words: [String]
        let language: InstantLanguage
        /// “Look up” and “find” say where only together with a place: on their own they are for Claude.
        var needsPlace = false
        /// “Search the web for …”: nothing on this Mac is meant.
        var saysWeb = false
        var engine: InstantEngine?
    }

    private static let searchStarts: [Start] = {
        func all(_ list: String, _ language: InstantLanguage, needsPlace: Bool = false, saysWeb: Bool = false, engine: InstantEngine? = nil) -> [Start] {
            InstantLists.phrases(list).map {
                Start(words: $0, language: language, needsPlace: needsPlace, saysWeb: saysWeb || engine != nil, engine: engine)
            }
        }
        return (all("search for|search up|do a search for|do a search on|run a search for|do a quick search for", .english)
            + all("""
                web search for|do a web search for|search the web for|search the internet for|search the net for|search online for|search web for
                look on the web for|look online for
                """, .english, saysWeb: true)
            + all("""
                google|google for|google search|google search for|do a google search for|do a google search on|search google for
                search on google for|search in google for|look on google for
                """, .english, engine: .google)
            + all("""
                google images of|google pictures of|google photos of|search google images for|search for images of
                search for pictures of
                search for photos of|search images of|search pictures of|google image search
                """, .english, engine: .images)
            + all("search|look for|look up|lookup|find|find me|show me|look", .english, needsPlace: true)
            + all("cherche|recherche|fais une recherche sur|fais une recherche pour|cherche moi", .french)
            + all("""
                fais une recherche web sur|cherche sur le web|cherche sur internet|cherche en ligne|recherche sur internet|recherche sur le web
                """, .french, saysWeb: true)
            + all("""
                googler|google|cherche sur google|recherche sur google|recherche google|fais une recherche google sur
                fais une recherche google pour|fais une recherche google de|recherche google sur|cherche dans google
                """, .french, engine: .google)
            + all("""
                cherche des images de|cherche des photos de|cherche une image de|cherche une photo de|recherche des images de
                google images de|cherche des images d|cherche des photos d
                """, .french, engine: .images)
            + all("trouve|trouve moi|montre moi", .french, needsPlace: true)).sorted { $0.words.count > $1.words.count }
    }()

    private func lookUpSomewhere(_ range: Range<Int>) -> Part? {
        let first = range.lowerBound
        var keys = keys(range)
        if let verb = Self.frenchVerbs[keys[0]] { keys[0] = verb }

        // “Search YouTube for cats”, “cherche sur YouTube des chats”, “open the Wikipedia page for…”.
        if let found = placeFirst(range, keys) ?? googlesOwn(range) { return found }

        for start in Self.searchStarts where keys.count > start.words.count && keys.starts(with: start.words) {
            var body = (first + start.words.count)..<range.upperBound
            var engine = start.engine
            var browser = InstantBrowser.usual
            let isQuestion = Self.questionWords.contains(words[body.lowerBound].key)
            // Where to look comes last: “… on YouTube”, “… in Chrome”.
            if let place = trailingPlace(body) {
                switch place.where {
                case .engine(let named):
                    engine = named
                    body = place.rest
                case .browser(let app):
                    browser = .named(app)
                    body = place.rest
                    // “… on YouTube in Chrome”
                    if let before = trailingPlace(body), case .engine(let named) = before.where {
                        engine = named
                        body = before.rest
                    }
                case .elsewhere:
                    // “Search for the invoice in Mail” looks there; “how to add a bevel in Blender” is a question about it.
                    guard isQuestion else { return nil }
                }
            }
            if start.needsPlace, engine == nil, browser == .usual { continue }
            // “Cherche sur YouTube…”, “cherche en ligne…”, “do a search on YouTube…”: what to look for is still to come.
            if engine == nil, start.language == .french, ["sur", "dans", "en", "chez"].contains(words[body.lowerBound].key) { return nil }
            if engine == nil, ["sur", "on"].contains(start.words[start.words.count - 1]),
               InstantEngine.named(self.keys(body).joined(separator: " "), region: context.region, language: start.language) != nil { return nil }
            // “Google just…”, “google hello”: nothing to look up yet, or nothing at all.
            if start.words.count == 1, stripped(body, end: .loose).isEmpty { return nil }
            // “Okay Google, open Safari” asks for Safari, if perhaps not here.
            if start.engine == .google, start.words.count == 1, verbAndObject(stripped(body, end: .loose)) != nil { return nil }
            // “Look sad on Facebook” and “show me on YouTube” ask for nothing.
            guard !body.isEmpty, let query = freeText(body, isAnywhere: engine == nil && browser == .usual && !start.saysWeb) else { return nil }
            var search = InstantSearch(words: query, engine: engine ?? .google)
            search.isUsualEngine = engine == nil
            // “Search for images of cats”, once the place is known.
            return Part(commands: [.search(search, browser)], language: start.language, isFreeText: true)
        }
        return nil
    }

    /// “Google Maps” and “Google Docs” are things of Google's, rather than searches for “maps” and “docs”; and Google Chrome
    /// is an app.
    private func googlesOwn(_ range: Range<Int>) -> Part? {
        let name = keys(stripped(range, end: .loose))
        guard name.count > 1, name[0] == "google" else { return nil }
        // “Google Maps” may be the start of “google maps of Europe”.
        if case .one(let app) = context.apps.named(name) { return Part(commands: [.app(.open, app)], mayGoOn: true) }
        return InstantSites.named(InstantNames.squashed(name), region: context.region).map { Part(commands: [.website($0, .usual)], mayGoOn: true) }
    }

    /// The place comes before the words: “search Amazon for a desk lamp”.
    private func placeFirst(_ range: Range<Int>, _ keys: [String]) -> Part? {
        let first = range.lowerBound
        func engine(from start: Int, before link: Set<String>) -> (InstantEngine, Int)? {
            for count in stride(from: InstantEngine.mostWordsInName, through: 1, by: -1) where start + count < keys.count {
                guard link.isEmpty || link.contains(keys[start + count]) else { continue }
                let name = keys[start..<(start + count)].joined(separator: " ")
                if keys[start - 1] == "the", Self.placesByArticle.contains(name) { continue }
                let language: InstantLanguage = link.contains("pour") ? .french : .english
                guard let engine = InstantEngine.named(name, region: context.region, language: language) else { continue }
                return (engine, start + count + (link.isEmpty ? 0 : 1))
            }
            return nil
        }
        func found(_ engine: InstantEngine, _ start: Int, _ language: InstantLanguage) -> Part? {
            guard first + start < range.upperBound, let query = freeText((first + start)..<range.upperBound) else { return nil }
            return Part(commands: [.search(InstantSearch(words: query, engine: engine), .usual)], language: language, isFreeText: true)
        }
        for start in [["search", "on", "the"], ["search", "on"], ["search", "in"], ["look", "on"], ["look", "in"], ["search", "through"],
                      ["search", "the"], ["search"]] where keys.starts(with: start) {
            if let (engine, after) = engine(from: start.count, before: ["for"]) { return found(engine, after, .english) }
        }
        for start in [["cherche", "sur"], ["recherche", "sur"], ["cherche", "dans"], ["fais", "une", "recherche", "sur"]]
        where keys.starts(with: start) {
            guard let (engine, after) = engine(from: start.count, before: []) else { continue }
            let skipped = after < keys.count && keys[after] == "pour" ? 1 : 0
            let inFrench = engine.id == "wikipedia" ? InstantEngine.named("wikipedia", region: context.region, language: .french) ?? engine : engine
            return found(inFrench, after + skipped, .french)
        }
        // “Open the Wikipedia page about Ada Lovelace”
        for (page, language) in Self.wikipediaPages where keys.count > page.count && keys.starts(with: page) {
            guard let engine = InstantEngine.named("wikipedia", region: context.region, language: language) else { continue }
            return found(engine, page.count, language)
        }
        return nil
    }

    private static let wikipediaPages: [(words: [String], language: InstantLanguage)] = {
        var pages: [(words: [String], language: InstantLanguage)] = []
        for start in ["open the", "open", "show me the", "go to the", "bring up the"] {
            for page in ["page", "article", "entry"] {
                for link in ["for", "on", "about", "of"] {
                    pages += InstantLists.phrases("\(start) wikipedia \(page) \(link)").map { ($0, .english) }
                }
            }
        }
        for start in ["ouvre la", "ouvre l", "montre moi la", "va sur la"] {
            for page in ["page", "article"] {
                for link in ["sur", "de"] { pages += InstantLists.phrases("\(start) \(page) wikipedia \(link)").map { ($0, .french) } }
            }
        }
        return pages
    }()

    private enum Place {
        case engine(InstantEngine)
        case browser(InstantApp)
        /// Somewhere Wingsuit can't look, such as in an app.
        case elsewhere
    }

    /// “The wiki” is a game's or a project's own, and “the map” the one on the screen: only “wiki” is Wikipedia.
    private static let placesByArticle: Set<String> = ["wiki", "map", "maps", "plans", "carte", "images", "x", "steam", "genius"]

    /// Where to look, when that comes last: “… on YouTube”, “… in Chrome”, “… online”. Nil when the last words name no place.
    private func trailingPlace(_ range: Range<Int>) -> (where: Place, rest: Range<Int>)? {
        guard range.count >= 2 else { return nil }
        let frenchPrepositions = ["sur", "dans", "avec"]
        if ["online"].contains(words[range.upperBound - 1].key) { return (.engine(.google), range.lowerBound..<(range.upperBound - 1)) }
        for count in 1...min(4, range.count - 1) {
            let start = range.upperBound - count - 1
            let preposition = words[start].key
            guard ["on", "in", "using", "with", "via", "sur", "dans", "avec"].contains(preposition) else { continue }
            var name = Array(words[(start + 1)..<range.upperBound].map(\.key))
            let hasArticle = name.first.map { ["the", "le", "la", "l", "les"].contains($0) } ?? false
            if hasArticle { name.removeFirst() }
            guard !name.isEmpty else { continue }
            let rest = range.lowerBound..<start
            if hasArticle, Self.placesByArticle.contains(name.joined(separator: " ")) { return (.elsewhere, rest) }
            let language: InstantLanguage = frenchPrepositions.contains(preposition) ? .french : .english
            if !["with", "avec"].contains(preposition),
               let engine = InstantEngine.named(name.joined(separator: " "), region: context.region, language: language) {
                return rest.isEmpty ? nil : (.engine(engine), rest)
            }
            if case .one(let app) = context.apps.named(name) { return (InstantBrowsers.isBrowser(app.bundleID) ? .browser(app) : .elsewhere, rest) }
            let places: Set<String> = ["notes", "mail", "finder", "calendar", "files", "messages", "photos"]
            if places.contains(InstantNames.squashed(name)) { return (.elsewhere, rest) }
        }
        return nil
    }

    /// “Switch to Opus”, “use Sonnet 5.5”. `whole`: with what may stand at its end, some of which is only said of models: “… for now”.
    private func model(_ whole: Range<Int>) -> Part? {
        guard !context.models.isEmpty, !words[whole].dropFirst().contains(where: { $0.gap == .sentence }) else { return nil }
        var range = whole
        while let phrase = InstantModels.starts.first(where: { $0.count < range.count && isPhrase($0, at: range.lowerBound) }) {
            range = (range.lowerBound + phrase.count)..<range.upperBound
        }
        let ends = InstantModels.ends + Self.politeEndsLoose
        var inWingsuit = false
        while let phrase = ends.first(where: { $0.count < range.count && isPhrase($0, at: range.upperBound - $0.count) }) {
            range = range.lowerBound..<(range.upperBound - phrase.count)
            // “… in Wingsuit”. “…, Wingsuit” only calls it.
            if phrase.count > 1, phrase.last == "wingsuit" { inWingsuit = true }
        }
        guard !endsInTheMiddle(range) else { return nil }
        // “À” is no article.
        var keys = words[range].map { $0.key == "a" && text[$0.range].lowercased() == "à" ? "à" : $0.key }
        guard let first = keys.first else { return nil }
        keys[0] = Self.frenchVerbs[first] ?? first
        guard var found = InstantModels.read(keys, offered: context.models, isAnApp: { context.apps.named($0) != .none }) else { return nil }
        if inWingsuit { found.words = InstantModelWords(isWingsuits: true) }
        // “Use Opus instead”, but not “… instead of Sonnet”, which says what it is about. And “use Opus too”: there is only one model at a time.
        let all = self.keys(whole)
        found.words.goesOn = all.contains(where: Self.goesAlong.contains) || zip(all, all.dropFirst()).contains { $0 == ("as", "well") }
            || all.indices.contains { all[$0] == "instead" && all.dropFirst($0 + 1).first != "of" || all[$0] == "plutot" && all.dropFirst($0 + 1).first != "que" }
        return Part(commands: [.wingsuit(found.action)], language: found.language, mayGoOn: found.mayGoOn, model: found.words)
    }

    // MARK: Verbs and their objects

    /// How an app, a site or a folder is asked for.
    private static let verbs: [(words: [String], verb: InstantVerb)] = {
        func all(_ list: String, _ kind: InstantVerb.Kind, _ language: InstantLanguage, forApps: Bool = false, saysSite: Bool = false)
            -> [(words: [String], verb: InstantVerb)] {
            InstantLists.phrases(list).map { words in
                // “Va au calendrier”: the calendar.
                let article = words.count > 1 ? words.last.flatMap { ["au", "aux"].contains($0) ? InstantArticle($0, in: language) : nil } : nil
                return (words, InstantVerb(kind: kind, language: language, isForApps: forApps, saysSite: saysSite, article: article ?? .none))
            }
        }
        return (all("open|open up|pop open", .open, .english, forApps: true)
            + all("pull up|bring up|show|show me", .open, .english)
            + all("launch|start up|fire up|boot up|load up", .start, .english, forApps: true)
            + all("start|run|load|activate|get me", .start, .english)
            + all("switch to|switch over to|switch back to", .goTo, .english, forApps: true)
            + all("""
                go to|go over to|go back to|take me to|bring me to|jump to|focus|focus on|head to|head over to|go into|change to
                """, .goTo, .english)
            + all("visit|browse to|navigate to|go on|get on", .visit, .english)
            + all("open the website|open the site|open website|pull up the website", .visit, .english, saysSite: true)
            + all("quit|quit out of|shut down the app", .quit, .english, forApps: true)
            + all("close|exit|close out of|close out|exit out of|get out of|close down", .quit, .english)
            + all("hide", .hide, .english)
            + all("ouvre|ouvre moi", .open, .french, forApps: true)
            + all("affiche|montre|montre moi|affiche moi", .open, .french)
            + all("lance|demarre|lance moi", .start, .french, forApps: true)
            + all("mets moi|active", .start, .french)
            + all("passe a|passe sur|passe au|bascule sur|bascule vers", .goTo, .french, forApps: true)
            + all("""
                va sur|va dans|va a|va au|va aux|vas sur|vas dans|retourne a|retourne sur|retourne dans|reviens a|reviens sur|reviens dans
                amene moi sur|amene moi a|rends toi sur
                """, .goTo, .french)
            + all("visite|navigue vers|navigue sur", .visit, .french)
            + all("""
                ouvre le site|ouvre le site de|va sur le site|va sur le site de|ouvre le site web|ouvre le site web de
                """, .visit, .french, saysSite: true)
            + all("quitte", .quit, .french, forApps: true)
            + all("ferme", .quit, .french)
            + all("cache|masque", .hide, .french)).sorted { $0.words.count > $1.words.count }
    }()

    private func verbAndObject(_ range: Range<Int>) -> Part? {
        guard !range.isEmpty else { return nil }
        var keys = keys(range)
        if let verb = Self.frenchVerbs[keys[0]] { keys[0] = verb }
        // “Bring Safari to the front”
        for end in [["to", "the", "front"], ["to", "front"], ["forward"], ["au", "premier", "plan"], ["devant"]]
        where ["bring", "mets", "put", "ramene"].contains(keys[0]) && keys.count > end.count + 1 && Array(keys.suffix(end.count)) == end {
            let verb = InstantVerb(kind: .open, language: ["bring", "put"].contains(keys[0]) ? .english : .french, isForApps: true)
            return object((range.lowerBound + 1)..<(range.upperBound - end.count), after: verb)
        }
        // The longest verb first: “show me” before “show”. The next one may still fit: “open up”, then “open”. But “me” is
        // never the start of a name.
        for entry in Self.verbs where keys.count > entry.words.count && keys.starts(with: entry.words) {
            if ["me", "us", "moi", "nous"].contains(keys[entry.words.count]) { continue }
            if let found = object((range.lowerBound + entry.words.count)..<range.upperBound, after: entry.verb) { return found }
        }
        return nil
    }

    private static let settingsWords: Set<String> = [
        "settings", "setting", "preferences", "preference", "prefs", "reglages", "reglage", "parametres", "parametre",
    ]
    private static let browserNames: Set<String> = [
        "browser", "webbrowser", "internetbrowser", "defaultbrowser", "internet", "navigateur", "navigateurweb", "navigateurinternet",
    ]

    /// What `range` names, after `verb`; nil if nothing on this Mac, nor a website, goes by that name, or if something else may
    /// well be meant (see `InstantNaming`). `isCarriedOn`: the verb was said for something before it, as in “open Notes and
    /// Safari”.
    private func object(_ range: Range<Int>, after verb: InstantVerb, isCarriedOn: Bool = false) -> Part? {
        guard !range.isEmpty, range.count <= 8 else { return nil }
        func part(_ command: InstantCommand, mayGoOn: Bool = false) -> Part {
            Part(commands: [command], language: verb.language, verb: verb, mayGoOn: mayGoOn)
        }
        let keys = keys(range)

        // An address: “example.com”, or “example dot com” as it is said.
        if range.count == 1, words[range.lowerBound].isAddress, verb.opens {
            return InstantSite(written: words[range.lowerBound].key).map { part(.website($0, .usual)) }
        }
        if keys.count >= 3, let end = keys.last, InstantText.addressEnds.contains(end), ["dot", "point"].contains(keys[keys.count - 2]),
           verb.opens {
            let host = keys.dropLast(2).joined()
            guard host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            return InstantSite(written: "\(host).\(end)").map { part(.website($0, .usual)) }
        }

        let (said, names) = InstantArticle.split(keys, in: verb.language), article = said == .none ? verb.article : said
        let (appNames, isCalledApp) = withoutAppWord(names, verb.language)
        // “Open Safari and zoom…” may go on with “in”.
        let mayBeVerb = isCarriedOn && names.first.map { Self.actionVerbs.contains($0) || Self.frenchVerbs[$0] != nil } ?? false
        /// The app by that name, if there is one, and what else it is.
        func app(_ names: [String], isCalledApp: Bool) -> Part? {
            guard case .one(let app) = context.apps.named(names, in: verb.language),
                  InstantNaming.isApp(InstantNames.squashed(names), after: article, verb, isCalledApp: isCalledApp) else { return nil }
            // Nor is an app nobody knows meant, that is called “Search”.
            if mayBeVerb, !InstantApps.isKnown(app) { return nil }
            // The Finder is always there.
            if verb.kind == .quit, app.bundleID == InstantApp.finderID { return nil }
            let action: InstantAppAction = verb.opens ? .open : verb.kind == .quit ? .quit : .hide
            // “Open Find My”, which may also be the start of “open Find My iPhone”.
            let endsLikeThis = names.last.map(Self.neverLast.contains) ?? false
            var part = part(.app(action, app), mayGoOn: mayBeVerb || endsLikeThis || context.apps.mayGoOn(names))
            part.endsLikeThis = endsLikeThis
            return part
        }
        if !verb.opens { return app(appNames, isCalledApp: isCalledApp) }

        // “… in Chrome”, “… in a new tab”
        if let (site, browser) = inBrowser(range, verb) { return part(.website(site, browser)) }

        if verb.kind != .visit, verb.kind != .start {
            if let command = settings(keys) ?? folder(names, after: article, verb) { return part(command) }
        }
        let (siteNames, saysSite) = withoutSiteWord(names), isCalledSite = saysSite || verb.saysSite
        if verb.kind != .visit, !isCalledSite {
            if Self.browserNames.contains(InstantNames.squashed(appNames)) { return part(.browser) }
            switch context.apps.named(appNames, in: verb.language) {
            case .several: return nil
            case .one: if let found = app(appNames, isCalledApp: isCalledApp) { return found }
            // It has the same name with “app” in it, as the App Store does.
            case .none: if isCalledApp, let found = app(names, isCalledApp: true) { return found }
            }
        }
        if !isCalledApp {
            let name = InstantNames.squashed(siteNames)
            if let site = InstantSites.named(name, region: context.region),
               InstantNaming.isSite(name, own: InstantSites.article(of: name), after: article, keys, verb, isCalledSite: isCalledSite) {
                return part(.website(site, .usual), mayGoOn: mayBeVerb || context.apps.mayGoOn(siteNames))
            }
        }
        // Said as a name, or called an app, and close to one only: a slip of the ear.
        guard verb.kind != .visit, !isCalledSite, verb.isForApps, !isCarriedOn, article == .none || (isCalledApp && article != .any),
              let app = context.apps.misheard(appNames, in: verb.language) else { return nil }
        return part(.app(.open, app))
    }

    /// “The Safari app”, “l’application Safari”: Safari.
    private func withoutAppWord(_ names: [String], _ language: InstantLanguage) -> (names: [String], wasThere: Bool) {
        let words: Set<String> = ["app", "application", "program", "programme", "appli", "logiciel"]
        guard names.count > 1 else { return (names, false) }
        if words.contains(names[names.count - 1]) {
            // “Les réglages de l’app” belong to an app.
            return Self.neverLast.contains(names[names.count - 2]) ? (names, false) : (names.dropLast(), true)
        }
        guard words.contains(names[0]), names[1] != "store" else { return (names, false) }
        let rest = Array(names.dropFirst())
        // “The app Notes” is said for Notes. But “the app settings”, “the app’s preview” and the like belong to an app.
        if language == .english, rest[0] == "s" || Self.settingsWords.contains(rest[0]) || InstantNaming.isOnScreen(InstantNames.squashed(rest)) {
            return (names, false)
        }
        return (rest, true)
    }

    private func withoutSiteWord(_ names: [String]) -> (names: [String], wasThere: Bool) {
        for end in [["web", "site"], ["website"], ["site"], ["web", "page"], ["webpage"], ["homepage"], ["home", "page"], ["online"],
                    ["web"], ["en", "ligne"]]
        where names.count > end.count && Array(names.suffix(end.count)) == end {
            return (Array(names.dropLast(end.count)), true)
        }
        guard names.count > 1, ["site", "website", "page"].contains(names[0]) else { return (names, false) }
        var rest = Array(names.dropFirst())
        if rest.count > 1, ["web", "de", "d"].contains(rest[0]) { rest.removeFirst() }
        return (rest, true)
    }

    /// A site and the browser it is to open in.
    private func inBrowser(_ range: Range<Int>, _ verb: InstantVerb) -> (InstantSite, InstantBrowser)? {
        let links: Set<String> = ["in", "on", "with", "using", "dans", "avec", "sur"]
        guard range.count >= 3, let link = range.dropFirst().last(where: { links.contains(words[$0].key) }),
              link + 1 < range.upperBound else { return nil }
        let place = InstantNames.core(keys((link + 1)..<range.upperBound))
        var browser: InstantBrowser?
        if case .one(let app) = context.apps.named(place), InstantBrowsers.isBrowser(app.bundleID) { browser = .named(app) }
        if [["new", "tab"], ["nouvel", "onglet"], ["another", "tab"]].contains(place) { browser = .inFront }
        if Self.browserNames.contains(InstantNames.squashed(place)) { browser = .usual }
        guard let browser else { return nil }
        let site = range.lowerBound..<link
        if site.count == 1, words[site.lowerBound].isAddress { return InstantSite(written: words[site.lowerBound].key).map { ($0, browser) } }
        let (article, names) = InstantArticle.split(keys(site), in: verb.language), (siteNames, isCalledSite) = withoutSiteWord(names)
        let name = InstantNames.squashed(siteNames)
        // A browser is for websites: “open Medium in Safari” is as clear as “go to Medium”.
        let clear = InstantVerb(kind: .visit, language: verb.language, saysSite: verb.saysSite)
        guard let found = InstantSites.named(name, region: context.region),
              InstantNaming.isSite(name, own: InstantSites.article(of: name), after: article, keys(site), clear, isCalledSite: isCalledSite || verb.saysSite)
        else { return nil }
        return (found, browser)
    }

    /// A page of System Settings, or System Settings itself.
    private func settings(_ names: [String]) -> InstantCommand? {
        let core = InstantNames.core(names)
        // “System settings to Sound”
        for start in [["system", "settings", "to"], ["system", "settings", "at"], ["system", "settings", "on"],
                      ["system", "preferences", "to"], ["settings", "to"]] where core.count > start.count && core.starts(with: start) {
            return InstantSettingsPages.named(InstantNames.squashed(Array(core.dropFirst(start.count))), alone: false).map { .settingsPage($0) }
        }
        guard let word = core.firstIndex(where: Self.settingsWords.contains) else {
            return InstantSettingsPages.named(InstantNames.squashed(core), alone: true).map { .settingsPage($0) }
        }
        var rest = core
        rest.remove(at: word)
        // “Settings for the keyboard”, “sound preferences”
        if word == 0, let link = rest.first, ["for", "of", "pour"].contains(link) { rest.removeFirst() }
        if word == 0 || word == core.count - 1 {
            // “The app settings”, “les réglages de l’app”: those of the app in front, not the Mac's.
            if core.count == 2, let other = rest.first, ["app", "application", "appli"].contains(other),
               word == 1 || core[0].hasPrefix("reglage") || core[0].hasPrefix("parametre") { return nil }
            // “Mac settings”, “the settings app”: the app, which is found by name.
            rest.removeAll { ["mac", "system", "systeme", "app", "macos", "computer", "ordinateur", "page", "pane"].contains($0) }
            guard !rest.isEmpty else { return nil }
            return InstantSettingsPages.named(InstantNames.squashed(rest), alone: false).map { .settingsPage($0) }
        }
        return nil
    }

    /// “Wi-Fi settings”, without a verb: naming a page says what is wanted.
    private func settingsPage(_ range: Range<Int>) -> Part? {
        let isFrench = keys(range).contains { ["reglages", "reglage", "parametres", "parametre"].contains($0) }
        // English has the word at the end, and French at the start: “settings for my camera” may be about the camera.
        guard range.count <= 6, let word = isFrench ? keys(range).first(where: { !InstantNames.fillers.contains($0) }) : keys(range).last,
              Self.settingsWords.contains(word), let command = settings(keys(range)) else { return nil }
        return Part(commands: [command], language: isFrench ? .french : nil)
    }

    private func folder(_ names: [String], after article: InstantArticle, _ verb: InstantVerb) -> InstantCommand? {
        var core = InstantNames.core(names)
        var isCalledFolder = false
        // “… in the Finder” is where folders show.
        for end in [["in", "finder"], ["dans", "finder"]] where core.count > 2 && Array(core.suffix(2)) == end {
            core.removeLast(2)
            isCalledFolder = true
        }
        if core.count > 1, let last = core.last, ["folder", "directory", "folders"].contains(last) {
            core.removeLast()
            isCalledFolder = true
        } else if core.count > 1, ["folder", "dossier", "repertoire"].contains(core[0]) {
            core.removeFirst()
            isCalledFolder = true
        }
        let name = InstantNames.squashed(core)
        guard let folder = InstantFolder.named(name), isCalledFolder || !InstantFolder.needsToBeCalledFolder(name),
              InstantNaming.isFolder(name, after: article, verb, isCalledFolder: isCalledFolder) else { return nil }
        return .folder(folder)
    }

    /// “Put Safari on the left half”: the app, then its window. Read as if it said “the window”.
    private func placedApp(_ range: Range<Int>) -> Part? {
        guard range.count >= 2, range.count <= 14 else { return nil }
        let first = range.lowerBound
        let verbs: Set<String> = ["put", "move", "snap", "send", "tile", "place", "make", "maximize", "maximise", "center", "centre",
                                  "mets", "deplace", "agrandis", "passe"]
        guard verbs.contains(Self.frenchVerbs[words[first].key] ?? words[first].key) else { return nil }
        for count in stride(from: min(4, range.count - 1), through: 1, by: -1) {
            let place = (first + 1)..<(first + 1 + count)
            let isFrench = Self.frenchVerbs[words[first].key] != nil && words[first].key != "place"
            // Much else on a screen is put to the left: “move the preview to the left”.
            let verb = InstantVerb(kind: .hide, language: isFrench ? .french : .english)
            let (article, names) = InstantArticle.split(keys(place), in: verb.language), (appNames, isCalledApp) = withoutAppWord(names, verb.language)
            guard case .one(let app) = context.apps.named(appNames, in: verb.language),
                  InstantNaming.isApp(InstantNames.squashed(appNames), after: article, verb, isCalledApp: isCalledApp) else { continue }
            let core = [Self.frenchVerbs[words[first].key] ?? words[first].key, isFrench ? "fenetre" : "window"]
                + InstantNames.core(keys(place.upperBound..<range.upperBound)).filter { !InstantNames.fillers.contains($0) }
            guard let found = InstantPhrases.command(for: core, numbers: []), case .window(let action) = found.command else { continue }
            switch action {
            case .place, .fullScreen(true), .nextDisplay: return Part(commands: [.app(.open, app), found.command], language: found.language)
            default: return nil
            }
        }
        return nil
    }

    // MARK: Questions

    private func question(_ range: Range<Int>) -> Part? {
        time(range) ?? day(range) ?? worked(range)
    }

    private static let timeQuestions: Set<String> = [
        "what time is it", "what s time", "what is time", "what s current time", "what is current time", "what time it is", "time",
        "current time", "tell me time", "what time is it now", "what time is it right now",
        "tell me what time it is", "do you know what time it is", "quelle heure est il", "quelle heure il est",
        "il est quelle heure", "c est quelle heure", "heure", "dis moi quelle heure il est", "quelle est heure", "dis moi heure",
    ]

    /// “What time is it in Tokyo”
    private func time(_ range: Range<Int>) -> Part? {
        for link in range.dropFirst().reversed() where ["in", "at", "a", "au", "en", "aux", "for"].contains(words[link].key) {
            let question = keys(range.lowerBound..<link).filter { !InstantNames.fillers.contains($0) }.joined(separator: " ")
            guard Self.timeQuestions.contains(question), link + 1 < range.upperBound else { continue }
            var place = (link + 1)..<range.upperBound, region = ""
            // “… in Vancouver, Canada” is there; “… in London, Ontario” isn't the London known here.
            if let comma = place.dropFirst().first(where: { words[$0].gap == .comma }) {
                region = InstantNames.squashed(keys(comma..<place.upperBound))
                place = place.lowerBound..<comma
            }
            guard let city = InstantCity.named(InstantNames.squashed(keys(place))), region.isEmpty || city.isIn(region) else { return nil }
            let isFrench = question.contains("heure")
            return Part(commands: [.answer(.time(city))], language: isFrench ? .french : .english, endsLikeThis: true)    // “… in LA”
        }
        // “Eastern time”, “Tokyo time”
        if keys(range).last == "time", range.count >= 2 {
            let isAsked = [["what", "s"], ["what", "is"]].contains(Array(keys(range).prefix(2)))
            let start = isAsked ? range.lowerBound + 2 : range.lowerBound, end = range.upperBound
            // “Nice time”, “reunion time”, “chili time”
            let isWord = !isAsked && end - start == 2 && ["nice", "reunion", "chili", "suede", "cap", "centre", "turkey"].contains(words[start].key)
            func city(_ range: Range<Int>) -> InstantCity? { isWord ? nil : InstantCity.named(InstantNames.squashed(keys(range))) }
            if start < end - 1, let city = city(start..<end) ?? city(start..<(end - 1)) {
                return Part(commands: [.answer(.time(city))], language: .english)
            }
        }
        return nil
    }

    private static let months: [String: Int] = {
        let names = ["january jan janvier", "february feb fevrier", "march mar mars", "april apr avril", "may mai", "june jun juin",
                     "july jul juillet", "august aug aout", "september sep sept septembre", "october oct octobre", "november nov novembre",
                     "december dec decembre"]
        var table: [String: Int] = [:]
        for (index, all) in names.enumerated() { for name in all.split(separator: " ") { table[String(name)] = index + 1 } }
        return table
    }()
    private static let weekdays: [String: Int] = {
        let names = ["sunday sun dimanche", "monday mon lundi", "tuesday tue tues mardi", "wednesday wed mercredi",
                     "thursday thu thurs jeudi", "friday fri vendredi", "saturday sat samedi"]
        var table: [String: Int] = [:]
        for (index, all) in names.enumerated() { for name in all.split(separator: " ") { table[String(name)] = index + 1 } }
        return table
    }()

    /// The day `range` names, all of it: “December 25”, “the 25th of December 2027”, “Easter”, “next Friday”.
    private func namedDay(_ range: Range<Int>) -> InstantDay? {
        var keys = keys(range).filter { !["the", "le", "la", "l", "of", "de", "du", "d", "next", "coming", "prochain", "on"].contains($0) }
        guard !keys.isEmpty, keys.count <= 6 else { return nil }
        if let holiday = InstantHoliday.named(InstantNames.squashed(keys)) { return .holiday(holiday) }
        switch keys {
        case ["tomorrow"], ["demain"]: return .tomorrow
        case ["weekend"], ["week", "end"], ["fin", "semaine"]: return .weekend
        case ["end", "month"], ["fin", "mois"]: return .endOfMonth
        case ["end", "year"], ["fin", "annee"]: return .endOfYear
        default: break
        }
        if keys.count == 1, let weekday = Self.weekdays[keys[0]] { return .weekday(weekday) }
        // “Friday, December 25”: the date says it all.
        if keys.count > 2, Self.weekdays[keys[0]] != nil { keys.removeFirst() }
        guard let monthIndex = keys.firstIndex(where: { Self.months[$0] != nil }), let month = Self.months[keys[monthIndex]] else { return nil }
        keys.remove(at: monthIndex)
        var numbers: [Int] = []
        for key in keys {
            guard let number = Int(key) ?? InstantNumbers.ordinal(key) else { return nil }
            numbers.append(number)
        }
        guard let day = numbers.first, (1...31).contains(day), numbers.count <= 2 else { return nil }
        if numbers.count == 2, !(1...9999).contains(numbers[1]) || numbers[1] < 100 { return nil }
        return .date(month: month, day: day, year: numbers.count == 2 ? numbers[1] : nil)
    }

    /// A time of day: “5 pm”, “17 h 30”, “noon”, or “5:30”, which in English may be in the morning or in the afternoon.
    private func timeOfDay(_ range: Range<Int>, _ language: InstantLanguage) -> InstantMoment? {
        var keys = keys(range).filter { !["the", "o", "clock", "sharp", "pile", "a", "l"].contains($0) }
        switch keys {
        case ["noon"], ["midday"], ["midi"]: return .time(hour: 12, minute: 0)
        case ["midnight"], ["minuit"]: return .time(hour: 0, minute: 0)
        default: break
        }
        guard keys.count <= 4, !keys.isEmpty else { return nil }
        var isAfternoon: Bool?
        if let last = keys.last, ["am", "a.m", "pm", "p.m"].contains(last) {
            isAfternoon = last.hasPrefix("p")
            keys.removeLast()
        }
        var parts = keys.flatMap { $0.split(separator: ":").map(String.init) }
        let hasHours = parts.contains { ["h", "heure", "heures"].contains($0) }
        parts.removeAll { ["h", "heure", "heures"].contains($0) }
        // “5” alone could be anything.
        guard isAfternoon != nil || hasHours || keys.contains(where: { $0.contains(":") }), (1...2).contains(parts.count),
              let hour = Int(parts[0]), let minute = parts.count == 2 ? Int(parts[1]) : 0,
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        if let isAfternoon {
            guard (1...12).contains(hour) else { return nil }
            return .time(hour: hour % 12 + (isAfternoon ? 12 : 0), minute: minute)
        }
        // “17:30” and “05:30” are on a clock with 24 hours, and so is all of French.
        let hasTwelveHours = language == .english && !hasHours && (1...12).contains(hour) && !parts[0].hasPrefix("0")
        return hasTwelveHours ? .clock(hour: hour, minute: minute) : .time(hour: hour, minute: minute)
    }

    /// How questions about a day or a time begin, by what they ask.
    private static let untilStarts: [(phrases: [[String]], unit: InstantTimeUnit?, language: InstantLanguage)] = [
        (InstantLists.phrases("""
            how long until|how long till|how long is it until|how long is it till|how long before|how long to|how much time until
            how much longer until|how many days until|how many days till|how many days to|how many days before
            how many days are there until|how many days are left until|how many days left until|how many days is it until|days until
            days till|how many sleeps until|how many sleeps till|how many more days until|countdown to|time until
            """), nil, .english),
        (InstantLists.phrases("how many weeks until|how many weeks till|how many weeks before|weeks until"), .weeks, .english),
        (InstantLists.phrases("how many months until|how many months till|how many months before|months until"), .months, .english),
        (InstantLists.phrases("how many hours until|how many hours till|how many hours before|hours until"), .hours, .english),
        (InstantLists.phrases("how many minutes until|how many minutes till|how many minutes before|minutes until"), .minutes, .english),
        (InstantLists.phrases("""
            combien de temps avant|combien de temps jusqu a|combien de jours avant|combien de jours jusqu a
            combien de jours reste t il avant|combien de jours il reste avant|il reste combien de jours avant
            il reste combien de temps avant|combien de temps il reste avant|combien de temps reste t il avant
            combien de dodos avant|dans combien de temps est
            dans combien de jours est|dans combien de temps c est|dans combien de jours c est|dans combien de jours
            dans combien de temps|jours avant
            """), nil, .french),
        (InstantLists.phrases("combien de semaines avant|combien de semaines jusqu a"), .weeks, .french),
        (InstantLists.phrases("combien de mois avant|combien de mois jusqu a"), .months, .french),
        (InstantLists.phrases("combien d heures avant|combien d heures jusqu a"), .hours, .french),
        (InstantLists.phrases("combien de minutes avant|combien de minutes jusqu a"), .minutes, .french),
    ]
    private static let whenStarts: [([[String]], InstantLanguage)] = [
        (InstantLists.phrases("when is|when s|what date is|what s the date of|what is the date of|what day and date is"), .english),
        (InstantLists.phrases("""
            quand est|quand c est|c est quand|quand est ce que c est|quelle est la date de|quelle date est|quand tombe
            """), .french),
    ]
    private static let sinceStarts: [([[String]], InstantLanguage)] = [
        (InstantLists.phrases("""
            how long since|how long ago was|how many days since|how many days ago was|how long has it been since
            how many days has it been since|days since|how many weeks since
            """), .english),
        (InstantLists.phrases("combien de jours depuis|combien de temps depuis|depuis combien de jours"), .french),
    ]
    private static let weekdayStarts: [([[String]], InstantLanguage)] = [
        (InstantLists.phrases("""
            what day is|what day of the week is|what weekday is|which day is|what day will be|what day of the week will be
            """), .english),
        (InstantLists.phrases("""
            quel jour tombe|quel jour est|c est quel jour|quel jour de la semaine est|quel jour de la semaine tombe|quel jour sera
            """), .french),
    ]
    private static let wasStarts: [([[String]], InstantLanguage)] = [
        (InstantLists.phrases("what day was|what day of the week was|what weekday was|which day was"), .english),
        (InstantLists.phrases("quel jour etait|quel jour tombait|c etait quel jour|quel jour de la semaine etait"), .french),
    ]
    private static let fallsStarts = InstantLists.phrases("what day does|what day of the week does|what day will|what day of the week will")

    /// Which day a date is, and how long until or since.
    private func day(_ range: Range<Int>) -> Part? {
        let keys = keys(range)
        func rest(_ count: Int, dropping end: Int = 0) -> Range<Int> { (range.lowerBound + count)..<(range.upperBound - end) }
        /// What comes after the longest of the starts the words begin with, if anything does.
        func after(_ starts: [([[String]], InstantLanguage)]) -> [(rest: Range<Int>, language: InstantLanguage)] {
            starts.compactMap { phrases, language in InstantLists.start(phrases, of: keys.dropLast()).map { (rest($0), language) } }
        }
        func answer(_ question: InstantQuestion, _ language: InstantLanguage) -> Part { Part(commands: [.answer(question)], language: language) }
        for (phrases, unit, language) in Self.untilStarts {
            guard let start = InstantLists.start(phrases, of: keys.dropLast()) else { continue }
            if let day = namedDay(rest(start)) { return answer(.until(.day(day), in: unit), language) }
            if let time = timeOfDay(rest(start), language) { return answer(.until(time, in: unit), language) }
        }
        for (rest, language) in after(Self.whenStarts) {
            if let day = namedDay(rest) { return answer(.when(day), language) }
        }
        for (rest, language) in after(Self.sinceStarts) {
            if let day = namedDay(rest), day != .tomorrow { return answer(.since(day), language) }
        }
        for (rest, language) in after(Self.weekdayStarts) {
            if let day = namedDay(rest) { return answer(.weekday(day), language) }
        }
        for (rest, language) in after(Self.wasStarts) {
            guard let day = namedDay(rest) else { continue }
            switch day {
            case .date, .weekday: return answer(.was(day), language)
            case .holiday(let holiday) where !holiday.isSeason: return answer(.was(day), language)
            default: break
            }
        }
        // “What day does Christmas fall on”, “Noël tombe quel jour”
        if let count = InstantLists.start(Self.fallsStarts, of: keys) {
            for end in [["fall", "on"], ["fall"], ["land", "on"], ["be"]]
            where keys.count > count + end.count && Array(keys.suffix(end.count)) == end {
                if let day = namedDay(rest(count, dropping: end.count)) { return answer(.weekday(day), .english) }
            }
        }
        for end in [["tombe", "quel", "jour"], ["c", "est", "quel", "jour"], ["est", "quel", "jour"]]
        where keys.count > end.count && Array(keys.suffix(end.count)) == end {
            if let day = namedDay(rest(0, dropping: end.count)) { return answer(.weekday(day), .french) }
        }
        return nil
    }

    // MARK: Sums and units

    /// What comes before the question itself, such as “what’s”.
    private static let askingStarts: [(words: [String], language: InstantLanguage)] = {
        func all(_ list: String, _ language: InstantLanguage) -> [(words: [String], language: InstantLanguage)] {
            InstantLists.phrases(list).map { ($0, language) }
        }
        return (all("""
                what s|what is|what are|how much is|how much s|how many is|calculate|compute|work out|figure out|solve|evaluate
                tell me what|tell me what s|tell me what is|tell me|what does|what do|do the math|give me|how far is|how long is
                how tall is|how high is|how heavy is|how hot is|how cold is|how fast is|how big is
                """, .english)
            + all("""
                combien font|combien fait|combien ca fait|combien est ce que ca fait|combien|ca fait combien|ca fait|c est combien
                c est quoi|quel est|quelle est|quel est le resultat de|calcule|calcule moi|dis moi combien font|dis moi combien fait
                donne moi|qu est ce que
                """, .french)).sorted { $0.words.count > $1.words.count }
    }()
    private static let askingEnds: [(words: [String], language: InstantLanguage)] = {
        func all(_ list: String, _ language: InstantLanguage) -> [(words: [String], language: InstantLanguage)] {
            InstantLists.phrases(list).map { ($0, language) }
        }
        return (all("equals|equal|equal to|equals what|is what|is|make|makes|come to", .english)
            + all("""
                egale|egal|egale combien|ca fait combien|fait combien|font combien|donne combien|ca donne combien|c est combien
                """, .french)).sorted { $0.words.count > $1.words.count }
    }()

    private static let frenchSumWords: Set<String> = [
        "fois", "moins", "divise", "multiplie", "racine", "carree", "de", "du", "dans", "en", "moitie", "tiers", "quart", "pour",
        "pourcent", "puissance", "ajoute", "additionne", "soustrais", "carre", "au", "exposant",
    ]
    private static let englishSumWords: Set<String> = [
        "times", "minus", "divided", "multiplied", "of", "over", "squared", "cubed", "root", "to", "in", "into", "off", "add",
        "subtract", "multiply", "divide", "by", "power", "what",
    ]

    private func worked(_ whole: Range<Int>) -> Part? {
        var range = whole
        var language: InstantLanguage?
        var isAsked = false
        if let start = Self.askingStarts.first(where: { keys(range).starts(with: $0.words) && range.count > $0.words.count }) {
            range = (range.lowerBound + start.words.count)..<range.upperBound
            language = start.language
            isAsked = true
        }
        if let end = Self.askingEnds.first(where: { Array(keys(range).suffix($0.words.count)) == $0.words && range.count > $0.words.count }) {
            range = range.lowerBound..<(range.upperBound - end.words.count)
            language = language ?? end.language
            isAsked = true
        }
        // Words that are only French decide; “12 × 8” is answered in the language of the Mac.
        let isFrench = keys(range).contains(where: Self.frenchSumWords.contains)
        // “1000 go en to”, “2 to en go”: there, “to” is a terabyte.
        let isEnglish = range.contains { index in
            let isTerabyte = words[index].key == "to" && (index == range.upperBound - 1 || index > range.lowerBound && InstantNumbers.digits(words[index - 1].key) != nil)
            return !isTerabyte && Self.englishSumWords.contains(words[index].key)
        }
        let told = isFrench == isEnglish ? language : isFrench ? .french : .english, spoken = told ?? context.language

        // “… in l” ends in a unit.
        if let conversion = conversion(range, isAsked: isAsked, spoken) {
            return Part(commands: [.answer(.conversion(conversion))], language: told, endsLikeThis: true)
        }
        if let text = share(whole, spoken) { return Part(commands: [.answer(.workedOut(text))], language: told) }
        guard let sum = InstantMath.sum(words[range], in: text, isAsked: isAsked, format: context.numbers(spoken)) else { return nil }
        return Part(commands: [.answer(.sum(sum))], language: told)
    }

    /// “What percent of 80 is 20”, “20 is what percent of 80”.
    private func share(_ range: Range<Int>, _ language: InstantLanguage) -> String? {
        guard let core = cores(range).last, core.numbers.count == 2 else { return nil }
        let (one, other) = (core.numbers[0], core.numbers[1]), format = context.numbers(language)
        // The second number is the part here, and the first one below.
        let wholeFirst: Set<String> = [
            "what percent of # is #", "what percentage of # is #", "what s percentage of # is #", "what per cent of # is #",
            "quel pourcentage by # represente #", "quel pourcentage by # est #", "quel pourcentage by # fait #",
        ]
        let partFirst: Set<String> = [
            "# is what percent of #", "# is what percentage of #", "what percentage is # of #", "what percent is # of #",
            "# of # as percentage", "# out of # as percentage", "what s # out of # as percentage",
            "what is # out of # as percentage",
            "# out of # in percent", "what s # out of # in percent", "# c est quel pourcentage by #",
            "# represente quel pourcentage by #", "# est quel pourcentage by #", "quel pourcentage est # by #",
            "# sur # en pourcentage", "# sur # en percent",
            "what s # of # as percentage", "what is # of # as percentage",
        ]
        let key = core.keys.joined(separator: " ")
        if wholeFirst.contains(key) { return InstantMath.share(other, of: one, format: format) }
        if partFirst.contains(key) { return InstantMath.share(one, of: other, format: format) }
        return nil
    }

    private func conversion(_ range: Range<Int>, isAsked: Bool, _ language: InstantLanguage) -> InstantConversion? {
        var range = range
        let connectors: Set<String> = ["in", "to", "into", "as", "en", "vers", "equals", "equal", "is"]
        func unit(_ start: Int, _ end: Int) -> (InstantUnit, Int)? {
            guard start < end else { return nil }
            return InstantUnit.read(words[start..<end], region: context.region)
        }
        /// An amount and its unit: “5 miles”, “an inch”, “5 feet 10 inches”.
        func amount(_ start: Int, _ end: Int) -> (InstantConversion.Amount, InstantUnit, Int)? {
            var index = start
            var value = Decimal(1)
            // “-40 F”, “minus 10 degrees Celsius”: only temperatures go below zero.
            if index < end, ["-", "minus", "moins", "negative"].contains(words[index].key) {
                guard let (positive, unit, next) = amount(index + 1, end), unit.kind == .temperature else { return nil }
                return (.init(-positive.whole), unit, next)
            }
            if index < end, let (read, count) = InstantNumbers.read(words[index..<end]) {
                value = read
                index += count
            } else if index < end, ["a", "an", "one", "un", "une", "l"].contains(words[index].key) {
                index += 1
            } else {
                return nil
            }
            guard let (first, count) = unit(index, end) else { return nil }
            index += count
            // “5 feet 10”, “6 foot 2 inches”: the rest in the next smaller one.
            if first.id == "ft" {
                var next = index
                if next < end, ["and", "et"].contains(words[next].key) { next += 1 }
                if next < end, let (more, used) = InstantNumbers.read(words[next..<end]), more < 12 {
                    var after = next + used
                    if let (inches, count) = unit(after, end), inches.id == "in",
                       after + count == end || connectors.contains(words[after + count].key) {
                        after += count
                        return (.init(value, inches: more), first, after)
                    }
                    if after < end, connectors.contains(words[after].key) { return (.init(value, inches: more), first, after) }
                }
            }
            return (.init(value), first, index)
        }

        if let first = keys(range).first, ["convert", "change", "convertis", "convertir", "turn"].contains(first) {
            range = (range.lowerBound + 1)..<range.upperBound
        }
        guard range.count >= 3 else { return nil }
        // “How many centimeters are in an inch”, “combien de pouces dans un pied”
        var start = range.lowerBound
        if keys(range).starts(with: ["how", "many"]) || keys(range).starts(with: ["how", "much"]) { start += 2 }
        if ["combien"].contains(words[start].key) { start += 1 }
        while start < range.upperBound, ["de", "d", "y", "a", "t", "il"].contains(words[start].key) { start += 1 }
        if let (to, count) = unit(start, range.upperBound) {
            var next = start + count
            let links = next
            let between: Set<String> = ["are", "is", "there", "in", "make", "do", "does", "equal", "to",
                                        "dans", "y", "a", "t", "il", "fait", "font", "ca", "est", "ce", "c"]
            while next < range.upperBound, between.contains(words[next].key),
                  !(words[next].key == "a" && next > links && amount(next, range.upperBound)?.2 == range.upperBound) { next += 1 }
            if next > links, let (value, from, end) = amount(next, range.upperBound), end == range.upperBound {
                return InstantConversion(value, from: from, to: to, region: context.region)
            }
        }
        // “5 miles in kilometers”
        guard let (value, from, index) = amount(range.lowerBound, range.upperBound), index < range.upperBound, connectors.contains(words[index].key),
              let (to, count) = unit(index + 1, range.upperBound), index + 1 + count == range.upperBound else { return nil }
        return InstantConversion(value, from: from, to: to, region: context.region)
    }
}

extension InstantCommand {
    /// The same by another amount: “turn it up a bit”. Nil for what has no amounts; “again” goes with what is done over and over.
    func adjusted(by amount: InstantAmount) -> InstantCommand? {
        switch self {
        case .sound(.up): return .sound(.up(amount))
        case .sound(.down): return .sound(.down(amount))
        case .brightness(.up): return .brightness(.up(amount))
        case .brightness(.down): return .brightness(.down(amount))
        case .page(.scrollUp): return .page(.scrollUp(amount))
        case .page(.scrollDown): return .page(.scrollDown(amount))
        case .page(.zoomIn): return .page(.zoomIn(amount))
        case .page(.zoomOut): return .page(.zoomOut(amount))
        case .page(let action):
            let repeated: [InstantPageAction] = [.undo, .redo, .paste, .nextTab, .previousTab, .back, .forward, .pageUp, .pageDown, .refresh]
            return amount == .normal && repeated.contains(action) ? self : nil
        case .media(let media): return amount == .normal && ![.play, .playVideo, .pause].contains(media) ? self : nil
        default: return nil
        }
    }

    /// Whether it makes something new: “the” and “my” are for what is there already, as in “open the tab”.
    var isNew: Bool { [.page(.newTab), .page(.newWindow)].contains(self) }

    /// Whether it may be said of any one: “take a screenshot”, “go back a page”. “Play a video” and “close a window” leave
    /// open which.
    var mayBeAnyOne: Bool {
        switch self {
        case .page(let action):
            switch action {
            case .newTab, .newWindow, .newPrivateWindow, .back, .forward, .previousTab, .nextTab, .pageUp, .pageDown, .scrollUp, .scrollDown: return true
            default: return false
            }
        case .system(let action): return [.screenshot, .screenshotArea, .screenshotPanel, .emoji].contains(action)
        case .media(let media): return ![.play, .playVideo, .pause].contains(media)
        case .display(.screenSaver), .answer(.coin), .answer(.dice), .answer(.number), .wingsuit(.newConversation): return true
        default: return false
        }
    }
}

/// Web browsers, by identifier.
enum InstantBrowsers {
    static let all: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "com.google.chrome.canary",
        "com.google.chrome.beta", "com.google.chrome.dev", "org.chromium.chromium",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "com.microsoft.edgemac",
        "company.thebrowser.browser", "company.thebrowser.dia", "com.brave.browser",
        "com.operasoftware.opera", "com.operasoftware.operagx", "com.vivaldi.vivaldi", "org.torproject.torbrowser",
        "com.duckduckgo.macos.browser", "com.kagi.kagimacos", "app.zen-browser.zen",
        "ai.perplexity.comet", "com.openai.atlas", "io.gitlab.librewolf-community", "org.waterfoxproject.waterfox",
        "com.sigmaos.sigmaos.macos", "net.imput.helium",
    ]

    static func isBrowser(_ bundleID: String) -> Bool { all.contains(bundleID.lowercased()) }

    /// A website that was saved as an app from one of them: “com.google.Chrome.app.…”, “com.apple.Safari.WebApp.…”.
    static func isWebApp(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return all.contains { id.hasPrefix($0 + ".app.") || id.hasPrefix($0 + ".webapp.") }
    }
}

/// Apps that play music and video, by identifier.
enum InstantMediaApps {
    static let spotifyID = "com.spotify.client"
    static let all: Set<String> = [
        "com.spotify.client", "com.apple.music", "com.apple.itunes", "com.apple.podcasts", "com.apple.tv",
        "com.apple.quicktimeplayerx", "org.videolan.vlc", "com.colliderli.iina", "tv.plex.desktop", "com.plexamp.plexamp",
        "com.tidal.desktop", "com.deezer.deezer-desktop", "com.amazon.music", "com.apple.ibooksx", "com.audible.application",
        "com.firecore.infuse", "com.soundcloud.desktop", "com.qobuz.desktop", "au.com.shiftyjelly.pocketcasts",
        "com.roon.roon", "com.swinsian.swinsian", "com.coppertino.vox", "com.github.th-ch.youtube-music", "com.movist.movistpro",
    ]

    static func isPlayer(_ bundleID: String) -> Bool { all.contains(bundleID.lowercased()) }
}
