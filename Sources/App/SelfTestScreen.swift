import AppKit
import Speech

/// What reaches the Mac when Claude uses its tools: first on paper, in safe
/// mode, then for real, inside a window of the test's own.

private let anyModifier: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn]

private func isNear(_ a: CGPoint, _ b: CGPoint, within tolerance: CGFloat = 0.6) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= tolerance
}

private struct ToolReply {
    var text: String
    var isError: Bool
    var hasPicture: Bool

    init(_ result: MCPToolResult) {
        text = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        hasPicture = result.content.contains { if case .image = $0 { return true } else { return false } }
        isError = result.isError
    }
}

// MARK: - On paper

extension SelfTest {
    /// Every event the tools would send, looked at instead of sent.
    func testInput() async {
        guard SafeMode.isOn else {
            skip("the events behind each tool", "looked at in safe mode only")
            return
        }
        let input = InputController()
        var events: [CGEvent] = []
        input.recorder = { event in if let copy = event.copy() { events.append(copy) } }
        let capturer = ScreenCapturer()
        capturer.pictureForTesting = practicePicture()
        let router = ToolRouter(capturer: capturer, input: input, overlay: OverlayController())
        var bar = CGRect.null
        router.isUnderBar = { bar.contains($0) }
        var barStepsAside: [Bool] = []
        router.setBarPassesClicksThrough = { barStepsAside.append($0) }

        func call(_ tool: ToolName, _ arguments: JSONValue = [:]) async -> ToolReply {
            events = []
            barStepsAside = []
            return ToolReply(await router.call(name: tool.rawValue, arguments: arguments))
        }
        /// The events, without the pointer's way there.
        func deeds() -> [CGEvent] { events.filter { $0.type != .mouseMoved } }
        func kinds() -> String { deeds().map { "\($0.type.rawValue)" }.joined(separator: " ") }
        func clickCounts() -> [Int64] { deeds().map { $0.getIntegerValueField(.mouseEventClickState) } }

        // Coordinates.
        router.beginTurn(mode: .act)
        var reply = await call(.click, ["x": 100, "y": 100])
        check("nothing is clicked before a screenshot", reply.isError && reply.text.hasPrefix("Take a screenshot first") && events.isEmpty,
              otherwise: reply.text)
        reply = await call(.screenshot)
        guard let mapping = router.lastMapping else {
            check("a screenshot tells where things are", false, reply.text)
            return
        }
        check("a screenshot comes with its size", reply.hasPicture && !reply.isError
                && reply.text.contains("\(mapping.imageWidth)×\(mapping.imageHeight) pixels"), otherwise: reply.text)
        let screen = Displays.bounds(CGMainDisplayID())
        func place(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: screen.minX + x * screen.width / Double(mapping.imageWidth),
                    y: screen.minY + y * screen.height / Double(mapping.imageHeight))
        }

        // Clicking.
        reply = await call(.click, ["x": 300, "y": "200"])
        check("a click lands on the same place as in the picture",
              deeds().map(\.type) == [.leftMouseDown, .leftMouseUp] && deeds().allSatisfy { isNear($0.location, place(300, 200)) },
              otherwise: "\(kinds()) at \(deeds().map(\.location)), wanted \(place(300, 200))")
        check("the pointer travels there first", events.first?.type == .mouseMoved
                && events.last { $0.type == .mouseMoved }.map { isNear($0.location, place(300, 200)) } == true)
        check("it counts as one click, with no modifier keys",
              clickCounts() == [1, 1] && events.allSatisfy { $0.flags.intersection(anyModifier).isEmpty })
        check("the app can tell its own clicks from the user's",
              events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == InputController.syntheticEventMarker })
        check("Claude gets a new picture afterwards", reply.hasPicture && reply.text.hasPrefix("Clicked. The screen now"), otherwise: reply.text)

        // The bar is in the way, or not.
        check("the bar takes clicks as usual while Claude clicks elsewhere", barStepsAside.isEmpty, otherwise: "\(barStepsAside)")
        func around(_ point: CGPoint) -> CGRect { CGRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40) }
        bar = around(place(300, 200))
        _ = await call(.click, ["x": 300, "y": 200])
        check("it lets a click through to something under it, and only that click", barStepsAside == [true, false], otherwise: "\(barStepsAside)")
        for (name, x, y) in [("from", 200.0, 200.0), ("to", 600.0, 400.0)] {
            bar = around(place(x, y))
            _ = await call(.drag, ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
            check("so does a drag \(name) there", barStepsAside == [true, false], otherwise: "\(barStepsAside)")
        }
        bar = .null
        var letThroughWhenPressed: Bool?
        input.recorder = { event in
            if let copy = event.copy() { events.append(copy) }
            bar = around(place(300, 200))    // it grows while the pointer is on its way
            if event.type == .leftMouseDown { letThroughWhenPressed = barStepsAside.last }
        }
        _ = await call(.click, ["x": 300, "y": 200])
        check("also if the bar only gets in the way at the last moment", letThroughWhenPressed == true && barStepsAside == [true, false],
              otherwise: "\(barStepsAside)")
        bar = .null
        input.recorder = { event in if let copy = event.copy() { events.append(copy) } }

        _ = await call(.click, ["x": 300, "y": 200, "clicks": 2])
        check("a double-click is two clicks that belong together",
              deeds().map(\.type) == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp] && clickCounts() == [1, 1, 2, 2],
              otherwise: "\(kinds()), counts \(clickCounts())")
        _ = await call(.click, ["x": 300, "y": 200, "button": "right"])
        check("a right-click", deeds().map(\.type) == [.rightMouseDown, .rightMouseUp], otherwise: kinds())
        _ = await call(.click, ["x": 300, "y": 200, "button": "middle"])
        check("a middle click", deeds().map(\.type) == [.otherMouseDown, .otherMouseUp]
                && deeds().allSatisfy { $0.getIntegerValueField(.mouseEventButtonNumber) == 2 }, otherwise: kinds())
        _ = await call(.click, ["x": 300, "y": 200, "modifiers": ["cmd", "shift"]])
        let withKeys = deeds()
        check("modifier keys are held around a click, like a hand would",
              withKeys.map(\.type) == [.flagsChanged, .flagsChanged, .leftMouseDown, .leftMouseUp, .flagsChanged, .flagsChanged]
                && withKeys.count == 6
                && withKeys[2...3].allSatisfy { $0.flags.contains([.maskCommand, .maskShift]) }
                && withKeys[5].flags.intersection(anyModifier).isEmpty,
              otherwise: withKeys.map { "\($0.type.rawValue):\(String($0.flags.rawValue, radix: 16))" }.joined(separator: " "))
        reply = await call(.click, ["x": 9000, "y": 200])
        check("a place outside the picture is refused", reply.isError && reply.text.contains("outside the latest screenshot") && events.isEmpty,
              otherwise: reply.text)
        reply = await call(.click, ["x": 300])
        check("so is half a place", reply.isError && reply.text.contains("\"y\"") && events.isEmpty, otherwise: reply.text)

        // Moving, dragging, scrolling.
        _ = await call(.moveMouse, ["x": 700, "y": 500])
        check("moving the pointer clicks nothing", deeds().isEmpty && events.last.map { isNear($0.location, place(700, 500)) } == true, otherwise: kinds())
        reply = await call(.drag, ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        let drag = deeds()
        check("a drag holds the button from one place to the other",
              drag.first?.type == .leftMouseDown && drag.last?.type == .leftMouseUp && drag.count > 8
                && drag.dropFirst().dropLast().allSatisfy { $0.type == .leftMouseDragged }
                && isNear(drag[0].location, place(200, 200)) && isNear(drag[drag.count - 1].location, place(600, 400)),
              otherwise: kinds())
        func wheel(_ axis: CGEventField) -> Int64 { deeds().filter { $0.type == .scrollWheel }.reduce(0) { $0 + $1.getIntegerValueField(axis) } }
        var scrolled: [String] = []
        for direction in ["down", "up", "right", "left"] {
            _ = await call(.scroll, ["x": 300, "y": 200, "direction": .string(direction), "amount": 4])
            scrolled.append("\(direction) \(wheel(.scrollWheelEventDeltaAxis1)) \(wheel(.scrollWheelEventDeltaAxis2))")
        }
        check("scrolling turns the wheel the right way", scrolled == ["down -12 0", "up 12 0", "right 0 -12", "left 0 12"],
              otherwise: scrolled.joined(separator: ", "))

        // Typing.
        let sample = "Héllo, wörld! 👋🏽 “quotes” — 2 €\nnext\tone"
        reply = await call(.typeText, ["text": .string(sample), "press_enter": true])
        check("text is typed exactly as written, then Return", Self.typed(events) == sample + "\n", otherwise: Self.typed(events))
        check("typing never carries a modifier key", events.allSatisfy { $0.flags.intersection(anyModifier).isEmpty })
        _ = await call(.pressKey, ["keys": "cmd+a"])
        let shortcut = deeds()
        let letterA = KeyboardLayout.key(for: "a", commandHeld: true)?.keyCode
        check("a shortcut presses the modifier, the key, and lets go of both",
              shortcut.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged]
                && shortcut.map { UInt16($0.getIntegerValueField(.keyboardEventKeycode)) } == [55, letterA, letterA, 55]
                && shortcut[1].flags.intersection(anyModifier) == .maskCommand && shortcut[3].flags.intersection(anyModifier).isEmpty,
              otherwise: shortcut.map { "\($0.type.rawValue):\($0.getIntegerValueField(.keyboardEventKeycode)):\(String($0.flags.rawValue, radix: 16))" }.joined(separator: " "))
        _ = await call(.pressKey, ["keys": "shift+down", "repeat": 3])
        check("a repeated shortcut keeps the modifier held", deeds().map(\.type) == [.flagsChanged] + Array(repeating: [.keyDown, .keyUp], count: 3).flatMap { $0 } + [.flagsChanged],
              otherwise: kinds())
        check("arrow keys carry their own marks too", deeds().filter { $0.type == .keyDown }.allSatisfy { $0.flags.contains([.maskShift, .maskSecondaryFn, .maskNumericPad]) })
        reply = await call(.pressKey, ["keys": "cmd+shift"])
        check("a shortcut without a key is explained", reply.isError && reply.text.contains("only modifier keys") && events.isEmpty, otherwise: reply.text)
        reply = await call(.typeText, ["text": .string(String(repeating: "a", count: ToolRouter.maximumTextLength + 1))])
        check("a text that is far too long is refused", reply.isError && events.isEmpty, otherwise: String(reply.text.prefix(100)))
        _ = await call(.pressKey, ["keys": "G"])
        check("a capital letter by itself is pressed with Shift", deeds().map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged]
                && deeds().dropFirst().first?.flags.intersection(anyModifier) == .maskShift, otherwise: kinds())
        _ = await call(.pressKey, ["keys": "cmd+3"])
        check("⌘3 never turns into the shortcut for a picture of the screen",
              !deeds().isEmpty && deeds().allSatisfy { !$0.flags.contains(.maskShift) }, otherwise: kinds())
        reply = await call(.pressKey, ["keys": "ж"])
        check("a letter this keyboard does not have is refused rather than guessed", reply.isError && reply.text.contains("no key for") && events.isEmpty,
              otherwise: "\(kinds()); \(reply.text)")

        await testWhereKeysEndUp(router, input)
        await testQuestions(router)
        await testSlowPictures(router)

        // Stop, in the middle of things.
        /// `atOnce`: Stop is pressed the moment that many events have been sent, rather
        /// than once the test next looks. A click or drag no longer leaves time between
        /// the pointer arriving and the button going down for the test to look.
        func stopDuring(_ tool: ToolName, _ arguments: JSONValue, after count: Int,
                        atOnce: Bool = false) async -> (reply: ToolReply, sent: Int, later: Int) {
            router.endTurn()
            router.beginTurn(mode: .act)
            _ = await call(.screenshot)
            events = []
            let recording = input.recorder
            if atOnce {
                input.recorder = { event in
                    recording?(event)
                    if events.count == count { router.cancelTurn() }
                }
            }
            defer { input.recorder = recording }
            let running = Task { @MainActor in ToolReply(await router.call(name: tool.rawValue, arguments: arguments)) }
            _ = await waitUntil(5) { events.count >= count }
            router.cancelTurn()
            let reply = await running.value
            let sent = events.count
            await snooze(0.2)
            return (reply, sent, events.count - sent)
        }
        var stop = await stopDuring(.typeText, ["text": .string(String(repeating: "word ", count: 400))], after: 40)
        check("Stop ends typing at once", stop.reply.isError && stop.reply.text.contains("was stopped") && stop.sent < 200 && stop.later == 0,
              otherwise: "\(stop.sent) events, \(stop.later) later; \(stop.reply.text)")
        stop = await stopDuring(.pressKey, ["keys": "cmd+right", "repeat": 50], after: 12)
        check("Stop during a shortcut lets go of the modifier", stop.reply.isError && stop.sent < 60 && stop.later == 0
                && events.last?.type == .flagsChanged && events.last?.flags.intersection(anyModifier).isEmpty == true, otherwise: "\(stop.sent) events")
        let start = place(200, 200)
        stop = await stopDuring(.drag, ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 700], after: 1, atOnce: true)
        check("Stop before a drag begins presses no button", stop.reply.isError && stop.reply.text.contains("was stopped") && deeds().isEmpty,
              otherwise: "\(kinds()); \(stop.reply.text)")
        router.endTurn()
        router.beginTurn(mode: .act)
        _ = await call(.screenshot)
        events = []
        let dragging = Task { @MainActor in ToolReply(await router.call(name: "drag", arguments: ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 700])) }
        _ = await waitUntil(5) { deeds().count >= 4 }
        router.cancelTurn()
        let stoppedDrag = await dragging.value
        check("Stop in the middle of a drag lets go of the button", deeds().first.map { isNear($0.location, start) } == true
                && deeds().last?.type == .leftMouseUp && deeds().count < 14, otherwise: kinds())
        let lastMove = deeds().last { $0.type == .leftMouseDragged }
        check("but only once it is back where it began, so nothing is dropped on the way",
              lastMove.map { isNear($0.location, start) } == true && deeds().last.map { isNear($0.location, start) } == true
                && stoppedDrag.isError && stoppedDrag.text.hasPrefix(ToolRouter.dragTakenBack + ToolRouter.stoppedMessage),
              otherwise: "last move at \(lastMove.map { "\($0.location)" } ?? "none"), let go at \(deeds().last.map { "\($0.location)" } ?? "none"); \(stoppedDrag.text)")
        reply = await call(.click, ["x": 300, "y": 200])
        check("after Stop nothing more is done", reply.isError && reply.text.contains("was stopped") && events.isEmpty, otherwise: reply.text)
        router.endTurn()
        reply = await call(.click, ["x": 300, "y": 200])
        check("nor once the request is over", reply.isError && events.isEmpty, otherwise: reply.text)

        // "Show me how".
        router.beginTurn(mode: .guide)
        _ = await call(.screenshot)
        var refused: [String] = []
        let attempts: [(ToolName, JSONValue)] = [
            (.click, ["x": 1, "y": 1]), (.drag, ["from_x": 1, "from_y": 1, "to_x": 9, "to_y": 9]), (.moveMouse, ["x": 1, "y": 1]),
            (.scroll, ["x": 1, "y": 1, "direction": "down"]), (.typeText, ["text": "a"]), (.pressKey, ["keys": "a"]), (.chooseMenu, ["path": ["File", "New"]]),
            (.openApp, ["name": "Finder"]), (.openURL, ["url": "https://example.com"]),
        ]
        for (tool, arguments) in attempts {
            reply = await call(tool, arguments)
            if reply.isError, reply.text.contains("Show me how"), events.isEmpty { refused.append(tool.rawValue) }
        }
        check("in “Show me how” Claude cannot touch anything", refused.count == attempts.count, otherwise: refused.joined(separator: ", "))
        router.endTurn()
    }

    /// The user takes over another app, or clicks somewhere, while Claude types.
    private func testWhereKeysEndUp(_ router: ToolRouter, _ input: InputController) async {
        var focus = KeyboardFocus(app: 100, clicks: 7)
        var keys: [CGEvent] = []
        var change: (after: Int, what: () -> Void)?
        let recorder = input.recorder
        let formerFocus = router.keyboardFocus
        router.keyboardFocus = { focus }
        input.recorder = { event in
            guard event.type == .keyDown else { return }
            if let copy = event.copy() { keys.append(copy) }
            if let wanted = change, keys.count == wanted.after {
                change = nil
                wanted.what()
            }
        }
        defer {
            input.recorder = recorder
            router.keyboardFocus = formerFocus
        }
        func type(_ text: String, enter: Bool = false, after count: Int, _ what: @escaping () -> Void) async -> ToolReply {
            focus = KeyboardFocus(app: 100, clicks: 7)
            keys = []
            change = (count, what)
            return ToolReply(await router.call(name: "type_text", arguments: ["text": .string(text), "press_enter": .bool(enter)]))
        }
        let text = String(repeating: "Dear Dana, ", count: 40)

        var reply = await type(text, after: 25) { focus.app = 200 }
        check("typing does not follow the user into another app", keys.count == 25 && !reply.isError && reply.hasPicture
                && reply.text.hasPrefix("Typing ended after 25 of 440 characters: another app came to the front"), otherwise: "\(keys.count) keys; \(reply.text)")
        reply = await type(text, after: 30) { focus.clicks += 1 }
        check("nor into another field the user clicks", keys.count == 30 && reply.text.hasPrefix("Typing ended after 30 of 440"), otherwise: reply.text)
        // As the app itself counts the user's clicks.
        router.keyboardFocus = formerFocus
        reply = await type(text, after: 30) { input.mouse.pressed(.chat) }
        check("a click on the bar does not disturb it", keys.count == 440 && reply.text.hasPrefix("Typed the text."), otherwise: "\(keys.count) keys; \(reply.text)")
        for (place, target) in [("in another app", MousePresses.Target.elsewhere(window: 7)), ("on another of Wingsuit's windows", .wingsuit)] {
            reply = await type(text, after: 30) { input.mouse.pressed(target) }
            check("a click \(place) ends it", keys.count == 30 && reply.text.hasPrefix("Typing ended after 30 of 440"), otherwise: "\(keys.count) keys; \(reply.text)")
        }
        router.keyboardFocus = { focus }
        reply = await type("ls", enter: true, after: 2) { focus.app = 200 }
        check("Return is not pressed in another app either", keys.count == 2 && reply.text.hasPrefix("The text was typed, but Return was not pressed"),
              otherwise: "\(keys.count) keys; \(reply.text)")

        keys = []
        focus = KeyboardFocus(app: 100, clicks: 7)
        change = (4, { focus.app = 200 })
        reply = ToolReply(await router.call(name: "press_key", arguments: ["keys": "down", "repeat": 20]))
        check("a repeated key stops there as well", keys.count == 4 && reply.text.hasPrefix("Pressed ↓ 4 of 20 times"), otherwise: "\(keys.count) keys; \(reply.text)")
        keys = []
        change = (2, { focus.app = 300 })
        reply = ToolReply(await router.call(name: "press_key", arguments: ["keys": "cmd+tab", "repeat": 3]))
        check("a shortcut may change what is in front", keys.count == 3 && reply.text.hasPrefix("Pressed ⌘⇥ 3 times."), otherwise: "\(keys.count) keys; \(reply.text)")

        // The Mac is locked while Claude types.
        var away: [Absence] = []
        var isLocked = false
        router.absence = { isLocked ? .locked : nil }
        router.onAway = { away.append($0) }
        reply = await type(text, after: 12) { isLocked = true }
        check("not one more key is typed once the Mac is locked", keys.count == 12 && reply.isError && reply.text.contains("was stopped")
                && away.first == .locked, otherwise: "\(keys.count) keys; \(reply.text)")
        router.endTurn()
        router.beginTurn(mode: .act)
        away = []
        keys = []
        reply = ToolReply(await router.call(name: "press_key", arguments: ["keys": "a"]))
        check("nothing at all is done while it is locked", keys.isEmpty && reply.isError && away == [.locked], otherwise: reply.text)
        router.absence = { PresenceWatcher.current() }
        router.onAway = { _ in }

        // Quitting in the middle of something.
        router.endTurn()
        router.beginTurn(mode: .act)
        _ = await router.call(name: "screenshot", arguments: [:])
        for (tool, arguments) in [("drag", ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 700] as JSONValue),
                                  ("press_key", ["keys": "cmd+shift+right", "repeat": 50])] {
            var down = Set<Int64>()    // the button counts as key 999
            var steps = 0
            input.recorder = { event in
                steps += 1
                let key = event.getIntegerValueField(.keyboardEventKeycode)
                switch event.type {
                case .leftMouseDown: down.insert(999)
                case .leftMouseUp: down.remove(999)
                case .keyDown: down.insert(key)
                case .keyUp: down.remove(key)
                case .flagsChanged: if down.contains(key) { down.remove(key) } else { down.insert(key) }
                default: break
                }
            }
            let running = Task { @MainActor in await router.call(name: tool, arguments: arguments) }
            _ = await waitUntil(5) { !down.isEmpty && steps > 10 }
            let held = down
            input.releaseEverything()
            check("quitting during a \(tool == "drag" ? "drag" : "shortcut") leaves nothing pressed", !held.isEmpty && down.isEmpty,
                  "\(held.count) held before, \(down.count) after")
            router.cancelTurn()
            _ = await running.value
            router.endTurn()
            router.beginTurn(mode: .act)
            _ = await router.call(name: "screenshot", arguments: [:])
        }
    }

    /// What Claude may do after asking for the user's OK.
    private func testQuestions(_ router: ToolRouter) async {
        var answer = ApprovalAnswer.allowed
        let asker = router.requestApproval
        router.requestApproval = { _ in answer }
        defer { router.requestApproval = asker }
        func ask() async -> ToolReply { ToolReply(await router.call(name: "request_approval", arguments: ["action": "Send it"])) }
        func click(_ useID: String? = nil) async -> ToolReply {
            ToolReply(await router.call(name: "click", arguments: ["x": 300, "y": 200], useID: useID))
        }

        router.endTurn()
        router.beginTurn(mode: .act)
        var reply = await ask()
        check("after an OK, Claude sees how the screen looks now", reply.hasPicture && !reply.isError
                && reply.text.hasPrefix("APPROVED. The user allowed exactly this: “Send it”. The screen now"), otherwise: reply.text)
        reply = await click()
        check("and goes on from there", !reply.isError && reply.text.hasPrefix("Clicked."), otherwise: reply.text)
        router.noteAction("along", sentWithQuestion: true)
        router.noteAction("after", sentWithQuestion: false)
        reply = await click("along")
        check("an action sent along with the question is not carried out", reply.isError && reply.text.contains("before the user had answered"), otherwise: reply.text)
        reply = await click("after")
        check("the same action sent afterwards is", !reply.isError, otherwise: reply.text)
        let early = Task { @MainActor in await click("announced late") }
        await snooze(0.2)
        router.noteAction("announced late", sentWithQuestion: true)
        reply = await early.value
        check("it does not matter whether the call or its announcement comes first", reply.isError && reply.text.contains("before the user had answered"), otherwise: reply.text)
        let asked = Date()
        reply = await click("never announced")
        check("an action that is never announced is held up for a second at most", !reply.isError && Date().timeIntervalSince(asked) < 3, otherwise: reply.text)
        router.noteAction("stopped", sentWithQuestion: false)
        let waiting = Task { @MainActor in await click("waits") }
        await snooze(0.1)
        router.cancelTurn()
        reply = await waiting.value
        check("Stop counts during that second", reply.isError && reply.text.contains("was stopped"), otherwise: reply.text)
        router.endTurn()
        router.beginTurn(mode: .act)
        _ = await router.call(name: "screenshot", arguments: [:])

        for (refusal, name) in [(ApprovalAnswer.denied, "a no"), (.noAnswer, "no answer")] {
            answer = refusal
            _ = await ask()
            reply = await click()
            let looks = ToolReply(await router.call(name: "screenshot", arguments: [:]))
            check("after \(name), nothing more is done", reply.isError && reply.text.contains("has not allowed something") && !looks.isError, otherwise: reply.text)
            answer = .allowed
            _ = await ask()
            reply = await click()
            check("unless the user agrees to something else", !reply.isError, otherwise: reply.text)
            answer = refusal
            _ = await ask()
            router.endTurn()
            router.beginTurn(mode: .act)
            _ = await router.call(name: "screenshot", arguments: [:])
            reply = await click()
            check("or asks for something new", !reply.isError, otherwise: reply.text)
        }
    }

    /// macOS takes far too long to deliver a picture of the screen.
    private func testSlowPictures(_ router: ToolRouter) async {
        let capturer = router.capturer
        capturer.delayForTesting = 60
        capturer.timeLimit = 0.6
        defer {
            capturer.delayForTesting = 0
            capturer.timeLimit = 10
        }
        var asked = Date()
        var reply = ToolReply(await router.call(name: "screenshot", arguments: [:]))
        check("a picture that never comes is not waited for", reply.isError && reply.text.contains("did not deliver a picture in time")
                && Date().timeIntervalSince(asked) < 3, otherwise: reply.text)
        capturer.timeLimit = 30
        asked = Date()
        let running = Task { @MainActor in ToolReply(await router.call(name: "screenshot", arguments: [:])) }
        await snooze(0.2)
        router.cancelTurn()
        reply = await running.value
        check("Stop does not wait for it either", reply.isError && reply.text.contains("was stopped") && Date().timeIntervalSince(asked) < 2, otherwise: reply.text)
        router.endTurn()
        router.beginTurn(mode: .act)
    }

    /// The text a series of key events types.
    private static func typed(_ events: [CGEvent]) -> String {
        var text = ""
        for event in events where event.type == .keyDown {
            switch UInt16(event.getIntegerValueField(.keyboardEventKeycode)) {
            case NamedKey.returnKey.keyCode: text += "\n"
            case NamedKey.tab.keyCode: text += "\t"
            default:
                var length = 0
                var units = [UniChar](repeating: 0, count: 64)
                event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
                text += String(utf16CodeUnits: units, count: length)
            }
        }
        return text
    }
}

// MARK: - For real

/// Something to click and drag on. It remembers what happened to it.
@MainActor
private final class PracticePad: NSView {
    struct Record {
        var type: NSEvent.EventType
        var point: CGPoint
        var clicks: Int
        var flags: NSEvent.ModifierFlags
        var isOwn: Bool
    }
    var records: [Record] = []

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
    }

    private func note(_ event: NSEvent) {
        records.append(Record(type: event.type, point: convert(event.locationInWindow, from: nil), clicks: event.clickCount,
                              flags: event.modifierFlags.intersection([.command, .shift, .option, .control]),
                              isOwn: InputController.isSynthetic(event)))
    }
    override func mouseDown(with event: NSEvent) { note(event) }
    override func mouseDragged(with event: NSEvent) { note(event) }
    override func mouseUp(with event: NSEvent) { note(event) }
    override func rightMouseDown(with event: NSEvent) { note(event) }
    override func rightMouseUp(with event: NSEvent) { note(event) }
    override func otherMouseDown(with event: NSEvent) { note(event) }
    override func otherMouseUp(with event: NSEvent) { note(event) }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class PracticeWindow: NSWindow {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 0.85, green: 0.10, blue: 0.10, alpha: 1), NSColor(srgbRed: 0.10, green: 0.65, blue: 0.20, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.25, blue: 0.85, alpha: 1), NSColor(srgbRed: 0.95, green: 0.80, blue: 0.10, alpha: 1),
    ]

    let patches: [NSBox]
    let pad = PracticePad(frame: NSRect(x: 110, y: 250, width: 500, height: 200))
    let editor: NSTextView
    let scroller = NSScrollView(frame: NSRect(x: 390, y: 60, width: 220, height: 170))

    init(on screen: NSScreen) {
        let size = NSSize(width: 720, height: 480)
        let frame = screen.visibleFrame
        let editorScroll = NSTextView.scrollablePlainDocumentContentTextView()
        editorScroll.frame = NSRect(x: 110, y: 60, width: 260, height: 170)
        editor = editorScroll.documentView as! NSTextView
        patches = Self.colors.map { color in
            let box = NSBox()
            box.boxType = .custom
            box.borderWidth = 0
            box.fillColor = color
            return box
        }
        super.init(contentRect: NSRect(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded(),
                                       width: size.width, height: size.height),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = "Wingsuit is testing itself – please don't touch the mouse for a moment"
        level = .floating
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)

        let corners = [CGPoint(x: 10, y: 410), CGPoint(x: 630, y: 410), CGPoint(x: 10, y: 10), CGPoint(x: 630, y: 10)]
        for (box, corner) in zip(patches, corners) {
            box.frame = NSRect(x: corner.x, y: corner.y, width: 80, height: 60)
            contentView?.addSubview(box)
        }
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: 3000, height: 3000))
        scroller.documentView = content
        scroller.hasVerticalScroller = true
        scroller.hasHorizontalScroller = true
        scroller.borderType = .lineBorder

        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.inlinePredictionType = .no
        contentView?.addSubview(pad)
        contentView?.addSubview(editorScroll)
        contentView?.addSubview(scroller)
    }

    /// The marks on every key that went down here.
    var keyMarks: [NSEvent.ModifierFlags] = []

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { keyMarks.append(event.modifierFlags) }
        super.sendEvent(event)
    }

    /// The test has no Edit menu, so ⌘A is looked after here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "a" {
            editor.selectAll(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: For the rehearsal in safe mode, where nothing is sent or captured

    /// Hands over an event the way macOS would.
    func deliver(_ event: CGEvent) {
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)).intersection(.deviceIndependentFlagsMask)
        let now = ProcessInfo.processInfo.systemUptime
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp:
            let place = convertPoint(fromScreen: Displays.appKitRect(fromGlobal: CGRect(origin: event.location, size: .zero)).origin)
            guard let type = NSEvent.EventType(rawValue: UInt(event.type.rawValue)),
                  let made = NSEvent.mouseEvent(with: type, location: place, modifierFlags: flags, timestamp: now,
                                                windowNumber: windowNumber, context: nil, eventNumber: 0,
                                                clickCount: Int(event.getIntegerValueField(.mouseEventClickState)), pressure: 1) else { return }
            NSApp.postEvent(made, atStart: false)
        case .scrollWheel:
            if let made = NSEvent(cgEvent: event) { scroller.scrollWheel(with: made) }
        case .keyDown:
            guard let typed = NSEvent(cgEvent: event),
                  let made = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: now, windowNumber: windowNumber,
                                              context: nil, characters: typed.characters ?? "",
                                              charactersIgnoringModifiers: typed.charactersIgnoringModifiers ?? "",
                                              isARepeat: false, keyCode: typed.keyCode) else { return }
            if flags.contains(.command), performKeyEquivalent(with: made) { return }
            sendEvent(made)
        default:
            break
        }
    }

    /// A picture of a screen with nothing but this window on it.
    func pictureOfScreen() -> CGImage? {
        guard let view = contentView, let screen, let drawing = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: drawing)
        let bounds = Displays.bounds(screen.displayID)
        let size = ImageSizing.screenshotSize(width: Int(bounds.width * screen.backingScaleFactor), height: Int(bounds.height * screen.backingScaleFactor))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let image = drawing.cgImage,
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let across = CGFloat(size.width) / bounds.width, up = CGFloat(size.height) / bounds.height
        let place = convertToScreen(view.convert(view.bounds, to: nil))
        context.draw(image, in: CGRect(x: place.minX * across, y: place.minY * up, width: place.width * across, height: place.height * up))
        return context.makeImage()
    }

    /// A point in one of the views, in global points.
    func globalPoint(_ point: CGPoint, in view: NSView) -> CGPoint {
        Displays.globalPoint(fromAppKit: convertPoint(toScreen: view.convert(point, to: nil)))
    }

    func center(of view: NSView) -> CGPoint {
        globalPoint(CGPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
    }
}

extension SelfTest {
    /// Looks at the real screen, and moves the real pointer and keys, but only
    /// inside a window that the test opens for itself.
    ///
    /// In safe mode this is a rehearsal: the same steps, but what would have been
    /// sent goes straight to the window. macOS ties its permissions to one exact
    /// build, so the test itself had better be right before it is needed.
    func testScreenAndInput(rehearsal: Bool) async {
        guard rehearsal != usesPermissions else {
            if !rehearsal { skip("the real screen, mouse and keyboard", "not asked for (pass --with-permissions)") }
            return
        }
        guard rehearsal || (ScreenCapturer.hasPermission && InputController.hasPermission) else {
            skip("the real screen, mouse and keyboard",
                 "macOS has not allowed it yet (screen: \(ScreenCapturer.hasPermission), control: \(InputController.hasPermission))")
            return
        }
        guard let screen = NSScreen.screens.first else { return }

        let previousApp = NSWorkspace.shared.frontmostApplication
        let overlay = OverlayController()
        let capturer = ScreenCapturer()
        capturer.excludedWindowNumbers = { [overlay.windowNumber].compactMap { $0 } }
        let input = InputController()
        let pointerBefore = input.pointerLocation()
        let router = ToolRouter(capturer: capturer, input: input, overlay: overlay)

        let window = PracticeWindow(on: screen)
        if rehearsal {
            window.orderFrontRegardless()
            input.recorder = { [weak window] in window?.deliver($0) }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        await snooze(0.8)
        if rehearsal { capturer.pictureForTesting = window.pictureOfScreen() }
        defer {
            router.endTurn()
            window.orderOut(nil)
            if !rehearsal {
                CGWarpMouseCursorPosition(pointerBefore)
                previousApp?.activate()
            }
        }

        await testCapture(window, capturer, overlay)

        router.beginTurn(mode: .act)
        let first = ToolReply(await router.call(name: "screenshot", arguments: [:]))
        guard let mapping = router.lastMapping, first.hasPicture else {
            check("a screenshot through the tool", false, first.text)
            return
        }
        /// Coordinates of a global point in the latest picture, as Claude would give them.
        func picture(_ point: CGPoint) -> [String: JSONValue] {
            let place = mapping.imagePoint(screenX: Double(point.x), screenY: Double(point.y))
            return ["x": .int(Int(place.x.rounded())), "y": .int(Int(place.y.rounded()))]
        }
        func call(_ tool: ToolName, _ arguments: [String: JSONValue]) async -> ToolReply {
            ToolReply(await router.call(name: tool.rawValue, arguments: .object(arguments)))
        }
        await testMouse(window, input, picture: picture, call: call)
        await testKeyboard(window, router, picture: picture, call: call)
        if rehearsal { return }
        await testShortcutReachesApp(call: call)

        if let recognizer = SFSpeechRecognizer() {
            info("speech recognition", "\(recognizer.locale.identifier), available: \(recognizer.isAvailable), "
                    + "without the internet: \(recognizer.supportsOnDeviceRecognition)")
        }
    }

    private func testCapture(_ window: PracticeWindow, _ capturer: ScreenCapturer, _ overlay: OverlayController) async {
        func describe(_ shot: Screenshot, _ patch: NSBox) -> (seen: (red: Int, green: Int, blue: Int), matches: Bool)? {
            let point = window.center(of: patch)
            let place = shot.mapping.imagePoint(screenX: Double(point.x), screenY: Double(point.y))
            guard let seen = shot.color(atImageX: Int(place.x), imageY: Int(place.y)),
                  let wanted = patch.fillColor.usingColorSpace(.sRGB) else { return nil }
            let off = [abs(Double(seen.red) - Double(wanted.redComponent) * 255), abs(Double(seen.green) - Double(wanted.greenComponent) * 255),
                       abs(Double(seen.blue) - Double(wanted.blueComponent) * 255)].max() ?? 255
            return (seen, off < 30)
        }

        let started = Date()
        let shot: Screenshot
        do {
            shot = try await capturer.capture()
        } catch {
            check("a picture of the screen", false, "\(error)")
            return
        }
        let took = Date().timeIntervalSince(started)
        let scale = window.screen?.backingScaleFactor ?? 1
        let bounds = Displays.bounds(CGMainDisplayID())
        let wanted = ImageSizing.screenshotSize(width: Int(bounds.width * scale), height: Int(bounds.height * scale))
        check("a picture of the screen, in the size Claude reads without shrinking it",
              shot.image.width == wanted.width && shot.image.height == wanted.height,
              String(format: "%d×%d, %.2f s, %d KB", shot.image.width, shot.image.height, took, (shot.jpegData()?.count ?? 0) / 1024))
        let seen = window.patches.map { describe(shot, $0) }
        check("things are where they should be in it, in the right colours", seen.allSatisfy { $0?.matches == true },
              seen.map { $0.map { "\($0.seen.red),\($0.seen.green),\($0.seen.blue)" } ?? "?" }.joined(separator: " | "))

        if SafeMode.isOn { return }    // a rehearsal's picture never has the circles in it

        // Something of the app's own on top of the first patch.
        let point = window.center(of: window.patches[0])
        overlay.showHighlights((0..<3).map { HighlightItem(point: CGPoint(x: point.x + CGFloat($0) * 4 - 4, y: point.y - 30), label: "Practice") })
        await snooze(0.8)
        if let hidden = try? await capturer.capture() {
            check("circles are left out of the pictures", describe(hidden, window.patches[0])?.matches == true && Self.differences(shot, hidden, near: point) < 12,
                  "\(Self.differences(shot, hidden, near: point)) of 441 pixels differ")
        }
        let exclusion = capturer.excludedWindowNumbers
        capturer.excludedWindowNumbers = { [] }
        if let shown = try? await capturer.capture() {
            check("(they would be there otherwise)", Self.differences(shot, shown, near: point) > 40,
                  "\(Self.differences(shot, shown, near: point)) of 441 pixels differ")
        }
        capturer.excludedWindowNumbers = exclusion
        overlay.clearHighlights()
    }

    /// How many of the 21×21 pixels around a point on the screen differ clearly between two pictures.
    private static func differences(_ first: Screenshot, _ second: Screenshot, near point: CGPoint) -> Int {
        let place = first.mapping.imagePoint(screenX: Double(point.x), screenY: Double(point.y))
        var count = 0
        for dx in -10...10 {
            for dy in -10...10 {
                guard let a = first.color(atImageX: Int(place.x) + dx, imageY: Int(place.y) + dy),
                      let b = second.color(atImageX: Int(place.x) + dx, imageY: Int(place.y) + dy) else { continue }
                if abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue) > 60 { count += 1 }
            }
        }
        return count
    }

    private func testMouse(_ window: PracticeWindow, _ input: InputController, picture: (CGPoint) -> [String: JSONValue],
                           call: @escaping (ToolName, [String: JSONValue]) async -> ToolReply) async {
        // Where whoever runs the test has the pointer. It is theirs again after every action.
        let home = input.pointerLocation()
        if SafeMode.isOn { input.pointerForTesting = home }    // a rehearsal leaves the real one alone
        func pointerIsHome() async -> Bool {
            _ = await waitUntil(1) { !input.lending.isOut }
            return isNear(input.pointerLocation(), home, within: 1.6)
        }
        let pad = window.pad
        let spot = CGPoint(x: 120, y: 80)
        let there = picture(window.globalPoint(spot, in: pad))
        func records(until count: Int) async -> [PracticePad.Record] {
            _ = await waitUntil(2) { pad.records.count >= count }
            return pad.records
        }

        var reply = await call(.click, there)
        var seen = await records(until: 2)
        check("a click arrives where it was aimed", seen.map(\.type) == [.leftMouseDown, .leftMouseUp] && seen.allSatisfy { isNear($0.point, spot, within: 1.6) },
              seen.map { "\($0.type.rawValue) at \(Int($0.point.x)),\(Int($0.point.y))" }.joined(separator: " | ") + (reply.isError ? reply.text : ""))
        if !SafeMode.isOn {
            check("and is known to be the app's own", seen.allSatisfy(\.isOwn) && !seen.isEmpty)
            check("the practice window has the keyboard", window.isKeyWindow && NSApp.isActive)
        }
        var isHome = await pointerIsHome()
        check("and the pointer is back where it was, and shows", isHome && !input.lending.cloak.isHidden,
              otherwise: "\(input.pointerLocation()), from \(home)")

        pad.records = []
        _ = await call(.click, there.merging(["clicks": 2]) { $1 })
        seen = await records(until: 4)
        check("a double-click arrives as one", seen.map(\.clicks) == [1, 1, 2, 2], otherwise: "\(seen.map(\.clicks))")
        pad.records = []
        _ = await call(.click, there.merging(["button": "right"]) { $1 })
        seen = await records(until: 2)
        check("a right-click", seen.map(\.type) == [.rightMouseDown, .rightMouseUp], otherwise: "\(seen.map(\.type.rawValue))")
        pad.records = []
        _ = await call(.click, there.merging(["modifiers": ["cmd", "shift"]]) { $1 })
        seen = await records(until: 2)
        check("a click with ⇧⌘ held", !seen.isEmpty && seen.allSatisfy { $0.flags == [.command, .shift] }, otherwise: "\(seen.map(\.flags.rawValue))")
        let stuck = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        check("no modifier key stays down", stuck.isEmpty, otherwise: String(stuck.rawValue, radix: 16))

        pad.records = []
        let end = CGPoint(x: 400, y: 150)
        let from = there, to = picture(window.globalPoint(end, in: pad))
        reply = await call(.drag, ["from_x": from["x"]!, "from_y": from["y"]!, "to_x": to["x"]!, "to_y": to["y"]!])
        _ = await waitUntil(2) { pad.records.last?.type == .leftMouseUp }
        seen = pad.records
        check("a drag from one place to another", seen.first?.type == .leftMouseDown && seen.last?.type == .leftMouseUp && seen.count > 4
                && isNear(seen.first?.point ?? .zero, spot, within: 1.6) && isNear(seen.last?.point ?? .zero, end, within: 1.6),
              "\(seen.count) events" + (reply.isError ? reply.text : ""))
        isHome = await pointerIsHome()
        check("after that too the pointer is back where it was", isHome, otherwise: "\(input.pointerLocation()), from \(home)")

        // It rests there until its picture is taken, and goes back.
        let patch = window.center(of: window.patches[1])
        let onPatch = picture(patch)
        let moving = Task { @MainActor in await call(.moveMouse, onPatch) }
        let rests = await waitUntil(0.1) { input.lending.isHeld && isNear(input.pointerLocation(), patch, within: 1.6) }
        _ = await moving.value
        isHome = await pointerIsHome()
        check("moving the pointer, and back", rests && isHome && !input.lending.cloak.isHidden,
              otherwise: "rested there: \(rests), now \(input.pointerLocation()), from \(home)")

        // Which way things scroll.
        let scroller = window.scroller
        let middle = picture(window.center(of: scroller))
        func scroll(_ direction: String) async -> CGPoint {
            _ = await call(.scroll, middle.merging(["direction": .string(direction), "amount": 5]) { $1 })
            await snooze(0.4)
            return scroller.documentVisibleRect.origin
        }
        let top = scroller.documentVisibleRect.origin
        let down = await scroll("down")
        check("scrolling down shows what is further down", down.y > top.y + 40, "\(Int(down.y - top.y)) points for 5 notches")
        let up = await scroll("up")
        check("and up goes back", up.y < down.y - 40, otherwise: "\(Int(up.y))")
        let right = await scroll("right")
        check("scrolling right shows what is further right", right.x > up.x + 40, "\(Int(right.x - up.x)) points")
        let left = await scroll("left")
        check("and left goes back", left.x < right.x - 40, otherwise: "\(Int(left.x))")
    }

    private func testKeyboard(_ window: PracticeWindow, _ router: ToolRouter, picture: (CGPoint) -> [String: JSONValue],
                              call: @escaping (ToolName, [String: JSONValue]) async -> ToolReply) async {
        let editor = window.editor
        _ = await call(.click, picture(window.center(of: editor)))
        guard await waitUntil(2, { window.firstResponder === editor && (window.isKeyWindow || SafeMode.isOn) }) else {
            check("clicking a text field puts the cursor in it", false)
            return
        }
        check("clicking a text field puts the cursor in it", true)

        let sample = "Héllo, wörld! 👋🏽 “quotes” — 2 €\nSecond line\twith a tab"
        _ = await call(.typeText, ["text": .string(sample)])
        _ = await waitUntil(3) { editor.string == sample }
        check("text arrives exactly as written", editor.string == sample, otherwise: editor.string)
        window.keyMarks = []
        _ = await call(.pressKey, ["keys": "left", "repeat": 3])
        let length = (sample as NSString).length
        check("arrow keys move the cursor", editor.selectedRange() == NSRange(location: length - 3, length: 0), otherwise: "\(editor.selectedRange()) of \(length)")
        check("and carry the marks of a real arrow key", window.keyMarks.count == 3 && window.keyMarks.allSatisfy { $0.contains([.function, .numericPad]) },
              otherwise: "\(window.keyMarks.map(\.rawValue))")
        _ = await call(.pressKey, ["keys": "shift+left", "repeat": 2])
        check("⇧← selects", editor.selectedRange().length == 2, otherwise: "\(editor.selectedRange())")
        _ = await call(.pressKey, ["keys": "cmd+a"])
        check("⌘A selects everything", editor.selectedRange() == NSRange(location: 0, length: length), otherwise: "\(editor.selectedRange())")
        _ = await call(.typeText, ["text": "Replaced", "press_enter": true])
        _ = await waitUntil(2) { editor.string == "Replaced\n" }
        check("typing replaces what is selected", editor.string == "Replaced\n", otherwise: editor.string)
        let stuck = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        check("no key stays down after a shortcut", stuck.isEmpty, otherwise: String(stuck.rawValue, radix: 16))

        // Stop.
        editor.string = ""
        let typing = Task { @MainActor in await call(.typeText, ["text": .string(String(repeating: "word ", count: 600))]) }
        _ = await waitUntil(3) { editor.string.count > 30 }
        router.cancelTurn()
        let reply = await typing.value
        await snooze(0.3)
        let count = editor.string.count
        await snooze(0.5)
        check("Stop ends typing at once", reply.isError && reply.text.contains("was stopped") && count < 1500 && editor.string.count == count,
              "\(count) of 3000 characters")
        router.endTurn()
        router.beginTurn(mode: .act)
    }

    /// An unusual shortcut is registered for a moment, and pressed.
    private func testShortcutReachesApp(call: (ToolName, [String: JSONValue]) async -> ToolReply) async {
        let center = HotKeyCenter()
        var pressed = 0
        var released = 0
        center.onPressed = { pressed += 1 }
        center.onReleased = { released += 1 }
        let unusual = HotKeyChoice(keyCode: UInt32(NamedKey.f12.keyCode), modifiers: [.control, .option, .shift, .command])
        guard center.register(unusual) else {
            skip("a shortcut reaches the app from anywhere", "macOS refused the practice shortcut")
            return
        }
        defer { center.unregister() }
        _ = await call(.pressKey, ["keys": "ctrl+alt+shift+cmd+f12"])
        _ = await waitUntil(2) { pressed > 0 && released > 0 }
        check("a shortcut reaches the app from anywhere, going down and coming up", pressed == 1 && released == 1,
              "\(pressed) down, \(released) up")
    }
}
