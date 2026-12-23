import Foundation

/// What can only be told of a command once it has been done.
enum InstantDetail: Equatable {
    case none
    /// The app was open already, and only came to the front.
    case wasOpen
    /// The sound, or the screen, is at this level now, from 0 to 1.
    case level(Double)
    case darkMode(Bool)
    /// The app it was done in, or to.
    case app(String)
    /// How many there were, such as timers.
    case count(Int)
    /// The answer to a question.
    case answer(String)
    /// What was put back, and what wasn't.
    case back([InstantBack])
    /// What was closed.
    case closed(InstantOpened)
    /// It is the model in use already, or takes over once Claude is done with what it works on.
    case model(isInUse: Bool, waits: Bool)
    /// The user would rather not use it after all: the one that stays.
    case modelStays(String)
}

/// Why a command came to nothing, as far as the user needs to know.
enum InstantFailure: Equatable {
    case offLimits(String)
    /// An app that isn't open can't be quit or hidden.
    case notOpen(String)
    /// It asks something first, such as what to do with a document that isn't saved.
    case asksBeforeQuitting(String)
    case takesLongToQuit(String)
    case didNotOpen(String)
    /// The user said no as macOS asked them whether to open it: nobody is to ask once more.
    case wasNotLetOpen(String)
    /// The app in front has no window that can be moved or closed.
    case noWindow(String)
    /// The window won't go there, or stays as large as it is.
    case windowStays(String)
    case oneDisplay
    case volumeIsFixed
    case brightnessIsFixed
    case nothingPlaying
    case nothingCopied
    case noTimer
    /// All that was changed here has been put back, or the last of it changed nothing.
    case nothingToPutBack
    /// It was changed by hand since, or didn't go back.
    case notPutBack(InstantBack)
    /// The app asks something before it closes a window, such as what to do with a document that isn't saved.
    case asksBeforeClosing(String)
    /// It was told to close its window, which is still there. Claude would only close another one, once this one has gone.
    case takesLongToClose(String)
    /// The model asked for, and those of that name there are.
    case noSuchModel(String, others: [String])
    /// It may cost extra, which the user has to agree to first, but not in the middle of what Claude does.
    case asksAboutCost(String)
    case other

    /// Whether Claude may do better, so that it is worth asking. Not for what nobody can do, or what only the user may.
    var isForClaude: Bool {
        switch self {
        case .didNotOpen, .noWindow, .windowStays, .other: return true
        case .notPutBack(.failed): return true
        default: return false
        }
    }
}

/// What came of opening an app.
enum InstantOpening: Equatable {
    case opened, failed
    /// The user said no: macOS asks before it opens one that was downloaded, for the first time.
    case refused

    /// `userCanceledErr`
    private static let canceledByUser = -128

    init(error: Error?) {
        guard let error else {
            self = .opened
            return
        }
        // Which of the errors for “canceled” it is, and how deep down, depends on who asked.
        let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(5)
        self = chain.contains { ($0.domain == NSCocoaErrorDomain && $0.code == NSUserCancelledError) || ($0.domain == NSOSStatusErrorDomain && $0.code == Self.canceledByUser) }
            ? .refused : .failed
    }
}

/// One thing done, ready to be said.
struct InstantLine: Equatable {
    var text: String
    /// What was opened or quit, when that is all there is to say: several in a row are said in one sentence.
    var listed: Listed?
    /// What to say of the same thing done several times in a row, with “#” for how many times.
    var severalTimes: String?

    struct Listed: Equatable {
        enum Verb { case opened, quit, hid, closed }
        var verb: Verb
        var name: String
    }
}

/// What instant commands say: in the chat, in the pill at the top of the screen, in the history, and to Claude.
enum InstantWording {
    /// How the history and the chat say who did it.
    static let doneInstantly = "Done instantly"
    /// The bolt that goes with everything done instantly.
    static let symbol = "bolt.fill"

    // MARK: Done

    /// What to say once a command is done; nil when there is nothing to say, as after the chat has been hidden.
    static func line(for command: InstantCommand, _ detail: InstantDetail, _ language: InstantLanguage) -> InstantLine? {
        let isFrench = language == .french
        func say(_ english: String, _ french: String) -> InstantLine { InstantLine(text: isFrench ? french : english) }
        func opened(_ name: String, inFrench: String? = nil) -> InstantLine { listed(.opened, isFrench ? inFrench ?? name : name, language) }

        switch command {
        case .app(.open, let app):
            return detail == .wasOpen ? say("Switched to \(app.name).", "\(app.name) est au premier plan.") : opened(app.name)
        case .app(.quit, let app): return listed(.quit, app.name, language)
        case .app(.hide, let app): return listed(.hid, app.name, language)
        case .frontApp(let action):
            var name = isFrench ? "l’app" : "the app"
            if case .app(let known) = detail { name = known }
            switch action {
            case .quit: return listed(.quit, name, language)
            case .hide: return listed(.hid, name, language)
            case .hideOthers: return say("Hid the other apps.", "J’ai masqué les autres apps.")
            }
        case .browser:
            if case .app(let name) = detail { return opened(name) }
            return opened("your browser", inFrench: "ton navigateur")
        case .website(let site, let browser):
            guard case .named(let app) = browser else { return opened(site.name) }
            return say("Opened \(site.name) in \(app.name).", "J’ai ouvert \(site.name) dans \(app.name).")
        case .search(let search, let browser):
            let words = HistoryWording.shortened(search.words, limit: 60)
            var place = "", placeInFrench = ""
            if case .named(let app) = browser { (place, placeInFrench) = (" in \(app.name)", " dans \(app.name)") }
            if search.engine.id == InstantEngine.directions.id {
                return say("Opened directions to \(words)\(place).", "J’ai ouvert l’itinéraire vers \(words)\(placeInFrench).")
            }
            return say("Searched \(search.engine.name) for “\(words)”\(place).",
                       "J’ai cherché «\u{00A0}\(words)\u{00A0}» sur \(search.engine.name)\(placeInFrench).")
        case .folder(let folder):
            switch folder {
            case .trash: return opened("the Trash", inFrench: "la corbeille")
            case .home: return opened("your home folder", inFrench: "ton dossier personnel")
            default: return opened(folder.name(in: .english), inFrench: "\(folder.name(in: .french))")
            }
        case .settingsPage(let page):
            return say("Opened \(page.name) settings.", "J’ai ouvert les réglages «\u{00A0}\(page.frenchName)\u{00A0}».")
        case .sound(let level): return sound(level, detail, language)
        case .media(let media):
            switch media {
            case .play, .playVideo: return say("Playing.", "Lecture en cours.")
            case .pause, .pauseIfPlaying: return say("Paused.", "En pause.")
            case .next, .nextIfPlaying: return say("Next track.", "Piste suivante.")
            case .previous, .previousIfPlaying: return say("Previous track.", "Piste précédente.")
            }
        case .brightness(let level):
            if case .level(let now) = detail { return say("Brightness \(percent(now)).", "Luminosité à \(percent(now, isFrench: true)).") }
            if case .down = level { return say("Dimmer.", "Moins lumineux.") }
            if case .to(let wanted) = level { return say("Brightness \(wanted)%.", "Luminosité à \(wanted)\u{00A0}%.") }
            return say("Brighter.", "Plus lumineux.")
        case .display(let display):
            switch display {
            case .darkMode(let wanted):
                var isOn = wanted ?? true
                if case .darkMode(let now) = detail { isOn = now }
                return isOn ? say("Dark Mode is on.", "Le mode sombre est activé.") : say("Dark Mode is off.", "Le mode sombre est désactivé.")
            case .off: return say("Turned the display off.", "J’ai éteint l’écran.")
            case .screenSaver: return say("Started the screen saver.", "J’ai lancé l’économiseur d’écran.")
            case .lock: return say("Locked your Mac.", "J’ai verrouillé le Mac.")
            }
        case .window(let action): return window(action, language)
        case .page(let action): return page(action, detail, language)
        case .system(let action):
            switch action {
            case .missionControl: return opened("Mission Control")
            case .showDesktop: return say("Here’s your desktop.", "Voici le bureau.")
            case .apps: return say("Here are your apps.", "Voici tes apps.")
            case .spotlight: return opened("Spotlight")
            case .emoji: return opened("the emoji picker", inFrench: "le clavier d’emojis")
            case .screenshot: return say("Took a screenshot.", "J’ai fait une capture d’écran.")
            case .screenshotArea: return say("Drag over the part you want.", "Glisse sur la partie que tu veux.")
            case .screenshotPanel: return opened("the screenshot tools", inFrench: "les outils de capture d’écran")
            }
        case .answer:
            guard case .answer(let text) = detail else { return nil }
            return InstantLine(text: text)
        case .timer(let timer): return self.timer(timer, detail, language)
        case .wingsuit(let action):
            switch action {
            // The chat says itself that Claude was stopped, or shows that it is there, or gone.
            case .stop, .hideChat, .showChat: return nil
            case .newConversation: return say("New conversation.", "Nouvelle conversation.")
            case .settings: return say("Opened Wingsuit’s Settings.", "J’ai ouvert les réglages de Wingsuit.")
            case .history: return say("Opened your history.", "J’ai ouvert ton historique.")
            case .mode(let mode): return say("Switched to “\(mode.title)”.", "Mode «\u{00A0}\(mode.title)\u{00A0}».")
            case .model(let model):
                switch detail {
                case .modelStays(let title): return InstantLine(text: modelStays(title, language))
                case .model(isInUse: true, _): return say("Already using \(model.title).", "C’est déjà \(model.title).")
                case .model(_, waits: true): return InstantLine(text: modelWaits(model.title, language))
                default: return say("Switched to \(model.title).", "C’est maintenant \(model.title).")
                }
            case .missingModel: return nil
            }
        case .putBack:
            guard case .back(let all) = detail, !all.isEmpty else { return nil }
            return InstantLine(text: all.map { back($0, language) }.joined(separator: " "))
        case .closeOpened:
            guard case .closed(let opened) = detail else { return say("Closed the window.", "J’ai fermé la fenêtre.") }
            switch opened.thing {
            case .app: return say("Closed the \(opened.app.name) window.", "J’ai fermé la fenêtre \(of(opened.app.name)).")
            case .page(let name?, _): return listed(.closed, name, language)
            case .page(nil, _): return say("Closed the search.", "J’ai fermé la recherche.")
            case .folder(.trash): return say("Closed the Trash.", "J’ai fermé la corbeille.")
            case .folder(.home): return say("Closed your home folder.", "J’ai fermé ton dossier personnel.")
            case .folder(let folder): return say("Closed \(folder.name(in: .english)).", "J’ai fermé \(folder.name(in: .french)).")
            case .settings: return say("Closed System Settings.", "J’ai fermé les réglages du Mac.")
            }
        }
    }

    /// “de Safari”, “d’Aperçu”
    private static func of(_ name: String) -> String {
        let first = name.lowercased().folding(options: .diacriticInsensitive, locale: nil).first
        return (first.map { "aeiouy".contains($0) } == true ? "d’" : "de ") + name
    }

    private static func modelStays(_ title: String, _ language: InstantLanguage) -> String {
        language == .french ? "On reste avec \(title)." : "Still using \(title)."
    }
    private static func modelWaits(_ title: String, _ language: InstantLanguage) -> String {
        language == .french ? "Ce sera \(title) dès que Claude aura fini." : "Switching to \(title) once Claude is done."
    }

    /// What came of putting one thing back.
    private static func back(_ back: InstantBack, _ language: InstantLanguage) -> String {
        let isFrench = language == .french
        func say(_ english: String, _ french: String) -> String { isFrench ? french : english }
        func now(_ level: Double) -> String { percent(level, isFrench: isFrench) }
        switch back {
        case .sound(let volume):
            return volume.isMuted ? say("Muted again.", "Le son est de nouveau coupé.") : say("Volume is back to \(now(volume.level)).", "Le volume est revenu à \(now(volume.level)).")
        case .brightness(let level): return say("Brightness is back to \(now(level)).", "La luminosité est revenue à \(now(level)).")
        case .darkMode(true): return say("Dark Mode is on again.", "Le mode sombre est de nouveau activé.")
        case .darkMode(false): return say("Dark Mode is off again.", "Le mode sombre est de nouveau désactivé.")
        case .window(let state):
            return state.isFullScreen ? say("The window is full screen again.", "La fenêtre est de nouveau en plein écran.")
                : say("The window is back where it was.", "La fenêtre est revenue à sa place.")
        case .hiding(let app?): return say("\(app) is showing again.", "\(app) est de nouveau affiché.")
        case .hiding(nil): return say("Your other apps are showing again.", "Tes autres apps sont de nouveau affichées.")
        case .leftAlone(.sound, let level):
            return level.map { say("The volume has been changed since, so it stays at \(now($0)).", "Le volume a été changé depuis, alors il reste à \(now($0)).") }
                ?? say("The volume has been changed since, so it stays as it is.", "Le volume a été changé depuis, alors il reste comme il est.")
        case .staysMuted: return say("The sound is off now, so it stays that way.", "Le son est coupé maintenant, alors il le reste.")
        case .leftAlone(.brightness, let level):
            return level.map { say("The brightness has been changed since, so it stays at \(now($0)).", "La luminosité a été changée depuis, alors elle reste à \(now($0)).") }
                ?? say("The brightness has been changed since, so it stays as it is.", "La luminosité a été changée depuis, alors elle reste comme elle est.")
        case .leftAlone(.darkMode, _): return say("Dark Mode has been switched since, so it stays as it is.", "Le mode sombre a été changé depuis, alors il reste comme il est.")
        case .leftAlone(.window, _): return say("The window has been moved since, so it stays where it is.", "La fenêtre a été déplacée depuis, alors elle reste où elle est.")
        case .model(let title): return say("Back to \(title).", "C’est de nouveau \(title).")
        case .modelStays(let title): return modelStays(title, language)
        case .modelWaits(let title): return modelWaits(title, language)
        case .leftAlone(.model, _): return say("The model has been changed since, so it stays as it is.", "Le modèle a été changé depuis, alors il reste comme il est.")
        case .failed(.model): return say("Wingsuit couldn’t switch the model back.", "Wingsuit n’a pas pu remettre le modèle d’avant.")
        case .leftAlone(.hiding, _): return say("There’s nothing hidden any more.", "Plus rien n’est masqué.")
        case .failed(.sound): return say("Wingsuit couldn’t put the volume back.", "Wingsuit n’a pas pu remettre le volume.")
        case .failed(.brightness): return say("Wingsuit couldn’t put the brightness back.", "Wingsuit n’a pas pu remettre la luminosité.")
        case .failed(.darkMode): return say("Wingsuit couldn’t switch Dark Mode back.", "Wingsuit n’a pas pu remettre le mode sombre comme avant.")
        case .failed(.window): return say("Wingsuit couldn’t put the window back.", "Wingsuit n’a pas pu remettre la fenêtre à sa place.")
        case .failed(.hiding): return say("Wingsuit couldn’t show that again.", "Wingsuit n’a pas pu réafficher ça.")
        }
    }

    private static func sound(_ level: InstantLevel, _ detail: InstantDetail, _ language: InstantLanguage) -> InstantLine {
        let isFrench = language == .french
        if level == .mute { return InstantLine(text: isFrench ? "Le son est coupé." : "Muted.") }
        guard case .level(let now) = detail else { return InstantLine(text: isFrench ? "Le son est rétabli." : "Sound on.") }
        let volume = isFrench ? "Volume à \(percent(now, isFrench: true))." : "Volume \(percent(now))."
        if level == .unmute { return InstantLine(text: (isFrench ? "Le son est rétabli. " : "Sound on. ") + volume) }
        return InstantLine(text: volume)
    }

    private static func window(_ action: InstantWindowAction, _ language: InstantLanguage) -> InstantLine {
        func say(_ english: String, _ french: String) -> InstantLine { InstantLine(text: language == .french ? french : english) }
        switch action {
        case .minimize: return say("Minimized the window.", "J’ai réduit la fenêtre dans le Dock.")
        case .close: return say("Closed the window.", "J’ai fermé la fenêtre.")
        case .fullScreen(true): return say("The window is full screen.", "La fenêtre est en plein écran.")
        case .fullScreen(false): return say("Left full screen.", "J’ai quitté le plein écran.")
        case .nextDisplay: return say("Moved the window to your other display.", "J’ai mis la fenêtre sur l’autre écran.")
        case .place(let place):
            switch place {
            case .leftHalf: return say("Moved the window to the left half.", "J’ai mis la fenêtre sur la moitié gauche.")
            case .rightHalf: return say("Moved the window to the right half.", "J’ai mis la fenêtre sur la moitié droite.")
            case .topHalf: return say("Moved the window to the top half.", "J’ai mis la fenêtre sur la moitié du haut.")
            case .bottomHalf: return say("Moved the window to the bottom half.", "J’ai mis la fenêtre sur la moitié du bas.")
            case .topLeft: return say("Moved the window to the top left.", "J’ai mis la fenêtre en haut à gauche.")
            case .topRight: return say("Moved the window to the top right.", "J’ai mis la fenêtre en haut à droite.")
            case .bottomLeft: return say("Moved the window to the bottom left.", "J’ai mis la fenêtre en bas à gauche.")
            case .bottomRight: return say("Moved the window to the bottom right.", "J’ai mis la fenêtre en bas à droite.")
            case .maximized: return say("The window fills the screen.", "La fenêtre remplit l’écran.")
            case .centered: return say("Centered the window.", "J’ai centré la fenêtre.")
            }
        }
    }

    private static func page(_ action: InstantPageAction, _ detail: InstantDetail, _ language: InstantLanguage) -> InstantLine {
        func say(_ english: String, _ french: String) -> InstantLine { InstantLine(text: language == .french ? french : english) }
        var app = language == .french ? "l’app" : "the app"
        if case .app(let name) = detail { app = name }
        switch action {
        case .newTab: return say("Opened a new tab.", "J’ai ouvert un nouvel onglet.")
        case .closeTab: return say("Closed the tab.", "J’ai fermé l’onglet.")
        case .reopenTab: return say("Reopened the last closed tab.", "J’ai rouvert le dernier onglet fermé.")
        case .nextTab: return say("Next tab.", "Onglet suivant.")
        case .previousTab: return say("Previous tab.", "Onglet précédent.")
        case .tab(9): return say("Last tab.", "Dernier onglet.")
        case .tab(let number): return say("Tab \(number).", "Onglet \(number).")
        case .newWindow: return say("Opened a new window.", "J’ai ouvert une nouvelle fenêtre.")
        case .newPrivateWindow: return say("Opened a private window.", "J’ai ouvert une fenêtre privée.")
        case .zoomIn: return say("Zoomed in.", "J’ai agrandi la page.")
        case .zoomOut: return say("Zoomed out.", "J’ai réduit la page.")
        case .zoomReset: return say("Back to normal size.", "Taille normale.")
        case .refresh: return say("Refreshed the page.", "J’ai actualisé la page.")
        case .back: return say("Went back.", "Page précédente.")
        case .forward: return say("Went forward.", "Page suivante.")
        case .scrollUp: return say("Scrolled up.", "J’ai défilé vers le haut.")
        case .scrollDown: return say("Scrolled down.", "J’ai défilé vers le bas.")
        case .pageUp: return say("Up a page.", "Une page plus haut.")
        case .pageDown: return say("Down a page.", "Une page plus bas.")
        case .top: return say("At the top.", "Tout en haut.")
        case .bottom: return say("At the bottom.", "Tout en bas.")
        case .copy: return say("Copied.", "Copié.")
        case .cut: return say("Cut.", "Coupé.")
        case .paste: return say("Pasted.", "Collé.")
        case .selectAll: return say("Selected everything.", "Tout est sélectionné.")
        case .undo:
            var line = say("Undid the last change.", "J’ai annulé la dernière modification.")
            line.severalTimes = say("Undid the last # changes.", "J’ai annulé les # dernières modifications.").text
            return line
        case .redo:
            var line = say("Redid the last change.", "J’ai rétabli la dernière modification.")
            line.severalTimes = say("Redid the last # changes.", "J’ai rétabli les # dernières modifications.").text
            return line
        // What comes of it is up to the app: it may ask for a name first.
        case .save: return say("Told \(app) to save.", "J’ai demandé à \(app) d’enregistrer.")
        case .find: return say("Opened Find in \(app).", "J’ai ouvert la recherche dans \(app).")
        case .print: return say("Opened the print window.", "J’ai ouvert la fenêtre d’impression.")
        }
    }

    private static func timer(_ timer: InstantTimer, _ detail: InstantDetail, _ language: InstantLanguage) -> InstantLine {
        let isFrench = language == .french
        switch timer {
        case .start(let seconds, let label):
            let length = time(seconds, language)
            guard !label.isEmpty else { return InstantLine(text: isFrench ? "Minuteur réglé sur \(length)." : "Timer set for \(length).") }
            let shown = HistoryWording.shortened(label, limit: 60)
            return InstantLine(text: isFrench ? "Rappel dans \(length)\u{00A0}: \(shown)." : "Reminder in \(length): \(shown).")
        case .cancel:
            guard case .count(let count) = detail, count > 1 else {
                return InstantLine(text: isFrench ? "J’ai annulé le minuteur." : "Canceled the timer.")
            }
            return InstantLine(text: isFrench ? "J’ai annulé \(count) minuteurs." : "Canceled \(count) timers.")
        }
    }

    /// “5 minutes”, “1 hour and 30 minutes”, “45 seconds”.
    static func time(_ seconds: Double, _ language: InstantLanguage) -> String {
        let isFrench = language == .french, whole = max(Int(seconds.rounded()), 0)
        let units: [(Int, String, String)] = [(whole / 3600, "hour", "heure"), (whole / 60 % 60, "minute", "minute"),
                                              (whole % 60, "second", "seconde")]
        let parts = units.filter { $0.0 > 0 }.map { count, english, french in
            isFrench ? "\(count) \(french)\(count > 1 ? "s" : "")" : "\(count) \(english)\(count == 1 ? "" : "s")"
        }
        guard parts.count > 1, let last = parts.last else { return parts.first ?? (isFrench ? "0 seconde" : "0 seconds") }
        return parts.dropLast().joined(separator: ", ") + (isFrench ? " et " : " and ") + last
    }

    private static func percent(_ level: Double, isFrench: Bool = false) -> String {
        "\(Int((min(max(level, 0), 1) * 100).rounded()))\(isFrench ? "\u{00A0}" : "")%"
    }

    // MARK: Several at once

    private static func listed(_ verb: InstantLine.Listed.Verb, _ name: String, _ language: InstantLanguage) -> InstantLine {
        InstantLine(text: sentence(verb, [name], language), listed: InstantLine.Listed(verb: verb, name: name))
    }

    private static func sentence(_ verb: InstantLine.Listed.Verb, _ names: [String], _ language: InstantLanguage) -> String {
        let isFrench = language == .french
        let list = names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + (isFrench ? " et " : " and ") + names[names.count - 1]
        // “Opened example.com.” is a sentence; a name that ends in a period of its own needs no second one.
        let end = list.hasSuffix(".") ? "" : "."
        switch verb {
        case .opened: return (isFrench ? "J’ai ouvert " : "Opened ") + list + end
        case .quit: return (isFrench ? "J’ai quitté " : "Quit ") + list + end
        case .hid: return (isFrench ? "J’ai masqué " : "Hid ") + list + end
        case .closed: return (isFrench ? "J’ai fermé " : "Closed ") + list + end
        }
    }

    /// What was done, in one go: “Opened Notes and Safari. Volume 30%.”
    static func text(_ lines: [InstantLine], _ language: InstantLanguage) -> String {
        var sentences: [String] = []
        var verb: InstantLine.Listed.Verb?
        var names: [String] = []
        func close() {
            if let verb { sentences.append(sentence(verb, names, language)) }
            (verb, names) = (nil, [])
        }
        for (index, line) in lines.enumerated() {
            guard let listed = line.listed else {
                close()
                guard let severalTimes = line.severalTimes else {
                    sentences.append(line.text)
                    continue
                }
                // Said once, with the last of them.
                if index + 1 < lines.count, lines[index + 1] == line { continue }
                let count = lines[...index].reversed().prefix { $0 == line }.count
                sentences.append(count > 1 ? severalTimes.replacingOccurrences(of: "#", with: "\(count)") : line.text)
                continue
            }
            if listed.verb != verb { close() }
            verb = listed.verb
            names.append(listed.name)
        }
        close()
        return sentences.joined(separator: " ")
    }

    // MARK: Not done

    static func text(for failure: InstantFailure, _ language: InstantLanguage) -> String {
        let isFrench = language == .french
        switch failure {
        case .offLimits(let app):
            return isFrench ? "\(app) est hors limites, alors Wingsuit n’y touche pas." : "\(app) is off limits, so Wingsuit leaves it alone."
        case .notOpen(let app): return isFrench ? "\(app) n’est pas ouvert." : "\(app) isn’t open."
        case .asksBeforeQuitting(let app):
            return isFrench ? "\(app) te demande quelque chose avant de quitter." : "\(app) is asking you something before it quits."
        case .takesLongToQuit(let app): return isFrench ? "\(app) prend son temps pour quitter." : "\(app) is taking a while to quit."
        case .didNotOpen(let app): return isFrench ? "Wingsuit n’a pas pu ouvrir \(app)." : "Wingsuit couldn’t open \(app)."
        case .wasNotLetOpen(let app): return isFrench ? "\(app) n’a pas été ouvert." : "\(app) wasn’t opened."
        case .noWindow(let app):
            return isFrench ? "Wingsuit n’a trouvé aucune fenêtre de \(app)." : "Wingsuit couldn’t find a window of \(app)’s."
        case .windowStays(let app):
            return isFrench ? "La fenêtre de \(app) n’a pas voulu bouger." : "\(app)’s window wouldn’t do that."
        case .oneDisplay: return isFrench ? "Il n’y a qu’un seul écran." : "There’s only one display."
        case .volumeIsFixed:
            return isFrench ? "Le volume de cette sortie ne se règle pas depuis le Mac." : "This output’s volume can’t be changed from your Mac."
        case .brightnessIsFixed:
            return isFrench ? "La luminosité de cet écran ne se règle pas depuis le Mac." : "This display’s brightness can’t be changed from your Mac."
        case .nothingPlaying: return isFrench ? "Rien ne joue en ce moment." : "Nothing is playing."
        case .nothingCopied: return isFrench ? "Rien n’était sélectionné." : "Nothing was selected."
        case .noTimer: return isFrench ? "Aucun minuteur n’est en marche." : "No timer is running."
        case .nothingToPutBack: return isFrench ? "Il n’y a plus rien à remettre comme avant." : "There’s nothing more to put back."
        case .notPutBack(let why): return back(why, language)
        case .asksBeforeClosing(let app):
            return isFrench ? "\(app) te demande quelque chose avant de fermer." : "\(app) is asking you something before it closes."
        case .takesLongToClose(let app): return isFrench ? "\(app) prend son temps pour fermer." : "\(app) is taking a while to close."
        case .noSuchModel(let model, let others):
            // It may be there all the same: Claude Code lists only some of the earlier ones, and runs others by their name.
            let isMissing = isFrench ? "\(model) n’est pas dans la liste de Claude Code" : "\(model) isn’t in Claude Code’s list"
            let there = Array(others.prefix(3))
            guard !model.contains("."), let last = there.last else {
                return isMissing + (isFrench ? ". Tu peux taper son nom sous «\u{00A0}Model\u{00A0}»." : ". You can type its name under Model.")
            }
            let list = others.count > there.count ? there.joined(separator: ", ") + (isFrench ? " et d’autres" : " and others")
                : there.count > 1 ? there.dropLast().joined(separator: ", ") + (isFrench ? " et " : " and ") + last : last
            return isMissing + (isFrench ? ", qui a \(list)." : ". It has \(list).")
        case .asksAboutCost(let model):
            return isFrench ? "\(model) peut coûter un supplément, alors Wingsuit doit d’abord te poser la question. Redemande-le quand Claude aura fini."
                : "\(model) may cost extra, so Wingsuit has to ask you first. Ask for it again once Claude is done."
        case .other: return isFrench ? "Ça n’a pas marché." : "That didn’t work."
        }
    }

    /// The button beside what didn't work, and what goes in the pill, which has no buttons.
    static let askClaude = "Ask Claude"
    static let askClaudeHelp = "Gives the request to Claude instead"

    // MARK: The pill

    /// How long the pill stays, in seconds: longer for more to read, and for an answer, which is all there is to see.
    static func pillSeconds(_ text: String, isAnswer: Bool) -> Double {
        let reading = 1.2 + Double(text.count) * 0.045
        return min(max(reading, 1.5), isAnswer ? 6 : 3)
    }

    // MARK: The history

    /// A line for the history, in the past tense, as for what Claude does; nil for what has none. Never the words that
    /// were searched for, nor the label of a timer: the request itself has them.
    static func historyLine(for command: InstantCommand, _ detail: InstantDetail) -> (text: String, symbol: String)? {
        let symbol = Self.symbol(for: command)
        switch command {
        case .answer, .wingsuit: return nil
        case .search(let search, _):
            return (search.engine.id == InstantEngine.directions.id ? "Opened directions" : "Searched \(search.engine.name)", symbol)
        case .timer(.start(let seconds, _)): return ("Set a timer for \(time(seconds, .english))", symbol)
        default:
            guard let line = line(for: command, detail, .english) else { return nil }
            return (line.text.hasSuffix(".") ? String(line.text.dropLast()) : line.text, symbol)
        }
    }

    static func symbol(for command: InstantCommand) -> String {
        switch command.kind {
        case .app, .window: return "macwindow"
        case .website: return "globe"
        case .search: return "magnifyingglass"
        case .folder: return "folder"
        case .settings: return "gearshape"
        case .sound: return "speaker.wave.2"
        case .media: return "playpause"
        case .brightness: return "sun.max"
        case .display: return "display"
        case .page: return "command"
        case .system: return "rectangle.3.group"
        case .answer: return "questionmark.bubble"
        case .timer: return "timer"
        case .wingsuit: return "bolt"
        case .puttingBack: return "arrow.uturn.backward"
        case .closing: return "xmark"
        }
    }

    // MARK: Examples

    /// Things to say, for Settings.
    struct Examples: Equatable, Identifiable {
        let title: String
        let symbol: String
        let phrases: [String]
        /// Only once something keeps timers.
        var needsTimers = false
        var id: String { title }
    }

    static let examples: [Examples] = [
        Examples(title: "Apps", symbol: "macwindow", phrases: ["Open Safari", "Switch to Notes", "Open Mail and Calendar", "Quit Spotify"]),
        Examples(title: "Websites and searches", symbol: "globe",
                 phrases: ["Go to YouTube", "Search for banana bread", "Look up the Moon on Wikipedia", "Directions to the airport"]),
        Examples(title: "Folders and settings", symbol: "folder", phrases: ["Open Downloads", "Open the Trash", "Open Wi-Fi settings"]),
        Examples(title: "Sound and music", symbol: "speaker.wave.2", phrases: ["Volume 40%", "Turn it down a bit", "Mute", "Next song", "Pause the music"]),
        Examples(title: "Screen", symbol: "sun.max", phrases: ["Brighter", "Turn on Dark Mode", "Take a screenshot", "Lock the screen"]),
        Examples(title: "Windows and pages", symbol: "rectangle.split.2x1",
                 phrases: ["Left half", "Full screen", "New tab", "Go back", "Scroll down", "Show the desktop"]),
        Examples(title: "Quick answers", symbol: "questionmark.bubble",
                 phrases: ["What time is it in Tokyo?", "What’s 15% of 80?", "5 miles in kilometers", "How long until Christmas?", "Flip a coin"]),
        Examples(title: "Timers", symbol: "timer", phrases: ["Set a timer for 5 minutes", "Remind me in 20 minutes to check the oven"], needsTimers: true),
        Examples(title: "Wingsuit itself", symbol: "bolt", phrases: ["Switch to Opus", "New conversation", "Open your settings", "Hide the chat"]),
    ]
}

// MARK: - What Claude is told

/// The last things done instantly, for Claude: it wasn't there, and “now close it” would mean nothing to it otherwise.
struct InstantNotes: Equatable {
    struct Thing: Equatable {
        var date: Date
        var request: String
        var outcome: String
        /// ⌘Z takes it back, as it does what was pasted. It can't turn Dark Mode off again.
        var isForUndoKey = false
        /// How things were before, or what was opened (`InstantAfterwards.note`), for “undo that” and “close it” that go to Claude.
        var more: String?
    }

    static let mostThings = 5
    /// Older than this, in seconds, it says nothing about what the user means now.
    static let longestAgo = 10.0 * 60

    private(set) var things: [Thing] = []

    mutating func add(request: String, outcome: String, at date: Date) {
        add(Thing(date: date, request: request, outcome: outcome))
    }

    mutating func add(_ thing: Thing) {
        things.append(thing)
        if things.count > Self.mostThings { things.removeFirst(things.count - Self.mostThings) }
    }

    /// Once Claude has been told, or has forgotten everything else as well.
    mutating func clear() { things = [] }

    static let tag = "[done instantly by Wingsuit, not by you:"

    /// The line for the next message; nil when nothing was done lately.
    func line(now: Date) -> String? {
        let recent = things.filter { (0..<Self.longestAgo).contains(now.timeIntervalSince($0.date)) }
        guard !recent.isEmpty else { return nil }
        let told = recent.map { "\"\(Self.oneLine($0.request, 160))\" - \(Self.oneLine($0.outcome, 240))\($0.more.map { " (" + Self.oneLine($0, 240) + ")" } ?? "")" }
        return "\(Self.tag) \(told.joined(separator: " | "))]"
    }

    /// On one line, and without square brackets, so nothing the user said can pass for one of Wingsuit's tags.
    private static func oneLine(_ text: String, _ limit: Int) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "\"", with: "”")
        return HistoryWording.shortened(flat, limit: limit)
    }
}
