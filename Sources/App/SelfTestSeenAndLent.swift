import AppKit

// Whose screen it is once Claude has brought an app to the front: what the user wanted to see stays there, and what they only let Claude have
// goes back to them. Then apps that aren't open yet, a terminal above all, and Stop while Claude waits to see where the user goes. On the
// made-up Mac (SelfTestBackgroundRig.swift). A part of the group “background”.

private extension BackgroundRig {
    static let terminal = MenuApp(processID: 990_011, name: "Terminal", bundleID: "com.apple.Terminal")
    static let chess = MenuApp(processID: 990_012, name: "Chess", bundleID: "test.wingsuit.chess")

    /// The next request, with an app or two that aren't open. What opens in front is told by what is given.
    func freshWithClosedApps(ask: AskLevel = .standard) -> () -> [String] {
        fresh(ask: ask)
        installed = [Self.terminal, Self.chess].map { ($0.name, $0, 0) }
        let openedInFront = Locked<[String]>([])
        router.openingRecorder = { [unowned self] opening in
            guard case .app(let name) = opening else { return }
            openedInFront.withValue { $0.append(name) }
            guard let app = self.installed.first(where: { OffLimits.namesMatch(name, $0.name) })?.app else { return }
            if !self.running.contains(app) { self.running.append(app) }
            self.comesForward(app)
        }
        return { openedInFront.withValue { $0 } }
    }

    var keysDown: Int { posted.filter { $0.event.type == .keyDown }.count }
}

extension SelfTest {
    func testSeenAndLent(_ rig: BackgroundRig) async {
        rig.router.background.noticeShows = 0.2
        await testWhatTheyWantedToSee(rig)
        await testWhatWasOnlyLent(rig)
        await testAppsThatAreNotOpen(rig)
        await testStopWhileWaitingForThem(rig)
        rig.router.openingRecorder = nil
        rig.router.background.noticeShows = 1.2
    }

    /// The request is over: what is in front then.
    private func inFrontAfter(_ rig: BackgroundRig) async -> String {
        rig.router.endTurn()
        await snooze(0.4)
        return rig.front.name
    }

    /// Claude shows them their mail, with the switch in Settings on.
    private func showsMail(_ rig: BackgroundRig, _ more: [String: JSONValue] = ["user_wants_to_see": true]) async -> BackgroundReply {
        rig.fresh()
        rig.router.background.wish = .always
        let shown = await rig.call("bring_to_front", .object(more.merging(["app": "Post", "why": "they want to read it"]) { $1 }))
        _ = await rig.call("press_key", ["keys": "a"])
        return shown
    }

    // MARK: Seen

    private func testWhatTheyWantedToSee(_ rig: BackgroundRig) async {
        let mail = BackgroundRig.mail, notes = BackgroundRig.notes, pages = BackgroundRig.pages
        var shown = await showsMail(rig)
        var last = await inFrontAfter(rig)
        check("what the user wants to see comes to the front without a question, and stays there", !shown.isError && rig.questions.isEmpty && rig.events > 0 && last == "Post", otherwise: "\(shown.text) \(rig.questions) \(last)")

        // “Open Sam's mail, I want to read it, and add a reminder to call him.”
        _ = await showsMail(rig)
        let goesOn = await rig.call("use_app", ["app": "Notes"])
        let isKept = rig.front == mail && rig.keeper.usersApp == mail && rig.givenFront.isEmpty
        let freely = await rig.call("use_app"), events = rig.events
        let key = await rig.call("press_key", ["keys": "a"])
        check("it stays there as Claude goes on with something else in the background", !goesOn.isError && isKept, otherwise: "\(rig.front.name), \(goesOn.text)")
        check("and is the user's from then on: Claude does nothing there without asking", freely.text.hasPrefix(BackgroundWording.backToScreen) && key.isError && key.text == BackgroundWording.takesScreen && rig.events == events, otherwise: "\(freely.text) \(key.text)")
        last = await inFrontAfter(rig)
        check("also at the end of the request", last == "Post", otherwise: last)

        // The rest can't be done in the background.
        for isBesideFirst in [true, false] {
            _ = await showsMail(rig)
            if isBesideFirst { _ = await rig.call("use_app", ["app": "Notes"]) }
            let lent = await rig.call("bring_to_front", ["app": "Notes", "why": "a photo has to be dragged"])
            let asked = rig.questions, isThere = rig.front == notes
            _ = await rig.call("press_key", ["keys": "a"])
            last = await inFrontAfter(rig)
            check("needed for something else, the screen is asked for, and what they wanted to see comes back afterwards\(isBesideFirst ? "" : ", also straight from there")",
                  asked == ["Bring Notes to the front and use your screen: a photo has to be dragged"] && isThere && !lent.isError && last == "Post", otherwise: "\(asked) \(isThere) \(lent.text) \(last)")
        }
        _ = await showsMail(rig)
        rig.answer = { _ in .denied }
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "a photo has to be dragged"])
        let stays = rig.front == mail
        last = await inFrontAfter(rig)
        check("with a no to that, it is still there", stays && last == "Post", otherwise: last)

        // Asked for the background, and then to see what has come of it: that takes a question, and stays as well.
        rig.fresh()
        rig.router.background.wish = .asked
        _ = await rig.call("use_app", ["app": "Notes"])
        shown = await rig.call("bring_to_front", ["why": "they want to see it", "user_wants_to_see": true])
        _ = await rig.call("press_key", ["keys": "a"])
        let asked = rig.questions.count
        last = await inFrontAfter(rig)
        check("where the request itself asks for the background, the user is asked first, and it stays there then", asked == 1 && last == "Notes", otherwise: "\(asked), \(last), \(shown.text)")

        // “In the background, please” takes it back.
        _ = await showsMail(rig)
        rig.router.userAdded("in the background, please")
        _ = await rig.call("use_app", ["app": "Post"])
        check("said to go on in the background, it does, and they get their own app back", rig.front == pages && rig.keeper.usersApp == pages, otherwise: rig.front.name)

        // Before every action, they are asked, and that is a yes to the screen.
        rig.fresh(ask: .everyAction)
        rig.router.background.wish = .always
        _ = await rig.call("bring_to_front", ["app": "Post", "why": "they want to read it", "user_wants_to_see": true])
        let questions = rig.questions
        _ = await rig.call("press_key", ["keys": "a"])
        last = await inFrontAfter(rig)
        check("with “Before every action”, the user is asked all the same", questions == ["Bring Post to the front and use your screen: they want to read it"] && last == "Post", otherwise: "\(questions) \(last)")
    }

    // MARK: Lent

    private func testWhatWasOnlyLent(_ rig: BackgroundRig) async {
        let mail = BackgroundRig.mail, pages = BackgroundRig.pages
        _ = await showsMail(rig, ["user_agreed": true])
        let had = rig.front == mail, asked = rig.questions
        var last = await inFrontAfter(rig)
        check("“you may use my screen” only lends it: afterwards the user is back where they were", had && asked.isEmpty && last == "Pages", otherwise: "\(had) \(asked) \(last)")
        _ = await showsMail(rig, ["user_agreed": true])
        _ = await rig.call("use_app", ["app": "Notes"])
        check("also as Claude goes on in the background", rig.front == pages && rig.keeper.usersApp == pages, otherwise: rig.front.name)
        _ = await rig.call("bring_to_front", ["why": "it has to be dragged"])
        check("and it may have it once more during that request", rig.questions.isEmpty && rig.front == BackgroundRig.notes, otherwise: "\(rig.questions)")

        _ = await showsMail(rig, ["user_agreed": true, "user_wants_to_see": true])
        _ = await rig.call("bring_to_front", ["app": "Notes", "why": "it has to be dragged"])
        let both = rig.questions
        _ = await rig.call("press_key", ["keys": "a"])
        last = await inFrontAfter(rig)
        check("with both, what they wanted to see stays, and nothing is asked", both.isEmpty && last == "Post", otherwise: "\(both) \(last)")

        // “Open the second link”: what they mean is in front of them, and what comes of it stays, too. The same for a mail Claude has just
        // opened for them, and clicks in.
        for opensFirst in [false, true] {
            rig.fresh()
            rig.router.background.wish = .always
            if opensFirst {
                rig.router.openingRecorder = { _ in rig.comesForward(mail) }
                _ = await rig.call("open_app", ["name": "Post"])
                rig.router.openingRecorder = nil
            }
            _ = await rig.call("bring_to_front", ["app": .string(rig.front.name), "why": "it is in front of them", "user_agreed": true])
            let key = await rig.call("press_key", ["keys": "a"])
            rig.comesForward(mail)
            _ = await rig.call("press_key", ["keys": "a"])
            last = await inFrontAfter(rig)
            check("what they mean in front of them is done there to its end\(opensFirst ? ", also once Claude has opened it for them" : "")", !key.isError && last == "Post" && rig.questions.isEmpty, otherwise: "\(last) \(key.text)")
        }
    }

    // MARK: Not open yet

    private func testAppsThatAreNotOpen(_ rig: BackgroundRig) async {
        let terminal = BackgroundRig.terminal, chess = BackgroundRig.chess
        let brings: JSONValue = ["app": "Terminal", "why": "a command has to be run"], question = "Bring Terminal to the front and use your screen: a command has to be run"
        for wish in [BackgroundWish.always, .asked, .none] {
            for isAllowed in [false, true] {
                let opened = rig.freshWithClosedApps()
                rig.router.background.wish = wish
                rig.answer = { _ in isAllowed ? .allowed : .denied }
                let beside = await rig.call("use_app", ["app": "Terminal"])
                let around = await rig.call("open_app", ["name": "Terminal"])
                let isRefused = beside.isError && beside.text == BackgroundWording.runsCommands("Terminal") && (wish == .always || around.isError) && rig.questions.isEmpty && opened().isEmpty
                let front = await rig.call("bring_to_front", brings)
                let asked = rig.questions, inFront = rig.front, count = opened()
                let next = await rig.call("press_key", ["keys": "a"])
                let last = await inFrontAfter(rig)
                if isAllowed {
                    check("a terminal that isn't open: the user is asked, and with a yes it opens in front of them (\(wish))", isRefused && asked == [question] && count == ["Terminal"] && inFront == terminal && !front.isError && front.hasPicture
                            && !next.isError && rig.opened.isEmpty, otherwise: "refused \(isRefused), \(asked), \(count), \(inFront.name): \(beside.text) | \(around.text) | \(front.text) | \(next.text)")
                    check("and once Claude is done there, they are back where they were (\(wish))", last == "Pages", otherwise: last)
                } else {
                    check("with a no, nothing opens (\(wish))", isRefused && asked == [question] && count.isEmpty && inFront == BackgroundRig.pages && front.text == BackgroundWording.screenRefused && next.isError && last == "Pages",
                          otherwise: "refused \(isRefused), \(asked), \(count), \(inFront.name): \(front.text) | \(next.text)")
                }
            }
        }
        // The four levels, and what isn't asked about at all.
        for isOpen in [false, true] {
            let opened = rig.freshWithClosedApps(ask: .everyAction)
            if isOpen { rig.running.append(terminal) }
            let beside = await rig.call("use_app", ["app": "Terminal"])
            let early = rig.questions
            let front = await rig.call("bring_to_front", brings)
            check("before every action, nobody is asked about a terminal in the background, but once about one in front (\(isOpen ? "open" : "closed"))", beside.isError && early.isEmpty && rig.questions == [question] && rig.front == terminal && !front.isError
                    && opened() == (isOpen ? [] : ["Terminal"]), otherwise: "\(early) \(rig.questions) \(opened()) \(front.text)")
        }
        var opened = rig.freshWithClosedApps(ask: .never)
        _ = await rig.call("use_app", ["app": "Terminal"])
        _ = await rig.call("bring_to_front", brings)
        check("never asked, they are told before it opens", rig.questions.isEmpty && rig.notices == [true, false] && opened() == ["Terminal"] && rig.front == terminal, otherwise: "\(rig.questions) \(rig.notices) \(opened())")

        opened = rig.freshWithClosedApps()
        rig.router.background.wish = .always
        _ = await rig.call("bring_to_front", ["app": "Chess", "why": "they want to see it", "user_wants_to_see": true])
        _ = await rig.call("press_key", ["keys": "a"])
        let last = await inFrontAfter(rig)
        check("any other app opens there, too, and stays if they want to see it", rig.questions.isEmpty && opened() == ["Chess"] && rig.opened.isEmpty && last == chess.name, otherwise: "\(rig.questions) \(opened()) \(last)")

        opened = rig.freshWithClosedApps()
        rig.offLimits = ["com.1password.1password"]
        _ = await rig.call("use_app", ["app": "Notes"])
        let unknown = await rig.call("bring_to_front", ["app": "Draughts", "why": "x"]), secret = await rig.call("bring_to_front", ["app": "1Password", "why": "x"]), itself = await rig.call("bring_to_front", ["app": "Wingsuit", "why": "x"])
        check("nothing is asked about an app that isn't on the Mac, one that is off limits, or Wingsuit itself", rig.questions.isEmpty && opened().isEmpty && unknown.isError && unknown.text.contains("with use_app")
                && secret.text == OffLimits.refusal("1Password") && itself.text == BackgroundWording.itself, otherwise: "\(rig.questions) \(unknown.text) | \(secret.text) | \(itself.text)")

        opened = rig.freshWithClosedApps()
        rig.answer = { _ in
            rig.router.cancelTurn()
            return .allowed
        }
        _ = await rig.call("use_app", ["app": "Terminal"])
        let stopped = await rig.call("bring_to_front", brings)
        check("after Stop, nothing opens any more", rig.questions.count == 1 && stopped.text == ToolRouter.stoppedMessage && opened().isEmpty && rig.front == BackgroundRig.pages, otherwise: "\(opened()) \(stopped.text)")
    }

    // MARK: Stop

    /// Claude waits to see where the user goes. Pressed then, Stop counts at once, and no key follows it.
    private func testStopWhileWaitingForThem(_ rig: BackgroundRig) async {
        for pause in [0.05, 0.1] {
            let list = await rig.enter()
            _ = await rig.click(list, "text area “Note”")
            rig.moves.forget()
            let start = rig.keysDown
            var atStop = -1
            let user = Task { @MainActor in
                _ = await self.waitUntil(3) { rig.keysDown >= start + 5 }
                rig.moves.note(forward: true, shortcut: true)    // ⌃ of a shortcut goes down
                await snooze(pause)
                atStop = rig.keysDown
                rig.router.cancelTurn()
            }
            let said = await rig.call("press_key", ["keys": "backspace", "repeat": 20])
            await user.value
            await snooze(0.1)
            check("once Stop is pressed, not one more key goes out, \(pause) s into a wait for the user", atStop >= start + 5 && rig.keysDown == atStop && said.text.contains("of 20 times. \(ToolRouter.stoppedMessage)"), otherwise: "\(atStop - start) keys until Stop, \(rig.keysDown - start) in the end: \(said.text)")
        }
        // Before the first key: they have swiped to another Space, which takes a second and a half to be over.
        let list = await rig.enter()
        _ = await rig.click(list, "text area “Note”")
        rig.moves.forget()
        rig.sinceSwipe = 0
        let start = rig.keysDown
        let call = Task { await rig.call("press_key", ["keys": "backspace"]) }
        await snooze(0.2)
        rig.router.cancelTurn()
        let pressed = Date()
        let said = await call.value, took = Date().timeIntervalSince(pressed)
        rig.sinceSwipe = .infinity
        check("nor does Claude wait on after Stop", rig.keysDown == start && said.text.contains(ToolRouter.stoppedMessage) && took < 0.3, otherwise: "\(rig.keysDown - start) keys, \(took) s: \(said.text)")
        rig.router.endTurn()
    }
}
