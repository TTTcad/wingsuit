import AppKit

extension SelfTest {
    // MARK: - The quick end of a command, and letting go of the shortcut

    /// The microphone, made up: a piece of sound every tenth of a second, as the real one delivers them.
    @MainActor private final class MadeUpMicrophone {
        enum Sound { case quiet, talking, click }
        /// What it hears from now on. The first piece of it is there at once.
        var sound = Sound.quiet { didSet { if sound != oldValue { deliver() } } }
        /// When it last delivered a voice.
        private(set) var lastVoiceAt = 0.0
        private var task: Task<Void, Never>?

        /// Tells a listener whether to count on it, and hands it a piece of sound.
        private var isOn: ((Bool) -> Void)?
        private var hand: ((_ decibels: Double, _ voicedFor: Double) -> Void)?

        func start(for speech: SpeechController) {
            start({ speech.soundIsMadeUpForTesting = $0 }) { speech.rehearse(soundLevel: $0, voicedFor: $1) }
        }

        func start(for listener: WakeWordListener) {
            start({ listener.soundIsMadeUpForTesting = $0 }) { listener.rehearse(soundLevel: $0, voicedFor: $1) }
        }

        private func start(_ isOn: @escaping (Bool) -> Void, _ hand: @escaping (_ decibels: Double, _ voicedFor: Double) -> Void) {
            stop()
            sound = .quiet
            self.isOn = isOn
            self.hand = hand
            isOn(true)
            task = Task { @MainActor [weak self] in
                while !Task.isCancelled, let self {
                    self.deliver()
                    await snooze(0.1)
                }
            }
        }

        private func deliver() {
            switch sound {
            case .quiet: hand?(-60, 0)
            case .talking:
                lastVoiceAt = SpeechController.clock()
                hand?(-25, 0.1)
            case .click: hand?(-25, 0)
            }
        }

        func stop() {
            task?.cancel()
            task = nil
            isOn?(false)
            isOn = nil
            hand = nil
        }
    }

    /// One of the two listeners, as the test talks to it.
    private struct Ear {
        var name: String
        /// Starts listening, and waits until it does.
        var begin: @MainActor () async -> Bool
        /// Recognition has made out these words: all since it began to hear.
        var hear: @MainActor (_ words: String?, _ isFinal: Bool) -> Void
        /// Recognition was asked for its last word, and hears nothing now.
        var isAsking: @MainActor () -> Bool
        /// Goes up when another recognition starts.
        var recognition: @MainActor () -> Int
    }

    func testQuickEnd() async {
        guard SafeMode.isOn else {
            skip("the quick end of a command", "rehearsed in safe mode only; the real one is heard in live-listening")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state, speech = state.speech, listener = state.wakeListener
        guard let hands = state.instant.hands as? InstantStandIn else {
            check("in safe mode a stand-in takes the place of the Mac", false)
            return
        }
        state.instant.catalog.use([InstantApp(bundleID: "com.apple.Safari", name: "Safari"), InstantApp(bundleID: "com.apple.Notes", name: "Notes")])
        var sounds: [ListeningSound] = []
        let soundsBefore = state.playListeningSound, soundsOnBefore = state.playsListeningSounds, timingsBefore = state.pressOnceTimings
        let pressOnceBefore = state.pressOnceToTalk, languageBefore = state.voiceLanguage, opensBarBefore = state.opensBarWhileTalking
        let microphone = MadeUpMicrophone()
        state.playListeningSound = { sounds.append($0) }
        state.setPlaysListeningSounds(true)
        state.setDoesSimpleThingsInstantly(true)
        state.setOpensBarWhileTalking(false)
        state.setPressOnceToTalk(true)
        state.pressOnceTimings = .pressOnce
        state.setVoiceLanguage(.english)
        state.mode = .act
        state.draft = ""
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] {
            state.presence.center.post(name: name, object: nil)
        }
        _ = await waitUntil(10) { state.phase == .idle }
        state.startNewConversation()
        state.hidePanel()
        defer {
            waitLonger(state, false)
            microphone.stop()
            state.cancelVoice()
            state.setListensForWakeWord(false)
            listener.rehearses = false
            state.playListeningSound = soundsBefore
            state.setPlaysListeningSounds(soundsOnBefore)
            state.setDoesSimpleThingsInstantly(false)
            state.setOpensBarWhileTalking(opensBarBefore)
            state.setPressOnceToTalk(pressOnceBefore)
            state.pressOnceTimings = timingsBefore
            state.setVoiceLanguage(languageBefore)
            state.instant.pill.hide()
            state.draft = ""
            state.updateWakeListening()
        }

        let shortcut = Ear(name: "the shortcut", begin: {
            state.hotKeyDown()
            state.hotKeyUp()
            guard await self.waitUntil(3, { state.voiceState == .listening }) else { return false }
            microphone.start(for: speech)
            // The start sound waits until this can no longer be the first of two presses.
            guard await self.waitUntil(3, { sounds.last == .start }) else { return false }
            await snooze(0.4)
            return true
        }, hear: { speech.rehearse(hearing: $0, isFinal: $1) }, isAsking: { speech.isAskingForTesting }, recognition: { speech.recognitionForTesting })
        var began = 0
        let wake = Ear(name: "“Hey Wingsuit”", begin: {
            listener.rehearses = true
            state.setListensForWakeWord(true)
            state.updateWakeListening()
            guard await self.waitUntil(3, { listener.isListening }) else { return false }
            microphone.start(for: listener)
            await snooze(0.3)
            listener.rehearse(hearing: "Hey Wingsuit")
            began = listener.recognitionsStarted
            guard await self.waitUntil(3, { state.voiceState == .listening && sounds.last == .start }) else { return false }
            await snooze(0.4)
            return true
        }, hear: { words, isFinal in
            // The words are in all that a recognition says that heard them.
            listener.rehearse(hearing: words.map { listener.recognitionsStarted == began || listener.hearsAgainForTesting ? "Hey Wingsuit, " + $0 : $0 }, isFinal: isFinal)
        }, isAsking: { listener.isAskingForTesting }, recognition: { listener.recognitionsStarted })

        for ear in [shortcut, wake] {
            await testWholeCommands(harness, hands, ear, microphone) { sounds }
            await testGoingOnAfterACommand(harness, hands, ear, microphone) { sounds }
            await testEndingWhileAsked(harness, hands, ear, microphone) { sounds }
            speech.hearsAgainForTesting = true
            listener.hearsAgainForTesting = true
            await testHearingAgain(harness, hands, ear, microphone)
            speech.hearsAgainForTesting = false
            listener.hearsAgainForTesting = false
            // The listener goes on listening for the next “Hey Wingsuit”.
            check("\(ear.name): and all is over in the end", state.voiceState == .off && !ear.isAsking())
            microphone.stop()
        }
        listener.hearsAgainForTesting = true
        await testOneBreath(harness, hands, microphone) { sounds }
        await testOthersTalking(harness, microphone) { sounds }
        listener.hearsAgainForTesting = false
        microphone.stop()
        state.setListensForWakeWord(false)
        listener.rehearses = false
        state.updateWakeListening()
        await testLettingGo(harness, hands, microphone) { sounds }
        await testTakingOverWhileAsked(harness, hands, microphone)
        speech.hearsAgainForTesting = true
        await testTakingOverAndHearingAgain(harness, microphone)
        speech.hearsAgainForTesting = false
    }

    /// On a busy Mac the test may be late. Where it has something to do before a command goes, the listeners wait longer.
    private func waitLonger(_ state: AppState, _ waits: Bool = true) {
        let more = waits ? 30.0 : 0
        state.speech.longestWaitForCommand = QuickEnd.usualWait + more
        state.wakeListener.longestWaitForCommand = QuickEnd.usualWait + more
        let quiet: () -> CommandQuiet? = { [weak state] in
            state?.quietForWhatIsSaid().map { CommandQuiet(seconds: $0.seconds + more, goesAtOnce: $0.goesAtOnce, atLeast: $0.atLeast) }
        }
        state.speech.quietForCommand = quiet
        state.wakeListener.quietForCommand = quiet
    }

    /// Listening didn't even begin: there is nothing more to try.
    private func cannot(_ name: String, _ detail: String = "") { check(name, false, detail) }

    /// Talks for a moment, and recognition makes out `words` with the end of it.
    private func say(_ words: String, _ ear: Ear, _ microphone: MadeUpMicrophone, for seconds: Double = 0.4) async {
        microphone.sound = .talking
        await snooze(seconds)
        microphone.sound = .quiet
        ear.hear(words, false)
    }

    private func testWholeCommands(_ harness: TestHarness, _ hands: InstantStandIn, _ ear: Ear, _ microphone: MadeUpMicrophone,
                                   sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state, asked = harness.received.count
        waitLonger(state)
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts", "\(state.voiceState), \(sounds())") }
        let soundsAtStart = sounds()
        await say("Volume up", ear, microphone)
        check("\(ear.name): after a whole command, recognition is asked for its last word", await waitUntil(1) { ear.isAsking() },
              "\(String(format: "%.2f", SpeechController.clock() - microphone.lastVoiceAt)) s after the voice")
        check("\(ear.name): the microphone stays on meanwhile, with no sound and nothing done",
              state.voiceState == .listening && sounds() == soundsAtStart && hands.done.isEmpty, otherwise: "\(state.voiceState), \(sounds()), \(hands.done)")
        ear.hear("Volume up.", true)
        let answeredAt = SpeechController.clock()
        check("\(ear.name): with the answer it goes at once", await waitUntil(1) { hands.done.count == 1 && state.voiceState == .off },
              "\(hands.done), \(String(format: "%.2f", SpeechController.clock() - answeredAt)) s after it")
        check("\(ear.name): then comes the stop sound", sounds() == soundsAtStart + [.stop], otherwise: "\(sounds().map(\.rawValue))")

        // The last word is only made out then.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        await say("Turn the volume up", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Turn the volume up to thirty.", true)
        check("\(ear.name): what the answer adds counts", await waitUntil(1) { hands.done == ["volume 30"] && state.voiceState == .off }, otherwise: "\(hands.done)")

        // “Open Safari” may go on.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Open Safari.", true)
        await snooze(0.3)
        check("\(ear.name): “open Safari” waits a moment longer, as it may go on", hands.done.isEmpty && state.voiceState == .listening)
        state.cancelVoice()

        // It never answers.
        waitLonger(state, false)
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        await say("Mute", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        check("\(ear.name): without an answer it goes all the same", await waitUntil(2) { hands.done == ["mute"] && state.voiceState == .off },
              "\(hands.done), \(state.voiceState), \(String(format: "%.2f", SpeechController.clock() - microphone.lastVoiceAt)) s after the voice")

        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Open Safari.", true)
        check("\(ear.name): with one, “open Safari” goes after its own quiet", await waitUntil(2) { hands.done == ["open Safari"] && state.voiceState == .off },
              "\(hands.done), \(String(format: "%.2f", SpeechController.clock() - microphone.lastVoiceAt)) s after the voice")
        check("\(ear.name): Claude had nothing to do with any of it", harness.received.count == asked)
    }

    private func testGoingOnAfterACommand(_ harness: TestHarness, _ hands: InstantStandIn, _ ear: Ear, _ microphone: MadeUpMicrophone,
                                          sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state
        waitLonger(state)
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts") }
        let soundsAtStart = sounds(), first = ear.recognition(), asked = harness.received.count
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Open Safari.", true)
        microphone.sound = .talking
        let goesOn = await waitUntil(1) { ear.recognition() == first + 1 }
        check("\(ear.name): when the user goes on talking, another recognition listens on", goesOn && !ear.isAsking() && state.voiceState == .listening,
              otherwise: "\(ear.recognition() - first) more, \(state.voiceState)")
        ear.hear("And find", false)
        ear.hear("And find a banana bread recipe", false)
        await snooze(0.3)
        check("\(ear.name): both parts are one request", state.draft == "Open Safari and find a banana bread recipe", otherwise: "“\(state.draft)”")
        microphone.sound = .quiet
        await snooze(1.5)
        check("\(ear.name): which is waited for as usual, without a sound", state.voiceState == .listening && sounds() == soundsAtStart && hands.done.isEmpty,
              otherwise: "\(state.voiceState), \(sounds()), \(hands.done)")
        _ = await waitUntil(3) { state.voiceState == .finishing }
        ear.hear(nil, true)
        check("\(ear.name): and goes to Claude whole", await waitUntil(3) { harness.received.count > asked }
              && harness.received.last?.contains("Open Safari and find a banana bread recipe") == true && hands.done.isEmpty,
              otherwise: "“\(harness.received.last?.prefix(80) ?? "")”, \(hands.done)")
        _ = await waitUntil(8) { state.phase == .idle }

        // The answer is no command, and there is nothing after it: the usual rules.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        let second = ear.recognition()
        await say("Turn the volume up", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Turn the volume up for the", true)
        check("\(ear.name): an answer that is no command any more isn’t done", await waitUntil(1) { ear.recognition() == second + 1 }
              && state.voiceState == .listening && hands.done.isEmpty, otherwise: "\(state.voiceState), \(hands.done)")
        // What comes then makes it another command.
        ear.hear("To thirty", false)
        check("\(ear.name): nothing said before is lost", state.draft == "Turn the volume up for the to thirty", otherwise: "“\(state.draft)”")
        state.cancelVoice()

        // “Turn the volume up… to thirty.”
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        let third = ear.recognition()
        await say("Open Notes", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        // Somebody talks before the answer is there.
        microphone.sound = .talking
        await snooze(0.25)
        check("\(ear.name): who goes on before the answer waits for it", ear.recognition() == third && ear.isAsking() && hands.done.isEmpty)
        ear.hear("Open Notes.", true)
        _ = await waitUntil(1) { ear.recognition() == third + 1 }
        await say("And turn the volume up to thirty", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("And turn the volume up to thirty.", true)
        check("\(ear.name): two commands with a pause between them are both done, in order",
              await waitUntil(2) { hands.done == ["open Notes", "volume 30"] && state.voiceState == .off }, otherwise: "\(hands.done), \(state.voiceState)")

        // A click isn’t anybody.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        let fourth = ear.recognition()
        await say("Volume up", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        microphone.sound = .click
        ear.hear("Volume up.", true)
        let clicked = await waitUntil(1) { hands.done.count == 1 && state.voiceState == .off }
        check("\(ear.name): the clatter of a keyboard doesn’t hold it back for long", clicked && ear.recognition() - fourth <= 1, otherwise: "\(hands.done)")
    }

    /// As it is with a real microphone: a recognition that takes over hears all of it again.
    private func testHearingAgain(_ harness: TestHarness, _ hands: InstantStandIn, _ ear: Ear, _ microphone: MadeUpMicrophone) async {
        let state = harness.state
        waitLonger(state)
        // “Volume” may be the beginning of a command, whose last word isn't written yet.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts") }
        var first = ear.recognition()
        await say("Volume", ear, microphone)
        check("\(ear.name): after the beginning of a command, recognition is asked for its last word, too", await waitUntil(1) { ear.isAsking() })
        ear.hear("Volume.", true)
        check("\(ear.name): with nothing more to it, listening goes on", await waitUntil(1) { ear.recognition() == first + 1 } && state.voiceState == .listening && hands.done.isEmpty,
              otherwise: "\(state.voiceState), \(hands.done)")
        check("\(ear.name): and what was said stays", state.draft == "Volume.", otherwise: "“\(state.draft)”")
        await say("Volume up", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Volume up.", true)
        check("\(ear.name): a command with a pause in it is done", await waitUntil(2) { hands.done.count == 1 && state.voiceState == .off }, otherwise: "\(hands.done), “\(state.draft)”")

        // Nothing flickers while the next recognition catches up, and no command goes for that.
        hands.forget()
        let asked = harness.received.count
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        first = ear.recognition()
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Open Safari.", true)
        microphone.sound = .talking
        _ = await waitUntil(1) { ear.recognition() == first + 1 }
        ear.hear("Open", false)
        check("\(ear.name): what was made out before stands until it has caught up", state.draft == "Open Safari.", otherwise: "“\(state.draft)”")
        ear.hear("Open Safari and find a banana bread recipe", false)
        check("\(ear.name): then its own words take their place", state.draft == "Open Safari and find a banana bread recipe", otherwise: "“\(state.draft)”")
        microphone.sound = .quiet
        _ = await waitUntil(5) { state.voiceState == .finishing }
        ear.hear(nil, true)
        check("\(ear.name): and that goes to Claude, once", await waitUntil(3) { harness.received.count > asked }
              && harness.received.last?.contains("Open Safari and find a banana bread recipe") == true && hands.done.isEmpty,
              otherwise: "“\(harness.received.last?.prefix(80) ?? "")”, \(hands.done)")
        _ = await waitUntil(8) { state.phase == .idle }
    }

    /// “Hey Wingsuit, volume up”, said without a pause: it needs no start sound. That comes as soon as it is clear that listening goes on.
    private func testOneBreath(_ harness: TestHarness, _ hands: InstantStandIn, _ microphone: MadeUpMicrophone, sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state, listener = state.wakeListener
        waitLonger(state)
        /// Calls Wingsuit with a voice that ends as the name is made out, or goes on.
        func call(_ goesOn: Bool = false) async -> Bool {
            hands.forget()
            guard await waitUntil(3, { state.voiceState == .off }) else { return false }
            // Right after the last words, the name would be more of the same talk.
            microphone.sound = .quiet
            await snooze(WakeGate.pauseBetweenTalks + 0.2)
            listener.rehearses = true
            state.setListensForWakeWord(true)
            state.updateWakeListening()
            guard await waitUntil(3, { listener.isListening }) else { return false }
            microphone.start(for: listener)
            await snooze(0.3)
            microphone.sound = .talking
            await snooze(0.5)
            if !goesOn { microphone.sound = .quiet }
            listener.rehearse(hearing: "Hey Wingsuit")
            return await waitUntil(3) { state.voiceState == .listening }
        }
        var before = sounds()
        guard await call() else { return cannot("“Hey Wingsuit” in one breath: listening starts") }
        check("after “Hey Wingsuit”, recognition is asked at once for what was said with it", await waitUntil(1) { listener.isAskingForTesting })
        check("and the start sound waits for that", sounds() == before, otherwise: "\(sounds().map(\.rawValue))")
        listener.rehearse(hearing: "Hey Wingsuit, volume up.", isFinal: true)
        check("a command said in the same breath is done", await waitUntil(1) { hands.done.count == 1 && state.voiceState == .off }, otherwise: "\(hands.done), \(state.voiceState)")
        check("with the stop sound only", sounds() == before + [.stop], otherwise: "\(sounds().dropFirst(before.count).map(\.rawValue))")

        before = sounds()
        guard await call() else { return cannot("“Hey Wingsuit” alone: listening starts") }
        _ = await waitUntil(1) { listener.isAskingForTesting }
        listener.rehearse(hearing: "Hey Wingsuit.", isFinal: true)
        check("after the name alone, the start sound comes with the answer", await waitUntil(1) { sounds() == before + [.start] } && state.voiceState == .listening,
              otherwise: "\(sounds().dropFirst(before.count).map(\.rawValue)), \(state.voiceState)")
        await snooze(0.5)
        microphone.sound = .talking
        await snooze(0.4)
        microphone.sound = .quiet
        listener.rehearse(hearing: "Hey Wingsuit, mute")
        _ = await waitUntil(1) { listener.isAskingForTesting }
        listener.rehearse(hearing: "Hey Wingsuit, mute.", isFinal: true)
        check("and what is said after it is heard", await waitUntil(1) { hands.done == ["mute"] && state.voiceState == .off } && sounds() == before + [.start, .stop],
              otherwise: "\(hands.done), \(sounds().dropFirst(before.count).map(\.rawValue))")

        before = sounds()
        guard await call(true) else { return cannot("“Hey Wingsuit”, and on: listening starts") }
        let since = SpeechController.clock()
        listener.rehearse(hearing: "Hey Wingsuit, find")
        check("while the user talks on, the start sound comes soon all the same", await waitUntil(2) { sounds() == before + [.start] } && SpeechController.clock() - since > WakeWordListener.startSoundWaits - 0.1,
              "\(String(format: "%.2f", SpeechController.clock() - since)) s after the name")
        microphone.sound = .quiet
        state.cancelVoice()

        // The recognition that heard the name has heard a television for a while before that: too much to hear it all again.
        listener.hearsAgainForTesting = false
        defer { listener.hearsAgainForTesting = true }
        before = sounds()
        guard await call() else { return cannot("“Hey Wingsuit” after a television: listening starts") }
        let isAskedAtOnce = listener.isAskingForTesting
        check("where not everything can be heard again, the start sound comes at once", await waitUntil(1) { sounds() == before + [.start] } && !isAskedAtOnce,
              otherwise: "\(sounds().dropFirst(before.count).map(\.rawValue)), asked \(isAskedAtOnce)")
        await snooze(0.5)
        microphone.sound = .talking
        await snooze(0.4)
        microphone.sound = .quiet
        listener.rehearse(hearing: "Hey Wingsuit, volume")
        await snooze(0.8)
        check("and nothing is asked at the beginning of a command", !listener.isAskingForTesting && state.voiceState == .listening && hands.done.isEmpty,
              otherwise: "\(state.voiceState), \(hands.done)")
        listener.rehearse(hearing: "Hey Wingsuit, volume up")
        check("only once it is whole, as ever", await waitUntil(1) { listener.isAskingForTesting })
        state.cancelVoice()
        waitLonger(state, false)
    }

    /// Others go on talking in the room, as on a television.
    private func testOthersTalking(_ harness: TestHarness, _ microphone: MadeUpMicrophone, sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state, listener = state.wakeListener
        waitLonger(state)
        func listens() async -> Bool {
            state.cancelVoice()
            guard await waitUntil(3, { state.voiceState == .off }) else { return false }
            listener.rehearses = true
            state.setListensForWakeWord(true)
            state.updateWakeListening()
            guard await waitUntil(3, { listener.isListening }) else { return false }
            microphone.start(for: listener)
            await snooze(WakeGate.pauseBetweenTalks + 0.3)    // somebody begins to talk
            microphone.sound = .talking
            await snooze(0.3)
            return true
        }
        guard await listens() else { return cannot("“Hey Wingsuit” while others talk") }
        let before = sounds()
        listener.rehearse(hearing: "Hey Wingsuit")
        let since = SpeechController.clock()
        _ = await waitUntil(2) { sounds() == before + [.start] }
        let took = SpeechController.clock() - since
        check("without a word after the name, the start sound comes within a second, whoever is talking", sounds() == before + [.start] && took > 0.8 && took < WakeWordListener.startSoundWaits - 0.2,
              "\(String(format: "%.2f", took)) s after the name")

        // What was said to somebody else, a pause, then the name: hearing it all again would bring that back.
        guard await listens() else { return cannot("“Hey Wingsuit” after something else") }
        microphone.sound = .quiet
        listener.rehearse(hearing: "Yeah, I'll send you that by noon", endsPhrase: true)
        listener.rehearse(hearing: "Hey Wingsuit")
        _ = await waitUntil(2) { state.voiceState == .listening }
        await snooze(0.6)
        let isAsked = listener.isAskingForTesting
        microphone.sound = .talking
        await snooze(0.3)
        microphone.sound = .quiet
        listener.rehearse(hearing: "Hey Wingsuit, open Safari")
        _ = await waitUntil(2) { listener.isAskingForTesting }
        let recognition = listener.recognitionsStarted
        microphone.sound = .talking
        await snooze(0.3)
        listener.rehearse(hearing: "Hey Wingsuit, open Safari.", isFinal: true)
        microphone.sound = .quiet
        _ = await waitUntil(2) { listener.recognitionsStarted == recognition + 1 }
        // The next recognition only hears what is new, so its words are.
        listener.rehearse(hearing: "And find a recipe")
        check("what was said to others before a pause and “Hey Wingsuit” never gets into the request", !isAsked && state.draft == "Open Safari and find a recipe", otherwise: "asked \(isAsked), “\(state.draft)”")
        state.cancelVoice()
        waitLonger(state, false)
    }

    /// The user presses the shortcut to add to a question. Heard again, it is first written without its question mark.
    private func testTakingOverAndHearingAgain(_ harness: TestHarness, _ microphone: MadeUpMicrophone) async {
        let state = harness.state, speech = state.speech, asked = harness.received.count
        waitLonger(state)
        state.setPressOnceToTalk(true)
        state.startVoice(from: .followUp)
        guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on") }
        microphone.start(for: speech)
        await snooze(0.5)
        let first = speech.recognitionForTesting
        microphone.sound = .talking
        await snooze(0.3)
        microphone.sound = .quiet
        speech.rehearse(hearing: "What time is it?")
        let isAsked = await waitUntil(1) { speech.isAskingForTesting }
        state.hotKeyDown()
        state.hotKeyUp()
        speech.rehearse(hearing: "What time is it?", isFinal: true)
        _ = await waitUntil(1) { speech.recognitionForTesting == first + 1 }
        waitLonger(state, false)
        for words in ["What", "What time is", "What time is it"] { speech.rehearse(hearing: words) }
        // Taken for a whole command once more, it would go, or recognition be asked for its last word on it.
        let isTaken = await waitUntil(0.4) { state.voiceState != .listening || speech.isAskingForTesting }
        check("a question the user has more to say to isn't answered because it is written without its mark", isAsked && !isTaken && state.draft == "What time is it", otherwise: "asked \(isAsked), \(state.voiceState), “\(state.draft)”")
        speech.rehearse(hearing: "What time is it in the town where Anna lives")
        check("with more words, it is what they say by then", state.draft == "What time is it in the town where Anna lives" && state.voiceState == .listening && harness.received.count == asked)
        state.cancelVoice()
        microphone.stop()
    }

    private func testEndingWhileAsked(_ harness: TestHarness, _ hands: InstantStandIn, _ ear: Ear, _ microphone: MadeUpMicrophone,
                                      sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state
        func press() {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        // Escape, and an answer after it.
        waitLonger(state)
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts") }
        await say("Volume up", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        state.cancelVoice()
        // “Hey Wingsuit” with a command after it would call it again.
        if ear.name == "the shortcut" { ear.hear("Volume up.", true) }
        await snooze(0.3)
        check("\(ear.name): cancelled while recognition was asked, nothing is done", state.voiceState == .off && hands.done.isEmpty && !ear.isAsking(),
              otherwise: "\(hands.done), \(state.voiceState)")
        microphone.stop()
        state.cancelVoice()

        // The shortcut sends what may go on.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        ear.hear("Open Safari.", true)
        press()
        check("\(ear.name): pressing the shortcut sends it at once", await waitUntil(1) { hands.done == ["open Safari"] && state.voiceState == .off },
              otherwise: "\(hands.done), \(state.voiceState)")

        // The user talked on before the answer, and has pressed the shortcut since.
        hands.forget()
        guard await ear.begin() else { return cannot("\(ear.name): listening starts again") }
        let first = ear.recognition()
        await say("Open Safari", ear, microphone)
        _ = await waitUntil(1) { ear.isAsking() }
        microphone.sound = .talking
        await snooze(0.25)
        press()
        microphone.sound = .quiet
        let ended = await waitUntil(1) { state.voiceState == .finishing }
        check("\(ear.name): what was said since is not forgotten", ended && ear.recognition() == first && hands.done.isEmpty,
              otherwise: "\(state.voiceState), \(ear.recognition() - first) more, \(hands.done)")
        ear.hear("Open Safari.", true)
        let heardNext = await waitUntil(1) { ear.recognition() == first + 1 }
        check("\(ear.name): another recognition hears it", heardNext && hands.done.isEmpty && state.voiceState == .finishing)
        ear.hear("And Notes.", true)
        check("\(ear.name): and then all of it goes", await waitUntil(2) { hands.done == ["open Safari", "open Notes"] && state.voiceState == .off },
              otherwise: "\(hands.done), “\(state.draft)”")
    }

    // MARK: Letting go

    private func testLettingGo(_ harness: TestHarness, _ hands: InstantStandIn, _ microphone: MadeUpMicrophone,
                               sounds: @MainActor () -> [ListeningSound]) async {
        let state = harness.state, speech = state.speech
        state.setPressOnceToTalk(false)
        defer { state.setPressOnceToTalk(true) }
        func hold() async -> Bool {
            state.hotKeyDown()
            guard await waitUntil(3, { state.voiceState == .listening && sounds().last == .start }) else { return false }
            microphone.start(for: speech)
            await snooze(0.5)
            return true
        }

        // Let go in the middle of the last word.
        hands.forget()
        guard await hold() else { return cannot("holding the shortcut listens") }
        microphone.sound = .talking
        await snooze(0.4)
        speech.rehearse(hearing: "Turn the volume up to")
        let letGoAt = SpeechController.clock()
        state.hotKeyUp()
        check("let go in the middle of a word, Wingsuit goes on listening", state.voiceState == .listening && sounds().last == .start)
        check("and the chat says nothing else for that moment", state.pushToTalkActive)
        await snooze(0.15)
        microphone.sound = .quiet
        check("until the voice is over, and then the stop sound comes", await waitUntil(1) { state.voiceState == .finishing } && sounds().last == .stop,
              "\(String(format: "%.2f", SpeechController.clock() - letGoAt)) s after it")
        check("then the shortcut is no longer held", !state.pushToTalkActive)
        speech.rehearse(hearing: "Turn the volume up to thirty", isFinal: true)
        check("so the last word counts", await waitUntil(1) { hands.done == ["volume 30"] && state.voiceState == .off }, otherwise: "\(hands.done)")

        // With nobody talking, and with a voice that doesn't stop.
        hands.forget()
        guard await hold() else { return cannot("holding the shortcut listens again") }
        microphone.sound = .talking
        await snooze(0.3)
        speech.rehearse(hearing: "Mute")
        microphone.sound = .quiet
        await snooze(0.6)
        let quietAt = SpeechController.clock()
        state.hotKeyUp()
        let endedInQuiet = await waitUntil(1) { state.voiceState == .finishing }
        let inQuiet = SpeechController.clock() - quietAt
        speech.rehearse(hearing: "Mute.", isFinal: true)
        _ = await waitUntil(1) { state.voiceState == .off }
        guard await hold() else { return cannot("holding the shortcut listens again") }
        microphone.sound = .talking
        await snooze(0.3)
        speech.rehearse(hearing: "Turn the")
        let talkingAt = SpeechController.clock()
        state.hotKeyUp()
        let endedWhileTalking = await waitUntil(2) { state.voiceState == .finishing }
        let whileTalking = SpeechController.clock() - talkingAt
        check("let go in the quiet it ends sooner than with a voice that goes on and on, which is waited for half a second",
              endedInQuiet && endedWhileTalking && inQuiet < whileTalking && whileTalking >= LettingGo.longest - 0.05,
              "\(String(format: "%.2f and %.2f", inQuiet, whileTalking)) s")
        speech.rehearse(hearing: "Turn the", isFinal: true)
        state.cancelVoice()
        _ = await waitUntil(8) { state.phase == .idle }

        // A tap right after letting go does what a tap does.
        hands.forget()
        guard await hold() else { return cannot("holding the shortcut listens again") }
        microphone.sound = .talking
        await snooze(0.3)
        speech.rehearse(hearing: "Mute")
        state.hotKeyUp()
        let stillListens = state.voiceState == .listening
        state.hotKeyDown()
        state.hotKeyUp()
        check("a tap right after letting go opens the chat, as ever", stillListens && harness.panel.isVisible && !state.pushToTalkActive,
              otherwise: "\(stillListens), \(harness.panel.isVisible)")
        microphone.sound = .quiet
        _ = await waitUntil(1) { state.voiceState == .finishing }
        speech.rehearse(hearing: "Mute.", isFinal: true)
        _ = await waitUntil(2) { state.voiceState == .off && hands.done == ["mute"] }
        state.hidePanel()

        // Pressed once to talk, again to send, and once more as it still listens.
        state.setPressOnceToTalk(true)
        hands.forget()
        state.hotKeyDown()
        state.hotKeyUp()
        _ = await waitUntil(3) { state.voiceState == .listening }
        microphone.start(for: speech)
        await snooze(state.doublePressInterval + 0.2)
        microphone.sound = .talking
        await snooze(0.3)
        speech.rehearse(hearing: "Open Notes")
        state.hotKeyDown()
        state.hotKeyUp()
        let goesOn = state.voiceState == .listening
        state.hotKeyDown()
        state.hotKeyUp()
        check("pressed to send, it listens until the voice is over too; pressed once more, it ends at once",
              goesOn && state.voiceState == .finishing, otherwise: "\(goesOn), \(state.voiceState)")
        speech.rehearse(hearing: "Open Notes", isFinal: true)
        check("and what was said goes", await waitUntil(1) { hands.done == ["open Notes"] && state.voiceState == .off }, otherwise: "\(hands.done)")
        microphone.stop()
    }

    /// Listening on after a reply, a whole command was heard, and the user presses the shortcut to say more.
    private func testTakingOverWhileAsked(_ harness: TestHarness, _ hands: InstantStandIn, _ microphone: MadeUpMicrophone) async {
        let state = harness.state, speech = state.speech
        for holding in [false, true] {
            let how = holding ? "held" : "pressed"
            waitLonger(state)
            state.setPressOnceToTalk(!holding)
            hands.forget()
            state.startVoice(from: .followUp)
            guard await waitUntil(3, { state.voiceState == .listening }) else { return cannot("Wingsuit listens on") }
            microphone.start(for: speech)
            await snooze(0.5)
            let first = speech.recognitionForTesting
            microphone.sound = .talking
            await snooze(0.3)
            microphone.sound = .quiet
            speech.rehearse(hearing: "Open Safari")
            _ = await waitUntil(1) { speech.isAskingForTesting }
            state.hotKeyDown()
            if !holding { state.hotKeyUp() }
            speech.rehearse(hearing: "Open Safari.", isFinal: true)
            let goesOn = await waitUntil(1) { speech.recognitionForTesting == first + 1 }
            waitLonger(state, false)
            await snooze(1.5)
            check("the shortcut \(how) after a whole command: there is more to come, so nothing is done yet",
                  goesOn && state.voiceState == .listening && hands.done.isEmpty, otherwise: "\(goesOn), \(state.voiceState), \(hands.done)")
            speech.rehearse(hearing: "And Notes")
            if holding { state.hotKeyUp() }
            _ = await waitUntil(2) { speech.isAskingForTesting || state.voiceState == .finishing }
            speech.rehearse(hearing: "And Notes.", isFinal: true)
            check("the shortcut \(how) after a whole command: then all of it is", await waitUntil(3) { hands.done == ["open Safari", "open Notes"] && state.voiceState == .off },
                  otherwise: "\(hands.done), \(state.voiceState), “\(state.draft)”")
        }
        microphone.stop()

        // The microphone changes just then.
        waitLonger(state)
        state.setPressOnceToTalk(true)
        hands.forget()
        state.hotKeyDown()
        state.hotKeyUp()
        _ = await waitUntil(3) { state.voiceState == .listening }
        microphone.start(for: speech)
        await snooze(state.doublePressInterval + 0.2)
        microphone.sound = .talking
        await snooze(0.3)
        microphone.sound = .quiet
        speech.rehearse(hearing: "Open Safari")
        _ = await waitUntil(1) { speech.isAskingForTesting }
        speech.rehearseAnotherMicrophone()
        check("with another microphone it doesn’t wait for the old one’s answer", !speech.isAskingForTesting && state.voiceState == .listening)
        await snooze(0.5)
        microphone.sound = .talking
        await snooze(0.3)
        microphone.sound = .quiet
        waitLonger(state, false)
        speech.rehearse(hearing: "And Notes")
        // The new recognition may have been asked already when the user went on, and is asked again then.
        let bothDone = await waitUntil(3) {
            if speech.awaitsAnswerForTesting { speech.rehearse(hearing: nil, isFinal: true) }
            return hands.done == ["open Safari", "open Notes"] && state.voiceState == .off
        }
        check("and nothing said before or after is lost", bothDone, otherwise: "\(hands.done), \(state.voiceState), “\(state.draft)”")
        microphone.stop()
    }
}
