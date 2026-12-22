import AppKit
import Combine

// Claude's own cursor, and the user's pointer, which Claude borrows for each action and gives
// back. All in safe mode: a stand-in takes the place of the real pointer, which is never moved
// or hidden, and nothing is clicked.

/// What a tool call gave back, in short.
private struct CursorReply {
    var text: String
    var isError: Bool
    var hasPicture: Bool

    init(_ result: MCPToolResult) {
        text = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        isError = result.isError
        hasPicture = result.content.contains { if case .image = $0 { return true } else { return false } }
    }
}

private func near(_ a: CGPoint?, _ b: CGPoint, within reach: CGFloat = 0.6) -> Bool {
    guard let a else { return false }
    return hypot(a.x - b.x, a.y - b.y) <= reach
}

/// Apps and windows the test pretends are there.
@MainActor
private func pretend(appAt app: @escaping (CGPoint) -> AppIdentity? = { _ in nil }, windows: @escaping () -> [WindowFacts] = { [] }) -> AppLookup {
    AppLookup(appAtPoint: app, frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil }, isInstalled: { _ in false },
              name: { _ in nil }, icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in false }, chooseApp: { done in done(nil) },
              windowsInFront: windows)
}

private func window(_ number: UInt32, _ frame: CGRect) -> WindowFacts {
    WindowFacts(windowID: number, bundleID: nil, appName: "", processID: 4100, frame: frame, layer: 0)
}

/// The window the user works in, a small one around the pointer, and the one behind it that Claude works in.
private let usersWindow: UInt32 = 9
private let claudesWindow: UInt32 = 7

/// A router of its own, with a stand-in for the user's pointer, and everything it would send written down.
@MainActor
private final class CursorRig {
    let input = InputController()
    let capturer = ScreenCapturer()
    let overlay = OverlayController()
    let router: ToolRouter
    var events: [(event: CGEvent, at: Double)] = []
    /// Called with each event, after the stand-in has followed it.
    var onEvent: (CGEvent) -> Void = { _ in }
    /// Called with each look at the screen.
    var onLook: () -> Void = {}
    var isLocked = false
    var bar = CGRect.null
    var focus = KeyboardFocus(app: 100, clicks: 7)
    var answer: (String) async -> ApprovalAnswer = { _ in .allowed }

    var lending: PointerLending { input.lending }
    var cursor: ClaudeCursor { overlay.cursor }

    init(_ practice: CGImage) {
        router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
        capturer.pictureForTesting = practice
        capturer.nextPictureForTesting = { [unowned self] in
            self.onLook()
            return nil
        }
        input.recorder = { [unowned self] event in
            if let copy = event.copy() { self.events.append((copy, ProcessInfo.processInfo.systemUptime)) }
            self.onEvent(event)
        }
        router.isUnderBar = { [unowned self] in self.bar.contains($0) }
        router.keyboardFocus = { [unowned self] in self.focus }
        router.requestApproval = { [unowned self] in await self.answer($0) }
        router.absence = { [unowned self] in self.isLocked ? .locked : nil }
    }

    /// A new request, with a screenshot to aim with, and the pointer where the user has it.
    func fresh(mode: AssistMode = .act, ask: AskLevel = .standard) async {
        router.endTurn()
        onEvent = { _ in }
        onLook = {}
        isLocked = false
        bar = .null
        focus = KeyboardFocus(app: 100, clicks: 7)
        answer = { _ in .allowed }
        input.userHoldsButtonForTesting = false
        for _ in 0..<300 where lending.isOut { await snooze(0.01) }
        input.pointerForTesting = home
        router.beginTurn(mode: mode, ask: ask)
        _ = await call("screenshot")
    }

    func call(_ name: String, _ arguments: JSONValue = [:], useID: String? = nil) async -> CursorReply {
        events = []
        return CursorReply(await router.call(name: name, arguments: arguments, useID: useID))
    }

    func list(_ actions: JSONValue, useID: String? = nil) async -> CursorReply {
        await call("do_actions", ["actions": actions], useID: useID)
    }

    /// Where the user has the pointer, on no whole point, as is usual.
    let home = CGPoint(x: 611.3, y: 507.8)
    var pointer: CGPoint? { input.pointerForTesting }

    /// The user moves the mouse.
    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let pointer else { return }
        input.pointerForTesting = CGPoint(x: pointer.x + dx, y: pointer.y + dy)
    }

    /// The windows on the screen, front to back.
    var windows: [WindowFacts] {
        [window(usersWindow, CGRect(x: home.x - 60, y: home.y - 20, width: 120, height: 60)),
         window(claudesWindow, CGRect(x: 0, y: 0, width: 4000, height: 3000))]
    }

    /// The user presses a mouse button and keeps it down: macOS says that one is, and passes the press on.
    func userPresses(on target: MousePresses.Target = .elsewhere(window: usersWindow)) {
        input.userHoldsButtonForTesting = true
        input.mouse.pressed(target)
    }

    func userLetsGo() {
        input.userHoldsButtonForTesting = false
    }

    /// Where a spot of the latest screenshot is on the screen.
    func place(_ x: Double, _ y: Double) -> CGPoint {
        guard let mapping = router.lastMapping else { return .zero }
        let point = mapping.screenPoint(imageX: x, imageY: y)
        return CGPoint(x: point.x, y: point.y)
    }

    func kinds() -> [CGEventType] { events.map(\.event.type) }
    func count(_ type: CGEventType) -> Int { events.filter { $0.event.type == type }.count }
    /// Whether every button that went down came up again.
    var letGoOfEverything: Bool {
        count(.leftMouseDown) == count(.leftMouseUp) && count(.rightMouseDown) == count(.rightMouseUp)
            && kinds().last.map { ![.leftMouseDown, .leftMouseDragged, .rightMouseDown].contains($0) } ?? true
    }
    /// Whether the pointer shows, as often as it was hidden.
    var showsPointer: Bool {
        let record = lending.cloak.record
        return !lending.cloak.isHidden && record.hidden == record.shown
    }
}

extension SelfTest {
    func testCursor() async {
        guard SafeMode.isOn, let practice = practicePicture() else {
            skip("Claude's cursor and the user's pointer", "looked at in safe mode only")
            return
        }
        let lookupBefore = AppLookup.override
        let rig = CursorRig(practice)
        // Looked at as it is by default, whatever this Mac is set to.
        rig.overlay.model.reducesMotion = false
        defer {
            rig.router.endTurn()
            rig.cursor.leaveAtOnce()
            AppLookup.override = lookupBefore
        }
        await testPointerComesBack(rig)
        await testPointerMovedByTheUser(rig)
        await testLateEvents(rig)
        await testUserIsPressing(rig)
        await testUserUsedTheSameWindow(rig)
        await testStoppedAtEachPoint(rig)
        await testPointerThatRests(rig)
        await testUserTakesARestingPointer(rig)
        await testHoverUnderTheChat(rig)
        await testKeysAfterClaudesClick(rig)
        await testQuittingWithThePointer(rig)
        testClockShowsThePointer()
        testCursorPicture()
        await testCursorGoesWhereClaudeActs(rig)
        await testCursorGoesAway(rig)
        await testCursorKeepsStill(rig)
        let record = rig.lending.cloak.record
        info("how often the pointer was hidden", "\(record.hidden) times, and shown again as often; by the clock \(record.byTheClock) times (never, unless the Mac was very busy)")
        await testCursorInTheApp()
    }

    /// Waits until the pointer is the user's again.
    private func isBack(_ rig: CursorRig) async -> Bool {
        await waitUntil(1) { !rig.lending.isOut }
    }

    // MARK: The pointer goes back

    private func testPointerComesBack(_ rig: CursorRig) async {
        let actions: [(name: String, tool: String, arguments: JSONValue)] = [
            ("a click", "click", ["x": 300, "y": 200]),
            ("a double-click", "click", ["x": 300, "y": 200, "clicks": 2]),
            ("a right-click", "click", ["x": 300, "y": 200, "button": "right"]),
            ("a click with ⌘ held", "click", ["x": 300, "y": 200, "modifiers": ["cmd"]]),
            ("a drag", "drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400]),
            ("scrolling", "scroll", ["x": 300, "y": 200, "direction": "down", "amount": 3]),
            ("moving the pointer somewhere", "move_mouse", ["x": 300, "y": 200]),
        ]
        for action in actions {
            await rig.fresh()
            let warps = rig.input.warpsForTesting.count
            let hidden = rig.lending.cloak.record.hidden
            var wasHiddenThroughout = true
            rig.onEvent = { event in
                if event.type != .flagsChanged, !rig.lending.cloak.isHidden { wasHiddenThroughout = false }
            }
            let reply = await rig.call(action.tool, action.arguments)
            let back = await isBack(rig)
            check("after \(action.name), the user's pointer is back where they had it",
                  !reply.isError && back && rig.pointer == rig.home && rig.input.warpsForTesting.dropFirst(warps) == [rig.home],
                  otherwise: "at \(rig.pointer.map { "\($0)" } ?? "?"), from \(rig.home), put back \(rig.input.warpsForTesting.count - warps) times; \(reply.text)")
            check("it was hidden for all of it, once, and shows again",
                  wasHiddenThroughout && rig.lending.cloak.record.hidden == hidden + 1 && rig.showsPointer,
                  otherwise: "\(rig.lending.cloak.record)")
        }

        // Neither borrowing it nor giving it back adds an event, or makes the click wait.
        await rig.fresh()
        let started = ProcessInfo.processInfo.systemUptime
        _ = await rig.call("click", ["x": 300, "y": 200])
        let pressed = rig.events.first { $0.event.type == .leftMouseDown }.map { $0.at - started } ?? 99
        check("no app hears that it goes back: a click is a move, a press and letting go, and nothing after that",
              rig.kinds() == [.mouseMoved, .leftMouseDown, .leftMouseUp], otherwise: "\(rig.kinds().map(\.rawValue))")
        check("and the button goes down straight away, as before", pressed < 0.08, String(format: "after %.3f s", pressed))
        _ = await isBack(rig)

        // It stays a moment for the app that was clicked, longer for one that is to open a menu, and
        // longer after scrolling: a turn of the wheel goes to whatever is under the pointer as it gets through.
        let rests: [(name: String, tool: String, arguments: JSONValue, last: CGEventType, rest: Double)] = [
            ("a click", "click", ["x": 300, "y": 200], .leftMouseUp, PointerLoan.restAfterAction),
            ("a right-click", "click", ["x": 300, "y": 200, "button": "right"], .rightMouseUp, PointerLoan.restAfterMenuClick),
            ("scrolling", "scroll", ["x": 300, "y": 200, "direction": "down", "amount": 3], .scrollWheel, PointerLoan.restAfterScroll),
        ]
        for action in rests {
            await rig.fresh()
            var lastAt = 0.0
            var backAt: Double?
            rig.onEvent = { event in
                guard event.type == action.last else { return }
                let isFirst = lastAt == 0
                lastAt = ProcessInfo.processInfo.systemUptime
                guard isFirst else { return }
                Task { @MainActor in
                    while rig.pointer != rig.home, rig.lending.isOut { await snooze(0.002) }
                    backAt = ProcessInfo.processInfo.systemUptime
                }
            }
            _ = await rig.call(action.tool, action.arguments)
            _ = await waitUntil(1) { backAt != nil }
            let away = (backAt ?? 99) - lastAt
            check("after \(action.name) it rests there for about \(Int(action.rest * 1000)) ms", away >= action.rest - 0.005 && away < action.rest + 0.25,
                  String(format: "%.0f ms", away * 1000))
        }

        // The next action doesn't wait for that: it takes the pointer on from where it is.
        await rig.fresh()
        let warpsBefore = rig.input.warpsForTesting.count, hiddenBefore = rig.lending.cloak.record.hidden
        let borrowed = rig.input.borrowPointer()
        rig.input.move(to: rig.place(300, 200))
        rig.lending.giveBack(after: 0.3)
        await snooze(0.05)
        let again = rig.lending.isFree && rig.input.borrowPointer()
        rig.input.move(to: rig.place(700, 500))
        rig.lending.giveBack()
        _ = await isBack(rig)
        check("an action that follows soon takes it on from there, and it goes home once, after that",
              borrowed && again && rig.pointer == rig.home && rig.input.warpsForTesting.dropFirst(warpsBefore) == [rig.home]
                  && rig.lending.cloak.record.hidden == hiddenBefore + 1 && rig.showsPointer,
              otherwise: "\(borrowed), \(again), \(rig.pointer.map { "\($0)" } ?? "?"), put back \(rig.input.warpsForTesting.count - warpsBefore) times")

        // One after another: home stays home.
        await rig.fresh()
        let reply = await rig.list(.array((0..<6).map { ["action": "click", "x": .int(200 + $0 * 60), "y": 200] }))
        _ = await isBack(rig)
        check("after many clicks in a row, it is still right where it was", !reply.isError && rig.count(.leftMouseDown) == 6
                && rig.pointer == rig.home && rig.showsPointer, otherwise: "\(rig.pointer.map { "\($0)" } ?? "?"); \(reply.text)")
    }

    // MARK: The user moves the mouse meanwhile

    private func testPointerMovedByTheUser(_ rig: CursorRig) async {
        await rig.fresh()
        rig.onEvent = { event in
            if event.type == .leftMouseDown { rig.nudge(25, -15) }
            if event.type == .leftMouseUp { rig.nudge(10, 5) }
        }
        _ = await rig.call("click", ["x": 300, "y": 200])
        _ = await isBack(rig)
        check("what the user moved the mouse during a click counts: the pointer goes back home and that much further",
              near(rig.pointer, CGPoint(x: rig.home.x + 35, y: rig.home.y - 10), within: 0.01), otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
        check("and Claude clicks where it meant to all the same",
              rig.events.allSatisfy { near($0.event.location, rig.place(300, 200)) }, otherwise: "\(rig.events.map(\.event.location))")

        await rig.fresh()
        rig.onEvent = { event in if event.type == .leftMouseDragged { rig.nudge(3, 3) } }
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        _ = await isBack(rig)
        let along = CGFloat(InputController.dragMoves) * 3
        check("so does what they moved it during a drag", near(rig.pointer, CGPoint(x: rig.home.x + along, y: rig.home.y + along), within: 0.01),
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")

        // Pushed past the edge of the screen.
        await rig.fresh()
        let screen = Displays.bounds(CGMainDisplayID())
        rig.input.pointerForTesting = CGPoint(x: screen.maxX - 20, y: screen.maxY - 8)
        rig.onEvent = { event in if event.type == .leftMouseUp { rig.nudge(60, 60) } }
        _ = await rig.call("click", ["x": 300, "y": 200])
        _ = await isBack(rig)
        let kept = rig.pointer
        check("it never leaves the displays", NSScreen.screens.count > 1 || near(kept, CGPoint(x: screen.maxX - 1, y: screen.maxY - 1), within: 0.01),
              otherwise: "\(kept.map { "\($0)" } ?? "?") on \(screen)")

        // An event that comes late carries it off again; the user's hand does not look like that.
        await rig.fresh()
        rig.onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            Task { @MainActor in
                _ = await self.waitUntil(1) { rig.pointer == rig.home }
                rig.input.pointerForTesting = rig.place(300, 200)
            }
        }
        _ = await rig.call("click", ["x": 300, "y": 200])
        _ = await isBack(rig)
        check("carried off once more by an event that came late, it is put back again", rig.pointer == rig.home,
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
        await rig.fresh()
        rig.onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            Task { @MainActor in
                _ = await self.waitUntil(1) { rig.pointer == rig.home }
                rig.nudge(-90, 60)
            }
        }
        _ = await rig.call("click", ["x": 300, "y": 200])
        _ = await isBack(rig)
        await snooze(0.1)
        check("but not when it is the user who moved it", near(rig.pointer, CGPoint(x: rig.home.x - 90, y: rig.home.y + 60), within: 0.01),
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
    }

    // MARK: Events of Claude's that are held up

    private func testLateEvents(_ rig: CursorRig) async {
        /// Claude clicks, and the pointer goes back. Gives the call, which goes on until the screen has settled.
        func clickAndBack() async -> Task<CursorReply, Never> {
            await rig.fresh()
            let clicking = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
            _ = await waitUntil(1) { rig.count(.leftMouseUp) == 1 && !rig.lending.isOut }
            return clicking
        }
        var wrong: [String] = []
        for (late, dx, dy) in [(0.12, 0.0, 0.0), (0.25, 0, 0), (0.2, 40, -30)] {
            let clicking = await clickAndBack()
            await snooze(late - 0.05)
            rig.nudge(dx, dy)
            await snooze(0.05)
            let theirs = CGPoint(x: rig.home.x + dx, y: rig.home.y + dy)
            rig.input.pointerForTesting = rig.place(300, 200)    // the click gets through only now
            let isBack = await waitUntil(0.1) { near(rig.pointer, theirs, within: 0.01) }
            if !isBack || !rig.showsPointer { wrong.append("\(late) s, moved by \(dx), \(dy): \(rig.pointer.map { "\($0)" } ?? "?")") }
            _ = await clicking.value
        }
        check("an event of Claude's that was held up carries the pointer off once it is back: it is put right, where the user has it by then",
              wrong.isEmpty, otherwise: wrong.joined(separator: " | "))

        // A hand that goes to the very same spot is left alone: it slows down before it is there.
        var clicking = await clickAndBack()
        let spot = rig.place(300, 200)
        for far in [160.0, 90, 50, 28, 15, 13, 11, 9, 7, 5, 4, 3, 2, 1, 0] {
            rig.input.pointerForTesting = CGPoint(x: spot.x + far, y: spot.y + far / 2)
            await snooze(0.012)
        }
        await snooze(0.1)
        check("but not when the user goes to the spot Claude clicked themselves", near(rig.pointer, spot, within: 0.01),
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
        _ = await clicking.value

        // The next action comes just as that happens: it doesn't take Claude's own spot for the user's.
        clicking = await clickAndBack()
        await snooze(0.1)
        rig.input.pointerForTesting = rig.place(300, 200)
        let borrowed = rig.input.borrowPointer()
        rig.input.move(to: rig.place(700, 500))
        rig.lending.giveBack()
        _ = await isBack(rig)
        check("and the next action knows where the user had it", borrowed && rig.pointer == rig.home && rig.showsPointer,
              otherwise: "\(borrowed), \(rig.pointer.map { "\($0)" } ?? "?")")
        _ = await clicking.value
    }

    // MARK: The user is pressing a button

    private func testUserIsPressing(_ rig: CursorRig) async {
        let usualWait = rig.lending.longestWait
        AppLookup.override = pretend(windows: { rig.windows })
        defer {
            rig.lending.longestWait = usualWait
            AppLookup.override = nil
        }
        // A short press: Claude's click waits for it.
        await rig.fresh()
        rig.userPresses()
        let clicking = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
        await snooze(0.35)
        let untouched = rig.events.isEmpty && rig.pointer == rig.home && !rig.lending.cloak.isHidden && !rig.cursor.isOnScreen
        rig.userLetsGo()
        var reply = await clicking.value
        check("while the user holds a mouse button down, nothing is clicked, and the pointer is left alone", untouched)
        check("once they let go, it is", !reply.isError && rig.count(.leftMouseDown) == 1 && reply.text.hasPrefix("Clicked."), otherwise: reply.text)

        // However soon after a click of Claude's own they press it. macOS 27 says when the last press was,
        // and how many there were, only every half second: that must never be what this goes by.
        var taken: [String] = []
        for step in 0..<10 {
            await rig.fresh()
            _ = rig.input.borrowPointer()
            await rig.input.click(at: rig.place(300, 200), button: .left, count: 1, flags: [])
            rig.lending.giveBack()
            _ = await isBack(rig)
            await snooze(Double(step) * 0.055)
            rig.userPresses()
            await snooze(0.02)
            if rig.lending.isFree || rig.input.borrowPointer() {
                taken.append("\(Int(Double(step) * 55)) ms")
                rig.lending.giveBack()
            }
            rig.userLetsGo()
        }
        check("Claude never takes the pointer in the middle of a drag, whenever that began after a click of Claude's", taken.isEmpty,
              otherwise: taken.joined(separator: ", "))

        // Nor between the two clicks of a double-click of theirs.
        await rig.fresh()
        rig.userPresses()
        await snooze(0.05)
        rig.userLetsGo()
        let between = !rig.lending.isFree
        let afterwards = await waitUntil(MousePresses.doubleClick) { rig.lending.isFree }
        check("nor does Claude come between the two clicks of a double-click of the user's", between && afterwards)
        rig.userPresses(on: .chat)
        await snooze(0.05)
        rig.userLetsGo()
        check("but a click on Allow holds nothing up", rig.lending.isFree)

        // A long one: Claude is told, with a picture, and nothing is done.
        rig.lending.longestWait = 0.4
        for (name, asList) in [("an action", false), ("a list", true)] {
            await rig.fresh()
            rig.userPresses()
            reply = asList ? await rig.list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "x"]], useID: name)
                : await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400], useID: name)
            let lead = asList ? "Did 0 of 2. Then: " : ""
            check("should they not let go, \(name) isn't done, and Claude hears why and sees the screen",
                  rig.events.isEmpty && !reply.isError && reply.hasPicture && reply.text.hasPrefix(lead + ToolRouter.userHasMouseMessage + " The screen now")
                      && rig.router.didEndEarly(name), otherwise: "\(rig.kinds().map(\.rawValue)); \(reply.text)")
        }
        rig.lending.longestWait = usualWait

        // Stop ends the waiting at once.
        await rig.fresh()
        rig.userPresses()
        let waiting = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
        await snooze(0.2)
        let stoppedAt = Date()
        rig.router.cancelTurn()
        reply = await waiting.value
        check("Stop doesn't wait for them", reply.isError && reply.text.contains("was stopped") && rig.events.isEmpty
                && Date().timeIntervalSince(stoppedAt) < 0.5 && rig.pointer == rig.home && rig.showsPointer, otherwise: reply.text)

        // They press a button in the moment that Claude has the pointer: just as Claude's own comes up,
        // which is known only because macOS passes the press on, or a moment later.
        for (when, drags) in [(0.0, false), (0.0, true), (0.03, false)] {
            await rig.fresh()
            var whileHeld: (shows: Bool, place: CGPoint?)?
            let warps = rig.input.warpsForTesting.count
            rig.onEvent = { event in
                guard event.type == .leftMouseUp else { return }
                if when == 0 { rig.userPresses(on: .elsewhere(window: claudesWindow)) }
                Task { @MainActor in
                    await snooze(when)
                    rig.input.userHoldsButtonForTesting = true
                    await snooze(0.5)
                    whileHeld = (!rig.lending.cloak.isHidden && rig.input.warpsForTesting.count == warps, rig.pointer)
                    if drags { rig.nudge(120, 40) }
                    await snooze(0.05)
                    rig.userLetsGo()
                }
            }
            _ = await rig.call("click", ["x": 300, "y": 200])
            _ = await waitUntil(2) { whileHeld != nil && !rig.input.userHoldsButtonForTesting && !rig.lending.isOut }
            let spot = rig.place(300, 200)
            let wanted = drags ? CGPoint(x: spot.x + 120, y: spot.y + 40) : rig.home
            check(drags ? "dragged with it, the pointer stays where they dragged it"
                        : "a button pressed \(when == 0 ? "just as Claude lets go" : "while Claude has the pointer"): it shows again, isn't pulled away, and goes back once they let go",
                  whileHeld?.shows == true && near(whileHeld?.place, spot) && near(rig.pointer, wanted) && rig.showsPointer,
                  otherwise: "while held \(String(describing: whileHeld)), now at \(rig.pointer.map { "\($0)" } ?? "?")")
        }
    }

    /// The user clicks or drags something just as Claude is about to act. In another window, that changes
    /// nothing. Where Claude aims, it may have changed what is there.
    private func testUserUsedTheSameWindow(_ rig: CursorRig) async {
        defer { AppLookup.override = nil }
        let claudes = MousePresses.Target.elsewhere(window: claudesWindow), users = MousePresses.Target.elsewhere(window: usersWindow)
        /// Holds a button down that was pressed there while Claude is to click. `then` is what they do before they let go.
        func clickWhile(_ target: MousePresses.Target?, _ id: String, then: () -> Void = {}) async -> CursorReply {
            await rig.fresh()
            if let target { rig.userPresses(on: target) } else { rig.input.userHoldsButtonForTesting = true }
            let clicking = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200], useID: id) }
            await snooze(0.2)
            then()
            rig.userLetsGo()
            return await clicking.value
        }
        func isDone(_ reply: CursorReply) -> Bool { reply.text.hasPrefix("Clicked.") && rig.count(.leftMouseDown) == 1 }
        func looksAgain(_ reply: CursorReply, _ id: String) -> Bool {
            rig.events.isEmpty && !reply.isError && reply.hasPicture && reply.text.hasPrefix(ToolRouter.movedByUserMessage) && rig.router.didEndEarly(id)
        }

        AppLookup.override = pretend(windows: { rig.windows })
        var reply = await clickWhile(users, "another window")
        check("a click of the user's in another window changes nothing for Claude", isDone(reply), otherwise: reply.text)
        reply = await clickWhile(claudes, "same window")
        check("one in the window Claude aims at does: they may have chosen something else there, so Claude looks again first",
              looksAgain(reply, "same window"), otherwise: reply.text)
        reply = await clickWhile(users, "dropped there") { rig.input.pointerForTesting = rig.place(400, 260) }
        check("so does something they drag there from another window", looksAgain(reply, "dropped there"), otherwise: reply.text)
        reply = await clickWhile(.chat, "on the chat")
        check("one on the chat doesn't, nor one on Settings", isDone(reply), otherwise: reply.text)
        reply = await clickWhile(nil, "unknown")
        check("a press that nobody saw could have been anywhere", looksAgain(reply, "unknown"), otherwise: reply.text)

        // A click that was over before Claude's turn, but only just.
        await rig.fresh()
        rig.userPresses(on: claudes)
        await snooze(0.05)
        rig.userLetsGo()
        reply = await rig.call("click", ["x": 300, "y": 200], useID: "just before")
        check("a click there the moment before counts as well", looksAgain(reply, "just before"), otherwise: reply.text)

        // What they dragged was right where Claude meant to click.
        var frame = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        AppLookup.override = pretend(windows: { [rig.windows[0], window(claudesWindow, frame)] })
        reply = await clickWhile(users, "moved") { frame.origin.x += 40 }
        check("a window the user has just dragged isn't clicked where it was", looksAgain(reply, "moved"), otherwise: reply.text)
    }

    // MARK: Stopped at each point

    private func testStoppedAtEachPoint(_ rig: CursorRig) async {
        let actions: [(name: String, tool: String, arguments: JSONValue, points: [Int])] = [
            ("a click", "click", ["x": 300, "y": 200], [1, 2, 3]),
            ("a double-click", "click", ["x": 300, "y": 200, "clicks": 2], [2, 3, 4, 5]),
            ("a drag", "drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400], [1, 2, 3, 8, 14]),
            ("scrolling", "scroll", ["x": 300, "y": 200, "direction": "down", "amount": 6], [1, 2, 5]),
            ("moving the pointer", "move_mouse", ["x": 300, "y": 200], [1]),
        ]
        for locks in [false, true] {
            var wrong: [String] = []
            for action in actions {
                for point in action.points {
                    await rig.fresh()
                    rig.onEvent = { _ in
                        guard rig.events.count == point else { return }
                        if locks { rig.isLocked = true } else { rig.router.cancelTurn() }
                    }
                    let reply = await rig.call(action.tool, action.arguments)
                    let back = await isBack(rig)
                    let gone = await waitUntil(1) { !rig.cursor.isOnScreen }
                    if !(reply.isError && back && rig.pointer == rig.home && rig.showsPointer && rig.letGoOfEverything && gone) {
                        wrong.append("\(action.name) at event \(point): pointer \(rig.pointer.map { "\($0)" } ?? "?"), events \(rig.kinds().map(\.rawValue)), "
                                     + "cursor \(gone ? "gone" : "still there"); \(reply.text)")
                    }
                }
            }
            check(locks ? "the Mac locking at any point of any action does the same"
                        : "Stop at any point of any action: the pointer is back, and shows, no button is left down, and Claude's cursor is gone",
                  wrong.isEmpty, otherwise: wrong.joined(separator: " | "))
        }
    }

    // MARK: A pointer that rests somewhere

    private func testPointerThatRests(_ rig: CursorRig) async {
        let usualHold = rig.lending.longestHold
        defer { rig.lending.longestHold = usualHold }
        await rig.fresh()
        let spot = rig.place(500, 300)
        var atLooks: [CGPoint?] = []
        rig.onLook = { atLooks.append(rig.pointer) }
        var reply = await rig.call("move_mouse", ["x": 500, "y": 300])
        rig.onLook = {}
        _ = await isBack(rig)
        check("moved somewhere, the pointer stays there until its picture is taken, for a menu or a tip to show",
              !reply.isError && !atLooks.isEmpty && atLooks.allSatisfy { near($0, spot) } && rig.pointer == rig.home
                  && !reply.text.contains(ToolRouter.hoverDisturbedNote),
              otherwise: "at the looks: \(atLooks.map { $0.map { "\($0)" } ?? "?" }); \(reply.text)")

        // In a list it stays through what comes next, until something else needs the pointer.
        await rig.fresh()
        let warps = rig.input.warpsForTesting.count
        var atWait: (pointer: CGPoint?, hidden: Bool, cursor: Bool)?
        let running = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 1.2], ["action": "click", "x": 540, "y": 360]])
        }
        _ = await waitUntil(2) { rig.kinds() == [.mouseMoved] }
        await snooze(1.3)    // well into the wait, however long the menu took to settle
        atWait = (rig.pointer, rig.lending.cloak.isHidden, rig.cursor.isShowing)
        reply = await running.value
        _ = await isBack(rig)
        check("in a list, it stays there while the list waits, and Claude's cursor shows where",
              near(atWait?.pointer, spot) && atWait?.hidden == true && atWait?.cursor == true, otherwise: "\(String(describing: atWait))")
        check("then goes straight on to what appeared, and home only after that",
              reply.text.hasPrefix("Did all 3 actions") && rig.kinds() == [.mouseMoved, .mouseMoved, .leftMouseDown, .leftMouseUp]
                  && rig.pointer == rig.home && rig.input.warpsForTesting.count == warps + 1 && rig.showsPointer,
              otherwise: "\(rig.kinds().map(\.rawValue)), put back \(rig.input.warpsForTesting.count - warps) times; \(reply.text)")

        // From one menu into the next.
        await rig.fresh()
        reply = await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "move_mouse", "x": 560, "y": 330], ["action": "click", "x": 620, "y": 340]])
        _ = await isBack(rig)
        check("so does a list that points at one thing after another", reply.text.hasPrefix("Did all 3 actions") && rig.count(.leftMouseDown) == 1
                && rig.pointer == rig.home && rig.showsPointer, otherwise: reply.text)

        await rig.fresh()
        reply = await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "press_key", "keys": "down"]])
        _ = await isBack(rig)
        check("the end of the list gives it back", reply.text.hasPrefix("Did all 2 actions") && rig.pointer == rig.home && rig.showsPointer,
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?"); \(reply.text)")

        // What is typed doesn't need it there, and may take a while.
        await rig.fresh()
        let typing = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "type_text", "text": .string(String(repeating: "word ", count: 40))]])
        }
        _ = await waitUntil(3) { rig.count(.keyDown) > 0 }
        let givenBack = await waitUntil(0.1) { !rig.lending.isOut }
        let stillTyping = rig.count(.keyDown) < 200 && rig.pointer == rig.home
        reply = await typing.value
        check("nor is it kept through typing", givenBack && stillTyping && reply.text.hasPrefix("Did all 2 actions"), otherwise: "\(rig.count(.keyDown)) keys; \(reply.text)")

        // Never for longer than it should. The list goes on, as nobody has touched the mouse.
        rig.lending.longestHold = 0.6
        for touched in [false, true] {
            await rig.fresh()
            let long = Task { @MainActor in
                await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 2], ["action": "click", "x": 540, "y": 360]])
            }
            _ = await waitUntil(2) { rig.lending.isHeld }
            let gaveUp = await waitUntil(0.5) { !rig.lending.isOut }
            let stillRunning = rig.pointer == rig.home && rig.showsPointer && rig.cursor.isShowing
            if touched { rig.nudge(30, 0) }
            reply = await long.value
            _ = await isBack(rig)
            if touched {
                check("unless the user moves the mouse then: what showed may close once they do", gaveUp && stillRunning && rig.count(.leftMouseDown) == 0
                        && reply.text.contains(ToolRouter.hoverDisturbedMessage), otherwise: reply.text)
            } else {
                check("after a while it goes back by itself, and the list goes on", gaveUp && stillRunning && reply.text.hasPrefix("Did all 3 actions")
                        && rig.count(.leftMouseDown) == 1 && rig.pointer == rig.home, otherwise: "gave up \(gaveUp), \(stillRunning); \(reply.text)")
            }
        }
        rig.lending.longestHold = usualHold

        // Stop while it rests.
        await rig.fresh()
        let stopping = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 5]])
        }
        _ = await waitUntil(2) { rig.lending.isHeld }
        rig.router.cancelTurn()
        let backAfterStop = await waitUntil(0.3) { !rig.lending.isOut }
        reply = await stopping.value
        check("Stop gives it back at once", backAfterStop && reply.isError && rig.pointer == rig.home && rig.showsPointer, otherwise: reply.text)

        // An off-limits app comes under the spot at the last moment: the pointer never goes there.
        var looks = 0
        let vault = AppIdentity(bundleID: "test.wingsuit.cursorvault", name: "Zyx Vault")
        AppLookup.override = pretend(appAt: { _ in
            looks += 1
            return looks > 1 ? vault : nil
        })
        await rig.fresh()
        rig.router.offLimitsApps = { [vault.bundleID] }
        looks = 0
        reply = await rig.call("move_mouse", ["x": 500, "y": 300])
        rig.router.offLimitsApps = { [] }
        AppLookup.override = nil
        check("refused at the last moment, the pointer is never moved", reply.isError && reply.text == OffLimits.refusal(vault.name)
                && rig.events.isEmpty && rig.pointer == rig.home && rig.showsPointer && !rig.lending.isOut, otherwise: "\(looks) looks; \(reply.text)")
        check("and Claude's cursor doesn't stay there for longer than anywhere else", rig.cursor.timeLeft <= CursorGlide.staysFor,
              otherwise: String(format: "%.1f s more", rig.cursor.timeLeft))
    }

    /// The user uses the mouse while the pointer rests somewhere for Claude. It is theirs at once, and what
    /// showed there may close: nothing of a list that needed it is clicked blindly.
    private func testUserTakesARestingPointer(_ rig: CursorRig) async {
        let hands: [(name: String, does: () -> Void, moves: CGFloat)] = [
            ("moves the mouse", { rig.nudge(30, 0) }, 30),
            ("scrolls", { rig.input.mouse.scrolled() }, 0),
            ("clicks without moving it", {
                rig.userPresses(on: .elsewhere(window: claudesWindow))
                Task { @MainActor in
                    await snooze(0.08)
                    rig.userLetsGo()
                }
            }, 0),
        ]
        for hand in hands {
            await rig.fresh()
            let theirs = CGPoint(x: rig.home.x + hand.moves, y: rig.home.y)
            let resting = Task { @MainActor in
                await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 1.2], ["action": "click", "x": 540, "y": 360],
                                ["action": "type_text", "text": "x"]], useID: hand.name)
            }
            _ = await waitUntil(2) { rig.lending.isHeld }
            await snooze(0.3)
            let used = Date()
            hand.does()
            let back = await waitUntil(1) { near(rig.pointer, theirs, within: 0.01) && !rig.lending.cloak.isHidden }
            let took = Date().timeIntervalSince(used)
            check("the moment the user \(hand.name), the pointer is back with them", back && took < 0.4, String(format: "%.0f ms", took * 1000))
            let reply = await resting.value
            _ = await isBack(rig)
            check("and Claude doesn't click what may have closed: it sees the screen again first",
                  rig.count(.leftMouseDown) == 0 && rig.count(.keyDown) == 0 && !reply.isError && reply.hasPicture
                      && reply.text.hasPrefix("Did 2 of 4: 1. Moved the pointer. 2. Waited. Then: \(ToolRouter.hoverDisturbedMessage) The screen now")
                      && rig.router.didEndEarly(hand.name) && near(rig.pointer, theirs, within: 0.01) && rig.showsPointer,
                  otherwise: "\(rig.kinds().map(\.rawValue)); \(reply.text)")
        }

        // By itself, there is nothing to click after it, but Claude hears why nothing may show.
        for asList in [false, true] {
            await rig.fresh()
            let moving = Task { @MainActor in
                asList ? await rig.list([["action": "wait", "seconds": 0.2], ["action": "move_mouse", "x": 500, "y": 300]])
                    : await rig.call("move_mouse", ["x": 500, "y": 300])
            }
            _ = await waitUntil(2) { rig.lending.isHeld }
            await snooze(0.1)
            rig.nudge(0, 25)
            let reply = await moving.value
            check(asList ? "so it does at the end of a list" : "moved there by itself, Claude hears that the user took the mouse",
                  !reply.isError && reply.hasPicture && reply.text.contains("Moved the pointer. \(ToolRouter.hoverDisturbedNote) The screen now"), otherwise: reply.text)
            _ = await isBack(rig)
        }

        // Claude's own scrolling, and the rest of a flick the user made before, are no hand on the mouse.
        let scrolls = rig.input.mouse.scrolls
        func turn(_ change: (CGEvent) -> Void) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -3, wheel2: 0, wheel3: 0) else { return }
            change(event)
            NSEvent(cgEvent: event).map { rig.input.mouse.saw($0, isInWingsuit: false) }
        }
        turn { $0.setIntegerValueField(.eventSourceUserData, value: InputController.syntheticEventMarker) }
        turn { $0.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
        let unnoticed = rig.input.mouse.scrolls == scrolls
        turn { _ in }
        check("only what the user scrolls themselves counts", unnoticed && rig.input.mouse.scrolls == scrolls + 1,
              otherwise: "\(rig.input.mouse.scrolls - scrolls) of 1")
    }

    /// Pointed at something under the chat, the chat lets the pointer through only while that action goes on,
    /// not for as long as the pointer rests there: a click on Stop must always be one.
    private func testHoverUnderTheChat(_ rig: CursorRig) async {
        await rig.fresh()
        let spot = rig.place(500, 300)
        rig.bar = CGRect(x: spot.x - 40, y: spot.y - 40, width: 80, height: 80)
        var letsThrough = false
        rig.router.setBarPassesClicksThrough = { letsThrough = $0 }
        defer {
            rig.bar = .null
            rig.router.setBarPassesClicksThrough = { _ in }
        }
        /// Whether the chat takes clicks all along for a while: a hold asks every 25 ms.
        func takesClicks() async -> Bool {
            for _ in 0..<12 {
                if letsThrough { return false }
                await snooze(0.015)
            }
            return !letsThrough
        }
        let running = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 2], ["action": "press_key", "keys": "down"]])
        }
        let through = await waitUntil(2) { rig.lending.isHeld && letsThrough }
        _ = await waitUntil(2) { !letsThrough }    // the menu has had its time to show, and the list waits
        let whileResting = await takesClicks()
        let rested = rig.lending.isHeld
        rig.nudge(40, 0)
        let onceTaken = await takesClicks()
        let reply = await running.value
        let afterwards = await takesClicks()
        check("a pointer that rests under the chat reaches what is there only until the list goes on", through && whileResting && rested,
              otherwise: "let through \(through), took clicks \(whileResting), rested \(rested); \(reply.text)")
        check("and the chat takes clicks once the user has the mouse, and after the list", onceTaken && afterwards, otherwise: "\(onceTaken), \(afterwards)")
        var whileAsked = false
        rig.answer = { _ in
            whileAsked = await takesClicks()
            return .allowed
        }
        _ = await rig.call("request_approval", ["action": "Send it"])
        check("it takes them while Allow and Don’t Allow are up, too", whileAsked)
    }

    /// Where the keys go after a click of Claude's own. macOS hands that click to Wingsuit's own listeners as well,
    /// and counts it with the user's, up to half a second late: it must never be taken for one of theirs.
    private func testKeysAfterClaudesClick(_ rig: CursorRig) async {
        let formerFocus = rig.router.keyboardFocus
        // As the app itself counts the user's clicks.
        rig.router.keyboardFocus = { KeyboardFocus(app: 100, clicks: rig.input.mouse.presses.countOffChat) }
        defer { rig.router.keyboardFocus = formerFocus }
        let steps: JSONValue = [["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "Dear Dana, thank you for your letter.", "press_enter": true]]
        var wrong: [String] = []
        for late in [0.0, 0.02, 0.12, 0.25, 0.4, 0.5] {
            await rig.fresh()
            rig.onEvent = { event in
                guard event.type == .leftMouseDown, let copy = event.copy(), let seen = NSEvent(cgEvent: copy) else { return }
                Task { @MainActor in
                    await snooze(late)
                    rig.input.mouse.saw(seen, isInWingsuit: false)
                }
            }
            let reply = await rig.list(steps)
            if !reply.text.hasPrefix("Did all 2 actions") { wrong.append("\(late) s: \(reply.text.prefix(120))") }
        }
        check("a list that clicks a field and types into it is done whole, however late Claude's own click is heard of", wrong.isEmpty,
              otherwise: wrong.joined(separator: " | "))

        await rig.fresh()
        rig.onEvent = { event in
            if event.type == .keyDown, rig.count(.keyDown) == 4 { rig.input.mouse.pressed(.elsewhere(window: nil)) }
        }
        var reply = await rig.list(steps)
        check("a click of the user's own ends it at once", rig.count(.keyDown) == 4 && reply.text.contains("Typing ended after 4 of"),
              otherwise: "\(rig.count(.keyDown)) keys; \(reply.text)")

        // Judged by what they clicked, not by where Claude clicked or where the pointer is by then.
        await rig.fresh()
        let underBar = rig.place(300, 200)
        rig.bar = CGRect(x: underBar.x - 40, y: underBar.y - 40, width: 80, height: 80)
        rig.onEvent = { event in
            guard event.type == .keyDown, rig.count(.keyDown) == 4 else { return }
            rig.input.mouse.pressed(.elsewhere(window: nil))
            rig.input.pointerForTesting = underBar
        }
        reply = await rig.list(steps)
        check("also when Claude's own click was under the chat, and their pointer is there by now",
              rig.count(.keyDown) == 4 && reply.text.contains("Typing ended after 4 of"), otherwise: "\(rig.count(.keyDown)) keys; \(reply.text)")
        rig.bar = .null
    }

    // MARK: Quitting, and a hang

    private func testQuittingWithThePointer(_ rig: CursorRig) async {
        await rig.fresh()
        let dragging = Task { @MainActor in await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 600]) }
        _ = await waitUntil(5) { rig.count(.leftMouseDragged) >= 4 }
        let buttonAt = rig.events.last { $0.event.type == .leftMouseDragged }?.event.location
        rig.nudge(20, 0)    // the user moves the mouse at that very moment
        rig.input.releaseEverything()
        let last = rig.events.last?.event
        check("quitting in the middle of a drag lets go where the button is down, not where the user has the pointer",
              last?.type == .leftMouseUp && buttonAt != nil && last?.location == buttonAt, otherwise: "\(String(describing: last?.location)), for \(String(describing: buttonAt))")
        check("and the pointer is back, and shows, before the app is gone",
              near(rig.pointer, CGPoint(x: rig.home.x + 20, y: rig.home.y), within: 0.01) && rig.showsPointer && !rig.lending.isOut,
              otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
        rig.router.cancelTurn()
        _ = await dragging.value
    }

    /// The clock that shows the pointer again, should nobody else, with calls of the test's own.
    private func testClockShowsThePointer() {
        let calls = Locked<[Bool]>([])
        let settled = Locked(0)
        let cloak = PointerCloak(calls: .init(hide: { calls.withValue { $0.append(false) }; return true }, show: { calls.withValue { $0.append(true) } },
                                              settle: { settled.withValue { $0 += 1 } }))
        cloak.hide()
        cloak.hide()
        cloak.show()
        cloak.show()
        check("the pointer is hidden once and shown once, however often that is said", calls.withValue { $0 } == [false, true] && !cloak.isHidden)
        cloak.hide()
        let hidden = cloak.isHidden
        // The main thread hangs: nothing of the app's gets to run, but for the clock on its own thread.
        Thread.sleep(forTimeInterval: PointerCloak.lease + 0.5)
        check("should the app hang, a clock on a thread of its own shows the pointer again within about a second",
              hidden && !cloak.isHidden && calls.withValue { $0 } == [false, true, false, true] && cloak.record.byTheClock == 1, otherwise: "\(cloak.record)")
        cloak.hide()
        Thread.sleep(forTimeInterval: PointerCloak.lease * 0.7)
        cloak.hide()
        Thread.sleep(forTimeInterval: PointerCloak.lease * 0.7)
        let stillHidden = cloak.isHidden
        cloak.show()
        check("while the action goes on, it stays hidden for longer than that", stillHidden && cloak.record.byTheClock == 1 && !cloak.isHidden)
        let early = settled.withValue { $0 }
        Thread.sleep(forTimeInterval: PointerCloak.lease + 0.3)
        check("what hiding it needs is taken back once it has shown for a while, and not before", early == 0 && settled.withValue { $0 } == 1,
              otherwise: "\(early) times, then \(settled.withValue { $0 })")
        testMenusShowThePointer()
        let without = PointerCloak(calls: nil)
        without.hide()
        without.show()
        check("on a Mac with no way to hide it, it just isn't", !without.isHidden && without.record.hidden == 0)
    }

    /// An app that opens a menu makes macOS show a pointer that is hidden. As seen on macOS 27, the hiding is forgotten then;
    /// here also the other way, that it still counts. Whatever comes in whatever order, in the end the pointer shows.
    private func testMenusShowThePointer() {
        /// macOS's part.
        final class Screen: @unchecked Sendable {
            let forgets: Bool
            var hides = 0
            var isShownByMenu = false
            var shows: Bool { hides == 0 || isShownByMenu }
            init(forgets: Bool) { self.forgets = forgets }
            func menuOpens() {
                if forgets { hides = 0 } else { isShownByMenu = hides > 0 }
            }
            var calls: PointerCloak.Calls {
                .init(hide: { self.hides += 1; self.isShownByMenu = false; return true }, show: { self.hides = max(self.hides - 1, 0) }, shows: { self.shows })
            }
        }
        for forgets in [true, false] {
            let screen = Screen(forgets: forgets), cloak = PointerCloak(calls: screen.calls)
            cloak.hide()
            screen.menuOpens()
            let showed = screen.shows
            cloak.stayHidden()
            let hidden = !screen.shows
            cloak.show()
            check("a menu that opens shows the hidden pointer: it is hidden again, and shown in the end\(forgets ? "" : ", also if macOS still counts the first time")",
                  showed && hidden && screen.shows && screen.hides == 0 && !cloak.isHidden, otherwise: "\(showed), \(hidden), \(screen.shows), \(screen.hides)")
            cloak.stayHidden()
            check("and nothing hides it once it has been given back", screen.shows && screen.hides == 0)

            // Every order of six of these, as when Stop comes at any moment.
            var wrong: [String] = []
            for order in 0..<4_096 {
                let screen = Screen(forgets: forgets), cloak = PointerCloak(calls: screen.calls)
                var steps = "", left = order
                for _ in 0..<6 {
                    switch left % 4 {
                    case 0: cloak.hide(); steps += "hide "
                    case 1: cloak.stayHidden(); steps += "stay "
                    case 2: screen.menuOpens(); steps += "menu "
                    default: cloak.show(); steps += "show "
                    }
                    left /= 4
                }
                cloak.show()
                if !screen.shows || screen.hides != 0 { wrong.append(steps) }
            }
            check("whatever comes in whatever order, in the end the pointer shows\(forgets ? "" : ", also if macOS still counts the first time")",
                  wrong.isEmpty, otherwise: "\(wrong.count) orders, such as \(wrong.first ?? "")")
        }

        let gone = Screen(forgets: false)
        do {
            let cloak = PointerCloak(calls: gone.calls)
            cloak.hide()
            gone.menuOpens()
            cloak.stayHidden()
        }
        check("should what hides it go away meanwhile, the pointer shows", gone.shows && gone.hides == 0, otherwise: "\(gone.hides)")

        // An app that keeps showing it has its way.
        let stubborn = Screen(forgets: true), cloak = PointerCloak(calls: stubborn.calls)
        cloak.hide()
        var times = 0
        for _ in 0..<50 {
            stubborn.menuOpens()
            cloak.stayHidden()
            if !stubborn.shows { times += 1 }
        }
        cloak.show()
        check("an app that keeps showing the pointer has its way after a few times", times == PointerCloak.mostHides - 1 && stubborn.shows, otherwise: "\(times) times")

        // Hiding it once more is no word that the action goes on: the clock still shows it.
        let screen = Screen(forgets: true), hanging = PointerCloak(calls: screen.calls)
        hanging.hide()
        let began = ProcessInfo.processInfo.systemUptime
        screen.menuOpens()
        while ProcessInfo.processInfo.systemUptime - began < PointerCloak.lease + 0.4 {
            hanging.stayHidden()
            Thread.sleep(forTimeInterval: 0.005)
        }
        check("the clock shows it again within about a second all the same", !hanging.isHidden && screen.shows && screen.hides == 0 && hanging.record.byTheClock == 1,
              otherwise: "\(hanging.record), \(screen.hides)")
    }

    // MARK: Claude's cursor

    private func testCursorPicture() {
        let scale: CGFloat = 2
        guard let arrow = ArrowPicture.system(scale: scale) else {
            check("the Mac's own arrow can be had", false)
            return
        }
        /// Red, green, blue and opacity, from 0 to 1, at a place from the tip of the arrow, in points.
        func color(_ picture: CursorPicture, _ x: CGFloat, _ y: CGFloat) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
            let column = Int((picture.hotSpot.x + x) * scale), row = Int((picture.hotSpot.y + y) * scale)
            guard let data = picture.image.dataProvider?.data as Data?, column >= 0, row >= 0, column < picture.image.width, row < picture.image.height else { return nil }
            let offset = row * picture.image.bytesPerRow + column * 4
            let alpha = Double(data[offset + 3]) / 255
            guard alpha > 0 else { return (0, 0, 0, 0) }
            return (Double(data[offset]) / 255 / alpha, Double(data[offset + 1]) / 255 / alpha, Double(data[offset + 2]) / 255 / alpha, alpha)
        }
        var wrong: [String] = []
        for accent in AccentColor.allCases + [.custom(0x2BB673), .custom(0xFFE600), .custom(0x101820)] {
            for (kind, source) in [("the Mac's", Optional(arrow)), ("one drawn here", ArrowPicture.drawn(scale: scale))] {
                guard let source, let picture = CursorPicture.make(source, accent: accent, scale: scale),
                      let inside = color(picture, 2.5, 6.5), let edge = color(picture, -0.5, 6.5), let glow = color(picture, -3, 6.5),
                      let corner = color(picture, -picture.hotSpot.x + 0.6, -picture.hotSpot.y + 0.6) else {
                    wrong.append("\(accent.rawValue), \(kind): no picture")
                    continue
                }
                let start = accent.startRGB, end = accent.endRGB
                func isBetween(_ value: Double, _ a: Double, _ b: Double) -> Bool { value >= min(a, b) - 0.03 && value <= max(a, b) + 0.03 }
                let isAccent = isBetween(inside.red, start.red, end.red) && isBetween(inside.green, start.green, end.green)
                    && isBetween(inside.blue, start.blue, end.blue) && inside.alpha > 0.98
                let isWhite = min(edge.red, edge.green, edge.blue) > 0.93 && edge.alpha > 0.9
                let glows = glow.alpha > 0.15 && glow.alpha < 0.95 && isBetween(glow.red, start.red, end.red) && isBetween(glow.blue, start.blue, end.blue)
                if !(isAccent && isWhite && glows && corner.alpha < 0.03) {
                    wrong.append("\(accent.rawValue), \(kind): inside \(inside), edge \(edge), glow \(glow), corner \(corner.alpha)")
                }
            }
        }
        check("Claude's cursor is the Mac's arrow in the accent colour, with its white edge and a glow around it, in every colour",
              wrong.isEmpty, otherwise: wrong.joined(separator: " | "))
        let picture = CursorPicture.of(.blue, scale: scale)
        check("it is as big as the Mac's, and drawn only once for a colour",
              picture?.size == CGSize(width: arrow.size.width + 2 * CursorPicture.margin, height: arrow.size.height + 2 * CursorPicture.margin)
                  && picture?.image === CursorPicture.of(.blue, scale: scale)?.image && picture != nil)
    }

    private func testCursorGoesWhereClaudeActs(_ rig: CursorRig) async {
        let cursor = rig.cursor
        cursor.leaveAtOnce()
        await rig.fresh()
        _ = await rig.call("type_text", ["text": "hello"])
        check("Claude's cursor isn't there until Claude points at something", !cursor.isOnScreen && cursor.view.shownOpacity == 0)

        rig.overlay.model.ripples = []
        var whenPressed: (toArrive: Double, moves: Bool, showing: Bool)?
        rig.onEvent = { event in
            guard event.type == .leftMouseDown, whenPressed == nil else { return }
            whenPressed = (cursor.timeToArrival, cursor.view.runningAnimations.contains("move"), cursor.isShowing)
        }
        // Looked at as it comes: it is gone again before the click has been reported.
        var firstRing: (pressed: Bool, toArrive: Double)?
        let watching = rig.overlay.model.$ripples.sink { rings in
            if firstRing == nil, !rings.isEmpty { firstRing = (whenPressed != nil, cursor.timeToArrival) }
        }
        _ = await rig.call("click", ["x": 300, "y": 200])
        _ = await waitUntil(0.3) { firstRing != nil }
        watching.cancel()
        check("it sets out as Claude clicks, and the click doesn't wait for it to get there",
              whenPressed?.showing == true && whenPressed?.moves == true && (whenPressed?.toArrive ?? 0) > 0,
              otherwise: "\(String(describing: whenPressed))")
        check("the ring spreads after the click, once the cursor is there, and not before",
              firstRing?.pressed == true && (firstRing?.toArrive ?? 99) < 0.005, otherwise: "\(String(describing: firstRing))")
        check("it shows in a window that clicks go through", rig.overlay.isShownClickThrough && cursor.view.hitTest(NSPoint(x: 5, y: 5)) == nil)

        // The tip of the arrow is right at the spot, also in the corners, worked out through the window itself.
        var off: [String] = []
        let width = Double(rig.router.lastMapping?.imageWidth ?? 0), height = Double(rig.router.lastMapping?.imageHeight ?? 0)
        for (x, y) in [(width / 2, height / 2), (0, 0), (width, 0), (0, height), (width, height), (417, 263)] {
            _ = await rig.call("click", ["x": .double(x), "y": .double(y)])
            let clicked = rig.events.last?.event.location
            if let clicked, near(cursor.view.tipOnScreen, clicked, within: 0.5) { continue }
            off.append("\(cursor.view.tipOnScreen.map { "\($0)" } ?? "nowhere") for \(clicked.map { "\($0)" } ?? "no click")")
        }
        check("the tip of the arrow is right where Claude clicked, on every edge of the screen too", off.isEmpty, otherwise: off.joined(separator: " | "))

        // Presses.
        let double = Task { @MainActor in await rig.call("click", ["x": 700, "y": 400, "clicks": 2]) }
        let presses = await waitUntil(1) { cursor.view.runningAnimations.contains("press") }
        _ = await double.value
        check("it presses with the click", presses)
        var duringDrag: (pressed: Bool, moves: Bool, tip: CGPoint)?
        rig.onEvent = { event in
            if event.type == .leftMouseDragged, rig.count(.leftMouseDragged) == 4 {
                duringDrag = (cursor.view.isPressed, cursor.view.runningAnimations.contains("move"), cursor.view.tip)
            }
        }
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        rig.onEvent = { _ in }
        let end = rig.router.overlayPoint(rig.place(600, 400))
        check("with a drag it travels along, pressed, and comes back up at the end",
              duringDrag?.pressed == true && duringDrag?.moves == true && near(duringDrag?.tip, end) && !cursor.view.isPressed && near(cursor.view.tip, end),
              otherwise: "\(String(describing: duringDrag)), then at \(cursor.view.tip), for \(end)")
        _ = await rig.call("scroll", ["x": 400, "y": 500, "direction": "up"])
        check("it goes where Claude scrolls", near(cursor.view.tip, rig.router.overlayPoint(rig.place(400, 500))) && cursor.isShowing)

        // A drag that is taken back.
        let vault = AppIdentity(bundleID: "test.wingsuit.cursorvault", name: "Zyx Vault")
        AppLookup.override = pretend(appAt: { _ in rig.count(.leftMouseDragged) >= 3 ? vault : nil })
        rig.router.offLimitsApps = { [vault.bundleID] }
        let reply = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 600])
        rig.router.offLimitsApps = { [] }
        AppLookup.override = nil
        _ = await isBack(rig)
        check("after a drag that was taken back, it is back where the drag began, and the user's pointer is home",
              reply.isError && near(cursor.view.tip, rig.router.overlayPoint(rig.place(200, 200))) && !cursor.view.isPressed && rig.pointer == rig.home,
              otherwise: "\(cursor.view.tip); \(reply.text)")

        // The colour.
        var colours: [String] = []
        for accent in [AccentColor.orange, .custom(0x2BB673), .standard] {
            let before = cursor.view.picture?.image
            rig.overlay.model.accent = accent
            let now = cursor.view.picture?.image
            if now == nil || now === before { colours.append(accent.rawValue) }
        }
        check("it takes on another accent colour at once, one from the colour wheel too", colours.isEmpty, otherwise: colours.joined(separator: ", "))
    }

    // MARK: When it goes

    private func testCursorGoesAway(_ rig: CursorRig) async {
        let cursor = rig.cursor
        /// Has Claude click, so that its cursor shows.
        func show(ask: AskLevel = .standard) async -> Bool {
            await rig.fresh(ask: ask)
            _ = await rig.call("click", ["x": 300, "y": 200])
            return cursor.isShowing && cursor.view.shownOpacity == 1
        }
        /// Whether it is on its way out now, and gone altogether in a moment, with nothing left to see.
        func goes() async -> Bool {
            let leaving = !cursor.isShowing && cursor.view.shownOpacity == 0
            let gone = await waitUntil(0.6) { !cursor.isOnScreen }
            return leaving && gone && cursor.view.runningAnimations.isEmpty && !cursor.view.isPressed
        }

        var showed = await show()
        rig.router.endTurn()
        let fades = cursor.isFading && cursor.view.runningAnimations.contains("fade")
        let stillUp = rig.overlay.isShownClickThrough
        check("when the request ends, Claude's cursor fades out, and is gone", showed && fades && stillUp ? await goes() : false,
              otherwise: "showed \(showed), fades \(fades), window up \(stillUp)")
        let closed = await waitUntil(1) { !rig.overlay.isShownClickThrough }
        check("and once nothing else is drawn, the window it is in goes too", closed)

        showed = await show()
        rig.router.cancelTurn()
        check("Stop does the same", showed ? await goes() : false)

        showed = await show()
        rig.isLocked = true
        _ = await rig.call("click", ["x": 300, "y": 200])
        check("and the Mac locking", showed ? await goes() : false)

        // While the user has a question to answer.
        showed = await show()
        var whileAsked: Bool?
        rig.answer = { _ in
            whileAsked = await goes()
            return .allowed
        }
        _ = await rig.call("request_approval", ["action": "Send it"])
        check("while Claude waits for the user's OK, it isn't there", showed && whileAsked == true, otherwise: "\(showed), \(String(describing: whileAsked))")
        _ = await rig.call("click", ["x": 400, "y": 300])
        check("it comes back with the next action", cursor.isShowing && near(cursor.view.tip, rig.router.overlayPoint(rig.place(400, 300))))
        await rig.fresh(ask: .everyAction)
        _ = await rig.call("click", ["x": 300, "y": 200])
        showed = cursor.isShowing
        whileAsked = nil
        rig.answer = { _ in
            whileAsked = await goes()
            return .denied
        }
        _ = await rig.call("click", ["x": 500, "y": 300])
        check("nor while Wingsuit asks before every action, and after a no it stays away", showed && whileAsked == true && !cursor.isOnScreen,
              otherwise: "\(showed), \(String(describing: whileAsked))")

        // The display goes, or Claude moves on to another.
        showed = await show()
        rig.overlay.use(4242)
        check("when Claude goes on to another display, it is gone from this one at once", showed && !cursor.isOnScreen && cursor.view.shownOpacity == 0)
        rig.overlay.point(at: CGPoint(x: 300, y: 300))
        showed = cursor.isShowing
        rig.overlay.screenParametersChanged()
        check("and when its display is unplugged", showed && !cursor.isOnScreen && rig.overlay.displayID == CGMainDisplayID())

        // Not used for a while. Counted from the click itself: the report of it comes a good while later.
        showed = await show()
        let clickedAt = rig.events.last { $0.event.type == .leftMouseDown }?.at ?? 0
        await snooze(clickedAt + CursorGlide.staysFor - 1 - ProcessInfo.processInfo.systemUptime)
        let stays = cursor.isShowing
        let left = await waitUntil(1.5) { !cursor.isOnScreen }
        check("it goes by itself once Claude hasn't pointed at anything for about \(Int(CursorGlide.staysFor)) seconds", showed && stays && left,
              otherwise: "showed \(showed), still there after \(CursorGlide.staysFor - 1) s \(stays), then gone \(left)")
        _ = await rig.call("scroll", ["x": 300, "y": 200, "direction": "down"])
        check("and comes back when Claude does", cursor.isShowing && cursor.view.shownOpacity == 1)

        // Used again just as it fades, after a drag that was stopped: the clock of that time leaves it alone.
        showed = await show()
        cursor.drag(to: CGPoint(x: 700, y: 500), after: 0.08, lasting: 0.15)
        let pressed = cursor.view.isPressed
        cursor.leave()
        await snooze(0.1)
        _ = await rig.call("click", ["x": 500, "y": 300])
        await snooze(CursorGlide.fadeOut + 0.3)
        check("used again while it fades, it stays, and isn't pressed any more",
              showed && pressed && cursor.isShowing && cursor.view.shownOpacity == 1 && !cursor.view.isPressed)
        rig.router.endTurn()
        cursor.stay()
        cursor.press()
        cursor.letGo(at: .zero)
        check("nothing but the next action brings it back", !cursor.isShowing)

        // Where Claude may not act, it never shows.
        for mode in [AssistMode.guide, .answer] {
            cursor.leaveAtOnce()
            await rig.fresh(mode: mode)
            _ = await rig.call("click", ["x": 300, "y": 200])
            _ = await rig.call("move_mouse", ["x": 300, "y": 200])
            check("in “\(mode.title)”, it never shows", !cursor.isOnScreen && rig.events.isEmpty && rig.pointer == rig.home)
        }
    }

    private func testCursorKeepsStill(_ rig: CursorRig) async {
        let cursor = rig.cursor
        cursor.leaveAtOnce()
        rig.overlay.model.reducesMotion = true
        defer { rig.overlay.model.reducesMotion = false }
        await rig.fresh()
        var moving: Set<String> = []
        rig.onEvent = { _ in moving.formUnion(cursor.view.runningAnimations) }
        _ = await rig.call("click", ["x": 300, "y": 200, "clicks": 2])
        moving.formUnion(cursor.view.runningAnimations)
        _ = await rig.call("click", ["x": 700, "y": 500])
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        moving.formUnion(cursor.view.runningAnimations)
        check("with Reduce Motion, it only fades in at each spot: nothing glides or presses",
              moving == ["fade"] && cursor.isShowing && near(cursor.view.tip, rig.router.overlayPoint(rig.place(600, 400))) && !cursor.view.isPressed,
              otherwise: "\(moving.sorted()); \(cursor.view.tip)")
        rig.router.endTurn()
    }

    // MARK: In the whole app

    private func testCursorInTheApp() async {
        guard let harness = await sharedHarness(), let picture = practicePicture() else { return }
        let state = harness.state
        let input = state.router.input
        let cursor = state.overlay.cursor
        let formerPicture = state.router.capturer.pictureForTesting
        let formerRecorder = input.recorder
        let formerAccent = state.accent
        let formerReducesMotion = state.overlay.model.reducesMotion
        state.router.capturer.pictureForTesting = picture
        state.overlay.model.reducesMotion = false
        var clicks = 0
        input.recorder = { event in if event.type == .leftMouseDown { clicks += 1 } }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            input.recorder = formerRecorder
            input.pointerForTesting = nil
            state.setAccent(formerAccent)
            state.overlay.model.reducesMotion = formerReducesMotion
        }
        let home = CGPoint(x: 611.3, y: 507.8)
        func steps(_ last: JSONValue...) -> JSONValue {
            .array([["tool": "screenshot"], ["tool": "click", "args": ["x": 300, "y": 200]]] + last)
        }

        input.pointerForTesting = home
        var sent = state.send(TestHarness.request("Click it", steps(["sleep": 1.5], ["say": "Clicked it."])), mode: .act)
        var showed = await waitUntil(8) { cursor.isShowing && clicks == 1 }
        check("in the app, Claude's cursor shows with the first click of a request", sent && showed, otherwise: "\(clicks) clicks; \(harness.summary())")
        check("it is left out of what Claude sees, as everything of Wingsuit's is",
              state.overlay.windowNumber.map { state.router.capturer.excludedWindowNumbers().contains($0) } == true)
        let pictureBefore = cursor.view.picture?.image
        state.setAccent(formerAccent == .pink ? .orange : .pink)
        check("a new accent colour in Settings colours it at once",
              cursor.view.picture?.image != nil && cursor.view.picture?.image !== pictureBefore)
        var done = await waitUntil(8) { state.phase == .idle }
        var gone = await waitUntil(1) { !cursor.isOnScreen }
        check("when Claude is done it goes, and the user's pointer is where they had it", done && gone && input.pointerForTesting == home
                && !input.lending.cloak.isHidden, otherwise: harness.summary())

        sent = state.send(TestHarness.request("Click it again", steps(["sleep": 20])), mode: .act)
        showed = await waitUntil(8) { cursor.isShowing }
        state.stop()
        gone = await waitUntil(1) { !cursor.isOnScreen }
        done = await waitUntil(5) { state.phase == .idle }
        check("Stop takes it away", sent && showed && gone && done, otherwise: harness.summary())

        sent = state.send(TestHarness.request("Click it, then ask", steps(["tool": "request_approval", "args": ["action": "Send it"]])), mode: .act)
        showed = await waitUntil(8) { cursor.isShowing || state.approval != nil }
        let asked = await waitUntil(8) { state.approval != nil }
        gone = await waitUntil(1) { !cursor.isOnScreen }
        check("so does a question for the user", sent && showed && asked && gone, otherwise: harness.summary())
        state.answerApproval(false, event: nil)
        _ = await waitUntil(8) { state.phase == .idle }

        sent = state.send(TestHarness.request("Click it once more", steps(["sleep": 20])), mode: .act)
        showed = await waitUntil(8) { cursor.isShowing }
        state.presence.center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        gone = await waitUntil(1) { !cursor.isOnScreen }
        done = await waitUntil(5) { state.phase == .idle }
        state.presence.center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check("and the user going away", sent && showed && gone && done && input.pointerForTesting == home, otherwise: harness.summary())
    }
}
