import AppKit

/// What this group plays and records.
@MainActor
private final class SeamsWorld {
    let harness: TestHarness
    let hands: InstantStandIn
    let scale: CGFloat
    /// Where Claude clicked, in pixels of the picture, and the sounds that played.
    var clicks: [Int] = []
    var sounds: [ListeningSound] = []
    private var earlierRows: Set<UUID> = []

    init(_ harness: TestHarness, _ hands: InstantStandIn, picture: CGImage) {
        self.harness = harness
        self.hands = hands
        scale = Displays.bounds(CGMainDisplayID()).width / CGFloat(picture.width)
    }

    var state: AppState { harness.state }

    func forget() {
        clicks = []
        sounds = []
        hands.forget()
        earlierRows = Set(state.items.map(\.id))
    }

    /// What was added to the chat since.
    var rows: [TranscriptItem] { state.items.filter { !earlierRows.contains($0.id) } }
    var additions: [String] {
        rows.filter(\.isAddition).compactMap { if case .user(let text) = $0.kind { return text } else { return nil } }
    }
    var lines: [String] { rows.compactMap { if case .instant(let row) = $0.kind { return row.text } else { return nil } } }
    var isStopped: Bool { rows.contains { $0.kind == .note("Stopped.") } }
}

extension SelfTest {
    // MARK: - Where the pieces of 1.3.0 meet

    /// Talking while Claude works, simple things done instantly, and what is waited for, all switched on at once. In safe
    /// mode only: nothing is heard, clicked, opened or changed.
    func testSeams() async {
        guard SafeMode.isOn else {
            skip("the pieces together", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness(), let picture = practicePicture(), let hands = harness.state.instant.hands as? InstantStandIn else {
            check("the whole app, with a stand-in for Claude Code and for the Mac", false)
            return
        }
        let state = harness.state, listener = state.wakeListener, waiting = state.waiting
        let world = SeamsWorld(harness, hands, picture: picture)
        let before = (picture: state.router.capturer.pictureForTesting, recorder: state.router.input.recorder, listeningSound: state.playListeningSound,
                      alertSound: state.playAlertSound, timings: state.pressOnceTimings, focus: state.router.keyboardFocus, language: state.voiceLanguage,
                      poster: state.notifier.poster, visibility: state.notifier.chatVisibility, waitTimings: waiting.timings, waitHands: waiting.hands,
                      menus: state.router.menuHooks, size: state.chatSize)
        state.router.capturer.pictureForTesting = picture
        state.router.input.recorder = { [world] event in
            if event.type == .leftMouseDown { world.clicks.append(Int((event.location.x / world.scale).rounded())) }
        }
        state.playListeningSound = { [world] in world.sounds.append($0) }
        state.playAlertSound = { _ in }
        state.router.keyboardFocus = { KeyboardFocus(app: 4242, clicks: 0) }
        state.notifier.poster = RecordingPoster()
        state.notifier.chatVisibility = { harness.panel.isVisible ? .seen : .closed }
        // As long as people really have.
        state.pressOnceTimings = .pressOnce
        state.setPressOnceToTalk(true)
        state.setPlaysListeningSounds(true)
        state.setOpensBarWhileTalking(false)
        state.setKeepsListeningAfterReplies(false)
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        state.setDoesSimpleThingsInstantly(true)
        state.instant.catalog.use([InstantApp(bundleID: "com.apple.Safari", name: "Safari"), InstantApp(bundleID: "com.apple.Notes", name: "Notes")])
        state.instant.pill.screensForTesting = ([ListeningDotController.Screen(frame: NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                                               menuBarHeight: 24, notchHeight: 0)], false)
        state.mode = .act
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        await tidy(world)
        state.startNewConversation()
        defer {
            _ = waiting.stopAll()
            state.router.capturer.pictureForTesting = before.picture
            state.router.input.recorder = before.recorder
            state.playListeningSound = before.listeningSound
            state.playAlertSound = before.alertSound
            state.pressOnceTimings = before.timings
            state.router.keyboardFocus = before.focus
            state.router.menuHooks = before.menus
            state.router.input.inputMethodForTesting = nil
            state.notifier.poster = before.poster
            state.notifier.chatVisibility = before.visibility
            waiting.timings = before.waitTimings
            waiting.hands = before.waitHands
            waiting.lastNewsAt = nil
            waiting.hasNews = false
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.setVoiceLanguage(before.language)
            state.setChatSize(before.size)
            state.setKeepsListeningAfterReplies(false)
            state.setDoesSimpleThingsInstantly(false)
            state.instant.voiceOverIsOn = { false }
            state.instant.pill.hide()
            state.instant.pill.screensForTesting = nil
            hands.playing = []
            hands.playerIsOpen = false
            hands.opensApps = true
            hands.openingTakes = 0
            hands.sound = InstantVolume(level: 0.5)
            hands.light = 0.5
            state.draft = ""
            state.showPanel(focus: false)
        }

        await testCorrections(world)
        await testStopTheMusic(world)
        await testRemindMeOfWhat(world)
        await testCallingOff(world)
        await testInstantComesFirst(world)
        await testInstantGivenUp(world)
        await testWhatIsAddedKnowsMore(world)
        await testUndoAndCloseBesideClaude(world)
        await testGivingWayAtTheLastMoment(world)
        await testOpeningTheChatToLook(world)
        await testHalfMadeCharacters(world)
        await testNewsAndUpdates(world)
        await testPill(world)
    }

    // MARK: Helpers

    /// Idle, with the chat closed, nothing in it and nothing waited for.
    private func tidy(_ world: SeamsWorld) async {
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
        world.forget()
    }

    private func begin(_ world: SeamsWorld, _ words: String, _ steps: JSONValue) async -> Bool {
        let received = world.harness.received.count
        guard world.state.sendWithChatClosed(TestHarness.request(words, steps), mode: .act) else { return false }
        return await waitUntil(5) { world.harness.received.count > received }
    }

    private func ended(_ world: SeamsWorld) async -> Bool { await waitUntil(8) { world.state.phase == .idle } }

    /// Presses the shortcut once and says `words`.
    private func beginSaying(_ words: String, _ world: SeamsWorld) async -> Bool {
        let state = world.state
        state.hotKeyDown()
        state.hotKeyUp()
        guard await waitUntil(2, { state.voiceState == .listening }) else { return false }
        state.speech.rehearse(hearing: words)
        return true
    }

    /// Presses it again, which sends what was said.
    private func finishSaying(_ world: SeamsWorld) async -> Bool {
        let state = world.state
        await snooze(state.doublePressInterval + 0.05)
        if state.voiceState == .listening {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        if state.voiceState == .finishing { state.speech.rehearse(hearing: nil, isFinal: true) }
        return await waitUntil(2) { state.voiceState == .off }
    }

    private func say(_ words: String, _ world: SeamsWorld) async -> Bool {
        guard await beginSaying(words, world) else { return false }
        return await finishSaying(world)
    }

    private func setTimer(_ world: SeamsWorld, _ seconds: Double, _ name: String, then: String? = nil) {
        var arguments: [String: JSONValue] = ["seconds": .double(seconds), "name": .string(name), "say": "Now."]
        arguments["then"] = then.map { .string($0) }
        guard let order = try? TimerOrder(ToolArguments(.object(arguments)), now: Date(), calendar: .current) else {
            check("a timer can be set", false)
            return
        }
        _ = try? world.state.waiting.setTimer(order)
    }

    private func click(_ x: Int) -> JSONValue { ["tool": "click", "args": ["x": .int(x), "y": 40]] }

    // MARK: Words for Claude

    /// “No, wait… the other one”, with simple things done instantly: that is no command.
    private func testCorrections(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        for (words, rest) in [("No, wait", "No, wait, the other one"), ("Cancel", "Cancel the second one"), ("Never mind", "Never mind the title")] {
            await tidy(world)
            _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 5], ["tool": "screenshot"], ["say": "Finished"]])
            _ = await beginSaying(words, world)
            await snooze(1.7)
            let listens = state.voiceState == .listening && state.phase == .working
            state.speech.rehearse(hearing: rest)
            _ = await finishSaying(world)
            _ = await ended(world)
            check("with simple things done instantly too, “\(words)…” and a pause stops nothing, and Claude hears the rest",
                  listens && world.additions == [rest] && !world.isStopped, otherwise: "listening \(listens), \(world.additions); \(harness.summary())")
        }
        await tidy(world)
        _ = await begin(world, "Long job", [["sleep": 2.5], ["tool": "screenshot"], ["say": "What would you like instead?"]])
        state.draft = "wait"
        state.submitDraft()
        _ = await ended(world)
        check("nor does “wait”, typed", world.additions == ["wait"] && !world.isStopped, otherwise: "\(world.additions); \(harness.summary())")

        // What doesn't say what it is about. The song plays on, and Claude doesn't click.
        world.hands.playing = ["com.spotify.client"]
        world.hands.playerIsOpen = true
        for words in ["The next one", "Skip this", "Pause", "A bit darker"] {
            await tidy(world)
            _ = await begin(world, "Click the button", [["then": [[["say": "Not that one, then"]]]], ["tool": "screenshot"], ["sleep": 3], click(300), ["say": "Clicked it"]])
            _ = await say(words, world)
            _ = await ended(world)
            check("“\(words)” while Claude works is for Claude, with music on", world.additions == [words] && world.hands.done.isEmpty && world.clicks.isEmpty
                  && harness.lastAssistantText == "Not that one, then", otherwise: "\(world.additions), \(world.hands.done), clicks \(world.clicks); \(harness.summary())")
        }
        world.hands.playing = []
        await tidy(world)
        _ = await begin(world, "Click the button", [["tool": "screenshot"], ["sleep": 3], ["say": "Finished"]])
        _ = await say("pause", world)
        check("so is “pause” with nothing playing: nobody is told that", world.additions == ["pause"] && world.lines.isEmpty, otherwise: "\(world.additions), \(world.lines)")
        _ = await ended(world)

        // Just after a reply. “Pause” is about the music then.
        world.hands.playing = ["com.spotify.client"]
        await tidy(world)
        _ = await turn(harness, "Make the background blue", [["say": "Done, it is blue now."]])
        for words in ["a bit darker", "the next one"] {
            let received = harness.received.count
            state.draft = words
            state.submitDraft()
            _ = await waitUntil(5) { harness.received.count > received }
            _ = await ended(world)
            check("just after a reply, “\(words)” goes to Claude", harness.received.count == received + 1 && world.hands.done.isEmpty, otherwise: "\(world.hands.done)")
        }
        let received = harness.received.count
        state.draft = "pause"
        state.submitDraft()
        _ = await waitUntil(2) { !state.instant.isRunning && !world.lines.isEmpty }
        check("but “pause” pauses the music at once", world.lines == ["Paused."] && harness.received.count == received, otherwise: "\(world.lines), \(world.hands.done)")
        world.hands.playing = []
        world.hands.playerIsOpen = false

        // The chat has the keyboard, as after a click in it: once done, nothing holds Claude up.
        await tidy(world)
        _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 4], ["say": "Finished"]])
        state.showPanel(focus: false)
        state.typeWhileWorking()
        let typing = await waitUntil(2) { state.typesWhileWorking }
        _ = await beginSaying("volume 40", world)
        let isDone = await waitUntil(3) { world.lines == ["Volume 40%."] && state.voiceState == .off }
        check("something simple said with the keyboard in the chat doesn't hold Claude up afterwards", typing && isDone && state.router.talk.isQuiet,
              otherwise: "typing \(typing), \(world.lines), quiet \(state.router.talk.isQuiet)")
        _ = await ended(world)
    }

    // MARK: “Hey Wingsuit, stop…”

    private func testStopTheMusic(_ world: SeamsWorld) async {
        let (state, harness, panel) = (world.state, world.harness, world.harness.panel)
        let listener = state.wakeListener
        state.setVoiceLanguage(.english)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        _ = await waitUntil(2) { listener.isListening }
        world.hands.playerIsOpen = true
        func hear(_ words: String) { listener.rehearse(hearing: words) }
        let job: JSONValue = [["say": "At it"], ["sleep": 9], ["say": "Finished"]]

        for (first, all) in [("Hey Wingsuit, stop", "Hey Wingsuit, stop the music"), ("Hey Wingsuit, stop the", "Hey Wingsuit, stop the music please")] {
            world.hands.playing = ["com.apple.Music"]
            await tidy(world)
            _ = await begin(world, "Long job", job)
            hear("Hey Wingsuit")
            hear(first)
            await snooze(0.3)
            let goesOn = state.phase == .working && state.voiceState == .listening
            hear(all)
            // (Paused just before, it needs no key the second time.)
            let paused = await waitUntil(3) { world.lines == ["Paused."] && state.voiceState == .off }
            await snooze(1.3)
            check("“\(all)” pauses the music, and leaves Claude alone", goesOn && paused && state.phase == .working && !world.isStopped,
                  otherwise: "went on \(goesOn), \(world.hands.done), \(state.phase); \(harness.summary())")
        }
        // Word by word, at the pace recognition really has. “La” can also be “là”, and “time” is written before “timer” was heard whole.
        for (language, words) in [(VoiceLanguage.french, ["arrête", "arrête la", "arrête la musique"]), (.english, ["stop", "stop the", "stop the time", "stop the timer"])] {
            state.setVoiceLanguage(language)
            listener.rehearses = true
            state.updateWakeListening()
            _ = await waitUntil(2) { listener.isListening }
            world.hands.playing = ["com.apple.Music"]
            await tidy(world)
            setTimer(world, 600, "Oven")
            _ = await begin(world, "Long job", job)
            hear("Hey Wingsuit")
            for (index, said) in words.enumerated() {
                if index > 0 { await snooze(0.45) }
                hear("Hey Wingsuit, " + said)
            }
            let did = await waitUntil(3) { !world.lines.isEmpty && state.voiceState == .off }
            await snooze(0.3)
            check("“\(words.last ?? "")”, word by word, leaves Claude alone too", did && state.phase == .working && !world.isStopped,
                  otherwise: "\(world.lines), \(state.phase), \(state.voiceState)")
        }
        await tidy(world)
        state.setVoiceLanguage(.english)
        listener.rehearses = true
        state.updateWakeListening()
        _ = await waitUntil(2) { listener.isListening }
        world.hands.playing = []

        for (words, longest) in [("Hey Wingsuit, stop.", 1.1), ("Hey Wingsuit, stop, that's wrong", 0.4), ("Hey Wingsuit, stop the", 2.2)] {
            await tidy(world)
            _ = await begin(world, "Long job", job)
            hear("Hey Wingsuit")
            let since = SpeechController.clock()
            hear(words)
            // Whatever a voice nearby goes on saying.
            for _ in 0..<60 where state.phase == .working {
                listener.rehearse(soundLevel: -20)
                await snooze(0.05)
            }
            let took = SpeechController.clock() - since
            check("“\(words)” stops Claude, soon", state.phase != .working && took < longest && world.sounds == [.stop],
                  otherwise: "after \(took) s, \(world.sounds.map(\.rawValue))")
        }

        // Typing in the chat, where nothing else can be done.
        for (words, stops) in [("Hey Wingsuit, stop the music", false), ("Hey Wingsuit, stop", true)] {
            await tidy(world)
            _ = await begin(world, "Long job", job)
            state.showPanel(focus: false)
            state.typeWhileWorking()
            _ = await waitUntil(2) { panel.isKey }
            await typeSeamsKey(0, "a", in: panel.window)
            hear("Hey Wingsuit")
            let waits = listener.awaitsStopWord
            hear("Hey Wingsuit, stop")
            await snooze(0.2)
            hear(words)
            _ = await waitUntil(0.6) { !listener.awaitsStopWord }
            check("while the user types in the chat, “\(words)” \(stops ? "stops Claude" : "leaves Claude alone")",
                  waits && !listener.awaitsStopWord && (state.phase == .working) != stops, otherwise: "waited \(waits), \(state.phase)")
        }
        // Half a sentence stands in the chat while something else is said out loud.
        await tidy(world)
        _ = await begin(world, "Long job", job)
        state.showPanel(focus: false)
        state.typeWhileWorking()
        _ = await waitUntil(2) { panel.isKey }
        await typeSeamsKey(0, "a", in: panel.window)
        await snooze(3.1)    // a key less than three seconds ago leaves only “stop” to be said
        hear("Hey Wingsuit")
        hear("Hey Wingsuit, volume 40")
        let isSet = await waitUntil(3) { world.lines == ["Volume 40%."] && state.voiceState == .off }
        check("with half a sentence in the chat, Claude still gives way once “volume 40” is done", isSet && state.draft == "a" && !state.router.talk.isQuiet,
              otherwise: "\(world.lines), “\(state.draft)”, keyboard \(panel.isKey)")
        await tidy(world)
        state.setListensForWakeWord(false)
        listener.rehearses = false
        state.updateWakeListening()
        world.hands.playerIsOpen = false
    }

    private func typeSeamsKey(_ keyCode: UInt16, _ characters: String, in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
        await snooze(0.2)
    }

    // MARK: Timers and what comes next

    private func testRemindMeOfWhat(_ world: SeamsWorld) async {
        let state = world.state
        await tidy(world)
        _ = await beginSaying("Remind me in 20 minutes", world)
        await snooze(1.5)
        let listens = state.voiceState == .listening
        state.speech.rehearse(hearing: "Remind me in 20 minutes to call the bank")
        _ = await waitUntil(3) { !state.waiting.waits.isEmpty }
        check("“Remind me in 20 minutes…” waits for of what", listens && state.waiting.waits.map(\.say) == ["Call the bank."], otherwise: "listening \(listens), \(state.waiting.waits.map(\.say))")
        await tidy(world)
        _ = await beginSaying("Set a timer for 5 minutes", world)
        let since = SpeechController.clock()
        _ = await waitUntil(2) { !state.waiting.waits.isEmpty }
        check("a plain timer still goes soon", SpeechController.clock() - since < 2.2 && state.waiting.waits.count == 1)
    }

    private func testCallingOff(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        let next = "Open the door FAKE:[{\"say\":\"NOT CALLED OFF\"}]"
        func isCalledOff() -> Bool {
            world.rows.contains { if case .told(let line, _, _, let offer) = $0.kind { return line.hasPrefix("Claude won’t go on with “Open the door") && offer == next } else { return false } }
        }
        /// Until it has rung, with the time to object before it.
        func ring() async -> Bool {
            await tidy(world)
            setTimer(world, 1, "Oven", then: next)
            return await waitUntil(3) { state.waiting.waits.first?.happenedAt != nil }
        }
        for words in ["Never mind", "Cancel", "Stop"] {
            let rang = await ring()
            let received = harness.received.count
            _ = await say(words, world)
            let pill = state.instant.pill.isShowing && state.instant.pill.model.text.hasPrefix("Claude won’t go on")
            await snooze(3)
            check("“\(words)” as Claude is about to go on by itself calls that off, with a button to do it after all", rang && isCalledOff() && pill
                  && state.waiting.waits.isEmpty && harness.received.count == received && state.phase == .idle,
                  otherwise: "rang \(rang), pill \(pill), \(state.waiting.waits.count) waiting; \(harness.summary())")
        }
        var rang = await ring()
        var received = harness.received.count
        state.showPanel(focus: false)
        state.draft = "never mind"
        state.submitDraft()
        await snooze(3)
        check("typed, too", rang && isCalledOff() && state.draft.isEmpty && harness.received.count == received, otherwise: harness.summary())
        rang = await ring()
        received = harness.received.count
        _ = await say("Cancel the timer", world)
        await snooze(3)
        check("so does “cancel the timer”, once it has rung", rang && world.lines == ["Canceled the timer."] && state.waiting.waits.isEmpty && harness.received.count == received,
              otherwise: "\(world.lines), \(state.waiting.waits.count) waiting; \(harness.summary())")
        await tidy(world)
        received = harness.received.count
        state.draft = "cancel"
        state.submitDraft()
        _ = await waitUntil(5) { harness.received.count > received && state.phase == .idle }
        check("with nothing to call off, “cancel”, typed, is for Claude as ever", harness.received.count == received + 1)

        // Words that are about what Claude has just said, or was doing. What comes next has waited for it to finish.
        await tidy(world)
        let waits = "Open the door FAKE:[{\"say\":\"WENT ON\"}]"
        state.waiting.timings.notice = 1.5
        _ = await begin(world, "Long job", [["sleep": 2], ["say": "Done. Should I close the window too?"]])
        setTimer(world, 1, "Oven", then: waits)
        _ = await ended(world)
        received = harness.received.count
        state.showPanel(focus: false)
        state.draft = "no thanks"
        state.submitDraft()
        let answered = await waitUntil(5) { harness.received.dropFirst(received).contains { $0.contains("no thanks") } }
        let wentOn = await waitUntil(8) { harness.lastAssistantText == "WENT ON" && state.phase == .idle }
        check("“no thanks” is the answer to what Claude asked, and calls nothing off", answered && wentOn, otherwise: "answered \(answered), \(state.waiting.waits.count) waiting; \(harness.summary())")
        await tidy(world)
        _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 2], ["say": "Finished"]])
        setTimer(world, 1, "Oven", then: waits)
        await snooze(1.3)
        let began = await beginSaying("stop", world) && state.phase == .working
        _ = await ended(world)
        received = harness.received.count
        _ = await finishSaying(world)
        let wentOnToo = await waitUntil(8) { harness.received.count > received && harness.lastAssistantText == "WENT ON" && state.phase == .idle }
        check("nor does “stop”, begun while Claude was still at something else", began && wentOnToo, otherwise: "began \(began), \(state.waiting.waits.count) waiting; \(harness.summary())")
        await tidy(world)
    }

    private func testInstantComesFirst(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidy(world)
        state.waiting.timings.notice = 0.1
        world.hands.openingTakes = 2.5
        let couldUpdate = state.isIdleForUpdate(automatic: false)
        state.draft = "open Notes and set the volume to 30"
        state.submitDraft()
        check("an update waits for what is being done instantly", couldUpdate && state.instant.isRunning && !state.isIdleForUpdate(automatic: false))
        setTimer(world, 1, "Oven", then: "Next thing FAKE:[{\"say\":\"Went on.\"}]")
        _ = await waitUntil(4) { !state.instant.isRunning }
        let did = world.hands.done
        world.hands.openingTakes = 0
        let wentOn = await waitUntil(5) { harness.lastAssistantText == "Went on." && state.phase == .idle }
        check("what the user has just asked for is done whole before Claude goes on by itself", did == ["open Notes", "volume 30"] && wentOn
              && world.lines.count == 1 && world.lines.first?.hasSuffix(" Notes. Volume 30%.") == true, otherwise: "\(did), \(world.lines); \(harness.summary())")
        state.waiting.timings.notice = 2
    }

    // MARK: Done instantly, and Claude

    private func testInstantGivenUp(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        world.hands.opensApps = false
        world.hands.openingTakes = 0.8
        // Esc while an app opens, which then doesn't.
        await tidy(world)
        var received = harness.received.count
        _ = state.sendWithChatClosed("open Notes", mode: .act)
        _ = await waitUntil(1) { world.hands.done == ["open Notes"] }    // it is on its way
        state.instant.cancel()
        await snooze(1.5)
        check("what was given up with Esc isn't handed to Claude when it fails", harness.received.count == received && state.phase == .idle
              && world.lines.first?.hasSuffix("Stopped.") == true, otherwise: "\(harness.received.count - received) received; \(harness.summary())")
        // Something else was asked meanwhile.
        await tidy(world)
        received = harness.received.count
        _ = state.sendWithChatClosed("open Notes", mode: .act)
        _ = await waitUntil(1) { world.hands.done == ["open Notes"] }
        _ = await begin(world, "Something else", [["tool": "screenshot"], ["sleep": 2], ["say": "Finished"]])
        _ = await ended(world)
        check("nor added to what was asked since", world.additions.isEmpty && harness.received.count == received + 1, otherwise: "\(world.additions)")
        // Stop ends both.
        await tidy(world)
        _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 9], ["say": "NOT STOPPED"]])
        _ = state.doInstantly(RequestWords("volume 20"), mode: .act, takesAttachments: false, spoken: false)
        state.stop()
        check("Stop ends what is done instantly beside what Claude does", !state.instant.isRunning)
        _ = await ended(world)
        // An app the user has just said no to, as macOS asked whether to open it.
        world.hands.openingTakes = 0
        world.hands.refusesApps = true
        await tidy(world)
        received = harness.received.count
        _ = state.sendWithChatClosed("open Notes", mode: .act)
        _ = await waitUntil(2) { !state.instant.isRunning }
        await snooze(0.5)
        check("an app the user has said no to isn't asked for once more by Claude", world.hands.done == ["open Notes"] && world.lines == ["Notes wasn’t opened."]
              && harness.received.count == received && state.phase == .idle, otherwise: "\(world.lines); \(harness.summary())")
        world.hands.refusesApps = false
        world.hands.opensApps = true

        // Stopped before Claude did anything: the words are back, and so is what was done of them.
        await tidy(world)
        state.instant.notes.clear()
        world.hands.playing = nil
        _ = await begin(world, "Long job", [["sleep": 9], ["say": "NOT STOPPED"]])
        _ = await say("volume 30 and pause the music", world)
        _ = await waitUntil(2) { !world.additions.isEmpty }
        state.stop()
        _ = await ended(world)
        check("with the words back in the text field, Claude is still told what was done of them", state.draft.contains("volume 30") && state.instant.notes.line(now: Date())?.contains("Volume 30%.") == true,
              otherwise: "“\(state.draft)”, \(state.instant.notes.things.map(\.outcome)), \(world.additions)")
        world.hands.playing = []
        state.instant.notes.clear()

        // Do Again asks for all of it.
        await tidy(world)
        state.setDoesSimpleThingsInstantly(false)
        _ = await begin(world, "Open Safari", [["sleep": 2], ["tool": "screenshot"], ["say": "Opened"]])
        _ = await say("and find me a train to Lyon", world)
        _ = await ended(world)
        state.setDoesSimpleThingsInstantly(true)
        if var entry = state.history.entries.first {
            // As if typed without the script for the stand-in, which makes it no simple thing.
            entry.text = "Open Safari"
            received = harness.received.count
            world.forget()
            _ = state.doAgain(entry)
            _ = await waitUntil(8) { harness.received.count > received && state.phase == .idle }
            check("Do Again doesn't take the first words for all there was", entry.wholeText.contains("Lyon") && world.hands.done.isEmpty
                  && harness.received.last?.contains("find me a train to Lyon") == true, otherwise: "\(entry.wholeText); \(world.hands.done)")
        } else {
            check("the request is in the history", false)
        }

        // VoiceOver reads the answer out, and the microphone would hear it.
        for isOn in [true, false] {
            await tidy(world)
            state.setKeepsListeningAfterReplies(true)
            state.instant.voiceOverIsOn = { isOn }
            _ = await say("What’s 12 times 8", world)
            _ = await waitUntil(2) { !world.lines.isEmpty }
            await snooze(0.5)
            check(isOn ? "while VoiceOver reads an answer out, Wingsuit doesn't listen on" : "otherwise it does",
                  world.lines == ["12 × 8 = 96."] && (state.voiceState == .off) == isOn, otherwise: "\(world.lines), \(state.voiceState)")
            state.cancelVoice()
        }
        state.setKeepsListeningAfterReplies(false)
        state.instant.voiceOverIsOn = { false }
    }

    /// “Undo that” and “now close it” are for Wingsuit only while it is plain that they aren't about Claude.
    private func testUndoAndCloseBesideClaude(_ world: SeamsWorld) async {
        let (state, harness, hands) = (world.state, world.harness, world.hands)
        func afresh() async {
            await tidy(world)
            state.startNewConversation()
            (hands.sound, hands.usersWork, hands.openApps, hands.windowsOf) = (InstantVolume(level: 0.5), UsersWork(), ["com.example.editor", InstantApp.finderID], [:])
            hands.front = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1)
            world.forget()
        }
        /// Says something that is done here, and waits until it is.
        func isSaid(_ words: String) async {
            _ = await say(words, world)
            _ = await waitUntil(3) { !state.instant.isRunning }
        }
        /// Whether `words` were done here, rather than going to Claude.
        func isDoneHere(_ words: String) async -> Bool {
            let received = harness.received.count
            hands.forget()
            _ = await say(words, world)
            _ = await waitUntil(8) { state.phase == .idle && !state.instant.isRunning }
            return harness.received.count == received && !hands.done.isEmpty
        }

        // Claude has just replied, and then the volume was changed: “that” is the volume.
        await afresh()
        _ = await begin(world, "Say hello", [["say": "Hello!"]])
        _ = await ended(world)
        await isSaid("volume 20")
        check("“undo that” is about what was done here since Claude's reply", await isDoneHere("undo that") && hands.done == ["volume 50"], otherwise: "\(hands.done)")
        // The other way round.
        await isSaid("volume 20")
        _ = await begin(world, "Say hello", [["say": "Hello!"]])
        _ = await ended(world)
        check("and about Claude's request once there was one since", !(await isDoneHere("undo that")) && hands.done.isEmpty && hands.sound?.level == 0.2, otherwise: "\(hands.done)")
        await afresh()
        await isSaid("open Notes")
        _ = await begin(world, "Say hello", [["say": "Hello!"]])
        _ = await ended(world)
        check("so is “close it”", !(await isDoneHere("now close it")) && hands.done.isEmpty, otherwise: "\(hands.done)")
        // Claude has asked something: “undo that” may be the answer.
        await afresh()
        _ = await begin(world, "Sort them", [["say": "Shall I leave it, or undo that?"]])
        _ = await ended(world)
        await isSaid("volume 20")
        check("while Claude waits for an answer, “undo that” goes to it", !(await isDoneHere("undo that")) && hands.done.isEmpty && hands.sound?.level == 0.2, otherwise: "\(hands.done)")
        // What it has asked is about something else.
        await afresh()
        _ = await begin(world, "Sort them", [["say": "Shall I sort the others as well?"]])
        _ = await ended(world)
        await isSaid("volume 20")
        check("unless undoing something isn't what it has asked about", await isDoneHere("undo that") && hands.done == ["volume 50"], otherwise: "\(hands.done)")

        // While Claude works, both are for Claude, who hears how things were.
        await afresh()
        _ = await begin(world, "Long job", [["then": [[["say": "Right."]]]], ["tool": "screenshot"], ["sleep": 3], ["tool": "screenshot"], ["say": "Finished"]])
        await isSaid("volume 20")
        hands.forget()
        _ = await say("undo that", world)
        _ = await ended(world)
        check("while Claude works, “undo that” goes to it, with how loud it was", world.additions == ["undo that"] && hands.done.isEmpty && harness.received.last?.contains("\"volume 20\" - Volume 20%. (The volume was 50% before.)") == true,
              otherwise: "\(world.additions), \(hands.done), \(String((harness.received.last ?? "").prefix(300)))")
        // Nor afterwards: Claude may have changed it, too.
        await afresh()
        _ = await begin(world, "Long job", [["sleep": 2], ["say": "Finished"]])
        await isSaid("volume 20")
        _ = await ended(world)
        check("nor is it put back once Claude is done, which may have changed it since", !(await isDoneHere("undo that")) && hands.done.isEmpty, otherwise: "\(hands.done)")
        // What was done before that doesn't come back with the next change, either.
        await afresh()
        _ = await begin(world, "Long job", [["sleep": 2], ["say": "Finished"]])
        await isSaid("volume 20")
        _ = await ended(world)
        await isSaid("volume 40")
        let isLast = await isDoneHere("undo that") && hands.done == ["volume 20"]
        let goesOnBack = await isDoneHere("undo that")
        check("only what was done since Claude's work goes back", isLast && !goesOnBack && hands.sound?.level == 0.2, otherwise: "\(isLast), \(hands.done), \(hands.sound?.level ?? -1)")
        // What goes on to Claude goes with how things were.
        await afresh()
        hands.opensApps = false
        state.hidePanel()
        _ = state.sendWithChatClosed("volume 20 and open Notes", mode: .act)
        _ = await waitUntil(8) { !state.instant.isRunning && state.phase == .idle }
        hands.opensApps = true
        check("Claude hears how loud it was, too, with a request that it goes on with", harness.received.last?.contains("(The volume was 50% before.)") == true, otherwise: String((harness.received.last ?? "").prefix(300)))
        // “Annule ça” still stops Claude.
        await afresh()
        await isSaid("volume 20")
        _ = await begin(world, "Long job", [["sleep": 9], ["say": "NOT STOPPED"]])
        hands.forget()
        _ = await say("annule ça", world)
        check("while Claude works, “annule ça” stops it", await waitUntil(4) { state.phase == .idle } && hands.done.isEmpty && harness.lastAssistantText != "NOT STOPPED", otherwise: "\(hands.done), \(harness.summary())")

        // A timer about to go on with something is what “annule ça” calls off, before anything else.
        await afresh()
        await isSaid("volume 20")
        setTimer(world, 5 * 60, "Tea")
        check("a timer that runs is no matter to “undo that”", await isDoneHere("undo that") && hands.done == ["volume 50"] && state.waiting.waits.count == 1, otherwise: "\(hands.done), \(state.waiting.waits.count)")
        await isSaid("set a timer for 5 minutes")
        check("but one that was set since is “that”", !(await isDoneHere("undo that")) && hands.done.isEmpty, otherwise: "\(hands.done)")

        // Teaching a task, a new conversation, and hiding the chat come in between as well.
        await afresh()
        await isSaid("volume 20")
        state.startNewConversation()
        check("a new conversation leaves nothing to undo", state.instant.lastDone.at == nil)
        await isSaid("open Notes")
        state.showPanel(focus: false)
        _ = state.send("hide the chat", mode: .act)
        check("after “hide the chat”, “close it” isn't Notes", !(await isDoneHere("close it")) && !hands.done.contains { $0.hasPrefix("close") }, otherwise: "\(hands.done)")
        await afresh()
        state.startNewConversation()
    }

    private func testWhatIsAddedKnowsMore(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        let steps: JSONValue = [["then": [[["say": "Right."]]]], ["tool": "screenshot"], ["sleep": 3], ["tool": "screenshot"], ["say": "Finished"]]
        // Two timers: which one is meant is known to be for Claude before anything is done.
        await tidy(world)
        for minutes in [5, 10] { setTimer(world, Double(minutes) * 60, "\(minutes)-minute timer") }
        _ = await begin(world, "Long job", steps)
        _ = await say("next song and cancel the timer", world)
        check("with two timers, “next song and cancel the timer” goes to Claude whole", world.hands.done.isEmpty && world.additions == ["next song and cancel the timer"],
              otherwise: "\(world.hands.done), \(world.additions)")
        _ = await ended(world)

        // Something that only turns out to be for Claude once part of it is done.
        await tidy(world)
        state.instant.notes.clear()
        world.hands.playing = nil
        world.hands.sound = InstantVolume(level: 0.5)
        _ = await begin(world, "Long job", steps)
        _ = await say("volume 30 and pause the music", world)
        _ = await ended(world)
        let told = "\(InstantNotes.tag) \"volume 30 and pause the music\" - Volume 30%. (The volume was 50% before.)]"
        check("Claude hears how much of something added is done already", world.hands.done == ["volume 30"] && harness.lastAssistantText == "Right."
              && harness.received.last == Prompts.addition([told, "volume 30 and pause the music"], background: false, spoken: SpokenWords()), otherwise: "\(world.hands.done); \(harness.received.last ?? "")")
        world.hands.playing = []
        _ = await turn(harness, "Next", [["say": "Next done."]])
        check("and not once more with the next request", harness.received.last?.contains(InstantNotes.tag) == false, otherwise: harness.received.last ?? "")

        // A timer set while Claude works, and then changed.
        await tidy(world)
        _ = await begin(world, "Long job", steps)
        _ = await say("set a timer for 5 minutes", world)
        let isSet = await waitUntil(2) { state.waiting.waits.count == 1 && !state.instant.isRunning }
        let id = state.waiting.waits.first?.id ?? "none"
        _ = await say("actually make the timer 10 minutes", world)
        _ = await ended(world)
        let heard = harness.received.last ?? ""
        check("Claude knows of a timer set while it works, when something added is about that", isSet && heard.hasPrefix("\(Prompts.addition([], background: false, spoken: SpokenWords()))\n[waiting: \(id) ")
              && heard.contains("\(InstantNotes.tag) \"set a timer for 5 minutes\"") && heard.hasSuffix("\nactually make the timer 10 minutes"), otherwise: heard)
        await tidy(world)
        _ = await turn(harness, "Next", [["say": "Next done."]])
        await tidy(world)
        _ = await begin(world, "Long job", steps)
        _ = await say("the blue one", world)
        _ = await ended(world)
        check("with nothing to tell, only the words go", harness.received.last == Prompts.addition(["the blue one"], background: false, spoken: SpokenWords()), otherwise: harness.received.last ?? "")
    }

    // MARK: Giving way

    /// The user speaks up while Claude brings an app forward to choose something from its menus.
    private func testGivingWayAtTheLastMoment(_ world: SeamsWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidy(world)
        let numbers = MenuApp(processID: 600, name: "Numbers", bundleID: "test.wingsuit.numbers")
        var front = MenuApp(processID: 500, name: "Pages", bundleID: "test.wingsuit.pages")
        let chosen = Locked<Int>(0)
        state.router.menuHooks = MenuHooks(
            appInFront: { front }, app: { _ in numbers },
            bringForward: { app in
                await snooze(1.2)
                front = app
            },
            menus: { _ in
                MenuSource(bar: { _ in MenuLevel(nodes: [MenuNode(id: 1)], entries: [MenuEntry(title: "File", hasSubmenu: true)], count: 1) },
                           under: { _, _ in MenuLevel(nodes: [MenuNode(id: 2)], entries: [MenuEntry(title: "Print…")], count: 1) },
                           now: { MenuPlace(title: $0.id == 1 ? "File" : "Print…", isEnabled: true, count: 1) },
                           press: { _ in
                               chosen.withValue { $0 += 1 }
                               return true
                           })
            })
        let results = harness.toolResults.count
        _ = await begin(world, "Print it", [["then": [[["say": "Not printing"]]]], ["tool": "choose_menu", "args": ["app": "Numbers", "path": ["File", "Print…"]]], ["say": "Printed"]])
        await snooze(0.4)
        let heard = await beginSaying("not that one", world)
        await snooze(1.5)
        let held = chosen.withValue { $0 } == 0
        _ = await finishSaying(world)
        _ = await ended(world)
        let result = harness.toolResults.dropFirst(results).first?.text ?? ""
        check("a menu item isn't chosen once the user speaks up, however far Claude has got with it", heard && held && chosen.withValue { $0 } == 0
              && result.hasPrefix(ToolRouter.userSpokeMidwayMessage) && harness.lastAssistantText == "Not printing", otherwise: "chosen \(chosen.withValue { $0 }) times; \(result.prefix(160)); \(harness.summary())")

        // The same in a list, with something done by then: that isn't done again.
        await tidy(world)
        let reads = Locked<Bool>(false)
        state.router.menuHooks = MenuHooks(appInFront: { numbers }, app: { _ in numbers }, bringForward: { _ in }, menus: { _ in
            MenuSource(bar: { _ in
                           reads.withValue { $0 = true }
                           Thread.sleep(forTimeInterval: 1.2)
                           return MenuLevel(nodes: [MenuNode(id: 1)], entries: [MenuEntry(title: "File", hasSubmenu: true)], count: 1)
                       },
                       under: { _, _ in MenuLevel(nodes: [MenuNode(id: 2)], entries: [MenuEntry(title: "Print…")], count: 1) },
                       now: { MenuPlace(title: $0.id == 1 ? "File" : "Print…", isEnabled: true, count: 1) }, press: { _ in true })
        })
        let earlier = harness.toolResults.count
        _ = await begin(world, "Print it", [["then": [[["say": "Not printing"]]]], ["tool": "screenshot"],
                                            ["tool": "do_actions", "args": ["actions": [["action": "click", "x": 300, "y": 40], ["action": "choose_menu", "path": ["File", "Print…"]]]]], ["say": "Printed"]])
        _ = await waitUntil(8) { reads.withValue { $0 } }
        _ = await beginSaying("not that one", world)
        await snooze(1.5)
        _ = await finishSaying(world)
        _ = await ended(world)
        let told = harness.toolResults.dropFirst(earlier).last { $0.tool == "do_actions" }?.text ?? ""
        check("in a list, Claude is told to do only what is left of it", told.contains("Did 1 of 2") && told.contains(ToolRouter.userSpokeMidway) && !told.contains(ToolRouter.userSpoke),
              otherwise: String(told.prefix(400)))
        state.router.menuHooks = .none
    }

    private func testOpeningTheChatToLook(_ world: SeamsWorld) async {
        let (state, harness, panel) = (world.state, world.harness, world.harness.panel)
        func pressTwice() {
            for _ in 0..<2 {
                state.hotKeyDown()
                state.hotKeyUp()
            }
        }
        await tidy(world)
        _ = await begin(world, "Click the button", [["tool": "screenshot"], ["sleep": 1.5], click(300), ["sleep": 9], ["say": "Clicked it"]])
        let since = SpeechController.clock()
        pressTwice()
        let opened = await waitUntil(2) { panel.isVisible && state.typesWhileWorking }
        _ = await waitUntil(3) { world.clicks == [300] }
        let took = SpeechController.clock() - since
        check("opening the chat with the shortcut holds Claude up for a few seconds only", opened && took > 3 && took < Floor.openingLingers + 2.5,
              otherwise: "opened \(opened), \(took) s, \(world.clicks)")
        await tidy(world)
        _ = await begin(world, "Click the button", [["tool": "screenshot"], ["sleep": 1.5], click(300), ["sleep": 9], ["say": "Clicked it"]])
        pressTwice()
        _ = await waitUntil(2) { panel.isVisible && state.typesWhileWorking }
        await snooze(state.doublePressInterval + 0.1)
        pressTwice()
        check("the same once more puts it away again, and nothing holds Claude up", await waitUntil(1) { !panel.isVisible } && state.router.talk.isQuiet && state.phase == .working,
              otherwise: "visible \(panel.isVisible), quiet \(state.router.talk.isQuiet)")
        await snooze(state.doublePressInterval + 0.1)
        pressTwice()
        _ = await waitUntil(2) { panel.isVisible && state.typesWhileWorking }
        state.editDraft("the other")
        await snooze(state.doublePressInterval + 0.1)
        pressTwice()
        await snooze(0.3)
        check("but not with something written there", panel.isVisible && state.draft == "the other", otherwise: "visible \(panel.isVisible), “\(state.draft)”; \(harness.summary())")

        // In a chat that was open already, or with something written, the shortcut is for writing.
        for draft in ["also tell", ""] {
            await tidy(world)
            _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 5], ["say": "Finished"]])
            state.showPanel(focus: false)
            state.editDraft(draft)
            await snooze(0.2)
            pressTwice()
            let hasKeyboard = await waitUntil(2) { panel.isKey && state.typesWhileWorking }
            let floor = state.router.talk.floor, now = SpeechController.clock()
            check("with “\(draft)” in a chat that is open already, the shortcut gives the user as long as anyone who writes",
                  hasKeyboard && !floor.onlyLooks && floor.isTaken(at: now + Floor.openingLingers + 3), otherwise: "keyboard \(hasKeyboard), only looks \(floor.onlyLooks)")
        }

        // Opened to look in the middle of a long text: the keyboard goes to the chat, and Claude goes on by itself.
        await tidy(world)
        let results = harness.toolResults.count
        _ = await begin(world, "Type it", [["tool": "type_text", "args": ["text": .string(String(repeating: "abcdefghij ", count: 90))]],
                                           ["tool": "type_text", "args": ["text": "the rest"]], ["say": "Typed it"]])
        await snooze(0.6)
        pressTwice()
        let finished = await waitUntil(20) { state.phase == .idle }
        let typed = harness.toolResults.dropFirst(results).filter { $0.tool == "type_text" }.map(\.text)
        check("whoever only looks while Claude types keeps nobody waiting: it is told to go on, and has the keyboard again", finished && typed.count == 2
              && typed.first?.contains(ToolRouter.userOnlyLooked) == true && typed.last?.hasPrefix("Typed") == true && harness.lastAssistantText == "Typed it",
              otherwise: "\(typed.map { $0.prefix(200) }); \(harness.summary())")

        // What the chat says meanwhile.
        await tidy(world)
        _ = await begin(world, "Wait for it", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [["action": "click", "x": 300, "y": 40], ["action": "wait", "seconds": 3]]]],
                                               ["sleep": 0.5], ["tool": "wait", "args": ["seconds": 3]], ["say": "There"]])
        var said: [String] = []
        _ = await waitUntil(12) {
            if said.last != state.workingLine { said.append(state.workingLine) }
            return state.phase == .idle
        }
        let waits = said.filter { $0.hasPrefix("Waiting") }
        check("the chat says that Claude waits, in a list and by itself, in the same words", waits == ["Waiting a moment…", "Waiting a moment…"] && world.clicks == [300], otherwise: "\(said)")
        await tidy(world)
    }

    // MARK: Input methods

    private func testHalfMadeCharacters(_ world: SeamsWorld) async {
        let (state, panel) = (world.state, world.harness.panel)
        let anywhere = NSRange(location: NSNotFound, length: 0)
        func write(_ typed: String, _ open: String) async -> Bool {
            await tidy(world)
            state.router.input.inputMethodForTesting = true
            state.showPanel(focus: true)
            _ = await waitUntil(2) { panel.isKey && panel.window.firstResponder is NSTextView }
            guard let editor = panel.window.firstResponder as? NSTextView else { return false }
            if !typed.isEmpty { editor.insertText(typed, replacementRange: anywhere) }
            editor.setMarkedText(open, selectedRange: NSRange(location: 1, length: 0), replacementRange: anywhere)
            await snooze(0.2)
            return editor.hasMarkedText() && state.draft == typed
        }
        for cancels in [true, false] {
            let isWritten = await write("안", "녕")
            state.toggleVoice()
            _ = await waitUntil(2) { state.voiceState == .listening }
            state.speech.rehearse(hearing: "hello there")
            await snooze(0.2)
            let shown = state.draft
            if cancels { state.cancelVoice() }
            check("a syllable still being put together stays when the user \(cancels ? "gives up talking" : "says the rest")", isWritten && shown == "안녕 hello there"
                  && (!cancels || state.draft == "안녕"), otherwise: "written \(isWritten), “\(shown)”, then “\(state.draft)”")
            state.cancelVoice()
        }
        // All of what is written may still be open: listening on would take it away.
        state.setKeepsListeningAfterReplies(true)
        let isWritten = await write("", "に")
        state.listenOnAfterInstantAnswer()
        check("Wingsuit doesn't listen on over something half written in the chat", isWritten && state.voiceState == .off, otherwise: "\(isWritten), \(state.voiceState)")
        state.cancelVoice()
        state.setKeepsListeningAfterReplies(false)
        state.router.input.inputMethodForTesting = nil
        (panel.window.firstResponder as? NSTextView)?.unmarkText()
        await tidy(world)
    }

    // MARK: Updates, and the pill

    private func testNewsAndUpdates(_ world: SeamsWorld) async {
        let (state, waiting) = (world.state, world.state.waiting)
        await tidy(world)
        waiting.lastNewsAt = nil
        check("with no news, nothing of it holds an update up", !state.newsWaitsForTheUser)
        setTimer(world, 1, "Oven")
        _ = await waitUntil(3) { waiting.hasNews }
        check("nor does a timer that has rung, with a notification: every day one would hold it up for ever", waiting.hasNews && !state.newsWaitsForTheUser)
        state.showPanel(focus: false)
        await tidy(world)
        setTimer(world, 1, "Oven", then: "Open the door")
        _ = await waitUntil(3) { waiting.waits.first?.happenedAt != nil }
        _ = await say("never mind", world)
        check("what Claude left to the user does, with its Do It Now button", state.newsWaitsForTheUser, otherwise: "\(world.rows.map(\.kind))")
        setTimer(world, 1, "Oven")
        _ = await waitUntil(3) { waiting.hasNews }
        waiting.hands = { Hands(sinceKey: 60, sinceClick: 60) }
        waiting.lastNewsAt = Date().addingTimeInterval(-3600)
        check("a line nobody has seen yet does, as it goes with the chat", waiting.hasNews && state.newsWaitsForTheUser)
        waiting.lastNewsAt = Date().addingTimeInterval(-25 * 3600)
        check("but not for ever", !state.newsWaitsForTheUser)
        state.showPanel(focus: false)
        waiting.lastNewsAt = Date().addingTimeInterval(-3600)
        check("nor once the chat was open with the user there", !waiting.hasNews && !state.newsWaitsForTheUser)
        waiting.lastNewsAt = Date().addingTimeInterval(-10)
        check("after a moment to read it", state.newsWaitsForTheUser)
        waiting.hands = { .away }
        waiting.lastNewsAt = Date().addingTimeInterval(-3600)
        check("an open chat with nobody at the Mac since has not been read", state.newsWaitsForTheUser)
        waiting.lastNewsAt = nil
        await tidy(world)
    }

    private func testPill(_ world: SeamsWorld) async {
        let state = world.state, pill = state.instant.pill
        await tidy(world)
        var sizes: [CGSize] = []
        for size in [ChatSize.standard, .large] {
            state.setChatSize(size)
            _ = state.sendWithChatClosed("volume 40", mode: .act)
            _ = await waitUntil(2) { pill.isShowing }
            sizes.append(pill.frames.first?.size ?? .zero)
            await tidy(world)
        }
        let scale = ChatSize.large.scale / ChatSize.standard.scale
        check("the pill is as large as the chat is set to be", sizes[0].width > 60 && abs(sizes[1].width / sizes[0].width - scale) < 0.06 && abs(sizes[1].height / sizes[0].height - scale) < 0.08,
              otherwise: "\(sizes), \(scale)")
        let windows = NSApp.windows.filter { pill.windowNumbers.contains($0.windowNumber) }
        check("and shows above games that fill the screen, as the listening dot does", !windows.isEmpty && windows.allSatisfy { $0.level == .screenSaver })
    }
}
