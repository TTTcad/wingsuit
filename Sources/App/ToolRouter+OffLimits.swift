import AppKit

/// What Claude asked its memory tools for.
enum MemoryRequest: Equatable {
    /// With `id`, a change to something already remembered.
    case remember(text: String, id: String?)
    case forget(id: String)
}

/// Notices, right up to the moment of acting, when an off-limits app has come under
/// a point or to the front, and which app it was.
@MainActor
final class OffLimitsWatch {
    fileprivate(set) var app: AppIdentity?
    /// The points looked at. A drag looks at where it ends only, once the button is down:
    /// what it moves uncovers whatever was behind where it began.
    var points: [CGPoint]
    /// When the windows under the points, or the app with the keyboard, were last looked at.
    fileprivate var lastLook: TimeInterval?
    /// Looking at every window on screen takes a moment, so it is done this often at most
    /// while an action goes on. The pointer rests on its target a little longer than this
    /// before the button goes down (`InputController.restBeforePress`), so the last look
    /// before the press is always a fresh one.
    static let lookInterval: TimeInterval = InputController.restBeforePress * 2 / 3

    init(points: [CGPoint] = []) {
        self.points = points
    }
}

/// The app in front, and the one with the keyboard, at one moment: to tell whether an
/// action brought an off-limits app forward, and whether that was Claude's doing.
struct AppsInFront: Equatable {
    var front: String?
    var keys: String?
    /// The off-limits apps running then, by bundle identifier.
    var running: [String] = []
    /// The user's own clicks and key presses so far (`ToolRouter.userInputCount`).
    var userInput = 0
}

// Nothing is ever done in an app the user has put off limits: no clicks, typing,
// scrolling or circles in its windows or on its icons, and it is not opened. It is
// checked before an action, and again along the way, since what is under a point can change.
extension ToolRouter {
    /// The off-limits app whose window or icon is in front at one of these points, if any.
    /// An icon in the Dock counts even while its app isn't running: clicking it opens the app.
    func offLimitsApp(at points: [CGPoint]) -> AppIdentity? {
        let list = offLimitsApps()
        guard !list.isEmpty, !points.isEmpty else { return nil }
        let lookup = AppLookup.current
        // Icons in the menu bar are asked for only near the top of a display, where it is.
        let nearMenuBar = points.contains { point in
            Displays.all().contains { id in
                let bounds = Displays.bounds(id)
                return bounds.contains(point) && point.y - bounds.minY < Self.menuBarDepth
            }
        }
        let icons = nearMenuBar && lookup.anyRunning(list) ? lookup.menuBarIcons(list) : []
        for point in points {
            if let icon = icons.first(where: { $0.frame.contains(point) && OffLimits.contains(list, $0.app.bundleID) }) {
                return icon.app
            }
            if let app = lookup.appAtPoint(point), OffLimits.contains(list, app.bundleID) { return app }
        }
        return nil
    }

    /// The app in front, if it is off limits.
    func offLimitsAppInFront() -> AppIdentity? {
        let list = offLimitsApps()
        guard !list.isEmpty, let app = AppLookup.current.frontmostApp(), OffLimits.contains(list, app.bundleID) else { return nil }
        return app
    }

    /// The app keys would go to, if it is off limits: the app in front, or one whose window
    /// has the keyboard without having come to the front, such as a quick-access panel.
    func offLimitsAppForKeys() -> AppIdentity? {
        if let app = offLimitsAppInFront() { return app }
        let list = offLimitsApps()
        guard !list.isEmpty, let app = AppLookup.current.keyboardApp(), OffLimits.contains(list, app.bundleID) else { return nil }
        return app
    }

    /// The off-limits app a name given to open_app would open, if any.
    func offLimitsApp(named name: String) -> AppIdentity? {
        let lookup = AppLookup.current
        for bundleID in offLimitsApps() {
            let names = lookup.namesOf(bundleID) + [OffLimits.knownName(bundleID)].compactMap { $0 }
            if names.contains(where: { OffLimits.namesMatch(name, $0) }) || OffLimits.contains([bundleID], name.trimmed) {
                return AppIdentity(bundleID: bundleID, name: lookup.name(bundleID) ?? OffLimits.knownName(bundleID) ?? name)
            }
        }
        return nil
    }

    /// The app whose menus a name given to choose_menu stands for, if it is off limits: also when Claude
    /// knows it by a name that isn't one of its own.
    private func offLimitsApp(withMenusOf name: String) -> AppIdentity? {
        guard let app = menuHooks.app(name), let bundleID = app.bundleID, OffLimits.contains(offLimitsApps(), bundleID) else { return nil }
        return AppIdentity(bundleID: bundleID, name: app.name)
    }

    /// What to tell Claude if the action would reach an off-limits app, or nil if it would not.
    /// `points` are on the screen; keys and apps to open are looked at by `tool`. The log
    /// says only that something was not done, never which app the user keeps to themselves.
    func offLimitsRefusal(_ tool: ToolName, _ arguments: ToolArguments, points: [CGPoint]) throws -> String? {
        if let app = offLimitsApp(at: points) {
            Log.write("Not done: \(tool.rawValue) at a spot in an off-limits app")
            return OffLimits.refusal(app.name)
        }
        switch tool {
        case .typeText, .pressKey:
            if let app = offLimitsAppForKeys() {
                Log.write("Not done: \(tool.rawValue) while an off-limits app has the keyboard")
                return OffLimits.keysRefusal(app.name)
            }
        case .chooseMenu:
            let app: AppIdentity?
            if let named = try MenuPath.namedApp(arguments) {
                app = offLimitsApp(named: named) ?? offLimitsApp(withMenusOf: named)
            } else {
                app = offLimitsAppForKeys()
            }
            if let app {
                Log.write("Not done: choosing from the menus of an off-limits app")
                return OffLimits.refusal(app.name)
            }
        case .openApp:
            if let app = offLimitsApp(named: try arguments.string("name")) {
                Log.write("Not done: opening an off-limits app")
                return OffLimits.refusal(app.name)
            }
        case .useApp, .bringToFront:
            if let name = try arguments.optionalString("app"), !name.trimmed.isEmpty, let app = offLimitsApp(named: name) {
                Log.write("Not done: working in an off-limits app")
                return OffLimits.refusal(app.name)
            }
        case .openURL:
            let address = try arguments.string("url").trimmed
            if let url = URL(string: address.contains("://") ? address : "https://" + address),
               let app = AppLookup.current.appForURL(url), OffLimits.contains(offLimitsApps(), app.bundleID) {
                Log.write("Not done: the web address would open in an off-limits app")
                return OffLimits.refusal(app.name)
            }
        default:
            break
        }
        return nil
    }

    /// What to tell Claude if a click, drag or scroll would land in one of Wingsuit's own
    /// windows, such as Settings or History, which screenshots leave out; nil if it would not.
    /// Moving the pointer over one does no harm.
    func ownWindowRefusal(_ tool: ToolName, points: [CGPoint]) -> String? {
        guard [.click, .drag, .scroll].contains(tool), points.contains(where: ownWindowCovers) else { return nil }
        Log.write("Not done: \(tool.rawValue) at a spot where one of Wingsuit's own windows is in front")
        return Self.ownWindowInTheWayMessage
    }

    /// True once `stopped` is, or once an off-limits app has come under one of the watch's
    /// points. `watch` then says which app it was.
    func watchingOffLimits(_ watch: OffLimitsWatch, or stopped: @escaping () -> Bool) -> () -> Bool {
        return { [weak self] in
            if stopped() { return true }
            if watch.app != nil { return true }
            let now = ProcessInfo.processInfo.systemUptime
            if let last = watch.lastLook, now - last < OffLimitsWatch.lookInterval { return false }
            watch.lastLook = now
            watch.app = self?.offLimitsApp(at: watch.points)
            return watch.app != nil
        }
    }

    /// True once `stopped` is, or once an off-limits app has the keyboard. That is looked at
    /// first: an app coming to the front also counts as the keyboard moving. The app in front
    /// is looked at every time; which window has the keyboard, a little less often.
    func watchingOffLimitsForKeys(_ watch: OffLimitsWatch, or stopped: @escaping () -> Bool) -> () -> Bool {
        return { [weak self] in
            guard let self else { return true }
            if watch.app != nil { return true }
            let now = ProcessInfo.processInfo.systemUptime
            if let last = watch.lastLook, now - last < OffLimitsWatch.lookInterval {
                watch.app = self.offLimitsAppInFront()
            } else {
                watch.lastLook = now
                watch.app = self.offLimitsAppForKeys()
            }
            return watch.app != nil || stopped()
        }
    }

    /// How far down from the top of a display the menu bar can reach, in points: it is
    /// deeper on a display with a notch.
    static let menuBarDepth: CGFloat = 60

    /// A drag stopped on the way: by Stop, the Mac locking, or an off-limits app that came under where it ends.
    static let dragTakenBack = "The drag was stopped on the way, and let go where it began. "

    // MARK: Brought forward

    /// The actions that can bring an app forward by the way, and lists of them (a list of
    /// nothing but waits does not operate the Mac, and is not looked at: see `call`).
    /// Opening an app is looked at on its own; the others do nothing to what is in front.
    static func mayBringAppsForward(_ tool: ToolName) -> Bool {
        switch tool {
        case .click, .drag, .scroll, .typeText, .pressKey, .chooseMenu, .moveMouse, .openURL, .doActions: return true
        case .openApp, .useApp, .bringToFront, .screenshot, .wait, .highlight, .clearHighlights, .requestApproval, .remember, .forget,
             .watchFor, .setTimer, .stopWaiting, .learnTask, .listFiles, .readFile, .changeFiles, .newFile, .undoFiles,
             .startHelper, .waitForHelpers: return false
        }
    }

    func appsInFront() -> AppsInFront {
        let list = offLimitsApps()
        guard !list.isEmpty else { return AppsInFront(userInput: userInputCount()) }
        let lookup = AppLookup.current
        return AppsInFront(front: lookup.frontmostApp()?.bundleID, keys: lookup.keyboardApp()?.bundleID,
                           running: list.filter { lookup.anyRunning([$0]) }, userInput: userInputCount())
    }

    /// The off-limits app that has come to the front, or taken the keyboard, since `before`.
    func offLimitsAppBroughtForward(since before: AppsInFront) -> AppIdentity? {
        guard let app = offLimitsAppForKeys() else { return nil }
        return app.bundleID == before.front || app.bundleID == before.keys ? nil : app
    }

    /// How long an off-limits app that an action opened gets to come to the front, to be hidden again.
    static let openingWait = 3.0

    /// An off-limits app that has come to the front, or taken the keyboard, since `before`, if one
    /// has. When nothing but Claude's action can have brought it, as the user hasn't clicked or pressed
    /// a key since, it is hidden again. `waitsForOpening`: an app the action opened, still starting,
    /// is given a moment to come to the front.
    func offLimitsAppCameForward(since before: AppsInFront, waitsForOpening: Bool = true,
                                 stopped: @escaping () -> Bool) async -> (app: AppIdentity, hidden: Bool)? {
        var app = offLimitsAppBroughtForward(since: before)
        let claudes = { self.userInputCount() == before.userInput }
        if app == nil, waitsForOpening, claudes() {
            let lookup = AppLookup.current
            let opened = offLimitsApps().contains { lookup.anyRunning([$0]) && !OffLimits.contains(before.running, $0) }
            let deadline = Date().addingTimeInterval(Self.openingWait)
            while opened, app == nil, Date() < deadline, !stopped(), claudes() {
                await snooze(0.1)
                app = offLimitsAppBroughtForward(since: before)
            }
        }
        guard let app else { return nil }
        let hidden = claudes() ? await hideAgain(app) : false
        Log.write(hidden ? "An off-limits app came to the front after an action, and was hidden again"
                         : "An off-limits app came to the front after an action")
        return (app, hidden)
    }

    /// Hides an off-limits app that Claude's action brought forward. True once it is no longer in front.
    func hideAgain(_ app: AppIdentity) async -> Bool {
        guard hideApp(app) else { return false }
        for _ in 0..<20 {
            if offLimitsAppForKeys()?.bundleID != app.bundleID { return true }
            await snooze(0.05)
        }
        return false
    }

    /// Claude is told when an action brought an off-limits app forward: a click on its icon
    /// in the Dock, a shortcut, a link. What happened is kept, with the picture of how
    /// things are now.
    func tellingOfOffLimitsApp(broughtForwardSince before: AppsInFront, _ result: MCPToolResult,
                               stopped: @escaping () -> Bool) async -> MCPToolResult {
        guard let (app, hidden) = await offLimitsAppCameForward(since: before, stopped: stopped) else { return result }
        let message = hidden ? OffLimits.hiddenAgain(app.name) : OffLimits.cameForward(app.name)
        return MCPToolResult(content: [.text(message)] + result.content, isError: true)
    }

    /// Before an action: an off-limits app that has come to the front since Claude's last action
    /// ended, opened since then, while the user didn't click or press a key, was opened by that
    /// action, and only came to the front late. It is hidden again, and Claude is told rather
    /// than going on with what it planned for the app that was in front.
    func offLimitsAppOpenedLate() async -> String? {
        guard let after = afterLastAction, userInputCount() == after.userInput,
              let app = offLimitsAppBroughtForward(since: after), !OffLimits.contains(after.running, app.bundleID),
              await hideAgain(app) else { return nil }
        Log.write("An off-limits app opened after an action, and was hidden again")
        return OffLimits.openedLate(app.name)
    }

    /// The remember and forget tools.
    func memoryRequest(_ tool: ToolName, _ arguments: ToolArguments) throws -> MemoryRequest {
        if tool == .forget { return .forget(id: try arguments.string("id")) }
        return .remember(text: try arguments.string("text"), id: try arguments.optionalString("id"))
    }
}
