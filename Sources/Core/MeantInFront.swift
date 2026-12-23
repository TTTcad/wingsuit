import Foundation

/// Whether a request is plainly about something that is in front of the user, as “archive this email” is.
///
/// With “Work in the background when possible” on, that lets Claude do it right there, on the screen the user is working on, without a
/// question. So an everyday word isn't enough: “this” is also this Friday, a file that is attached, or what comes next, as in “add this to my
/// list: milk”, and “I'll be here” is what somebody is to be told. Only what begins with something to be done to it counts, and only a thing that
/// is on a screen. In doubt the answer is no, and little is lost: Claude can tell by itself what was meant, and says so (bring_to_front).
///
/// Whether a picture of the screen goes along with a request is another question, with more to be said for it (`FirstLook`).
enum MeantInFront {
    static func isPlain(_ request: String, attachments: Int = 0) -> Bool {
        // With something attached, “this” is that.
        guard attachments == 0 else { return false }
        let first = Beginning(of: request)
        var words = first.words[...]
        while let phrase = politely.first(where: { words.starts(with: $0) }) { words = words.dropFirst(phrase.count) }
        if !first.isGiven, namesTheScreen(words) { return true }
        for length in stride(from: 3, through: 1, by: -1) where words.count > length {
            let said = words.prefix(length).joined(separator: " "), rest = words.dropFirst(length)
            if let deed = deeds[said], let object = object(in: rest), isPlain(deed, object, rest.dropFirst(object.words), first) { return true }
            if !first.isGiven, isTheOnlyOne(said, rest) { return true }
        }
        return false
    }

    /// The first sentence of a request, and how it goes on.
    struct Beginning: Equatable {
        enum End { case nothing, sentence, colon, quote }
        /// Its words alone, in small letters without accents. A comma stays, as a word of its own.
        var words: [String]
        /// Whether something comes after it. After a colon, a quotation mark or on the next line, that is what the first sentence is about:
        /// “send this to Anna: see you at five”.
        var end = End.nothing

        /// However long the request is, how it begins tells.
        init(of request: String) {
            let text = String(request.prefix(400))
            // “5:30”, “2.5” and an address have such marks of their own.
            let mark = text.range(of: "(?<![0-9]):(?!//)|:(?![0-9/])|[“”«\"\\n]|[.!?…;](?=\\s|$)", options: .regularExpression)
            words = Self.words(in: mark.map { String(text[..<$0.lowerBound]) } ?? text)
            guard let mark else { return }
            let rest = text[mark.upperBound...]
            guard rest.contains(where: { $0.isLetter || $0.isNumber }), !Self.thanks.contains(Self.words(in: String(rest))) else { return }
            let last = text[mark.lowerBound]
            end = ".!?…;".contains(last) ? .sentence : last == ":" || last.isNewline ? .colon : .quote
        }

        /// What it is about comes with it.
        var isGiven: Bool { end == .colon || end == .quote }

        private static let thanks = [["thanks"], ["thank", "you"], ["please"], ["merci"], ["s", "il", "te", "plait"], ["s", "il", "vous", "plait"]]
        private static func words(in text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: ",", with: " , ")
                .split { !$0.isLetter && !$0.isNumber && $0 != "," }.map(String.init)
        }
    }

    // MARK: What it is about

    /// Whether the words name something that is on a screen, and which: “this email”, “cette page”.
    static func namesAThing(_ words: String) -> Bool {
        let words = words.split(separator: " ").map(String.init)
        return words.indices.contains { object(in: words[$0...])?.thing != nil }
    }

    /// “This”, alone or with the name of something that is on a screen, where the words begin; and how many of them it takes.
    private static func object(in words: ArraySlice<String>) -> (thing: String?, words: Int)? {
        guard let first = words.first else { return nil }
        let isFrench = theseInFrench.contains(first)
        guard isFrench || this.contains(first) else { return nil }
        let rest = words.dropFirst(), skipped = !isFrench && rest.first.map(whole.contains) == true ? 1 : 0
        let names = isFrench ? thingsInFrench : things
        // “E-mail”, “pop-up” and “pièce jointe” are two words.
        for length in [2, 1] {
            let name = rest.dropFirst(skipped).prefix(length)
            if name.count == length, names.contains(name.joined(separator: " ")) { return (name.joined(separator: " "), 1 + skipped + length) }
        }
        // “Ce”, “cette” and “ces” never stand alone.
        return isFrench ? nil : (nil, 1)
    }

    private static func set(_ words: String) -> Set<String> { Set(words.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) }
    /// Each word, and with an s.
    private static func several(_ words: String) -> Set<String> { set(words).reduce(into: []) { $0.formUnion([$1, $1 + "s"]) } }

    private static let this = set("this, these, ca, ceci, cela"), theseInFrench = set("ce, cet, cette, ces")
    private static let whole = set("whole, entire, open, selected, highlighted, web, browser")
    private static let things = several("""
        email, e mail, message, thread, conversation, chat, comment, post, tweet, page, webpage, website, site, tab, window, screen, popup, pop up, dialog, banner, notification, button, link, field, form, checkbox, menu,
        file, folder, document, doc, pdf, sheet, spreadsheet, table, row, column, cell, slide, presentation, photo, picture, image, screenshot, video, text, paragraph, sentence, word, line, section, selection, title,
        heading, article, app, one, error, draft, attachment
        """).union(["mail", "box", "boxes"])
    private static let thingsInFrench = several("""
        mail, email, e mail, courriel, message, conversation, discussion, commentaire, page, site, onglet, fenetre, ecran, bouton, lien, champ, formulaire, case, menu, fichier, dossier, document, pdf, feuille, ligne, colonne,
        cellule, diapo, diapositive, presentation, photo, image, capture, video, texte, paragraphe, phrase, mot, section, selection, titre, article, app, application, erreur, brouillon, notification, piece jointe
        """).union(["tableau", "tableaux", "pieces jointes"])

    // MARK: What is to be done to it

    private enum Deed {
        /// What comes after a colon is the reply, or what goes into the form, and not what is meant.
        case reply
        /// The same, for “fill this in”.
        case fill
        /// Something to be done to a thing that is there. Not what is told or written to somebody, or put on a list.
        case handle
        /// Something to be done to words. They can come right after it as well: “translate this. Good morning.”
        case workOn
        /// “Send this” alone may be about what comes next, and so may “send this message to Anna”.
        case send
        /// “Mark this as unread”, but not “mark this down”.
        case mark
        /// “Check this box”, but not “check this out”.
        case tick
        /// “Turn this into a table”, but not “turn this off”.
        case turn
        /// “Make this shorter”, but not “make this Friday special”.
        case make
    }

    /// Every way to say it in French that a request begins with, by its stem: “archive”, “archivez” and “archiver”.
    private static func er(_ stems: String) -> Set<String> { set(stems).reduce(into: []) { $0.formUnion([$1 + "e", $1 + "ez", $1 + "er"]) } }
    private static let onto = er("cliqu").union(["appuie", "appuyez", "appuyer"])

    private static let deeds: [String: Deed] = {
        var deeds: [String: Deed] = [:]
        func add(_ deed: Deed, _ words: Set<String>) { for word in words { deeds[word] = deed } }
        add(.reply, set("reply to, respond to, reponds a, repondez a, repondre a, fill in, fill out, remplis, remplissez, remplir"))
        add(.fill, set("fill"))
        add(.handle, set("""
            archive, delete, trash, close, open, move, duplicate, share, forward, print, bookmark, rename, resize, crop, rotate, flag, star, pin, unpin, mute, unmute, download, install, click, click on, press, tap, select,
            highlight, accept, decline, reject, dismiss, submit, publish, sign, expand, collapse, minimize, minimise, maximize, maximise, hide, merge, unsubscribe from,
            ouvre, ouvrez, ouvrir, agrandis, agrandissez, agrandir, reduis, reduisez, reduire
            """))
        add(.handle, er("archiv, supprim, effac, ferm, deplac, dupliqu, partag, transfer, imprim, renomm, redimensionn, recadr, epingl, telecharg, install, selectionn, surlign, coch, decoch, sign, accept, refus, valid, masqu"))
        add(.handle, onto.union(onto.map { $0 + " sur" }))
        add(.workOn, set("""
            answer, translate, summarize, summarise, fix, correct, proofread, shorten, rewrite, rephrase, copy, save, convert, format, sort, clean up, tidy up,
            traduis, traduisez, traduire, raccourcis, raccourcissez, raccourcir, convertis, convertissez, convertir
            """))
        add(.workOn, er("resum, corrig, reformul, copi, enregistr, sauvegard, tri"))
        add(.send, set("send, envoie, envoyez, envoyer"))
        add(.mark, er("marqu").union(["mark"]))
        add(.tick, set("check, uncheck, tick"))
        add(.turn, set("turn"))
        add(.make, set("make, rends, rendez, rendre"))
        return deeds
    }()

    private static func isPlain(_ deed: Deed, _ object: (thing: String?, words: Int), _ rest: ArraySlice<String>, _ first: Beginning) -> Bool {
        let next = rest.first
        // “This Friday”, and “this down: …”, are something else.
        let goesOn = next.map(goingOn.contains) ?? true
        if deed == .reply { return goesOn }
        if deed == .fill { return next == "in" || next == "out" }
        guard !first.isGiven else { return false }
        switch deed {
        case .reply, .fill, .handle: return goesOn
        case .workOn: return goesOn && next != "," && first.end == .nothing && (object.thing != nil || rest.count <= 3)
        case .send: return object.thing.map { !dictated.contains($0) } ?? false && next.map(sentTo.contains) ?? true
        case .mark: return next == "as" || next == "comme"
        case .tick: return object.thing != nil
        case .turn: return next == "into"
        case .make:
            let how = rest.drop(while: degrees.contains), length = how.starts(with: ["full", "screen"]) || how.starts(with: ["plain", "text"]) ? 2 : 1
            // “Plus court”; and “make this red”, but not “make this red dress a gift”.
            if let first = how.first, ["plus", "moins"].contains(first) { return how.count > 1 }
            return (length == 2 || how.first.map(looks.contains) ?? false) && how.dropFirst(length).first.map { goingOn.contains($0) || $0 == "than" } ?? true
        }
    }

    private static let goingOn = set("please, now, too, also, again, instead, and, then, to, into, in, on, as, with, from, for, by, that, saying, stp, svp, s, maintenant, aussi, et, puis, a, au, aux, en, dans, sur, avec, pour, de, du, des, vers, comme, par, que")
        .union([","])
    private static let dictated = several("message, text, comment, commentaire"), sentTo = set("to, a, au, aux, now, please, maintenant")
    private static let degrees = set("a, bit, little, much, even, un, peu, encore")
    private static let looks = set("""
        shorter, longer, bigger, smaller, larger, wider, narrower, taller, clearer, simpler, nicer, brighter, darker, friendlier, bold, italic, underlined, red, blue, green, black, white, fullscreen, public, private
        """)

    // MARK: What there is only one of

    /// The window, the page, or the button to click.
    private static func isTheOnlyOne(_ deed: String, _ words: ArraySlice<String>) -> Bool {
        guard let article = words.first, ["the", "that", "la", "le"].contains(article) else { return false }
        let what = words.dropFirst()
        func isAll(_ name: Set<String>) -> Bool { what.first.map(name.contains) ?? false && what.dropFirst().first.map(afterTheOnlyOne.contains) ?? true }
        if toWindows.contains(deed), article != "le", isAll(["window", "fenetre"]) { return true }
        if toPages.contains(deed), article != "that", article != "le", isAll(["page"]) { return true }
        return toButtons.contains(deed) && what.prefix(2).contains { $0 == "button" || $0 == "bouton" }
    }
    private static let afterTheOnlyOne = set("please, now, and, to, into, stp, svp, maintenant, et, a, au, en, vers").union([","])
    private static let toWindows = set("close, minimize, minimise, maximize, maximise, resize, move, hide, agrandis, agrandissez, agrandir, reduis, reduisez, reduire").union(er("ferm, redimensionn, deplac, masqu"))
    private static let toPages = set("refresh, reload, print, translate, summarize, summarise, bookmark, traduis, traduisez, traduire").union(er("actualis, recharg, imprim, resum"))
    private static let toButtons = set("click, click on, press, tap").union(onto.map { $0 + " sur" })

    /// In so many words, but for what is told to somebody, or asked about screens.
    private static func namesTheScreen(_ words: ArraySlice<String>) -> Bool {
        words.count <= 14 && beforeTheScreen.contains { words.starts(with: $0) }
            && [["my", "screen"], ["the", "screen"], ["mon", "ecran"], ["l", "ecran"]].contains { words.suffix(2).elementsEqual($0) }
    }
    private static let beforeTheScreen = ["look at", "what s on", "what is on", "click", "close everything on", "close all windows on", "regarde", "regardez", "regarder", "qu est ce qu il y a", "qu y a t il"]
        .map { $0.split(separator: " ").map(String.init) }

    private static let politely = [
        ",", "please", "now", "ok", "okay", "then", "just", "and", "can you", "could you", "would you", "will you", "go ahead and",
        "maintenant", "alors", "puis", "et", "peux tu", "pouvez vous", "pourrais tu", "pourriez vous", "tu peux", "vous pouvez", "tu pourrais", "vous pourriez", "est ce que", "s il te plait", "s il vous plait", "stp", "svp",
    ].map { $0.split(separator: " ").map(String.init) }
}

/// The apps a request names, of the ones on this Mac.
///
/// With “Work in the background when possible” on, a request that names no other app than the one the user is in is mostly about what is in front of
/// them. Claude is told so, and gets a picture of it. And only where a request is about the app they are in does Claude use their own window there without
/// a question. Little hangs on it: a name that is missed costs that picture, or a question, and a word taken for a name costs a step, as Claude finds
/// out by itself then.
struct AppsNamed: Equatable {
    private(set) var apps: [InstantApp] = []
    /// A name that more than one app goes by.
    private(set) var isUnclear = false

    init(in request: String, among known: InstantApps) {
        // However long the request is, how it begins tells.
        let text = String(request.prefix(400)), words = InstantText.words(of: text)
        var index = 0
        while index < words.count {
            var length = 1
            if !InstantNames.fillers.contains(words[index].key), Self.isGivenAsName(index, words, text) {
                // “Google Docs” before “Google”.
                for count in (1...4).reversed() where index + count <= words.count {
                    let name = words[index..<index + count]
                    guard name.dropFirst().allSatisfy({ $0.gap == .none }), name.last.map({ !InstantNames.fillers.contains($0.key) }) == true else { continue }
                    let match = known.named(name.map(\.key))
                    guard match != .none else { continue }
                    if case .one(let app) = match {
                        if !apps.contains(app) { apps.append(app) }
                    } else {
                        isUnclear = true
                    }
                    length = count
                    break
                }
            }
            index += length
        }
    }

    /// Whether one of them is another than this one.
    func hasOther(than name: String, _ bundleID: String?) -> Bool { isUnclear || apps.contains { !Self.isThis($0, name, bundleID) } }

    /// Whether this one is among them. By a name that more than one app goes by, that can't be told.
    func has(_ name: String, _ bundleID: String?) -> Bool { apps.contains { Self.isThis($0, name, bundleID) } }

    private static func isThis(_ app: InstantApp, _ name: String, _ bundleID: String?) -> Bool {
        app.bundleID.lowercased() == bundleID?.lowercased() || OffLimits.namesMatch(app.name, name)
    }

    /// Many apps are called by an everyday word, such as Notes, Messages or Preview. It stands for the app if it is written like a name, or after a
    /// word that leads somewhere: “in my notes”, but not “add notes”.
    private static func isGivenAsName(_ index: Int, _ words: [InstantWord], _ text: String) -> Bool {
        if text[words[index].range].first?.isUppercase == true { return true }
        guard let before = words[..<index].last(where: { !InstantNames.fillers.contains($0.key) }) else { return false }
        return leading.contains(before.key)
    }
    private static let leading: Set<String> = [
        "in", "into", "inside", "on", "onto", "to", "from", "with", "using", "via", "use", "open", "launch", "start", "quit",
        "dans", "sur", "avec", "vers", "depuis", "utilise", "utilisez", "ouvre", "ouvrez", "ouvrir", "lance", "lancez", "quitte", "quittez",
    ]
}

extension KeyCombo {
    /// Whether these keys mostly lead out of the app in front: to Spotlight, another app, another desktop, or all of the windows.
    var leadsElsewhere: Bool {
        if modifiers.contains(.function) { return true }
        switch key {
        case .named(.f3), .named(.f4), .named(.f11): return true
        case .named(.space): return modifiers.contains(.command) || modifiers.contains(.control)
        case .named(.tab): return modifiers.contains(.command)
        case .named(.escape): return modifiers.isSuperset(of: [.command, .option])
        case .named(.up), .named(.down), .named(.left), .named(.right): return modifiers.contains(.control)
        case .character(let character): return character.isNumber && modifiers.contains(.control)
        default: return false
        }
    }
}
