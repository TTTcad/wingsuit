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
    /// The longest the pointer is kept somewhere to rest, for something that shows only while it is there.
    var longestHold = 10.0
    /// Between two looks while waiting.
    private static let lookInterval = 0.005
    /// Once it is back, when it is looked at again, each time so much later: an event of Claude's
    /// that was still on its way can carry it off once more.
    private static let looksAfterwards = [0.01, 0.025]
    /// How often it is put back then, at most.
    private static let mostRepeats = 4

    private enum Stage {
        /// It is the user's.
        case home
        /// An action of Claude's has it.
        case out
        /// Claude has moved it somewhere, and it rests there (`hold`).
        case held
        /// It is on its way back.
        case returning
    }

    /// What the mouse buttons are doing.
    struct Buttons {
        /// Whether any is down, one of Claude's included.
        var anyIsDown: () -> Bool
        /// Whether the user is holding one down.
        var userHoldsOne: () -> Bool
        /// Whether the user pressed one so little ago that it may be the first of a double-click.
        var userJustPressedOne: () -> Bool
    }

    /// Where the pointer is now, in global points; nil if macOS doesn't say.
    private let location: () -> CGPoint?
    /// Puts it somewhere without an event.
    private let warp: (CGPoint) -> Void
    private let buttons: Buttons
    /// Where the displays are, in global points.
    private let displays: () -> [CGRect]
    let cloak: PointerCloak
    /// Called once a pointer kept somewhere to rest no longer is.
    var onHoldEnded: () -> Void = {}

    private var stage = Stage.home
    private var loan: PointerLoan?
    /// Goes up with every stage, so that one that has been overtaken leaves things alone.
    private var serial = 0
    /// Where it was put back last, and where macOS had it then, which may round the place. As
    /// long as nobody has moved it from there, it goes back to that very place after the next
    /// action too, and doesn't creep away over many of them.
    private var lastReturn: (place: CGPoint, seen: CGPoint)?

    init(location: @escaping () -> CGPoint?, warp: @escaping (CGPoint) -> Void, buttons: Buttons,
         displays: @escaping () -> [CGRect], cloak: PointerCloak) {
        self.location = location
        self.warp = warp
        self.buttons = buttons
        self.displays = displays
        self.cloak = cloak
    }

    /// Whether Claude has the pointer, or it isn't quite back yet.
    var isOut: Bool { stage != .home }
    /// Whether it rests where Claude moved it.
    var isHeld: Bool { stage == .held }
    /// Whether it can be borrowed right now. One that rests somewhere can: the next action goes on from there.
    var isFree: Bool { (stage == .home || stage == .held) && !userIsClicking }
    /// Whether the user is in the middle of a click, a double-click or a drag of their own.
    private var userIsClicking: Bool { buttons.userHoldsOne() || buttons.userJustPressedOne() }

    // MARK: Borrowing

    /// How waiting for the pointer ended.
    enum Waited: Equatable {
        /// It can be borrowed now. `userPressed`: the user was clicking or dragging meanwhile.
        case free(userPressed: Bool)
        case notFree
    }

    /// Waits until the pointer can be borrowed: it is back from the action before, and the user
    /// isn't clicking or dragging. Not any longer than `deadline`, or once `shouldAbort` says so.
    func waitUntilFree(by deadline: Date, shouldAbort: () -> Bool) async -> Waited {
        var userPressed = false
        while !isFree {
            if userIsClicking { userPressed = true }
            if shouldAbort() || Task.isCancelled || Date() >= deadline { return .notFree }
            await snooze(Self.lookInterval)
        }
        return .free(userPressed: userPressed)
    }

    /// Borrows the pointer, and hides it. False if it can't be had right now (see `isFree`).
    /// Then whoever has it says `giveBack` once their action is over, whatever came of it.
    func borrow() -> Bool {
        guard isFree else { return false }
        // From where it rests, the next action goes on: its home is still where the user had it.
        if stage != .held {
            loan = location().map { now in
                if let lastReturn, PointerLoan.distance(lastReturn.seen, now) < 0.01 { return PointerLoan(home: lastReturn.place) }
                return PointerLoan(home: now)
            }
        }
        enter(.out)
        cloak.hide()
        return true
    }

    /// An event of Claude's is about to put the pointer at `point`.
    func willPut(at point: CGPoint) {
        guard stage == .out else { return }
        if let now = location() { loan?.willPut(at: point, from: now) }
        cloak.hide()    // the action goes on: it stays hidden a little longer
    }

    /// Keeps the pointer where Claude has just moved it, for a menu or a tip that shows only while
    /// it rests there. The next action goes on from there; `endHold` gives it back. So does the
    /// user, the moment they move the mouse or press a button: their hand always wins. `stopped`
    /// and `longestHold` end it as well.
    func hold(at point: CGPoint, stopped: @escaping () -> Bool) {
        guard stage == .out else { return }
        enter(.held)
        let current = serial
        let rest = PointerRest(at: point)
        let deadline = Date().addingTimeInterval(longestHold)
        Task { @MainActor [weak self] in
            while let self, self.isStill(.held, current) {
                guard let now = self.location(), !rest.hasLeft(at: now), !self.userIsClicking, !stopped(), Date() < deadline else {
                    self.giveBack(after: 0)
                    return
                }
                self.cloak.hide()
                await snooze(PointerRest.lookInterval)
            }
        }
    }

    /// Gives back a pointer that rests somewhere. Does nothing otherwise.
    func endHold() {
        if stage == .held { giveBack(after: 0) }
    }

    // MARK: Giving back

    /// The action is over: after `rest` seconds, the pointer goes back. That isn't waited for
    /// here; the next action does (`waitUntilFree`). Does nothing if it is back, or on its way.
    func giveBack(after rest: Double = PointerLoan.restAfterAction) {
        guard stage == .out || stage == .held else { return }
        let wasHeld = stage == .held
        enter(.returning)
        if wasHeld { onHoldEnded() }
        // Never moved after all, as when the action was stopped before it began.
        guard loan?.wasPut == true else { return finish(at: nil) }
        let current = serial
        Task { @MainActor [weak self] in
            await snooze(rest)
            await self?.bringBack(current)
        }
    }

    private func bringBack(_ current: Int) async {
        // Claude's last event takes a moment to get through. Then its button is up, and the
        // pointer where the event put it.
        for _ in 0..<20 {
            guard isStill(.returning, current) else { return }
            guard let now = location() else { return finish(at: nil) }
            if !buttons.anyIsDown(), loan?.isWaitingForEvent(at: now) != true { break }
            await snooze(Self.lookInterval)
        }
        guard isStill(.returning, current) else { return }

        // The user has pressed a button of their own meanwhile. The pointer is never pulled from
        // under their hand: it shows again, and goes back once they have let go. If they have
        // dragged something by then, it stays where they dragged it.
        if buttons.userHoldsOne() {
            cloak.show()
            let pressedAt = location()
            let deadline = Date().addingTimeInterval(longestWait)
            while buttons.userHoldsOne(), Date() < deadline {
                await snooze(Self.lookInterval)
                guard isStill(.returning, current) else { return }
            }
            guard !buttons.userHoldsOne(), let pressedAt, let now = location(),
                  PointerLoan.distance(pressedAt, now) <= 2 * PointerLoan.tolerance else { return finish(at: nil) }
        }

        guard let now = location(), let place = loan?.returnPlace(from: now, displays: displays()) else { return finish(at: nil) }
        if PointerLoan.distance(now, place) > PointerLoan.tolerance { warp(place) }
        var repeats = 0
        var look = 0
        while look < Self.looksAfterwards.count {
            await snooze(Self.looksAfterwards[look])
            guard isStill(.returning, current) else { return }
            if repeats < Self.mostRepeats, let now = location(), loan?.wasCarriedOff(to: now) == true {
                warp(place)
                repeats += 1
                look = 0
            } else {
                cloak.show()
                look += 1
            }
        }
        finish(at: place)
    }

    /// Gives it back this instant, whatever is going on. For when the app quits.
    func giveBackNow() {
        guard isOut else { return cloak.show() }
        var place: CGPoint?
        if loan?.wasPut == true, let now = location() {
            place = loan?.returnPlace(from: now, displays: displays())
            if let place, PointerLoan.distance(now, place) > PointerLoan.tolerance { warp(place) }
        }
        finish(at: place)
    }

    /// The pointer is the user's again.
    private func finish(at place: CGPoint?) {
        enter(.home)
        loan = nil
        lastReturn = nil
        if let place, let now = location(), PointerLoan.distance(place, now) <= PointerLoan.tolerance { lastReturn = (place, now) }
        cloak.show()
    }

    private func enter(_ next: Stage) {
        stage = next
        serial += 1
    }

    private func isStill(_ expected: Stage, _ current: Int) -> Bool {
        stage == expected && serial == current
    }
}
