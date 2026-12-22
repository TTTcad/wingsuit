import AppKit

extension SelfTest {
    // MARK: - Voice: who has the say while Wingsuit listens without having been asked to

    /// “Hey Wingsuit” only where it begins what is said; the shortcut while Wingsuit listens on after a reply, and
    /// after “Hey Wingsuit”; the sounds listening on holds back; and typing in the chat, which “Hey Wingsuit” never
    /// takes over. In safe mode only: the test plays the part of the microphone and of speech recognition.
    func testVoiceFixes() async {
        guard SafeMode.isOn else {
            skip("voice fixes", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let listener = state.wakeListener
        let speech = state.speech

        var listeningSounds: [ListeningSound] = []
        var alerts: [AlertSound] = []
        let poster = RecordingPoster()
        let listeningSoundsBefore = state.playListeningSound
        let alertSoundsBefore = state.playAlertSound
        let posterBefore = state.notifier.poster
        let visibilityBefore = state.notifier.chatVisibility
        let notifiedBefore = state.notifier.isOn
        let timingsBefore = state.pressOnceTimings
        let pressOnceBefore = state.pressOnceToTalk
        let opensBarBefore = state.opensBarWhileTalking
        let doneSoundBefore = state.playsDoneSound
        let listeningSoundsOnBefore = state.playsListeningSounds
        let keepsListeningBefore = state.keepsListeningAfterReplies
        let usualAsk = listener.askForVoiceAccess
        state.playListeningSound = { listeningSounds.append($0) }
        state.playAlertSound = { alerts.append($0) }
        state.notifier.poster = poster
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        listener.askForVoiceAccess = { done in
            state.setup.override?.voice = .allowed
            done()
        }
        defer {
            state.cancelVoice()
            speech.problemForTesting = nil
            state.setListensForWakeWord(false)
            listener.rehearses = false
            listener.askForVoiceAccess = usualAsk
            state.setKeepsListeningAfterReplies(keepsListeningBefore)
            state.setPlaysListeningSounds(listeningSoundsOnBefore)
            state.setPlaysDoneSound(doneSoundBefore)
            state.setPressOnceToTalk(pressOnceBefore)
            state.setOpensBarWhileTalking(opensBarBefore)
            state.pressOnceTimings = timingsBefore
            state.setNotifiesWhenDone(notifiedBefore)
            state.notifier.chatVisibility = visibilityBefore
            state.notifier.poster = posterBefore
            state.playListeningSound = listeningSoundsBefore
            state.playAlertSound = alertSoundsBefore
            state.mode = .act
            state.draft = ""
            state.hidePanel()
            state.updateWakeListening()
        }
        // Short, so the test does not take long: the same rules as a single press of the shortcut, sooner.
        state.pressOnceTimings = ListeningTimings(firstWords: 3, longestWithoutWords: 4, quiet: 1.0, longest: 20, hearsSound: true)
        state.setPressOnceToTalk(true)
        state.setPlaysListeningSounds(true)
        state.setOpensBarWhileTalking(false)
        state.setKeepsListeningAfterReplies(true)
        state.setPlaysDoneSound(true)
        state.mode = .act
        state.draft = ""
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        // Whoever ran before may have locked the Mac, as far as the app can tell: now it is back.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] {
            state.presence.center.post(name: name, object: nil)
        }

        func hear(_ words: String?, isFinal: Bool = false) { listener.rehearse(hearing: words, isFinal: isFinal) }
        func press() {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        func listening() async -> Bool { await waitUntil(2) { state.voiceState == .listening } }
        func finishing() async -> Bool { await waitUntil(3) { state.voiceState == .finishing } }
        func replied(_ text: String) async -> Bool {
            await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == text }
        }
        func listensOn() async -> Bool {
            await waitUntil(3) { state.voiceSource == .followUp && state.voiceState == .listening && listeningSounds.last == .start }
        }
        func wakeListens(_ on: Bool) async -> Bool {
            listener.rehearses = on
            state.setListensForWakeWord(on)
            return await waitUntil(2) { listener.isListening == on }
        }
        /// Said after a single press of the shortcut, with the chat closed. True once it has gone to Claude.
        func sayPressingOnce(_ words: String, _ steps: JSONValue) async -> Bool {
            state.hidePanel()
            let before = harness.received.count
            press()
            guard await listening() else { return false }
            speech.rehearse(hearing: TestHarness.request(words, steps))
            guard await finishing() else { return false }
            speech.rehearse(hearing: nil, isFinal: true)
            return await waitUntil(6) { harness.received.count > before }
        }
        /// Said while holding the shortcut down, with "Press once to talk" off and the chat closed.
        func sayHolding(_ words: String, _ steps: JSONValue) async -> Bool {
            state.hidePanel()
            let before = harness.received.count
            state.hotKeyDown()
            guard await listening() else {
                state.hotKeyUp()
                return false
            }
            speech.rehearse(hearing: TestHarness.request(words, steps))
            state.hotKeyUp()
            speech.rehearse(hearing: nil, isFinal: true)
            return await waitUntil(6) { harness.received.count > before }
        }
        func posted(since count: Int) async -> [DoneNotice] {
            _ = await waitUntil(2) { poster.posted.count > count }
            await snooze(0.3)
            return Array(poster.posted.dropFirst(count).map(\.notice))
        }
        func typeKey(_ keyCode: UInt16, _ characters: String) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: panel.window.windowNumber, context: nil,
                                                   characters: characters, charactersIgnoringModifiers: characters,
                                                   isARepeat: false, keyCode: keyCode) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            await snooze(0.2)
        }
        func heard(_ notices: [DoneNotice]) -> String {
            "alerts \(alerts.map(\.rawValue)), listening \(listeningSounds.map(\.rawValue)), "
                + "notifications \(notices.map { "\($0.title) \($0.playsSound ? "with" : "without") sound" }), \(state.voiceState)"
        }

        // MARK: “Hey Wingsuit” only where it begins what is said

        state.hidePanel()
        let wakeOn = await wakeListens(true)
        var received = harness.received.count
        for sentence in ["Every summer he wingsuits off the cliffs of Norway", "On fait du parapente et wingsuit dans les Alpes",
                         "J'ai installé Claude et Wingsuit sur mon Mac", "It's ok, Wingsuit will handle it",
                         "Okay, wingsuits are really fast", "Don't worry, OK, Wingsuit did it"] {
            hear(sentence, isFinal: true)
        }
        await snooze(0.3)
        check("talk about wingsuit flying, or about the app in the middle of a sentence, isn't taken for “Hey Wingsuit”",
              wakeOn && state.voiceState == .off && !listener.isTakingDownRequest && harness.received.count == received,
              otherwise: "\(state.voiceState), \(state.voiceSource)")
        hear("We're done. OK Wingsuit, open Mail")
        check("“OK Wingsuit” after the end of a sentence is, and what follows it is taken down",
              state.voiceSource == .wakeWord && state.voiceState != .off && state.draft == "Open Mail", otherwise: state.draft)
        state.cancelVoice()
        hear("And so we went skiing in the Alps today")
        hear("Hey Wingsuit open Mail")    // after a pause, recognition began again from nothing
        check("so are the words at the start of what is said after a pause",
              state.voiceSource == .wakeWord && state.voiceState != .off && state.draft == "Open Mail", otherwise: state.draft)
        state.cancelVoice()
        hear(nil, isFinal: true)

        // MARK: The shortcut held down while Wingsuit listens on after a reply

        _ = await wakeListens(false)
        state.setPressOnceToTalk(false)
        received = harness.received.count
        var said = await sayHolding("Open my downloads", [["say": "Opened your downloads"]])
        var gotReply = await replied("Opened your downloads")
        var listenedOn = await listensOn()
        listeningSounds = []
        state.hotKeyDown()
        let heldOn = state.voiceSource == .holdingShortcut && state.voiceState == .listening && state.pushToTalkActive
        speech.rehearse(hearing: "and sort them")
        await snooze(state.pressOnceTimings.quiet + 0.6)
        let stillListening = state.voiceState == .listening && listeningSounds.isEmpty
        check("with “Press once to talk” off, holding the shortcut down while Wingsuit listens on after a reply takes that over: "
                + "it goes on listening while the shortcut is down, a pause or not",
              said && gotReply && listenedOn && heldOn && stillListening,
              otherwise: "\(state.voiceSource) \(state.voiceState), held: \(state.pushToTalkActive), \(listeningSounds.map(\.rawValue))")
        speech.rehearse(hearing: "and sort them " + TestHarness.request("by date", [["say": "Sorted them by date"]]))
        state.hotKeyUp()
        let finished = await finishing()
        speech.rehearse(hearing: nil, isFinal: true)
        gotReply = await replied("Sorted them by date")
        var sentWords = harness.received.last ?? ""
        check("once it is let go, all that was said goes, also what was heard before the press",
              finished && gotReply && harness.received.count == received + 2 && sentWords.contains("\nand sort them by date\n")
                  && !panel.isVisible, otherwise: harness.summary())
        listenedOn = await listensOn()
        listeningSounds = []
        received = harness.received.count
        press()
        speech.rehearse(hearing: nil, isFinal: true)
        let ended = await waitUntil(3) { state.voiceState == .off }
        check("a tap of it ends listening on as letting go does, with the stop sound, rather than without a sound",
              listenedOn && ended && listeningSounds == [.stop] && harness.received.count == received && !panel.isVisible,
              otherwise: "\(state.voiceState), \(listeningSounds.map(\.rawValue)), visible: \(panel.isVisible)")

        // MARK: A press of the shortcut while Wingsuit listens on after a reply, with “Press once to talk”

        state.setPressOnceToTalk(true)
        received = harness.received.count
        said = await sayPressingOnce("Open my documents", [["say": "Opened your documents"]])
        gotReply = await replied("Opened your documents")
        listenedOn = await listensOn()
        speech.rehearse(hearing: "and sort")
        press()
        let tookOver = state.voiceSource == .pressOnce && state.voiceState == .listening && harness.received.count == received + 1
        check("pressing the shortcut while Wingsuit listens on after a reply takes that over: it goes on as after a single press, "
                + "with what was heard",
              said && gotReply && listenedOn && tookOver && state.draft.hasPrefix("and sort"),
              otherwise: "\(state.voiceSource) \(state.voiceState), \(state.draft)")
        speech.rehearse(hearing: "and sort " + TestHarness.request("them by name", [["say": "Sorted them by name"]]))
        let paused = await finishing()
        speech.rehearse(hearing: nil, isFinal: true)
        gotReply = await replied("Sorted them by name")
        sentWords = harness.received.last ?? ""
        check("and once there has been quiet, all of it goes",
              paused && gotReply && harness.received.count == received + 2 && sentWords.contains("\nand sort them by name\n")
                  && !panel.isVisible, otherwise: harness.summary())
        listenedOn = await listensOn()
        received = harness.received.count
        speech.rehearse(hearing: TestHarness.request("and the downloads too", [["say": "Sorted the downloads too"]]))
        let lastWords = await finishing()
        press()
        speech.rehearse(hearing: nil, isFinal: true)
        gotReply = await replied("Sorted the downloads too")
        check("a press while its last words are worked out lets them go, as they would have",
              listenedOn && lastWords && gotReply && harness.received.count == received + 1
                  && (harness.received.last ?? "").contains("\nand the downloads too\n"), otherwise: harness.summary())
        state.cancelVoice()
        state.hidePanel()

        // MARK: What listening on held back plays after all when it can't start

        state.setNotifiesWhenDone(true)
        let notifies = await waitUntil(2) { state.notifier.isOn && state.notifier.permission == .allowed }
        var count = poster.posted.count
        said = await sayPressingOnce("Tidy my desk", [["sleep": 1], ["say": "Your desk is tidy."]])
        speech.problemForTesting = "The rehearsed microphone can't be turned on."
        alerts = []
        listeningSounds = []
        gotReply = await replied("Your desk is tidy.")
        _ = await waitUntil(2) { !alerts.isEmpty }
        var notices = await posted(since: count)
        check("when listening on after a reply can't start, the done sound it held back plays after all, and the notification comes quietly",
              notifies && said && gotReply && state.voiceState == .off && alerts == [.done] && listeningSounds.isEmpty
                  && notices.count == 1 && notices.first?.playsSound == false, otherwise: heard(notices))
        speech.problemForTesting = nil
        state.setPlaysDoneSound(false)
        count = poster.posted.count
        said = await sayPressingOnce("Tidy my folders", [["sleep": 1], ["say": "Your folders are tidy."]])
        speech.problemForTesting = "The rehearsed microphone can't be turned on."
        alerts = []
        listeningSounds = []
        gotReply = await replied("Your folders are tidy.")
        notices = await posted(since: count)
        check("and with the done sound off, the notification comes with its own sound",
              said && gotReply && state.voiceState == .off && alerts.isEmpty && listeningSounds.isEmpty
                  && notices.count == 1 && notices.first?.playsSound == true, otherwise: heard(notices))
        speech.problemForTesting = nil
        state.setPlaysDoneSound(true)
        state.setNotifiesWhenDone(false)
        state.setKeepsListeningAfterReplies(false)

        // MARK: The shortcut after “Hey Wingsuit”, with “Press once to talk” off

        state.setPressOnceToTalk(false)
        _ = await wakeListens(true)
        state.hidePanel()
        received = harness.received.count
        hear("Hey Wingsuit, " + TestHarness.request("what day is it", [["say": "It is Monday"]]))
        let wakeListening = await listening()
        let footnoteSaysPress = state.pressingShortcutSends
        state.hotKeyDown()
        let sendsAtOnce = state.voiceState == .finishing
        state.hotKeyUp()
        await snooze(0.5)
        let chatStaysClosed = !panel.isVisible
        hear(nil, isFinal: true)
        gotReply = await replied("It is Monday")
        check("with “Press once to talk” off, pressing the shortcut after “Hey Wingsuit” sends at once, as the chat's footnote says, "
                + "and the chat stays closed",
              wakeListening && footnoteSaysPress && sendsAtOnce && chatStaysClosed && gotReply && harness.received.count == received + 1,
              otherwise: "\(state.voiceState), footnote: \(footnoteSaysPress), visible: \(panel.isVisible), \(harness.summary())")
        let settingsText = WakeWordSettingsRows.footnoteWhenOn
        check("as Settings says, however the shortcut is set to work",
              settingsText.contains("or right away when you press the shortcut") && !settingsText.contains("just like pressing"),
              otherwise: settingsText)
        state.setPressOnceToTalk(true)

        // MARK: Typing in the chat

        state.showPanel(focus: true)
        let chatHasKeyboard = await waitUntil(2) { panel.isKey }
        state.draft = "Remind me to call"
        _ = await waitUntil(WakeWhileTyping.stillTyping) { state.wakeWhileTyping != .passesOver }
        received = harness.received.count
        hear("Hey Wingsuit, " + TestHarness.request("what time is it", [["say": "It is noon"]]))
        let wakeStarted = await listening()
        let shownAlone = state.draft.hasPrefix("What time is it")
        _ = await finishing()
        hear(nil, isFinal: true)
        gotReply = await replied("It is noon")
        sentWords = harness.received.last ?? ""
        check("with something typed in the open chat, “Hey Wingsuit” sends only what is said after it",
              chatHasKeyboard && wakeStarted && shownAlone && gotReply && harness.received.count == received + 1
                  && sentWords.contains("\nWhat time is it\n") && !sentWords.contains("Remind me"), otherwise: harness.summary())
        check("and what was typed stays in the text field, as it was", state.draft == "Remind me to call", otherwise: state.draft)

        await snooze(ListeningSound.stop.length + 0.2)    // until then the listener passes over its own stop sound
        // Claude has just worked, so the chat has given the keyboard back: the user clicks in its text field first.
        state.showPanel(focus: true)
        let chatHasKeyboardAgain = await waitUntil(2) { panel.isKey }
        await typeKey(15, "r")    // the user types in the chat
        let typing = state.wakeWhileTyping == .passesOver
        let hands = state.waiting.hands()
        state.draft = "Remind me to call Sam"
        received = harness.received.count
        for _ in 0..<3 { listener.rehearse(soundLevel: -62) }    // the room
        listener.rehearse(soundLevel: -30)    // they say something
        let heardThem = listener.isRecognizing
        hear("Hey Wingsuit, open Safari")
        await snooze(0.3)
        check("while the user types in the chat, “Hey Wingsuit” is passed over: what they type stays theirs",
              chatHasKeyboardAgain && typing && heardThem && state.voiceState == .off && !listener.isTakingDownRequest
                  && harness.received.count == received && state.draft == "Remind me to call Sam",
              otherwise: "\(state.voiceState), \(state.draft); the chat has the keyboard: \(chatHasKeyboardAgain), "
                  + "typing noticed: \(typing), heard them: \(heardThem)")
        check("nor would Claude go on by itself then with something it was waiting for", hands.sinceTypingInChat != nil && !hands.rest, otherwise: "\(hands)")
        // They talk on. Recognition starts again in the middle of it, and once they have stopped typing, hears this.
        let endedThere = !listener.isRecognizing
        listener.rehearse(soundLevel: -30)
        let startedAgain = listener.isRecognizing
        let talkingUntil = SpeechController.clock() + WakeWhileTyping.stillTyping + 0.3
        while SpeechController.clock() < talkingUntil {
            await snooze(0.2)
            listener.rehearse(soundLevel: -30)
        }
        hear("OK Wingsuit did it")
        await snooze(0.3)
        check("what recognition then hears first is in the middle of what they say: the words there begin nothing",
              endedThere && startedAgain && state.voiceState == .off && !listener.isTakingDownRequest
                  && state.wakeWhileTyping != .passesOver,
              otherwise: "\(state.voiceState), \(state.wakeWhileTyping), recognition ended \(endedThere) and started again \(startedAgain)")
        hear("OK Wingsuit did it. Hey Wingsuit, open Safari")
        check("unless they begin a sentence there", state.voiceSource == .wakeWord && state.voiceState != .off,
              otherwise: "\(state.voiceState)")
        state.cancelVoice()
        hear(nil, isFinal: true)

        state.draft = "Note: "
        received = harness.received.count
        hear("Hey Wingsuit, open")
        let takingDown = await listening()
        state.showPanel(focus: true)    // the user clicks in the chat, in case another app has taken the keyboard meanwhile
        await typeKey(7, "x")
        check("a key typed in the chat while Wingsuit takes down a request after “Hey Wingsuit” ends that, "
                + "and goes into the text field, after what was there",
              takingDown && state.voiceState == .off && state.draft == "Note: x" && harness.received.count == received
                  && !listener.isTakingDownRequest, otherwise: "\(state.voiceState), \(state.draft)")
    }
}
