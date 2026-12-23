import AppKit
import IOKit.ps

/// What instant commands do on the user's Mac. Never made in the self-test's safe mode, where `InstantStandIn` takes its place.
@MainActor
final class InstantMacHands: InstantHands {
    private let input: InputController

    init(input: InputController) {
        self.input = input
    }

    func prepare() {
        Task.detached(priority: .utility) {
            // The first question to each takes a tenth of a second.
            _ = await InstantSound.volume()
            _ = Brightness.shared.map { $0.canChange(CGMainDisplayID()) }
            _ = Appearance.shared
        }
    }

    // MARK: Apps

    var appInFront: InstantFrontApp? {
        // With one of Wingsuit's own windows in front, such as Settings, the app behind it still has the menu bar.
        let workspace = NSWorkspace.shared
        let app = [workspace.frontmostApplication, workspace.menuBarOwningApplication].compactMap { $0 }
            .first { $0.processIdentifier != getpid() && !$0.isTerminated }
        guard let app, let bundleID = app.bundleIdentifier else { return nil }
        return InstantFrontApp(bundleID: bundleID, name: app.localizedName ?? bundleID, processID: app.processIdentifier)
    }

    private func running(_ bundleID: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
    }

    func isOpen(_ bundleID: String) -> Bool { !running(bundleID).isEmpty }
    func isInstalled(_ bundleID: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    func open(_ app: InstantApp) async -> InstantOpening {
        let place = app.path.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        guard let place else { return .failed }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let askedAt = Date()
        let opening: InstantOpening = await answer(within: Self.openingTakes) { done in
            NSWorkspace.shared.openApplication(at: place, configuration: configuration) { _, error in done(InstantOpening(error: error)) }
        } ?? .opened    // still starting: it comes to the front once it is ready
        // Not after a no: macOS may have asked the user whether to open it, and would only ask once more.
        guard opening == .opened else { return opening }
        if await isInFront(app.bundleID, within: 0.7) { return .opened }
        // It took its time, and the user may be somewhere else by now: that is where they stay.
        if Date().timeIntervalSince(askedAt) > 2.5 { return .opened }
        // Some versions of macOS open an app for one that isn't in front itself without bringing it forward.
        let again = await Subprocess.run("/usr/bin/open", ["-b", app.bundleID], timeout: Self.openingTakes)
        return again.map { $0.status == 0 || $0.timedOut } ?? true ? .opened : .failed
    }

    /// The longest an app gets to say that it has started, in seconds.
    private static let openingTakes = 12.0

    private func isInFront(_ bundleID: String, within seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() == bundleID.lowercased() { return true }
            await snooze(0.03)
        } while Date() < deadline
        return false
    }

    /// What a question with a completion handler answers, or nil after `seconds` without one.
    private func answer<Answer: Sendable>(within seconds: Double, _ ask: (@escaping @Sendable (Answer) -> Void) -> Void) async -> Answer? {
        await withCheckedContinuation { continuation in
            let waiting = Locked<CheckedContinuation<Answer?, Never>?>(continuation)
            let finish: @Sendable (Answer?) -> Void = { answer in
                let continuation = waiting.withValue { waiting -> CheckedContinuation<Answer?, Never>? in
                    defer { waiting = nil }
                    return waiting
                }
                continuation?.resume(returning: answer)
            }
            ask { finish($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { finish(nil) }
        }
    }

    func quit(_ bundleID: String) async -> InstantQuitOutcome {
        let apps = running(bundleID)
        guard !apps.isEmpty else { return .notOpen }
        for app in apps { app.terminate() }
        // Most are gone at once. One that is still there may be asking something, or have a lot to put away.
        for (seconds, looks) in [(1.5, true), (2.0, true), (4.0, true)] {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if apps.allSatisfy(\.isTerminated) { return .quit }
                await snooze(0.05)
            }
            for app in apps where looks && !app.isTerminated {
                if await InstantWindows.asks(processID: app.processIdentifier) { return .asks }
            }
        }
        return apps.allSatisfy(\.isTerminated) ? .quit : .takesLong
    }

    func hide(_ bundleID: String) -> Bool {
        // Each of them, though it may be open more than once.
        running(bundleID).map { $0.hide() || $0.isHidden }.contains(true)
    }

    func hideOthers(than front: InstantFrontApp) -> Bool {
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != front.processID && app.processIdentifier != getpid() && !app.isHidden {
            app.hide()
        }
        return true
    }

    var appsShowing: Set<String> {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isHidden }.compactMap(\.bundleIdentifier))
    }

    func showAgain(_ bundleIDs: [String], inFront: Bool) async -> Bool {
        let apps = bundleIDs.flatMap(running)
        for app in apps { app.unhide() }
        // The way every app comes to the front here: macOS turns down one that is told to by an app that isn't in front itself.
        guard inFront, let first = apps.first?.bundleIdentifier else { return !apps.isEmpty }
        return await open(InstantApp(bundleID: first, name: first)) == .opened
    }

    // MARK: Pages and folders

    var usualBrowser: InstantApp? {
        guard let page = URL(string: "https://www.example.com"), let place = NSWorkspace.shared.urlForApplication(toOpen: page),
              let bundleID = Bundle(url: place)?.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: place.path)
        return InstantApp(bundleID: bundleID, name: name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name, path: place.path)
    }

    func open(_ address: URL, in browser: InstantApp?) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        var app: URL?
        if let browser {
            app = browser.path.map { URL(fileURLWithPath: $0) } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID)
            guard app != nil else { return false }
        }
        return await answer(within: Self.openingTakes) { done in
            if let app {
                NSWorkspace.shared.open([address], withApplicationAt: app, configuration: configuration) { _, error in done(error == nil) }
            } else {
                NSWorkspace.shared.open(address, configuration: configuration) { _, error in done(error == nil) }
            }
        } ?? true
    }

    func show(_ folder: InstantFolder) async -> Bool {
        guard let place = Self.place(of: folder) else { return false }
        return await open(place, in: nil)
    }

    private static func place(of folder: InstantFolder) -> URL? {
        let manager = FileManager.default, home = manager.homeDirectoryForCurrentUser
        func usual(_ folder: FileManager.SearchPathDirectory) -> URL? { manager.urls(for: folder, in: .userDomainMask).first }
        switch folder {
        case .downloads: return usual(.downloadsDirectory)
        case .documents: return usual(.documentDirectory)
        case .desktop: return usual(.desktopDirectory)
        case .pictures: return usual(.picturesDirectory)
        case .movies: return usual(.moviesDirectory)
        case .music: return usual(.musicDirectory)
        case .applications: return URL(fileURLWithPath: "/Applications", isDirectory: true)
        case .home: return home
        case .iCloudDrive: return home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        case .trash: return usual(.trashDirectory) ?? home.appendingPathComponent(".Trash", isDirectory: true)
        // The search the Finder has in its sidebar.
        case .recents: return URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Resources/MyLibraries/myDocuments.cannedSearch")
        }
    }

    // MARK: Sound

    func volume() async -> InstantVolume? { await InstantSound.volume() }
    func setVolume(_ level: Double) async -> Bool { await InstantSound.setVolume(level) }
    func setMuted(_ on: Bool) async -> Bool { await InstantSound.setMuted(on) }
    func putBack(_ volume: InstantVolume) async -> Bool { await InstantSound.putBack(volume) }
    func appsPlaying() async -> [String]? { await InstantSound.appsPlaying(besides: getpid()) }

    var playerIsOpen: Bool {
        NSWorkspace.shared.runningApplications.contains { InstantMediaApps.isPlayer($0.bundleIdentifier ?? "") }
    }

    func press(_ key: InstantMediaRules.Key) -> Bool {
        switch key {
        case .playPause: return pressSpecial(NX_KEYTYPE_PLAY)
        case .next: return pressSpecial(NX_KEYTYPE_NEXT)
        case .previous: return pressSpecial(NX_KEYTYPE_PREVIOUS)
        }
    }

    /// The keys at the top of the keyboard that no letter stands for.
    private func pressSpecial(_ key: Int32) -> Bool {
        guard canControl else { return false }
        for isDown in [true, false] {
            let state = isDown ? 0xA : 0xB
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                                 modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                                                 windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state << 8,
                                                 data2: -1)?.cgEvent
            else { return false }
            event.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    // MARK: The screen

    /// The functions macOS changes the brightness with itself, as no public one does.
    private struct Brightness: Sendable {
        typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
        typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool
        let get: Get, set: Set, canChange: CanChange

        static let shared: Brightness? = {
            let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
            guard let library = dlopen(path, RTLD_LAZY), let get = dlsym(library, "DisplayServicesGetBrightness"),
                  let set = dlsym(library, "DisplayServicesSetBrightness"),
                  let canChange = dlsym(library, "DisplayServicesCanChangeBrightness") else { return nil }
            return Brightness(get: unsafeBitCast(get, to: Get.self), set: unsafeBitCast(set, to: Set.self),
                              canChange: unsafeBitCast(canChange, to: CanChange.self))
        }()
    }

    /// The display with the menu bar if its brightness can be changed, or else the first whose can.
    private var adjustableDisplay: CGDirectDisplayID? {
        guard let brightness = Brightness.shared else { return nil }
        return Displays.all().first { brightness.canChange($0) }
    }

    func brightness() -> Double? {
        guard let brightness = Brightness.shared, let display = adjustableDisplay else { return nil }
        var level = Float(0)
        return brightness.get(display, &level) == 0 ? Double(level) : nil
    }

    func setBrightness(_ level: Double) -> Bool {
        guard let brightness = Brightness.shared, let display = adjustableDisplay else { return false }
        return brightness.set(display, Float(min(max(level, 0), 1))) == 0
    }

    /// Dark and light mode, as System Settings switches them.
    private struct Appearance: Sendable {
        typealias Get = @convention(c) () -> Bool
        typealias Set = @convention(c) (Bool) -> Void
        let get: Get, set: Set

        static let shared: Appearance? = {
            guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
                  let get = dlsym(library, "SLSGetAppearanceThemeLegacy"), let set = dlsym(library, "SLSSetAppearanceThemeLegacy") else { return nil }
            return Appearance(get: unsafeBitCast(get, to: Get.self), set: unsafeBitCast(set, to: Set.self))
        }()
    }

    var isDark: Bool {
        if let appearance = Appearance.shared { return appearance.get() }
        return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    func setDark(_ on: Bool) async -> InstantTry {
        if isDark == on { return .done }
        if let appearance = Appearance.shared {
            appearance.set(on)
            for _ in 0..<20 {
                if appearance.get() == on { return .done }
                await snooze(0.03)
            }
        }
        // The way open to every app: macOS asks the user about it the first time.
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"
        guard let outcome = await Subprocess.run("/usr/bin/osascript", ["-e", script], timeout: 30),
              outcome.status == 0, !outcome.timedOut else { return .forClaude }
        return .done
    }

    func turnDisplayOff() async -> Bool {
        await Subprocess.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 5)?.status == 0
    }

    func startScreenSaver() async -> Bool {
        await open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"), in: nil)
    }

    func lock() async -> Bool {
        typealias Lock = @convention(c) () -> Int32
        if let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY),
           let symbol = dlsym(library, "SACLockScreenImmediate"),
           unsafeBitCast(symbol, to: Lock.self)() == 0 { return true }
        // Lock Screen, in the Apple menu.
        return await press(InstantKeys("ctrl+cmd+q"))
    }

    // MARK: Windows and keys

    var canControl: Bool { InputController.hasPermission }

    func window(_ action: InstantWindowAction, of app: InstantFrontApp) async -> (outcome: InstantWindowOutcome, change: WindowChange?) {
        let (outcome, change) = await InstantWindows.carryOut(action, processID: app.processID)
        return (outcome, change.map { WindowChange(processID: app.processID, bundleID: app.bundleID, app: app.name, window: $0.window, before: $0.before, after: $0.after) })
    }

    func putBack(_ change: WindowChange) async -> WindowPutBack {
        guard Self.isRunning(change.processID) else { return .gone }
        return await AppInterface.live(change.processID).asking { $0.putBack(change) }
    }

    private nonisolated static func isRunning(_ processID: pid_t) -> Bool { kill(processID, 0) == 0 || errno == EPERM }

    func windows(of bundleID: String) -> AppWindows {
        let processes = Set(running(bundleID).map(\.processIdentifier))
        guard !processes.isEmpty else { return AppWindows() }
        guard let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return AppWindows(isOpen: true, list: nil) }
        return AppWindows(isOpen: true, list: all.compactMap { window in
            (window[kCGWindowOwnerPID as String] as? pid_t).map(processes.contains) == true ? AppWindows.Window(window) : nil
        })
    }

    func windowInUse(of app: InstantFrontApp, besides before: Set<UInt32>, countsTabs: Bool) async -> AppWindowInUse? {
        let processID = app.processID, inOrder = largeWindows(of: processID)
        guard var window = await AppInterface.live(processID).asking({ ui in
            ui.windowInUse(besides: before, countsTabs: countsTabs) { element in
                BackgroundWindow.one(element, of: ui).flatMap { AppInterface.number(of: $0, in: processID) }
            }
        }) else { return nil }
        window.listed = windows(of: app.bundleID)
        window.inOrder = inOrder
        return window
    }

    /// The large windows of an app on the screen, front to back, by number.
    private func largeWindows(of processID: pid_t) -> [UInt32] {
        AppLookup.current.windowsInFront().filter { $0.processID == processID && AppWindows.Window.isLarge($0.frame, layer: $0.layer) }.map(\.windowID)
    }

    func isStillInUse(_ window: AppWindowInUse, of app: InstantFrontApp) -> Bool {
        !NSRunningApplication.current.isActive && appInFront?.processID == app.processID && window.isStillInUse(largeWindows(of: app.processID))
    }

    func close(_ window: AppWindowInUse, of app: InstantFrontApp) async -> InstantClosing {
        let processID = app.processID
        return await AppInterface.live(processID).asking { ui in ui.close(window.element, isRunning: { Self.isRunning(processID) }) }
    }

    func closeTab(of window: AppWindowInUse, of app: InstantFrontApp, with keys: InstantKeys, mayGo: () -> Bool) async -> InstantClosing? {
        let processID = app.processID, ui = AppInterface.live(processID)
        let dialogs = await ui.asking { $0.dialogs }
        // A browser that hangs takes seconds to say so. Once more at the very last, as getting ready to press takes a moment, too.
        var isMeant = mayGo()
        guard isMeant else { return nil }
        guard await press(keys, mayGo: {
            isMeant = mayGo()
            return isMeant
        }) else { return isMeant ? .stays : nil }
        // The window has the title of another tab then, or is gone with its last one. Two tabs may well be called the same.
        return await ui.asking { ui in
            ui.closing(of: window.element, besides: dialogs, isGone: {
                !Self.isRunning(processID) || ui.isClosed(window.element) || ui.value(window.element, .title)?.text != window.title
            }) ?? .closed
        }
    }

    private let watch = InstantUsersWatch()
    func followUser() { watch.start() }
    var usersWork: UsersWork { watch.work }

    func hasWindow(_ app: InstantFrontApp) async -> Bool {
        await InstantWindows.hasWindow(processID: app.processID)
    }

    func press(_ keys: InstantKeys) async -> Bool { await press(keys, mayGo: { true }) }

    private func press(_ keys: InstantKeys, mayGo: () -> Bool) async -> Bool {
        guard canControl, var combo = try? KeyCombo.parse(keys.combo) else { return false }
        if let otherwise = keys.otherwise, case .character(let character) = combo.key,
           KeyboardLayout.key(for: character, commandHeld: true) == nil, KeyboardLayout.key(for: character, commandHeld: false)?.needsShift != false,
           let other = try? KeyCombo.parse(otherwise) { combo = other }
        defer { input.restoreInputSource() }
        return (try? await input.press(combo, repeatCount: keys.times, mayGo: mayGo)) == keys.times
    }

    /// Presses the keys of one of macOS's own shortcuts, by its number, as the user has set them; `usual` when they never
    /// have. Nil if they have switched it off.
    private func pressShortcut(_ number: Int, usual: SystemShortcut) async -> Bool? {
        let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
        var shortcut = usual
        if let entry = all?["\(number)"] as? [String: Any], entry["enabled"] != nil {
            // An entry without keys of its own only says whether the usual ones are on.
            guard (entry["enabled"] as? NSNumber)?.boolValue == true else { return nil }
            shortcut = SystemShortcut.parse(["\(number)": entry]).first ?? usual
        }
        return await input.press(keyCode: UInt16(shortcut.keyCode), modifiers: shortcut.modifiers)
    }

    func scroll(down: Bool, amount: InstantAmount, in app: InstantFrontApp) async -> Bool {
        guard canControl else { return false }
        // The wheel scrolls what is under the pointer, which is the user's, and stays where it is.
        let pointer = input.pointerLocation()
        let windows = AppLookup.current.windowsInFront().filter { $0.layer == 0 || $0.processID == getpid() }
        let ownPanes = Set(NSApp.windows.filter(\.ignoresMouseEvents).map { UInt32(truncatingIfNeeded: $0.windowNumber) })
        let under = windows.first { $0.frame.contains(pointer) && !ownPanes.contains($0.windowID) }
        guard under?.processID == app.processID else {
            return await press(InstantKeys(down ? "page_down" : "page_up", times: InstantScroll.pages(amount)))
        }
        for _ in 0..<InstantScroll.turns(amount) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: down ? -3 : 3,
                                      wheel2: 0, wheel3: 0) else { return false }
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
            event.post(tap: .cghidEventTap)
            await snooze(0.012)
        }
        return true
    }

    var clipboardCount: Int { NSPasteboard.general.changeCount }

    func system(_ action: InstantSystemAction) async -> InstantTry {
        func keys(_ number: Int, _ keyCode: UInt32, _ modifiers: NSEvent.ModifierFlags) async -> InstantTry {
            // Switched off, as by those who use another app for it: Claude finds another way.
            guard let pressed = await pressShortcut(number, usual: SystemShortcut(keyCode: keyCode, modifiers: modifiers)) else { return .forClaude }
            return pressed ? .done : .failed
        }
        switch action {
        case .missionControl:
            if Self.tellDock("com.apple.expose.awake") { return .done }
            return await openFirst(["/System/Applications/Mission Control.app"])
        case .showDesktop: return Self.tellDock("com.apple.showdesktop.awake") ? .done : .forClaude
        case .apps: return await openFirst(["/System/Applications/Apps.app", "/System/Applications/Launchpad.app"])
        case .spotlight: return await keys(64, 49, .command)
        case .emoji: return await press(InstantKeys("ctrl+cmd+space")) ? .done : .failed
        case .screenshot: return await keys(28, 20, [.command, .shift])
        case .screenshotArea: return await keys(30, 21, [.command, .shift])
        case .screenshotPanel: return await openFirst(["/System/Applications/Utilities/Screenshot.app"])
        }
    }

    private func openFirst(_ paths: [String]) async -> InstantTry {
        guard let path = paths.first(where: FileManager.default.fileExists(atPath:)) else { return .forClaude }
        return await open(URL(fileURLWithPath: path), in: nil) ? .done : .failed
    }

    /// Mission Control and its relatives belong to the Dock, which the Mission Control app tells this way as well. False
    /// if there is no such way. What it answers is not relied on: they are switches, and doing it again would undo it.
    private static func tellDock(_ name: String) -> Bool {
        typealias Tell = @convention(c) (CFString, Int32) -> Int32
        let path = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        guard let library = dlopen(path, RTLD_LAZY), let symbol = dlsym(library, "CoreDockSendNotification") else { return false }
        _ = unsafeBitCast(symbol, to: Tell.self)(name as CFString, 0)
        return true
    }

    // MARK: Facts

    func battery() -> InstantBattery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let facts = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, let now = facts[kIOPSCurrentCapacityKey] as? Int,
                  let full = facts[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let isCharging = facts[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = facts[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            return InstantBattery(percent: min(Int((Double(now) / Double(full) * 100).rounded()), 100), isCharging: isCharging,
                                  isPluggedIn: facts[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                                  // Less than a minute is no time yet: macOS is still working it out.
                                  minutesLeft: minutes.flatMap { $0 > 0 ? $0 : nil })
        }
        return nil
    }

    func space() async -> (free: Int64, total: Int64)? {
        await Task.detached(priority: .userInitiated) { () -> (free: Int64, total: Int64)? in
            // As the Finder counts it: with what macOS clears away by itself when room is needed.
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
            guard let facts = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
                  let free = facts.volumeAvailableCapacityForImportantUsage,
                  let total = facts.volumeTotalCapacity else { return nil }
            return (free, Int64(total))
        }.value
    }
}
