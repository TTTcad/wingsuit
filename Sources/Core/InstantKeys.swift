import Foundation

// How instant commands reach the app in front: which shortcut does what in which app, and when a media key does what was
// asked. Where a shortcut means something else, as ⌘R replies in Mail and ⌘T shows the fonts in TextEdit, the request is
// for Claude, who looks first.

/// A shortcut to press, and how often.
struct InstantKeys: Equatable {
    /// As `KeyCombo` reads it, such as “cmd+shift+t”.
    var combo: String
    /// Pressed instead on a keyboard that can't type the first one's character.
    var otherwise: String?
    var times = 1

    init(_ combo: String, otherwise: String? = nil, times: Int = 1) {
        self.combo = combo
        self.otherwise = otherwise
        self.times = times
    }

    /// The keys that do `action` in the app `bundleID`; nil where nothing is known to. Scrolling has keys only for whole
    /// pages and the ends: the rest is done with the wheel (see `InstantScroll`).
    static func forPage(_ action: InstantPageAction, in bundleID: String) -> InstantKeys? {
        let app = Family(bundleID)
        if let actions = exceptions[bundleID.lowercased()], actions.contains(action) { return nil }
        switch action {
        case .newTab: return [.browser, .finder, .terminal].contains(app) ? InstantKeys("cmd+t") : nil
        case .closeTab: return [.browser, .finder, .terminal, .codeEditor].contains(app) ? InstantKeys("cmd+w") : nil
        case .reopenTab: return app == .browser || opensLikeVSCode(bundleID) ? InstantKeys("cmd+shift+t") : nil
        case .nextTab: return tabKeys(app, bundleID, next: true)
        case .previousTab: return tabKeys(app, bundleID, next: false)
        case .tab(let number): return app == .browser && (1...9).contains(number) ? InstantKeys("cmd+\(number)") : nil
        case .newWindow:
            if opensLikeVSCode(bundleID) { return InstantKeys("cmd+shift+n") }
            return [.browser, .finder, .terminal].contains(app) ? InstantKeys("cmd+n") : nil
        case .newPrivateWindow:
            guard app == .browser else { return nil }
            return InstantKeys(isFirefox(bundleID) ? "cmd+shift+p" : "cmd+shift+n")
        case .zoomIn(let amount): return zooms(app, bundleID) ? InstantKeys("cmd+plus", times: steps(amount)) : nil
        case .zoomOut(let amount): return zooms(app, bundleID) ? InstantKeys("cmd+minus", times: steps(amount)) : nil
        case .zoomReset: return zooms(app, bundleID) ? InstantKeys("cmd+0") : nil
        case .refresh: return app == .browser ? InstantKeys("cmd+r") : nil
        case .back:
            if app == .browser { return InstantKeys("cmd+[", otherwise: "cmd+left") }
            return app == .finder ? InstantKeys("cmd+[") : nil
        case .forward:
            if app == .browser { return InstantKeys("cmd+]", otherwise: "cmd+right") }
            return app == .finder ? InstantKeys("cmd+]") : nil
        case .scrollUp, .scrollDown: return nil
        case .pageUp: return InstantKeys("page_up")
        case .pageDown: return InstantKeys("page_down")
        case .top: return InstantKeys(endKey(app, bundleID, top: true))
        case .bottom: return InstantKeys(endKey(app, bundleID, top: false))
        case .copy: return InstantKeys("cmd+c")
        // The Finder doesn't cut files, it moves them on pasting.
        case .cut: return app == .finder ? nil : InstantKeys("cmd+x")
        case .paste: return InstantKeys("cmd+v")
        case .selectAll: return InstantKeys("cmd+a")
        case .undo: return InstantKeys("cmd+z")
        case .redo: return InstantKeys(app == .office ? "cmd+y" : "cmd+shift+z")
        case .save: return InstantKeys("cmd+s")
        case .find: return InstantKeys("cmd+f")
        // Code editors open files with it.
        case .print: return app == .codeEditor && !isXcode(bundleID) ? nil : InstantKeys("cmd+p")
        }
    }

    /// Apps that do something else with shortcuts that mean the same nearly everywhere: ⌘P plays the game in Unity, and ⌘A
    /// applies a change in Blender.
    private static let exceptions: [String: [InstantPageAction]] = [
        "org.blenderfoundation.blender": [.selectAll, .find, .print, .cut], "com.unity3d.unityeditor5.x": [.print, .find],
        "org.godotengine.godot": [.print],
        "com.epicgames.unrealeditor": [.print, .find], "com.roblox.robloxstudio": [.print], "com.adobe.photoshop": [.find],
        "com.adobe.illustrator": [.find],
        "com.adobe.aftereffects": [.find, .print], "com.adobe.premierepro": [.print], "com.apple.finalcut": [.print],
        "com.apple.logic10": [.print], "com.figma.desktop": [.print],
        "com.obsproject.obs-studio": [.print, .find],
    ]

    // MARK: Kinds of apps

    /// Apps whose shortcuts go together.
    enum Family: Equatable {
        case browser, finder, terminal, codeEditor, office
        /// Apps whose windows are web pages: ⌘+ makes everything in them larger.
        case webPage
        case other

        init(_ bundleID: String) {
            let id = bundleID.lowercased()
            if InstantBrowsers.isBrowser(id) { self = .browser }
            else if id == InstantApp.finderID { self = .finder }
            else if Self.terminals.contains(id) { self = .terminal }
            else if Self.codeEditors.contains(id) || InstantKeys.isJetBrains(id) { self = .codeEditor }
            else if Self.officeApps.contains(id) { self = .office }
            else if Self.webPages.contains(id) || InstantBrowsers.isWebApp(id) { self = .webPage }
            else { self = .other }
        }

        private static let terminals: Set<String> = [
            "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
            "co.zeit.hyper",
        ]
        private static let codeEditors: Set<String> = [
            "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
            "com.exafunction.windsurf", "com.apple.dt.xcode",
            "com.google.antigravity", "com.sublimetext.4", "com.sublimetext.3", "dev.zed.zed", "com.panic.nova",
        ]
        private static let officeApps: Set<String> = [
            "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint", "com.microsoft.onenote.mac",
        ]
        private static let webPages: Set<String> = [
            "com.tinyspeck.slackmacgap", "com.hnc.discord", "notion.id", "com.spotify.client", "md.obsidian",
            "com.microsoft.teams2", "com.microsoft.teams", "com.figma.desktop",
            "com.anthropic.claudefordesktop", "com.openai.chat", "com.linear", "com.electron.asana", "com.apple.appstore",
        ]
    }

    private static func isFirefox(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id.hasPrefix("org.mozilla.") || ["app.zen-browser.zen", "io.gitlab.librewolf-community", "org.waterfoxproject.waterfox",
                                                "org.torproject.torbrowser"].contains(id)
    }

    private static func isXcode(_ bundleID: String) -> Bool { bundleID.lowercased() == "com.apple.dt.xcode" }

    /// Code editors, and apps for running commands.
    static func isForCode(_ bundleID: String) -> Bool { [.codeEditor, .terminal].contains(Family(bundleID)) }

    /// JetBrains' code editors, and Android Studio, which is made of theirs.
    private static func isJetBrains(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id.hasPrefix("com.jetbrains.") || id == "com.google.android.studio"
    }

    /// Code editors where ⇧⌘N opens a window and ⇧⌘T the tab closed last. In JetBrains' and in Android Studio the first makes a
    /// scratch file, and the second goes to a test.
    private static func opensLikeVSCode(_ bundleID: String) -> Bool {
        ["com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf",
         "com.google.antigravity", "com.sublimetext.4", "com.sublimetext.3", "dev.zed.zed"].contains(bundleID.lowercased())
    }

    /// Where ⌘+ and ⌘- make a page larger and smaller.
    private static func zooms(_ app: Family, _ bundleID: String) -> Bool {
        switch app {
        case .browser, .terminal, .webPage: return true
        case .codeEditor: return !isJetBrains(bundleID)    // there, ⌘+ and ⌘- unfold and fold the code
        case .finder, .office: return false
        case .other:
            return ["com.apple.preview", "com.apple.mail", "com.apple.maps", "com.apple.photos", "com.adobe.reader", "com.adobe.acrobat.pro"]
                .contains(bundleID.lowercased())
        }
    }

    private static func steps(_ amount: InstantAmount) -> Int {
        switch amount {
        case .bit: return 1
        case .normal: return 2
        case .lot: return 4
        case .percent: return 1
        }
    }

    /// Home and End show the start and the end, and leave the cursor where it is; where they only go along the line, the
    /// shortcut that takes the cursor there.
    private static func endKey(_ app: Family, _ bundleID: String, top: Bool) -> String {
        switch app {
        case .office, .terminal: return top ? "cmd+home" : "cmd+end"
        case .codeEditor:
            if isJetBrains(bundleID) { return top ? "cmd+home" : "cmd+end" }
            return top ? "cmd+up" : "cmd+down"
        default: return top ? "home" : "end"
        }
    }

    private static func tabKeys(_ app: Family, _ bundleID: String, next: Bool) -> InstantKeys? {
        let id = bundleID.lowercased()
        switch app {
        case .browser:
            // In Firefox and Arc, ⌃⇥ goes back and forth between the tabs used last.
            if id == "company.thebrowser.browser" || id == "company.thebrowser.dia" { return InstantKeys(next ? "cmd+alt+down" : "cmd+alt+up") }
            if id == "com.apple.safari" || id == "com.apple.safaritechnologypreview" { return InstantKeys(next ? "ctrl+tab" : "ctrl+shift+tab") }
            return InstantKeys(next ? "cmd+alt+right" : "cmd+alt+left")
        case .finder: return InstantKeys(next ? "ctrl+tab" : "ctrl+shift+tab")
        case .terminal: return id == "com.apple.terminal" ? InstantKeys(next ? "ctrl+tab" : "ctrl+shift+tab") : nil
        default: return nil
        }
    }
}

/// Scrolling by a command, in turns of the wheel of three lines each.
enum InstantScroll {
    static func turns(_ amount: InstantAmount) -> Int {
        switch amount {
        case .bit: return 2
        case .normal: return 5
        case .lot: return 12
        case .percent: return 5
        }
    }

    /// Without the pointer over the window, whole pages are scrolled with the keyboard instead: the pointer is the user's.
    static func pages(_ amount: InstantAmount) -> Int { amount == .lot ? 3 : 1 }
}

/// Whether pressing a media key does what was asked. The Mac has one key for play and pause: pressed while nothing plays,
/// “pause” would start the music, and with no player open, macOS opens Music.
enum InstantMediaRules {
    enum Key: Equatable { case playPause, next, previous }

    enum Step: Equatable {
        case press(Key)
        /// It is that way already.
        case nothingToDo
        case nothingPlaying
        /// Not sure enough: Claude has a look.
        case forClaude
    }

    /// What makes sound at the moment, and what could.
    struct Scene: Equatable {
        /// The apps that play something, by identifier. Not those that also listen: that is a call.
        var playing: [String] = []
        /// An app that plays music or video is open.
        var playerIsOpen = false
        /// How long ago Wingsuit paused something, in seconds, if nothing has been played since.
        var pausedAgo: Double?
        /// The app in front has a “next” of its own, such as the next slide.
        var frontAppGoesOn = false
    }

    /// An app that has just been paused may go on for a moment, in silence.
    static let fadesOut = 4.0
    /// What was paused longer ago than this may have been closed since.
    static let remembersPause = 30.0 * 60

    static func step(for media: InstantMedia, in scene: Scene) -> Step {
        let wasJustPaused = scene.pausedAgo.map { $0 < fadesOut } ?? false
        let isPaused = scene.pausedAgo.map { $0 < remembersPause } ?? false
        let playing = wasJustPaused ? [] : scene.playing
        let playerPlays = playing.contains { InstantMediaApps.isPlayer(owner(of: $0)) }
        let somethingPlays = playerPlays || playing.contains(where: playsVideo)
        switch media {
        case .play:
            if playerPlays { return .nothingToDo }
            // A video plays, and the key would pause it: which of the two is meant?
            if somethingPlays { return .forClaude }
            return isPaused || scene.playerIsOpen ? .press(.playPause) : .forClaude
        case .playVideo:
            // The key starts what was paused last, or else whatever the music player has: only the first is the video.
            if somethingPlays { return playerPlays ? .forClaude : .nothingToDo }
            return isPaused ? .press(.playPause) : .forClaude
        case .pause:
            if wasJustPaused { return .nothingToDo }
            if somethingPlays { return .press(.playPause) }
            // Something else makes sound, such as a game: the key wouldn't stop that.
            return playing.isEmpty ? .nothingPlaying : .forClaude
        case .pauseIfPlaying: return somethingPlays ? .press(.playPause) : .forClaude
        case .next, .previous:
            guard somethingPlays || isPaused || scene.playerIsOpen else { return .forClaude }
            return .press(media == .next ? .next : .previous)
        case .nextIfPlaying, .previousIfPlaying:
            guard playerPlays, !scene.frontAppGoesOn else { return .forClaude }
            return .press(media == .nextIfPlaying ? .next : .previous)
        }
    }

    /// The app a sound comes from: “com.spotify.client.helper” is a part of Spotify.
    static func owner(of bundleID: String) -> String {
        let id = bundleID.lowercased()
        return InstantMediaApps.all.first { id == $0 || id.hasPrefix($0 + ".") } ?? id
    }

    /// Whether a sound comes from a web browser, or from the part of macOS that plays the videos of web pages.
    static func playsVideo(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id == "com.apple.webkit.gpu" || InstantBrowsers.all.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// Parts of macOS that hold the speakers without playing anything the user put on.
    static func isPartOfMacOS(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id.isEmpty || ["com.apple.corespeech", "com.apple.systemsoundserverd", "com.apple.audio.coreaudiod",
                              "com.apple.controlcenter", "com.apple.notificationcenterui",
                              "com.apple.assistantd", "com.apple.siri", "com.apple.siriactionsd", "com.apple.powerchime",
                              "com.apple.loginwindow", "com.apple.accessibility.heard",
                              "com.apple.universalaccessd", "com.apple.voiceover"].contains(id)
    }

    /// Where “next” may well be about what is in front: the next slide, picture or page.
    static func hasNextOfItsOwn(_ bundleID: String) -> Bool {
        ["com.apple.iwork.keynote", "com.microsoft.powerpoint", "com.apple.preview", "com.apple.photos", "com.apple.ibooksx",
         "com.adobe.reader", "com.adobe.acrobat.pro",
         "com.apple.quicklookuiservice"].contains(bundleID.lowercased()) || InstantBrowsers.isBrowser(bundleID) || InstantBrowsers.isWebApp(bundleID)
    }
}
