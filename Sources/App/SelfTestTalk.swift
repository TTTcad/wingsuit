import AppKit

/// What this group plays and records.
@MainActor
private final class TalkWorld {
    let harness: TestHarness
    let scale: CGFloat
    /// Where Claude clicked, in pixels of the picture; how many keys it pressed; and the sounds that played.
    var clicks: [Int] = []
    var keys = 0
    /// Those that went while the chat had the keyboard, where they would come to nothing.
    var keysInChat = 0
    var sounds: [ListeningSound] = []
    var alerts: [AlertSound] = []
    /// The rows that were in the chat before the part of the test going on.
    private var earlierRows: Set<UUID> = []

    init(_ harness: TestHarness, picture: CGImage) {
        self.harness = harness
        scale = Displays.bounds(CGMainDisplayID()).width / CGFloat(picture.width)
    }

    var state: AppState { harness.state }

    func forget() {
        clicks = []
        keys = 0
        keysInChat = 0
        sounds = []
        alerts = []
        earlierRows = Set(state.items.map(\.id))
    }

    /// The rows added to the chat since.
    var newItems: [TranscriptItem] { state.items.filter { !earlierRows.contains($0.id) } }
    var rows: [TranscriptItem.Kind] { newItems.map(\.kind) }
    /// What was added to the request, as the chat shows it.
    var additions: [String] {
        newItems.filter(\.isAddition).compactMap { if case .user(let text) = $0.kind { return text } else { return nil } }
    }
}

extension SelfTest {
    // MARK: - Talking to Claude while it works

    /// What the user says or types while Claude works on a request: it goes to Claude as part of that, stops it, or
    /// answers its question; and Claude does nothing on the Mac meanwhile. In safe mode only: the test plays the part of
    /// the microphone, and clicks and keys are recorded, not made. The stand-in for Claude Code takes what it is sent
    /// during a turn both ways it can: in that turn, or in one of its own.
    func testTalking() async {
        guard SafeMode.isOn else {
            skip("talking while Claude works", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness(), let picture = practicePicture() else {
            check("the whole app, with a stand-in for Claude Code and a practice picture", false)
            return
        }
        let state = harness.state
        let world = TalkWorld(harness, picture: picture)
        let pictureBefore = state.router.capturer.pictureForTesting
        let recorderBefore = state.router.input.recorder
        let listeningSoundsBefore = state.playListeningSound
        let alertSoundsBefore = state.playAlertSound
        let timingsBefore = state.pressOnceTimings
        let focusBefore = state.router.keyboardFocus
        let doneSoundBefore = state.playsDoneSound
        let askLevelBefore = state.askLevel
        let usualWaits = (sure: state.router.talk.longestUntilAnotherTurn, unsure: state.router.talk.longestWhenUnsure)
        state.router.capturer.pictureForTesting = picture
        state.router.input.recorder = { [world] event in
            if event.type == .leftMouseDown { world.clicks.append(Int((event.location.x / world.scale).rounded())) }
            if event.type == .keyDown {
                world.keys += 1
                if world.harness.panel.isKey { world.keysInChat += 1 }
            }
        }
        state.playListeningSound = { [world] in world.sounds.append($0) }
        state.playAlertSound = { [world] in world.alerts.append($0) }
        // Whatever whoever is at the Mac does meanwhile.
        state.router.keyboardFocus = { KeyboardFocus(app: 4242, clicks: 0) }
        state.pressOnceTimings = ListeningTimings(firstWords: 1.4, longestWithoutWords: 3, quiet: 1.0, longest: 20, hearsSound: true)
        state.setPressOnceToTalk(true)
        state.setPlaysListeningSounds(true)
        state.setPlaysDoneSound(true)
        state.setOpensBarWhileTalking(false)
        state.setKeepsListeningAfterReplies(false)
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        state.mode = .act
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] {
            state.presence.center.post(name: name, object: nil)
        }
        await tidyUp(world)
        defer {
            state.router.capturer.pictureForTesting = pictureBefore
            state.router.input.recorder = recorderBefore
            state.playListeningSound = listeningSoundsBefore
            state.playAlertSound = alertSoundsBefore
            state.pressOnceTimings = timingsBefore
            state.router.keyboardFocus = focusBefore
            state.setPlaysDoneSound(doneSoundBefore)
            state.router.talk.longestWait = Floor.longestWait
            state.router.talk.now = { SpeechController.clock() }
            state.router.talk.longestUntilAnotherTurn = usualWaits.sure
            state.router.talk.longestWhenUnsure = usualWaits.unsure
            state.router.input.inputMethodForTesting = nil
            state.setAskLevel(askLevelBefore)
            harness.setLeavesAdditions(false)
            harness.setLosesAdditions(false)
            harness.setSaysLittle(false)
            harness.setSaysNothing(false)
            harness.setSaysBack(false)
            harness.setControlDelay(nil)
            state.draft = ""
            state.tray.clear()
            state.showPanel(focus: false)
        }

        await testSayingSomethingMore(world)
        await testSayingNothing(world)
        await testAddingAtTheEnd(world)
        await testAddingInOtherMoments(world)
        await testGivingWayPartWay(world)
        await testStoppingWithWords(world)
        await testStopWithSomethingUnread(world)
        await testAnsweringByVoice(world)
        await testTypingWhileWorking(world)
        await testWhoHasTheKeyboard(world)
        await testNothingIsLost(world)
        await testRequestsThatFail(world)
        await testAdditionsAfterwards(world)
        await testInstantWhileWorking(world)
    }

    // MARK: Helpers

    /// Idle, with the chat closed and nothing in it.
    private func tidyUp(_ world: TalkWorld) async {
        let state = world.state
        if state.phase != .idle { state.stop() }
        _ = await waitUntil(5) { state.phase == .idle }
        state.cancelVoice()
        state.draft = ""
        state.tray.clear()
        state.setHint(nil)
        state.hidePanel()
        world.forget()
    }

    private func click(_ x: Int, echo: Bool = false) -> JSONValue {
        ["tool": "click", "args": ["x": .int(x), "y": 40], "echo": .bool(echo)]
    }

    /// Asks for something with the chat closed, and waits until Claude is at it.
    private func begin(_ world: TalkWorld, _ words: String, _ steps: JSONValue, mode: AssistMode = .act) async -> Bool {
        let received = world.harness.received.count
        guard world.state.sendWithChatClosed(TestHarness.request(words, steps), mode: mode) else { return false }
        return await waitUntil(5) { world.harness.received.count > received }
    }

    private func press(_ state: AppState) {
        state.hotKeyDown()
        state.hotKeyUp()
    }

    /// Presses the shortcut and says `words`, and leaves it at that.
    private func beginSaying(_ words: String?, _ world: TalkWorld) async -> Bool {
        let state = world.state
        press(state)
        guard await waitUntil(2, { state.voiceState == .listening }) else { return false }
        if let words { state.speech.rehearse(hearing: words) }
        return true
    }

    /// Presses the shortcut again, which sends what was said.
    private func finishSaying(_ world: TalkWorld, isComplete: Bool = true) async -> Bool {
        let state = world.state
        if state.voiceState == .listening {
            await snooze(state.doublePressInterval + 0.05)    // not so soon that it is a double press
            if state.voiceState == .listening { press(state) }
        }
        guard await waitUntil(3, { state.voiceState == .finishing }) else { return state.voiceState == .off }
        if isComplete { state.speech.rehearse(hearing: nil, isFinal: true) } else { state.speech.rehearse(trouble: .other("Cut off")) }
        return await waitUntil(2) { state.voiceState == .off }
    }

    /// Says something with a press of the shortcut, and sends it with another.
    private func say(_ words: String, _ world: TalkWorld) async -> Bool {
        guard await beginSaying(words, world) else { return false }
        return await finishSaying(world)
    }

    private func ended(_ world: TalkWorld, _ seconds: Double = 8) async -> Bool {
        await waitUntil(seconds) { world.state.phase == .idle }
    }

    /// As if this many seconds went by at once, as far as giving way to the user is concerned.
    private func letTimePass(_ seconds: Double, _ world: TalkWorld) {
        let clock = world.state.router.talk.now
        world.state.router.talk.now = { clock() + seconds }
    }

    /// Text that takes Claude about 15 seconds to type.
    private static let longText = String(repeating: "lorem ipsum ", count: 200)

    // MARK: Saying something more

    /// “No, the other one”: Claude, about to click, doesn't, and goes on with what it was told, in the same request.
    private func testSayingSomethingMore(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        // Taken in during the turn, or left for one of its own; said back or not.
        for (leaves, saysBack, how) in [(false, false, "in the same turn"), (false, true, "also when it says so itself"),
                                        (true, false, "or in one of its own")] {
            await tidyUp(world)
            harness.setLeavesAdditions(leaves)
            harness.setSaysBack(saysBack)
            let results = harness.toolResults.count
            let received = harness.received.count
            let begun = await begin(world, "Click the button", [
                ["then": [[click(600), ["say": "Clicked the other one"]]]],
                ["tool": "screenshot"], ["sleep": 3.5], click(300), ["say": "Clicked the first one"],
            ])
            _ = await waitUntil(5) { harness.toolResults.count > results }    // the screenshot
            let heard = await beginSaying("no, the other one", world)
            let gaveWay = await waitUntil(2) { state.router.talk.floor.isTalking && state.router.talk.floor.hasWords }
            check("while Claude works, a press of the shortcut listens, with the dot, and Claude gives way (\(how))",
                  begun && heard && gaveWay && state.phase == .working && state.listeningDot.isShowing && !harness.panel.isVisible)
            let sent = await finishSaying(world)
            check("what was said shows where it was said, marked as added, and the chat says Claude takes it in",
                  sent && world.additions.last == "no, the other one" && state.phase == .working
                      && state.statusLine == AppState.takingInLine && !harness.panel.isVisible && state.draft.isEmpty,
                  "\(world.additions), \(state.statusLine)")
            check("with the sounds for listening", world.sounds == [.start, .stop], "\(world.sounds.map(\.rawValue))")
            let done = await ended(world)
            let clickResults = harness.toolResults.dropFirst(results).filter { $0.tool == "click" }.map(\.text)
            let messages = Array(harness.receivedMessages.dropFirst(received))
            check("the click Claude was about to make is not made, the other one is, and the request ends once (\(how))",
                  done && harness.lastAssistantText == "Clicked the other one" && world.clicks == [600] && clickResults.first == ToolRouter.userSpokeMessage && world.alerts == [.done],
                  "clicks \(world.clicks); \(clickResults.map { $0.prefix(60) }); \(harness.summary())")
            check("Claude Code gets the words once, as the user's own, to read as soon as it can",
                  messages.count == 2 && messages.last?["text"] == .string(Prompts.addition(["no, the other one"], background: false, spoken: SpokenWords()))
                      && messages.last?["priority"] == "next" && messages.last?["origin"]?["kind"] == "human"
                      && messages.last?["mid_turn"] == .bool(!leaves) && messages.last?["uuid"]?.stringValue?.isEmpty == false
                      && messages.first?["uuid"]?.stringValue?.isEmpty == false && messages.first?["priority"] == .null,
                  "\(messages.map { $0.serializedString().prefix(300) })")
            check("the history keeps them with the request",
                  state.history.entries.first?.additions == ["no, the other one"] && state.history.entries.first?.outcome == .done,
                  "\(state.history.entries.first?.additions ?? [])")
            check("and the chat stays closed, with word of the reply in the menu bar", !harness.panel.isVisible && state.replyWaiting)
        }
        harness.setLeavesAdditions(false)
        harness.setSaysBack(false)
        // What was not done shows as such, not as something that failed.
        let states = state.items.map(\.kind).compactMap { if case .action(let title, _, let state) = $0, title == "Clicking" { return state } else { return nil } }
        check("a click held back is not shown as one that failed", states.suffix(2) == [.stopped, .done], "\(states)")
    }

    /// A press of the shortcut, then nothing: the action that waited is done as if nothing had happened.
    private func testSayingNothing(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidyUp(world)
        let received = harness.received.count
        _ = await begin(world, "Click", [["tool": "screenshot"], ["sleep": 1.2], click(300, echo: true)])
        let listens = await beginSaying(nil, world)
        let waits = await waitUntil(3) { state.claudeWaitsForUser }
        check("an action waits while the user has the floor, and the chat says so",
              listens && waits && world.clicks.isEmpty && state.workingLine == AppState.waitingForYouLine, state.workingLine)
        let finishing = await waitUntil(3) { state.voiceState == .finishing }
        state.speech.rehearse(hearing: nil, isFinal: true)
        let done = await ended(world)
        check("when nothing is said, it is done after all, and Claude hears nothing of it",
              finishing && done && world.clicks == [300] && harness.received.count == received + 1 && !state.claudeWaitsForUser
                  && world.additions.isEmpty && (harness.lastAssistantText ?? "").hasPrefix("RESULT Clicked."), harness.lastAssistantText ?? "")

        // From the press on, whether the microphone is on already or not.
        await tidyUp(world)
        let startedAsUsual = state.speech.onStarted
        let screenshots = harness.toolResults.count
        _ = await begin(world, "Click", [["tool": "screenshot"], ["sleep": 1.2], click(300)])
        _ = await waitUntil(5) { harness.toolResults.count > screenshots }
        await snooze(0.5)
        state.speech.onStarted = { Task { @MainActor in await snooze(2); startedAsUsual?() } }    // as with a Bluetooth headset
        press(state)
        check("Claude gives way from the press on, not only once a second press can't come any more", !state.router.talk.isQuiet
              && state.voiceState == .starting && world.clicks.isEmpty, "\(state.voiceState), clicks \(world.clicks)")
        let heldUp = await waitUntil(3) { state.claudeWaitsForUser }
        check("nor only once the microphone is on, which can take a while", heldUp && state.voiceState == .starting && world.clicks.isEmpty,
              "\(state.voiceState), clicks \(world.clicks)")
        state.speech.onStarted = startedAsUsual
        state.cancelVoice()
        check("cancelled, it goes on", await ended(world) && world.clicks == [300], "\(world.clicks)")
        // With “Press once to talk” off, it can't be told yet whether the press is a tap.
        await tidyUp(world)
        state.setPressOnceToTalk(false)
        _ = await begin(world, "Busy", [["sleep": 1.5], ["say": "Done"]])
        state.hotKeyDown()
        check("so also while the shortcut may only be tapped", !state.router.talk.isQuiet && state.voiceState == .off)
        state.hotKeyUp()
        state.setPressOnceToTalk(true)
        _ = await ended(world)

        // Two presses open the chat, to type: it gets the keyboard, and Claude gives way. So does a tap with the switch off.
        for taps in [false, true] {
            await tidyUp(world)
            state.setPressOnceToTalk(!taps)
            _ = await begin(world, "Click", [["then": [[click(600), ["say": "Clicked the other one"]]]], ["tool": "screenshot"], ["sleep": 1.5], click(300),
                                             ["say": "Clicked the first one"]])
            press(state)
            if !taps { press(state) }
            let ready = await waitUntil(2) { harness.panel.isKey && state.typesWhileWorking }
            check("\(taps ? "a tap, with the switch off, opens" : "two presses open") the chat ready to type, and Claude gives way",
                  ready && harness.panel.isVisible && state.voiceState == .off && !state.router.talk.isQuiet
                      && state.addingPlaceholder == "Add something…", "key \(harness.panel.isKey), \(state.voiceState)")
            state.editDraft("no, the other one")
            state.submitDraft()
            check("what is typed then goes to Claude", await ended(world) && world.clicks == [600] && world.additions == ["no, the other one"],
                  "\(world.clicks); \(harness.summary())")
        }
        state.setPressOnceToTalk(true)

        // Someone who goes on talking: Claude is told so, instead of waiting for ever.
        await tidyUp(world)
        state.router.talk.longestWait = 1
        let results = harness.toolResults.count
        _ = await begin(world, "Click", [["tool": "screenshot"], ["sleep": 1.5], click(300), ["say": "I'll wait"], ["sleep": 3]])
        _ = await beginSaying("so what I meant", world)
        let story = Task { @MainActor in
            var words = "so what I meant"
            while !Task.isCancelled {
                await snooze(0.4)
                words += " was"
                state.speech.rehearse(hearing: words)
            }
        }
        let told = await waitUntil(5) { harness.toolResults.dropFirst(results).contains { $0.text == ToolRouter.userStillTalksMessage } }
        story.cancel()
        check("an action does not wait for ever for someone who goes on talking: Claude is told", told && world.clicks.isEmpty
              && state.voiceState == .listening, "\(harness.toolResults.last?.text.prefix(80) ?? "")")
        state.router.talk.longestWait = Floor.longestWait
        state.stop()
        check("Stop ends listening as well, without a sound", state.voiceState == .off && world.sounds == [.start])
    }

    /// Words that come when Claude has no more tools to use: they start a turn of their own, in the same request.
    private func testAddingAtTheEnd(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidyUp(world)
        let received = harness.received.count
        _ = await begin(world, "Write to Sam", [["then": [[["sleep": 0.8], ["say": "Printed it too"]]]], ["sleep": 3], ["say": "Wrote to Sam"]])
        let said = await say("and print it", world)
        let first = await waitUntil(6) { harness.lastAssistantText == "Wrote to Sam" }
        let goesOn = state.phase == .working
        let done = await ended(world)
        check("something added as Claude finishes is answered too, before the request is over",
              said && first && goesOn && done && harness.lastAssistantText == "Printed it too"
                  && harness.receivedMessages.last?["mid_turn"] == .bool(false) && harness.received.count == received + 2
                  && world.alerts == [.done], harness.summary())
        check("in the same conversation, and the same entry of the history",
              state.history.entries.first?.additions == ["and print it"] && state.history.entries.first?.reply == "Printed it too")

        // Still being said when Claude is done: a request like any other, and no sound in the middle of it.
        await tidyUp(world)
        state.pressOnceTimings.quiet = 6    // they are still talking when Claude is done
        _ = await begin(world, "Open the notes", [["sleep": 1.6], ["say": "Opened"]])
        _ = await beginSaying(TestHarness.request("now sort them", [["say": "Sorted"]]), world)
        let over = await waitUntil(5) { state.phase == .idle }
        let quiet = world.alerts.isEmpty && state.voiceState == .listening
        _ = await finishSaying(world)
        let answered = await waitUntil(6) { harness.lastAssistantText == "Sorted" && state.phase == .idle }
        check("said too late for that, it goes as the next request, and the done sound does not talk over the user",
              over && quiet && answered && world.additions.isEmpty && (harness.received.last ?? "").contains("[mode: do]"),
              "\(world.alerts.count) alerts; \(harness.summary())")
        state.pressOnceTimings.quiet = 1
        // “Stop”, when there is nothing left to stop.
        await tidyUp(world)
        let before = harness.received.count
        _ = await begin(world, "Open the notes", [["sleep": 1.6], ["say": "Opened"]])
        _ = await beginSaying("stop", world)
        _ = await waitUntil(5) { state.phase == .idle }
        _ = await finishSaying(world)
        await snooze(0.3)
        check("“stop” that comes too late asks Claude nothing", harness.received.count == before + 1 && state.phase == .idle
              && state.draft.isEmpty, harness.summary())
    }

    // MARK: When it can be said

    private func testAddingInOtherMoments(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)

        // Before the request itself has reached Claude: they go together.
        await tidyUp(world)
        harness.setStartUpTime(1.5)
        let launches = harness.launches.count
        state.startNewConversation()
        _ = await waitUntil(5) { harness.launches.count > launches }
        var received = harness.received.count
        _ = state.sendWithChatClosed(TestHarness.request("Open Safari", [["say": "Opened Chrome"]]), mode: .act)
        state.draft = "no, Chrome"
        state.submitDraft()
        let notSentYet = harness.received.count == received && !state.turnWasSent
        _ = await ended(world, 12)
        harness.setStartUpTime(nil)
        let message = harness.received.last ?? ""
        check("something added before the request has reached Claude goes along with it",
              notSentYet && harness.received.count == received + 1 && message.contains("Open Safari")
                  && message.hasSuffix("\n\n\(Prompts.additionTag)\nno, Chrome") && world.additions == ["no, Chrome"],
              "\(harness.received.count - received) sent; \(message.suffix(60))")

        // Several, one after another: together, in the order they were said.
        await tidyUp(world)
        received = harness.received.count
        _ = await begin(world, "Look", [["tool": "wait", "args": ["seconds": 4]], ["say": "Looked"]])
        _ = await waitUntil(3) { state.router.isTurnActive && state.statusLine.hasPrefix("Waiting") }
        for words in ["the blue one", "no, green"] {
            state.draft = words
            state.submitDraft()
        }
        _ = await ended(world)
        check("several are given to Claude together, in order", harness.receivedMessages.last?["text"]
              == .string(Prompts.addition(["the blue one", "no, green"], background: false)) && harness.received.count == received + 2, harness.received.last ?? "")

        // While a tool that isn't Wingsuit's is at work: Claude Code gets them at once.
        await tidyUp(world)
        _ = await begin(world, "Search", [["search": 3.5], ["say": "Found it"]])
        _ = await waitUntil(3) { world.rows.contains { if case .action = $0 { return true } else { return false } } }
        let said = await say("only this year", world)
        let handedOver = await waitUntil(1) { state.router.talk.additions.waiting.isEmpty && state.router.talk.additions.areUnread }
        _ = await ended(world)
        check("said during a search of Claude Code's own, it is taken in once that is done", said && handedOver
              && harness.receivedMessages.last?["mid_turn"] == .bool(true) && world.rows.contains(.assistant("HEARD only this year"))
              && harness.lastAssistantText == "Found it", harness.summary())

        // In the other modes.
        await tidyUp(world)
        _ = await begin(world, "What is this?", [["tool": "screenshot"], ["sleep": 2.5], ["tool": "screenshot"], ["say": "A chart"]], mode: .answer)
        _ = await say("in French", world)
        _ = await ended(world)
        check("in “Just answer”, the same", world.rows.contains(.assistant("HEARD in French")) && harness.lastAssistantText == "A chart",
              harness.summary())
        await tidyUp(world)
        let circle: JSONValue = ["tool": "highlight", "args": ["items": [["x": 300, "y": 300, "label": "File"]]]]
        let other: JSONValue = ["tool": "highlight", "args": ["items": [["x": 600, "y": 300, "label": "Edit"]]]]
        _ = await begin(world, "How do I copy?", [["then": [[other, ["say": "Click Edit"]]]], ["tool": "screenshot"], ["sleep": 2.5], circle,
                                                  ["say": "Click File"]], mode: .guide)
        _ = await say("with the menu", world)
        _ = await ended(world)
        check("in “Show me how”, a circle Claude was about to draw is not drawn, and the step is the one it shows then",
              state.overlay.model.highlights.map(\.label) == ["Edit"] && state.stepIsWaiting && harness.lastAssistantText == "Click Edit",
              "\(state.overlay.model.highlights.map(\.label)); \(harness.summary())")
        state.dismissHighlights()

        // Voice that was never allowed yet: macOS is not made to ask in the middle of what Claude does.
        await tidyUp(world)
        _ = await begin(world, "Busy", [["sleep": 2.5], ["say": "Done"]])
        state.setup.override?.voice = .notAsked
        state.setup.refreshPermissions()
        press(state)
        let opened = await waitUntil(2) { harness.panel.isVisible }
        check("the first time ever, a press while Claude works opens the chat and says to wait, rather than have macOS ask",
              opened && state.voiceState == .off && !state.speech.isActive && state.hint?.text == AppState.voiceLaterHint,
              state.hint?.text ?? "no remark")
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()

        // With “Press once to talk” off, holding the shortcut talks.
        await tidyUp(world)
        state.setPressOnceToTalk(false)
        _ = await begin(world, "Busy", [["sleep": 3], ["tool": "screenshot"], ["say": "Done"]])
        state.hotKeyDown()
        let holds = await waitUntil(3) { state.voiceState == .listening && state.pushToTalkActive }
        state.speech.rehearse(hearing: "said while holding")
        state.hotKeyUp()
        _ = await waitUntil(2) { state.voiceState == .finishing }
        state.speech.rehearse(hearing: nil, isFinal: true)
        _ = await ended(world)
        check("with “Press once to talk” off, holding the shortcut talks to Claude at work", holds
              && world.rows.contains(.assistant("HEARD said while holding")), harness.summary())
        state.setPressOnceToTalk(true)
    }

    // MARK: Simple things

    /// “Volume up” and the like are done at once, while Claude goes on with what it is doing and hears nothing of them.
    private func testInstantWhileWorking(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        guard let hands = state.instant.hands as? InstantStandIn else {
            check("in safe mode a stand-in takes the place of the Mac", false)
            return
        }
        await tidyUp(world)
        state.setDoesSimpleThingsInstantly(true)
        state.instant.catalog.use([InstantApp(bundleID: "com.apple.Safari", name: "Safari")])
        hands.sound = InstantVolume(level: 0.5)
        hands.forget()
        _ = state.waiting.stopAll()
        defer {
            state.setDoesSimpleThingsInstantly(false)
            state.instant.pill.hide()
            _ = state.waiting.stopAll()
            hands.sound = InstantVolume(level: 0.5)
            hands.forget()
        }
        func lines() -> [String] { world.rows.compactMap { if case .instant(let row) = $0 { return row.text } else { return nil } } }

        let received = harness.receivedMessages.count
        var begun = await begin(world, "Click the button", [["tool": "screenshot"], ["sleep": 3.5], click(300), ["say": "Clicked it"]])
        let said = await say("volume 40", world)
        let isDone = await waitUntil(2) { lines() == ["Volume 40%."] }
        check("a simple thing said while Claude works is done at once", begun && said && isDone && hands.done == ["volume 40"] && state.phase == .working,
              otherwise: "\(hands.done), \(lines())")
        check("it is no part of what Claude does, and the chat stays closed", world.additions.isEmpty && state.statusLine != AppState.takingInLine
              && !harness.panel.isVisible && state.instant.pill.isShowing, otherwise: "\(world.additions), \(state.statusLine)")
        var done = await ended(world)
        check("Claude goes on, and hears nothing of it", done && world.clicks == [300] && harness.lastAssistantText == "Clicked it"
              && harness.receivedMessages.count == received + 1, otherwise: "clicks \(world.clicks); \(harness.receivedMessages.count - received) messages")

        await tidyUp(world)
        hands.forget()
        begun = await begin(world, "Click the button", [["tool": "screenshot"], ["sleep": 3], click(300), ["say": "Clicked it"]])
        state.showPanel(focus: false)
        state.draft = "mute"
        state.submitDraft()
        _ = await waitUntil(2) { !lines().isEmpty }
        check("so is one that is typed, and the text field is empty again", begun && hands.done == ["mute"] && state.draft.isEmpty && world.additions.isEmpty,
              otherwise: "\(hands.done), \(world.additions), “\(state.draft)”")
        state.draft = "set a timer for 5 minutes"
        state.submitDraft()
        _ = await waitUntil(2) { lines().count == 2 }
        check("and a timer", state.waiting.waits.first?.countdown?.seconds == 300 && lines().last == "Timer set for 5 minutes.", otherwise: "\(lines())")
        done = await ended(world)
        check("Claude's click is made all the same", done && world.clicks == [300], otherwise: "\(world.clicks)")

        await tidyUp(world)
        hands.forget()
        begun = await begin(world, "Click the button", [["then": [[["say": "Opened it"]]]], ["tool": "screenshot"], ["sleep": 3], click(300), ["say": "Clicked it"]])
        _ = await say("open Safari", world)
        check("but not what could get in Claude's way: that goes to Claude", begun && hands.done.isEmpty && world.additions == ["open Safari"], otherwise: "\(hands.done), \(world.additions)")
        _ = await ended(world)

        await tidyUp(world)
        for text in ["set a timer for 5 minutes", "set a timer for 10 minutes"] { _ = state.doInstantly(RequestWords(text), mode: .act, takesAttachments: false, spoken: false) }
        _ = await waitUntil(2) { state.waiting.waits.count >= 2 && !state.instant.isRunning }
        world.forget()
        begun = await begin(world, "Click the button", [["then": [[["say": "Which one?"]]]], ["tool": "screenshot"], ["sleep": 3], click(300), ["say": "Clicked it"]])
        _ = await say("cancel the timer", world)
        _ = await waitUntil(2) { !world.additions.isEmpty }
        check("what turns out to need Claude is added to what it is doing", begun && world.additions == ["cancel the timer"] && lines().isEmpty,
              otherwise: "\(world.additions), \(lines())")
        _ = await ended(world)

        // With a question on screen, turning the sound down is no answer to it.
        await tidyUp(world)
        hands.forget()
        begun = await begin(world, "Send it", [["tool": "screenshot"], ["tool": "request_approval", "args": ["action": "Send it"], "echo": true]])
        let asked = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        _ = await say("volume 30", world)
        _ = await waitUntil(2) { !lines().isEmpty }
        check("“volume 30” is done beside a question of Claude's, which stays there", begun && asked && hands.done == ["volume 30"] && state.approval != nil && world.additions.isEmpty,
              otherwise: "asked \(asked), \(hands.done), \(world.additions); \(harness.summary())")
        _ = await say("yes", world)
        _ = await ended(world)
        check("and can still be answered", world.rows.contains(.approval(action: "Send it", answer: .allowed)), otherwise: harness.summary())
    }

    // MARK: Something under way

    /// A list ends after the step under way, and typing stops where it is.
    private func testGivingWayPartWay(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidyUp(world)
        var results = harness.toolResults.count
        _ = await begin(world, "Click both", [
            ["tool": "screenshot"],
            ["tool": "do_actions", "args": ["actions": [
                ["action": "click", "x": 300, "y": 40], ["action": "wait", "seconds": 8], ["action": "click", "x": 600, "y": 40]]]],
            ["say": "Both clicked"],
        ])
        _ = await waitUntil(5) { world.clicks == [300] }
        await snooze(1.2)    // the wait after the click is under way
        let before = Date()
        _ = await say("only that one", world)
        _ = await ended(world)
        var result = harness.toolResults.dropFirst(results).last { $0.tool == "do_actions" }?.text ?? ""
        check("a list of actions ends after the one under way, a wait at once, and Claude hears how far it got",
              world.clicks == [300] && result.hasPrefix("Did 2 of 3: 1. Clicked. 2. Waited. Then: \(ToolRouter.userSpokeMidwayMessage)")
                  && Date().timeIntervalSince(before) < 7, "\(world.clicks); \(result.prefix(160))")

        // One message of Claude's, with a tool, a few words and another tool: Claude Code uses the first while the rest of
        // the message still comes. Claude wrote it all without what is said meanwhile.
        await tidyUp(world)
        results = harness.toolResults.count
        _ = await begin(world, "Click both", [
            ["then": [[["say": "Not that one, then"]]]], ["tool": "screenshot"],
            ["streamed": [["tool": "wait", "args": ["seconds": 6]], ["say": "And then the next one."], ["tool": "click", "args": ["x": 300, "y": 40]]]],
            ["say": "NOT READ"],
        ])
        _ = await waitUntil(5) { harness.toolResults.count > results }    // the screenshot
        await snooze(0.5)
        _ = await say("no, not that one", world)
        _ = await ended(world)
        check("words and actions of a message Claude had begun before are not taken for an answer to what was said", world.clicks.isEmpty
              && world.rows.contains(.assistant("And then the next one.")) && harness.lastAssistantText == "Not that one, then"
              && harness.toolResults.last?.text.hasPrefix(ToolRouter.userSpokeMessage) == true, "\(world.clicks); \(harness.summary())")

        // Handed over just as a search of Claude Code's own ends: too late to go along with what it found.
        await tidyUp(world)
        harness.setControlDelay(0.3)
        _ = await begin(world, "Look it up", [["then": [[["say": "Not that one, then"]]]], ["tool": "screenshot"], ["missed": true], click(300), ["say": "NOT READ"]])
        _ = await waitUntil(5) { world.rows.contains { if case .action(let title, _, .running) = $0 { return title != "Looking at your screen" } else { return false } } }
        state.draft = "no, not that one"
        state.submitDraft()
        _ = await ended(world)
        harness.setControlDelay(nil)
        check("nor is a result that came before Claude Code had them", world.clicks.isEmpty && harness.lastAssistantText == "Not that one, then"
              && harness.toolResults.last?.text.hasPrefix(ToolRouter.userSpokeMessage) == true, "\(world.clicks); \(harness.summary())")

        // Typing: it waits while the user has the floor, goes on when nothing is said, and ends with their words.
        let long = String(repeating: "lorem ipsum ", count: 60)
        for speaks in [false, true] {
            await tidyUp(world)
            results = harness.toolResults.count
            _ = await begin(world, "Type it", [["tool": "type_text", "args": ["text": .string(long)]], ["say": "Typed"]])
            _ = await waitUntil(5) { world.keys > 20 }
            _ = await beginSaying(speaks ? "that is enough" : nil, world)
            _ = await waitUntil(2) { state.claudeWaitsForUser }
            let atPause = world.keys
            await snooze(0.3)
            let paused = world.keys == atPause && state.claudeWaitsForUser && !state.router.input.isPressingKeys
            _ = await finishSaying(world)
            _ = await ended(world, 20)
            result = harness.toolResults.dropFirst(results).last { $0.tool == "type_text" }?.text ?? ""
            if speaks {
                check("with words, typing ends there, and Claude is told how far it got", paused && world.keys < long.count
                      && result.hasPrefix("Typing ended after \(world.keys) of \(long.count) characters: \(ToolRouter.userSpokeMidway)"),
                      "\(world.keys) keys; \(result.prefix(120))")
            } else {
                check("typing waits while the user has the floor, and goes on when nothing is said", paused && world.keys == long.count
                      && result.hasPrefix("Typed the text."), "\(atPause) of \(world.keys) keys; \(result.prefix(120))")
            }
        }
    }

    // MARK: Stop

    private func testStoppingWithWords(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        for words in ["stop", "Cancel that.", "never mind", "Arrête !", "annule"] {
            await tidyUp(world)
            let received = harness.received.count
            _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 30], ["say": "Finished"]])
            _ = await say(words, world)
            let stopped = await waitUntil(5) { state.phase == .idle }
            check("“\(words)”, said alone, stops Claude", stopped && harness.kinds.last == .note("Stopped.")
                  && harness.received.count == received + 1 && world.additions.isEmpty, harness.summary())
        }
        await tidyUp(world)
        _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 30], ["say": "Finished"]])
        state.showPanel(focus: false)
        state.draft = "Stop"
        state.submitDraft()
        check("so does “stop”, typed", await waitUntil(5) { state.phase == .idle } && harness.kinds.last == .note("Stopped.") && state.draft.isEmpty,
              harness.summary())
        // Without a press to send it: it need not wait for the usual pause.
        await tidyUp(world)
        state.pressOnceTimings.quiet = 6
        _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 30], ["say": "Finished"]])
        _ = await beginSaying("stop", world)
        let since = SpeechController.clock()
        _ = await waitUntil(2) { state.voiceState == .finishing }
        let waited = SpeechController.clock() - since
        state.speech.rehearse(hearing: nil, isFinal: true)
        check("after “stop”, a short quiet is enough", await waitUntil(5) { state.phase == .idle } && waited < 2.5, "\(waited) s")
        // Not after words that as often begin a correction: they may be thinking of the rest.
        for (words, rest) in [("No, wait", "No, wait, the other one"), ("Cancel", "Cancel the second one")] {
            await tidyUp(world)
            _ = await begin(world, "Long job", [["say": "At it"], ["sleep": 5], ["tool": "screenshot"], ["say": "Finished"]])
            _ = await beginSaying(words, world)
            await snooze(2.2)
            let listens = state.voiceState == .listening && state.phase == .working
            state.speech.rehearse(hearing: rest)
            _ = await finishSaying(world)
            _ = await ended(world)
            check("“\(words)…” and a pause stops nothing: the rest is heard, and goes to Claude", listens && world.additions == [rest]
                  && world.rows.contains(.assistant("HEARD \(rest)")) && harness.lastAssistantText == "Finished", harness.summary())
        }
        state.pressOnceTimings.quiet = 1
        for typed in [false, true] {
            await tidyUp(world)
            _ = await begin(world, "Long job", [["sleep": 2.5], ["tool": "screenshot"], ["say": "What would you like instead?"]])
            if typed {
                state.draft = "no wait"
                state.submitDraft()
            } else {
                _ = await say("no wait", world)
            }
            _ = await ended(world)
            check("“no wait” alone doesn't stop Claude: it hears that\(typed ? ", typed too" : "")", world.additions == ["no wait"]
                  && world.rows.contains(.assistant("HEARD no wait")) && !world.rows.contains(.note("Stopped.")), harness.summary())
        }
        // Words that only begin like it are for Claude.
        await tidyUp(world)
        _ = await begin(world, "Play music", [["sleep": 2.5], ["tool": "screenshot"], ["say": "Playing"]])
        _ = await say("stop the music at ten", world)
        _ = await ended(world)
        check("“stop the music at ten” is for Claude", world.rows.contains(.assistant("HEARD stop the music at ten")), harness.summary())
    }

    /// Stop withdraws what Claude has not read, however far it got.
    private func testStopWithSomethingUnread(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        // Waiting in the app; handed over; and with older ones of Claude Code, which would go on with it, and say so or not.
        for (handedOver, saysLittle, how) in [(false, false, "waiting"), (true, false, "handed over"), (true, true, "handed to an older Claude Code"),
                                              (true, true, "handed to a very old one")] {
            await tidyUp(world)
            harness.setLeavesAdditions(handedOver)
            if how.hasSuffix("very old one") { harness.setSaysNothing(true) } else { harness.setSaysLittle(saysLittle) }
            let received = harness.received.count
            let steps: JSONValue = handedOver ? [["say": "At it"], ["sleep": 2], ["tool": "screenshot"], ["sleep": 30], ["say": "NOT STOPPED"]]
                : [["say": "At it"], ["sleep": 30], ["say": "NOT STOPPED"]]
            _ = await begin(world, "Long job", steps)
            _ = await say("and the next one", world)
            if handedOver { _ = await waitUntil(4) { state.router.talk.additions.waiting.isEmpty } }
            await snooze(0.2)
            let shown = world.additions
            state.stop()
            let stopped = await waitUntil(5) { state.phase == .idle }
            await snooze(0.8)    // anything that would still come
            check("Stop withdraws something added that was \(how)", stopped && shown == ["and the next one"] && state.phase == .idle
                  // An older one is ended as it begins to go on with it.
                  && (saysLittle || harness.received.count == received + 1) && harness.kinds.last == .note("Stopped.")
                  && state.draft.isEmpty, "\(harness.received.count - received) received; \(harness.summary())")
            check("and it isn't answered while nothing is going on", state.phase == .idle && harness.lastAssistantText != "(no script)", harness.summary())
            harness.setLeavesAdditions(false)
            harness.setSaysLittle(false)
            harness.setSaysNothing(false)
            let done = await turn(harness, "Carry on", [["say": "Carried on"]])
            check("and the next request is answered, by itself", done && harness.lastAssistantText == "Carried on"
                  && !(harness.received.last ?? "").contains("and the next one"), harness.summary())
        }
        // Nothing had come of the request yet: its words come back, with what was added.
        await tidyUp(world)
        _ = await begin(world, "Open Safari", [["sleep": 30], ["say": "NOT STOPPED"]])
        _ = await say("no, Chrome", world)
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
        check("stopped before anything came of it, the request's words come back with what was added",
              state.draft.hasPrefix("Open Safari\n") && state.draft.hasSuffix("\nno, Chrome"), state.draft)

        // Stopped while typing under way waits for the user.
        await tidyUp(world)
        _ = await begin(world, "Write it", [["tool": "type_text", "args": ["text": .string(Self.longText)]], ["sleep": 30], ["say": "NOT STOPPED"]])
        _ = await waitUntil(5) { world.keys > 20 }
        state.showPanel(focus: false)
        state.typeWhileWorking()
        let waited = await waitUntil(3) { state.claudeWaitsForUser }
        state.stop()
        check("while Claude stops, the chat says that, and not that Claude waits", waited && state.phase == .stopping
              && state.workingLine == "Stopping…" && state.addingPlaceholder == "One moment…", "\(state.workingLine), \(state.addingPlaceholder)")
        check("and then nothing of it waits any more", await ended(world) && !state.claudeWaitsForUser)
        state.hidePanel()
        check("the menu bar icon says that the shortcut tells Claude more, only while it does",
              MenuController.Activity.working.tip(shortcutWorks: true) == "Wingsuit: Claude is working. Use the shortcut to tell it more."
                  && MenuController.Activity.working.tip(shortcutWorks: false) == "Wingsuit: Claude is working"
                  && MenuController.Activity.resting.tip(shortcutWorks: true) == "Wingsuit")
    }

    // MARK: Claude's question

    private func testAnsweringByVoice(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        func ask(_ rest: JSONValue...) async -> Bool {
            await tidyUp(world)
            let steps: [JSONValue] = [["tool": "screenshot"], ["tool": "request_approval", "args": ["action": "Send it"], "echo": true]] + rest
            _ = await begin(world, "Send it", .array(steps))
            return await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        }
        for (words, answer, result) in [("Yes.", ApprovalAnswer.allowed, "RESULT APPROVED."), ("go ahead", .allowed, "RESULT APPROVED."),
                                        ("oui, vas-y", .allowed, "RESULT APPROVED."), ("No!", .denied, "RESULT DENIED."),
                                        ("Don't", .denied, "RESULT DENIED.")] {
            let asked = await ask()
            _ = await say(words, world)
            _ = await ended(world)
            check("“\(words)” answers Claude's question: \(answer == .allowed ? "Allow" : "Don’t Allow")", asked
                  && world.rows.contains(.approval(action: "Send it", answer: answer)) && world.additions.isEmpty
                  && (harness.lastAssistantText ?? "").hasPrefix(result), harness.summary())
        }
        // Nearly a yes: that allows nothing, and it isn't a no either.
        for words in ["Yes, send it", "Yes, that's fine", "Sounds good", "Send it"] {
            let asked = await ask()
            _ = await say(words, world)
            check("“\(words)” leaves the question there, and the chat says how to answer it", asked && state.approval != nil
                  && state.hint?.text == AppState.plainAnswerHint && world.additions.isEmpty && state.draft.isEmpty && state.phase == .working,
                  "\(state.hint?.text ?? "no remark"); \(harness.summary())")
        }
        state.draft = "yes, send it"
        state.submitDraft()
        check("typed, too", state.approval != nil && state.hint?.text == AppState.clickAllowHint && world.additions.isEmpty && state.draft.isEmpty,
              state.hint?.text ?? "no remark")
        _ = await say("Yes, Claude", world)
        _ = await ended(world)
        check("then a plain yes allows it, whoever it is said to", world.rows.contains(.approval(action: "Send it", answer: .allowed)), harness.summary())

        // Someone who says “okay” and thinks for a moment has not allowed anything yet; nor has “no” been all.
        state.pressOnceTimings.quiet = 6
        for (words, rest) in [("Okay", "Okay, but change the subject first"), ("No", "No, send it to Sam instead")] {
            let asked = await ask(["say": "NOT READ"])
            _ = await beginSaying(words, world)
            await snooze(2.4)
            let listens = asked && state.voiceState == .listening && state.approval != nil
            state.speech.rehearse(hearing: rest)
            _ = await finishSaying(world)
            _ = await ended(world)
            check("“\(words)…” and a pause is no answer yet: the rest is heard, and goes to Claude", listens && world.additions == [rest]
                  && world.rows.contains(.approval(action: "Send it", answer: .denied)), harness.summary())
        }
        state.pressOnceTimings.quiet = 1

        // More than an answer: not allowed, and Claude gets the words. It can act again then.
        await tidyUp(world)
        _ = await begin(world, "Send it", [["then": [[["tool": "screenshot"], click(300, echo: true)]]], ["tool": "screenshot"],
                                           ["tool": "request_approval", "args": ["action": "Send it"]], ["say": "NOT READ"]])
        var asked = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        _ = await say("no, send it to Sam instead", world)
        _ = await ended(world)
        let answer = harness.toolResults.last { $0.tool == "request_approval" }?.text ?? ""
        check("anything else means Don’t Allow, and goes to Claude", asked
              && world.rows.contains(.approval(action: "Send it", answer: .denied)) && world.additions == ["no, send it to Sam instead"]
              && answer.hasPrefix("DENIED.") && answer.hasSuffix(ToolRouter.wordsFollowNo)
              && harness.received.last == Prompts.addition(["no, send it to Sam instead"], background: false, spoken: SpokenWords()), "\(answer.suffix(120)); \(harness.summary())")
        check("which can act again once it has read them", world.clicks == [300] && (harness.lastAssistantText ?? "").hasPrefix("RESULT Clicked."),
              harness.lastAssistantText ?? "")

        // Begun before the question was there: “yes” is no answer to it.
        await tidyUp(world)
        let results = harness.toolResults.count
        _ = await begin(world, "Send it", [["sleep": 1.2], ["tool": "request_approval", "args": ["action": "Send it"]]])
        let early = await beginSaying("yes", world)
        _ = await waitUntil(3) { state.claudeWaitsForUser }    // the question waits for them to finish
        let notAsked = state.approval == nil
        _ = await finishSaying(world)
        _ = await ended(world)
        check("a “yes” from before the question allows nothing: Claude reads it first", early && notAsked
              && !world.rows.contains(.approval(action: "Send it", answer: .allowed)) && world.additions == ["yes"]
              && harness.toolResults.dropFirst(results).first?.text == ToolRouter.userSpokeMessage, harness.summary())

        // A “yes” that may have been the start of more.
        asked = await ask()
        _ = await beginSaying("yes", world)
        _ = await finishSaying(world, isComplete: false)
        check("a “yes” that was cut short allows nothing, and the chat says to say it again", asked && state.approval != nil
              && state.hint?.text == AppState.sayItAgainHint && state.phase == .working, state.hint?.text ?? "no remark")
        // Typed.
        state.draft = "yes"
        state.submitDraft()
        check("typed, “yes” allows nothing either", state.approval != nil && state.hint?.text == AppState.clickAllowHint && state.draft.isEmpty)
        state.draft = "no"
        state.submitDraft()
        check("but “no” is a no", state.approval == nil && world.rows.contains(.approval(action: "Send it", answer: .denied)))
        _ = await ended(world)

        // Answered with the button while “yes” was being said: it is about nothing any more.
        asked = await ask(["sleep": 2], ["say": "Went on"])
        _ = await beginSaying("yes", world)
        state.answerApproval(false, event: nil)
        _ = await finishSaying(world)
        check("a “yes” to a question answered already is not passed on", asked && world.additions.isEmpty && state.draft.isEmpty)
        _ = await ended(world)

        // “Stop” stops, also with a question on screen.
        asked = await ask(["say": "NOT STOPPED"])
        _ = await say("stop", world)
        check("“stop” stops everything, with a question on screen too", await waitUntil(5) { state.phase == .idle } && asked
              && state.approval == nil && harness.kinds.last == .note("Stopped."), harness.summary())

        // What the question's small print says.
        check("the question says how to answer it out loud", state.spokenAnswer == .pressing(state.hotKey))
        state.setPressOnceToTalk(false)
        check("by holding the shortcut, with “Press once to talk” off", state.spokenAnswer == .holding(state.hotKey))
        state.setPressOnceToTalk(true)
        state.setup.override?.voice = .denied
        state.setup.refreshPermissions()
        check("and nothing while voice can't work", state.spokenAnswer == nil)
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
    }

    // MARK: Typing

    private func testTypingWhileWorking(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        let panel = harness.panel
        await tidyUp(world)
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Click the button", [["tool": "screenshot"], ["sleep": 3.5], click(300), ["say": "Clicked the first one"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working }
        await snooze(0.5)    // the chat has finished resizing
        check("while Claude works, the chat keeps its text field, without the keyboard", !panel.isKey && panel.composerField?.isEditable == true
              && state.addingPlaceholder == "Click here to add something…")
        guard let field = panel.composerField else { return }
        await postChatClick(at: field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil), in: panel.window)
        let typing = await waitUntil(2) { panel.isKey && state.typesWhileWorking }
        check("a click in it brings the keyboard, and Claude gives way", typing && !state.router.talk.isQuiet
              && state.addingPlaceholder == "Add something…")
        await postChatKey(0, "a", to: panel.window)
        state.editDraft(TestHarness.request("no, the other one", [["tool": "screenshot"], click(600), ["say": "Clicked the other one"]]))
        let held = await waitUntil(5) { state.claudeWaitsForUser }
        check("an action waits while the user types", held && world.clicks.isEmpty && state.phase == .working)
        state.submitDraft()
        check("Return adds it, and the chat keeps the keyboard, for what else there is to say", state.draft.isEmpty
              && world.additions.count == 1 && panel.isKey && state.typesWhileWorking && !state.router.talk.floor.isInTextField)
        _ = await ended(world)
        check("Claude takes it into account in the same request", world.clicks == [600] && harness.lastAssistantText == "Clicked the other one",
              "\(world.clicks); \(harness.summary())")
        check("then the chat may have the keyboard again", panel.window.allowsKeyStatus && !state.typesWhileWorking)

        // Two in a row, as in any chat. Claude goes on once it has read them, and takes the keyboard back when its keys need it.
        await tidyUp(world)
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Type it", [["then": [[["tool": "type_text", "args": ["text": "hello"], "echo": true]]]],
                                                       ["tool": "screenshot"], ["sleep": 2], ["tool": "screenshot"], ["say": "NOT READ"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && state.turnWasSent }
        state.typeWhileWorking()
        _ = await waitUntil(2) { panel.isKey }
        for words in ["in small letters", "and without a full stop"] {
            state.editDraft(words)
            state.submitDraft()
        }
        check("a second message can follow at once", panel.isKey && world.additions == ["in small letters", "and without a full stop"],
              "key \(panel.isKey), \(world.additions)")
        let typedThem = await waitUntil(6) { world.keys == 5 }
        check("then Claude types on, and not into the chat", typedThem && world.keysInChat == 0 && !panel.isKey && !panel.window.allowsKeyStatus
              && !state.typesWhileWorking, "\(world.keys) keys, \(world.keysInChat) of them in the chat")
        _ = await ended(world)
        check("having read both", harness.receivedMessages.last?["text"] == .string(Prompts.addition(["in small letters", "and without a full stop"], background: false))
              && (harness.lastAssistantText ?? "").hasPrefix("RESULT Typed the text."), harness.lastAssistantText ?? "")

        // Left in the text field: Claude goes on after a while, and takes the keyboard back before it types.
        await tidyUp(world)
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Type it", [["sleep": 1], ["tool": "type_text", "args": ["text": "hello"], "echo": true]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working }
        state.typeWhileWorking()
        let tookKeyboard = await waitUntil(2) { panel.isKey }
        let waits = await waitUntil(4) { state.claudeWaitsForUser }
        letTimePass(Floor.typingLingers - 4, world)
        await snooze(0.3)
        let stillWaits = state.claudeWaitsForUser && panel.isKey && world.keys == 0
        letTimePass(4, world)
        _ = await ended(world)
        check("a click in the text field holds Claude up while the user may be thinking, but not for ever, and its keys don't go to the chat",
              tookKeyboard && waits && stillWaits && world.keys == 5 && world.keysInChat == 0 && state.draft.isEmpty
                  && (harness.lastAssistantText ?? "").hasPrefix("RESULT Typed"),
              "waited \(waits), \(stillWaits); \(world.keys) keys, \(world.keysInChat) in the chat; \(harness.lastAssistantText ?? "")")

        // Still typing when Claude is done: the keyboard stays, and Return sends the next request.
        await tidyUp(world)
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Quick one", [["sleep": 1.2], ["say": "There"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working }
        state.typeWhileWorking()
        _ = await waitUntil(2) { panel.isKey }
        state.editDraft("Something for later")
        _ = await ended(world)
        check("someone still typing when Claude is done keeps the keyboard and their words", panel.isKey && state.draft == "Something for later"
              && !state.typesWhileWorking)
        state.draft = ""

        // Esc stops Claude from there too.
        _ = state.send(TestHarness.request("Long job", [["say": "At it"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "At it" }
        state.typeWhileWorking()
        _ = await waitUntil(2) { panel.isKey }
        await postChatKey(53, "\u{1B}", to: panel.window)
        check("Esc in the text field stops Claude", await waitUntil(5) { state.phase == .idle } && harness.kinds.last == .note("Stopped."),
              harness.summary())

        // With something attached.
        await tidyUp(world)
        state.showPanel(focus: false)
        let receivedBefore = harness.received.count
        _ = state.send(TestHarness.request("Reply to Sam", [["sleep": 2], ["tool": "screenshot"], ["say": "Replied"]]), mode: .act)
        _ = await waitUntil(5) { harness.received.count > receivedBefore }    // before that, it would go along with the request
        var notes = Attachment(kind: .textFile, name: "notes.txt")
        notes.text = "Buy milk"
        state.tray.add(notes)
        state.draft = "use these"
        state.submitDraft()
        let row = world.newItems.last(where: \.isAddition)
        _ = await ended(world)
        let blocks = harness.receivedBlocks.last ?? []
        check("what is attached goes with what is added", state.tray.isEmpty && row?.attachments.count == 1
              && blocks.count == 2 && blocks.first?["text"]?.stringValue?.contains("Buy milk") == true
              && blocks.last?["text"] == .string(Prompts.addition(["use these"], background: false)), "\(blocks.map { $0.serializedString().prefix(80) })")
        check("and counts in the history", state.history.entries.first?.attachments == 1 && state.history.entries.first?.canBeSaved == false)
    }

    /// Who has the keyboard while Claude types and the user writes in the chat, or thinks there; and with which layout.
    private func testWhoHasTheKeyboard(_ world: TalkWorld) async {
        let (state, harness, panel) = (world.state, world.harness, world.harness.panel)
        let long = Self.longText

        // Someone who writes on and on while Claude is typing, or thinks for a while: they never lose the keyboard to typing
        // that is under way. What they write on would go to the app Claude types in, Return included.
        for thinks in [false, true] {
            await tidyUp(world)
            let results = harness.toolResults.count
            state.showPanel(focus: false)
            // (Going on for longer than the user writes.)
            _ = state.send(TestHarness.request("Write it", [["tool": "type_text", "args": ["text": .string(long)]], ["sleep": .int(thinks ? 1 : 7)],
                                                            ["say": "Went on"]]), mode: .act)
            _ = await waitUntil(5) { world.keys > 20 }
            state.typeWhileWorking()
            _ = await waitUntil(2) { panel.isKey && state.claudeWaitsForUser }
            let atPause = world.keys
            var keepsIt = panel.isKey
            var words = ""
            if thinks {
                letTimePass(Floor.typingLingers, world)
            } else {
                state.router.talk.longestWait = 1
                for character in "a bit more formal, and mention Thursday" {    // four seconds, without a pause
                    words.append(character)
                    state.editDraft(words)
                    await snooze(0.1)
                    keepsIt = keepsIt && panel.isKey
                }
            }
            let told = await waitUntil(3) { harness.toolResults.count > results }
            await snooze(0.3)
            state.router.talk.longestWait = Floor.longestWait
            let result = harness.toolResults.dropFirst(results).first?.text ?? ""
            check(thinks ? "someone who thinks in the text field while Claude types keeps the keyboard: the typing ends instead, and Claude is told"
                         : "someone who writes on and on while Claude types keeps the keyboard all along, and Claude is told",
                  keepsIt && told && panel.isKey && state.draft == words && world.keys == atPause && world.keysInChat == 0
                      && result.hasPrefix("Typing ended after \(atPause) of \(long.count) characters: \(ToolRouter.userStillTalks)"),
                  "key \(panel.isKey), “\(state.draft)”, \(world.keys - atPause) keys more; \(result.prefix(160))")
            if !thinks {
                state.submitDraft()
                check("and can send it all", world.additions == [words], "\(world.additions)")
            }
            _ = await ended(world)
        }

        // With “Before every action”, the user clicks in the text field, thinks, and allows it after all. That comes at once,
        // and goes to their app. So also before the chat has even got the keyboard, which takes a moment.
        await tidyUp(world)
        state.setAskLevel(.everyAction)
        for how in ["", ", even after a while,", ", just after a click in the text field,"] {
            let (thinks, atOnce) = (how.contains("while"), how.contains("click"))
            world.forget()
            state.showPanel(focus: false)
            _ = state.send(TestHarness.request("Write hello", [["tool": "type_text", "args": ["text": "hello"], "echo": true], ["sleep": 1]]), mode: .act)
            _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
            state.typeWhileWorking()
            let inChat = atOnce ? !panel.isKey : await waitUntil(2) { panel.isKey }
            if thinks { letTimePass(Floor.typingLingers + 1, world) }
            state.answerApproval(true, event: nil)
            let typed = await waitUntil(2) { world.keys == 5 }
            await snooze(0.2)
            let leftAlone = !panel.isKey
            _ = await ended(world)
            check("text that was allowed\(how) is typed at once, and not into the chat", inChat && typed && world.keysInChat == 0 && leftAlone
                  && (harness.lastAssistantText ?? "").hasPrefix("RESULT Typed the text."), "\(world.keysInChat) of \(world.keys) keys in the chat")
        }
        state.setAskLevel(.important)

        // Someone who writes with an input method, as for Japanese. A plain layout takes its place for Claude's keys, and only
        // for those.
        await tidyUp(world)
        let input = state.router.input
        input.inputMethodForTesting = true
        state.showPanel(focus: false)
        _ = state.send(TestHarness.request("Write it", [["tool": "press_key", "args": ["keys": "a"]], ["sleep": 1.5], ["tool": "press_key", "args": ["keys": "b"]],
                                                        ["sleep": 1.5], ["say": "Wrote it"]]), mode: .act)
        _ = await waitUntil(5) { world.keys == 1 }
        let plainForClaude = input.inputMethodForTesting == false
        state.typeWhileWorking()
        let itsTurn = await waitUntil(2) { panel.isKey } && input.inputMethodForTesting == true
        check("an input method makes way for Claude's keys, and is back for what the user writes in the chat", plainForClaude && itsTurn,
              "\(plainForClaude), \(itsTurn)")
        // A character being put together is left alone by all that changes in the chat meanwhile. Esc takes back what is there
        // of it, and stops nothing.
        let anywhere = NSRange(location: NSNotFound, length: 0)
        _ = await waitUntil(2) { panel.window.firstResponder is NSTextView }
        if let editor = panel.window.firstResponder as? NSTextView {
            editor.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: anywhere)
            state.showStatus("Reading the page…")
            await snooze(0.3)
            check("a character that is being put together in the chat stays so while the chat changes around it",
                  editor.hasMarkedText() && editor.string == "に" && state.draft.isEmpty, "“\(editor.string)”, “\(state.draft)”")
            await postChatKey(53, "\u{1B}", to: panel.window)
            check("Esc in the middle of a character is for the input method", state.phase == .working && editor.window != nil)
            editor.unmarkText()
            editor.string = ""
            state.draft = ""
        } else {
            check("the text field is being typed in", false)
        }
        letTimePass(Floor.typingLingers, world)
        _ = await waitUntil(5) { world.keys == 2 }
        let plainAgain = input.inputMethodForTesting == false
        _ = await ended(world)
        check("it makes way again for the next of Claude's keys, and is there once the request is over", plainAgain && world.keysInChat == 0
              && input.inputMethodForTesting == true, "\(plainAgain), \(world.keys) keys")

        // The Send button in the middle of a character: it goes along, as the last syllable of a Korean word is never closed.
        // With a plain layout, macOS only suggests how a word could go on: that doesn't, nor does it keep Esc from stopping Claude.
        for writesKorean in [true, false] {
            await tidyUp(world)
            input.inputMethodForTesting = writesKorean ? true : nil
            _ = await begin(world, "Long job", [["sleep": 30], ["say": "NOT STOPPED"]])
            state.showPanel(focus: false)
            state.typeWhileWorking()
            _ = await waitUntil(2) { panel.isKey && panel.window.firstResponder is NSTextView }
            guard let editor = panel.window.firstResponder as? NSTextView else {
                check("the text field is being typed in", false)
                continue
            }
            let (typed, open) = writesKorean ? ("안", "녕") : ("the oth", "er one")
            editor.insertText(typed, replacementRange: anywhere)
            editor.setMarkedText(open, selectedRange: NSRange(location: 0, length: 0), replacementRange: anywhere)
            await snooze(0.2)
            state.submitDraft()
            await snooze(0.2)
            check(writesKorean ? "Send takes the syllable along that is still being put together" : "but not what macOS only suggests",
                  world.additions == [writesKorean ? "안녕" : "the oth"] && state.draft.isEmpty && editor.string.isEmpty,
                  "\(world.additions), “\(state.draft)”, “\(editor.string)”")
            if !writesKorean {
                editor.setMarkedText("hello", selectedRange: NSRange(location: 0, length: 0), replacementRange: anywhere)
                await postChatKey(53, "\u{1B}", to: panel.window)
                check("which doesn't keep Esc from stopping Claude at once either", state.phase != .working)
            }
            state.stop()
            _ = await ended(world)
        }
        input.inputMethodForTesting = nil
    }

    /// A click and a key press as macOS hands them to the chat, for nobody else to see.
    private func postChatClick(at point: CGPoint, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            NSApp.postEvent(event, atStart: false)
            await snooze(0.05)
        }
        await snooze(0.2)
    }

    private func postChatKey(_ keyCode: UInt16, _ characters: String, to window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
        await snooze(0.2)
    }

    // MARK: Nothing is lost

    private func testNothingIsLost(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        // Claude Code never goes on with it: handed over as the last tool was answered, or once the turn was over.
        state.router.talk.longestUntilAnotherTurn = 2
        state.router.talk.longestWhenUnsure = 1.5
        harness.setLosesAdditions(true)
        for steps: JSONValue in [[["say": "Writing"], ["sleep": 2], ["tool": "screenshot"]], [["sleep": 2], ["say": "Wrote to Sam"]]] {
            await tidyUp(world)
            _ = await begin(world, "Write to Sam", steps)
            _ = await say("and to Alex", world)
            let received = harness.received.count
            _ = await ended(world)
            check("something added that Claude never read is back in the text field, and the chat says so",
                  state.draft == "and to Alex" && state.hint?.text == AppState.notReadHint && harness.panel.isVisible
                      && harness.received.count == received && world.additions == ["and to Alex"],
                  "\(state.draft); \(state.hint?.text ?? "no remark"); \(harness.summary())")
        }
        harness.setLosesAdditions(false)
        state.draft = ""
        _ = await turn(harness, "Next", [["say": "Next done"]])
        check("and the next request is answered as usual", harness.lastAssistantText == "Next done", harness.summary())

        // Claude Code ends while it waits.
        await tidyUp(world)
        _ = await begin(world, "Write to Sam", [["say": "Writing"], ["sleep": 3], ["exit": 3, "stderr": "Something exploded inside"]])
        _ = await say("and to Alex", world)
        _ = await ended(world)
        check("nor is it lost when Claude Code ends", state.draft == "and to Alex"
              && harness.kinds.last == .problem("Something exploded inside"), "\(state.draft); \(harness.summary())")

        // The Mac is locked.
        await tidyUp(world)
        _ = await begin(world, "Write to Sam", [["say": "Writing"], ["sleep": 30]])
        _ = await waitUntil(5) { world.rows.contains(.assistant("Writing")) }
        _ = await say("and to Alex", world)
        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        _ = await ended(world)
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        check("nor when the Mac is locked", state.draft == "and to Alex" && harness.kinds.last == .note("Stopped, because your Mac was locked."),
              "\(state.draft); \(harness.summary())")

        // What may be only half of it waits to be checked, and Claude waits as for someone typing.
        await tidyUp(world)
        _ = await begin(world, "Click", [["tool": "screenshot"], ["sleep": 2], click(300), ["say": "Clicked"]])
        _ = await beginSaying("no the", world)
        _ = await finishSaying(world, isComplete: false)
        check("words that may not be all are shown to check first, and Claude waits", state.draft == "no the" && harness.panel.isVisible
              && state.hint?.text == AppState.missedTheEndHint && world.additions.isEmpty && !state.router.talk.isQuiet, state.draft)
        state.draft = ""
        state.stop()
        _ = await ended(world)
    }

    /// The request to Claude that carries what was added fails: Claude Code says that it was answered, but no answer came.
    private func testRequestsThatFail(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        let offline: JSONValue = ["error": "Unable to connect to API (ECONNREFUSED)"]
        for (leaves, how) in [(false, "along with a tool's result"), (true, "in a turn of its own")] {
            await tidyUp(world)
            harness.setLeavesAdditions(leaves)
            _ = await begin(world, "Write to Sam", [["then": [[offline]]], ["say": "Writing"], ["sleep": 1.5], ["tool": "screenshot"], ["say": "Wrote to Sam"]])
            _ = await say("and tell Alex", world)
            _ = await ended(world)
            var failed = false
            if case .problem = harness.kinds.last { failed = true }
            check("something added that went \(how), and failed there, is back in the text field, and the chat says so", failed
                  && state.draft == "and tell Alex" && state.hint?.text == AppState.notReadHint && harness.panel.isVisible,
                  "“\(state.draft)”, \(state.hint?.text ?? "no remark"); \(harness.summary())")
        }
        harness.setLeavesAdditions(false)
        // Not when Claude had begun to act on it.
        await tidyUp(world)
        _ = await begin(world, "Write to Sam", [["then": [[["say": "And Alex"], offline]]], ["say": "Writing"], ["sleep": 1.5], ["tool": "screenshot"], ["say": "NOT READ"]])
        _ = await say("and tell Alex", world)
        _ = await ended(world)
        check("one that Claude has answered isn't", world.rows.contains(.assistant("And Alex")) && state.draft.isEmpty && state.hint == nil,
              "“\(state.draft)”; \(harness.summary())")

        // Nothing had come of the request yet, and the user is typing something to add.
        await tidyUp(world)
        _ = await begin(world, "Open Safari", [["sleep": 1.5], offline])
        state.showPanel(focus: false)
        state.typeWhileWorking()
        state.editDraft("and go to exam")
        _ = await ended(world)
        check("the words of a request that failed are back ahead of what was being typed", state.draft.hasPrefix("Open Safari\n")
              && state.draft.hasSuffix("\nand go to exam"), state.draft)
        // What had been typed before the request has nothing to do with it.
        await tidyUp(world)
        state.draft = "for later"
        _ = await begin(world, "Open Safari", [["sleep": 0.5], offline])
        _ = await ended(world)
        check("but what was there before stays by itself", state.draft == "for later", state.draft)
        state.draft = ""
    }

    // MARK: Afterwards

    private func testAdditionsAfterwards(_ world: TalkWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidyUp(world)
        _ = await begin(world, "Open Safari", [["sleep": 2.5], ["tool": "screenshot"], ["say": "Opened"]])
        let menu = NSMenu(), maker = MenuController(app: state)
        maker.fillMainMenu(menu)
        // The items only know their target as long as somebody else keeps it.
        check("while Claude works, Talk to Wingsuit in the menu bar menu can be used",
              withExtendedLifetime(maker) { menu.items.first { $0.title == "Talk to Wingsuit" }?.isEnabled == true })
        _ = await say("no, Chrome", world)
        _ = await ended(world)
        guard let entry = state.history.entries.first else { return check("the request is in the history", false).ignored }
        check("the row of something added can't be saved as a request", world.newItems.last(where: \.isAddition).map { !state.history.canSave(row: $0.id) } == true)
        let received = harness.received.count
        _ = state.doAgain(entry)
        _ = await waitUntil(8) { harness.received.count > received && state.phase == .idle }
        check("Do Again asks for all of it, as it was wanted in the end", (harness.received.last ?? "").contains("no, Chrome"),
              harness.received.last ?? "")
        check("nothing said is in the log", {
            Log.flush()
            let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
            return !["no, Chrome", "the other one", "send it to Sam", "Buy milk"].contains { log.contains($0) }
        }())
    }
}

private extension Bool {
    /// For a check whose outcome changes nothing about what follows.
    var ignored: Void { () }
}
