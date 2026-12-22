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

/// How loud the Mac is.
struct InstantVolume: Equatable {
    /// From 0 to 1.
    var level: Double
    var isMuted = false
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
    func window(_ action: InstantWindowAction, of app: InstantFrontApp) async -> InstantWindowOutcome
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

    func prepare() {}
    var appInFront: InstantFrontApp? { front }
    func isOpen(_ bundleID: String) -> Bool { openApps.contains(bundleID) }
    func isInstalled(_ bundleID: String) -> Bool { installed.contains(bundleID) }

    func open(_ app: InstantApp) async -> InstantOpening {
        done.append("open \(app.name)")
        if openingTakes > 0 { await snooze(openingTakes) }
        guard opensApps else { return refusesApps ? .refused : .failed }
        openApps.insert(app.bundleID)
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
        return true
    }

    func hideOthers(than app: InstantFrontApp) -> Bool {
        done.append("hide others than \(app.name)")
        return true
    }

    func open(_ address: URL, in browser: InstantApp?) async -> Bool {
        done.append("go to \(address.absoluteString)\(browser.map { " in \($0.name)" } ?? "")")
        if let app = browser ?? (address.scheme?.hasPrefix("http") == true ? usualBrowser : nil) {
            front = InstantFrontApp(bundleID: app.bundleID, name: app.name, processID: 1)
        }
        return opensApps
    }

    func show(_ folder: InstantFolder) async -> Bool {
        done.append("show \(folder.rawValue)")
        return opensApps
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

    func window(_ action: InstantWindowAction, of app: InstantFrontApp) async -> InstantWindowOutcome {
        done.append("window \(action) of \(app.name)")
        return windowOutcome
    }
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
