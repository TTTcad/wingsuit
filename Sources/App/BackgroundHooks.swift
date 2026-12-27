import AppKit

// What working in the background needs of the Mac: opening apps without bringing them forward, their interfaces,
// pictures of a single window, keys sent to one app alone, and which app is in front.

/// A picture of the window Claude works in.
struct WindowPicture {
    var image: CGImage
    /// The part of the screen it shows, in global points: the window, or a little more, with a menu that sticks out.
    var area: CGRect
    /// Where the window itself was.
    var window: CGRect
}

/// What else its app has around a window, to tell what belongs to that one; see `ScreenWindow.belongings`.
struct WindowNeighbours: Sendable {
    /// The windows that don't belong to it: the other ones for work, and whatever is the user's.
    var others: [BackgroundWindow] = []
    var floating: [CGRect]?
}

@MainActor
struct BackgroundHooks {
    /// Opens an app without bringing it to the front, or has one that is open show a window. False if there is none by that name.
    var open: (_ name: String) async -> Bool
    /// Opens a web page the same way. Which app it opened in, if it did.
    var openPage: (URL) async -> MenuApp?
    /// The apps that are open and have windows of their own.
    var runningApps: () -> [MenuApp]
    var isRunning: (MenuApp) -> Bool
    /// Whether an app is hidden, as by ⌘H.
    var isHidden: (MenuApp) -> Bool
    var engine: (MenuApp) async -> AppEngine
    var interface: (MenuApp) -> AppInterface
    /// A picture of one window, also while other apps' windows cover it, with a dialog or a menu of its own over it.
    var picture: (_ app: MenuApp, _ window: BackgroundWindow, _ besides: WindowNeighbours, _ capturer: ScreenCapturer) async throws -> WindowPicture
    /// Which of an app's small windows belong to one of its windows, which they lie over.
    var belonging: @Sendable (_ small: [BackgroundWindow], _ window: BackgroundWindow, _ app: pid_t, _ besides: WindowNeighbours) -> [BackgroundWindow] = { small, _, _, _ in small }
    /// Sends a key or a turn of the wheel to one app alone. The keyboard and the pointer have nothing to do with it.
    var post: (CGEvent, pid_t) -> Void
    /// Whether nothing of a window can be seen: others lie over all of it, or it isn't on the screen at all.
    var isOutOfSight: @Sendable (_ window: BackgroundWindow, _ app: pid_t) -> Bool = { _, _ in false }
    /// The app in front.
    var frontApp: () -> MenuApp?
    /// Puts an app in front again. Without insisting, only the window in use there comes forward, if macOS does it at all.
    /// Else the app does it itself, with all of its windows.
    var giveFront: (_ app: pid_t, _ insists: Bool) -> Void
    /// Calls back whenever another app has come to the front, for as long as what it returns is kept.
    var followFront: (@escaping @MainActor (MenuApp) -> Void) -> AnyObject?
    /// How long ago the user last swiped from one Space to another, or to all their windows, in seconds.
    var sinceSwipe: () -> Double = { .infinity }
    /// How long ago an app was opened, in seconds, as far as macOS says.
    var launchedAgo: (MenuApp) -> Double? = { _ in nil }
    /// Whether it is an app like most, with windows and an icon in the Dock, and nothing of macOS's own.
    var isOrdinary: (MenuApp) -> Bool = { _ in true }
    /// Whether one of Wingsuit's own windows that take the keyboard is open, such as Settings.
    var ownWindowIsOpen: () -> Bool = { false }
    /// Where on the screen an app has menus open.
    var openMenus: @Sendable (pid_t) -> [CGRect] = { _ in [] }
    /// The app whose window a click at a place on the screen goes to.
    var appAt: (CGPoint) -> MenuApp? = { _ in nil }
    /// Whether there is an app by exactly this name on the Mac, open or not.
    var isInstalled: (String) -> Bool = { _ in false }
    /// The bundle identifier of that app.
    var installedID: (String) -> String? = { _ in nil }

    /// There are no apps: what the self-test starts from, so it never uses the user's.
    static let none = BackgroundHooks(
        open: { _ in false }, openPage: { _ in nil }, runningApps: { [] }, isRunning: { _ in false }, isHidden: { _ in false },
        engine: { _ in .standard }, interface: { _ in PracticeInterface().interface }, picture: { _, _, _, _ in throw CaptureError.notPermitted },
        post: { _, _ in }, frontApp: { nil }, giveFront: { _, _ in }, followFront: { _ in nil })

    static var current: BackgroundHooks { SafeMode.isOn || AppPaths.testRoot != nil ? .none : .live }

    static let live = BackgroundHooks(
        open: { name in
            // -g: not brought to the front. An app that is open and has no window makes one, as with a click in the Dock.
            let outcome = await Subprocess.run("/usr/bin/open", ["-g", "-a", name], timeout: 15)
            return outcome.map { $0.status == 0 || $0.timedOut } ?? false
        },
        openPage: { url in
            let how = NSWorkspace.OpenConfiguration()
            how.activates = false
            return await withCheckedContinuation { continuation in
                NSWorkspace.shared.open(url, configuration: how) { app, _ in continuation.resume(returning: app.map(MenuApp.init)) }
            }
        },
        runningApps: {
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }.map(MenuApp.init)
        },
        isRunning: { app in
            // Its number may have gone to another app since.
            NSRunningApplication(processIdentifier: app.processID).map { !$0.isTerminated && $0.bundleIdentifier == app.bundleID } ?? false
        },
        isHidden: { NSRunningApplication(processIdentifier: $0.processID)?.isHidden ?? false },
        engine: { app in
            let folder = NSRunningApplication(processIdentifier: app.processID)?.bundleURL?.appendingPathComponent("Contents/Frameworks").path
            return await Task.detached(priority: .userInitiated) {
                AppEngine.of(bundleID: app.bundleID, frameworks: folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0) } ?? [])
            }.value
        },
        interface: { AppInterface.live($0.processID) },
        picture: { try await LiveWindowPicture.take(of: $1, in: $0, besides: $2, $3) },
        belonging: { small, window, app, besides in
            guard let number = AppInterface.number(of: window, in: app) else { return [] }
            let own = AppInterface.belongings(of: number, in: app, besides: besides)
            return small.filter { AppInterface.number(of: $0, in: app).map(own.contains) ?? false }
        },
        post: { event, processID in event.postToPid(processID) },
        isOutOfSight: { AppInterface.isOutOfSight($0, in: $1) },
        frontApp: { NSWorkspace.shared.frontmostApplication.map(MenuApp.init) },
        giveFront: { processID, insists in
            // Wingsuit's own Settings, say.
            guard processID != getpid() else { return NSApp.activate(ignoringOtherApps: true) }
            guard insists else {
                _ = NSRunningApplication(processIdentifier: processID)?.activate(from: .current, options: [])
                return
            }
            // macOS turns down an app that isn't in front itself when it asks for another. Through Accessibility, it is
            // that app which comes forward, as when System Events tells it to.
            DispatchQueue.global(qos: .userInteractive).async {
                let app = AXUIElementCreateApplication(processID)
                AXUIElementSetMessagingTimeout(app, 0.5)
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
        },
        followFront: { FrontWatch($0) },
        // No app is told of these swipes, but macOS counts them, as it does keys and clicks: its own number for what moves
        // the Dock, Mission Control and Spaces is 30. On a Mac that doesn't count them, there never was one.
        sinceSwipe: {
            guard let swipe = CGEventType(rawValue: 30), CGEventSource.counterForEventType(.combinedSessionState, eventType: swipe) > 0 else { return .infinity }
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: swipe)
        },
        launchedAgo: { NSRunningApplication(processIdentifier: $0.processID)?.launchDate.map { -$0.timeIntervalSinceNow } },
        isOrdinary: { app in
            // macOS's own windows for the user mostly belong to apps without an icon in the Dock. These count even with one.
            let ofMacOS = ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.loginwindow", "com.apple.coreservices.uiagent"]
            return NSRunningApplication(processIdentifier: app.processID)?.activationPolicy == .regular && !ofMacOS.contains(app.bundleID ?? "")
        },
        // Not the chat, which takes the keyboard without Wingsuit coming to the front.
        ownWindowIsOpen: { NSApp.modalWindow != nil || NSApp.windows.contains { $0.isVisible && $0.canBecomeMain } },
        openMenus: { processID in
            let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return windows.compactMap { window in
                guard window[kCGWindowOwnerPID as String] as? Int32 == processID, window[kCGWindowLayer as String] as? Int == level,
                      (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= 20, frame.height >= 10 else { return nil }
                return frame
            }
        },
        appAt: { place in
            PressedWindows.live(at: place, me: -1).first.flatMap { NSRunningApplication(processIdentifier: $0.processID) }.map(MenuApp.init)
        },
        isInstalled: { installed($0) != nil },
        installedID: { installed($0).flatMap { Bundle(url: $0)?.bundleIdentifier } }
    )

    private static func installed(_ name: String) -> URL? {
        let file = name.lowercased().hasSuffix(".app") ? name : name + ".app"
        guard !file.contains("/") else { return nil }
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        return folders.map { URL(fileURLWithPath: "\($0)/\(file)") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Tells of every app that comes to the front, for as long as it is kept.
private final class FrontWatch {
    private let observer: NSObjectProtocol

    @MainActor
    init(_ changed: @escaping @MainActor (MenuApp) -> Void) {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                     object: nil, queue: .main) { notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { changed(MenuApp(app)) }
        }
    }

    deinit { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
}

// MARK: - Keys for one app

/// Keys and turns of the wheel for one app alone, whether it is in front or not. Many apps take them, some don't.
@MainActor
struct BackgroundKeys {
    let app: pid_t
    let post: (CGEvent, pid_t) -> Void
    /// Nothing that the user holds down at the time counts, and nothing sent this way counts as held.
    private let source = CGEventSource(stateID: .privateState)

    init(app: pid_t, post: @escaping (CGEvent, pid_t) -> Void) {
        self.app = app
        self.post = post
    }

    private func send(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker)
        post(event, app)
    }

    /// Types a text, line breaks as Return. Returns how many characters went out before it was to end, which is asked before each.
    func type(_ text: String, unless ends: () async -> Bool) async -> Int {
        var sent = 0
        for character in text {
            if await ends() { return sent }
            sent += 1
            if character.isNewline || character == "\t" {
                await press(character.isNewline ? NamedKey.returnKey.keyCode : NamedKey.tab.keyCode, [])
                continue
            }
            let units = Array(String(character).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.flags = []
                units.withUnsafeBufferPointer { event?.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
                send(event)
            }
            await snooze(0.004)
        }
        return sent
    }

    func press(_ keyCode: UInt16, _ flags: CGEventFlags) async {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
            event?.flags = flags.union(InputController.marks(ofKey: keyCode))
            send(event)
            await snooze(down ? 0.02 : 0.01)
        }
    }

    /// Turns the wheel over a point of the screen.
    func scroll(_ way: ScrollWay, notches: Int, at point: CGPoint) async {
        let lines: Int32 = way.isForward ? -3 : 3
        for _ in 0..<notches {
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                wheel1: way.isVertical ? lines : 0, wheel2: way.isVertical ? 0 : lines, wheel3: 0)
            event?.location = point
            event?.flags = []
            send(event)
            await snooze(0.012)
        }
    }
}
