import AppKit

extension SelfTest {
    // MARK: - “Hey Wingsuit”, “Hey Wingsuit, stop”, and listening on after replies

    /// The self-test's safe mode never touches the microphone, nor asks macOS about it: the test plays the
    /// part of the microphone and of speech recognition, and stands in for the questions macOS would ask.
    func testWakeWords() async {
        guard SafeMode.isOn else {
            skip("“Hey Wingsuit”", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let listener = state.wakeListener
        let speech = state.speech
        let dot = state.listeningDot

        var sounds: [ListeningSound] = []
        var opened: [Hint.Action] = []
        var asks = 0
        var answer = VoicePermission.allowed
        let playsSounds = state.playListeningSound
        let usualTimings = state.pressOnceTimings
        let usualLanguage = state.voiceLanguage
        let usualAdvances = state.advancesStepsByItself
        let usualAsk = listener.askForVoiceAccess
        let usualOpen = listener.openSettingsPage
        let usualOnDevice = listener.supportsOnDeviceRecognition
        let usualRetry = listener.firstRetryDelay
        let usualLateRetry = listener.firstRetryAfterGivingUp
        let usualMicrophone = listener.chooseMicrophone
        state.playListeningSound = { sounds.append($0) }
        listener.openSettingsPage = { opened.append($0) }
        listener.askForVoiceAccess = { done in
            asks += 1
            state.setup.override?.voice = answer
            done()
        }
        defer {
            state.setListensForWakeWord(false)
            state.setKeepsListeningAfterReplies(false)
            state.cancelVoice()
            listener.rehearses = false
            listener.problemForTesting = nil
            listener.firstRetryDelay = usualRetry
            listener.firstRetryAfterGivingUp = usualLateRetry
            listener.chooseMicrophone = usualMicrophone
            listener.askForVoiceAccess = usualAsk
            listener.openSettingsPage = usualOpen
            listener.supportsOnDeviceRecognition = usualOnDevice
            state.playListeningSound = playsSounds
            state.pressOnceTimings = usualTimings
            state.setVoiceLanguage(usualLanguage)
            state.setAdvancesStepsByItself(usualAdvances)
            state.setPlaysListeningSounds(true)
            state.setOpensBarWhileTalking(false)
            state.setup.override?.voice = .allowed
            state.setup.refreshPermissions()
            state.mode = .act
            state.draft = ""
            state.updateWakeListening()
        }
        // Short, so the test does not take long: the same rules as a single press of the shortcut, sooner.
        let shortTimings = ListeningTimings(firstWords: 1.4, longestWithoutWords: 3, quiet: 1.0, longest: 20, hearsSound: true)
        state.pressOnceTimings = shortTimings
        state.setPressOnceToTalk(true)
        state.setPlaysListeningSounds(true)
        state.setOpensBarWhileTalking(false)
        state.setKeepsListeningAfterReplies(false)
        state.mode = .act
        state.draft = ""
        // Whoever ran before may have locked the Mac, as far as the app can tell: now it is back.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] {
            state.presence.center.post(name: name, object: nil)
        }
        let missedTheEnd = Hint(text: "Claude may have missed the end. Check the text, then press Return.")
        var gotReply = false
        let didNotCatchThat = Hint(text: "Claude didn’t catch that. Try again, or type instead.")

        func hear(_ words: String?, endsPhrase: Bool = false, isFinal: Bool = false) { listener.rehearse(hearing: words, endsPhrase: endsPhrase, isFinal: isFinal) }
        func press() {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        func listening() async -> Bool { await waitUntil(2) { state.voiceState == .listening } }
        func finishing(_ seconds: Double = 3) async -> Bool { await waitUntil(seconds) { state.voiceState == .finishing } }
        /// Recognition hears no more; the last words come in.
        func lastWords() async -> Bool {
            guard await finishing() else { return false }
            hear(nil, isFinal: true)
            return await waitUntil(3) { state.voiceState == .off }
        }
        func lastWordsOfFollowUp() async -> Bool {
            guard await finishing() else { return false }
            speech.rehearse(hearing: nil, isFinal: true)
            return await waitUntil(3) { state.voiceState == .off }
        }
        func dotIsGone() async -> Bool { await waitUntil(1) { !dot.isShowing && dot.windowForTesting?.isVisible != true } }
        func replied(_ text: String) async -> Bool {
            await waitUntil(8) { state.phase == .idle && harness.lastAssistantText == text }
        }
        func working(_ text: String) async -> Bool {
            await waitUntil(5) { state.phase == .working && harness.lastAssistantText == text }
        }
        func listensOn() async -> Bool { await waitUntil(2) { state.voiceSource == .followUp && state.voiceState == .listening } }
        func noFollowUp() async -> Bool {
            await snooze(0.5)
            return state.voiceState == .off
        }
        func typeKey(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = []) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: panel.window.windowNumber, context: nil,
                                                   characters: characters, charactersIgnoringModifiers: characters,
                                                   isARepeat: false, keyCode: keyCode) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            await snooze(0.2)
        }

        // MARK: The settings

        let freshSuite = NSTemporaryDirectory() + "wingsuit-wake-settings-\(getpid())"
        if let fresh = UserDefaults(suiteName: freshSuite) {
            let first = AppState(defaults: fresh)
            check("at first, Wingsuit does not listen for “Hey Wingsuit”, and listens on after replies",
                  !first.listensForWakeWord && first.keepsListeningAfterReplies && first.wakeListener.status == .off)
            // Were it to ask, it would ask now: macOS has not been asked about the microphone yet.
            var firstAsks = 0
            var firstOpens = 0
            first.setup.override = SetupChecker.Override(cliPath: nil, canSeeScreen: true, canControl: true, voice: .notAsked)
            first.wakeListener.askForVoiceAccess = { _ in firstAsks += 1 }
            first.wakeListener.openSettingsPage = { _ in firstOpens += 1 }
            first.setListensForWakeWord(true)
            first.setKeepsListeningAfterReplies(false)
            check("turning “Hey Wingsuit” on before Wingsuit has started asks macOS nothing, and opens nothing",
                  firstAsks == 0 && firstOpens == 0 && first.listensForWakeWord && first.wakeListener.status == .off
                      && first.wakeListener.noticeWhileOff == nil && !first.wakeListener.isListening,
                  "\(firstAsks) asked, \(firstOpens) opened, \(first.wakeListener.status)")
            let reread = AppState(defaults: fresh)
            check("and both switches are remembered", reread.listensForWakeWord && !reread.keepsListeningAfterReplies)
            fresh.removePersistentDomain(forName: freshSuite)
        }
        let onText = WakeWordSettingsRows.footnoteWhenOn
        check("Settings says how “Hey Wingsuit” works, that the microphone stays on, and what goes to Claude",
              onText.hasPrefix("Say “Hey Wingsuit”, then what you need.") && onText.contains("quiet for 3 seconds")
                  && onText.contains("or right away when you press the shortcut") && onText.contains("“Hey Wingsuit, stop”")
                  && onText.contains("microphone stays on") && onText.contains("orange dot")
                  && onText.contains("Listening for “Hey Wingsuit” happens on this Mac only")
                  && onText.hasSuffix("nothing it hears goes to Claude until you say “Hey Wingsuit”."), onText)
        check("and what listening on after replies does",
              WakeWordSettingsRows.keepListeningFootnote
                  == "After Wingsuit answers something you said, it listens for 3 more seconds, so you can just keep talking.")
        let noOnDevice = WakeStatus.problem(.noOnDeviceRecognition(.french)).line
        check("a Mac that can't recognize the language on its own is told what to do, with the language's name in English",
              noOnDevice == "This Mac can’t recognize French speech on its own yet. macOS may be downloading what it needs: then “Hey Wingsuit” starts "
                  + "working by itself. If it doesn’t, turn on Dictation in Keyboard settings, or pick another voice language."
                  && WakeStatus.problem(.noOnDeviceRecognition(.french)).buttonTitle == "Open System Settings", noOnDevice)
        check("each state has a line of its own, and a button only where there is something to do",
              WakeStatus.listening.line == "Listening for “Hey Wingsuit”."
                  && WakeStatus.paused(.talking).line == "Paused while you talk to Wingsuit."
                  && WakeStatus.paused(.away).line == "Paused while your Mac is locked or asleep."
                  && WakeStatus.listening.buttonTitle == nil && WakeStatus.paused(.away).buttonTitle == nil
                  && WakeStatus.problem(.notAsked).buttonTitle == "Allow…"
                  && WakeStatus.problem(.notAllowed).buttonTitle == "Open System Settings"
                  && WakeStatus.problem(.keepsFailing("The microphone keeps changing.")).buttonTitle == nil)
        let notInJapanese = WakeStatus.problem(.notInLanguage(.japanese))
        check("in a language it can't make the words out in, it says so, and how to use it",
              notInJapanese.line
                  == "Wingsuit can’t listen for “Hey Wingsuit” in Japanese yet. Pick another voice language to use it."
                  && notInJapanese.buttonTitle == nil, notInJapanese.line)
        check("with only a Bluetooth headset's microphone, it says why it waits",
              WakeStatus.paused(.bluetooth).line
                  == "Paused while the only microphone is your Bluetooth headset’s, so it keeps sounding its best.")
        let givenUp = WakeStatus.problem(.keepsFailing("No microphone was found.")).line
        check("having given up, it says it tries again by itself, and how to try now",
              givenUp == "Wingsuit stopped listening for “Hey Wingsuit”. No microphone was found. "
                  + "Wingsuit will try again by itself later. To try now, turn this off and on again.", givenUp)

        // MARK: Turning it on

        check("while it is off, nothing listens", !listener.isListening && listener.status == .off)
        state.setup.override?.voice = .notAsked
        state.setup.refreshPermissions()
        answer = .denied
        asks = 0
        state.setListensForWakeWord(true)
        check("turning it on asks macOS about the microphone and Speech Recognition, if it never has", asks == 1)
        check("turned down, the switch goes back off, and the line under it says what to do",
              !state.listensForWakeWord && listener.status == .problem(.notAllowed) && !listener.isListening, "\(listener.status)")
        state.followWakeRemedy()
        check("with a button that opens the right page of System Settings", opened == [.openVoiceSettings], "\(opened)")
        state.setup.override?.voice = .allowed
        state.updateWakeListening()
        check("once they are on, that goes away", listener.status == .off, "\(listener.status)")
        state.setup.override?.voice = .denied
        state.setup.refreshPermissions()
        asks = 0
        state.setListensForWakeWord(true)
        check("turned off for Wingsuit already: nothing is asked, and the switch goes back off",
              asks == 0 && !state.listensForWakeWord && listener.status == .problem(.notAllowed), "\(listener.status)")
        state.setup.override?.voice = .notAsked
        state.setup.refreshPermissions()
        answer = .allowed
        listener.rehearses = true    // the test plays the part of the microphone from here on
        state.setListensForWakeWord(true)
        check("allowed when asked, it listens", asks == 1 && state.listensForWakeWord && listener.isListening
              && listener.status == .listening, "\(listener.status)")
        state.setup.override?.voice = .denied
        state.setup.refreshPermissions()    // as Wingsuit does now and then
        state.updateWakeListening()
        check("turned off in System Settings later, it pauses, the switch stays on, and the line says why",
              state.listensForWakeWord && !listener.isListening && listener.status == .problem(.notAllowed), "\(listener.status)")
        state.setup.override?.voice = .allowed
        state.updateWakeListening()
        check("and turned on again, it goes on by itself", listener.isListening && listener.status == .listening, "\(listener.status)")

        // Recognized on this Mac, or not at all.
        let unsupported = VoiceLanguage.german
        listener.supportsOnDeviceRecognition = { $0 != unsupported }
        state.setVoiceLanguage(unsupported)
        check("in a language this Mac can't recognize on its own, it doesn't listen, and says what to do",
              !listener.isListening && listener.status == .problem(.noOnDeviceRecognition(unsupported))
                  && listener.status.line.contains("recognize German speech"), "\(listener.status)")
        opened = []
        state.followWakeRemedy()
        check("with a button for the Keyboard settings, where Dictation is", opened == [.openDictationSettings], "\(opened)")
        state.setVoiceLanguage(.english)
        check("another language is looked at again, and it listens in that one",
              listener.isListening && listener.language == .english && listener.status == .listening, "\(listener.status)")

        // Only in languages written in the Latin alphabet: the words are made out in what recognition writes.
        state.setVoiceLanguage(.japanese)
        check("in Japanese, it doesn't listen, and says why", !listener.isListening
              && listener.status == .problem(.notInLanguage(.japanese)), "\(listener.status)")
        state.setVoiceLanguage(.english)
        check("back in English, it listens", listener.isListening && listener.status == .listening, "\(listener.status)")

        // Not through a Bluetooth headset's microphone, which would make the headset sound worse all the while.
        listener.chooseMicrophone = { .none }
        state.updateWakeListening()
        check("with only a Bluetooth headset's microphone, it doesn't listen, and says why",
              !listener.isListening && listener.status == .paused(.bluetooth), "\(listener.status)")
        listener.chooseMicrophone = { .instead(42) }
        state.updateWakeListening()
        check("with another one as well, it listens with that one",
              listener.isListening && listener.microphone == .instead(42) && listener.status == .listening, "\(listener.status)")
        listener.chooseMicrophone = { .usual }
        state.updateWakeListening()
        check("and with the usual one again once the headset is put away", listener.isListening && listener.microphone == .usual)

        // MARK: Speech recognition runs only while there is speech-like sound

        await snooze(0.2)    // the microphone settles
        let started = listener.recognitionsStarted
        for _ in 0..<3 { listener.rehearse(soundLevel: -62) }
        check("the quiet of the room starts nothing", !listener.isRecognizing && listener.recognitionsStarted == started)
        listener.rehearse(soundLevel: -30)
        check("speech-like sound starts speech recognition", listener.isRecognizing && listener.recognitionsStarted == started + 1)
        await snooze(WakeGate.quietBeforeEnding + 0.15)
        listener.rehearse(soundLevel: -62)
        check("and it ends once it has been quiet for a while", !listener.isRecognizing)
        check("sound alone is not taken for anything", state.voiceState == .off && state.phase == .idle)
        hear("And so we went to the beach", isFinal: true)
        check("nor is talking without the words", state.voiceState == .off && !listener.isTakingDownRequest && !dot.isShowing)

        // MARK: “Hey Wingsuit”, then a request

        state.hidePanel()
        state.draft = "Typed earlier"
        var received = harness.received.count
        sounds = []
        hear("Hey Wingsuit")
        check("“Hey Wingsuit” starts listening, as a single press of the shortcut does",
              state.voiceSource == .wakeWord && state.voiceState != .off && dot.isShowing, "\(state.voiceState)")
        check("the start sound plays, and the chat stays closed", await listening() && sounds == [.start] && !panel.isVisible,
              "\(sounds.map(\.rawValue))")
        check("by the same rules", listener.timingsForTesting == state.pressOnceTimings)
        check("it goes on listening for what follows", listener.isListening && listener.isTakingDownRequest
              && listener.status == .listening, "\(listener.status)")
        hear("Hey Wingsuit, open my downloads")
        check("only what follows the words is taken down", state.draft == "Open my downloads", state.draft)
        hear("Hey Wingsuit, open my downloads " + TestHarness.request("folder", [["say": "Opened your downloads"]]))
        check("once there has been quiet, it stops, with the stop sound", await finishing() && sounds == [.start, .stop],
              "\(state.voiceState), \(sounds.map(\.rawValue))")
        check("and the dot goes", await dotIsGone())
        hear(nil, isFinal: true)
        gotReply = await replied("Opened your downloads")
        var sentWords = harness.received.last ?? ""
        check("what was said after the words is sent, and nothing else",
              gotReply && harness.received.count == received + 1
                  && sentWords.contains("\nOpen my downloads folder\n") && !sentWords.contains("Wingsuit")
                  && !sentWords.contains("Typed earlier"), harness.summary())
        check("the chat stays closed, and the menu bar icon says Claude has replied", !panel.isVisible && state.replyWaiting)
        check("what was typed before is still there for later", state.draft == "Typed earlier", state.draft)
        check("and it listens for “Hey Wingsuit” again", listener.isListening && !listener.isTakingDownRequest)
        check("with listening on after replies off, nothing more listens", await noFollowUp())

        // Nothing after the words: it stops quietly.
        received = harness.received.count
        sounds = []
        hear("Hey Wingsuit")
        _ = await listening()
        check("saying nothing after the words stops listening by itself", await lastWords(), "\(state.voiceState)")
        check("quietly: nothing is sent, nothing is said about it, and the chat stays closed",
              harness.received.count == received && state.hint == nil && !panel.isVisible && state.draft == "Typed earlier",
              "\(state.hint?.text ?? "no remark"), \(state.draft)")
        check("with the stop sound after the start sound", sounds == [.start, .stop], "\(sounds.map(\.rawValue))")
        check("the dot goes with it", await dotIsGone())

        // Heard talking after the words, but not understood: as after a press of the shortcut, the user is told.
        hear("Hey Wingsuit")
        _ = await listening()
        await snooze(WakeWordListener.endOfWords + 0.1)
        for level in [-62.0, -62, -30, -30] { listener.rehearse(soundLevel: level) }
        _ = await lastWords()
        check("talking that is not understood is said, with the chat opened for it",
              harness.received.count == received && state.hint == didNotCatchThat && panel.isVisible,
              "\(state.hint?.text ?? "no remark")")
        state.hidePanel()

        // “Never mind”: nothing to ask Claude.
        sounds = []
        hear("Hey Wingsuit")
        _ = await listening()
        await snooze(WakeWordListener.endOfWords + 0.1)
        for level in [-62.0, -62, -30, -30] { listener.rehearse(soundLevel: level) }
        hear("Hey Wingsuit, never mind.")
        check("“Hey Wingsuit, never mind” stops listening", await lastWords(), "\(state.voiceState)")
        check("and nothing is sent, nor said about it", harness.received.count == received && state.hint == nil
              && !panel.isVisible && state.draft == "Typed earlier" && sounds == [.start, .stop],
              "\(state.hint?.text ?? "no remark"), \(state.draft), \(sounds.map(\.rawValue))")

        // In one breath.
        sounds = []
        hear("Hey Wingsuit open the Applications folder")
        check("words said in the same breath are taken down at once",
              state.voiceSource == .wakeWord && state.draft == "Open the Applications folder", state.draft)
        hear("Hey Wingsuit open the Applications folder " + TestHarness.request("and sort it by name", [["say": "Sorted"]]))
        check("and sent once there has been quiet", await lastWords(), "\(state.voiceState)")
        gotReply = await replied("Sorted")
        sentWords = harness.received.last ?? ""
        check("all of it", gotReply && sentWords.contains("\nOpen the Applications folder and sort it by name\n"),
              harness.summary())

        // Recognition that begins again from nothing after a pause, as it does on some versions of macOS: what
        // is said after the pause follows the words all the same.
        received = harness.received.count
        hear("Hey Wingsuit")
        _ = await listening()
        hear("Open")
        check("after a pause right after the words, what is said then is taken down", state.draft == "Open", state.draft)
        hear("Open " + TestHarness.request("the Documents folder", [["say": "Opened Documents"]]))
        _ = await lastWords()
        gotReply = await replied("Opened Documents")
        sentWords = harness.received.last ?? ""
        check("and sent", gotReply && harness.received.count == received + 1 && sentWords.contains("\nOpen the Documents folder\n")
              && !sentWords.contains("Wingsuit"), harness.summary())
        hear("Hey Wingsuit, close the windows")
        _ = await listening()
        hear(TestHarness.request("except the ones in Safari", [["say": "Closed the others"]]))
        check("a pause in the middle of a request loses nothing said before it",
              state.draft.hasPrefix("Close the windows except the ones in Safari"), state.draft)
        _ = await lastWords()
        gotReply = await replied("Closed the others")
        sentWords = harness.received.last ?? ""
        check("and all of it is sent", gotReply && harness.received.count == received + 2
              && sentWords.contains("\nClose the windows except the ones in Safari\n"), harness.summary())

        // A line break the user says, as “new line”, is part of the request, here just before such a pause.
        hear("Hey Wingsuit, add eggs to my list\n")
        _ = await listening()
        hear(TestHarness.request("and milk", [["say": "Added them"]]))
        _ = await lastWords()
        gotReply = await replied("Added them")
        sentWords = harness.received.last ?? ""
        check("a line break the user says stays in what is sent", gotReply && harness.received.count == received + 3
              && sentWords.contains("\nAdd eggs to my list\nand milk\n"), harness.summary())

        // Recognition that ends by itself in the middle of a request: another goes on from there.
        hear("Hey Wingsuit, open the")
        _ = await listening()
        let recognitionsBefore = listener.recognitionsStarted
        hear("Hey Wingsuit, open the", isFinal: true)
        check("recognition that ends by itself in the middle of a request does not end it: another goes on",
              state.voiceState == .listening && listener.isTakingDownRequest && listener.recognitionsStarted == recognitionsBefore + 1,
              "\(state.voiceState), \(listener.recognitionsStarted - recognitionsBefore) started")
        hear(TestHarness.request("Downloads folder", [["say": "Opened Downloads"]]))
        check("and what it hears follows what was heard before", state.draft.hasPrefix("Open the Downloads folder"), state.draft)
        _ = await lastWords()
        gotReply = await replied("Opened Downloads")
        sentWords = harness.received.last ?? ""
        check("all of which is sent", gotReply && harness.received.count == received + 4
              && sentWords.contains("\nOpen the Downloads folder\n"), harness.summary())

        // As recorded on this Mac: after two seconds of quiet a phrase is marked as over, and the next begins from nothing.
        hear("Hey Wingsuit")
        _ = await listening()
        hear("Open Safari")
        hear("Open Safari", endsPhrase: true)
        hear("And")
        hear("And " + TestHarness.request("go to YouTube", [["say": "On my way"]]))
        check("nothing is lost before a pause, however short it is", state.draft.hasPrefix("Open Safari And go to YouTube"), state.draft)
        _ = await lastWords()
        gotReply = await replied("On my way")
        sentWords = harness.received.last ?? ""
        check("and all of that is sent, too", gotReply && harness.received.count == received + 5
              && sentWords.contains("\nOpen Safari And go to YouTube\n"), harness.summary())

        // “Hey Wingsuit” heard as “play Wingsuit”, as recognition on this Mac does with some voices: another word tells, or
        // a moment without one.
        sounds = []
        var began = WakeWordListener.clock()
        hear("Play Wingsuit")
        let atOnce = state.voiceState != .off
        await snooze(0.3)
        hear("Play Wingsuit")
        let called = await listening()
        let waited = WakeWordListener.clock() - began
        check("“play Wingsuit” calls it after a moment without another word", !atOnce && called && state.voiceSource == .wakeWord
              && waited > WakePhrase.secondsToBeSure - 0.05 && waited < WakePhrase.secondsToBeSure + 0.4, "after \(waited) s")
        hear("Play Wingsuit " + TestHarness.request("open the Music folder", [["say": "Opened Music"]]))
        check("and what follows is the request", state.draft.hasPrefix("Open the Music folder"), state.draft)
        _ = await lastWords()
        gotReply = await replied("Opened Music")
        sentWords = harness.received.last ?? ""
        check("which is sent without the words", gotReply && harness.received.count == received + 6 && sentWords.contains("\nOpen the Music folder\n"), harness.summary())
        hear("Play Wingsuit open")
        check("another word right after it calls it at once", state.voiceState != .off && state.voiceSource == .wakeWord, "\(state.voiceState)")
        state.cancelVoice()
        hear(nil, isFinal: true)
        began = WakeWordListener.clock()
        hear("Play wingsuit")
        await snooze(WakePhrase.secondsToBeSure / 2)
        hear("Play wingsuit videos")
        await snooze(WakePhrase.secondsToBeSure + 0.3)
        check("“play wingsuit videos” doesn't", state.voiceState == .off && !listener.isTakingDownRequest && harness.received.count == received + 6, "\(state.voiceState)")
        hear(nil, isFinal: true)
        // As recorded: “footage” is written as “foot” for more than half a second.
        hear("Play Wingsuit")
        hear("Play Wingsuit foot")
        await snooze(0.75)
        let wasQuiet = state.voiceState == .off
        hear("Play Wingsuit footage")
        await snooze(WakePhrase.secondsForAWord + 0.2)
        check("nor does it when a word is only half written at first", wasQuiet && state.voiceState == .off, "\(state.voiceState)")
        hear(nil, isFinal: true)
        hear("Play Wingsuit on")
        await snooze(0.4)
        hear("Play Wingsuit on my desktop")
        check("“on my desktop” is nothing to play", state.voiceSource == .wakeWord && state.voiceState != .off, "\(state.voiceState)")
        state.cancelVoice()
        hear(nil, isFinal: true)
        hear("Let's play Wingsuit")
        await snooze(WakePhrase.secondsToBeSure + 0.3)
        check("nor does it in the middle of a sentence", state.voiceState == .off, "\(state.voiceState)")
        hear(nil, isFinal: true)
        hear("Play Wingsuit")
        hear(nil, isFinal: true)
        await snooze(WakePhrase.secondsToBeSure + 0.3)
        check("recognition that ends by itself right after it says that nothing followed", state.voiceSource == .wakeWord && state.voiceState != .off, "\(state.voiceState)")
        state.cancelVoice()
        hear(nil, isFinal: true)

        // Pressing the shortcut sends at once.
        state.pressOnceTimings.quiet = 5
        sounds = []
        hear("Hey Wingsuit, " + TestHarness.request("show me the time", [["say": "It is noon"]]))
        _ = await listening()
        press()
        check("pressing the shortcut sends at once, as after a single press of it",
              state.voiceState == .finishing && sounds == [.start, .stop], "\(state.voiceState), \(sounds.map(\.rawValue))")
        hear(nil, isFinal: true)
        check("and what was said goes", await replied("It is noon") && !panel.isVisible, harness.summary())
        state.pressOnceTimings = shortTimings

        // Esc, or another language, cancels.
        received = harness.received.count
        hear("Hey Wingsuit, open Safari")
        _ = await listening()
        state.cancelVoice()
        check("cancelled, nothing is sent, and the text field is as it was",
              state.voiceState == .off && !listener.isTakingDownRequest && state.draft == "Typed earlier"
                  && harness.received.count == received && listener.isListening, state.draft)
        hear("Hey Wingsuit, open Safari")
        _ = await listening()
        let otherLanguage: VoiceLanguage = listener.language == .french ? .spanish : .french
        state.setVoiceLanguage(otherLanguage)
        check("switching to another language cancels it too, and it listens in the new one",
              state.voiceState == .off && !listener.isTakingDownRequest && listener.isListening && listener.language == otherLanguage,
              "\(state.voiceState)")
        state.setVoiceLanguage(.english)

        // With “Open the chat while I talk”, the chat opens.
        state.setOpensBarWhileTalking(true)
        hear("Hey Wingsuit")
        _ = await listening()
        check("with “Open the chat while I talk” on, the chat opens", panel.isVisible && state.voiceSource == .wakeWord)
        state.cancelVoice()
        state.setOpensBarWhileTalking(false)
        state.hidePanel()

        // A different microphone, in the middle of a request: what was heard is shown to check.
        hear("Hey Wingsuit, open the Desktop")
        _ = await listening()
        listener.rehearseAnotherMicrophone()
        check("when the microphone changes midway, what was heard is shown to check, not sent",
              state.voiceState == .off && harness.received.count == received && panel.isVisible
                  && state.draft == "Typed earlier Open the Desktop" && state.hint == missedTheEnd,
              "\(state.draft), \(state.hint?.text ?? "no remark")")
        check("and it listens again with the new microphone", await waitUntil(2) { listener.isListening })
        state.draft = ""
        state.hidePanel()

        // MARK: Paused while the user talks another way

        sounds = []
        press()
        check("a press of the shortcut pauses it: one microphone at a time",
              await listening() && state.voiceSource == .pressOnce && !listener.isListening
                  && listener.status == .paused(.talking), "\(listener.status)")
        hear("Hey Wingsuit open Safari")
        check("and it hears nothing meanwhile", state.voiceSource == .pressOnce && !listener.isTakingDownRequest)
        state.cancelVoice()
        check("afterwards it goes on", listener.isListening && listener.status == .listening, "\(listener.status)")
        state.showPanel(focus: false)
        state.toggleVoice()
        check("so does the chat's microphone button", await listening() && !listener.isListening)
        state.cancelVoice()
        check("and afterwards it goes on", listener.isListening)
        state.hidePanel()

        // MARK: Away

        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        check("while the Mac is locked, it doesn't listen", !listener.isListening && listener.status == .paused(.away),
              "\(listener.status)")
        hear("Hey Wingsuit open Safari")
        check("and nothing comes of what is said", state.voiceState == .off)
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        check("once it is unlocked, it listens again", listener.isListening && listener.status == .listening, "\(listener.status)")
        state.presence.center.post(name: NSWorkspace.willSleepNotification, object: nil)
        state.presence.center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        check("asleep, it doesn't", !listener.isListening)
        state.presence.center.post(name: NSWorkspace.didWakeNotification, object: nil)
        check("nor until the screen is on again", !listener.isListening)
        state.presence.center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check("then it does", listener.isListening)
        hear("Hey Wingsuit, open my")
        _ = await listening()
        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        check("locked in the middle of a request, it ends, and nothing is sent",
              state.voiceState == .off && harness.received.count == received && !listener.isListening)
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        state.draft = ""

        // MARK: “Hey Wingsuit, stop”

        var sent = state.send(TestHarness.request("Long job", [["say": "Working on it"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await working("Working on it")
        check("while Claude works, it goes on listening", sent && listener.isListening
              && listener.status.line == "Listening for “Hey Wingsuit”.")
        state.hidePanel()
        sounds = []
        received = harness.received.count
        hear("Hey Wingsuit")
        check("“Hey Wingsuit” shows the dot, and Claude gives way at once, with the chat still closed", state.voiceState == .listening
              && dot.isShowing && state.voiceSource == .wakeWord && state.router.talk.floor.isTalking && state.phase == .working
              && !panel.isVisible, "\(state.voiceState)")
        hear("Hey Wingsuit, stop.")
        let stoppedByVoice = await waitUntil(5) { state.phase == .idle }
        await snooze(0.4)    // the start sound would have come by now
        check("“stop” after it stops Claude at once, as the Stop button does. Said in one breath, only the stop sound plays",
              stoppedByVoice && harness.kinds.last == .note("Stopped.") && sounds == [.stop]
                  && !harness.kinds.contains(.assistant("Finished")), "\(sounds.map(\.rawValue)), \(harness.summary())")
        check("the dot goes, and nothing went to Claude", await dotIsGone() && state.voiceState == .off && state.draft.isEmpty
              && harness.received.count == received, "\(harness.received.count - received) sent")

        // Heard as “play Wingsuit, stop”, as recognition on this Mac does with some voices.
        sent = state.send(TestHarness.request("Long job", [["say": "Working on it for you"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await working("Working on it for you")
        hear("Play Wingsuit stop")
        let stoppedAsPlay = await waitUntil(5) { state.phase == .idle }
        check("heard as “play Wingsuit, stop”, it stops Claude too", sent && stoppedAsPlay && harness.kinds.last == .note("Stopped."), harness.summary())
        _ = await dotIsGone()

        // Recognition that begins again from nothing between the words and “stop”, or ends by itself there.
        sent = state.send(TestHarness.request("Long job", [["say": "Working on it once more"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await working("Working on it once more")
        sounds = []
        hear("Hey Wingsuit")
        check("with a pause after the words, the start sound says it is listening", await waitUntil(2) { sounds == [.start] })
        hear("Stop.")
        let stoppedAfterPause = await waitUntil(5) { state.phase == .idle }
        check("“stop” after a pause stops Claude too", sent && stoppedAfterPause && harness.kinds.last == .note("Stopped.")
              && sounds == [.start, .stop], harness.summary())
        sent = state.send(TestHarness.request("Long job", [["say": "Working on it one more time"], ["sleep": 30], ["say": "Finished"]]),
                          mode: .act)
        _ = await working("Working on it one more time")
        hear("Hey Wingsuit", isFinal: true)
        let goesOn = listener.isTakingDownRequest && dot.isShowing
        hear("stop")
        let stoppedAfterEnd = await waitUntil(5) { state.phase == .idle }
        check("and so does “stop” heard by another recognition, after the one that heard the words ended by itself",
              sent && goesOn && stoppedAfterEnd && harness.kinds.last == .note("Stopped."), harness.summary())
        _ = await dotIsGone()
        received = harness.received.count

        sent = state.send(TestHarness.request("Long job", [["say": "Working on it again"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await working("Working on it again")
        sounds = []
        hear("Hey Wingsuit, the other one")
        check("anything else after the words is taken down, to add to what Claude does", state.voiceState == .listening
              && state.draft == "The other one" && state.phase == .working, state.draft)
        state.cancelVoice()
        check("cancelled, nothing comes of it, and Claude goes on",
              await dotIsGone() && state.phase == .working && !state.router.talk.floor.isTaken(at: SpeechController.clock()))
        // With the user typing in the chat just then, what follows is not taken down. “Stop” still counts.
        state.showPanel(focus: false)
        state.typeWhileWorking()
        let chatHasKeyboard = await waitUntil(2) { panel.isKey }
        await typeKey(0, "a")
        let typed = state.draft
        hear("Hey Wingsuit")
        check("while the user types in the chat, only “stop” is listened for after the words", chatHasKeyboard
              && listener.awaitsStopWord && dot.isShowing && state.voiceState == .off && state.draft == typed,
              "key \(chatHasKeyboard), \(state.voiceState), \(state.draft)")
        let decided = await waitUntil(WakeWordListener.secondsForStopWord + WakeWordListener.moreSecondsForStopWord + 0.5) {
            !listener.awaitsStopWord
        }
        check("after a few seconds without “stop”, the dot goes, and Claude goes on",
              decided && state.phase == .working && !dot.isShowing)
        await typeKey(0, "a")
        hear("Hey Wingsuit, cancel")
        hear("Hey Wingsuit, cancel the second one")
        let passedOver = listener.awaitsStopWord && state.phase == .working
        let decidedAgain = await waitUntil(WakeWordListener.secondsForStopWord + WakeWordListener.moreSecondsForStopWord + 0.5) {
            !listener.awaitsStopWord
        }
        check("“cancel the second one” doesn't stop it then", passedOver && decidedAgain && state.phase == .working, harness.summary())
        state.stopTypingWhileWorking()
        state.draft = ""
        state.hidePanel()
        hear("Stop")
        hear("Stop, stop", isFinal: true)
        await snooze(0.3)
        check("“stop” without the words does nothing either", state.phase == .working)
        check("nothing was sent or queued, and the text field is untouched",
              harness.received.count == received + 1 && state.draft.isEmpty && state.voiceState == .off, harness.summary())
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }

        // “Cancel” alone does, once nothing has followed it for a while.
        sent = state.send(TestHarness.request("Long job", [["say": "Working on it while you type"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await working("Working on it while you type")
        state.showPanel(focus: false)
        state.typeWhileWorking()
        let typesAgain = await waitUntil(2) { panel.isKey }
        await typeKey(0, "a")
        hear("Hey Wingsuit, cancel")
        await snooze(0.6)
        let notYet = state.phase == .working && listener.awaitsStopWord
        let stoppedAfterAll = await waitUntil(5) { state.phase == .idle }
        check("“cancel” alone stops it all the same, once nothing has followed it", sent && typesAgain && notYet && stoppedAfterAll
              && harness.kinds.last == .note("Stopped."), "key \(typesAgain), not yet \(notYet); \(harness.summary())")
        state.draft = ""
        state.hidePanel()

        sent = state.send(TestHarness.request("Ask", [["tool": "request_approval", "args": ["action": "Do it"]], ["say": "Did it"]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil }
        hear("Hey Wingsuit, cancel")
        _ = await lastWords()    // something to cancel could follow
        let stoppedWhileAsking = await waitUntil(5) { state.phase == .idle }
        check("also while Claude asks for your OK", sent && stoppedWhileAsking && state.approval == nil
              && !harness.kinds.contains(.assistant("Did it")), harness.summary())
        state.hidePanel()

        // MARK: Switched off

        state.setListensForWakeWord(false)
        received = harness.received.count
        hear("Hey Wingsuit, open Safari")
        await snooze(0.3)
        check("switched off, nothing listens, and nothing happens",
              !listener.isListening && listener.status == .off && state.voiceState == .off && harness.received.count == received
                  && !dot.isShowing)
        state.setListensForWakeWord(true)
        check("switched on again, it listens", listener.isListening)

        // MARK: When things go wrong

        listener.rehearseAnotherMicrophone()
        let offMeanwhile = !listener.isListening
        let onAgain = await waitUntil(2) { listener.isListening }
        check("when the microphone changes, it starts again with the new one", offMeanwhile && onAgain)
        for _ in 0..<6 {
            listener.rehearseAnotherMicrophone()
            _ = await waitUntil(2) { listener.isListening || listener.trouble != nil }
        }
        check("a microphone that keeps changing makes it stop, and the line says so",
              !listener.isListening && listener.status == .problem(.keepsFailing("The microphone keeps changing."))
                  && listener.status.line.hasSuffix("To try now, turn this off and on again."),
              "\(listener.status)")
        state.setListensForWakeWord(false)
        state.setListensForWakeWord(true)
        check("turning it off and on tries again", listener.isListening && listener.status == .listening, "\(listener.status)")

        listener.firstRetryDelay = 0.02
        listener.firstRetryAfterGivingUp = 0.4
        listener.problemForTesting = "No microphone was found."
        let appSeesTrouble = listener.onTroubleChanged
        var troubleChanges = 0
        listener.onTroubleChanged = {
            troubleChanges += 1
            appSeesTrouble?()
        }
        listener.rehearseAnotherMicrophone()
        let gaveUp = await waitUntil(5) { listener.trouble != nil }
        check("a microphone that can't be turned on is tried a few times, then it stops, and the line says why",
              gaveUp && listener.status == .problem(.keepsFailing("No microphone was found.")), "\(listener.status)")
        // Later, it tries again by itself. Once more in vain: it stops again at once, and waits longer.
        let triedAgain = await waitUntil(2) { troubleChanges >= 3 }
        check("having stopped, it tries again by itself later, and stops again at once if that fails too",
              triedAgain && !listener.isListening && listener.status == .problem(.keepsFailing("No microphone was found.")),
              "\(troubleChanges) changes, \(listener.status)")
        listener.problemForTesting = nil
        let listensAgain = await waitUntil(3) { listener.isListening && listener.status == .listening }
        check("and once it works again, it listens", listensAgain, "\(listener.status)")
        listener.onTroubleChanged = appSeesTrouble
        listener.firstRetryAfterGivingUp = usualLateRetry
        listener.firstRetryDelay = usualRetry
        state.setListensForWakeWord(false)
        state.setListensForWakeWord(true)

        for _ in 0..<5 {
            hear(nil)
            listener.rehearse(trouble: .other("Test 1"))
        }
        check("speech recognition that keeps failing makes it stop too",
              !listener.isListening && listener.status == .problem(.keepsFailing("Speech recognition keeps failing.")),
              "\(listener.status)")
        state.setListensForWakeWord(false)
        state.setListensForWakeWord(true)
        hear(nil)
        listener.rehearse(trouble: .dictationIsOff)
        check("with Dictation off, it stops, and says so", !listener.isListening && listener.status == .problem(.dictationOff),
              "\(listener.status)")
        opened = []
        state.followWakeRemedy()
        check("the button opens the Keyboard settings, and it tries again", opened == [.openDictationSettings]
              && listener.isListening, "\(opened), \(listener.status)")
        hear(nil)
        listener.rehearse(trouble: .dictationIsOff)
        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        check("having stopped, it tries again once the Mac is unlocked", listener.isListening && listener.status == .listening,
              "\(listener.status)")

        // MARK: Listening on after replies

        state.setKeepsListeningAfterReplies(true)
        state.hidePanel()
        state.draft = ""
        sounds = []
        received = harness.received.count
        hear("Hey Wingsuit, " + TestHarness.request("open my documents", [["say": "Opened your documents"]]))
        _ = await lastWords()
        gotReply = await replied("Opened your documents")
        var listenedOn = await listensOn()
        check("after the reply to something said, it listens on, as after a single press of the shortcut, for a short while at most",
              gotReply && listenedOn && dot.isShowing && speech.timingsForTesting == state.pressOnceTimings.forFollowUp
                  && speech.timingsForTesting?.longest == ListeningTimings.longestFollowUp, "\(state.voiceState)")
        check("with the start sound, and the chat still closed", await waitUntil(1) { sounds == [.start, .stop, .start] }
              && !panel.isVisible && state.replyWaiting, "\(sounds.map(\.rawValue))")
        check("“Hey Wingsuit” waits meanwhile", !listener.isListening && listener.status == .paused(.talking))
        speech.rehearse(hearing: TestHarness.request("and sort them by date", [["say": "Sorted them"]]))
        check("what is said then goes as a follow-up", await lastWordsOfFollowUp())
        gotReply = await replied("Sorted them")
        sentWords = harness.received.last ?? ""
        check("in the same conversation", gotReply && harness.received.count == received + 2
              && sentWords.contains("\nand sort them by date\n") && !panel.isVisible, harness.summary())
        check("and after that reply, it listens on again", await listensOn())
        sounds = []
        check("saying nothing stops it", await lastWordsOfFollowUp(), "\(state.voiceState)")
        check("quietly: nothing is sent, nothing is said about it, and the chat stays closed",
              harness.received.count == received + 2 && state.hint == nil && !panel.isVisible && state.draft.isEmpty
                  && sounds == [.stop], "\(state.hint?.text ?? "no remark"), \(sounds.map(\.rawValue))")
        check("and “Hey Wingsuit” listens again", listener.isListening)

        /// A spoken request, its reply, and listening on after it.
        func listenOnAfter(_ words: String, reply: String) async -> Bool {
            hear("Hey Wingsuit, " + TestHarness.request(words, [["say": .string(reply)]]))
            _ = await lastWords()
            let gotIt = await replied(reply)
            return await listensOn() && gotIt
        }
        /// What listening on heard ended, and Wingsuit is done with it.
        func endOfFollowUp() async -> Bool {
            let ended = await lastWordsOfFollowUp()
            await snooze(0.3)
            return ended
        }

        // “Never mind”, while it listens on: nothing to ask Claude, also with “Hey Wingsuit” before it.
        listenedOn = await listenOnAfter("open my pictures", reply: "Opened your pictures")
        received = harness.received.count
        speech.rehearse(hearing: "Never mind.")
        var ended = await endOfFollowUp()
        check("saying “never mind” while it listens on ends it, and nothing is sent, nor said about it",
              listenedOn && ended && harness.received.count == received && state.hint == nil && !panel.isVisible
                  && state.draft.isEmpty, "\(state.hint?.text ?? "no remark"), \(state.draft), \(harness.summary())")
        listenedOn = await listenOnAfter("open my pictures again", reply: "Opened them again")
        received = harness.received.count
        speech.rehearse(hearing: "Hey Wingsuit, never mind.")
        ended = await endOfFollowUp()
        check("so does “Hey Wingsuit, never mind”", listenedOn && ended && harness.received.count == received
              && state.hint == nil && !panel.isVisible && state.draft.isEmpty, "\(state.draft), \(harness.summary())")
        // Just after Claude finished, “Hey Wingsuit, stop” came too late to stop it.
        listenedOn = await listenOnAfter("open my music", reply: "Opened your music")
        received = harness.received.count
        speech.rehearse(hearing: "Hey Wingsuit, stop.")
        ended = await endOfFollowUp()
        check("“Hey Wingsuit, stop” just after Claude finished asks it nothing", listenedOn && ended
              && harness.received.count == received && state.hint == nil && !panel.isVisible, harness.summary())

        // Anything else goes to Claude: short as it may be, and without “Hey Wingsuit” before it.
        listenedOn = await listenOnAfter("play my music", reply: "Playing your music")
        received = harness.received.count
        speech.rehearse(hearing: "Stop it.")
        ended = await endOfFollowUp()
        gotReply = await replied("(no script)")
        sentWords = harness.received.last ?? ""
        check("“stop it” while it listens on is about what Claude did: it goes to Claude", listenedOn && ended && gotReply
              && harness.received.count == received + 1 && sentWords.contains("Stop it."), harness.summary())
        check("and it listens on after that reply too", await listensOn())
        speech.rehearse(hearing: "Hey Wingsuit, " + TestHarness.request("open my videos", [["say": "Opened your videos"]]))
        ended = await endOfFollowUp()
        gotReply = await replied("Opened your videos")
        sentWords = harness.received.last ?? ""
        check("“Hey Wingsuit” said while it listens on is left out of what goes to Claude", ended && gotReply
              && harness.received.count == received + 2 && sentWords.contains("\nOpen my videos\n") && !sentWords.contains("Wingsuit"),
              harness.summary())
        _ = await listensOn()
        _ = await endOfFollowUp()

        // A grunt just as listening on would end may be the start of more words: it holds it up a moment at most, and is no
        // reason to hold back what was said, also with the chat closed.
        listenedOn = await listenOnAfter("open my pictures folder", reply: "Opened your pictures folder")
        received = harness.received.count
        speech.rehearse(hearing: TestHarness.request("and my music folder", [["say": "Opened your music folder"]]))
        let saidAt = SpeechController.clock()
        var gruntedAfter = 0.0
        while state.voiceState == .listening, SpeechController.clock() - saidAt < 4 {
            speech.rehearse(soundLevel: -70)    // the room
            if gruntedAfter == 0, SpeechController.clock() - saidAt > shortTimings.quiet - 0.4 {
                speech.rehearse(soundLevel: -30, voicedFor: 0.3)    // a grunt, in the last moment before it would end
                gruntedAfter = SpeechController.clock() - saidAt
            }
            await snooze(0.1)
        }
        let heldUpFor = SpeechController.clock() - saidAt
        ended = await endOfFollowUp()
        gotReply = await replied("Opened your music folder")
        sentWords = harness.received.last ?? ""
        check("a grunt just as listening on would end holds it up a moment at most, and what was said still goes, chat closed",
              listenedOn && gruntedAfter > 0 && heldUpFor < shortTimings.quiet + ListeningTimings.longestWaitForWords + 0.5
                  && ended && gotReply && harness.received.count == received + 1 && sentWords.contains("\nand my music folder\n")
                  && !panel.isVisible && state.hint == nil,
              "ended \(heldUpFor) s after the words, the grunt after \(gruntedAfter) s; \(state.hint?.text ?? "no remark"), "
                  + harness.summary())
        _ = await listensOn()
        _ = await endOfFollowUp()

        // Listening on that is cut short, perhaps by an “ummm” that goes on and on, such as a television's: nothing goes to
        // Claude by itself.
        state.pressOnceTimings.soundWithoutNewWords = 1.5
        func keepSoundGoing() async {
            let since = SpeechController.clock()
            while SpeechController.clock() - since < 6, state.voiceState == .listening {
                speech.rehearse(soundLevel: -70)
                speech.rehearse(soundLevel: -30, voicedFor: SpeechController.clock() - since)
                await snooze(0.12)
            }
        }
        listenedOn = await listenOnAfter("open my downloads again", reply: "Opened them")
        received = harness.received.count
        speech.rehearse(hearing: "and then")
        await keepSoundGoing()
        ended = await endOfFollowUp()
        check("listening on that is cut short, with the chat closed, sends nothing, says nothing, and leaves the chat closed",
              listenedOn && ended && harness.received.count == received && state.hint == nil && !panel.isVisible
                  && state.draft.isEmpty, "\(state.hint?.text ?? "no remark"), \(state.draft), \(harness.summary())")
        state.showPanel(focus: false)
        listenedOn = await listenOnAfter("open my documents again", reply: "Opened your documents again")
        let notKeyBefore = !panel.isKey
        speech.rehearse(hearing: "and then")
        await keepSoundGoing()
        ended = await endOfFollowUp()
        check("with the chat open, what was heard is shown there to check, without taking the keyboard",
              listenedOn && ended && harness.received.count == received + 1 && state.draft == "and then" && state.hint == missedTheEnd
                  && panel.isVisible && notKeyBefore && !panel.isKey,
              "\(state.draft), \(state.hint?.text ?? "no remark"), key: \(panel.isKey), \(harness.summary())")
        state.draft = ""
        state.pressOnceTimings = shortTimings

        // Not while something typed in the chat waits to be sent: what is heard would be added to it, and sent.
        hear("Hey Wingsuit, " + TestHarness.request("open my desktop", [["say": "Opening"], ["sleep": 1], ["say": "Opened your desktop"]]))
        _ = await lastWords()
        _ = await working("Opening")
        state.draft = "Half typed"
        gotReply = await replied("Opened your desktop")
        var none = await noFollowUp()
        check("not while something typed in the chat waits to be sent", gotReply && none && state.draft == "Half typed", state.draft)
        state.draft = ""
        state.hidePanel()

        // Nor while Wingsuit can't do what is asked, as when a permission was taken away meanwhile.
        hear("Hey Wingsuit, " + TestHarness.request("open my home folder", [["say": "On it"], ["sleep": 1], ["say": "Opened your home folder"]]))
        _ = await lastWords()
        _ = await working("On it")
        state.setup.override?.canControl = false
        state.setup.refreshPermissions()
        gotReply = await replied("Opened your home folder")
        none = await noFollowUp()
        check("nor once Wingsuit can't do what is asked: and the chat isn't opened for it",
              gotReply && none && !panel.isVisible, "\(state.voiceState), visible: \(panel.isVisible)")
        state.setup.override?.canControl = true
        state.setup.refreshPermissions()
        state.updateWakeListening()
        state.hidePanel()

        // Not after a typed request.
        state.showPanel(focus: true)
        state.draft = TestHarness.request("Typed request", [["say": "Typed reply"]])
        state.submitDraft()
        gotReply = await replied("Typed reply")
        none = await noFollowUp()
        check("not after a typed request", gotReply && none)

        // From the chat's microphone button too, with the chat open. Listening on waits longer for words
        // from here on, so that there is time to type.
        state.pressOnceTimings.firstWords = 8
        state.pressOnceTimings.longestWithoutWords = 8
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("Said with the button", [["say": "Button reply"]]))
        let buttonSent = await waitUntil(5) { state.voiceState == .finishing }
        speech.rehearse(hearing: nil, isFinal: true)
        gotReply = await replied("Button reply")
        listenedOn = await listensOn()
        check("after a request said with the chat's microphone button too", buttonSent && gotReply && listenedOn && panel.isVisible)

        // Typing, the shortcut and Esc end it.
        state.showPanel(focus: true)    // the user clicks in the chat
        let tookKeyboard = await waitUntil(2) { panel.isKey }
        await typeKey(0, "a")
        check("typing in the chat ends it, and what was typed goes into the text field",
              tookKeyboard && state.voiceState == .off && state.draft == "a", "\(state.voiceState), \(state.draft)")
        state.draft = ""
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("Said again", [["say": "Again"]]))
        _ = await waitUntil(5) { state.voiceState == .finishing }
        speech.rehearse(hearing: nil, isFinal: true)
        _ = await replied("Again")
        _ = await listensOn()
        received = harness.received.count
        // The shortcut takes it over: listening goes on as after a single press of it, and another press sends.
        press()
        let tookOver = state.voiceSource == .pressOnce && state.voiceState == .listening && harness.received.count == received
        await snooze(ShortcutPress.longestDoublePress)
        speech.rehearse(hearing: TestHarness.request("And again", [["say": "Once more"]]))
        press()
        let sentAtOnce = state.voiceState == .finishing
        speech.rehearse(hearing: nil, isFinal: true)
        gotReply = await replied("Once more")
        check("the shortcut takes it over: it listens on as after a single press, and another press sends",
              tookOver && sentAtOnce && gotReply && harness.received.count == received + 1,
              "\(state.voiceSource) \(state.voiceState), \(harness.summary())")
        _ = await listensOn()
        await typeKey(53, "\u{1B}")
        check("and so does Esc, with the chat left open", state.voiceState == .off && panel.isVisible)
        // Keys that change the text otherwise, such as ⌘Z, end it too, and then do what they do.
        state.toggleVoice()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("And once more", [["say": "One last time"]]))
        _ = await waitUntil(5) { state.voiceState == .finishing }
        speech.rehearse(hearing: nil, isFinal: true)
        _ = await replied("One last time")
        listenedOn = await listensOn()
        state.showPanel(focus: true)
        _ = await waitUntil(2) { panel.isKey }
        await typeKey(6, "z", modifiers: .command)
        check("and so does ⌘Z", listenedOn && state.voiceState == .off && panel.isVisible, "\(state.voiceState)")
        state.draft = ""
        state.pressOnceTimings = shortTimings

        // Not after a request that was stopped, nor while a step of “Show me how” waits for the user.
        state.hidePanel()
        hear("Hey Wingsuit, " + TestHarness.request("do a long job", [["say": "Starting"], ["sleep": 30], ["say": "Done"]]))
        _ = await lastWords()
        _ = await working("Starting")
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
        check("not after a request that was stopped", await noFollowUp())
        state.setAdvancesStepsByItself(false)
        state.mode = .guide
        hear("Hey Wingsuit, " + TestHarness.request("show me how to open Mail", [["say": "Click Mail in the Dock. [step]"]]))
        _ = await lastWords()
        gotReply = await replied("Click Mail in the Dock.")
        let stepWaits = state.stepIsWaiting
        none = await noFollowUp()
        check("nor while a step of “Show me how” waits for the user to do it", gotReply && stepWaits && none)
        state.dismissHighlights()
        state.mode = .act
        state.setKeepsListeningAfterReplies(false)
        hear("Hey Wingsuit, " + TestHarness.request("open my music", [["say": "Opened your music"]]))
        _ = await lastWords()
        gotReply = await replied("Opened your music")
        none = await noFollowUp()
        check("nor with listening on after replies switched off", gotReply && none)
        state.hidePanel()
    }
}
