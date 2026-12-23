import Foundation

/// Whether what somebody has said so far plainly sounds finished, as “click the blue button” does. It then goes after a shorter quiet than
/// the usual three seconds: see `ListeningTimings.endingSooner`.
///
/// Cutting somebody off is worse than waiting for them, so the answer is only yes for the few shapes a whole request is known to have: something
/// to do with what is on the screen, as in “close this window”, or a question about it, as in “what does this button do”. Each is known from its
/// first word to its last (see `Shape`), and only what is written on a button and the like is free: “the green play button”. All else is in doubt, and has
/// the time it always had. So has whatever people make up as they speak, and pause in: a name, a number, a list, something to write, send, look for, copy
/// somewhere or remember. And so has what a few more words would make smaller, where doing too much can't be taken back, as in “delete the
/// files… in the old folder”, or “close the tabs… but not the first”.
///
/// Only English and French are told. `WakePhrase.words` leaves out accents, so the lists below do, too: “à” is “a”, and “où” is “ou”.
enum SoundsFinished {
    /// Whoever says more than this in one go is telling something, with pauses in it.
    static let mostWords = 16
    /// Two parts, as in “open the second link and scroll down to the comments”. After three, a fourth may come.
    static let mostParts = 2

    /// Whether anything is told in that language.
    static func knows(_ language: String) -> Bool { Grammar.of(language) != nil }

    /// `language`: an identifier such as “en” or “fr-CA”, of the language speech recognition listens for.
    static func isFinished(_ text: String, language: String) -> Bool {
        guard let grammar = Grammar.of(language), !text.contains(where: aroundTexts.contains) else { return false }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = text.last, !goingOn.contains(end), !text.hasSuffix("...") else { return false }
        var parts = parts(of: text, grammar)

        // “Please” at the end is hardly ever followed by anything.
        while let last = parts.last, let count = InstantLists.end(grammar.courtesies, of: last) {
            parts[parts.count - 1].removeLast(count)
            if parts[parts.count - 1].isEmpty { parts.removeLast() }
        }
        parts = parts.map(grammar.withoutLeadIn)
        // With “and” or “okay” at the end, what comes now is still to be said.
        guard parts.last?.isEmpty == false else { return false }
        parts = parts.filter { !$0.isEmpty }
        return parts.count <= mostParts && parts.allSatisfy(grammar.isWhole)
    }

    /// Something is quoted, or spelled out.
    private static let aroundTexts: Set<Character> = ["\"", "“", "”", "„", "«", "»", ":", "(", ")", "@", "/"]
    /// More is to come after these. A hyphen, too: recognition writes one for a word that was broken off.
    private static let goingOn: Set<Character> = [",", ";", "-", "–", "—", "…", "&", "+", "="]

    /// Whether `text` says no more than `before`, and only some of it another way: recognition does that with the words it has, and once a phrase is over,
    /// about two seconds after the last word. Nobody has said anything then.
    static func saysNoMore(_ text: String, than before: String) -> Bool {
        let words = SpokenText.words(text), wordsBefore = SpokenText.words(before)
        return !words.isEmpty && words.count <= wordsBefore.count && words.suffix(2) == wordsBefore.suffix(2)
    }

    /// Whether somebody has said more since `before` was written, for all that the words tell: there is another, or the last became one, as “win” becomes
    /// “window”. An “um” is none, and recognition often writes one and leaves it out again. Nor is there one when “side bar” is written “sidebar”.
    static func saysMore(_ text: String, than before: String) -> Bool {
        let words = SpokenText.words(text).filter { !fillers.contains($0) }, wordsBefore = SpokenText.words(before).filter { !fillers.contains($0) }
        if words.count > wordsBefore.count { return words.joined() != wordsBefore.joined() }
        return words.count == wordsBefore.count && words.last != wordsBefore.last
    }

    private static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "hm", "hmm", "mm", "er", "erm", "ah", "eh", "euh", "heu", "hum"]

    /// The words, split where a sentence ends, at commas, and before “and”. None if there are too many.
    private static func parts(of text: String, _ grammar: Grammar) -> [[String]] {
        let words = WakePhrase.words(in: text)
        guard words.count <= mostWords else { return [] }
        var parts: [[String]] = [], end = text.startIndex
        for word in words {
            let gap = text[end..<word.range.lowerBound]
            end = word.range.upperBound
            // Not in “3.5” or “apple.com”.
            let isBreak = gap.contains(",") || (gap.contains(where: \.isWhitespace) && gap.contains(where: WakePhrase.sentenceBreaks.contains))
            if isBreak || parts.isEmpty || grammar.joints.contains(word.key) { parts.append([]) }
            parts[parts.count - 1] += grammar.split(word.key)
        }
        return parts
    }
}

/// One way to ask for something, all of it: how it begins, what it is about, and how it ends. “Click on” and a button, say; or “what does”,
/// a button, and “do”.
private struct Shape {
    var starts: [[String]]
    /// The last word of what it is about: “button”.
    var things: Set<String>
    /// Those of them that any word may tell; nil: the grammar's (see `Grammar.labeled`).
    var labeled: Set<String>?
    /// These may stand for it: “this”.
    var pointing: Set<String> = []
    /// One of these comes after it. With an empty one, nothing has to.
    var ends: [[String]] = [[]]
    /// With one of these before the last word, more is likely to come.
    var but: Set<String> = []
}

/// What `SoundsFinished` knows of a language.
private struct Grammar {
    var isEnglish: Bool
    /// They join two parts of a request.
    var joints: Set<String>
    /// They may come before what is asked for, and say nothing themselves. Not “I want to”: somebody who wants to go to Paris has more to tell.
    var leadIns: [[String]]
    /// And after it.
    var courtesies: [[String]]

    /// What a whole request looks like, and some that are always said that way.
    var shapes: [Shape]
    var phrases: [[String]]

    /// “This window” says which one it is...
    var these: Set<String>
    /// ...and “the window” or “my window” hardly does: words that tell may come, unless there is only one of it, as of these.
    var vague: Set<String>
    var only: Set<String>
    /// Whatever is written on it tells these: “the sign in button”. Of anything else, “the Wikipedia article” and “the area code” are only beginnings...
    var labeled: Set<String>
    /// ...unless it is told by nothing but such words: “the second article”.
    var telling: Set<String>
    /// Of these there is only one that is the user's: “my calendar”. “The calendar” may be somebody else's.
    var own: Set<String>
    var my: Set<String>
    /// Or it was told by where it is, or by such a word after it, as in French.
    var places: [[String]]
    var afterwards: Set<String>
    /// Another thing begins after one of these only: “the first link in this email”. In “the page this article” a verb is still to come.
    var prepositions: Set<String>
    /// And after one of these, it tells the first: “the title of this page”. “The link in this email” may be any of several.
    var of: Set<String>
    /// “The second one”, but not “the one”.
    var picking: Set<String>
    /// The last one of these is the latest, and from whom may come.
    var sent: Set<String>
    var last: Set<String>
    /// With one of these in it, nothing is certain: what is said with it depends on what comes, was taken back, or costs too much if it is wrong.
    var doubtful: Set<String>

    static func of(_ language: String) -> Grammar? {
        switch language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
        case "en": return english
        case "fr": return french
        default: return nil
        }
    }

    /// “What's” is two words, and so is “l'app”. And “aux commentaires” is “à les commentaires”.
    func split(_ key: String) -> [String] {
        let key = key.replacingOccurrences(of: "\u{2019}", with: "'")
        guard !isEnglish else { return ["what's", "where's"].contains(key) ? [String(key.dropLast(2)), "is"] : [key] }
        return key.split(separator: "'").flatMap { $0 == "aux" ? ["a", "les"] : $0 == "au" ? ["a", "le"] : [String($0)] }
    }

    func withoutLeadIn(_ words: [String]) -> [String] {
        var words = words[...]
        while let count = InstantLists.start(leadIns, of: words) ?? words.first.flatMap({ joints.contains($0) ? 1 : nil }) { words = words.dropFirst(count) }
        return Array(words)
    }

    /// Whether that is a whole request, from its first word to its last.
    func isWhole(_ words: [String]) -> Bool {
        phrases.contains(words) || shapes.contains { shape in
            shape.starts.contains { start in
                guard words.starts(with: start) else { return false }
                let rest = words.dropFirst(start.count)
                return shape.ends.contains { end in
                    rest.count > end.count && rest.suffix(end.count).elementsEqual(end) && isThing(Array(rest.dropLast(end.count)), of: shape, isTold: !end.isEmpty)
                }
            }
        }
    }

    /// What it is about: “this”, “this page”, “the second link”, “the button on the right”. `isTold`: what comes after it shows that it was all said.
    private func isThing(_ words: [String], of shape: Shape, isTold: Bool) -> Bool {
        if words.count == 1 { return shape.pointing.contains(words[0]) }
        func isDeterminer(_ word: String) -> Bool { these.contains(word) || vague.contains(word) }
        guard isDeterminer(words[0]), !words.contains(where: isDoubtful) else { return false }
        var words = words, isTold = isTold
        if let count = InstantLists.end(places, of: words) {
            words.removeLast(count)
            isTold = true
        }
        while words.count > 2, afterwards.contains(words[words.count - 1]) {
            words.removeLast()
            isTold = true
        }
        guard words.count >= 2, !words.dropLast().contains(where: shape.but.contains) else { return false }
        var begins = 0    // the last thing in it
        for index in words.indices.dropFirst() where isDeterminer(words[index]) {
            let first = words[..<(index - 1)], preposition = words[index - 1]
            guard prepositions.contains(preposition), isTold || of.contains(preposition) || first.count > 2 || these.contains(words[0])
                    || first.last.map(only.contains) == true else { return false }
            begins = index
        }
        let noun = words[words.count - 1], before = words[words.count - 2]
        guard shape.things.contains(noun), !(sent.contains(noun) && words.contains(where: last.contains)) else { return false }
        if noun == "one" { return picking.contains(before) }
        // “The link to page”: which? But “sign in button” is one thing, and so is “fond d'écran”.
        guard !prepositions.contains(before) || ["in", "d", "de"].contains(before) else { return false }
        if isTold || only.contains(noun) || these.contains(words[begins]) || (own.contains(noun) && my.contains(before)) { return true }
        let tellers = words[(begins + 1)..<(words.count - 1)]
        return !tellers.isEmpty && ((shape.labeled ?? labeled).contains(noun) || tellers.allSatisfy(telling.contains))
    }

    private func isDoubtful(_ word: String) -> Bool { word.contains(where: \.isNumber) || Self.numbers.contains(word) || doubtful.contains(word) }

    // MARK: Words

    private static let numbers = set("""
        zero two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty
        forty fifty sixty seventy eighty ninety hundred thousand million billion percent
        deux trois quatre cinq sept huit neuf dix onze douze treize quatorze quinze seize vingt trente quarante cinquante soixante septante
        huitante nonante cent cents mille millions
        """)
    private static func set(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }
    /// Every one of the first with every one of the second after it.
    private static func each(_ first: String, _ second: String) -> [[String]] {
        InstantLists.phrases(first).flatMap { one in InstantLists.phrases(second).map { one + $0 } }
    }
    /// One of these, or nothing.
    private static func orNothing(_ ends: String) -> [[String]] { [[]] + InstantLists.phrases(ends) }

    private static let whatIsThis = set("""
        button icon error message page app website site window picture image symbol menu popup tab setting option notification warning chart graph diagram article video
        """)
    /// Not an application, a site or a video: “qui permet de…” may come, as “c'est quoi cette application” may also be “that app”.
    private static let whatIsThisInFrench = set("""
        bouton icone erreur message page fenetre image symbole voyant menu onglet lien reglage option notification avertissement graphique diagramme code
        """)

    static let english = Grammar(
        isEnglish: true,
        joints: set("and then"),
        leadIns: InstantLists.phrases("""
            can you|could you|would you|will you|please|i want you to|i'd like you to|i need you to
            ok|okay|alright|hey|hi|claude|wingsuit|hey wingsuit|so|now|also|just|yes|yeah|oh|um|uh|great|perfect|thanks|thank you
            """),
        courtesies: InstantLists.phrases("please|thanks|thank you|for me|now|right now"),
        shapes: [
            Shape(starts: InstantLists.phrases("click|click on|press|press on|tap|tap on|hit|select|choose|pick"), things: set("""
                button link tab page window menu icon picture image photo video option item article section paragraph heading result message email
                comment file folder app row column cell card tile thumbnail arrow checkbox switch banner logo song episode chat conversation notification one
                """), but: set("post message comment email mail chat note address")),    // “the post button”, “the message icon”: what to write comes next
            // Not a file or a page: in which app, or where, may come. Nor an app: what to do in it.
            Shape(starts: InstantLists.phrases("open|reopen"), things: set("""
                link tab window menu article email message result post chat conversation folder one calendar inbox downloads bookmarks
                """)),
            // One at a time: with several, some may be meant to stay. “The other tab” may be the first of them, “the Safari window” any, and “that window”
            // the one that just opened.
            Shape(starts: InstantLists.phrases("close|quit"), things: set("window tab page app application menu popup dialog panel sidebar one"),
                  labeled: set("menu popup dialog panel sidebar"), but: set("other that")),
            Shape(starts: each("go|go back|switch|switch back|return|take me|take me back|scroll|scroll down|scroll up|scroll back|scroll back up|scroll back down", "to"),
                  things: set("""
                    page link tab window slide section paragraph article chapter picture image photo video song track episode email message result table chart
                    inbox calendar downloads bookmarks comments reviews top bottom beginning start end
                    """), ends: orNothing("of the page|of this page|of the article|of the document")),
            Shape(starts: InstantLists.phrases("minimize|maximize|enlarge|expand|collapse|hide|refresh|reload|pause|mute|unmute|zoom in on|zoom out of"),
                  things: set("window page tab app picture image photo video song chart graph map table section paragraph menu panel sidebar toolbar bar")),
            Shape(starts: InstantLists.phrases("enlarge|expand|collapse|zoom in on"), things: [], pointing: set("this that")),
            Shape(starts: InstantLists.phrases("make"), things: set("text font window picture image photo video page chart graph map table column row button icon"),
                  pointing: set("this that it"),
                  ends: InstantLists.phrases("bigger|smaller|larger|wider|narrower|taller|brighter|darker|louder") + each("a bit|a little", "bigger|smaller|larger")),
            Shape(starts: InstantLists.phrases("explain|explain to me|describe|describe to me|summarize|summarise"), things: set("""
                page article error email message document paragraph section chart graph table diagram picture image photo map code function formula post
                thread conversation video website site menu button icon setting warning notification
                """), pointing: set("this that"), ends: orNothing("to me")),
            Shape(starts: InstantLists.phrases("read|read me|read to me|read out|read out loud"), things: set("article page email message document paragraph section post"),
                  ends: orNothing("to me|out loud|aloud|to me out loud")),
            Shape(starts: InstantLists.phrases("translate"), things: set("page article document website site email"), ends: each("to|into|in", """
                english|french|spanish|german|italian|portuguese|dutch|mandarin|japanese|korean|arabic|russian|polish|greek|hebrew|hindi|turkish
                """)),    // Chinese may be “traditional”
            // Not a file, nor an address: where to is still to come.
            Shape(starts: InstantLists.phrases("copy"), things: set("link url")),
            // Not what somebody means, or does: “by that”, and “with my data”, may come.
            Shape(starts: InstantLists.phrases("what does|what do"), things: set("""
                button icon symbol logo light error message warning notification setting option menu link tab code chart graph diagram picture image page
                """), pointing: set("this that these those"), ends: InstantLists.phrases("mean|do")),
            Shape(starts: InstantLists.phrases("how does"), things: set("button menu page setting option feature tool"), pointing: set("this that"), ends: InstantLists.phrases("work")),
            Shape(starts: InstantLists.phrases("how much does"), things: [], pointing: set("this that"), ends: InstantLists.phrases("cost")),
            // “What's that…” is how people begin who can't think of the word: “…app that finds songs”.
            Shape(starts: InstantLists.phrases("what is"), things: whatIsThis, labeled: set("button icon"), pointing: set("this"), but: set("that")),
            Shape(starts: InstantLists.phrases("what is"), things: whatIsThis, labeled: set("button icon"), pointing: set("this that"), ends: InstantLists.phrases("about|for")),
            // Not a button: in which app may come.
            Shape(starts: InstantLists.phrases("where is|where are"), things: set("folder cursor pointer mouse downloads")),
            Shape(starts: each("how do i|how can i|how to|show me how to", "fix|close|hide"), things: set("error problem window menu tab sidebar toolbar"),
                  pointing: set("this that it")),
            Shape(starts: each("how do i|how can i|how to|show me how to", "change"), things: set("wallpaper")),
        ],
        phrases: InstantLists.phrases("""
            scroll back up|scroll back down|scroll all the way up|scroll all the way down|scroll to the left|scroll to the right
            what is on my screen|what is on the screen|what is on this page|what app is this|what page is this|what website is this|what site is this|what song is this
            """),
        these: set("this that these those"),
        vague: set("the my your his her its our their"),
        only: set("comments reviews top bottom sidebar toolbar cursor pointer mouse wallpaper"),
        labeled: set("button icon link menu tab arrow checkbox switch section sidebar toolbar bar panel popup dialog banner logo"),
        telling: set("""
            first second third fourth fifth sixth last next previous other current whole entire big large small little left right top bottom middle upper lower
            red blue green yellow orange black white gray grey purple pink brown error warning
            downloads documents desktop pictures movies music applications
            """),
        own: set("calendar inbox downloads bookmarks"),
        my: set("my"),
        places: InstantLists.phrases("""
            on the left|on the right|at the top|at the bottom|in the middle
            in the top left corner|in the top right corner|in the bottom left corner|in the bottom right corner
            """),
        afterwards: [],
        prepositions: set("of for in on at to with about by near above below under beside inside over"),
        of: set("of"),
        picking: set("""
            first second third fourth fifth last next previous other big small left right top bottom upper lower
            red blue green yellow orange black white gray grey purple pink brown
            """),
        sent: set("email message post comment photo picture video article document file song episode chat conversation thread notification"),
        last: set("last"),
        doubtful: set("""
            if whether or but when while because unless until before after who which whose where what why how between except without from called named titled
            labeled saying says say said including all every both each everything everyone anything something best worst most same different similar
            new newest latest recent others home main front a an some any no not never none i you we they he she it me us him them
            wait sorry oops nope nah hold hang sec oh whoops rather actually maybe um uh umm uhh uhm hmm er erm ah eh well ok okay
            sentence sentences phrase phrases expression word words quote term
            delete remove erase discard uninstall reset restart reboot shut trash send submit publish share reply forward buy pay order checkout purchase
            subscribe unsubscribe cancel confirm accept agree approve install write type dictate compose search find move paste clear empty call dial
            donate bid transfer withdraw deposit replace overwrite format wipe leave block report book reserve schedule cart basket
            computer mac macbook laptop
            """))

    static let french = Grammar(
        isEnglish: false,
        joints: set("et puis ensuite"),
        leadIns: InstantLists.phrases("""
            peux tu|peut tu|tu peux|est ce que tu peux|est ce que tu pourrais|pourrais tu|tu pourrais|pouvez vous|vous pouvez|pourriez vous
            s il te plait|s il vous plait|stp|ok|okay|bon|alors|donc|maintenant|claude|wingsuit|hey wingsuit
            salut|oui|merci|parfait|euh|ah|oh
            """),
        courtesies: InstantLists.phrases("s il te plait|s il vous plait|stp|merci|pour moi|maintenant|tout de suite"),
        shapes: [
            Shape(starts: each("clique|cliquez|cliquer|appuie|appuyez|appuyer", "sur")
                    + InstantLists.phrases("selectionne|selectionnez|selectionner|choisis|choisissez|choisir"), things: set("""
                bouton lien onglet page fenetre menu icone image photo video option element article section paragraphe titre resultat message courriel email
                mail publication commentaire fichier dossier application app ligne colonne cellule carte vignette fleche case banniere logo chanson episode
                conversation notification
                """)),
            Shape(starts: InstantLists.phrases("ouvre|ouvrez|ouvrir|rouvre|rouvrez|rouvrir"), things: set("""
                lien onglet fenetre menu article courriel email mail message resultat publication conversation dossier calendrier agenda telechargements favoris
                """)),
            Shape(starts: InstantLists.phrases("ferme|fermez|fermer|quitte|quittez|quitter"), things: set("fenetre onglet page application app menu panneau"),
                  labeled: [], but: set("autre")),
            Shape(starts: each("va|allez|aller|retourne|retournez|retourner|reviens|revenez|revenir", "a|sur|dans|jusqu a") + each("passe|passez|passer", "a")
                    + each("descends|descendez|descendre|monte|montez|monter|remonte|remontez|remonter|defile|defilez|defiler|fais defiler",
                           "a|jusqu a|vers le bas jusqu a|vers le haut jusqu a"), things: set("""
                page lien onglet fenetre diapositive diapo section paragraphe article chapitre image photo video chanson piste episode courriel email mail message
                resultat tableau calendrier agenda telechargements favoris commentaires avis haut bas debut fin
                """), ends: orNothing("de la page|de cette page|de l article|du document")),
            Shape(starts: InstantLists.phrases("""
                minimise|minimisez|minimiser|agrandis|agrandissez|agrandir|cache|cachez|cacher|masque|masquez|masquer
                actualise|actualisez|actualiser|recharge|rechargez|recharger|zoome sur|zoomez sur|zoomer sur
                """), things: set("fenetre page onglet application app image photo video carte tableau section menu panneau barre")),
            Shape(starts: InstantLists.phrases("agrandis|agrandissez|agrandir|zoome sur|zoomez sur|zoomer sur"), things: [],
                  pointing: set("ca cela ceci")),
            Shape(starts: InstantLists.phrases("rends|rendez|rendre|mets|mettez|mettre|fais|faites"),
                  things: set("texte police fenetre image photo video page tableau colonne ligne bouton icone"), pointing: set("ca cela ceci"),
                  ends: each("plus|un peu plus", "grand|grande|gros|grosse|petit|petite|large|sombre|clair|claire|fort")),
            Shape(starts: each("explique|expliquez|decris|decrivez|resume|resumez", "moi|nous") + each("me|nous", "decrire|resumer")
                    + InstantLists.phrases("m expliquer|nous expliquer|explique|expliquez|expliquer|decris|decrivez|decrire|resume|resumez|resumer"), things: set("""
                page article erreur courriel email mail message document paragraphe section graphique diagramme tableau image photo carte code fonction formule
                publication conversation video site menu bouton icone reglage avertissement notification
                """), pointing: set("ca cela ceci")),
            Shape(starts: InstantLists.phrases("lis|lis moi|lisez|lisez moi|lire|me lire"),
                  things: set("article page courriel email mail message document paragraphe section publication"), ends: orNothing("a voix haute|a haute voix")),
            Shape(starts: InstantLists.phrases("traduis|traduis moi|traduisez|traduisez moi|traduire|me traduire"),
                  things: set("page article document site courriel email mail"), ends: each("en", """
                francais|anglais|espagnol|allemand|italien|portugais|neerlandais|mandarin|japonais|coreen|arabe|russe|polonais|grec|hebreu|hindi|turc
                """)),
            Shape(starts: InstantLists.phrases("copie|copiez|copier"), things: set("lien url")),
            Shape(starts: InstantLists.phrases("qu est ce que"), things: whatIsThisInFrench, pointing: set("ca cela ceci"), ends: InstantLists.phrases("veut dire|signifie|fait")),
            Shape(starts: InstantLists.phrases("c est quoi|que veut dire|que signifie|que fait|a quoi sert"), things: whatIsThisInFrench, pointing: set("ca cela ceci")),
            Shape(starts: InstantLists.phrases("ou est|ou sont|ou se trouve"), things: set("curseur pointeur souris telechargements")),
            Shape(starts: each("comment|comment je fais pour|comment faire pour|comment je peux|comment puis je|montre moi comment",
                               "fermer|reparer|corriger|regler|cacher|masquer"),
                  things: set("erreur probleme fenetre menu onglet"), pointing: set("ca cela ceci")),
            Shape(starts: each("comment|comment je fais pour|comment faire pour|comment je peux|comment puis je|montre moi comment", "changer"), things: set("ecran")),
        ],
        phrases: InstantLists.phrases("""
            descends en bas de la page|descends jusqu en bas|descends tout en bas|remonte en haut de la page|remonte jusqu en haut|remonte tout en haut
            va en bas de la page|va en haut de la page|va tout en bas|va tout en haut
            qu est ce que c est que ca|ca veut dire quoi
            qu est ce qu il y a sur mon ecran|qu est ce qu il y a sur l ecran|qu est ce qu il y a sur cette page
            """),
        these: set("ce cet cette ces"),
        vague: set("le la les l mon ma mes ton ta tes son sa ses notre nos votre vos leur leurs"),
        only: set("commentaires avis haut bas curseur pointeur souris"),
        labeled: set("bouton icone lien menu onglet fleche section barre panneau banniere logo ecran"),
        telling: set("""
            premier premiere deuxieme troisieme quatrieme cinquieme sixieme second seconde dernier derniere prochain prochaine autre
            petit petite grand grande gros grosse
            """),
        own: set("calendrier agenda telechargements favoris"),
        my: set("mon mes"),
        places: InstantLists.phrases("""
            a gauche|a droite|de gauche|de droite|du haut|du bas|du milieu|en haut a gauche|en haut a droite|en bas a gauche|en bas a droite
            en haut de la page|en bas de la page
            """),
        afterwards: set("""
            suivant suivante precedent precedente laterale
            bleu bleue rouge vert verte jaune orange noir noire blanc blanche gris grise violet violette rose brun brune
            """),
        prepositions: set("de d du a dans sur sous pour par avec vers"),
        of: [],    // “le lien de ce courriel” is the one in it
        picking: [],
        sent: set("courriel email mail message publication commentaire photo image video article document fichier chanson episode conversation notification"),
        last: set("dernier derniere"),
        doubtful: set("""
            si quand lorsque pendant parce car mais que qu qui dont ou quoi comment pourquoi combien entre sauf sans avant apres depuis partir
            appele appelee nomme nommee intitule intitulee disant dit tout tous toute toutes chaque plusieurs meilleur meilleure meilleurs meilleures pire
            meme memes nouveau nouvelle nouvel nouveaux nouvelles recent recente autres accueil principal principale un une des quelque quelques aucun aucune
            je tu il elle on nous vous ils elles me te se lui ne pas
            non attends attendez attend pardon desole desolee oups enfin plutot oh ah euh heu hum ben bah bon voila ok okay
            phrase phrases expression mot mots citation terme
            supprimer suppression corbeille effacer enlever retirer envoyer envoi soumettre publier partager repondre acheter achat payer commander commande
            annuler ecrire taper dicter chercher recherche rechercher trouver deplacer coller appeler vider desinstaller redemarrer reinitialiser eteindre
            ordinateur mac macbook portable
            """))
}

extension InstantLists {
    /// How many words the longest of `phrases` that `keys` end with has; nil if they end with none of them.
    static func end(_ phrases: [[String]], of keys: [String]) -> Int? {
        phrases.filter { keys.count >= $0.count && keys.suffix($0.count).elementsEqual($0) }.map(\.count).max()
    }
}

extension ListeningTimings {
    /// Once what was said sounds finished, it goes when the voice has been quiet for this long, in seconds.
    ///
    /// People pause within a request, but where it could end as it is, and goes on all the same, hardly ever for more than a second.
    /// Recognition writes the last word 0.2 to 0.4 seconds after it was said as a rule, and a full second at the latest, so by then it is
    /// also known whether the words that sound finished are all there are.
    static let quietOnceFinished = 1.5
    /// And no sooner than this long after recognition last changed the words. What changed less than `stillTalking` ago doesn't go by itself.
    static let quietAfterFinishedWords = 1.1
    /// A voice this much later than the words, in seconds, is saying something that isn't written yet.
    static let voiceAheadOfWords = 0.3
    /// Whoever takes over with the shortcut has something to add, and the last word of what they said before is often only written after that. What
    /// was said this long after they pressed it, in seconds, is what they had to add.
    static let saidAfterTakingOver = 0.5

    /// The same, once what was said sounds finished (see `SoundsFinished`): it goes sooner, never later. Only if it is known when the voice went
    /// quiet: not after whispering, nor while a voice or an “umm” went on after the words, also if those were written another way since. And not for a
    /// whole command, which has a quiet of its own.
    /// `mayChangeUntil`: another recognition has just heard all of it once more, and may have more to say until then.
    func endingSooner(_ facts: QuickEnd.Facts, mayChangeUntil: Double) -> ListeningTimings {
        guard facts.command == nil, let words = facts.lastWordsAt, let ended = facts.voiceEndedAt,
              ended > words - QuickEnd.longestForWords, ended <= words + Self.voiceAheadOfWords,
              facts.lastFillerAt.map({ $0 <= min(words, facts.newWordsAt ?? words) }) ?? true,
              facts.takenOverAt.map({ ended > $0 + Self.saidAfterTakingOver }) ?? true else { return self }
        var end = max(ended + Self.quietOnceFinished, words + Self.quietAfterFinishedWords, mayChangeUntil)
        // Somebody may just be beginning to talk again, with a sound such as “s”.
        if let sound = facts.lastSoundAt, sound > ended { end = max(end, min(sound + QuickEnd.momentToTell, end + QuickEnd.longestHoldForSound)) }
        return ending(afterQuiet: end - words)
    }
}
