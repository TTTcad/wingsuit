import AppKit

// The words beside Claude's cursor, picking from menus, apps in full screen, and keys, buttons and movements
// of the mouse for games. All in safe mode: the menus, the windows and the Spaces are the test's own, and
// nothing is clicked, pressed or moved.

/// What a tool call gave back, in short.
private struct Reply {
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

/// Menus of the test's own, which answer from other threads, as an app's do. They have the ways of the real ones, as
/// measured with AppKit's: an item is known only by its place, so with one put in above it, it is another; and a menu
/// is brought up to date no more than once a second, however often it is asked for.
private final class PracticeMenus: @unchecked Sendable {
    struct Item {
        var entry: MenuEntry
        var items: [Item]?
        /// How often it is asked for what is in it before it says.
        var fillsAfter: Int
        /// Dimmed until its menu is brought up to date a second time, as while the app has only just come to the front.
        var wakesUp: Bool

        init(_ title: String, enabled: Bool = true, checked: Bool = false, alternate: Bool = false, key: String? = nil,
             fillsAfter: Int = 0, wakesUp: Bool = false, _ items: [Item]? = nil) {
            entry = MenuEntry(title: title, isEnabled: enabled && !wakesUp, isChecked: checked, hasSubmenu: items != nil, key: key, isAlternate: alternate)
            self.items = items
            self.fillsAfter = fillsAfter
            self.wakesUp = wakesUp
        }
    }

    private struct Line {
        var entry: MenuEntry
        /// The number of the menu under it.
        var menu: Int?
        var wakesUp = false
    }

    private struct Menu {
        var lines: [Line] = []
        var fillsAfter = 0
        var asked = 0
        var updates = 0
        var updatedAt = -Double.infinity
    }

    private struct State {
        /// By number. The menu bar is the first.
        var menus: [Menu] = []
        /// What has become of some items by now, by their title: shown once their menu is brought up to date.
        var changes: [String: MenuEntry] = [:]
        var chosen: [String] = []
        var answers = true
        var takes = true
        var pause = 0.0
        /// How long it takes to say what one item is, and how many have been told.
        var pausePerItem = 0.0
        var told = 0
        /// Asked on the main thread, an app that hangs would hold up all of Wingsuit.
        var askedOnMain = 0
    }
    private let state = Locked(State())
    private let original: [Item]
    /// Called right before what is at a place is looked at once more, and once an item has been chosen: from another thread.
    private let hooks = Locked((lookingAgain: { () -> Void in }, chose: { (_: String) -> Void in }))

    init(_ bar: [Item]) {
        original = bar
        forget()
    }

    /// Everything as it was at first.
    func forget() {
        hooks.withValue { $0 = ({}, { _ in }) }
        state.withValue { state in
            state = State(askedOnMain: state.askedOnMain)
            func add(_ items: [Item], fillsAfter: Int) -> Int {
                let number = state.menus.count
                state.menus.append(Menu(fillsAfter: fillsAfter))
                state.menus[number].lines = items.map { item in
                    Line(entry: item.entry, menu: item.items.map { add($0, fillsAfter: item.fillsAfter) }, wakesUp: item.wakesUp)
                }
                return number
            }
            _ = add(original, fillsAfter: 0)
        }
    }

    var chosen: [String] { state.withValue { $0.chosen } }
    var askedOnMain: Int { state.withValue { $0.askedOnMain } }
    var told: Int { state.withValue { $0.told } }
    func set(answers: Bool = true, takes: Bool = true, pause: Double = 0, pausePerItem: Double = 0) {
        state.withValue { $0.answers = answers; $0.takes = takes; $0.pause = pause; $0.pausePerItem = pausePerItem }
    }
    func onLookingAgain(_ body: @escaping () -> Void) { hooks.withValue { $0.lookingAgain = body } }
    func onChosen(_ body: @escaping (String) -> Void) { hooks.withValue { $0.chose = body } }

    /// Something has become of an item. It shows once its menu is brought up to date.
    func change(_ title: String, to entry: MenuEntry) { state.withValue { $0.changes[title] = entry } }

    /// Puts an item into the menu that has `neighbour`, above that or, if `sorted`, where the alphabet has it. It shows at once.
    func add(_ title: String, by neighbour: String, sorted: Bool = false) {
        state.withValue { state in
            for number in state.menus.indices {
                guard let place = state.menus[number].lines.firstIndex(where: { $0.entry.title == neighbour }) else { continue }
                let at = sorted ? state.menus[number].lines.firstIndex { $0.entry.title > title } ?? state.menus[number].lines.count : place
                return state.menus[number].lines.insert(Line(entry: MenuEntry(title: title)), at: at)
            }
        }
    }

    private static let placesPerMenu = 10_000

    private static func bringUpToDate(_ number: Int, _ state: inout State) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - state.menus[number].updatedAt >= 1 else { return }
        state.menus[number].updatedAt = now
        state.menus[number].updates += 1
        for index in state.menus[number].lines.indices {
            if state.menus[number].lines[index].wakesUp, state.menus[number].updates > 1 { state.menus[number].lines[index].entry.isEnabled = true }
            if let changed = state.changes.removeValue(forKey: state.menus[number].lines[index].entry.title) { state.menus[number].lines[index].entry = changed }
        }
    }

    private func answering<Answer>(_ body: (inout State) -> Answer?) -> Answer? {
        let pause = state.withValue { state in
            if Thread.isMainThread { state.askedOnMain += 1 }
            return state.pause
        }
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }
        return state.withValue { $0.answers ? body(&$0) : nil }
    }

    /// Item by item, as the real ones are read.
    private func level(_ menu: Int?, _ limit: MenuLimit) -> MenuLevel? {
        guard let menu, let (lines, pause) = answering({ state -> ([Line], Double)? in
            Self.bringUpToDate(menu, &state)
            state.menus[menu].asked += 1
            return (state.menus[menu].asked > state.menus[menu].fillsAfter ? state.menus[menu].lines : [], state.pausePerItem)
        }) else { return nil }
        var level = MenuLevel(count: lines.count)
        for (index, line) in lines.enumerated() {
            if limit.isOver { return nil }
            if pause > 0 { Thread.sleep(forTimeInterval: pause) }
            state.withValue { $0.told += 1 }
            level.nodes.append(MenuNode(id: menu * Self.placesPerMenu + index))
            level.entries.append(line.entry)
        }
        return level
    }

    /// What is at a place now.
    private static func line(_ node: MenuNode, _ state: State) -> Line? {
        let menu = state.menus[node.id / placesPerMenu], index = node.id % placesPerMenu
        return menu.lines.indices.contains(index) ? menu.lines[index] : nil
    }

    var source: MenuSource {
        MenuSource(
            bar: { limit in self.level(0, limit) },
            under: { node, limit in self.level(self.answering { Self.line(node, $0)?.menu }, limit) },
            now: { node in
                self.hooks.withValue { $0.lookingAgain }()
                return self.answering { state in
                    Self.bringUpToDate(node.id / Self.placesPerMenu, &state)
                    return Self.line(node, state).map { MenuPlace(title: $0.entry.title, isEnabled: $0.entry.isEnabled, count: state.menus[node.id / Self.placesPerMenu].lines.count) }
                }
            },
            press: { node in
                let taken = self.answering { state -> (took: Bool, title: String?)? in
                    guard state.takes, let entry = Self.line(node, state)?.entry else { return (false, nil) }
                    // Dimmed, it takes the press and does nothing.
                    guard entry.isEnabled else { return (true, nil) }
                    state.chosen.append(entry.title)
                    return (true, entry.title)
                }
                if let title = taken?.title { self.hooks.withValue { $0.chose }(title) }
                return taken?.took ?? false
            })
    }
}

/// A router of its own, with everything it would send written down, and a Mac of its own around it.
@MainActor
private final class FullScreenRig {
    let input = InputController()
    let capturer = ScreenCapturer()
    let overlay = OverlayController()
    let router: ToolRouter
    let practice: CGImage
    var events: [(event: CGEvent, at: Double)] = []
    /// Called with each event, after it is written down.
    var onEvent: (CGEvent) -> Void = { _ in }
    /// The picture for each look, by its number from 1. Nil: the practice picture.
    var show: (Int) -> CGImage? = { _ in nil }
    var looks: [Double] = []
    var isLocked = false
    var focus = KeyboardFocus(app: 500, clicks: 7)
    var questions: [String] = []
    var answer: (String) async -> ApprovalAnswer = { _ in .allowed }
    /// What the router said it was doing, one after another.
    var said: [String] = []

    // The Mac around it.
    var front: MenuApp? = MenuApp(processID: 500, name: "Pages", bundleID: "test.wingsuit.pages")
    var others: [MenuApp] = [MenuApp(processID: 600, name: "Numbers", bundleID: "test.wingsuit.numbers")]
    var bringsForward = true
    var broughtForward: [String] = []
    var windows: () -> [WindowFacts] = { [] }
    var offLimits: [String] = []
    /// Where the chat is, and each time it was told to let clicks through, or no longer to.
    var chat: CGRect?
    var chatLetsThrough: [Bool] = []
    let menus = PracticeMenus([
        .init("Apple", [.init("About This Mac"), .init("System Settings…, 1 update"), .init("Shut Down…"), .init("Shut Down", alternate: true)]),
        .init("Pages", [.init("About Pages"), .init("Quit Pages", key: "Q")]),
        .init("File", [
            .init("New", key: "N"), .init("Open…", key: "O"), .init(""), .init("Save", enabled: false, key: "S"), .init("Export To", [.init("PDF…"), .init("Word…")]),
            .init("Open Recent", fillsAfter: 3, [.init("Letter"), .init("Clear Menu")]), .init("Never Fills", fillsAfter: 9999, [.init("Nothing")]), .init("Print…", key: "P"),
        ]),
        .init("Edit", [.init("Undo Typing", key: "Z"), .init("Copy", enabled: false, key: "C"), .init("Select All", key: "A")]),
        .init("View", [.init("Show Ruler", checked: true), .init("Zoom", [.init("Zoom In")]), .init("Wakes Up", wakesUp: true)]),
        .init("Go", [.init("Open With", fillsAfter: 2, [.init("Colors"), .init("Preview"), .init("Safari")]), .init("Everything", (1...80).map { .init("Place \($0)") })]),
    ])

    var cursor: ClaudeCursor { overlay.cursor }
    var label: CursorLabel { overlay.cursor.view.label }

    init(_ practice: CGImage) {
        self.practice = practice
        router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
        capturer.pictureForTesting = practice
        capturer.nextPictureForTesting = { [unowned self] in
            self.looks.append(ProcessInfo.processInfo.systemUptime)
            return self.show(self.looks.count)
        }
        input.recorder = { [unowned self] event in
            if let copy = event.copy() { self.events.append((copy, ProcessInfo.processInfo.systemUptime)) }
            self.onEvent(event)
        }
        router.keyboardFocus = { [unowned self] in self.focus }
        router.frontAppProcessID = { [unowned self] in self.front?.processID }
        router.absence = { [unowned self] in self.isLocked ? .locked : nil }
        router.offLimitsApps = { [unowned self] in self.offLimits }
        router.requestApproval = { [unowned self] question in
            self.questions.append(question)
            return await self.answer(question)
        }
        router.onActing = { [unowned self] in self.said.append($0) }
        router.isUnderBar = { [unowned self] in self.chat?.contains($0) ?? false }
        router.setBarPassesClicksThrough = { [unowned self] in self.chatLetsThrough.append($0) }
        router.menuHooks = MenuHooks(
            appInFront: { [unowned self] in self.front },
            app: { [unowned self] name in ([self.front].compactMap { $0 } + self.others).first { OffLimits.namesMatch(name, $0.name) } },
            bringForward: { [unowned self] app in
                self.broughtForward.append(app.name)
                await snooze(0.05)
                guard self.bringsForward else { return }
                self.front = app
                self.focus.app = app.processID
            },
            menus: { [unowned self] _ in self.menus.source })
        AppLookup.override = AppLookup(
            appAtPoint: { _ in nil },
            frontmostApp: { [unowned self] in self.front.map { AppIdentity(bundleID: $0.bundleID ?? "", name: $0.name) } },
            keyboardApp: { [unowned self] in self.front.map { AppIdentity(bundleID: $0.bundleID ?? "", name: $0.name) } },
            namesOf: { [unowned self] bundleID in ([self.front].compactMap { $0 } + self.others).filter { $0.bundleID == bundleID }.map(\.name) },
            appForURL: { _ in nil }, isInstalled: { _ in false },
            name: { [unowned self] bundleID in ([self.front].compactMap { $0 } + self.others).first { $0.bundleID == bundleID }?.name },
            icon: { _ in nil }, runningApps: { [] }, anyRunning: { _ in true }, chooseApp: { done in done(nil) },
            windowsInFront: { [unowned self] in self.windows() })
    }

    let home = CGPoint(x: 611.3, y: 507.8)
    var pointer: CGPoint? { input.pointerForTesting }

    /// A new request, with a screenshot to aim with, and everything as it was.
    func fresh(mode: AssistMode = .act, ask: AskLevel = .standard) async {
        router.endTurn()
        onEvent = { _ in }
        show = { _ in nil }
        isLocked = false
        focus = KeyboardFocus(app: 500, clicks: 7)
        front = MenuApp(processID: 500, name: "Pages", bundleID: "test.wingsuit.pages")
        bringsForward = true
        broughtForward = []
        // The app in front has a window that fills the desktop, below the menu bar.
        windows = { [unowned self] in
            let display = Displays.bounds(CGMainDisplayID())
            return [WindowFacts(windowID: 1, bundleID: nil, appName: "", processID: 1, frame: CGRect(x: display.minX, y: display.minY, width: display.width, height: 30), layer: 24),
                    WindowFacts(windowID: 2, bundleID: nil, appName: "", processID: self.front?.processID ?? 2,
                                frame: CGRect(x: display.minX, y: display.minY + 30, width: display.width, height: display.height - 30), layer: 0)]
        }
        chat = nil
        offLimits = []
        answer = { _ in .allowed }
        menus.forget()
        router.spaces = SpaceHooks()
        input.userMovesForTesting = nil
        input.appHidesPointerForTesting = false
        input.ownShortcuts = InputController.OwnShortcuts()
        router.sendKeysOnly(to: nil)
        for _ in 0..<300 where input.lending.isOut { await snooze(0.01) }
        input.pointerForTesting = home
        router.beginTurn(mode: mode, ask: ask)
        _ = await call("screenshot")
        said = []
        questions = []
    }

    func call(_ name: String, _ arguments: JSONValue = [:], useID: String? = nil) async -> Reply {
        events = []
        looks = []
        return Reply(await router.call(name: name, arguments: arguments, useID: useID))
    }

    func list(_ actions: JSONValue, useID: String? = nil) async -> Reply {
        await call("do_actions", ["actions": actions], useID: useID)
    }

    func choose(_ path: JSONValue, useID: String? = nil) async -> Reply {
        await call("choose_menu", ["path": path], useID: useID)
    }

    /// Where a spot of the latest screenshot is on the screen.
    func place(_ x: Double, _ y: Double) -> CGPoint {
        guard let mapping = router.lastMapping else { return .zero }
        let point = mapping.screenPoint(imageX: x, imageY: y)
        return CGPoint(x: point.x, y: point.y)
    }

    func of(_ types: CGEventType...) -> [(event: CGEvent, at: Double)] { events.filter { types.contains($0.event.type) } }
    func kinds() -> [CGEventType] { events.map(\.event.type) }
    /// "+13 +49 -49 -13": which keys went down and up, in order. A repeat is "*13".
    func keys() -> String {
        events.compactMap { event, _ -> String? in
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            switch event.type {
            case .keyDown: return event.getIntegerValueField(.keyboardEventAutorepeat) == 1 ? "*\(key)" : "+\(key)"
            case .keyUp: return "-\(key)"
            case .flagsChanged: return event.flags.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate]).isEmpty ? "-\(key)" : "+\(key)"
            default: return nil
            }
        }.joined(separator: " ")
    }
    /// Seconds from the first of one kind of event to the last of another.
    func seconds(from first: CGEventType, to last: CGEventType) -> Double {
        guard let start = events.first(where: { $0.event.type == first }), let end = events.last(where: { $0.event.type == last }) else { return 99 }
        return end.at - start.at
    }
    /// How far the events say the mouse has moved, all together.
    func movement(_ types: CGEventType...) -> MouseSteps.Step {
        events.filter { types.contains($0.event.type) }.reduce(into: MouseSteps.Step(dx: 0, dy: 0)) { sum, entry in
            sum.dx += Int(entry.event.getIntegerValueField(.mouseEventDeltaX))
            sum.dy += Int(entry.event.getIntegerValueField(.mouseEventDeltaY))
        }
    }
    /// Whether every key and button that went down came up again.
    var letGoOfEverything: Bool {
        var down = Set<Int64>()
        var buttons = 0
        for (event, _) in events {
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            switch event.type {
            case .keyDown: down.insert(key)
            case .keyUp: down.remove(key)
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: buttons += 1
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: buttons -= 1
            default: break
            }
        }
        let flags = events.last { $0.event.type == .flagsChanged }?.event.flags ?? []
        return down.isEmpty && buttons == 0 && flags.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate]).isEmpty
    }
}

extension SelfTest {
    func testFullScreen() async {
        guard SafeMode.isOn, let practice = practicePicture() else {
            skip("full screen, menus and games", "looked at in safe mode only")
            return
        }
        let lookupBefore = AppLookup.override
        let rig = FullScreenRig(practice)
        rig.overlay.model.reducesMotion = false
        defer {
            rig.router.endTurn()
            rig.cursor.leaveAtOnce()
            AppLookup.override = lookupBefore
            MenuHooks.override = nil
        }
        await testLabelGoesAlong(rig)
        await testLabelWhileTyping(rig)
        await testLabelSettings(rig)
        await testChoosingFromMenus(rig)
        await testMenusThatChange(rig)
        await testMenusOfSlowApps(rig)
        await testMenusFollowTheRules(rig)
        await testAllowedMenuItems(rig)
        await testHeldKeys(rig)
        await testHeldButtons(rig)
        await testKeysForGames(rig)
        await testMovementsForGames(rig)
        await testPlacesInGames(rig)
        await testMouseConnection()
        await testFullScreenNotes(rig)
        await testEdges(rig)
        await testSlidingSpaces(rig)
        testWindowsOverFullScreen(rig)
        AppLookup.override = lookupBefore
        MenuHooks.override = nil
        await testLabelsInTheApp()
    }

    // MARK: The label

    private func testLabelGoesAlong(_ rig: FullScreenRig) async {
        await rig.fresh()
        let label = rig.label, view = rig.cursor.view
        /// Whether the label lies beside the tip, whole and on the display.
        func isBeside() -> Bool {
            let tip = view.tip, frame = label.frame
            let screen = CGRect(origin: .zero, size: Displays.bounds(CGMainDisplayID()).size)
            let reach = max(abs(frame.midX - tip.x) - frame.width / 2, abs(frame.midY - tip.y) - frame.height / 2)
            return screen.contains(frame) && frame.width > 20 && reach < 24 && !frame.contains(CGPoint(x: tip.x + 0.5, y: tip.y + 0.5))
        }
        var reply = await rig.call("click", ["x": 300, "y": 200, "label": "opening settings…"])
        check("beside Claude's cursor, a label says what Claude is doing, in its own words",
              !reply.isError && rig.cursor.words == "Opening settings" && label.isShown && label.picture != nil && isBeside() && rig.said == ["Opening settings"],
              otherwise: "“\(rig.cursor.words ?? "nothing")” at \(label.frame), tip \(view.tip); \(rig.said)")
        let first = label.picture
        reply = await rig.call("click", ["x": 700, "y": 400])
        check("without words of Claude's, it says the plain ones", rig.cursor.words == "Clicking" && label.picture?.image !== first?.image && isBeside(), otherwise: rig.cursor.words ?? "nothing")

        // It glides along, in the same time.
        await rig.fresh()
        _ = await rig.call("click", ["x": 200, "y": 200])
        await snooze(0.3)
        var moving = false
        rig.onEvent = { event in
            if event.type == .leftMouseDown { moving = label.runningAnimations.contains("move") && view.runningAnimations.contains("move") }
        }
        let clicking = Task { @MainActor in await rig.call("click", ["x": 900, "y": 500]) }
        // Seen all along the way, it keeps the same distance from the tip.
        var away: [CGFloat] = []
        _ = await waitUntil(1) { view.runningAnimations.contains("move") }
        while away.count < 200, view.runningAnimations.contains("move") {
            let tip = view.tipNow, corner = CGPoint(x: label.now.x, y: view.bounds.height - label.now.y)
            away.append(hypot(corner.x - tip.x - LabelPlace.right.width, corner.y - tip.y - LabelPlace.right.height))
            await snooze(0.005)
        }
        _ = await clicking.value
        check("it moves with the cursor, by Core Animation, and the click doesn't wait for it", moving)
        check("and stays right beside it all the way", away.count > 5 && (away.max() ?? 99) < 4, otherwise: "\(away.count) looks, at most \(away.max() ?? 99) points off")
        // In every corner.
        let width = Double(rig.router.lastMapping?.imageWidth ?? 0), height = Double(rig.router.lastMapping?.imageHeight ?? 0)
        var off: [String] = []
        for (x, y) in [(width / 2, height / 2), (2, 2), (width - 2, 3), (3, height - 2), (width - 2, height - 2)] {
            _ = await rig.call("click", ["x": .double(x), "y": .double(y), "label": "Opening the menu"])
            if !isBeside() { off.append("\(label.frame) for \(view.tip)") }
        }
        check("near the edges it goes to the other side, always whole", off.isEmpty, otherwise: off.joined(separator: " | "))

        // With a drag it travels along; and it goes with the cursor.
        var duringDrag: Set<String> = []
        rig.onEvent = { event in if event.type == .leftMouseDragged { duringDrag = label.runningAnimations } }
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400, "label": "Moving the file"])
        rig.onEvent = { _ in }
        check("with a drag it travels along", duringDrag.contains("move") && rig.cursor.words == "Moving the file" && isBeside(), otherwise: "\(duringDrag) \(rig.cursor.words ?? "")")
        rig.router.endTurn()
        let fades = label.layer.opacity == 0 && label.runningAnimations.contains("fade")
        let gone = await waitUntil(1) { !rig.cursor.isOnScreen }
        check("it fades out with the cursor, and nothing is left of it", fades && gone && !label.isShown && label.runningAnimations.isEmpty, otherwise: "\(label.runningAnimations)")

        // What each action of a list says.
        await rig.fresh()
        reply = await rig.list([["action": "click", "x": 300, "y": 200, "label": "Opening the search"], ["action": "type_text", "text": "banana"],
                                ["action": "press_key", "keys": "cmd+s"], ["action": "scroll", "x": 300, "y": 200, "direction": "down", "label": "Looking for it"]])
        check("each action of a list has its own words", !reply.isError && rig.said == ["Opening the search", "Typing…", "Pressing ⌘S", "Looking for it"], otherwise: "\(rig.said); \(reply.text)")
        check("and what is typed is never among them", !rig.said.contains { $0.contains("banana") })

        // The words change into each other where they are, and not with Reduce Motion.
        await rig.fresh()
        _ = await rig.call("click", ["x": 300, "y": 200, "label": "One thing"])
        _ = await waitUntil(1) { !label.runningAnimations.contains(kCATransition) }
        rig.cursor.say("Another thing")
        let changes = label.runningAnimations.contains(kCATransition)
        rig.overlay.model.reducesMotion = true
        rig.cursor.say("One more thing")
        check("one label fades into the next, but for Reduce Motion", changes && !label.runningAnimations.contains(kCATransition), otherwise: "\(changes), \(label.runningAnimations)")
        await rig.fresh()
        var still: Set<String> = []
        rig.onEvent = { _ in still.formUnion(label.runningAnimations) }
        _ = await rig.call("click", ["x": 300, "y": 200, "label": "One thing"])
        _ = await rig.call("click", ["x": 800, "y": 500, "label": "Another thing"])
        still.formUnion(label.runningAnimations)
        check("with Reduce Motion it only fades in at each spot", still == ["fade"] && isBeside(), otherwise: "\(still.sorted())")
        rig.overlay.model.reducesMotion = false
        rig.onEvent = { _ in }
        rig.router.endTurn()
        rig.cursor.leaveAtOnce()
    }

    private func testLabelWhileTyping(_ rig: FullScreenRig) async {
        let cursor = rig.cursor
        await rig.fresh()
        cursor.leaveAtOnce()
        _ = await rig.call("type_text", ["text": "hello"])
        check("typing before Claude has pointed at anything is only said in the chat", !cursor.isOnScreen && rig.said == ["Typing…"], otherwise: "\(rig.said)")
        _ = await rig.call("click", ["x": 300, "y": 200, "label": "Opening the note"])
        let spot = cursor.view.tip
        _ = await rig.call("type_text", ["text": "hello", "label": "Writing the title"])
        check("after that, it is said where the cursor is", cursor.isShowing && cursor.words == "Writing the title" && rig.label.isShown && cursor.view.tip == spot)
        _ = await rig.call("press_key", ["keys": "cmd+s"])
        check("and so are keys", cursor.words == "Pressing ⌘S" && cursor.view.tip == spot, otherwise: cursor.words ?? "nothing")

        // Once the cursor has gone by itself, it comes back to where it was.
        cursor.leave()
        _ = await waitUntil(1) { !cursor.isOnScreen }
        _ = await rig.call("type_text", ["text": "more"])
        check("with the cursor gone by itself, typing brings it back where it last was", cursor.isShowing && cursor.view.tip == spot && cursor.words == "Typing…"
                && !cursor.view.runningAnimations.contains("move"), otherwise: "\(cursor.isShowing), \(cursor.view.tip) for \(spot)")

        // Long typing: it stays for all of it.
        let long = String(repeating: "Dear Dana, it was good to see you. ", count: 30)
        let typing = Task { @MainActor in await rig.call("type_text", ["text": .string(long)]) }
        _ = await waitUntil(3) { rig.events.count > 40 }
        let there = cursor.isShowing
        _ = await typing.value
        check("it stays while Claude types", there && cursor.isShowing)

        // Stopped, it is gone, and nothing brings it back.
        await rig.fresh()
        _ = await rig.call("click", ["x": 300, "y": 200])
        rig.router.cancelTurn()
        _ = await rig.call("type_text", ["text": "more"])
        let gone = await waitUntil(1) { !cursor.isOnScreen }
        check("after Stop it doesn't come back", gone && rig.events.isEmpty)
        await rig.fresh()
        _ = await rig.call("type_text", ["text": "a new request"])
        check("nor in the next request, until Claude points at something again", !cursor.isOnScreen)

        // On another display the place means nothing.
        _ = await rig.call("click", ["x": 300, "y": 200])
        cursor.leaveAtOnce()
        _ = await rig.call("type_text", ["text": "more"])
        check("nor when its display has gone", !cursor.isOnScreen)
    }

    private func testLabelSettings(_ rig: FullScreenRig) async {
        let cursor = rig.cursor, label = rig.label
        await rig.fresh()
        _ = await rig.call("click", ["x": 300, "y": 200, "label": "Opening Settings"])
        let small = label.picture
        cursor.labelScale = 1.15
        let large = label.picture
        check("the label follows the chat size", (large?.size.width ?? 0) > (small?.size.width ?? 0) && (large?.size.height ?? 0) > (small?.size.height ?? 0))
        cursor.labelScale = 1
        let blue = label.picture?.image
        rig.overlay.model.accent = .orange
        check("and the accent colour, at once", label.picture?.image !== blue && label.picture != nil)
        rig.overlay.model.accent = .standard
        cursor.showsLabel = false
        check("switched off in Settings, it goes, and the cursor stays", !label.isShown && cursor.isShowing && cursor.view.shownOpacity == 1)
        cursor.leave()
        _ = await waitUntil(1) { !cursor.isOnScreen }
        _ = await rig.call("type_text", ["text": "hello"])
        check("then typing brings nothing back, and the chat says it all the same", !cursor.isOnScreen && rig.said.last == "Typing…", otherwise: "\(rig.said)")
        _ = await rig.call("click", ["x": 300, "y": 200, "label": "Opening Settings"])
        check("and a click shows the cursor alone", cursor.isShowing && !label.isShown)
        cursor.showsLabel = true
        check("switched on again, it is there at once", label.isShown && cursor.words == "Opening Settings")
        rig.router.endTurn()
        cursor.leaveAtOnce()
    }

    // MARK: Menus

    private func testChoosingFromMenus(_ rig: FullScreenRig) async {
        await rig.fresh()
        var reply = await rig.choose(["File", "Export To", "pdf..."])
        check("choose_menu chooses an item, however deep, and matches titles forgivingly", !reply.isError && rig.menus.chosen == ["PDF…"]
                && reply.text.hasPrefix("Chose File › Export To › PDF… in Pages. The screen now") && reply.hasPicture, otherwise: "\(rig.menus.chosen); \(reply.text)")
        check("without a click, a key or a movement of the pointer", rig.events.isEmpty && rig.pointer == rig.home)
        check("and asks the app away from the main thread, so one that hangs holds nothing up", rig.menus.askedOnMain == 0, otherwise: "\(rig.menus.askedOnMain) times on it")
        check("the chat says what it chooses", rig.said == ["Choosing pdf..."], otherwise: "\(rig.said)")

        rig.menus.forget()
        reply = await rig.choose(["File", "Open Recent", "Letter"])
        check("a menu that fills in late is waited for", !reply.isError && rig.menus.chosen == ["Letter"], otherwise: reply.text)
        rig.menus.forget()
        reply = await rig.choose(["File", "Save"])
        check("a dimmed item isn't chosen, and Claude is told", reply.isError && rig.menus.chosen.isEmpty && reply.text.contains("File › Save is dimmed right now"), otherwise: reply.text)
        reply = await rig.choose(["View", "Wakes Up"])
        check("unless it is no longer dimmed a moment later, as right after its app came to the front", rig.menus.chosen == ["Wakes Up"], otherwise: reply.text)
        rig.menus.forget()
        reply = await rig.choose(["File", "Exprt To", "PDF"])
        check("when nothing matches, Claude gets the titles that are there", reply.isError && rig.menus.chosen.isEmpty
                && reply.text.contains("there is no “Exprt To” in File. It has: New, Open…, Save (dimmed), Export To ▸"), otherwise: reply.text)
        reply = await rig.choose(["Fiel", "New"])
        check("also those of the menu bar", reply.isError && reply.text.contains("The menus are: Apple, Pages, File, Edit, View, Go."), otherwise: reply.text)
        reply = await rig.choose(["View"])
        check("a menu by itself is not chosen, but its items are told", reply.isError && reply.text.contains("View is a menu, not an item. It has: Show Ruler ✓, Zoom ▸, Wakes Up"), otherwise: reply.text)
        let began = Date()
        reply = await rig.choose(["File", "Never Fills", "Nothing"])
        check("one that never fills in is given up", reply.isError && reply.text.contains("File › Never Fills is empty right now") && Date().timeIntervalSince(began) < 5, otherwise: reply.text)
        reply = await rig.choose(["Apple", "Shut Down"])
        check("of an item and its twin that only shows with Option, the one the user sees is chosen", rig.menus.chosen == ["Shut Down…"], otherwise: "\(rig.menus.chosen)")
        rig.menus.forget()
        reply = await rig.choose(["Pages", "Quit"])
        check("“Quit” is “Quit Pages”", rig.menus.chosen == ["Quit Pages"], otherwise: "\(rig.menus.chosen); \(reply.text)")

        rig.menus.set(answers: false)
        reply = await rig.choose(["File", "New"])
        check("an app that doesn't answer is given up", reply.isError && reply.text.contains("Pages has no menus, or isn't answering"), otherwise: reply.text)
        rig.menus.set(takes: false)
        reply = await rig.choose(["File", "New"])
        check("and one that doesn't take it", reply.isError && reply.text.contains("Pages didn't take File › New"), otherwise: reply.text)
        rig.menus.forget()
        reply = await rig.call("choose_menu", ["path": "File"])
        let asText = await rig.call("choose_menu", [:])
        check("a path that makes no sense is explained", reply.isError && asText.isError && asText.text.contains("\"path\" must hold the titles"), otherwise: asText.text)

        // Another app by name.
        reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": "numbers"])
        check("another app's menus come with the app: it is brought to the front first", !reply.isError && rig.broughtForward == ["Numbers"] && rig.menus.chosen == ["New"]
                && reply.text.hasPrefix("Chose File › New in Numbers."), otherwise: "\(rig.broughtForward); \(reply.text)")
        await rig.fresh()
        let handBack = rig.router.handKeyboardBack
        rig.router.handKeyboardBack = { false }
        reply = await rig.choose(["File", "New"])
        let named = await rig.list([["action": "choose_menu", "path": ["File", "New"], "app": "Numbers"]])
        rig.router.handKeyboardBack = handBack
        check("nothing is chosen while a window of Wingsuit's keeps the keyboard", rig.menus.chosen.isEmpty && reply.text == ToolRouter.keyboardIsOursMessage
                && named.text.contains(ToolRouter.keyboardIsOursMessage), otherwise: "\(reply.text); \(named.text)")
        rig.bringsForward = false
        reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": "Numbers"])
        check("if it doesn't come, nothing is chosen", reply.isError && rig.menus.chosen.isEmpty && reply.text.contains("Numbers didn't come to the front"), otherwise: reply.text)
        reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": "Keynote"])
        check("nor in one that isn't open", reply.isError && reply.text.contains("“Keynote” isn't open") && rig.broughtForward == ["Numbers"], otherwise: reply.text)
        rig.front = nil
        reply = await rig.choose(["File", "New"])
        check("nor with no app in front", reply.isError && reply.text == ToolRouter.noAppForMenusMessage, otherwise: reply.text)
    }

    /// Accessibility knows an item only by its place, and an app brings a menu up to date only once a second.
    private func testMenusThatChange(_ rig: FullScreenRig) async {
        await rig.fresh()
        // Items go on coming in, in the order of the alphabet, while the one that is wanted is there already.
        let menus = rig.menus
        menus.set(pause: 0.01)    // every answer takes a moment, in which others come in
        let filling = Locked(true)
        let names = (0..<60).map { String(format: "%@ %02d", ["Affinity", "Books", "Drawings", "Editor", "Films", "Notes"][$0 % 6], $0) }
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.15)
            for name in names {
                menus.add(name, by: "Preview", sorted: true)
                Thread.sleep(forTimeInterval: 0.004)
            }
            filling.withValue { $0 = false }
        }
        var reply = await rig.choose(["Go", "Open With", "Preview"])
        check("while a menu is still being filled in, the item that was asked for is chosen, and no other", !reply.isError && menus.chosen == ["Preview"], otherwise: "\(menus.chosen); \(reply.text)")
        _ = await waitUntil(3) { !filling.withValue { $0 } }

        // One is put in above it between the last look and the choice.
        await rig.fresh()
        var again = 0
        let looks = Locked(0)
        menus.onLookingAgain { if looks.withValue({ $0 += 1; return $0 }) == 2 { menus.add("Something New", by: "New") } }
        reply = await rig.choose(["File", "New"])
        again = looks.withValue { $0 }
        check("an item that has moved along is looked for again, rather than whatever has its place", !reply.isError && menus.chosen == ["New"] && again > 2, otherwise: "\(menus.chosen) after \(again) looks; \(reply.text)")
        await rig.fresh()
        looks.withValue { $0 = 0 }
        menus.onLookingAgain { if looks.withValue({ $0 += 1; return $0 }) == 1 { menus.add("Quick Menu", by: "File") } }
        reply = await rig.choose(["File", "Export To", "Word…"])
        check("so is one whose menu has moved along", !reply.isError && menus.chosen == ["Word…"], otherwise: "\(menus.chosen); \(reply.text)")
        await rig.fresh()
        looks.withValue { $0 = 0 }
        menus.onLookingAgain { menus.add("Item \(looks.withValue { $0 += 1; return $0 })", by: "New") }
        reply = await rig.choose(["File", "New"])
        check("in a menu that keeps changing nothing is chosen, and Claude is told", reply.isError && menus.chosen.isEmpty && reply.text.contains("the menu keeps changing"), otherwise: "\(menus.chosen); \(reply.text)")
        await rig.fresh()
        looks.withValue { $0 = 0 }
        menus.onLookingAgain {
            looks.withValue { $0 += 1 }
            menus.add("Item", by: "New")
        }
        let stopping = Task { @MainActor in await rig.choose(["File", "New"]) }
        _ = await waitUntil(2) { looks.withValue { $0 } > 0 }
        rig.router.cancelTurn()
        reply = await stopping.value
        check("Stop ends the looking", reply.isError && menus.chosen.isEmpty && reply.text.contains("was stopped"), otherwise: reply.text)

        // Asked again right after the first action, the app still has the menu as it was before: Copy is dimmed until
        // everything is selected.
        let copying: JSONValue = ["action": "choose_menu", "path": ["Edit", "Copy"]]
        for selecting in [[["action": "choose_menu", "path": ["Edit", "Select All"]], copying],
                          [["action": "choose_menu", "path": ["Edit", "Undo"]], ["action": "press_key", "keys": "cmd+a"], copying]] as [JSONValue] {
            await rig.fresh()
            let copy = MenuEntry(title: "Copy", key: "C")
            menus.onChosen { if $0 == "Select All" { menus.change("Copy", to: copy) } }
            rig.onEvent = { if $0.type == .keyUp { menus.change("Copy", to: copy) } }
            reply = await rig.list(selecting)
            rig.onEvent = { _ in }
            check("what can be chosen only since the action before is chosen in the same list", reply.text.hasPrefix("Did all ") && menus.chosen.last == "Copy", otherwise: "\(menus.chosen); \(reply.text)")
        }
        await rig.fresh()
        _ = await rig.choose(["Go", "Open With"])
        menus.change("Safari", to: MenuEntry(title: "Safari Technology"))
        reply = await rig.choose(["Go", "Open With", "Safari Technology"])
        check("and so is one that is there only since then", !reply.isError && menus.chosen == ["Safari Technology"], otherwise: "\(menus.chosen); \(reply.text)")
        await rig.fresh()
        let began = Date()
        reply = await rig.choose(["File", "New"])
        let took = Date().timeIntervalSince(began)
        check("an item that is there and not dimmed isn't waited for", !reply.isError && took < 1.5, String(format: "%.2f s with the picture", took))
    }

    /// An app that is busy takes its time for each answer.
    private func testMenusOfSlowApps(_ rig: FullScreenRig) async {
        await rig.fresh()
        rig.menus.set(pausePerItem: 0.1)    // eight seconds for all of the longest menu
        var began = Date()
        var reply = await rig.choose(["Go", "Everything", "Place 80"])
        var took = Date().timeIntervalSince(began)
        check("an app that takes too long to say what is in a menu is given up", reply.isError && reply.text.contains("Pages takes too long") && rig.menus.chosen.isEmpty && took < MenuChooser.longestSearch + 1,
              otherwise: String(format: "%.1f s; %@", took, reply.text))
        await rig.fresh()
        rig.menus.set(pausePerItem: 0.1)
        let choosing = Task { @MainActor in await rig.choose(["Go", "Everything", "Place 80"]) }
        await snooze(1.5)
        began = Date()
        rig.router.cancelTurn()
        reply = await choosing.value
        took = Date().timeIntervalSince(began)
        let told = rig.menus.told
        await snooze(0.5)
        check("Stop ends the reading, and the app is asked nothing more", reply.isError && reply.text.contains("was stopped") && took < 1 && rig.menus.told <= told + 1,
              otherwise: String(format: "%.2f s, then %d more; %@", took, rig.menus.told - told, reply.text))
    }

    private func testMenusFollowTheRules(_ rig: FullScreenRig) async {
        // The mode.
        for mode in [AssistMode.guide, .answer] {
            await rig.fresh(mode: mode)
            let reply = await rig.choose(["File", "New"])
            check("in “\(mode.title)” nothing is chosen from a menu", reply.isError && rig.menus.chosen.isEmpty && reply.text.contains("must not operate the computer"), otherwise: reply.text)
        }
        // The user's OK.
        await rig.fresh(ask: .everyAction)
        var reply = await rig.choose(["file", "export to", "pdf"])
        check("with “Before every action”, the user is asked with the titles as the app has them", rig.questions == ["Choose File › Export To › PDF… in Pages"]
                && rig.menus.chosen == ["PDF…"], otherwise: "\(rig.questions); \(reply.text)")
        reply = await rig.choose(["File", "Nonsense"])
        check("and not about an item that isn't there", rig.questions.count == 1 && reply.isError && reply.text.contains("there is no “Nonsense”"), otherwise: "\(rig.questions)")
        reply = await rig.choose(["File", "Save"])
        check("nor a dimmed one", rig.questions.count == 1 && reply.text.contains("dimmed"), otherwise: "\(rig.questions)")
        rig.menus.forget()
        rig.answer = { _ in .denied }
        reply = await rig.choose(["File", "New"], useID: "no")
        check("a no is a no", reply.text.hasPrefix("DENIED.") && rig.menus.chosen.isEmpty && rig.router.didRefuse("no"), otherwise: reply.text)
        await rig.fresh(ask: .everyAction)
        rig.answer = { [unowned rig] _ in
            rig.focus.app = 600
            rig.front = rig.others[0]
            return .allowed
        }
        reply = await rig.choose(["File", "New"])
        check("if the user goes to another app while deciding, nothing is chosen there", rig.menus.chosen.isEmpty && reply.isError, otherwise: reply.text)

        for blank in ["", " "] {
            await rig.fresh(ask: .everyAction)
            rig.answer = { [unowned rig] _ in
                rig.focus.app = 600
                rig.front = rig.others[0]
                return .allowed
            }
            reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": .string(blank)])
            check("nor with an app that Claude names with nothing", rig.questions == ["Choose File › New in Pages"] && rig.menus.chosen.isEmpty && reply.isError, otherwise: "\(rig.questions); \(rig.menus.chosen); \(reply.text)")
            await rig.fresh()
            rig.router.sendKeysOnly(to: SelectionSource(appName: "Pages", processID: 500))
            rig.front = rig.others[0]
            reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": .string(blank)])
            check("and during a Rewrite nothing is chosen in any other app than the one with the selection", rig.menus.chosen.isEmpty && reply.isError && reply.text.contains("no longer in front"), otherwise: "\(rig.menus.chosen); \(reply.text)")
        }

        // Off-limits apps.
        await rig.fresh()
        rig.offLimits = ["test.wingsuit.pages"]
        reply = await rig.choose(["File", "New"])
        check("nothing is chosen in an off-limits app", reply.isError && rig.menus.chosen.isEmpty && reply.text == OffLimits.refusal("Pages"), otherwise: reply.text)
        await rig.fresh()
        rig.offLimits = ["test.wingsuit.numbers"]
        reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": "Numbers"])
        check("nor is it brought forward for that", reply.isError && rig.broughtForward.isEmpty && reply.text == OffLimits.refusal("Numbers"), otherwise: reply.text)
        let byName = rig.router.menuHooks.app
        rig.router.menuHooks.app = { [unowned rig] _ in rig.others[0] }
        reply = await rig.call("choose_menu", ["path": ["File", "New"], "app": "The spreadsheet"])
        rig.router.menuHooks.app = byName
        check("by whatever name Claude knows it", reply.isError && rig.broughtForward.isEmpty && rig.menus.chosen.isEmpty && reply.text == OffLimits.refusal("Numbers"), otherwise: reply.text)

        // Stop, while the app is still being asked.
        for locks in [false, true] {
            await rig.fresh()
            rig.menus.set(pause: 0.25)
            let choosing = Task { @MainActor in await rig.choose(["File", "Export To", "PDF"]) }
            await snooze(0.35)
            if locks { rig.isLocked = true } else { rig.router.cancelTurn() }
            reply = await choosing.value
            check(locks ? "nor once the Mac is locked" : "after Stop nothing is chosen", reply.isError && rig.menus.chosen.isEmpty && reply.text.contains("was stopped"), otherwise: reply.text)
        }
        // Another app comes to the front meanwhile.
        await rig.fresh()
        rig.menus.set(pause: 0.2)
        let choosing = Task { @MainActor in await rig.choose(["File", "New"], useID: "elsewhere") }
        await snooze(0.25)
        rig.front = rig.others[0]
        reply = await choosing.value
        check("nor once another app is in front, and Claude sees why", !reply.isError && reply.hasPicture && rig.menus.chosen.isEmpty && reply.text.hasPrefix(ToolRouter.otherAppInFrontMessage)
                && rig.router.didEndEarly("elsewhere"), otherwise: reply.text)

        // In a list.
        await rig.fresh()
        var chosenAt: Double?
        reply = await rig.list([["action": "type_text", "text": "hello"], ["action": "choose_menu", "path": ["File", "New"]], ["action": "type_text", "text": "x"]])
        chosenAt = rig.of(.keyDown).last?.at
        let gap = (chosenAt ?? 0) - (rig.of(.keyDown).dropLast().last?.at ?? 0)
        check("in a list it takes its turn, after what was typed has arrived", reply.text.hasPrefix("Did all 3 actions: 1. Typed the text. 2. Chose File › New in Pages. 3. Typed the text.")
                && rig.menus.chosen == ["New"] && gap > 0.15, otherwise: "\(reply.text); \(gap) s")
        rig.menus.forget()
        reply = await rig.list([["action": "choose_menu", "path": ["File", "Exprt"]], ["action": "type_text", "text": "x"]])
        check("one that can't be done ends the list, and Claude gets the titles", reply.text.hasPrefix("Did 0 of 2. Then: Nothing was chosen: there is no “Exprt” in File") && rig.of(.keyDown).isEmpty,
              otherwise: reply.text)
        reply = await rig.list([["action": "wait", "seconds": 0.2], ["action": "choose_menu", "path": []]])
        check("a path that makes no sense keeps the list from starting", reply.text.hasPrefix("Nothing was done. Action 2 (choose_menu): \"path\" must hold"), otherwise: reply.text)
        await rig.fresh(ask: .everyAction)
        _ = await rig.list([["action": "click", "x": 300, "y": 200], ["action": "choose_menu", "path": ["File", "New"]]])
        check("the question about a list names it", rig.questions == ["Do these 2 things, one after another:\n1. Click the circled spot\n2. Choose File › New"], otherwise: "\(rig.questions)")
        rig.focus.clicks = 7
        await rig.fresh()
        rig.onEvent = { [unowned rig] event in if event.type == .keyDown { rig.focus.app = 600 } }
        reply = await rig.list([["action": "type_text", "text": "a"], ["action": "choose_menu", "path": ["File", "New"]]])
        check("a list doesn't choose in an app that came to the front meanwhile", rig.menus.chosen.isEmpty && reply.text.contains("another app came to the front"), otherwise: reply.text)
    }

    /// With “Before every action”, the item the user was shown is the one that is chosen, or none is.
    private func testAllowedMenuItems(_ rig: FullScreenRig) async {
        let menus = rig.menus
        await rig.fresh(ask: .everyAction)
        var reply = await rig.choose(["Edit", "Undo"])
        check("the user is asked about the item as the app has it, and that is chosen", rig.questions == ["Choose Edit › Undo Typing in Pages"] && menus.chosen == ["Undo Typing"] && !reply.isError, otherwise: "\(rig.questions); \(menus.chosen)")
        for (name, changed) in [("another title", MenuEntry(title: "Undo Move to Trash", key: "Z")), ("one that no longer asks first", MenuEntry(title: "Undo Typing…", key: "Z"))] {
            await rig.fresh(ask: .everyAction)
            rig.answer = { _ in
                menus.change("Undo Typing", to: changed)
                await snooze(1.1)
                return .allowed
            }
            reply = await rig.choose(["Edit", "Undo"], useID: name)
            check("if it has \(name) by then, nothing is chosen, and Claude sees how things are", menus.chosen.isEmpty && !reply.isError && reply.hasPicture && rig.router.didEndEarly(name) && !rig.router.didRefuse(name)
                    && reply.text.contains("What the user allowed can't be done any more") && reply.text.contains(changed.title), otherwise: "\(menus.chosen); \(reply.text)")
        }
        rig.answer = { _ in .allowed }
        reply = await rig.choose(["Edit", "Undo"])
        check("and is asked about it anew", rig.questions.last == "Choose Edit › Undo Typing… in Pages" && menus.chosen == ["Undo Typing…"], otherwise: "\(rig.questions); \(menus.chosen)")
        // By its place, it is another item once one is put in above it.
        await rig.fresh(ask: .everyAction)
        rig.answer = { _ in
            menus.add("Delete Everything", by: "New")
            return .allowed
        }
        reply = await rig.choose(["File", "New"])
        check("one that has moved along meanwhile is found where it is now", menus.chosen == ["New"], otherwise: "\(menus.chosen); \(reply.text)")
        // Another app than the one in front: asked about in Claude's words, and found by those.
        await rig.fresh(ask: .everyAction)
        reply = await rig.call("choose_menu", ["path": ["Edit", "undo"], "app": "Numbers"])
        check("in another app it is asked about as Claude has it", rig.questions == ["Choose Edit › undo in Numbers"] && menus.chosen == ["Undo Typing"], otherwise: "\(rig.questions); \(menus.chosen); \(reply.text)")
    }

    // MARK: Held keys and buttons

    private func testHeldKeys(_ rig: FullScreenRig) async {
        await rig.fresh()
        _ = await rig.call("press_key", ["keys": "space"])
        let press = rig.seconds(from: .keyDown, to: .keyUp)
        check("a key goes down for long enough that a game notices", rig.keys() == "+49 -49" && press >= HandTiming.press - 0.003 && press < 0.25, String(format: "%.0f ms", press * 1000))
        // Several in a row: in a game each lasts as long, and it comes up for as long in between. Anywhere else, such as
        // down a list, they are as quick as they always were.
        for inGame in [true, false] {
            rig.input.appHidesPointerForTesting = inGame
            _ = await rig.call("press_key", ["keys": "down", "repeat": 10])
            let downs = rig.of(.keyDown).map(\.at), ups = rig.of(.keyUp).map(\.at)
            let shortest = (down: zip(downs, ups).map { $1 - $0 }.min() ?? 0, up: zip(ups, downs.dropFirst()).map { $1 - $0 }.min() ?? 0)
            let least = inGame ? (HandTiming.press, HandTiming.betweenPresses) : (HandTiming.quickPress, HandTiming.betweenQuickPresses)
            // On a busy Mac some take longer. The shortest of ten doesn't.
            let isRight = shortest.down >= least.0 - 0.003 && shortest.up >= least.1 - 0.003 && (inGame || shortest.down < HandTiming.press - 0.006 && shortest.up < HandTiming.betweenPresses - 0.002)
            check(inGame ? "in a game, each of several presses is long enough, and so is the time between them" : "nowhere else are they any slower than they always were",
                  downs.count == 10 && ups.count == 10 && isRight, String(format: "%d, down for %.0f ms and up for %.0f at the shortest, %.0f ms in all", downs.count, shortest.down * 1000, shortest.up * 1000, ((ups.last ?? 99) - (downs.first ?? 0)) * 1000))
        }
        rig.input.appHidesPointerForTesting = false
        let display = Displays.bounds(CGMainDisplayID())
        rig.windows = { [self.window(500, display, layer: 25)] }
        let covers = rig.router.aGameSeemsToBeInFront
        rig.windows = { [self.window(500, display)] }
        check("an app that covers the menu bar passes for a game, and one in full screen doesn't", covers && !rig.router.aGameSeemsToBeInFront)
        _ = await rig.call("type_text", ["text": "a\nb"])
        let returns = rig.events.filter { $0.event.getIntegerValueField(.keyboardEventKeycode) == 36 }
        let returnDown = (returns.last?.at ?? 99) - (returns.first?.at ?? 0)
        _ = await rig.call("type_text", ["text": "a", "press_enter": true])
        let after = rig.events.filter { $0.event.getIntegerValueField(.keyboardEventKeycode) == 36 }
        let afterDown = (after.last?.at ?? 99) - (after.first?.at ?? 0)
        check("while typing is as quick as ever, also Return after it", returns.count == 2 && returnDown < HandTiming.press - 0.005 && after.count == 2 && afterDown < HandTiming.press - 0.005,
              String(format: "Return is down for %.0f and %.0f ms", returnDown * 1000, afterDown * 1000))
        _ = await rig.call("press_key", ["keys": "down", "repeat": 30])
        let long = (rig.of(.keyDown).last?.at ?? 99) - (rig.of(.keyDown).first?.at ?? 0)
        check("and so is a long run of presses", rig.of(.keyDown).count == 30 && long < 3.2, String(format: "%.2f s for 30", long))

        // Held for a time, it repeats as on any keyboard.
        var reply = await rig.call("press_key", ["keys": "w", "hold_seconds": 1.2])
        let held = rig.seconds(from: .keyDown, to: .keyUp)
        let repeats = rig.keys().components(separatedBy: "*").count - 1
        check("a key can be held", held >= 1.19 && held < 1.7 && reply.text.hasPrefix("Held W for 1.2 seconds.") && rig.keys().hasPrefix("+13") && rig.keys().hasSuffix("-13") && rig.letGoOfEverything,
              otherwise: String(format: "%.2f s; %@; %@", held, rig.keys(), reply.text))
        check("and repeats meanwhile, as often as chosen in Keyboard settings", NSEvent.keyRepeatDelay >= 1 || repeats >= 1, otherwise: rig.keys())
        check("the chat says so", rig.said.last == "Holding W", otherwise: "\(rig.said)")

        // Several at once: walk, run and jump.
        reply = await rig.call("press_key", ["keys": "space", "hold_keys": ["w", "shift"], "hold_seconds": 0.4])
        check("several keys can be held at once, and all come up again", rig.keys() == "+56 +13 +49 -49 -13 -56" && reply.text.hasPrefix("Held W, Shift and Space for 0.4 seconds."),
              otherwise: "\(rig.keys()); \(reply.text)")
        check("with the marks of the modifier on the others", rig.of(.keyDown).allSatisfy { $0.event.flags.contains(.maskShift) })
        reply = await rig.call("press_key", ["keys": "space", "hold_keys": ["w"], "repeat": 3])
        check("one can be pressed again and again while another is held", rig.keys() == "+13 +49 -49 +49 -49 +49 -49 -13" && reply.text.hasPrefix("Pressed Space 3 times while holding W."),
              otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.call("press_key", ["keys": "shift", "hold_seconds": 0.3])
        check("a modifier can be held by itself", rig.keys() == "+56 -56" && !reply.isError, otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.call("press_key", ["keys": "w", "hold_keys": ["ж"], "hold_seconds": 1])
        check("nothing goes down unless this keyboard has all the keys", reply.isError && rig.events.isEmpty && reply.text.contains("“ж”"), otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.call("press_key", ["keys": "w", "hold_seconds": 5, "repeat": 5])
        check("nor for longer than ten seconds in all", reply.isError && rig.events.isEmpty && reply.text.contains("25 seconds"), otherwise: reply.text)

        // Let go at once, whatever ends it.
        let endings: [(name: String, end: () -> Void, says: String)] = [
            ("Stop", { rig.router.cancelTurn() }, "The keys were let go after"),
            ("the Mac locking", { rig.isLocked = true }, "The keys were let go after"),
            ("another app coming to the front", { rig.focus.app = 900 }, "The keys were let go after"),
            ("an off-limits app getting the keyboard", { rig.offLimits = ["test.wingsuit.pages"] }, "The keys were let go after"),
        ]
        for ending in endings {
            await rig.fresh()
            let holding = Task { @MainActor in await rig.call("press_key", ["keys": "space", "hold_keys": ["w", "shift"], "hold_seconds": 8], useID: ending.name) }
            _ = await waitUntil(2) { rig.of(.keyDown).count >= 2 }
            await snooze(0.15)
            let ended = ProcessInfo.processInfo.systemUptime
            ending.end()
            reply = await holding.value
            let took = (rig.events.last?.at ?? 99) - ended
            check("\(ending.name) lets go of every key at once", rig.letGoOfEverything && took < 0.5 && reply.text.contains(ending.says), otherwise: "\(rig.keys()); \(String(format: "%.2f", took)) s; \(reply.text)")
        }
        await rig.fresh()
        let quitting = Task { @MainActor in await rig.call("press_key", ["keys": "space", "hold_keys": ["w"], "hold_seconds": 5]) }
        _ = await waitUntil(2) { rig.of(.keyDown).count >= 2 }
        rig.input.releaseEverything()
        check("so does quitting", rig.letGoOfEverything, otherwise: rig.keys())
        rig.router.cancelTurn()
        _ = await quitting.value
    }

    /// Keys as games need them, whatever else they are for.
    private func testKeysForGames(_ rig: FullScreenRig) async {
        // Wingsuit's own shortcut, Control-Space for example: macOS would hand it to Wingsuit, and never to the game.
        await rig.fresh()
        var log: [String] = []
        rig.input.ownShortcuts = InputController.OwnShortcuts(
            haveKeys: { keyCode, flags in keyCode == 49 && flags.intersection([.maskControl, .maskShift, .maskCommand, .maskAlternate]) == .maskControl },
            setAside: { log.append($0 == nil ? "back" : "aside") })
        rig.onEvent = { event in
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            if event.type == .keyDown || event.type == .keyUp { log.append("\(event.type == .keyDown ? "+" : "-")\(key)") }
        }
        var reply = await rig.call("press_key", ["keys": "space", "hold_keys": ["w", "ctrl"]])
        check("a shortcut of Wingsuit's own is set aside while Claude presses its keys in a game", !reply.isError && log == ["aside", "+13", "+49", "-49", "-13", "back"], otherwise: "\(log); \(reply.text)")
        log = []
        _ = await rig.call("press_key", ["keys": "ctrl+space"])
        check("and as a shortcut that is meant for the app in front", log == ["aside", "+49", "-49", "back"], otherwise: "\(log)")
        log = []
        _ = await rig.call("press_key", ["keys": "space", "hold_keys": ["w"]])
        _ = await rig.call("press_key", ["keys": "ctrl+a"])
        check("for no other keys", !log.contains("aside") && !log.contains("back"), otherwise: "\(log)")
        log = []
        let holding = Task { @MainActor in await rig.call("press_key", ["keys": "space", "hold_keys": ["ctrl"], "hold_seconds": 8]) }
        _ = await waitUntil(2) { log.contains("+49") }
        rig.router.cancelTurn()
        _ = await holding.value
        check("stopped on the way, it is back too", log.first == "aside" && log.last == "back" && rig.letGoOfEverything, otherwise: "\(log)")

        let center = HotKeyCenter()
        defer { center.invalidate() }
        let unusual = HotKeyChoice(keyCode: UInt32(NamedKey.f11.keyCode), modifiers: [.control, .option, .shift, .command])
        if center.register(unusual) {
            let slots = center.slots(withKey: unusual.keyCode, [.control, .option, .shift, .command, .capsLock])
            check("a shortcut is known by its keys", slots == [.main] && center.slots(withKey: unusual.keyCode, [.control]).isEmpty && center.slots(withKey: 49, unusual.modifiers).isEmpty)
            center.stepAside(slots)
            let isAside = !center.isListening(for: .main) && center.registered == unusual
            let isBack = center.comeBack() && center.isListening(for: .main) && center.registered == unusual
            check("set aside, macOS has its keys back, and it stays the one that is chosen", isAside && isBack, otherwise: "\(isAside), \(isBack)")
            center.stepAside(slots)
            center.unregister()
            check("given up meanwhile, it doesn't come back", center.comeBack() && !center.isListening(for: .main) && center.registered == nil)
        } else {
            skip("a shortcut of Wingsuit's own steps aside", "macOS refused the practice shortcut")
        }

        // A layout without the letters that games use, such as a Russian one.
        await rig.fresh()
        KeyboardLayout.lackingForTesting = ["w", "a", "s", "d"]
        defer { KeyboardLayout.lackingForTesting = [] }
        reply = await rig.call("press_key", ["keys": "w", "hold_seconds": 0.2])
        check("on a keyboard without the letter, a key that is held is the one at its place", !reply.isError && rig.keys().hasPrefix("+13") && rig.keys().hasSuffix("-13"), otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.call("press_key", ["keys": "d", "hold_keys": ["w"]])
        check("and so is one that is pressed meanwhile", rig.keys() == "+13 +2 -2 -13", otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.list([["action": "press_key", "keys": "a", "hold_seconds": 0.2]])
        check("in a list too", !reply.isError && rig.keys().hasPrefix("+0"), otherwise: "\(rig.keys()); \(reply.text)")
        reply = await rig.call("press_key", ["keys": "w"])
        check("by itself it could be meant as a letter: Claude hears of both ways", reply.isError && rig.events.isEmpty && reply.text.contains("use type_text") && reply.text.contains("hold_seconds"), otherwise: reply.text)

        // A shortcut whose modifier is held along with it may bring another app forward, as ⌘Tab does.
        for keys in [["action": "press_key", "keys": "cmd+tab"], ["action": "press_key", "keys": "tab", "hold_keys": ["cmd"]]] as [JSONValue] {
            await rig.fresh()
            rig.onEvent = { [unowned rig] event in
                guard event.type == .keyUp, event.getIntegerValueField(.keyboardEventKeycode) == 48 else { return }
                rig.focus.app = 600
                rig.front = rig.others[0]
            }
            reply = await rig.list([["action": "type_text", "text": "a"], keys, ["action": "type_text", "text": "b"]])
            rig.onEvent = { _ in }
            check("typing goes on in the app that Claude's own keys brought forward", reply.text.hasPrefix("Did all 3 actions") && rig.said == ["Typing…", "Pressing ⌘⇥", "Typing…"], otherwise: "\(rig.said); \(reply.text)")
        }
    }

    private func testHeldButtons(_ rig: FullScreenRig) async {
        await rig.fresh()
        _ = await rig.call("click", ["x": 300, "y": 200])
        let press = rig.seconds(from: .leftMouseDown, to: .leftMouseUp)
        check("a click is long enough for a game to notice too", press >= HandTiming.press - 0.003 && press < 0.25, String(format: "%.0f ms", press * 1000))

        // Held for longer than the pointer's own clock would hide it.
        let byTheClock = rig.input.lending.cloak.record.byTheClock
        var wasHidden = true, pressed = false
        rig.onEvent = { [unowned rig] event in
            guard event.type == .leftMouseDown else { return }
            Task { @MainActor in
                await snooze(1.4)
                wasHidden = rig.input.lending.cloak.isHidden
                pressed = rig.cursor.view.isPressed
            }
        }
        var reply = await rig.call("click", ["x": 300, "y": 200, "hold_seconds": 1.7])
        let held = rig.seconds(from: .leftMouseDown, to: .leftMouseUp)
        check("a button can be held, with Claude's cursor pressed and the user's pointer hidden for all of it",
              held >= 1.69 && held < 2.3 && wasHidden && pressed && rig.input.lending.cloak.record.byTheClock == byTheClock && reply.text.hasPrefix("Clicked and held for 1.7 seconds."),
              otherwise: "\(String(format: "%.2f", held)) s, hidden \(wasHidden), pressed \(pressed); \(reply.text)")
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("then the cursor comes up again, and the pointer is back", !rig.cursor.view.isPressed && rig.pointer == rig.home && rig.letGoOfEverything)

        // The user's hand comes first.
        await rig.fresh()
        let holding = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200, "hold_seconds": 8], useID: "theirs") }
        _ = await waitUntil(2) { !rig.of(.leftMouseDown).isEmpty }
        await snooze(0.3)
        rig.input.userMovesForTesting = true
        reply = await holding.value
        check("the user moving the mouse ends it, and Claude is told", rig.letGoOfEverything && rig.seconds(from: .leftMouseDown, to: .leftMouseUp) < 2 && !reply.isError
                && reply.text.contains("of 8 seconds. The user took the mouse") && rig.router.didEndEarly("theirs"), otherwise: reply.text)
        await rig.fresh()
        let stopping = Task { @MainActor in await rig.call("click", ["x": 300, "y": 200, "hold_seconds": 8]) }
        _ = await waitUntil(2) { !rig.of(.leftMouseDown).isEmpty }
        rig.router.cancelTurn()
        reply = await stopping.value
        check("and so does Stop", rig.letGoOfEverything && rig.seconds(from: .leftMouseDown, to: .leftMouseUp) < 1 && reply.isError && reply.text.contains("The button was let go after"), otherwise: reply.text)

        // With other buttons, and slowly.
        await rig.fresh()
        reply = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400, "button": "right", "seconds": 0.8])
        let took = rig.seconds(from: .rightMouseDown, to: .rightMouseUp)
        check("a drag can be made with the right button, and take its time", rig.of(.rightMouseDown).count == 1 && rig.of(.rightMouseUp).count == 1 && rig.of(.rightMouseDragged).count > 20
                && rig.of(.leftMouseDown, .leftMouseDragged, .leftMouseUp).isEmpty && took > 0.85 && took < 1.8 && !reply.isError, otherwise: "\(rig.of(.rightMouseDragged).count) moves in \(took) s; \(reply.text)")
        check("and ends right where it should", near(rig.of(.rightMouseUp).last?.event.location, rig.place(600, 400)) && near(rig.of(.rightMouseDragged).last?.event.location, rig.place(600, 400)))
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400, "button": "middle"])
        check("or with the middle one, as briskly as ever", rig.of(.otherMouseDown).count == 1 && rig.of(.otherMouseDragged).count == InputController.dragMoves && rig.letGoOfEverything)
        // A long drag gives way to the user's hand too.
        await rig.fresh()
        let long = Task { @MainActor in await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400, "seconds": 6], useID: "their drag") }
        _ = await waitUntil(2) { rig.of(.leftMouseDragged).count > 5 }
        rig.input.userMovesForTesting = true
        reply = await long.value
        check("the user moving the mouse ends a long drag, which goes back and lets go where it began", rig.letGoOfEverything && near(rig.events.last?.event.location, rig.place(200, 200))
                && rig.seconds(from: .leftMouseDown, to: .leftMouseUp) < 3 && !reply.isError && reply.text.hasPrefix(ToolRouter.dragTakenBack + ToolRouter.userTookMouse) && rig.router.didEndEarly("their drag"),
              otherwise: reply.text)
        for button in ["left", "right"] {
            await rig.fresh()
            let dragging = Task { @MainActor in await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400, "button": .string(button), "seconds": 5]) }
            _ = await waitUntil(2) { rig.of(.leftMouseDragged, .rightMouseDragged).count > 5 }
            rig.router.cancelTurn()
            reply = await dragging.value
            check("stopped on the way, a slow \(button) drag goes back and lets go where it began", rig.letGoOfEverything && near(rig.events.last?.event.location, rig.place(200, 200))
                    && reply.text.hasPrefix(ToolRouter.dragTakenBack), otherwise: reply.text)
        }
    }

    // MARK: Movement

    private func testMovementsForGames(_ rig: FullScreenRig) async {
        await rig.fresh()
        _ = await rig.call("click", ["x": 300, "y": 200])
        let spot = rig.place(300, 200)
        let way = MouseSteps.moved(from: rig.home, to: spot)
        check("every event says how far the mouse has moved: on the way to a click", rig.movement(.mouseMoved) == way && rig.movement(.leftMouseDown, .leftMouseUp) == MouseSteps.Step(dx: 0, dy: 0),
              otherwise: "\(rig.movement(.mouseMoved)) for \(way)")
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        _ = await rig.call("drag", ["from_x": 200, "from_y": 200, "to_x": 600, "to_y": 400])
        let along = MouseSteps.moved(from: rig.place(200, 200), to: rig.place(600, 400))
        check("and along a drag, where it adds up to the whole way", rig.movement(.leftMouseDragged) == along, otherwise: "\(rig.movement(.leftMouseDragged)) for \(along)")

        // In place: nothing moves.
        await rig.fresh()
        var reply = await rig.call("click", ["in_place": true, "button": "right"])
        check("a click in place moves nothing: it is made where the pointer is", rig.kinds() == [.rightMouseDown, .rightMouseUp] && rig.events.allSatisfy { $0.event.location == rig.home }
                && rig.movement(.rightMouseDown, .rightMouseUp) == MouseSteps.Step(dx: 0, dy: 0) && reply.text.hasPrefix("Clicked."), otherwise: "\(rig.kinds().map(\.rawValue)); \(reply.text)")
        check("and Claude's cursor doesn't come for it", !rig.cursor.isOnScreen && rig.said == ["Right-clicking"], otherwise: "\(rig.said)")
        reply = await rig.list([["action": "click", "x": 300, "y": 200], ["action": "click", "in_place": true]])
        check("after a click elsewhere, it waits until the pointer is back", reply.text.hasPrefix("Did all 2 actions") && rig.of(.leftMouseDown).count == 2 && near(rig.of(.leftMouseDown).last?.event.location, rig.home),
              otherwise: "\(rig.of(.leftMouseDown).map(\.event.location)); \(reply.text)")
        _ = await waitUntil(1) { !rig.input.lending.isOut }

        // By an amount, in the pixels of the picture.
        await rig.fresh()
        reply = await rig.call("move_mouse", ["by_x": 240, "by_y": -60])
        let scale = Displays.bounds(CGMainDisplayID()).width / Double(rig.router.lastMapping?.imageWidth ?? 1)
        let moved = rig.movement(.mouseMoved)
        check("the mouse can move by an amount, in many small moves that add up to it", rig.kinds().allSatisfy { $0 == .mouseMoved } && rig.events.count > 15
                && abs(moved.dx - Int((240 * scale).rounded())) <= 1 && abs(moved.dy - Int((-60 * scale).rounded())) <= 1 && reply.text.hasPrefix("Moved the mouse 240 to the right and 60 up."),
              otherwise: "\(rig.events.count) moves, \(moved); \(reply.text)")
        let back = await waitUntil(1) { !rig.input.lending.isOut }
        check("then the user's pointer is back where it was", back && near(rig.pointer, rig.home, within: 0.01), otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")
        reply = await rig.call("move_mouse", ["by_x": 100, "x": 5, "y": 5])
        check("to a place or by an amount, not both", reply.isError && rig.events.isEmpty && reply.text.contains("not both"), otherwise: reply.text)

        // A game puts the pointer back in the middle all the time: that is nobody's movement.
        await rig.fresh()
        let middle = CGPoint(x: 720, y: 450)
        rig.input.pointerForTesting = middle
        rig.input.userMovesForTesting = false
        rig.input.appHidesPointerForTesting = true
        rig.onEvent = { [unowned rig] event in if event.type == .mouseMoved { rig.input.pointerForTesting = middle } }
        _ = await rig.call("move_mouse", ["by_x": 300])
        let turned = rig.movement(.mouseMoved)
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("a game that keeps the pointer in the middle gets the whole movement, and the pointer stays where the game has it", abs(turned.dx - Int((300 * scale).rounded())) <= 1 && rig.pointer == middle
                && rig.events.allSatisfy { abs($0.event.location.x - middle.x) <= CGFloat(MouseSteps.usualLength + 1) },
              otherwise: "\(turned), pointer \(rig.pointer.map { "\($0)" } ?? "?"), \(rig.events.map(\.event.location.x).max() ?? 0)")
        _ = await rig.call("drag", ["from_x": 500, "from_y": 300, "to_x": 800, "to_y": 300, "button": "right"])
        rig.onEvent = { _ in }
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("after a drag in such a game too", rig.pointer == middle, otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")

        // Where nobody takes over the mouse, a move that hasn't got through yet is not lost.
        await rig.fresh()
        var late: [CGPoint] = []
        rig.onEvent = { [unowned rig] event in
            guard event.type == .mouseMoved else { return }
            late.append(event.location)
            rig.input.pointerForTesting = late.count > 1 ? late[late.count - 2] : rig.home
        }
        _ = await rig.call("move_mouse", ["by_x": 120])
        rig.onEvent = { _ in }
        check("elsewhere, a move that takes a moment to get through isn't lost", near(late.last, CGPoint(x: rig.home.x + 120 * scale, y: rig.home.y), within: 1.5), otherwise: "\(late.last.map { "\($0)" } ?? "none")")

        // In a list: turn, then click there.
        await rig.fresh()
        reply = await rig.list([["action": "move_mouse", "by_x": 80], ["action": "click", "in_place": true]])
        check("in a list, a click in place is made where the movement ended", reply.text.hasPrefix("Did all 2 actions") && near(rig.of(.leftMouseDown).first?.event.location, CGPoint(x: rig.home.x + 80 * scale, y: rig.home.y), within: 2),
              otherwise: "\(rig.of(.leftMouseDown).first.map { "\($0.event.location)" } ?? "none"); \(reply.text)")
        let between = (rig.of(.leftMouseDown).first?.at ?? 99) - (rig.of(.mouseMoved).last?.at ?? 0)
        check("and right after it: a game waits for nobody", between < 0.25, String(format: "%.0f ms", between * 1000))
        await rig.fresh()
        let moving = Task { @MainActor in await rig.call("move_mouse", ["by_x": 2500]) }
        _ = await waitUntil(2) { rig.events.count > 10 }
        rig.router.cancelTurn()
        reply = await moving.value
        let sent = rig.events.count
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("Stop ends a movement at once", reply.isError && sent < 60 && near(rig.pointer, rig.home, within: 0.01), otherwise: "\(sent) moves; \(reply.text)")
        await rig.fresh(ask: .everyAction)
        _ = await rig.call("move_mouse", ["by_x": -200])
        check("with “Before every action” it is asked about, with nothing to circle", rig.questions == ["Move the mouse 200 to the left"], otherwise: "\(rig.questions)")
    }

    /// Where something is done that has no place of its own: never in another app than the one in front.
    private func testPlacesInGames(_ rig: FullScreenRig) async {
        let display = Displays.bounds(CGMainDisplayID())
        let game = CGRect(x: 40, y: 60, width: 420, height: 320), other = CGRect(x: 500, y: 60, width: 700, height: 700)
        let inWindow: () -> [WindowFacts] = { [self.window(500, game), self.window(600, other)] }
        func still() -> Bool { rig.movement(.leftMouseDown, .leftMouseUp) == .still }

        // A game in a window, and the user's pointer over another app: Wingsuit puts it back there after every click.
        await rig.fresh()
        rig.windows = inWindow
        var reply = await rig.list([["action": "click", "x": 150, "y": 150], ["action": "click", "in_place": true]])
        let spots = rig.of(.leftMouseDown).map(\.event.location)
        check("after a click in a game, a click in place is made in the game too", reply.text.hasPrefix("Did all 2 actions") && spots.count == 2 && spots.allSatisfy(game.contains), otherwise: "\(spots); \(reply.text)")
        let last = rig.events.suffix(2)
        check("and says that the mouse hasn't moved, or the view would turn", last.allSatisfy { $0.event.getIntegerValueField(.mouseEventDeltaX) == 0 && $0.event.getIntegerValueField(.mouseEventDeltaY) == 0 } && last.first?.event.type == .leftMouseDown)
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("then the user's pointer is back where they had it", rig.pointer == rig.home)
        reply = await rig.call("move_mouse", ["by_x": 900])
        let places = rig.events.map(\.event.location)
        let scale = display.width / Double(rig.router.lastMapping?.imageWidth ?? 1)
        check("a movement by an amount sets out in the game, and stays in its window all the way", !reply.isError && places.count > 20 && places.allSatisfy(game.contains) && abs(rig.movement(.mouseMoved).dx - Int((900 * scale).rounded())) <= 1,
              otherwise: "\(places.first(where: { !game.contains($0) }).map { "\($0)" } ?? "in the window"), \(rig.movement(.mouseMoved)); \(reply.text)")
        let back = await waitUntil(1) { !rig.input.lending.isOut }
        check("and the pointer is back after that too", back && near(rig.pointer, rig.home, within: 0.01), otherwise: "\(rig.pointer.map { "\($0)" } ?? "?")")

        // With “Before every action”, the pointer is on Allow by then.
        await rig.fresh(ask: .everyAction)
        rig.windows = { [self.window(500, display)] }
        let chat = CGRect(x: display.midX - 290, y: display.midY - 80, width: 580, height: 160)
        rig.chat = chat
        rig.answer = { [unowned rig] _ in
            rig.input.pointerForTesting = CGPoint(x: chat.maxX - 60, y: chat.maxY - 30)
            return .allowed
        }
        rig.chatLetsThrough = []
        reply = await rig.call("click", ["in_place": true])
        let spot = rig.of(.leftMouseDown).first?.event.location
        check("allowed in the chat, a click in place isn't made under the chat", rig.questions == ["Click without moving the mouse"] && spot.map { display.contains($0) && !chat.contains($0) } == true && still() && !rig.chatLetsThrough.contains(true),
              otherwise: "\(rig.questions); at \(spot.map { "\($0)" } ?? "none"); \(rig.chatLetsThrough); \(reply.text)")
        rig.chat = display
        reply = await rig.call("click", ["in_place": true])
        check("unless the chat lies over all of it: then the click passes through", !reply.isError && rig.of(.leftMouseDown).count == 1 && rig.chatLetsThrough.contains(true) && rig.chatLetsThrough.last == false, otherwise: "\(rig.chatLetsThrough); \(reply.text)")

        // A pointer that Claude has just put somewhere itself, in the same list, stays there.
        await rig.fresh()
        rig.windows = inWindow
        reply = await rig.list([["action": "move_mouse", "x": 700, "y": 300], ["action": "click", "in_place": true]])
        check("where a list has just moved the pointer, a click in place is made there", near(rig.of(.leftMouseDown).first?.event.location, rig.place(700, 300)), otherwise: "\(rig.of(.leftMouseDown).map(\.event.location)); \(reply.text)")

        // The pointer on another display, one of Wingsuit's own windows in the way, and an app without any window here.
        await rig.fresh()
        rig.windows = inWindow
        rig.input.pointerForTesting = CGPoint(x: -5000, y: 40)
        let ownCovers = rig.router.ownWindowCovers
        rig.router.ownWindowCovers = { $0.y < game.midY + 20 }
        reply = await rig.call("click", ["in_place": true])
        let clear = rig.of(.leftMouseDown).first?.event.location
        check("with the pointer on another display it is made in the app all the same, clear of Wingsuit's own windows", !reply.isError && clear.map { game.contains($0) && $0.y >= game.midY + 20 } == true, otherwise: "\(clear.map { "\($0)" } ?? "none"); \(reply.text)")
        rig.router.ownWindowCovers = ownCovers
        rig.windows = { [self.window(600, display), self.window(500, game)] }
        for arguments in [["in_place": true], ["x": 700, "y": 400, "in_place": true]] as [JSONValue] {
            reply = await rig.call("click", arguments)
            check("where the app in front can't be reached, or a spot is given as well, nothing is clicked", reply.isError && rig.events.isEmpty && (reply.text.contains("no window in reach") || reply.text.contains("not both")), otherwise: reply.text)
        }
        reply = await rig.call("move_mouse", ["by_x": 50])
        check("nor is the mouse moved", reply.isError && rig.events.isEmpty && reply.text.contains("no window in reach"), otherwise: reply.text)
        reply = await rig.list([["action": "wait", "seconds": 0.2], ["action": "click", "x": 5, "y": 5, "in_place": true]])
        check("and a list with such a click isn't begun", reply.text.hasPrefix("Nothing was done. Action 2 (click): Give x and y"), otherwise: reply.text)
    }

    /// The first click into a game may be the one with which it takes over the mouse.
    private func testMouseConnection() async {
        let shows = Locked(true), connected = Locked(0)
        /// For so many looks more, macOS doesn't tell yet that the pointer shows.
        let late = Locked(0)
        func times() -> Int { connected.withValue { $0 } }
        let formerly = MouseCapture.override
        defer { MouseCapture.override = formerly }
        /// How often macOS was told to keep it hidden only until the mouse moves.
        let hiddenUntilMoved = Locked(0)
        func hides() -> Int { hiddenUntilMoved.withValue { $0 } }
        MouseCapture.override = MouseCapture.Calls(shows: { late.withValue { $0 -= 1; return $0 < 0 } && shows.withValue { $0 } }, connect: { connected.withValue { $0 += 1 } },
                                                   hideUntilMoved: { hiddenUntilMoved.withValue { $0 += 1 } })
        MouseCapture.reconnect()
        check("once the pointer shows again, the mouse moves it", times() == 1 && !MouseCapture.appHidesPointer)

        // macOS tells it only a moment later. That is after every click of Claude's, so the mouse must not be left without.
        late.withValue { $0 = 3 }
        MouseCapture.reconnect()
        let isLate = times() == 1
        let isTold = await waitUntil(1) { times() == 2 }
        check("also if macOS takes a moment to say so", isLate && isTold && !MouseCapture.appHidesPointer, otherwise: "\(times())")
        await snooze(0.1)
        check("a pointer that shows is never hidden for that", hides() == 0, otherwise: "\(hides()) times")

        shows.withValue { $0 = false }    // hidden since the click that has just been made
        MouseCapture.reconnect()
        let noticed = await waitUntil(1) { MouseCapture.appHidesPointer }
        check("but not in a game that has taken over the mouse with that very click", noticed && times() == 2, otherwise: "\(noticed), \(times())")
        check("hidden because somebody has typed, it is to show with the next move of the mouse: macOS is told so, once", await waitUntil(1) { hides() == 1 }, otherwise: "\(hides()) times")
        let hasMouse = MouseCapture.appStillHidesPointer
        shows.withValue { $0 = true }
        check("a game that is over since doesn't count", hasMouse && !MouseCapture.appStillHidesPointer)
        MouseCapture.reconnect()
        check("and once it has let go of the mouse, that moves the pointer again", times() == 3 && !MouseCapture.appHidesPointer, otherwise: "\(times())")

        // Wingsuit hides the pointer itself for the next click, while it is still being looked at after the one before.
        shows.withValue { $0 = false }
        MouseCapture.reconnect()
        MouseCapture.overtake()
        await snooze(0.12)
        check("what Wingsuit hides itself isn't taken for a game", times() == 3 && !MouseCapture.appHidesPointer, otherwise: "\(times())")
        check("nor is macOS told anything while Claude's next click goes on", hides() == 1, otherwise: "\(hides()) times")
        shows.withValue { $0 = true }
        MouseCapture.reconnect()
    }

    // MARK: Full screen

    private func window(_ process: Int32, _ frame: CGRect, layer: Int = 0) -> WindowFacts {
        WindowFacts(windowID: UInt32(abs(Int(process)) + layer), bundleID: nil, appName: "", processID: process, frame: frame, layer: layer)
    }

    private func testFullScreenNotes(_ rig: FullScreenRig) async {
        let display = Displays.bounds(CGMainDisplayID())
        let hiddenBar = window(1, CGRect(x: 0, y: -62, width: display.width, height: 30), layer: 24)
        await rig.fresh()
        rig.windows = { [self.window(500, display), hiddenBar] }
        var reply = await rig.call("screenshot")
        check("the first picture of an app in full screen says so, and how to get at its menus", reply.text.contains("Pages is in full screen: its menu bar and the Dock are hidden. Use choose_menu"), otherwise: reply.text)
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("and only the first", !reply.text.contains("in full screen"), otherwise: reply.text)
        rig.front = rig.others[0]
        rig.windows = { [self.window(600, display, layer: 25), hiddenBar] }
        reply = await rig.call("screenshot")
        check("another app gets its own: this one covers the menu bar", reply.text.contains("Numbers covers the whole screen"), otherwise: reply.text)
        await rig.fresh()
        rig.windows = { [self.window(1, CGRect(x: 0, y: 0, width: display.width, height: 30), layer: 24), self.window(500, CGRect(x: 0, y: 30, width: display.width, height: display.height - 30))] }
        reply = await rig.call("screenshot")
        check("a window as large as it goes is nothing to tell of", !reply.text.contains("full screen"), otherwise: reply.text)
        await rig.fresh(mode: .answer)
        rig.windows = { [self.window(500, display), hiddenBar] }
        reply = await rig.call("screenshot")
        check("in “Just answer”, Claude hears how the user gets at the menu bar, and of no tool", reply.text.contains("hidden until the user moves the pointer to the very top") && !reply.text.contains("choose_menu"),
              otherwise: reply.text)

        await rig.fresh()
        rig.windows = { [self.window(500, display), hiddenBar] }
        rig.offLimits = ["test.wingsuit.pages"]
        reply = await rig.call("screenshot")
        let whileOff = reply.text
        rig.offLimits = []
        reply = await rig.call("screenshot")
        check("Claude isn't told to use the menus of an off-limits app, until it no longer is one", !whileOff.contains("choose_menu") && !whileOff.contains("Pages is in") && reply.text.contains("Use choose_menu"), otherwise: "\(whileOff) | \(reply.text)")

        // Pictures with nothing on them.
        await rig.fresh()
        rig.show = { _ in Self.plain(rig.practice, gray: 0) }
        reply = await rig.call("screenshot")
        check("a black picture is said to be one", reply.hasPicture && reply.text.contains("This picture is all black, or very nearly.") && reply.text.contains("don't guess"), otherwise: reply.text)
        rig.show = { _ in Self.plain(rig.practice, gray: 0.8) }
        reply = await rig.call("screenshot")
        check("and so is one that is all one colour", reply.text.contains("This picture is all one color"), otherwise: reply.text)
        rig.show = { _ in nil }
        reply = await rig.call("screenshot")
        check("any other isn't", !reply.text.contains("This picture"), otherwise: reply.text)
    }

    /// A picture as large as another, all in one shade.
    private static func plain(_ base: CGImage, gray: CGFloat) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        return context.makeImage()
    }

    private func testEdges(_ rig: FullScreenRig) async {
        let display = Displays.bounds(CGMainDisplayID())
        let app = window(500, display)
        /// The menu bar's window, so far down.
        func bar(_ y: CGFloat) -> WindowFacts { window(1, CGRect(x: 0, y: y, width: display.width, height: 30), layer: 24) }

        // It slides out a while after the pointer has got to the edge.
        await rig.fresh()
        var arrivedAt: Double?
        rig.windows = {
            guard let arrivedAt else { return [app, bar(-62)] }
            let since = ProcessInfo.processInfo.systemUptime - arrivedAt
            return [app, bar(since < 0.5 ? -62 : since < 0.7 ? -15 : 0)]
        }
        rig.onEvent = { event in if event.type == .mouseMoved, event.location.y < 2, arrivedAt == nil { arrivedAt = ProcessInfo.processInfo.systemUptime } }
        var reply = await rig.call("move_mouse", ["x": 400, "y": 1])
        let pushes = rig.events.dropFirst()
        check("moved to the top edge in full screen, the pointer goes to the very edge and pushes against it", rig.events.allSatisfy { $0.event.location.y == display.minY } && pushes.count >= 6
                && pushes.allSatisfy { $0.event.getIntegerValueField(.mouseEventDeltaY) < 0 }, otherwise: "\(rig.events.map { ($0.event.location, $0.event.getIntegerValueField(.mouseEventDeltaY)) })")
        let waited = (rig.looks.first ?? 0) - (arrivedAt ?? 99)
        check("and stays until the menu bar has slid out, before the picture is taken", !reply.isError && waited >= 0.7, String(format: "%.2f s", waited))
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("then it is back with the user", rig.pointer == rig.home)

        // The click after it in a list finds the menu bar.
        let sliding = rig.windows
        await rig.fresh()
        arrivedAt = nil
        rig.windows = sliding
        var barWasOut: Bool?, wasThere: CGPoint?
        rig.onEvent = { [unowned rig] event in
            if event.type == .mouseMoved, event.location.y < 2, arrivedAt == nil { arrivedAt = ProcessInfo.processInfo.systemUptime }
            if event.type == .leftMouseDown { barWasOut = FullScreen.menuBarIsOut(rig.windows(), display: display) }
        }
        rig.show = { [unowned rig] _ in
            if wasThere == nil { wasThere = rig.pointer }
            return nil
        }
        reply = await rig.list([["action": "move_mouse", "x": 60, "y": 0], ["action": "click", "x": 60, "y": 8]])
        check("the next click of the same list finds it there", reply.text.hasPrefix("Did all 2 actions") && barWasOut == true && wasThere?.y == display.minY, otherwise: "\(String(describing: barWasOut)); \(reply.text)")

        // At the bottom, for the Dock.
        await rig.fresh()
        rig.windows = { [app, bar(-62)] }
        var began = Date()
        let height = Double(rig.router.lastMapping?.imageHeight ?? 0)
        reply = await rig.call("move_mouse", ["x": 400, "y": .double(height - 1)])
        var took = Date().timeIntervalSince(began)
        check("at the bottom edge it pushes down, for the Dock, and waits longer than for a tip", rig.events.allSatisfy { $0.event.location.y == display.maxY - 1 }
                && rig.events.dropFirst().allSatisfy { $0.event.getIntegerValueField(.mouseEventDeltaY) > 0 } && rig.events.count > 6 && took >= SettleRule.edge.minimum, otherwise: "\(rig.events.count) events, \(took) s")

        // Elsewhere, and on a desktop where nothing hides, moving the pointer is what it always was.
        await rig.fresh()
        rig.windows = { [bar(0), self.window(500, CGRect(x: 0, y: 30, width: display.width, height: display.height - 30))] }
        began = Date()
        _ = await rig.call("move_mouse", ["x": 400, "y": 1])
        took = Date().timeIntervalSince(began)
        check("on a desktop with its menu bar, nothing is pushed", rig.events.count == 1 && took < 1.6, otherwise: "\(rig.events.count) events, \(took) s")
        rig.router.spaces.dockIsHidden = { _ in true }
        _ = await rig.call("move_mouse", ["x": 400, "y": .double(height - 1)])
        check("but a Dock that hides itself there comes out as well", rig.events.count > 6, otherwise: "\(rig.events.count) events")
        rig.router.spaces.dockEdge = { .left }
        _ = await rig.call("move_mouse", ["x": 400, "y": .double(height - 1)])
        check("only at its own edge", rig.events.count == 1, otherwise: "\(rig.events.count) events")
        rig.router.spaces.dockEdge = { .bottom }
        rig.windows = { [app, bar(-62)] }
        _ = await rig.call("move_mouse", ["x": 0, "y": 0])
        check("in a corner, the pointer stays clear of what the user has chosen for that corner", rig.events.count > 6 && rig.events.allSatisfy { $0.event.location == CGPoint(x: display.minX + ScreenEdge.cornerRoom, y: display.minY) },
              otherwise: "\(rig.events.first.map { "\($0.event.location)" } ?? "none")")
        _ = await rig.call("move_mouse", ["x": 400, "y": 300])
        check("away from the edges it is one move, in full screen too", rig.events.count == 1)
        let stopping = Task { @MainActor in await rig.call("move_mouse", ["x": 400, "y": 1]) }
        _ = await waitUntil(2) { rig.events.count >= 3 }
        rig.router.cancelTurn()
        began = Date()
        reply = await stopping.value
        _ = await waitUntil(1) { !rig.input.lending.isOut }
        check("Stop ends the waiting for the menu bar", Date().timeIntervalSince(began) < 0.8 && rig.pointer == rig.home, otherwise: reply.text)
    }

    private func testSlidingSpaces(_ rig: FullScreenRig) async {
        // An app in full screen comes to the front: the screen slides over to it.
        await rig.fresh()
        var slidesUntil = 0.0
        let now = { ProcessInfo.processInfo.systemUptime }
        rig.router.spaces.isSliding = { _ in now() < slidesUntil }
        rig.onEvent = { event in if event.type == .keyUp { slidesUntil = now() + 0.9 } }
        var reply = await rig.call("press_key", ["keys": "cmd+tab"])
        check("while the screen slides to another Space, the picture waits, and shows the new one", !reply.isError && reply.hasPicture && !rig.looks.isEmpty && rig.looks.allSatisfy { $0 >= slidesUntil },
              otherwise: "\(rig.looks.map { $0 - slidesUntil }); \(reply.text)")
        // It begins only while the first picture is being taken.
        await rig.fresh()
        slidesUntil = 0
        rig.router.spaces.isSliding = { _ in now() < slidesUntil }
        rig.show = { number in
            if number == 1 { slidesUntil = now() + 0.5 }
            return nil
        }
        reply = await rig.call("screenshot")
        check("a picture taken just as it begins is taken again", rig.looks.count == 2 && rig.looks[1] >= slidesUntil, otherwise: "\(rig.looks.count) looks")
        rig.show = { _ in nil }

        // macOS tells of another Space, and says nothing of sliding: until it stands still, all the same.
        await rig.fresh()
        slidesUntil = 0
        let toldAt = now()
        rig.router.spaces.sinceChange = { now() - toldAt }
        rig.show = { number in now() < toldAt + 0.8 ? Self.plain(rig.practice, gray: CGFloat(number % 5) * 0.2) : nil }
        reply = await rig.call("screenshot")
        check("an app that grows into full screen is waited for until it stands still", reply.hasPicture && !reply.text.contains("This picture") && (rig.looks.last ?? 0) >= toldAt + 0.8
                && now() - toldAt < 2.5, otherwise: "last look after \((rig.looks.last ?? 0) - toldAt) s; \(reply.text)")
        let toldAgain = now()
        rig.router.spaces.sinceChange = { now() - toldAgain }
        rig.show = { number in Self.plain(rig.practice, gray: CGFloat(number % 5) * 0.2) }
        reply = await rig.call("screenshot")
        check("but one that never does, such as a game, not for long", reply.hasPicture && now() - toldAgain < ToolRouter.settlesWithin + 1, otherwise: "\(now() - toldAgain) s")
        rig.show = { _ in nil }

        // Only the first picture must succeed.
        for (name, slides) in [("shortly after another Space came", false), ("once the slide is over", true)] {
            await rig.fresh()
            let since = now()
            slidesUntil = 0
            if !slides { rig.router.spaces.sinceChange = { now() - since } }
            rig.router.spaces.isSliding = { _ in now() < slidesUntil }
            let picture = rig.capturer.pictureForTesting, next = rig.capturer.nextPictureForTesting
            rig.capturer.pictureForTesting = nil
            rig.capturer.nextPictureForTesting = { [unowned rig] in
                rig.looks.append(now())
                if slides, rig.looks.count == 1 { slidesUntil = now() + 0.3 }
                return rig.looks.count == 1 ? rig.practice : nil
            }
            reply = await rig.call("screenshot")
            check("a picture is kept if the next one, taken \(name), fails", reply.hasPicture && !reply.isError && rig.looks.count == 2, otherwise: "\(rig.looks.count) looks; \(reply.text)")
            rig.capturer.pictureForTesting = picture
            rig.capturer.nextPictureForTesting = next
        }

        // The app has come to the front, but its window is still in another Space.
        await rig.fresh()
        slidesUntil = 0
        var elsewhere = false
        rig.router.spaces.isSliding = { _ in now() < slidesUntil }
        rig.router.spaces.isOnlyElsewhere = { $0 == 600 && elsewhere }
        rig.onEvent = { [unowned rig] event in
            guard event.type == .leftMouseUp else { return }
            rig.front = rig.others[0]
            elsewhere = true
            Task { @MainActor in
                await snooze(1)    // later than a click is ever waited for
                slidesUntil = now() + 0.4
                await snooze(0.4)
                elsewhere = false
            }
        }
        reply = await rig.call("click", ["x": 300, "y": 200])
        check("an app that came to the front from another Space is waited for", !elsewhere && (rig.looks.last ?? 0) >= slidesUntil && slidesUntil > 0, otherwise: "\(elsewhere), \((rig.looks.last ?? 0) - slidesUntil)")
        rig.onEvent = { _ in }
        let began = Date()
        _ = await rig.call("click", ["x": 300, "y": 200])
        check("but only that once", Date().timeIntervalSince(began) < 1.6)

        // Never for ever, and Stop doesn't wait.
        await rig.fresh()
        rig.router.spaces.isSliding = { _ in true }
        var started = Date()
        reply = await rig.call("screenshot")
        check("a screen that never stops sliding is given up", reply.hasPicture && Date().timeIntervalSince(started) < 2 * ToolRouter.longestSlide + 2, otherwise: reply.text)
        started = Date()
        let waiting = Task { @MainActor in await rig.call("screenshot") }
        await snooze(0.2)
        rig.router.cancelTurn()
        reply = await waiting.value
        check("and Stop ends the waiting at once", reply.isError && Date().timeIntervalSince(started) < 1.2, otherwise: reply.text)
        rig.router.spaces = SpaceHooks()
        rig.router.endTurn()
    }

    // MARK: Wingsuit's own windows

    private func testWindowsOverFullScreen(_ rig: FullScreenRig) {
        let display = Displays.bounds(CGMainDisplayID())
        MenuHooks.override = rig.router.menuHooks
        defer { MenuHooks.override = nil }
        rig.front = MenuApp(processID: 500, name: "Pages", bundleID: nil)
        func ordinary() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        rig.windows = { [] }
        let settings = ordinary()
        settings.getReadyWhereTheUserIs()
        check("Settings and History open in the Space the user is in, over an app in full screen too",
              settings.collectionBehavior.isSuperset(of: [.moveToActiveSpace, .fullScreenAuxiliary]) && settings.level == .normal)
        rig.windows = { [self.window(500, display)] }
        settings.getReadyWhereTheUserIs()
        let over = settings.level
        rig.windows = { [self.window(500, CGRect(x: 0, y: 30, width: 600, height: 400))] }
        settings.staysInSight(on: NSScreen.main)
        check("there they stay above the app, and on a desktop they are windows like any other", over == .floating && settings.level == .normal, otherwise: "\(over.rawValue), then \(settings.level.rawValue)")
        let alert = NSAlert()
        alert.window.opensWhereTheUserIs()
        check("and so do questions", alert.window.collectionBehavior.isSuperset(of: [.moveToActiveSpace, .fullScreenAuxiliary]))

        // The chat over a game that covers the menu bar.
        let suiteName = defaultsSuite + "-fullscreen"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("the test has settings of its own", false)
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }
        let panel = PanelController(defaults: suite)
        panel.stayInSight()
        let usual = panel.window.level
        rig.windows = { [self.window(500, display, layer: 25)] }
        panel.stayInSight()
        let raised = panel.window.level
        rig.windows = { [] }
        panel.stayInSight()
        check("the chat goes above a game that fills the screen from a higher level, and back after it", usual == .floating && raised.rawValue == 26 && panel.window.level == .floating,
              otherwise: "\(usual.rawValue), \(raised.rawValue), \(panel.window.level.rawValue)")
        check("it belongs to every Space, full screen included, and never brings Wingsuit forward", panel.window.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary])
                && panel.window.styleMask.contains(.nonactivatingPanel))
    }

    // MARK: In the whole app

    private func testLabelsInTheApp() async {
        guard let harness = await sharedHarness(), let picture = practicePicture() else { return }
        let state = harness.state
        let formerPicture = state.router.capturer.pictureForTesting
        let formerRecorder = state.router.input.recorder
        state.router.capturer.pictureForTesting = picture
        state.router.input.recorder = { _ in }
        defer {
            state.router.capturer.pictureForTesting = formerPicture
            state.router.input.recorder = formerRecorder
            state.router.input.pointerForTesting = nil
            state.setShowsWhatClaudeDoes(true)
        }
        var statuses: [String] = []
        let watching = state.$statusLine.sink { if statuses.last != $0 { statuses.append($0) } }
        defer { watching.cancel() }
        let done = await turn(harness, "Look for banana bread", [
            ["tool": "screenshot"], ["tool": "click", "args": ["x": 300, "y": 200, "label": "Opening the search"]],
            ["tool": "do_actions", "args": ["actions": [["action": "type_text", "text": "banana bread", "label": "Typing the recipe"],
                                                        ["action": "wait", "seconds": 0.3], ["action": "press_key", "keys": "return", "label": "Searching for banana bread"]]]],
        ])
        check("the chat's status line says the same as the label, for each action of a list too",
              done && ["Opening the search…", "Typing the recipe…", "Searching for banana bread…"].allSatisfy(statuses.contains), otherwise: "\(statuses)")
        let rows = harness.kinds.compactMap { kind -> String? in if case .action(let title, _, _) = kind { return title } else { return nil } }
        check("the steps in the chat have Claude's words, and show what was typed", rows.suffix(2) == ["Opening the search", "Typing “banana bread”, waiting a moment and searching for banana bread"], otherwise: "\(rows.suffix(3))")
        let kept = state.history.entries.first?.actions.map(\.text) ?? []
        check("the history has none of them once something was typed: they could give it away", kept == ["Clicked", "Typed text (12 characters)", "Pressed Return"], otherwise: "\(kept)")
        let again2 = await turn(harness, "Open Settings", [["tool": "screenshot"], ["tool": "click", "args": ["x": 300, "y": 200, "label": "Opening Settings"]]])
        check("and otherwise it has them", again2 && state.history.entries.first?.actions.map(\.text) == ["Clicked: Opening Settings"], otherwise: "\(state.history.entries.first?.actions.map(\.text) ?? [])")

        // The switch in Settings.
        check("“Show what Claude is doing beside its cursor” is on at first", state.showsWhatClaudeDoes && state.overlay.cursor.showsLabel)
        state.setShowsWhatClaudeDoes(false)
        let again = AppState(defaults: harness.defaults)
        check("switched off, it stays off", !state.overlay.cursor.showsLabel && !again.showsWhatClaudeDoes && !again.overlay.cursor.showsLabel)
        state.setShowsWhatClaudeDoes(true)
        let size = state.chatSize
        state.setChatSize(.large)
        check("the label follows the chat size chosen in Settings", state.overlay.cursor.labelScale == ChatSize.large.scale)
        state.setChatSize(size)
    }
}
