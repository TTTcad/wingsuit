import Foundation

/// The ways to say what takes no name: “turn the volume up”, “chanson suivante”, “close this window”.
///
/// Each is written as a pattern of words, without the ones that say nothing (`InstantNames.fillers`): `a/b` is either word,
/// `[a/b]` one of them or none, `_` stands between words that belong together, and `#` is a number, in digits or in words.
/// Verbs in French are written as “ouvre”; other forms are turned into that before they get here.
enum InstantPhrases {
    /// What a phrase comes to. `language` is nil for one that is said in both languages, such as “pause”.
    struct Found: Equatable {
        var command: InstantCommand
        var language: InstantLanguage?
    }

    /// The command that `words` are as a whole. `numbers`: what each `#` stands for.
    static func command(for words: [String], numbers: [Decimal]) -> Found? {
        guard let first = words.first, words.count <= longest, let candidates = compiled.byFirstWord[first] else { return nil }
        var found: Found?
        for index in candidates {
            let pattern = compiled.patterns[index]
            if let known = found, known.language == pattern.language { continue }
            guard pattern.matches(words[...]), let command = pattern.meaning(numbers) else { continue }
            if found == nil {
                found = Found(command: command, language: pattern.language)
            } else {
                // Said the same way in both languages.
                return Found(command: command, language: nil)
            }
        }
        return found
    }

    /// Whether a command may start with this word: “open” may, “dogs” doesn't.
    static func mayStart(with word: String) -> Bool { compiled.byFirstWord[word] != nil }

    static let longest = 14

    // MARK: Patterns

    private struct Compiled {
        struct Element {
            /// The words any one of which stands here, a few of them for those that belong together.
            let choices: [[String]]
            let isOptional: Bool
        }

        struct Pattern {
            let language: InstantLanguage
            let elements: [Element]
            let meaning: ([Decimal]) -> InstantCommand?

            func matches(_ words: ArraySlice<String>, from index: Int = 0) -> Bool {
                guard index < elements.count else { return words.isEmpty }
                let element = elements[index]
                for choice in element.choices where words.starts(with: choice) {
                    if matches(words.dropFirst(choice.count), from: index + 1) { return true }
                }
                return element.isOptional && matches(words, from: index + 1)
            }
        }

        var patterns: [Pattern] = []
        /// Which patterns may start with a word.
        var byFirstWord: [String: [Int]] = [:]

        init(_ written: [InstantPhrases.Pattern]) {
            for (language, text, meaning) in written {
                let elements = InstantPhrases.elements(of: text)
                var starts = Set<String>()
                for element in elements {
                    for choice in element.choices { starts.insert(choice[0]) }
                    if !element.isOptional { break }
                }
                for word in starts { byFirstWord[word, default: []].append(patterns.count) }
                patterns.append(Pattern(language: language, elements: elements, meaning: meaning))
            }
        }
    }

    private static let compiled = Compiled(patterns)

    private static func elements(of pattern: String) -> [Compiled.Element] {
        pattern.split(separator: " ").map { element in
            let isOptional = element.hasPrefix("[")
            let inside = isOptional ? element.dropFirst().dropLast() : element
            return Compiled.Element(choices: inside.split(separator: "/").map { $0.split(separator: "_").map(String.init) }, isOptional: isOptional)
        }
    }

    /// For the unit tests: phrases that say two different things, and words in them that never get here.
    static var mistakes: [String] {
        var known: [String: ([Decimal]) -> InstantCommand?] = [:]
        var mistakes: [String] = []
        let sample: [Decimal] = [20, 30]
        for (_, pattern, meaning) in patterns {
            for phrase in phrases(of: pattern) {
                if phrase.split(separator: " ").contains(where: { InstantNames.fillers.contains(String($0)) }) { mistakes.append("“\(phrase)” has a word that is left out") }
                if let other = known[phrase] {
                    if other(sample) != meaning(sample) { mistakes.append("“\(phrase)” says two things: \(String(describing: other(sample))), \(String(describing: meaning(sample)))") }
                } else {
                    known[phrase] = meaning
                }
            }
        }
        return mistakes
    }

    /// How many ways to say something there are; for the unit tests.
    static var count: Int { Set(patterns.flatMap { phrases(of: $0.1) }).count }

    /// Every phrase a pattern stands for.
    static func phrases(of pattern: String) -> [String] {
        var phrases: [[String]] = [[]]
        for element in pattern.split(separator: " ") {
            let isOptional = element.hasPrefix("[")
            let inside = isOptional ? element.dropFirst().dropLast() : element
            let choices = inside.split(separator: "/").map { $0.split(separator: "_").map(String.init) }
            phrases = phrases.flatMap { start in (isOptional ? [start] : []) + choices.map { start + $0 } }
        }
        return phrases.map { $0.joined(separator: " ") }.filter { !$0.isEmpty }
    }

    fileprivate typealias Pattern = (InstantLanguage, String, ([Decimal]) -> InstantCommand?)

    private static func english(_ command: InstantCommand, _ patterns: String...) -> [Pattern] {
        patterns.map { (.english, $0, { _ in command }) }
    }

    private static func french(_ command: InstantCommand, _ patterns: String...) -> [Pattern] {
        patterns.map { (.french, $0, { _ in command }) }
    }

    private static func english(_ patterns: String..., with number: @escaping (Int) -> InstantCommand?) -> [Pattern] {
        patterns.map { (.english, $0, { $0.first.flatMap(wholeNumber).flatMap(number) }) }
    }

    private static func french(_ patterns: String..., with number: @escaping (Int) -> InstantCommand?) -> [Pattern] {
        patterns.map { (.french, $0, { $0.first.flatMap(wholeNumber).flatMap(number) }) }
    }

    static func wholeNumber(_ value: Decimal) -> Int? {
        let number = NSDecimalNumber(decimal: value).intValue
        return Decimal(number) == value ? number : nil
    }

    private static func percent(_ number: Int) -> Int? { (0...100).contains(number) ? number : nil }

    private static let patterns: [Pattern] = [
        sound, soundInFrench, media, mediaInFrench, brightness, brightnessInFrench, display, windows, windowsInFrench, pages, pagesInFrench,
        editing, system, ownThings, questions,
    ].flatMap { $0 }

    // MARK: Sound

    private static let sound: [Pattern] = {
        let sound = "sound/volume/audio/speaker/speakers/speaker_volume/system_volume/mac_volume/computer_volume/sound_level/volume_level"
        return [
            english(.sound(.up(.normal)), "turn/crank/bump/pump [back] up \(sound)/music/it",
                    "turn/crank/bump/pump \(sound)/music/it/this/that [back] up",
                    "raise/increase/boost/up/lift \(sound)", "bring/put up \(sound)", "bring/put \(sound) up",
                    "make \(sound)/music/it/this/that louder",
                    "louder", "\(sound)/music louder/up", "\(sound) higher", "higher/more volume", "make volume higher"),
            english(.sound(.down(.normal)), "turn/bring [back] down \(sound)/music/it",
                    "turn/bring \(sound)/music/it/this/that [back] down",
                    "lower/decrease/reduce/drop \(sound)/music", "make \(sound)/music/it/this/that quieter/softer/lower", "quieter/softer",
                    "\(sound)/music quieter/softer/lower/down", "less volume", "[it/that/this/music/sound/volume] [s/is] too loud"),
            english(.sound(.mute), "mute [\(sound)/mac/computer/macbook/laptop/it/everything/system]",
                    "silence [mac/computer/sound/it/everything]",
                    "\(sound) off/mute/muted", "turn/switch/shut off \(sound)", "turn/switch/shut \(sound) off",
                    "kill/cut \(sound)", "mute on",
                    "turn on mute", "silent mode", "go silent"),
            english(.sound(.unmute), "unmute [\(sound)/mac/computer/macbook/laptop/it/everything/system]", "\(sound) [back] on",
                    "turn/switch [back] on \(sound)", "turn/switch/put \(sound) [back] on", "bring back sound/audio/volume",
                    "bring sound/audio back",
                    "mute off", "turn off mute"),
            english(.sound(.to(100)), "max/maximum/full volume", "volume/sound max/maximum/full",
                    "[set/turn/put/crank/bring] \(sound) [up] to/at max/maximum/full/highest",
                    "[turn/crank/put] \(sound)/it/music all_way up", "turn/crank \(sound)/it/music up all_way",
                    "turn/crank up \(sound)/music all_way",
                    "[make] [it] as loud as possible", "full blast", "volume to/at full_blast"),
            english(.sound(.to(0)), "[turn/put/bring] \(sound)/it/music all_way down", "turn \(sound)/it/music down all_way",
                    "turn down \(sound)/music all_way"),
            english(.sound(.to(50)), "half volume", "[set/turn/put/bring] \(sound) [up/down] [to/at] half/halfway",
                    "set/turn volume halfway up"),
            english("[set/put/turn/change/make/bring/adjust/move/get] \(sound) [up/down] to/at/on #", "[set/put/make] \(sound) #",
                    "turn/bring/crank up/down \(sound)/music/it to #", "turn/bring music/it up/down to #",
                    "raise/increase/lower/decrease/reduce/drop \(sound) to #",
                    "# volume") { percent($0).map { .sound(.to($0)) } },
            english("[turn/bring/crank/put] \(sound)/music up [by] #", "turn/crank up \(sound)/music/it [by] #",
                    "turn it up [by] #", "raise/increase/boost \(sound) by #",
                    "louder by #") { percent($0).map { .sound(.up(.percent($0))) } },
            english("[turn/bring/put] \(sound)/music down [by] #", "turn down \(sound)/music/it [by] #", "turn it down [by] #",
                    "lower/decrease/reduce/drop \(sound) by #",
                    "quieter by #") { percent($0).map { .sound(.down(.percent($0))) } },
        ].flatMap { $0 }
    }()

    private static let soundInFrench: [Pattern] = {
        let sound = "son/volume/audio/musique/niveau_sonore/volume_son"
        return [
            french(.sound(.up(.normal)), "monte/augmente/hausse/leve/remonte \(sound)", "[mets/monte/joue] plus fort",
                   "[mets/monte] \(sound) plus fort/haut", "plus son/volume"),
            french(.sound(.down(.normal)), "baisse/diminue/reduis/descends/rebaisse \(sound)", "[mets/baisse/joue] moins fort",
                   "[mets/baisse] \(sound) moins fort/haut",
                   "[mets/baisse] \(sound) plus bas", "moins son/volume", "[c] [est] trop fort", "\(sound) [est] trop fort"),
            french(.sound(.mute), "coupe/eteins/enleve/desactive/ferme/arrete son/volume/audio/haut_parleurs",
                   "[mets/passe] [son/volume/mac/ordinateur/ordi] [en/sur] [mode] sourdine/muet/mute",
                   "mode silencieux", "[mets] [en] silence"),
            french(.sound(.unmute), "remets/reactive/active/rallume/retablis/rouvre/allume son/audio/haut_parleurs",
                   "enleve/desactive/arrete sourdine/muet/mute/mode_muet"),
            french(.sound(.to(100)), "son/volume max/maximum/fond", "mets/monte son/volume max/maximum/fond", "mets/monte musique fond"),
            french(.sound(.to(50)), "[mets/regle/baisse/monte] son/volume moitie"),
            french("[mets/regle/monte/baisse/descends/augmente/diminue/ajuste/change/reduis] son/volume/audio to #",
                   "[mets/regle] son/volume #") { percent($0).map { .sound(.to($0)) } },
            french("monte/augmente/hausse son/volume by #") { percent($0).map { .sound(.up(.percent($0))) } },
            french("baisse/diminue/reduis/descends son/volume by #") { percent($0).map { .sound(.down(.percent($0))) } },
        ].flatMap { $0 }
    }()

    // MARK: Music and video

    private static let media: [Pattern] = [
        english(.media(.play), "play [some] [music]", "press/hit play", "play song/audio/track/playback",
                "resume [music/song/playback/playing/audio/track/it]",
                "unpause [music/song/playback/audio/it]", "continue music/song/playback/playing",
                "start/restart music/playback", "start/keep playing [music]",
                "turn/put/switch [back] on [some] music", "turn/put/switch [some] music [back] on", "music on"),
        english(.media(.playVideo), "play/resume/unpause/continue video/podcast/movie"),
        english(.media(.pause),
                "pause [music/song/playback/video/podcast/audio/track/it/this/that/movie/show/playing/this_song/this_video]",
                "press/hit pause",
                "stop music/song/playback/playing/video/podcast/audio/movie/track/this_song", "stop playing music",
                "turn/switch/shut off music", "turn/switch/shut music off", "music off"),
        english(.media(.next), "[play/skip_to/go_to/jump_to/switch_to/skip_ahead_to] next song/track/tune",
                "skip [this/that/current] song/track/tune",
                "skip to next one/song", "change [this/that] song/track"),
        // An episode is as often a video on a web page, which has a button of its own for the next.
        english(.media(.nextIfPlaying), "next", "skip [this/it/ahead]", "next one", "play next one",
                "[play/skip_to/go_to] next episode", "skip [this/current] episode"),
        english(.media(.previousIfPlaying), "previous", "previous one", "play previous one",
                "[play/go_to/go_back_to] previous/last episode"),
        english(.media(.previous), "previous song/track/tune",
                "play/go_to/go_back_to/back_to/return_to/skip_back_to previous/last song/track/tune",
                "go back [one] song/track", "restart [this/that] song/track", "start [this/that] song/track over [again]",
                "play [this/that] song/track again", "replay [this/that] song/track"),
    ].flatMap { $0 }

    private static let mediaInFrench: [Pattern] = [
        french(.media(.play), "lecture", "mets/joue/lance/demarre/relance/remets/reprends/continue/redemarre musique/lecture",
               "reprends/continue/relance/redemarre chanson", "reprends", "appuie sur lecture/play", "mets play"),
        french(.media(.playVideo), "reprends/continue/relance/redemarre video/podcast/balado/film"),
        french(.media(.pause), "[mets] [en/sur] pause", "mets musique/chanson/video/lecture/podcast/balado [en/sur] pause",
               "mets en pause musique/chanson/video/lecture", "pause musique/chanson/video/lecture",
               "fais pause", "arrete/stoppe/stop musique/chanson/lecture/video/podcast/balado", "coupe/eteins/ferme musique/chanson"),
        french(.media(.next), "chanson/piste/musique suivante", "morceau/titre suivant", "prochaine chanson/piste/musique",
               "prochain morceau/titre",
               "passe/saute [cette/ce] chanson/piste/morceau/titre/musique",
               "passe/va/saute/mets/joue chanson/piste/musique suivante", "passe/va/saute/mets/joue morceau/titre suivant",
               "passe/va/mets/joue prochaine chanson/piste", "change [cette] chanson/musique/piste/morceau"),
        french(.media(.nextIfPlaying), "suivant/suivante", "prochaine/prochain", "passe [ca]"),
        french(.media(.previousIfPlaying), "precedent/precedente"),
        french(.media(.previous), "chanson/piste/musique precedente", "morceau/titre precedent",
               "mets/remets/reviens/retourne/va/joue/rejoue chanson/piste/musique precedente",
               "mets/remets/reviens/retourne/va/joue/rejoue morceau/titre precedent",
               "recommence/rejoue/remets [cette/ce] chanson/morceau/piste"),
    ].flatMap { $0 }

    // MARK: The screen

    private static let brightness: [Pattern] = {
        let brightness = "brightness/screen_brightness/display_brightness/monitor_brightness"
        return [
            english(.brightness(.up(.normal)), "brighter", "\(brightness) up/higher", "turn/crank/bring up \(brightness)",
                    "turn/crank/bring \(brightness) up", "raise/increase/boost/up \(brightness)",
                    "make screen/display/monitor brighter", "brighten [up] screen/display/monitor", "screen/display brighter",
                    "more brightness", "brighter screen", "screen [is] too dark"),
            english(.brightness(.down(.normal)), "darker/dimmer", "\(brightness) down/lower", "turn/bring down \(brightness)",
                    "turn/bring \(brightness) down", "lower/decrease/reduce/drop/dim \(brightness)",
                    "make screen/display/monitor darker/dimmer/less_bright", "dim [down] screen/display/monitor",
                    "screen/display darker/dimmer", "less brightness", "screen [is] too bright"),
            english(.brightness(.to(100)), "max/maximum/full brightness", "\(brightness) max/maximum/full",
                    "[set/turn/put] \(brightness) [up] to/at max/maximum/full/highest",
                    "[turn/put] \(brightness) all_way up", "turn \(brightness) up all_way", "turn up \(brightness) all_way"),
            english(.brightness(.to(0)), "min/minimum/lowest brightness",
                    "[set/turn/put] \(brightness) [down] to/at min/minimum/lowest", "[turn/put] \(brightness) all_way down",
                    "turn \(brightness) down all_way", "turn down \(brightness) all_way"),
            english(.brightness(.to(50)), "half brightness", "[set/turn/put] \(brightness) [to/at] half/halfway"),
            english("[set/put/turn/change/make/bring/adjust] \(brightness) [up/down] to/at/on #", "[set/put] \(brightness) #",
                    "turn up/down \(brightness) to #",
                    "raise/increase/lower/decrease/reduce \(brightness) to #", "# brightness") { percent($0).map { .brightness(.to($0)) } },
            english("[turn/bring] \(brightness) up [by] #", "turn up \(brightness) [by] #",
                    "raise/increase/boost \(brightness) by #") { percent($0).map { .brightness(.up(.percent($0))) } },
            english("[turn/bring] \(brightness) down [by] #", "turn down \(brightness) [by] #",
                    "lower/decrease/reduce \(brightness) by #") { percent($0).map { .brightness(.down(.percent($0))) } },
        ].flatMap { $0 }
    }()

    private static let brightnessInFrench: [Pattern] = {
        let brightness = "luminosite/luminosite_ecran"
        return [
            french(.brightness(.up(.normal)), "monte/augmente/hausse/remonte \(brightness)",
                   "[rends/mets] ecran plus clair/lumineux/brillant", "plus lumineux/clair", "\(brightness) plus haute/forte",
                   "plus luminosite"),
            french(.brightness(.down(.normal)), "baisse/diminue/reduis/descends \(brightness)",
                   "[rends/mets] ecran plus sombre/fonce", "[rends/mets] ecran moins clair/lumineux/brillant",
                   "moins lumineux/clair", "plus sombre", "\(brightness) plus basse", "moins luminosite"),
            french(.brightness(.to(100)), "\(brightness) max/maximum/fond", "mets/monte \(brightness) max/maximum/fond"),
            french(.brightness(.to(0)), "\(brightness) minimum/min", "mets/baisse \(brightness) minimum/min"),
            french(.brightness(.to(50)), "[mets/regle/baisse/monte] \(brightness) moitie"),
            french("[mets/regle/monte/baisse/descends/augmente/diminue/ajuste/reduis] \(brightness) to #",
                   "[mets/regle] \(brightness) #") { percent($0).map { .brightness(.to($0)) } },
            french("monte/augmente/hausse \(brightness) by #") { percent($0).map { .brightness(.up(.percent($0))) } },
            french("baisse/diminue/reduis \(brightness) by #") { percent($0).map { .brightness(.down(.percent($0))) } },
        ].flatMap { $0 }
    }()

    private static let display: [Pattern] = [
        english(.display(.darkMode(true)), "dark mode [on]", "turn/switch/put on dark mode", "turn/switch/put dark mode on",
                "enable/activate/use/start/set dark mode",
                "[switch/go/change/set] [mac/it/everything/computer] to/into dark mode",
                "[put/make] [mac/it/everything/computer] in/into dark mode", "go dark mode",
                "turn off light mode", "turn light mode off", "light mode off", "disable light mode"),
        english(.display(.darkMode(false)), "light mode [on]", "turn/switch/put on light mode", "turn/switch/put light mode on",
                "enable/activate/use/start/set light mode",
                "[switch/go/change/set] [mac/it/everything/computer] to/into light mode",
                "[put/make] [mac/it/everything/computer] in/into light mode", "go light mode",
                "turn/switch off dark mode", "turn/switch dark mode off", "dark mode off",
                "disable/deactivate/exit/leave/stop dark mode", "get out of dark mode"),
        english(.display(.darkMode(nil)), "toggle dark/light mode", "toggle dark and light mode",
                "switch between dark and light [mode]", "switch between light and dark [mode]"),
        french(.display(.darkMode(true)), "mode sombre/fonce", "active/allume/mets/lance mode sombre/fonce",
               "[mets/passe/bascule] [mac/tout/ordi/ordinateur] en/sur/dans mode sombre/fonce",
               "mets mac mode sombre", "passe mode sombre", "desactive/enleve mode clair"),
        french(.display(.darkMode(false)), "mode clair", "active/allume/mets/lance mode clair",
               "[mets/passe/bascule] [mac/tout/ordi/ordinateur] en/sur/dans mode clair",
               "mets mac mode clair", "passe mode clair", "desactive/enleve/eteins/quitte/arrete/coupe mode sombre/fonce"),
        french(.display(.darkMode(nil)), "bascule mode sombre/clair", "change mode sombre"),
        english(.display(.off), "turn/switch/shut off screen/display/monitor/screens/displays/monitors",
                "turn/switch/shut screen/display/monitor/screens/displays off",
                "screen/display off", "put screen/display/monitor to sleep", "sleep display/screen"),
        french(.display(.off), "eteins/ferme/coupe ecran/moniteur/ecrans", "ecran off", "mets ecran en veille"),
        english(.display(.screenSaver), "[start/show/open/launch/run/activate/turn_on/play/put_on] screen saver",
                "turn/put screen saver on"),
        french(.display(.screenSaver), "[lance/demarre/mets/active/affiche/ouvre] economiseur [ecran]",
               "[lance/demarre/mets/active/affiche] ecran veille"),
        english(.display(.lock), "lock [up] screen/mac/computer/macbook/laptop/display", "lock this mac/computer/screen"),
        french(.display(.lock), "verrouille/barre ecran/mac/ordinateur/ordi/session/macbook"),
    ].flatMap { $0 }

    // MARK: Windows

    private static let windows: [Pattern] = {
        let window = "window/this_window/that_window/current_window/this_app/this/it"
        let move = "move/put/snap/send/tile/place/dock/throw"
        func place(_ place: InstantPlace, _ side: String) -> [Pattern] {
            english(.window(.place(place)),
                    "\(move) window/this_window/that_window/current_window to/on/in/at/into \(side) [half/side] [of_screen/of_display]",
                    "\(move) this/it to/on/in/at/into \(side) half [of_screen/of_display]",
                    "\(move) window/this_window/this [to/on] \(side) half", "[snap/tile] window \(side) [half]",
                    "\(side) half [of_screen]", "half \(side)", "snap/tile \(side)", "window to/on \(side) [half/side]",
                    "make window \(side) half", "window [to/on] \(side) half/side [of_screen]")
        }
        func corner(_ place: InstantPlace, _ one: String, _ other: String) -> [Pattern] {
            ["\(one) \(other)", "\(other) \(one)"].flatMap { side in
                english(.window(.place(place)),
                        "\(move) window/this_window/this/it to/on/in/at/into \(side) [corner/quarter] [of_screen]",
                        "\(side) quarter", "\(side) quarter/corner of_screen",
                        "window to/in \(side) [corner/quarter]", "snap/tile \(side)")
            }
        }
        return [
            english(.window(.minimize), "minimize/minimise [\(window)]", "\(move) \(window) in/into/to/on dock", "send window to dock"),
            english(.window(.close), "close window/this_window/that_window/current_window/active_window/front_window"),
            english(.window(.fullScreen(true)), "full screen [mode] [on]",
                    "[go/enter/switch_to/turn_on/go_into/open_in/activate/start] full screen [mode]",
                    "make \(window) full screen", "\(move) \(window) in/into full screen [mode]", "full screen \(window)",
                    "turn full screen on"),
            english(.window(.fullScreen(false)), "exit/leave/quit/close/end/stop full screen [mode]",
                    "get/go/come out of full screen [mode]", "exit out of full screen", "turn/switch off full screen [mode]",
                    "turn full screen off", "full screen [mode] off", "no full screen", "take window out of full screen"),
            place(.leftHalf, "left"), place(.rightHalf, "right"), place(.topHalf, "top"), place(.bottomHalf, "bottom"), place(.bottomHalf, "lower"), place(.topHalf, "upper"),
            english(.window(.place(.leftHalf)), "\(move) window/this_window left", "\(move) window/this_window to left hand side"),
            english(.window(.place(.rightHalf)), "\(move) window/this_window right", "\(move) window/this_window to right hand side"),
            corner(.topLeft, "top", "left"), corner(.topRight, "top", "right"), corner(.bottomLeft, "bottom", "left"), corner(.bottomRight, "bottom", "right"),
            english(.window(.place(.maximized)), "maximize/maximise [\(window)]", "make \(window) fill [whole/entire/full] screen",
                    "fill screen [with_window]",
                    "make window as big as possible", "make window take up [whole/entire/full] screen", "make window full size"),
            english(.window(.place(.centered)), "center/centre \(window)",
                    "\(move) window/this_window/this in/to/at/into center/centre/middle [of_screen]", "center window on screen"),
            english(.window(.nextDisplay), "\(move) \(window) to/on/onto next/other/second/external/another screen/display/monitor",
                    "next display/screen/monitor", "window to next/other screen/display/monitor"),
        ].flatMap { $0 }
    }()

    private static let windowsInFrench: [Pattern] = {
        let window = "fenetre/cette_fenetre/fenetre_active"
        let move = "mets/deplace/place/envoie/colle/bouge/range"
        func place(_ place: InstantPlace, _ side: String) -> [Pattern] {
            french(.window(.place(place)), "\(move) \(window) [sur/dans/en] [moitie/cote] \(side) [ecran]",
                   "[\(window)] moitie \(side) [ecran]", "\(window) \(side)", "\(move) \(window) sur/dans moitie \(side)")
        }
        return [
            french(.window(.minimize), "minimise [\(window)/ca]", "reduis \(window)", "\(move) \(window) dans dock"),
            french(.window(.close), "ferme \(window)"),
            french(.window(.fullScreen(true)), "plein ecran", "[mets/passe/affiche/ouvre] [\(window)/ca] en plein ecran",
                   "active plein ecran", "mets plein ecran"),
            french(.window(.fullScreen(false)), "quitte/sors/enleve/desactive/arrete/ferme [mode] plein ecran", "sors mode plein ecran"),
            place(.leftHalf, "gauche"), place(.rightHalf, "droite"), place(.topHalf, "haut"), place(.bottomHalf, "bas"), place(.topHalf, "superieure"), place(.bottomHalf, "inferieure"),
            french(.window(.place(.topLeft)), "\(move) \(window) [en] haut gauche"),
                french(.window(.place(.topRight)), "\(move) \(window) [en] haut droite"),
            french(.window(.place(.bottomLeft)), "\(move) \(window) [en] bas gauche"),
                french(.window(.place(.bottomRight)), "\(move) \(window) [en] bas droite"),
            french(.window(.place(.maximized)), "maximise [\(window)]", "agrandis \(window) [maximum/fond]", "mets \(window) maximum"),
            french(.window(.place(.centered)), "centre \(window)", "\(move) \(window) centre/milieu [ecran]"),
            french(.window(.nextDisplay), "\(move) \(window) sur [autre/deuxieme/second/prochain] ecran/moniteur [suivant/externe]",
                   "\(move) \(window) ecran suivant", "ecran suivant"),
        ].flatMap { $0 }
    }()

    // MARK: Pages and tabs

    private static let pages: [Pattern] = [
        english(.page(.newTab), "[open/create/make/add/give_me/start] new/another tab", "open tab", "new browser tab",
                "open new browser tab"),
        english(.page(.closeTab), "close tab/this_tab/that_tab/current_tab/active_tab", "close out this_tab/tab"),
        english(.page(.reopenTab), "reopen/restore/bring_back/get_back/recover [last] [closed] tab",
                "bring last/closed/last_closed tab back", "open last closed tab", "undo close/closed tab",
                "reopen/restore tab i just closed", "bring back tab i just closed", "unclose tab", "reopen last tab i closed"),
        english(.page(.nextTab), "[go_to/switch_to/show/move_to/jump_to/open] next tab", "next tab over", "switch tab/tabs", "tab right"),
        english(.page(.previousTab), "[go_to/go_back_to/switch_to/switch_back_to/back_to/show/move_to/jump_to] previous tab",
                "go back to last tab", "go back [one] tab", "tab left"),
        english("[go_to/switch_to/open/show/jump_to] tab [number] #",
                "[go_to/switch_to/open/show/jump_to] ## tab") { (1...8).contains($0) ? .page(.tab($0)) : nil },
        english(.page(.tab(9)), "go_to/switch_to/open/show/jump_to last tab", "very last tab"),
        english(.page(.newWindow), "[open/create/make/give_me/start] new/another window", "new browser window", "open new browser window"),
        english(.page(.newPrivateWindow), "[open/create/make/start] [new] private/incognito/inprivate [browsing] window/tab",
                "go incognito", "[open] incognito [mode]", "private browsing", "start private browsing"),
        english(.page(.zoomIn(.normal)), "zoom in [more/on_page/on_this_page]", "zoom page in",
                "make text/page/this_page bigger/larger", "bigger/larger text", "increase/raise zoom", "enlarge text/page"),
        english(.page(.zoomOut(.normal)), "zoom out [more/of_page/on_page]", "zoom page out", "make text/page/this_page smaller",
                "smaller text", "decrease/reduce/lower zoom"),
        english(.page(.zoomReset), "reset zoom", "actual/normal/default/original size", "normal/default zoom", "zoom reset",
                "zoom back to normal", "set zoom back to normal"),
        english("[set] zoom [to] #") { $0 == 100 ? .page(.zoomReset) : nil },
        english(.page(.refresh), "refresh/reload [page/this_page/tab/this_tab/it/this/site/website/web_page/browser]",
                "refresh page again"),
        english(.page(.back), "back", "go back [one] [page]", "go back to previous/last page", "previous page", "back one page", "page back",
                "back to previous/last page"),
        english(.page(.forward), "forward", "go forward [one] [page]", "forward one page", "page forward"),
        english(.page(.scrollDown(.normal)), "scroll [down] [page/this_page/more/further]", "scroll down on page",
                "keep scrolling [down]", "go down page", "move down page"),
        english(.page(.scrollUp(.normal)), "scroll [back] up [page/this_page/more/further]", "scroll up on page",
                "keep scrolling up", "go [back] up page", "move up page"),
        english(.page(.pageDown), "page down", "down one page", "scroll/go down one page", "one page down"),
        english(.page(.pageUp), "page up", "up one page", "scroll/go up one page", "one page up"),
        english(.page(.top),
                "[scroll/go/jump/take_me/bring_me] [back/up/all_way/back_up/all_way_up] to [very] top [of_page/of_this_page/of_document]",
                "top of page", "scroll all_way up", "scroll/go/jump to beginning/start [of_page/of_this_page/of_document]"),
        english(.page(.bottom),
                "[scroll/go/jump/take_me/bring_me] [down/all_way/all_way_down] to [very] bottom [of_page/of_this_page/of_document]",
                "bottom of page", "scroll all_way down", "scroll/go/jump to end [of_page/of_this_page/of_document]"),
    ].flatMap { $0 }

    private static let pagesInFrench: [Pattern] = [
        french(.page(.newTab), "[ouvre/cree/ajoute/fais] nouvel/autre onglet", "ouvre onglet", "ouvre nouveau onglet"),
        french(.page(.closeTab), "ferme onglet/cet_onglet/onglet_actuel"),
        french(.page(.reopenTab), "rouvre/restaure/recupere/reouvre [dernier] onglet [ferme]", "remets dernier onglet"),
        french(.page(.nextTab), "[va/passe] [sur/dans] onglet suivant", "[va/passe] [sur] prochain onglet", "change onglet"),
        french(.page(.previousTab), "[va/passe/reviens/retourne] [sur/dans] onglet precedent", "reviens/retourne dernier onglet"),
        french("[va/passe/ouvre] [sur] onglet [numero] #",
               "[va/passe/ouvre] [sur] ## onglet") { (1...8).contains($0) ? .page(.tab($0)) : nil },
        french(.page(.newWindow), "[ouvre/cree/fais] nouvelle/autre fenetre"),
        french(.page(.newPrivateWindow), "[ouvre] [nouvelle] fenetre privee", "[ouvre] [nouvelle] fenetre navigation privee",
               "[ouvre/mets/passe] [en] navigation privee"),
        french(.page(.zoomIn(.normal)), "zoome [plus]", "zoom avant", "agrandis/grossis texte/page/cette_page", "texte plus gros/grand"),
        french(.page(.zoomOut(.normal)), "dezoome", "zoom arriere", "reduis/rapetisse texte/page/cette_page", "texte plus petit"),
        french(.page(.zoomReset), "zoom normal", "taille normale/reelle", "remets zoom normal", "reinitialise zoom"),
        french(.page(.refresh), "actualise/rafraichis/recharge/refresh [page/cette_page/onglet/ca/site]"),
        french(.page(.back), "[page] retour [arriere]", "reviens/retourne/va [en] arriere", "page precedente",
               "reviens/retourne/va page precedente", "recule [page]"),
        french(.page(.forward), "va [en] avant", "avance [page]"),
        french(.page(.scrollDown(.normal)), "defile [bas/vers_bas]", "fais defiler [page] [bas/vers_bas]",
               "descends [page/en_bas/plus_bas]", "descends dans page", "plus bas", "va plus bas"),
        french(.page(.scrollUp(.normal)), "defile [vers] haut", "fais defiler [page] vers haut", "remonte [page/en_haut/plus_haut]",
               "monte page/plus_haut", "remonte dans page", "plus haut", "va plus haut"),
        french(.page(.pageDown), "page bas"), french(.page(.pageUp), "page haut"),
        french(.page(.top), "va/reviens/retourne/remonte/monte/defile tout/jusqu [en] haut [page]",
               "va/reviens/retourne/remonte en haut page", "va/retourne/reviens debut [page/document]", "[en] haut page"),
        french(.page(.bottom), "va/descends/defile tout/jusqu [en] bas [page]", "va/descends en bas page", "va fin [page/document]",
               "[en] bas page"),
    ].flatMap { $0 }

    private static let editing: [Pattern] = [
        english(.page(.copy), "copy [this/that/it/selection/text/this_text/selected_text/selected/what_s_selected]", "copy to clipboard"),
        english(.page(.cut), "cut [this/that/it/selection/text/this_text/selected_text]"),
        english(.page(.paste), "paste [this/that/it/here/it_here/this_here/clipboard/text/that_here]", "paste from clipboard"),
        english(.page(.selectAll), "select all [text/of_it/of_this/this/of_text]", "select everything", "highlight everything/all"),
        english(.page(.undo), "undo [this/that/it/last_one/last_change/last_action/last_thing]"),
        english(.page(.redo), "redo [this/that/it/last_change/last_action]"),
        english(.page(.save), "save [this/that/it/file/this_file/document/this_document/changes/everything/work/project]"),
        english(.page(.find), "find on/in page/this_page/document/this_document", "open find_bar",
                "search in/on page/this_page/this_document", "search page/this_page/this_document"),
        english(.page(.print), "print [this/that/it/page/this_page/document/this_document/file/this_file]"),
        french(.page(.copy), "copie [ca/cela/texte/selection/ce_texte]"),
        french(.page(.cut), "coupe [ca/cela/texte/selection/ce_texte]"),
        french(.page(.paste), "colle [ca/cela/ici/ca_ici/texte]"),
        french(.page(.selectAll), "selectionne tout [texte]", "tout selectionner"),
        french(.page(.undo), "annule derniere action/modification", "annule dernier changement"),
        french(.page(.redo), "retablis [ca/derniere_action]"),
        french(.page(.save),
               "enregistre/sauvegarde [ca/cela/fichier/ce_fichier/document/ce_document/tout/modifications/changements/travail]"),
        french(.page(.find), "cherche/recherche/trouve dans page/cette_page/ce_document/document"),
        french(.page(.print), "imprime [ca/cela/page/cette_page/document/ce_document/fichier]"),
    ].flatMap { $0 }

    // MARK: macOS

    private static let system: [Pattern] = [
        // Only “this app”: “close the app” may be about one that was talked of before.
        english(.frontApp(.quit), "quit/close/exit this_app/this_application/this_program/current_app/active_app/front_app",
                "quit/close/exit app i_m_in/i_m_using"),
        french(.frontApp(.quit), "quitte/ferme cette_app/cette_application/cet_app/app_active/application_active/app_actuelle"),
        english(.frontApp(.hide), "hide this_app/this_application/this_program/current_app/active_app/front_app"),
        french(.frontApp(.hide), "cache/masque cette_app/cette_application/cet_app/app_active/application_active/app_actuelle"),
        english(.frontApp(.hideOthers),
                "hide all_other_apps/all_others/other_apps/others/everything_else/all_other_windows/other_windows/every_other_app"),
        french(.frontApp(.hideOthers),
               "cache/masque autres/autres_apps/autres_applications/toutes_autres_apps/toutes_autres_applications/toutes_autres/tout_reste/autres_fenetres"),
        english(.system(.missionControl), "[open/show/start/launch/go_to/activate] mission control",
                "show/show_me/see/view all [open] windows", "show/show_me all windows that are open", "all windows"),
        french(.system(.missionControl), "[ouvre/lance/affiche/montre] mission control",
               "montre/affiche/montre_moi toutes fenetres [ouvertes]", "vois toutes fenetres"),
        english(.system(.showDesktop), "show/show_me/reveal/see/go_to/clear_to desktop", "hide all windows", "take me to desktop"),
        french(.system(.showDesktop), "montre/affiche/montre_moi bureau", "va sur bureau", "cache/masque toutes fenetres"),
        english(.system(.apps), "[open/show/launch/start] launchpad/launch_pad",
                "show/show_me/see/view/open all apps/applications/programs", "show/show_me/open apps", "all apps"),
        french(.system(.apps), "[ouvre/lance/affiche/montre] launchpad", "montre/affiche/montre_moi/ouvre toutes apps/applications",
               "montre/affiche/montre_moi apps", "toutes apps"),
        english(.system(.spotlight), "[open/show/launch/start/bring_up/activate] spotlight [search]"),
        french(.system(.spotlight), "[ouvre/lance/affiche/montre] spotlight"),
        english(.system(.emoji),
                "[open/show/show_me/bring_up/insert/pull_up] emoji/emojis [picker/keyboard/panel/menu/viewer/window]",
                "[open] character viewer", "open emoji and symbols"),
        french(.system(.emoji), "[ouvre/affiche/montre/insere] [clavier/selecteur/panneau] emoji/emojis/emoticones"),
        english(.system(.screenshot),
                "[take/grab/get/make/do] screenshot", "[take/grab/get/make/do] screenshot of screen/whole_screen/entire_screen/full_screen/everything/this_screen",
                "screenshot screen/this/everything",
                "capture screen/whole_screen/entire_screen/full_screen", "take full screen screenshot", "take full screenshot",
                "take picture of screen/whole_screen", "print screen", "take screen capture", "screen capture"),
        french(.system(.screenshot), "[fais/prends] capture [ecran]", "[fais/prends] capture ecran tout ecran",
               "capture tout ecran", "[fais/prends] screenshot", "prends photo ecran", "fais copie ecran"),
        english(.system(.screenshotArea), "[take/grab/get/make] screenshot [of] area/selection/region [of_screen]",
                "[take/grab/get/make] screenshot [of] part/portion of_screen", "capture area/selection/region/part_of_screen/portion_of_screen",
                "[take/grab] partial/area/selection/cropped screenshot", "[take] [screen] snip", "select area to screenshot/capture"),
        french(.system(.screenshotArea), "[fais/prends] capture [ecran] zone/selection/partie_ecran",
               "[fais/prends] capture partielle [ecran]", "capture zone ecran"),
        english(.system(.screenshotPanel), "[open/show/start/launch] screenshot tool/tools/toolbar/panel/options/menu",
                "[start/open/begin/make/do/take] screen recording", "[start] record/recording screen",
                "record screen/this_screen", "start recording screen/this_screen", "record video of screen", "open screen recorder"),
        french(.system(.screenshotPanel), "[ouvre/affiche] outils/options capture [ecran]", "enregistre ecran",
               "[fais/lance/demarre/commence] enregistrement ecran", "filme ecran"),
    ].flatMap { $0 }

    // MARK: Wingsuit

    private static let ownThings: [Pattern] = {
        var own: [Pattern] = [
            // “Clear the conversation” may be about one in Messages.
            english(.wingsuit(.newConversation), "[start/begin/open/create] new/fresh conversation [with_claude]",
                    "[start] new chat with claude", "forget/clear this_conversation/conversation_with_claude"),
            french(.wingsuit(.newConversation), "[commence/demarre/ouvre/lance/cree] nouvelle conversation [avec_claude]",
                   "efface/oublie cette_conversation/conversation_avec_claude"),
            english(.wingsuit(.hideChat), "hide/close/dismiss chat [bar/window]/wingsuit/yourself", "hide/close wingsuit chat",
                    "hide wingsuit [window]", "hide yourself", "close wingsuit", "go away wingsuit", "hide chat"),
            french(.wingsuit(.hideChat), "cache/masque/ferme wingsuit", "cache/masque chat", "cache toi", "ferme toi"),
            english(.wingsuit(.showChat), "open/show/bring_up/show_me chat/wingsuit/wingsuit_chat", "show yourself"),
            french(.wingsuit(.showChat), "ouvre/affiche/montre/montre_moi chat/wingsuit", "montre toi"),
            english(.wingsuit(.history), "[open/show/show_me/go_to] wingsuit/your/request history",
                    "[open/show/show_me] history of requests", "show/show_me past/previous requests", "what have i asked [you]"),
            french(.wingsuit(.history), "[ouvre/affiche/montre/montre_moi] ton/votre historique",
                   "[ouvre/affiche/montre/montre_moi] historique wingsuit/demandes", "montre/affiche demandes precedentes"),
        ].flatMap { $0 }
        let modes: [(InstantOwnAction, String)] = [(.mode(.act), "do_it_for_me/do_it"), (.mode(.guide), "show_me_how"), (.mode(.answer), "just_answer/answer_only/only_answer")]
        for (action, name) in modes {
            own += english(.wingsuit(action), "[switch/change/go/set] [mode] [back] to \(name) [mode]", "use/turn_on/enable \(name) [mode]", "\(name) mode")
            own += french(.wingsuit(action), "passe/va/mets/reviens/change [mode/toi] [en/sur/dans] [mode] \(name)", "utilise [mode] \(name)", "mode \(name)")
        }
        let tabs: [(SettingsTab?, String, String)] = [
            (nil, "", ""), (.general, "general", "generaux"), (.voice, "voice/listening/shortcut/shortcuts", "voix/voix_et_ecoute/raccourci/raccourcis"),
            (.claude, "claude/model", "claude/modele"), (.memory, "memory", "memoire"), (.privacy, "privacy/off_limits", "confidentialite"),
            (.saved, "saved/saved_requests", "demandes_enregistrees"),
        ]
        for (tab, name, frenchName) in tabs {
            let part = name.isEmpty ? "" : name + " ", frenchPart = frenchName.isEmpty ? "" : " " + frenchName
            own += english(.wingsuit(.settings(tab)), "[open/show/show_me/go_to] your/wingsuit/wingsuit_s \(part)settings/preferences/options", "[open/show/go_to] \(part)settings of/in/for wingsuit")
            own += french(.wingsuit(.settings(tab)), "[ouvre/affiche/montre/va_dans] tes/vos reglages/preferences/parametres\(frenchPart)", "[ouvre/affiche/montre/va_dans] reglages/preferences/parametres\(frenchPart) wingsuit")
        }
        return own
    }()

    // MARK: Questions

    private static let questions: [Pattern] = [
        english(.answer(.time(nil)), "what time is it [right] [now]", "what s/is [current] time [right] [now]", "what time it is",
                "[tell/give/show] me [current] time", "[current] time", "time now", "do you know what time it is", "got time",
                "tell me what time it is", "time check", "what time do you have"),
        french(.answer(.time(nil)), "quelle heure est il", "quelle heure il est", "il est quelle heure", "c est quelle heure",
               "[donne/dis/montre] moi heure", "dis moi quelle heure il est", "heure", "t as heure", "tu as heure",
               "vous avez heure", "c est quoi heure", "quelle est heure", "heure actuelle"),
        english(.answer(.date(daysFromNow: 0)), "what s/is [today_s/current] date [today]", "what s date today", "today s date",
                "what day is it [today]", "what day is today", "what day of week is it [today]", "what date is it [today]",
                "what date is today", "what s/is today", "[tell/give] me date", "[tell/give] me today s date", "date",
                "current date", "date today", "which day is it", "what day it is", "what day are we", "what s/is day [today]"),
        french(.answer(.date(daysFromNow: 0)), "quel jour on est [aujourd_hui]", "on est quel jour [aujourd_hui]",
               "quel jour est on", "quel jour sommes nous", "nous sommes quel jour", "quel jour est il", "quel jour est ce",
               "c est quel jour [aujourd_hui]", "quelle est date [aujourd_hui/jour]", "c est quoi date [aujourd_hui]",
               "quelle date on est", "on est quelle date", "quelle date sommes nous", "date [aujourd_hui/jour]",
               "[donne/dis/montre] moi date",
               "on est combien [aujourd_hui]", "aujourd hui c est quel jour"),
        english(.answer(.date(daysFromNow: 1)), "what day is [it] tomorrow", "what s/is tomorrow s date",
                "what date is [it] tomorrow", "what s/is date tomorrow", "tomorrow s date", "what s/is tomorrow"),
        french(.answer(.date(daysFromNow: 1)), "quel jour on est/sera demain", "on est/sera quel jour demain",
               "c est quel jour demain", "demain c est quel jour", "quelle est/sera date demain", "date demain"),
        english(.answer(.date(daysFromNow: -1)), "what day was [it] yesterday", "what was yesterday s date",
                "what date was [it] yesterday", "yesterday s date"),
        french(.answer(.date(daysFromNow: -1)), "quel jour on etait hier", "on etait quel jour hier", "c etait quel jour hier",
               "quelle etait date hier", "date hier"),
        english(.answer(.battery), "[mac/macbook/laptop/computer] battery [level/life/status/percentage/percent/left/charge]",
                "how much battery [life/power/charge] [do] [i/we/you] [have/got] [left]", "how much battery is left",
                "how much battery does mac/macbook/computer/laptop have [left]",
                "what s/is [mac/macbook/laptop/computer/mac_s/macbook_s] battery [level/percentage/percent/life/status/at/charge] [at]", "how s battery [doing]", "how is battery [doing]",
                "check battery [level/life]", "battery percentage", "how charged is mac/macbook/laptop/computer/battery",
                "show/tell me battery [level/percentage/life]",
                "how long will battery last", "how long does battery have left"),
        english(.answer(.charging), "is mac/macbook/laptop/computer/battery/it charging",
                "is mac/macbook/laptop/computer plugged in", "am i plugged in"),
        french(.answer(.charging), "mac se charge t il", "est ce que mac/batterie charge/se_charge/se_recharge",
               "est ce que mac est branche", "mac est il branche", "mac est branche"),
        french(.answer(.battery), "[niveau/etat/pourcentage] batterie [mac]", "combien batterie il [me/m/te/nous] reste [t]",
               "combien il [me] reste batterie", "il [me] reste combien batterie", "combien j ai batterie", "j ai combien batterie",
               "combien reste t il batterie", "combien batterie reste t il", "quel est niveau batterie",
               "c est quoi niveau batterie", "batterie est combien", "il reste combien batterie", "montre moi [niveau] batterie"),
        english(.answer(.freeSpace),
                "how much [free/disk/storage/hard_drive/drive] space/storage [do] [i/we/you] [have/got] [left/free/available]",
                "how much [disk/free/storage] space is left [on_mac/on_disk/on_drive]",
                "how much space/storage is left/free/available [on_mac/on_disk/on_drive]",
                "how much [free] space/storage does mac/macbook/computer have [left/free]", "[free/available] disk/storage space",
                "disk space [left]", "storage space left", "free space [left] [on_mac]", "storage left", "is disk full",
                "is mac/storage full",
                "how full is disk/drive/mac/hard_drive/storage", "check disk space", "check storage", "what s/is free space"),
        french(.answer(.freeSpace), "[combien] espace disque [libre/disponible/restant]", "espace libre/restant/disponible",
               "combien espace [disque/libre] il [me/m] reste [t] [sur_mac/sur_disque]",
               "combien il [me] reste espace [disque/sur_mac/libre]",
               "il [me] reste combien espace [disque/sur_mac]", "combien j ai espace [disque/libre]",
               "combien reste t il espace [disque/sur_mac]", "stockage restant/disponible/libre", "disque est il plein",
               "combien stockage il [me] reste"),
        english(.answer(.coin), "flip/toss/throw [me] coin", "heads or tails", "coin flip/toss", "do coin flip/toss"),
        french(.answer(.coin), "pile ou face", "lance/tire piece [monnaie]", "fais pile ou face", "joue pile ou face", "tire pile ou face"),
        english(.answer(.dice(count: 1, sides: 6)), "roll [one/some] dice/die", "throw dice/die", "dice roll",
                "roll [one] six sided die/dice"),
        french(.answer(.dice(count: 1, sides: 6)), "lance/jette/roule dice", "lance dice six faces"),
        english("roll/throw # dice", "roll # six sided dice") { (1...10).contains($0) ? .answer(.dice(count: $0, sides: 6)) : nil },
        french("lance/jette/roule # dice") { (1...10).contains($0) ? .answer(.dice(count: $0, sides: 6)) : nil },
        english("roll/throw [one] # sided die/dice") { (2...1000).contains($0) ? .answer(.dice(count: 1, sides: $0)) : nil },
        [
            (.english, "[pick/choose/give_me/generate/say/think_of/tell_me/get_me] [random] number between/from # and/to #", numberBetween),
            (.english, "random number # to #", numberBetween),
            (.english, "[pick/choose/give_me/generate] number from # to #", numberBetween),
            (.french, "[choisis/donne/donne_moi/tire/genere/dis/dis_moi/pige/pense] nombre/chiffre/numero [aleatoire/hasard] entre # et #", numberBetween),
            (.french, "[choisis/donne/donne_moi/tire/genere] nombre/chiffre/numero [aleatoire/hasard] # to #", numberBetween),
            (.english, "[pick/choose/give_me/generate] random number", { _ in .answer(.number(1, 100)) }),
            (.french, "[choisis/donne/donne_moi/tire/genere/pige] nombre/chiffre/numero aleatoire/hasard",
             { _ in .answer(.number(1, 100)) }),
        ],
    ].flatMap { $0 }

    private static let numberBetween: ([Decimal]) -> InstantCommand? = { numbers in
        guard numbers.count == 2, let low = wholeNumber(numbers[0]), let high = wholeNumber(numbers[1]), low < high, high - low <= 1_000_000_000 else { return nil }
        return .answer(.number(low, high))
    }
}
