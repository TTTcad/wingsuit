import AppKit

// Working in the background: that nothing Claude does ends up where the user is, or anywhere else than it was meant for. Each of
// these went wrong once, or could have. The Mac is made up (SelfTestBackgroundRig.swift).

private typealias Node = PracticeInterface.Node
private typealias Reply = BackgroundReply

private extension BackgroundRig {
    /// Notes, with the user in Pages, and a caret in one of its fields.
    func enterTyping(in control: String) async -> Reply {
        let list = await enter()
        _ = await click(list, control)
        return list
    }

    /// Which of the windows of Notes is in use there.
    var inUse: String { (app.app.more[.mainWindow]?.element?.reference as? Node)?.title ?? "-" }
    func use(_ title: String) {
        app.change { app in app.more[.mainWindow] = app.children.first { $0.title == title }.map { .element(AppElement($0)) } }
    }
    func gives(_ seconds: Double) async { await snooze(seconds) }
}

private extension PracticeInterface {
    func row(_ name: String) -> Node? { find(name)?.parent?.parent }
}

extension SelfTest {
    // MARK: Who is in front

    func testUsersAppStaysInFront(_ rig: BackgroundRig) async {
        let (notes, pages, mail) = (BackgroundRig.notes, BackgroundRig.pages, BackgroundRig.mail)
        var list = await rig.enter()
        let loud = await rig.click(list, "button “Loud”")
        check("an app that comes to the front because of Claude goes back, and Claude is told", rig.front == pages && rig.givenFront == [pages.processID] && rig.insisted == 0
                && loud.text.contains("Notes came to the front because of that, so Wingsuit put the user's app back in front."), otherwise: "\(loud.text) in front \(rig.front.name)")
        check("only once", !(await rig.call("wait", ["seconds": 0.2])).text.contains("came to the front"))
        rig.refusesGently = true
        rig.comesForward(notes)
        check("should macOS turn down the gentle way, which leaves other windows as they are, the app comes by itself", await waitUntil(1) { rig.front == pages } && rig.insisted == 1, otherwise: "\(rig.insisted)")

        // However late: a page that has loaded, say.
        _ = await rig.enter()
        await snooze(FrontKeeper.actionShows + 0.3)
        rig.moves.note(key: true, ago: 0.1)    // they are in the middle of a sentence
        rig.comesForward(notes)
        check("also long after the last thing Claude did there", await waitUntil(1) { rig.front == pages && rig.givenFront.count == 1 })
        check("which Claude is told then", await rig.call("wait", ["seconds": 0.2]).text.contains("Notes came to the front"))
        // And right after the request.
        _ = await rig.enter()
        rig.router.endTurn()
        rig.comesForward(notes)
        check("and right after the request is over", await waitUntil(1) { rig.front == pages })
        rig.moves.note(click: true, forward: true)
        rig.comesForward(notes)
        await snooze(0.15)
        check("unless the user goes there then", rig.front == notes)
        _ = await rig.enter()
        rig.keeper.watchesOnFor = 0.2
        rig.router.endTurn()
        await snooze(0.5)
        rig.comesForward(notes)
        await snooze(0.15)
        check("not for good, though", rig.front == notes && rig.givenFront.isEmpty)
        rig.keeper.watchesOnFor = 10

        // The user goes there themselves: a click on its window, say.
        _ = await rig.enter()
        rig.moves.note(click: true, forward: true)
        rig.comesForward(notes)
        await snooze(0.1)
        check("the user can go there themselves", rig.front == notes && rig.givenFront.isEmpty && rig.keeper.usersApp == notes)

        // A document that Claude opened: its app takes its time. The user is at work meanwhile, clicking and typing.
        list = await rig.enter()
        rig.app.row("Trip")?.actions = [.open]
        _ = await rig.click(list, "row “Trip”", ["clicks": 2])
        await snooze(FrontKeeper.actionShows + 0.4)
        rig.launched[mail.processID] = FrontKeeper.actionShows + 0.3
        rig.moves.note(click: true, forward: true, ago: 1.2)
        rig.comesForward(mail)
        check("an app that Claude's double-click has opened goes back, however long it took to come", await waitUntil(1) { rig.front == pages && rig.givenFront.count == 1 }, otherwise: rig.front.name)
        rig.comesForward(mail)
        check("and once more as its window shows", await waitUntil(1) { rig.front == pages && rig.givenFront.count == 2 }, otherwise: rig.front.name)
        // They have opened an app themselves, which takes long to come, and Claude does something just before it does.
        for ago in [7.0, 20.0] {
            _ = await rig.enter()
            rig.moves.note(click: true, forward: true, ago: ago)
            rig.launched[mail.processID] = ago - 0.4
            rig.keeper.acting(in: notes.processID)
            rig.comesForward(mail)
            await snooze(0.15)
            check("one the user has opened is theirs, also \(Int(ago)) seconds later", rig.front == mail && rig.givenFront.isEmpty)
        }
        _ = await rig.enter()
        rig.keeper.acting(in: notes.processID)
        rig.comesForward(mail)
        check("another app that is open already goes back too when something Claude did has just brought it", await waitUntil(1) { rig.front == pages && rig.givenFront.count == 1 })
        // The window that asks for a password.
        _ = await rig.enter()
        rig.ofMacOS = [mail.processID]
        rig.keeper.acting(in: notes.processID)
        rig.comesForward(mail)
        await snooze(0.15)
        check("nothing of macOS's own is ever pushed back", rig.front == mail && rig.givenFront.isEmpty)

        // To another desktop, by whichever way. macOS keeps some of the keys for that to itself.
        for (way, moves) in [
            ("a swipe", { rig.sinceSwipe = 0.5 }), ("⌃→, of which only macOS hears", { rig.moves.count.key = { 0.9 } }),
            ("another way, the desktop having changed just before", { rig.router.spaces.sinceChange = { 0.4 } }),
        ] as [(String, () -> Void)] {
            _ = await rig.enter()
            rig.keeper.acting(in: notes.processID)
            moves()
            rig.comesForward(notes)
            await snooze(0.2)
            check("they aren't pulled back when they go to another desktop with \(way)", rig.front == notes && rig.givenFront.isEmpty)
        }
        func modifier(_ code: UInt16) -> Bool {
            NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code).map(UsersMoves.canBringAppsForward) ?? false
        }
        check("⌘, ⌃, ⌥ and fn count as moves to another app, ⇧ and ⇪ don't", [54, 55, 58, 59, 61, 62, 63].allSatisfy(modifier) && ![56, 57, 60].contains(where: modifier))
        rig.moves.forget()
        rig.moves.note(key: true)
        rig.moves.count.key = { 0 }
        let typing = rig.moves.sinceHidden
        rig.moves.count = .init(key: { 0 }, keysAreSecret: { true })
        rig.moves.note(key: true, ago: 5)
        check("a key that somebody has heard of is none that macOS took, nor is one of a password", typing == .infinity && rig.moves.sinceHidden == .infinity)

        // Wingsuit's own Settings are open, and in front.
        let wingsuit = MenuApp(processID: getpid(), name: "Wingsuit", bundleID: Bundle.main.bundleIdentifier)
        rig.fresh()
        rig.front = wingsuit
        rig.ownWindowIsOpen = true
        _ = await rig.call("use_app", ["app": "Notes"])
        rig.comesForward(notes)
        check("Wingsuit's own window goes back in front, too", await waitUntil(1) { rig.givenFront.first == getpid() })
        rig.comesForward(wingsuit)
        rig.givenFront = []
        rig.ownWindowIsOpen = false
        rig.comesForward(pages)
        await snooze(0.2)
        check("once the user has closed it, the app that comes forward is where they are", rig.givenFront.isEmpty && rig.front == pages && rig.keeper.usersApp == pages, otherwise: "\(rig.givenFront)")

        _ = await rig.enter()
        rig.refusesFront = true
        rig.comesForward(notes)
        _ = await waitUntil(1) { rig.givenFront.count >= 5 }
        await snooze(1.1)
        let stays = await rig.call("wait", ["seconds": 0.2])
        check("should macOS not let Wingsuit at all, Claude is told that", stays.text.contains("is in the user's way now"), otherwise: stays.text)
        rig.refusesFront = false

        // An app the user keeps to themselves, brought up by a link.
        for isInList in [false, true] {
            list = await rig.enter()
            rig.running.append(BackgroundRig.vault)
            rig.offLimits = ["test.wingsuit.vault"]
            rig.node("New Note").onPress = rig.brings(BackgroundRig.vault)
            let press = JSONValue.int(list.number("button “New Note”")), pinned = JSONValue.int(list.number("checkbox “Pinned”"))
            let vault = isInList ? await rig.call("do_actions", ["actions": [["action": "click", "control": press], ["action": "click", "control": pinned]]]) : await rig.call("click", ["control": press])
            check("an off-limits app that comes up because of Claude is hidden again, and Claude is told\(isInList ? ", also in a list, which ends there" : "")",
                  vault.isError && rig.hiddenAgain == ["Vault"] && vault.text.contains(OffLimits.hiddenAgain("Vault")) && rig.front == pages && rig.node("Pinned").number == 0, otherwise: "\(vault.text) \(rig.hiddenAgain)")
        }
    }

    func testScreenIsGivenBack(_ rig: BackgroundRig) async {
        let (notes, pages, mail) = (BackgroundRig.notes, BackgroundRig.pages, BackgroundRig.mail)
        rig.router.background.noticeShows = 0.2
        defer {
            rig.router.background.noticeShows = 1.2
            rig.router.background.longestWaitForPause = 10
        }
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "it has to be dragged"])
        let lent = rig.front
        _ = await rig.call("press_key", ["keys": "a"])
        let back = await rig.call("use_app", ["app": "Notes"])
        check("after lending Claude the screen, the user gets it back as Claude goes on in the background", lent == notes && rig.front == pages && !back.isError && rig.keeper.usersApp == pages, otherwise: "\(rig.front.name) \(back.text)")
        _ = await rig.call("bring_to_front", ["why": "again"])
        _ = await rig.call("press_key", ["keys": "a"])
        rig.router.endTurn()
        check("and at the end of the request", await waitUntil(1) { rig.front == pages })
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "to show it"])
        rig.router.endTurn()
        await snooze(0.4)
        check("an app that was only brought forward stays there, to be seen", rig.front == notes)
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "they want to read it", "user_wants_to_see": true])
        _ = await rig.call("press_key", ["keys": "a"])
        rig.router.endTurn()
        await snooze(0.4)
        check("and so does what the user has said they want to see there", rig.front == notes && rig.questions.isEmpty)
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "x"])
        _ = await rig.call("press_key", ["keys": "a"])
        rig.router.cancelTurn()
        rig.router.endTurn()
        await snooze(0.4)
        check("after Stop, the user takes over from what they see", rig.front == notes)
        // What the user wanted to see stays while Claude goes on in the background somewhere else.
        rig.fresh()
        rig.router.background.wish = .always
        rig.router.openingRecorder = { _ in rig.comesForward(mail) }
        _ = await rig.call("open_app", ["name": "Post"])
        rig.router.openingRecorder = nil
        let elsewhere = await rig.call("use_app", ["app": "Notes"])
        check("an app that Claude has opened for them to see stays in front as it goes on in another", rig.front == mail && rig.keeper.usersApp == mail && !elsewhere.isError, otherwise: "\(rig.front.name) \(elsewhere.text)")
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "x"])
        _ = await rig.call("press_key", ["keys": "a"])
        await snooze(3.1)    // what comes forward right after that is taken for the app that was asked for
        rig.moves.note(click: true, forward: true)
        rig.comesForward(mail)
        await snooze(0.1)
        rig.router.endTurn()
        await snooze(0.4)
        check("once the user has gone somewhere else themselves, that is where they stay", rig.front == mail)
        // Both are at work in one app, each in a window. Claude's comes before theirs for a while.
        _ = await rig.enter()
        rig.use("Ideas")
        rig.front = notes
        rig.keeper.stop()
        rig.router.background.wish = .always
        _ = await rig.call("use_app", ["app": "Notes", "window": "Shopping"])
        _ = await rig.call("bring_to_front", ["why": "x"])
        rig.use("Shopping")
        _ = await rig.call("press_key", ["keys": "a"])
        rig.router.endTurn()
        check("in the same app, it is their window they get back", await waitUntil(1) { rig.inUse == "Ideas" }, otherwise: rig.inUse)

        // Without a question, they are told, and may end their sentence.
        _ = await rig.enter(ask: .never)
        rig.router.background.longestWaitForPause = 0.6
        rig.moves.count.key = { 0 }
        let typing = await rig.call("bring_to_front", ["why": "x"], useID: "typing")
        check("without a question, Claude doesn't take the screen while the user is typing", typing.text == BackgroundWording.screenInUse("Notes") && !typing.isError && rig.front == pages && rig.tookScreen == 0
                && rig.router.didEndEarly("typing") && rig.router.background.isOn, otherwise: typing.text)
        rig.router.background.longestWaitForPause = 5
        rig.notices = []
        rig.moves.count = .init()
        rig.moves.note(key: true)
        let began = Date()
        let taken = await rig.call("bring_to_front", ["why": "x"])
        check("it says that it needs it, and waits until they pause", taken.text.hasPrefix(BackgroundWording.hasScreen("Notes")) && rig.notices == [true, false] && Date().timeIntervalSince(began) >= 0.95, otherwise: "\(taken.text) \(rig.notices)")
        _ = await rig.enter(ask: .never)
        rig.moves.count.key = { 0 }
        let waits = Task { await rig.call("bring_to_front", ["why": "x"]) }
        await snooze(0.3)
        rig.router.cancelTurn()
        check("Stop ends that at once", await waits.value.text == ToolRouter.stoppedMessage && rig.front == pages && rig.notices.last == false)
        _ = await rig.enter()
        _ = await rig.call("bring_to_front", ["why": "x"])
        check("after a question, which they have answered, there is no such wait", rig.questions.count == 1 && rig.notices.isEmpty)
        _ = await rig.call("use_app", ["app": "Notes"])
        _ = await rig.call("bring_to_front", ["why": "once more"])
        check("the second time, without one, there is", rig.questions.count == 1 && rig.notices == [true, false])
    }

    // MARK: The user in the same app

    func testUserInTheSameApp(_ rig: BackgroundRig) async {
        let notes = BackgroundRig.notes
        /// They are in one of its windows themselves.
        func theyAre(in title: String) {
            rig.front = notes
            rig.use(title)
        }
        rig.fresh()
        theyAre(in: "Ideas")
        rig.app.focus(rig.node("Other Window"))
        let beside = await rig.call("use_app", ["app": "Notes"])
        check("when the user is in the app themselves, Claude takes another of its windows, and is told", beside.text.contains("You now work in “Shopping”") && beside.text.contains("The user is in Notes themselves right now, in another of its windows") && !beside.text.contains("Its other windows"), otherwise: beside.text)
        for (tool, arguments) in [("press_key", ["keys": "backspace"]), ("press_key", ["keys": "cmd+w"]), ("choose_menu", ["path": ["File", "Close"]]), ("press_key", ["keys": "return"])] as [(String, JSONValue)] {
            let refused = await rig.call(tool, arguments)
            check("\(tool) would go to the user's window, so it isn't done, and that is said", refused.isError && refused.text.contains("another window of Notes, as the user is in it") && !refused.text.contains("Ideas"), otherwise: refused.text)
        }
        check("nothing was sent or chosen, and their window is in use as before", rig.posted.isEmpty && rig.menus.chosen.isEmpty && rig.inUse == "Ideas")
        _ = await rig.click(beside, "text field “Title”")
        let typed = await rig.call("type_text", ["text": "!"])
        check("the controls of Claude's window can be used all the same", rig.node("Title").text == "List!" && rig.inUse == "Ideas" && rig.posted.isEmpty, otherwise: typed.text)

        rig.fresh()
        theyAre(in: "Shopping")
        rig.app.focus(rig.node("Note"))
        let same = await rig.call("use_app", ["app": "Notes", "window": "Shopping"])
        check("their own window isn't one to work in", same.isError && same.text == BackgroundWording.userIsIn("Notes") && !rig.router.background.isOn, otherwise: same.text)
        rig.app.change { $0.remove($0.children[1]) }
        let only = await rig.call("use_app", ["app": "Notes"])
        check("nor is it when there is no other", only.isError && only.text == BackgroundWording.userIsInOnly("Notes") && !rig.router.background.isOn && rig.opened.isEmpty, otherwise: only.text)
        check("and Claude doesn't take the screen instead", await rig.call("press_key", ["keys": "a"]).text == BackgroundWording.takesScreen && rig.events == 0)
        rig.app.change { $0.children.forEach($0.remove) }
        check("nothing opens in an app they are in", await rig.call("use_app", ["app": "Notes"]).isError && rig.opened.isEmpty)

        // Claude's own window closes while they are in the only other one.
        rig.fresh()
        theyAre(in: "Ideas")
        let two = await rig.call("use_app", ["app": "Notes"])
        let shopping = rig.app.app.children[0]
        rig.node("Close Me").onPress = { _ in rig.app.app.remove(shopping) }
        let closed = await rig.click(two, "button “Close Me”")
        check("once its own window has closed, Claude doesn't go on in the one they are in", closed.text.contains(BackgroundWording.onlyTheirsLeft("Notes")) && !closed.text.contains("Other Window"), otherwise: closed.text)
        rig.app.forget()
        let none = await rig.call("click", ["x": 10, "y": 10])
        check("nothing can be clicked there then", none.isError && none.text.contains("You aren't in a window of Notes right now") && rig.app.log.isEmpty, otherwise: none.text)
        rig.moves.note(click: true, forward: true)
        rig.comesForward(BackgroundRig.pages)
        let free = await rig.call("wait", ["seconds": 0.2])
        check("when they have left the app, Claude hears which window it could go to", free.text.contains("call use_app with window: “Ideas”."), otherwise: free.text)

        // They come to the window Claude works in.
        let list = await rig.enterTyping(in: "text field “Title”")
        rig.app.forget()
        theyAre(in: "Shopping")
        rig.app.focus(rig.node("Note"))
        rig.moves.note(key: true)
        for (tool, arguments) in [("click", ["control": .int(list.number("text field “Title”"))]), ("click", ["control": .int(list.number("row “Ideas”"))]), ("type_text", ["text": "Milk"]),
                                  ("press_key", ["keys": "cmd+n"]), ("scroll", ["control": .int(list.number("text area “Note”")), "direction": "down"])] as [(String, JSONValue)] {
            let held = await rig.call(tool, arguments)
            check("while the user works in that very window, \(tool) waits", held.text.hasPrefix(BackgroundWording.userIsHere) && held.hasPicture, otherwise: held.text)
        }
        check("nothing was done there", rig.app.log.isEmpty && rig.menus.chosen.isEmpty && rig.posted.isEmpty && rig.app.focused === rig.node("Note") && rig.node("Note").text == "Milk\nEggs", otherwise: "\(rig.app.log)")
        rig.moves.forget()
        rig.moves.note(key: true, ago: ToolRouter.userComesFirstFor + 1)
        let nowhere = await rig.call("type_text", ["text": "Milk"])
        check("their caret is never where Claude types, also once they pause", nowhere.isError && rig.node("Note").text == "Milk\nEggs" && rig.node("Title").text == "List", otherwise: nowhere.text)
        _ = await rig.click(list, "checkbox “Pinned”")
        check("then the rest goes on", rig.node("Pinned").number == 1)
        rig.fresh()
        _ = await rig.call("use_app", ["app": "Notes"])
        theyAre(in: "Shopping")
        let came = await rig.call("wait", ["seconds": 0.2]), again = await rig.call("wait", ["seconds": 0.2])
        check("Claude is told once that they are there", came.text.contains(BackgroundWording.userCame) && !again.text.contains(BackgroundWording.userCame), otherwise: came.text)

        // They are in another app, but were in another window of this one before.
        _ = await rig.enter()
        rig.use("Ideas")
        let key = await rig.call("press_key", ["keys": "backspace"])
        check("a key goes to Claude's window, once that is the one in use in the app", rig.app.log == ["made Shopping the window in use"] && rig.sentKeys() == "+51 -51" && rig.leftUserAlone, otherwise: "\(key.text) \(rig.app.log)")
        _ = await rig.call("press_key", ["keys": "cmd+plus"])
        _ = await rig.call("use_app")
        check("and theirs is again once Claude has left", await waitUntil(1) { rig.inUse == "Ideas" })
        _ = await rig.enter()
        rig.use("Ideas")
        let menu = await rig.call("choose_menu", ["path": ["File", "Close"]])
        check("so does what is chosen from the menus", rig.menus.chosen == ["Close"] && rig.inUse == "Shopping", otherwise: menu.text)
        rig.router.endTurn()
        check("also after the request", await waitUntil(1) { rig.inUse == "Ideas" })
        _ = await rig.enter()
        rig.use("Ideas")
        rig.app.change { $0.children[0].refuses = [.isMain] }
        for (tool, arguments) in [("press_key", ["keys": "backspace"]), ("press_key", ["keys": "cmd+w"]), ("choose_menu", ["path": ["File", "Close"]])] as [(String, JSONValue)] {
            let refused = await rig.call(tool, arguments)
            check("an app that keeps the other one in use gets no \(tool)", refused.isError && refused.text.contains("“Ideas”, another window of Notes, which is the one in use there"), otherwise: refused.text)
        }
        check("and nothing at all", rig.posted.isEmpty && rig.menus.chosen.isEmpty)

        // The browser is where they are.
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        rig.interfaces[BackgroundRig.browser.processID] = PracticeInterface([BackgroundRig.window("My Form", []), BackgroundRig.window("Other", [])])
        _ = await rig.call("use_app", ["app": "Notes"])
        rig.front = BackgroundRig.browser
        let page = await rig.call("open_url", ["url": "example.com"])
        check("a page isn't opened over what the user has in their browser", page.isError && page.text == BackgroundWording.browserIsUsers("Big Browser") && rig.pagesOpened.isEmpty, otherwise: page.text)
        rig.front = BackgroundRig.pages
        check("it is once they are somewhere else", await rig.call("open_url", ["url": "example.com"]).text.hasPrefix("Opened example.com.") && rig.pagesOpened.count == 1)
    }

    // MARK: From one request to the next

    func testNextRequest(_ rig: BackgroundRig) async {
        let list = await rig.enterTyping(in: "text area “Note”")
        _ = await rig.call("type_text", ["text": "\nBread"])
        rig.goesOn()
        rig.menus.forget()
        rig.app.forget()
        for (tool, arguments) in [("type_text", ["text": "\nEggs"]), ("press_key", ["keys": "backspace", "repeat": 3]), ("choose_menu", ["path": ["File", "Close"]]), ("click", ["control": .int(list.number("button “New Note”"))]),
                                  ("do_actions", ["actions": [["action": "type_text", "text": "Eggs"]]])] as [(String, JSONValue)] {
            let refused = await rig.call(tool, arguments)
            check("in the next request, \(tool) doesn't go to the user's app", refused.isError && refused.text == BackgroundWording.windowWasLeft, otherwise: refused.text)
        }
        check("nothing went anywhere", rig.events == 0 && rig.leftUserAlone && rig.menus.chosen.isEmpty && rig.app.log.isEmpty && rig.tookScreen == 0)
        rig.answer = { _ in .denied }
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "x"])
        check("nor does an app come forward without a question", rig.questions.count == 1 && rig.front == BackgroundRig.pages)
        rig.answer = { _ in .allowed }
        rig.goesOn()
        _ = await rig.call("use_app", ["app": "Notes"])
        let again = await rig.call("type_text", ["text": "\nEggs"])
        check("with use_app, Claude goes on where it was", rig.node("Note").text == "Milk\nEggs\nBread\nEggs", otherwise: again.text)
        rig.goesOn()
        rig.goesOn()    // “thanks”, and nothing done
        check("also after a request that needed nothing", await rig.call("press_key", ["keys": "a"]).text == BackgroundWording.windowWasLeft)
        for (tool, arguments) in [("screenshot", [:]), ("wait", ["seconds": 0.2]), ("open_app", ["name": "Pages"]), ("open_url", ["url": "example.com"])] as [(String, JSONValue)] {
            _ = await rig.enter()
            rig.goesOn()
            let first = await rig.call(tool, arguments), then = await rig.call("press_key", ["keys": "a"])
            check("once \(tool) has shown Claude the whole screen, it knows where it is", !first.isError && !then.isError && rig.events > 0, otherwise: "\(first.text) \(then.text)")
        }
        // Rewrite: what goes over a selection is typed in front, in the app it is in.
        _ = await rig.enter()
        rig.goesOn()
        rig.router.sendKeysOnly(to: SelectionSource(appName: "Pages", processID: BackgroundRig.pages.processID, bundleID: nil))
        rig.router.frontAppProcessID = { BackgroundRig.pages.processID }
        rig.router.keyboardFocus = { KeyboardFocus(app: 990_002, clicks: 1) }
        let rewrite = await rig.call("type_text", ["text": "Better"])
        check("a Rewrite right after that still goes over the selection", !rewrite.isError && rig.events > 0, otherwise: rewrite.text)
        rig.router.keyboardFocus = { KeyboardFocus.current(clicks: 0) }
        rig.router.frontAppProcessID = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        _ = await rig.enter()
        rig.router.endTurn()
        rig.router.resetImageCount()
        rig.goesOn()
        check("a new conversation begins with the whole screen", !(await rig.call("press_key", ["keys": "a"])).isError)

        // The user has asked for the background, and Claude begins some other way.
        for (tool, arguments) in [("open_app", ["name": "Notes"]), ("click", ["x": 10, "y": 10]), ("type_text", ["text": "x"]), ("open_url", ["url": "example.com"])] as [(String, JSONValue)] {
            rig.fresh()
            rig.router.background.wish = .asked
            let refused = await rig.call(tool, arguments)
            check("asked for the background, \(tool) doesn't begin on the user's screen", refused.isError && refused.text == BackgroundWording.wantsBackground && rig.leftUserAlone && rig.tookScreen == 0, otherwise: refused.text)
        }
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "x", "user_agreed": true])
        check("an earlier yes doesn't count against that", rig.questions.count == 1)
        check("with that, the screen is Claude's", !(await rig.call("press_key", ["keys": "a"])).isError)
        // With the switch alone, “open Safari” still opens it.
        rig.fresh()
        rig.router.background.wish = .always
        var openings: [ToolRouter.Opening] = []
        rig.router.openingRecorder = { openings.append($0); rig.comesForward(BackgroundRig.notes) }
        let opened = await rig.call("open_app", ["name": "Notes"])
        let then = await rig.call("press_key", ["keys": "a"])
        check("with the switch in Settings alone, an app the user wants to see opens, and nothing more", !opened.isError && openings == [.app("Notes")] && then.text == BackgroundWording.prefersBackground && rig.events == 0, otherwise: "\(opened.text) \(then.text)")
        rig.router.openingRecorder = nil
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "x", "user_agreed": true])
        let agreed = await rig.call("press_key", ["keys": "a"])
        check("which says how to do what they mean in front of them, and that works without a question", rig.questions.isEmpty && !agreed.isError && rig.events > 0, otherwise: agreed.text)
        _ = await rig.call("use_app", ["app": "Notes"])
        check("on into the background, the user's app comes back in front", rig.front == BackgroundRig.pages && rig.keeper.usersApp == BackgroundRig.pages, otherwise: rig.front.name)
    }

    // MARK: Text

    func testWhereTextGoes(_ rig: BackgroundRig) async {
        // A button makes a field, and puts the keyboard there.
        var list = await rig.enter()
        rig.app.change { app in
            let window = app.children[0]
            window.add([BackgroundRig.button("Add Item", 420, 560) { [unowned rig] _ in
                let fresh = Node("AXTextField", "", "New item", CGRect(x: 520, y: 560, width: 200, height: 24)).set { $0.text = ""; $0.actions = [.confirm] }
                window.add([fresh])
                rig.app.focus(fresh)
            }])
        }
        list = await rig.call("screenshot")
        _ = await rig.click(list, "text field “Title”")
        _ = await rig.call("type_text", ["text": "!"])
        let added = await rig.click(list, "button “Add Item”")
        check("when the keyboard goes on to another field, the list says so", added.text.contains("text field “New item”: empty (text goes here)") && !added.text.contains("“List!” (text goes here)"), otherwise: added.text)
        let typed = await rig.call("type_text", ["text": "Buy milk", "press_enter": true])
        check("and text goes there, by name, not where it went before", typed.text.hasPrefix("Typed the text into the text field “New item” and pressed Return.") && rig.node("New item").text == "Buy milk" && rig.node("Title").text == "List!", otherwise: typed.text)

        // ⌘F puts it into a search field, with a text selected before.
        list = await rig.enter()
        let menus = RigMenus([.init("Apple", [.init("Sleep")]), .init("Notes", [.init("Quit Notes", "Q")]), .init("Edit", [.init("Find…", "F")])])
        menus.onChoose = { [unowned rig] _ in rig.app.focus(rig.app.find("Search")!) }
        rig.menus = menus
        _ = await rig.click(list, "text area “Note”")
        _ = await rig.call("press_key", ["keys": "cmd+a"])
        _ = await rig.call("press_key", ["keys": "cmd+f"])
        let search = await rig.call("type_text", ["text": "budget"])
        check("after ⌘F, the words go into the search field, and the text stays", rig.node("Search").text == "budget" && rig.node("Note").text == "Milk\nEggs" && search.text.contains("into the search field “Search”"), otherwise: search.text)

        // A list where Return makes the next line.
        rig.fresh()
        let reminders = MenuApp(processID: 990_040, name: "Reminders", bundleID: "test.reminders")
        rig.running.append(reminders)
        let window = BackgroundRig.window("Groceries", [BackgroundRig.button("New Reminder", 700, 90)])
        let made = PracticeInterface([window])
        func addLine(_ number: Int) {
            let field = Node("AXTextField", "", "Reminder \(number)", CGRect(x: 120, y: 120 + CGFloat(number) * 30, width: 300, height: 24)).set { $0.text = "" }
            window.add([field])
            made.focus(field)
        }
        window.children[0].onPress = { _ in addLine(1) }
        rig.interfaces[reminders.processID] = made
        rig.onPosted = { event in
            guard event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 36 else { return }
            made.change { _ in addLine(window.children.count) }
        }
        list = await rig.call("use_app", ["app": "Reminders"])
        _ = await rig.click(list, "button “New Reminder”")
        for item in ["Milk", "Eggs", "Bread"] { _ = await rig.call("type_text", ["text": .string(item), "press_enter": true]) }
        let lines = window.children.dropFirst().map { $0.text ?? "-" }
        check("three reminders one after another are three", lines == ["Milk", "Eggs", "Bread", ""], otherwise: "\(lines)")

        // The caret was there already, with something of the user's selected.
        rig.fresh()
        rig.app.focus(rig.node("Note"))
        rig.node("Note").selection = NSRange(location: 0, length: 9)
        let first = await rig.call("use_app", ["app": "Notes"])
        check("from the first list on, it says where text goes, and over what", first.text.contains("text area “Note”: “Milk Eggs” (text goes here, in place of the 9 characters that are selected)"), otherwise: first.text)

        // It has gone on to something that takes no text.
        list = await rig.enterTyping(in: "text field “Title”")
        let table = rig.app.row("Trip")!.parent!
        rig.app.focus(table)
        let nowhere = await rig.call("type_text", ["text": "x"])
        check("with the keyboard on something else, nothing is typed, and where it is is said", nowhere.isError && nowhere.text.contains("no longer in the text field “Title”") && rig.node("Title").text == "List" && rig.posted.isEmpty, otherwise: nowhere.text)

        // Tab, in an app that ignores keys while it isn't in front.
        list = await rig.enter()
        let form = await rig.call("do_actions", ["actions": [["action": "click", "control": .int(list.number("text field “Title”")), "clicks": 3], ["action": "type_text", "text": "Bob"],
                                                             ["action": "press_key", "keys": "tab"], ["action": "type_text", "text": "Miller"]]], useID: "form")
        check("when an app ignores Tab, the next name doesn't go into the same field", rig.node("Title").text == "Bob" && form.text.contains("Did 2 of 4") && form.text.contains("the keyboard is still in the text field “Title”")
                && rig.router.didEndEarly("form"), otherwise: form.text)
        rig.onPosted = { event in
            if event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 48 { rig.app.focus(rig.node("Search")) }
        }
        list = await rig.enter()
        rig.onPosted = { event in
            if event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 48 { rig.app.focus(rig.node("Search")) }
        }
        let tabbed = await rig.call("do_actions", ["actions": [["action": "click", "control": .int(list.number("text field “Title”")), "clicks": 3], ["action": "type_text", "text": "Bob"],
                                                               ["action": "press_key", "keys": "tab"], ["action": "type_text", "text": "Miller"]]])
        check("when it takes it, the text goes where Tab went, which is said", rig.node("Title").text == "Bob" && rig.node("Search").text == "Miller" && tabbed.text.contains("the keyboard is in the search field “Search” now"), otherwise: tabbed.text)
        rig.onPosted = { _ in }
        // Any other key that nothing shows of, with more to follow.
        list = await rig.enter()
        let keys = await rig.call("do_actions", ["actions": [["action": "press_key", "keys": "down"], ["action": "click", "control": .int(list.number("checkbox “Pinned”"))]]])
        check("a list ends at a key that nothing shows of", keys.text.contains(BackgroundWording.mayBeIgnored) && rig.node("Pinned").number == 0, otherwise: keys.text)
        rig.onPosted = { event in if event.type == .keyDown { rig.node("Title").selection = NSRange(location: 0, length: 0) } }
        _ = await rig.click(list, "text field “Title”")
        let goes = await rig.call("do_actions", ["actions": [["action": "press_key", "keys": "home"], ["action": "click", "control": .int(list.number("checkbox “Pinned”"))]]])
        check("and goes on after one that shows", goes.text.hasPrefix("Did all 2 actions") && rig.node("Pinned").number == 1, otherwise: goes.text)
        rig.onPosted = { _ in }

        // A tab in a longer text goes on to the next field in some apps: the rest isn't typed there.
        list = await rig.enter()
        rig.node("Note").refuses = [.selectedText]
        _ = await rig.click(list, "text area “Note”")
        rig.onPosted = { event in
            if event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 48 { rig.app.focus(rig.node("Search")) }
        }
        let tab = await rig.call("type_text", ["text": "one\ttwo"])
        check("a text ends where the keyboard goes somewhere else in the middle of it", rig.sentText().hasPrefix("one") && !rig.sentText().contains("two") && tab.text.contains("Typing ended after 4 of 7 characters"), otherwise: "\(rig.sentText()) \(tab.text)")
        rig.onPosted = { _ in }
        // The wheel turns for whichever of the app's windows is uppermost there.
        list = await rig.enter()
        rig.use("Ideas")
        rig.app.change { app in
            let ideas = app.children[1]
            app.putAway(ideas)
            let all = app.children
            all.forEach(app.putAway)
            app.add([ideas] + all)
        }
        rig.app.change { $0.children[1].refuses = [.isMain] }
        let wheel = await rig.call("scroll", ["control": .int(list.number("row “Ideas”")), "direction": "down"])
        check("the wheel isn't turned over another window of the app", wheel.isError && wheel.text.contains("“Ideas”, another window of Notes") && rig.posted.isEmpty, otherwise: wheel.text)

        // A double-click on a line without a word.
        list = await rig.enter()
        let blank = await rig.call("do_actions", ["actions": [["action": "click", "control": .int(list.number("text area “Note”")), "clicks": 2], ["action": "type_text", "text": "X"]]])
        check("a double-click that finds no word never leads to a whole text being replaced", rig.node("Note").text == "Milk\nEggs" && blank.text.contains("nothing is selected: press cmd+a"), otherwise: blank.text)
    }

    func testTextIsPutInOnce(_ rig: BackgroundRig) async {
        // An editor that takes its keys through a hidden text, which is empty again at once.
        var list = await rig.enter()
        var document = ""
        rig.app.change { app in
            app.children[0].add([Node("AXTextArea", "", "Document content", CGRect(x: 420, y: 560, width: 200, height: 24)).set { $0.text = ""; $0.refuses = [.selectedText] }])
        }
        list = await rig.call("screenshot")
        _ = await rig.click(list, "text area “Document content”")
        rig.app.forget()
        rig.onPosted = { event in
            guard event.type == .keyDown else { return }
            document = rig.sentText()
            rig.node("Pinned").number = 1    // the picture changes, as the words show somewhere
        }
        let hidden = await rig.call("type_text", ["text": "Hello"], useID: "hidden")
        check("a text that went out as keys is never put in once more by itself", document == "Hello" && rig.app.log.isEmpty && !hidden.text.contains("Nothing was typed") && hidden.text.contains("it may be there or not") && rig.router.didEndEarly("hidden"),
              otherwise: "\(document) \(rig.app.log) \(hidden.text)")
        rig.posted = []
        _ = await rig.call("type_text", ["text": " you"])
        check("and goes the same way the next time", rig.sentText() == " you" && rig.app.log.isEmpty, otherwise: "\(rig.sentText()) \(rig.app.log)")
        rig.onPosted = { _ in }

        // A field that shows only after a while what it holds, as in a browser that is covered.
        list = await rig.enter()
        let title = rig.node("Title"), real = rig.app.interface, staleUntil = Locked(0.0)
        title.refuses = [.selectedText]
        var delay = 0.95
        rig.router.backgroundHooks.interface = { app in
            guard app == BackgroundRig.notes else { return (rig.interfaces[app.processID] ?? PracticeInterface()).interface }
            var slow = real
            let delay = delay
            slow.set = { element, attribute, value in
                if attribute == .value { staleUntil.withValue { $0 = ProcessInfo.processInfo.systemUptime + delay } }
                return real.set(element, attribute, value)
            }
            slow.values = { element, attributes in
                let answer = real.values(element, attributes)
                guard element == AppElement(title), ProcessInfo.processInfo.systemUptime < staleUntil.withValue({ $0 }), case .success(var values) = answer else { return answer }
                if values[.value] != nil { values[.value] = .text("List") }
                if values[.characterCount] != nil { values[.characterCount] = .number(4) }
                if values[.selectedRange] != nil { values[.selectedRange] = .range(NSRange(location: 4, length: 0)) }
                return .success(values)
            }
            return slow
        }
        defer { rig.router.backgroundHooks.interface = { app in (rig.interfaces[app.processID] ?? PracticeInterface()).interface } }
        rig.onPosted = { event in if event.type == .keyDown { rig.app.change { _ in title.text = (title.text ?? "") + "?" } } }
        list = await rig.call("use_app", ["app": "Notes"])
        _ = await rig.click(list, "text field “Title”")
        let waited = await rig.call("type_text", ["text": " of 5"])
        check("a field that is slow to show it is waited for", title.text == "List of 5" && waited.text.hasPrefix("Typed the text into the text field “Title”."), otherwise: "\(title.text ?? "-") \(waited.text)")
        title.text = "List"
        delay = 3
        list = await rig.call("use_app", ["app": "Notes"])
        _ = await rig.click(list, "text field “Title”")
        let unclear = await rig.call("type_text", ["text": " of 5"])
        check("and one that doesn't show it in time doesn't get it twice", title.text == "List of 5" && rig.posted.isEmpty && unclear.text.contains("it may be there or not"), otherwise: "\(title.text ?? "-") \(unclear.text)")
        await snooze(2)
        title.selection = NSRange(location: 9, length: 0)
        delay = 0
        _ = await rig.call("type_text", ["text": "!"])
        check("a way that was only slow is used again", rig.posted.isEmpty && rig.app.log.last == "filled Title with “List of 5!”", otherwise: "\(rig.app.log) \(rig.sentKeys())")
        rig.onPosted = { _ in }
    }

    // MARK: What lies over the window

    func testDialogsAndSmallWindows(_ rig: BackgroundRig) async {
        var list = await rig.enter()
        rig.app.forget()
        let share = JSONValue.int(list.number("button “Share”")), pinned = JSONValue.int(list.number("checkbox “Pinned”"))
        let behind = await rig.call("do_actions", ["actions": [["action": "click", "control": share], ["action": "click", "control": pinned], ["action": "press_key", "keys": "return"]]], useID: "sheet")
        check("a dialog that comes up ends a list, before anything in it is pressed", behind.text.contains("Did 1 of 3") && behind.text.contains(BackgroundWording.newDialog) && rig.app.log == ["AXPress Share"] && behind.text.contains("button “Send Now”")
                && rig.router.didEndEarly("sheet"), otherwise: "\(behind.text) \(rig.app.log)")
        let through = await rig.call("click", .object(rig.spot(245, 110)))
        check("nothing behind it can be clicked, not by its place either", through.isError && through.text.contains(ControlHand.behindDialog) && rig.app.log == ["AXPress Share"], otherwise: through.text)
        list = await rig.enter()
        let opened = await rig.click(list, "button “Share”")
        check("Claude is told that it came up, with all that is in it", opened.text.contains(BackgroundWording.newDialog) && opened.text.contains("Its controls, by number:") && !opened.text.contains("Gone"), otherwise: opened.text)
        let done = await rig.call("do_actions", ["actions": [["action": "click", "control": .int(opened.number("button “Cancel”"))], ["action": "wait", "seconds": 0.2]]])
        check("one that closes is no such thing", done.text.hasPrefix("Did all 2 actions"), otherwise: done.text)

        // A palette over the window: the picture shows it.
        _ = await rig.enter()
        rig.app.change { app in
            let palette = Node("AXWindow", "AXFloatingWindow", "Colors", CGRect(x: 180, y: 90, width: 200, height: 100), [BackgroundRig.button("Blue", 200, 100)])
            let all = app.children
            all.forEach(app.putAway)
            app.add([palette] + all)
        }
        list = await rig.call("use_app", ["app": "Notes", "window": "Shopping"])
        rig.app.forget()
        check("what is in a palette over the window is listed", list.text.contains("button “Blue” in the small window “Colors”"), otherwise: list.text)
        let blue = await rig.call("click", .object(rig.spot(240, 112)))
        check("a click on it works it, and nothing under it", rig.app.log == ["AXPress Blue"] && blue.text.hasPrefix("Pressed the button “Blue”."), otherwise: "\(blue.text) \(rig.app.log)")
        _ = await rig.click(list, "button “Blue”")
        check("by its number as well", rig.app.log == ["AXPress Blue", "AXPress Blue"], otherwise: "\(rig.app.log)")
        // Another window for work isn't in the picture, whatever the app says is on top there.
        _ = await rig.enter()
        rig.app.change { app in
            let other = app.children[1]
            app.putAway(other)
            let all = app.children
            all.forEach(app.putAway)
            other.add([BackgroundRig.button("Wrong", 200, 100)])
            app.add([other] + all)
        }
        _ = await rig.call("use_app", ["app": "Notes", "window": "Shopping"])
        _ = await rig.call("click", .object(rig.spot(240, 112)))
        check("the app's other windows are looked through", rig.app.log.last == "AXPress New Note", otherwise: "\(rig.app.log)")
    }

    func testMenusAreClosed(_ rig: BackgroundRig) async {
        /// Has the button “New Note” open a menu, after a while.
        func opensMenu(after delay: Double, _ button: Node) {
            let app = rig.app
            button.onPress = { button in
                let menu = Node("AXMenu", "", "Menu", CGRect(x: 520, y: 300, width: 160, height: 60), [Node("AXMenuItem", "", "Shared Note", CGRect(x: 520, y: 300, width: 160, height: 20)).set { item in
                    item.actions = [.press]
                    item.onPress = { item in item.parent.map { $0.parent?.remove($0) } }
                }]).set { $0.actions = [.cancel] }
                if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay) { app.change { _ in button.add([menu]) } } } else { button.add([menu]) }
            }
        }
        func isOpen() -> Bool { !rig.openMenus.places(BackgroundRig.notes.processID).isEmpty }
        var list = await rig.enter()
        opensMenu(after: 0, rig.node("New Note"))
        let button = await rig.click(list, "button “New Note”")
        let number = list.number("button “New Note”")
        check("a menu that a button turns out to open is closed at once, and Claude hears how to choose from it", !isOpen() && button.text.contains("which opened a menu") && button.text.contains("control \(number) and path") && button.hasPicture, otherwise: button.text)
        let chosen = await rig.call("choose_menu", ["control": .int(number), "path": ["Shared Note"]])
        check("which then works", chosen.text.contains("Chose “Shared Note” in the button “New Note”.") && !isOpen(), otherwise: chosen.text)
        list = await rig.enter()
        opensMenu(after: 0.15, rig.node("New Note"))
        _ = await rig.click(list, "button “New Note”")
        check("also one that comes a moment later", await waitUntil(1) { !isOpen() } && rig.app.log.last == "AXCancel Menu", otherwise: "\(rig.app.log)")
        // One that doesn't take that: Esc closes it.
        list = await rig.enter()
        opensMenu(after: 0, rig.node("New Note"))
        rig.router.backgroundHooks.interface = { app in
            var stubborn = (rig.interfaces[app.processID] ?? PracticeInterface()).interface
            let perform = stubborn.perform
            stubborn.perform = { element, action in action == .cancel ? .notPossible : perform(element, action) }
            return stubborn
        }
        rig.onPosted = { event in
            guard event.type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 53 else { return }
            rig.app.change { _ in rig.node("New Note").children.filter { $0.role == "AXMenu" }.forEach(rig.node("New Note").remove) }
        }
        list = await rig.call("use_app", ["app": "Notes"])
        _ = await rig.click(list, "button “New Note”")
        check("one that takes nothing else is closed with Esc, sent to that app alone", !isOpen() && rig.posted.allSatisfy { $0.app == BackgroundRig.notes.processID } && rig.events == 0)
        rig.router.backgroundHooks.interface = { app in (rig.interfaces[app.processID] ?? PracticeInterface()).interface }
        rig.onPosted = { _ in }

        // A pop-up menu that takes longer to open than anybody waits.
        for ends in [false, true] {
            list = await rig.enter()
            opensMenu(after: PopUpMenu.patience + 0.5, rig.node("Folder"))
            let late = await rig.call("choose_menu", ["control": .int(list.number("pop-up menu “Folder”")), "path": ["Shared Note"]], useID: "late")
            check("a pop-up menu that doesn't come in time isn't chosen from, with a new look", late.text.contains("no menu of its own came up") && late.hasPicture && rig.router.didEndEarly("late"), otherwise: late.text)
            if ends { rig.router.endTurn() }
            let came = await waitUntil(2) { rig.app.log.contains("AXCancel Menu") }
            check("and is closed when it comes after all\(ends ? ", also once the request is over" : "")", came && !isOpen(), otherwise: "\(rig.app.log)")
        }
        // At the end of a request, nothing is left open.
        func opens() { rig.node("New Note").add([Node("AXMenu", "", "Menu", CGRect(x: 520, y: 300, width: 160, height: 60)).set { $0.actions = [.cancel] }]) }
        _ = await rig.enter()
        _ = await rig.call("press_key", ["keys": "cmd+plus"])
        opens()
        rig.router.endTurn()
        check("no menu stays open after a request", await waitUntil(1) { !isOpen() })
        _ = await rig.enter()
        _ = await rig.call("press_key", ["keys": "cmd+plus"])
        rig.moves.note(click: true, forward: true)
        opens()
        _ = await rig.call("wait", ["seconds": 0.2])
        check("but one the user has opened since does, from its icon in the menu bar, say", isOpen())
        _ = await rig.enter()
        opens()
        _ = await rig.call("press_key", ["keys": "cmd+plus"])
        check("and one that was open before Claude did anything", isOpen())
        list = await rig.enter()
        rig.posted = []
        rig.node("New Note").onPress = { [unowned rig] _ in rig.openMenus.add(CGRect(x: 200, y: 130, width: 200, height: 80)) }
        let suggests = await rig.click(list, "button “New Note”")
        check("a list of suggestions, which lies as high as a menu, is none: no Esc is sent", suggests.text.hasPrefix("Pressed the button “New Note”.") && rig.posted.isEmpty, otherwise: "\(suggests.text) \(rig.sentKeys())")

        // Buttons of a web page that open something on the page itself.
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let page = Node("AXWebArea", "", "Page", CGRect(x: 100, y: 120, width: 800, height: 500), [
            Node("AXPopUpButton", "", "More", CGRect(x: 120, y: 200, width: 60, height: 24)).set { button in
                button.actions = [.press]
                button.onPress = { button in
                    button.parent?.add([Node("AXMenu", "", "", CGRect(x: 120, y: 226, width: 160, height: 60), [Node("AXMenuItem", "", "Archive", CGRect(x: 120, y: 226, width: 160, height: 24)).set { $0.actions = [.press] }])])
                }
            },
        ])
        let web = PracticeInterface([BackgroundRig.window("Inbox", [page])])
        web.change { $0.more = [.enhancedInterface: .flag(true), .manualAccessibility: .flag(true)] }
        rig.interfaces[BackgroundRig.browser.processID] = web
        list = await rig.call("use_app", ["app": "Big Browser"])
        let more = await rig.click(list, "pop-up menu “More”")
        check("a menu that a web page draws itself is opened by a click, and listed", more.text.contains("menu item “Archive”") && !more.isError, otherwise: more.text)
        page.children.filter { $0.role == "AXMenu" }.forEach(page.remove)
        let asked = await rig.call("choose_menu", ["control": .int(list.number("pop-up menu “More”")), "path": ["Archive"]])
        check("choose_menu presses it as well, says that no menu of the Mac's came, and lists what did", asked.text.contains("no menu of its own came up") && asked.text.contains("menu item “Archive”"), otherwise: asked.text)

        // An app with names of its own for what its menu items do.
        _ = await rig.enter()
        rig.menus = RigMenus([.init("Apple", []), .init("Fox", [.init("Hide Fox", "H", action: "menuItemHit:")]), .init("File", [.init("Send", "M", action: "menuItemHit:")]), .init("Edit", [.init("Copy", "C", action: "menuItemHit:"), .init("Paste", "V", action: "menuItemHit:")]),
                              .init("View", []), .init("Tools", []), .init("Window", [.init("Minimize", "M", action: "menuItemHit:")])])
        for path in [["Fox", "Hide Fox"], ["Edit", "Copy"], ["Edit", "Paste"], ["Window", "Minimize"]] {
            let refused = await rig.call("choose_menu", ["path": .array(path.map { .string($0) })])
            check("\(path[1]) is left alone, whatever the app calls it", refused.isError && rig.menus.chosen.isEmpty, otherwise: refused.text)
        }
        _ = await rig.call("choose_menu", ["path": ["File", "Send"]])
        check("another item with ⌘M is not", rig.menus.chosen == ["Send"])
    }

    // MARK: What was allowed, and what is meant

    func testWhatIsAllowedIsDone(_ rig: BackgroundRig) async {
        for isInList in [false, true] {
            _ = await rig.enter(ask: .everyAction)
            rig.app.forget()
            rig.questions = []
            rig.answer = { _ in
                // A new row comes in at the top of the list: the others move down by one.
                rig.app.change { app in for row in app.all where row.role == "AXRow" { row.all.forEach { $0.frame.origin.y += 24 } } }
                return .allowed
            }
            let step = rig.spot(150, 176)
            let allowed = isInList ? await rig.call("do_actions", ["actions": [.object(step.merging(["action": "click"]) { $1 }), ["action": "wait"]]]) : await rig.call("click", .object(step))
            check("allowed for one row, a click isn't made on another\(isInList ? ", in a list either" : "")", rig.questions.first?.contains("Click the row “Ideas”") == true && allowed.text.hasPrefix(BackgroundWording.changedWhileDeciding) && rig.app.log.isEmpty,
                  otherwise: "\(rig.questions) \(allowed.text) \(rig.app.log)")
        }
        // An earlier step of the list moves what the user has allowed a later one for.
        var list = await rig.enter(ask: .everyAction)
        rig.node("New Note").onPress = { _ in for row in rig.app.app.all where row.role == "AXRow" { row.all.forEach { $0.frame.origin.y += 24 } } }
        rig.app.forget()
        let moved = await rig.call("do_actions", ["actions": [["action": "click", "control": .int(list.number("button “New Note”"))], .object(rig.spot(150, 176).merging(["action": "click"]) { $1 })]])
        check("nor when the list itself has moved it", moved.text.contains("Did 1 of 2") && moved.text.contains(BackgroundWording.changedWhileDeciding) && rig.app.log == ["AXPress New Note"], otherwise: "\(moved.text) \(rig.app.log)")
        // What can only fail isn't asked about.
        list = await rig.enter(ask: .everyAction)
        rig.node("Trip").title = "Taxes"
        rig.questions = []
        let stale = await rig.click(list, "row “Trip”")
        check("nothing is asked about that can't be done", rig.questions.isEmpty && stale.text.contains("stands for something else by now") && stale.hasPicture, otherwise: "\(rig.questions) \(stale.text)")
        // Claude's own question comes first, and one is enough.
        _ = await rig.enter(ask: .everyAction)
        rig.questions = []
        _ = await rig.call("request_approval", ["action": "Bring Notes to the front"])
        _ = await rig.call("bring_to_front", ["why": "a photo has to be dragged"])
        check("the user isn't asked twice for the screen", rig.questions == ["Bring Notes to the front"] && rig.front == BackgroundRig.notes, otherwise: rig.questions.joined(separator: " | "))
        _ = await rig.enter(ask: .changes)
        _ = await rig.call("request_approval", ["action": "Send the message to Sam"])
        _ = await rig.call("bring_to_front", ["why": "it has to be dragged"])
        check("a yes to something else is none for that", rig.questions.count == 2, otherwise: rig.questions.joined(separator: " | "))
        // A button without a name.
        rig.fresh(ask: .everyAction)
        rig.app.row("Trip")?.add([Node("AXButton", "", "", CGRect(x: 260, y: 190, width: 20, height: 18)).set { $0.actions = [.press] }])
        list = await rig.call("use_app", ["app": "Notes"])
        check("a button without a name isn't called what is beside it, and where it is is said", list.text.contains("button without a name, beside “Trip” (at "), otherwise: list.text)
        rig.questions = []
        _ = await rig.click(list, "button without a name")
        check("the user is asked about it that way, too", rig.questions == ["Click the button beside “Trip” in Notes"], otherwise: rig.questions.joined(separator: " | "))
    }

    func testNumbersStay(_ rig: BackgroundRig) async {
        let list = await rig.enter()
        rig.comesForward(BackgroundRig.mail)    // where the user is, Claude isn't
        rig.keeper.stop()
        let pages = await rig.call("use_app", ["app": "Pages"])
        let print = pages.number("button “Print”"), new = list.number("button “New Note”")
        check("a number is never given twice, in whatever app", print > list.number("button “Share”"), otherwise: "\(print)")
        let wrong = await rig.call("click", ["control": .int(new)])
        check("one from another app's list isn't used", wrong.isError && wrong.text == BackgroundWording.unknownControl(new), otherwise: wrong.text)
        let back = await rig.call("use_app", ["app": "Notes"])
        check("back in the first, everything has the number it had", back.number("button “New Note”") == new && back.number("row “Ideas”") == list.number("row “Ideas”"), otherwise: back.text)
        rig.goesOn()
        let next = await rig.call("use_app", ["app": "Notes"])
        check("also in the next request", next.number("button “New Note”") == new)

        // A row that goes on out of sight, and one whose words change.
        rig.fresh()
        for name in ["Shopping", "Ideas", "Trip"] {
            guard let row = rig.app.row(name) else { continue }
            row.add([Node("AXCell", "", "", CGRect(x: 1200, y: row.frame.minY, width: 100, height: 24), [Node("AXStaticText", "", "Yesterday", CGRect(x: 1204, y: row.frame.minY + 4, width: 80, height: 16))])])
        }
        let clipped = await rig.call("use_app", ["app": "Notes"])
        let picked = await rig.click(clipped, "row “Ideas”")
        check("a row that goes on out of sight can be clicked by its number", picked.text.hasPrefix("Selected the row “Ideas") && rig.app.row("Ideas")?.isSelected == true, otherwise: picked.text)
        rig.app.change { app in app.children[0].all.forEach { $0.frame.origin.x += 40 } }
        check("also once the user has moved the window", await rig.click(clipped, "row “Trip”").text.hasPrefix("Selected the row “Trip"))
        rig.fresh()
        rig.node("Trip").title = "Letter.pdf, 45 %"
        let loading = await rig.call("use_app", ["app": "Notes"])
        rig.node("Letter.pdf, 45 %").title = "Letter.pdf, 62 %"
        check("so can one whose words have gone on", await rig.click(loading, "row “Letter.pdf, 45 %”").text.hasPrefix("Selected the row “Letter.pdf, 62 %”"))

        // An app that has part of the name of the one that is meant.
        rig.fresh()
        let proton = MenuApp(processID: 990_030, name: "Proton Mail", bundleID: "test.proton")
        rig.running.append(proton)
        rig.interfaces[990_030] = PracticeInterface([BackgroundRig.window("Inbox", [BackgroundRig.button("Compose", 200, 200)])])
        rig.installed = [("Mail", MenuApp(processID: 990_031, name: "Mail", bundleID: "com.apple.mail"), 0.1)]
        rig.interfaces[990_031] = PracticeInterface([BackgroundRig.window("Apple Mail", [BackgroundRig.button("New Message", 200, 200)])])
        var openings: [ToolRouter.Opening] = []
        rig.router.openingRecorder = { openings.append($0) }
        let front = await rig.call("bring_to_front", ["app": "Mail", "why": "x"])
        rig.router.openingRecorder = nil
        check("“Mail” isn't Proton Mail when there is a Mail, open or not", openings == [.app("Mail")] && rig.front == BackgroundRig.pages, otherwise: "\(openings) \(front.text)")
        let mail = await rig.call("use_app", ["app": "Mail"])
        check("in the background neither", mail.text.contains("a window of Mail,") && rig.opened == ["Mail"], otherwise: mail.text)
        check("“Proton” is", await rig.call("use_app", ["app": "proton"]).text.contains("a window of Proton Mail"))

        // An app without a window.
        rig.fresh()
        rig.app.change { $0.children.forEach($0.remove) }
        let open = rig.router.backgroundHooks.open
        rig.router.backgroundHooks.open = { _ in true }
        _ = await rig.call("use_app", ["app": "Notes"])
        let nothing = await rig.call("screenshot")
        rig.router.backgroundHooks.open = open
        check("without a window, a screenshot says so", nothing.text.contains("has no window") && !nothing.isError, otherwise: nothing.text)

        // The user is in full screen, and an app opens on the desktop they came from.
        rig.fresh()
        rig.installed = [("Sketchpad", MenuApp(processID: 990_010, name: "Sketchpad", bundleID: "test.sketch"), 0.1)]
        rig.interfaces[990_010] = PracticeInterface([])
        rig.router.spaces.isOnlyElsewhere = { $0 == 990_010 }
        let away = await rig.call("use_app", ["app": "Sketchpad"])
        check("an app that opens in another Space is said to be there, not to have no window", away.isError && away.text == BackgroundWording.onlyElsewhere("Sketchpad"), otherwise: away.text)

        // An app whose picture can be an old one.
        rig.fresh()
        rig.running.append(BackgroundRig.browser)
        let chat = PracticeInterface([BackgroundRig.window("Chat", [Node("AXWebArea", "", "Page", CGRect(x: 100, y: 120, width: 800, height: 500), [BackgroundRig.button("Settings", 120, 500)])])])
        chat.change { $0.more = [.enhancedInterface: .flag(true), .manualAccessibility: .flag(true)] }
        rig.interfaces[BackgroundRig.browser.processID] = chat
        _ = await rig.call("use_app", ["app": "Big Browser"])
        let sent = await rig.call("press_key", ["keys": "down"])
        check("where the picture can be an old one, it isn't taken to show that a key did nothing", sent.text.contains(BackgroundWording.unchangedOrOld) && !sent.text.contains(BackgroundWording.unchanged), otherwise: sent.text)
    }
}
