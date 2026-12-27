import AppKit
import Carbon.HIToolbox

// While Claude works in one app in the background, the app the user is in stays in front. For that, what the user does has to
// be told from what comes of Claude's actions.

// MARK: - The user's own moves

/// When the user last typed, clicked, or did something that can bring another app to the front, with Claude's own clicks and
/// keys left out. What they typed is never looked at, let alone kept.
@MainActor
final class UsersMoves {
    /// All by the time since the Mac was started.
    private(set) var lastKey = -Double.infinity
    private var lastClick = -Double.infinity
    private var lastRelease = -Double.infinity
    /// When the user last allowed something Wingsuit had asked. See `answered`.
    private var answeredAt = -Double.infinity
    /// Those that can bring an app forward, the latest last. `isOurs`: in one of Wingsuit's own windows.
    private(set) var forward: [(at: Double, isOurs: Bool)] = []
    /// Whether the last button went down, or came up, in a window that takes the user nowhere else: see `leadsElsewhere`.
    private var clickStays = false
    private var releaseStays = false
    /// When ⌘, ⌃ or a key such as F3 last went down or came up, and whether one of the first two was held at the last look.
    private var lastShortcut = -Double.infinity
    private var heldShortcutKey = false
    private var monitors: [Any] = []
    /// Whether a place on the screen is in the window of an app that Claude isn't at work in: a click there leads to that app, if anywhere.
    var leadsElsewhere: (CGPoint) -> Bool = { _ in false }

    /// How long ago, in seconds, macOS last had a key, a click or a turn of the wheel of the user's by its own count: also one
    /// that it took for itself, such as ⌃→ for the next desktop, or that another app listens for, and that nobody else hears of.
    struct Count {
        var key: () -> Double = { .infinity }
        var click: () -> Double = { .infinity }
        /// A button coming up again.
        var release: () -> Double = { .infinity }
        /// Whether they hold one down right now.
        var holdsButton: () -> Bool = { false }
        var wheel: () -> Double = { .infinity }
        /// Whether ⌘ or ⌃ is held down right now.
        var holdsShortcutKey: () -> Bool = { false }
        /// Whether a password is being typed somewhere: nobody hears of any key then, and that says nothing about it.
        var keysAreSecret: () -> Bool = { false }

        static let live = Count(
            key: { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) },
            click: { min(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown),
                         CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .rightMouseDown)) },
            release: { min(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseUp),
                           CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .rightMouseUp)) },
            holdsButton: { NSEvent.pressedMouseButtons != 0 },
            wheel: { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .scrollWheel) },
            holdsShortcutKey: { !CGEventSource.flagsState(.hidSystemState).isDisjoint(with: [.maskCommand, .maskControl]) },
            keysAreSecret: { IsSecureEventInputEnabled() })
    }
    var count = SafeMode.isOn || AppPaths.testRoot != nil ? Count() : .live

    static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Only once Wingsuit may control the Mac: without that permission macOS passes on no keys, and must not ask the user
    /// about it. Never in the self-test, which says itself what the user does.
    func start() {
        guard monitors.isEmpty, !SafeMode.isOn, InputController.hasPermission else { return }
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown, .flagsChanged]
        // One for what goes to other apps, and one for Wingsuit's own windows, such as Settings.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event, isOurs: false) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event, isOurs: true) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        forward = []
    }

    /// Nothing has been seen of the user. For the self-test, which says itself what they do.
    func forget() {
        (lastKey, lastClick, lastRelease, answeredAt, forward) = (-.infinity, -.infinity, -.infinity, -.infinity, [])
        (clickStays, releaseStays, lastShortcut, heldShortcutKey) = (false, false, -.infinity, false)
        count = Count()
    }

    private func saw(_ event: NSEvent, isOurs: Bool) {
        guard !InputController.isSynthetic(event) else { return }
        let isForward = Self.canBringAppsForward(event), isShortcut = Self.isShortcut(event)
        func stays() -> Bool { !isOurs && event.cgEvent.map { leadsElsewhere($0.location) } ?? false }
        switch event.type {
        case .keyDown: note(key: true, forward: isForward, shortcut: isShortcut, isOurs: isOurs)
        case .flagsChanged: note(forward: isForward, shortcut: isShortcut, isOurs: isOurs)
        // Letting go is no click of its own, but what is dropped on an app opens it.
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: note(release: true, forward: isForward, stays: stays(), isOurs: isOurs)
        default: note(click: true, forward: isForward, stays: stays(), isOurs: isOurs)
        }
    }

    /// The user did something `ago` seconds ago.
    /// - Parameter stays: with the mouse, and in a window that takes them nowhere else, as Wingsuit's own never do.
    func note(key: Bool = false, click: Bool = false, release: Bool = false, forward isForward: Bool = false, shortcut: Bool = false, stays: Bool = false,
              isOurs: Bool = false, ago: Double = 0) {
        let time = Self.now - ago, stays = stays || isOurs
        if key { lastKey = time }
        if click { (lastClick, clickStays) = (time, stays) }
        if release { (lastRelease, releaseStays) = (time, stays) }
        if shortcut { lastShortcut = time }
        guard isForward else { return }
        forward.append((time, isOurs))
        if forward.count > 60 { forward.removeFirst(forward.count - 60) }
    }

    /// The user has allowed something, with a click on Allow, say. What they have done up to now counts as none of their moves any
    /// more: they weren't at work in a window with it, and it brings no app forward. What they did elsewhere before that is still
    /// known, to tell whose doing an app is that takes its time to open.
    func answered() {
        answeredAt = Self.now
        while let last = forward.last, last.isOurs, answeredAt - last.at < 2 { forward.removeLast() }
    }

    /// Whether an app may come to the front because of this: a click, letting go of what was dragged, ⌘Tab or another shortcut, a key
    /// that some other app listens for, or Return, as in Spotlight. Rather one too many: the user's app is never taken from them.
    static func canBringAppsForward(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp: return true
        // ⌘, ⌃, ⌥ or fn going down or coming up: the app switcher changes apps once ⌘ is let go, and for a shortcut that macOS
        // takes itself, such as ⌃→, that is all that anybody hears of it.
        case .flagsChanged: return modifiers.contains(event.keyCode)
        case .keyDown:
            if [NamedKey.returnKey.keyCode, 76].contains(event.keyCode) { return true }
            if !event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { return true }
            return event.specialKey.map { (NSEvent.SpecialKey.f1.rawValue...NSEvent.SpecialKey.f35.rawValue).contains($0.rawValue) } ?? false
        default: return false
        }
    }

    /// The keys ⌘, ⌥, ⌃ and fn, left and right: not ⇧ and ⇪, which belong to typing.
    private static let modifiers: Set<UInt16> = [54, 55, 58, 61, 59, 62, 63]

    // MARK: On the way to another window

    /// Whether this can take the user straight to another window: ⌘ or ⌃ and whatever is pressed with them, or a key such as F3. Not ⌥, which
    /// many letters are written with, nor Return.
    static func isShortcut(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged { return [54, 55, 59, 62].contains(event.keyCode) }
        guard event.type == .keyDown else { return false }
        if !event.modifierFlags.isDisjoint(with: [.command, .control]) { return true }
        return event.specialKey.map { (NSEvent.SpecialKey.f1.rawValue...NSEvent.SpecialKey.f35.rawValue).contains($0.rawValue) } ?? false
    }

    /// When the user last did something that may take them to a window of the app Claude works in, by the time since the Mac was started.
    /// What was done, and where, is mostly heard a moment after it. If macOS has counted it by then, it may be anything until that.
    func lastSign() -> Double {
        let now = Self.now
        func sign(_ heard: Double, _ counted: Double, _ stays: Bool) -> Double { stays && heard > now - counted - 0.002 ? -.infinity : max(heard, now - counted) }
        let holds = count.holdsShortcutKey()
        if holds != heldShortcutKey { (heldShortcutKey, lastShortcut) = (holds, now) }
        let last = max(sign(lastClick, count.click(), clickStays), sign(lastRelease, count.release(), releaseStays), lastShortcut, holds ? now - count.key() : -.infinity)
        return last > answeredAt ? last : -.infinity
    }

    /// They hold a button down that went down somewhere else than in the window of another app.
    var isPressing: Bool { count.holdsButton() && !clickStays && lastClick > answeredAt }

    // MARK: How long ago

    /// Since the later of what was heard, by its time, and what macOS counted, by how long ago that was. Nothing counts that was before
    /// the user's last answer.
    private func since(_ heard: Double, _ counted: Double = .infinity) -> Double {
        let now = Self.now, last = max(heard, now - counted)
        return last > answeredAt ? now - last : .infinity
    }

    /// Since the last key, in seconds.
    var sinceKey: Double { since(lastKey, count.key()) }
    /// Since they last typed, clicked or scrolled.
    var sinceAnything: Double { min(sinceKey, sinceClick, since(-.infinity, count.wheel())) }
    /// Since something that can bring an app forward.
    var sinceForward: Double { since(forward.last?.at ?? -.infinity) }
    var sinceClick: Double { since(lastClick, count.click()) }
    /// Since ⌘ or ⌃, with whatever is pressed with them, or a key such as F3.
    var sinceShortcut: Double { since(lastShortcut) }
    /// Since a key or a click that macOS counted and passed on to nobody.
    var sinceHidden: Double {
        func hidden(_ ago: Double, _ heard: Double) -> Double { Self.now - ago > heard + 0.15 ? since(-.infinity, ago) : .infinity }
        return min(count.keysAreSecret() ? .infinity : hidden(count.key(), lastKey), hidden(count.click(), lastClick), hidden(count.release(), lastRelease))
    }
}

// MARK: - The app in front

/// Keeps the app the user is in in front while Claude works in another one. Some apps come forward by themselves when
/// something is done in them, or as they open: then the user's app is put back at once. When it is the user who goes
/// to another app, that is where they are from then on. When they let Claude have the screen for something, it remembers
/// where they were, and gives that back to them afterwards.
@MainActor
final class FrontKeeper {
    /// The user's own click or shortcut brings an app forward within about this long, in seconds.
    nonisolated static let usersMoveShows = 0.8
    /// Going to another Space takes a moment more to get there.
    nonisolated static let usersSwipeShows = 1.6
    /// How long after something Claude did another app that is open already may come forward because of it.
    nonisolated static let actionShows = 2.0
    /// How long after its cause an app begins to open, at most.
    nonisolated static let opensWithin = 4.0
    /// For so long after it was opened, an app is still on its way, and may come forward more than once.
    nonisolated static let opensFor = 30.0
    /// And one that is open already to come to the front.
    nonisolated static let comesForwardIn = 3.0
    /// Once the request is over, what Claude did last can still bring an app forward.
    var watchesOnFor = 10.0

    private enum Stage {
        case off
        /// The user's app stays in front.
        case keeping
        /// Claude has the screen. Where the user was is remembered.
        case lent
        /// The request is over, and the user's app still stays in front for a moment.
        case after
    }

    /// The app the user is in, or was in as Claude took over the screen.
    private(set) var usersApp: MenuApp?
    /// The window they were in then, to go back to.
    private var usersWindow: (app: pid_t, ui: AppInterface, window: AppElement)?
    /// Where they were before an app that Claude had put in front as a helper began beside it. Claude hasn't gone on anywhere yet: if that is in
    /// this very app, they still get the screen back.
    private var usersAppBefore: MenuApp?
    /// The app that came to the front because of Claude since that was last told, and what became of it, for each that is told: Claude itself
    /// (0) and its helpers, which work beside it, by their numbers.
    private var intruders: [Int: (app: MenuApp, end: End)] = [:]
    private enum End { case isThere, isGone, wasHidden }
    /// One that has just come to the front, until it is known whose doing that was, or while the user's is put back.
    private var pending: pid_t?
    /// The app Claude works in, and those of its helpers.
    private var claudesApps: [Int: pid_t] = [:]
    /// When Claude did something, or a helper, the latest last.
    private var actions: [(at: Double, by: Int)] = []
    /// The apps that have been in front since. One that hasn't, and was opened lately, is only now getting there.
    private var hasBeenInFront: Set<pid_t> = []
    /// The apps that something Claude did has opened, and which of them did it.
    private var openedByClaude: [pid_t: Int] = [:]
    /// The apps that came to the front because of Claude while it had the screen.
    private var broughtForward: Set<pid_t> = []
    /// The apps Wingsuit itself is opening for the user, who has just asked it to, by bundle identifier, and until when they may
    /// be on their way.
    private var openedForUser: [String: Double] = [:]
    /// The latest of them, and when. Asked for right before a request, it may only come to the front during that.
    private var lastOpenedForUser: (bundleID: String, at: Double)?
    /// Until when an app that comes to the front is the one Claude has just asked for, whatever the user does meanwhile.
    private var expectedUntil = -Double.infinity
    private var stage = Stage.off
    /// Goes up with every request, so what is still under way for an earlier one leaves the next alone.
    private var request = 0
    private var hooks = BackgroundHooks.none
    private var watch: AnyObject?
    private var serial = 0
    let moves = UsersMoves()
    /// For what only one of those at work can do at a time, such as opening an app.
    let turns = OneAtATime()
    /// The user is given the screen back once, whoever begins. An app that is slow to open doesn't hold that up.
    let handingBack = OneAtATime()
    /// How long ago another Space came, in seconds.
    var sinceSpaceChange: () -> Double = { .infinity }
    /// Whether the user has put an app off limits, and hiding it again.
    var isOffLimits: (MenuApp) -> Bool = { _ in false }
    var hide: (MenuApp) -> Bool = { _ in false }
    /// The chat, in which the user may be writing: an app that comes to the front takes the keyboard from it.
    struct Chat {
        var hasKeyboard: () -> Bool = { false }
        /// When it last lost it, by the time since the Mac was started; nil while it has it, or is closed.
        var lostKeyboardAt: () -> Double? = { nil }
        var giveKeyboardBack: () -> Void = {}
    }
    var chat = Chat()
    /// When it lost it to an app that is being sent back. Such an app can come forward more than once before it stays behind.
    private var chatLostAt: Double?
    /// The user is in this app by their own doing: nothing they were writing in the chat before waits for them any more.
    private func userWent(to app: MenuApp) {
        usersApp = app
        usersAppBefore = nil
        chatLostAt = nil
    }

    private static var now: Double { UsersMoves.now }

    // MARK: Beginning and ending

    private func startWatching(_ hooks: BackgroundHooks) {
        guard watch == nil else { return }
        self.hooks = hooks
        usersApp = hooks.frontApp()
        hasBeenInFront = Set([usersApp?.processID].compactMap { $0 })
        moves.leadsElsewhere = { [weak self] place in
            guard let self, let app = hooks.appAt(place) else { return false }
            return !self.claudesApps.values.contains(app.processID) && hooks.isOrdinary(app)
        }
        moves.start()
        watch = hooks.followFront { [weak self] app in self?.cameToFront(app) }
    }

    /// Claude begins to work in the background: whoever is in front now stays there.
    /// - Parameters:
    ///   - givesBack: if Claude has had the screen before, the user gets it back first.
    ///   - forHelper: it is a helper that begins, and Claude itself may go on in the app it has put in front.
    func begin(_ hooks: BackgroundHooks, givesBack: Bool = true, forHelper: Bool = false) async {
        if stage == .lent {
            if givesBack { await giveScreenBack() } else {
                let front = hooks.frontApp()
                if forHelper, front.map(hasBrought) == true { usersAppBefore = usersApp }
                usersApp = front
            }
        } else if givesBack, let before = usersAppBefore, usersApp?.processID == hooks.frontApp()?.processID {
            (usersApp, usersAppBefore) = (before, nil)
            await giveScreenBack()
        }
        startWatching(hooks)
        stage = .keeping
    }

    /// Claude takes the screen: where the user is now is where they go back to.
    /// - Parameter window: the one they are in, if that is known.
    func lend(_ hooks: BackgroundHooks, window: (ui: AppInterface, window: AppElement)? = nil) {
        guard stage != .lent else { return }
        startWatching(hooks)
        serial += 1
        pending = nil
        intruders = [:]
        broughtForward = []
        usersAppBefore = nil
        chatLostAt = nil
        usersWindow = window.flatMap { window in usersApp.map { ($0.processID, window.ui, window.window) } }
        stage = .lent
    }

    /// Claude opens an app, or brings one to the front, right now.
    func expectAnother() {
        if stage == .lent { expectedUntil = Self.now + Self.comesForwardIn }
    }

    /// The request is over.
    /// - Parameter givesBack: it was to leave the screen to the user, who gets it back if Claude has it.
    func finish(givesBack: Bool) {
        guard stage != .off else { return }
        guard givesBack || stage != .lent else { return stop() }
        let wasLent = stage == .lent
        guard stage != .after else { return }
        stage = .after
        let current = request
        Task { @MainActor [weak self] in
            guard let self, self.request == current else { return }
            if wasLent { await self.giveScreenBack() }
            await snooze(self.watchesOnFor)
            // An app that has come forward meanwhile is still being dealt with.
            while self.request == current, self.pending != nil { await snooze(0.1) }
            if self.request == current { self.stop() }
        }
    }

    /// At once: another request begins.
    func stop() {
        stage = .off
        request += 1
        watch = nil
        moves.stop()
        usersApp = nil
        usersAppBefore = nil
        usersWindow = nil
        intruders = [:]
        pending = nil
        claudesApps = [:]
        actions = []
        broughtForward = []
        hasBeenInFront = []
        openedByClaude = [:]
        expectedUntil = -.infinity
        openedForUser = [:]
        chatLostAt = nil
        serial += 1
    }

    /// Claude does something in an app now, or a helper of it.
    func acting(in app: pid_t?, by worker: Int = 0) {
        claudesApps[worker] = app ?? claudesApps[worker]
        actions.append((Self.now, worker))
        if actions.count > 180 { actions.removeFirst(actions.count - 180) }
    }

    /// A helper has ended. What it did last can still bring an app forward.
    func leaves(_ worker: Int) {
        claudesApps[worker] = nil
        intruders[worker] = nil
    }

    /// Wingsuit does something in front that the user has just asked it for, such as opening Safari, while Claude works in the
    /// background. That is as good as a click of their own.
    /// - Parameter bundleID: the app that will come forward, if it is known. It can take its time.
    func userAsks(for bundleID: String?) {
        lastOpenedForUser = bundleID.map { ($0.lowercased(), Self.now) }
        guard stage != .off else { return }
        moves.note(forward: true)
        if let bundleID { openedForUser[bundleID.lowercased()] = Self.now + Self.opensFor }
    }

    /// The app they asked for last, by its bundle identifier, for as long as it may still be on its way. One that was open already is there soon. One
    /// that was only starting has been there once it shows a window: if they are in another app by then, they have gone there themselves.
    func comingForUser(_ hooks: BackgroundHooks) -> String? {
        guard let last = lastOpenedForUser, case let ago = Self.now - last.at, ago < Self.opensFor else { return nil }
        guard let app = hooks.runningApps().first(where: { $0.bundleID?.lowercased() == last.bundleID }) else { return last.bundleID }
        if (hooks.launchedAgo(app) ?? .infinity) > ago + 0.5 { return ago < Self.comesForwardIn ? last.bundleID : nil }
        let windows = AppLookup.current.windowsInFront()
        return OpenedWindow.isThere(of: app.processID, before: windows, now: windows) ? nil : last.bundleID
    }

    /// Claude has the screen right now. Once it has gone on in the background, it hasn't, even if the user has let it have that before.
    var isLent: Bool { stage == .lent }

    /// Whether an app is in front because Claude, which has the screen or has only had a helper begin since, has put it there, and not because the user
    /// went there.
    func hasBrought(_ app: MenuApp) -> Bool {
        guard stage == .lent || usersAppBefore != nil, broughtForward.contains(app.processID) else { return false }
        return (usersAppBefore ?? usersApp)?.processID != app.processID
    }

    /// Whether the user is in an app themselves. One that has only just pushed itself forward doesn't count: that is, without a click or
    /// a shortcut of theirs right before.
    func userIsIn(_ app: pid_t, _ hooks: BackgroundHooks) -> Bool {
        hooks.frontApp()?.processID == app && (pending != app || moves.sinceForward < Self.usersMoveShows)
    }

    /// How long after something the user did the app they go to is in front, at most, in seconds, but for apps that take their time to open.
    nonisolated static let comesWithin = 0.25
    /// The same once they have swiped to another Space, which slides there first.
    nonisolated static let comesWithSpaceWithin = 1.0
    /// However much they do, Claude waits no longer than this at a time, in seconds.
    nonisolated static let longestWait = 0.6
    /// Whatever the user did up to then has been waited for, for each app that keys go to, and for how long in all, in seconds.
    private var settledAt: [pid_t: Double] = [:]
    private(set) var waited = 0.0

    /// Whether the user is in the app Claude works in, or has just come there. For right before each of Claude's keys, which that app hands to
    /// whatever window is in use there. It has their keys two milliseconds after a click, and macOS says so some milliseconds later. With a
    /// click that a program sends, as over Screen Sharing, it only does once the button has come up again. So after anything that may take
    /// them to another window, the app is asked itself as well, until that is clear.
    /// Each thing they do is waited for once, and what they do in another app's window not at all.
    /// - Parameter isInFront: what the app says itself.
    func userIsOrComes(to app: pid_t, _ hooks: BackgroundHooks, stopped: () -> Bool, isInFront: () async -> Bool) async -> Bool {
        if userIsIn(app, hooks) { return true }
        let began = Self.now, settled = settledAt[app] ?? -.infinity, isNew = max(moves.lastSign(), began - hooks.sinceSwipe()) > settled
        guard isNew || moves.isPressing else { return false }
        defer { if isNew { waited += Self.now - began } }
        while true {
            if await isInFront() || userIsIn(app, hooks) { return true }
            guard isNew, !stopped() else { return false }
            let now = Self.now, swiped = now - hooks.sinceSwipe()
            let longest = swiped > settled ? Self.comesWithSpaceWithin + Self.longestWait : Self.longestWait
            if now >= max(moves.lastSign() + Self.comesWithin, swiped + Self.comesWithSpaceWithin) || now - began >= longest { break }
            await snooze(0.01)
        }
        settledAt[app] = Self.now
        return false
    }

    // MARK: Whose doing it was

    /// An app has come to the front. Whose doing that was is looked at a moment later, once the user's click or key
    /// that may have brought it has got through as well.
    func cameToFront(_ app: MenuApp) {
        guard stage != .off else { return }
        guard app.processID != usersApp?.processID else { return }
        serial += 1
        let me = getpid()
        // Wingsuit only comes forward for the user, as with its Settings. Once they are closed, it hands the front on itself.
        if app.processID == me || usersApp?.processID == me && !hooks.ownWindowIsOpen() {
            pending = nil
            return userWent(to: app)
        }
        let current = serial, request = request, came = Self.now
        pending = app.processID
        // Going to another desktop brings one of the apps there forward. The other way round, the Space changes afterwards.
        let cameWithSpace = min(sinceSpaceChange(), hooks.sinceSwipe()) < Self.usersSwipeShows
        Task { @MainActor [weak self] in
            await snooze(0.04)
            guard let self, self.serial == current, self.stage != .off else { return }
            defer {
                if self.serial == current { self.pending = nil }
                if self.request == request { self.hasBeenInFront.insert(app.processID) }
            }
            let wasAskedFor = app.bundleID.flatMap { self.openedForUser[$0.lowercased()] }.map { Self.now < $0 } ?? false
            if self.stage == .lent {
                let isUsers = wasAskedFor || Self.now > self.expectedUntil && (cameWithSpace || self.moves.sinceForward < Self.usersMoveShows)
                if isUsers { self.userWent(to: app); self.usersWindow = nil } else { self.broughtForward.insert(app.processID) }
                return
            }
            guard !cameWithSpace, !wasAskedFor, let worker = self.whoBrought(app), let usersApp = self.usersApp, usersApp.processID == me || self.hooks.isRunning(usersApp) else {
                return self.userWent(to: app)
            }
            Log.write("An app came to the front while Claude worked in the background; the user's is put back")
            self.intruders[worker] = (app, .isThere)
            if self.isOffLimits(app), self.hide(app) {
                Log.write("An off-limits app came to the front after an action, and was hidden again")
                self.intruders[worker] = (app, .wasHidden)
            }
            await self.putBack(usersApp, instead: app, of: worker, since: came, current)
        }
    }

    /// Whether an app came to the front because of something Claude did, or a helper: 0 or its number, or nil if it didn't. The app one of them
    /// works in does at any time, as some take their time to get there. Any other only if that opened it, or is the latest that can have
    /// brought it.
    private func whoBrought(_ app: MenuApp) -> Int? {
        let sinceUser = min(moves.sinceForward, moves.sinceHidden)
        if moves.sinceForward < Self.usersMoveShows || moves.sinceHidden < Self.usersSwipeShows || hooks.sinceSwipe() < Self.usersSwipeShows { return nil }
        // Held over an icon or a window, what they drag brings its app forward before they let go.
        if moves.count.holdsButton() { return nil }
        if let worker = claudesApps.first(where: { $0.value == app.processID })?.key { return worker }
        // Something of macOS's, such as the window that asks for a password, comes for the user, whatever brought it.
        guard hooks.isOrdinary(app) else { return nil }
        // One that was opened lately belongs to whoever did something right before that, however long it took to come.
        if let ago = hooks.launchedAgo(app), ago < Self.opensFor {
            if let worker = openedByClaude[app.processID] { return worker }
            if !hasBeenInFront.contains(app.processID) {
                let opened = Self.now - ago + 0.1
                let users = moves.forward.last { $0.at <= opened }?.at ?? -.infinity
                guard let claudes = actions.last(where: { $0.at <= opened }), opened - claudes.at < Self.opensWithin, claudes.at > users, opened - users > 0.5 else { return nil }
                openedByClaude[app.processID] = claudes.by
                return claudes.by
            }
        }
        guard let last = actions.last, case let sinceClaude = Self.now - last.at, sinceClaude < Self.actionShows, sinceClaude < sinceUser else { return nil }
        return last.by
    }

    // MARK: Putting back

    /// - Parameters:
    ///   - worker: whose doing the other app is.
    ///   - came: when it came.
    private func putBack(_ usersApp: MenuApp, instead intruder: MenuApp, of worker: Int, since came: Double, _ current: Int) async {
        /// The chat hears that it has lost the keyboard a moment before or after the app has come.
        func noteChat() { if let lost = chat.lostKeyboardAt(), lost > came - 0.5 { chatLostAt = lost } }
        // At first only the window the user is in is asked for: an app that brings all of its windows would cover what is beside
        // them. macOS mostly turns that down. And coming forward, an app can do so once more as its window shows.
        for (pause, insists) in [(0.04, false), (0.12, true), (0.25, true), (0.5, true), (1.0, true)] {
            guard serial == current, hooks.frontApp()?.processID == intruder.processID else { break }
            // The user has clicked there themselves meanwhile. Keys say nothing: they may be in the middle of a sentence.
            if moves.sinceClick < 0.3 {
                userWent(to: intruder)
                intruders[worker] = nil
                return
            }
            noteChat()
            hooks.giveFront(usersApp.processID, insists)
            await snooze(pause)
        }
        if hooks.frontApp()?.processID == usersApp.processID {
            noteChat()
            // Whoever was writing in the chat goes on there, unless they have clicked somewhere since, or gone back to their app with ⌘Tab or a swipe.
            if let lost = chatLostAt, min(moves.sinceClick, moves.sinceShortcut, hooks.sinceSwipe()) > Self.now - lost { chat.giveKeyboardBack() }
            chatLostAt = nil
        } else if serial == current {
            // It stays in front for now. Wherever the user goes from there, they go themselves.
            chatLostAt = nil
        }
        guard serial == current || hooks.frontApp()?.processID == usersApp.processID, let known = intruders[worker], known.app.processID == intruder.processID else { return }
        if known.end != .wasHidden { intruders[worker] = (intruder, hooks.frontApp()?.processID != intruder.processID ? .isGone : .isThere) }
    }

    /// The user gets the screen back, with the window they were in, unless they have gone somewhere else themselves since.
    private func giveScreenBack() async {
        guard let app = usersApp, let front = hooks.frontApp() else { return }
        let current = request, began = Self.now, isWritingInChat = chat.hasKeyboard()
        if front.processID != app.processID {
            guard broughtForward.contains(front.processID), app.processID == getpid() ? hooks.ownWindowIsOpen() : hooks.isRunning(app) else {
                usersApp = front
                return
            }
            Log.write("The user's app gets the front back")
            for (pause, insists) in [(0.04, false), (0.15, true), (0.3, true), (0.6, true)] where request == current && hooks.frontApp()?.processID == front.processID {
                hooks.giveFront(app.processID, insists)
                await snooze(pause)
            }
        }
        guard request == current else { return }
        if let theirs = usersWindow, theirs.app == app.processID { _ = await theirs.ui.asking { WindowInUse.make(theirs.window, $0) } }
        guard request == current else { return }
        usersWindow = nil
        broughtForward = []
        if isWritingInChat, !chat.hasKeyboard(), moves.sinceClick > Self.now - began { chat.giveKeyboardBack() }
    }

    // MARK: What Claude is told

    /// An app that is off limits has come up because of Claude, or because of this helper, which it hasn't been told yet.
    func broughtOffLimitsApp(for worker: Int = 0) -> Bool { intruders[worker].map { isOffLimits($0.app) } ?? false }

    /// What Claude, or this helper, is told about an app that came forward because of it, once.
    func news(for worker: Int = 0) -> String? {
        guard let intruder = intruders.removeValue(forKey: worker) else { return nil }
        if intruder.end == .wasHidden { return OffLimits.hiddenAgain(intruder.app.name) }
        let isGone = intruder.end == .isGone || hooks.frontApp()?.processID != intruder.app.processID
        return "\(intruder.app.name) came to the front because of that, " + (isGone ? "so Wingsuit put the user's app back in front."
            : "and is in the user's way now. Tell them.") + (isOffLimits(intruder.app) ? " The user has put it off limits: don't use it, and don't bring it up again." : "")
    }
}
