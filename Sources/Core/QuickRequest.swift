import Foundation

/// Tells requests that need little thought, such as “open Safari”, “scroll down”
/// or “what app is this”, from the rest. Claude thinks less on those, and with
/// Auto they go to the quicker model, so they are done sooner.
///
/// It errs on the side of caution: a request is quick only when it is short, starts
/// with one simple action or is a short question about what is on screen, and has
/// nothing in it that hints at several steps (“and then”, commas, “puis”, a second
/// action said without a comma, as in “open Safari go to YouTube” or “scroll down click
/// the first result”), at an explanation, a plan or writing (“why”, “how do I”, “help me”,
/// “compare”), or at something that cannot be taken back, that loses work, moves money,
/// reaches other people or keeps the Mac safe (“send”, “delete”, “quit”, “close”, “sell”,
/// “call”, “don’t save”, “replace”, “turn off the firewall”). Show me how is never quick:
/// its steps are explained.
///
/// With something attached, a request is about what is attached, which takes a closer look,
/// unless it clearly is not: one simple action that doesn't point at it, such as “open Safari”.
/// So “what is this?”, “open this” and “click it” are not quick then.
enum QuickRequest {
    /// Longest quick request, in characters, once polite words are left out.
    static let maximumLength = 60
    static let maximumWords = 9

    /// `attachments`: how many things go with the request, such as pictures, files or selected text.
    static func isQuick(_ text: String, mode: AssistMode, attachments: Int = 0) -> Bool {
        guard mode == .act, !text.contains(where: \.isNewline) else { return false }
        guard var words = words(of: text) else { return false }
        words = withoutPoliteWords(words)
        guard !words.isEmpty, words.count <= maximumWords,
              words.joined(separator: " ").count <= maximumLength else { return false }
        let attached = attachments > 0
        if attached, words.contains(where: aboutWhatIsAttached.contains) { return false }

        if wholeRequests.contains(words) { return true }
        if words.contains(where: blockedWords.contains) { return false }
        if blockedPhrases.contains(where: { words.containsSequence($0) }) { return false }

        // “Mets en pause” is quick. “Mets la facture dans le dossier” moves something, and “put” and “move” aren't quick either.
        if ["mets", "mettre", "remets"].contains(words[0]), words.contains("dans") { return false }
        // “Set a 5-minute timer”: Wingsuit does the waiting (Waiting.swift).
        if words[0] == "set", words.contains("timer") { return !hasSecondAction(words.dropFirst(), afterPointing: false) }
        if let start = actionPhrases.first(where: { words.starts(with: $0) }) {
            return !hasSecondAction(words.dropFirst(start.count), afterPointing: start.contains(where: pointingWords.contains))
        }
        if actionWords.contains(words[0]) {
            // “open Safari go to YouTube”: said aloud, two actions often come without a comma.
            return !hasSecondAction(words.dropFirst(), afterPointing: pointingWords.contains(words[0]))
        }
        // A question about what is attached takes a closer look than one about the screen.
        return !attached && isQuestionAboutScreen(words)
    }

    /// Words that point at what is attached: a request with them is about it.
    private static let aboutWhatIsAttached: Set<String> = [
        "this", "that", "these", "those", "it", "them", "here", "attached", "attachment", "attachments", "file",
        "files", "picture", "pictures", "image", "images", "photo", "photos", "screenshot", "pdf", "document",
        "text", "selection", "selected", "area", "part",
        "ce", "cet", "cette", "ces", "ceci", "cela", "ca", "ici", "fichier", "fichiers", "capture", "texte",
        "selectionne", "selectionnee", "zone", "partie", "piece", "jointe", "jointes",
    ]

    // MARK: Reading the request

    /// The request's words in lower case without accents, or nil if its
    /// punctuation shows it is more than one simple thing.
    private static func words(of text: String) -> [String]? {
        var phrase = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
        phrase = withoutClosingPunctuation(phrase)
        phrase = withoutOpener(phrase)
        phrase = withoutCloser(phrase)
        phrase = withoutClosingPunctuation(phrase)

        // Commas, semicolons and the like join several things; so does a sentence that goes on.
        guard phrase.rangeOfCharacter(from: structural) == nil, !phrase.contains(". "), !phrase.contains(": "),
              !phrase.contains(" - "), !phrase.hasSuffix(":") else { return nil }
        let words = phrase.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        return words.isEmpty ? nil : words
    }

    /// Modifier symbols too: a shortcut written out, such as “press ⌘Q”, is said to be quick only in words.
    private static let structural = CharacterSet(charactersIn: ",;!?…&+()[]{}<>|*•—–\t⌘⌥⌃⇧")

    private static func withoutClosingPunctuation(_ phrase: String) -> String {
        var phrase = phrase.trimmingCharacters(in: .whitespaces)
        while let last = phrase.last, ".!?…".contains(last) || last.isWhitespace {
            phrase.removeLast()
        }
        return phrase
    }

    /// “Hey, …”, “OK, …”: a word to begin with, that may be followed by a comma.
    private static func withoutOpener(_ phrase: String) -> String {
        var phrase = phrase
        var changed = true
        while changed {
            changed = false
            for opener in openers where phrase.hasPrefix(opener) {
                let rest = phrase.dropFirst(opener.count)
                guard let next = rest.first, next == "," || next == " " else { continue }
                phrase = String(rest.drop(while: { $0 == "," || $0 == " " }))
                changed = true
                break
            }
        }
        return phrase
    }

    private static let openers = ["hey wingsuit", "hey", "hi", "ok", "okay", "alright", "please", "wingsuit", "salut", "bon"]

    /// “…, thanks”: a word of thanks at the end, that may follow a comma.
    private static func withoutCloser(_ phrase: String) -> String {
        for closer in closers where phrase.hasSuffix(closer) {
            let rest = phrase.dropLast(closer.count)
            guard let before = rest.last, before == "," || before == " " else { continue }
            return rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        return phrase
    }

    private static let closers = ["please", "pls", "plz", "thanks", "thank you", "merci", "stp", "svp",
                                  "s'il te plait", "s'il vous plait"]

    /// Leaves out “can you”, “please”, “peux-tu”, “s’il te plaît” and the like, at either end.
    private static func withoutPoliteWords(_ words: [String]) -> [String] {
        var words = words
        var changed = true
        while changed {
            changed = false
            if let start = politeStarts.first(where: { words.starts(with: $0) }) {
                words.removeFirst(start.count)
                changed = true
            }
            if let end = politeEnds.first(where: { words.ends(with: $0) }) {
                words.removeLast(end.count)
                changed = true
            }
        }
        return words
    }

    private static let politeStarts: [[String]] = [
        ["can", "you"], ["could", "you"], ["would", "you"], ["will", "you"], ["can", "u"], ["please"], ["pls"], ["plz"],
        ["kindly"], ["just"], ["now"],
        ["est", "ce", "que", "tu", "peux"], ["est", "ce", "que", "vous", "pouvez"], ["peux", "tu"], ["pourrais", "tu"],
        ["tu", "peux"], ["pouvez", "vous"], ["vous", "pouvez"], ["s", "il", "te", "plait"], ["s", "il", "vous", "plait"],
        ["stp"], ["svp"], ["veuillez"], ["merci", "de"], ["maintenant"],
    ]

    private static let politeEnds: [[String]] = [
        ["please"], ["pls"], ["plz"], ["thanks"], ["thank", "you"], ["for", "me"], ["right", "now"], ["now"],
        ["merci"], ["stp"], ["svp"], ["s", "il", "te", "plait"], ["s", "il", "vous", "plait"], ["pour", "moi"],
        ["maintenant"], ["tout", "de", "suite"],
    ]

    // MARK: What makes a request quick, or not

    /// Requests that are quick as they are, although a word in them would say otherwise.
    private static let wholeRequests: Set<[String]> = [
        ["select", "all"], ["selectionne", "tout"], ["selectionner", "tout"], ["tout", "selectionner"],
        ["exit", "full", "screen"], ["exit", "fullscreen"], ["leave", "full", "screen"], ["leave", "fullscreen"],
        ["quitte", "le", "plein", "ecran"], ["quitter", "le", "plein", "ecran"],
    ]

    /// Words that hint at several steps, at thinking something through, or at something that cannot be taken back.
    private static let blockedWords: Set<String> = [
        // Several steps, or conditions.
        "and", "then", "after", "afterwards", "before", "also", "later", "all", "every", "each", "everything",
        "everyone", "until", "if", "when", "whenever", "while", "unless", "only", "except", "between", "whether",
        // Explaining, planning, writing, looking into things.
        "explain", "explains", "explanation", "why", "how", "help", "write", "compose", "draft", "compare",
        "summarize", "summarise", "summary", "plan", "research", "find", "search", "lookup", "teach", "describe",
        "should", "recommend", "suggest", "advice", "advise", "best", "fix", "debug", "troubleshoot", "organize",
        "organise", "translate", "calculate", "convert", "analyze", "analyse", "review", "check", "read", "mean",
        "means", "meaning", "does", "did", "ask", "tell", "message", "email", "emails", "sms",
        // Things that cannot be taken back, or that need care.
        "send", "submit", "post", "publish", "share", "tweet", "reply", "respond", "buy", "purchase", "order",
        "checkout", "pay", "payment", "donate", "transfer", "delete", "remove", "erase", "trash", "empty",
        "uninstall", "install", "download", "upload", "book", "reserve", "schedule", "subscribe", "unsubscribe",
        "sign", "login", "logout", "password", "format", "reset", "restart", "reboot", "shutdown", "update",
        "upgrade", "accept", "agree", "allow", "approve", "confirm", "authorize", "grant", "permission",
        "permissions", "privacy", "security", "lock", "sleep", "kill", "force", "computer", "mac", "macbook",
        "discard", "overwrite", "replace", "without", "unsaved", "revert", "clear", "wipe", "forget", "unpair",
        "disconnect", "deactivate", "revoke", "terminate", "decline", "reject", "block", "report", "yes", "ok",
        "okay", "continue", "proceed", "firewall", "filevault", "vpn", "encryption", "gatekeeper", "sharing",
        "authentication", "keychain", "icloud", "passcode", "passkey", "location", "backup", "dont", "not", "never",
        // Losing work: an app, a window or a tab that goes away may take what is in it along.
        "quit", "close", "exit",
        // Money, code and other people.
        "sell", "trade", "withdraw", "cash", "swap", "stake", "bid", "bet", "wager", "invest", "redeem", "rent",
        "renew", "subscription", "cancel", "merge", "deploy", "push", "commit", "run", "execute", "bin", "repost",
        "retweet", "call", "facetime", "join", "answer", "invite", "leave", "unfollow",
        // French.
        "et", "puis", "ensuite", "apres", "avant", "aussi", "tous", "toutes", "tout", "chaque", "jusqu", "si",
        "quand", "lorsque", "pendant", "sauf",
        "explique", "expliquer", "expliquez", "explication", "pourquoi", "comment", "aide", "aider", "aidez",
        "configure", "configurer", "ecris", "ecrire", "ecrivez", "redige", "rediger", "composer",
        "comparer", "resume", "resumer", "planifie", "planifier", "cherche", "chercher", "recherche",
        "rechercher", "trouve", "trouver", "lis", "lire", "traduis", "traduire", "corrige", "corriger", "repare",
        "reparer", "verifie", "verifier", "dis", "dois", "devrais", "conseille", "conseiller", "recommande",
        "recommander", "meilleur", "meilleure", "signifie", "veut", "courriel", "courriels", "texto",
        "envoie", "envoyer", "envoyez", "reponds", "repondre", "partage", "partager", "publie", "publier",
        "supprime", "supprimer", "efface", "effacer", "vide", "vider", "achete", "acheter", "commande",
        "commander", "paie", "paye", "payer", "telecharge", "telecharger", "installe", "installer", "desinstalle",
        "desinstaller", "reserver", "accepte", "accepter", "autorise", "autoriser", "confirme",
        "confirmer", "valide", "valider", "redemarre", "redemarrer", "eteins", "eteindre", "verrouille",
        "verrouiller", "ordinateur", "ecrase", "ecraser", "remplace", "remplacer", "sans", "chiffrement",
        "rejette", "rejeter", "refuse", "refuser", "bloque", "bloquer", "deconnecte", "deconnecter", "oublie",
        "oublier", "oui", "continuer", "sauvegardes", "localisation", "trousseau", "pas", "jamais",
        "ferme", "fermer", "quitte", "quitter", "vendre", "vends", "vend", "retirer", "retire", "appeler", "appelle",
        "resilier", "resilie", "abonnement", "investir", "investis", "rejoindre", "rejoins", "raccroche",
        "raccrocher", "poster", "formate", "formater",
    ]

    private static let blockedPhrases: [[String]] = [
        ["set", "up"], ["look", "up"], ["show", "me"], ["walk", "me"], ["log", "in"], ["log", "out"],
        ["shut", "down"], ["clean", "up"], ["find", "out"], ["figure", "out"], ["e", "mail"],
        ["don", "t"], ["do", "not"], ["sign", "out"], ["time", "machine"], ["two", "factor"],
        ["montre", "moi"], ["mot", "de", "passe"], ["a", "jour"], ["pare", "feu"], ["ne", "pas"],
        // Shortcuts that throw things away or close them: Move to Trash, Quit, Close.
        ["command", "backspace"], ["cmd", "backspace"], ["command", "delete"], ["cmd", "delete"], ["command", "q"],
        ["cmd", "q"], ["command", "w"], ["cmd", "w"], ["hang", "up"], ["log", "off"],
        ["commande", "retour", "arriere"], ["commande", "q"], ["commande", "w"],
    ]

    /// Words that start an action of their own: after the first action, they make a second one,
    /// as in “scroll down click the first result” or “press tab type hello”.
    private static let secondActionWords: Set<String> = [
        "open", "go", "launch", "quit", "close", "play", "switch", "click", "type", "press", "scroll", "select", "tap",
        "copy", "paste", "drag",
        "ouvre", "ouvrir", "va", "aller", "lance", "lancer", "ferme", "fermer", "quitte", "quitter", "joue", "jouer",
        "clique", "cliquer", "tape", "taper", "appuie", "appuyer", "defile", "defiler", "selectionne", "selectionner",
    ]

    /// Clicking or pressing something: the word right after it, or after “on”, may be the name of
    /// what to click or press, such as “click Copy” or “press Play”, rather than a second action.
    private static let pointingWords: Set<String> = [
        "click", "tap", "press", "hit", "clique", "cliquer", "clic", "appuie", "appuyer",
    ]

    /// Whether the words after the first action start another one.
    private static func hasSecondAction(_ rest: ArraySlice<String>, afterPointing: Bool) -> Bool {
        var rest = rest
        if afterPointing {
            if let first = rest.first, first == "on" || first == "sur" { rest = rest.dropFirst() }
            if let name = rest.first, secondActionWords.contains(name) { rest = rest.dropFirst() }
        }
        return rest.contains(where: secondActionWords.contains)
    }

    /// How a quick request may start: one simple action.
    private static let actionWords: Set<String> = [
        "open", "close", "quit", "launch", "start", "hide", "show", "minimize", "minimise", "maximize", "maximise",
        "scroll", "click", "tap", "press", "hit", "go", "switch", "turn", "mute", "unmute", "play", "pause", "stop",
        "skip", "next", "previous", "refresh", "reload", "zoom", "copy", "paste", "undo", "redo", "select", "save",
        "new", "volume", "brightness", "fullscreen", "exit", "bring", "pull", "lower", "raise", "increase",
        "decrease", "dim",
        "ouvre", "ouvrir", "ferme", "fermer", "quitte", "quitter", "lance", "lancer", "demarre", "demarrer",
        "cache", "cacher", "masque", "masquer", "affiche", "afficher", "montre", "reduis", "reduire", "agrandis",
        "agrandir", "defile", "defiler", "descends", "descendre", "remonte", "remonter", "monte", "monter",
        "clique", "cliquer", "appuie", "appuyer", "va", "aller", "retourne", "retourner", "reviens", "revenir",
        "passe", "passer", "bascule", "basculer", "baisse", "baisser", "augmente", "augmenter", "diminue",
        "diminuer", "coupe", "couper", "remets", "mets", "mettre", "joue", "jouer", "arrete", "arreter",
        "actualise", "actualiser", "rafraichis", "rafraichir", "recharge", "recharger", "copie", "copier", "colle",
        "coller", "annule", "annuler", "retablis", "refais", "selectionne", "selectionner", "enregistre",
        "enregistrer", "sauvegarde", "sauvegarder", "zoome", "zoomer", "dezoome", "dezoomer", "nouvel", "nouvelle",
        "active", "activer", "desactive", "desactiver",
    ]

    private static let actionPhrases: [[String]] = [
        ["double", "click"], ["right", "click"], ["full", "screen"], ["take", "a", "screenshot"], ["take", "screenshot"],
        ["take", "me", "to"], ["fais", "defiler"], ["double", "clic"], ["double", "clique"], ["clic", "droit"],
        ["plein", "ecran"], ["prends", "une", "capture"], ["fais", "une", "capture"], ["capture", "d", "ecran"],
    ]

    /// A short question about what is in front of the user, such as “what app is this”.
    private static func isQuestionAboutScreen(_ words: [String]) -> Bool {
        if words == ["qu", "est", "ce", "que", "c", "est"] || words == ["c", "est", "quoi"] { return true }
        guard let start = questionStarts.first(where: { words.starts(with: $0) }) else { return false }
        return words.dropFirst(start.count).contains(where: aboutTheScreen.contains)
    }

    private static let questionStarts: [[String]] = [
        ["what"], ["which"], ["where"], ["who"],
        ["qu", "est", "ce", "que"], ["c", "est", "quoi"], ["quel"], ["quelle"], ["quels"], ["quelles"], ["ou", "est"],
        ["ou", "sont"],
    ]

    private static let aboutTheScreen: Set<String> = [
        "this", "that", "these", "those", "here", "screen", "open", "opened", "showing", "shown", "selected", "front",
        "current", "page", "window", "tab", "app", "application", "time", "date", "day", "today",
        "ce", "cet", "cette", "ces", "ca", "ici", "ecran", "ouvert", "ouverte", "ouverts", "ouvertes", "affiche",
        "affichee", "selectionne", "selectionnee", "fenetre", "onglet", "appli", "heure", "jour", "aujourd",
    ]
}

private extension Array where Element == String {
    func ends(with tail: [String]) -> Bool {
        count >= tail.count && Array(suffix(tail.count)) == tail
    }

    func containsSequence(_ sequence: [String]) -> Bool {
        guard !sequence.isEmpty, count >= sequence.count else { return false }
        return (0...(count - sequence.count)).contains { Array(self[$0..<($0 + sequence.count)]) == sequence }
    }
}
