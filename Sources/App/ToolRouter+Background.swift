import AppKit

// Working in the background: Claude uses one app's window while the user goes on in another. Everything goes through
// Accessibility (ControlHand.swift and its neighbours), or as keys sent to that app alone. Nothing comes to the
// front, the user's pointer and keyboard are never used, and what can't be done this way is said, with the one way
// that is left: bring_to_front, which asks the user first. What Claude does in the window is in
// ToolRouter+BackgroundActs.swift.

/// Claude at work in the background during a request.
@MainActor
final class BackgroundWork {
    /// The app Claude works in, and what it knows of it.
    struct Place {
        var app: MenuApp
        var engine: AppEngine
        var ui: AppInterface
        /// Nil while the app has none.
        var window: BackgroundWindow?
        /// The windows there were at the last look, to notice one that an action brings up.
        var known: Set<AppElement> = []
        /// When that was, by the time since the Mac was started, and whether the app told of `window` then.
        var lookedAt = 0.0
        var wasListed = true
        /// The app's other windows for work, which the picture leaves out, and its small ones that lie over this one and belong to it.
        var others: [BackgroundWindow] = []
        var palettes: [BackgroundWindow] = []
        /// Small ones that belong to another, such as the bubble in which a browser asks the user something in theirs.
        var theirs: [BackgroundWindow] = []
        /// The window the user was in at the last look, if they are in this app. What it is called is their business.
        var usersWindow: AppElement?
        /// The dialog that was open over the window at the last look.
        var sheet: AppElement?
        var book = ControlBook()
        /// How the latest picture maps to the screen, and where the window was then.
        var mapping: ScreenMapping?
        var pictured = CGRect.zero
        /// Where text goes: the field Claude put the caret in, or the one the app has moved on to since.
        var typing: TypingPlace?
        /// Claude has been told that the user is in this very window.
        var knowsOfUser = false
        /// And that what is on its page is missing, as nothing of the window can be seen.
        var isDark = false
        /// The window that was in use in the app before Claude had to make its own that, for keys and menus.
        var inUseBefore: (theirs: AppElement, ours: AppElement)?
        /// The ways to put in text that have shown nothing in a field, and the latest of them, until that is known.
        var vain: [AppElement: Set<ControlTyping.Way>] = [:]
        var unclear: Unclear?
        /// Buttons that turned out to open a menu.
        var menuButtons: Set<AppElement> = []

        /// What kind of control something is by the list Claude has, for when the app doesn't say in time.
        func listedKind(of element: AppElement) -> ControlKind? { book.number(of: element).flatMap(book.control)?.kind }

        /// Whether Chrome's engine draws a control, by the app and that list. A window of macOS's own in such an app is another matter.
        func isOnChromesPage(_ element: AppElement) -> Bool { engine.isChromes && book.number(of: element).flatMap(book.control)?.isInWebPage == true }

        /// Where it is and where it would be after going to another window: nothing known of the one before counts there.
        mutating func leaveWindow() {
            (typing, mapping, sheet, unclear) = (nil, nil, nil, nil)
            (knowsOfUser, isDark) = (false, false)
            book.beginAnew()
        }
    }

    struct TypingPlace: Equatable, Sendable {
        var element: AppElement
        var kind: ControlKind
        /// Neither the app nor the last list says what kind of field it is: it is asked once more before anything goes in, as it may be for
        /// a password.
        var isKindOpen = false
        /// What the app says has its keyboard while that is in the field, if it says something else.
        var besides: AppElement?
    }

    /// A text that was put into a field, which didn't show it.
    struct Unclear {
        var element: AppElement
        var way: ControlTyping.Way
        var before: TextState
        var text: String
        /// Nothing at all has come of it. Keys can have written it somewhere that the field doesn't tell of.
        var didNothing: Bool
    }

    /// Whether Claude may take over the screen after it has begun in the background.
    enum Consent: Equatable {
        case notAsked, given, refused
    }

    var place: Place?
    /// Whether the user wants the request done in the background, as far as Wingsuit can tell.
    var wish = BackgroundWish.none
    /// The request is plainly about something on the screen, as “archive this” is (`MeantInFront`). With the switch in Settings alone, that is done where
    /// it is, without a question.
    var pointsAtScreen = false
    /// The app the user was in as they asked, unless it is one that Claude keeps out of.
    var askedIn: MenuApp?
    /// The app they were in when they last added something to it.
    var addedIn: MenuApp?
    /// Claude has been told so with the request, which names no other app (`[in front: …]`).
    var saysWhatIsInFront = false
    /// And has gone to work right there.
    fileprivate(set) var goesOnInFront = false
    /// Whether the user's words in the request name an app. Supplied by the app (AppState+Background.swift).
    var isNamed: (MenuApp) -> Bool = { _ in false }
    /// The app that Wingsuit was opening for them right before they asked, by its bundle identifier, unless it is the one they were in.
    var stillToCome: String?
    /// Claude has been told that this one has come up by now.
    fileprivate var knowsWhatCameUp = false
    /// Nothing but the switch asks for the background, and what the user means is in front of them.
    fileprivate var isMeantInFront: Bool { (pointsAtScreen || goesOnInFront) && wish == .always && !hasBegun && !windowWasLeft }
    /// It has begun in the background during this request: the user keeps the screen until they say otherwise.
    var hasBegun = false
    /// Claude's last turn ended in a window, which is left then. Until it has gone back there, or looked at the screen, it
    /// may think that it still works there, and what it does would go to whatever the user is doing.
    var windowWasLeft = false
    var consent = Consent.notAsked
    /// Claude has done something with the whole screen since the user let it have that.
    var usedScreen = false
    /// The user wants to see it on their screen, as with “open Sam’s mail, I want to read it”: what Claude leaves there stays. That
    /// they let Claude have the screen for something is another matter: then they get it back.
    var isToBeSeen = false
    /// Nothing but that has given Claude the screen, so it has it only until it goes on with something else.
    var isOnlyToSee = false
    /// How often the user had clicked or pressed a key once Claude's last action on the whole screen was over. More by now, they are at
    /// work there themselves, and nothing is taken away from in front of them.
    var touchesAfterAction: Int?
    /// The user has said since that they want it in the background: whatever Claude has put in front makes way for the app they were in.
    var givesScreenBack = false
    /// Claude has to be told all of the list once more: what it heard of it before is gone from its conversation.
    var mustTellAll = false
    /// Something was sent that an app may ignore: the next look says so if nothing has changed.
    var mayBeIgnored = false
    /// Without a question first, the user is told that Claude is about to take the screen, for so long at least, in seconds.
    var noticeShows = 1.2
    /// Claude waits for as long a pause in their typing, and gives up after so long.
    var pauseInTyping = 1.0
    var longestWaitForPause = 10.0
    /// When Claude's last action in the app began, by the time since the Mac was started, and where the app had menus open then.
    var acted: (at: Double, menus: [CGRect])?
    /// Watches for a menu that was slow to open.
    var lateMenu: Task<Void, Never>?
    /// A helper's and Claude's are the same: there is one app in front, and what is on in an app is on for both.
    let front: FrontKeeper
    let switches: AppSwitches
    /// Whose work this is: a helper's by its number, or 0.
    let worker: Int
    /// What a helper is still putting back in its app.
    fileprivate(set) var tidying: [Task<Void, Never>] = []
    /// Pulled once the user presses Stop. Each request has one of its own.
    fileprivate(set) var brake = Brake()

    /// The numbers of the controls of each app Claude has worked in during this conversation, and the next that is free.
    private var books: [pid_t: (app: MenuApp, book: ControlBook)] = [:]
    var nextNumber = 1

    init(front: FrontKeeper? = nil, switches: AppSwitches? = nil, worker: Int = 0) {
        (self.front, self.switches, self.worker) = (front ?? FrontKeeper(), switches ?? AppSwitches(), worker)
    }

    var isOn: Bool { place != nil }

    /// Claude works beside the user, who goes on in another app, by what they have said and what it has done so far. What they see
    /// of it goes by this.
    var isBeside: Bool { consent != .given && (hasBegun || wish != .none) }
    /// Nothing is done on the whole screen, which the user keeps until they say otherwise. After a turn that ended in a window, nor
    /// is it until Claude has looked where it is now.
    var isUsersScreen: Bool { isBeside || (consent != .given && windowWasLeft) }

    /// The user has said something more while Claude works on their request, which can change where they want it done. As with
    /// the request itself, what is found in the words only decides what Wingsuit lets Claude do without a question.
    func hears(_ more: String) {
        switch BackgroundWish.place(in: more) {
        case .background?:
            givesScreenBack = usedScreen
            (isToBeSeen, isOnlyToSee) = (false, false)
            wish = .asked
            // They want it back.
            if consent == .given { consent = .notAsked }
        case .screen?:
            // Claude tells Wingsuit that they have agreed to it (bring_to_front), and is no longer kept from it.
            givesScreenBack = false
            wish = .none
        case nil: break
        }
    }

    /// Claude has read that. After a no to its question about the screen, the user may mean something else by now: it can
    /// tell, and may ask again.
    func claudeHasRead() {
        if consent == .refused { consent = .notAsked }
    }

    fileprivate func book(of app: MenuApp, _ isRunning: (MenuApp) -> Bool) -> ControlBook {
        // Its number may belong to another app by now.
        books = books.filter { isRunning($0.value.app) }
        var book = place?.app == app ? place?.book ?? ControlBook() : books[app.processID]?.book ?? ControlBook()
        book.next = max(book.next, nextNumber)
        book.beginAnew()
        return book
    }
    fileprivate func keep(_ book: ControlBook, of app: MenuApp) {
        books[app.processID] = (app, book)
        nextNumber = max(nextNumber, book.next)
    }

    /// Claude's conversation begins anew, or goes on from a summary.
    func forgetConversation(isNew: Bool) {
        mustTellAll = true
        guard isNew else { return }
        windowWasLeft = false
        books = [:]
    }
}

/// What Wingsuit has switched on in other apps, so that they say what is in their windows. It takes a web browser a
/// few seconds to begin, and some of its speed for as long as it is on: so it stays on for a while after a request, in
/// case another follows, and is switched off again then.
@MainActor
final class AppSwitches {
    private var on: [(ui: AppInterface, attribute: ElementAttribute)] = []
    private var serial = 0
    /// They are to be switched off after a while, which has begun.
    private var isWaiting = false
    /// How long after the last request, in seconds.
    var staysOnFor = 150.0

    var isEmpty: Bool { on.isEmpty }

    func note(_ ui: AppInterface, _ attribute: ElementAttribute) {
        if !on.contains(where: { $0.ui.app == ui.app && $0.attribute == attribute }) { on.append((ui, attribute)) }
    }

    /// In use again: nothing is switched off for now.
    func keep() {
        serial += 1
        isWaiting = false
    }

    /// Nothing is in use any more. Requests that have nothing to do with it don't put it off.
    func turnOffLater() {
        guard !on.isEmpty, !isWaiting else { return }
        isWaiting = true
        serial += 1
        let current = serial
        Task { [weak self] in
            await snooze(self?.staysOnFor ?? 0)
            guard let self, self.serial == current else { return }
            self.turnOff()
        }
    }

    func turnOff() {
        serial += 1
        isWaiting = false
        for (ui, attribute) in on { Task { _ = await ui.asking { $0.set($0.app, attribute, .flag(false)) } } }
        on = []
    }

    /// As Wingsuit quits: there is no later. An app that doesn't answer isn't waited for.
    func turnOffAtQuit() {
        let left = on
        on = []
        serial += 1
        guard !left.isEmpty else { return }
        let isDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            for (ui, attribute) in left where !ui.isOwnProcess { _ = ui.set(ui.app, attribute, .flag(false)) }
            isDone.signal()
        }
        _ = isDone.wait(timeout: .now() + 0.4)
    }
}

extension ToolRouter {
    // MARK: Which way a call goes

    /// Whether a tool call is carried out in the background now.
    func goesToBackground(_ tool: ToolName) -> Bool {
        switch tool {
        case .useApp, .bringToFront: return true
        // Looking and waiting are about the window then, too. What has nothing to do with the screen goes its usual way.
        case .screenshot, .highlight, .wait: return background.isOn
        default: return background.isOn && tool.usesScreen
        }
    }

    /// Why the pointer, the keyboard or what is in front isn't touched now, if it isn't: Claude has begun in the background,
    /// or the user wants it there.
    func refusalToTakeScreen(_ tool: ToolName, _ arguments: JSONValue) -> String? {
        let work = background
        // Also where they have let Claude have the screen before.
        if helpersAreWorking() { return HelperPrompts.screenIsUsers }
        // Each action is looked at anew, until one is done there.
        work.goesOnInFront = false
        if let refusal = refusalAfterLeaving(tool) { return refusal }
        // What goes over a selection is typed where that is, in front, and nowhere else (`keysOnlyFor`).
        if work.isUsersScreen, !work.isMeantInFront, keysOnlyFor == nil, !isDoneInFront(tool, arguments) {
            if needsPictureFirst(tool, arguments) { return BackgroundWording.looksFirst }
            // Unless they have asked for the background, an app or a page that Claude opens is what they want to see.
            let isToBeSeen = !work.hasBegun && work.wish != .asked && [.openApp, .openURL].contains(tool)
            if !isToBeSeen {
                Log.write("Not done: \(tool.rawValue) on the whole screen, which the user keeps")
                return work.hasBegun ? BackgroundWording.takesScreen
                    : work.windowWasLeft ? BackgroundWording.windowWasLeft : work.wish == .always ? refusalByTheSwitch() : BackgroundWording.wantsBackground
            }
        }
        return ToolArguments(arguments).has("control") ? BackgroundWording.noControls : nil
    }

    // MARK: In the app the user is in

    /// The app the user is in, if Claude may work there.
    func usersOwnApp() -> MenuApp? {
        guard let app = menuHooks.appInFront(), app.processID != getpid(), app.bundleID != Bundle.main.bundleIdentifier, backgroundHooks.isOrdinary(app),
              !OffLimits.contains(offLimitsApps(), app.bundleID) else { return nil }
        return app
    }

    /// The app the user made this request in, while they are still there, nothing but the switch in Settings asks for the background, and Claude hasn't
    /// begun in it.
    private var appAskedFrom: MenuApp? {
        let work = background
        guard work.wish == .always, !work.hasBegun, work.consent == .notAsked, let app = work.askedIn, isStillIn(app) else { return nil }
        return app
    }
    /// The same if the request is about that app, as far as Wingsuit can tell. Then there is nothing to take from them, and nothing to ask. With
    /// anything else, such as “search the web for flights”, the window they are reading in is theirs.
    private var appAtHand: MenuApp? {
        let work = background
        return appAskedFrom.flatMap { work.saysWhatIsInFront || work.pointsAtScreen || work.isNamed($0) ? $0 : nil }
    }
    /// The app in front, where that can be what the user means: the one they asked from, or one that Claude has put there since. Nil once they have
    /// gone to another, where they are at work on something else.
    private var appTheyMayMean: MenuApp? {
        guard let here = usersOwnApp(), here.processID == background.askedIn?.processID || background.front.hasBrought(here) else { return nil }
        return here
    }
    private func isStillIn(_ app: MenuApp) -> Bool {
        backgroundHooks.frontApp()?.processID == app.processID && !OffLimits.contains(offLimitsApps(), app.bundleID)
    }
    /// Whether they are in another app by now. One of Wingsuit's own windows is none, and for a moment there may be nothing in front at all.
    private func hasLeft(_ app: MenuApp) -> Bool { menuHooks.appInFront().map { $0.processID != app.processID } ?? false }

    /// What Claude is told once they are in another app: a terminal can't be used in the background instead, and nor can what they have quit.
    private func wentElsewhere(from app: MenuApp) -> String {
        guard backgroundHooks.isRunning(app) else { return BackgroundWording.hasQuit(app.name) }
        return CommandApps.contains(app.bundleID) ? BackgroundWording.runsCommands(app.name) : BackgroundWording.wentElsewhere(app.name)
    }
    /// The same before Claude has begun. An app that only comes up now, as they had asked for it before, may be what they mean.
    private func isNoLonger(in app: MenuApp) -> String {
        guard let here = usersOwnApp() else { return wentElsewhere(from: app) }
        if let coming = background.stillToCome, here.bundleID?.lowercased() == coming {
            background.knowsWhatCameUp = true
            return BackgroundWording.hasComeUp(here.name)
        }
        // What they have added there since may be about that one.
        let addedThere = background.addedIn?.processID == here.processID && here.processID != app.processID
        return wentElsewhere(from: app) + (addedThere ? BackgroundWording.saidMoreIn(here.name) : "")
    }

    /// Claude has a new picture of the whole screen. Told before that the app Wingsuit was still opening as the user asked has come up, it knows what it
    /// sees, and it is as if they had asked from there. A picture alone doesn't do: an app is in front before its windows are, one that is only starting
    /// by a second or more, and until then the picture shows what the user was in before.
    func noteAppThatCameUp() {
        let work = background
        guard work.knowsWhatCameUp, let coming = work.stillToCome, !work.hasBegun, !work.usedScreen, let here = usersOwnApp(), here.bundleID?.lowercased() == coming else { return }
        (work.askedIn, work.stillToCome) = (here, nil)
    }

    /// The user pointed at something in the app they asked from, as with “delete this email”, and is in another by now: what Claude has chosen for that
    /// would do something there, such as delete a file. Not once Claude has done something on the screen, as it may have opened that app itself.
    private func refusalAfterLeaving(_ tool: ToolName) -> String? {
        let work = background
        guard work.pointsAtScreen, work.isMeantInFront, work.isUsersScreen, !work.usedScreen, keysOnlyFor == nil, ![.openApp, .openURL].contains(tool),
              let app = work.askedIn, hasLeft(app) else { return nil }
        Log.write("Not done: \(tool.rawValue), as the user has gone to another app since they asked")
        return isNoLonger(in: app)
    }

    /// Why nothing is done on the screen with nothing but the switch in Settings against it. That what is in front of them may be meant is only said
    /// while that can be.
    private func refusalByTheSwitch() -> String {
        let work = background
        if appTheyMayMean != nil { return BackgroundWording.prefersBackground }
        if work.saysWhatIsInFront, !work.usedScreen, let app = work.askedIn, hasLeft(app) { return isNoLonger(in: app) }
        return BackgroundWording.prefersBackgroundElsewhere
    }

    /// Whether Claude does something in the app in front that it was told of with the request, and nowhere else. A click on another app's window or in
    /// the Dock, and a shortcut to another app, are what the user keeps the screen from.
    private func isDoneInFront(_ tool: ToolName, _ arguments: JSONValue) -> Bool {
        guard background.saysWhatIsInFront, !background.windowWasLeft, let app = appAtHand, let steps = steps(tool, arguments), !steps.isEmpty else { return false }
        // Where the pointer is left for a click that names no place.
        var pointer = input.pointerLocation()
        func isThere(_ place: CGPoint) -> Bool { app.bundleID != nil && AppLookup.current.appAtPoint(place)?.bundleID == app.bundleID }
        for step in steps {
            let arguments = ToolArguments(step.arguments)
            switch step.tool {
            case .wait, .typeText: break
            case .pressKey:
                if (try? KeyPresses(arguments))?.combo?.leadsElsewhere == true { return false }
            case .chooseMenu:
                if let name = (try? MenuPath.namedApp(arguments)) ?? nil, menuHooks.app(name)?.processID != app.processID { return false }
            case .click, .drag, .scroll, .moveMouse:
                guard let spots = try? spots(of: step), (spots.isEmpty ? [pointer] : spots).allSatisfy(isThere) else { return false }
                pointer = spots.last ?? pointer
            default: return false
            }
        }
        background.goesOnInFront = true
        return true
    }

    /// The same, but the picture that was to come with the request wasn't there in time: Claude can't know any place yet.
    private func needsPictureFirst(_ tool: ToolName, _ arguments: JSONValue) -> Bool {
        background.saysWhatIsInFront && !background.windowWasLeft && lastMapping == nil && appAtHand != nil && steps(tool, arguments)?.contains { ActionBatch.spotCount($0) > 0 } == true
    }

    private func steps(_ tool: ToolName, _ arguments: JSONValue) -> [ActionBatch.Step]? {
        tool == .doActions ? try? ActionBatch.steps(from: arguments) : [ActionBatch.Step(tool: tool, arguments: arguments)]
    }

    /// Claude meant to work in the background in the very app the user has asked from, where nothing but their own window is left. Rather than have it ask for
    /// what they have in front of them anyway, it goes on right there, to the end of the request, as without the switch.
    /// - Parameter window: where their window is.
    private func goOnInFront(in app: MenuApp, window: CGRect?, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult {
        let work = background
        // The rest of their sentence would mix with what Claude types.
        if !(await userPauses(stopped: stopped)) {
            if stopped() { return .failure(Self.stoppedMessage) }
            noteEndedEarly(useID)
            return .text(BackgroundWording.screenInUse(app.name))
        }
        // They may have said something else meanwhile, or gone away.
        guard work.wish == .always else { return .failure(BackgroundWording.userIsIn(app.name)) }
        guard isStillIn(app) else { return .failure(wentElsewhere(from: app)) }
        Log.write("The user is in the app that is meant, so Claude goes on in front of them")
        if let useID { wentOnInFront[useID] = app.name }
        (work.hasBegun, work.windowWasLeft, work.wish, work.usedScreen) = (false, false, .none, true)
        work.front.lend(backgroundHooks)
        onTakingScreen(true)
        work.touchesAfterAction = userTouchCount()
        workOnDisplay(with: window)
        return await afterAction(BackgroundWording.isHereWithThem(app.name), settle: .none, stopped: stopped)
    }

    private func workOnDisplay(with window: CGRect?) {
        guard let window, let display = Displays.all().first(where: { Displays.bounds($0).contains(CGPoint(x: window.midX, y: window.midY)) }) else { return }
        workOn(display)
    }

    /// Claude is about to use the pointer, the keyboard or what is in front, and may: apps come forward as it opens them.
    func takeScreen(for tool: ToolName) {
        // What they pointed at is done there to its end, as without the switch.
        if background.isMeantInFront, ![.openApp, .openURL].contains(tool) { background.wish = .none }
        background.usedScreen = true
        background.front.lend(backgroundHooks)
        if [.openApp, .openURL, .chooseMenu].contains(tool) { background.front.expectAnother() }
        onTakingScreen(true)
    }

    /// A new request begins.
    func beginBackground() {
        let work = background
        endBackground()
        if helper != nil {
            // Who is in front, the lead's keeps up with.
            work.brake = Brake()
            return
        }
        work.front.stop()
        work.brake = Brake()
        work.front.sinceSpaceChange = { [weak self] in self?.spaces.sinceChange() ?? .infinity }
        work.front.isOffLimits = { [weak self] app in self.map { OffLimits.contains($0.offLimitsApps(), app.bundleID) } ?? false }
        work.front.hide = { [weak self] app in self?.hideApp(AppIdentity(bundleID: app.bundleID ?? "", name: app.name)) ?? false }
        work.askedIn = usersOwnApp()
        work.stillToCome = work.front.comingForUser(backgroundHooks).flatMap { $0 == work.askedIn?.bundleID?.lowercased() ? nil : $0 }
    }

    /// The user has gone to work themselves since Claude's last action on the screen: what is in front is theirs.
    private var userIsAtWork: Bool { background.touchesAfterAction.map { $0 != userTouchCount() } ?? false }

    /// The request is over.
    func endBackground() {
        let work = background
        let wasStopped = work.brake.isPulled
        work.brake.pull()
        if let place = work.place {
            work.windowWasLeft = true
            // Nothing that Claude opened is left lying over what the user is doing.
            tidies { _ = await self.closeMenu(in: place, from: nil) }
        }
        leaveBackground()
        // The rest is about the request, which goes on without the helper.
        guard helper == nil else { return work.front.leaves(work.worker) }
        // Lent for something, the screen goes back to where the user was. An app that was only brought forward is there to be
        // seen, and after Stop, they take over from what they see.
        work.front.finish(givesBack: (work.hasBegun || work.consent == .given || work.givesScreenBack) && work.usedScreen && !work.isToBeSeen && !wasStopped && !userIsAtWork)
        work.touchesAfterAction = nil
        work.hasBegun = false
        work.wish = .none
        work.pointsAtScreen = false
        (work.askedIn, work.addedIn, work.saysWhatIsInFront, work.goesOnInFront) = (nil, nil, false, false)
        (work.stillToCome, work.knowsWhatCameUp) = (nil, false)
        work.consent = .notAsked
        work.usedScreen = false
        work.givesScreenBack = false
        work.isToBeSeen = false
        work.isOnlyToSee = false
        work.mustTellAll = false
        work.switches.turnOffLater()
    }

    /// Claude no longer works in a window.
    /// - Parameters:
    ///   - keepsWindow: the window stays the one in use in its app, as it is to come to the front.
    ///   - goesOn: Claude goes on in another app at once.
    func leaveBackground(keepsWindow: Bool = false, goesOn: Bool = false) {
        guard let place = background.place else { return }
        background.keep(place.book, of: place.app)
        background.place = nil
        background.mayBeIgnored = false
        forgetPicture()
        if !goesOn { onBackgroundChanged(nil) }
        // The user finds the app as they left it, with their own window in use there.
        guard !keepsWindow, let before = place.inUseBefore, place.window?.element == before.ours, !background.front.userIsIn(place.app.processID, backgroundHooks) else { return }
        let ui = backgroundHooks.interface(place.app)
        tidies {
            await ui.asking { ui in
                // macOS may not say yet that the user is there: see `FrontKeeper.userIsOrComes`.
                guard WindowInUse.now(ui) == before.ours, ui.isThere(before.theirs), ui.value(ui.app, .isInFront)?.flag != true else { return }
                _ = WindowInUse.make(before.theirs, ui)
            }
        }
    }

    /// Puts something back in an app. Whoever goes to a helper's app after it waits for that.
    private func tidies(_ work: @escaping @MainActor () async -> Void) {
        let task = Task { await work() }
        if helper != nil { background.tidying.append(task) }
    }

    /// Carries out a tool call in the background.
    func callInBackground(_ tool: ToolName, _ input: JSONValue, coveredByApproval: Bool, useID: String?,
                          stopped: @escaping () -> Bool) async -> MCPToolResult {
        let arguments = ToolArguments(input)
        do {
            switch tool {
            case .bringToFront:
                return try await bringToFront(arguments, coveredByApproval: coveredByApproval, useID: useID, stopped: stopped)
            case .doActions:
                return await doActionsInBackground(input, coveredByApproval: coveredByApproval, useID: useID, stopped: stopped)
            case .screenshot:
                if arguments.has("display") { return .failure(BackgroundWording.noOtherDisplay) }
                return await afterBackgroundAction("", settle: .none, whole: true, stopped: stopped)
            case .highlight:
                return .failure(BackgroundWording.noCircles)
            case .openApp:
                return .failure(BackgroundWording.opensInFront)
            default: break
            }
            let step = ActionBatch.Step(tool: tool, arguments: input)
            if tool == .useApp {
                if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return .failure(refusal) }
                // In a terminal the user is in themselves, they see what is run.
                if keysOnlyFor == nil, askLevel != .everyAction, let app = appAtHand, CommandApps.contains(app.bundleID), arguments.names("app"),
                   let name = try arguments.optionalString("app")?.trimmed, menuHooks.app(name)?.processID == app.processID {
                    return await goOnInFront(in: app, window: nil, useID: useID, stopped: stopped)
                }
                if let refusal = try terminalRefusal(arguments) { return .failure(refusal) }
            } else {
                try checkInBackground(step)
            }
            let goesBack = tool == .useApp && !arguments.names("app")
            var allowed: AppElement?
            if tool.operatesComputer, askLevel == .everyAction, !coveredByApproval, !goesBack {
                switch try await askInBackground([step], before: tool.rawValue, useID: useID, stopped: stopped) {
                case .refused(let result): return result
                case .allowed(let controls): allowed = controls[0]
                }
            }
            if stopped() { return .failure(Self.stoppedMessage) }
            if tool == .useApp { return try await useApp(arguments, useID: useID, stopped: stopped) }
            switch try await actInBackground(tool, arguments, allowed: allowed, stopped: stopped) {
            case .done(let summary, let settle):
                return await afterBackgroundAction(summary, settle: settle, stopped: stopped)
            case .cutShort(let summary):
                noteEndedEarly(useID)
                return await afterBackgroundAction(summary, settle: .none, stopped: stopped)
            case .notDone(let message):
                return .failure(message)
            }
        } catch {
            // What went wrong can name an app, a window or a control: none of that is logged.
            return .failure(Self.explanation(of: error))
        }
    }

    // MARK: use_app

    /// A terminal, open or not, isn't used where the user can't see it. Said before they are asked about it, which would be for nothing.
    private func terminalRefusal(_ arguments: ToolArguments) throws -> String? {
        // An app by that very name comes first, open or not: “Mail” isn't Proton Mail, although that is open.
        guard keysOnlyFor == nil, let name = try arguments.optionalString("app")?.trimmed,
              menuHooks.app(name).map({ CommandApps.contains($0.bundleID) }) ?? CommandApps.hasOne(called: name) else { return nil }
        Log.write("Not done: working in a terminal in the background")
        // As with any other app that can't be used there.
        background.hasBegun = true
        background.windowWasLeft = false
        if background.consent != .given { onTakingScreen(false) }
        return BackgroundWording.runsCommands(name)
    }

    private func useApp(_ arguments: ToolArguments, useID: String?, stopped: @escaping () -> Bool) async throws -> MCPToolResult {
        guard arguments.names("app"), let name = try arguments.optionalString("app")?.trimmed else { return await goBackToScreen(stopped: stopped) }
        guard keysOnlyFor == nil else { return .failure(BackgroundWording.rewriting) }
        // Asked for by name, it would only show its chat.
        guard !OffLimits.namesMatch(name, "Wingsuit") else { return .failure(BackgroundWording.itself) }
        let title = try arguments.optionalString("window")
        // Asked about before every action, the user has only allowed what was to happen in the background.
        let atHand = askLevel == .everyAction ? nil : appAtHand
        // Whether it works out or not.
        if helper == nil { leaveScreenToUser() }
        says(.useApp, arguments)
        // An app by that very name comes first, open or not: “Mail” isn't Proton Mail, although that is open.
        var app = openApp(called: name)
        if helper == nil { await handScreenBack(for: app, unless: stopped) }
        if stopped() { return .failure(Self.stoppedMessage) }

        var isNew = false
        if app == nil {
            // One after the other: “the one app that has opened since” could be somebody else's.
            let opened = try await background.front.turns.run { try await self.open(name, stopped: stopped) }
            if stopped() { return .failure(Self.stoppedMessage) }
            switch opened {
            case .found(let found, let wasOpened): (app, isNew) = (found, wasOpened)
            case .notFound: app = helper == nil ? similarApp(to: name) : nil
            case .notThere(let message):
                noteEndedEarly(useID)
                return .text(message)
            }
        }
        guard let app else { return .failure("No application named “\(BackgroundWording.shown(name))” was found on this Mac.") }
        switch await enter(app, titled: title, justOpened: isNew, stopped: stopped) {
        case .failure(let message):
            if message.isUsersPlace, let atHand, atHand.processID == app.processID { return await goOnInFront(in: atHand, window: message.window, useID: useID, stopped: stopped) }
            return .failure(message.text)
        case .success(let notes):
            return await afterBackgroundAction(notes.joined(separator: " "), settle: isNew ? .openedApp : .none, whole: true, isFirst: true, stopped: stopped)
        }
    }

    /// From here on, the user keeps the screen until they say otherwise.
    func leaveScreenToUser() {
        background.hasBegun = true
        background.windowWasLeft = false
        if background.consent != .given || !background.isOn { onTakingScreen(false) }
    }

    /// After Claude has had the screen, they get it back first, with the app they were in. What they wanted to see stays, and so does
    /// what Claude has only opened for them, unless that is where it goes on itself.
    /// - Parameters:
    ///   - app: where it goes on.
    ///   - forHelper: that is a helper, beside which Claude goes on itself.
    func handScreenBack(for app: MenuApp?, forHelper: Bool = false, unless stopped: () -> Bool = { false }) async {
        await background.front.handingBack.run {
            // Somebody else may have had their turn first.
            if stopped() { return }
            let front = backgroundHooks.frontApp()
            if background.isToBeSeen {
                await leaveToBeSeen()
            } else {
                await background.front.begin(backgroundHooks, givesBack: !userIsAtWork && (background.consent == .given || background.givesScreenBack || front != nil && app?.processID == front?.processID),
                                             forHelper: forHelper)
            }
            background.givesScreenBack = false
        }
    }

    /// Whether an app is only in front because Claude has opened it there. Once somebody goes on in it in the background, the user gets theirs back.
    func givesWay(_ app: pid_t) -> Bool {
        guard let front = backgroundHooks.frontApp(), front.processID == app else { return false }
        return background.front.hasBrought(front) && !background.isToBeSeen && !userIsAtWork
    }

    /// The app by this very name, if it is open. A helper's is known by more than that.
    private func openApp(called name: String) -> MenuApp? {
        guard let its = helper?.app else { return menuHooks.app(name) }
        return backgroundHooks.runningApps().first(where: its.isSame) ?? (its.bundleID == nil ? menuHooks.app(name) : nil)
    }

    private enum AppOpening {
        case found(MenuApp, isNew: Bool)
        case notFound
        /// It is on its way, or goes by another name: what to tell Claude.
        case notThere(String)
    }

    private func open(_ name: String, stopped: @escaping () -> Bool) async throws -> AppOpening {
        // Somebody else may have opened it by now.
        if stopped() { return .notFound }
        if let app = openApp(called: name) { return .found(app, isNew: true) }
        // Opening one can take it to the front all the same: then the user's goes back there.
        background.front.acting(in: nil, by: background.worker)
        let before = Set(backgroundHooks.runningApps().map(\.processID))
        if SafeMode.isOn { openingRecorder?(.app(name)) }
        guard await backgroundHooks.open(try appName(ToolArguments(["name": .string(name)]))) else { return .notFound }
        if let app = await waiting(8, stopped, { self.openApp(called: name) }) { return .found(app, isNew: true) }
        // It goes by another name than it was asked for: the one app that has opened since.
        let new = backgroundHooks.runningApps().filter { !before.contains($0.processID) }
        if new.count == 1 { return .found(new[0], isNew: true) }
        return .notThere(new.isEmpty ? BackgroundWording.slowToOpen(name) : BackgroundWording.unknownName(name, opened: new.map(\.name)))
    }

    /// The open app a name stands for that isn't quite the name of any.
    func similarApp(to name: String) -> MenuApp? {
        let apps = backgroundHooks.runningApps()
        return AppNameGuess.pick(name, among: apps.map(\.name)).map { apps[$0] }
    }

    struct Message: Error {
        var text: String
        /// Only the window the user is in themselves would do, and where that is.
        var isUsersPlace = false
        var window: CGRect?
        init(_ text: String) { self.text = text }
        static func usersPlace(_ text: String, _ window: BackgroundWindow?) -> Message {
            Log.write("Not done: working in the background where the user is themselves")
            var message = Message(text)
            (message.isUsersPlace, message.window) = (true, window?.frame)
            return message
        }
        static func elsewhere(_ app: String) -> Message {
            Log.write("Not done: working in the background in an app that only has windows in another Space")
            return Message(BackgroundWording.onlyElsewhere(app))
        }
    }

    /// Makes an app the one Claude works in. Returns what to tell Claude about it.
    func enter(_ app: MenuApp, titled title: String?, justOpened: Bool, stopped: @escaping () -> Bool) async -> Result<[String], Message> {
        guard app.processID != getpid(), app.bundleID != Bundle.main.bundleIdentifier else { return .failure(.init(BackgroundWording.itself)) }
        // It may go by another name than the ones the list knows.
        guard !OffLimits.contains(offLimitsApps(), app.bundleID) else {
            Log.write("Not done: working in an off-limits app in the background")
            return .failure(.init(OffLimits.refusal(app.name)))
        }
        guard !CommandApps.contains(app.bundleID) else {
            Log.write("Not done: working in a terminal in the background")
            return .failure(.init(BackgroundWording.runsCommands(app.name)))
        }
        if let refusal = await whyNotIn(app, stopped: stopped) {
            Log.write("Not done: working in an app that isn't free")
            return .failure(.init(refusal))
        }
        helper?.isIn(app)
        background.switches.keep()
        background.front.acting(in: app.processID, by: background.worker)
        let engine = await backgroundHooks.engine(app)
        let bare = backgroundHooks.interface(app)
        let ui = bare.stopping(with: background.brake)
        if stopped() { return .failure(.init(Self.stoppedMessage)) }

        func windows() async -> [BackgroundWindow]? { await ui.asking { BackgroundWindow.all(of: $0) } }
        func hasOne(_ windows: [BackgroundWindow]?) -> Bool { windows?.contains { $0.isUsual } == true }
        var found = await windows()
        if justOpened {
            let began = Date()
            found = await waiting(8, stopped, looking: 0.15) {
                let now = await windows()
                // While the user is in another Space, such as that of an app in full screen, its windows open where they aren't told of.
                let isElsewhere = Date().timeIntervalSince(began) > 3 && self.spaces.isOnlyElsewhere(app.processID)
                return hasOne(now) || isElsewhere ? now : nil
            } ?? found
            if found != nil, !hasOne(found), spaces.isOnlyElsewhere(app.processID) { return .failure(.elsewhere(app.name)) }
        }
        // Where the user is themselves, nothing is opened, and their window is theirs.
        let userIsThere = background.front.userIsIn(app.processID, backgroundHooks)
        if !justOpened, found != nil, !hasOne(found) {
            if spaces.isOnlyElsewhere(app.processID) { return .failure(.elsewhere(app.name)) }
            if userIsThere { return .failure(.usersPlace(BackgroundWording.userIsInOnly(app.name), nil)) }
            // As a click on its icon in the Dock would, but in the background: most apps open a window then.
            found = await background.front.turns.run {
                if stopped() { return nil }
                background.front.acting(in: app.processID, by: background.worker)
                _ = await backgroundHooks.open(app.name)
                return await waiting(3, stopped, looking: 0.15) {
                    let now = await windows()
                    return hasOne(now) ? now : nil
                }
            } ?? found
        }
        if stopped() { return .failure(.init(Self.stoppedMessage)) }
        guard let found else { return .failure(.init(BackgroundWording.notAnswering(app.name))) }
        let asked = title?.trimmed ?? ""
        var window = WindowGuess.pick(titled: title, among: found)
        let inUse = userIsThere ? await ui.asking { WindowInUse.now($0) } : nil
        let theirs = found.first { $0.element == inUse }
        if window == nil, !asked.isEmpty, !found.isEmpty {
            return .failure(.init(BackgroundWording.noSuchWindow(asked, app.name, found.filter { $0.element != theirs?.element }.map(\.title))))
        }
        if userIsThere {
            if !asked.isEmpty {
                // Without a word from the app about which it is, any may be.
                if theirs == nil || window?.element == theirs?.element { return .failure(.usersPlace(BackgroundWording.userIsIn(app.name), theirs)) }
            } else {
                window = theirs.flatMap { theirs in WindowGuess.pick(titled: nil, among: found.filter { $0.isUsual && $0.element != theirs.element }) }
                if window == nil { return .failure(.usersPlace(BackgroundWording.userIsInOnly(app.name), theirs ?? found.first)) }
            }
        }
        if let window { await wake(engine, bare, window, of: app, stopped: stopped) }
        if stopped() { return .failure(.init(Self.stoppedMessage)) }

        var place = BackgroundWork.Place(app: app, engine: engine, ui: ui, window: window)
        place.known = Set(found.map(\.element))
        place.lookedAt = ProcessInfo.processInfo.systemUptime
        place.others = found.filter { $0.isUsual && $0.element != window?.element }
        place.usersWindow = inUse
        (place.palettes, place.theirs) = await smallWindows(of: place, over: window, among: found, inUse: inUse, floating: userIsThere ? [] : nil)
        if stopped() { return .failure(.init(Self.stoppedMessage)) }
        // Getting here took a moment, in which a helper may have been given this very app.
        if let refusal = whyTaken(app) { return .failure(.init(refusal)) }
        // A control keeps its number, in whatever window, and whatever other app Claude has been to since.
        place.book = background.book(of: app, backgroundHooks.isRunning)
        let before = background.place
        let isAnother = before?.app.processID != app.processID
        if let before, !isAnother {
            place.inUseBefore = before.inUseBefore
            place.menuButtons = before.menuButtons
            place.vain = before.vain
        } else {
            leaveBackground(goesOn: true)
            background.acted = nil
        }
        background.place = place
        forgetPicture()
        frontBeforeAction = nil
        afterLastAction = nil
        putPointersAway()
        if isAnother { onBackgroundChanged(app) }

        guard let window else { return .success([BackgroundWording.noWindow(app.name)]) }
        var notes = [BackgroundWording.began(window: window.title, app: app.name)]
        if let others = BackgroundWording.otherWindows(place.others.filter { $0.element != theirs?.element }.map(\.title)) { notes.append(others) }
        if theirs != nil { notes.append(BackgroundWording.userIsBeside(app.name)) }
        if engine.drawsOnlyWhatIsSeen { notes.append(BackgroundWording.drawsOnlyWhatIsSeen) }
        return .success(notes)
    }

    /// Has an app say what is in its windows, if it only does once it is told to, and waits until it does.
    private func wake(_ engine: AppEngine, _ ui: AppInterface, _ window: BackgroundWindow, of app: MenuApp, stopped: @escaping () -> Bool) async {
        guard engine.isForPages else { return }
        var isNew = false
        for attribute in engine.switches where !stopped() {
            // On already, for somebody who uses VoiceOver, say: then it stays that way.
            if await ui.asking({ $0.value($0.app, attribute)?.flag }) == true { continue }
            // Some apps say that they don't know it, and go by it all the same.
            if await ui.asking({ $0.set($0.app, attribute, .flag(true)) }) == .gone { continue }
            background.switches.note(ui, attribute)
            isNew = true
        }
        // Stopped meanwhile, and nothing else is under way: nobody else would see to it.
        if stopped(), !background.hasBegun, helper == nil { background.switches.turnOffLater() }
        let began = Date()
        // One that has been told before only takes as long if there is no page to say anything about.
        // Chrome's engine doesn't begin to tell while nothing of its window can be seen, however long one waits.
        let isInVain = engine.isChromes ? await isOutOfSight(window, app) : false
        let time = isInVain ? 0 : isNew ? engine.wakingTime : min(engine.wakingTime, 0.4)
        let isAwake: Bool? = await waiting(time, stopped, looking: 0.1) { await ui.asking { AppEngine.isAwake(window.element, $0) } ? true : nil }
        Log.write("An app that draws web pages \(isAwake == true ? "says" : "doesn't say") what is in its window after \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
    }

    private func isOutOfSight(_ window: BackgroundWindow, _ app: MenuApp) async -> Bool {
        let look = backgroundHooks.isOutOfSight
        return await Task.detached(priority: .userInitiated) { look(window, app.processID) }.value
    }

    /// Whether Chrome's engine hasn't said what is on a page, because nothing of its window can be seen.
    private func isDark(_ window: BackgroundWindow, _ contents: WindowContents, _ place: BackgroundWork.Place) async -> Bool {
        guard place.engine.isChromes, !contents.stoppedAnswering, !contents.controls.contains(where: \.isInWebPage),
              !(await place.ui.asking { AppEngine.isAwake(window.element, $0) }) else { return false }
        return await isOutOfSight(window, place.app)
    }

    private func goBackToScreen(stopped: @escaping () -> Bool) async -> MCPToolResult {
        leaveBackground()
        background.windowWasLeft = false
        let words = helpersAreWorking() ? HelperPrompts.canOnlyLook : background.isUsersScreen ? BackgroundWording.backToScreen : BackgroundWording.backToScreenFreely
        return await afterAction(words, settle: .none, stopped: stopped)
    }

    /// Looks again and again until there is an answer, for so many seconds at most.
    func waiting<Answer>(_ seconds: Double, _ stopped: () -> Bool, looking interval: Double = 0.1, _ look: () async -> Answer?) async -> Answer? {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if let answer = await look() { return answer }
            guard Date() < deadline, !stopped(), !Task.isCancelled else { return nil }
            await snooze(interval)
        }
    }

    // MARK: bring_to_front

    /// What the user wanted to see is where they are from here on, as Claude goes on with something else. If nothing but that has given
    /// it the screen, it has to ask for it like at first.
    private func leaveToBeSeen() async {
        await background.front.begin(backgroundHooks, givesBack: false)
        background.isToBeSeen = false
        guard background.isOnlyToSee else { return }
        background.isOnlyToSee = false
        background.consent = .notAsked
        onTakingScreen(false)
    }

    /// Takes over the screen after all, once the user has said that it may.
    private func bringToFront(_ arguments: ToolArguments, coveredByApproval: Bool, useID: String?, stopped: @escaping () -> Bool) async throws -> MCPToolResult {
        if helpersAreWorking() { return .failure(HelperPrompts.screenIsUsers) }
        /// Nil if it isn't open yet.
        let app: MenuApp?
        let name: String
        let saysTheyAgree = try arguments.optionalBool("user_agreed") == true
        if arguments.names("app"), let asked = try arguments.optionalString("app")?.trimmed {
            if let refusal = try offLimitsRefusal(.bringToFront, arguments, points: []) { return .failure(refusal) }
            guard !OffLimits.namesMatch(asked, "Wingsuit") else { return .failure(BackgroundWording.itself) }
            let inIt = background.place.flatMap { AppNameGuess.isMeant(asked, for: $0.app.name) ? $0.app : nil }
            // An app that only has the name among others isn't meant when there is one by just that name.
            let isInstalled = backgroundHooks.isInstalled(asked)
            app = menuHooks.app(asked) ?? inIt ?? (isInstalled ? nil : similarApp(to: asked))
            // The user isn't asked about one that there may not be. A terminal only ever opens here.
            guard app != nil || isInstalled || CommandApps.hasOne(called: asked) else {
                return .failure("Not done: “\(BackgroundWording.shown(asked))” isn't open. Open it first, with use_app.")
            }
            name = try app?.name ?? appName(ToolArguments(["name": .string(asked)]))
        } else if let place = background.place {
            (app, name) = (place.app, place.app.name)
        } else if let here = appTheyMayMean, saysTheyAgree || appAskedFrom != nil {
            // What is in front of them is what is meant, unless Claude says otherwise.
            (app, name) = (here, here.name)
        } else {
            return .failure(BackgroundWording.whichApp(left: background.askedIn.flatMap { appTheyMayMean == nil && hasLeft($0) ? $0.name : nil }))
        }
        if let app {
            guard app.processID != getpid(), app.bundleID != Bundle.main.bundleIdentifier else { return .failure(BackgroundWording.itself) }
            guard !OffLimits.contains(offLimitsApps(), app.bundleID) else { return .failure(OffLimits.refusal(app.name)) }
        }
        let isInFront = app != nil && backgroundHooks.frontApp()?.processID == app?.processID
        // Where they have asked from, there is nothing to take from them. With “Before every action”, they are asked all the same.
        let isWhereTheyAsked = isInFront && askLevel != .everyAction && appAskedFrom?.processID == app?.processID
        let isAtHand = isWhereTheyAsked && appAtHand != nil
        let wantsToSee = try arguments.optionalBool("user_wants_to_see") == true
        if background.isToBeSeen, !wantsToSee, !isInFront { await leaveToBeSeen() }

        /// Not a failure, but nothing came to the front either: the chat and the history say so.
        func notDone(_ words: String) -> MCPToolResult {
            noteEndedEarly(useID)
            return .text(words)
        }
        // Unless the user keeps it, Claude has the screen as it is.
        if background.isUsersScreen {
            if background.consent == .refused { return notDone(BackgroundWording.screenRefused) }
            // A yes from an earlier request doesn't stand against what they have asked for in this one. With “Before every action”,
            // what Claude has understood isn't enough, but a yes to its own question just now is.
            let wishBefore = background.wish, hasAgreed = saysTheyAgree && wishBefore != .asked
            let asks = askLevel == .everyAction ? !coveredByApproval : askLevel != .never && !hasAgreed && !isAtHand && !(wantsToSee && background.wish != .asked)
            if asks {
                let answer = await askUser(BackgroundWording.takeOver(name, why: try arguments.optionalString("why") ?? ""))
                Log.write("Approval to take over the screen: \(answer)")
                if stopped() { return .failure(Self.stoppedMessage) }
                noteAnswered()
                switch answer {
                case .allowed: break
                case .denied:
                    background.consent = .refused
                    return notDone(BackgroundWording.screenRefused)
                case .noAnswer:
                    refuseTheRest()
                    return notDone(BackgroundWording.screenNoAnswer)
                case .cancelled: return .failure("The question was withdrawn before the user answered. Do not do it.")
                }
            } else if !(isInFront && !background.hasBegun && (hasAgreed || isAtHand) ? await userPauses(stopped: stopped) : await userIsReady(stopped: stopped)) {
                // Where nothing comes forward, they need no notice of it.
                return stopped() ? .failure(Self.stoppedMessage) : notDone(BackgroundWording.screenInUse(name))
            }
            // While Wingsuit waited for a pause, they may have asked for the background, or have left, and are at work somewhere else now.
            let isStillInFront = isInFront && app.map(isStillIn) == true
            if !asks {
                if background.wish == .asked, wishBefore != .asked { return notDone(BackgroundWording.wantsBackground) }
                if isWhereTheyAsked, !isStillInFront, !wantsToSee, let app { return notDone(wentElsewhere(from: app)) }
            }
            if hasAgreed || isAtHand, isStillInFront, !background.hasBegun {
                // What they mean is in front of them, and done there to its end, as without the switch: see `isMeantInFront`.
                background.wish = .none
            } else {
                // Brought forward from behind another app, it goes back there afterwards.
                background.consent = .given
                background.isOnlyToSee = wantsToSee && !hasAgreed && !asks && askLevel != .everyAction
            }
        } else if askLevel == .everyAction, !coveredByApproval {
            let question = BackgroundWording.question(.bringToFront, ToolArguments(["app": .string(name)]), target: nil)
            if let refusal = await ask(question, circling: [], watchingKeys: false, before: ToolName.bringToFront.rawValue, useID: useID, stopped: stopped) { return refusal }
            if stopped() { return .failure(Self.stoppedMessage) }
        } else if background.isOn, !(await userIsReady(stopped: stopped)) {
            // Asked about once already, and in the background again since: they are at work.
            return stopped() ? .failure(Self.stoppedMessage) : notDone(BackgroundWording.screenInUse(name))
        }
        if wantsToSee { background.isToBeSeen = true }

        // They may have begun to say something else meanwhile, or be writing it in the chat.
        if let said = await givingWayInList(stopped: stopped) { return notDone(said) }
        if stopped() { return .failure(Self.stoppedMessage) }

        // The window Claude worked in is the one to go on in, wherever it is, and the one the user is in now is theirs again afterwards.
        let place = background.place.flatMap { $0.app.processID == app?.processID ? $0 : nil }
        let window = place?.window
        background.windowWasLeft = false
        if let theirs = background.front.usersApp ?? backgroundHooks.frontApp(), theirs.processID != getpid(), !OffLimits.contains(offLimitsApps(), theirs.bundleID) {
            let ui = backgroundHooks.interface(theirs)
            background.front.lend(backgroundHooks, window: await ui.asking { WindowInUse.now($0) }.map { (ui, $0) })
        }
        if stopped() { return .failure(Self.stoppedMessage) }
        leaveBackground(keepsWindow: place != nil)
        background.front.lend(backgroundHooks)
        background.front.expectAnother()
        onTakingScreen(true)
        guard let app else {
            // From here on it is as with open_app.
            let opened = try await perform(.openApp, ToolArguments(["name": .string(name)]), useID: useID, stopped: stopped)
            background.touchesAfterAction = userTouchCount()
            return opened
        }
        if let place, let window {
            await place.ui.asking { ui in
                if window.isMinimized { _ = ui.set(window.element, .isMinimized, .flag(false)) }
                _ = ui.perform(window.element, .raise)
            }
        }
        // The user may have gone elsewhere since it was asked for.
        let isThereAlready = menuHooks.appInFront()?.processID == app.processID
        await menuHooks.bringForward(app)
        let isThere: Bool? = await waiting(3, stopped, looking: 0.05) { self.menuHooks.appInFront()?.processID == app.processID ? true : nil }
        if stopped() { return .failure(Self.stoppedMessage) }
        guard isThere == true else { return .failure("\(app.name) didn't come to the front. You may use the whole screen now: try open_app.") }
        background.touchesAfterAction = userTouchCount()
        workOnDisplay(with: window?.frame)
        await waitForSpace(stopped: stopped)
        // In front already, there is nothing to wait for.
        return await afterAction(BackgroundWording.hasScreen(app.name), settle: isThereAlready && place == nil ? .none : .openedApp, stopped: stopped)
    }

    /// An app or a page that Claude opens for the user to see comes up over what they do, although they have the screen. If they
    /// are typing just then, it waits for a pause, as bring_to_front does. Returns what to tell Claude if there is none.
    func whyNotSeenNow(_ tool: ToolName, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult? {
        guard background.isUsersScreen, keysOnlyFor == nil, background.front.moves.sinceKey < background.pauseInTyping else { return nil }
        if await userIsReady(stopped: stopped) {
            // They have asked for the background meanwhile.
            if background.wish == .asked {
                background.goesOnInFront = false
                return .failure(BackgroundWording.wantsBackground)
            }
            // They have gone to another app meanwhile, and what Claude has seen is no longer in front.
            guard background.goesOnInFront, let app = background.askedIn, !isStillIn(app) else { return refusalAfterLeaving(tool).map { .failure($0) } }
            background.goesOnInFront = false
            return .failure(isNoLonger(in: app))
        }
        if stopped() { return .failure(Self.stoppedMessage) }
        Log.write("Not done: \(tool.rawValue), as the user has been typing all along")
        noteEndedEarly(useID)
        return .text(BackgroundWording.stillTyping)
    }

    /// Tells the user that Claude is about to take the screen, and waits until they pause in their typing: the rest of a
    /// sentence would go into the app that comes forward. False if they never do, or on Stop.
    private func userIsReady(stopped: @escaping () -> Bool) async -> Bool {
        onNeedingScreen(true)
        defer { onNeedingScreen(false) }
        let began = UsersMoves.now, work = background
        let isReady: Bool? = await waiting(work.longestWaitForPause, stopped, looking: 0.05) {
            UsersMoves.now - began >= work.noticeShows && work.front.moves.sinceKey >= work.pauseInTyping ? true : nil
        }
        return isReady == true && !stopped()
    }

    /// The same where the user is and stays: they need no notice that something comes up, and only the end of a sentence is waited for.
    private func userPauses(stopped: @escaping () -> Bool) async -> Bool {
        if background.front.moves.sinceKey >= background.pauseInTyping { return !stopped() }
        return await userIsReady(stopped: stopped)
    }

    // MARK: What Claude sees

    /// The window as it is once an action has shown, and what has changed in its list of controls. Should the action
    /// have brought up another window of the app, such as a dialog, Claude goes on in that one.
    /// - Parameters:
    ///   - whole: all of the list is told.
    ///   - isFirst: this is the first Claude sees of the window.
    func afterBackgroundAction(_ summary: String, settle: SettleRule, whole: Bool = false, isFirst: Bool = false,
                               stopped: @escaping () -> Bool) async -> MCPToolResult {
        func failed(_ message: String) -> MCPToolResult { .failure([summary, message].filter { !$0.isEmpty }.joined(separator: " ")) }
        if stopped() { return failed(Self.stoppedMessage) }
        guard let before = background.place else { return failed(BackgroundWording.needsPlace) }
        /// Gone because of what Claude just did, as when it was told to quit it, or by itself.
        func gone(_ place: BackgroundWork.Place) -> MCPToolResult? {
            guard let gone = hasQuit(place) else { return nil }
            return summary.isEmpty ? .failure(gone) : .text("\(summary) \(BackgroundWording.quitNow(place.app.name))")
        }
        if let gone = gone(before) { return gone }
        let checksChange = background.mayBeIgnored
        background.mayBeIgnored = false
        let pictureBefore = lastPicture.map { ScreenSignature($0) }
        var words = [summary]

        // A dialog or a new document is there by now, or comes up within a moment.
        var followed = await followWindows()
        var shot: Screenshot?
        var trouble: String?
        for round in 0..<2 {
            if stopped() { return failed(Self.stoppedMessage) }
            (shot, trouble) = await pictureOfWindow(round == 0 ? settle : .none, stopped: stopped)
            guard round == 0, !settle.looksOnce, let late = await followWindows() else { break }
            followed = late
        }
        if stopped() { return failed(Self.stoppedMessage) }
        // A menu can open late, or without anybody expecting one.
        if !isFirst, let place = background.place, await closeMenu(in: place, from: nil) { words.append(BackgroundWording.closedMenu) }
        /// An app the user keeps to themselves came up because of what Claude did, which is then as good as a failure.
        let isOffLimits = background.front.broughtOffLimitsApp(for: background.worker)
        guard var place = background.place else { return failed(BackgroundWording.needsPlace) }
        if let gone = gone(place) { return gone }
        if let news = background.front.news(for: background.worker) { words.append(news) }
        if let followed { words.append(followed) }
        if place.window == nil, followed == nil, !isFirst { words.append(Self.withoutWindow(place)) }

        var list = ""
        if let window = place.window {
            // While nobody can see the window, what is new in it isn't told by itself.
            if place.engine.isChromes { await place.ui.asking { $0.catchUp(window.element) } }
            let presence = await presence(in: place)
            if presence == .here, !place.knowsOfUser { words.append(BackgroundWording.userCame) }
            background.place?.knowsOfUser = presence == .here
            let caret = await caret(in: place, presence)
            let isSlow = place.engine.isForPages, palettes = place.palettes
            let contents = await place.ui.asking { WindowReader.read(window.element, palettes: palettes, of: $0, limits: .init(seconds: isSlow ? 1.8 : 1)) }
            let isDark = await isDark(window, contents, place)
            if stopped() { return failed(Self.stoppedMessage) }
            if isDark, !place.isDark { words.append(BackgroundWording.pageIsDark(place.app.name)) }
            background.place?.isDark = isDark
            var isNewDialog = false
            if contents.stoppedAnswering, contents.controls.isEmpty {
                list = "\(place.app.name) isn't answering right now, so its controls can't be listed. Wait a moment, then take a screenshot."
            } else {
                isNewDialog = contents.sheet != nil && contents.sheet != place.sheet
                if isNewDialog, followed == nil, !isFirst { words.append(BackgroundWording.newDialog) }
                // What is behind it gets no text any more.
                if isNewDialog, caret == nil { background.place?.typing = nil }
                background.place?.sheet = contents.sheet
                place.book.next = max(place.book.next, background.nextNumber)
                place.book.take(contents)
                background.nextNumber = place.book.next
                let mapping = shot?.mapping
                list = place.book.listing(whole: whole || followed != nil || isNewDialog || background.mustTellAll, caret: caret) { control in
                    guard let mapping else { return nil }
                    // What can be seen of it: a row can go on far beyond the window.
                    let seen = control.frame.intersection(control.clip)
                    let spot = mapping.imagePoint(screenX: Double(seen.midX), screenY: Double(seen.midY))
                    return mapping.contains(imageX: spot.x, imageY: spot.y) ? CGPoint(x: spot.x, y: spot.y) : nil
                }
                background.mustTellAll = false
            }
            Log.write("Background: \(contents.controls.count) controls\(contents.ranOut ? ", cut short" : "")\(contents.leftOut > 0 ? ", \(contents.leftOut) more" : "")")
            background.place?.book = place.book
        }

        if let trouble { words.append(trouble) }
        guard let shot, let jpeg = shot.jpegData() else {
            let text = (words.filter { !$0.isEmpty } + [list]).filter { !$0.isEmpty }.joined(separator: "\n")
            return isOffLimits ? .failure(text) : .text(text)
        }
        let width = shot.mapping.imageWidth, height = shot.mapping.imageHeight
        words.append(isFirst ? BackgroundWording.caption(width: width, height: height) : "The window now, \(width)×\(height) pixels.")
        if Self.emptiness(of: shot, bytes: jpeg.count) != nil { words.append(BackgroundWording.blank) }
        if checksChange, let pictureBefore, SettleRule.isStill(pictureBefore, ScreenSignature(shot.image)), list.hasPrefix(ControlBook.asBefore) {
            words.append(place.engine.drawsOnlyWhatIsSeen ? BackgroundWording.unchangedOrOld : BackgroundWording.unchanged)
            // Another way is tried the next time, unless the picture can't tell.
            if !place.engine.drawsOnlyWhatIsSeen { background.place?.unclear?.didNothing = true }
        }
        noteImagesSent(1)
        return MCPToolResult(content: [
            .text(words.filter { !$0.isEmpty }.joined(separator: " ") + (list.isEmpty ? "" : "\n" + list)),
            .image(base64: jpeg.base64EncodedString(), mimeType: "image/jpeg"),
        ], isError: isOffLimits)
    }

    /// What Claude hears while it is in no window of the app.
    static func withoutWindow(_ place: BackgroundWork.Place) -> String {
        place.others.isEmpty ? BackgroundWording.noWindow(place.app.name)
            : BackgroundWording.inNoWindow(place.app.name, place.others.filter { $0.element != place.usersWindow }.map(\.title))
    }

    /// The title of the window Claude works in, if that is one of this app's and has one.
    func titleInBackground(of app: String) -> String? {
        guard let place = background.place, AppNameGuess.isMeant(app, for: place.app.name), let title = place.window?.title.trimmed, !title.isEmpty else { return nil }
        return title
    }

    /// If the app has quit, Claude no longer works there: what to tell it.
    func hasQuit(_ place: BackgroundWork.Place) -> String? {
        guard !backgroundHooks.isRunning(place.app) else { return nil }
        leaveBackground()
        return BackgroundWording.hasQuit(place.app.name)
    }

    /// Looks which windows the app has now: goes on in one that has just come up, or in another once the one Claude
    /// worked in has closed. Returns what to tell Claude about that.
    /// - Parameter looksForDialog: also for a dialog that has come up over the window.
    func followWindows(looksForDialog: Bool = false) async -> String? {
        guard let place = background.place else { return nil }
        let current = place.window?.element
        let userIsThere = background.front.userIsIn(place.app.processID, backgroundHooks)
        let (all, now, isThere, sheet, inUse) = await place.ui.asking { ui in
            (BackgroundWindow.all(of: ui), current.flatMap { BackgroundWindow.one($0, of: ui) }, current.map { ui.isThere($0) } ?? false,
             looksForDialog ? current.flatMap { WindowReader.sheet(on: $0, of: ui) } : nil, userIsThere ? WindowInUse.now(ui) : nil)
        }
        // Not answering just now: things are as they were, as far as can be told.
        guard let all, now != nil || !isThere, background.place?.app == place.app else { return nil }
        // An app only tells of its windows in the Space the user is in. Once they are in another one, windows that weren't
        // told of before needn't be new, and the ones that aren't any more needn't have closed.
        let looked = ProcessInfo.processInfo.systemUptime
        let isOtherSpace = spaces.sinceChange() <= looked - place.lookedAt
        let isListed = all.contains { $0.element == current }
        // Some apps keep a window they have closed, to show it again later.
        let isPutAway = place.wasListed && !isListed && !isOtherSpace && now?.isMinimized == false
        let isGone = now == nil || isPutAway
        let new = isOtherSpace ? nil : WindowGuess.new(since: place.known, among: all)
        // While the user is in that very app, a new window is theirs, unless nothing else there can be used until it goes.
        let isTheirs = userIsThere && new?.isModal == false && !isGone
        var next = now
        var said: String?
        if let new, new.element != current, !isTheirs {
            next = new
            said = BackgroundWording.newWindow(new.title, before: isGone ? "" : now?.title ?? "")
        } else if isGone, current != nil {
            // Never in the one the user is in. Without a word from the app about which that is, it may be any.
            let left = all.filter { $0.isUsual && $0.element != current }
            next = WindowGuess.pick(titled: nil, among: left.filter { !userIsThere || inUse != nil && $0.element != inUse })
            said = next == nil && !left.isEmpty ? BackgroundWording.onlyTheirsLeft(place.app.name) : BackgroundWording.windowClosed(now: next?.title)
        }
        let others = all.filter { $0.isUsual && $0.element != next?.element }
        // As `presence` has it.
        let isBeside = userIsThere && inUse != next?.element && (inUse != nil || !others.isEmpty)
        let small = await smallWindows(of: place, over: next, among: all, inUse: inUse, floating: isBeside ? newMenus(in: place) : nil)
        guard background.place?.app == place.app else { return nil }
        background.place?.known.formUnion(all.map(\.element))
        background.place?.lookedAt = looked
        background.place?.wasListed = next.map { next in all.contains { $0.element == next.element } } ?? true
        background.place?.window = next
        background.place?.others = others
        background.place?.palettes = small.own
        background.place?.theirs = small.theirs
        background.place?.usersWindow = inUse
        if said != nil {
            background.place?.leaveWindow()
            forgetPicture()
        } else if looksForDialog {
            if sheet != nil, sheet != place.sheet {
                said = BackgroundWording.newDialog
                background.place?.typing = nil
            }
            background.place?.sheet = sheet
        }
        return said
    }

    /// The app's small windows, which mostly lie over the one they belong to: those of Claude's window, and the others.
    /// - Parameters:
    ///   - inUse: the window the user is in, if they are in this app: that is theirs in any case.
    ///   - floating: as in `ScreenWindow.belongings`.
    func smallWindows(of place: BackgroundWork.Place, over window: BackgroundWindow?, among all: [BackgroundWindow], inUse: AppElement?,
                      floating: [CGRect]?) async -> (own: [BackgroundWindow], theirs: [BackgroundWindow]) {
        guard let window else { return ([], []) }
        let small = all.filter { $0.isPalette(over: window.frame) && $0.element != window.element }
        let belonging = backgroundHooks.belonging, app = place.app.processID
        let neighbours = WindowNeighbours(others: all.filter { ($0.isUsual || $0.element == inUse) && $0.element != window.element }, floating: floating)
        let own = small.isEmpty ? [] : await place.ui.asking { _ in belonging(small, window, app, neighbours) }
        return (own, all.filter { one in !one.isUsual && one.element != window.element && (one.element == inUse || small.contains(one) && !own.contains(one)) })
    }

    /// A picture of the window once it has settled, or why there is none.
    private func pictureOfWindow(_ rule: SettleRule, stopped: @escaping () -> Bool) async -> (Screenshot?, String?) {
        guard let place = background.place, let window = place.window else { return (nil, nil) }
        if window.isMinimized { return (nil, BackgroundWording.minimized(place.app.name)) }
        let isHidden = backgroundHooks.isHidden(place.app)
        do {
            let shot = try await settledPicture(rule, stopped: stopped) { try await self.captureWindow(stopped: stopped) }
            return (shot, isHidden ? BackgroundWording.hidden(place.app.name) : nil)
        } catch let failure as ToolFailure {
            return (nil, "There is no picture of the window: \(failure.message) Go by the list of controls.")
        } catch {
            return (nil, "There is no picture of the window right now. Go by the list of controls.")
        }
    }

    func captureWindow(stopped: @escaping () -> Bool) async throws -> Screenshot {
        guard let place = background.place, let window = place.window else { throw ToolFailure("There is no window.") }
        var neighbours = WindowNeighbours(others: place.others + place.theirs)
        if case .beside = await presence(in: place) {
            // They may have opened another window there since, or something may have come up in theirs.
            guard let all = await place.ui.asking({ BackgroundWindow.all(of: $0) }) else { throw ToolFailure("\(place.app.name) isn't answering right now.") }
            neighbours = WindowNeighbours(others: all.filter { one in one.element != window.element && !place.palettes.contains { $0.element == one.element } }, floating: newMenus(in: place))
        }
        let besides = neighbours
        let picture: WindowPicture
        do {
            picture = try await inTime(capturer.timeLimit, stopped) { try await self.backgroundHooks.picture(place.app, window, besides, self.capturer) }
        } catch let error as CaptureError {
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            if case .notPermitted = error { onPermissionProblem() }
            throw ToolFailure(error.description)
        }
        // Taking it takes a moment. It must not count for a window Claude has left since.
        if stopped() { throw ToolFailure(Self.stoppedMessage) }
        guard background.place?.window?.element == window.element else { throw ToolFailure("The window has changed.") }
        let mapping = ScreenMapping(imageWidth: picture.image.width, imageHeight: picture.image.height,
                                    displayX: Double(picture.area.minX), displayY: Double(picture.area.minY),
                                    displayWidth: Double(picture.area.width), displayHeight: Double(picture.area.height))
        background.place?.mapping = mapping
        background.place?.pictured = picture.window
        notePicture(picture.image)
        return Screenshot(image: picture.image, mapping: mapping, displayID: displayID)
    }

    /// Whichever comes first: the answer, the end of the time for it, or Stop.
    func inTime<Value>(_ seconds: Double, _ stopped: @escaping () -> Bool, _ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        let race = Race<Value>()
        return try await withCheckedThrowingContinuation { continuation in
            race.continuation = continuation
            let task = Task { @MainActor in
                do { race.finish(.success(try await work())) } catch { race.finish(.failure(error)) }
            }
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(seconds)
                while race.continuation != nil, !stopped(), Date() < deadline { await snooze(0.05) }
                guard race.continuation != nil else { return }
                task.cancel()
                race.finish(.failure(CaptureError.failed("macOS did not deliver a picture in time.")))
            }
        }
    }

    /// The answer; or nil once the user has pressed Stop and it hasn't come within a moment. The work then ends by itself.
    func unlessLeft<Value>(_ stopped: @escaping () -> Bool, after patience: Double = 1, _ work: @escaping @MainActor () async -> Value) async -> Value? {
        let race = Race<Value>()
        return try? await withCheckedThrowingContinuation { continuation in
            race.continuation = continuation
            Task { @MainActor in race.finish(.success(await work())) }
            Task { @MainActor in
                while race.continuation != nil, !stopped() { await snooze(0.05) }
                guard race.continuation != nil else { return }
                await snooze(patience)
                race.finish(.failure(CancellationError()))
            }
        }
    }

    @MainActor
    private final class Race<Value> {
        var continuation: CheckedContinuation<Value, Error>?
        func finish(_ result: Result<Value, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}

extension ToolArguments {
    /// Whether a text argument was given that says something.
    func names(_ key: String) -> Bool { !(((try? optionalString(key)) ?? nil) ?? "").trimmed.isEmpty }
}
