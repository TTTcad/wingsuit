import Foundation

/// The first look: a picture of the screen that goes along with a request, taken as the user makes it. Claude would begin by
/// taking one itself, and wait for it: this way its first click comes about half a second sooner, and so does its first step or answer.
///
/// Only with what is done on the screen, shown there or about it. A picture takes a moment, and Claude a moment more to look at
/// it, which is wasted on “what’s the weather” and “remind me at 5”. Where the words leave it open, there is one if something is
/// to be done, and none if something is only to be answered.
enum FirstLook {
    /// `isInBackground`: Claude is to work in one app's window, or may go on in the one it worked in last, and gets pictures of
    /// that. `folders`: what the folders are called that Claude can work in, where it needs no picture either.
    static func isWorthIt(_ text: String, mode: AssistMode, attachments: Int = 0, isInBackground: Bool = false, folders: [String] = []) -> Bool {
        // With something attached, the request is about that.
        guard attachments == 0 else { return false }
        let words = plain(text)
        guard words.count > 2 else { return false }
        func has(_ phrases: [String]) -> Bool { Self.has(phrases, in: words) }
        func begins(_ phrases: [String]) -> Bool { phrases.contains { words.hasPrefix(" \($0) ") } }
        // However much there is, as with a page pasted into it.
        let opening = String(words.prefix(600))
        func opens(_ pattern: String) -> Bool { opening.range(of: pattern, options: .regularExpression) != nil }

        // Wingsuit keeps the time, Claude remembers, and a thank you is one.
        if smallTalk.contains(words) || begins(toRemember) || rememberedAtTheEnd.contains(where: words.hasSuffix) || has(byTheClock)
            || opens("^ (in|dans) \\w+ (sec|min|hour|heure)") { return false }
        switch mode {
        case .guide:
            return true    // how something is done is shown on the screen
        case .answer:
            return points(text, words, isPassedOn: false)
        case .act:
            // “Never mind the pop-up, click OK”: what comes after it is the request.
            let isDismissal = opens(dismissal)
            if isDismissal, let rest = whatIsWantedInstead(text) { return isWorthIt(rest, mode: mode, isInBackground: isInBackground, folders: folders) }
            if points(text, words, isPassedOn: isInBackground && opens(toPassOn)) { return true }
            let isAboutFiles = folders.map(plain).contains { $0.count > 2 && words.contains($0) }
            if isInBackground || isDismissal || isAboutFiles || has(onTheWeb) || opens(onlyToAnswer) { return false }
            if opens(mostlyToAnswer), !has(maybePointing) {
                // “Translate into French” is about what is there, and “translate into French: good morning” isn't.
                guard !MeantInFront.Beginning(of: text).isGiven, opens(withoutWhat) else { return false }
            }
            let isQuestion = begins(questions) || text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
            return !isQuestion || begins(asking) || has(maybePointing)
        }
    }

    /// Whether the words point at something that is on the screen right now. `isPassedOn`: they are for somebody else, or for a list, and Claude keeps off the
    /// screen. Then “add this too: eggs” and “tell Bob I'll be here until five” don't.
    private static func points(_ text: String, _ words: String, isPassedOn: Bool) -> Bool {
        if MeantInFront.isPlain(text) { return true }
        // “This” is what comes after a colon.
        guard MeantInFront.Beginning(of: text).end == .colon || isPassedOn else { return has(pointing, in: words) }
        return MeantInFront.namesAThing(words) || has(onScreen, in: words)
    }

    /// What the user goes on with after “no thanks” or “never mind”, if that is something to do rather than why.
    private static func whatIsWantedInstead(_ text: String) -> String? {
        guard let mark = text.range(of: "[,.;!–—\\n]\\s*(?=\\w)|\\s(?:and |then |just |et |puis )+(?=(?:click|press|open|close|use|go|type|scroll|select|cliqu|appu|ouvr|ferm|utilis|va )\\w*)|\\s(?=cli(?:ck|que[rz]?) )",
                                    options: [.regularExpression, .caseInsensitive]) else { return nil }
        let rest = String(text[mark.upperBound...]), words = plain(rest)
        // “No thanks, never mind, close it”: once more, from there.
        if words.range(of: dismissal, options: .regularExpression) != nil { return whatIsWantedInstead(rest) }
        return words.count > 2 && words.range(of: reasons, options: .regularExpression) == nil ? rest : nil
    }

    private static func has(_ phrases: [String], in words: String) -> Bool { phrases.contains { words.contains(" \($0) ") } }

    /// The words alone, in small letters without accents, with a space on either side of each. “This week” and “est-ce que” point
    /// at nothing, and are left out.
    private static func plain(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = " " + folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        return words.replacingOccurrences(of: whenever, with: " ", options: .regularExpression)
    }

    private static let whenever = " (?:est ce qu(?:e|)|(?:this|these|ce|cet|cette|ces) (?:(?:coming|past|last|next|same) )?(?:morning|afternoon|evening|night|week|weekend|month|year|summer|winter|spring|fall|autumn|time|days|weeks|months|years"
        + "|monday|tuesday|wednesday|thursday|friday|saturday|sunday|january|february|march|april|june|july|august|september|october|november|december|christmas|easter"
        + "|matin|midi|soir|mois|week end|printemps|apres midi|ete|hiver|automne|semaine|annee|nuit|fois|jours|jours ci|semaines|temps ci"
        + "|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|janvier|fevrier|mars|avril|juin|juillet|aout|septembre|octobre|novembre|decembre)) "

    private static let byTheClock = ["remind me", "timer", "timers", "alarm", "wake me", "rappelle moi", "rappelez moi", "minuteur", "minuterie", "reveille moi"]
    private static let toRemember = ["remember that", "remember i", "remember my", "souviens toi que", "retiens que", "n oublie pas que"]
    /// “I always use Chrome for work, remember that.”
    private static let rememberedAtTheEnd = [" remember that ", " souviens t en ", " retiens ca ", " retiens cela ", " retiens le "]
    private static let smallTalk: Set<String> = Set([
        "hi", "hello", "hey", "thanks", "thank you", "thanks a lot", "thank you so much", "good job", "well done",
        "bonjour", "salut", "merci", "merci beaucoup", "bravo",
    ].map { " \($0) " })
    private static let onTheWeb = [
        "on the web", "on the internet", "online", "weather", "rain", "snow", "the news", "sur le web", "sur internet", "en ligne", "meteo", "pleuvoir", "pleut", "neiger",
    ]
    /// What asks for no more than an answer, and is put as something to do.
    private static let politely = "^ (?:(?:please|can you|could you|would you|will you|peux tu|pouvez vous|pourrais tu|pourriez vous|tu peux|s il te plait|s il vous plait) )*"
    private static let onlyToAnswer = politely
        + "(?:tell me (?:a|another) (?:\\w+ )?(?:joke|story|fact|riddle)|give me a recipe|search the (?:web|internet)"
        + "|(?:me )?racont(?:e|ez|er)|donne(?:z)? moi une recette) "
    /// What takes something back, or says no.
    private static let dismissal = politely + "(?:(?:oh|no|non|ok|okay|actually) )*(?:no thanks|no thank you|non merci|never mind|nevermind|forget|oublie|oubliez|laisse tomber) "
    /// Why, and no more: “no thanks, I'm good”.
    private static let reasons = "^ (?:(?:i|we|you|he|she|they|it|that|there|not|no|maybe|perhaps|later|thanks|thank|sorry|another|some|je|j|on|tu|il|elle|ils|c|ce|ca|non|merci|plus tard|peut etre|pas|desole) )"
    /// The same, unless it goes on with something that may be on the screen: “explain quantum computing”, but not “explain the error”.
    private static let mostlyToAnswer = politely
        + "(?:me |m )?(?:explain|translate|define|convert|google|look up|tell me about|expliqu(?:e|ez|er)|tradui(?:s|sez|re))(?>(?: moi| nous| to me)?) "
        + "(?!(?:the|my|it|that|le|la|les|l|mon|ma|mes|chrome|docs|drive|sheets|slides|maps|calendar|meet|photos) )\\w"
    /// What it is about isn't said, or by its place alone, so it is what the user has before them: “translate into French”, “explain what went wrong”, “translate slide 3”.
    /// Not “convert to euros 50 dollars”, nor “explain what inflation is”.
    private static let withoutWhat = politely + "(?:me |m )?(?:explain|translate|convert|expliqu(?:e|ez|er)|tradui(?:s|sez|re))(?: moi| nous| to me)? "
        + "(?:(?:into|to|in|en|au)(?: [a-z]+){1,2}(?: (?:and|et) .*)?(?: please| for me| stp)? $|(?:everything|all|tout|toute|tous|toutes) (?!about |there |sur |de |ce )|(?:selected|highlighted) "
        + "|what (?:went |s wrong |is wrong |to do |(?:happened|s going on|is going on|s happening|is happening) $)|why nothing "
        + "|(?:chapter|question|step|line|slide|page|paragraph|section|exercise|problem|figure|table|part|number|example|item|point|row|column|cell"
        + "|chapitre|etape|ligne|diapo|diapositive|paragraphe|exercice|probleme|tableau|partie|numero|exemple|colonne|cellule) "
        + "(?:\\w?\\d+|one|two|three|four|five|six|seven|eight|nine|ten|un|une|deux|trois|quatre|cinq|sept|huit|neuf|dix|[a-z]) )"
    /// What somebody is to be told, or what goes on a list or into a text.
    private static let toPassOn = politely + "(?:tell|write|say|note|add|remind|text|message|email|dis|dites|ecris|ecrivez|notez|ajoute|ajoutez|rappelle|rappelez) "
    /// Words that point at something before the user's eyes.
    private static let pointing = [
        "this", "these", "those", "here", "that one", "the screen", "my screen", "on screen", "the window", "the page", "the button", "you see", "what s that", "what is that",
        "ce", "cet", "cette", "ces", "ceci", "cela", "ici", "l ecran", "mon ecran", "la fenetre", "la page", "le bouton", "tu vois", "vous voyez", "c est quoi",
    ]
    /// Those that say so by themselves.
    private static let onScreen = ["the screen", "my screen", "on screen", "l ecran", "mon ecran"]
    /// These may, or stand for something that was spoken of, or for nothing, as in “will it rain”.
    private static let maybePointing = ["that", "it", "ca"]
    /// “When Sam answers, open the chat” is none.
    private static let questions = [
        "what", "what s", "whats", "who", "who s", "whose", "when is", "when s", "when are", "when was", "when were", "when do", "when does", "when did", "when will", "when can", "when should", "where", "where s", "why", "how", "which", "is", "are", "was", "were", "am", "do", "does", "did", "has", "have", "should", "will",
        "quoi", "que", "qu", "quel", "quelle", "quels", "quelles", "qui", "ou", "pourquoi", "comment", "combien", "est", "sont",
    ]
    /// A question by its form only: “Can you open my mail?”
    private static let asking = [
        "can you", "could you", "would you", "will you", "do me a favor", "peux tu", "pouvez vous", "pourrais tu", "pourriez vous", "tu peux", "vous pouvez",
    ]
}

extension Prompts {
    /// How the picture is introduced, before its size.
    static let firstLook = "The screen as the user made this request"
}
