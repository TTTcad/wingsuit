import AppKit

// Where the pieces of 1.4.0 meet each other, and those of 1.3.0: working in the background, in folders and by what was taught,
// beside talking while Claude works, simple things done instantly, and waiting. In safe mode only: the apps are made up, and
// nothing is heard, clicked, opened or changed.

/// What this group plays and records.
@MainActor
private final class Together14World {
    let harness: TestHarness
    /// The user's Mac: in Pages at first, with Notes beside it.
    let rig: BackgroundRig
    /// Does what is done instantly.
    let hands: InstantStandIn
    /// What Claude opened in front.
    var opened: [ToolRouter.Opening] = []
    private var earlierRows: Set<UUID> = []

    static let window = CGRect(x: 100, y: 80, width: 800, height: 600)

    init(_ harness: TestHarness, _ hands: InstantStandIn, screen: CGImage) {
        self.harness = harness
        self.hands = hands
        rig = BackgroundRig(screen)
    }

    var state: AppState { harness.state }
    var router: ToolRouter { harness.state.router }
    var keeper: FrontKeeper { router.background.front }

    func forget() {
        rig.fresh()
        keeper.moves.forget()
        opened = []
        hands.forget()
        earlierRows = Set(state.items.map(\.id))
    }

    /// What was added to the chat since.
    var rows: [TranscriptItem] { state.items.filter { !earlierRows.contains($0.id) } }
    var additions: [String] { rows.filter(\.isAddition).compactMap { if case .user(let text) = $0.kind { return text } else { return nil } } }
    var lines: [String] { rows.compactMap { if case .instant(let row) = $0.kind { return row.text } else { return nil } } }

    /// The middle of a control, as a place in the picture Claude gets of the window.
    func at(_ control: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
        let frame = rig.node(control).frame
        let size = ImageSizing.screenshotSize(width: Int(Self.window.width) * 2, height: Int(Self.window.height) * 2)
        let scale = Double(size.width) / Double(Self.window.width)
        return .object(more.merging(["x": .double((Double(frame.midX - Self.window.minX) * scale).rounded()), "y": .double((Double(frame.midY - Self.window.minY) * scale).rounded())]) { $1 })
    }
}

extension SelfTest {
    func testTogether14() async {
        guard SafeMode.isOn else {
            skip("the pieces of 1.4.0 together", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness(), let screen = practicePicture(), let hands = harness.state.instant.hands as? InstantStandIn else {
            check("the whole app, with a stand-in for Claude Code and for the Mac", false)
            return
        }
        let state = harness.state, router = state.router, waiting = state.waiting
        let lookup = AppLookup.override
        let world = Together14World(harness, hands, screen: screen)
        let before = (menus: router.menuHooks, background: router.backgroundHooks, picture: router.capturer.pictureForTesting, recorder: router.input.recorder,
                      opening: router.openingRecorder, listeningSound: state.playListeningSound, alertSound: state.playAlertSound, timings: state.pressOnceTimings,
                      poster: state.notifier.poster, visibility: state.notifier.chatVisibility, waitTimings: waiting.timings, waitHands: waiting.hands, language: state.voiceLanguage)
        router.menuHooks = world.rig.router.menuHooks
        router.backgroundHooks = world.rig.router.backgroundHooks
        router.capturer.pictureForTesting = screen
        router.input.recorder = { [world] _ in world.rig.events += 1 }
        router.openingRecorder = { [world] opening in
            world.opened.append(opening)
            if opening == .app("Notes") { world.rig.comesForward(BackgroundRig.notes) }
        }
        state.playListeningSound = { _ in }
        state.playAlertSound = { _ in }
        state.notifier.poster = RecordingPoster()
        state.notifier.chatVisibility = { harness.panel.isVisible ? .seen : .closed }
        state.pressOnceTimings = .pressOnce
        state.setPressOnceToTalk(true)
        state.setOpensBarWhileTalking(false)
        state.setKeepsListeningAfterReplies(false)
        state.setVoiceLanguage(.english)
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        state.setDoesSimpleThingsInstantly(true)
        state.instant.catalog.use([InstantApp(bundleID: BackgroundRig.browser.bundleID ?? "", name: BackgroundRig.browser.name), InstantApp(bundleID: "com.apple.Safari", name: "Safari")])
        state.mode = .act
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        await tidy(world)
        state.startNewConversation()

        await testTypingBesideClaude(world)
        await testSpeakingUpInTheBackground(world)
        await testHereOrInTheBackground(world)
        await testPointingWithTheSwitchOn(world)
        await testAnsweringLater(world)
        await testInstantBesideClaude(world)
        await testGoingOnInTheBackground(world)
        await testWhatIsToBeSeen(world)
        await testFilesAndTheRest(world)
        await testTeachingAndTheRest(world)
        await testFirstLook(world)

        await tidy(world)
        state.setWorksInBackground(false)
        (router.menuHooks, router.backgroundHooks) = (before.menus, before.background)
        router.capturer.pictureForTesting = before.picture
        router.input.recorder = before.recorder
        router.openingRecorder = before.opening
        AppLookup.override = lookup
        state.playListeningSound = before.listeningSound
        state.playAlertSound = before.alertSound
        state.pressOnceTimings = before.timings
        state.notifier.poster = before.poster
        state.notifier.chatVisibility = before.visibility
        waiting.timings = before.waitTimings
        waiting.hands = before.waitHands
        waiting.hasNews = false
        state.setVoiceLanguage(before.language)
        state.setDoesSimpleThingsInstantly(false)
        state.showPanel(focus: false)
    }

    // MARK: Helpers

    /// Idle, with the chat closed, nothing in it and nothing waited for, and the Mac as it was at first.
    private func tidy(_ world: Together14World) async {
        let state = world.state
        if state.phase != .idle { state.stop() }
        _ = await waitUntil(5) { state.phase == .idle }
        state.cancelVoice()
        _ = await waitUntil(5) { !state.instant.isRunning }
        _ = state.waiting.stopAll()
        state.draft = ""
        state.tray.clear()
        state.setHint(nil)
        state.hidePanel()
        state.instant.pill.hide()
        world.keeper.stop()
        world.forget()
    }

    private func begin(_ world: Together14World, _ words: String, _ steps: JSONValue) async -> Bool {
        let received = world.harness.received.count
        guard world.state.sendWithChatClosed(TestHarness.request(words, steps), mode: .act) else { return false }
        return await waitUntil(5) { world.harness.received.count > received }
    }

    /// The same, once Claude works in Notes.
    private func beginInNotes(_ world: Together14World, _ words: String, _ steps: [JSONValue]) async -> Bool {
        guard await begin(world, words, .array([["tool": "use_app", "args": ["app": "Notes"]]] + steps)) else { return false }
        return await waitUntil(5) { world.state.backgroundApp == "Notes" }
    }

    private func ended(_ world: Together14World) async -> Bool { await waitUntil(12) { world.state.phase == .idle } }

    private func press(_ world: Together14World, times: Int = 1) {
        for _ in 0..<times {
            world.state.hotKeyDown()
            world.state.hotKeyUp()
        }
    }

    private func beginSaying(_ words: String, _ world: Together14World) async -> Bool {
        let state = world.state
        press(world)
        guard await waitUntil(2, { state.voiceState == .listening }) else { return false }
        state.speech.rehearse(hearing: words)
        return true
    }

    private func finishSaying(_ world: Together14World) async -> Bool {
        let state = world.state
        await snooze(state.doublePressInterval + 0.05)
        if state.voiceState == .listening { press(world) }
        if state.voiceState == .finishing { state.speech.rehearse(hearing: nil, isFinal: true) }
        return await waitUntil(2) { state.voiceState == .off }
    }

    private func say(_ words: String, _ world: Together14World) async -> Bool {
        guard await beginSaying(words, world) else { return false }
        return await finishSaying(world)
    }

    // MARK: Talking, and the background

    /// The user has the keyboard all along: the chat gets it at once, and Claude goes on while they write.
    private func testTypingBesideClaude(_ world: Together14World) async {
        let (state, harness, panel) = (world.state, world.harness, world.harness.panel)
        await tidy(world)
        _ = await beginInNotes(world, "In the background, name the list", [["tool": "click", "args": world.at("Title")], ["sleep": 1.5], ["tool": "type_text", "args": ["text": " of 5"]],
                                                                          ["sleep": 2.5], ["tool": "screenshot"], ["say": "Named it"]])
        press(world, times: 2)
        check("while Claude works in the background, the shortcut gives the chat the keyboard at once", panel.isVisible && panel.isKey && state.typesWhileWorking,
              otherwise: "visible \(panel.isVisible), key \(panel.isKey), \(state.typesWhileWorking)")
        check("there, Esc stops Claude, and the chat says so", state.escapeStopsClaude && state.addingPlaceholder == "Add something…")
        state.editDraft("and the")
        var waited = false
        let isTyped = await waitUntil(6) {
            if state.claudeWaitsForUser { waited = true }
            return world.rig.node("Title").text == "List of 5"
        }
        check("and Claude's own keys go to Notes while the user writes in the chat", isTyped && !waited && panel.isKey && state.draft == "and the" && world.rig.events == 0 && state.phase == .working,
              otherwise: "“\(world.rig.node("Title").text ?? "")”, waited \(waited), “\(state.draft)”; \(harness.toolResults.last?.text.prefix(200) ?? "")")
        state.editDraft("and the date too")
        state.submitDraft()
        _ = await ended(world)
        check("what is sent goes to Claude in the same turn, with the tag a request has", harness.received.last == Prompts.addition(["and the date too"], background: false),
              otherwise: harness.received.last ?? "")

        // An app of Claude's pushes itself forward, which takes the keyboard from the chat.
        await tidy(world)
        _ = await beginInNotes(world, "In the background, wait", [["sleep": 4], ["say": "Waited"]])
        press(world, times: 2)
        state.editDraft("and the")
        world.rig.comesForward(BackgroundRig.notes)
        panel.releaseKeyboard()
        let hasLost = !panel.isKey
        let isBack = await waitUntil(2) { world.rig.front == BackgroundRig.pages && panel.isKey }
        check("whoever is writing in the chat goes on there once that app is behind again", hasLost && isBack && state.typesWhileWorking && state.draft == "and the", otherwise: "lost \(hasLost), \(world.rig.front.name), key \(panel.isKey), \(state.typesWhileWorking)")
        state.editDraft("")

        // Whoever only looks puts it away again, as while Claude has the screen.
        await tidy(world)
        _ = await beginInNotes(world, "In the background, wait", [["sleep": 6], ["say": "Waited"]])
        press(world, times: 2)
        let isOpen = panel.isKey
        await snooze(state.doublePressInterval + 0.1)
        press(world, times: 2)
        check("pressed again with nothing written, it puts the chat away, and Claude goes on", isOpen && !panel.isVisible && state.phase == .working && state.leavesScreenToUser)
        state.showPanel(focus: true)
        check("“Show Wingsuit” in the menu brings it with the keyboard, too", panel.isKey && state.typesWhileWorking && state.router.talk.floor.onlyLooks)

        // The user begins to talk, and thinks better of it.
        state.hidePanel()
        let talks = await beginSaying("umm", world)
        let ends = state.escapePressedElsewhere()
        check("Esc in their own app ends what they have just begun with Wingsuit, and leaves Claude at work", talks && ends && state.voiceState == .off && state.phase == .working,
              otherwise: "talked \(talks), \(state.voiceState), \(state.phase)")
        check("a second one is for the app", !state.escapePressedElsewhere() && state.phase == .working)

        // Claude gets the screen while the user writes: from then on it waits for them, as ever.
        await tidy(world)
        state.setAskLevel(.never)
        _ = await beginInNotes(world, "While I work, sort my notes", [["sleep": 1], ["tool": "bring_to_front", "args": ["why": "the notes have to be dragged"]], ["sleep": 6], ["say": "Sorted"]])
        press(world, times: 2)
        state.editDraft("but the")
        await snooze(3)
        let held = state.leavesScreenToUser && state.claudeWaitsForUser && world.rig.front == BackgroundRig.pages
        check("Claude doesn't take the screen from somebody who is writing to it", held && panel.isKey, otherwise: "\(state.leavesScreenToUser), waits \(state.claudeWaitsForUser), \(world.rig.front.name)")
        state.editDraft("")
        state.hidePanel()
        check("and does once they are done", await waitUntil(6) { !state.leavesScreenToUser && world.rig.front == BackgroundRig.notes })
        state.setAskLevel(.important)
    }

    /// Something said counts from the first word on, however far Claude has got.
    private func testSpeakingUpInTheBackground(_ world: Together14World) async {
        let (state, harness) = (world.state, world.harness)
        // A click whose control is still being looked for.
        await tidy(world)
        _ = await beginInNotes(world, "In the background, make a new note", [["then": [[["say": "Not a new one, then"]]]], ["sleep": 1], ["tool": "click", "args": world.at("New Note")], ["say": "Made it"]])
        await snooze(0.6)
        world.rig.app.set(pause: 0.3)
        world.rig.app.forget()
        _ = await waitUntil(4) { state.statusLine == "Clicking…" }
        let results = harness.toolResults.count
        let heard = await beginSaying("no, the other one", world)
        await snooze(2.5)
        let held = !world.rig.app.log.contains("AXPress New Note") && state.claudeWaitsForUser
        world.rig.app.set(pause: 0)
        _ = await finishSaying(world)
        _ = await ended(world)
        let result = harness.toolResults.dropFirst(results).first?.text ?? ""
        check("a button isn't pressed once the user speaks up, however far Claude has got with it", heard && held && !world.rig.app.log.contains("AXPress New Note")
              && result.hasPrefix(ToolRouter.userSpokeMidwayMessage) && harness.lastAssistantText == "Not a new one, then",
              otherwise: "heard \(heard), held \(held), \(world.rig.app.log); \(result.prefix(160)); \(harness.summary())")

        // The same for a menu item, and between two steps of a list.
        await tidy(world)
        _ = await beginInNotes(world, "In the background, make a new note", [["then": [[["say": "Not a new one, then"]]]], ["sleep": 0.5],
                                                                          ["tool": "do_actions", "args": ["actions": [["action": "wait", "seconds": 2], ["action": "choose_menu", "path": ["File", "New Note"]]]]], ["say": "Made it"]])
        let saysThatItWaits = await waitUntil(4) { state.statusLine == "Waiting a moment…" }
        _ = await say("no, not that", world)
        _ = await ended(world)
        let list = harness.toolResults.last { $0.tool == "do_actions" }?.text ?? ""
        check("nor is the rest of a list done, and Claude hears how far it got", world.rig.menus.chosen.isEmpty && list.contains("Did 1 of 2") && list.contains(ToolRouter.userSpokeMidway)
              && harness.lastAssistantText == "Not a new one, then", otherwise: "\(world.rig.menus.chosen), \(list.prefix(300))")
        check("while Claude waits there, the chat says so in the same words as on the screen", saysThatItWaits)

        // A text that goes out key by key ends with the words, not with the first sound.
        await tidy(world)
        let long = String(repeating: "abcdefghij ", count: 220)
        world.rig.node("Title").refuses = [.selectedText, .value]
        world.rig.onPosted = { [world] event in if event.type == .keyDown { world.rig.app.change { _ in world.rig.node("Title").text = world.rig.sentText() } } }
        _ = await beginInNotes(world, "In the background, write it all down", [["then": [[["say": "Stopped there"]]]], ["tool": "click", "args": world.at("Title")],
                                                                            ["tool": "type_text", "args": ["text": .string(long)]], ["say": "Wrote it"]])
        _ = await waitUntil(6) { world.rig.posted.count > 60 }
        _ = await beginSaying("that is", world)
        let during = world.rig.posted.count
        await snooze(0.6)
        let wentOn = world.rig.posted.count > during + 20
        state.speech.rehearse(hearing: "that is enough")
        _ = await finishSaying(world)
        _ = await ended(world)
        let typed = harness.toolResults.last { $0.tool == "type_text" }?.text ?? ""
        check("keys for one app alone go on while the user talks, and end once Claude has their words", wentOn && world.rig.sentText().count < long.count && typed.contains("Typing ended after")
              && typed.contains(ToolRouter.userSpokeMidway) && harness.lastAssistantText == "Stopped there", otherwise: "went on \(wentOn), \(world.rig.sentText().count) of \(long.count); \(typed.prefix(200))")
        world.rig.onPosted = { _ in }
    }

    /// What is said while Claude works can change where it does it.
    private func testHereOrInTheBackground(_ world: Together14World) async {
        let (state, harness) = (world.state, world.harness)
        for (words, asks) in [("do it here instead", false), ("and the other notes too", true)] {
            await tidy(world)
            _ = await beginInNotes(world, "In the background, sort my notes", [
                ["then": [[["tool": "bring_to_front", "args": ["why": "the user wants to see it", "user_agreed": true]], ["sleep": 1.5], ["say": "Here"]]]], ["sleep": 2.5], ["tool": "screenshot"], ["say": "Sorted"]])
            _ = await say(words, world)
            let asked = await waitUntil(6) { state.approval != nil || !state.leavesScreenToUser } && state.approval != nil
            if asked { state.resolveApproval(.denied) }
            if !asks { _ = await waitUntil(2) { world.rig.front == BackgroundRig.notes } }
            check(asks ? "with other words it still has to ask, as the request itself asked for the background" : "after “\(words)”, Claude has the screen without a question",
                  asked == asks && (world.rig.front == BackgroundRig.notes) != asks && state.leavesScreenToUser == asks, otherwise: "asked \(asked), \(world.rig.front.name); \(harness.summary())")
            _ = await ended(world)
        }

        // The other way round: begun in front.
        await tidy(world)
        _ = await begin(world, "Sort my notes", [
            ["then": [[["tool": "click", "args": ["x": 300, "y": 40], "echo": true], ["tool": "use_app", "args": ["app": "Notes"]], ["sleep": 0.6], ["say": "Sorted"]]]],
            ["tool": "open_app", "args": ["name": "Notes"]], ["sleep": 2.5], ["tool": "screenshot"], ["say": "Sorted in front"]])
        let began = await waitUntil(5) { world.rig.front == BackgroundRig.notes && !state.leavesScreenToUser && state.overlay.model.showsControlGlow }
        _ = await say("do that in the background, please", world)
        let isTheirs = await waitUntil(3) { state.leavesScreenToUser && !state.overlay.model.showsControlGlow && state.backgroundPill.isShowing }
        check("“in the background, please” gives the user their screen back from that moment on: no glow, and the pill says where Claude is", began && isTheirs,
              otherwise: "began \(began), \(state.leavesScreenToUser)")
        let isBack = await waitUntil(6) { state.backgroundApp == "Notes" && world.rig.front == BackgroundRig.pages }
        _ = await ended(world)
        let refused = harness.toolResults.last { $0.tool == "click" }?.text ?? ""
        check("Claude does nothing more on the screen, and the app they were in comes back in front", isBack && world.rig.events == 0 && refused == BackgroundWording.wantsBackground,
              otherwise: "back \(isBack), \(world.rig.front.name), \(refused.prefix(120)); \(harness.summary())")

        // Claude asks something first, and the answer says nothing about where.
        await tidy(world)
        _ = await begin(world, "In the background, write to Anna", [["say": "What should I say?"]])
        _ = await ended(world)
        _ = await begin(world, "That I’m late", [["sleep": 0.8], ["say": "Told her"]])
        let isTheirsStill = state.leavesScreenToUser && !state.overlay.model.showsControlGlow
        _ = await ended(world)
        _ = await begin(world, "Now sort my notes", [["sleep": 0.5], ["say": "Sorted"]])
        check("the answer to what Claude asked goes on in the background, as the request was to, and what comes after that is a request of its own",
              isTheirsStill && !state.leavesScreenToUser, otherwise: "\(isTheirsStill), \(state.leavesScreenToUser)")
        _ = await ended(world)
        await testQuestionLeftOpen(world)

        // Whether the next request goes on where the last one was done, as “eggs too” does, only Claude knows. Until it goes back
        // there, that is a request like any other, and nobody is told that they have the screen to themselves.
        func looksLikeAnyOther() -> Bool { !state.leavesScreenToUser && state.overlay.model.showsControlGlow && !state.backgroundPill.isShowing }
        func isBeside() -> Bool { state.leavesScreenToUser && !state.overlay.model.showsControlGlow && state.backgroundPill.isShowing }
        await tidy(world)
        _ = await beginInNotes(world, "In the background, add milk", [["say": "Added"]])
        _ = await ended(world)
        let wasLeft = world.router.background.windowWasLeft
        _ = await begin(world, "Eggs too", [["sleep": 0.8], ["tool": "use_app", "args": ["app": "Notes"]], ["sleep": 0.8], ["say": "Added"]])
        let startsLikeAny = looksLikeAnyOther()
        let goesBack = await waitUntil(4) { state.backgroundApp == "Notes" && isBeside() }
        check("the request after one in the background glows like any other, until Claude goes back there", wasLeft && startsLikeAny && goesBack, otherwise: "\(wasLeft), \(startsLikeAny), \(goesBack); \(harness.summary())")
        _ = await ended(world)
        _ = await begin(world, "Sort my mail", [["then": [[["sleep": 0.5], ["say": "Sorted"]]]], ["sleep": 2.5], ["tool": "screenshot"], ["say": "Sorted"]])
        let startsLikeAnyOther = looksLikeAnyOther()
        _ = await say("in the background, please", world)
        let keepsOff = await waitUntil(2) { isBeside() }
        check("asked for the background before it has done anything, Claude keeps off the screen from then on", startsLikeAnyOther && keepsOff, otherwise: "\(startsLikeAnyOther), \(state.leavesScreenToUser)")
        _ = await ended(world)

        // A no to the question about the screen counts until the user says otherwise.
        await tidy(world)
        _ = await beginInNotes(world, "In the background, sort my notes", [
            ["then": [[["tool": "bring_to_front", "args": ["why": "they have to be dragged"]], ["sleep": 0.5], ["say": "Dragged"]]]],
            ["tool": "bring_to_front", "args": ["why": "they have to be dragged"], "echo": true], ["sleep": 2.5], ["tool": "screenshot"], ["say": "Left it"]])
        _ = await waitUntil(5) { state.approval != nil }
        let opened = harness.panel.isVisible
        _ = await say("no", world)
        let closed = await waitUntil(2) { !harness.panel.isVisible }
        check("the question opens a closed chat, a spoken no answers it, and the chat goes again", opened && closed && state.leavesScreenToUser, otherwise: "opened \(opened), closed \(closed)")
        _ = await say("okay then, drag them", world)
        let asksAgain = await waitUntil(6) { state.approval != nil }
        _ = await waitUntil(2) { state.approvalCanBeAllowed }
        _ = await say("yes", world)
        let hasScreen = await waitUntil(4) { world.rig.front == BackgroundRig.notes }
        check("once they have said more, Claude may ask again, and a spoken yes lets it have the screen", asksAgain && hasScreen && state.approval == nil,
              otherwise: "asked again \(asksAgain), \(world.rig.front.name); \(harness.summary())")
        _ = await ended(world)
    }

    /// What is made again with a button, and what goes on by itself, is no answer to what Claude has just asked.
    private func testQuestionLeftOpen(_ world: Together14World) async {
        let (state, waiting) = (world.state, world.state.waiting)
        func asks(_ question: String = "What should I say?") async {
            await tidy(world)
            state.startNewConversation()
            _ = await waitUntil(5) { state.items.isEmpty }
            _ = await begin(world, "In the background, write to Anna", [["say": .string(question)]])
            _ = await ended(world)
        }
        let board = TestHarness.request("Open my board", [["sleep": 0.8], ["say": "Open"]])
        await asks()
        guard case .added(let saved) = state.savedRequests.add(name: "Board", text: board, mode: AssistMode.act.rawValue) else { return _ = check("a request can be saved", false) }
        state.runSavedRequest(saved)
        _ = await waitUntil(5) { state.phase == .working }
        check("a saved request isn't done in the background because of what Claude has asked about another", state.router.background.wish == .none && !state.leavesScreenToUser, otherwise: "\(state.router.background.wish)")
        _ = await ended(world)
        state.savedRequests.remove(id: saved.id)
        await asks()
        guard let entry = state.history.entries.first(where: { $0.text.contains("Open my board") }) else { return _ = check("the history has it", false) }
        state.doAgain(entry)
        _ = await waitUntil(5) { state.phase == .working }
        check("nor is Do Again", state.router.background.wish == .none, otherwise: "\(state.router.background.wish)")
        _ = await ended(world)

        // A timer goes on by itself in between.
        waiting.timings.notice = 0.3
        waiting.hands = { .away }
        for wantsFolder in [false, true] {
            await asks(wantsFolder ? "I need that folder. [choose folder: ~/Desk]" : "What should I say?")
            func folderRows() -> Int { state.items.filter { if case .chooseFolder = $0.kind { return true } else { return false } }.count }
            let received = world.harness.received.count, words = state.lastWords
            guard let order = try? TimerOrder(ToolArguments(["seconds": 1, "name": "Oven", "say": "Now.", "then": "Next thing FAKE:[{\"sleep\":0.8},{\"say\":\"Went on.\"}]"]), now: Date(), calendar: .current) else {
                check("a timer can be set", false)
                return
            }
            _ = try? waiting.setTimer(order)
            _ = await waitUntil(5) { world.harness.received.count > received }
            let isItsOwn = state.router.background.wish == .none
            _ = await ended(world)
            check("nor is what comes after a timer", isItsOwn, otherwise: "\(state.router.background.wish)")
            if wantsFolder {
                check("the folder Claude asked for before that can still be chosen", folderRows() == 1 && state.lastWords == words, otherwise: "\(folderRows()) rows, “\(state.lastWords.text.prefix(60))”")
                let wentOn = state.goOn(withFolder: "Desk", mode: .act)
                check("and Claude goes on where the user wanted that", wentOn && state.router.background.wish == .asked, otherwise: "\(wentOn), \(state.router.background.wish)")
            } else {
                let isOpen = state.claudeAwaitsAnswer
                _ = await begin(world, "That I’m late", [["sleep": 0.8], ["say": "Told her"]])
                check("what Claude asked before that is still open, and the answer goes where that was to be done", isOpen && state.router.background.wish == .asked, otherwise: "open \(isOpen), \(state.router.background.wish)")
            }
            _ = await ended(world)
        }
        await tidy(world)
    }

    /// “Work in the background when possible” isn't about what the user points at: that is done where they see it.
    private func testPointingWithTheSwitchOn(_ world: Together14World) async {
        let (state, harness) = (world.state, world.harness)
        let click: JSONValue = ["tool": "click", "args": ["x": 300, "y": 200, "label": "Archiving it"]]
        state.setWorksInBackground(true)
        defer { state.setWorksInBackground(false) }
        await tidy(world)
        _ = await begin(world, "Archive this email.", [["tool": "screenshot"], ["sleep": 0.6], click, ["sleep": 0.8], ["say": "Archived"]])
        let isTheirs = state.leavesScreenToUser && !state.overlay.model.showsControlGlow
        let begins = await waitUntil(4) { !state.leavesScreenToUser && state.overlay.model.showsControlGlow }
        _ = await ended(world)
        check("with the switch on, “archive this” is done where the user sees it, and the screen glows once Claude begins", isTheirs && begins && world.rig.events > 0 && harness.toolResults.last?.isError == false,
              otherwise: "theirs \(isTheirs), begins \(begins), \(world.rig.events) events, \(harness.toolResults.last?.text.prefix(200) ?? "")")
        await tidy(world)
        _ = await begin(world, "Add milk to my list", [["tool": "screenshot"], click, ["say": "Hm"]])
        _ = await ended(world)
        check("anything else isn't, unless Claude says that it was meant so", world.rig.events == 0 && harness.toolResults.last?.text.contains(BackgroundWording.prefersBackground) == true, otherwise: harness.toolResults.last?.text ?? "")
        // Everyday words that are about nothing on the screen, and “this” for what is attached.
        for words in ["Add this to my shopping list: milk", "Write in my notes that I’m off this Friday", "Tell Bob I’ll be here until five", "Print this. (attached)"] {
            await tidy(world)
            if words.hasSuffix("(attached)") {
                var list = Attachment(kind: .textFile, name: "List.txt")
                list.text = "Milk"
                state.showPanel(focus: false)
                _ = state.tray.add(list)
            }
            _ = await begin(world, words, [["tool": "screenshot"], click, ["say": "Hm"]])
            _ = await ended(world)
            check("nor is “\(words)”", world.rig.events == 0 && harness.toolResults.last?.text.contains(BackgroundWording.prefersBackground) == true, otherwise: "\(world.rig.events) events, \(harness.toolResults.last?.text ?? "")")
        }
        // They are in the only window of an app: it is taken for what they say about that app, and for nothing else.
        let known = state.instant.catalog.apps.apps, notes = BackgroundRig.notes
        state.instant.catalog.use(known + [InstantApp(bundleID: notes.bundleID ?? "", name: notes.name)])
        // Claude is only told of the app along with a picture of the screen.
        state.sendsFirstLook = true
        defer {
            state.instant.catalog.use(known)
            state.sendsFirstLook = false
        }
        // With the third, Claude isn't told of the app: that the words name it is all there is to go by.
        for (words, isAbout, isTold) in [("Add milk to my notes", true, true), ("Search the web for flights to Rome", false, false), ("Search the web for flights to Rome, and put them in my notes", true, false)] {
            await tidy(world)
            world.router.background.forgetConversation(isNew: true)
            world.rig.front = notes
            world.rig.app.change { $0.remove($0.children[1]) }
            // Written small, the name is none in what the stand-in for Claude is told to do.
            _ = await begin(world, words, [["tool": "use_app", "args": ["app": "notes"]], ["say": "Hm"]])
            _ = await ended(world)
            let used = harness.toolResults.last { $0.tool == "use_app" }?.text ?? ""
            let wasTold = harness.receivedBlocks.last?.last?["text"]?.stringValue?.contains("[in front: Notes]") == true
            check((isAbout ? "in the app the request names, Claude goes on in front of them" : "their window stays theirs for what has nothing to do with it") + (isTold ? "" : ", without having been told of it"),
                  wasTold == isTold && (isAbout ? used.hasPrefix(BackgroundWording.isHereWithThem("Notes")) : used == BackgroundWording.userIsInOnly("Notes")), otherwise: "told \(wasTold): \(used.prefix(200))")
        }
    }

    /// Claude's question from a saved request, say, takes its answer in the mode of that. With the chat closed nothing shows that, so it does only for as
    /// long as a question waits anywhere.
    private func testAnsweringLater(_ world: Together14World) async {
        let (state, harness) = (world.state, world.harness)
        let mode = state.mode
        state.mode = .guide
        defer {
            state.mode = mode
            state.secondsAhead = 0
        }
        for (later, tag) in [(0.0, "do"), (AppState.secondsToAnswerClaude + 5, "show")] {
            await tidy(world)
            _ = await begin(world, "Save it", [["say": "It’s saved. Should I send it to Sam too?"]])
            _ = await ended(world)
            state.hidePanel()
            state.secondsAhead = later
            let received = harness.received.count
            _ = await say("how do I delete the photos from May", world)
            _ = await waitUntil(5) { harness.received.count > received }
            check("said with the chat closed \(Int(later)) s after Claude's question, words go in \(tag) mode", harness.received.count == received + 1 && harness.received.last?.hasPrefix("[mode: \(tag)]") == true,
                  otherwise: "\(harness.received.count - received), \(harness.received.last?.prefix(40) ?? "")")
            state.secondsAhead = 0
            _ = await ended(world)
        }
        await tidy(world)
        _ = await begin(world, "Save it", [["say": "It’s saved. Should I send it to Sam too?"]])
        _ = await ended(world)
        state.showPanel(focus: false)
        state.secondsAhead = AppState.secondsToAnswerClaude + 120
        check("under the question, the switch still shows the mode it goes in", state.chatMode == .act && state.mode == .guide && state.spokenMode == .act)
        state.hidePanel()
        check("which is over once the chat is closed", state.spokenMode == .guide)
        state.secondsAhead = 0
        await tidy(world)
    }

    // MARK: Done instantly, and the background

    private func testInstantBesideClaude(_ world: Together14World) async {
        let (state, harness, browser) = (world.state, world.harness, BackgroundRig.browser)
        world.hands.openingTakes = 0
        await tidy(world)
        _ = await beginInNotes(world, "In the background, sort my notes", [["sleep": 1], ["tool": "click", "args": world.at("New Note")], ["sleep": 9], ["say": "Sorted"]])
        _ = await waitUntil(4) { world.rig.app.log.contains("AXPress New Note") }
        _ = await beginSaying("open Big Browser", world)
        let quiet = state.quietForWhatIsSaid()
        _ = await finishSaying(world)
        check("a simple command is over as soon as it is said, also beside Claude", quiet.map { $0.seconds < 1.5 } == true, otherwise: "\(quiet.map { "\($0.seconds) s" } ?? "as for any other words")")
        _ = await waitUntil(3) { !world.lines.isEmpty }
        check("“open Big Browser” while Claude works in Notes is for the user, who has the screen: it's done at once", world.hands.done == ["open Big Browser"] && world.additions.isEmpty
              && world.lines.first?.hasSuffix("Big Browser.") == true && state.phase == .working, otherwise: "\(world.hands.done), \(world.lines), \(world.additions)")
        check("its pill has the place at the top of the screen to itself", state.instant.pill.isShowing && state.backgroundPill.model.isAside && state.backgroundPill.isShowing)
        // The app takes its time to come, right after something Claude did.
        world.rig.running.append(browser)
        world.rig.launched[browser.processID] = 0.3
        world.keeper.acting(in: BackgroundRig.notes.processID)
        await snooze(1)
        world.keeper.acting(in: BackgroundRig.notes.processID)
        world.rig.comesForward(browser)
        await snooze(0.6)
        check("and what the user asked for stays in front, although Claude is at work beside it", world.rig.front == browser && world.rig.givenFront.isEmpty && world.keeper.usersApp == browser,
              otherwise: "\(world.rig.front.name), \(world.rig.givenFront)")
        check("the background pill comes back", await waitUntil(6) { !state.backgroundPill.model.isAside } && state.backgroundPill.isShowing)

        // What may be about Claude's work is Claude's.
        for words in ["scroll down", "close the window", "go back"] {
            await tidy(world)
            _ = await beginInNotes(world, "In the background, sort my notes", [["then": [[["say": "Heard it"]]]], ["sleep": 2.5], ["tool": "screenshot"], ["say": "Sorted"]])
            _ = await beginSaying(words, world)
            let quiet = state.quietForWhatIsSaid()
            _ = await finishSaying(world)
            _ = await ended(world)
            check("“\(words)” goes to Claude, and may go on for as long as other words", world.additions == [words] && world.hands.done.isEmpty && quiet == nil, otherwise: "\(world.additions), \(world.hands.done), \(quiet?.seconds ?? 0) s")
        }
        // Asked for in the background, with nothing going on.
        await tidy(world)
        let received = harness.received.count
        _ = state.sendWithChatClosed("search for cats in the background", mode: .act)
        _ = await waitUntil(5) { harness.received.count > received }
        check("a search asked for in the background isn't done in front", world.hands.done.isEmpty && harness.received.last?.hasSuffix("search for cats in the background") == true, otherwise: "\(world.hands.done)")
        _ = await ended(world)
        // With the switch on, “open …” is still meant to be seen.
        await tidy(world)
        state.setWorksInBackground(true)
        _ = state.sendWithChatClosed("open Big Browser", mode: .act)
        check("with the switch on, a plain “open Big Browser” is done at once, in front", await waitUntil(3) { world.hands.done == ["open Big Browser"] }, otherwise: "\(world.hands.done)")
        state.setWorksInBackground(false)
    }

    // MARK: Waiting, and the background

    private func testGoingOnInTheBackground(_ world: Together14World) async {
        let (state, harness, waiting) = (world.state, world.harness, world.state.waiting)
        waiting.timings.notice = 0.3
        for isOn in [true, false] {
            await tidy(world)
            state.setWorksInBackground(isOn)
            // At work all along.
            waiting.hands = { Hands(sinceKey: 0.2, sinceClick: 5) }
            guard let order = try? TimerOrder(ToolArguments(["seconds": 1, "name": "Oven", "say": "Now.", "then": "Next thing FAKE:[{\"say\":\"Went on.\"}]"]), now: Date(), calendar: .current) else {
                check("a timer can be set", false)
                return
            }
            _ = try? waiting.setTimer(order)
            let received = harness.received.count
            let wentOn = await waitUntil(5) { harness.received.count > received }
            check(isOn ? "in the background, what comes next doesn't wait for the user's hands" : "on the screen, it does", wentOn == isOn, otherwise: "\(waiting.waits.count) waiting; \(harness.summary())")
            if isOn { check("and keeps off the screen", harness.received.last?.contains("[background: on]") == true && !state.overlay.model.showsControlGlow) }
            _ = await ended(world)
        }
        // By then they are at work in the very app it is about, in its only window: they didn't ask from there, so that stays theirs.
        await tidy(world)
        state.setWorksInBackground(true)
        world.rig.front = BackgroundRig.notes
        world.rig.app.change { $0.remove($0.children[1]) }
        waiting.hands = { Hands(sinceKey: 0.2, sinceClick: 5) }
        let next = "Next thing FAKE:[{\"tool\":\"use_app\",\"args\":{\"app\":\"Notes\"}},{\"say\":\"Went on.\"}]"
        if let order = try? TimerOrder(ToolArguments(["seconds": 1, "name": "Oven", "say": "Now.", "then": .string(next)]), now: Date(), calendar: .current) { _ = try? waiting.setTimer(order) }
        let before = harness.received.count
        let came = await waitUntil(5) { harness.received.count > before }
        let isOver = await ended(world)
        let used = harness.toolResults.last { $0.tool == "use_app" }?.text ?? ""
        check("what comes by itself doesn't take the window the user is at work in by then", came && isOver && used == BackgroundWording.userIsInOnly("Notes"), otherwise: "came \(came), \(used.prefix(160))")
        // They are typing in one of Wingsuit's own windows, which any request takes the keyboard from.
        await tidy(world)
        state.setWorksInBackground(true)
        let keyboardIsOurs = waiting.keyboardIsOurs
        waiting.keyboardIsOurs = { true }
        state.showPanel(focus: true)
        state.draft = "Write to Anna that I"
        waiting.hands = { Hands(sinceKey: 0.2, sinceClick: 5, sinceTypingInChat: 0.2) }
        if let order = try? TimerOrder(ToolArguments(["seconds": 1, "name": "Oven", "say": "Now.", "then": "Next thing FAKE:[{\"say\":\"Went on.\"}]"]), now: Date(), calendar: .current) { _ = try? waiting.setTimer(order) }
        let received = harness.received.count
        _ = await waitUntil(4) { waiting.waits.first?.happenedAt != nil }
        await snooze(1.5)
        let waits = harness.received.count == received && harness.panel.isKey && harness.panel.window.allowsKeyStatus
        waiting.hands = { .away }
        let goesOn = await waitUntil(4) { harness.received.count > received }
        check("nobody who is typing in Wingsuit loses the keyboard to it, and it goes on once they rest", waits && goesOn, otherwise: "waited \(waits), went on \(goesOn), key \(harness.panel.isKey)")
        waiting.keyboardIsOurs = keyboardIsOurs
        _ = await ended(world)
        waiting.hands = { .away }
        await tidy(world)
        state.setWorksInBackground(false)
    }

    /// With the screen the user's, what Claude opens for them to see waits for a pause in their typing.
    private func testWhatIsToBeSeen(_ world: Together14World) async {
        let state = world.state
        await tidy(world)
        state.setWorksInBackground(true)
        _ = await begin(world, "Show me my notes", [["sleep": 0.8], ["tool": "open_app", "args": ["name": "Notes"]], ["sleep": 0.5], ["say": "There they are"]])
        let typing = Task { @MainActor in
            for _ in 0..<30 where !Task.isCancelled {
                world.keeper.moves.note(key: true)
                await snooze(0.1)
            }
        }
        let told = await waitUntil(2.5) { state.needsScreen }
        let held = world.opened.isEmpty && state.workingLine == BackgroundWording.needsScreen + "…"
        await typing.value
        let came = await waitUntil(4) { world.opened == [.app("Notes")] }
        check("what Claude opens for the user to see doesn't come up in the middle of a word: it says so, and waits", told && held && came, otherwise: "told \(told), held \(held), opened \(world.opened)")
        _ = await ended(world)
        await tidy(world)
        _ = await begin(world, "Show me my notes", [["tool": "open_app", "args": ["name": "Notes"]], ["sleep": 0.3], ["say": "There they are"]])
        let since = Date()
        let isQuick = await waitUntil(3) { world.opened == [.app("Notes")] }
        check("with nobody typing, it comes at once", isQuick && Date().timeIntervalSince(since) < 1 && !state.needsScreen)
        _ = await ended(world)
        state.setWorksInBackground(false)
    }

    // MARK: Files, and the rest

    /// Working in the folders the user chose, beside talking, the background and instant commands. The files are made up.
    private func testFilesAndTheRest(_ world: Together14World) async {
        let (state, harness, files) = (world.state, world.harness, world.state.files)
        let home = files.folders.hooks.home, manager = FileManager.default
        guard home.hasPrefix(FolderFinder.realPath(root.path) ?? "?") else {
            check("the test has a home folder of its own", false, home)
            return
        }
        func names(_ folder: String) -> [String] { ((try? manager.contentsOfDirectory(atPath: home + "/" + folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        func fill() {
            try? manager.removeItem(atPath: home + "/Together")
            try? manager.createDirectory(atPath: home + "/Together", withIntermediateDirectories: true)
            for number in 0..<8 { manager.createFile(atPath: home + "/Together/\(number).txt", contents: Data("\(number)".utf8)) }
        }
        func move(_ numbers: Range<Int>, to folder: String) -> JSONValue {
            ["tool": "change_files", "args": ["summary": "Sort them", "folder": "Together", "changes": [["do": "move", "from": .array(numbers.map { .string("\($0).txt") }), "to": .string(folder)]]]]
        }
        fill()
        guard files.folders.add(URL(fileURLWithPath: home + "/Together", isDirectory: true)) else {
            check("a folder can be chosen", false, files.folders.problem ?? "")
            return
        }
        defer {
            files.beforeEachStep = nil
            for folder in files.folders.folders where folder.label == "Together" { files.folders.remove(folder.id) }
            files.forgetChanges()
        }

        // The user speaks up in the middle of a long list.
        await tidy(world)
        let isAtThird = Locked(false)
        let goOn = DispatchSemaphore(value: 0)
        files.beforeEachStep = { index in
            guard index == 3 else { return }
            isAtThird.withValue { $0 = true }
            _ = goOn.wait(timeout: .now() + 10)
        }
        _ = await begin(world, "Sort them", [["then": [[["say": "Left the rest"]]]], move(0..<8, to: "In"), ["say": "Sorted"]])
        _ = await waitUntil(8) { isAtThird.withValue { $0 } }
        let speaks = await beginSaying("only the first ones", world)
        await snooze(0.1)
        goOn.signal()
        await snooze(0.4)
        check("while the user is saying something, no more files are moved than the one under way, and the chat says that Claude waits",
              speaks && names("Together/In").count == 3 && state.workingLine == AppState.waitingForYouLine, otherwise: "\(names("Together/In").count) moved, “\(state.workingLine)”")
        let heard = await finishSaying(world)
        _ = await ended(world)
        files.beforeEachStep = nil
        let result = harness.toolResults.last { $0.tool == "change_files" }
        let moved = names("Together/In").count
        check("a list of changes to files ends there once they have said it, and Claude hears both", heard && moved == 3 && result?.isError == false
              && result?.text.contains("It ended after 4 of 9 changes") == true && result?.text.contains(ToolRouter.userSpokeMidway) == true && harness.lastAssistantText == "Left the rest",
              otherwise: "heard \(heard), \(moved) moved; \(result?.text.prefix(300) ?? "")")
        check("what was done shows in the chat, and can be undone", world.rows.contains { if case .fileChange(let line) = $0.kind { return line.canUndo && line.text.hasSuffix("then stopped") } else { return false } },
              otherwise: harness.summary())

        // What was done right here since is what “undo that” is about first, and then the files again.
        let asked = harness.received.count, level = world.hands.sound?.level ?? 0
        world.hands.usersWork = UsersWork()
        _ = state.sendWithChatClosed("volume 30", mode: .act)
        _ = await waitUntil(3) { !state.instant.isRunning }
        _ = state.sendWithChatClosed("undo that", mode: .act)
        _ = await waitUntil(3) { !state.instant.isRunning && world.hands.done.count > 1 }
        check("“undo that” after “volume 30” puts the volume back, and leaves the files alone", world.hands.done == ["volume 30", "volume \(Int((level * 100).rounded()))"] && harness.received.count == asked && !files.undoable.isEmpty,
              otherwise: "\(world.hands.done), \(harness.received.count - asked) sent")
        world.hands.forget()

        // “Undo”, right after that, isn't about the text in the app in front.
        let received = harness.received.count
        _ = state.sendWithChatClosed("undo", mode: .act)
        _ = await waitUntil(5) { harness.received.count > received }
        check("“undo” goes to Claude then, which can take the change back", harness.received.count == received + 1 && world.hands.done.isEmpty, otherwise: "\(world.hands.done)")
        _ = await ended(world)
        // The chat still offers to take it back much later, and “undo that” means the same.
        state.secondsAhead = 1000
        _ = state.sendWithChatClosed("undo that", mode: .act)
        _ = await waitUntil(5) { harness.received.count > received + 1 }
        check("“undo that” does for as long as the chat offers it", harness.received.count == received + 2 && world.hands.done.isEmpty && !files.undoable.isEmpty, otherwise: "\(world.hands.done), \(files.undoable.count) to undo")
        _ = await ended(world)
        _ = state.sendWithChatClosed("undo", mode: .act)
        _ = await waitUntil(3) { !world.hands.done.isEmpty }
        check("“undo” alone is about what the user is writing by then", world.hands.done.count == 1 && harness.received.count == received + 2, otherwise: "\(world.hands.done)")
        _ = state.sendWithChatClosed("undo that", mode: .act)
        _ = await waitUntil(3) { world.hands.done.count > 1 }
        check("and so is “undo that” once something was undone there", world.hands.done.count == 2 && harness.received.count == received + 2, otherwise: "\(world.hands.done)")
        state.secondsAhead = 0

        // Said while a change that was stopped is still ending, it is about that one, though the chat has nothing to take back yet.
        fill()
        await tidy(world)
        files.forgetChanges()
        let isHeld = Locked(false)
        files.beforeEachStep = { index in
            guard index == 1 else { return }
            isHeld.withValue { $0 = true }
            _ = goOn.wait(timeout: .now() + 30)
        }
        _ = await begin(world, "Sort them", [move(0..<4, to: "Held"), ["say": "Sorted"]])
        _ = await waitUntil(8) { isHeld.withValue { $0 } }
        state.stop()
        _ = await waitUntil(10) { state.phase == .idle }
        let (sent, undone) = (harness.received.count, world.hands.done.count)
        for (number, words) in ["undo", "undo that"].enumerated() {
            state.secondsAhead = number == 0 ? 0 : 1000    // Claude’s last reply is long ago
            _ = state.sendWithChatClosed(words, mode: .act)
            _ = await waitUntil(5) { harness.received.count > sent + number || world.hands.done.count > undone }
            check("“\(words)” goes to Claude while a change that was stopped is still ending", harness.received.count == sent + number + 1 && world.hands.done.count == undone && files.isWorking,
                  otherwise: "\(harness.received.count - sent) sent, \(world.hands.done), \(files.isWorking)")
            _ = await ended(world)
        }
        state.secondsAhead = 0
        goOn.signal()
        files.beforeEachStep = nil
        _ = await waitUntil(5) { !files.isWorking }

        // In the background: neither the screen nor an app's window is needed.
        fill()
        await tidy(world)
        let results = harness.toolResults.count
        _ = await begin(world, "In the background, sort them", [["sleep": 1], move(0..<2, to: "A"), ["tool": "use_app", "args": ["app": "Notes"]], move(2..<4, to: "B"), ["tool": "click", "args": world.at("New Note")],
                                                                ["sleep": 0.5], ["say": "Sorted"]])
        press(world, times: 2)
        state.editDraft("and the")
        let isDone = await waitUntil(8) { names("Together/B").count == 2 }
        let keepsScreen = state.leavesScreenToUser && !state.overlay.model.showsControlGlow && state.phase == .working
        let placed = await waitUntil(4) { world.rig.app.log.contains("AXPress New Note") }
        check("files are worked with in the background without going to a window first, and while the user writes in the chat", isDone && names("Together/A").count == 2 && keepsScreen,
              otherwise: "\(names("Together")), \(harness.toolResults.suffix(3).map { $0.text.prefix(120) })")
        check("in the middle of work in a window, too, which goes on there", placed && !harness.toolResults.dropFirst(results).contains { $0.isError }, otherwise: harness.summary())
        state.editDraft("")
        _ = await ended(world)

        // The question with the list, answered out loud, with the chat closed.
        fill()
        await tidy(world)
        state.setAskLevel(.changes)
        _ = await begin(world, "While I work, sort them", [move(0..<3, to: "Asked"), ["sleep": 1], ["say": "Sorted"]])
        let asks = await waitUntil(6) { state.approval?.files != nil && state.approvalCanBeAllowed }
        let opened = harness.panel.isVisible, hadNothing = names("Together/Asked").isEmpty
        _ = await say("yes", world)
        let sorted = await waitUntil(4) { names("Together/Asked").count == 3 }
        check("the question about files can be answered with a spoken yes, and the chat goes again", asks && opened && hadNothing && sorted && !harness.panel.isVisible,
              otherwise: "asked \(asks), opened \(opened), sorted \(sorted), visible \(harness.panel.isVisible)")
        _ = await ended(world)

        // They allow it, and think of something else in the same breath.
        await tidy(world)
        _ = await begin(world, "Write my list into a file", [["then": [[["say": "Left it"]]]], ["tool": "new_file", "args": ["path": "Together/List.txt", "text": "Eggs"]], ["say": "Made it"]])
        let asksFirst = await waitUntil(6) { state.approval != nil && state.approvalCanBeAllowed }
        state.answerApproval(true, event: nil)
        let speaksUp = await beginSaying("wait, not in that folder", world)
        await snooze(0.4)
        _ = await finishSaying(world)
        _ = await ended(world)
        let whyNot = harness.toolResults.last { $0.tool == "new_file" }?.text ?? ""
        check("what they have just allowed isn't done once they say something more, and Claude hears both", asksFirst && speaksUp && !names("Together").contains("List.txt") && whyNot.hasPrefix(ToolRouter.userSpokeMidwayMessage)
              && harness.lastAssistantText == "Left it", otherwise: "asked \(asksFirst), \(names("Together")), \(whyNot.prefix(200)); \(harness.summary())")
        state.setAskLevel(.important)

        // A folder chosen for a request that was for the background: Claude goes on there.
        await tidy(world)
        _ = await begin(world, "In the background, tidy my desk", [["say": "I need that folder. [choose folder: ~/Desk]"]])
        _ = await ended(world)
        let wentOn = state.goOn(withFolder: "Together", mode: .act)
        check("once the user has chosen the folder, Claude goes on in the background, as asked", wentOn && state.leavesScreenToUser && !state.overlay.model.showsControlGlow)
        _ = await ended(world)
        try? manager.removeItem(atPath: home + "/Together")
    }

    // MARK: Teaching, and the rest

    /// While the user shows Wingsuit a task, whatever else is going on makes way or waits: nothing of it gets into the task, and
    /// nothing of it is lost. Afterwards the task runs like any other request.
    private func testTeachingAndTheRest(_ world: Together14World) async {
        let (state, harness, teaching, waiting) = (world.state, world.harness, world.state.teaching, world.state.waiting)
        let switches = world.router.background.switches
        let mac = StandInMac()
        let before = (senses: teaching.watcher.senses, lookup: AppLookup.override, stays: switches.staysOnFor)
        func teach() async -> Bool {
            AppLookup.override = mac.lookup
            return state.startTeaching()
        }
        func over() async {
            teaching.cancel()
            await tidy(world)
        }
        func steps() -> [String] { teaching.watcher.notes.steps.map(TeachWording.line) }
        await tidy(world)
        teaching.watcher.senses = mac.senses
        defer {
            if teaching.isActive { teaching.cancel() }
            teaching.watcher.senses = before.senses
            AppLookup.override = before.lookup
            switches.staysOnFor = before.stays
            world.hands.openingTakes = 0
        }

        // What is under way makes way.
        world.hands.openingTakes = 2
        _ = state.sendWithChatClosed("open Safari", mode: .act)
        let isOpening = await waitUntil(2) { state.instant.isRunning }
        let began = await teach()
        check("teaching begins at once, and what was being done instantly is over", isOpening && began && teaching.isWatching && !state.instant.isRunning)
        world.hands.openingTakes = 0
        await over()
        let speaks = await beginSaying("open", world)
        _ = await teach()
        check("so is listening", speaks && teaching.isWatching && state.voiceState == .off)
        await over()
        _ = state.send(TestHarness.request("Show me where", [["tool": "screenshot"], ["tool": "highlight", "args": ["items": [["x": 100, "y": 100, "label": "Here"]]]], ["say": "Click it. [step 1/2]"]]), mode: .guide)
        let isShown = await waitUntil(8) { state.phase == .idle && state.stepIsWaiting && state.overlay.hasHighlights }
        _ = await teach()
        check("and a step the user was being shown", isShown && teaching.isWatching && !state.stepIsWaiting && !state.overlay.hasHighlights,
              otherwise: "shown \(isShown), waits \(state.stepIsWaiting); \(harness.summary())")
        await over()

        // A timer rings meanwhile, and something was to come next.
        let timings = waiting.timings
        (waiting.timings.notice, waiting.timings.poll, waiting.timings.tooLate) = (0.1, 0.05, 0.8)
        waiting.hands = { .away }
        _ = await teach()
        mac.click(mac.put(.button, "Send"))
        guard let order = try? TimerOrder(ToolArguments(["seconds": 1, "name": "Oven", "say": "Now.", "then": "Next thing FAKE:[{\"say\":\"Went on.\"}]"]), now: Date(), calendar: .current) else {
            check("a timer can be set", false)
            return
        }
        _ = try? waiting.setTimer(order)
        let received = harness.received.count
        let rang = await waitUntil(4) { waiting.waits.first?.happenedAt != nil }
        // A click on the notification of that.
        let mail = mac.appThere
        mac.appThere = AppIdentity(bundleID: TeachWatcher.notifications, name: "Notification Center")
        mac.click(mac.put(.button, "Oven", in: TaughtPlace(app: "Notification Center", bundleID: TeachWatcher.notifications)))
        mac.appThere = mail
        mac.click(mac.put(.button, "Done"))
        await snooze(1.2)
        let waited = harness.received.count == received && waiting.waits.count == 1 && teaching.isWatching
        check("a timer rings while the user shows a task, and nothing of that gets into the task", rang && steps() == ["Clicked “Send” in Qx Mail", "Clicked “Done” in Qx Mail"], otherwise: steps().joined(separator: " | "))
        teaching.cancel()
        let wentOn = await waitUntil(4) { harness.received.count > received }
        check("what was to come next waits until that is over, and isn't late for it", waited && wentOn, otherwise: "waited \(waited), went on \(wentOn), \(waiting.waits.count) left")
        _ = await ended(world)
        waiting.timings = timings

        // Apps that say what is in their windows because Claude has worked there.
        await tidy(world)
        let browser = PracticeInterface([BackgroundRig.window("Start Page", [BackgroundRig.button("Reload", 120, 90)])])
        browser.change { $0.more = [.enhancedInterface: .flag(true)] }
        world.rig.running.append(BackgroundRig.browser)
        world.rig.interfaces[BackgroundRig.browser.processID] = browser
        switches.staysOnFor = 0.5
        switches.note(world.router.backgroundHooks.interface(BackgroundRig.browser), .enhancedInterface)
        switches.turnOffLater()
        _ = await teach()
        await snooze(1)
        let staysOn = !browser.log.contains("AXEnhancedUserInterface off")
        teaching.cancel()
        let isOff = await waitUntil(3) { browser.log.contains("AXEnhancedUserInterface off") }
        check("an app that says what is in its windows for Claude goes on with that while the user shows a task, and no longer", staysOn && isOff, otherwise: browser.log.joined(separator: ", "))
        await tidy(world)

        // Asked for while Claude works in the background, in words only Claude understands.
        AppLookup.override = before.lookup
        _ = await begin(world, "In the background, look at Notes, and then I want to show you how I file things", [
            ["tool": "use_app", "args": ["app": "Notes"]], ["tool": "learn_task", "args": [:]], ["sleep": 0.3], ["say": "Go ahead."]])
        let notYet = !teaching.isActive
        let watches = await waitUntil(8) { teaching.isWatching }
        check("asked for while Claude works in the background, watching begins once its turn is over", notYet && watches && state.phase == .idle && !state.leavesScreenToUser,
              otherwise: harness.summary())
        await over()

        // The user is just saying something as that turn ends.
        for words in ["wait, first open the folder", ""] {
            let received = harness.received.count
            _ = await begin(world, "I want to show you how I file things", [["tool": "learn_task", "args": [:]], ["sleep": 0.6], ["say": "Go ahead."]])
            press(world)
            _ = await waitUntil(2) { state.voiceState == .listening }
            if !words.isEmpty { state.speech.rehearse(hearing: words) }
            _ = await waitUntil(5) { state.phase == .idle }
            await snooze(0.3)
            let isHeardOut = !teaching.isActive && state.voiceState == .listening
            _ = await finishSaying(world)
            if words.isEmpty {
                let begins = await waitUntil(2) { teaching.isWatching }
                check("whoever has begun to say something, and says nothing, can show the task then", isHeardOut && begins, otherwise: "\(isHeardOut), \(teaching.stage)")
            } else {
                _ = await waitUntil(5) { harness.received.count == received + 2 }
                await snooze(0.3)
                check("whoever is saying something as Claude’s turn ends is heard out, and Claude gets it", isHeardOut && harness.received.last?.contains(words) == true && !teaching.isActive,
                      otherwise: "\(isHeardOut), \(teaching.stage), \(harness.received.last?.suffix(80) ?? "")")
                _ = await ended(world)
            }
            await over()
        }

        // Or typing it. What it is says whether anything begins afterwards.
        for (words, isInstant) in [("it’s about the ones in Mail", false), ("volume 40", true), ("", false)] {
            let received = harness.received.count
            _ = await begin(world, "I want to show you how I file things", [["tool": "learn_task", "args": [:]], ["sleep": 0.6], ["say": "Go ahead."]])
            _ = await waitUntil(5) { state.teaching.beginsAfterTurn }
            state.showPanel(focus: true)
            state.typeWhileWorking()
            _ = await waitUntil(2) { harness.panel.isKey }
            state.editDraft(words.isEmpty ? "well" : words)
            _ = await waitUntil(5) { state.phase == .idle }
            await snooze(0.4)
            let isLeftAlone = !teaching.isActive && harness.panel.isVisible && harness.panel.isKey && !state.draft.isEmpty
            if words.isEmpty { state.editDraft("") } else { state.submitDraft() }
            if words.isEmpty {
                let begins = await waitUntil(2) { teaching.isWatching }
                check("whoever clears what they were typing can show the task then", isLeftAlone && begins, otherwise: "\(isLeftAlone), \(teaching.stage)")
            } else {
                if !isInstant { _ = await waitUntil(5) { harness.received.count == received + 2 } }
                _ = await waitUntil(5) { !state.instant.isRunning }
                await snooze(0.5)
                let went = isInstant ? world.hands.done == ["volume 40"] : harness.received.last?.contains(words) == true
                check("“\(words)”, typed as Claude’s turn ends, is heard out and done, and nothing begins over it", isLeftAlone && went && !teaching.isActive,
                      otherwise: "\(isLeftAlone), \(world.hands.done), \(teaching.stage), \(harness.received.last?.suffix(80) ?? "")")
                _ = await ended(world)
            }
            await over()
            state.startNewConversation()
        }

        // The request that came of a task, with the switch for the background on.
        state.setWorksInBackground(true)
        AppLookup.override = before.lookup
        let steps = TestHarness.request("File the invoice", [["tool": "use_app", "args": ["app": "Notes"]], ["sleep": 0.6], ["say": "Filed."]])
        if case .added(let saved) = state.savedRequests.add(name: "File it", text: steps, mode: AssistMode.act.rawValue) {
            state.runSavedRequest(saved)
            let isBeside = await waitUntil(6) { state.backgroundApp == "Notes" }
            check("a task that was taught can be done in the background, like any other", isBeside && state.leavesScreenToUser && harness.received.last?.contains("[background: on]") == true,
                  otherwise: harness.received.last ?? "")
            _ = await ended(world)
            state.savedRequests.remove(id: saved.id)
        } else {
            check("a request can be saved", false)
        }
        state.setWorksInBackground(false)
        await tidy(world)
    }

    // MARK: The first look

    /// What the screen shows goes along with a request that is about it, and is a screenshot like any other.
    private func testFirstLook(_ world: Together14World) async {
        let (state, harness, capturer) = (world.state, world.harness, world.router.capturer)
        state.sendsFirstLook = true
        defer {
            state.sendsFirstLook = false
            capturer.delayForTesting = 0
        }
        func kinds() -> [String] { (harness.receivedBlocks.last ?? []).compactMap { $0["type"]?.stringValue } }
        func first() -> String { harness.receivedBlocks.last?.first?["text"]?.stringValue ?? "" }
        let click: JSONValue = ["tool": "click", "args": ["x": 300, "y": 200, "label": "Opening it"]]
        await tidy(world)
        _ = await beginInNotes(world, "In the background, add milk", [["say": "Added"]])
        _ = await ended(world)
        _ = await begin(world, "Open the first message", [["say": "Yes"]])
        _ = await ended(world)
        check("no picture goes along with what follows a request in the background, as Claude may go on there", kinds() == ["text"], otherwise: "\(kinds())")
        // Everyday words let nobody think that Claude has left its window: what it types would go to whatever the user is doing.
        for (words, hasPicture) in [("Add this too: eggs", false), ("What does this mean?", true)] {
            _ = await begin(world, words, [click, ["say": "Yes"]])
            _ = await ended(world)
            check("“\(words)” \(hasPicture ? "goes with a picture" : "goes without"), and gives Claude nothing of the user's screen", kinds().contains("image") == hasPicture && world.router.background.windowWasLeft && world.rig.events == 0
                  && harness.toolResults.last?.text.contains(BackgroundWording.windowWasLeft) == true, otherwise: "\(kinds()), left \(world.router.background.windowWasLeft), \(world.rig.events) events: \(harness.toolResults.last?.text.prefix(120) ?? "")")
        }
        _ = await begin(world, "Archive this one.", [["say": "Yes"]])
        _ = await ended(world)
        check("one does if the user points at something, and then Claude knows that it isn't in that window any more", kinds() == ["text", "image", "text"] && !world.router.background.windowWasLeft, otherwise: "\(kinds())")
        // As in a conversation in which it hasn't worked there.
        await tidy(world)
        world.router.background.forgetConversation(isNew: true)
        let pictures = world.router.imagesReturned
        _ = await begin(world, "Open the first message", [click, ["say": "Opened"]])
        _ = await ended(world)
        check("a request goes with a picture of the screen, and then Claude can click right away", kinds() == ["text", "image", "text"] && first().hasPrefix(Prompts.firstLook + ", ") && first().contains("pixels")
              && harness.toolResults.last?.tool == "click" && harness.toolResults.last?.isError == false && world.rig.events > 0, otherwise: "\(kinds()), \(first().prefix(80)); \(harness.toolResults.last?.text.prefix(200) ?? "")")
        check("it counts among the pictures the conversation can hold, with the one after the click", world.router.imagesReturned == pictures + 2, otherwise: "\(pictures), then \(world.router.imagesReturned)")
        check("the request itself is as it was", harness.receivedBlocks.last?.last?["text"]?.stringValue?.hasPrefix("[mode: do]") == true)

        // “Work in the background when possible”, and nothing says that they mean another app than the one they are in.
        state.setWorksInBackground(true)
        for (words, isMeant) in [("Open the first message", true), ("Open the first message in Safari", false)] {
            await tidy(world)
            world.router.background.forgetConversation(isNew: true)
            world.rig.appAtPlace = { _ in BackgroundRig.pages }
            _ = await begin(world, words, [click, ["say": "Opened"]])
            _ = await ended(world)
            let tags = harness.receivedBlocks.last?.last?["text"]?.stringValue?.split(separator: "\n").first.map(String.init) ?? ""
            let done = harness.toolResults.last { $0.tool == "click" }
            check(isMeant ? "with the switch on, Claude is told which app is in front, sees it, and can click right away" : "with another app named, it isn't, and the switch counts",
                  isMeant ? kinds() == ["text", "image", "text"] && tags.contains("[in front: Pages]") && done?.isError == false && world.rig.events > 0
                      : kinds() == ["text"] && !tags.contains("in front") && done?.text.contains(BackgroundWording.prefersBackground) == true && world.rig.events == 0,
                  otherwise: "\(kinds()) \(tags), \(world.rig.events) events: \(done?.text.prefix(200) ?? "")")
        }
        state.setWorksInBackground(false)

        for (words, why) in [("Remind me at 5 to call the bank", "when it plainly isn't about the screen"), ("In the background, sort my notes", "when Claude is to keep off the screen")] {
            await tidy(world)
            _ = await begin(world, words, [["say": "Yes"]])
            _ = await ended(world)
            check("no picture goes along \(why)", kinds() == ["text"], otherwise: "\(kinds())")
        }

        // The screen takes its time.
        await tidy(world)
        capturer.delayForTesting = 2
        let began = Date()
        let received = harness.received.count
        _ = await begin(world, "Open the first message", [["sleep": 1.8], click, ["say": "Opened"]])
        _ = await waitUntil(5) { harness.received.count > received }
        let took = Date().timeIntervalSince(began)
        capturer.delayForTesting = 0
        _ = await ended(world)
        check("a picture that takes too long isn't waited for", kinds() == ["text"] && took < 1.6, otherwise: "\(kinds()) after \(took) s")
        check("and never counts as seen by Claude", harness.toolResults.last { $0.tool == "click" }?.isError == true && world.rig.events == 0, otherwise: harness.toolResults.last?.text ?? "")
    }
}
