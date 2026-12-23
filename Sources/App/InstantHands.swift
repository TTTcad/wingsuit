import AppKit

// What instant commands do on the Mac, one small thing at a time. Everything goes through `InstantHands`: the app has
// the real ones (InstantMacHands.swift), and in the self-test's safe mode a stand-in takes their place, which touches
// nothing and keeps track of what it was asked.

/// The app in front, never Wingsuit itself.
struct InstantFrontApp: Equatable {
    var bundleID: String
    var name: String
    var processID: pid_t
}

enum InstantQuitOutcome: Equatable {
    case quit
    /// It asks something first, such as whether to save a document.
    case asks
    case notOpen
    /// It didn't quit in time, without asking anything that Wingsuit can see.
    case takesLong
}

enum InstantWindowOutcome: Equatable {
    case done
    case noWindow
    /// The app keeps its window the way it is.
    case stays
    case oneDisplay
}

/// Whether something was done. Some things are better left to Claude, once it turns out how things are.
enum InstantTry: Equatable {
    case done, failed, forClaude
}

@MainActor
protocol InstantHands: AnyObject {
    /// Gets ready what takes a moment the first time, without holding anything up.
    func prepare()

    // MARK: Apps
    var appInFront: InstantFrontApp? { get }
    func isOpen(_ bundleID: String) -> Bool
    func isInstalled(_ bundleID: String) -> Bool
    /// Opens an app, or brings it to the front. Returns once macOS has opened it.
    func open(_ app: InstantApp) async -> InstantOpening
    /// Asks an app to quit, as its menu does.
    func quit(_ bundleID: String) async -> InstantQuitOutcome
    func hide(_ bundleID: String) -> Bool
    func hideOthers(than app: InstantFrontApp) -> Bool
    /// The apps that aren't hidden, by identifier, of those with an icon in the Dock.
    var appsShowing: Set<String> { get }
    /// Shows apps again that were hidden. `inFront`: it is one that was in front. False if none of them is open any more.
    func showAgain(_ bundleIDs: [String], inFront: Bool) async -> Bool

    // MARK: Pages and folders
    /// The browser the user has chosen in macOS.
    var usualBrowser: InstantApp? { get }
    /// Opens an address in `browser`, or in whatever app macOS opens it with.
    func open(_ address: URL, in browser: InstantApp?) async -> Bool
    func show(_ folder: InstantFolder) async -> Bool

    // MARK: Sound
    /// Nil if the sound goes somewhere whose volume the Mac doesn't set, such as many televisions.
    func volume() async -> InstantVolume?
    func setVolume(_ level: Double) async -> Bool
    func setMuted(_ on: Bool) async -> Bool
    /// Puts the volume back as it was, all at once: what was off isn't heard in between.
    func putBack(_ volume: InstantVolume) async -> Bool
    /// The apps that play something, by identifier, without those that also listen to the microphone: those are in a call.
    /// Nil if macOS doesn't tell.
    func appsPlaying() async -> [String]?
    /// Whether an app that plays music or video is open.
    var playerIsOpen: Bool { get }
    func press(_ key: InstantMediaRules.Key) -> Bool

    // MARK: The screen
    /// From 0 to 1; nil if the Mac can't change it.
    func brightness() -> Double?
    func setBrightness(_ level: Double) -> Bool
    var isDark: Bool { get }
    /// `forClaude`: macOS didn't let Wingsuit.
    func setDark(_ on: Bool) async -> InstantTry
    func turnDisplayOff() async -> Bool
    func startScreenSaver() async -> Bool
    func lock() async -> Bool

    // MARK: Windows and keys
    /// Whether Wingsuit may press keys and move windows.
    var canControl: Bool { get }
    /// Also how the window was before and is now, for “undo that”; nil if that can't be told.
    func window(_ action: InstantWindowAction, of app: InstantFrontApp) async -> (outcome: InstantWindowOutcome, change: WindowChange?)
    func putBack(_ change: WindowChange) async -> WindowPutBack
    /// The windows of an app, as macOS lists them right now. It takes a moment at most, whatever the app is up to.
    func windows(of bundleID: String) -> AppWindows
    /// The window in use in an app. `before`: those it had before something was opened, by number.
    func windowInUse(of app: InstantFrontApp, besides before: Set<UInt32>, countsTabs: Bool) async -> AppWindowInUse?
    /// Closes a window, as its red button does.
    func close(_ window: AppWindowInUse, of app: InstantFrontApp) async -> InstantClosing
    /// Whether keys pressed now go to `window`, as macOS has it: the app itself isn't asked, which could take a while.
    func isStillInUse(_ window: AppWindowInUse, of app: InstantFrontApp) -> Bool
    /// Presses `keys`, which close the tab that shows in `window`, and waits for what comes of it. `mayGo` is asked right before they go: nil
    /// if it says no, and nothing is closed.
    func closeTab(of window: AppWindowInUse, of app: InstantFrontApp, with keys: InstantKeys, mayGo: () -> Bool) async -> InstantClosing?
    /// From now on, for a while, it is known when the user does something by hand in another app.
    func followUser()
    var usersWork: UsersWork { get }
    /// Whether the app has a window yet; one that has just been opened may not.
    func hasWindow(_ app: InstantFrontApp) async -> Bool
    func press(_ keys: InstantKeys) async -> Bool
    /// Scrolls the app in front, wherever the pointer is.
    func scroll(down: Bool, amount: InstantAmount, in app: InstantFrontApp) async -> Bool
    /// Goes up whenever something is copied.
    var clipboardCount: Int { get }
    func system(_ action: InstantSystemAction) async -> InstantTry

    // MARK: Facts
    func battery() -> InstantBattery?
    func space() async -> (free: Int64, total: Int64)?
}

/// Stands in for the Mac in the self-test's safe mode, and does nothing there. It behaves like a small Mac of its own: what
/// is opened is then in front, and the volume that is set is the volume.
@MainActor
final class InstantStandIn: InstantHands {
    /// What it was asked to do, in order, such as “open Safari” or “press cmd+t”.
    private(set) var done: [String] = []
    func forget() { done = [] }

    var front: InstantFrontApp? = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1)
    var openApps: Set<String> = ["com.example.editor", "com.apple.finder"]
    var installed: Set<String> = []
    var opensApps = true
    /// Those it doesn't open, the user has said no to.
    var refusesApps = false
    var quitOutcome = InstantQuitOutcome.quit
    /// How long opening an app takes, in seconds.
    var openingTakes = 0.0
    var usualBrowser: InstantApp? = InstantApp(bundleID: "com.apple.Safari", name: "Safari")
    var sound: InstantVolume? = InstantVolume(level: 0.5)
    var playing: [String]? = []
    var playerIsOpen = false
    var light: Double? = 0.5
    var isDark = false
    var darkOutcome = InstantTry.done
    var windowOutcome = InstantWindowOutcome.done
    var canControl = true
    /// ⌘C copies something: something is selected.
    var copies = true
    private(set) var clipboardCount = 0
    var charge: InstantBattery? = InstantBattery(percent: 80, isCharging: false, isPluggedIn: false)

    /// The windows of the made-up apps: what opens one, or a tab in one, and what closes them. The last one is in use.
    struct Window: Equatable {
        var number: UInt32
        /// Its tabs by their titles, the last of which shows.
        var tabs: [String]
        /// It has something in it that isn't saved: its app asks before it closes.
        var isUnsaved = false
        /// Closed or in the Dock, and kept by its app, which shows it again as it is opened.
        var isAway = false
    }
    /// The apps keep a window they close.
    var keepsClosedWindows = false
    /// A window is slow to close.
    var closesSlowly = false
    /// What happens while a browser is asked for its dialogs, right before the keys go that close a tab.
    var beforeTabCloses: () -> Void = {}
    var windowsOf: [String: [Window]] = [:]
    private var lastWindow: UInt32 = 100
    func addWindow(_ bundleID: String, _ tabs: String..., isUnsaved: Bool = false) {
        lastWindow += 1
        windowsOf[bundleID, default: []].append(Window(number: lastWindow, tabs: tabs, isUnsaved: isUnsaved))
    }
    var usersWork = UsersWork()
    /// The user does something by hand in another app.
    func userWorks(writes: Bool = false) {
        usersWork.workedAt = Date()
        if writes { usersWork.wroteAt = Date() }
    }
    var hidden: Set<String> = []
    /// Where the window in front is, which every command puts somewhere else.
    var windowPlace = 0

    func prepare() {}
    var appInFront: InstantFrontApp? { front }
    func isOpen(_ bundleID: String) -> Bool { openApps.contains(bundleID) }
    func isInstalled(_ bundleID: String) -> Bool { installed.contains(bundleID) }

    func open(_ app: InstantApp) async -> InstantOpening {
        done.append("open \(app.name)")
        if openingTakes > 0 { await snooze(openingTakes) }
        guard opensApps else { return refusesApps ? .refused : .failed }
        openApps.insert(app.bundleID)
        hidden.remove(app.bundleID)
        if let last = windowsOf[app.bundleID]?.indices.last { windowsOf[app.bundleID]?[last].isAway = false } else { addWindow(app.bundleID, app.name) }
        front = InstantFrontApp(bundleID: app.bundleID, name: app.name, processID: 1)
        return .opened
    }

    func quit(_ bundleID: String) async -> InstantQuitOutcome {
        guard openApps.contains(bundleID) else { return .notOpen }
        done.append("quit \(bundleID)")
        if quitOutcome == .quit { openApps.remove(bundleID) }
        return quitOutcome
    }

    func hide(_ bundleID: String) -> Bool {
        guard openApps.contains(bundleID) else { return false }
        done.append("hide \(bundleID)")
        hidden.insert(bundleID)
        return true
    }

    func hideOthers(than app: InstantFrontApp) -> Bool {
        done.append("hide others than \(app.name)")
        hidden.formUnion(openApps.subtracting([app.bundleID]))
        return true
    }
    var appsShowing: Set<String> { openApps.subtracting(hidden) }
    func showAgain(_ bundleIDs: [String], inFront: Bool) async -> Bool {
        let there = bundleIDs.filter(openApps.contains)
        done.append("show \(there.sorted().joined(separator: ", ")) again\(inFront ? " in front" : "")")
        hidden.subtract(there)
        return !there.isEmpty
    }

    func open(_ address: URL, in browser: InstantApp?) async -> Bool {
        done.append("go to \(address.absoluteString)\(browser.map { " in \($0.name)" } ?? "")")
        if opensApps, address.scheme?.hasPrefix("x-apple") == true {
            // System Settings has one window, for all its pages.
            let settings = InstantApp.systemSettingsID
            openApps.insert(settings)
            front = InstantFrontApp(bundleID: settings, name: "System Settings", processID: 1)
            if windowsOf[settings, default: []].isEmpty { addWindow(settings, "Settings") }
        }
        if let app = browser ?? (address.scheme?.hasPrefix("http") == true ? usualBrowser : nil) {
            front = InstantFrontApp(bundleID: app.bundleID, name: app.name, processID: 1)
            openApps.insert(app.bundleID)
            // A page has a tab of its own, in the window in use. What was searched for is in its title, as search engines have it.
            let words = URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            let title = [words, address.host].compactMap { $0 }.joined(separator: " - ")
            if let last = windowsOf[app.bundleID]?.indices.last { windowsOf[app.bundleID]?[last].tabs.append(title) } else { addWindow(app.bundleID, title) }
        }
        return opensApps
    }

    func show(_ folder: InstantFolder) async -> Bool {
        done.append("show \(folder.rawValue)")
        guard opensApps else { return false }
        // One that is open already only comes to the front.
        let open = windowsOf[InstantApp.finderID] ?? []
        if let there = open.first(where: { $0.tabs == [folder.rawValue] }) {
            windowsOf[InstantApp.finderID] = open.filter { $0 != there } + [there]
        } else {
            addWindow(InstantApp.finderID, folder.rawValue)
        }
        front = InstantFrontApp(bundleID: InstantApp.finderID, name: "Finder", processID: 1)
        return true
    }

    func volume() async -> InstantVolume? { sound }
    func setVolume(_ level: Double) async -> Bool {
        done.append("volume \(Int((level * 100).rounded()))")
        guard sound != nil else { return false }
        sound?.level = level
        return true
    }
    func setMuted(_ on: Bool) async -> Bool {
        done.append(on ? "mute" : "unmute")
        guard sound != nil else { return false }
        sound?.isMuted = on
        return true
    }
    func putBack(_ volume: InstantVolume) async -> Bool {
        if volume.isMuted, !(await setMuted(true)) { return false }
        guard await setVolume(volume.level) else { return false }
        return sound?.isMuted == volume.isMuted ? true : await setMuted(volume.isMuted)
    }
    func appsPlaying() async -> [String]? { playing }
    func press(_ key: InstantMediaRules.Key) -> Bool {
        done.append("media key \(key)")
        return true
    }

    func brightness() -> Double? { light }
    func setBrightness(_ level: Double) -> Bool {
        done.append("brightness \(Int((level * 100).rounded()))")
        light = level
        return true
    }
    func setDark(_ on: Bool) async -> InstantTry {
        done.append("dark \(on ? "on" : "off")")
        if darkOutcome == .done { isDark = on }
        return darkOutcome
    }
    func turnDisplayOff() async -> Bool { done.append("display off"); return true }
    func startScreenSaver() async -> Bool { done.append("screen saver"); return true }
    func lock() async -> Bool { done.append("lock"); return true }

    private static let windowInFront = AppElement(NSObject())
    private static func state(_ place: Int) -> WindowState { WindowState(frame: CGRect(x: place * 100, y: 0, width: 400, height: 300)) }
    func window(_ action: InstantWindowAction, of app: InstantFrontApp) async -> (outcome: InstantWindowOutcome, change: WindowChange?) {
        done.append("window \(action) of \(app.name)")
        guard windowOutcome == .done, action != .close else { return (windowOutcome, nil) }
        defer { windowPlace += 1 }
        return (.done, WindowChange(processID: app.processID, bundleID: app.bundleID, app: app.name, window: Self.windowInFront, before: Self.state(windowPlace),
                                    after: Self.state(windowPlace + 1)))
    }
    func putBack(_ change: WindowChange) async -> WindowPutBack {
        guard Self.state(windowPlace) == change.after else { return .changedSince }
        windowPlace = Int(change.before.frame.minX / 100)
        done.append("put the window of \(change.app) back")
        return .back
    }

    func windows(of bundleID: String) -> AppWindows {
        AppWindows(isOpen: openApps.contains(bundleID), list: windowsOf[bundleID, default: []].map { .init(number: $0.number, title: $0.tabs.last, isOnScreen: !$0.isAway && !hidden.contains(bundleID)) })
    }
    func windowInUse(of app: InstantFrontApp, besides before: Set<UInt32>, countsTabs: Bool) async -> AppWindowInUse? {
        guard let window = windowsOf[app.bundleID]?.last(where: { !$0.isAway }) else { return nil }
        return AppWindowInUse(element: Self.windowInFront, number: window.number, title: window.tabs.last ?? "", listed: windows(of: app.bundleID),
                              hasSeveralTabs: countsTabs && window.tabs.count > 1, othersNew: windowsOf[app.bundleID, default: []].filter { $0.number != window.number && !before.contains($0.number) }.count)
    }
    func close(_ window: AppWindowInUse, of app: InstantFrontApp) async -> InstantClosing {
        done.append("close a window of \(app.name)")
        guard windowsOf[app.bundleID]?.first(where: { $0.number == window.number })?.isUnsaved == false else { return .asks }
        if closesSlowly { return .takesLong }
        guard !keepsClosedWindows else {
            for index in windowsOf[app.bundleID, default: []].indices where windowsOf[app.bundleID]?[index].number == window.number { windowsOf[app.bundleID]?[index].isAway = true }
            return .closed
        }
        windowsOf[app.bundleID]?.removeAll { $0.number == window.number }
        return .closed
    }
    func isStillInUse(_ window: AppWindowInUse, of app: InstantFrontApp) -> Bool {
        front == app && windowsOf[app.bundleID]?.last(where: { !$0.isAway })?.number == window.number
    }
    func closeTab(of window: AppWindowInUse, of app: InstantFrontApp, with keys: InstantKeys, mayGo: () -> Bool) async -> InstantClosing? {
        beforeTabCloses()
        guard mayGo() else { return nil }
        guard await press(keys), let index = windowsOf[app.bundleID]?.firstIndex(where: { $0.number == window.number }) else { return .stays }
        windowsOf[app.bundleID]?[index].tabs.removeLast()
        if windowsOf[app.bundleID]?[index].tabs.isEmpty == true { windowsOf[app.bundleID]?.remove(at: index) }
        return .closed
    }
    func followUser() {}
    func hasWindow(_ app: InstantFrontApp) async -> Bool { true }
    func press(_ keys: InstantKeys) async -> Bool {
        done.append("press \(keys.combo)\(keys.times > 1 ? " \(keys.times) times" : "") in \(front?.name ?? "nothing")")
        if copies, ["cmd+c", "cmd+x"].contains(keys.combo) { clipboardCount += 1 }
        return true
    }
    func scroll(down: Bool, amount: InstantAmount, in app: InstantFrontApp) async -> Bool {
        done.append("scroll \(down ? "down" : "up") \(InstantScroll.turns(amount)) in \(app.name)")
        return true
    }
    func system(_ action: InstantSystemAction) async -> InstantTry {
        done.append("system \(action.rawValue)")
        return .done
    }

    func battery() -> InstantBattery? { charge }
    func space() async -> (free: Int64, total: Int64)? { (100_000_000_000, 500_000_000_000) }
}
