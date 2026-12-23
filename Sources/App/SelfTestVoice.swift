import AppKit
import Combine

extension SelfTest {
    // MARK: - Listening: press once to talk, the dot at the top of the screen, and the sounds

    /// The self-test's safe mode never touches the microphone; the test supplies what was "heard",
    /// and how loud the room was. Sounds are recorded, not played.
    func testListening() async {
        guard SafeMode.isOn else {
            skip("listening", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel
        let speech = state.speech
        let dot = state.listeningDot

        var sounds: [ListeningSound] = []
        var ignoredAtStartSound = 0.0
        let playsSounds = state.playListeningSound
        state.playListeningSound = { sound in
            sounds.append(sound)
            if sound == .start { ignoredAtStartSound = speech.secondsOfSoundIgnoredForTesting }
        }
        let usualTimings = state.pressOnceTimings
        let missedTheEnd = Hint(text: "Claude may have missed the end. Check the text, then press Return.")
        let didNotCatchThat = Hint(text: "Claude didn’t catch that. Try again, or type instead.")
        defer {
            state.playListeningSound = playsSounds
            state.pressOnceTimings = usualTimings
            state.setPressOnceToTalk(true)
            state.setPlaysListeningSounds(true)
            state.setOpensBarWhileTalking(false)
            state.setup.override?.voice = .allowed
            state.setup.refreshPermissions()
            dot.screensForTesting = nil
        }
        // Short, so the test does not take long; each part below says what it needs.
        let shortTimings = ListeningTimings(firstWords: 1.4, longestWithoutWords: 3, quiet: 1.0, longest: 20, hearsSound: true)
        state.pressOnceTimings = shortTimings
        state.setPressOnceToTalk(true)
        state.setPlaysListeningSounds(true)
        state.setOpensBarWhileTalking(false)
        state.mode = .act
        state.draft = ""
        check("voice is taken as allowed here, so a single press talks", state.setup.voice == .allowed
              && state.voiceProblem == nil && state.pressOnceTalks)

        func press() {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        func listening() async -> Bool { await waitUntil(2) { state.voiceState == .listening } }
        func startSound() async -> Bool { await waitUntil(2) { sounds.contains(.start) } }
        func finishing() async -> Bool { await waitUntil(3) { state.voiceState == .finishing } }
        /// The microphone is off; the last words come in.
        func lastWords() async -> Bool {
            guard await finishing() else { return false }
            speech.rehearse(hearing: nil, isFinal: true)
            return await waitUntil(3) { state.voiceState == .off }
        }
        func dotIsGone() async -> Bool { await waitUntil(1) { !dot.isShowing && dot.windowForTesting?.isVisible != true } }

        // The settings.
        let freshSuite = NSTemporaryDirectory() + "wingsuit-listening-settings-\(getpid())"
        if let fresh = UserDefaults(suiteName: freshSuite) {
            let first = AppState(defaults: fresh)
            check("at first, a single press of the shortcut talks, with sounds", first.pressOnceToTalk && first.playsListeningSounds)
            first.setPressOnceToTalk(false)
            first.setPlaysListeningSounds(false)
            let reread = AppState(defaults: fresh)
            check("and both switches are remembered", !reread.pressOnceToTalk && !reread.playsListeningSounds)
            first.setSendsSoonerWhenFinished(false)
            check("what sounds finished goes sooner at first, and that switch is remembered, too",
                  reread.sendsSoonerWhenFinished && !AppState(defaults: fresh).sendsSoonerWhenFinished)
            let hasNoSay = !first.maySendSooner
            first.setSendsSoonerWhenFinished(true)
            let saysSooner = [VoiceLanguage.french, .english, .spanish].map { language in
                first.setVoiceLanguage(language)
                return first.maySendSooner
            }
            check("Settings says so only while it is on, and in the languages it is told in", hasNoSay && saysSooner == [true, true, false], otherwise: "\(saysSooner)")
            fresh.removePersistentDomain(forName: freshSuite)
        }
        let onText = SettingsView.talkingFootnote(pressOnce: true, opensChat: false, shortcut: "⌃Space")
        check("Settings says what a press, a second press and a double press do",
              onText.hasPrefix("Press ⌃Space once and say what you need.") && onText.contains("quiet for 3 seconds")
                  && onText.contains("if you say nothing") && onText.contains("again to send right away")
                  && onText.contains("twice quickly to open the chat") && onText.hasSuffix("opens only if Claude needs you."), onText)
        let soonerText = SettingsView.talkingFootnote(pressOnce: true, opensChat: false, shortcut: "⌃Space", sendsSooner: true)
        check("and that what sounds finished goes sooner, while that is on",
              soonerText.contains("quiet for 3 seconds, sooner if you sound finished, or stops listening") && !onText.contains("sooner"), soonerText)
        check("and, with the switch off, what a tap and holding do, as before",
              SettingsView.talkingFootnote(pressOnce: false, opensChat: false, shortcut: "⌃Space")
                  == "Tap the shortcut to open Wingsuit. Hold it to talk: the chat stays closed, and opens only if Claude needs you."
                  && SettingsView.talkingFootnote(pressOnce: false, opensChat: true, shortcut: "⌃Space")
                  == "Tap the shortcut to open Wingsuit. Hold it to talk, and the chat opens while you do."
                  && SettingsView.talkingFootnote(pressOnce: true, opensChat: true, shortcut: "⌃Space").hasSuffix("The chat opens while you talk."))
        let notAllowedText = SettingsView.talkingFootnote(pressOnce: true, opensChat: false, shortcut: "⌃Space", voiceProblem: .notAllowed)
        let dictationText = SettingsView.talkingFootnote(pressOnce: true, opensChat: false, shortcut: "⌃Space", voiceProblem: .dictationOff)
        check("and, while voice can't work, why a tap of the shortcut opens Wingsuit for now, and what to do about it",
              notAllowedText.hasPrefix("The microphone or Speech Recognition is turned off for Wingsuit")
                  && notAllowedText.contains("a tap of the shortcut opens Wingsuit") && notAllowedText.contains("press it once")
                  && dictationText.hasPrefix("Dictation was off") && dictationText.contains("a tap of the shortcut opens Wingsuit")
                  && dictationText.contains("Keyboard settings")
                  && SettingsView.talkingFootnote(pressOnce: false, opensChat: false, shortcut: "⌃Space", voiceProblem: .notAllowed)
                  == SettingsView.talkingFootnote(pressOnce: false, opensChat: false, shortcut: "⌃Space"),
              "\(notAllowedText) / \(dictationText)")
        info("Double press", "two presses less than \(state.doublePressInterval) s apart, from this Mac's double-click speed of \(NSEvent.doubleClickInterval) s")
        check("presses closer together than the double-click speed allows, within limits, are a double press",
              state.doublePressInterval == ShortcutPress.doublePressInterval(doubleClick: NSEvent.doubleClickInterval)
                  && state.doublePressInterval >= ShortcutPress.shortestDoublePress && state.doublePressInterval <= ShortcutPress.longestDoublePress)

        // One press, some words, then quiet: sent, with the chat left closed.
        let received = harness.received.count
        state.hidePanel()
        state.draft = "Typed earlier"
        sounds = []
        check("the dot is not showing while nothing listens", !dot.isShowing)
        press()
        check("a single press of the shortcut starts listening at once, and the dot shows",
              state.voiceState == .starting && dot.isShowing && state.voiceSource == .pressOnce, "\(state.voiceState)")
        check("the chat stays closed", await listening() && !panel.isVisible && dot.isShowing)
        check("listening ends by itself, as set for a single press", speech.timingsForTesting == state.pressOnceTimings)
        check("the start sound plays", await startSound() && sounds == [.start], "\(sounds.map(\.rawValue))")
        check("and what the microphone hears of it is not taken for the user talking", ignoredAtStartSound > 0.2,
              "\(ignoredAtStartSound) s")
        speech.rehearse(hearing: TestHarness.request("press once", [["say": "Heard you once"]]))
        check("once there has been quiet, the microphone goes off, with the stop sound", await finishing() && sounds == [.start, .stop],
              "\(state.voiceState), \(sounds.map(\.rawValue))")
        check("and the dot goes", await dotIsGone())
        speech.rehearse(hearing: nil, isFinal: true)
        let heard = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Heard you once" }
        let sentWords = harness.received.last ?? ""
        check("what was said is sent, and nothing else", heard && harness.received.count == received + 1
              && sentWords.contains("\npress once\n") && !sentWords.contains("Typed earlier"), harness.summary())
        check("the chat stays closed, and the menu bar icon says Claude has replied", !panel.isVisible && state.replyWaiting)
        check("what was typed before is still there for later", state.draft == "Typed earlier", state.draft)

        // Nothing said: it stops quietly.
        var before = harness.received.count
        sounds = []
        press()
        _ = await listening()
        check("saying nothing ends listening by itself", await lastWords(), "\(state.voiceState)")
        check("quietly: nothing is sent, nothing is said about it, and the chat stays closed",
              harness.received.count == before && state.hint == nil && !panel.isVisible && state.draft == "Typed earlier",
              "\(state.hint?.text ?? "no remark"), \(state.draft)")
        check("with the stop sound after the start sound", sounds == [.start, .stop], "\(sounds.map(\.rawValue))")
        state.showPanel(focus: false)
        sounds = []
        press()
        _ = await listening()
        check("also with the chat open, saying nothing brings no remark", await lastWords() && state.hint == nil
              && harness.received.count == before && state.draft == "Typed earlier" && sounds == [.start, .stop],
              "\(state.hint?.text ?? "no remark"), \(sounds.map(\.rawValue))")
        state.draft = ""

        // Words that come in only once listening has stopped for want of them: the start of something cut off.
        state.hidePanel()
        press()
        _ = await listening()
        let stoppedForWantOfWords = await finishing()
        speech.rehearse(hearing: "open safari", isFinal: true)
        _ = await waitUntil(3) { state.voiceState == .off }
        check("words that come in only after listening stopped for want of them are shown to check, not sent",
              stoppedForWantOfWords && harness.received.count == before && state.draft == "open safari" && panel.isVisible
                  && state.hint == missedTheEnd, "\(state.draft), \(state.hint?.text ?? "no remark")")
        check("ready to finish typing", await waitUntil(1) { panel.isKey })
        state.draft = ""
        state.toggleVoice()    // the remark goes as listening starts
        _ = await listening()
        let buttonStopped = await waitUntil(10) { state.voiceState == .finishing }
        speech.rehearse(hearing: "open mail", isFinal: true)
        _ = await waitUntil(3) { state.voiceState == .off }
        check("so are they after the chat's microphone button has waited 7 seconds for words",
              buttonStopped && harness.received.count == before && state.draft == "open mail" && state.hint == missedTheEnd,
              "\(state.draft), \(state.hint?.text ?? "no remark")")
        state.draft = ""

        // A second press sends at once.
        state.hidePanel()
        state.pressOnceTimings.quiet = 5
        sounds = []
        press()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("send now", [["say": "Sent at once"]]))
        _ = await startSound()
        press()
        check("pressing again sends at once, without waiting for quiet", state.voiceState == .finishing && sounds == [.start, .stop],
              "\(state.voiceState), \(sounds.map(\.rawValue))")
        speech.rehearse(hearing: nil, isFinal: true)
        let sentAtOnce = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Sent at once" }
        check("and what was said goes", sentAtOnce && !panel.isVisible, harness.summary())
        before = harness.received.count
        sounds = []
        press()
        _ = await listening()
        _ = await startSound()
        press()
        check("a second press with nothing said stops quietly", await lastWords() && harness.received.count == before
              && state.hint == nil && !panel.isVisible && sounds == [.start, .stop], "\(state.hint?.text ?? "no remark"), \(sounds.map(\.rawValue))")
        state.pressOnceTimings = shortTimings

        // A double press opens the chat, or puts it away.
        state.draft = "Typed earlier"
        sounds = []
        press()
        press()
        check("a double press stops listening at once, and opens the chat", state.voiceState == .off && !speech.isActive
              && panel.isVisible, "\(state.voiceState)")
        check("ready to type in", await waitUntil(1) { panel.isKey } && state.draft == "Typed earlier", state.draft)
        await snooze(0.6)
        check("nothing is sent, nothing is said, and no sound plays", harness.received.count == before && state.hint == nil
              && sounds.isEmpty && !dot.isShowing, "\(sounds.map(\.rawValue))")
        check("and nothing goes on listening afterwards", !speech.isActive && state.voiceState == .off, "\(state.voiceState)")
        press()
        press()
        await snooze(0.2)
        check("while the chat is open and in use, a double press puts it away", !panel.isVisible && state.voiceState == .off
              && !speech.isActive && sounds.isEmpty, "\(sounds.map(\.rawValue))")
        press()
        check("after a double press, a single press listens as usual", await listening() && speech.isActive && dot.isShowing,
              "\(state.voiceState)")
        state.cancelVoice()
        _ = await dotIsGone()
        state.draft = ""

        // “Ummm”, before any words are made out. The first wait is long enough here for the “ummm” to be heard as one
        // before it ends, however slowly this Mac's double-click speed holds up the start sound, and so the “ummm”.
        state.pressOnceTimings = ListeningTimings(firstWords: 2.4, longestWithoutWords: 4.4, speechLingers: 1.0, quiet: 1.0,
                                                  longest: 20, hearsSound: true)
        sounds = []
        press()
        let pressedAt = SpeechController.clock()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)    // the start sound is not the user talking
        var listenedLonger = false
        var endedAt = 0.0
        let ummFrom = SpeechController.clock()
        while SpeechController.clock() - pressedAt < 6 {
            if state.voiceState != .listening {
                endedAt = SpeechController.clock() - pressedAt
                break
            }
            if SpeechController.clock() - pressedAt > 2.4 + 0.3 { listenedLonger = true }
            speech.rehearse(soundLevel: -70)    // the room
            speech.rehearse(soundLevel: -32, voicedFor: SpeechController.clock() - ummFrom)    // someone saying “ummm”
            await snooze(0.12)
        }
        check("someone saying “ummm”, with no words made out yet, is given longer than the first wait", listenedLonger,
              "ended after \(endedAt) s")
        check("but not longer than the longest wait without words", endedAt > 4.3 && endedAt < 5.8, "ended after \(endedAt) s")
        check("then, as someone was heard and not understood, the chat opens to say so",
              await lastWords() && state.hint == didNotCatchThat && panel.isVisible && harness.received.count == before
                  && state.draft.isEmpty && sounds == [.start, .stop], "\(state.hint?.text ?? "no remark"), \(sounds.map(\.rawValue))")
        state.hidePanel()

        // Sounds that aren't words, nor “umm”: they don't keep it waiting for words. A grunt just as it would end may be
        // the start of words, which recognition makes out a moment later: that holds it up a second at most.
        sounds = []
        press()
        let gruntsPressedAt = SpeechController.clock()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)
        var burst = 0
        while state.voiceState == .listening, SpeechController.clock() - gruntsPressedAt < 5 {
            speech.rehearse(soundLevel: -70)    // the room
            // Short bursts: voiced for a moment, as a grunt is, or with no pitch at all, as a cough or a clap.
            speech.rehearse(soundLevel: -30, voicedFor: burst % 2 == 0 ? 0.3 : 0)
            burst += 1
            await snooze(0.12)
        }
        let gruntsEndedAfter = SpeechController.clock() - gruntsPressedAt
        check("grunts, coughs and other sounds that aren't words or “umm” don't keep it waiting for words",
              state.voiceState != .listening && gruntsEndedAfter < 2.4 + ListeningTimings.longestWaitForWords + 0.5,
              "ended after \(gruntsEndedAfter) s")
        _ = await lastWords()
        state.hidePanel()

        // The steady sound of the room.
        state.pressOnceTimings = ListeningTimings(firstWords: 1.4, longestWithoutWords: 3.6, speechLingers: 1.0, quiet: 1.0,
                                                  longest: 20, hearsSound: true)
        sounds = []
        press()
        let roomPressedAt = SpeechController.clock()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)
        while state.voiceState == .listening, SpeechController.clock() - roomPressedAt < 1.9 {
            speech.rehearse(soundLevel: -70)
            await snooze(0.1)
        }
        let roomEnded = await waitUntil(2.5) { state.voiceState != .listening }
        let roomEndedAfter = SpeechController.clock() - roomPressedAt
        check("the steady sound of the room does not count as talking", roomEnded && roomEndedAfter < 2.1,
              "ended after \(roomEndedAfter) s")
        check("so listening stops quietly", await lastWords() && state.hint == nil && !panel.isVisible
              && harness.received.count == before, "\(state.hint?.text ?? "no remark")")
        sounds = []
        press()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)    // the start sound is not the user talking
        speech.rehearse(soundLevel: -70)
        speech.rehearse(soundLevel: -30)
        press()
        check("someone heard talking and not understood is told so also after pressing again to send",
              await lastWords() && state.hint == didNotCatchThat && panel.isVisible && harness.received.count == before,
              "\(state.hint?.text ?? "no remark")")
        state.hidePanel()

        // “Ummm” after the words: the quiet counts from its end.
        sounds = []
        press()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)
        speech.rehearse(hearing: TestHarness.request("long sentence", [["say": "Heard it all"]]))
        let wordsAt = SpeechController.clock()
        var lastSoundAt = wordsAt
        while SpeechController.clock() - wordsAt < 2.2, state.voiceState == .listening {
            speech.rehearse(soundLevel: -70)
            speech.rehearse(soundLevel: -30, voicedFor: SpeechController.clock() - wordsAt)
            lastSoundAt = SpeechController.clock()
            await snooze(0.12)
        }
        let keptListening = state.voiceState == .listening
        let quietEnded = await finishing()
        let quietFor = SpeechController.clock() - lastSoundAt
        check("after words, an “ummm” keeps it listening", keptListening, "\(state.voiceState)")
        check("and it ends once that has stopped too", quietEnded && quietFor < 2.5, "after \(quietFor) s")
        speech.rehearse(hearing: nil, isFinal: true)
        let sentAll = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Heard it all" }
        check("then all of it is sent", sentAll, harness.summary())

        // As recorded on this Mac: after two seconds of quiet a phrase is marked as over, and the next begins from nothing.
        press()
        _ = await listening()
        speech.rehearse(hearing: "Open Safari")
        speech.rehearse(hearing: "Open Safari", endsPhrase: true)
        speech.rehearse(hearing: "And")
        speech.rehearse(hearing: "And " + TestHarness.request("go to YouTube", [["say": "On my way"]]))
        _ = await finishing()
        speech.rehearse(hearing: nil, isFinal: true)
        let wentWhole = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "On my way" }
        check("what is said before a pause is sent too, however short it is",
              wentWhole && (harness.received.last ?? "").contains("\nOpen Safari And go to YouTube\n"), harness.summary())

        // Coughs, clicks and claps after the words: they don't hold them up.
        let beforeCoughs = harness.received.count
        sounds = []
        press()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)
        speech.rehearse(hearing: TestHarness.request("over the coughing", [["say": "Heard over the coughing"]]))
        let coughWordsAt = SpeechController.clock()
        var coughsEndedAfter = 0.0
        while SpeechController.clock() - coughWordsAt < 4 {
            if state.voiceState != .listening {
                coughsEndedAfter = SpeechController.clock() - coughWordsAt
                break
            }
            speech.rehearse(soundLevel: -70)
            speech.rehearse(soundLevel: -25)    // loud, with no pitch
            await snooze(0.12)
        }
        check("after words, coughs, clicks and claps don't keep it listening",
              coughsEndedAfter > 0.8 && coughsEndedAfter < 1.5, "ended \(coughsEndedAfter) s after the words")
        speech.rehearse(hearing: nil, isFinal: true)
        let sentOverCoughs = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Heard over the coughing" }
        check("and what was said goes by itself: they are no voice", sentOverCoughs && harness.received.count == beforeCoughs + 1,
              harness.summary())

        // “Ummm” that goes on and on after the words, with no new ones, as a television could: it does not keep
        // listening going. But it may be the user, with their words not made out yet, so nothing is sent by itself.
        state.pressOnceTimings.soundWithoutNewWords = 1.5
        let beforeNoise = harness.received.count
        state.draft = ""
        press()
        _ = await listening()
        _ = await startSound()
        await snooze(0.35)
        speech.rehearse(hearing: TestHarness.request("over the noise", [["say": "Heard over the noise"]]))
        let noiseWordsAt = SpeechController.clock()
        var noiseEndedAfter = 0.0
        while SpeechController.clock() - noiseWordsAt < 6 {
            if state.voiceState != .listening {
                noiseEndedAfter = SpeechController.clock() - noiseWordsAt
                break
            }
            speech.rehearse(soundLevel: -70)
            speech.rehearse(soundLevel: -30, voicedFor: SpeechController.clock() - noiseWordsAt)
            await snooze(0.12)
        }
        check("an “ummm” that goes on without new words keeps it listening only for a while",
              noiseEndedAfter > 2.3 && noiseEndedAfter < 4, "ended \(noiseEndedAfter) s after the words")
        speech.rehearse(hearing: nil, isFinal: true)
        _ = await waitUntil(3) { state.voiceState == .off }
        await snooze(0.3)
        check("as that may still be the user talking, what was heard is shown to check, not sent",
              harness.received.count == beforeNoise && state.draft.hasPrefix("over the noise") && panel.isVisible
                  && state.hint == missedTheEnd, "\(state.hint?.text ?? "no remark"); \(harness.summary())")
        state.draft = ""
        state.hidePanel()

        // The longest it listens.
        state.pressOnceTimings = ListeningTimings(firstWords: 1.6, longestWithoutWords: 2, quiet: 5, longest: 1.9, hearsSound: true)
        before = harness.received.count
        press()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("short story", [["say": "Long enough"]]))
        speech.rehearse(soundLevel: -70)
        check("at most it listens for as long as it may, then sends", await lastWords(), "\(state.voiceState)")
        let sentAtLimit = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Long enough" }
        check("when the user had stopped talking by then", sentAtLimit && harness.received.count == before + 1, harness.summary())
        before = harness.received.count
        state.draft = ""
        press()
        _ = await listening()
        var story = "and then"
        while state.voiceState == .listening {
            speech.rehearse(hearing: story)
            story += " more"
            await snooze(0.2)
        }
        let spoken = state.draft
        check("if they were still talking, the request is shown to check, not sent", await lastWords()
              && harness.received.count == before && !spoken.isEmpty && state.draft == spoken && panel.isVisible
              && state.hint == Hint(text: "Claude may have missed the end. Check the text, then press Return."),
              "\(state.draft), \(state.hint?.text ?? "no remark")")
        state.draft = ""
        state.pressOnceTimings = shortTimings

        // While Claude works, a press listens too: what is said goes to it (see SelfTestTalk.swift). While the last
        // words are worked out: as with the switch off.
        _ = await waitUntil(5) { state.phase == .idle }
        state.hidePanel()
        let working = state.send(TestHarness.request("Busy", [["sleep": 2.5], ["say": "Not busy any more"]]), mode: .act)
        state.hidePanel()
        press()
        let listensWhileWorking = await listening()
        check("while Claude works, a press listens as well, and the chat stays closed", working && listensWhileWorking
              && state.phase == .working && !panel.isVisible && dot.isShowing, "\(state.voiceState), \(state.phase)")
        state.cancelVoice()
        await snooze(state.doublePressInterval)
        press()
        press()
        check("and two presses open the chat, without listening", panel.isVisible && state.voiceState == .off && !speech.isActive
              && state.phase == .working, "\(state.voiceState)")
        _ = await waitUntil(6) { state.phase == .idle }
        state.hidePanel()
        sounds = []
        before = harness.received.count
        press()
        _ = await listening()
        speech.rehearse(hearing: TestHarness.request("finishing", [["say": "Still sent"]]))
        _ = await startSound()
        press()
        _ = await finishing()
        state.hotKeyDown()
        check("while the last words are worked out, a press does not start listening again", state.voiceState == .finishing,
              "\(state.voiceState)")
        state.hotKeyUp()
        speech.rehearse(hearing: nil, isFinal: true)
        let stillSent = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Still sent" }
        check("nor stop what was said from being sent", stillSent && harness.received.count == before + 1, harness.summary())
        state.hidePanel()

        // Cancelled: no sound.
        sounds = []
        press()
        _ = await listening()
        let soundsBeforeCancel = sounds
        state.cancelVoice()
        await snooze(0.6)
        check("stopped with Esc before the start sound, no sound plays at all", sounds == soundsBeforeCancel && !sounds.contains(.stop)
              && state.voiceState == .off, "\(sounds.map(\.rawValue))")
        press()
        _ = await listening()
        _ = await startSound()
        state.cancelVoice()
        await snooze(0.2)
        check("and stopped after it, there is no stop sound", sounds == [.start], "\(sounds.map(\.rawValue))")
        state.showPanel(focus: false)
        sounds = []
        state.toggleVoice()
        state.toggleVoice()    // before the microphone is even on
        check("stopped before the microphone is even on, no sounds play", await lastWords() && sounds.isEmpty, "\(sounds.map(\.rawValue))")
        state.hidePanel()
        state.setPlaysListeningSounds(false)
        sounds = []
        press()
        _ = await listening()
        await snooze(0.6)
        press()
        _ = await lastWords()
        check("with the sounds switched off, none play", sounds.isEmpty && state.voiceState == .off, "\(sounds.map(\.rawValue))")
        state.setPlaysListeningSounds(true)

        // The dot.
        sounds = []
        state.draft = ""
        press()
        let showsWhileStarting = state.voiceState == .starting && dot.isShowing
        _ = await listening()
        check("the dot shows while listening starts, and while it goes on", showsWhileStarting && dot.isShowing)
        if let window = dot.windowForTesting, let screen = NSScreen.screens.first {
            let frame = window.frame
            let notch = screen.safeAreaInsets.top
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            let middleOfBar = screen.frame.maxY - (menuBar >= ListeningDotPlacement.shortestMenuBar ? menuBar : max(NSStatusBar.system.thickness, 24)) / 2
            let expectedY = notch > 0 ? screen.frame.maxY - notch - ListeningDotPlacement.gapBelowNotch - ListeningDotController.diameter / 2 : middleOfBar
            check("at the top middle of the screen with the menu bar, \(notch > 0 ? "just below the notch" : "in the middle of the menu bar")",
                  abs(frame.midX - screen.frame.midX) <= 1 && abs(frame.midY - expectedY) <= 1, "\(frame) on \(screen.frame), menu bar \(menuBar)")
            check("above the menu bar, on every Space and over apps in full screen",
                  window.level == .screenSaver && window.collectionBehavior.contains(.canJoinAllSpaces)
                      && window.collectionBehavior.contains(.fullScreenAuxiliary) && window.collectionBehavior.contains(.stationary))
            check("clicks go through it, and it never takes the keyboard or turns up among the windows",
                  window.ignoresMouseEvents && !window.canBecomeKey && !window.canBecomeMain && !window.isKeyWindow
                      && window.collectionBehavior.contains(.ignoresCycle) && window.isExcludedFromWindowsMenu
                      && !window.hidesOnDeactivate && NSApp.keyWindow !== window)
            check("it is left out of Wingsuit's own pictures of the screen",
                  state.router.capturer.excludedWindowNumbers().contains(window.windowNumber))
        } else {
            check("the dot has a window", false)
        }
        speech.rehearse(soundLevel: -70)
        speech.rehearse(soundLevel: -20)
        check("it swells with the voice", abs(dot.model.level - SpeechController.shownLevel(-20)) < 0.001 && dot.model.level > 0.5,
              "\(dot.model.level)")
        check("in the accent colour", dot.model.accent == state.accent)
        info("Reduce Motion", dot.model.reducesMotion ? "on: the dot only fades in and out" : "off: the dot fades and scales, and swells")
        speech.rehearse(hearing: TestHarness.request("dot", [["say": "Dot"]]))
        _ = await finishing()
        check("it goes while the last words are worked out", !dot.isShowing)
        speech.rehearse(hearing: nil, isFinal: true)
        _ = await waitUntil(3) { state.voiceState == .off }
        check("and is gone afterwards", await dotIsGone() && dot.model.level == 0)
        _ = await waitUntil(6) { state.phase == .idle }
        state.draft = ""
        state.showPanel(focus: false)
        state.toggleVoice()
        check("the chat's microphone button shows it too, and keeps waiting 7 seconds for words and 2 for quiet",
              await listening() && dot.isShowing && speech.timingsForTesting == .microphoneButton)
        state.cancelVoice()
        check("and it goes when listening is cancelled", await dotIsGone())
        state.hidePanel()
        state.talkFromMenu()
        check("Talk to Wingsuit in the menu bar menu listens as a single press does", await listening() && dot.isShowing
              && !panel.isVisible && speech.timingsForTesting == state.pressOnceTimings)
        state.cancelVoice()
        _ = await dotIsGone()

        // When every display has Spaces of its own, each has a menu bar of its own, and a dot. Two made-up
        // screens, side by side on this one, the second with a notch.
        let height = NSScreen.screens.first?.frame.height ?? 900
        let left = ListeningDotController.Screen(frame: CGRect(x: 0, y: 0, width: 700, height: height), menuBarHeight: 24, notchHeight: 0)
        let right = ListeningDotController.Screen(frame: CGRect(x: 700, y: 0, width: 700, height: height), menuBarHeight: 37, notchHeight: 32)
        dot.screensForTesting = (screens: [left, right], separateSpaces: true)
        press()
        _ = await listening()
        let twoFrames = dot.frames
        check("with Spaces of their own, every display shows the dot: in the middle of its menu bar, or below its notch",
              dot.isShowing && twoFrames.count == 2
                  && abs(twoFrames[0].midX - 350) <= 1 && abs(twoFrames[0].midY - (height - 12)) <= 1
                  && abs(twoFrames[1].midX - 1050) <= 1 && abs(twoFrames[1].midY - (height - 32 - 4 - 5)) <= 1,
              "\(twoFrames)")
        check("and every one is left out of Wingsuit's own pictures", dot.windowNumbers.count == 2
              && Set(dot.windowNumbers).isSubset(of: Set(state.router.capturer.excludedWindowNumbers())))
        dot.screensForTesting = (screens: [left, right], separateSpaces: false)
        check("otherwise only the screen with the menu bar does", dot.isShowing && dot.frames.count == 1
              && abs((dot.frames.first?.midX ?? 0) - 350) <= 1, "\(dot.frames)")
        state.cancelVoice()
        check("and the dot goes from every screen", await dotIsGone())
        dot.screensForTesting = nil

        // While voice can't work, the shortcut works as with the switch off, rather than fail at every press.
        let menus = MenuController(app: state)
        func menuTitles() -> [String] {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            return menu.items.map(\.title)
        }
        func showHasShortcut() -> Bool {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            let show = menu.items.first { $0.title == "Show Wingsuit" }
            return show?.keyEquivalent == state.hotKey.menuKeyEquivalent && show?.keyEquivalentModifierMask == state.hotKey.modifiers
        }
        state.hidePanel()
        state.draft = ""
        state.setup.override?.voice = .denied
        state.setup.refreshPermissions()
        check("with the microphone or Speech Recognition turned off for Wingsuit, a single press can't talk",
              state.voiceProblem == .notAllowed && !state.pressOnceTalks && state.pressOnceToTalk)
        sounds = []
        before = harness.received.count
        press()
        check("so a press opens the chat, ready to type, with nothing to say about it",
              await waitUntil(1) { panel.isKey } && state.voiceState == .off && !speech.isActive && state.hint == nil
                  && sounds.isEmpty && !dot.isShowing, "\(state.voiceState), \(state.hint?.text ?? "no remark")")
        await snooze(state.doublePressInterval + 0.1)
        press()
        check("and another puts it away, as a tap does", !panel.isVisible && state.voiceState == .off)
        await snooze(state.doublePressInterval + 0.1)
        press()
        press()
        await snooze(0.5)
        check("a double press opens it too, as it does while voice works", panel.isVisible && state.voiceState == .off
              && !speech.isActive && sounds.isEmpty)
        check("the menu bar menu offers no Talk to Wingsuit, and shows the shortcut beside Show Wingsuit",
              !menuTitles().contains("Talk to Wingsuit") && showHasShortcut(), menuTitles().joined(separator: " | "))
        state.hidePanel()
        state.hotKeyDown()
        let heldAnyway = await listening()
        speech.rehearseRefusal()    // what macOS says, outside safe mode
        check("holding the shortcut still tries to talk, and says why it can't", heldAnyway && panel.isVisible
              && state.voiceState == .off && state.hint?.action == .openVoiceSettings, state.hint?.text ?? "no remark")
        state.hotKeyUp()
        check("none of this reached Claude", harness.received.count == before)
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        check("once they are allowed again, a single press talks again", state.voiceProblem == nil && state.pressOnceTalks
              && menuTitles().contains("Talk to Wingsuit") && !showHasShortcut())
        state.hidePanel()
        state.draft = ""

        // Dictation turned off. (Straight after holding the shortcut: a hold is not the first of two presses.)
        press()
        check("a press straight after holding the shortcut is a press of its own", await listening(), "\(state.voiceState)")
        speech.rehearse(trouble: .dictationIsOff)
        check("when Dictation is off, the chat says so, with a way to fix it", state.voiceState == .off && panel.isVisible
              && state.hint?.action == .openDictationSettings, state.hint?.text ?? "no remark")
        check("and from then on a single press can't talk", state.voiceProblem == .dictationOff && !state.pressOnceTalks)
        state.hidePanel()
        sounds = []
        press()
        check("so a press opens the chat, ready to type, and does not listen", await waitUntil(1) { panel.isKey }
              && state.voiceState == .off && !speech.isActive && sounds.isEmpty)
        await snooze(state.doublePressInterval + 0.1)    // not the second of two presses
        state.hotKeyDown()
        let heldWithDictation = await listening()
        speech.rehearse(hearing: "dictation works again")
        check("holding the shortcut tries again, and once words are made out, a single press talks again",
              heldWithDictation && state.voiceProblem == nil && state.pressOnceTalks)
        state.cancelVoice()
        state.hotKeyUp()
        check("none of this reached Claude either", harness.received.count == before && state.voiceState == .off)
        state.hidePanel()
        state.draft = ""

        // The first time Wingsuit would listen, macOS asks about the microphone and Speech Recognition.
        var voiceStates: [VoiceState] = []
        let watching = state.$voiceState.sink { voiceStates.append($0) }
        state.setup.override?.voice = .notAsked
        state.setup.refreshPermissions()
        sounds = []
        press()
        check("before macOS has asked about the microphone, a press waits to see whether a second one comes",
              state.voiceState == .off && !speech.isActive && !panel.isVisible)
        check("and then listens", await listening() && dot.isShowing && !panel.isVisible)
        state.cancelVoice()
        _ = await dotIsGone()
        voiceStates = []
        press()
        press()
        await snooze(state.doublePressInterval + 0.3)
        check("so a double press only opens the chat: listening never starts, and macOS has nothing to ask",
              panel.isVisible && !voiceStates.contains(.starting) && !speech.isActive && state.voiceState == .off,
              "\(voiceStates)")
        watching.cancel()
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        state.hidePanel()
        state.draft = ""

        // With the switch off: tap to open, hold to talk, as before.
        state.setPressOnceToTalk(false)
        press()
        check("with “Press once to talk” off, a tap opens the chat", await waitUntil(1) { panel.isVisible } && state.voiceState == .off)
        state.hidePanel()
        sounds = []
        before = harness.received.count
        state.hotKeyDown()
        let heldListening = await listening()
        let heldSound = await startSound()
        check("and holding the shortcut talks, with the dot and the sounds", heldListening && heldSound && state.pushToTalkActive
              && dot.isShowing && speech.timingsForTesting == nil)
        speech.rehearse(hearing: TestHarness.request("held", [["say": "Held and heard"]]))
        await snooze(1.3)
        check("a pause changes nothing while it is held", state.voiceState == .listening)
        state.hotKeyUp()
        check("letting go sends what was said", await lastWords() && sounds == [.start, .stop], "\(sounds.map(\.rawValue))")
        let heldAndSent = await waitUntil(5) { state.phase == .idle && harness.lastAssistantText == "Held and heard" }
        check("in the background, as before", heldAndSent && harness.received.count == before + 1 && !panel.isVisible, harness.summary())
        state.setPressOnceToTalk(true)
        state.showPanel(focus: false)
    }
}
