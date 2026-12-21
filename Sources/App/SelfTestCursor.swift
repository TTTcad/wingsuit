import AppKit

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
        input.userJustPressedForTesting = false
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
        await testUserIsPressing(rig)
        await testStoppedAtEachPoint(rig)
        await testPointerThatRests(rig)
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

        // It stays a moment for the app that was clicked, longer for one that is to open a menu.
        for (button, rest) in [("left", PointerLoan.restAfterAction), ("right", PointerLoan.restAfterMenuClick)] {
            await rig.fresh()
            var letGoAt: Double?
            var backAt: Double?
            rig.onEvent = { event in
                guard event.type == .leftMouseUp || event.type == .rightMouseUp else { return }
                letGoAt = ProcessInfo.processInfo.systemUptime
                Task { @MainActor in
                    while rig.pointer != rig.home, rig.lending.isOut { await snooze(0.002) }
                    backAt = ProcessInfo.processInfo.systemUptime
                }
            }
            _ = await rig.call("click", ["x": 300, "y": 200, "button": .string(button)])
            _ = await waitUntil(1) { backAt != nil }
            let away = (backAt ?? 99) - (letGoAt ?? 0)
            check("after a \(button) click it rests there for about \(Int(rest * 1000)) ms, for the app that handles the click",
                  away >= rest - 0.005 && away < rest + 0.25, String(format: "%.0f ms", away * 1000))
        }

        // One after another: each waits for the one before, and home stays home.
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

    // MARK: The user is pressing a button

    private func testUserIsPressing(_ rig: CursorRig) async {
        let usualWait = rig.lending.longestWait
        defer {
            rig.lending.longestWait = usualWait
            AppLookup.override = nil
        }
        // A short press: Claude's click waits for it.
        await rig.fresh()
        rig.input.userHoldsButtonForTesting = true
        let clicking = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
        await snooze(0.35)
        let untouched = rig.events.isEmpty && rig.pointer == rig.home && !rig.lending.cloak.isHidden && !rig.cursor.isOnScreen
        rig.input.userHoldsButtonForTesting = false
        var reply = await clicking.value
        check("while the user holds a mouse button down, nothing is clicked, and the pointer is left alone", untouched)
        check("once they let go, it is", !reply.isError && rig.count(.leftMouseDown) == 1 && reply.text.hasPrefix("Clicked."), otherwise: reply.text)

        // So does it between the two clicks of a double-click of theirs.
        await rig.fresh()
        rig.input.userJustPressedForTesting = true
        let between = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
        await snooze(0.2)
        let leftAlone = rig.events.isEmpty && rig.pointer == rig.home && !rig.lending.cloak.isHidden
        rig.input.userJustPressedForTesting = false
        reply = await between.value
        check("nor does Claude come between the two clicks of a double-click of the user's", leftAlone && reply.text.hasPrefix("Clicked."), otherwise: reply.text)

        // A long one: Claude is told, with a picture, and nothing is done.
        rig.lending.longestWait = 0.4
        for (name, asList) in [("an action", false), ("a list", true)] {
            await rig.fresh()
            rig.input.userHoldsButtonForTesting = true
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
        rig.input.userHoldsButtonForTesting = true
        let waiting = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200]) }
        await snooze(0.2)
        let stoppedAt = Date()
        rig.router.cancelTurn()
        reply = await waiting.value
        check("Stop doesn't wait for them", reply.isError && reply.text.contains("was stopped") && rig.events.isEmpty
                && Date().timeIntervalSince(stoppedAt) < 0.5 && rig.pointer == rig.home && rig.showsPointer, otherwise: reply.text)

        // What they dragged was right where Claude meant to click.
        var frame = CGRect(x: 0, y: 0, width: 4000, height: 3000)
        AppLookup.override = AppLookup(
            appAtPoint: { _ in nil }, frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil }, isInstalled: { _ in false },
            name: { _ in nil }, icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in false }, chooseApp: { done in done(nil) },
            windowsInFront: { [WindowFacts(windowID: 7, bundleID: nil, appName: "", processID: 4100, frame: frame, layer: 0)] })
        for moves in [true, false] {
            await rig.fresh()
            rig.input.userHoldsButtonForTesting = true
            let held = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200], useID: "moved \(moves)") }
            await snooze(0.2)
            if moves { frame.origin.x += 40 }
            rig.input.userHoldsButtonForTesting = false
            reply = await held.value
            if moves {
                check("a window the user has just dragged isn't clicked where it was: Claude looks again first",
                      rig.events.isEmpty && !reply.isError && reply.hasPicture && reply.text.hasPrefix(ToolRouter.movedByUserMessage)
                          && rig.router.didEndEarly("moved true"), otherwise: reply.text)
            } else {
                check("one that stayed where it was is", reply.text.hasPrefix("Clicked.") && rig.count(.leftMouseDown) == 1, otherwise: reply.text)
            }
        }
        AppLookup.override = nil

        // They press a button in the moment that Claude has the pointer.
        for drags in [false, true] {
            await rig.fresh()
            var whileHeld: (shows: Bool, place: CGPoint?)?
            rig.onEvent = { event in
                guard event.type == .leftMouseUp else { return }
                rig.input.userHoldsButtonForTesting = true
                Task { @MainActor in
                    await snooze(0.5)
                    whileHeld = (!rig.lending.cloak.isHidden, rig.pointer)
                    if drags { rig.nudge(120, 40) }
                    await snooze(0.05)
                    rig.input.userHoldsButtonForTesting = false
                }
            }
            _ = await rig.call("click", ["x": 300, "y": 200])
            _ = await waitUntil(2) { whileHeld != nil && !rig.input.userHoldsButtonForTesting && !rig.lending.isOut }
            let spot = rig.place(300, 200)
            let wanted = drags ? CGPoint(x: spot.x + 120, y: spot.y + 40) : rig.home
            check(drags ? "dragged with it, the pointer stays where they dragged it"
                        : "a button pressed while Claude has the pointer: it shows again, isn't pulled away, and goes back once they let go",
                  whileHeld?.shows == true && near(whileHeld?.place, spot) && near(rig.pointer, wanted) && rig.showsPointer,
                  otherwise: "while held \(String(describing: whileHeld)), now at \(rig.pointer.map { "\($0)" } ?? "?")")
        }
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
              !reply.isError && !atLooks.isEmpty && atLooks.allSatisfy { near($0, spot) } && rig.pointer == rig.home,
              otherwise: "at the looks: \(atLooks.map { $0.map { "\($0)" } ?? "?" })")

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

        await rig.fresh()
        reply = await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "type_text", "text": "a"]])
        let typedAt = rig.pointer
        _ = await isBack(rig)
        check("the end of the list gives it back", reply.text.hasPrefix("Did all 2 actions") && rig.pointer == rig.home && rig.showsPointer
                && (near(typedAt, spot) || typedAt == rig.home), otherwise: "\(rig.pointer.map { "\($0)" } ?? "?"); \(reply.text)")

        // The user moves the mouse: it is theirs at once, whatever the list still does.
        await rig.fresh()
        let resting = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 1.2], ["action": "click", "x": 540, "y": 360]])
        }
        _ = await waitUntil(2) { rig.lending.isHeld }
        await snooze(0.3)
        rig.nudge(30, 0)
        let moved = Date()
        let theirs = CGPoint(x: rig.home.x + 30, y: rig.home.y)
        _ = await waitUntil(1) { near(rig.pointer, theirs, within: 0.01) && !rig.lending.cloak.isHidden }
        let took = Date().timeIntervalSince(moved)
        check("the moment the user moves the mouse, the pointer is back with them", near(rig.pointer, theirs, within: 0.01) && took < 0.3,
              String(format: "%.0f ms", took * 1000))
        reply = await resting.value
        _ = await isBack(rig)
        check("and the rest of the list borrows it once more", reply.text.hasPrefix("Did all 3 actions") && rig.count(.leftMouseDown) == 1
                && near(rig.pointer, theirs, within: 0.01) && rig.showsPointer, otherwise: reply.text)

        // Never for longer than it should.
        await rig.fresh()
        rig.lending.longestHold = 0.6
        let long = Task { @MainActor in
            await rig.list([["action": "move_mouse", "x": 500, "y": 300], ["action": "wait", "seconds": 2]])
        }
        _ = await waitUntil(2) { rig.lending.isHeld }
        let gaveUp = await waitUntil(0.5) { !rig.lending.isOut }
        let stillRunning = rig.pointer == rig.home && rig.showsPointer && rig.cursor.isShowing
        _ = await long.value
        check("after a while it goes back by itself, though the list goes on", gaveUp && stillRunning)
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
        AppLookup.override = AppLookup(
            appAtPoint: { _ in
                looks += 1
                return looks > 1 ? vault : nil
            },
            frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil }, isInstalled: { _ in false }, name: { _ in nil },
            icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in false }, chooseApp: { done in done(nil) })
        await rig.fresh()
        rig.router.offLimitsApps = { [vault.bundleID] }
        looks = 0
        reply = await rig.call("move_mouse", ["x": 500, "y": 300])
        rig.router.offLimitsApps = { [] }
        AppLookup.override = nil
        check("refused at the last moment, the pointer is never moved", reply.isError && reply.text == OffLimits.refusal(vault.name)
                && rig.events.isEmpty && rig.pointer == rig.home && rig.showsPointer && !rig.lending.isOut, otherwise: "\(looks) looks; \(reply.text)")

        // With the pointer back home, a click of the user's own is judged by where they made it, not by where Claude clicked.
        await rig.fresh()
        let underBar = rig.place(300, 200)
        rig.bar = CGRect(x: underBar.x - 40, y: underBar.y - 40, width: 80, height: 80)
        rig.onEvent = { event in
            if event.type == .keyDown, rig.count(.keyDown) == 4 { rig.focus.clicks += 1 }
        }
        reply = await rig.list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "a long letter"]])
        check("after a click of Claude's under the bar, keys don't go on once the user clicks somewhere else",
              rig.count(.keyDown) == 4 && reply.text.contains("Typing ended after 4 of 13 characters"), otherwise: "\(rig.count(.keyDown)) keys; \(reply.text)")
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
        let without = PointerCloak(calls: nil)
        without.hide()
        without.show()
        check("on a Mac with no way to hide it, it just isn't", !without.isHidden && without.record.hidden == 0)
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
        var whenPressed: (toArrive: Double, ripples: Int, moves: Bool, showing: Bool)?
        rig.onEvent = { event in
            guard event.type == .leftMouseDown, whenPressed == nil else { return }
            whenPressed = (cursor.timeToArrival, rig.overlay.model.ripples.count, cursor.view.runningAnimations.contains("move"), cursor.isShowing)
        }
        _ = await rig.call("click", ["x": 300, "y": 200])
        check("it sets out as Claude clicks, and the click doesn't wait for it to get there",
              whenPressed?.showing == true && whenPressed?.moves == true && (whenPressed?.toArrive ?? 0) > 0 && whenPressed?.ripples == 0,
              otherwise: "\(String(describing: whenPressed))")
        let rippled = await waitUntil(0.3) { !rig.overlay.model.ripples.isEmpty }
        check("the ring spreads once it is there", rippled && cursor.timeToArrival == 0)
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
        AppLookup.override = AppLookup(
            appAtPoint: { _ in rig.count(.leftMouseDragged) >= 3 ? vault : nil },
            frontmostApp: { nil }, namesOf: { _ in [] }, appForURL: { _ in nil }, isInstalled: { _ in false }, name: { _ in nil },
            icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in false }, chooseApp: { done in done(nil) })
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

        // Not used for a while.
        showed = await show()
        await snooze(CursorGlide.staysFor - 1)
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
