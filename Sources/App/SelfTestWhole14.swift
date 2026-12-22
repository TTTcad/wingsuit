import AppKit

// Two pairs of hands at one Mac: what the user does in the middle of something Claude does in the background, or right after it. Each of
// these went wrong in the review of 1.4.0 as a whole. The Mac is made up (SelfTestBackgroundRig.swift). A part of the group “background”.

private typealias Node = PracticeInterface.Node
private typealias Reply = BackgroundReply

private extension BackgroundRig {
    /// Which of the windows of Notes is in use there.
    var windowInUse: String { (app.app.more[.mainWindow]?.element?.reference as? Node)?.title ?? "-" }
    /// The user goes to Notes with a click on one of its windows.
    func userComes(to title: String) {
        moves.note(click: true, forward: true)
        app.change { app in app.more[.mainWindow] = app.children.first { $0.title == title }.map { .element(AppElement($0)) } }
        comesForward(Self.notes)
    }
    /// The user is in the window Claude works in, and has had their hands off for a while.
    func userWatches() async {
        userComes(to: "Shopping")
        await snooze(0.1)    // until it is known whose doing that was
        moves.forget()
        moves.note(key: true, ago: ToolRouter.userComesFirstFor + 1)
    }
    var keysDown: Int { posted.filter { $0.event.type == .keyDown }.count }
    /// Does something once so many keys have gone out.
    func afterKeys(_ count: Int, _ then: @escaping @MainActor () -> Void) {
        var isDone = false
        onPosted = { [unowned self] event in
            guard event.type == .keyDown, !isDone, self.keysDown >= count else { return }
            isDone = true
            DispatchQueue.main.async { MainActor.assumeIsolated { then() } }
        }
    }
    /// A field that takes nothing but keys, and shows what they wrote.
    func takesOnlyKeys(_ name: String) {
        let field = node(name), before = field.text ?? ""
        field.refuses = [.selectedText, .value]
        let next = onPosted
        onPosted = { [unowned self] event in
            if event.type == .keyDown { self.app.change { _ in field.text = before + self.sentText() } }
            next(event)
        }
    }
}

extension SelfTest {
    func testUsersHands(_ rig: BackgroundRig) async {
        rig.router.background.noticeShows = 0.1
        defer { rig.router.background.noticeShows = 1.2 }
        await testUserComesMidway(rig)
        await testClickOnAllow(rig)
        await testUserIsAtWorkAlready(rig)
        await testLettingGoOfWhatIsDragged(rig)
        await testChatKeepsItsKeyboard(rig)
        await testPageThatNeverOpens(rig)
        await testWhatTheUserPointsAt(rig)
        await testBubblesOfTheUsers(rig)
    }

    // MARK: Keys

    /// Claude's keys end the moment the user is where they go.
    private func testUserComesMidway(_ rig: BackgroundRig) async {
        let pages = BackgroundRig.pages
        var list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        rig.afterKeys(5) { rig.userComes(to: "Ideas") }
        let keys = await rig.call("press_key", ["keys": "backspace", "repeat": 40], useID: "keys")
        check("a key that goes many times over ends once the user comes to the app", (5...8).contains(rig.keysDown) && rig.windowInUse == "Ideas", otherwise: "\(rig.keysDown) keys, \(rig.windowInUse)")
        check("and Claude hears how far it got, and why", keys.text.contains("Pressed ⌫ \(rig.keysDown) of 40 times: \(BackgroundWording.userCameMidway)") && rig.router.didEndEarly("keys"), otherwise: keys.text)

        list = await rig.enter()
        let bigger = rig.menus.onChoose
        rig.menus.onChoose = { title in
            bigger(title)
            guard rig.menus.chosen.count == 3 else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { rig.userComes(to: "Ideas") } }
        }
        let shortcut = await rig.call("press_key", ["keys": "cmd+plus", "repeat": 20])
        check("so does a shortcut that stands for a menu item", (3...5).contains(rig.menus.chosen.count) && shortcut.text.contains("of 20 times: \(BackgroundWording.userCameMidway)"), otherwise: "\(rig.menus.chosen.count): \(shortcut.text)")

        // Nothing in the menus has the shortcut, and looking for it takes a moment.
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        let menus = rig.router.menuHooks.menus
        rig.router.menuHooks.menus = { app in
            let source = menus(app)
            return MenuSource(bar: { limit in Thread.sleep(forTimeInterval: 0.3); return source.bar(limit) }, under: source.under, now: source.now, press: source.press)
        }
        Task { @MainActor in
            await snooze(0.12)
            rig.userComes(to: "Ideas")
        }
        let none = await rig.call("press_key", ["keys": "cmd+j"])
        rig.router.menuHooks.menus = menus
        check("a shortcut isn't sent once the user is in another window of the app, and theirs stays in use", rig.posted.isEmpty && rig.windowInUse == "Ideas" && none.isError && none.text.contains("as the user is in it right now"),
              otherwise: "\(rig.keysDown) keys, \(rig.windowInUse), \(none.text)")

        // Return, after a text that went out as keys.
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        rig.afterKeys(2) { rig.userComes(to: "Ideas") }
        rig.takesOnlyKeys("Note")
        let entered = await rig.call("type_text", ["text": "Hi", "press_enter": true])
        check("nor is Return after a text", !rig.sentKeys().contains("+36") && rig.windowInUse == "Ideas" && entered.text.contains("Return was not pressed"), otherwise: "\(rig.sentKeys()), \(rig.windowInUse), \(entered.text)")

        // The wheel would go to the user's window, which lies over Claude's.
        list = await rig.enter()
        rig.app.change { app in
            let all = app.children
            all.forEach(app.putAway)
            app.add([all[1], all[0]])
        }
        rig.app.set(pause: 0.03)
        Task { @MainActor in
            await snooze(0.12)
            rig.userComes(to: "Ideas")
        }
        let wheel = await rig.call("scroll", ["control": .int(list.number("row “Ideas”")), "direction": "down"])
        rig.app.set()
        check("nor does the wheel put Claude's window over theirs", rig.windowInUse == "Ideas" && rig.posted.isEmpty && wheel.isError, otherwise: "\(rig.windowInUse), \(wheel.text)")

        // They have been watching in that very window, and now go on there.
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        await rig.userWatches()
        rig.afterKeys(5) { rig.moves.note(click: true, forward: true) }
        let here = await rig.call("press_key", ["keys": "backspace", "repeat": 40])
        check("in Claude's own window, keys end as soon as the user touches it", (5...8).contains(rig.keysDown) && here.text.contains(BackgroundWording.userCameMidway), otherwise: "\(rig.keysDown) keys: \(here.text)")
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        await rig.userWatches()
        rig.afterKeys(20) { rig.moves.note(key: true) }
        rig.takesOnlyKeys("Note")
        let text = await rig.call("type_text", ["text": .string(String(repeating: "abcde ", count: 40))])
        check("and so does a text", (20...30).contains(rig.keysDown) && text.text.contains("of 240 characters: \(BackgroundWording.userCameMidway)"), otherwise: "\(rig.keysDown) keys: \(text.text)")
        list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        await rig.userWatches()
        _ = await rig.call("press_key", ["keys": "backspace", "repeat": 12])
        check("while they only watch, all of it goes there", rig.keysDown == 12, otherwise: "\(rig.keysDown)")
        rig.comesForward(pages)
    }

    // MARK: Questions

    /// A click on Allow is an answer, and none of the user's moves in the window behind the question.
    private func testClickOnAllow(_ rig: BackgroundRig) async {
        let (pages, mail, vault) = (BackgroundRig.pages, BackgroundRig.mail, BackgroundRig.vault)
        /// As the monitor of Wingsuit's own windows hears it.
        func clicksAllow() {
            rig.moves.note(click: true, forward: true, isOurs: true, ago: 0.08)
            rig.moves.note(release: true, forward: true, isOurs: true)
        }
        var list = await rig.enter(ask: .everyAction)
        await rig.userWatches()
        rig.answer = { _ in clicksAllow(); return .allowed }
        let pinned = await rig.click(list, "checkbox “Pinned”")
        check("what the user has just allowed with a click is done, also in the window they are in", rig.node("Pinned").number == 1 && rig.questions.count == 2, otherwise: "\(rig.questions.count) questions, \(pinned.text)")
        // The same with macOS's own count, which hears that click as well.
        list = await rig.enter(ask: .everyAction)
        await rig.userWatches()
        rig.answer = { _ in
            let at = UsersMoves.now - 0.01
            rig.moves.count.click = { UsersMoves.now - at }
            rig.moves.count.release = { UsersMoves.now - at }
            return .allowed
        }
        let counted = await rig.click(list, "checkbox “Pinned”")
        check("by macOS's own count, too", rig.node("Pinned").number == 1, otherwise: counted.text)
        // An app that comes to the front because of what was allowed goes back.
        list = await rig.enter(ask: .everyAction)
        rig.answer = { _ in clicksAllow(); return .allowed }
        let loud = await rig.click(list, "button “Loud”")
        check("an app that comes forward right after the click on Allow is Claude's doing", await waitUntil(1) { rig.front == pages } && loud.text.contains("Notes came to the front because of that"), otherwise: "\(rig.front.name): \(loud.text)")
        list = await rig.enter(ask: .everyAction)
        rig.running.append(vault)
        rig.offLimits = ["test.wingsuit.vault"]
        rig.node("New Note").onPress = rig.brings(vault)
        rig.answer = { _ in clicksAllow(); return .allowed }
        let kept = await rig.click(list, "button “New Note”")
        check("one that is off limits is hidden again", rig.hiddenAgain == ["Vault"] && rig.front == pages && kept.isError, otherwise: "\(rig.hiddenAgain), \(rig.front.name)")
        // One that what was allowed opens, which takes a moment.
        list = await rig.enter(ask: .everyAction)
        rig.node("New Note").onPress = { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MainActor.assumeIsolated {
                    rig.launched[mail.processID] = 0.35
                    rig.comesForward(mail)
                }
            }
        }
        rig.answer = { _ in clicksAllow(); return .allowed }
        _ = await rig.click(list, "button “New Note”")
        check("and one that it opens goes back, too", await waitUntil(1) { rig.givenFront.first == pages.processID && rig.front == pages }, otherwise: rig.front.name)

        // The user has opened an app themselves, just before they answered.
        list = await rig.enter(ask: .everyAction)
        var openedAt = 0.0
        rig.answer = { _ in
            rig.moves.note(click: true, forward: true)
            openedAt = UsersMoves.now + 0.1
            await snooze(0.5)
            clicksAllow()
            return .allowed
        }
        _ = await rig.click(list, "checkbox “Pinned”")
        // It has taken a while to get there.
        await snooze(0.6)
        rig.launched[mail.processID] = UsersMoves.now - openedAt
        rig.comesForward(mail)
        await snooze(0.4)
        check("an app the user opened before they answered stays theirs", rig.front == mail && rig.givenFront.isEmpty, otherwise: "\(rig.front.name), \(rig.givenFront)")
    }

    // MARK: The screen, lent and given back

    /// Once the user is at work where Claude was, or somewhere else, nothing is taken away from in front of them.
    private func testUserIsAtWorkAlready(_ rig: BackgroundRig) async {
        let (notes, pages) = (BackgroundRig.notes, BackgroundRig.pages)
        /// The user's own clicks and keys, as the router counts them.
        var touches = 0
        rig.router.userTouchCount = { touches }
        defer { rig.router.userTouchCount = { 0 } }
        func lend() async {
            _ = await rig.call("bring_to_front", ["why": "it has to be dragged"])
            touches += 1    // while Claude is at it
            _ = await rig.call("press_key", ["keys": "a"])
        }
        _ = await rig.enter()
        await lend()
        touches += 2
        rig.router.endTurn()
        await snooze(0.5)
        check("an app the user has begun to work in stays in front after the request", rig.front == notes && rig.givenFront.isEmpty, otherwise: rig.front.name)
        _ = await rig.enter()
        await lend()
        touches += 2
        let back = await rig.call("use_app", ["app": "Notes", "window": "Ideas"])
        check("also when Claude goes on in the background", rig.front == notes && rig.givenFront.isEmpty && rig.keeper.usersApp == notes, otherwise: "\(rig.front.name): \(back.text)")
        _ = await rig.enter()
        await lend()
        rig.router.endTurn()
        check("with nothing touched since, they get their own back", await waitUntil(1) { rig.front == pages }, otherwise: rig.front.name)

        // Back in their own app by themselves, in another window of it.
        rig.fresh()
        let letters = rig.interfaces[pages.processID]!
        letters.change { app in
            app.add([BackgroundRig.window("Draft", [BackgroundRig.button("Print", 400, 300)], at: CGPoint(x: 200, y: 160))])
            app.more[.mainWindow] = app.children.first { $0.title == "Letter" }.map { .element(AppElement($0)) }
        }
        func inUse() -> String { (letters.app.more[.mainWindow]?.element?.reference as? Node)?.title ?? "-" }
        _ = await rig.call("use_app", ["app": "Notes"])
        await lend()
        rig.moves.note(click: true, forward: true)
        touches += 1
        rig.comesForward(pages)
        letters.change { app in app.more[.mainWindow] = app.children.first { $0.title == "Draft" }.map { .element(AppElement($0)) } }
        rig.router.endTurn()
        await snooze(0.5)
        check("the window they have gone on in themselves stays the one in use", rig.front == pages && inUse() == "Draft", otherwise: "\(rig.front.name), \(inUse())")
    }

    // MARK: Dragging

    /// What is dropped on an app opens it, and what is held over one brings it forward.
    private func testLettingGoOfWhatIsDragged(_ rig: BackgroundRig) async {
        let (notes, pages, mail) = (BackgroundRig.notes, BackgroundRig.pages, BackgroundRig.mail)
        for (how, isNew) in [("", false), (", which opens for it", true)] {
            _ = await rig.enter()
            rig.moves.note(click: true, forward: true, ago: 2)
            rig.keeper.acting(in: notes.processID)
            await snooze(0.6)
            rig.moves.note(release: true, forward: true)
            if isNew { rig.launched[mail.processID] = 0.05 }
            rig.comesForward(mail)
            await snooze(0.5)
            check("an app the user drops something on\(how) stays in front", rig.front == mail && rig.givenFront.isEmpty, otherwise: rig.front.name)
        }
        for isHeld in [true, false] {
            _ = await rig.enter()
            rig.moves.note(click: true, forward: true, ago: 2)
            rig.moves.count.holdsButton = { isHeld }
            rig.keeper.acting(in: notes.processID)
            await snooze(0.3)
            rig.comesForward(mail)
            await snooze(0.5)
            check(isHeld ? "so does one that comes forward as they hold something over it" : "without that, it is Claude's doing", rig.front == (isHeld ? mail : pages), otherwise: rig.front.name)
        }
        _ = await rig.enter()
        rig.moves.note(release: true, forward: true)
        check("letting go is no click: a menu that Claude has opened is still closed", rig.moves.sinceClick == .infinity && rig.moves.sinceAnything == .infinity && rig.moves.sinceForward < 1)
        rig.moves.forget()
        rig.moves.count.release = { 0.5 }
        check("macOS counts one that nobody hears of", rig.moves.sinceHidden < 1)
        rig.moves.note(release: true, forward: true, ago: 0.5)
        check("and one that was heard isn't hidden", rig.moves.sinceHidden == .infinity)
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        check("a button coming up can bring an app forward", up.map(UsersMoves.canBringAppsForward) == true)
        rig.moves.forget()
    }

    // MARK: The chat

    /// Whoever is writing in the chat goes on there when an app of Claude's has pushed itself forward.
    private func testChatKeepsItsKeyboard(_ rig: BackgroundRig) async {
        let (notes, pages) = (BackgroundRig.notes, BackgroundRig.pages)
        var has = true, lostAt: Double?, given = 0
        rig.keeper.chat = .init(hasKeyboard: { has }, lostKeyboardAt: { lostAt }, giveKeyboardBack: { (has, lostAt) = (true, nil); given += 1 })
        let giveFront = rig.router.backgroundHooks.giveFront
        rig.router.backgroundHooks.giveFront = { app, insists in
            loses()    // to the user's own app as well
            giveFront(app, insists)
        }
        defer {
            rig.router.backgroundHooks.giveFront = giveFront
            rig.keeper.chat = .init()
        }
        func loses() { if has { (has, lostAt) = (false, UsersMoves.now) } }
        func begin() async {
            _ = await rig.enter()
            (has, lostAt, given) = (true, nil, 0)
        }
        for isLate in [false, true] {
            await begin()
            if !isLate { loses() }
            rig.comesForward(notes)
            if isLate {
                await snooze(0.02)
                loses()
            }
            check("the chat gets its keyboard back once an app of Claude's is behind again\(isLate ? ", also if it only then hears that it has lost it" : "")", await waitUntil(1) { rig.front == pages && has && given == 1 },
                  otherwise: "\(rig.front.name), \(given) times")
        }
        // An app that comes forward twice, as many do while they open.
        await begin()
        for _ in 0..<2 {
            loses()
            rig.comesForward(notes)
            await snooze(0.1)
        }
        check("each time that happens", await waitUntil(1) { rig.front == pages && has }, otherwise: "\(rig.front.name), \(given) times")
        // The user has turned to their app meanwhile.
        await begin()
        rig.refusesFront = true
        loses()
        rig.comesForward(notes)
        await snooze(0.1)
        rig.moves.note(click: true, forward: true)
        rig.refusesFront = false
        rig.comesForward(pages)
        await snooze(0.8)
        check("not once they have clicked somewhere else", given == 0, otherwise: "\(given) times")
        await begin()
        rig.refusesFront = true
        loses()
        rig.comesForward(notes)
        await snooze(1)
        rig.moves.note(forward: true, shortcut: true)
        rig.refusesFront = false
        rig.comesForward(pages)
        await snooze(1.2)
        check("nor once they have gone back to their app with ⌘Tab", given == 0 && rig.front == pages, otherwise: "\(given) times, \(rig.front.name)")
        // Later on the app comes forward once more, and is put back. By then they are at work in an app, and the chat has long lost its keyboard.
        for (way, theirs) in [("a click", pages), ("⌘Tab", pages), ("another app", BackgroundRig.mail)] {
            await begin()
            rig.refusesFront = true
            loses()
            rig.comesForward(notes)
            await snooze(theirs == pages ? 2.1 : 0.1)    // Wingsuit has given up by then
            rig.moves.note(click: way == "a click", forward: true, shortcut: way != "a click")
            rig.refusesFront = false
            rig.comesForward(theirs)
            await snooze(0.9)
            rig.comesForward(notes)
            let isBack = await waitUntil(1) { rig.front == theirs }
            await snooze(0.2)
            check("nor when that happens again later, and they have gone on elsewhere: \(way)", isBack && given == 0, otherwise: "\(rig.front.name), \(given) times")
        }
        await begin()
        (has, lostAt) = (false, UsersMoves.now - 5)
        rig.comesForward(notes)
        _ = await waitUntil(1) { rig.front == pages }
        await snooze(0.3)
        check("nor if they weren't writing there", given == 0, otherwise: "\(given) times")
        // They write in it as Claude, which was lent the screen, is done.
        await begin()
        _ = await rig.call("bring_to_front", ["why": "it has to be dragged"])
        _ = await rig.call("press_key", ["keys": "a"])
        (has, lostAt, given) = (true, nil, 0)
        rig.router.endTurn()
        check("and as the user's app comes back at the end of a request", await waitUntil(1) { rig.front == pages && has && given == 1 }, otherwise: "\(rig.front.name), \(given) times")
    }

    // MARK: Pages

    private func testPageThatNeverOpens(_ rig: BackgroundRig) async {
        _ = await rig.enter()
        let openPage = rig.router.backgroundHooks.openPage
        var held: [CheckedContinuation<MenuApp?, Never>] = []
        rig.router.backgroundHooks.openPage = { _ in await withCheckedContinuation { held.append($0) } }
        defer { rig.router.backgroundHooks.openPage = openPage }
        let opening = Task { await rig.call("open_url", ["url": "example.com"]) }
        _ = await waitUntil(2) { !held.isEmpty }
        rig.router.cancelTurn()
        var reply: Reply?
        Task { reply = await opening.value }
        check("Stop doesn't wait for a browser that never says it has opened a page", await waitUntil(1) { reply != nil } && reply?.text.contains(ToolRouter.stoppedMessage) == true, otherwise: reply?.text ?? "no answer")
        held.forEach { $0.resume(returning: nil) }
    }

    // MARK: What is in front of the user

    /// With the switch in Settings alone, “archive this” is done where the user sees it, as without it.
    private func testWhatTheUserPointsAt(_ rig: BackgroundRig) async {
        let click: JSONValue = ["x": 10, "y": 10]
        func begin(_ wish: BackgroundWish = .always, points: Bool = true) {
            rig.fresh()
            rig.router.background.wish = wish
            rig.router.background.pointsAtScreen = points
        }
        begin()
        _ = await rig.call("screenshot")
        let first = await rig.call("click", click)
        let then = await rig.call("press_key", ["keys": "a"])
        check("what the user points at is done on the screen at once, with the switch on", !first.isError && !then.isError && rig.events > 0 && rig.questions.isEmpty && rig.tookScreen > 0, otherwise: "\(first.text) \(then.text)")
        // “Open this link”: what comes up is what they want to see.
        rig.comesForward(BackgroundRig.browser)
        await snooze(0.1)
        rig.router.endTurn()
        await snooze(0.4)
        check("and what it brings up stays in front", rig.front == BackgroundRig.browser && rig.givenFront.isEmpty, otherwise: "\(rig.front.name), \(rig.givenFront)")

        begin()
        let list = await rig.call("use_app", ["app": "Notes"])
        let pinned = await rig.click(list, "checkbox “Pinned”")
        _ = await rig.call("use_app")
        let taken = await rig.call("click", click)
        check("Claude can still begin in the background, and then stays there", !pinned.isError && taken.text == BackgroundWording.takesScreen && rig.events == 0 && rig.front == BackgroundRig.pages, otherwise: "\(pinned.text) \(taken.text)")
        begin(.asked)
        check("with the background asked for in words, that is where it is done", (await rig.call("click", click)).text == BackgroundWording.wantsBackground && rig.events == 0)
        begin(points: false)
        check("and without anything pointed at, the switch counts", (await rig.call("click", click)).text == BackgroundWording.prefersBackground && rig.events == 0)
        rig.router.endTurn()
        rig.router.beginTurn(mode: .act)
        check("the next request points at nothing by itself", !rig.router.background.pointsAtScreen)
        // It ended in a window last, and may think that it still works there.
        _ = await rig.enter()
        rig.goesOn(.always)
        rig.router.background.pointsAtScreen = true
        check("nor does a click go to the user's app when Claude hasn't seen the screen since it left its window", (await rig.call("click", click)).text == BackgroundWording.windowWasLeft && rig.events == 0)
    }

    /// A browser asks the user something in a bubble over their window, which mostly lies over Claude's window as well.
    private func testBubblesOfTheUsers(_ rig: BackgroundRig) async {
        func bubble(_ title: String, _ button: String, floats: Bool = false, y: CGFloat = 90) -> Node {
            Node("AXWindow", floats ? "AXFloatingWindow" : "AXUnknown", title, CGRect(x: 180, y: y, width: 220, height: 60),
                 [BackgroundRig.button(button, 200, y + 10), Node("AXTextField", "", "\(title) name", CGRect(x: 300, y: y + 10, width: 90, height: 24)).set { $0.text = "alex.morgan" }])
        }
        /// The windows of Notes, the frontmost first.
        func lie(_ windows: [Node]) {
            rig.app.change { app in
                app.children.forEach(app.putAway)
                app.add(windows)
            }
        }
        func window(_ title: String) -> Node { rig.app.windows.first { $0.title == title } ?? Node("AXUnknown") }
        func titles(_ windows: [BackgroundWindow]) -> [String] { windows.map(\.title).sorted() }

        rig.fresh()
        rig.userComes(to: "Ideas")
        lie([bubble("Save password?", "Never"), window("Ideas"), window("Shopping")])
        let list = await rig.call("use_app", ["app": "Notes"])
        check("a bubble over the user's own window isn't told of, though it lies over Claude's, too", list.text.contains("You now work in “Shopping”") && !list.text.contains("Never") && !list.text.contains("alex"), otherwise: list.text)
        check("nor is it in the picture", titles(rig.neighbours.others) == ["Ideas", "Save password?"] && rig.neighbours.floating == [], otherwise: "\(titles(rig.neighbours.others)), \(String(describing: rig.neighbours.floating))")
        rig.app.forget()
        _ = await rig.call("click", .object(rig.spot(240, 112)))
        check("a click there goes to Claude's window, which is what the picture shows", rig.app.log == ["AXPress New Note"], otherwise: "\(rig.app.log)")
        // They go on in another app, and the bubble stays.
        rig.moves.note(click: true, forward: true)
        rig.comesForward(BackgroundRig.pages)
        let away = await rig.call("screenshot")
        rig.app.forget()
        _ = await rig.call("click", .object(rig.spot(240, 112)))
        check("it stays theirs once they are in another app", !away.text.contains("Never") && titles(rig.neighbours.others) == ["Ideas", "Save password?"] && rig.app.log == ["AXPress New Note"], otherwise: "\(titles(rig.neighbours.others)), \(rig.app.log), \(away.text)")

        // One of Claude's own.
        rig.fresh()
        rig.userComes(to: "Ideas")
        lie([window("Ideas"), bubble("Share", "Copy Link"), window("Shopping")])
        let own = await rig.call("use_app", ["app": "Notes"])
        rig.app.forget()
        let pressed = await rig.click(own, "button “Copy Link”")
        check("a bubble right over Claude's window is listed, and can be used", own.text.contains("button “Copy Link” in the small window “Share”") && rig.app.log == ["AXPress Copy Link"] && titles(rig.neighbours.others) == ["Ideas"], otherwise: "\(own.text) \(pressed.text)")

        // What floats over all windows goes with the one in use.
        rig.fresh()
        lie([bubble("Inspector", "Blue", floats: true), window("Shopping"), window("Ideas")])
        let floats = await rig.call("use_app", ["app": "Notes"])
        check("a palette that floats over everything is Claude's while the user is in another app", floats.text.contains("button “Blue” in the small window “Inspector”") && rig.neighbours.floating == nil, otherwise: floats.text)
        rig.userComes(to: "Ideas")
        rig.app.forget()
        let refused = await rig.click(floats, "button “Blue”")
        check("and the user's once they are in another window there: Claude doesn't press anything in it by its number", rig.app.log.isEmpty && refused.text.contains(BackgroundWording.unknownControl(floats.number("button “Blue”"))), otherwise: "\(rig.app.log), \(refused.text)")
        _ = await rig.call("click", .object(rig.spot(240, 112)))
        check("nor by its place", rig.app.log == ["AXPress New Note"] && rig.neighbours.floating == [], otherwise: "\(rig.app.log)")
        // A list of suggestions that came up because of Claude.
        let suggestions = CGRect(x: 500, y: 400, width: 200, height: 80)
        rig.node("New Note").onPress = { [unowned rig] _ in rig.openMenus.add(suggestions) }
        _ = await rig.click(floats, "button “New Note”")
        check("what came up because of Claude is in its picture", rig.neighbours.floating == [suggestions], otherwise: "\(String(describing: rig.neighbours.floating))")
        _ = await rig.click(floats, "button “New Note”")
        check("what was there before isn't", rig.neighbours.floating == [], otherwise: "\(String(describing: rig.neighbours.floating))")

        // They open another window between Claude's look at the windows and the picture.
        rig.fresh()
        rig.userComes(to: "Ideas")
        lie([bubble("Save password?", "Never"), window("Ideas"), window("Shopping")])
        let belonging = rig.router.backgroundHooks.belonging, app = rig.app, another = BackgroundRig.window("New Tab", [])
        rig.router.backgroundHooks.belonging = { small, window, id, besides in
            let own = belonging(small, window, id, besides)
            app.change { if $0.find("New Tab") == nil { $0.add([another]) } }
            return own
        }
        _ = await rig.call("use_app", ["app": "Notes"])
        rig.router.backgroundHooks.belonging = belonging
        check("a window they have just opened isn't in it either", titles(rig.neighbours.others) == ["Ideas", "New Tab", "Save password?"], otherwise: "\(titles(rig.neighbours.others))")

        // What theirs is called is nobody's business.
        rig.fresh()
        rig.userComes(to: "Ideas")
        let missing = await rig.call("use_app", ["app": "Notes", "window": "Budget"])
        check("the title of the window they are in isn't told", missing.isError && missing.text.contains("“Shopping”") && !missing.text.contains("Ideas"), otherwise: missing.text)
        rig.comesForward(BackgroundRig.pages)
    }
}
