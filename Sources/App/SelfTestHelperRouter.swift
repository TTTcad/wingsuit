import AppKit

// What a helper can do and what it can't, in made-up apps; and how helpers are started, waited for and ended, with the stand-in
// for Claude Code. Nothing here shows the chat or takes the keyboard: it runs beside the other groups.

private typealias Node = PracticeInterface.Node
private typealias Reply = BackgroundReply

extension SelfTest {
    func testHelperRouter() async {
        guard SafeMode.isOn else {
            skip("helpers", "looked at in safe mode only")
            return
        }
        await testManyBridges()
        guard let screen = practicePicture() else { return }
        let lookupBefore = AppLookup.override
        defer { AppLookup.override = lookupBefore }
        let rig = BackgroundRig(screen)
        await testWhatAHelperMayUse(rig)
        await testStepsLeftToTheLead(rig)
        await testStepsOnWebPages(rig)
        await testLineBreaksOfAHelper(rig)
        await testHelpersAndOffLimits(rig)
        await testHelpersAppGoesAway(rig)
        await testUserComesToAHelper(rig)
        await testHelpersOpenApps(rig)
        await testWhoseDoingItWas(rig)
        await testHelpersGiveWay(rig)
        rig.router.endTurn()

        guard let world = HelperWorld(rig, root: root) else {
            check("the stand-in for Claude Code is there", false)
            return
        }
        await testNotStarted(world)
        await testFirstLookOfAHelper(world)
        await testTwoAtATime(world)
        await testLeadBesideHelpers(world)
        await testAppsTheLeadHasOpened(world)
        await testWhereAHelperEndsUp(world)
        await testWaitingForHelpers(world)
        await testLimitsOfHelpers(world)
        await testAfterAHelpersEnd(world)
        world.center.requestIsOver()
        _ = await waitUntil(6) { world.running.isEmpty }
        world.center.stopNow()
        rig.router.endTurn()
    }

    // MARK: One helper's router

    /// A helper by itself, without a Claude Code.
    private func helper(_ id: Int, in app: MenuApp, _ rig: BackgroundRig) -> ToolRouter {
        let router = ToolRouter(helper: HelperLimit(id: id, app: HelperApp(name: app.name, bundleID: app.bundleID, processID: app.processID)), besides: rig.router)
        router.beginTurn(mode: .act, ask: .important)
        return router
    }

    private func call(_ router: ToolRouter, _ name: String, _ arguments: JSONValue = [:]) async -> Reply { Reply(await router.call(name: name, arguments: arguments)) }

    private func testWhatAHelperMayUse(_ rig: BackgroundRig) async {
        rig.fresh()
        let one = helper(1, in: BackgroundRig.notes, rig)
        var wrong: [String] = []
        for tool in ToolName.allCases where tool != .useApp {
            let reply = await call(one, tool.rawValue)
            let said = HelperRules.allowed.contains(tool) ? HelperRules.needsWindow : "Not done. \(HelperRules.notThere)"
            if !reply.isError || reply.text != said { wrong.append("\(tool.rawValue): \(reply.text)") }
        }
        one.endTurn()
        check("a helper has none of the lead's other tools, and must be in its app for its own", wrong.isEmpty, otherwise: wrong.joined(separator: "\n"))

        let two = helper(2, in: BackgroundRig.notes, rig)
        let list = await call(two, "use_app", ["app": "Post", "window": "Shopping", "label": "Looking"])
        check("whatever app it names, it gets its own", !list.isError && list.hasPicture && list.text.contains("a window of Notes") && two.background.place?.app == BackgroundRig.notes, otherwise: list.text)
        let missing = ToolName.allCases.filter { !HelperRules.allowed.contains($0) }
        for tool in missing {
            let reply = await call(two, tool.rawValue)
            if !reply.isError || !reply.text.contains(HelperRules.notThere) { wrong.append(tool.rawValue) }
        }
        check("nor has it any of those once it is there", wrong.isEmpty, otherwise: wrong.joined(separator: ", "))

        let button = JSONValue.int(list.number("button “New Note”"))
        let right = await call(two, "click", ["control": button, "button": "right"])
        let held = await call(two, "press_key", ["keys": "a", "hold_seconds": 1])
        let blind = await call(two, "do_actions", ["actions": [["action": "move_mouse", "x": 10, "y": 10]]])
        for (name, reply) in [("a right-click", right), ("a held key", held), ("the pointer", blind)] {
            check("\(name) isn't there for a helper", reply.isError && rig.app.log.isEmpty, otherwise: reply.text)
        }
        // Where the answer tells of a way that only the lead has, it is told once that this isn't for a helper.
        for reply in [right, held, blind] where ["bring_to_front", "request_approval"].contains(where: reply.text.contains) {
            check("a way out that only the lead has is said not to be there", reply.text.components(separatedBy: HelperRules.noWayOut).count == 2, otherwise: reply.text)
        }
        let lone = ToolRouter.withoutWaysOut(.failure("Call bring_to_front."))
        check("that line comes last, and only where it is needed", lone.content.last == .text(HelperRules.noWayOut) && lone.isError && ToolRouter.withoutWaysOut(.text("Done.")) == .text("Done."))

        let clicked = await call(two, "click", ["control": .int(list.number("checkbox “Pinned”")), "label": "Pinning it"])
        check("what it may do, it does as the lead would", !clicked.isError && rig.node("Pinned").number == 1, otherwise: clicked.text)
        func drag(_ from: CGPoint, _ to: CGPoint) async -> Reply {
            await call(two, "drag", .object(rig.spot(from.x, from.y, ("from_x", "from_y"), for: two).merging(rig.spot(to.x, to.y, ("to_x", "to_y"), for: two)) { $1 }))
        }
        let dragged = await drag(CGPoint(x: 120, y: 412), CGPoint(x: 700, y: 300))
        check("so it can't drag things", dragged.isError && dragged.text.contains("Dragging needs the pointer") && dragged.text.contains(HelperRules.noWayOut), otherwise: dragged.text)
        let selected = await drag(CGPoint(x: 112, y: 412), CGPoint(x: 132, y: 412))
        check("but it can select in a text", selected.text.contains("Selected 2 characters in the text field “Title”") && rig.node("Title").selection == NSRange(location: 0, length: 2), otherwise: selected.text)
        two.input.move(to: CGPoint(x: 10, y: 10))
        check("nothing of it ever gets to the pointer or the keyboard of the Mac", rig.leftUserAlone && two.input.mutedForTesting > 0 && one.input.mutedForTesting == 0,
              otherwise: "\(rig.events) events, \(two.input.mutedForTesting) held back")
        check("it draws nothing on the screen, and asks and tells the user nothing", !two.overlay.cursor.isOnScreen && rig.questions.isEmpty && rig.said.isEmpty && rig.workedIn.isEmpty)
        two.endTurn()
        check("the lead's request goes on without it", rig.router.isTurnActive)
    }

    private func testStepsLeftToTheLead(_ rig: BackgroundRig) async {
        rig.fresh()
        let send = BackgroundRig.button("Send", 700, 560)
        rig.app.change { _ in rig.node("Shopping").add([send]) }
        var one = helper(1, in: BackgroundRig.notes, rig)
        let list = await call(one, "use_app")
        let number = JSONValue.int(list.number("button “Send”")), pinned = JSONValue.int(list.number("checkbox “Pinned”")), new = JSONValue.int(list.number("button “New Note”"))
        let refusal = HelperRules.refusal(toPress: "Send", kind: .button) ?? "-"
        let alone = await call(one, "click", ["control": number])
        check("a button that sends something is left to the lead", alone.isError && alone.text == refusal && rig.app.log.isEmpty, otherwise: alone.text)
        let inList = await call(one, "do_actions", ["actions": [["action": "click", "control": pinned], ["action": "click", "control": number], ["action": "click", "control": new]]])
        check("a list ends there, and says how far it got", inList.text.contains("Did 1 of 3") && inList.text.contains(refusal) && rig.node("Pinned").number == 1 && rig.app.log.filter { $0.contains("Send") || $0.contains("New Note") }.isEmpty,
              otherwise: "\(inList.text) \(rig.app.log)")
        let atPlace = await call(one, "click", .object(rig.spot(745, 572, for: one)))
        check("also by its place in the picture", atPlace.text == refusal, otherwise: atPlace.text)

        // Return would press it.
        let title = JSONValue.int(list.number("text field “Title”"))
        rig.app.change { _ in rig.node("Shopping").more[.defaultButton] = .element(AppElement(send)) }
        _ = await call(one, "click", ["control": title])
        for keys in [["keys": "return"], ["keys": "return", "repeat": 2]] as [JSONValue] {
            let pressed = await call(one, "press_key", keys)
            check("Return isn't pressed where it stands for such a button", pressed.isError && pressed.text == refusal && rig.posted.isEmpty, otherwise: pressed.text)
        }
        send.isSilent = true
        let unsure = await call(one, "press_key", ["keys": "return"])
        send.isSilent = false
        check("nor while the app doesn't say what it would press", unsure.isError && unsure.text == BackgroundWording.notAnswering("Notes") && rig.posted.isEmpty, otherwise: unsure.text)
        let typed = await call(one, "type_text", ["text": "Milk", "press_enter": true])
        check("nor after some text, which is there all the same", typed.text.contains("Return was not pressed. \(refusal)") && rig.node("Title").text?.contains("Milk") == true, otherwise: typed.text)
        check("the button was never pressed", !rig.app.log.contains { $0.contains("Send") }, otherwise: rig.app.log.joined(separator: ", "))
        _ = await call(one, "click", ["control": .int(list.number("text area “Note”"))])
        let deletes = await call(one, "press_key", ["keys": "backspace"])
        check("in a text, a character can be deleted", !deletes.text.contains("a step for the lead"), otherwise: deletes.text)
        one.endTurn()

        // In the menus, by the title that is there.
        rig.fresh()
        rig.menus = RigMenus([.init("Apple", [.init("Sleep")]), .init("Notes", [.init("Quit Notes", "Q", action: "terminate:")]),
                              .init("File", [.init("New Note", "N"), .init("Delete Note…", "D"), .init("Export", [.init("Send Copy", "E")]), .init("Save", "S", dimmed: true)]),
                              .init("Table", [.init("Delete", [.init("Row", "R")])])])
        one = helper(2, in: BackgroundRig.notes, rig)
        _ = await call(one, "use_app")
        for (name, arguments) in [("choose_menu", ["path": ["File", "Delete Note"]]), ("choose_menu", ["path": ["File", "Export", "Send Copy"]]), ("press_key", ["keys": "cmd+d"]),
                                  ("choose_menu", ["path": ["Table", "Delete", "Row"]]), ("press_key", ["keys": "cmd+r"])] as [(String, JSONValue)] {
            let reply = await call(one, name, arguments)
            check("nor is such an item chosen from the menus, by its title, by the one it is under or by its shortcut", reply.isError && reply.text.contains("is a step for the lead") && rig.menus.chosen.isEmpty, otherwise: reply.text)
        }
        let fine = await call(one, "choose_menu", ["path": ["File", "New Note"]])
        check("any other is", rig.menus.chosen == ["New Note"], otherwise: fine.text)
        // The answer names another way, which is there for a helper too.
        for (name, arguments) in [("choose_menu", ["path": ["File", "Save"]]), ("press_key", ["keys": "cmd+s"])] as [(String, JSONValue)] {
            let dimmed = await call(one, name, arguments)
            check("of one that is dimmed, it isn't told to leave its part without trying anything else", dimmed.isError && dimmed.text.contains("is dimmed right now") && dimmed.text.hasSuffix(HelperRules.noWayOut) && !dimmed.text.contains(HelperRules.notThere),
                  otherwise: dimmed.text)
        }
        rig.fresh()
        let lead = await rig.enter()
        _ = await rig.click(lead, "button “Share”")
        check("the lead does all of that as before", rig.app.find("Send Now") != nil)
        one.endTurn()
    }

    /// What a click presses there mostly isn't called a button, or is only something in one.
    private func testStepsOnWebPages(_ rig: BackgroundRig) async {
        rig.fresh()
        func words(_ said: String, _ y: CGFloat) -> Node { Node("AXStaticText", "", said, CGRect(x: 604, y: y + 4, width: 60, height: 16)) }
        func part(_ said: String, _ y: CGFloat) -> Node { Node("AXGroup", "", "", CGRect(x: 600, y: y, width: 90, height: 24), [words(said, y)]).set { $0.actions = [.press] } }
        // As Safari has it: whatever there is says whether it is selected.
        let buy = words("Buy", 632).set { ($0.isSelected, $0.refuses, $0.actions) = (false, [.isSelected], [.press]) }
        let link = Node("AXLink", "", "", CGRect(x: 600, y: 632, width: 90, height: 24), [buy]).set { $0.actions = [.press] }
        let page = Node("AXWebArea", "", "Page", CGRect(x: 590, y: 550, width: 300, height: 120), [part("Send", 560), part("More", 590), link])
        rig.app.change { _ in rig.node("Shopping").add([page]) }
        let one = helper(1, in: BackgroundRig.notes, rig)
        let list = await call(one, "use_app")
        let send = HelperRules.refusal(toPress: "Send", kind: .link) ?? "-", buys = HelperRules.refusal(toPress: "Buy", kind: .link) ?? "-"
        let byNumber = await call(one, "click", ["control": .int(list.number("item “Send”"))])
        check("a part of a web page that takes a click is left to the lead like a button", byNumber.isError && byNumber.text == send && rig.app.log.isEmpty, otherwise: "\(byNumber.text) \(rig.app.log)")
        let atPlace = await call(one, "click", .object(rig.spot(620, 572, for: one)))
        check("also by its place in the picture", atPlace.isError && atPlace.text == send && rig.app.log.isEmpty, otherwise: "\(atPlace.text) \(rig.app.log)")
        let inLink = await call(one, "click", .object(rig.spot(620, 644, for: one)))
        check("and so are the words in a link", inLink.isError && inLink.text == buys && rig.app.log.isEmpty, otherwise: "\(inLink.text) \(rig.app.log)")
        let more = await call(one, "click", ["control": .int(list.number("item “More”"))])
        check("any other part is pressed", !more.isError && rig.app.log.contains("AXPress AXGroup"), otherwise: "\(more.text) \(rig.app.log)")
        one.endTurn()
    }

    /// A field that Chrome's engine draws takes no text but keys. In a chat, Return would send what is there so far.
    private func testLineBreaksOfAHelper(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let message = Node("AXTextArea", "", "Message", CGRect(x: 120, y: 200, width: 400, height: 60)).set { ($0.text, $0.ignores, $0.more[.chromeNode]) = ("", [.selectedText], .text("message")) }
        let page = Node("AXWebArea", "", "Page", CGRect(x: 100, y: 120, width: 800, height: 500), [message]).set { $0.more[.chromeNode] = .text("page") }
        let chrome = PracticeInterface([BackgroundRig.window("Page", [page])])
        rig.interfaces[BackgroundRig.browser.processID] = chrome
        rig.onPosted = { event in
            guard event.type == .keyDown else { return }
            chrome.change { _ in
                message.text = (message.text ?? "") + (event.getIntegerValueField(.keyboardEventKeycode) == 36 ? "\n" : "x")
                message.selection = NSRange(location: (message.text ?? "").utf16.count, length: 0)
            }
        }
        /// Whether ⇧ was held for each Return that went out.
        func breaks(_ router: ToolRouter) async -> (held: [Bool], reply: Reply) {
            let list = await call(router, "use_app", ["app": "Big Browser"])
            _ = await call(router, "click", ["control": .int(list.number("text area “Message”"))])
            rig.posted = []
            let reply = await call(router, "type_text", ["text": "a\nb"])
            return (rig.posted.filter { $0.event.type == .keyDown && $0.event.getIntegerValueField(.keyboardEventKeycode) == 36 }.map { $0.event.flags.contains(.maskShift) }, reply)
        }
        let one = helper(1, in: BackgroundRig.browser, rig)
        let helpers = await breaks(one)
        one.endTurn()
        check("a line break that would have to go out as a key is left to a helper to choose, and nothing is typed", helpers.held.isEmpty && helpers.reply.isError && message.text == ""
                  && helpers.reply.text.contains(HelperRules.breaksAreKeys), otherwise: "\(helpers)")
        let leads = await breaks(rig.router)
        check("the lead's is Return, as before", leads.held == [false] && !leads.reply.isError, otherwise: "\(leads)")
        rig.router.endTurn()
        _ = await waitUntil(3) { rig.router.background.switches.isEmpty }
    }

    private func testHelpersAndOffLimits(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.offLimits = ["test.wingsuit.notes"]
        let early = helper(1, in: BackgroundRig.notes, rig)
        let before = await call(early, "use_app")
        check("a helper goes by the apps that are off limits", before.isError && before.text.contains("off limits") && !early.background.isOn && early.offLimitsApps() == rig.offLimits, otherwise: before.text)
        early.endTurn()

        rig.fresh()
        let one = helper(2, in: BackgroundRig.notes, rig)
        let list = await call(one, "use_app")
        rig.offLimits = ["test.wingsuit.notes"]
        let meanwhile = await call(one, "click", ["control": .int(list.number("checkbox “Pinned”"))])
        check("also by one that is put there meanwhile", meanwhile.isError && meanwhile.text.contains("off limits") && rig.app.log.isEmpty, otherwise: meanwhile.text)
        one.endTurn()

        // One that a helper's action brings up is hidden, and only that helper is told.
        rig.fresh()
        rig.running.append(BackgroundRig.vault)
        rig.offLimits = ["test.wingsuit.vault"]
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        let two = helper(3, in: BackgroundRig.notes, rig)
        let letters = await rig.call("use_app", ["app": "Post"])
        let notes = await call(two, "use_app")
        rig.node("New Note").onPress = rig.brings(BackgroundRig.vault)
        let brought = await call(two, "click", ["control": .int(notes.number("button “New Note”"))])
        let leads = await rig.click(letters, "button “Next”")
        check("an off-limits app that comes up because of a helper is hidden again, and that helper is told", brought.isError && brought.text.contains(OffLimits.hiddenAgain("Vault")) && rig.hiddenAgain == ["Vault"],
              otherwise: brought.text)
        check("the lead isn't", !leads.isError && !leads.text.contains("Vault"), otherwise: leads.text)
        two.endTurn()
    }

    private func testHelpersAppGoesAway(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.installed = [("Notes", BackgroundRig.notes, 0.1)]
        let one = helper(1, in: BackgroundRig.notes, rig)
        var list = await call(one, "use_app")
        let quit = await call(one, "click", ["control": .int(list.number("button “Quits”"))])
        _ = await waitUntil(1) { !rig.running.contains(BackgroundRig.notes) }
        let nothing = await call(one, "click", ["control": .int(list.number("checkbox “Pinned”"))])
        check("a helper is told that its app has quit", (quit.text + nothing.text).contains("quit") && nothing.isError && !one.background.isOn, otherwise: "\(quit.text) / \(nothing.text)")
        list = await call(one, "use_app")
        check("and can open it again", !list.isError && rig.opened == ["Notes"] && list.text.contains("button “New Note”"), otherwise: list.text)
        let closed = await call(one, "click", ["control": .int(list.number("button “Close Me”"))])
        check("once its window has closed, it goes on in another", closed.text.contains("Other Window") && one.background.place?.window?.title == "Ideas", otherwise: closed.text)
        one.endTurn()
    }

    private func testUserComesToAHelper(_ rig: BackgroundRig) async {
        rig.fresh()
        await rig.router.handScreenBack(for: nil)
        let one = helper(1, in: BackgroundRig.notes, rig)
        let list = await call(one, "use_app"), pinned = JSONValue.int(list.number("checkbox “Pinned”"))
        rig.moves.note(click: true, forward: true)
        rig.comesForward(BackgroundRig.notes)
        let here = await call(one, "click", ["control": pinned])
        check("a helper leaves its window to the user who has just come there", here.text.contains(BackgroundWording.userIsHere) && rig.node("Pinned").number == 0, otherwise: here.text)
        check("and is told to wait, not to leave its part right away", here.text.hasSuffix(HelperRules.noWayOut) && !here.text.contains(HelperRules.notThere), otherwise: here.text)
        await snooze(0.15)
        rig.moves.note(click: true, ago: 5)
        rig.moves.count = .init()
        let later = await call(one, "click", ["control": pinned])
        check("and goes on once they do nothing there", !later.isError && rig.node("Pinned").number == 1 && rig.front == BackgroundRig.notes, otherwise: later.text)
        one.endTurn()
        await snooze(0.1)
        check("their window stays the one in use", rig.app.interface.value(rig.app.interface.app, .mainWindow)?.element == AppElement(rig.node("Shopping")) && rig.givenFront.isEmpty)
    }

    private func testHelpersOpenApps(_ rig: BackgroundRig) async {
        // Neither goes by the name it is asked for, so each is only known as the one that has opened since.
        rig.fresh()
        let first = MenuApp(processID: 990_021, name: "Erste", bundleID: "test.first"), second = MenuApp(processID: 990_022, name: "Zweite", bundleID: "test.second")
        rig.installed = [("Alpha", first, 0.3), ("Omega", second, 0.2)]
        rig.interfaces[first.processID] = PracticeInterface([BackgroundRig.window("One", [BackgroundRig.button("Uno", 200, 200)])])
        rig.interfaces[second.processID] = PracticeInterface([BackgroundRig.window("Two", [BackgroundRig.button("Due", 200, 200)])])
        func new(_ id: Int, _ name: String) -> ToolRouter {
            let router = ToolRouter(helper: HelperLimit(id: id, app: HelperApp(name: name)), besides: rig.router)
            router.beginTurn(mode: .act, ask: .important)
            return router
        }
        let one = new(1, "Alpha"), two = new(2, "Omega")
        // The name can only be told apart once the time to wait for it is over.
        async let ones = call(one, "use_app")
        async let twos = call(two, "use_app")
        let (a, b) = await (ones, twos)
        check("two apps are opened one after the other, so that each helper gets its own", a.text.contains("button “Uno”") && b.text.contains("button “Due”") && one.helper?.app.bundleID == "test.first" && two.helper?.app.bundleID == "test.second",
              otherwise: "\(a.text) / \(b.text)")
        one.endTurn()
        two.endTurn()

        rig.fresh()
        let three = helper(3, in: BackgroundRig.notes, rig)
        _ = await call(three, "use_app")
        for elsewhere in [BackgroundRig.browser, nil] as [MenuApp?] {
            rig.pagesOpenIn = elsewhere
            let page = await call(three, "open_url", ["url": "https://example.com"])
            check("a helper opens no page \(elsewhere == nil ? "where macOS doesn't say in which app" : "in another app than its own")", page.isError && page.text == HelperPrompts.pagesOpenElsewhere && rig.pagesOpened.isEmpty, otherwise: page.text)
        }
        rig.pagesOpenIn = BackgroundRig.notes
        _ = await call(three, "open_url", ["url": "https://example.com"])
        check("in its own it does", rig.pagesOpened.count == 1)
        three.endTurn()
    }

    private func testWhoseDoingItWas(_ rig: BackgroundRig) async {
        rig.fresh()
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        await rig.router.handScreenBack(for: nil)
        let one = helper(1, in: BackgroundRig.notes, rig), two = helper(2, in: BackgroundRig.mail, rig)
        let notes = await call(one, "use_app"), letters = await call(two, "use_app")
        let loud = await call(one, "click", ["control": .int(notes.number("button “Loud”"))])
        check("an app that comes forward because of a helper goes back behind the user's", await waitUntil(1) { rig.front == BackgroundRig.pages && rig.givenFront.contains(BackgroundRig.pages.processID) }, otherwise: loud.text)
        rig.givenFront = []
        let next = await call(two, "click", ["control": .int(letters.number("button “Next”"))])
        check("the other helper hears nothing of that", !next.text.contains("came to the front"), otherwise: next.text)
        rig.moves.note(click: true, forward: true)
        rig.comesForward(BackgroundRig.mail)
        await snooze(0.3)
        check("where the user goes themselves, they stay", rig.front == BackgroundRig.mail && rig.givenFront.isEmpty)
        one.endTurn()
        two.endTurn()

        // A click of the user's is waited for once. That it led to one app is no word about the other.
        rig.fresh()
        await rig.router.handScreenBack(for: nil)
        rig.moves.note(click: true, forward: true)
        func comes(to app: MenuApp, says isInFront: Bool) async -> (comes: Bool, waited: Double) {
            let before = rig.keeper.waited
            let comes = await rig.keeper.userIsOrComes(to: app.processID, rig.router.backgroundHooks, stopped: { false }) { isInFront }
            return (comes, rig.keeper.waited - before)
        }
        let first = await comes(to: BackgroundRig.notes, says: false), again = await comes(to: BackgroundRig.notes, says: false)
        check("a click of the user's is waited for once in the app that keys go to", !first.comes && first.waited > 0.1 && !again.comes && again.waited == 0, otherwise: "\(first), \(again)")
        check("and another app is still asked whether it led there", await comes(to: BackgroundRig.mail, says: true).comes)

        // What was switched on in the lead's browser is on for as long as the lead is at work.
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let browser = PracticeInterface([BackgroundRig.window("Start", [])])
        browser.change { $0.more = [.enhancedInterface: .flag(false), .manualAccessibility: .flag(false)] }
        rig.interfaces[BackgroundRig.browser.processID] = browser
        let switches = rig.router.background.switches, staysOnFor = switches.staysOnFor
        switches.staysOnFor = 0.1
        _ = await rig.call("use_app", ["app": "Big Browser"])
        let isOn = !switches.isEmpty
        let three = helper(3, in: BackgroundRig.notes, rig)
        _ = await call(three, "use_app")
        three.endTurn()
        await snooze(0.4)
        check("a helper's end switches nothing off in the lead's app", isOn && !switches.isEmpty)
        rig.router.endTurn()
        check("the lead's does", await waitUntil(1) { switches.isEmpty })
        switches.staysOnFor = staysOnFor
    }

    private func testHelpersGiveWay(_ rig: BackgroundRig) async {
        rig.fresh()
        let talk = rig.router.talk
        talk.requestBegins(messageID: "one")
        let one = helper(1, in: BackgroundRig.notes, rig)
        let list = await call(one, "use_app"), pinned = JSONValue.int(list.number("checkbox “Pinned”"))
        one.helper?.longestWait = 3
        talk.additions.add(Addition(rowID: UUID(), text: "Not the milk"))
        func click() async -> (took: Double, reply: Reply) {
            let began = Date()
            let reply = await call(one, "click", ["control": pinned])
            return (Date().timeIntervalSince(began), reply)
        }
        let held = await click()
        check("a helper holds back until the lead has read what the user said, but not for ever", held.took >= 2.95 && !held.reply.isError && !held.reply.text.contains("said"), otherwise: "\(held)")
        let next = await click()
        check("and not once more for the same words", next.took < 2, otherwise: "\(next.took) s")
        rig.router.userSaidMore()
        let anew = await click()
        check("but for the next", anew.took >= 2.95, otherwise: "\(anew.took) s")
        talk.requestBegins(messageID: "two")
        let quiet = await click()
        check("nor while nobody says anything", quiet.took < 2, otherwise: "\(quiet.took) s")
        one.endTurn()
    }

    // MARK: Many bridges

    /// A connection to a tool bridge, line by line.
    private final class Line: @unchecked Sendable {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        private var rest = Data()

        init?(_ server: BridgeServer) {
            var one: Int32 = 1, timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = server.port.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let connected = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard connected == 0, SocketIO.writeAll(descriptor, Data((server.token + "\n").utf8)) else {
                close(descriptor)
                return nil
            }
        }

        /// Asks, and gives whether the answer to that very question came back whole.
        func ping(_ id: Int) -> Bool {
            guard SocketIO.writeAll(descriptor, Data("{\"jsonrpc\":\"2.0\",\"id\":\(id),\"method\":\"ping\"}\n".utf8)), let line = readLine() else { return false }
            return (try? JSONValue.parse(line))?["id"]?.intValue == id
        }
        /// Whether the other side has hung up.
        func isOver() -> Bool { readLine() == nil && errno != EAGAIN }

        private func readLine() -> Data? {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                if let end = rest.firstIndex(of: 0x0A) {
                    defer { rest = Data(rest[(end + 1)...]) }
                    return Data(rest[..<end])
                }
                errno = 0
                let count = read(descriptor, &buffer, buffer.count)
                guard count > 0 else { return nil }
                rest.append(contentsOf: buffer[0..<count])
            }
        }
    }

    private func testManyBridges() async {
        func core() -> MCPServerCore { MCPServerCore(name: "test", version: "1", tools: []) { _, _, _ in .text("") } }
        func descriptors() -> Int { (0..<1024).filter { fcntl($0, F_GETFD) != -1 }.count }
        func threads() -> Int {
            var list: thread_act_array_t?, count = mach_msg_type_number_t(0)
            guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return 0 }
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
            return Int(count)
        }
        let steady = BridgeServer(core: core())
        guard (try? steady.start()) != nil, let line = Line(steady) else {
            check("a tool bridge starts", false)
            return
        }
        _ = await Task.detached { line.ping(0) }.value
        let (descriptorsBefore, threadsBefore) = (descriptors(), threads())
        var lost = 0, left = 0, failed = 0
        for round in 1...100 {
            let server = BridgeServer(core: core())
            guard (try? server.start()) != nil else { failed += 1; continue }
            // Some are stopped while somebody is only just connecting, or nobody ever did.
            let isIdle = round % 3 == 0
            let (isWhole, other) = await Task.detached { () -> (Bool, Line?) in
                guard !isIdle, let other = Line(server) else { return (line.ping(round), nil) }
                return (line.ping(round) && (round % 3 == 1 || other.ping(1)), other)
            }.value
            if !isWhole { lost += 1 }
            server.stop()
            server.stop()
            if let other {
                let isOver = await Task.detached { () -> Bool in
                    defer { close(other.descriptor) }
                    return other.isOver()
                }.value
                if !isOver { left += 1 }
            }
        }
        check("a hundred tool bridges come and go, and another loses nothing", lost == 0 && failed == 0, otherwise: "\(lost) lost, \(failed) not started")
        check("whoever is connected to one that is stopped is hung up on", left == 0, otherwise: "\(left) still open")
        let isClean = await waitUntil(2) { descriptors() <= descriptorsBefore && threads() <= threadsBefore + 8 }
        check("nothing of them is left", isClean, otherwise: "\(descriptors()) descriptors, \(descriptorsBefore) before; \(threads()) threads, \(threadsBefore) before")
        let isStillThere = await Task.detached { line.ping(1000) }.value
        check("the other goes on", isStillThere)
        steady.stop()
        close(line.descriptor)
    }

    // MARK: The center

    private func testNotStarted(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        rig.fresh()
        center.requestBegan()
        var slowest = 0.0
        func notStarted(_ name: String, _ why: String, app: String = "Notes", task: String = "Do it.") async {
            let began = Date()
            let useID = "id \(name)"
            let reply = Reply(await rig.router.answer(name: "start_helper", arguments: ["app": .string(app), "label": "Doing it", "task": .string(task)], useID: useID))
            slowest = max(slowest, Date().timeIntervalSince(began))
            check("no helper: \(name)", !reply.isError && reply.text == "Not started: \(why)" && rig.router.didEndEarly(useID) && !center.isWorking, otherwise: reply.text)
        }
        world.isOn = false
        await notStarted("switched off", "the user has switched helpers off. Do this part yourself.")
        world.isOn = true
        rig.fresh(ask: .changes)
        await notStarted("the user wants to be asked", "the user wants to be asked before changes, which a helper can't do. Do this part yourself.")
        rig.fresh()
        rig.router.sendKeysOnly(to: SelectionSource(appName: "Notes", processID: 1, bundleID: "test.wingsuit.notes"))
        await notStarted("a Rewrite", "this request is only about the selected text.")
        rig.fresh()
        await notStarted("a task that is too long", "the task is too long. Keep it under 8000 characters.", task: String(repeating: "x", count: 8001))
        await notStarted("no such app", "“Nowhere” couldn't be found for a helper. Do this part yourself with use_app.", app: "Nowhere")
        await notStarted("Wingsuit itself", "helpers can't use Wingsuit itself.", app: "Wingsuit")
        await notStarted("where the user is", "the user is in Pages themselves. Do this part yourself.", app: "Pages")
        rig.offLimits = ["test.wingsuit.notes"]
        await notStarted("off limits", OffLimits.refusal("Notes"))
        rig.offLimits = []
        await notStarted("a terminal", "Terminal is made for running commands, which a helper can't do. Do this part yourself.", app: "Terminal")
        world.path = nil
        await notStarted("no Claude Code", "a second Claude Code couldn't be started. Do this part yourself.")
        world.path = "/nowhere/claude"
        await notStarted("one that doesn't start", "a second Claude Code couldn't be started. Do this part yourself.")
        world.path = world.script.path
        _ = await rig.call("use_app", ["app": "Notes"])
        await notStarted("where the lead is", "you work in Notes yourself. Give the helper another app, or do this part yourself.")
        for arguments in [["app": "Notes", "label": " ", "task": "x"], ["app": "Notes", "label": "x"], ["label": "x", "task": "x"]] as [JSONValue] {
            let reply = Reply(await rig.router.answer(name: "start_helper", arguments: arguments))
            check("what is missing is an error", reply.isError && !center.isWorking, otherwise: reply.text)
        }
        check("each is answered at once", slowest < 0.05 * 4, otherwise: "\(slowest) s")
        check("nothing was started for any of them", world.launches.isEmpty && world.configFiles.isEmpty && world.ended.isEmpty && !center.hasSomethingToTell, otherwise: "\(world.launches.count) launches")
    }

    private func testFirstLookOfAHelper(_ world: HelperWorld) async {
        let rig = world.rig
        world.begin()
        let began = Date()
        let reply = await world.start("Notes", [["sleep": 1], ["tool": "click", "args": ["control": 1, "label": "Making a note"]], ["say": "The note is there."]], label: "Adding the note", useID: "first")
        let took = Date().timeIntervalSince(began)
        check("start_helper answers at once", reply.text == HelperPrompts.started(1, in: "Notes") && took < 0.5 && !rig.router.didEndEarly("first"),
              otherwise: "\(took) s: \(reply.text)")
        check("it is at work from then on", world.center.isWorking && world.center.isAtWork(useID: "first") && world.center.apps.map(\.name) == ["Notes"]
                && world.shown.last?.first == HelperOnShow(id: world.lastID, number: 1, seat: 0, app: "Notes", label: "Adding the note"), otherwise: "\(world.shown.last ?? [])")
        let config = AppPaths.helperConfigFile(world.lastID)
        let mode = (try? FileManager.default.attributesOfItem(atPath: config.path))?[.posixPermissions] as? Int
        check("nobody but the user can read the file that leads to its tools", mode == 0o600, otherwise: "\(mode ?? 0)")
        let isThere = await waitUntil(8) { !world.received.isEmpty }
        let blocks = world.received.first?["blocks"]?.arrayValue ?? [], text = blocks.first?["text"]?.stringValue ?? ""
        check("its first message has its part, the window and a picture of that", isThere && blocks.count == 2 && text.hasPrefix("[app: Notes] [time: ") && text.contains("[part]\nFAKE:") && text.contains("[/part]\n[first look]\n")
                && text.contains("button “New Note”") && blocks.last?["magic"]?.stringValue == "jpeg", otherwise: text)
        check("it has the tools of a helper", world.received.first?["tools"]?.arrayValue?.compactMap(\.stringValue) == ToolCatalog.forHelpers.map(\.name))
        let arguments = world.launches.first?["args"]?.arrayValue?.compactMap(\.stringValue) ?? []
        check("and is started like any other, with a prompt of its own", arguments == ClaudeLaunch.arguments(ClaudeLaunchOptions(model: "sonnet", effort: .low, mcpConfigPath: config.path, systemPrompt: HelperPrompts.app)),
              otherwise: arguments.prefix(12).joined(separator: " "))
        _ = await waitUntil(8) { !world.center.isWorking }
        let steps = world.shown.compactMap { $0.first?.step }
        check("what it does is shown in Claude's words", steps == ["Making a note"], otherwise: "\(steps)")
        check("its end is told once", world.ended.count == 1 && world.ended.first?.end == .done && world.ended.first?.useID == "first" && world.shown.last == [], otherwise: "\(world.ended)")
        check("it had a cursor in its app", world.cursors.log.first == "begin \(world.lastID) seat 0 Adding the note" && world.cursors.log.contains("say \(world.lastID) Making a note")
                && world.cursors.log.contains { $0.hasPrefix("point \(world.lastID) ") } && world.cursors.log.contains("leave \(world.lastID)"), otherwise: world.cursors.log.joined(separator: ", "))

        // It comes with the answer to whatever the lead calls next.
        let images = rig.router.imagesReturned
        let result = await rig.router.answer(name: "screenshot", arguments: [:])
        let told = Reply(result).text
        check("the lead hears of it with its next answer", told.contains("[helper 1, in Notes: Adding the note] Done, with 1 action.") && told.contains("[report]\nThe note is there.\n[/report]") && told.contains("Its window: “"), otherwise: told)
        check("with the picture, which counts", result.content.filter { if case .image = $0 { return true } else { return false } }.count == 2 && rig.router.imagesReturned == images + 2, otherwise: "\(rig.router.imagesReturned - images)")
        check("and only once", !Reply(await rig.router.answer(name: "screenshot", arguments: [:])).text.contains("[helper") && !world.center.hasSomethingToTell)
        check("the file is gone after that", await waitUntil(3) { world.configFiles.isEmpty })
    }

    private func testTwoAtATime(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        world.begin()
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        _ = await world.start("Notes", [["hang": true]])
        let same = await world.start("notes", [["hang": true]])
        check("two helpers never get the same app", same.text == "Not started: helper 1 works in Notes. Two never work in the same app. Do this part yourself once it is done.", otherwise: same.text)
        let second = await world.start("Post", [["hang": true]])
        check("a second one works beside the first", second.text.hasPrefix("Helper 2 has started, in Post.") && world.shown.last?.map(\.seat) == [0, 1] && world.shown.last?.map(\.number) == [1, 2], otherwise: second.text)
        let third = await world.start("Vault", [["hang": true]])
        check("a third doesn't", third.text == "Not started: two helpers are at work already. Do this part yourself, or call wait_for_helpers first.", otherwise: third.text)
        for number in 3...6 {
            // The first of the two, so that the seats change.
            let stopped = world.shown.last?.first
            center.longestWait = 0.1
            _ = await rig.router.answer(name: "wait_for_helpers", arguments: ["stop": [.int(stopped?.number ?? 0)]])
            let app = stopped?.app ?? ""
            _ = await waitUntil(6) { rig.router.occupant(app == "Notes" ? BackgroundRig.notes : BackgroundRig.mail) == nil }
            let next = await world.start(app, [["hang": true]])
            check("the next has the next number and the free seat", next.text.hasPrefix("Helper \(number) has started") && world.shown.last?.last?.seat == stopped?.seat, otherwise: next.text)
        }
        center.stopAll(.byLead)
        check("all of them end at once", !center.isWorking && world.shown.last == [])
        let seventh = await world.start("Notes", [["hang": true]])
        check("there are six for a request at most", seventh.text.hasPrefix("Not started: this request has had 6 helpers, which is the most. Do the rest yourself."), otherwise: seventh.text)
        world.begin()
        center.longestWait = 240
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        let anew = await world.start("Notes", [["hang": true]])
        check("the next request begins at 1 again", anew.text.hasPrefix("Helper 1 has started"), otherwise: anew.text)
        center.requestIsOver()
    }

    private func testLeadBesideHelpers(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        world.begin()
        rig.running.append(BackgroundRig.browser)
        rig.interfaces[BackgroundRig.browser.processID] = PracticeInterface([BackgroundRig.window("Start", [])])
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        _ = await world.start("Notes", [["hang": true]])
        for name in ["Notes", "notes.app"] {
            let taken = await rig.call("use_app", ["app": .string(name)])
            check("the lead keeps out of a helper's app", taken.isError && taken.text == HelperPrompts.helper(1, worksIn: "Notes") && !rig.router.background.isOn, otherwise: taken.text)
        }
        let own = await rig.call("use_app", ["app": "Post"])
        check("and works in another", !own.isError && own.text.contains("button “Next”"), otherwise: own.text)
        check("where it has a cursor meanwhile", world.cursors.log.contains("begin 0 seat - "), otherwise: world.cursors.log.joined(separator: ", "))
        let clicked = await rig.click(own, "button “Next”")
        check("which shows where it is at work", !clicked.isError && world.cursors.log.contains { $0.hasPrefix("point 0 ") } && world.cursors.log.contains { $0.hasPrefix("say 0 ") }, otherwise: world.cursors.log.joined(separator: ", "))

        rig.pagesOpenIn = BackgroundRig.notes
        let page = await rig.call("open_url", ["url": "https://example.com"])
        check("nor does it open a page there", page.text.contains(HelperPrompts.helper(1, worksIn: "Notes")) && rig.pagesOpened.isEmpty, otherwise: page.text)
        rig.pagesOpenIn = nil
        let unknown = await rig.call("open_url", ["url": "https://example.com"])
        check("or where there is no telling", unknown.text.contains(HelperPrompts.noTellingWhere) && rig.pagesOpened.isEmpty, otherwise: unknown.text)
        rig.pagesOpenIn = BackgroundRig.browser
        let opened = await rig.call("open_url", ["url": "https://example.com"])
        check("in any other app it does", !opened.isError && rig.pagesOpened.count == 1, otherwise: opened.text)

        for hasLeave in [false, true] {
            if hasLeave { rig.router.background.consent = .given }
            let front = await rig.call("bring_to_front", ["app": "Post", "why": "x", "user_agreed": true])
            let back = await rig.call("use_app")
            check("back at the screen, the lead is told that it can only look", !back.isError && back.text.contains(HelperPrompts.canOnlyLook) && !back.text.contains("bring_to_front"), otherwise: back.text)
            let click = await rig.call("click", ["x": 100, "y": 100])
            let open = await rig.call("open_app", ["name": "Post"])
            check("the screen stays the user's while a helper works\(hasLeave ? ", also after a yes" : "")", [front, click, open].allSatisfy { $0.isError && $0.text == HelperPrompts.screenIsUsers } && rig.questions.isEmpty && rig.leftUserAlone,
                  otherwise: "\(front.text) / \(click.text) / \(open.text)")
        }
        let look = await rig.call("screenshot")
        check("looking at it is allowed", !look.isError && look.hasPicture, otherwise: look.text)
        center.stopAll(.byLead)
        let after = await rig.call("use_app", ["app": "Notes"])
        check("once the helper is over, its app is the lead's again", !after.isError && after.text.contains("button “New Note”"), otherwise: after.text)
        check("and the lead's cursor is gone", world.cursors.log.last { $0.split(separator: " ").dropFirst().first == "0" } == "leave 0", otherwise: world.cursors.log.suffix(5).joined(separator: ", "))
        center.requestIsOver()

        // The user says no.
        world.begin()
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        _ = await world.start("Notes", [["hang": true]])
        rig.answer = { _ in .denied }
        let no = Reply(await rig.router.answer(name: "request_approval", arguments: ["action": "Send it"]))
        check("a no of the user's ends the helpers, and the lead hears what they did", !center.isWorking && no.text.hasPrefix("DENIED") && no.text.contains("[helper 1, in Notes: Doing it] Stopped before it did anything.") && no.text.hasSuffix(ToolRouter.tellWhatIsDone)
                && world.ended.last?.end == .stopped(.refused), otherwise: no.text)
        center.requestIsOver()
    }

    /// The lead has opened an app on the screen before it starts a helper.
    private func testAppsTheLeadHasOpened(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center, mail = BackgroundRig.mail
        func opensPost() async {
            world.begin()
            rig.interfaces[mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
            _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil && rig.router.occupant(mail) == nil }
            rig.router.openingRecorder = { _ in rig.comesForward(mail) }
            _ = await rig.call("open_app", ["name": "Post"])
            rig.router.openingRecorder = nil
        }
        await opensPost()
        _ = await world.start("Notes", [["hang": true]])
        _ = await waitUntil(8) { !world.received.isEmpty }
        check("an app that the lead has opened stays in front while a helper begins in another", rig.front == mail && world.received.count == 1, otherwise: rig.front.name)
        let own = await rig.call("use_app", ["app": "Post"])
        check("and once the lead goes on in it itself, the user gets the app back that they were in", !own.isError && own.text.contains("button “Next”") && rig.front == BackgroundRig.pages, otherwise: "\(rig.front.name): \(own.text)")

        await opensPost()
        _ = await world.start("Notes", [["hang": true]])
        _ = await waitUntil(8) { !world.received.isEmpty }
        rig.router.userTouchCount = { 1 }
        let theirs = await rig.call("use_app", ["app": "Post"])
        rig.router.userTouchCount = { 0 }
        check("unless they have gone to work there meanwhile", theirs.isError && theirs.text == BackgroundWording.userIsInOnly("Post") && rig.front == mail, otherwise: "\(rig.front.name): \(theirs.text)")

        for isSecond in [false, true] {
            await opensPost()
            if isSecond {
                _ = await world.start("Notes", [["hang": true]])
                _ = await waitUntil(8) { !world.received.isEmpty }
            }
            let there = await world.start("Post", [["hang": true]])
            let isInIt = await waitUntil(8) { world.received.count == (isSecond ? 2 : 1) }
            check("a helper can have the app that the lead has opened\(isSecond ? ", also after another has begun" : ""), and the user gets theirs back", there.text.contains("has started, in Post.") && isInIt && rig.front == BackgroundRig.pages,
                  otherwise: "\(rig.front.name): \(there.text)")
        }
        center.requestIsOver()

        // One that takes its time to open holds up nobody else.
        world.begin()
        rig.interfaces[mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil && rig.router.occupant(mail) == nil }
        rig.installed = [("Alpha", MenuApp(processID: 990_021, name: "Erste", bundleID: "test.first"), 3)]
        _ = await world.start("Alpha", [["hang": true]])
        _ = await waitUntil(2) { rig.opened == ["Alpha"] }
        let began = Date()
        let beside = await rig.call("use_app", ["app": "Post"])
        let took = Date().timeIntervalSince(began)
        check("while a helper's app is opening, the lead goes on in one that is open", !beside.isError && took < 1.5 && !rig.running.contains { $0.name == "Erste" }, otherwise: "\(took) s: \(beside.text)")
        center.requestIsOver()
        // It still comes, and not in the middle of the next request.
        _ = await waitUntil(4) { rig.running.contains { $0.name == "Erste" } }
    }

    /// What an app is called is only known for sure once it is open, and by then somebody can be there.
    private func testWhereAHelperEndsUp(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        let first = MenuApp(processID: 990_021, name: "Erste", bundleID: "test.first")
        func begins() async {
            world.begin()
            rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
            rig.interfaces[first.processID] = PracticeInterface([BackgroundRig.window("One", [BackgroundRig.button("Uno", 200, 200)])])
            _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil && rig.router.occupant(BackgroundRig.mail) == nil && rig.router.occupant(first) == nil }
        }
        func why() -> String { if case .gaveUp(let why)? = world.ended.last?.end { return why } else { return "\(world.ended)" } }
        await begins()
        rig.installed = [("Alpha", first, 0.2)]
        let start = await world.start("Alpha", [["hang": true]])
        let isKnown = await waitUntil(8) { world.shown.last?.first?.app == "Erste" }
        check("the user sees the app a helper is in by its own name", start.text.hasPrefix("Helper 1 has started, in Alpha.") && isKnown && world.shown.first?.first?.app == "Alpha", otherwise: "\(world.shown.last ?? [])")
        center.stopAll(.byLead)
        let told = center.takeReports().compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined()
        check("and so does the lead", told.hasPrefix("[helper 1, in Erste: Doing it]"), otherwise: told)

        await begins()
        rig.installed = [("Alpha", first, 0.6)]
        _ = await world.start("Alpha", [["hang": true]])
        _ = await waitUntil(2) { rig.opened == ["Alpha"] }
        rig.moves.note(click: true, forward: true)
        rig.comesForward(first)
        _ = await waitUntil(8) { !center.isWorking }
        check("a helper leaves an app to the user who has gone to its only window", "Not done: " + why() == BackgroundWording.userIsInOnly("Erste") && rig.front == first, otherwise: why())

        // Nothing says beforehand which app these are. Each is known as the one that has opened, once the time to wait for its name is over.
        let installedID = rig.router.backgroundHooks.installedID
        rig.router.backgroundHooks.installedID = { _ in nil }
        await begins()
        _ = await world.start("Notes", [["hang": true]])
        rig.installed = [("Memo", MenuApp(processID: 990_031, name: "Notes", bundleID: BackgroundRig.notes.bundleID), 0.1)]
        _ = await world.start("Memo", [["hang": true]])
        _ = await waitUntil(14) { !world.ended.isEmpty }
        check("a helper whose app turns out to be another helper's gives up", why() == "another helper works in Notes." && center.isWorking, otherwise: why())
        await begins()
        _ = await rig.call("use_app", ["app": "Post"])
        rig.running.removeAll { $0 == BackgroundRig.mail }
        rig.installed = [("Letters", BackgroundRig.mail, 0.1)]
        _ = await world.start("Letters", [["hang": true]])
        _ = await waitUntil(14) { !world.ended.isEmpty }
        check("and so does one whose app is the lead's", why() == "you work in Post yourself." && !center.isWorking, otherwise: why())
        rig.router.backgroundHooks.installedID = installedID
        center.requestIsOver()
    }

    private func testWaitingForHelpers(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        func wait(_ arguments: JSONValue = [:]) async -> Reply { Reply(await rig.router.answer(name: "wait_for_helpers", arguments: arguments)) }
        world.begin()
        rig.router.talk.requestBegins(messageID: "wait")
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        let none = await wait()
        check("without helpers, there is nothing to wait for", none.text == "No helper is at work, and there is nothing new to report." && !none.isError, otherwise: none.text)
        _ = await world.start("Notes", [["sleep": 0.5], ["say": "All there."]], label: "Adding the list")
        _ = await world.start("Post", [["sleep": 1]], label: "Reading")
        let all = await wait()
        check("wait_for_helpers gives what each reports, once all are done", all.text.contains("[helper 1, in Notes: Adding the list] Done, with no actions.") && all.text.contains("All there.")
                && all.text.contains("[helper 2, in Post: Reading] Ended early, before it did anything: it said nothing. Do the rest yourself.") && all.text.hasSuffix("All helpers are done. Their apps are yours again."), otherwise: all.text)
        check("each only once", await wait().text == none.text)

        world.begin()
        rig.interfaces[BackgroundRig.mail.processID] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Next", 200, 200)])])
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil && rig.router.occupant(BackgroundRig.mail) == nil }
        _ = await world.start("Notes", [["tool": "click", "args": ["control": 1, "label": "Making a note"]], ["hang": true]])
        _ = await waitUntil(8) { world.shown.last?.first?.step != nil && world.calls == 1 }
        center.longestWait = 0.2
        let long = await wait()
        check("after a while it says how far they are", long.text.hasPrefix("Helper 1, in Notes, is still at work: 1 action so far, the last one ") && long.text.hasSuffix(" ago (Making a note).\nCall wait_for_helpers again, or stop it with stop."), otherwise: long.text)
        center.longestWait = 240
        let soon = Task { @MainActor in
            await snooze(0.3)
            rig.router.talk.additions.add(Addition(rowID: UUID(), text: "Not the milk"))
        }
        let began = Date()
        let said = await wait()
        await soon.value
        check("it returns as soon as the user has said something", said.text.hasPrefix(HelperPrompts.dontHear([1])) && Date().timeIntervalSince(began) < 3 && center.isWorking, otherwise: said.text)
        rig.router.talk.requestBegins(messageID: "read")
        let stopped = await wait(["stop": [1, 5]])
        check("a helper can be stopped by its number", stopped.text.hasPrefix("Helper 1 has been stopped. Helper 5 isn't at work. [helper 1, in Notes: Doing it] Stopped, as you asked, after 1 action. Look at Notes before you go on")
                && stopped.text.hasSuffix("All helpers are done. Their apps are yours again."), otherwise: stopped.text)

        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        _ = await world.start("Notes", [["hang": true]])
        let stop = Task { @MainActor in
            await snooze(0.3)
            rig.router.cancelTurn()
        }
        let over = await wait()
        await stop.value
        check("Stop ends the waiting", over.isError && over.text == ToolRouter.stoppedMessage, otherwise: over.text)
        center.requestIsOver()
        check("nothing is kept of a request that is over", !center.hasSomethingToTell && center.takeReports().isEmpty)
    }

    private func testLimitsOfHelpers(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        defer { center.limits = HelperLimits() }
        world.begin()
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        center.limits.seconds = 2
        _ = await world.start("Notes", [["hang": "ignore-term"]])
        let isOver = await waitUntil(3) { !center.isWorking }
        check("a helper that hangs is over once its time is", isOver && world.ended.last?.end == .outOfTime, otherwise: "\(world.ended)")
        check("its Claude Code is gone soon, whatever it does about it, and so is its file", await waitUntil(6) { world.running.isEmpty && world.configFiles.isEmpty }, otherwise: "\(world.running)")

        center.limits = HelperLimits(seconds: 600, actions: 2, calls: 200)
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        _ = await world.start("Notes", [["tool": "press_key", "args": ["keys": "down"], "repeat": 5], ["say": "Never said"]])
        check("so is one that has used up its actions", await waitUntil(8) { !center.isWorking } && world.ended.last?.end == .outOfSteps, otherwise: "\(world.ended)")
        let told = center.takeReports().compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: "\n")
        check("the lead is told how many it had", told.contains("Ended after 2 actions, with as many steps as a helper gets. Look at Notes before you go on"), otherwise: told)
        center.requestIsOver()

        // Claude Code itself gives up, or never finds the tools.
        center.limits = HelperLimits()
        for (steps, why) in [([["exit": 1]], "its Claude Code stopped unexpectedly"), ([["error": "Please run /login"]], "the user isn't signed in to Claude Code")] as [(JSONValue, String)] {
            world.begin()
            _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
            _ = await world.start("Notes", steps)
            _ = await waitUntil(8) { !center.isWorking }
            check("a helper that can't go on says why", world.ended.last?.end == .gaveUp(why), otherwise: "\(world.ended)")
        }
        world.begin()
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        rig.app.set(silent: true)
        _ = await world.start("Notes", [["say": "Never said"]])
        let gaveUp = await waitUntil(8) { !center.isWorking }
        check("one that doesn't get into its app gives up with what use_app said", gaveUp && world.received.isEmpty && { if case .gaveUp(let why)? = world.ended.last?.end { return why.contains("Notes") && !why.hasPrefix("Not done") } else { return false } }(), otherwise: "\(world.ended)")
        rig.app.set()
        center.requestIsOver()
    }

    private func testAfterAHelpersEnd(_ world: HelperWorld) async {
        let rig = world.rig, center = world.center
        world.begin()
        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        _ = await world.start("Notes", [["late": ["tool": "click", "args": ["control": 1]]], ["say": "Done."]])
        _ = await waitUntil(8) { !center.isWorking }
        let log = rig.app.log
        let late = world.folder.appendingPathComponent("late.txt")
        let answered = await waitUntil(4) { FileManager.default.fileExists(atPath: late.path) }
        let words = (try? String(contentsOf: late, encoding: .utf8)) ?? ""
        check("a call that comes after the end is turned down", !answered || words.contains(HelperPrompts.hasEnded) || words == "{}", otherwise: words)
        check("and does nothing", rig.app.log == log, otherwise: rig.app.log.joined(separator: ", "))
        try? FileManager.default.removeItem(at: late)

        _ = await waitUntil(6) { rig.router.occupant(BackgroundRig.notes) == nil }
        let received = world.received.count
        _ = await world.start("Notes", [["hang": true]])
        _ = await waitUntil(8) { world.received.count > received }
        let ends = world.ended.count, shown = world.shown.count
        center.stopNow()
        check("at quit, its file is gone at once, and nobody is called back", world.configFiles.isEmpty && !center.isWorking && world.ended.count == ends && world.shown.count == shown)
        check("its Claude Code goes, too", await waitUntil(4) { world.running.isEmpty }, otherwise: "\(world.running)")
    }
}

/// A lead, helpers with the stand-in for Claude Code, and what is heard of them.
@MainActor
private final class HelperWorld {
    let rig: BackgroundRig
    let center: HelperCenter
    let cursors = CursorNotes()
    let folder: URL
    let script: URL
    var isOn = true
    var path: String?
    var ended: [(show: HelperOnShow, end: HelperEnd, useID: String?)] = []
    var shown: [[HelperOnShow]] = []
    var calls = 0

    init?(_ rig: BackgroundRig, root: URL) {
        self.rig = rig
        folder = root.appendingPathComponent("helpers' stand-in", isDirectory: true)
        script = folder.appendingPathComponent("claude")
        path = script.path
        center = HelperCenter(lead: rig.router, cursors: cursors)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(StandInClaude.source.utf8).write(to: script, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch { return nil }
        center.isOn = { [unowned self] in self.isOn }
        center.cliPath = { [unowned self] in self.path }
        center.settings = { ClaudeSettings(model: "sonnet", effort: .low, tier: nil) }
        center.onChange = { [unowned self] in self.shown.append($0) }
        center.onEnded = { [unowned self] in self.ended.append(($0, $1, $2)) }
        center.onToolCall = { [unowned self] _, _, _, _ in self.calls += 1 }
        // As the app does it.
        rig.router.onBackgroundChanged = { [unowned self] in self.center.leadWorks(in: $0) }
        rig.router.onActing = { [unowned self] in self.center.leadSays($0) }
    }

    /// A new request, with nothing noted of the one before.
    func begin() {
        center.requestIsOver()
        rig.fresh()
        center.requestBegan()
        (ended, shown, calls, cursors.log) = ([], [], 0, [])
        for name in ["received.jsonl", "launches.jsonl"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    func start(_ app: String, _ steps: JSONValue, label: String = "Doing it", useID: String? = nil) async -> BackgroundReply {
        BackgroundReply(await rig.router.answer(name: "start_helper", arguments: ["app": .string(app), "label": .string(label), "task": .string("FAKE:" + steps.serializedString())], useID: useID))
    }

    private func entries(_ name: String) -> [JSONValue] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONValue.parse(Data($0)) }
    }
    var received: [JSONValue] { entries("received.jsonl") }
    var launches: [JSONValue] { entries("launches.jsonl") }
    /// The process ids of those started that haven't gone yet.
    var running: [pid_t] { launches.compactMap { $0["pid"]?.intValue.map(pid_t.init) }.filter { kill($0, 0) == 0 } }
    var configFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.supportDirectory.path)) ?? []).filter { $0.hasPrefix(AppPaths.helperConfigPrefix) }
    }
    /// The id of the one that was started last.
    var lastID: Int { shown.flatMap { $0 }.map(\.id).max() ?? 0 }
}

/// Notes what the cursors are told.
@MainActor
private final class CursorNotes: HelperCursors {
    var log: [String] = []
    func begin(_ worker: Int, seat: Int?, label: String, app: pid_t) { log.append("begin \(worker) seat \(seat.map(String.init) ?? "-") \(label)") }
    func say(_ worker: Int, _ words: String) { log.append("say \(worker) \(words)") }
    func point(_ worker: Int, at spot: HelperSpot) { log.append("point \(worker) \(Int(spot.to.x)),\(Int(spot.to.y))") }
    func leave(_ worker: Int) { log.append("leave \(worker)") }
    func leaveAll() { log.append("leave all") }
}
