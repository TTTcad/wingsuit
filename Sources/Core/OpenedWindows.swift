import CoreGraphics
import Foundation

// What “now close it” closes: the window or the tab that something Wingsuit opened itself came in, and never one that was there
// before. Whether that is plain is told by the windows the app had right before, and by whether the user has done anything there
// since. Where it isn't, it is for Claude, who can look and ask.
//
// Also a window that was moved, and goes back to where it was with “undo that”. All of it goes through `AppInterface`, so that the
// tests can do it in windows of their own.

// MARK: - What was opened

/// The windows of an app, as macOS lists them: those in the Dock and in other Spaces, too. The app itself isn't asked, so it takes no time.
struct AppWindows: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        /// macOS's own number for it.
        var number: UInt32
        /// Nil if macOS doesn't say.
        var title: String?
        var isOnScreen = true
        /// Large enough to be one people work in. Apps have many others that nobody ever sees.
        var isLarge = true

        init(number: UInt32, title: String? = nil, isOnScreen: Bool = true, isLarge: Bool = true) {
            (self.number, self.title, self.isOnScreen, self.isLarge) = (number, title, isOnScreen, isLarge)
        }

        /// `facts`: what macOS's list of windows says of it. Whatever layer it is in, it is one that is there: a film can float above all others.
        /// But in the layers above those that float, there are only things such as menus and what an app has in the menu bar.
        init?(_ facts: [String: Any]) {
            guard let number = (facts[kCGWindowNumber as String] as? Int).flatMap({ UInt32(exactly: $0) }) else { return nil }
            let frame = (facts[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            self.init(number: number, title: facts[kCGWindowName as String] as? String, isOnScreen: facts[kCGWindowIsOnscreen as String] as? Bool ?? false,
                      isLarge: (facts[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 && Self.isLarge(frame, layer: facts[kCGWindowLayer as String] as? Int ?? 0))
        }

        static func isLarge(_ frame: CGRect, layer: Int) -> Bool { frame.width > 100 && frame.height > 100 && (0...3).contains(layer) }
    }

    /// The app is open, with or without windows.
    var isOpen = false
    /// Nil if macOS doesn't tell.
    var list: [Window]? = []

    func window(_ number: UInt32) -> Window? { list?.first { $0.number == number } }

    /// Without those that Wingsuit has closed itself. Many apps keep a window they have closed, and show it again as they are opened: that
    /// is as good as a new one.
    func without(_ closed: Set<UInt32>) -> AppWindows {
        var others = self
        others.list?.removeAll { closed.contains($0.number) && !$0.isOnScreen }
        return others
    }
}

/// The window the user is in in an app, right now.
struct AppWindowInUse: Equatable, Sendable {
    var element: AppElement
    var number: UInt32
    /// As the app has it. macOS lists some browsers' windows under another one.
    var title = ""
    /// All the windows of the app, as macOS lists them now.
    var listed = AppWindows()
    /// One people work in, that can be closed, and isn't asking anything.
    var isOrdinary = true
    var hasSeveralTabs = false
    /// Other windows of the app that weren't there before.
    var othersNew = 0
    /// The large windows of the app on the screen just before it was asked for this one, front to back, by number.
    var inOrder: [UInt32] = []

    /// Whether it is still the one in use in its app, with `now` on the screen, front to back: none has come in front of it since. One that was
    /// there already may stay, such as a browser's question about a page, or its tools in full screen.
    func isStillInUse(_ now: [UInt32]) -> Bool {
        guard let place = now.firstIndex(of: number), let was = inOrder.firstIndex(of: number) else { return false }
        return Set(now[..<place]).isSubset(of: inOrder[..<was])
    }
}

/// Something that was opened at once, and what was there right before.
struct InstantOpened: Equatable {
    enum Thing: Equatable {
        case app
        /// A page in a browser. `name`: of the site; nil for a search. `signs`: what its title has in it, as far as anyone can tell beforehand.
        case page(name: String?, signs: [String])
        case folder(InstantFolder)
        case settings
    }

    var thing: Thing
    /// The app it is in.
    var app: InstantApp
    var before: AppWindows
    /// When it began to open.
    var at: Date
    /// The window that came with it, by number: the only new one there was before the user did anything by hand. Nil as long as that isn't known.
    private(set) var cameIn: UInt32?

    /// A window means the page only once this many seconds have gone by. Sooner, it may still show the user's own page, which has just changed its
    /// title by itself, as a mailbox does, or be one that the browser is only putting back.
    static let secondsToLoad = 1.0

    init(_ thing: Thing, in app: InstantApp, before: AppWindows, at: Date) {
        (self.thing, self.app, self.before, self.at) = (thing, app, before, at)
    }

    /// What `command` opens in `app`; nil if it opens nothing that can be closed.
    init?(_ command: InstantCommand, in app: InstantApp, before: AppWindows, at: Date) {
        switch command {
        case .app(.open, _), .browser: self.init(.app, in: app, before: before, at: at)
        case .website(let site, _):
            // “docs.google.com” is “google”, and “bbc.co.uk” is “bbc”.
            let host = (site.url?.host ?? "").split(separator: ".").map(String.init).filter { $0 != "www" }
            let label = host.dropLast().last { $0.count > 3 } ?? host.first
            self.init(.page(name: site.name, signs: [site.name, label].compactMap { $0 }), in: app, before: before, at: at)
        case .search(let search, _): self.init(.page(name: nil, signs: [search.words]), in: app, before: before, at: at)
        case .folder(let folder): self.init(Thing.folder(folder), in: app, before: before, at: at)
        case .settingsPage: self.init(.settings, in: app, before: before, at: at)
        default: return nil
        }
    }

    // MARK: Whether it is plain what “it” is

    enum Way: Equatable {
        /// The window that came with it.
        case window
        /// The tab the page is in, which is the one that shows.
        case tab
    }

    enum Meaning: Equatable {
        case plain(Way)
        /// It may only be on its way.
        case notYet
        /// It isn't clear, or it is a window of the user's: Claude looks.
        case unclear
    }

    private var isInBrowser: Bool { InstantBrowsers.isBrowser(app.bundleID) || InstantBrowsers.isWebApp(app.bundleID) }
    private var hadWindows: Bool { before.list?.contains(where: \.isLarge) ?? true }

    /// Whether it matters how many tabs its window has. A page is closed as a tab anyway.
    var countsTabs: Bool { if case .page = thing { return false } else { return true } }

    /// Whether it may be, as far as can be told without asking the app. `hasWorked`: the user has clicked or pressed a key in some app since.
    func mayBePlain(hasWorked: Bool) -> Bool {
        guard let windows = before.list else { return false }
        if case .page = thing { return !hasWorked }
        // Whoever has used a browser since has gone to pages of their own in it. In another app, it has to be the very window that came.
        if hasWorked, isInBrowser || hadWindows || cameIn == nil { return false }
        switch thing {
        // With windows of the user's on the screen, it only came to the front.
        case .app, .settings: return !windows.contains { $0.isOnScreen && $0.isLarge }
        case .folder, .page: return true
        }
    }

    /// Whether it helps to know which window comes with it, and that isn't known yet.
    var looksForWindow: Bool {
        if case .page = thing { return false }
        return cameIn == nil && !isInBrowser && !hadWindows
    }

    /// `windows`: those of its app a moment later, as long as the user has done nothing by hand.
    mutating func look(at windows: AppWindows) {
        let new = (windows.list ?? []).filter { $0.isOnScreen && $0.isLarge && before.window($0.number) == nil }
        if new.count == 1 { cameIn = new[0].number }
    }

    /// What closes it, with `window` in use in the app that is in front. `seconds`: since it began to open.
    func meaning(of window: AppWindowInUse?, hasWorked: Bool, seconds: Double) -> Meaning {
        guard mayBePlain(hasWorked: hasWorked) else { return .unclear }
        guard let window, window.isOrdinary else { return .notYet }
        let old = before.window(window.number)
        if case .page(_, let signs) = thing {
            guard let old else {
                // A browser that was only just started may show the pages of last time first.
                return seconds >= Self.secondsToLoad && (before.isOpen || Self.shows(signs, window.title, in: app.name)) ? .plain(.tab) : .notYet
            }
            // In a window that was there, the page has a tab of its own. It is there once the window has another title.
            guard let was = old.title, let title = window.listed.window(old.number)?.title else { return .unclear }
            // It came in one that was on the screen. The user may have gone to another Space since, which no click or key tells.
            guard old.isOnScreen || before.list?.contains(where: { $0.isOnScreen && $0.isLarge }) == false else { return .unclear }
            guard title != was, seconds >= Self.secondsToLoad else { return .notYet }
            let isNamed = Self.shows(signs, title, in: app.name) && !Self.shows(signs, was, in: app.name)
            guard isNamed || onlyThisChanged(window, signs) else { return .unclear }
            return isNamed || Self.isOther(title, than: was) ? .plain(.tab) : .notYet
        }
        guard old == nil, window.othersNew == 0, !window.hasSeveralTabs, !hasWorked || window.number == cameIn else { return .unclear }
        return .plain(.window)
    }

    /// Whether a page can have come in no other window than `window`, which was there: all others are as they were, there is no new one, and none
    /// of them was at such a page already, whose title would be the same then.
    private func onlyThisChanged(_ window: AppWindowInUse, _ signs: [String]) -> Bool {
        let others = (window.listed.list ?? []).filter { $0.isLarge && $0.number != window.number }
        return others.allSatisfy { other in
            before.window(other.number).map { $0.title == other.title && !Self.shows(signs, $0.title ?? "", in: app.name) } ?? false
        }
    }

    /// Whether a title is another page's. One that only counts on is the same page's: “Inbox (3)” and “Inbox (4)”, or “(1) Chat” and “Chat”.
    static func isOther(_ title: String, than was: String) -> Bool { title.filter(\.isLetter) != was.filter(\.isLetter) }

    /// Whether the title of a window has one of `signs` in it. The name of the browser, which some put there as well, is none: “Inbox - Google Chrome”.
    static func shows(_ signs: [String], _ title: String, in browser: String) -> Bool {
        var words = InstantText.words(of: title).map(\.key)
        let name = InstantText.words(of: browser).map(\.key)
        while !name.isEmpty, let start = words.indices.first(where: { words[$0...].starts(with: name) }) { words.removeSubrange(start..<(start + name.count)) }
        let title = InstantNames.squashed(words)
        return signs.map(InstantNames.squashed).contains { $0.count >= 3 && title.contains($0) }
    }

    // MARK: What Claude is told

    /// What there is to it besides “Opened Safari.”, should the user want it closed after all.
    var note: String {
        switch thing {
        case .app:
            if !before.isOpen { return "\(app.name) wasn't open before." }
            return before.list?.contains { $0.isOnScreen && $0.isLarge } == false ? "\(app.name) was open already, with no window on the screen."
                : "\(app.name) was open already, with windows of the user's: this brought them to the front, and opened no other."
        case .page:
            if !before.isOpen { return "\(app.name) wasn't open before." }
            return hadWindows ? "The page has a tab of its own in \(app.name), beside what the user had open there."
                : "\(app.name) had no window open before."
        case .folder: return "It has a Finder window of its own, unless one showed that folder already."
        case .settings: return before.isOpen && hadWindows ? "\(app.name) was open already, at another page." : "\(app.name) wasn't open before."
        }
    }
}

// MARK: - Looking, and closing

enum InstantClosing: Equatable {
    case closed
    /// The app asks something first, such as whether to save a document.
    case asks
    /// Nothing could be done to close it.
    case stays
    /// It was told to close, and is still there. It may well close yet.
    case takesLong
}

extension AppInterface {
    /// How long a tab gets to close, or to ask something first, in seconds; and a window, whose app may have to save what is in it.
    private static let closingTakes = 1.5
    private static let closingWindowTakes = 4.0
    /// How long finding out how many tabs there are may take, and in how many elements.
    private static let countingTakes = 1.0
    private static let mostCounted = 300

    /// The window the user is in in this app. `before`: the app's windows by number, before something was opened. `countsTabs`: whether to
    /// find out how many tabs it has, which takes a moment. `number`: what macOS knows a window by.
    func windowInUse(besides before: Set<UInt32>, countsTabs: Bool, number: (AppElement) -> UInt32?) -> AppWindowInUse? {
        guard let window = WindowInUse.now(self), let itsNumber = number(window),
              let facts = try? values(window, [.role, .subrole, .title, .closeButton, .isMinimized]).get(), facts[.role]?.text == "AXWindow" else { return nil }
        let isOrdinary = facts[.subrole]?.text == "AXStandardWindow" && facts[.closeButton]?.element != nil && facts[.isMinimized]?.flag != true && !asks(on: window)
        // Without an answer, nobody knows what else there is.
        guard let all = value(app, .windows)?.elements else { return nil }
        var othersNew = 0
        for other in all where other != window {
            let kind = values(other, [.subrole])
            if case .failure(.noAnswer) = kind { return nil }
            if (try? kind.get())?[.subrole]?.text == "AXStandardWindow", let its = number(other), !before.contains(its) { othersNew += 1 }
        }
        return AppWindowInUse(element: window, number: itsNumber, title: facts[.title]?.text ?? "", isOrdinary: isOrdinary,
                              hasSeveralTabs: countsTabs && hasSeveralTabs(window), othersNew: othersNew)
    }

    /// Whether a sheet hangs on a window: it asks something.
    private func asks(on window: AppElement) -> Bool {
        (value(window, .children)?.elements ?? []).contains { value($0, .role)?.text == "AXSheet" }
    }

    /// Whether a window has more than one tab: closing it would close what is in the others. Looks at the window itself, and at no page or
    /// list in it. Where that can't be told, as the app doesn't answer or there is no end to it, it may have.
    func hasSeveralTabs(_ window: AppElement) -> Bool {
        let inside: Set<String> = ["AXWebArea", "AXScrollArea", "AXTable", "AXOutline", "AXList", "AXBrowser", "AXTextArea", "AXMenuButton", "AXButton", "AXTextField", "AXStaticText"]
        let deadline = ProcessInfo.processInfo.systemUptime + Self.countingTakes
        /// Nil if there is no telling.
        func facts(_ element: AppElement, _ names: [ElementAttribute]) -> Values? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            switch values(element, names) {
            case .success(let facts): return facts
            case .failure(let trouble): return trouble == .noAnswer ? nil : [:]
            }
        }
        var waiting = [window], looked = 0
        while !waiting.isEmpty {
            guard looked < Self.mostCounted, let its = facts(waiting.removeFirst(), [.role, .children]) else { return true }
            looked += 1
            let isTabs = its[.role]?.text == "AXTabGroup"
            var tabs = 0
            for child in its[.children]?.elements ?? [] {
                guard let kind = facts(child, [.role, .subrole]) else { return true }
                let isTab = kind[.subrole]?.text == "AXTabButton"
                if isTab || (isTabs && kind[.role]?.text == "AXRadioButton") { tabs += 1 }
                if tabs > 1 { return true }
                if !isTab, !inside.contains(kind[.role]?.text ?? "") { waiting.append(child) }
            }
        }
        return false
    }

    /// Closes a window as its red button does, so that the app asks what it has to. `isRunning`: whether the app still is; some quit with
    /// their last window.
    func close(_ window: AppElement, isRunning: () -> Bool = { true }) -> InstantClosing {
        guard let button = value(window, .closeButton)?.element else { return .stays }
        let dialogs = self.dialogs
        // Without an answer, it may well be at it.
        if let trouble = perform(button, .press), trouble != .noAnswer { return trouble == .gone ? .closed : .stays }
        return closing(of: window, besides: dialogs, within: Self.closingWindowTakes) { !isRunning() || isClosed(window) } ?? .takesLong
    }

    /// What comes of closing something in a window: it is gone, as `isGone` tells, or the app asks something. Nil if neither comes about.
    /// `dialogs`: those that were there before.
    func closing(of window: AppElement, besides dialogs: Set<AppElement>, within seconds: Double = closingTakes, isGone: () -> Bool) -> InstantClosing? {
        var asks = false
        let isOver = waits(seconds) {
            if isGone() { return true }
            asks = self.asks(on: window) || !self.dialogs.subtracting(dialogs).isEmpty
            return asks
        }
        return asks ? .asks : isOver ? .closed : nil
    }

    /// Whether a window is gone, or the app with it. An app may keep the window, and no longer list it.
    func isClosed(_ window: AppElement) -> Bool {
        switch values(app, [.windows]) {
        case .success(let facts): return !(facts[.windows]?.elements ?? []).contains(window)
        case .failure(let trouble): return trouble == .gone
        }
    }

    /// The app's dialogs that are windows of their own.
    var dialogs: Set<AppElement> {
        Set((value(app, .windows)?.elements ?? []).filter { window in
            guard let facts = try? values(window, [.subrole, .isModal]).get() else { return false }
            return facts[.isModal]?.flag == true || ["AXDialog", "AXSystemDialog"].contains(facts[.subrole]?.text ?? "")
        })
    }
}

// MARK: - Where a window was

/// Where a window is, and how.
struct WindowState: Equatable, Sendable {
    var frame: CGRect
    var isMinimized = false
    var isFullScreen = false

    init(frame: CGRect, isMinimized: Bool = false, isFullScreen: Bool = false) {
        (self.frame, self.isMinimized, self.isFullScreen) = (frame, isMinimized, isFullScreen)
    }

    init?(of window: AppElement, _ ui: AppInterface) {
        guard let facts = try? ui.values(window, [.position, .size, .isMinimized, .isFullScreen]).get(), let frame = AppInterface.frame(facts) else { return nil }
        self.init(frame: frame, isMinimized: facts[.isMinimized]?.flag ?? false, isFullScreen: facts[.isFullScreen]?.flag ?? false)
    }

    /// Whether it is in the same place. In the Dock and in full screen, how large it is says nothing. Some windows take steps as they grow.
    func isAbout(_ other: WindowState) -> Bool {
        guard isMinimized == other.isMinimized, isFullScreen == other.isFullScreen else { return false }
        return isMinimized || isFullScreen || [frame.minX - other.frame.minX, frame.minY - other.frame.minY, frame.width - other.frame.width,
                                               frame.height - other.frame.height].allSatisfy { abs($0) < 6 }
    }
}

/// A window that was moved, put into the Dock, or in or out of full screen.
struct WindowChange: Equatable, Sendable {
    var processID: pid_t
    var bundleID: String
    /// The name of its app.
    var app: String
    var window: AppElement
    var before: WindowState
    var after: WindowState
}

enum WindowPutBack: Equatable {
    case back
    /// It isn't where it was put any more: the user has moved it since.
    case changedSince
    case gone
    case failed
}

extension AppInterface {
    /// Going in or out of full screen takes macOS about this long at most, in seconds; the way out of the Dock less.
    private static let fullScreenTakes = 2.0
    private static let outOfDockTakes = 1.0

    /// Puts a window back where it was, if it is still where it was put.
    func putBack(_ change: WindowChange) -> WindowPutBack {
        let window = change.window, before = change.before
        guard var now = WindowState(of: window, self) else { return isThere(window) ? .failed : .gone }
        guard !isClosed(window) else { return .gone }
        // Back into full screen, no place is lost. The one it had right after leaving that may be one it only came through.
        let isAsLeft = before.isFullScreen ? now.isMinimized == change.after.isMinimized && now.isFullScreen == change.after.isFullScreen : now.isAbout(change.after)
        guard isAsLeft else { return .changedSince }
        if now.isMinimized, !before.isMinimized {
            guard set(window, .isMinimized, .flag(false)) == nil,
                  waits(Self.outOfDockTakes, until: { value(window, .isMinimized)?.flag != true }) else { return .failed }
        }
        now = WindowState(of: window, self) ?? now
        if now.isFullScreen != before.isFullScreen {
            guard set(window, .isFullScreen, .flag(before.isFullScreen)) == nil,
                  waits(Self.fullScreenTakes, until: { value(window, .isFullScreen)?.flag == before.isFullScreen }) else { return .failed }
            // It is still on its way back to its place.
            if !before.isFullScreen, !isOwnProcess { Thread.sleep(forTimeInterval: 0.15) }
            now = WindowState(of: window, self) ?? now
        }
        guard !before.isFullScreen else { return .back }
        if now.frame != before.frame { move(window, to: before.frame) }
        return WindowState(of: window, self)?.isAbout(before) == true ? .back : .failed
    }

    /// Its size first, then its place, and its size again: a window goes nowhere it doesn't fit.
    private func move(_ window: AppElement, to frame: CGRect) {
        // With this on, as for a screen reader, some apps move their windows slowly, and end up somewhere else.
        let isEnhanced = value(app, .enhancedInterface)?.flag == true
        if isEnhanced { _ = set(app, .enhancedInterface, .flag(false)) }
        defer { if isEnhanced { _ = set(app, .enhancedInterface, .flag(true)) } }
        _ = set(window, .size, .size(frame.size))
        _ = set(window, .position, .point(frame.origin))
        _ = set(window, .size, .size(frame.size))
    }
}
