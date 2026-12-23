import Foundation

/// “Switch to Opus”, “use Sonnet 5.5”, “change the model to Haiku”: which of the Claude models Wingsuit offers is asked for by name. The names are
/// those of the models Claude Code lists, so that a new one can be asked for as soon as it is there.
///
/// They are ordinary words, too: a haiku, a sonnet and a fable are what Claude may just have written, an opus is music, and “auto” is a setting of
/// many things, and a car in French. Only what is plainly about the model is taken for it.
enum InstantModels {
    /// An app where Claude's models, or others, are chosen as well.
    static func areChosen(in app: InstantApp) -> Bool {
        let id = app.bundleID.lowercased()
        return InstantBrowsers.isBrowser(id) || InstantBrowsers.isWebApp(id) || CommandApps.contains(id) || InstantKeys.isForCode(id)
            || aiApps.contains(where: id.hasPrefix) || InstantText.words(of: app.name).contains { aiNames.contains($0.key) }
    }
    private static let aiApps = ["com.anthropic.", "com.openai.", "ai.perplexity.", "ai.elementlabs.", "com.electron.ollama", "jan.ai.", "com.barebones.bbedit",
                                 "com.macromates.textmate", "org.eclipse."]
    /// What AI apps and sites are called, and who makes them.
    static let aiNames: Set<String> = ["claude", "chatgpt", "gpt", "ai", "copilot", "gemini", "perplexity", "mistral", "grok", "deepseek", "ollama", "codex", "windsurf",
                                       "cursor", "antigravity", "poe", "openai", "anthropic"]

    struct Found: Equatable {
        var action: InstantOwnAction
        var language: InstantLanguage
        /// A version may still follow, as in “switch to Opus… 5.5”, or what to use it for.
        var mayGoOn = false
        var words = InstantModelWords()
    }

    /// What `keys` ask for as a whole; nil if they are about something else. “À” is told from “a” in them. `isAnApp`: whether an app on this Mac
    /// goes by a name. It is meant then, unless it is plain that a model is.
    static func read(_ keys: [String], offered: [ModelOption], isAnApp: ([String]) -> Bool = { _ in false }) -> Found? {
        guard var found = find(keys, offered: offered, isAnApp: isAnApp) else { return nil }
        if keys.contains(where: { modelWords.contains($0) || whose.contains($0) || $0.contains(where: \.isNumber) }) { found.words.isBare = false }
        found.words.isWingsuits = keys.contains(where: wingsuit.contains)
        return found
    }

    private static func find(_ keys: [String], offered: [ModelOption], isAnApp: ([String]) -> Bool) -> Found? {
        guard let start = Start(keys, offered: offered) else { return nil }
        var name = keys[start.length...]
        var saysModel = start.saysModel, saysWhose = start.saysWhose, saysNewest = false, saysMode = false, isLast = false
        // “… instead of Sonnet”
        for phrase in insteadOf {
            guard let cut = name.indices.first(where: { name[$0...].starts(with: phrase) }) else { continue }
            guard isOffered(name[(cut + phrase.count)...], offered) else { return nil }
            name = name[..<cut]
        }
        // “… the Claude model Opus”, “… the Opus model”, “… the latest version of Opus”
        while let first = name.first {
            if modelWords.contains(first) {
                saysModel = true
            } else if whose.contains(first) {
                saysWhose = true
            } else if newest.contains(first) {
                saysNewest = true
            } else if first == "mode", name.count > 1 {
                saysMode = true
            } else if !articles.contains(first), !(saysNewest && ["version", "of"].contains(first)) {
                break
            }
            name = name.dropFirst()
        }
        /// What stands between the word for a model, or the “to”, and the name.
        let lead = keys[start.nameStart..<max(name.startIndex, start.nameStart)].reversed().prefix { !modelWords.contains($0) }.filter { $0 != "mode" && $0 != "plutot" }
        // “… the Opus one”, but not “Opus five point one”, nor “use haiku one”: the first of those Claude wrote.
        while name.count > 1, let last = name.last,
              modelWords.contains(last) || last == "mode" || (last == "one" && name.count == 2 && lead.contains("the")) || newest.contains(last) {
            saysModel = saysModel || modelWords.contains(last)
            isLast = true
            name = name.dropLast()
        }
        guard let first = name.first, !start.needsModelWord || saysModel else { return nil }
        let isSure = saysModel || saysWhose
        let isSomeones = lead.contains(where: onesOwn.contains)

        if autoWords.contains(first) {
            // “Le modèle de l’auto” is a car's.
            if start.language == .french, let before = lead.first, onesOwn.contains(before) || articles.contains(before) { return nil }
            guard name.count == 1, let auto = offered.first(where: { $0.id == ModelCatalog.autoID }) else { return nil }
            // Without the word “model”: only “switch to auto”, which may go on with “… mode”. “Switch on auto” is about something on the screen,
            // and so are “passe en auto” and “passe en mode auto”: a camera, a game, or a car.
            guard isSure || (first == "auto" && start.isPlain && !start.mayGoOn && !isLast && !saysMode && lead.isEmpty && !linksToASetting.contains(start.link ?? "")
                             && !isAnApp(Array(name))) else { return nil }
            return Found(action: .model(auto), language: start.language, mayGoOn: !isSure, words: .init(isBare: true))
        }
        // A name of several words, such as “Mythos Preview”.
        if name.count > 1, start.isPlain || isSure, !isSomeones,
           let option = offered.first(where: { !$0.title.contains(where: \.isNumber) && InstantText.words(of: $0.title).map(\.key) == Array(name) }) {
            return Found(action: .model(option), language: start.language, mayGoOn: start.mayGoOn, words: .init(isBare: true))
        }
        // “Claude 5.5 Sonnet”, as they were called once.
        if saysWhose, name.count > 1, first.first?.isNumber == true, let last = name.last { name = ([last] + name.dropLast())[...] }

        guard let (family, version) = familyAndVersion(name, offered: offered), isSure || start.isPlain || version.count > 1,
              isSure || !version.isEmpty || !isAnApp([family]) else { return nil }
        let isPoem = poems.contains(family)
        if !saysModel {
            // “Change to a sonnet”, “use my haiku”, “Claude’s fable”
            if isSomeones && !saysWhose || isPoem && (isSomeones || lead.first == "s") { return nil }
            // “Go back to the sonnet”, “change en haïku”
            if isPoem, !saysWhose, !saysNewest, version.count < 2,
               !lead.isEmpty || start.link == "au" || (start.link == "en" && start.verb == "change") { return nil }
        }
        let known = offered.compactMap { option in identity(of: option).map { (option: option, version: $0.version, family: $0.family) } }.filter { $0.family == family }
        guard let newestOne = known.first(where: { !$0.option.isEarlierVersion }) ?? known.first else { return nil }
        if version.isEmpty {
            return Found(action: .model(newestOne.option), language: start.language, mayGoOn: start.mayGoOn || (!isLast && known.count > 1), words: .init(isBare: true))
        }

        // “Opus 56” and “Opus 5 6” are what recognition makes of “Opus 5.6” now and then. “Opus 5.0” is Opus 5.
        let digits = version.map(String.init).joined(), whole = version.count == 2 && version[1] == 0 ? [version[0]] : version
        if let match = known.first(where: { $0.version == version }) ?? known.first(where: { $0.version == whole })
            ?? known.first(where: { !$0.version.isEmpty && $0.version.map(String.init).joined() == digits }) {
            // “Opus 5”, where there is a 5.5 as well.
            let isBeginning = !isLast && known.contains { $0.version.count > version.count && $0.version.starts(with: version) }
            return Found(action: .model(match.option), language: start.language, mayGoOn: start.mayGoOn || isBeginning)
        }

        // There is no such version. “Put on Opus 1” is music, “Sonnet 18” one of Shakespeare's, and “haiku 2” the second one Claude wrote.
        let hasVersions = known.contains { !$0.version.isEmpty }
        if !isSure {
            guard start.isPlain, version.allSatisfy({ $0 < 10 }) else { return nil }
            if version.count == 1 { guard isPoem && hasVersions ? known.contains(where: { $0.version.first == version[0] }) : version[0] > 2 else { return nil } }
        }
        guard hasVersions else {
            // Claude Code hasn't said yet which models there are: it is asked for by its exact name, as one typed in is.
            guard !offered.contains(where: { identity(of: $0)?.version.isEmpty == false }) else { return nil }
            let exact = version.count == 1 && (11...99).contains(version[0]) ? [version[0] / 10, version[0] % 10] : version
            guard exact.allSatisfy({ $0 < 10 }) else { return nil }
            let title = ModelCatalog.title(family: family, version: exact)
            let option = ModelOption(id: ModelCatalog.normalizedID(title), title: title, detail: "", mayCostExtra: newestOne.option.mayCostExtra)
            return Found(action: .model(option), language: start.language, mayGoOn: true)
        }
        // Those most like it first: for “Opus 4”, 4.8 and 4.7.
        let others = known.filter { $0.version.first == version[0] } + known.filter { $0.version.first != version[0] }
        return Found(action: .missingModel(ModelCatalog.title(family: family, version: version), others: others.map(\.option.title)),
                     language: start.language, mayGoOn: true)
    }

    /// The names the models go by, without a version: “opus”, “haiku”.
    static func families(_ offered: [ModelOption]) -> Set<String> { Set(offered.compactMap { identity(of: $0)?.family }) }

    /// The one `action` chooses; “auto” for Auto, and the whole name of one without a version. Nil if it chooses none.
    static func family(chosenBy action: InstantOwnAction) -> String? {
        switch action {
        case .model(let model): return model.id == ModelCatalog.autoID ? "auto" : identity(of: model)?.family ?? model.title.lowercased()
        case .missingModel(let title, _): return AutoModels.familyAndVersion(title)?.family ?? title.lowercased()
        default: return nil
        }
    }

    // MARK: The words

    /// What may come after the name, and says no more. For models only: “close the window in Wingsuit” is not about the app in front.
    static let ends: [[String]] = InstantLists.phrases("""
        from now on|for now|for the moment|in wingsuit|for wingsuit
        a partir de maintenant|desormais|dorenavant|pour l instant|pour le moment|dans wingsuit|pour wingsuit|plutot
        """).sorted { $0.count > $1.count }
    /// And before all of it.
    static let starts: [[String]] = InstantLists.phrases("actually|en fait|finalement")
    /// It is Wingsuit's own model then, whatever else is spoken of.
    static let wingsuit: Set<String> = ["wingsuit", "yourself", "toi"]

    /// Left out before the name.
    private static let articles: Set<String> = ["the", "a", "an", "my", "le", "la", "les", "l", "un", "une", "d", "de", "du", "mon", "ma", "s", "your", "ton", "tes",
                                                "votre", "plutot", "ai", "ia"]
    /// Of these, those that make a poem, a story or a car of it.
    private static let onesOwn: Set<String> = ["a", "an", "my", "un", "une", "mon", "ma", "your", "ton", "tes", "votre"]
    static let modelWords: Set<String> = ["model", "models", "modele", "modeles"]
    /// Whose model it is.
    private static let whose: Set<String> = ["claude", "wingsuit", "yourself", "toi", "anthropic"]
    private static let newest: Set<String> = ["latest", "newest", "new", "dernier", "derniere", "nouveau", "nouvelle", "recent"]
    static let autoWords: Set<String> = ["auto", "automatic", "automatique"]
    /// Said of a setting of the app in front rather than of a model.
    private static let linksToASetting: Set<String> = ["on", "onto", "en", "au", "sur", "par"]
    /// The models named after something Claude writes.
    static let poems: Set<String> = ["haiku", "sonnet", "fable"]
    private static let insteadOf = InstantLists.phrases("instead of|rather than|au lieu de|au lieu d|plutot que")

    /// The words a request for a model starts with.
    private struct Start {
        var language = InstantLanguage.english
        var verb = ""
        /// How many of the words they are.
        var length = 0
        /// Where what is said of the name begins: after the “to”, or the word “model”.
        var nameStart = 0
        /// The “to”.
        var link: String?
        var saysModel = false
        /// “Switch Claude to…”
        var saysWhose = false
        /// Said of a model's name, there is nothing else they would mean: “switch to”, but not “set to”.
        var isPlain = true
        /// “Use Opus” may go on with what for.
        var mayGoOn = false
        /// “Choose Opus” may be about something on the screen, “choose the Opus model” isn't.
        var needsModelWord = false

        /// Those that go on with “to”, and those that say what to use right away.
        private static let changes: [String: (language: InstantLanguage, isPlain: Bool)] = [
            "switch": (.english, true), "change": (.english, true), "swap": (.english, true), "set": (.english, false), "move": (.english, false),
            "go": (.english, false), "put": (.english, false),
            "passe": (.french, true), "repasse": (.french, true), "bascule": (.french, true), "reviens": (.french, true), "retourne": (.french, true),
            "mets": (.french, false), "remets": (.french, false), "va": (.french, false),
        ]
        private static let uses: [(words: [String], language: InstantLanguage, needsModelWord: Bool)] = [
            (["start", "using"], .english, false), (["use"], .english, false), (["choose"], .english, true), (["pick"], .english, true),
            (["commence", "a", "utiliser"], .french, false), (["commence", "à", "utiliser"], .french, false), (["utilise"], .french, false),
            (["choisis"], .french, true), (["prends"], .french, true),
        ]
        private static let englishLinks: Set<String> = ["to", "on", "onto"]
        private static let frenchLinks: Set<String> = ["à", "au", "sur", "pour", "vers", "en", "par"]

        init?(_ keys: [String], offered: [ModelOption]) {
            if let use = Self.uses.first(where: { keys.starts(with: $0.words) }) {
                (language, verb, length, nameStart) = (use.language, use.words[0], use.words.count, use.words.count)
                (mayGoOn, needsModelWord) = (true, use.needsModelWord)
                return
            }
            guard let first = keys.first, let change = Self.changes[first] else { return nil }
            (language, verb, isPlain, length, nameStart) = (change.language, first, change.isPlain, 1, 1)
            /// “Change pour Opus”, “switch à Opus”
            let isBoth = first == "change" || first == "switch"
            /// “Passe du modèle Haiku…”, “change le modèle de Haiku…”: that is the one in use, and the other is still to come.
            var isFormer = false
            func isLink(_ word: String) -> Bool {
                (language == .english && Self.englishLinks.contains(word)) || ((language == .french || isBoth) && Self.frenchLinks.contains(word))
                    || (language == .french && word == "a")
            }
            while length < keys.count, link == nil {
                let word = keys[length], next = length + 1 < keys.count ? keys[length + 1] : ""
                if word == "du" && modelWords.contains(next) || saysModel && ["de", "d", "du"].contains(word) && next != "ia" { isFormer = true }
                if modelWords.contains(word) {
                    saysModel = true
                    // “Change le modèle pour Opus” starts as it does in English.
                    if word.hasPrefix("modele") { language = .french }
                    nameStart = length + 1
                } else if word == "back" || word == "over" {
                    // “Switch back to Opus”, “go back to Opus”
                    if word == "back" { isPlain = true }
                } else if whose.contains(word) {
                    // “Switch to Claude” is the app: what comes after “to” is the name.
                    saysWhose = true
                } else if ["from", "de", "d", "du"].contains(word), let to = Self.end(ofWhatItWas: length + 1, keys, offered, isFrench: word != "from") {
                    // “Switch from Sonnet to Opus”
                    length = to
                    continue
                } else if isLink(word) {
                    if !Self.englishLinks.contains(word) { language = .french }
                    (link, nameStart) = (word, length + 1)
                } else if !articles.contains(word) {
                    break
                }
                length += 1
            }
            // “Switch the model… Opus”: the “to” is easily lost.
            guard link != nil || (saysModel && !isFormer) else { return nil }
        }

        /// Where the “to” is after “from Sonnet”: only if that is a model as well. “From MP3 to Opus” is about a sound file.
        private static func end(ofWhatItWas start: Int, _ keys: [String], _ offered: [ModelOption], isFrench: Bool) -> Int? {
            let links: Set<String> = isFrench ? ["a", "à", "au", "vers", "pour", "en"] : ["to"]
            guard start < keys.count, let to = keys[start...].prefix(7).firstIndex(where: links.contains), isOffered(keys[start..<to], offered) else { return nil }
            return to
        }
    }

    // MARK: The name

    /// Whether `words` are one of the models offered, in any version, or Auto.
    private static func isOffered(_ words: ArraySlice<String>, _ offered: [ModelOption]) -> Bool {
        let name = words.filter { !articles.contains($0) && !modelWords.contains($0) && !whose.contains($0) && !newest.contains($0) && $0 != "mode" }
        if name.count == 1, autoWords.contains(name[0]) { return true }
        return familyAndVersion(name[...], offered: offered) != nil
    }

    private static func identity(of option: ModelOption) -> (family: String, version: [Int])? {
        guard option.id != ModelCatalog.autoID else { return nil }
        let named = [option.title, option.id].compactMap(AutoModels.familyAndVersion)
        return named.first { !$0.version.isEmpty } ?? named.first
    }

    /// “Opus”, “Opus 5.6”, “Opus 5 point 6”, “opus-5-6”; nil if anything else is there, or none of the models offered goes by it.
    private static func familyAndVersion(_ name: ArraySlice<String>, offered: [ModelOption]) -> (family: String, version: [Int])? {
        guard var family = name.first else { return nil }
        var rest = Array(name.dropFirst())
        // “opus5.6”
        if let digit = family.firstIndex(where: \.isNumber) {
            rest.insert(String(family[digit...]), at: 0)
            family = String(family[..<digit])
        }
        guard !family.isEmpty, offered.contains(where: { identity(of: $0)?.family == family }) else { return nil }
        // “Opus version 5.5”
        if rest.count > 1, rest[0] == "version" { rest.removeFirst() }
        var version: [Int] = [], isAfterPoint = false
        for (index, word) in rest.enumerated() {
            let isDash = word == "-" || word == InstantText.unclearDash
            if isDash || ["point", "dot", "virgule"].contains(word) {
                // “Opus point 5” has lost its first number.
                guard !isAfterPoint, index + 1 < rest.count, isDash || !version.isEmpty else { return nil }
                isAfterPoint = true
                continue
            }
            isAfterPoint = false
            let parts = word.split(whereSeparator: { $0 == "." || $0 == "," })
            if !parts.isEmpty, parts.allSatisfy({ $0.count <= 2 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) {
                version += parts.compactMap { Int($0) }
            } else if let number = smallNumbers[word] {
                version.append(number)
            } else {
                return nil
            }
        }
        return version.count <= 2 ? (family, version) : nil
    }

    private static let smallNumbers: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "un": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "sept": 7, "huit": 8, "neuf": 9, "dix": 10,
    ]
}
