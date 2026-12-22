import Foundation

// Whether a name that was said is the app, the website or the folder that has it. Many of those names are ordinary words
// too: “open Preview” is the app, while “open the preview” and “show me a preview” are about something on the screen. What
// tells them apart is what stands before the name, and the verb. What stays in doubt is for Claude.

/// A verb that goes before a name, as it was said.
struct InstantVerb: Equatable {
    enum Kind: Equatable {
        case open
        /// Of an app, or a site: nobody starts a folder.
        case start
        /// To a website only: “visit”.
        case visit
        /// Somewhere: “go to”.
        case goTo
        case quit, hide
    }

    var kind: Kind
    var language: InstantLanguage
    /// Apps are what one opens, launches, switches to and quits. A preview, a sidebar or a script is shown, run, closed or
    /// hidden as well.
    var isForApps = false
    /// It says itself that a website is meant: “open the website …”.
    var saysSite = false
    /// It ends in an article: “va au …”.
    var article = InstantArticle.none

    var opens: Bool { kind != .quit && kind != .hide }
}

/// What stands before a name.
enum InstantArticle: Equatable {
    case none
    /// “The”, “le”, “la”, “les”, “l’”, “au”: the word itself, as some names have one of their own, such as Le Monde.
    case the(String)
    /// “My”, “our”, “mon”, “nos”.
    case my
    /// “A”, “an”, “un”, “une”, “des”: any one of them, so never the one by that name.
    case any

    private static let english: [String: InstantArticle] = ["the": .the("the"), "a": .any, "an": .any, "my": .my, "our": .my]
    private static let french: [String: InstantArticle] = [
        "le": .the("le"), "la": .the("la"), "les": .the("les"), "l": .the("l"), "au": .the("le"), "aux": .the("les"),
        "un": .any, "une": .any, "des": .any, "du": .any, "de": .any, "d": .any,
        "mon": .my, "ma": .my, "mes": .my, "notre": .my, "nos": .my,
    ]

    /// What `key` is, if it is an article in `language`. In French, “a” is “à”, which is none.
    init?(_ key: String, in language: InstantLanguage) {
        guard let article = (language == .french ? Self.french : Self.english)[key] else { return nil }
        self = article
    }

    /// `keys` without the articles they begin with, and what those say. What isn't an article in `language` is part of the
    /// name: “open Le Monde” in English is the newspaper.
    static func split(_ keys: [String], in language: InstantLanguage) -> (article: InstantArticle, name: [String]) {
        var article = InstantArticle.none, name = keys[...]
        while name.count > 1, let first = name.first, let found = InstantArticle(first, in: language) {
            // “Mes”, “des” and the like say more than the “le” after them.
            switch (article, found) {
            case (.any, _), (.my, .the): break
            default: article = found
            }
            name = name.dropFirst()
        }
        return (article, Array(name))
    }
}

enum InstantNaming {
    private static func names(_ list: String) -> Set<String> {
        Set(list.split { $0 == "|" || $0 == "\n" }.map { InstantNames.squashed(String($0)) })
    }

    // MARK: Apps

    /// Whether `name`, by which an app on this Mac goes, is that app. `isCalledApp`: “the Preview app”.
    static func isApp(_ name: String, after article: InstantArticle, _ verb: InstantVerb, isCalledApp: Bool) -> Bool {
        switch article {
        case .any: return false
        case .none:
            if isCalledApp || verb.isForApps { return true }
            return !onScreen.contains(name) && (verb.kind == .start || !inOtherApps.contains(name))
        case .the, .my:
            // “My mail app” may be any that does mail.
            if isCalledApp { return article != .my || !kinds.contains(name) }
            if unmistakable.contains(name) || InstantSites.isBrand(name) { return true }
            guard verb.opens, ofTheUsers.contains(name) else { return false }
            return article == .my || verb.isForApps
        }
    }

    /// Whether a part of an app or a page often has this name as well.
    static func isOnScreen(_ name: String) -> Bool { onScreen.contains(name) }

    /// Whatever stands before these, nothing but the app has the name.
    private static let unmistakable: Set<String> = names("""
        safari|apple safari|finder|facetime|face time|imessage|i message|app store|mac app store|apple app store|weather|apple weather|meteo
        calculator|calculatrice|calculette|text edit|textedit|quicktime|quick time|quicktime player|photo booth|photobooth|font book
        automator|siri|itunes|i tunes|apple music|apple tv|apple maps|apple notes|apple calendar|garageband|garage band|imovie|i movie|xcode
        activity monitor|task manager|moniteur d’activite|gestionnaire des taches|disk utility|utilitaire de disque|script editor
        keychain access|trousseaux d’acces|trousseau d’acces|system information|system settings|system preferences|reglages systeme
        preferences systeme|mac settings|mac s settings|chrome|google chrome|firefox|microsoft edge|vivaldi|chromium|duckduckgo
        vs code|vscode|visual studio code|android studio|iterm|docker desktop|github desktop|arduino ide|pycharm|intellij
        microsoft word|microsoft excel|microsoft powerpoint|microsoft outlook|microsoft onenote|onenote|microsoft teams
        adobe acrobat|acrobat reader|photoshop|photo shop|indesign|premiere pro|after effects|lightroom|inkscape|gimp|krita
        davinci resolve|final cut pro|logic pro|vlc|audacity|obs|obs studio|roblox studio|unity hub|godot|epic games launcher
        minecraft launcher|battle net|1password|one password|raycast|alfred|wingsuit
        """)

    /// Things of the user's own, which an app of that name keeps: “open my calendar”. After “the” they are the app only with
    /// a verb for apps: “switch to the calendar”, but not “show me the messages”, which may be those on a page.
    private static let ofTheUsers: Set<String> = names("""
        calendar|calendrier|agenda|contacts|address book|carnet d’adresses|reminders|rappels|notes|photos|messages|text messages|sms
        music|musique|podcasts|balados|clock|horloge|dictionary|dictionnaire|terminal|stickies|sticky notes|voice memos|memos vocaux
        passwords|mots de passe|keychain|simulator|simulateur|voice recorder|dictaphone|reglages|parametres
        """)

    /// Parts of an app or a page as often as names of apps: “show code”, “hide preview”, “go to settings”, “start screen
    /// sharing”.
    private static let onScreen: Set<String> = names("""
        preview|apercu|code|search|recherche|console|stats|statistics|statistiques|home|accueil|maison|domicile|tips|astuces
        shortcuts|raccourcis|games|jeux|plans|news|books|livres|pages|numbers|docs|apps|screenshot|capture d’ecran|screen sharing|partage d’ecran
        cursor|line|element|box|motion|rectangle|magnet|bridge|playground|sketch|journal|phone|telephone|tv|text editor|code editor
        settings|system setting|preferences|reglages|parametres
        """)
    /// A part of other apps as well, but one that isn't run there: a code editor shows and hides its terminal.
    private static let inOtherApps: Set<String> = names("terminal")

    /// What an app does, more than its name.
    private static let kinds: Set<String> = names("mail|music|musique")

    // MARK: Websites

    /// What it takes for a website to be meant, where its name is an ordinary word too.
    enum Doubt {
        /// “The Le Monde website”: the word alone is about something else.
        case needsWordSite
        /// “Go to Box” and “visit Target” do. “Open the box” says nothing about a website, and “go to the box” neither.
        case needsClearVerb
        /// “Open Apple” does; “show me the apple” doesn't.
        case needsNoArticle
    }

    private static let doubts: [String: Doubt] = {
        var table: [String: Doubt] = [:]
        for name in names("chapters|chat|monde|devoir|equipe|poste") { table[name] = .needsWordSite }
        for name in names("""
            target|medium|skip|max|wise|poe|threads|linear|brilliant|indigo|box|scratch|wired|simons|x|crave|peacock|guardian|verge
            genius|booking|itch|marketplace|wiki
            icloud
            """) { table[name] = .needsClearVerb }    // iCloud is the folder, the website or the settings
        for name in names("""
            apple|classroom|liberation|kayak|tenor|thesaurus|fandom|meetup|speedrun|realtor|paramount|pandora|zoom|copilot|indeed|uber
            audible|ups|tumbler|dribble|mistral|proton|printables|mastodon|asana|perplexity|yahoo mail|deep l|speed test|test de vitesse
            """) { table[name] = .needsNoArticle }
        return table
    }()

    /// Whether `name`, by which a website goes, is that website. `own`: the article its name has, as “le” in Le Monde.
    /// `keys`: all that was said, with its articles. `isCalledSite`: “the Box website”.
    static func isSite(_ name: String, own: String?, after article: InstantArticle, _ keys: [String], _ verb: InstantVerb, isCalledSite: Bool) -> Bool {
        if isCalledSite { return article != .any || verb.saysSite }
        if article == .any { return false }
        // “Open Le Monde”, said in English, can't be about the world; nor can “ouvre The Verge”.
        let isForeign = own.map { InstantArticle($0, in: verb.language) == nil } ?? false
        if isForeign, keys.first == own { return true }
        let isItsOwn = own.map { article == .the($0) } ?? false
        let isClear = verb.kind == .goTo || verb.kind == .visit
        switch doubts[name] {
        case .needsWordSite: return false
        case .needsClearVerb: return isClear && (article == .none || isItsOwn)
        case .needsNoArticle: return article == .none
        case nil: break
        }
        // “La Presse” is the newspaper, and “ma presse” isn't.
        guard let own, own != "the" else { return true }
        return article == .none || (isItsOwn && (isClear || verb.isForApps))
    }

    /// Whether something else may have the name of a website, too.
    static func isDoubtful(_ name: String) -> Bool { doubts[name] != nil }

    // MARK: Folders

    /// Whether `name`, by which one of the usual folders goes, is that folder. `isCalledFolder`: “the pictures folder”.
    static func isFolder(_ name: String, after article: InstantArticle, _ verb: InstantVerb, isCalledFolder: Bool) -> Bool {
        switch article {
        case .any: return false
        case _ where isCalledFolder: return true
        case .my: return true
        case .the: return !foldersOnScreen.contains(name)
        case .none: return verb.isForApps || !foldersOnScreen.contains(name)
        }
    }

    /// What pages and apps show as well: “show me the pictures”, “go to videos”.
    private static let foldersOnScreen: Set<String> = names("pictures|images|movies|videos|films|documents|applications")
}
