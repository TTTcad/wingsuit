import AppKit
import Carbon.HIToolbox

enum MouseButton: String {
    case left, right, middle
}

struct InputError: Error, CustomStringConvertible {
    let description: String
}

/// What decides where typed text ends up. While Claude types, none of it
/// changes unless the user switches to another app or clicks somewhere.
struct KeyboardFocus: Equatable {
    /// The process id of the app in front.
    var app: pid_t?
    /// How often the user has pressed a mouse button by their own hand, other than on the chat, which
    /// never takes the keyboard while Claude works (`MousePresses.countOffChat`). Claude's own clicks
    /// never count. macOS has a count of its own, but that takes them for the user's, half a second late.
    var clicks: UInt32

    @MainActor
    static func current(clicks: UInt32) -> KeyboardFocus {
        KeyboardFocus(app: SafeMode.isOn ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier, clicks: clicks)
    }
}

/// Moves the pointer and presses keys on the user's behalf.
@MainActor
final class InputController {
    /// Stamped on every event this app creates, so its own listeners can tell
    /// Claude's input from the user's.
    static let syntheticEventMarker: Int64 = 0x57494E47

    static var hasPermission: Bool { !SafeMode.isOn && AXIsProcessTrusted() }

    /// A helper's: the pointer and the keys in front are the user's, and none of it is ever for a helper. Should something of it get this far all
    /// the same, it ends here.
    var isMuted = false
    /// What was held back, for the self-test.
    private(set) var mutedForTesting = 0

    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        // The user's own mouse and keys are never held up for what Claude does.
        source?.localEventsSuppressionInterval = 0
        return source
    }()
    private let inputSources = InputSourceGuard()

    /// What the user does with the mouse while Claude works.
    private(set) lazy var mouse = UsersMouse(aButtonIsDown: { [weak self] in
        guard SafeMode.isOn else { return Self.aButtonIsDown }
        return self.map { $0.userHoldsButtonForTesting || $0.buttonDown != nil } ?? false
    })

    /// The user's pointer, which every click, drag, scroll and pointer move borrows: `ToolRouter.usingPointer`.
    private(set) lazy var lending: PointerLending = {
        let lending = PointerLending(
            location: { [weak self] in self?.pointerIfKnown() }, warp: { [weak self] in self?.warpPointer(to: $0) },
            mouse: mouse, displays: { Displays.all().map(Displays.bounds) },
            cloak: PointerCloak(calls: SafeMode.isOn ? .pretend : .system))
        lending.userMoved = { [weak self] in self?.userHasMovedMouse }
        return lending
    }()

    /// In the self-test's safe mode nothing is sent. A test can look at what would have been.
    var recorder: ((CGEvent) -> Void)?
    /// In the self-test's safe mode, where the pointer would be. Once a test sets it, or an action
    /// first borrows the pointer, it stands in for the real one, which safe mode never moves: it
    /// follows Claude's moves, and goes back, as that would.
    var pointerForTesting: CGPoint?
    /// In safe mode, whether the user is holding a mouse button down. The real ones are never looked
    /// at. What they press is handed to `mouse`, as macOS would.
    var userHoldsButtonForTesting = false
    /// In safe mode, whether the user moves the mouse. Their real hand is never looked at.
    var userMovesForTesting: Bool?
    /// In safe mode, whether the app in front hides the pointer, as a game does that has taken over the mouse.
    var appHidesPointerForTesting = false
    /// In safe mode, each place the pointer was put back to without an event, in order.
    private(set) var warpsForTesting: [CGPoint] = []

    /// Whether Claude's clicks and keys have somewhere to go.
    var isAvailable: Bool { Self.hasPermission || (SafeMode.isOn && recorder != nil) }

    /// While true, no more keys go for now: the user is saying something to Claude, or typing in the chat. Asked before
    /// every key; see TalkGate.swift.
    var keysMustWait: () -> Bool = { false }
    /// Called before the first of some keys goes, and before they go on after such a wait: the user may have left the
    /// keyboard in the chat.
    var beforeKeysGo: () async -> Void = {}
    /// Keys are going now, one after another. Not while they wait.
    private(set) var isPressingKeys = false

    /// Waits while keys must, and sees to it that they go to the user's app. False once `shouldAbort` says to stop: then
    /// the keyboard is left where it is, which may be the chat the user is typing in. `isFirst`: none has gone yet.
    private func keysMayGo(isFirst: Bool = false, _ shouldAbort: () -> Bool) async -> Bool {
        guard isFirst || keysMustWait() else { return !shouldAbort() }
        isPressingKeys = false
        repeat {
            while keysMustWait() {
                if shouldAbort() { return false }
                await snooze(0.02)
            }
            if shouldAbort() { return false }
            await beforeKeysGo()
            await usePlainLayout()    // the user's own was put back for writing in the chat
        } while keysMustWait()    // they may have gone back to it meanwhile
        isPressingKeys = true
        return !shouldAbort()
    }

    /// The keys and the mouse button that Claude is holding down at this moment, and where the
    /// button went down or was dragged to. The user may have moved the pointer since.
    private var keysDown: [UInt16] = []
    private var buttonDown: MouseButton?
    private var buttonPlace = CGPoint.zero
    /// Where Claude's last event put the pointer, since it was borrowed: what the next one says it moves it from.
    private var lastPut: CGPoint?
    /// The user's own hand on the mouse while a request goes on, and how far it had moved it as the pointer was borrowed.
    let hand = UsersHand()
    private var handAtBorrowing = HandMoves()

    /// Lets go of everything, and gives the user their pointer back. For when the app quits in the
    /// middle of a click, a drag or a shortcut: the Mac would think that the key is still down.
    func releaseEverything() {
        if let buttonDown {
            let (_, up, button) = Self.events(for: buttonDown)
            let release = CGEvent(mouseEventSource: source, mouseType: up,
                                  mouseCursorPosition: buttonPlace, mouseButton: button)
            release?.flags = []
            post(release)
        }
        for key in keysDown.reversed() { postKey(key, down: false, flags: []) }
        // What was just sent goes first: getting through later, it would take the pointer away again.
        if lending.isOut, !SafeMode.isOn { usleep(30_000) }
        lending.giveBackNow()
    }

    /// `movement`: how far the event says the mouse has moved. By itself, as far as the pointer goes with it:
    /// games that have taken over the mouse look at that alone, and not at where the pointer is.
    private func post(_ event: CGEvent?, moving movement: MouseSteps.Step? = nil) {
        guard let event, !holdsBack("an event") else { return }
        keepTrack(of: event)
        if Self.movesPointer.contains(event.type) {
            if let movement = movement ?? (lastPut ?? pointerIfKnown()).map({ MouseSteps.moved(from: $0, to: event.location) }) {
                event.setIntegerValueField(.mouseEventDeltaX, value: Int64(movement.dx))
                event.setIntegerValueField(.mouseEventDeltaY, value: Int64(movement.dy))
            }
            lastPut = event.location
            lending.willPut(at: event.location)
        } else if event.type == .scrollWheel {
            lending.goOn()
        }
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
        if SafeMode.isOn {
            if pointerForTesting != nil, Self.movesPointer.contains(event.type) { pointerForTesting = event.location }
            recorder?(event)
        } else {
            event.post(tap: .cghidEventTap)
        }
    }

    private func holdsBack(_ what: String) -> Bool {
        guard isMuted else { return false }
        mutedForTesting += 1
        Log.write("Held back \(what) from a helper, which has the background only")
        return true
    }

    private func keepTrack(of event: CGEvent) {
        let hadOneDown = buttonDown != nil
        switch event.type {
        case .leftMouseDown: buttonDown = .left
        case .rightMouseDown: buttonDown = .right
        case .otherMouseDown: buttonDown = .middle
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: buttonDown = nil
        default: break
        }
        if buttonDown != nil, Self.movesPointer.contains(event.type) { buttonPlace = event.location }
        // So that a button that is down is known for Claude's, and not taken for the user's.
        if !hadOneDown, buttonDown != nil { mouse.claudePressed() }
        if hadOneDown, buttonDown == nil { mouse.claudeLetGo() }
    }

    /// Whether the app in front hides the pointer, as a game does that has taken over the mouse.
    private var appHidesPointer: Bool { SafeMode.isOn ? appHidesPointerForTesting : MouseCapture.appHidesPointer }
    /// The same at this moment, also some time after Claude last had the pointer: the game may be over since.
    var aGameHasMouse: Bool { SafeMode.isOn ? appHidesPointerForTesting : MouseCapture.appStillHidesPointer }

    /// What Wingsuit's own shortcuts have to do with the keys Claude presses. Supplied by the app.
    struct OwnShortcuts {
        /// Whether pressing these keys sets one of them off.
        var haveKeys: (_ keyCode: UInt16, _ flags: CGEventFlags) -> Bool = { _, _ in false }
        /// Sets those with such keys aside, so that the keys go to the app in front, and brings them back.
        var setAside: (_ keys: (keyCode: UInt16, flags: CGEventFlags)?) -> Void = { _ in }
    }
    var ownShortcuts = OwnShortcuts()

    /// Whether the user has moved the mouse since Claude borrowed the pointer, in front of a game that may move
    /// the pointer itself. Nil anywhere else, where only the user does.
    private var userHasMovedMouse: Bool? {
        guard appHidesPointer else { return nil }
        return SafeMode.isOn ? userMovesForTesting : hand.moves.hasMoved(since: handAtBorrowing)
    }

    /// Whether the user has taken the mouse since `before`: their hand always wins.
    private func userHasTakenMouse(since before: HandMoves) -> Bool {
        SafeMode.isOn ? userMovesForTesting == true : hand.moves.hasTaken(since: before)
    }

    private static func dragged(_ button: MouseButton) -> CGEventType {
        switch button {
        case .left: return .leftMouseDragged
        case .right: return .rightMouseDragged
        case .middle: return .otherMouseDragged
        }
    }

    private static func events(for button: MouseButton) -> (down: CGEventType, up: CGEventType, button: CGMouseButton) {
        switch button {
        case .left: return (.leftMouseDown, .leftMouseUp, .left)
        case .right: return (.rightMouseDown, .rightMouseUp, .right)
        case .middle: return (.otherMouseDown, .otherMouseUp, .center)
        }
    }

    /// Whether Claude pressed this key or button.
    static func isClaudes(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
    }

    private static let clicksAndKeys: Set<NSEvent.EventType> = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .keyDown, .keyUp, .flagsChanged,
    ]

    /// Whether a click or a key press was made by this app rather than by the
    /// user's own hands. Other events say nothing about that: macOS makes many
    /// of those in the app's own name.
    static func isSynthetic(_ event: NSEvent) -> Bool {
        guard clicksAndKeys.contains(event.type), let cgEvent = event.cgEvent else { return false }
        return cgEvent.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker
            || cgEvent.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
    }

    // MARK: Pointer

    private static let movesPointer: Set<CGEventType> = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
    ]

    /// Where the pointer is, in global points measured from the top-left of the main display.
    /// That is where the user has it, except in the moments that Claude has borrowed it (`lending`).
    func pointerLocation() -> CGPoint {
        pointerIfKnown() ?? .zero
    }

    private func pointerIfKnown() -> CGPoint? {
        if SafeMode.isOn, let pointerForTesting { return pointerForTesting }
        return CGEvent(source: nil)?.location
    }

    /// Borrows the pointer for an action, and hides it meanwhile. False while the user is pressing
    /// a mouse button, or while it isn't back from the action before.
    func borrowPointer() -> Bool {
        // From here on, safe mode's stand-in goes there and back as the real pointer would.
        if SafeMode.isOn, pointerForTesting == nil { pointerForTesting = pointerIfKnown() }
        lastPut = nil
        if !lending.isOut {
            // From where it rests, the next action goes on: it was borrowed before that.
            handAtBorrowing = hand.moves
            MouseCapture.look()
        }
        return lending.borrow()
    }

    /// Puts the pointer somewhere without an event: no app hears of it, so a menu or a tip that
    /// Claude has just opened stays as it is.
    private func warpPointer(to point: CGPoint) {
        guard !holdsBack("a pointer move") else { return }
        guard !SafeMode.isOn else {
            warpsForTesting.append(point)
            pointerForTesting = point
            return
        }
        CGWarpMouseCursorPosition(PointerLoan.wholePoint(nearest: point, on: Displays.all().map(Displays.bounds)))
        // Or else macOS holds the mouse still for a quarter of a second after it. While Wingsuit hides the pointer, there
        // is no telling whether a game has taken over the mouse: then it is said once the pointer shows again.
        if !lending.cloak.isHidden { MouseCapture.reconnect() }
    }

    /// Whether any mouse button is down, whoever pressed it: `MousePresses` tells whose it is.
    private static var aButtonIsDown: Bool {
        (0..<8).contains { number in
            CGMouseButton(rawValue: number).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
        }
    }

    /// How long the pointer rests on its target before a button goes down or the
    /// wheel turns: long enough for the app there to know where it is, too short to notice.
    static let restBeforePress = 0.015
    /// The pause between the clicks of a double-click: with a press of `HandTiming.press`
    /// before and after it, well inside the double-click time.
    static let pauseBetweenClicks = 0.07
    /// How long a drag holds the button before it sets out, and the moves it makes from there.
    static let holdBeforeDrag = 0.08
    static let dragMoves = 12
    static let dragMovePause = 0.012
    static var dragTravel: Double { Double(dragMoves) * dragMovePause }

    /// Puts the pointer on a point at once, in a single move: clicks happen without
    /// the pointer travelling there first. `movement`: how far the event says the mouse has moved, if not as far as that.
    func move(to target: CGPoint, moving movement: MouseSteps.Step? = nil) {
        let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                            mouseCursorPosition: target, mouseButton: .left)
        event?.flags = []
        post(event, moving: movement)
    }

    /// Moves the pointer there, then lets it rest a moment. False if `shouldAbort`
    /// says to stop, before the move or after it: once the user has pressed Stop,
    /// the pointer is theirs again.
    private func arrive(at point: CGPoint, shouldAbort: () -> Bool) async -> Bool {
        if shouldAbort() { return false }
        move(to: point)
        await snooze(Self.restBeforePress)
        return !shouldAbort()
    }

    /// How long something was held down, and what ended it.
    struct Held: Equatable {
        enum Ending: Equatable {
            /// It was held for as long as it was to be.
            case whole
            /// `shouldAbort` said to stop: the user pressed Stop, or an off-limits app came in the way.
            case stopped
            /// The user moved the mouse, which is theirs.
            case usersHand
        }

        var seconds = 0.0
        var ending = Ending.whole
    }

    /// Keeps what is down that way for so long, and looks all along whether to let go sooner.
    /// - Parameters:
    ///   - watchingMouse: the user's own hand on the mouse ends it.
    ///   - meanwhile: called every moment, with the seconds so far.
    private func keepDown(for seconds: Double, watchingMouse: Bool, shouldAbort: () -> Bool,
                          meanwhile: @MainActor (Double) -> Void = { _ in }) async -> Held {
        let start = ProcessInfo.processInfo.systemUptime
        let before = hand.moves
        while true {
            let sofar = ProcessInfo.processInfo.systemUptime - start
            if sofar >= seconds { return Held(seconds: seconds) }
            // A task that has been cancelled no longer sleeps, and must not go round and round here.
            if shouldAbort() || Task.isCancelled { return Held(seconds: sofar, ending: .stopped) }
            if watchingMouse, userHasTakenMouse(since: before) { return Held(seconds: sofar, ending: .usersHand) }
            lending.goOn()
            meanwhile(sofar)
            await snooze(min(HandTiming.lookInterval, seconds - sofar))
        }
    }

    /// Returns nil if `shouldAbort` stopped it before the first click, and otherwise how long the
    /// button was held, if it was to be held.
    /// - Parameters:
    ///   - inPlace: no event says that the mouse has moved, wherever the pointer was before: a game that has
    ///     taken over the mouse would turn its view with the movement.
    ///   - seconds: how long the button stays down, the last time. Nil for an ordinary click.
    @discardableResult
    func click(at point: CGPoint, button: MouseButton, count: Int, flags: CGEventFlags, inPlace: Bool = false,
               holding seconds: Double? = nil, shouldAbort: () -> Bool = { false }) async -> Held? {
        if inPlace {
            if shouldAbort() { return nil }
        } else {
            guard await arrive(at: point, shouldAbort: shouldAbort) else { return nil }
        }

        let (downType, upType, cgButton) = Self.events(for: button)
        let clicks = min(max(count, 1), 3)
        let movement: MouseSteps.Step? = inPlace ? MouseSteps.Step.still : nil
        var held = Held()
        await holding(flags) { flags in
            for index in 1...clicks {
                let down = CGEvent(mouseEventSource: source, mouseType: downType,
                                   mouseCursorPosition: point, mouseButton: cgButton)
                down?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                down?.flags = flags
                post(down, moving: movement)
                if index == clicks, let seconds {
                    held = await keepDown(for: seconds, watchingMouse: true, shouldAbort: shouldAbort)
                } else {
                    await snooze(HandTiming.press)
                }

                let up = CGEvent(mouseEventSource: source, mouseType: upType,
                                 mouseCursorPosition: point, mouseButton: cgButton)
                up?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                up?.flags = flags
                post(up, moving: movement)
                if index < clicks {
                    await snooze(Self.pauseBetweenClicks)
                    if shouldAbort() { return }
                }
            }
        }
        return held
    }

    /// How a drag ended.
    enum DragOutcome: Equatable {
        /// Stopped before the button went down: nothing happened.
        case notStarted
        /// Stopped with the button down: it went back to where it began and was let go there,
        /// so nothing is dropped anywhere on the way, such as a file on a folder it passed.
        case takenBack
        /// The same, because the user took the mouse in the middle of a long drag.
        case leftToUser
        /// Let go where it ends.
        case done
    }

    /// `shouldAbort` is asked between steps. When it returns true (the user pressed Stop,
    /// the Mac was locked, or an off-limits app came under where it ends) the drag ends at
    /// once. Once the button is down, it is still let go, but only after the pointer has
    /// gone back to where the drag began. `pressed` is called once the button is down.
    ///
    /// The pointer goes to the start at once, but moves to the end in steps with
    /// the button held: apps only see a drag in the moves between.
    ///
    /// `seconds`: how long the way takes, if not as briskly as usual, such as to turn the view of a game.
    @discardableResult
    func drag(from start: CGPoint, to end: CGPoint, button: MouseButton = .left, taking seconds: Double? = nil,
              shouldAbort: () -> Bool = { false }, pressed: () -> Void = {}) async -> DragOutcome {
        guard await arrive(at: start, shouldAbort: shouldAbort) else { return .notStarted }

        let (downType, upType, cgButton) = Self.events(for: button)
        let down = CGEvent(mouseEventSource: source, mouseType: downType,
                           mouseCursorPosition: start, mouseButton: cgButton)
        down?.setIntegerValueField(.mouseEventClickState, value: 1)
        down?.flags = []
        post(down)
        pressed()
        await snooze(Self.holdBeforeDrag)

        func go(to point: CGPoint) {
            let moved = CGEvent(mouseEventSource: source, mouseType: Self.dragged(button),
                                mouseCursorPosition: point, mouseButton: cgButton)
            moved?.flags = []
            post(moved)
        }
        let began = ProcessInfo.processInfo.systemUptime
        let before = hand.moves
        var step = 0
        var progress = 0.0
        var stopped = false
        var leftToUser = false
        while progress < 1 {
            if shouldAbort() || Task.isCancelled {
                stopped = true
                break
            }
            // A long one keeps the pointer from the user for a while: their hand on the mouse ends it.
            if let seconds, seconds >= Self.longDrag, userHasTakenMouse(since: before) {
                stopped = true
                leftToUser = true
                break
            }
            step += 1
            // With a time given, it goes by the clock, however long each step takes.
            progress = seconds.map { min((ProcessInfo.processInfo.systemUptime - began + Self.dragMovePause) / max($0, 0.01), 1) }
                ?? Double(step) / Double(Self.dragMoves)
            go(to: CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress))
            await snooze(Self.dragMovePause)
        }
        if !stopped {
            await snooze(0.06)
            stopped = shouldAbort()
        }

        // The button is always let go, even when stopped part-way. Stopped, it is first taken
        // back to where the drag began: let go on the way, a file would land in whatever folder
        // or window it was passing, and a row or a slider would end up somewhere nobody chose.
        if stopped {
            go(to: start)
            await snooze(0.05)
        }
        let up = CGEvent(mouseEventSource: source, mouseType: upType,
                         mouseCursorPosition: stopped ? start : end, mouseButton: cgButton)
        up?.setIntegerValueField(.mouseEventClickState, value: 1)
        up?.flags = []
        post(up)
        return leftToUser ? .leftToUser : stopped ? .takenBack : .done
    }

    /// From this long on, in seconds, a drag gives way to the user's hand.
    static let longDrag = 1.0

    /// Moves the mouse by an amount, in points, in many small moves as a hand would. That is how a game
    /// that has taken over the mouse turns its view. False once `shouldAbort` says to stop.
    /// - Parameters:
    ///   - start: where it sets out from. If the pointer is somewhere else, it is put there first, by an
    ///     event that says the mouse hasn't moved.
    ///   - area: the part of the app's window the pointer stays in.
    func moveBy(dx: Double, dy: Double, from start: CGPoint, within area: CGRect, shouldAbort: () -> Bool = { false }) async -> Bool {
        var way = [pointerLocation()]
        if PointerLoan.distance(way[0], start) >= 0.5 {
            if shouldAbort() || Task.isCancelled { return false }
            move(to: start, moving: MouseSteps.Step.still)
            way.append(start)
            await snooze(Self.restBeforePress)    // until it is there: a game may go by where it is now
        }
        for step in MouseSteps.split(dx: dx, dy: dy) {
            if shouldAbort() || Task.isCancelled { return false }
            let from = MouseSteps.start(seenAt: pointerLocation(), way: way, isTheirs: appHidesPointer)
            let next = MouseSteps.place(from: from, by: step, on: area)
            way.append(next)
            move(to: next, moving: step)
            await snooze(MouseSteps.pause)
        }
        return true
    }

    /// Pushes against the edge of the display that the pointer is at, as a hand does to bring out a hidden
    /// menu bar or Dock: the mouse goes on, and the pointer can't.
    func push(against edge: ScreenEdge, at point: CGPoint, shouldAbort: () -> Bool = { false }) async {
        for push in 1...ScreenEdge.pushes {
            for _ in 0..<ScreenEdge.pushMoves {
                if shouldAbort() || Task.isCancelled { return }
                let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                    mouseCursorPosition: point, mouseButton: .left)
                event?.flags = []
                post(event, moving: edge.push)
                await snooze(Self.dragMovePause)
            }
            if push < ScreenEdge.pushes { await snooze(ScreenEdge.betweenPushes) }
        }
    }

    /// Scrolls with the pointer over a point. Positive `vertical` reveals content
    /// further down; positive `horizontal` reveals content further right.
    func scroll(at point: CGPoint, vertical: Int, horizontal: Int, shouldAbort: () -> Bool = { false }) async {
        guard await arrive(at: point, shouldAbort: shouldAbort) else { return }

        let linesPerNotch: Int32 = 3
        let notches = max(abs(vertical), abs(horizontal))
        guard notches > 0 else { return }
        for _ in 0..<notches {
            // A positive wheel value scrolls toward the top or left of the content.
            let wheelY: Int32 = vertical == 0 ? 0 : (vertical > 0 ? -linesPerNotch : linesPerNotch)
            let wheelX: Int32 = horizontal == 0 ? 0 : (horizontal > 0 ? -linesPerNotch : linesPerNotch)
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                wheel1: wheelY, wheel2: wheelX, wheel3: 0)
            event?.flags = []
            post(event)
            await snooze(0.012)
            if shouldAbort() { return }
        }
    }

    // MARK: Keyboard

    /// Types text exactly as written, whatever keyboard layout is in use.
    /// Returns how many characters were typed before `shouldAbort` ended it.
    @discardableResult
    func type(_ text: String, shouldAbort: () -> Bool = { false }) async -> Int {
        defer { isPressingKeys = false }
        var typed = 0
        for character in text {
            guard await keysMayGo(isFirst: typed == 0, shouldAbort) else { return typed }
            typed += 1
            if character.isNewline {
                await press(keyCode: NamedKey.returnKey.keyCode, flags: [])
            } else if character == "\t" {
                await press(keyCode: NamedKey.tab.keyCode, flags: [])
            } else {
                postCharacter(String(character))
                await snooze(0.005)
            }
        }
        return typed
    }

    /// About how long each character takes to type.
    static let secondsPerCharacter = 0.007

    private func postCharacter(_ string: String) {
        let units = Array(string.utf16)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown) else { continue }
            // No modifiers, even if the user happens to be holding one: this is text, not a shortcut.
            event.flags = []
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            post(event)
        }
    }

    /// How long keys are down, and up again before the next.
    enum KeyRhythm {
        /// As briefly as while typing, for keys that are never meant for a game: Return after typed text, or ⌘C for the
        /// text the user has selected.
        case brief
        /// Long enough for any game to notice a single press. Several in a row, such as down a list, are as quick as
        /// apps take them.
        case ordinary
        /// In a game that has been noticed as one, several in a row last as long as one does.
        case game
    }

    /// Returns how many times the key was pressed before `shouldAbort` ended it. `mayGo`: asked at the very last, with the modifier keys down
    /// already. Nothing is pressed if it says no.
    @discardableResult
    func press(_ combo: KeyCombo, repeatCount: Int, rhythm: KeyRhythm = .ordinary, shouldAbort: () -> Bool = { false }, mayGo: () -> Bool = { true }) async throws -> Int {
        defer { isPressingKeys = false }
        // First of all, as the layout in use says which keys make up the shortcut.
        guard await keysMayGo(isFirst: true, shouldAbort) else { return 0 }
        let resolved = try resolve(combo)
        let presses = min(max(repeatCount, 1), KeyPresses.mostTimes)
        let isQuick = rhythm == .ordinary && presses > 1
        let down = rhythm == .brief ? Self.shortPress : isQuick ? HandTiming.quickPress : HandTiming.press
        let pause = (isQuick ? HandTiming.betweenQuickPresses : HandTiming.betweenPresses) - Self.shortPress
        var pressed = 0
        while pressed < presses {
            guard await keysMayGo(shouldAbort) else { return pressed }
            var stopped = false
            // Inside the wait: Wingsuit's shortcuts work again while the user is talking.
            await pastOwnShortcuts([resolved.keyCode], resolved.flags) {
                await holding(resolved.flags) { flags in
                    guard mayGo() else { return stopped = true }
                    while pressed < presses {
                        await press(keyCode: resolved.keyCode, flags: flags, down: down)
                        pressed += 1
                        if pressed < presses {
                            await snooze(pause)
                            stopped = shouldAbort()
                            // A wait lets go of the modifier keys meanwhile: they are the user's keyboard too.
                            if stopped || keysMustWait() { return }
                        }
                    }
                }
            }
            if stopped { return pressed }
        }
        return pressed
    }

    /// How long Return and Tab are down while text is typed, and the pause after any press.
    private static let shortPress = 0.012

    /// Presses a shortcut known by its key's place on the keyboard, such as one of macOS's own.
    func press(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) async -> Bool {
        guard isAvailable else { return false }
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        await holding(flags) { flags in await press(keyCode: keyCode, flags: flags) }
        return true
    }

    /// `down`: how long the key stays down. Nil while text is typed: as briefly as will do.
    private func press(keyCode: UInt16, flags: CGEventFlags, down: Double? = nil) async {
        let allFlags = flags.union(Self.marks(ofKey: keyCode))
        postKey(keyCode, down: true, flags: allFlags)
        await snooze(down ?? Self.shortPress)
        postKey(keyCode, down: false, flags: allFlags)
        await snooze(Self.shortPress)
    }

    /// Presses keys that may be those of one of Wingsuit's own shortcuts. macOS gives those to Wingsuit whoever presses
    /// them: a game in which Claude holds Control and jumps with Space would never hear of it, and the chat would open.
    /// So such a shortcut is set aside for as long as the keys are down.
    private func pastOwnShortcuts(_ keys: [UInt16], _ flags: CGEventFlags, _ body: () async -> Void) async {
        guard let key = keys.first(where: { ownShortcuts.haveKeys($0, flags) }) else { return await body() }
        ownShortcuts.setAside((key, flags))
        await body()
        // The last of the keys has got through by then.
        await snooze(0.05)
        ownShortcuts.setAside(nil)
    }

    /// Holds keys down for a while, or presses one while others are held, the way games are played.
    /// Returns how many of the presses were made in full, and how long the last of them was held.
    /// However it ends, every key is let go.
    func hold(_ keys: KeyPresses, shouldAbort: @escaping () -> Bool = { false }) async throws -> (presses: Int, held: Held) {
        defer { isPressingKeys = false }
        // First of all, as the layout in use says which keys there are.
        guard await keysMayGo(isFirst: true, shouldAbort) else { return (0, Held(ending: .stopped)) }

        // Nothing goes down unless this keyboard has all of them.
        let main = try keys.combo.map { try resolve($0, byPlace: true) }
        let others = try keys.held.compactMap { key -> UInt16? in
            guard case .key(let target) = key else { return nil }
            return try resolve(KeyCombo(modifiers: [], key: target), byPlace: true).keyCode
        }.filter { $0 != main?.keyCode }
        let modifiers = Self.eventFlags(for: Set(keys.held.compactMap(\.modifier))).union(main?.flags ?? [])
        // Once the user says or types something, every key is let go: they are the user's keyboard too.
        let shouldAbort = { shouldAbort() || self.keysMustWait() }
        if shouldAbort() { return (0, Held(ending: .stopped)) }

        // Of keys held together, the one pressed last goes on repeating, as on any keyboard.
        let repeats = main?.keyCode ?? others.last
        var done = 0
        var held = Held()
        await pastOwnShortcuts(others + [main?.keyCode].compactMap { $0 }, modifiers) {
            await holding(modifiers) { flags in
                for key in others {
                    postKey(key, down: true, flags: Self.flags(flags, for: key))
                    await snooze(0.01)
                }
                if let main {
                    for press in 1...keys.times {
                        postKey(main.keyCode, down: true, flags: Self.flags(flags, for: main.keyCode))
                        if let seconds = keys.seconds {
                            held = await keepKeysDown(repeating: repeats, flags, for: seconds, shouldAbort: shouldAbort)
                        } else {
                            await snooze(HandTiming.press)
                        }
                        postKey(main.keyCode, down: false, flags: Self.flags(flags, for: main.keyCode))
                        guard held.ending == .whole else { break }
                        done += 1
                        guard press < keys.times else { break }
                        await snooze(HandTiming.betweenPresses)
                        if shouldAbort() || Task.isCancelled {
                            held.ending = .stopped
                            break
                        }
                    }
                } else if let seconds = keys.seconds {
                    held = await keepKeysDown(repeating: repeats, flags, for: seconds, shouldAbort: shouldAbort)
                    if held.ending == .whole { done = 1 }
                }
                for key in others.reversed() {
                    postKey(key, down: false, flags: Self.flags(flags, for: key))
                    await snooze(0.01)
                }
            }
        }
        return (done, held)
    }

    /// Keeps keys down that are down already. One of them repeats meanwhile, as often as the user has chosen
    /// in Keyboard settings: a text or a list needs that, and a game takes no notice.
    private func keepKeysDown(repeating key: UInt16?, _ flags: CGEventFlags, for seconds: Double, shouldAbort: () -> Bool) async -> Held {
        var next = NSEvent.keyRepeatDelay
        return await keepDown(for: seconds, watchingMouse: false, shouldAbort: shouldAbort) { sofar in
            guard let key, sofar >= next else { return }
            next = sofar + max(NSEvent.keyRepeatInterval, HandTiming.lookInterval)
            postKey(key, down: true, flags: Self.flags(flags, for: key), isRepeat: true)
        }
    }

    /// The marks of the modifiers held, and those the key has by itself.
    private static func flags(_ held: CGEventFlags, for key: UInt16) -> CGEventFlags {
        held.union(marks(ofKey: key))
    }

    private func postKey(_ keyCode: UInt16, down: Bool, flags: CGEventFlags, isRepeat: Bool = false) {
        keysDown.removeAll { $0 == keyCode }
        if down { keysDown.append(keyCode) }
        let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
        event?.flags = flags
        if isRepeat { event?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        post(event)
    }

    /// The modifier keys on the left of the keyboard, each with the marks it
    /// leaves on everything that happens while it is down: the general one, and
    /// one that says it is the left key of the two.
    private static let modifierKeys: [(mark: CGEventFlags, keyCode: UInt16, leftMark: UInt64)] = [
        (.maskControl, 59, 0x01), (.maskAlternate, 58, 0x20), (.maskShift, 56, 0x02), (.maskCommand, 55, 0x08),
    ]

    /// Holds modifier keys down while `body` runs, the way a hand would.
    ///
    /// For most apps the marks on the other events are enough, but some parts of
    /// macOS wait for the keys themselves: the app switcher, for one, stays open
    /// until Command comes up. The Fn key is only ever a mark, because pressing
    /// it can open the emoji picker.
    private func holding(_ flags: CGEventFlags, _ body: (CGEventFlags) async -> Void) async {
        let keys = Self.modifierKeys.filter { flags.contains($0.mark) }
        var held = flags.intersection(.maskSecondaryFn)
        for key in keys {
            held.formUnion([key.mark, CGEventFlags(rawValue: key.leftMark)])
            postKey(key.keyCode, down: true, flags: held)
            await snooze(0.01)
        }
        await body(held)
        for key in keys.reversed() {
            held.subtract([key.mark, CGEventFlags(rawValue: key.leftMark)])
            postKey(key.keyCode, down: false, flags: held)
            await snooze(0.01)
        }
    }

    /// Arrow, function and similar keys carry marks of their own. Without them
    /// macOS does not recognise its shortcuts, such as Control-Right for the next desktop.
    static func marks(ofKey keyCode: UInt16) -> CGEventFlags {
        // A private source, so that keys the user happens to be holding do not count.
        let blank = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: keyCode, keyDown: true)
        return blank?.flags.intersection([.maskSecondaryFn, .maskNumericPad]) ?? []
    }

    /// The physical key and modifier flags that produce a shortcut on the current layout.
    /// `byPlace`: on a layout without the character, such as a Russian one asked for W, the key at its place on a US
    /// keyboard will do. For keys that are held, as in games: those go by the place.
    func resolve(_ combo: KeyCombo, byPlace: Bool = false) throws -> (keyCode: UInt16, flags: CGEventFlags) {
        var flags = Self.eventFlags(for: combo.modifiers)
        switch combo.key {
        case .named(let key):
            return (key.keyCode, flags)
        case .character(let character):
            // With Command held, some layouts stop telling shifted characters
            // apart ("+" becomes "="), so the plain lookup is the second try.
            let commandHeld = combo.modifiers.contains(.command)
            if let found = KeyboardLayout.key(for: character, commandHeld: commandHeld)
                ?? (commandHeld ? KeyboardLayout.key(for: character, commandHeld: false) : nil) {
                // Where digits need Shift, as in France, ⌘3 is still pressed without it.
                // With it, it would be ⇧⌘3, which takes a picture of the screen.
                if found.needsShift, !(commandHeld && character.isNumber) { flags.insert(.maskShift) }
                return (found.keyCode, flags)
            }
            // Shortcuts work by the place of the key on layouts that lack the letter.
            // Without ⌘ or ⌃ that place would type something else altogether.
            if byPlace || commandHeld || combo.modifiers.contains(.control), let fallback = USKeyboard.keyCodes[character] {
                return (fallback, flags)
            }
            throw InputError(description: "This keyboard has no key for “\(character)”. To enter that character, use type_text."
                             + (USKeyboard.keyCodes[character] == nil ? "" : " To press the key at its place, as in a game, hold it: hold_seconds 0.1 will do."))
        }
    }

    static func eventFlags(for modifiers: Set<KeyModifier>) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    /// An input method would rewrite the keys: with one in use, a plain keyboard layout takes its place for now.
    private func usePlainLayout() async {
        guard !isMuted else { return }
        inputSources.prepareForTyping()
        if inputSources.didSwitch { await snooze(0.15) }
    }

    /// Puts back the user's input method if it was switched for typing.
    func restoreInputSource() {
        inputSources.restore()
    }

    /// Whether the user writes with an input method now, as for Japanese, rather than with a plain keyboard layout.
    var usesInputMethod: Bool { inputSources.isInputMethodInUse }

    /// Whether the user's input method is in use now, in the self-test's safe mode. See `InputSourceGuard`.
    var inputMethodForTesting: Bool? {
        get { inputSources.inputMethodForTesting }
        set { inputSources.inputMethodForTesting = newValue }
    }
}

/// Looks up which physical key types a character on the keyboard layout in use.
///
/// Shortcuts must be sent as physical keys, and the same character sits on
/// different keys on different layouts (A and Q swap on a French keyboard).
@MainActor
enum KeyboardLayout {
    /// The main block of keys. The numeric keypad is left out so that digits
    /// resolve to the number row.
    private static let candidateKeyCodes: [UInt16] = (0...50).map { UInt16($0) }.filter { ![36, 48, 49].contains($0) }

    /// Characters the layout in use lacks, for the self-test: this Mac may well have a key for every one of them.
    static var lackingForTesting: Set<Character> = []

    static func key(for character: Character, commandHeld: Bool) -> (keyCode: UInt16, needsShift: Bool)? {
        if lackingForTesting.contains(character) { return nil }
        let inputSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        let target = String(character)
        let keyboardType = UInt32(LMGetKbdType())

        return layoutData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (keyCode: UInt16, needsShift: Bool)? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for needsShift in [false, true] {
                var modifiers: UInt32 = 0
                if needsShift { modifiers |= UInt32(shiftKey >> 8) }
                if commandHeld { modifiers |= UInt32(cmdKey >> 8) }
                for keyCode in candidateKeyCodes
                where translate(keyCode: keyCode, modifiers: modifiers, layout: layout, keyboardType: keyboardType) == target {
                    return (keyCode, needsShift)
                }
            }
            return nil
        }
    }

    /// What a key types by itself on the layout in use, for showing it, e.g. "k".
    /// A dead key (such as ^ on a French keyboard) gives the accent it adds.
    nonisolated static func character(forKeyCode keyCode: UInt16) -> String? {
        let inputSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        return layoutData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, keyboardType,
                                        OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                        characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }

    /// What a key types, or nil for a dead key (one that only modifies the next key).
    private static func translate(keyCode: UInt16, modifiers: UInt32,
                                  layout: UnsafePointer<UCKeyboardLayout>, keyboardType: UInt32) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), modifiers, keyboardType,
                                    0, &deadKeyState, characters.count, &length, &characters)
        guard status == noErr, deadKeyState == 0, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}

/// Input methods (for example a transliteration keyboard) rewrite keystrokes as
/// they are typed. While Claude types, a plain keyboard layout is selected, and
/// the user's choice is put back afterwards.
@MainActor
final class InputSourceGuard {
    private var saved: TISInputSource?
    private(set) var didSwitch = false
    /// In the self-test's safe mode the Mac's own layout is left alone. A test can say here that the user writes with an
    /// input method (true): it turns false while a plain layout would be in use. Nil: nobody does.
    var inputMethodForTesting: Bool?

    /// What the user writes with now, if that is an input method rather than a plain keyboard layout.
    private static func inputMethod() -> TISInputSource? {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(current, kTISPropertyInputSourceType) else { return nil }
        let type = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue()
        return CFEqual(type, kTISTypeKeyboardLayout) ? nil : current
    }

    var isInputMethodInUse: Bool { SafeMode.isOn ? inputMethodForTesting == true : Self.inputMethod() != nil }

    func prepareForTyping() {
        didSwitch = false
        guard !SafeMode.isOn else {
            didSwitch = inputMethodForTesting == true
            if didSwitch { inputMethodForTesting = false }
            return
        }
        guard let current = Self.inputMethod() else { return }
        guard let plain = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        if saved == nil { saved = current }
        if TISSelectInputSource(plain) == noErr {
            didSwitch = true
            Log.write("Switched to a plain keyboard layout while typing")
        }
    }

    func restore() {
        if inputMethodForTesting != nil { inputMethodForTesting = true }
        guard let saved else { return }
        TISSelectInputSource(saved)
        self.saved = nil
        didSwitch = false
    }
}
