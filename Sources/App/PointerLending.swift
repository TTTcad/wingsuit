import AppKit

/// Lends Claude the user's pointer for one action at a time, and gives it back.
///
/// Claude's clicks go out as real events, so that they work in every app, in menus and in the
/// Dock, and a real event takes the pointer to its spot. The pointer is the user's all the same:
/// it is only borrowed while they aren't clicking or dragging, it is hidden while it is away,
/// and a moment after the action it is back where they had it, plus whatever they moved the
/// mouse meanwhile. It goes back without an event, so whatever Claude opened, such as a menu,
/// doesn't hear of it and stays open.
@MainActor
final class PointerLending {
    /// The longest Claude waits for the user to let go of a mouse button, in seconds.
    var longestWait = 5.0
    /// The longest the pointer is kept somewhere to rest, for something that shows only while it is
    /// there. No longer than that takes: a click the user makes meanwhile without moving the mouse
    /// lands there, too.
    var longestHold = 5.0
    /// Between two looks while Claude has it, or waits for it.
    private static let lookInterval = 0.005
    /// Once it has been put back, when it is looked at again, each time so much later: an event of
    /// Claude's that was still on its way can carry it off once more. It shows after the first look.
    private static let looksAfterwards = [0.01, 0.025]
    /// How often it is put back then, at most.
    private static let mostRepeats = 4
    /// Even after that, one that was held up for longer is made good for this long, in seconds, and
    /// how often it is looked for. Nothing waits for that.
    private static let lateEventsCome = 0.5
    private static let lateLookInterval = 0.01

    private enum Stage {
        /// It is the user's.
        case home
        /// An action of Claude's has it.
        case out
        /// Claude has moved it somewhere, and it rests there (`hold`).
        case held
        /// The action is over, and it stays where that left it for a moment more.
        case lingering
        /// The user has pressed a button meanwhile: it goes back once they let go.
        case waiting
        /// It has been put back, and is looked at again to see that it stays there.
        case landing
    }

    /// Where the pointer is now, in global points; nil if macOS doesn't say.
    private let location: () -> CGPoint?
    /// Puts it somewhere without an event.
    private let warp: (CGPoint) -> Void
    /// What the user does with the buttons and the wheel meanwhile.
    private let mouse: UsersMouse
    /// Where the displays are, in global points.
    private let displays: () -> [CGRect]
    let cloak: PointerCloak
    /// Called once a pointer kept somewhere to rest no longer is.
    var onHoldEnded: () -> Void = {}
    /// Whether the user has moved the mouse since the pointer was borrowed, where a game may have put it
    /// elsewhere itself. Nil: wherever it has gone is the user's doing. See `PointerLoan.returnPlace`.
    var userMoved: () -> Bool? = { nil }

    private var stage = Stage.home
    private var loan: PointerLoan?
    /// Goes up with every stage, so that one that has been overtaken leaves things alone.
    private var serial = 0
    /// Looks at the pointer all along while it is away.
    private var looking: Task<Void, Never>?
    /// The loan before, for a moment: an event of it may have been held up, and get through only now.
    private var former: PointerLoan?
    /// Where it was put back last, and where macOS had it then, which may round the place. As
    /// long as nobody has moved it from there, it goes back to that very place after the next
    /// action too, and doesn't creep away over many of them.
    private var lastReturn: (place: CGPoint, seen: CGPoint)?

    /// The pointer put somewhere to rest, by the action or the list that is going on.
    private struct Rest {
        let pointer: PointerRest
        /// How often the user had pressed a button, and scrolled, by then.
        let presses: Int
        let scrolls: Int
        /// The user has used the mouse since.
        var isDisturbed = false
    }
    private var rest: Rest?

    init(location: @escaping () -> CGPoint?, warp: @escaping (CGPoint) -> Void, mouse: UsersMouse,
         displays: @escaping () -> [CGRect], cloak: PointerCloak) {
        self.location = location
        self.warp = warp
        self.mouse = mouse
        self.displays = displays
        self.cloak = cloak
    }

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// Whether Claude has the pointer, or it isn't quite back yet.
    var isOut: Bool { stage != .home }
    /// Whether it rests where Claude moved it.
    var isHeld: Bool { stage == .held }
    /// Whether it can be borrowed right now: not in the middle of a click, a double-click or a drag
    /// of the user's own. Nothing else holds the next action up: it goes on from where the one
    /// before left the pointer, if that hasn't gone home yet, and doesn't wait for it to land there.
    var isFree: Bool { stage != .out && stage != .waiting && !mouse.isClicking }

    // MARK: Borrowing

    /// How waiting for the pointer ended.
    enum Waited: Equatable {
        /// It can be borrowed now. `userPressed`: the user was clicking or dragging meanwhile.
        case free(userPressed: Bool)
        case notFree
    }

    /// Waits until the pointer can be borrowed: the action before is over, and the user isn't
    /// clicking or dragging. Not any longer than `deadline`, or once `shouldAbort` says so.
    func waitUntilFree(by deadline: Date, shouldAbort: () -> Bool) async -> Waited {
        var userPressed = false
        while !isFree {
            if mouse.isClicking || stage == .waiting { userPressed = true }
            if shouldAbort() || Task.isCancelled || Date() >= deadline { return .notFree }
            await snooze(Self.lookInterval)
        }
        return .free(userPressed: userPressed)
    }

    /// Borrows the pointer, and hides it. False if it can't be had right now (see `isFree`).
    /// Then whoever has it says `giveBack` once their action is over, whatever came of it.
    func borrow() -> Bool {
        guard isFree else { return false }
        switch stage {
        case .home: loan = newLoan(after: former)
        case .landing: loan = newLoan(after: loan)
        // Where the action before left it, the next one goes on: its home is still where the user had it.
        case .out, .held, .lingering, .waiting: break
        }
        former = nil
        rest = nil
        enter(.out)
        cloak.hide()
        keepLooking()
        return true
    }

    /// `before`: the last loan, if that is over only since a moment ago.
    private func newLoan(after before: PointerLoan?) -> PointerLoan? {
        guard let now = location() else { return nil }
        let time = Self.now()
        var before = before
        let home: CGPoint
        if let place = before?.placeBeforeLateEvent(now: now, time: time) {
            home = place    // carried off by an event of the action before, just now: the user doesn't have it there
        } else if let place = before?.returned, PointerLoan.distance(place, now) <= PointerLoan.tolerance {
            home = place
        } else if let lastReturn, PointerLoan.distance(lastReturn.seen, now) < 0.01 {
            home = lastReturn.place
        } else {
            home = now
        }
        return PointerLoan(home: home, now: now, time: time, after: before)
    }

    /// Looks at the pointer and the buttons every few milliseconds until it is back. So each event of
    /// Claude's is seen to get through, and whatever the user moves the mouse before the next one is
    /// taken in before that takes it back.
    private func keepLooking() {
        guard looking == nil else { return }
        looking = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.look()
                await snooze(self.stage == .held ? PointerRest.lookInterval : Self.lookInterval)
            }
        }
    }

    private func look() {
        mouse.look()
        if let now = location() { loan?.look(at: now, time: Self.now()) }
        if stage == .out || stage == .held || stage == .lingering { cloak.stayHidden() }
    }

    /// An event of Claude's is about to put the pointer at `point`.
    func willPut(at point: CGPoint) {
        guard stage == .out else { return }
        if let now = location() { loan?.willPut(at: point, from: now, time: Self.now()) }
        goOn()
    }

    /// The action goes on: the pointer stays hidden a little longer. For an event of Claude's that
    /// leaves the pointer where it is, such as a turn of the wheel, or while a button is held down.
    func goOn() {
        if stage == .out { cloak.hide() }
    }

    // MARK: Resting somewhere

    /// Keeps the pointer where Claude has just moved it, for a menu or a tip that shows only while
    /// it rests there. The next action goes on from there; `endHold` gives it back. So does the
    /// user, the moment they move the mouse, press a button or scroll: their hand always wins.
    /// `stopped` and `longestHold` end it as well. `stopped` is asked for as long as it rests, long
    /// after the action that moved it there may be over.
    func hold(at point: CGPoint, stopped: @escaping () -> Bool) {
        guard stage == .out else { return }
        enter(.held)
        rest = Rest(pointer: PointerRest(at: point), presses: mouse.presses.count, scrolls: mouse.scrolls)
        let current = serial
        let end = Self.now() + longestHold
        Task { @MainActor [weak self] in
            while let self, self.isStill(.held, current) {
                guard self.location() != nil, !self.restWasDisturbed(), !stopped(), Self.now() < end else {
                    self.giveBack(after: 0)
                    return
                }
                self.cloak.hide()
                await snooze(PointerRest.lookInterval)
            }
        }
    }

    /// Whether the user has used the mouse since Claude put the pointer somewhere to rest: moved it,
    /// pressed a button or scrolled. What showed while it rested there, such as a menu, may have
    /// closed then. Also after the pointer has gone back by itself: whatever showed doesn't hear of
    /// that, but it does once the user moves it from there. False if the action or the list that is
    /// going on hasn't had the pointer rest anywhere.
    func restWasDisturbed() -> Bool {
        guard let rest else { return false }
        if rest.isDisturbed { return true }
        var isDisturbed = mouse.presses.count != rest.presses || mouse.scrolls != rest.scrolls || mouse.holdsButton
        switch stage {
        case .held:
            look()
            // Held up on its way, Claude's move may not have got there yet: that is not the user's doing.
            if let now = location(), loan?.isWaitingForEvent != true, rest.pointer.hasLeft(at: now), userMoved() != false { isDisturbed = true }
        case .home:
            if let now = location(), lastReturn.map({ PointerLoan.distance($0.seen, now) > PointerLoan.tolerance }) ?? true,
               userMoved() != false { isDisturbed = true }
        case .out, .lingering, .waiting, .landing:
            break    // on its way: told once it is back
        }
        self.rest?.isDisturbed = isDisturbed
        return isDisturbed
    }

    /// Gives back a pointer that rests somewhere: the action or the list that put it there is over,
    /// or goes on with something that doesn't need it there. Does nothing otherwise.
    func endHold() {
        if stage == .held { giveBack(after: 0) }
        rest = nil
    }

    // MARK: Giving back

    /// The action is over: after `rest` seconds, the pointer goes back. Nobody waits for that, not
    /// even the next action. Does nothing if it is back, or on its way.
    func giveBack(after rest: Double = PointerLoan.restAfterAction) {
        guard stage == .out || stage == .held else { return }
        let wasHeld = stage == .held
        enter(.lingering)
        if wasHeld { onHoldEnded() }
        // Never moved after all, as when the action was stopped before it began.
        guard loan?.wasPut == true else { return finish(at: nil) }
        let current = serial
        Task { @MainActor [weak self] in
            await snooze(rest)
            await self?.bringBack(current)
        }
    }

    private func bringBack(_ lingering: Int) async {
        // Claude's last event takes a moment to get through. Then its button has been down, and is up
        // again, and the pointer is where the event put it.
        for _ in 0..<20 {
            guard isStill(.lingering, lingering) else { return }
            look()
            if mouse.holdsButton || (!mouse.claudesPressIsUnderWay && loan?.isWaitingForEvent != true) { break }
            await snooze(Self.lookInterval)
        }
        guard isStill(.lingering, lingering) else { return }

        // The user has pressed a button of their own meanwhile. The pointer is never pulled from
        // under their hand: it shows again, and goes back once they have let go. If they have
        // dragged something by then, it stays where they dragged it.
        if mouse.holdsButton {
            enter(.waiting)
            let waiting = serial
            cloak.show()
            let pressedAt = location()
            let deadline = Date().addingTimeInterval(longestWait)
            while mouse.holdsButton, Date() < deadline {
                await snooze(Self.lookInterval)
                guard isStill(.waiting, waiting) else { return }
            }
            guard !mouse.holdsButton, let pressedAt, let now = location(),
                  PointerLoan.distance(pressedAt, now) <= 2 * PointerLoan.tolerance else { return finish(at: nil) }
        }

        guard let now = location(), let place = loan?.returnPlace(from: now, time: Self.now(), displays: displays(), userMoved: userMoved()) else {
            return finish(at: nil)
        }
        if PointerLoan.distance(now, place) > PointerLoan.tolerance { warp(place) }
        enter(.landing)
        let landing = serial
        var repeats = 0
        var looks = 0
        while looks < Self.looksAfterwards.count {
            await snooze(Self.looksAfterwards[looks])
            guard isStill(.landing, landing) else { return }
            if repeats < Self.mostRepeats, makeGoodLateEvent(of: &loan) {
                repeats += 1
                looks = 0
            } else {
                cloak.show()
                looks += 1
            }
        }
        finish(at: place)
    }

    /// Should an event of a loan that is over have been held up, and have carried the pointer off once
    /// more, puts it back. True if one has, even if the pointer can't be put back just now.
    private func makeGoodLateEvent(of loan: inout PointerLoan?) -> Bool {
        guard let now = location(), let place = loan?.placeBeforeLateEvent(now: now, time: Self.now()) else { return false }
        // Never from under a button that is down. If it is Claude's, held up as well, it is up in a moment.
        if !mouse.look() { warp(PointerLoan.kept(place, on: displays())) }
        return true
    }

    /// Goes on looking for an event of Claude's that was held up for longer, now that the pointer is
    /// the user's again. Nothing waits for this, and the next action ends it.
    private func watchForLateEvents() {
        let current = serial
        let end = Self.now() + Self.lateEventsCome
        Task { @MainActor [weak self] in
            while Self.now() < end {
                await snooze(Self.lateLookInterval)
                guard let self, self.isStill(.home, current) else { return }
                _ = self.makeGoodLateEvent(of: &self.former)
            }
            if let self, self.isStill(.home, current) { self.former = nil }
        }
    }

    /// Gives it back this instant, whatever is going on. For when the app quits.
    func giveBackNow() {
        guard isOut else { return cloak.show() }
        var place: CGPoint?
        if loan?.wasPut == true, !mouse.holdsButton, let now = location() {
            place = loan?.returnPlace(from: now, time: Self.now(), displays: displays(), userMoved: userMoved())
            if let place, PointerLoan.distance(now, place) > PointerLoan.tolerance { warp(place) }
        }
        finish(at: place)
    }

    /// The pointer is the user's again. `place`: where it was put back, unless they have it somewhere of their own.
    private func finish(at place: CGPoint?) {
        enter(.home)
        looking?.cancel()
        looking = nil
        former = place == nil ? nil : loan
        loan = nil
        lastReturn = nil
        if let place, let now = location(), PointerLoan.distance(place, now) <= PointerLoan.tolerance { lastReturn = (place, now) }
        cloak.show()
        if former != nil { watchForLateEvents() }
    }

    private func enter(_ next: Stage) {
        stage = next
        serial += 1
    }

    private func isStill(_ expected: Stage, _ current: Int) -> Bool {
        stage == expected && serial == current
    }
}
