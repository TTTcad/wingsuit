import AppKit

// How Claude's actions end up on the Mac, for the fixes to them: a drag that is stopped,
// a screen that changes while the user decides, the bar left open to the pointer, keys after a
// click elsewhere, and off-limits apps brought forward some other way. All in safe mode.

/// What a tool call gave back, in short.
private struct ActingReply {
    var text: String
    var isError: Bool
    var hasPicture: Bool

    init(_ result: MCPToolResult) {
        text = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        isError = result.isError
        hasPicture = result.content.contains { if case .image = $0 { return true } else { return false } }
    }
}

private func near(_ a: CGPoint?, _ b: CGPoint) -> Bool {
    guard let a else { return false }
    return hypot(a.x - b.x, a.y - b.y) <= 0.6
}

/// The practice picture with a dark box on it, given in the picture's own pixels from its top-left.
private func withBox(_ base: CGImage, at center: CGPoint, size: CGSize) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(CGRect(x: center.x - size.width / 2, y: CGFloat(base.height) - center.y - size.height / 2,
                        width: size.width, height: size.height))
    return context.makeImage()
}

/// The apps and windows the test pretends are there.
@MainActor
private final class ActingWorld {
    var front: AppIdentity?
    var keys: AppIdentity?
    var running: Set<String> = []
    var windows: [WindowFacts] = []

    var lookup: AppLookup {
        AppLookup(appAtPoint: { _ in nil }, frontmostApp: { [unowned self] in self.front }, keyboardApp: { [unowned self] in self.keys },
                  namesOf: { _ in [] }, appForURL: { _ in nil }, isInstalled: { _ in false }, name: { _ in nil },
                  icon: { _ in nil }, runningApps: { [] },
                  anyRunning: { [unowned self] list in list.contains { self.running.contains($0) } },
                  chooseApp: { done in done(nil) }, windowsInFront: { [unowned self] in self.windows })
    }
}

/// A router of its own, with everything it would send written down instead.
@MainActor
private final class ActingRig {
    let input = InputController()
    let capturer = ScreenCapturer()
    let overlay = OverlayController()
    let router: ToolRouter
    let practice: CGImage
    var events: [CGEvent] = []
    /// Called with each event, after it is written down.
    var onEvent: (CGEvent) -> Void = { _ in }
    var looks = 0
    /// The picture for each look, by its number from 1. Nil: the practice picture.
    var show: (Int) -> CGImage? = { _ in nil }
    /// Called with each look, before the picture is given.
    var onLook: () -> Void = {}
    var bar = CGRect.null
    var barSteps: [Bool] = []
    var barLetsThrough = false
    var questions: [String] = []
    var answer: (String) async -> ApprovalAnswer = { _ in .allowed }
    var focus = KeyboardFocus(app: 100, clicks: 7)

    init(_ practice: CGImage) {
        self.practice = practice
        router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
        capturer.pictureForTesting = practice
        capturer.nextPictureForTesting = { [unowned self] in
            self.looks += 1
            self.onLook()
            return self.show(self.looks)
        }
        input.recorder = { [unowned self] event in
            if let copy = event.copy() { self.events.append(copy) }
            self.onEvent(event)
        }
        router.isUnderBar = { [unowned self] in self.bar.contains($0) }
        router.setBarPassesClicksThrough = { [unowned self] on in
            self.barSteps.append(on)
            self.barLetsThrough = on
        }
        router.requestApproval = { [unowned self] question in
            self.questions.append(question)
            return await self.answer(question)
        }
        router.keyboardFocus = { [unowned self] in self.focus }
        router.absence = { nil }
    }

    func call(_ name: String, _ arguments: JSONValue = [:], useID: String? = nil) async -> ActingReply {
        events = []
        looks = 0
        barSteps = []
        return ActingReply(await router.call(name: name, arguments: arguments, useID: useID))
    }

    func list(_ actions: JSONValue, useID: String? = nil) async -> ActingReply {
        await call("do_actions", ["actions": actions], useID: useID)
    }

    /// A new request, with a screenshot of the practice picture to aim with.
    func fresh(ask: AskLevel = .standard) async {
        router.endTurn()
        router.beginTurn(mode: .act, ask: ask)
        show = { _ in nil }
        onLook = {}
        onEvent = { _ in }
        _ = await call("screenshot")
    }

    /// Where a spot of the latest screenshot is on the screen.
    func place(_ x: Double, _ y: Double) -> CGPoint {
        guard let mapping = router.lastMapping else { return .zero }
        let point = mapping.screenPoint(imageX: x, imageY: y)
        return CGPoint(x: point.x, y: point.y)
    }

    /// Where a spot of the latest screenshot is in the practice picture.
    func inPicture(_ x: Double, _ y: Double) -> CGPoint {
        guard let mapping = router.lastMapping else { return .zero }
        return CGPoint(x: x * Double(practice.width) / Double(mapping.imageWidth), y: y * Double(practice.height) / Double(mapping.imageHeight))
    }

    func deeds() -> [CGEvent] { events.filter { $0.type != .mouseMoved } }
    func clicks() -> Int { events.filter { $0.type == .leftMouseDown }.count }
    func kinds() -> String { deeds().map { "\($0.type.rawValue)" }.joined(separator: " ") }

    func keysTyped() -> String {
        var text = ""
        for event in events where event.type == .keyDown {
            if UInt16(event.getIntegerValueField(.keyboardEventKeycode)) == NamedKey.returnKey.keyCode {
                text += "⏎"
                continue
            }
            var length = 0
            var units = [UniChar](repeating: 0, count: 16)
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
            text += String(utf16CodeUnits: units, count: length)
        }
        return text
    }
}

extension SelfTest {
    func testActing() async {
        guard SafeMode.isOn, let practice = practicePicture() else {
            skip("how Claude's actions end up", "looked at in safe mode only")
            return
        }
        let lookupBefore = AppLookup.override
        let rig = ActingRig(practice)
        defer {
            rig.router.endTurn()
            rig.overlay.clearHighlights()
            AppLookup.override = lookupBefore
        }
        await testStoppedDrags(rig)
        await testScreenChangedWhileDeciding(rig)
        await testHoverUnderTheBar(rig)
        await testKeysAfterAClickElsewhere(rig)
        await testOffLimitsAppsBroughtForward(rig)
    }

    // MARK: A drag that is stopped

    private func testStoppedDrags(_ rig: ActingRig) async {
        let router = rig.router
        await rig.fresh()
        let start = rig.place(200, 200)
        // The Mac locks while Claude drags: the button is let go where the drag began.
        var locked = false
        router.absence = { locked ? .locked : nil }
        rig.onEvent = { event in
            if event.type == .leftMouseDragged, rig.events.filter({ $0.type == .leftMouseDragged }).count == 4 { locked = true }
        }
        var reply = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 600])
        var deeds = rig.deeds()
        var lastMove = deeds.last { $0.type == .leftMouseDragged }
        check("a drag stopped by the Mac locking goes back to where it began, then lets go there",
              deeds.first?.type == .leftMouseDown && deeds.last?.type == .leftMouseUp && near(deeds.last?.location, start)
                  && near(lastMove?.location, start) && deeds.filter { $0.type == .leftMouseDragged }.count == 5,
              otherwise: "\(rig.kinds()); last move at \(String(describing: lastMove?.location)), let go at \(String(describing: deeds.last?.location)), began at \(start)")
        check("and Claude hears that it was taken back, not that it was done",
              reply.isError && reply.text.hasPrefix(ToolRouter.dragTakenBack + ToolRouter.stoppedMessage), otherwise: reply.text)
        locked = false
        router.absence = { nil }

        // Stop in the middle of a drag in a list.
        await rig.fresh()
        rig.onEvent = { event in
            if event.type == .leftMouseDragged, rig.events.filter({ $0.type == .leftMouseDragged }).count == 6 { router.cancelTurn() }
        }
        reply = await rig.list([["action": "drag", "from_x": 200, "from_y": 200, "to_x": 900, "to_y": 600],
                                ["action": "click", "x": 400, "y": 300]])
        deeds = rig.deeds()
        lastMove = deeds.last { $0.type == .leftMouseDragged }
        check("so does one stopped in a list, and nothing after it is done",
              near(deeds.last?.location, start) && near(lastMove?.location, start) && deeds.last?.type == .leftMouseUp && rig.clicks() == 1
                  && reply.isError && reply.text.hasPrefix("Did 0 of 2. Then: " + ToolRouter.dragTakenBack),
              otherwise: "\(rig.kinds()); \(reply.text)")

        // A drag that isn't stopped still ends where it should.
        await rig.fresh()
        reply = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 900, "to_y": 600])
        check("a drag that isn't stopped lets go where it ends", near(rig.deeds().last?.location, rig.place(900, 600))
                  && reply.text.hasPrefix("Dragged."), otherwise: reply.text)
    }

    // MARK: The screen changes while the user decides

    private func testScreenChangedWhileDeciding(_ rig: ActingRig) async {
        let router = rig.router
        let world = ActingWorld()
        AppLookup.override = world.lookup
        defer { AppLookup.override = nil }
        await rig.fresh(ask: .everyAction)
        let spot = rig.inPicture(300, 200)
        let unit = Double(rig.practice.width) / Double(router.lastMapping?.imageWidth ?? 1)
        guard let moved = withBox(rig.practice, at: spot, size: CGSize(width: 60 * unit, height: 30 * unit)),
              let elsewhere = withBox(rig.practice, at: rig.inPicture(800, 500), size: CGSize(width: 60 * unit, height: 30 * unit)) else {
            check("pictures of a screen that changes", false)
            return
        }
        /// The user takes a while to decide, long enough for two looks, and the screen meanwhile
        /// turns into `then`. Allowed.
        func deciding(_ then: CGImage?, or change: @escaping () -> Void = {}) {
            rig.answer = { _ in
                await snooze(ToolRouter.secondLookAfter + 0.15)
                if let then { rig.show = { _ in then } }
                change()
                return .allowed
            }
        }

        deciding(moved)
        var reply = await rig.call("click", ["x": 300, "y": 200], useID: "moved under")
        check("allowed after the screen changed at the circled spot, nothing is clicked",
              rig.questions.count == 1 && rig.clicks() == 0, otherwise: "\(rig.questions.count) questions; \(rig.kinds())")
        check("Claude gets the screen as it is now instead, to do it again, and it shows as not done",
              !reply.isError && reply.hasPicture && reply.text.hasPrefix(ToolRouter.changedWhileDeciding + " The screen now")
                  && router.didEndEarly("moved under"),
              otherwise: reply.text)
        rig.questions = []
        rig.answer = { _ in .allowed }
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("done again, the user is asked again, and then it is clicked", rig.questions.count == 1 && rig.clicks() == 1
                  && reply.text.hasPrefix("Clicked."), otherwise: "\(rig.questions.count) questions; \(reply.text)")

        // A change far from the spot, or none, doesn't count.
        await rig.fresh(ask: .everyAction)
        deciding(elsewhere)
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("a change elsewhere on the screen doesn't stop it", rig.clicks() == 1 && reply.text.hasPrefix("Clicked."), otherwise: reply.text)

        // A spot that changes by itself, such as a video playing, can't be judged by its look.
        await rig.fresh(ask: .everyAction)
        rig.show = { number in number % 2 == 0 ? moved : nil }
        deciding(nil)
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("nor does a spot that keeps changing by itself, as a video does", rig.clicks() == 1 && reply.text.hasPrefix("Clicked."),
              otherwise: "\(rig.looks) looks; \(reply.text)")

        // Another window comes over the spot, or another app to the front.
        await rig.fresh(ask: .everyAction)
        let target = rig.place(300, 200)
        let frame = CGRect(x: target.x - 200, y: target.y - 100, width: 400, height: 300)
        world.windows = [WindowFacts(windowID: 41, bundleID: nil, appName: "", processID: 4100, frame: frame, layer: 0)]
        deciding(nil) {
            world.windows.insert(WindowFacts(windowID: 42, bundleID: nil, appName: "", processID: 4200, frame: frame, layer: 0), at: 0)
        }
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("allowed after another window came over the spot, nothing is clicked", rig.clicks() == 0
                  && reply.text.hasPrefix(ToolRouter.changedWhileDeciding), otherwise: reply.text)
        world.windows = []
        await rig.fresh(ask: .everyAction)
        world.front = AppIdentity(bundleID: "com.apple.Notes", name: "Notes")
        deciding(nil) { world.front = AppIdentity(bundleID: "com.apple.mail", name: "Mail") }
        reply = await rig.call("scroll", ["x": 300, "y": 200, "direction": "down"])
        check("nor scrolled after another app came to the front", rig.events.filter { $0.type == .scrollWheel }.isEmpty
                  && reply.text.hasPrefix(ToolRouter.changedWhileDeciding), otherwise: reply.text)
        world.front = nil

        // A list asked about as a whole: checked before its first action.
        await rig.fresh(ask: .everyAction)
        rig.questions = []
        deciding(moved)
        reply = await rig.list([["action": "click", "x": 500, "y": 300], ["action": "click", "x": 300, "y": 200],
                                ["action": "type_text", "text": "hi"]], useID: "list moved")
        check("a list is not started once the screen changed at any of its circled spots",
              rig.questions.count == 1 && rig.clicks() == 0 && rig.keysTyped().isEmpty && reply.hasPicture
                  && reply.text.hasPrefix(ToolRouter.changedWhileDeciding) && router.didEndEarly("list moved"),
              otherwise: "\(rig.questions.count) questions; \(rig.kinds()); \(reply.text)")
        rig.answer = { _ in .allowed }
        router.endTurn()
    }

    // MARK: The pointer left to rest under the bar

    private func testHoverUnderTheBar(_ rig: ActingRig) async {
        await rig.fresh()
        let point = rig.place(500, 300)
        rig.bar = CGRect(x: point.x - 40, y: point.y - 40, width: 80, height: 80)
        rig.input.pointerForTesting = rig.place(100, 100)
        defer {
            rig.bar = .null
            rig.input.pointerForTesting = nil
        }
        var letThroughAtLooks: [Bool] = []
        rig.onLook = { letThroughAtLooks.append(rig.barLetsThrough) }

        // Left there, the pointer reaches what is under the bar all along, for a menu or a tip to show.
        var reply = await rig.call("move_mouse", ["x": 500, "y": 300])
        check("moving the pointer under the bar lets it through while the pointer rests there",
              rig.barSteps == [true, false] && letThroughAtLooks.first == true && !reply.isError && reply.hasPicture,
              otherwise: "\(rig.barSteps), let through at the looks: \(letThroughAtLooks); \(reply.text)")

        // The user takes the mouse meanwhile, to press Stop perhaps: the bar takes clicks again at once.
        letThroughAtLooks = []
        let moving = Task { @MainActor in await rig.call("move_mouse", ["x": 500, "y": 300]) }
        await snooze(0.2)
        rig.input.pointerForTesting = rig.place(900, 600)
        reply = await moving.value
        check("but once the user moves the mouse, the bar takes clicks again before the screen is looked at",
              rig.barSteps == [true, false] && !letThroughAtLooks.isEmpty && letThroughAtLooks.allSatisfy { !$0 } && reply.hasPicture,
              otherwise: "\(rig.barSteps), let through at the looks: \(letThroughAtLooks); \(reply.text)")
        rig.onLook = {}
    }

    // MARK: Keys after a click elsewhere

    private func testKeysAfterAClickElsewhere(_ rig: ActingRig) async {
        await rig.fresh()
        let barCenter = rig.place(800, 500)
        rig.bar = CGRect(x: barCenter.x - 40, y: barCenter.y - 40, width: 80, height: 80)
        rig.input.pointerForTesting = rig.place(100, 100)
        // As the app itself counts the user's clicks.
        let formerFocus = rig.router.keyboardFocus
        rig.router.keyboardFocus = { KeyboardFocus(app: 100, clicks: rig.input.mouse.presses.countOffChat) }
        defer {
            rig.bar = .null
            rig.input.pointerForTesting = nil
            rig.router.keyboardFocus = formerFocus
            rig.onEvent = { _ in }
        }
        let steps: JSONValue = [["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 1.2], ["action": "type_text", "text": "b"]]

        // During the wait, the user clicks another conversation in the same app, then heads for the bar.
        rig.onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            Task { @MainActor in
                await snooze(0.5)
                rig.input.pointerForTesting = rig.place(600, 150)
                rig.input.mouse.pressed(.elsewhere(window: nil))
                await snooze(0.35)
                rig.input.pointerForTesting = barCenter
            }
        }
        var reply = await rig.list(steps)
        check("keys are not sent after the user clicked elsewhere in the same app, though the pointer is on the bar by then",
              rig.keysTyped().isEmpty && reply.text.hasPrefix("Did 2 of 3: 1. Clicked. 2. Waited. Then: Not done: another app came to the front"),
              otherwise: "\(rig.keysTyped()); \(reply.text)")

        // A click on the bar itself does no harm.
        rig.onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            Task { @MainActor in
                await snooze(0.5)
                rig.input.pointerForTesting = barCenter
                rig.input.mouse.pressed(.chat)
            }
        }
        reply = await rig.list(steps)
        check("but they are after a click on the bar", rig.keysTyped() == "b" && reply.text.hasPrefix("Did all 3 actions"),
              otherwise: "\(rig.keysTyped()); \(reply.text)")
    }

    // MARK: Off-limits apps that come forward

    private func testOffLimitsAppsBroughtForward(_ rig: ActingRig) async {
        let router = rig.router
        let world = ActingWorld()
        let vault = AppIdentity(bundleID: "test.wingsuit.actingvault", name: "Zyx Vault")
        let notes = AppIdentity(bundleID: "com.apple.Notes", name: "Notes")
        var userInput = 0
        var hidden: [String] = []
        AppLookup.override = world.lookup
        router.offLimitsApps = { [vault.bundleID] }
        router.userInputCount = { userInput }
        router.hideApp = { app in
            hidden.append(app.bundleID)
            if world.front == app { world.front = notes }
            if world.keys == app { world.keys = nil }
            return true
        }
        defer {
            AppLookup.override = nil
            router.offLimitsApps = { [] }
            router.userInputCount = { 0 }
            router.openingRecorder = nil
            rig.onEvent = { _ in }
        }
        func reset() async {
            world.front = notes
            world.keys = nil
            world.running = [notes.bundleID]
            hidden = []
            await rig.fresh()
        }

        // Return in Spotlight opens it.
        await reset()
        rig.onEvent = { event in
            guard event.type == .keyDown else { return }
            world.running.insert(vault.bundleID)
            world.front = vault
        }
        var reply = await rig.call("press_key", ["keys": "return"])
        check("an off-limits app that Claude's keys bring forward is hidden again, and Claude is told",
              hidden == [vault.bundleID] && world.front == notes && reply.isError && reply.text.hasPrefix(OffLimits.hiddenAgain(vault.name)),
              otherwise: "\(hidden); \(reply.text)")

        // The user brings it forward themselves meanwhile.
        await reset()
        rig.onEvent = { event in
            guard event.type == .keyDown else { return }
            userInput += 1
            world.front = vault
        }
        reply = await rig.call("press_key", ["keys": "return"])
        check("but not when the user clicked or pressed a key meanwhile: it may be theirs",
              hidden.isEmpty && world.front == vault && reply.text.hasPrefix(OffLimits.cameForward(vault.name)),
              otherwise: "\(hidden); \(reply.text)")

        // It takes a moment to open, and comes to the front once the action is over.
        await reset()
        rig.onEvent = { event in
            guard event.type == .keyDown else { return }
            world.running.insert(vault.bundleID)
            Task { @MainActor in
                await snooze(0.9)
                world.front = vault
            }
        }
        reply = await rig.call("press_key", ["keys": "return"])
        check("an app the action opened, that takes a moment to come to the front, is waited for and hidden again",
              hidden == [vault.bundleID] && world.front == notes && reply.text.hasPrefix(OffLimits.hiddenAgain(vault.name)),
              otherwise: "\(hidden); \(reply.text)")

        // A list goes no further once it has brought one forward.
        await reset()
        rig.onEvent = { event in
            guard event.type == .keyDown else { return }
            world.running.insert(vault.bundleID)
            world.front = vault
        }
        reply = await rig.list([["action": "press_key", "keys": "return"], ["action": "click", "x": 300, "y": 200],
                                ["action": "type_text", "text": "x"]])
        check("a list that brought an off-limits app forward ends there: what was planned for the app before isn't done",
              rig.clicks() == 0 && rig.keysTyped() == "⏎" && hidden == [vault.bundleID]
                  && reply.text.hasPrefix("Did 1 of 3: 1. Pressed ↩. Then: \(OffLimits.hiddenAgain(vault.name))"),
              otherwise: "\(rig.kinds()); \(hidden); \(reply.text)")

        // It opens only after the action is over, and comes forward before the next.
        await reset()
        rig.onEvent = { _ in }
        reply = await rig.call("press_key", ["keys": "return"])
        world.running.insert(vault.bundleID)
        world.front = vault
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("one that came forward after Claude's last action is hidden again, and the next action isn't done",
              rig.clicks() == 0 && hidden == [vault.bundleID] && reply.isError && reply.text == OffLimits.openedLate(vault.name),
              otherwise: "\(rig.kinds()); \(hidden); \(reply.text)")
        await reset()
        reply = await rig.call("press_key", ["keys": "return"])
        world.running.insert(vault.bundleID)
        world.front = vault
        userInput += 1
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("unless the user did something meanwhile", rig.clicks() == 1 && hidden.isEmpty, otherwise: "\(hidden); \(reply.text)")

        // A web address that a browser hands on to it.
        await reset()
        router.openingRecorder = { _ in
            world.running.insert(vault.bundleID)
            world.front = vault
        }
        reply = await rig.call("open_url", ["url": "https://example.com/join"])
        router.openingRecorder = nil
        check("a web address that opens in an off-limits app, by way of the browser, is hidden again too",
              hidden == [vault.bundleID] && reply.text.hasPrefix(OffLimits.hiddenAgain(vault.name)), otherwise: "\(hidden); \(reply.text)")
        router.endTurn()
    }
}
