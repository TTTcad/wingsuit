import AppKit
import ColorSync

/// What Wingsuit asks macOS about Spaces: the desktops, and one for each app in full screen. The self-test
/// puts in answers of its own.
@MainActor
struct SpaceHooks {
    /// Whether a display is sliding from one Space to another at this moment.
    var isSliding: (CGDirectDisplayID) -> Bool = { _ in false }
    /// How many seconds ago macOS told that another Space has come.
    var sinceChange: () -> Double = { .infinity }
    /// Whether an app has windows, but none on the screen: they are in another Space, or minimized.
    var isOnlyElsewhere: (pid_t) -> Bool = { _ in false }
    /// The edge of the screen the Dock is at.
    var dockEdge: () -> ScreenEdge = { .bottom }
    /// Whether the Dock hides itself while it isn't used, or is on another display, so that it doesn't show on this one.
    var dockIsHidden: (CGDirectDisplayID) -> Bool = { _ in false }

    static var current: SpaceHooks {
        guard !SafeMode.isOn else { return SpaceHooks() }
        _ = SpaceWatch.shared    // hears of every change from now on
        return .live
    }

    private static let live = SpaceHooks(
        isSliding: { SpaceWatch.shared.isSliding($0) },
        sinceChange: { SpaceWatch.shared.sinceChange },
        isOnlyElsewhere: SpaceWatch.isOnlyElsewhere,
        dockEdge: {
            switch CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String {
            case "left": return .left
            case "right": return .right
            default: return .bottom
            }
        },
        dockIsHidden: { display in
            guard let screen = Displays.screen(display) else { return false }
            // Where the Dock shows all the time, windows leave room for it.
            let all = screen.frame, free = screen.visibleFrame
            return free.minY <= all.minY + 1 && free.minX <= all.minX + 1 && free.maxX >= all.maxX - 1
        })
}

/// Knows when a display is sliding to another Space, as when an app in full screen comes to the front. A
/// picture taken meanwhile would show two Spaces going by.
///
/// macOS tells apps only that the Space has changed. Whether it is still sliding, the window server knows, by a
/// call Apple hasn't made public. It only reads, and is looked up as Wingsuit runs. It says nothing of an app that
/// grows into full screen: for that, and on a Mac without it, the news of the change has to do.
@MainActor
final class SpaceWatch {
    static let shared = SpaceWatch()

    private typealias Connection = @convention(c) () -> Int32
    private typealias IsAnimating = @convention(c) (Int32, CFString) -> Bool

    private let connection: Connection?
    private let isAnimating: IsAnimating?
    private var observer: NSObjectProtocol?
    private var changedAt = -Double.infinity
    private var identifiers: [CGDirectDisplayID: CFString] = [:]
    private var watches: [CGDirectDisplayID: SlideWatch] = [:]

    private init() {
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2)    // RTLD_DEFAULT
        connection = dlsym(anywhere, "CGSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
        isAnimating = dlsym(anywhere, "CGSManagedDisplayIsAnimating").map { unsafeBitCast($0, to: IsAnimating.self) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.changedAt = ProcessInfo.processInfo.systemUptime }
        }
    }

    /// So long after the news of a change it counts as sliding, whatever the window server says.
    private static let afterNews = 0.25

    var sinceChange: Double { ProcessInfo.processInfo.systemUptime - changedAt }

    func isSliding(_ display: CGDirectDisplayID) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - changedAt < Self.afterNews { return true }
        guard let connection, let isAnimating else { return false }
        let id = connection()
        let says = id != 0 && names(of: display).contains { isAnimating(id, $0) }
        return watches[display, default: SlideWatch()].isSliding(says, at: now)
    }

    /// What the window server may know a display by. With one set of Spaces for all displays, they slide
    /// together, which it tells under the main one: by its identifier, or simply as that.
    private func names(of display: CGDirectDisplayID) -> [CFString] {
        if NSScreen.screensHaveSeparateSpaces { return [identifier(of: display)].compactMap { $0 } }
        return [identifier(of: CGMainDisplayID()), "Main" as CFString].compactMap { $0 }
    }

    private func identifier(of display: CGDirectDisplayID) -> CFString? {
        if let known = identifiers[display] { return known }
        guard let id = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(), let identifier = CFUUIDCreateString(nil, id) else { return nil }
        identifiers[display] = identifier
        return identifier
    }

    static func isOnlyElsewhere(_ processID: pid_t) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        var elsewhere = false
        for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == processID {
            guard (window[kCGWindowLayer as String] as? Int ?? 0) == 0, (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 100, frame.height > 100 else { continue }
            if window[kCGWindowIsOnscreen as String] as? Bool == true { return false }
            elsewhere = true
        }
        return elsewhere
    }
}

extension NSWindow {
    /// Opens where the user is, over an app in full screen too, rather than take them to a desktop to see it.
    /// For Wingsuit's ordinary windows and dialogs, before they are shown: they go to the Space the user is
    /// in, and may lie over the app that fills it.
    func opensWhereTheUserIs() {
        guard !collectionBehavior.contains(.canJoinAllSpaces) else { return }
        collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])
    }

    /// Shows Settings or History to the user who has asked for it: where they are, and in front.
    @MainActor
    func showWhereTheUserIs() {
        getReadyWhereTheUserIs()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        // macOS doesn't always let Wingsuit come to the front. The window does all the same.
        orderFrontRegardless()
    }

    /// The same for a window that is about to be shown, by whatever is in front there.
    @MainActor
    func getReadyWhereTheUserIs() {
        opensWhereTheUserIs()
        // Open in another Space, it would only come along with Wingsuit, if macOS lets that come to the front.
        if isVisible, !isOnActiveSpace { orderOut(nil) }
        staysInSight(on: NSScreen.main ?? screen)
    }

    /// While an app in full screen is behind it, an ordinary window stays above that app: with a click there it
    /// would otherwise be gone, with nothing to get it back by. On a desktop it takes its turn like any other.
    @MainActor
    func staysInSight(on screen: NSScreen?) {
        let display = screen?.displayID ?? CGMainDisplayID()
        let above = NSWindow.Level(rawValue: FrontApp.level(over: display, usual: NSWindow.Level.floating.rawValue))
        let wanted = FrontApp.fillsScreen(display) == .no ? .normal : above
        if level != wanted { level = wanted }
    }
}

/// Tells when Wingsuit's windows may have to change level to stay in sight, or to get out of the way again:
/// another app has come to the front, or another Space, such as that of an app in full screen.
@MainActor
final class FrontChanges {
    private var observers: [NSObjectProtocol] = []

    func follow(_ changed: @escaping @MainActor () -> Void) {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { changed() }
            })
        }
    }
}

extension NSAlert {
    /// Shows the question where the user is; see `NSWindow.opensWhereTheUserIs`.
    @discardableResult
    func askWhereTheUserIs() -> NSApplication.ModalResponse {
        let window = self.window
        window.opensWhereTheUserIs()
        // As it is shown, macOS gives it the level of a dialog. A game that fills the screen from further up
        // would hide it, and Wingsuit would wait for an answer to a question nobody sees.
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated {
                guard window.isVisible else { return }
                let display = window.screen?.displayID ?? CGMainDisplayID()
                window.level = NSWindow.Level(rawValue: FrontApp.level(over: display, usual: window.level.rawValue))
            }
        }
        return runModal()
    }
}

/// How Wingsuit's own windows get along with the app in front.
@MainActor
enum FrontApp {
    /// Whether the app in front fills the display the user is looking at. Wingsuit itself doesn't count.
    static func fillsScreen(_ display: CGDirectDisplayID) -> FullScreen {
        guard let front = MenuHooks.current.appInFront() else { return .no }
        return FullScreen.look(AppLookup.current.windowsInFront(), front: front.processID, display: Displays.bounds(display),
                               hasMenuBar: Displays.hasMenuBar(display))
    }

    /// The window level at which a window of Wingsuit's is in sight on a display: its usual one, or just above a
    /// game that fills the display from further up. Always below the circles and Claude's cursor.
    static func level(over display: CGDirectDisplayID, usual: Int) -> Int {
        FullScreen.chatLevel(over: AppLookup.current.windowsInFront(), front: MenuHooks.current.appInFront()?.processID,
                             display: Displays.bounds(display), usual: usual, highest: NSWindow.Level.screenSaver.rawValue - 1)
    }
}

extension Displays {
    /// Whether a display has a menu bar of its own: each does while displays have separate Spaces, and otherwise only the main one.
    static func hasMenuBar(_ display: CGDirectDisplayID) -> Bool {
        NSScreen.screensHaveSeparateSpaces || display == CGMainDisplayID()
    }
}
