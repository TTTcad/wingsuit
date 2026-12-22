import AppKit

/// Something the user did, as macOS reports it. Places are global points.
enum TeachInput {
    case press(at: CGPoint, button: TaughtButton, times: Int, held: [KeyModifier])
    /// The pointer moved with no button down.
    case move(to: CGPoint)
    /// The pointer moved with a button held down.
    case drag(at: CGPoint)
    /// With Control held, the left button makes a right-click. It is the left one all the same that comes up.
    case release(at: CGPoint, button: TaughtButton)
    /// As AppKit gives it: positive goes up, or left.
    case scroll(at: CGPoint, dx: Double, dy: Double)
    /// `characters`: what it types on the keyboard layout in use, dead keys put together. `isRepeat`: it is held down.
    case key(code: UInt16, held: [KeyModifier], characters: String, isRepeat: Bool = false)
    case appeared(AppIdentity, opened: Bool)
}

/// What came of asking an app through Accessibility.
enum Seen<Thing: Sendable>: Sendable {
    case thing(Thing)
    /// It didn't answer, or not in time.
    case nothing
    /// It is in an app the user has put off limits: nothing about it was read.
    case offLimits
    /// It is in Wingsuit itself.
    case own
}

/// The window that takes a press at a spot.
struct TeachWindow: Equatable, Sendable {
    /// The process to ask what is there.
    var pid: pid_t = 0
    /// 0 for the desktop.
    var number: UInt32 = 0
    /// It is an open menu, or something else that opens like one, such as a list of suggestions or a panel of switches.
    var isMenu = false
    var frame = CGRect.zero
    /// The app, by name and identifier only.
    var app = TaughtPlace()
}

/// What is at a spot on the screen.
struct SeenControl: Sendable {
    /// Nil if there is nothing with a name or a use of its own.
    var control: TaughtControl?
    var place = TaughtPlace()
    /// A password field.
    var isSecure = false
    /// The text field it is, or the page that is written in: `TaughtField.id`.
    var field: Int?
    /// How the control stands.
    var state: ControlState?
    /// The name of something in a list, which can be changed there.
    var isNameInList = false
    /// It is in an open menu, or in something else that opens like one, and this is what the menu belongs to.
    var isInMenu = false
    var menuOf: TaughtControl?
}

/// All that watching asks of the Mac. The self-test puts in answers of its own; in safe mode, there are none.
@MainActor
struct TeachSenses {
    /// Starts reporting what the user does, in every app but Wingsuit itself, and returns what ends that. `atOnce`: Wingsuit
    /// is quitting, and has no time for anything later.
    var watch: (@escaping (TeachInput) -> Void) -> (_ atOnce: Bool) -> Void = { _ in { _ in } }
    /// The window that takes a press at a spot. It is asked for at the very moment of the press: a menu, say, is gone right after.
    var window: (CGPoint, _ offLimits: [String]) -> Seen<TeachWindow> = { _, _ in .nothing }
    /// Whether it is still on the screen.
    var isThere: (TeachWindow) -> Bool = { _ in true }
    /// What is at a spot, asked away from the main thread, for a moment at most. Never of the apps on the list.
    var control: (CGPoint, TeachWindow, _ offLimits: [String]) async -> Seen<SeenControl> = { _, _, _ in .nothing }
    /// What has the keyboard, and what is typed there. `again`: rather the field with this id, which was asked before
    /// and may have lost the keyboard since.
    var field: (_ offLimits: [String], _ again: Int?) async -> Seen<TaughtField> = { _, _ in .nothing }
    /// Lets go of the fields that were asked before.
    var forget: () -> Void = {}
    /// A password field is active somewhere, says macOS.
    var secureInputIsOn: () -> Bool = { false }
    /// Whether an input method is in use, such as one for Japanese, and what Return does with it.
    var composes: () -> TaughtComposing = { .no }
    /// A small picture of what is around a spot.
    var picture: (CGPoint) async -> TeachShot? = { _ in nil }
}

/// A small picture of a spot the user clicked. In memory only.
struct TeachShot: Sendable {
    /// A JPEG.
    var picture: Data
    /// The bundle identifiers of the apps that had a window in that part of the screen, in front or behind.
    var apps: Set<String> = []
}

/// Watches the user do a task, and notes the steps.
///
/// Nothing here holds up what the user does: macOS only tells of it, and what a click or a key was meant for is
/// asked away from the main thread, with a time limit. As the answers can come late, the steps are put in order
/// once they are there. Nothing is noted in off-limits apps, in Wingsuit's own windows, in password fields, or
/// while macOS says that one is active.
@MainActor
final class TeachWatcher {
    var senses = TeachSenses()
    /// Bundle identifiers of the apps the user has put off limits.
    var offLimitsApps: () -> [String] = { [] }
    /// Called when there is another step, or a reason to look away.
    var onChange: () -> Void = {}
    /// Called when the user goes on with the task, by a click or a key other than Esc.
    var onGoingOn: () -> Void = {}

    private(set) var notes = TeachNotes()
    /// Why nothing is noted at the moment.
    private(set) var lookingAway: TeachWording.LookingAway?
    private(set) var isWatching = false
    /// The user is typing something, or has just done so, that is not a step yet.
    var isTyping: Bool { endingTexts > 0 || (typing.map { !$0.burst.isSecret && $0.burst.hasLetters } ?? false) }

    /// How often the field is asked while the user types in it, in seconds.
    var askingPause = 0.12
    /// How long the last answers are waited for once watching ends.
    var lastAnswersWait = 1.2
    /// After how long at rest the spot under the pointer is looked at, and looked at again, in seconds: for as long as
    /// somebody may be making up their mind.
    var restPauses = [0.05, 0.5] + [Double](repeating: 1, count: 8)
    /// After how long a control is looked at again once it was used, in seconds. Some take a moment to change.
    var settlingPauses = [0.25, 0.65]

    /// The app that shows macOS's notifications.
    static let notifications = "com.apple.notificationcenterui"

    private var endWatching: (_ atOnce: Bool) -> Void = { _ in }
    /// Goes up with every recording, so an answer for an earlier one is recognised.
    private var run = 0
    private var order = InOrder<[TaughtEvent]>()

    init() {}

    func start() {
        forget()
        isWatching = true
        endWatching = senses.watch { [weak self] input in self?.take(input) }
        noticePasswordField()
    }

    /// Hears no more. What was done until now is still being put in order; see `settled()`.
    func stop(atOnce: Bool = false) {
        guard isWatching else { return }
        isWatching = false
        endWatching(atOnce)
        endWatching = { _ in }
        closeTyping()
        pressed = nil
        looked = nil
        pointer = nil
        lookingAway = nil
    }

    /// Waits until what was asked before the end has been answered, a moment at most.
    func settled() async {
        let current = run
        let deadline = Date().addingTimeInterval(lastAnswersWait)
        while run == current, !order.isEmpty || settling > 0, Date() < deadline { await snooze(0.02) }
        guard run == current else { return }
        // One answer that never came keeps no other from counting.
        note(order.finishAll())
        senses.forget()
    }

    /// Lets go of everything noted, pictures included. `atOnce`: Wingsuit is quitting.
    func forget(atOnce: Bool = false) {
        stop(atOnce: atOnce)
        run += 1
        senses.forget()
        notes = TeachNotes()
        order = InOrder()
        typing = nil
        lastTyping = nil
        endingTexts = 0
        pressed = nil
        openMenu = nil
        looked = nil
        pointer = nil
        isLookingAhead = false
        settling = 0
        results = [:]
        scrolling = Scrolling()
        pictures = [:]
        sameSpotAs = [:]
        unwanted = []
        lookingAway = nil
        wasSecure = false
    }

    // MARK: What the user does

    func take(_ input: TeachInput) {
        guard isWatching, !notes.isFull else { return }
        switch input {
        case .press: onGoingOn()
        case .key(let code, _, _, _) where code != NamedKey.escape.keyCode: onGoingOn()
        default: break
        }
        // While a password field is active, nothing at all is noted, wherever it is.
        guard !noticePasswordField() else {
            closeTyping()
            pressed = nil
            looked = nil
            return
        }
        switch input {
        case .press(let point, let button, let times, let held):
            press(at: point, button: button, times: times, held: held)
        case .move(let point):
            moved(to: point)
        case .drag(let point):
            dragged(to: point)
        case .release(let point, let button):
            release(at: point, button: button)
        case .scroll(let point, let dx, let dy):
            scroll(at: point, dx: dx, dy: dy)
        case .key(let code, let held, let characters, let isRepeat):
            key(code, held: held, characters: characters, isRepeat: isRepeat)
        case .appeared(let app, let opened):
            appeared(app, opened: opened)
        }
    }

    private var wasSecure = false

    /// Whether a password field is active now. Looked at every now and then as well: keys typed in one aren't even told of.
    @discardableResult
    func noticePasswordField() -> Bool {
        let isActive = isWatching && senses.secureInputIsOn()
        if isActive {
            lookAway(.password)
        } else if lookingAway == .password, typing?.burst.isSecret != true {
            lookAway(nil)
        }
        if isActive, !wasSecure {
            // What is being typed was begun a moment too early, as a rule, before that field was there.
            typing?.burst.passwordFollows()
            closeTyping()
            begin()([.secret(in: frontPlace)])
        }
        wasSecure = isActive
        return isActive
    }

    private func lookAway(_ reason: TeachWording.LookingAway?) {
        guard lookingAway != reason else { return }
        lookingAway = reason
        onChange()
    }

    /// Begins something whose turn it is now, whatever is known of it. Returns what to do once it is known.
    private func begin() -> ([TaughtEvent]) -> Void {
        let (id, current) = (order.begin(), run)
        return { [weak self] events in
            guard let self, self.run == current else { return }
            self.note(self.order.finish(id, with: events))
            self.onChange()
        }
    }

    private func note(_ events: [[TaughtEvent]]) {
        for event in events.joined() { notes.note(event) }
        applyResults()
    }

    /// The app in front, for something that no app says it was meant for.
    private var frontPlace: TaughtPlace {
        let app = AppLookup.current.frontmostApp()
        return TaughtPlace(app: app.map { TeachWording.cleaned($0.name) } ?? "", bundleID: app?.bundleID)
    }

    // MARK: What is at a spot

    /// What was found under the resting pointer. What the user then clicks may be gone or changed by the time anything can
    /// be asked about it: a dialog closes, and Play becomes Pause.
    private struct Looked {
        var seen: SeenControl
        var point: CGPoint
        var window: TeachWindow
        var at: Date
        /// How long that is taken for true: what is there can change by itself.
        static let holds = 1.2
        /// A tap on the trackpad moves the pointer a little.
        static let slack: CGFloat = 4
    }

    private var looked: Looked?
    /// Where the pointer is, and since when.
    private var pointer: (at: CGPoint, since: Date)?
    private var isLookingAhead = false

    private func moved(to point: CGPoint) {
        pointer = (point, Date())
        // What it was on before is nobody's business any more.
        if let looked, hypot(looked.point.x - point.x, looked.point.y - point.y) > Looked.slack { self.looked = nil }
        lookAhead()
    }

    /// Looks at what the pointer rests on, a moment after it came to rest, and a few times more.
    private func lookAhead() {
        guard !isLookingAhead, isWatching else { return }
        isLookingAhead = true
        let current = run
        Task {
            var pauses = restPauses[...]
            while current == self.run, self.isWatching, let rest = self.pointer, let pause = pauses.first {
                await snooze(pause + rest.since.timeIntervalSinceNow)
                guard current == self.run, self.isWatching else { return }
                if let now = self.pointer, now.since != rest.since {
                    pauses = self.restPauses[...]    // it has moved on
                    continue
                }
                pauses = pauses.dropFirst()
                // While the user types, the pointer only happens to be where it is.
                guard self.typing == nil, self.pressed == nil, !self.senses.secureInputIsOn() else { continue }
                await self.look(at: rest.at)
            }
            if current == self.run { self.isLookingAhead = false }
        }
    }

    private func look(at point: CGPoint) async {
        let current = run
        guard case .thing(let window) = senses.window(point, offLimitsApps()) else { return looked = nil }
        let asked = Date()
        guard case .thing(let seen) = await senses.control(point, window, offLimitsApps()), current == run, isWatching,
              pointer.map({ $0.at == point && $0.since <= asked }) ?? false, pressed == nil else { return }
        looked = Looked(seen: seen, point: point, window: window, at: asked)
    }

    /// What was at a spot before the press there, if it was looked at just then.
    private func known(at point: CGPoint, in window: TeachWindow) -> SeenControl? {
        guard let looked, looked.window == window, -looked.at.timeIntervalSinceNow < Looked.holds,
              hypot(looked.point.x - point.x, looked.point.y - point.y) <= Looked.slack, looked.seen.isInMenu == window.isMenu else { return nil }
        return looked.seen
    }

    private enum Spot {
        case thing(SeenControl)
        /// Where a password is, or can be. Nothing of it is noted but that.
        case secret(TaughtPlace)
        /// It isn't to be noted.
        case leave
    }

    /// What is at a spot, for something the user does there now.
    private func spot(at point: CGPoint, in window: Seen<TeachWindow>, known: SeenControl? = nil) async -> Spot {
        let current = run
        let list = offLimitsApps()
        let target: TeachWindow
        switch window {
        case .own: return .leave
        case .offLimits:
            if isWatching { lookAway(.offLimits) }
            return .leave
        case .thing(let known): target = known
        case .nothing:
            // Which app it is, the windows on the screen may still tell.
            let app = AppLookup.current.appAtPoint(point) ?? AppLookup.current.frontmostApp()
            target = TeachWindow(app: TaughtPlace(app: app.map { TeachWording.cleaned($0.name) } ?? "", bundleID: app?.bundleID))
        }
        guard !OffLimits.contains(list, target.app.bundleID) else {
            if isWatching { lookAway(.offLimits) }
            return .leave
        }
        // A notification that comes up meanwhile, such as that of a timer, is about something else. What a click on it leads to
        // says by itself that it has come forward.
        guard target.app.bundleID != Self.notifications else { return .leave }
        var seen: Seen<SeenControl> = known.map { .thing($0) } ?? .nothing
        if known == nil, case .thing = window { seen = await senses.control(point, target, list) }
        guard current == run else { return .leave }
        switch seen {
        case .own:
            return .leave
        case .offLimits:
            if isWatching { lookAway(.offLimits) }
            return .leave
        case .nothing:
            if lookingAway == .offLimits { lookAway(nil) }
            // The app didn't say.
            return .thing(SeenControl(control: target.isMenu ? TaughtControl(kind: .menuItem) : nil, place: target.app))
        case .thing(var thing):
            if thing.isSecure { return .secret(thing.place) }
            // An icon in the menu bar can be shown by another process than the app it is of.
            if thing.control?.kind == .menuBarIcon, AppLookup.current.anyRunning(list),
               AppLookup.current.menuBarIcons(list).contains(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(point) }) {
                if isWatching { lookAway(.offLimits) }
                return .leave
            }
            if lookingAway == .offLimits { lookAway(nil) }
            if thing.control?.kind.isTextField == true, TaughtText.isForPassword(thing.control) { return .secret(thing.place) }
            guard known == nil else { return .thing(thing) }
            // Asked only after the press, which may have changed what is there.
            if target.isMenu, !thing.isInMenu {
                // The menu has closed: this is what was behind it.
                thing = SeenControl(control: TaughtControl(kind: .menuItem), place: target.app)
            } else if thing.isInMenu, !target.isMenu {
                // The press opened a menu right there, over what it was for.
                thing = SeenControl(control: thing.menuOf, place: thing.place)
            } else if !senses.isThere(target) {
                // So has its window. What it was, only the picture may still show.
                thing = SeenControl(place: target.app)
            }
            return .thing(thing)
        }
    }

    // MARK: Clicks and drags

    /// The button that is down now.
    private struct Press {
        var number: Int
        var point: CGPoint
        var button: TaughtButton
        /// It holds a menu open, whose item under the pointer as the button comes up is chosen.
        var holdsMenu = false
        /// The item the pointer was on last, and where. By the time the button is up, the menu may be gone.
        var item: (seen: SeenControl, at: CGPoint)?
        var isAsking = false
    }

    private var pressed: Press?
    private var presses = 0
    /// The pop-up menu pressed last, and how it stood: its item may go by unseen.
    private var openMenu: (press: Int, control: TaughtControl, point: CGPoint, window: TeachWindow, state: ControlState?)?
    /// A hand is never quite still: less than this far, in points, is no drag.
    private static let slack: CGFloat = 6

    private func press(at point: CGPoint, button: TaughtButton, times: Int, held: [KeyModifier]) {
        closeTyping()
        let window = senses.window(point, offLimitsApps())
        var before: SeenControl?
        if case .thing(let target) = window { before = known(at: point, in: target) }
        looked = nil
        presses += 1
        let number = presses
        pressed = Press(number: number, point: point, button: button)
        if button != .left { openMenu = nil }    // the next menu is another one
        let isKnown = begin()
        let ended = endings
        switch window {
        case .own, .offLimits: break    // no picture of it is even taken
        case .thing, .nothing: takePicture(at: point, of: number, repeats: times > 1)
        }
        Task {
            let menu = self.openMenu
            let found = await self.spot(at: point, in: window, known: before)
            guard case .thing(let seen) = found else {
                self.dropPicture(of: number)
                guard case .secret(let place) = found else { return isKnown([]) }
                if ended == self.endings { self.passwordWasClicked() }
                return isKnown([.secret(in: place)])
            }
            if button == .right || seen.control?.kind.opensMenu == true, self.pressed?.number == number { self.pressed?.holdsMenu = true }
            // “Show password”: from now on, it can be seen.
            let showsPassword = TaughtText.isForPassword(seen.control)
            isKnown((showsPassword ? [.secret(in: seen.place)] : [])
                + [.pressed(number, on: seen.control, button: button, times: times, held: held, in: seen.place, field: seen.field)])
            guard button == .left, case .thing(let target) = window else { return }
            if let control = seen.control, control.kind == .popUpMenu {
                self.openMenu = (number, control, point, target, before?.state)
            } else if let menu, target.isMenu {
                self.openMenu = nil
                // Chosen from a pop-up menu, but by an item that couldn't be named: the menu shows which it was.
                if seen.control?.name.isEmpty == true { self.lookAgain(at: menu.point, in: menu.window, after: number, for: menu.control, was: menu.state, isMenu: true) }
            } else {
                self.openMenu = nil
                if let control = seen.control, control.kind.hasState || seen.isNameInList {
                    self.lookAgain(at: point, in: target, after: number, for: control, was: before?.state, isName: seen.isNameInList)
                }
            }
        }
        // The pointer may well stay where it is, for another click.
        pointer = (point, Date().addingTimeInterval(0.2))
        lookAhead()
    }

    /// With a menu held open, the item under the pointer is looked at along the way.
    private func dragged(to point: CGPoint) {
        guard let press = pressed, press.holdsMenu, !press.isAsking else { return }
        pressed?.isAsking = true
        let window = senses.window(point, offLimitsApps())
        Task {
            let found = await spot(at: point, in: window)
            guard self.pressed?.number == press.number else { return }
            self.pressed?.isAsking = false
            if case .thing(let seen) = found, seen.control?.kind == .menuItem, seen.control?.hasName == true { self.pressed?.item = (seen, point) }
        }
    }

    private func release(at point: CGPoint, button: TaughtButton) {
        guard let press = pressed, press.button == button || (press.button == .right && button == .left) else { return }
        pressed = nil
        pointer = (point, Date().addingTimeInterval(0.2))
        lookAhead()
        guard hypot(point.x - press.point.x, point.y - press.point.y) > Self.slack else { return }
        let window = senses.window(point, offLimitsApps())
        let isKnown = begin()
        Task {
            var found = await spot(at: point, in: window)
            if let item = press.item, abs(item.at.y - point.y) < 12 {
                if case .thing(let seen) = found, seen.control?.kind == .menuItem, seen.control?.hasName == true {} else { found = .thing(item.seen) }
            }
            guard case .thing(let seen) = found else { return isKnown([]) }
            isKnown([.dropped(press.number, on: seen.control, in: seen.place)])
            // Held open, and let go on an item that couldn't be named. If the menu stands as it did, there was none.
            if let menu = self.openMenu, menu.press == press.number {
                self.openMenu = nil
                if menu.state != nil, seen.control?.kind != .menuItem || seen.control?.hasName != true {
                    self.lookAgain(at: menu.point, in: menu.window, after: press.number, for: menu.control, was: menu.state, isMenu: true)
                }
            }
        }
    }

    // MARK: What came of it

    /// How many controls are still to be looked at again.
    private var settling = 0
    /// How controls stand after a press, by its number, until that is a step.
    private var results: [Int: ControlState] = [:]

    /// Looks at a control again once it was used, to note how it stands then: on or off, or what it is set to. `was`: how it stood
    /// before, if that is known. `isName`: it was the name of something in a list, which a click can begin to change.
    private func lookAgain(at point: CGPoint, in window: TeachWindow, after press: Int, for control: TaughtControl, was before: ControlState?,
                           isMenu: Bool = false, isName: Bool = false) {
        settling += 1
        let current = run
        Task {
            defer { if current == self.run { self.settling -= 1 } }
            // The button is let go first, however long a slider is dragged.
            while current == self.run, self.pressed?.number == press { await snooze(0.05) }
            for pause in self.settlingPauses {
                await snooze(pause)
                guard current == self.run else { return }
                guard case .thing(let now) = await self.senses.control(point, window, self.offLimitsApps()), current == self.run else { continue }
                if isName {
                    guard let field = now.control, field.kind.isTextField else { continue }
                    self.notes.setControl(TaughtControl(kind: field.kind, name: field.name), field: now.field, ofPress: press)
                    return self.onChange()
                }
                // Something else can be there by now. What a menu is called can go by what was chosen in it.
                guard let found = now.control, found.kind == control.kind, isMenu || found.name == control.name, let state = now.state,
                      state != before else { continue }
                self.results[press] = state
                self.applyResults()
                self.onChange()
                // Not knowing how it stood, it may not have changed yet.
                if before != nil { return }
            }
        }
    }

    private func applyResults() {
        for (press, state) in results where notes.setResult(state, ofPress: press) { results[press] = nil }
    }

    // MARK: Scrolling

    private struct Scrolling {
        var dx = 0.0
        var dy = 0.0
        var lastAt = Date.distantPast
        /// The way it goes, once that is noted.
        var direction: TaughtDirection?
    }

    private var scrolling = Scrolling()

    private func scroll(at point: CGPoint, dx: Double, dy: Double) {
        looked = nil    // something else is there now, and once it stands still, that can be what is clicked next
        moved(to: point)
        if Date().timeIntervalSince(scrolling.lastAt) > 1 { scrolling = Scrolling() }
        scrolling.lastAt = Date()
        scrolling.dx += dx
        scrolling.dy += dy
        // Not for a finger that only brushed the trackpad.
        guard max(abs(scrolling.dx), abs(scrolling.dy)) >= 20 else { return }
        let direction: TaughtDirection = abs(scrolling.dy) >= abs(scrolling.dx) ? (scrolling.dy > 0 ? .up : .down)
            : (scrolling.dx > 0 ? .left : .right)
        (scrolling.dx, scrolling.dy) = (0, 0)
        guard direction != scrolling.direction else { return }
        scrolling.direction = direction
        closeTyping()
        let window = senses.window(point, offLimitsApps())
        let isKnown = begin()
        Task {
            guard case .thing(let seen) = await spot(at: point, in: window) else { return isKnown([]) }
            isKnown([.scrolled(direction, in: seen.place)])
        }
    }

    // MARK: Apps

    private func appeared(_ app: AppIdentity, opened: Bool) {
        closeTyping()
        guard app.bundleID != Bundle.main.bundleIdentifier else { return }
        guard !OffLimits.contains(offLimitsApps(), app.bundleID) else { return lookAway(.offLimits) }
        if lookingAway == .offLimits { lookAway(nil) }
        begin()([.appeared(TaughtPlace(app: TeachWording.cleaned(app.name), bundleID: app.bundleID), opened: opened)])
    }

    // MARK: Keys

    /// What is being typed now, in one place.
    private struct Typing {
        let isKnown: ([TaughtEvent]) -> Void
        let number: Int
        var burst: TypingBurst
        let place: TaughtPlace
        var isAsking = false
    }

    private var typing: Typing?
    private var typings = 0
    /// Goes up with whatever ends typing, also if there is none.
    private var endings = 0
    /// The user has clicked in a password field, and done nothing since but type.
    private var typesPassword = false
    /// What was typed last in a text field: the user may only put the caret somewhere else, and go on with it. `leftAt`: when Return or
    /// Tab ended it, if nothing else was done since.
    private var lastTyping: (number: Int, burst: TypingBurst, leftAt: Date?)?
    /// Letters were typed where no text is, and nothing was pressed since but Tab, Return or ⌫: those typed next can belong with them.
    private var hasTypedPart = false
    /// Texts whose field is asked a last time.
    private var endingTexts = 0
    private var lastKeyAt = Date.distantPast
    /// In a list, letters typed after a pause this long find something else, in seconds. Elsewhere, each is a key pressed by itself.
    private static let findingPause = 1.2
    /// How long an app can take, in seconds, to go on from a field after Return or Tab. What is typed there later is meant for it, as a
    /// rule: if a password field turns up next, it isn't.
    private static let leavingTime = 2.0
    private static let keypadEnter: UInt16 = 76

    private func key(_ code: UInt16, held: [KeyModifier], characters: String, isRepeat: Bool) {
        scrolling = Scrolling()
        // An app the user keeps to themselves is in front: what is typed there isn't even looked at.
        guard !OffLimits.contains(offLimitsApps(), AppLookup.current.frontmostApp()?.bundleID) else {
            typing?.isKnown([])
            typing = nil
            lastTyping = nil
            return lookAway(.offLimits)
        }
        let named = code == Self.keypadEnter ? .returnKey : NamedKey.allCases.first { $0.keyCode == code }
        let strong = held.contains(.command) || held.contains(.control)
        switch named {
        case .backspace? where !held.contains(.control):
            edit(held.contains(.command) ? .deleteLine : held.contains(.option) ? .deleteWord : .deleteBackward, code, held)
        case .up?, .down?:
            edit(held.isEmpty ? .vertical : .edit, code, held)
        case .left?, .right?, .home?, .end?, .forwardDelete?:
            edit(.edit, code, held)
        case .returnKey? where !strong && (typing?.burst.takesLineBreaks == true || typing?.burst.returnMaySettle == true):
            type(.lineBreak)
        case .space?, nil:
            if strong {
                closeTyping()
                press(key: code, held: held)
            } else {
                // A dead key types nothing until the next one.
                let text = characters.filter { character in
                    character.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }
                }
                guard !text.isEmpty else { return }
                // A letter held down makes macOS offer accents for it, or comes again. The field shows which.
                type(isRepeat && named == nil ? .held : .characters(text))
            }
        default:
            closeTyping(after: named)
            press(key: code, held: held)
        }
    }

    /// A key that changes a text or moves about in it, if there is one. Elsewhere it is a key like any other: ⌫ can throw a file away.
    private func edit(_ kind: TypingBurst.Key, _ code: UInt16, _ held: [KeyModifier]) {
        guard let burst = typing?.burst else {
            // In the field of the last text, it belongs to writing that. If it is in another, `keepAsking` finds out.
            if lastTyping == nil { press(key: code, held: held) } else { type(kind, named: Self.name(of: code, held)) }
            return
        }
        // While it is a password, all of that belongs to it.
        guard burst.isSecret || !burst.isNoText, !(kind == .vertical && burst.hasOneLine) else {
            closeTyping(after: [.deleteBackward, .deleteWord, .deleteLine].contains(kind) ? .backspace : nil)
            return press(key: code, held: held)
        }
        type(kind, named: Self.name(of: code, held))
    }

    /// A key by its name on its own, as on the keyboard, and as macOS writes it with others.
    private static func name(of code: UInt16, _ held: [KeyModifier]) -> String {
        let choice = HotKeyChoice(keyCode: UInt32(code), modifiers: flags(held))
        return choice.modifiers.isEmpty ? choice.key.name : choice.title
    }

    /// A shortcut, or a key that types nothing.
    private func press(key code: UInt16, held: [KeyModifier]) {
        let name = Self.name(of: code, held)
        let isKnown = begin()
        let front = frontPlace
        Task {
            guard let place = await whereKeysGo(otherwise: front) else { return isKnown([]) }
            isKnown([.key(name, times: 1, in: place)])
        }
    }

    private static func flags(_ held: [KeyModifier]) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if held.contains(.command) { flags.insert(.command) }
        if held.contains(.shift) { flags.insert(.shift) }
        if held.contains(.option) { flags.insert(.option) }
        if held.contains(.control) { flags.insert(.control) }
        return flags
    }

    /// Where a key went. Nil if it isn't to be noted.
    private func whereKeysGo(otherwise front: TaughtPlace) async -> TaughtPlace? {
        switch await ask() {
        case .offLimits, .own: return nil
        case .thing(let field): return field.isForPassword ? nil : field.place
        case .nothing: return front
        }
    }

    /// Asks what has the keyboard, or a field that had it.
    private func ask(again field: Int? = nil) async -> Seen<TaughtField> {
        let current = run
        let seen = await senses.field(offLimitsApps(), field)
        guard current == run else { return .own }
        if case .offLimits = seen {
            if isWatching { lookAway(.offLimits) }
        } else if lookingAway == .offLimits {
            lookAway(nil)
        }
        return seen
    }

    private func type(_ key: TypingBurst.Key, named name: String = "") {
        // Elsewhere, letters after a pause count along with those before it: they may be a password that is looked up as it is typed.
        let isApart = -lastKeyAt.timeIntervalSinceNow > Self.findingPause
        if isApart, typing?.burst.isInList == true { closeTyping() }
        lastKeyAt = Date()
        if typing == nil {
            typings += 1
            var burst = TypingBurst(composes: senses.composes())
            burst.isPart = hasTypedPart
            if let lastTyping {
                burst.mayGoOn(from: lastTyping.burst, number: lastTyping.number, wasLeft: lastTyping.leftAt != nil,
                              isRecent: lastTyping.leftAt.map { -$0.timeIntervalSinceNow < Self.leavingTime } ?? false)
            }
            typing = Typing(isKnown: begin(), number: typings, burst: burst, place: frontPlace)
            if typesPassword { isTypingPassword() }
        }
        typing?.burst.press(key, named: name, isApart: isApart)
        onChange()
        keepAsking()
    }

    /// The user has clicked in a password field. The app may not have got there yet, and still answer for another.
    private func passwordWasClicked() {
        typesPassword = true
        if typing != nil { isTypingPassword() }
    }

    private func isTypingPassword() {
        typing?.burst.turnsOutSecret()
        lookAway(.password)
    }

    /// The app says only now that a password field has the keyboard: whatever is typed from here on goes there.
    private func passwordBegins(in field: TaughtField) {
        closeTyping()
        // It is no text typed after the last one, whose field is asked once more.
        typing = Typing(isKnown: begin(), number: -typings, burst: TypingBurst(), place: field.place)
        isTypingPassword()
    }

    /// Asks the field again and again while the user types, and twice more once they pause.
    private func keepAsking() {
        guard let number = typing?.number, typing?.isAsking == false else { return }
        typing?.isAsking = true
        Task {
            var pauses = 0
            while let now = self.typing, now.number == number, pauses < 3 {
                let (typedThen, keysThen, askedAt) = (now.burst.typed, now.burst.keys, Date())
                let seen = await ask()
                guard self.typing?.number == number else { return }
                switch seen {
                case .offLimits, .own:
                    // An app the user keeps to themselves has the keyboard: what was typed there goes at once.
                    self.typing = nil
                    self.lastTyping = nil
                    return now.isKnown([])
                case .thing(let field):
                    self.typing?.burst.take(field, typedThen: typedThen, keysThen: keysThen)
                    if self.typing?.burst.isSecret == true { lookAway(.password) }
                    if self.typing?.burst.isFollowedByPassword == true { return passwordBegins(in: field) }
                    if let rest = self.typing?.burst.splitIfSent() { return goOn(typing: rest) }
                    // What was pressed turns out to be no part of a text, or Return has ended one.
                    if let burst = self.typing?.burst, burst.isOver { return self.closeTyping(after: burst.isPart ? .backspace : nil) }
                case .nothing:
                    break
                }
                // An app that takes long to answer is asked less often: it has the user's keys to see to.
                await snooze(max(askingPause, -askedAt.timeIntervalSinceNow * 2))
                // Whatever was typed meanwhile is asked about, too.
                pauses = self.typing?.burst.keys == keysThen ? pauses + 1 : 0
            }
            if self.typing?.number == number { self.typing?.isAsking = false }
        }
    }

    /// Return has sent what was typed until then, as in a chat, which makes it a step. `rest`: what was typed since.
    private func goOn(typing rest: TypingBurst) {
        guard let sent = typing else { return }
        typing = nil
        lastTyping = nil
        sent.isKnown(Self.events(for: sent.burst, sent.number, otherwise: sent.place))
        guard !rest.typed.isEmpty else { return }
        typings += 1
        typing = Typing(isKnown: begin(), number: typings, burst: rest, place: sent.place)
        keepAsking()
    }

    /// The user has gone on to something else: what they typed is a step now. `key`: what ended it, if a key did.
    private func closeTyping(after key: NamedKey? = nil) {
        endings += 1
        typesPassword = false
        let wasLeft = key == .returnKey || key == .tab, isPart = wasLeft || key == .backspace
        guard var typed = typing else {
            if !wasLeft { lastTyping?.leftAt = nil }
            hasTypedPart = hasTypedPart && isPart
            return
        }
        typing = nil
        hasTypedPart = isPart && typed.burst.isNoText
        // A digit and Return can be an answer. With Tab or ⌫ behind it, more follows, as a rule.
        typed.burst.isPart = typed.burst.isPart || hasTypedPart && key != .returnKey
        lastTyping = typed.burst.isSecret || typed.burst.isFollowedByPassword || typed.burst.isNoText ? nil : (typed.number, typed.burst, wasLeft ? Date() : nil)
        endingTexts += 1
        let current = run
        Task {
            @MainActor func end(_ events: [TaughtEvent]) {
                if current == self.run { self.endingTexts -= 1 }
                typed.isKnown(events)
            }
            var burst = typed.burst
            // One last look at the same field. The key or the click may have emptied it already, or only now have the app correct
            // the last word, or take what it offered. So it is asked twice. If a password field has the keyboard now, only the field
            // it was typed in could tell.
            for pause in [key == .tab ? 0.05 : 0, 0.08] where !burst.isSecret && !burst.isNoText && !(burst.isFollowedByPassword && burst.field == nil) {
                await snooze(pause)
                switch await ask(again: burst.field?.id) {
                case .offLimits where burst.field == nil: return end([])
                // Tab led there: that says nothing of where the letters went before it.
                case .thing(let field) where burst.field == nil && key == .tab && field.isForPassword: break
                case .thing(let field):
                    burst.take(field, typedThen: burst.typed, keysThen: burst.keys, isAfterwards: true, hasMore: self.typings != typed.number)
                case .offLimits, .own, .nothing: break
                }
                if self.lastTyping?.number == typed.number { if burst.isSecret || burst.isNoText { self.lastTyping = nil } else { self.lastTyping?.burst = burst } }
                // Nor will another answer be about it, or it would have what was typed since.
                if burst.field == nil || self.typings != typed.number { break }
            }
            end(Self.events(for: burst, typed.number, otherwise: typed.place))
        }
    }

    private static func events(for burst: TypingBurst, _ number: Int, otherwise front: TaughtPlace) -> [TaughtEvent] {
        let field = burst.field
        let place = field?.place ?? front
        guard !burst.isSecret else { return [.secret(in: place)] }
        let typing = field.flatMap { $0.isText ? TaughtTyping(number: number, field: $0.id, mayBePassword: burst.mayBePassword) : nil }
        func events(of presses: [TypingBurst.Press], in place: TaughtPlace) -> [TaughtEvent] {
            presses.map { press in
                switch press {
                case .key(let name, let times): return .key(name, times: times, in: place)
                case .finding: return .found(field?.chosen, in: place)
                }
            }
        }
        var own = events(of: burst.pressesOpening, in: burst.openedFrom ?? place) + events(of: burst.pressesBefore, in: place)
        var after: [TaughtEvent] = []
        switch burst.outcome {
        case .nothing: break
        case .notKept: own.append(.typed(nil, field: field?.control, in: place, by: typing))
        case .presses(let presses): own += events(of: presses, in: place)
        case .text(let text, let returns):
            if !text.isEmpty { own.append(.typed(text, field: field?.control, in: place, by: typing)) }
            if returns > 0 { after.append(.key(NamedKey.returnKey.spokenName, times: returns, in: place)) }
        }
        after += events(of: burst.pressesAfter, in: place)
        let more = Dictionary(burst.goesOn.map { ($0.number, $0.text) }, uniquingKeysWith: { $1 })
        return more.isEmpty ? own + after : [.typedMore(more, then: after, otherwise: own + after)]
    }

    // MARK: Pictures

    /// By the number of the press they were taken at. Never written anywhere.
    private var pictures: [Int: TeachShot] = [:]
    /// The second press of a double-click is at the same spot as the first.
    private var sameSpotAs: [Int: Int] = [:]
    /// Presses that turned out not to be for noting: a picture still on its way is dropped.
    private var unwanted: Set<Int> = []
    private var isTakingPicture = false
    /// More than go to Claude, as only the end tells which are needed most.
    private static let mostPictures = 40

    private func takePicture(at point: CGPoint, of press: Int, repeats: Bool) {
        if repeats, press > 1 {
            sameSpotAs[press] = sameSpotAs[press - 1] ?? press - 1
            return
        }
        guard !isTakingPicture, pictures.count < Self.mostPictures else { return }
        isTakingPicture = true
        let current = run
        Task {
            let picture = await senses.picture(point)
            self.isTakingPicture = false
            guard current == self.run, !self.unwanted.contains(press) else { return }
            self.pictures[press] = picture
        }
    }

    private func dropPicture(of press: Int) {
        unwanted.insert(press)
        pictures[press] = nil
    }

    /// The pictures that help Claude, each with the step it belongs to, in order. `notes`: with what the user
    /// has decided about the texts, as a picture could show one that Claude is to ask for.
    func picturesForClaude(_ notes: TeachNotes) -> [(step: Int, picture: Data)] {
        var known = pictures
        for (press, first) in sameSpotAs { known[press] = pictures[first] }
        return TeachPictures.chosen(for: notes, having: known.mapValues(\.apps)).compactMap { step in known[step].map { (step, $0.picture) } }
    }

    /// How many pictures are held. For the self-test.
    var pictureCount: Int { pictures.count }
}
