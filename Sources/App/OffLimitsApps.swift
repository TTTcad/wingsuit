import AppKit
import UniformTypeIdentifiers

/// An app as Wingsuit shows it to the user and tells Claude about it.
struct AppIdentity: Equatable, Hashable, Identifiable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
}

/// An app's icon in the menu bar, and where it is on the screen (top-left origin).
struct AppIcon: Equatable {
    let app: AppIdentity
    let frame: CGRect
}

/// Answers questions about the apps on this Mac, for keeping away from the off-limits ones.
///
/// The self-test and the snapshots put in answers of their own: they never look at the
/// user's apps or windows.
@MainActor
struct AppLookup {
    /// The app whose window is in front at a point on the screen (top-left origin). An app's
    /// icon in the Dock or the menu bar counts as that app.
    var appAtPoint: (CGPoint) -> AppIdentity?
    /// The app in front, which gets the keys.
    var frontmostApp: () -> AppIdentity?
    /// The app whose window has the keyboard. Usually the app in front, but a panel can
    /// take the keyboard without bringing its app forward, such as a password manager's
    /// quick-access window.
    var keyboardApp: () -> AppIdentity? = { nil }
    /// The icons that apps on a list show in the menu bar. They may not be windows of their
    /// own, so they are looked for apart: they are painted over in pictures, and not touched.
    var menuBarIcons: ([String]) -> [AppIcon] = { _ in [] }
    /// The names an app goes by, for knowing what open_app would open.
    var namesOf: (String) -> [String]
    /// The app a web address would open in.
    var appForURL: (URL) -> AppIdentity?
    var isInstalled: (String) -> Bool
    /// The name to show for an app, if it can be found.
    var name: (String) -> String?
    var icon: (String) -> NSImage?
    /// Apps the user could put off limits from the menu: those running with a window or Dock icon.
    var runningApps: () -> [AppIdentity]
    /// Whether any app on a list is running. When none is, it has no windows or icons in
    /// the menu bar to look for, though its icon in the Dock can still open it.
    var anyRunning: ([String]) -> Bool
    /// Asks the user to pick an app, starting in the Applications folder.
    var chooseApp: (@escaping (AppIdentity?) -> Void) -> Void
    /// The windows on the screen, front to back, without those nobody can see. Only their number, process, frame and
    /// layer are filled in: no names, no titles. Not for what a click reaches, which their frames don't tell: that is
    /// `windows(at:)`, which goes by them only in a test that makes them up.
    var windowsInFront: () -> [WindowFacts] = { [] }
    /// The windows that a press at a point would meet on this Mac, front to back: any of Wingsuit's own, then the
    /// one of another app that takes it. Only their number, process and frame are filled in: no names, no titles.
    var windowsAtPoint: ((CGPoint) -> [WindowFacts])?

    /// See `windowsAtPoint`.
    func windows(at point: CGPoint) -> [WindowFacts] {
        windowsAtPoint?(point) ?? windowsInFront().filter { $0.frame.contains(point) }
    }

    /// Used instead of the real answers while set.
    static var override: AppLookup?

    static var current: AppLookup {
        if let override { return override }
        // The self-test and the snapshots never look at the user's apps.
        return SafeMode.isOn || AppPaths.testRoot != nil ? .nothing : .live
    }

    /// Knows of no apps and windows at all.
    static let nothing = AppLookup(
        appAtPoint: { _ in nil }, frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil },
        isInstalled: { _ in false }, name: { _ in nil }, icon: { _ in nil }, runningApps: { [] },
        anyRunning: { _ in false }, chooseApp: { done in done(nil) }
    )

    static let live = AppLookup(
        appAtPoint: { point in LiveApps.app(at: point) },
        frontmostApp: { NSWorkspace.shared.frontmostApplication.flatMap(LiveApps.identity) },
        keyboardApp: { LiveApps.keyboardApp() },
        menuBarIcons: { list in LiveApps.menuBarIcons(of: list) },
        namesOf: { LiveApps.names(of: $0) },
        appForURL: { url in
            NSWorkspace.shared.urlForApplication(toOpen: url).flatMap(LiveApps.identity(ofAppAt:))
        },
        isInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
        name: { LiveApps.name(of: $0) },
        icon: { bundleID in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        },
        runningApps: { LiveApps.running() },
        anyRunning: { list in
            NSWorkspace.shared.runningApplications.contains { OffLimits.contains(list, $0.bundleIdentifier) }
        },
        chooseApp: { done in LiveApps.choose(done) },
        windowsInFront: { LiveApps.windowsInFront() },
        windowsAtPoint: { PressedWindows.live(at: $0) }
    )
}

extension PressedWindows {
    /// The windows that a press at a point of this Mac's screen would meet.
    ///
    /// macOS itself says which window takes a press (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`).
    /// Their frames don't tell: a window can let presses through, or be see-through at that spot. Notification
    /// Centre has one over the whole screen while a notification shows, and other apps draw over the screen too.
    @MainActor
    static func live(at point: CGPoint, me: Int32 = getpid()) -> [WindowFacts] {
        let spot = Displays.appKitRect(fromGlobal: CGRect(origin: point, size: .zero)).origin
        let desktop = Int(CGWindowLevelForKey(.desktopIconWindow))
        return met(me: me) { above in
            let number = NSWindow.windowNumber(at: spot, belowWindowWithWindowNumber: above.map { Int($0) } ?? 0)
            guard number > 0, let id = CGWindowID(exactly: number),
                  let window = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            // The desktop itself, with its icons and its picture, is no app's window.
            return layer > desktop ? WindowFacts(windowID: id, bundleID: nil, appName: "", processID: pid, frame: frame, layer: layer) : nil
        }
    }
}

/// The real answers.
@MainActor
private enum LiveApps {
    static func identity(_ app: NSRunningApplication) -> AppIdentity? {
        guard let bundleID = app.bundleIdentifier else { return nil }
        return AppIdentity(bundleID: bundleID, name: app.localizedName ?? name(of: bundleID) ?? bundleID)
    }

    static func identity(ofAppAt url: URL) -> AppIdentity? {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        return AppIdentity(bundleID: bundleID, name: name(of: bundleID) ?? displayName(url))
    }

    private static func displayName(_ url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func name(of bundleID: String) -> String? {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName {
            return running
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return displayName(url) }
        return OffLimits.knownName(bundleID)
    }

    static func names(of bundleID: String) -> [String] {
        var names: [String] = []
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            if let name = app.localizedName { names.append(name) }
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            names.append(url.deletingPathExtension().lastPathComponent)
            names.append(displayName(url))
            if let bundle = Bundle(url: url) {
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let name = bundle.object(forInfoDictionaryKey: key) as? String { names.append(name) }
                }
            }
        }
        if let known = OffLimits.knownName(bundleID) { names.append(known) }
        return names
    }

    /// The app that a press at a point would reach. The menu bar belongs to the app in front, and an
    /// icon in the Dock to the app it opens.
    static func app(at point: CGPoint) -> AppIdentity? {
        guard let window = PressedWindows.live(at: point).last, window.processID != getpid() else { return nil }
        let owner = NSRunningApplication(processIdentifier: window.processID)
        if window.layer == Int(CGWindowLevelForKey(.mainMenuWindow)), owner?.bundleIdentifier == nil {
            return NSWorkspace.shared.frontmostApplication.flatMap(identity)
        }
        // Clicking an icon in the Dock brings its app forward, or opens it.
        if owner?.bundleIdentifier == dockBundleID, let app = dockItemApp(at: point, dock: window.processID) {
            return app
        }
        return owner.flatMap(identity)
    }

    private static let dockBundleID = "com.apple.dock"

    /// The windows on the screen, front to back, by number, process, frame and layer.
    static func windowsInFront() -> [WindowFacts] {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard let number = (window[kCGWindowNumber as String] as? Int).flatMap({ UInt32(exactly: $0) }),
                  let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return WindowFacts(windowID: number, bundleID: nil, appName: "", processID: pid, frame: frame,
                               layer: window[kCGWindowLayer as String] as? Int ?? 0)
        }
    }

    // MARK: Accessibility
    //
    // These need the Accessibility permission, which Wingsuit has once it may control
    // the Mac; without it they find nothing. Nothing here asks for it.

    /// Asks Accessibility on another thread, and waits a moment at most for the answer:
    /// an app that does not answer must not hold Wingsuit up.
    private nonisolated static func askingAccessibility<Answer: Sendable>(
        _ question: @escaping @Sendable () -> Answer?) -> Answer? {
        let answer = AccessibilityAnswer<Answer>()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            answer.set(question())
            done.signal()
        }
        guard done.wait(timeout: .now() + 0.3) == .success else { return nil }
        return answer.value
    }

    /// The app whose window has the keyboard: as a rule the app in front, but not always.
    static func keyboardApp() -> AppIdentity? {
        let pid: pid_t? = askingAccessibility {
            let systemWide = AXUIElementCreateSystemWide()
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            var pid: pid_t = 0
            guard AXUIElementGetPid(value as! AXUIElement, &pid) == .success, pid > 0 else { return nil }
            return pid
        }
        return pid.flatMap { NSRunningApplication(processIdentifier: $0) }.flatMap(identity)
    }

    /// The app that an icon in the Dock stands for, if there is one at a point.
    private static func dockItemApp(at point: CGPoint, dock pid: pid_t) -> AppIdentity? {
        let url: URL? = askingAccessibility {
            let dock = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(dock, 0.3)
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(dock, Float(point.x), Float(point.y), &element) == .success,
                  let element else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == CFURLGetTypeID() else { return nil }
            return (value as! CFURL) as URL
        }
        return url.flatMap(identity(ofAppAt:))
    }

    /// The icons that the running apps on a list show in the menu bar.
    static func menuBarIcons(of list: [String]) -> [AppIcon] {
        let apps = NSWorkspace.shared.runningApplications.filter { OffLimits.contains(list, $0.bundleIdentifier) }
            .compactMap { app in identity(app).map { (pid: app.processIdentifier, app: $0) } }
        guard !apps.isEmpty else { return [] }
        let pids = apps.map(\.pid)
        let found: [(pid: pid_t, frame: CGRect)] = askingAccessibility {
            var found: [(pid: pid_t, frame: CGRect)] = []
            for pid in pids {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                var bar: CFTypeRef?
                guard AXUIElementCopyAttributeValue(app, kAXExtrasMenuBarAttribute as CFString, &bar) == .success,
                      let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
                var children: CFTypeRef?
                guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
                      let items = children as? [AXUIElement] else { continue }
                for item in items {
                    if let frame = frame(of: item) { found.append((pid, frame)) }
                }
            }
            return found
        } ?? []
        return found.compactMap { icon in
            apps.first { $0.pid == icon.pid }.map { AppIcon(app: $0.app, frame: icon.frame) }
        }
    }

    /// Where an element is on the screen.
    private nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    static func running() -> [AppIdentity] {
        let me = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
            .compactMap(identity)
            .filter { seen.insert($0.bundleID.lowercased()).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func choose(_ done: @escaping (AppIdentity?) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.message = "Wingsuit will never look at or touch the app you choose."
        panel.prompt = "Add"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return done(nil) }
            done(identity(ofAppAt: url))
        }
        if let window = NSApp.windows.first(where: { $0 is SettingsWindow && $0.isVisible }) {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.opensWhereTheUserIs()
            finish(panel.runModal())
        }
    }
}

/// An answer handed over from another thread.
private final class AccessibilityAnswer<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    func set(_ value: Value?) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var value: Value? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// The apps the user has put off limits, kept in the settings as bundle identifiers.
@MainActor
final class OffLimitsApps: ObservableObject {
    @Published private(set) var bundleIDs: [String]
    /// Apps the user could add from the menu, while Settings shows it.
    @Published private(set) var running: [AppIdentity] = []

    private let defaults: UserDefaults
    static let listKey = "offLimitsApps"
    /// Password managers that were put on the list once. One the user takes off stays off.
    static let offeredKey = "offLimitsOffered"
    private var watchers: [NSObjectProtocol] = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let lookup = AppLookup.current
        let saved = defaults.stringArray(forKey: Self.listKey)
        let (list, offered) = OffLimits.withInstalledPasswordManagers(
            saved, offered: defaults.stringArray(forKey: Self.offeredKey) ?? [], isInstalled: lookup.isInstalled)
        bundleIDs = list
        if list != saved ?? [] || saved == nil {
            defaults.set(list, forKey: Self.listKey)
            if list.count > (saved ?? []).count {
                Log.write("Off-limits apps: \(list.count - (saved ?? []).count) password manager(s) put off limits")
            }
        }
        defaults.set(offered, forKey: Self.offeredKey)
    }

    /// The apps with their names, in the order they were added.
    var apps: [AppIdentity] {
        let lookup = AppLookup.current
        return bundleIDs.map { AppIdentity(bundleID: $0, name: lookup.name($0) ?? OffLimits.knownName($0) ?? $0) }
    }

    /// Their names, for Claude.
    var names: [String] { apps.map(\.name) }

    func contains(_ bundleID: String?) -> Bool {
        OffLimits.contains(bundleIDs, bundleID)
    }

    func add(_ app: AppIdentity) {
        guard !app.bundleID.isEmpty, app.bundleID != Bundle.main.bundleIdentifier,
              !bundleIDs.contains(where: { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }) else { return }
        bundleIDs.append(app.bundleID)
        save()
        refreshRunning()
        Log.write("Off-limits apps: one added; \(bundleIDs.count) in all")
    }

    func remove(_ bundleID: String) {
        guard let index = bundleIDs.firstIndex(of: bundleID) else { return }
        bundleIDs.remove(at: index)
        save()
        refreshRunning()
        Log.write("Off-limits apps: one removed; \(bundleIDs.count) in all")
    }

    func choose() {
        AppLookup.current.chooseApp { [weak self] app in
            if let app { self?.add(app) }
        }
    }

    private func save() {
        defaults.set(bundleIDs, forKey: Self.listKey)
    }

    // MARK: Running apps, for the menu

    /// Keeps the menu of running apps up to date while Settings shows it.
    func startWatchingRunningApps() {
        refreshRunning()
        guard watchers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            })
        }
    }

    func stopWatchingRunningApps() {
        let center = NSWorkspace.shared.notificationCenter
        watchers.forEach(center.removeObserver)
        watchers = []
    }

    /// Whether apps opening and quitting are watched now.
    var isWatchingRunningApps: Bool { !watchers.isEmpty }

    func refreshRunning() {
        let fresh = AppLookup.current.runningApps().filter { !contains($0.bundleID) }
        if fresh != running { running = fresh }
    }
}
