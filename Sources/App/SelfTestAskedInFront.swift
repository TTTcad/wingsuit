import AppKit

// “Work in the background when possible”, and the user is in the very app that is meant. With an app that is made up: nothing is clicked or typed for real.

private extension BackgroundRig {
    /// Which of the windows of Notes is in use there.
    func use(_ title: String) {
        app.change { app in app.more[.mainWindow] = app.children.first { $0.title == title }.map { .element(AppElement($0)) } }
    }
}

extension SelfTest {
    func testAskedInFront(_ rig: BackgroundRig) async {
        await testUseAppWhereTheyAsked(rig)
        await testWhatTheRequestIsAbout(rig)
        await testDoneInFrontAtOnce(rig)
        await testGoneFromWhatTheyPointedAt(rig)
        await testAppThatOnlyComesUpNow(rig)
        await testBringingWhatIsInFront(rig)
        await testGoneBeforeItIsBrought(rig)
    }

    /// The user is in Notes, in its only window, and asks for something from there. `told`: it is about that app, and Claude has been told so.
    private func ask(_ rig: BackgroundRig, _ wish: BackgroundWish = .always, ask: AskLevel = .standard, told: Bool = true, hasOtherWindow: Bool = false) {
        rig.fresh(ask: ask)
        rig.front = BackgroundRig.notes
        rig.use("Shopping")
        if !hasOtherWindow { rig.app.change { $0.remove($0.children[1]) } }
        rig.router.beginTurn(mode: .act, ask: ask)
        rig.router.background.wish = wish
        rig.router.background.saysWhatIsInFront = told
        rig.moves.forget()
        (rig.questions, rig.notices, rig.tookScreen, rig.events) = ([], [], 0, 0)
    }

    /// Something the user does while Claude waits for a pause in their typing.
    private func meanwhile(_ rig: BackgroundRig, _ what: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            await snooze(0.2)
            what()
        }
    }

    private func testUseAppWhereTheyAsked(_ rig: BackgroundRig) async {
        let notes = BackgroundRig.notes, use: JSONValue = ["app": "Notes"], key: JSONValue = ["keys": "a"]
        ask(rig)
        let here = await rig.call("use_app", use, useID: "here"), then = await rig.call("press_key", key)
        check("in the app the user has asked from, use_app hands Claude the screen at once, with a picture and without a question",
              !here.isError && here.hasPicture && here.text.hasPrefix(BackgroundWording.isHereWithThem("Notes")) && !then.isError && rig.events > 0 && rig.questions.isEmpty && rig.notices.isEmpty && rig.tookScreen > 0
                  && !rig.router.background.isOn, otherwise: "\(here.text) \(then.text) \(rig.questions)")
        check("which the history is not to call the background", rig.router.wentOnInFront == ["here": "Notes"])
        rig.router.endTurn()
        await snooze(0.3)
        check("and they are where they were afterwards", rig.front == notes && rig.givenFront.isEmpty)

        ask(rig, hasOtherWindow: true)
        let beside = await rig.call("use_app", use)
        check("with another window there, Claude works in that one, beside them", beside.text.contains("You now work in “Ideas”") && rig.router.wentOnInFront.isEmpty && rig.router.background.isOn && rig.tookScreen == 0, otherwise: beside.text)

        for wish in [BackgroundWish.asked, .none] {
            ask(rig, wish)
            let refused = await rig.call("use_app", use), after = await rig.call("press_key", key)
            check("\(wish == .asked ? "asked for the background in words" : "with the switch off"), their window stays theirs", refused.text == BackgroundWording.userIsInOnly("Notes") && after.text == BackgroundWording.takesScreen && rig.events == 0, otherwise: "\(refused.text) \(after.text)")
            _ = await rig.call("bring_to_front", ["why": "x", "app": "Notes"])
            check("and they are asked for it", rig.questions.count == 1)
        }
        ask(rig, ask: .everyAction)
        let every = await rig.call("use_app", use)
        check("before every action, a yes to the background is none to the screen", every.text == BackgroundWording.userIsInOnly("Notes") && rig.tookScreen == 0, otherwise: every.text)

        // They come to the app only after they have asked: they are at work there.
        rig.fresh()
        rig.router.background.wish = .always
        rig.router.background.saysWhatIsInFront = true
        rig.front = notes
        rig.use("Shopping")
        rig.app.change { $0.remove($0.children[1]) }
        check("in an app they have come to since, their window is theirs", (await rig.call("use_app", use)).text == BackgroundWording.userIsInOnly("Notes") && rig.tookScreen == 0)
        // Claude has begun somewhere else.
        ask(rig)
        _ = await rig.call("use_app", ["app": "Pages"])
        check("as it is once Claude has begun in the background", (await rig.call("use_app", use)).text == BackgroundWording.userIsInOnly("Notes") && rig.tookScreen == 0)

        ask(rig)
        rig.router.background.longestWaitForPause = 0.4
        rig.moves.count.key = { 0 }
        let typing = await rig.call("use_app", use, useID: "typing")
        check("nothing is done in the middle of their typing", typing.text == BackgroundWording.screenInUse("Notes") && rig.tookScreen == 0 && rig.router.didEndEarly("typing"), otherwise: typing.text)
        rig.router.background.longestWaitForPause = 10
        ask(rig)
        rig.moves.note(key: true)
        Task {
            await snooze(0.3)
            rig.moves.note(click: true, forward: true)
            rig.comesForward(BackgroundRig.pages)
        }
        let left = await rig.call("use_app", use)
        check("nor once they have gone to another app meanwhile", left.text == BackgroundWording.wentElsewhere("Notes") && rig.tookScreen == 0 && rig.front == BackgroundRig.pages, otherwise: left.text)

        rig.fresh()
        rig.offLimits = [notes.bundleID ?? ""]
        rig.front = notes
        rig.router.beginTurn(mode: .act)
        rig.router.background.wish = .always
        let secret = await rig.call("use_app", use)
        check("an app that is off limits stays that", secret.isError && !secret.hasPicture && rig.router.background.askedIn == nil && rig.tookScreen == 0, otherwise: secret.text)

        let terminal = MenuApp(processID: 990_031, name: "Terminal", bundleID: "com.apple.Terminal")
        for isTheirs in [true, false] {
            rig.fresh()
            rig.running.append(terminal)
            if isTheirs { rig.front = terminal }
            rig.router.beginTurn(mode: .act)
            rig.router.background.wish = .always
            rig.router.background.saysWhatIsInFront = true
            let reply = await rig.call("use_app", ["app": "Terminal"])
            check(isTheirs ? "in a terminal the user is in, they see what is run" : "one that they aren't in is still not used in the background",
                  isTheirs ? !reply.isError && rig.tookScreen > 0 && rig.questions.isEmpty : reply.text == BackgroundWording.runsCommands("Terminal") && rig.tookScreen == 0, otherwise: reply.text)
        }
        rig.fresh()
        rig.running.append(terminal)
        rig.front = terminal
        rig.router.beginTurn(mode: .act)
        rig.router.background.wish = .always
        rig.router.background.saysWhatIsInFront = true
        rig.moves.note(key: true)
        meanwhile(rig) { rig.comesForward(BackgroundRig.pages) }
        let gone = await rig.call("use_app", ["app": "Terminal"])
        check("once they have left a terminal, Claude isn't sent back to it in the background", gone.text == BackgroundWording.runsCommands("Terminal") && rig.tookScreen == 0, otherwise: gone.text)
    }

    /// Their only window is taken without a question for what is about that app, and for nothing else they ask while they read there.
    private func testWhatTheRequestIsAbout(_ rig: BackgroundRig) async {
        let notes = BackgroundRig.notes
        for (what, points, named, isAbout) in [("“delete this” is", true, nil, true), ("what names the app is", false, notes, true),
                                               ("“search the web for flights” isn't", false, nil, false), ("what names another app isn't", false, BackgroundRig.pages, false)] as [(String, Bool, MenuApp?, Bool)] {
            for tool in ["use_app", "bring_to_front"] {
                ask(rig, told: false)
                rig.router.background.pointsAtScreen = points
                rig.router.background.isNamed = { $0 == named }
                let reply = await rig.call(tool, ["app": "Notes", "why": "x"])
                let isTaken = rig.tookScreen > 0, asked = rig.questions.count
                if tool == "use_app", !isAbout { _ = await rig.call("bring_to_front", ["app": "Notes", "why": "x"]) }
                rig.router.background.isNamed = { _ in false }
                check("\(what) about the app they are in: \(tool) \(isAbout ? "goes on there" : "leaves their window alone until they are asked")",
                      isAbout ? !reply.isError && isTaken && rig.questions.isEmpty
                          : tool == "use_app" ? reply.text == BackgroundWording.userIsInOnly("Notes") && !isTaken && asked == 0 && rig.questions.count == 1 : asked == 1, otherwise: "\(reply.text) \(rig.questions)")
            }
        }
        // In a terminal as well.
        let terminal = MenuApp(processID: 990_031, name: "Terminal", bundleID: "com.apple.Terminal")
        rig.fresh()
        rig.running.append(terminal)
        rig.front = terminal
        rig.router.beginTurn(mode: .act)
        rig.router.background.wish = .always
        let runs = await rig.call("use_app", ["app": "Terminal"])
        check("nor is a terminal used without a question for anything else", runs.text == BackgroundWording.runsCommands("Terminal") && rig.tookScreen == 0, otherwise: runs.text)
    }

    /// Claude was told what is in front of the user, and has its picture.
    private func testDoneInFrontAtOnce(_ rig: BackgroundRig) async {
        let click: JSONValue = ["x": 10, "y": 10], key: JSONValue = ["keys": "a"]
        /// `isTheirs`: whether the user's app lies at every place, or another. Nil: nothing does.
        func begin(_ wish: BackgroundWish = .always, isTheirs: Bool? = true, told: Bool = true) async {
            ask(rig, wish, told: told)
            rig.appAtPlace = { _ in isTheirs.map { $0 ? BackgroundRig.notes : BackgroundRig.pages } }
            _ = await rig.call("screenshot")
            rig.events = 0
        }
        for (tool, arguments) in [("click", click), ("press_key", key), ("type_text", ["text": "x"]), ("do_actions", ["actions": [["action": "click", "x": 10, "y": 10], ["action": "press_key", "keys": "a"]]])] as [(String, JSONValue)] {
            await begin()
            let done = await rig.call(tool, arguments)
            check("told what is in front, Claude can \(tool) there at once", !done.isError && rig.events > 0 && rig.questions.isEmpty && rig.router.background.wish == .none, otherwise: done.text)
        }
        await begin(isTheirs: false)
        check("a click on another app's window is none of that", (await rig.call("click", click)).text == BackgroundWording.prefersBackground && rig.events == 0 && rig.tookScreen == 0)
        await begin(isTheirs: nil)
        check("nor is one on nobody's", (await rig.call("click", click)).text == BackgroundWording.prefersBackground && rig.events == 0)
        await begin()
        let list: JSONValue = ["actions": [["action": "press_key", "keys": "a"], ["action": "press_key", "keys": "cmd+tab"]]]
        check("nor is a list that leads to another app", (await rig.call("do_actions", list)).text == BackgroundWording.prefersBackground && rig.events == 0)
        for (tool, arguments) in [("press_key", ["keys": "cmd+space"]), ("choose_menu", ["app": "Pages", "path": ["File", "Close"]])] as [(String, JSONValue)] {
            await begin()
            check("nor is \(tool) for something else", (await rig.call(tool, arguments)).text == BackgroundWording.prefersBackground && rig.events == 0 && rig.tookScreen == 0)
        }
        await begin()
        rig.comesForward(BackgroundRig.pages)
        let left = await rig.call("press_key", key)
        check("nor anything once they are in another app, which Claude is told, and not to take what is in front", left.text == BackgroundWording.wentElsewhere("Notes") && rig.events == 0 && rig.tookScreen == 0, otherwise: left.text)
        rig.router.userAdded("now type it in here")
        let added = await rig.call("press_key", key)
        check("what they add there may be about that one, and Claude is told what to do then", added.text == BackgroundWording.wentElsewhere("Notes") + BackgroundWording.saidMoreIn("Pages")
              && rig.events == 0 && rig.tookScreen == 0, otherwise: added.text)
        let there = await rig.call("bring_to_front", ["app": "Pages", "why": "x", "user_agreed": true]), typed = await rig.call("press_key", key)
        check("which goes on there without a question", !there.isError && !typed.isError && rig.events > 0 && rig.questions.isEmpty, otherwise: there.text + " / " + typed.text)
        await begin(told: false)
        rig.comesForward(BackgroundRig.pages)
        let unsaid = await rig.call("press_key", key)
        check("nor is it to do that where it wasn't told of the app they were in", unsaid.text == BackgroundWording.prefersBackgroundElsewhere && rig.events == 0, otherwise: unsaid.text)
        await begin(told: false)
        rig.router.background.askedIn = nil
        check("or where they didn't ask from any, as after a timer", (await rig.call("press_key", key)).text == BackgroundWording.prefersBackgroundElsewhere && rig.events == 0)
        await begin(.asked)
        check("asked for the background in words, that is where it is done", (await rig.call("press_key", key)).text == BackgroundWording.wantsBackground && rig.events == 0)
        await begin(told: false)
        check("and what Claude wasn't told, it says itself", (await rig.call("press_key", key)).text == BackgroundWording.prefersBackground && rig.events == 0)
        // A refusal leaves nothing behind that would let the next action through.
        await begin()
        rig.router.background.longestWaitForPause = 0.3
        rig.moves.count.key = { 0 }
        let typing = await rig.call("press_key", key)
        rig.moves.count = .init()
        rig.appAtPlace = { _ in BackgroundRig.pages }
        let next = await rig.call("click", click)
        rig.router.background.longestWaitForPause = 10
        check("it waits for them to stop typing, and each action is looked at anew", typing.text == BackgroundWording.stillTyping && next.text == BackgroundWording.prefersBackground && rig.events == 0, otherwise: "\(typing.text) \(next.text)")
        for goes in [true, false] {
            await begin()
            rig.moves.note(key: true)
            meanwhile(rig) { goes ? rig.comesForward(BackgroundRig.pages) : rig.router.userAdded("in the background, please") }
            let reply = await rig.call("press_key", key)
            check(goes ? "gone to another app while it waits, they get nothing typed there" : "asked for the background while it waits, that is where it is done",
                  reply.text == (goes ? BackgroundWording.wentElsewhere("Notes") : BackgroundWording.wantsBackground) && rig.events == 0 && rig.tookScreen == 0, otherwise: reply.text)
        }
        await begin()
        rig.router.forgetPicture()
        check("without the picture, Claude looks first", (await rig.call("click", click)).text == BackgroundWording.looksFirst && rig.events == 0)
        await begin()
        _ = await rig.call("use_app", ["app": "Pages"])
        _ = await rig.call("use_app")
        check("once it has begun in the background, it stays there", (await rig.call("press_key", key)).text == BackgroundWording.takesScreen && rig.events == 0)
    }

    /// They have pointed at something in the app they are in, as with “delete this email”, and go to another one before Claude has done anything.
    private func testGoneFromWhatTheyPointedAt(_ rig: BackgroundRig) async {
        let key: JSONValue = ["keys": "cmd+backspace"], click: JSONValue = ["x": 10, "y": 10]
        let notes = BackgroundRig.notes, pages = BackgroundRig.pages, mail = BackgroundRig.mail
        func begin(_ wish: BackgroundWish = .always) async {
            ask(rig, wish, told: false)
            rig.router.background.pointsAtScreen = true
            _ = await rig.call("screenshot")
            rig.events = 0
        }
        for (tool, arguments) in [("press_key", key), ("click", click), ("type_text", ["text": "x"]), ("choose_menu", ["app": "Notes", "path": ["File", "Close"]]),
                                  ("do_actions", ["actions": [["action": "click", "x": 10, "y": 10], ["action": "press_key", "keys": "a"]]])] as [(String, JSONValue)] {
            await begin()
            rig.comesForward(pages)
            let refused = await rig.call(tool, arguments)
            check("gone to another app before Claude begins, they get no \(tool) there that was meant for the one before",
                  refused.text == BackgroundWording.wentElsewhere("Notes") && rig.events == 0 && rig.tookScreen == 0 && rig.menus.chosen.isEmpty && rig.front == pages, otherwise: refused.text)
            guard tool != "choose_menu" else { continue }
            rig.comesForward(notes)
            let back = await rig.call(tool, arguments)
            check("and back there, they do", !back.isError && rig.events > 0 && rig.questions.isEmpty && rig.router.background.wish == .none, otherwise: back.text)
        }
        for goes in [true, false] {
            await begin()
            rig.moves.note(key: true)
            meanwhile(rig) { if goes { rig.comesForward(pages) } }
            let reply = await rig.call("press_key", key)
            check(goes ? "nor if they go there while Claude waits for them to stop typing" : "if they stay, it only waits", goes ? reply.text == BackgroundWording.wentElsewhere("Notes") && rig.events == 0 && rig.tookScreen == 0
                    : !reply.isError && rig.events > 0, otherwise: reply.text)
        }
        await begin()
        rig.running.removeAll { $0 == notes }
        rig.comesForward(pages)
        let quit = await rig.call("press_key", key)
        check("nor once they have quit it", quit.text == BackgroundWording.hasQuit("Notes") && rig.events == 0, otherwise: quit.text)

        // Where they haven't gone anywhere, or where Claude has the screen, nothing is refused.
        let hooks = (rig.router.menuHooks, rig.router.backgroundHooks)
        for isOurs in [true, false] {
            await begin()
            if isOurs { rig.router.backgroundHooks.frontApp = { MenuApp(processID: getpid(), name: "Wingsuit", bundleID: nil) } } else { rig.router.menuHooks.appInFront = { nil } }
            let done = await rig.call("press_key", key)
            (rig.router.menuHooks, rig.router.backgroundHooks) = hooks
            check(isOurs ? "Wingsuit's own Settings in front are no other app" : "nor is nothing in front for a moment", !done.isError && rig.events > 0, otherwise: done.text)
        }
        await begin()
        rig.router.openingRecorder = { _ in rig.comesForward(mail) }
        let opened = await rig.call("open_app", ["name": "Post"])
        rig.router.openingRecorder = nil
        let inIt = await rig.call("press_key", key)
        check("an app that Claude has opened itself doesn't stop what it does next", !opened.isError && !inIt.isError && rig.events > 0 && rig.questions.isEmpty, otherwise: "\(opened.text) \(inIt.text)")
        await begin()
        rig.comesForward(pages)
        check("nor is opening one refused, as it is there to be seen", !(await rig.call("open_app", ["name": "Post"])).isError)
        await begin()
        _ = await rig.call("bring_to_front", ["app": "Pages", "why": "x"])
        let allowed = await rig.call("press_key", key)
        check("nor anything in an app they have let Claude bring forward", rig.questions.count == 1 && !allowed.isError && rig.events > 0, otherwise: allowed.text)
        await begin(.none)
        rig.comesForward(pages)
        let off = await rig.call("press_key", key)
        check("and with the switch off, all is as it was", !off.isError && rig.events > 0, otherwise: off.text)
    }

    /// “Open Post”, done right here, and then something else before that app has come up.
    private func testAppThatOnlyComesUpNow(_ rig: BackgroundRig) async {
        let key: JSONValue = ["keys": "a"], notes = BackgroundRig.notes, mail = BackgroundRig.mail
        func begin(opens: Bool = true, points: Bool = true) {
            rig.keeper.userAsks(for: opens ? mail.bundleID : nil)
            ask(rig, told: !points)
            rig.router.background.pointsAtScreen = points
            rig.appAtPlace = { _ in mail }
        }
        for points in [true, false] {
            let how = points ? "pointed at" : "told of what is in front"
            begin(points: points)
            _ = await rig.call("screenshot")
            rig.events = 0
            rig.comesForward(mail)
            let early = await rig.call("press_key", key), wasLeftAlone = rig.events == 0
            let look = await rig.call("screenshot"), then = await rig.call("press_key", key)
            check("an app the user has opened right before comes up: Claude looks first, and goes on there (\(how))", early.text == BackgroundWording.hasComeUp("Post") && wasLeftAlone && look.hasPicture && !then.isError
                    && rig.events > 0 && rig.questions.isEmpty, otherwise: "\(early.text) \(then.text)")
            // It is in front before its windows are, so what Claude saw just then may still be what was there before.
            begin(points: points)
            rig.comesForward(mail)
            _ = await rig.call("screenshot")
            rig.events = 0
            let seen = await rig.call("press_key", key), wasDone = rig.events > 0
            _ = await rig.call("screenshot")
            let known = await rig.call("press_key", key)
            check("a picture doesn't do before Claude knows that the app has come up (\(how))", seen.text == BackgroundWording.hasComeUp("Post") && !wasDone && !known.isError && rig.events > 0, otherwise: "\(seen.text) \(known.text)")
        }
        // Told of it, Claude looks, and they have gone on to yet another one by then.
        begin()
        _ = await rig.call("screenshot")
        rig.comesForward(mail)
        _ = await rig.call("press_key", key)
        rig.comesForward(BackgroundRig.pages)
        _ = await rig.call("screenshot")
        rig.events = 0
        let gone = await rig.call("press_key", key)
        check("nor does one of yet another app that they have gone to since", gone.text == BackgroundWording.wentElsewhere("Notes") && rig.events == 0, otherwise: gone.text)
        begin()
        rig.comesForward(BackgroundRig.pages)
        _ = await rig.call("screenshot")
        rig.events = 0
        check("any other app is one they have gone to, whatever Claude has seen", (await rig.call("press_key", key)).text == BackgroundWording.wentElsewhere("Notes") && rig.events == 0)
        begin(opens: false)
        rig.keeper.userAsks(for: mail.bundleID)
        rig.comesForward(mail)
        _ = await rig.call("screenshot")
        check("as is one they open after they have asked", (await rig.call("press_key", key)).text == BackgroundWording.wentElsewhere("Notes") && rig.router.background.askedIn == notes)
        begin(points: false)
        rig.router.background.askedIn = nil
        rig.comesForward(mail)
        _ = await rig.call("screenshot")
        check("and what comes by itself isn't asked from anywhere", rig.router.background.askedIn == nil)
        // Some seconds later, one that was open all along has come long since. One that is only starting may still be on its way.
        for isStarting in [false, true] {
            rig.keeper.userAsks(for: mail.bundleID)
            await snooze(FrontKeeper.comesForwardIn + 0.1)
            ask(rig)
            rig.launched[mail.processID] = isStarting ? 2 : nil
            rig.router.beginTurn(mode: .act)
            check(isStarting ? "an app that is only starting is waited for longer" : "an app that was open already isn't waited for any more", rig.router.background.stillToCome == (isStarting ? mail.bundleID : nil),
                  otherwise: rig.router.background.stillToCome ?? "none")
        }
        // Its window is there: it has come up, and they have gone to another app from it before they asked.
        let lookup = AppLookup.override
        for hasWindow in [false, true] {
            rig.keeper.userAsks(for: mail.bundleID)
            ask(rig)
            rig.launched[mail.processID] = 0
            AppLookup.override?.windowsInFront = { [WindowFacts(windowID: 1, bundleID: mail.bundleID, appName: mail.name, processID: hasWindow ? mail.processID : notes.processID, frame: CGRect(x: 100, y: 100, width: 300, height: 200), layer: 0)] }
            rig.router.beginTurn(mode: .act)
            AppLookup.override = lookup
            check(hasWindow ? "nor is one that has shown its window by then" : "as long as only others have windows", rig.router.background.stillToCome == (hasWindow ? nil : mail.bundleID), otherwise: rig.router.background.stillToCome ?? "none")
        }
        rig.keeper.userAsks(for: nil)
    }

    private func testBringingWhatIsInFront(_ rig: BackgroundRig) async {
        for arguments in [["why": "x"], ["why": "x", "app": "Notes"], ["why": "x", "user_agreed": true]] as [JSONValue] {
            ask(rig)
            let began = Date()
            let taken = await rig.call("bring_to_front", arguments)
            let took = Date().timeIntervalSince(began)
            check("what is in front already is Claude's at once, without a question or a notice, also if no app is named", taken.text.hasPrefix(BackgroundWording.hasScreen("Notes")) && taken.hasPicture && rig.questions.isEmpty && rig.notices.isEmpty && took < 0.9,
                  otherwise: "\(taken.text) \(rig.questions) \(rig.notices) after \(took) s")
            check("and what comes then is done there", !(await rig.call("press_key", ["keys": "a"])).isError && rig.events > 0)
        }
        for (arguments, asks) in [(["why": "x"], true), (["why": "x", "user_agreed": true], false)] as [(JSONValue, Bool)] {
            ask(rig, told: false)
            let taken = await rig.call("bring_to_front", arguments)
            check(asks ? "for what may not be about that app, they are asked" : "unless Claude says that they mean it", !taken.isError && rig.questions == (asks ? ["Bring Notes to the front and use your screen: x"] : []), otherwise: "\(taken.text) \(rig.questions)")
        }
        ask(rig)
        _ = await rig.call("bring_to_front", ["why": "x", "app": "Pages"])
        check("for another app, the user is asked", rig.questions == ["Bring Pages to the front and use your screen: x"], otherwise: "\(rig.questions)")
        ask(rig, ask: .everyAction)
        _ = await rig.call("bring_to_front", ["why": "x"])
        check("as they are before every action", rig.questions.count == 1)
        ask(rig, ask: .everyAction)
        rig.answer = { [unowned rig] _ in
            rig.comesForward(BackgroundRig.pages)
            return .allowed
        }
        let began = Date()
        let back = await rig.call("bring_to_front", ["why": "x", "app": "Notes"])
        let took = Date().timeIntervalSince(began)
        check("gone elsewhere before they answer, the app comes forward, and gets the time to show", !back.isError && back.hasPicture && rig.front == BackgroundRig.notes && took >= SettleRule.openedApp.minimum, otherwise: "\(back.text) after \(took) s")
        ask(rig)
        rig.moves.note(key: true)
        meanwhile(rig) { rig.router.userAdded("in the background, please") }
        let beside = await rig.call("bring_to_front", ["why": "x"])
        check("asked for the background before it has the screen, Claude doesn't get it", beside.text == BackgroundWording.wantsBackground && rig.tookScreen == 0 && rig.router.background.wish == .asked, otherwise: beside.text)
        ask(rig, .asked)
        let which = await rig.call("bring_to_front", ["why": "x"])
        check("asked for the background, Claude has to say what it needs", which.isError && which.text.contains("say which app") && rig.questions.isEmpty, otherwise: which.text)
        ask(rig)
        rig.answer = { _ in .denied }
        _ = await rig.call("bring_to_front", ["why": "x", "app": "Pages"])
        check("a no counts for the app in front as well", (await rig.call("use_app", ["app": "Notes"])).text == BackgroundWording.userIsInOnly("Notes") && rig.tookScreen == 0)
    }

    /// They are in another app by the time Claude asks for the screen, or go there while it waits for them to stop typing.
    private func testGoneBeforeItIsBrought(_ rig: BackgroundRig) async {
        let notes = BackgroundRig.notes, pages = BackgroundRig.pages, mail = BackgroundRig.mail, key: JSONValue = ["keys": "a"]
        for arguments in [["why": "x"], ["why": "x", "user_agreed": true]] as [JSONValue] {
            ask(rig)
            rig.comesForward(pages)
            let which = await rig.call("bring_to_front", arguments)
            check("the app they have gone to isn't Claude's to take: it has to say which one it means", which.isError && which.text == BackgroundWording.whichApp(left: "Notes") && rig.questions.isEmpty && rig.tookScreen == 0
                    && rig.router.background.wish == .always, otherwise: which.text)
        }
        ask(rig)
        rig.router.background.askedIn = nil
        let itself = await rig.call("bring_to_front", ["why": "x", "user_agreed": true])
        check("nor is the one they are in when something comes by itself", itself.text == BackgroundWording.whichApp(left: nil) && rig.tookScreen == 0, otherwise: itself.text)
        ask(rig)
        rig.comesForward(pages)
        let named = await rig.call("bring_to_front", ["app": "Pages", "why": "x", "user_agreed": true])
        check("by its name, it can be", !named.isError && rig.tookScreen > 0 && rig.questions.isEmpty && rig.front == pages, otherwise: named.text)
        ask(rig)
        rig.comesForward(pages)
        let before = await rig.call("bring_to_front", ["app": "Notes", "why": "x", "user_agreed": true]), came = rig.front == notes
        _ = await rig.call("press_key", key)
        rig.router.endTurn()
        let isBack = await waitUntil(1) { rig.front == pages }
        check("the one before comes forward by its name, and they get theirs back", !before.isError && came && rig.notices == [true, false] && isBack, otherwise: "\(before.text) \(rig.front.name)")

        // An app that Claude has opened itself is in front of them as well, until they go somewhere else.
        ask(rig)
        rig.router.openingRecorder = { _ in rig.comesForward(mail) }
        _ = await rig.call("open_app", ["name": "Post"])
        rig.router.openingRecorder = nil
        let hint = await rig.call("press_key", key)
        await snooze(3.1)    // what comes forward right after that is taken for the app that was asked for
        rig.moves.note(click: true, forward: true)
        rig.comesForward(pages)
        await snooze(0.1)
        let gone = await rig.call("bring_to_front", ["why": "x", "user_agreed": true]), after = await rig.call("press_key", key)
        check("nor is one they have gone to from what Claude had opened", hint.text == BackgroundWording.prefersBackground && gone.text == BackgroundWording.whichApp(left: "Notes") && after.text == BackgroundWording.prefersBackgroundElsewhere
                && rig.events == 0, otherwise: "\(hint.text) | \(gone.text) | \(after.text)")
        ask(rig)
        rig.router.openingRecorder = { _ in rig.comesForward(mail) }
        _ = await rig.call("open_app", ["name": "Post"])
        rig.router.openingRecorder = nil
        let opened = await rig.call("bring_to_front", ["why": "x", "user_agreed": true])
        check("what Claude has opened for them can be what they mean", opened.text.hasPrefix(BackgroundWording.hasScreen("Post")) && rig.questions.isEmpty, otherwise: opened.text)

        // While it waits.
        for arguments in [["why": "x"], ["why": "x", "app": "Notes"], ["why": "x", "app": "Notes", "user_agreed": true], ["why": "x", "user_agreed": true]] as [JSONValue] {
            ask(rig)
            rig.moves.note(key: true)
            meanwhile(rig) { rig.comesForward(pages) }
            let reply = await rig.call("bring_to_front", arguments, useID: "gone")
            check("gone while Claude waits for them to stop typing, they aren't pulled back", reply.text == BackgroundWording.wentElsewhere("Notes") && rig.front == pages && rig.tookScreen == 0 && rig.router.background.wish == .always
                    && rig.router.didEndEarly("gone"), otherwise: "\(reply.text) \(rig.front.name)")
        }
        ask(rig)
        rig.moves.note(key: true)
        meanwhile(rig) { rig.comesForward(pages) }
        let shown = await rig.call("bring_to_front", ["why": "x", "app": "Notes", "user_wants_to_see": true])
        _ = await rig.call("press_key", key)
        rig.router.endTurn()
        await snooze(0.4)
        check("what they want to see comes up all the same, and stays", !shown.isError && rig.front == notes, otherwise: "\(shown.text) \(rig.front.name)")
        // In an app they had only come to after they asked.
        rig.fresh()
        rig.router.background.wish = .always
        rig.front = notes
        rig.moves.note(key: true)
        meanwhile(rig) { rig.comesForward(mail) }
        let lent = await rig.call("bring_to_front", ["why": "x", "app": "Notes", "user_agreed": true]), isThere = rig.front == notes
        _ = await rig.call("press_key", key)
        rig.router.endTurn()
        let madeWay = await waitUntil(1) { rig.front == mail }
        check("an app that comes over the one they have gone to makes way for that afterwards", !lent.isError && isThere && madeWay, otherwise: "\(lent.text) \(rig.front.name)")
        // “In the background, please”, as they are told that Claude needs their screen.
        ask(rig)
        meanwhile(rig) { rig.router.userAdded("in the background, please") }
        let kept = await rig.call("bring_to_front", ["app": "Pages", "why": "x", "user_agreed": true])
        check("asked for the background while they are told, Claude doesn't take the screen for another app either", kept.text == BackgroundWording.wantsBackground && rig.tookScreen == 0 && rig.front == notes, otherwise: kept.text)
    }
}
