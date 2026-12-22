import Foundation

// Apps by name: the ones on this Mac, by the names they have and the names people use for them.

/// How names are compared: without case, accents, spaces, hyphens, or words like “the”. What those say about what is meant is
/// for `InstantNaming`.
enum InstantNames {
    /// Small words that people put in or leave out: “the App Store”, “l’App Store”, “livre des polices”.
    static let fillers: Set<String> = [
        "the", "a", "an", "my", "our", "le", "la", "les", "l", "un", "une", "des", "du", "de", "d", "mon", "ma", "mes", "notre",
        "nos", "au", "aux",
    ]

    /// The words that count, without the ones that say nothing. The last word always counts: without it, “Find My” would be
    /// any “find”.
    static func core(_ keys: [String]) -> [String] {
        guard let last = keys.last else { return keys }
        return keys.dropLast().filter { !fillers.contains($0) } + [last]
    }

    /// The name as one run of letters and digits: “GitHub Desktop” and “git hub desktop” are both “githubdesktop”.
    static func squashed(_ name: String) -> String {
        squashed(InstantText.words(of: name).map(\.key))
    }

    static func squashed(_ keys: [String]) -> String {
        core(keys).joined().filter { $0.isLetter || $0.isNumber }
    }

    /// How many letters must change to make one name of the other: put in, left out, replaced, or two swapped. Counts no
    /// further than `limit`; more than that is `limit + 1`.
    static func distance(_ one: [Character], _ other: [Character], limit: Int) -> Int {
        guard abs(one.count - other.count) <= limit else { return limit + 1 }
        if one == other { return 0 }
        var beforeLast = [Int](repeating: 0, count: other.count + 1)
        var last = Array(0...other.count)
        for i in 1...max(one.count, 1) where i <= one.count {
            var row = [Int](repeating: 0, count: other.count + 1)
            row[0] = i
            var smallest = i
            for j in stride(from: 1, through: other.count, by: 1) {
                let same = one[i - 1] == other[j - 1]
                var value = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (same ? 0 : 1))
                if i > 1, j > 1, one[i - 1] == other[j - 2], one[i - 2] == other[j - 1] { value = min(value, beforeLast[j - 2] + 1) }
                row[j] = value
                smallest = min(smallest, value)
            }
            if smallest > limit { return limit + 1 }
            (beforeLast, last) = (last, row)
        }
        return min(last[other.count], limit + 1)
    }
}

/// An app many people have, whether or not it is on this Mac.
struct InstantKnownApp: Equatable {
    let name: String
    /// Every identifier it has had. Any of them will do.
    let bundleIDs: [String]
    /// What else people call it, in any language.
    let names: [String]
    /// And in French. In English, some of these are other things: “the plans”, “the agenda”.
    let frenchNames: [String]
}

/// The apps on this Mac, ready to be found by name.
struct InstantApps {
    let apps: [InstantApp]
    /// Which apps a name stands for, by `InstantNames.squashed`. Two apps with one name can't be told apart.
    private let byName: [InstantLanguage: [String: [Int]]]
    /// The beginnings of longer names, as “google” is of “Google Docs”: whoever says one may not be done.
    private let beginnings: Set<String>
    /// Single words of the names here: “Studio” alone is a part of a name, not another one misheard.
    private let partsOfNames: Set<String>
    /// Every name worth comparing with one that was misheard, letter by letter, by the language it is said in.
    private let spelled: [InstantLanguage: [(letters: [Character], app: Int)]]

    static let none = InstantApps([])

    init(_ installed: [InstantApp]) {
        // The same app may be there twice, such as an older version beside the new one: the first one listed counts.
        var seen = Set<String>()
        let apps = installed.filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID.lowercased()).inserted }
        var own: [String: [Int]] = [:], shorter: [String: [Int]] = [:], also: [String: [Int]] = [:], alsoInFrench: [String: [Int]] = [:]
        var beginnings = Set<String>(), parts = Set<String>()
        /// The names of well-known apps: nobody knows what else the name of another app may be close to.
        var wellKnown: [InstantLanguage: Set<String>] = [.english: [], .french: []]

        @discardableResult
        func add(_ name: String, _ index: Int, to table: inout [String: [Int]], isItsOwn: Bool = false) -> String? {
            let keys = InstantNames.core(InstantText.words(of: name).map(\.key))
            let key = keys.joined().filter { $0.isLetter || $0.isNumber }
            guard key.count >= 2 || key == "x" else { return nil }
            if table[key]?.contains(index) != true { table[key, default: []].append(index) }
            guard isItsOwn else { return key }
            for length in stride(from: 1, to: keys.count, by: 1) { beginnings.insert(keys.prefix(length).joined()) }
            if keys.count > 1 { parts.formUnion(keys) }
            return key
        }
        let known = Self.knownByID
        for (index, app) in apps.enumerated() {
            for name in [app.name] + app.otherNames {
                add(name, index, to: &own, isItsOwn: true)
                for short in Self.shortened(name) { add(short, index, to: &shorter) }
            }
            if let entry = known[app.bundleID.lowercased()] {
                for name in [entry.name] + entry.names {
                    guard let key = add(name, index, to: &also) else { continue }
                    wellKnown[.english]?.insert(key)
                    wellKnown[.french]?.insert(key)
                }
                for name in entry.frenchNames { if let key = add(name, index, to: &alsoInFrench) { wellKnown[.french]?.insert(key) } }
            }
        }
        // A name an app has itself comes before one that is only part of another's, or what people call it.
        func names(_ tables: [[String: [Int]]]) -> [String: [Int]] {
            var names = own
            for table in tables {
                for (key, indexes) in table where names[key] == nil { names[key] = indexes }
            }
            return names
        }
        let byName: [InstantLanguage: [String: [Int]]] = [.english: names([also, shorter]), .french: names([also, alsoInFrench, shorter])]
        self.apps = apps
        self.byName = byName
        self.beginnings = beginnings.union(Self.siteBeginnings)
        partsOfNames = parts
        var spelled: [InstantLanguage: [(letters: [Character], app: Int)]] = [:]
        for (language, names) in byName {
            spelled[language] = names.compactMap { key, indexes in
                // Short names differ by one letter from too many words.
                guard key.count >= Self.shortestMisheard, indexes.count == 1, wellKnown[language]?.contains(key) == true else { return nil }
                return (Array(key), indexes[0])
            }
        }
        self.spelled = spelled
    }

    enum Match: Equatable {
        case one(InstantApp)
        /// More than one app goes by that name.
        case several
        case none
    }

    /// The app that goes by exactly this name, give or take how it is written. `language`: the one it was said in; French
    /// has names of its own for many apps.
    func named(_ keys: [String], in language: InstantLanguage = .french) -> Match {
        guard let indexes = byName[language]?[InstantNames.squashed(keys)] else { return .none }
        return indexes.count == 1 ? .one(apps[indexes[0]]) : .several
    }

    /// Whether more words could make another name of these, as “Docs” does of “Google”.
    func mayGoOn(_ keys: [String]) -> Bool {
        beginnings.contains(InstantNames.squashed(keys))
    }

    /// Whether this is an app many people have.
    static func isKnown(_ app: InstantApp) -> Bool { knownByID[app.bundleID.lowercased()] != nil }

    // MARK: Misheard names

    static let shortestMisheard = 6

    /// The app a slightly wrong name stands for, such as “calender” or “spotfy”, when only one well-known app is that close.
    /// Not for a word that means something itself, such as “salary”, nor for a part of a name here, as “Studio” is of Roblox
    /// Studio.
    func misheard(_ keys: [String], in language: InstantLanguage = .english) -> InstantApp? {
        let name = InstantNames.squashed(keys)
        guard name.count >= Self.shortestMisheard, !Self.ordinaryWords.contains(name), !partsOfNames.contains(name),
              !keys.contains(where: Self.neverPartOfName.contains) else { return nil }
        let letters = Array(name)
        var closest: (distance: Int, app: Int)?
        var isShared = false
        for candidate in spelled[language] ?? [] {
            let limit = min(candidate.letters.count, letters.count) >= 12 ? 2 : 1
            // People get the start of a name right; another first letter is another word.
            guard candidate.letters[0] == letters[0] else { continue }
            let distance = InstantNames.distance(letters, candidate.letters, limit: limit)
            guard distance <= limit, !Self.isPlural(letters, candidate.letters) else { continue }
            if let best = closest {
                if candidate.app == best.app {
                    closest = (min(distance, best.distance), best.app)
                } else if distance < best.distance {
                    closest = (distance, candidate.app)
                    isShared = false
                } else if distance == best.distance {
                    isShared = true
                }
            } else {
                closest = (distance, candidate.app)
            }
        }
        guard let closest, !isShared else { return nil }
        return apps[closest.app]
    }

    /// “Image captures” are several of something, rather than Image Capture misheard; and so the other way round.
    private static func isPlural(_ one: [Character], _ other: [Character]) -> Bool {
        let (shorter, longer) = one.count < other.count ? (one, other) : (other, one)
        return longer.count == shorter.count + 1 && longer.last == "s" && longer.starts(with: shorter)
    }

    /// Every word of an English and a French dictionary that `misheard` would take for one of the apps listed below, with their
    /// other names: “open salary” isn’t Safari misheard. All but “calender”, a machine hardly anyone means.
    private static let ordinaryWords: Set<String> = Set("""
        acrobate addition affinite agenca agendai agendat agende alacrity alfreda alfredo amenda another apercue apercut applet
        applets archived archivee archivera archives archivez article autocar automaton baladas balades baladons beaker beamer
        beaner bearer beater beefer beeped behaver bender blander bleeder bleeper blende blended blendes blinder blonder blunder
        bourbe bourde bourge bourre braver bridage bridee bridgea bridged bridger bridget bridgez bridie bridle browser browsers
        calabre calcul calculatoire calculs calendars caliber calibra calibree calibrer calibrez caliere canard canari canvas
        chanson chansons chaude chreme chroma chromed chromee chromer chromez chromo chroume clande claudel claudie clause clawer
        clayed clewed clocks colorimeter colourimeter compresser condole consol consola consoled consolee consoler consoles consolez
        consone consule contact contacta contactas contacte contactes contract contracts contrat contrats convole copilote course
        courses curser cursory decker deeper dicker discard discoed discorda discorde distord docked docket document documents
        domicilie dossier dossiers drawing drawings ducker eclipsa eclipsed eclipsee eclipser eclipsez eclisse elevent eliment
        ellipse epicames escher etched etches everything facetie feather fender fenetre fenetres fichier fichiers files finders
        finger fingers finner firebox folder folders fonder founder funder ghostly ghosts goeland graphe graphed graphes heroin
        horloger horloges insomniac insomnie keynoted keynoter keynotes kindled kindler kindly leagued leaguer letter letters lettre
        lettres levres libres lievres lineal litres liures livras livre livree livrees livrer livret livrets livrez localise
        localisee localisera localises localisez madison magnat magnee magnent magner magnes magneto magnez magnifie magnified
        magnifiee magnifiera magnifies magnifiez magret massage massages meeting meetings members message messaged messager
        messagers mesusages morion motion mouilla musiqua musiquee musiquer musiques musiquez musque mutique nation nations number
        parallele paralleles parametras parametree parametrees parametrer parametrez parcmetres password perplexite phobos phonos
        photo photon photons photos picture pictures plans podcast posait postait postat postie postmen preference premier premiered
        premiers previews project projects projet projets protocols quicklime raccourci raccourcie raccourcies raccourcir raccourcit
        rappees rappel rappela rappelas rappele rappeles rappes rapport rapports regalages reglames reglates remainder remainders
        reminder report reports resole resolue resolved resolver resolvez reunion reunions review reviews revolve rowlocks salary
        screen screens seatings settling settlings shatter shocks shooter shortcut shorter shotted shouter shutter sickies signai
        signala signale signas signat sittings sketches sketchy smocks something somewhere spotter stacks stickied stickier
        stickiest sticks stimulateur stimulator stocka stockas stocke stockes stocks stocky storks stream streams sublima sublimed
        sublimee sublimer sublimez telemessages telephona telephonee telephoner telephonez telephonie termina terminai terminale
        terminals terminas terminat thingy thinks thongs ticktock transissions transit transmet transmis transmissiez transmissive
        trullo unarchived wallets weathers werther whether whisked whisker whiskery whisks window windows zoomas zoomes
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Whoever says these means a thing, not an app by name.
    private static let neverPartOfName: Set<String> = [
        "this", "that", "these", "those", "it", "file", "folder", "document", "email", "message", "from", "with", "about", "new",
        "next", "previous",
        "last", "first", "second", "other", "another", "link", "tab", "window", "page", "menu", "button", "picture", "image",
        "video", "song",
        "ce", "cet", "cette", "ces", "fichier", "dossier", "courriel", "avec", "nouveau", "nouvel", "nouvelle", "prochain",
        "prochaine", "dernier",
        "derniere", "autre", "lien", "onglet", "fenetre", "bouton", "chanson",
    ]

    // MARK: Shorter names

    private static let makers: Set<String> = ["google", "microsoft", "adobe", "apple", "mozilla", "autodesk"]

    /// Without the maker, the year or the version, and what is in parentheses: “Word” for “Microsoft Word”, “Photoshop” for
    /// “Adobe Photoshop 2026”.
    static func shortened(_ name: String) -> [String] {
        var base = name
        if let open = base.firstIndex(of: "("), open > base.startIndex { base = String(base[..<open]).trimmingCharacters(in: .whitespaces) }
        var words = base.split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last, last.allSatisfy({ $0.isNumber || $0 == "." }) { words.removeLast() }
        var names = [words.joined(separator: " ")]
        if words.count > 1, let first = words.first, makers.contains(first.lowercased()) {
            names.append(words.dropFirst().joined(separator: " "))
        }
        return names.filter { !$0.isEmpty && $0 != name }
    }

    // MARK: Apps many people have

    private static let knownByID: [String: InstantKnownApp] = {
        var table: [String: InstantKnownApp] = [:]
        for app in known { for id in app.bundleIDs { table[id.lowercased()] = app } }
        return table
    }()

    /// “YouTube” may go on as “YouTube Music”.
    private static let siteBeginnings: Set<String> = {
        var beginnings = Set<String>()
        for site in InstantSites.all {
            let keys = InstantNames.core(InstantText.words(of: site.name).map(\.key))
            for length in stride(from: 1, to: keys.count, by: 1) { beginnings.insert(keys.prefix(length).joined()) }
        }
        return beginnings
    }()

    private static func app(_ name: String, _ ids: String, _ names: String = "", french: String = "") -> InstantKnownApp {
        func list(_ names: String) -> [String] { names.split(separator: "|").map(String.init) }
        return InstantKnownApp(name: name, bundleIDs: ids.split(separator: " ").map(String.init), names: list(names), frenchNames: list(french))
    }

    /// Apps by the names people use for them, besides the ones they have themselves.
    static let known: [InstantKnownApp] = [
        // Apple's own.
        app("Safari", "com.apple.Safari", "apple safari|safary"),
        app("Finder", "com.apple.finder", "finder window|file explorer", french: "fenetre finder|explorateur de fichiers"),
        app("System Settings", "com.apple.systempreferences", "settings|system preferences|preferences|mac settings|mac s settings|system setting", french: "reglages|reglages systeme|preferences systeme|parametres|parametres systeme"),
        app("Mail", "com.apple.mail", "apple mail|mail app"),
        app("Messages", "com.apple.MobileSMS", "imessage|i message|imessages|sms|text messages|apple messages"),
        app("FaceTime", "com.apple.FaceTime", "face time"),
        app("Calendar", "com.apple.iCal", "ical|i cal|apple calendar", french: "calendrier|agenda"),
        app("Contacts", "com.apple.AddressBook", "address book", french: "carnet d’adresses"),
        app("Reminders", "com.apple.reminders", "apple reminders", french: "rappels"),
        app("Notes", "com.apple.Notes", "apple notes"),
        app("Photos", "com.apple.Photos", "apple photos"),
        app("Music", "com.apple.Music", "apple music|itunes|i tunes", french: "musique"),
        app("Podcasts", "com.apple.podcasts", "apple podcasts", french: "balados"),
        app("TV", "com.apple.TV", "apple tv|tv app"),
        app("Books", "com.apple.iBooksX", "apple books|ibooks|i books", french: "livres"),
        app("News", "com.apple.news", "apple news"),
        app("Stocks", "com.apple.stocks", "apple stocks", french: "bourse"),
        app("Weather", "com.apple.weather", "apple weather", french: "meteo"),
        app("Clock", "com.apple.clock", french: "horloge"),
        app("Calculator", "com.apple.calculator", "calc", french: "calculatrice|calculette"),
        app("Maps", "com.apple.Maps", "apple maps", french: "plans|apple plans"),
        app("Find My", "com.apple.findmy", "findmy|find my mac|find my iphone", french: "localiser"),
        app("Home", "com.apple.Home", "home app|apple home|homekit", french: "maison|domicile"),
        app("Freeform", "com.apple.freeform", "free form"),
        app("Voice Memos", "com.apple.VoiceMemos", "voice memo|voice recorder", french: "dictaphone|memos vocaux"),
        app("App Store", "com.apple.AppStore", "mac app store|apple app store"),
        app("Preview", "com.apple.Preview", french: "apercu"),
        app("TextEdit", "com.apple.TextEdit", "text edit|text editor", french: "editeur de texte"),
        app("QuickTime Player", "com.apple.QuickTimePlayerX", "quicktime|quick time|quick time player"),
        app("Photo Booth", "com.apple.PhotoBooth", "photobooth"),
        app("Dictionary", "com.apple.Dictionary", french: "dictionnaire"),
        app("Stickies", "com.apple.Stickies", "sticky notes|post it", french: "aide memoire"),
        app("Chess", "com.apple.Chess", french: "echecs"),
        app("Shortcuts", "com.apple.shortcuts", "apple shortcuts", french: "raccourcis"),
        app("Automator", "com.apple.Automator"),
        app("Font Book", "com.apple.FontBook", "fontbook", french: "livre des polices|catalogue de polices"),
        app("Image Capture", "com.apple.Image_Capture", french: "transfert d’images"),
        app("Image Playground", "com.apple.GenerativePlaygroundApp", "playground"),
        app("Time Machine", "com.apple.backup.launcher"),
        app("Siri", "com.apple.siri.launcher"),
        app("Tips", "com.apple.tips com.apple.helpviewer", french: "astuces"),
        app("Passwords", "com.apple.Passwords", "apple passwords", french: "mots de passe"),
        app("Phone", "com.apple.mobilephone", french: "telephone"),
        app("Journal", "com.apple.journal", "apple journal"),
        app("Games", "com.apple.games", "apple games", french: "jeux"),
        app("iPhone Mirroring", "com.apple.ScreenContinuity", "phone mirroring|mirror my iphone", french: "recopie de l’iphone"),
        app("Mission Control", "com.apple.exposelauncher"),
        app("Activity Monitor", "com.apple.ActivityMonitor", "task manager", french: "moniteur d’activite|gestionnaire des taches"),
        app("Terminal", "com.apple.Terminal", "terminal app|apple terminal"),
        app("Console", "com.apple.Console"),
        app("Disk Utility", "com.apple.DiskUtility", french: "utilitaire de disque"),
        app("Keychain Access", "com.apple.keychainaccess", "keychain", french: "trousseaux d’acces|trousseau d’acces"),
        app("System Information", "com.apple.SystemProfiler", "system profiler|system info", french: "informations systeme"),
        app("About This Mac", "com.apple.AboutThisMacLauncher", french: "a propos de ce mac"),
        app("Audio MIDI Setup", "com.apple.audio.AudioMIDISetup", "audio midi", french: "configuration audio et midi"),
        app("Digital Color Meter", "com.apple.DigitalColorMeter", "color meter|colour meter|digital colour meter", french: "colorimetre numerique"),
        app("Grapher", "com.apple.grapher"),
        app("Magnifier", "com.apple.Magnifier", french: "loupe"),
        app("Print Center", "com.apple.printcenter", french: "centre d’impression"),
        app("Script Editor", "com.apple.ScriptEditor2", "apple script editor|applescript editor", french: "editeur de script"),
        app("Screenshot", "com.apple.screenshot.launcher", "screenshot app", french: "capture d’ecran"),
        app("Screen Sharing", "com.apple.ScreenSharing", french: "partage d’ecran"),
        app("Migration Assistant", "com.apple.MigrateAssistant", french: "assistant migration"),
        app("Bluetooth File Exchange", "com.apple.BluetoothFileExchange", french: "echange de fichiers bluetooth"),
        app("ColorSync Utility", "com.apple.ColorSyncUtility", "color sync", french: "utilitaire colorsync"),
        app("VoiceOver Utility", "com.apple.VoiceOverUtility", "voice over utility", french: "utilitaire voiceover"),
        app("AirPort Utility", "com.apple.airport.airportutility", "air port utility", french: "utilitaire airport"),
        app("Archive Utility", "com.apple.archiveutility", french: "utilitaire d’archive"),
        app("Pages", "com.apple.iWork.Pages com.apple.Pages", "apple pages"),
        app("Numbers", "com.apple.iWork.Numbers com.apple.Numbers", "apple numbers"),
        app("Keynote", "com.apple.iWork.Keynote com.apple.Keynote", "key note|apple keynote"),
        app("GarageBand", "com.apple.garageband10 com.apple.garageband", "garage band"),
        app("iMovie", "com.apple.iMovieApp", "i movie|imovies"),
        app("Final Cut Pro", "com.apple.FinalCut com.apple.FinalCutApp", "final cut|fcp"),
        app("Logic Pro", "com.apple.logic10 com.apple.mobilelogic", "logic|logic pro x"),
        app("Motion", "com.apple.motionapp"),
        app("Compressor", "com.apple.Compressor"),
        app("MainStage", "com.apple.mainstage3", "main stage"),
        app("Pixelmator Pro", "com.pixelmatorteam.pixelmator.x", "pixelmator"),
        app("Xcode", "com.apple.dt.Xcode", "x code"),
        app("Simulator", "com.apple.iphonesimulator", "ios simulator|iphone simulator", french: "simulateur"),
        app("Swift Playground", "com.apple.PlaygroundsMac com.apple.Playgrounds", "swift playgrounds"),
        app("TestFlight", "com.apple.TestFlight", "test flight"),
        // Browsers.
        app("Google Chrome", "com.google.Chrome", "chrome|google chrome browser|crome"),
        app("Chrome Canary", "com.google.Chrome.canary", "canary"),
        app("Chromium", "org.chromium.Chromium"),
        app("Firefox", "org.mozilla.firefox", "fire fox|mozilla firefox|mozilla"),
        app("Firefox Developer Edition", "org.mozilla.firefoxdeveloperedition", "firefox developer|firefox dev"),
        app("Microsoft Edge", "com.microsoft.edgemac", "edge|edge browser"),
        app("Arc", "company.thebrowser.Browser", "arc browser"),
        app("Dia", "company.thebrowser.dia", "dia browser"),
        app("Brave Browser", "com.brave.Browser", "brave"),
        app("Opera", "com.operasoftware.Opera", "opera browser"),
        app("Opera GX", "com.operasoftware.OperaGX", "opera g x"),
        app("Vivaldi", "com.vivaldi.Vivaldi"),
        app("Tor Browser", "org.torproject.torbrowser", "tor"),
        app("DuckDuckGo", "com.duckduckgo.macos.browser", "duck duck go|duckduckgo browser"),
        app("Orion", "com.kagi.kagimacOS", "orion browser"),
        app("Zen", "app.zen-browser.zen", "zen browser"),
        app("Comet", "ai.perplexity.comet", "comet browser"),
        app("ChatGPT Atlas", "com.openai.atlas", "atlas|atlas browser"),
        // Writing code.
        app("Visual Studio Code", "com.microsoft.VSCode", "vs code|vscode|v s code|vs studio code|visual code|code editor"),
        app("Visual Studio Code Insiders", "com.microsoft.VSCodeInsiders", "vs code insiders|code insiders"),
        app("Cursor", "com.todesktop.230313mzl4w4u92", "cursor ai|cursor editor"),
        app("Windsurf", "com.exafunction.windsurf", "wind surf"),
        app("Zed", "dev.zed.Zed", "zed editor"),
        app("Sublime Text", "com.sublimetext.4 com.sublimetext.3", "sublime"),
        app("Nova", "com.panic.Nova", "panic nova"),
        app("BBEdit", "com.barebones.bbedit", "bb edit"),
        app("TextMate", "com.macromates.TextMate com.macromates.TextMate.preview", "text mate"),
        app("IntelliJ IDEA", "com.jetbrains.intellij com.jetbrains.intellij.ce", "intellij|intelli j|intellij idea ce|idea"),
        app("PyCharm", "com.jetbrains.pycharm com.jetbrains.pycharm.ce", "py charm|pie charm|pycharm ce"),
        app("WebStorm", "com.jetbrains.WebStorm", "web storm"),
        app("PhpStorm", "com.jetbrains.PhpStorm", "php storm"),
        app("CLion", "com.jetbrains.CLion", "c lion"),
        app("GoLand", "com.jetbrains.goland", "go land"),
        app("Rider", "com.jetbrains.rider", "jetbrains rider"),
        app("DataGrip", "com.jetbrains.datagrip", "data grip"),
        app("RubyMine", "com.jetbrains.rubymine", "ruby mine"),
        app("Android Studio", "com.google.android.studio"),
        app("Eclipse", "org.eclipse.platform.ide"),
        app("iTerm", "com.googlecode.iterm2", "iterm2|i term|iterm 2|i term 2"),
        app("Warp", "dev.warp.Warp-Stable", "warp terminal"),
        app("Ghostty", "com.mitchellh.ghostty", "ghosty|ghost tty"),
        app("Hyper", "co.zeit.hyper", "hyper terminal"),
        app("kitty", "net.kovidgoyal.kitty", "kitty terminal"),
        app("Alacritty", "org.alacritty"),
        app("WezTerm", "com.github.wez.wezterm", "wez term"),
        app("Docker", "com.docker.docker", "docker desktop"),
        app("OrbStack", "dev.kdrag0n.MacVirt", "orb stack"),
        app("Postman", "com.postmanlabs.mac", "post man"),
        app("Insomnia", "com.insomnia.app"),
        app("GitHub Desktop", "com.github.GitHubClient", "git hub desktop|github app"),
        app("Sourcetree", "com.torusknot.SourceTreeNotMAS com.torusknot.SourceTree", "source tree"),
        app("Fork", "com.DanPristupov.Fork"),
        app("Tower", "com.fournova.Tower3", "git tower"),
        app("GitKraken", "com.axosoft.gitkraken", "git kraken"),
        app("TablePlus", "com.tinyapp.TablePlus", "table plus"),
        app("Sequel Ace", "com.sequel-ace.sequel-ace"),
        app("DBeaver", "org.jkiss.dbeaver.core.product", "d beaver|db beaver"),
        app("FileZilla", "org.filezilla-project.filezilla", "file zilla"),
        app("Cyberduck", "ch.sudo.cyberduck", "cyber duck"),
        app("Transmit", "com.panic.Transmit"),
        app("Wireshark", "org.wireshark.Wireshark", "wire shark"),
        app("Arduino IDE", "cc.arduino.IDE2 cc.arduino.Arduino", "arduino"),
        app("KiCad", "org.kicad.kicad", "ki cad"),
        app("MATLAB", "com.mathworks.matlab", "mat lab"),
        app("RStudio", "com.rstudio.desktop org.rstudio.RStudio", "r studio"),
        // Other computers, and Windows.
        app("Parallels Desktop", "com.parallels.desktop.console", "parallels"),
        app("VMware Fusion", "com.vmware.fusion", "vmware|vm ware"),
        app("UTM", "com.utmapp.UTM", "u t m"),
        app("VirtualBox", "org.virtualbox.app.VirtualBox", "virtual box"),
        app("CrossOver", "com.codeweavers.CrossOver", "cross over"),
        app("Whisky", "com.isaacmarovitz.Whisky", "whiskey"),
        app("Windows App", "com.microsoft.rdc.macos", "microsoft remote desktop|remote desktop"),
        app("TeamViewer", "com.teamviewer.TeamViewer", "team viewer"),
        app("AnyDesk", "com.philandro.anydesk", "any desk"),
        app("Tailscale", "io.tailscale.ipn.macos io.tailscale.ipn.macsys", "tail scale"),
        // Office work.
        app("Microsoft Word", "com.microsoft.Word", "word|ms word"),
        app("Microsoft Excel", "com.microsoft.Excel", "excel|ms excel"),
        app("Microsoft PowerPoint", "com.microsoft.Powerpoint", "powerpoint|power point|ms powerpoint"),
        app("Microsoft Outlook", "com.microsoft.Outlook", "outlook|out look"),
        app("Microsoft OneNote", "com.microsoft.onenote.mac", "onenote|one note"),
        app("Microsoft Teams", "com.microsoft.teams2 com.microsoft.teams", "teams|ms teams|microsoft team"),
        app("OneDrive", "com.microsoft.OneDrive com.microsoft.OneDrive-mac", "one drive|microsoft onedrive"),
        app("Microsoft To Do", "com.microsoft.to-do-mac", "to do|todo|ms to do"),
        app("Microsoft Copilot", "com.microsoft.copilot-mac com.microsoft.copilot", "copilot"),
        app("LibreOffice", "org.libreoffice.script", "libre office"),
        app("OpenOffice", "org.openoffice.script", "open office"),
        app("Adobe Acrobat", "com.adobe.Acrobat.Pro", "acrobat|acrobat pro|adobe acrobat pro"),
        app("Adobe Acrobat Reader", "com.adobe.Reader", "adobe reader|acrobat reader"),
        app("PDF Expert", "com.readdle.PDFExpert-Mac"),
        // People.
        app("Slack", "com.tinyspeck.slackmacgap"),
        app("Discord", "com.hnc.Discord", "disc cord|disk cord|dis cord"),
        app("Zoom", "us.zoom.xos", "zoom us|zoom meetings|zoom workplace"),
        app("Skype", "com.skype.skype"),
        app("WhatsApp", "net.whatsapp.WhatsApp WhatsApp", "whats app|what s app|whatsapp messenger"),
        app("Telegram", "ru.keepcoder.Telegram org.telegram.desktop", "telegram desktop"),
        app("Signal", "org.whispersystems.signal-desktop"),
        app("Messenger", "com.facebook.archon com.facebook.archon.developerID", "facebook messenger"),
        app("Viber", "com.viber.osx"),
        app("WeChat", "com.tencent.xinWeChat", "we chat"),
        app("LINE", "jp.naver.line.mac", "line messenger"),
        app("Webex", "Cisco-Systems.Spark", "web ex|cisco webex"),
        app("Element", "im.riot.app"),
        app("Loom", "com.loom.desktop"),
        app("Beeper", "com.automattic.beeper.desktop"),
        app("Spark", "com.readdle.smartemail-Mac com.readdle.SparkDesktop", "spark mail"),
        app("Thunderbird", "org.mozilla.thunderbird", "thunder bird"),
        // Notes and plans.
        app("Notion", "notion.id"),
        app("Notion Calendar", "com.cron.electron", "cron"),
        app("Obsidian", "md.obsidian"),
        app("Evernote", "com.evernote.Evernote", "ever note"),
        app("Bear", "net.shinyfrog.bear"),
        app("Craft", "com.lukilabs.lukiapp", "craft docs"),
        app("Goodnotes", "com.goodnotesapp.x", "good notes"),
        app("Todoist", "com.todoist.mac.Todoist", "to doist|todo ist"),
        app("Things", "com.culturedcode.ThingsMac", "things 3"),
        app("TickTick", "com.TickTick.task.mac", "tick tick"),
        app("Trello", "com.atlassian.trello"),
        app("Asana", "com.electron.asana"),
        app("Linear", "com.linear"),
        app("ClickUp", "com.clickup.desktop-app", "click up"),
        app("Miro", "com.electron.realtimeboard"),
        app("Fantastical", "com.flexibits.fantastical2.mac"),
        app("Airtable", "com.FormaGrid.Airtable", "air table"),
        app("Logseq", "com.electron.logseq", "log seq"),
        app("Anki", "net.ankiweb.launcher net.ankiweb.dtop"),
        app("Zotero", "org.zotero.zotero"),
        app("Grammarly", "com.grammarly.ProjectLlama", "grammarly desktop"),
        app("Scrivener", "com.literatureandlatte.scrivener3"),
        // Drawing, photos, film and models.
        app("Figma", "com.figma.Desktop", "fig ma"),
        app("Sketch", "com.bohemiancoding.sketch3"),
        app("Canva", "com.canva.CanvaDesktop"),
        app("Adobe Photoshop", "com.adobe.Photoshop", "photoshop|photo shop"),
        app("Adobe Illustrator", "com.adobe.illustrator", "illustrator"),
        app("Adobe InDesign", "com.adobe.InDesign", "indesign|in design"),
        app("Adobe Premiere Pro", "com.adobe.PremierePro", "premiere|premiere pro|adobe premiere"),
        app("Adobe After Effects", "com.adobe.AfterEffects com.adobe.AfterEffects.application", "after effects"),
        app("Adobe Lightroom", "com.adobe.lightroomCC", "lightroom|light room"),
        app("Adobe Lightroom Classic", "com.adobe.LightroomClassicCC7", "lightroom classic"),
        app("Adobe Audition", "com.adobe.Audition", "audition"),
        app("Adobe Media Encoder", "com.adobe.ame.application", "media encoder"),
        app("Adobe Bridge", "com.adobe.bridge", "bridge"),
        app("Creative Cloud", "com.adobe.acc.AdobeCreativeCloud", "adobe creative cloud"),
        app("Affinity", "com.canva.affinity", "affinity studio"),
        app("Affinity Designer", "com.seriflabs.affinitydesigner2 com.seriflabs.affinitydesigner", "affinity designer 2"),
        app("Affinity Photo", "com.seriflabs.affinityphoto2 com.seriflabs.affinityphoto", "affinity photo 2"),
        app("Affinity Publisher", "com.seriflabs.affinitypublisher2 com.seriflabs.affinitypublisher", "affinity publisher 2"),
        app("Inkscape", "org.inkscape.Inkscape", "ink scape"),
        app("GIMP", "org.gimp.gimp-2.10 org.gimp.gimp", "gimp 3"),
        app("Krita", "org.kde.krita"),
        app("Blender", "org.blenderfoundation.blender"),
        app("Cinema 4D", "com.maxon.cinema4d", "c4d|cinema4d"),
        app("Maya", "com.autodesk.Maya", "autodesk maya"),
        app("Autodesk Fusion", "com.autodesk.fusion360 com.autodesk.mas.fusion360", "fusion|fusion 360|autodesk fusion 360"),
        app("AutoCAD", "com.autodesk.AutoCAD", "auto cad"),
        app("SketchUp", "com.sketchup.SketchUp", "sketch up"),
        app("Rhino", "com.mcneel.rhinoceros", "rhinoceros"),
        app("FreeCAD", "org.freecad.FreeCAD", "free cad"),
        app("OpenSCAD", "org.openscad.OpenSCAD", "open scad"),
        app("ZBrush", "com.pixologic.zbrush com.maxon.zbrush", "z brush"),
        app("Bambu Studio", "com.bambulab.bambu-studio", "bambustudio|bamboo studio|bambu"),
        app("OrcaSlicer", "com.softfever3d.orca-slicer com.orcaslicer.OrcaSlicer", "orca slicer|orca"),
        app("PrusaSlicer", "com.prusa3d.slic3r", "prusa slicer|prusa"),
        app("UltiMaker Cura", "nl.ultimaker.cura", "cura|ultimaker cura"),
        app("DaVinci Resolve", "com.blackmagic-design.DaVinciResolve com.blackmagic-design.DaVinciResolveLite", "davinci|da vinci resolve|resolve|da vinci"),
        app("CapCut", "com.lemon.lvoverseas", "cap cut"),
        app("HandBrake", "fr.handbrake.HandBrake", "hand brake"),
        app("ScreenFlow", "net.telestream.screenflow10", "screen flow"),
        app("Descript", "com.descript.beachcube"),
        // Sound.
        app("Spotify", "com.spotify.client", "spotify app|spot if i|spotty fi"),
        app("VLC", "org.videolan.vlc", "v l c|vlc media player|vlc player"),
        app("IINA", "com.colliderli.iina", "i i n a"),
        app("Plex", "tv.plex.desktop", "plex media player"),
        app("Tidal", "com.tidal.desktop"),
        app("Deezer", "com.deezer.deezer-desktop"),
        app("Amazon Music", "com.amazon.music"),
        app("Audacity", "org.audacityteam.audacity", "auda city"),
        app("Ableton Live", "com.ableton.live", "ableton"),
        app("FL Studio", "com.image-line.flstudio", "f l studio|fruity loops"),
        app("Pro Tools", "com.avid.ProTools", "protools"),
        app("OBS Studio", "com.obsproject.obs-studio", "obs|o b s|open broadcaster"),
        app("Streamlabs", "com.streamlabs.slobs", "stream labs|streamlabs obs"),
        app("Kindle", "com.amazon.Lassen com.amazon.Kindle", "amazon kindle"),
        app("Calibre", "net.kovidgoyal.calibre"),
        // Games.
        app("Steam", "com.valvesoftware.steam"),
        app("Epic Games Launcher", "com.epicgames.EpicGamesLauncher", "epic games|epic launcher|epic"),
        app("Battle.net", "net.battle.app net.battle.bootstrapper", "battle net|battlenet|blizzard"),
        app("GOG Galaxy", "com.gog.galaxy", "gog"),
        app("Roblox", "com.roblox.RobloxPlayer", "roblox player|roblocks|row blocks|rob locks|robe locks"),
        app("Roblox Studio", "com.Roblox.RobloxStudio", "robloxstudio|roblocks studio|row blocks studio|rob locks studio"),
        app("Minecraft", "com.mojang.minecraftlauncher", "minecraft launcher|mine craft"),
        app("Prism Launcher", "org.prismlauncher.PrismLauncher", "prism"),
        app("CurseForge", "com.overwolf.curseforge", "curse forge"),
        app("Modrinth App", "ModrinthApp com.modrinth.theseus", "modrinth"),
        app("Lunar Client", "com.moonsworth.client", "lunar"),
        app("Unity Hub", "com.unity3d.unityhub", "unity"),
        app("Godot", "org.godotengine.godot", "godot engine|go dot"),
        app("GameMaker", "com.yoyogames.gms2", "game maker|gamemaker studio"),
        app("League of Legends", "com.riotgames.LeagueofLegends.LeagueClientUx com.riotgames.leagueoflegends", "league"),
        app("GeForce NOW", "com.nvidia.gfnpc.mall", "ge force now|geforce"),
        app("Heroic", "com.electron.heroic", "heroic games launcher"),
        app("PS Remote Play", "com.playstation.RemotePlay", "playstation remote play|remote play"),
        app("OpenEmu", "org.openemu.OpenEmu", "open emu"),
        app("Wootility", "com.wooting.wootility", "woo tility"),
        // Keeping files and secrets.
        app("Dropbox", "com.getdropbox.dropbox", "drop box"),
        app("Google Drive", "com.google.drivefs", "g drive"),
        app("Box", "com.box.desktop", "box drive"),
        app("1Password", "com.1password.1password com.agilebits.onepassword7", "one password|onepassword"),
        app("Bitwarden", "com.bitwarden.desktop", "bit warden"),
        app("LastPass", "com.lastpass.lastpassmacdesktop com.lastpass.LastPass", "last pass"),
        app("KeePassXC", "org.keepassxc.keepassxc", "keepass|keep pass"),
        // Assistants.
        app("Claude", "com.anthropic.claudefordesktop", "claude desktop|claude app|clawed|claud"),
        app("ChatGPT", "com.openai.chat", "chat gpt|chat g p t"),
        app("Perplexity", "ai.perplexity.mac", "perplexity ai"),
        app("LM Studio", "ai.elementlabs.lmstudio", "l m studio"),
        app("Ollama", "com.electron.ollama", "o llama"),
        app("Jan", "jan.ai.app", "jan ai"),
        // Little helpers.
        app("Raycast", "com.raycast.macos", "ray cast"),
        app("Alfred", "com.runningwithcrayons.Alfred"),
        app("Rectangle", "com.knollsoft.Rectangle"),
        app("Magnet", "com.crowdcafe.windowmagnet"),
        app("BetterTouchTool", "com.hegenberg.BetterTouchTool", "better touch tool"),
        app("CleanMyMac", "com.macpaw.CleanMyMac5 com.macpaw.CleanMyMac4 com.macpaw.CleanMyMac-mas", "clean my mac"),
        app("AppCleaner", "net.freemacsoft.AppCleaner", "app cleaner"),
        app("The Unarchiver", "com.macpaw.site.theunarchiver com.macpaw.theunarchiver", "un archiver"),
        app("Keka", "com.aone.keka"),
        app("Stats", "eu.exelban.Stats"),
        app("iStat Menus", "com.bjango.istatmenus", "i stat menus|istat"),
        app("Bartender", "com.surteesstudios.Bartender"),
        app("Karabiner-Elements", "org.pqrs.Karabiner-Elements.Settings", "karabiner"),
        app("CleanShot X", "pl.maketheweb.cleanshotx", "cleanshot|clean shot"),
        app("Shottr", "cc.ffitch.shottr", "shotter"),
        app("NordVPN", "com.nordvpn.macos", "nord vpn|nord"),
        app("ExpressVPN", "com.expressvpn.ExpressVPN", "express vpn"),
        app("Proton VPN", "ch.protonvpn.mac", "protonvpn"),
        app("Transmission", "org.m0k.transmission"),
        app("qBittorrent", "org.qbittorrent.qBittorrent", "q bittorrent|qbit torrent"),
        app("Logi Options+", "com.logi.optionsplus", "logi options|logitech options"),
        app("Logitech G HUB", "com.logi.ghub", "g hub|ghub"),
        app("Stream Deck", "com.elgato.StreamDeck", "elgato stream deck"),
        app("balenaEtcher", "io.balena.etcher", "etcher|balena etcher"),
        app("Wingsuit", "local.wingsuit.app", "wing suit"),
    ]
}
