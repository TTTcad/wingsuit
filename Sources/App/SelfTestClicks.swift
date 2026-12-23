import AppKit

/// What a tool call gave back, in short.
private struct ClicksReply {
    var text: String
    var isError: Bool
    /// The pictures in it.
    var images: [CGImage]

    init(_ result: MCPToolResult) {
        text = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        isError = result.isError
        images = result.content.compactMap { content -> CGImage? in
            guard case .image(let base64, _) = content, let data = Data(base64Encoded: base64),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }
}

private func close(_ a: CGPoint, _ b: CGPoint) -> Bool {
    hypot(a.x - b.x, a.y - b.y) <= 0.6
}

/// The practice picture with a box of one colour on it, to show the screen changing.
private func picture(_ base: CGImage, box: CGRect?, color: CGColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
    if let box {
        context.setFillColor(color)
        // Measured from the top, like the screenshots.
        context.fill(CGRect(x: box.minX, y: CGFloat(base.height) - box.maxY, width: box.width, height: box.height))
    }
    return context.makeImage()
}

/// The same picture at another size, as a display with another resolution would give.
private func resized(_ base: CGImage, width: Int, height: Int) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
}

extension SelfTest {
    /// Quicker actions: clicks without the pointer travelling first, a picture as soon
    /// as the screen is still, and a few actions in one go with do_actions.
    func testClicks() async {
        guard SafeMode.isOn, let practice = practicePicture() else {
            skip("quicker actions", "looked at in safe mode only")
            return
        }
        // The screen as the test shows it: reacting to a click with a box where it was made,
        // changing again and again, and with a caret blinking.
        let boxes = [CGRect(x: 100, y: 100, width: 220, height: 160), CGRect(x: 420, y: 200, width: 220, height: 160),
                     CGRect(x: 700, y: 360, width: 220, height: 160)]
        let changing = boxes.compactMap { picture(practice, box: $0) }
        let caretBox = CGRect(x: 600, y: 500, width: 2, height: 16)
        let reactedBox = CGRect(x: 760, y: 420, width: 200, height: 120)
        let reacted = picture(practice, box: reactedBox)
        let reactedWithCaret = reacted.flatMap { picture($0, box: caretBox, color: CGColor(gray: 0, alpha: 1)) }
        let smaller = resized(practice, width: practice.width * 7 / 8, height: practice.height * 7 / 8)
        guard changing.count == 3, let reacted, let reactedWithCaret, let smaller else {
            check("pictures of a changing screen", false)
            return
        }

        let input = InputController()
        var events: [(event: CGEvent, at: Date)] = []
        /// Called with each event, after it is written down.
        var onEvent: (CGEvent) -> Void = { _ in }
        let record: (CGEvent) -> Void = { event in
            if let copy = event.copy() { events.append((copy, Date())) }
            onEvent(event)
        }
        input.recorder = record
        let capturer = ScreenCapturer()
        capturer.pictureForTesting = practice
        var looks = 0
        /// The picture for each look, by its number from 1. Nil: the practice picture.
        var show: (Int) -> CGImage? = { _ in nil }
        capturer.nextPictureForTesting = {
            looks += 1
            return show(looks)
        }
        let overlay = OverlayController()
        let router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
        var focus = KeyboardFocus(app: 100, clicks: 7)
        router.keyboardFocus = { focus }
        var bar = CGRect.null
        router.isUnderBar = { bar.contains($0) }
        var barStepsAside: [Bool] = []
        router.setBarPassesClicksThrough = { barStepsAside.append($0) }
        var questions: [String] = []
        var circlesWhileAsked: [Int] = []
        var answer = ApprovalAnswer.allowed
        router.requestApproval = { question in
            questions.append(question)
            circlesWhileAsked.append(overlay.model.highlights.count)
            return answer
        }
        var permissionProblems = 0
        router.onPermissionProblem = { permissionProblems += 1 }
        defer {
            router.endTurn()
            overlay.setControlGlow(false)
            overlay.clearHighlights()
            capturer.displayForTesting = nil
            capturer.delayForTesting = 0
        }

        func call(_ name: String, _ arguments: JSONValue, useID: String? = nil) async -> ClicksReply {
            events = []
            looks = 0
            barStepsAside = []
            return ClicksReply(await router.call(name: name, arguments: arguments, useID: useID))
        }
        func list(_ actions: JSONValue, useID: String? = nil) async -> ClicksReply {
            await call("do_actions", ["actions": actions], useID: useID)
        }
        /// A new screenshot of the practice picture, as the screen before the next action.
        func fresh() async {
            show = { _ in nil }
            _ = await call("screenshot", [:])
        }
        func deeds() -> [CGEvent] { events.map(\.event).filter { $0.type != .mouseMoved } }
        func kinds() -> String { events.map { "\($0.event.type.rawValue)" }.joined(separator: " ") }
        func keysTyped() -> String {
            var text = ""
            for event in events.map(\.event) where event.type == .keyDown {
                switch UInt16(event.getIntegerValueField(.keyboardEventKeycode)) {
                case NamedKey.returnKey.keyCode: text += "⏎"
                case NamedKey.tab.keyCode: text += "⇥"
                default:
                    var length = 0
                    var units = [UniChar](repeating: 0, count: 16)
                    event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
                    text += String(utf16CodeUnits: units, count: length)
                }
            }
            return text
        }
        /// Seconds from the click of a list to its first key.
        func clickToKeys() -> Double {
            guard let up = events.first(where: { $0.event.type == .leftMouseUp }),
                  let key = events.first(where: { $0.event.type == .keyDown }) else { return 99 }
            return key.at.timeIntervalSince(up.at)
        }

        router.beginTurn(mode: .act)
        _ = await call("screenshot", [:])
        guard let mapping = router.lastMapping else {
            check("a screenshot to aim with", false)
            return
        }
        let screen = Displays.bounds(CGMainDisplayID())
        func place(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: screen.minX + x * screen.width / Double(mapping.imageWidth),
                    y: screen.minY + y * screen.height / Double(mapping.imageHeight))
        }
        /// Whether a picture Claude got shows red in the middle of a box.
        func showsBox(_ reply: ClicksReply, _ box: CGRect) -> Bool {
            let seen = reply.images.first.map { Screenshot(image: $0, mapping: mapping, displayID: CGMainDisplayID()) }?
                .color(atImageX: Int(box.midX), imageY: Int(box.midY))
            return seen.map { $0.red > 200 && $0.green < 60 && $0.blue < 60 } == true
        }
        check("screenshots are about two-thirds the size they were",
              ImageSizing.tokens(width: mapping.imageWidth, height: mapping.imageHeight) <= ImageSizing.screenshotTokens
                && mapping.imageWidth < 1200,
              otherwise: "\(mapping.imageWidth)×\(mapping.imageHeight)")

        // MARK: Clicks without the way there

        // As in the app, where the screen glows from the start of a request: the window Claude's cursor is drawn in is
        // up by the first click, which would otherwise be held up while it is made.
        overlay.setControlGlow(true)
        await snooze(0.6)
        var ripplesWhenPressed: Int?
        onEvent = { event in
            if event.type == .leftMouseDown, ripplesWhenPressed == nil { ripplesWhenPressed = overlay.model.ripples.count }
        }
        show = { _ in reacted }    // the app reacts to the click at once
        let clickStarted = Date()
        var reply = await call("click", ["x": 300, "y": 200])
        let clickTook = Date().timeIntervalSince(clickStarted)
        onEvent = { _ in }
        let moves = events.filter { $0.event.type == .mouseMoved }
        let press = events.first { $0.event.type == .leftMouseDown }
        check("a click moves the pointer once, straight to the spot",
              moves.count == 1 && events.first?.event.type == .mouseMoved && moves.first.map { close($0.event.location, place(300, 200)) } == true,
              otherwise: kinds())
        let rest = press.flatMap { press in moves.first.map { press.at.timeIntervalSince($0.at) } } ?? 99
        check("and presses the button straight away", rest < 0.08, String(format: "%.3f s after the pointer arrived; it was at least 0.04 s, after the way there", rest))
        check("the click itself is the same", deeds().map(\.type) == [.leftMouseDown, .leftMouseUp]
                && deeds().allSatisfy { close($0.location, place(300, 200)) }, otherwise: kinds())
        check("its ripple is drawn once the click is made, so it never holds the click up",
              ripplesWhenPressed == 0 && !overlay.model.ripples.isEmpty, otherwise: "\(ripplesWhenPressed.map(String.init) ?? "none") when pressed")
        check("the picture afterwards comes as soon as the screen has reacted and is still", !reply.isError && reply.images.count == 1
                && looks == 2 && clickTook < 0.55 && showsBox(reply, reactedBox),
              String(format: "%d looks, %.2f s in all; the wait alone used to be 0.6 s", looks, clickTook))

        // An app can take a moment to react. Until it does, the screen looks still.
        await fresh()
        var started = Date()
        reply = await call("click", ["x": 300, "y": 200])
        var took = Date().timeIntervalSince(started)
        check("while the screen shows nothing of a click yet, the picture waits, as long as a click always did and no longer",
              !reply.isError && reply.images.count == 1 && took >= SettleRule.pointer.maximum - 0.05 && took < 1.6,
              String(format: "%d looks, %.2f s", looks, took))
        await fresh()
        show = { number in number >= 3 ? reacted : nil }    // the app reacts late
        reply = await call("click", ["x": 300, "y": 200])
        check("so a sheet or a page that shows late is in the picture", !reply.isError && looks == 4 && showsBox(reply, reactedBox),
              otherwise: "\(looks) looks")
        await fresh()

        _ = await call("click", ["x": 300, "y": 200, "clicks": 2])
        let ups = events.filter { $0.event.type == .leftMouseUp }, downs = events.filter { $0.event.type == .leftMouseDown }
        let between = downs.count == 2 && ups.count == 2 ? downs[1].at.timeIntervalSince(ups[0].at) : 99
        check("a double-click is still one, in good time", deeds().map { $0.getIntegerValueField(.mouseEventClickState) } == [1, 1, 2, 2]
                && events.filter { $0.event.type == .mouseMoved }.count == 1 && between < 0.3,
              otherwise: "\(kinds()); \(between) s between")

        _ = await call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        let dragged = deeds()
        let dragTook = (events.last?.at ?? Date()).timeIntervalSince(events.first?.at ?? Date())
        check("a drag goes straight to its start, then moves with the button held, briskly",
              events.filter { $0.event.type == .mouseMoved }.count == 1 && dragged.first?.type == .leftMouseDown
                && dragged.last?.type == .leftMouseUp && dragged.filter { $0.type == .leftMouseDragged }.count >= 8
                && close(dragged.first?.location ?? .zero, place(200, 200)) && close(dragged.last?.location ?? .zero, place(600, 400))
                && dragTook < 0.5,
              String(format: "%d events in %.2f s", events.count, dragTook))
        _ = await call("scroll", ["x": 300, "y": 200, "direction": "down", "amount": 2])
        check("scrolling and moving the pointer go straight there too", events.filter { $0.event.type == .mouseMoved }.count == 1,
              otherwise: kinds())
        started = Date()
        reply = await call("move_mouse", ["x": 500, "y": 300])
        took = Date().timeIntervalSince(started)
        check("moving the pointer is one move", events.count == 1 && events.first.map { close($0.event.location, place(500, 300)) } == true,
              otherwise: kinds())
        check("and a menu or a tip that shows once the pointer rests gets as long as it always did",
              !reply.isError && reply.images.count == 1 && took >= SettleRule.hover.minimum && took < 1.3,
              String(format: "%.2f s", took))

        // A click on something under the bar still gets through it, and only that click.
        bar = CGRect(origin: place(300, 200), size: .zero).insetBy(dx: -20, dy: -20)
        _ = await call("click", ["x": 300, "y": 200])
        check("a click under the bar is let through it", barStepsAside == [true, false], otherwise: "\(barStepsAside)")
        bar = .null

        // MARK: A picture as soon as the screen is still

        await fresh()
        show = { number in changing[min(number, 3) - 1] }
        started = Date()
        reply = await call("click", ["x": 300, "y": 200])
        took = Date().timeIntervalSince(started)
        check("while the screen changes, the picture waits for it to be still", looks == 4 && took < 1.2,
              String(format: "%d looks, %.2f s", looks, took))
        check("and Claude gets the screen as it ended up", showsBox(reply, boxes[2]))

        show = { number in changing[number % 2] }
        started = Date()
        reply = await call("click", ["x": 300, "y": 200])
        took = Date().timeIntervalSince(started)
        check("a screen that never stops changing is waited for no longer than before", !reply.isError && reply.images.count == 1
                && took >= SettleRule.pointer.maximum - 0.05 && took < 1.6 && looks <= 9,
              String(format: "%d looks, %.2f s", looks, took))

        // Pictures that are slow to come do not make it longer: the last look is done in time.
        capturer.delayForTesting = 0.35
        started = Date()
        reply = await call("click", ["x": 300, "y": 200])
        took = Date().timeIntervalSince(started)
        capturer.delayForTesting = 0
        check("nor do slow pictures", !reply.isError && reply.images.count == 1 && took < 0.8,
              String(format: "%d looks, %.2f s; a second look would have ended at about 0.9 s", looks, took))

        await fresh()
        show = { number in number % 2 == 0 ? reactedWithCaret : reacted }
        started = Date()
        reply = await call("click", ["x": 300, "y": 200])
        took = Date().timeIntervalSince(started)
        check("a blinking caret does not count as a change", looks == 2 && took < 0.55, String(format: "%d looks, %.2f s", looks, took))

        show = { number in changing[number % 2] }
        let stopping = Task { @MainActor in await call("click", ["x": 300, "y": 200]) }
        await snooze(0.25)
        router.cancelTurn()
        reply = await stopping.value
        check("Stop ends the waiting at once", reply.isError && reply.text.contains("was stopped") && reply.images.isEmpty && looks < 6,
              otherwise: "\(looks) looks; \(reply.text)")
        router.endTurn()
        router.beginTurn(mode: .act)
        await fresh()

        // MARK: Waiting for as long as it takes

        /// From so many seconds after now, the screen has something new on it.
        func reacts(after seconds: Double) {
            let start = Date()
            show = { _ in Date().timeIntervalSince(start) >= seconds ? reacted : nil }
        }
        await fresh()
        var pointers: [Bool?] = []
        show = { _ in
            pointers.append(capturer.lastAskedForPointer)
            return nil
        }
        _ = await call("wait", ["seconds": 2])
        check("a wait looks at the pointer as well, as Claude did: a large one would count as a change", pointers.count > 2 && pointers.allSatisfy { $0 == true },
              otherwise: "\(pointers)")
        await fresh()
        reacts(after: 0.8)
        started = Date()
        reply = await call("wait", ["seconds": 8])
        took = Date().timeIntervalSince(started)
        check("a wait ends soon after what Claude waits for has come", !reply.isError && reply.images.count == 1 && showsBox(reply, reactedBox)
                && reply.text.hasPrefix("Waited ") && reply.text.contains(": the screen has changed and come to rest. The screen now")
                && took >= 0.8 + WaitWatch.stillFor && took < 4, otherwise: String(format: "%.2f s, %d looks; ", took, looks) + reply.text)
        started = Date()
        reply = await call("wait", ["seconds": 2])
        took = Date().timeIntervalSince(started)
        check("and lasts when nothing is new since Claude looked", reply.text.hasPrefix("Waited the whole 2 seconds: next to nothing on the screen has changed.")
                && took >= 1.95 && took < 3, otherwise: String(format: "%.2f s; ", took) + reply.text)
        await fresh()
        show = { number in changing[number % 2] }
        started = Date()
        reply = await call("wait", ["seconds": 3])
        took = Date().timeIntervalSince(started)
        check("a screen that never comes to rest doesn’t end it", reply.text.hasPrefix("Waited the whole 3 seconds: the screen has changed, and may not be done yet.")
                && took >= 2.95 && took < 4, otherwise: String(format: "%.2f s; ", took) + reply.text)
        await fresh()
        reacts(after: 0)
        started = Date()
        reply = await call("wait", ["seconds": 3, "whole_time": true])
        took = Date().timeIntervalSince(started)
        check("nor does anything where Claude wants the whole time", reply.text.hasPrefix("Waited. The screen now") && looks == 1 && took >= 2.95,
              otherwise: String(format: "%.2f s, %d looks; ", took, looks) + reply.text)
        // Turned down by use_app, as the user is in the only window there is, Claude waits for them to leave it. That they pause there is no sign of it.
        // Nor is it once it has had the screen for something, and has gone on in the background since.
        router.background.hasBegun = true
        for (consent, hasScreen) in [(.notAsked, false), (.given, false), (.given, true)] as [(BackgroundWork.Consent, Bool)] {
            router.background.consent = consent
            if hasScreen { router.background.front.lend(router.backgroundHooks) } else { await router.background.front.begin(router.backgroundHooks, givesBack: false) }
            await fresh()
            reacts(after: 0.3)
            started = Date()
            reply = await call("wait", ["seconds": 4])
            took = Date().timeIntervalSince(started)
            check(hasScreen ? "while the user lets it have the screen, it ends by itself again" : "nor what the user does, while Claude has begun in the background and is in no window (\(consent))",
                  hasScreen ? reply.text.contains(": the screen has changed and come to rest.") && took < 3.8 : reply.text.hasPrefix("Waited the whole 4 seconds: ") && took >= 3.95,
                  otherwise: String(format: "%.2f s; ", took) + reply.text)
        }
        (router.background.hasBegun, router.background.consent) = (false, .notAsked)
        router.background.front.stop()
        await fresh()
        reacts(after: 0)
        started = Date()
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 2], ["action": "click", "x": 400, "y": 200]])
        let clicksApart = (events.last?.at ?? started).timeIntervalSince(events.first?.at ?? started)
        check("or in the middle of a list, where nobody looks before the next click", reply.text.hasPrefix("Did all 3 actions: 1. Clicked. 2. Waited. 3. Clicked.")
                && clicksApart >= 1.95, otherwise: String(format: "%.2f s; ", clicksApart) + reply.text)
        await fresh()
        reacts(after: 0)
        started = Date()
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 8]])
        took = Date().timeIntervalSince(started)
        check("at its end, what the click itself showed is given time to be followed by more", reply.text.hasPrefix("Did all 2 actions: 1. Clicked. 2. Waited ")
                && reply.text.contains(": nothing more has shown since the action before it.") && took >= WaitWatch.stillAfterAction && took < 5,
              otherwise: String(format: "%.2f s; ", took) + reply.text)
        await fresh()
        reacts(after: 0)
        started = Date()
        let speaking = Task { @MainActor in
            for _ in 0..<12 {
                router.talk.typed()
                await snooze(0.25)
            }
            router.talk.typingEnded()
        }
        reply = await call("wait", ["seconds": 8])
        took = Date().timeIntervalSince(started)
        await speaking.value
        check("while the user is writing something to Claude, it goes on", took >= 2.9 && took < 7, otherwise: String(format: "%.2f s; ", took) + reply.text)
        await fresh()
        let waiting = Task { @MainActor in await call("wait", ["seconds": 8]) }
        await snooze(1.5)
        started = Date()
        router.cancelTurn()
        reply = await waiting.value
        check("Stop ends it at once", reply.isError && reply.images.isEmpty && Date().timeIntervalSince(started) < 0.5, otherwise: reply.text)
        router.endTurn()
        router.beginTurn(mode: .act)
        await fresh()

        // MARK: An app that comes to the front

        let formerLookup = AppLookup.override, formerFrontApp = router.frontAppProcessID
        let frame = CGRect(x: 60, y: 60, width: 900, height: 600)
        func window(_ number: UInt32, of app: Int32) -> WindowFacts {
            WindowFacts(windowID: number, bundleID: nil, appName: "", processID: app, frame: frame, layer: 0)
        }
        var windows = [window(1, of: 10), window(2, of: 20)], frontApp: pid_t = 10
        var lookup = AppLookup.nothing
        lookup.windowsInFront = { windows }
        AppLookup.override = lookup
        router.frontAppProcessID = { frontApp }
        router.openingRecorder = { _ in
            frontApp = 20
            windows.reverse()
        }
        show = { _ in reacted }
        started = Date()
        reply = await call("open_app", ["name": "Notes"])
        took = Date().timeIntervalSince(started)
        check("an app whose window was on the screen all along is seen soon", !reply.isError && showsBox(reply, reactedBox) && looks >= 2 && took < 0.85,
              String(format: "%.2f s, %d looks", took, looks))
        // It is slower to come than Wingsuit waits, or goes by a name like that of the app in front.
        (windows, frontApp) = ([window(1, of: 10), window(2, of: 20)], 10)
        router.openingRecorder = { _ in }
        reacts(after: 0.7)
        started = Date()
        reply = await call("open_app", ["name": "Notes"])
        took = Date().timeIntervalSince(started)
        check("an app that isn’t in front yet gets as long as ever", !reply.isError && showsBox(reply, reactedBox) && took >= SettleRule.openedApp.minimum,
              otherwise: String(format: "%.2f s, %d looks", took, looks))
        windows = [window(1, of: 10)]
        frontApp = 10
        router.openingRecorder = { _ in
            frontApp = 20
            Task { @MainActor in
                await snooze(1.6)
                windows.insert(window(3, of: 20), at: 0)
            }
        }
        show = { _ in windows.count == 2 ? reacted : nil }
        started = Date()
        reply = await call("open_app", ["name": "Notes"])
        took = Date().timeIntervalSince(started)
        check("one that takes longer to start is seen with its window", !reply.isError && showsBox(reply, reactedBox) && took >= 1.6 && took < 3.4,
              String(format: "%.2f s, %d looks", took, looks))
        router.openingRecorder = nil
        router.frontAppProcessID = formerFrontApp
        AppLookup.override = formerLookup
        await fresh()

        // MARK: A few actions in one go

        /// How many looks there were before the first key of a list.
        var looksBeforeKeys: Int?
        onEvent = { event in if event.type == .keyDown, looksBeforeKeys == nil { looksBeforeKeys = looks } }
        show = { _ in reacted }
        started = Date()
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "hello"],
                            ["action": "press_key", "keys": "return"]])
        took = Date().timeIntervalSince(started)
        check("a list of actions is done in order: click, type, press", deeds().first?.type == .leftMouseDown
                && deeds().dropFirst().first?.type == .leftMouseUp && keysTyped() == "hello⏎",
              otherwise: "\(kinds()); typed \(keysTyped())")
        check("with one picture at the end", !reply.isError && reply.images.count == 1
                && reply.text.hasPrefix("Did all 3 actions: 1. Clicked. 2. Typed the text. 3. Pressed"), otherwise: reply.text)
        check("and only the waiting the screen needs", took < 1.2 && looks <= 5 && looksBeforeKeys == 2,
              String(format: "%.2f s, %d looks, %d before the keys", took, looks, looksBeforeKeys ?? -1))
        await fresh()
        looksBeforeKeys = nil
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "x"]])
        onEvent = { _ in }
        check("while nothing shows of a click yet, the next action waits for it, up to \(SettleRule.between.maximum) s",
              !reply.isError && clickToKeys() >= SettleRule.between.maximum - 0.06 && clickToKeys() < 0.8 && (looksBeforeKeys ?? 0) >= 3,
              String(format: "%.2f s from the click to the keys, %d looks", clickToKeys(), looksBeforeKeys ?? -1))

        reply = await list([["action": "type_text", "text": "abc"], ["action": "press_key", "keys": "tab"], ["action": "type_text", "text": "def"]])
        check("keys that follow typing go straight on, without a look between", keysTyped() == "abc⇥def" && looks == 2,
              otherwise: "\(keysTyped()), \(looks) looks")

        reply = await list([["action": "click", "x": 300, "y": 200]])
        check("a list of one is that action", !reply.isError && reply.text.hasPrefix("Clicked. The screen now"), otherwise: reply.text)

        // Nothing is done if anything in the list is not right.
        let wrong: [(String, JSONValue, String)] = [
            ("an empty text", [["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": ""]],
             "Nothing was done. Action 2 (type_text): text is empty."),
            ("a place outside the picture", [["action": "click", "x": 300, "y": 200], ["action": "click", "x": 9000, "y": 10]],
             "Nothing was done. Action 2 (click): (9000, 10) is outside the latest screenshot"),
            ("half a place", [["action": "drag", "from_x": 1, "from_y": 1, "to_x": 5]], "Nothing was done. Action 1 (drag): Missing required argument \"to_y\"."),
            ("a key this keyboard does not have", [["action": "type_text", "text": "a"], ["action": "press_key", "keys": "ж"]],
             "Nothing was done. Action 2 (press_key): This keyboard has no key for “ж”"),
            ("a tool that cannot be in a list", [["action": "click", "x": 1, "y": 1], ["action": "open_app", "name": "Finder"]],
             "Nothing was done: Action 2: “open_app” cannot be part of a list."),
            ("a wrong button", [["action": "click", "x": 1, "y": 1, "button": "fourth"]], "Nothing was done. Action 1 (click): button must be left, right or middle."),
            ("too many", .array(Array(repeating: ["action": "wait"], count: 11)), "Nothing was done: \"actions\" holds 11 actions."),
        ]
        var badLists: [String] = []
        for (name, actions, wanted) in wrong {
            reply = await list(actions)
            if !(reply.isError && reply.text.hasPrefix(wanted) && events.isEmpty && looks == 0) { badLists.append("\(name): \(reply.text)") }
        }
        check("a list with anything wrong in it is not started, and says what is wrong", badLists.isEmpty, otherwise: badLists.joined(separator: " | "))

        // It stops at the first action that cannot be done, and says how far it got.
        onEvent = { event in if event.type == .leftMouseUp { input.recorder = nil } }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "abc"], ["action": "click", "x": 400, "y": 200]],
                           useID: "no permission")
        input.recorder = record
        onEvent = { _ in }
        check("once Wingsuit may no longer control the Mac, the rest of a list is not done, and Claude hears how far it got",
              reply.text.hasPrefix("Did 1 of 3: 1. Clicked. Then: Wingsuit is not allowed to control this Mac yet") && reply.images.count == 1
                && deeds().count == 2 && keysTyped().isEmpty && permissionProblems > 0, otherwise: "\(kinds()); \(reply.text)")
        check("and the list counts as stopped part-way, not as done", !reply.isError && router.didEndEarly("no permission"))

        // MARK: Where the keys go

        // The keyboard goes elsewhere in the middle of a list.
        onEvent = { event in if event.type == .keyDown, keysTyped().count == 3 { focus.app = 200 } }
        reply = await list([["action": "type_text", "text": "abc"], ["action": "press_key", "keys": "tab"], ["action": "type_text", "text": "def"]])
        onEvent = { _ in }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("keys are not sent on once another app has come to the front", keysTyped() == "abc" && reply.images.count == 1
                && reply.text.hasPrefix("Did 1 of 3: 1. Typed the text. Then: Not done: another app came to the front"),
              otherwise: "\(keysTyped()); \(reply.text)")
        onEvent = { event in if event.type == .keyDown, keysTyped().count == 5 { focus.clicks += 1 } }
        reply = await list([["action": "type_text", "text": "a long letter to Dana"], ["action": "press_key", "keys": "return"]],
                           useID: "typing cut short")
        onEvent = { _ in }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("nor into a field the user clicks while it types", keysTyped().count == 5
                && reply.text.hasPrefix("Did 0 of 2. Then: Typing ended after 5 of 21 characters") && reply.images.count == 1
                && router.didEndEarly("typing cut short"),
              otherwise: "\(keysTyped()); \(reply.text)")

        // The user clicks somewhere else, or another app comes to the front, before the list's first key.
        onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            Task { @MainActor in
                await snooze(0.6)
                focus.clicks += 1    // well into the wait
            }
        }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 1], ["action": "type_text", "text": "b"]],
                           useID: "clicked away")
        onEvent = { _ in }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("keys are not sent where the user clicked while the list waited", keysTyped().isEmpty && reply.images.count == 1
                && reply.text.hasPrefix("Did 2 of 3: 1. Clicked. 2. Waited. Then: Not done: another app came to the front")
                && router.didEndEarly("clicked away"),
              otherwise: "\(keysTyped()); \(reply.text)")
        show = { number in
            if number == 1 { focus.app = 200 }    // while the page scrolls
            return nil
        }
        reply = await list([["action": "scroll", "x": 300, "y": 200, "direction": "down"], ["action": "type_text", "text": "b"]])
        show = { _ in nil }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("nor into an app that came to the front while the list scrolled", keysTyped().isEmpty
                && reply.text.hasPrefix("Did 1 of 2: 1. Scrolled down. Then: Not done: another app came to the front"),
              otherwise: "\(keysTyped()); \(reply.text)")
        show = { number in
            if number == 1 { focus.clicks += 1 }    // the moment after the list's own click
            return nil
        }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "b"]])
        show = { _ in nil }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("nor where the user clicked just after a click of the list's own", keysTyped().isEmpty
                && reply.text.hasPrefix("Did 1 of 2: 1. Clicked. Then: Not done: another app came to the front"),
              otherwise: "\(keysTyped()); \(reply.text)")

        // Claude's own click moves the keyboard, as it should.
        onEvent = { event in if event.type == .leftMouseDown { focus.clicks += 1; focus.app = 300 } }
        reply = await list([["action": "type_text", "text": "a"], ["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "b"]])
        onEvent = { _ in }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("but keys may follow a click of the list's own wherever it put them", keysTyped() == "ab" && reply.text.hasPrefix("Did all 3 actions"),
              otherwise: "\(keysTyped()); \(reply.text)")
        show = { number in
            if number == 1 { focus.app = 300 }    // the app clicked comes to the front a moment later
            return nil
        }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "b"]])
        show = { _ in nil }
        focus = KeyboardFocus(app: 100, clicks: 7)
        check("even when the app clicked comes to the front a moment later", keysTyped() == "b" && reply.text.hasPrefix("Did all 2 actions"),
              otherwise: "\(keysTyped()); \(reply.text)")

        // MARK: The display changes

        // The first look after the click is of another display, as when Claude's has been unplugged.
        show = { number in
            capturer.displayForTesting = number == 1 ? 4242 : nil
            return nil
        }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "click", "x": 400, "y": 200]], useID: "display gone")
        show = { _ in nil }
        capturer.displayForTesting = nil
        check("once the display has changed, the rest of a list clicks nowhere nobody saw",
              deeds().count == 2 && router.displayID == CGMainDisplayID() && router.didEndEarly("display gone")
                && reply.text.hasPrefix("Did 1 of 2: 1. Clicked. Then: \(ToolRouter.displayChangedMessage)") && reply.images.count == 1,
              otherwise: "\(kinds()); \(reply.text)")
        // Something else takes a screenshot of another size meanwhile.
        onEvent = { event in
            guard event.type == .leftMouseUp else { return }
            onEvent = { _ in }
            Task { @MainActor in
                capturer.pictureForTesting = smaller
                _ = await router.call(name: "screenshot", arguments: [:])
                capturer.pictureForTesting = practice
            }
        }
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 0.5], ["action": "click", "x": 400, "y": 200]])
        onEvent = { _ in }
        check("nor once a screenshot of another size has come in meanwhile",
              deeds().count == 2 && reply.text.hasPrefix("Did 2 of 3: 1. Clicked. 2. Waited. Then: \(ToolRouter.displayChangedMessage)"),
              otherwise: "\(kinds()); \(reply.text)")
        capturer.pictureForTesting = practice
        await fresh()

        // Stop in the middle of a list.
        let running = Task { @MainActor in
            await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 3], ["action": "click", "x": 400, "y": 200]])
        }
        _ = await waitUntil(2) { events.contains { $0.event.type == .leftMouseUp } }
        await snooze(0.6)    // well into the wait
        router.cancelTurn()
        reply = await running.value
        check("Stop ends a list at once", reply.isError && reply.text.hasPrefix("Did 2 of 3: 1. Clicked. 2. Waited. Then: This request was stopped")
                && deeds().count == 2 && reply.images.isEmpty, otherwise: "\(kinds()); \(reply.text)")
        reply = await list([["action": "click", "x": 300, "y": 200]])
        check("and nothing more is done after it", reply.isError && events.isEmpty, otherwise: reply.text)
        router.endTurn()

        // Every action counts toward the most a request may do. Waiting is not an action.
        router.beginTurn(mode: .act)
        _ = await call("screenshot", [:])
        let ten: JSONValue = .array(Array(repeating: ["action": "type_text", "text": "a"], count: 10))
        var counted = true
        for _ in 0..<14 where (await list(ten)).isError { counted = false }
        if (await list(.array(Array(repeating: ["action": "type_text", "text": "a"], count: 7)))).isError { counted = false }
        if (await list([["action": "wait", "seconds": 0.2], ["action": "wait", "seconds": 0.2], ["action": "wait", "seconds": 0.2]])).isError {
            counted = false
        }
        reply = await list(.array(Array(repeating: ["action": "type_text", "text": "a"], count: 5)), useID: "over the limit")
        check("each action of a list counts toward the most a request may do, and a wait does not, as by itself", counted && keysTyped() == "aaa"
                && reply.text.hasPrefix("Did 3 of 5: 1. Typed the text. 2. Typed the text. 3. Typed the text. Then: This request has reached the limit of \(ToolRouter.maximumActionsPerRequest) actions")
                && router.didEndEarly("over the limit"),
              otherwise: "\(counted); \(reply.text)")
        router.endTurn()

        // "Show me how" and missing permission refuse a list as a whole.
        router.beginTurn(mode: .guide)
        _ = await call("screenshot", [:])
        reply = await list([["action": "click", "x": 300, "y": 200]])
        check("in “Show me how” a list is refused like any action", reply.isError && reply.text.contains("Show me how") && events.isEmpty,
              otherwise: reply.text)
        started = Date()
        reply = await list([["action": "wait", "seconds": 2], ["action": "click", "x": 300, "y": 200]])
        took = Date().timeIntervalSince(started)
        check("at once, before any waiting", reply.isError && reply.text.contains("Show me how") && events.isEmpty && took < 0.5,
              otherwise: String(format: "%.2f s: %@", took, reply.text))
        reply = await list([["action": "wait", "seconds": 0.2], ["action": "wait", "seconds": 0.2]])
        check("but a list of nothing but waits is a wait, which “Show me how” allows",
              !reply.isError && reply.text.hasPrefix("Did all 2 actions: 1. Waited. 2. Waited."), otherwise: reply.text)
        router.endTurn()
        router.beginTurn(mode: .act)
        _ = await call("screenshot", [:])
        input.recorder = nil
        reply = await list([["action": "click", "x": 300, "y": 200]])
        input.recorder = record
        check("and so it is without the permission to control the Mac", reply.isError && reply.text.contains("not allowed to control this Mac"),
              otherwise: reply.text)
        router.endTurn()

        // "Before every action": one question for the whole list.
        router.beginTurn(mode: .act, ask: .everyAction)
        _ = await call("screenshot", [:])
        questions = []
        circlesWhileAsked = []
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "click", "x": 500, "y": 300],
                            ["action": "type_text", "text": "hi"], ["action": "press_key", "keys": "return"]])
        check("with “Before every action”, the user is asked once about the whole list, each action in its own line",
              questions == ["Do these 4 things, one after another:\n1. Click circle 1\n2. Click circle 2\n3. Type “hi”\n4. Press Return"],
              otherwise: questions.joined(separator: " | "))
        check("with every spot circled while they decide", circlesWhileAsked == [2] && !overlay.hasHighlights, otherwise: "\(circlesWhileAsked)")
        check("and their OK covers that whole list", reply.text.hasPrefix("Did all 4 actions") && deeds().filter { $0.type == .leftMouseDown }.count == 2
                && keysTyped() == "hi⏎", otherwise: reply.text)
        questions = []
        circlesWhileAsked = []
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "2"]])
        check("a place clicked twice has one circle, and the question says so",
              questions == ["Do these 3 things, one after another:\n1. Click the circled spot\n2. Click the circled spot again\n3. Type “2”"]
                && circlesWhileAsked == [1] && deeds().filter { $0.type == .leftMouseDown }.count == 2,
              otherwise: "\(questions.joined(separator: " | ")); \(circlesWhileAsked) circles")
        questions = []
        circlesWhileAsked = []
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "click", "x": 500, "y": 300], ["action": "click", "x": 301, "y": 201]])
        check("and so has a place come back to",
              questions == ["Do these 3 things, one after another:\n1. Click circle 1\n2. Click circle 2\n3. Click circle 1 again"]
                && circlesWhileAsked == [2], otherwise: "\(questions.joined(separator: " | ")); \(circlesWhileAsked) circles")
        questions = []
        circlesWhileAsked = []
        reply = await call("drag", ["from_x": 300, "from_y": 200, "to_x": 301, "to_y": 200])
        check("a drag that goes nowhere has one circle too", questions == ["Drag at the circled spot"] && circlesWhileAsked == [1],
              otherwise: "\(questions.joined(separator: " | ")); \(circlesWhileAsked) circles")
        questions = []
        reply = await list([["action": "wait", "seconds": 0.2], ["action": "wait", "seconds": 0.2]])
        check("a list of nothing but waits is not asked about, like a wait", questions.isEmpty && !reply.isError
                && reply.text.hasPrefix("Did all 2 actions"), otherwise: reply.text)

        answer = .denied
        questions = []
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "type_text", "text": "hi"]], useID: "denied list")
        check("Don’t Allow stops the whole list", reply.text.hasPrefix("DENIED.") && events.isEmpty && questions.count == 1
                && router.didRefuse("denied list"), otherwise: reply.text)
        reply = await list([["action": "click", "x": 300, "y": 200]])
        check("and anything after it", reply.isError && reply.text.contains("has not allowed something") && events.isEmpty, otherwise: reply.text)
        answer = .allowed
        router.endTurn()

        router.beginTurn(mode: .act, ask: .everyAction)
        _ = await call("screenshot", [:])
        questions = []
        _ = await call("request_approval", ["action": "Click Save"])
        reply = await list([["action": "click", "x": 300, "y": 200]])
        check("what Claude asked about itself covers a list of one action", questions.count == 1 && !reply.isError
                && deeds().count == 2, otherwise: "\(questions); \(reply.text)")
        _ = await call("request_approval", ["action": "Click Save and Close"])
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "click", "x": 400, "y": 200]])
        check("but not a longer one: then Wingsuit asks about it too", questions.count == 3 && questions.last?.hasPrefix("Do these 2 things") == true
                && !reply.isError, otherwise: "\(questions)")
        _ = await call("request_approval", ["action": "Click Save, then wait for it"])
        reply = await list([["action": "click", "x": 300, "y": 200], ["action": "wait", "seconds": 0.2]])
        check("a wait along with that one action is no other action to ask about", questions.count == 4 && !reply.isError
                && deeds().count == 2, otherwise: "\(questions); \(reply.text)")
        router.noteAction("sent along", sentWithQuestion: true)
        reply = await list([["action": "click", "x": 300, "y": 200]], useID: "sent along")
        check("a list sent along with a question is not done", reply.isError && reply.text.contains("before the user had answered") && events.isEmpty,
              otherwise: reply.text)
        router.endTurn()

        await testListsInTheApp()
    }

    /// A list of actions from Claude Code, through the app: what the conversation shows, and the question.
    private func testListsInTheApp() async {
        guard let harness = await sharedHarness(), let practice = practicePicture() else { return }
        let state = harness.state
        let formerPicture = state.router.capturer.pictureForTesting
        let formerFocus = state.router.keyboardFocus
        state.router.capturer.pictureForTesting = practice
        var clicks = 0
        var keys = 0
        /// Once that many keys have been pressed, another app comes to the front.
        var keysUntilAway = Int.max
        var focus = KeyboardFocus(app: 100, clicks: 7)
        state.router.keyboardFocus = { focus }
        state.router.input.recorder = { event in
            if event.type == .leftMouseDown { clicks += 1 }
            if event.type == .keyDown {
                keys += 1
                if keys == keysUntilAway { focus.app = 200 }
            }
        }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.keyboardFocus = formerFocus
            state.router.input.recorder = nil
            state.setAskLevel(.standard)
        }
        func lastRow() -> TranscriptItem.Kind? {
            harness.kinds.last { if case .action = $0 { return true } else { return false } }
        }
        let steps: JSONValue = [
            ["tool": "screenshot"],
            ["tool": "do_actions", "args": ["actions": [["action": "click", "x": 120, "y": 80], ["action": "type_text", "text": "hello"],
                                                        ["action": "press_key", "keys": "return"]]], "echo": true],
        ]
        var done = await turn(harness, "Search for hello", steps)
        check("the conversation shows a list as one step", done && lastRow() == .action(title: "Clicking, typing “hello” and pressing Return",
                                                                                       symbol: "list.number", state: .done),
              otherwise: harness.summary())
        check("and Claude hears how it went, through Claude Code", (harness.lastAssistantText ?? "").hasPrefix("RESULT Did all 3 actions: 1. Clicked.")
                && clicks == 1 && keys == 6, otherwise: "\(clicks) clicks, \(keys) keys; \(harness.summary())")

        // A list, or some typing, that stops part-way is not shown as done.
        keys = 0
        keysUntilAway = 3
        done = await turn(harness, "Fill in the form", [
            ["tool": "do_actions", "args": ["actions": [["action": "type_text", "text": "abc"], ["action": "press_key", "keys": "tab"],
                                                        ["action": "type_text", "text": "def"]]], "echo": true],
        ])
        check("a list that stops part-way shows as stopped, not done",
              done && lastRow() == .action(title: "Typing “abc”, pressing Tab and typing “def”", symbol: "list.number", state: .stopped)
                && (harness.lastAssistantText ?? "").hasPrefix("RESULT Did 1 of 3: 1. Typed the text. Then: Not done") && keys == 3,
              otherwise: "\(keys) keys; \(harness.summary())")
        keys = 0
        focus = KeyboardFocus(app: 100, clicks: 7)
        done = await turn(harness, "Type it", [["tool": "type_text", "args": ["text": "abcdef"], "echo": true]])
        check("and so does typing cut short", done && lastRow() == .action(title: "Typing “abcdef”", symbol: "keyboard", state: .stopped)
                && (harness.lastAssistantText ?? "").hasPrefix("RESULT Typing ended after 3 of 6 characters") && keys == 3,
              otherwise: "\(keys) keys; \(harness.summary())")
        keysUntilAway = .max
        focus = KeyboardFocus(app: 100, clicks: 7)

        state.setAskLevel(.everyAction)
        clicks = 0
        keys = 0
        let sent = state.send(TestHarness.request("Search for hello", steps), mode: .act)
        _ = await waitUntil(8) { state.approval != nil && state.approvalCanBeAllowed }
        check("with Before every action, the card asks about the whole list at once, the spot circled",
              sent && state.approval?.action == "Do these 3 things, one after another:\n1. Click the circled spot\n2. Type “hello”\n3. Press Return"
                && state.overlay.model.highlights.count == 1 && clicks == 0 && keys == 0,
              otherwise: state.approval?.action ?? "no question")
        state.answerApproval(true, event: nil)
        done = await waitUntil(8) { state.phase == .idle }
        check("and one OK does it all", done && clicks == 1 && keys == 6 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Did all 3 actions")
                && !state.overlay.hasHighlights, otherwise: "\(clicks) clicks, \(keys) keys; \(harness.summary())")
    }
}
