import AppKit

extension SelfTest {
    // MARK: - Instant commands: simple things done right away, without Claude

    /// Nothing is opened, pressed or changed: `InstantStandIn` takes the place of the Mac, and keeps track.
    func testInstantCommands() async {
        guard SafeMode.isOn else {
            skip("instant commands", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        guard let hands = state.instant.hands as? InstantStandIn else {
            check("in safe mode a stand-in takes the place of the Mac", false)
            return
        }
        let safari = InstantApp(bundleID: "com.apple.Safari", name: "Safari"), notes = InstantApp(bundleID: "com.apple.Notes", name: "Notes")
        let private_ = InstantApp(bundleID: "test.wingsuit.zyxpad", name: "Zyxpad")
        state.instant.catalog.use([safari, notes, private_, InstantApp(bundleID: "com.apple.finder", name: "Finder")])
        // Monday, December 21, 2026, 21:32 in London.
        let now = Date(timeIntervalSince1970: 1_797_888_720)
        state.instant.now = { now }
        state.instant.region = { "US" }
        state.setDoesSimpleThingsInstantly(true)
        state.setPlaysListeningSounds(false)
        state.mode = .act
        state.draft = ""
        // Whatever Claude asked last, in a group before this one, is no longer waiting for an answer.
        _ = await waitUntil(10) { state.phase == .idle }
        state.startNewConversation()
        let mainScreen = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        state.instant.pill.screensForTesting = ([ListeningDotController.Screen(frame: mainScreen,
                                                                               menuBarHeight: 24, notchHeight: 0)], false)
        defer {
            state.setDoesSimpleThingsInstantly(false)
            state.setPlaysListeningSounds(true)
            state.setKeepsListeningAfterReplies(false)
            state.setAskLevel(.standard)
            state.instant.now = { Date() }
            state.instant.pill.hide()
            state.instant.pill.screensForTesting = nil
            state.mode = .act
            state.draft = ""
        }

        testInstantSettings()
        await testInstantInTheChat(harness, hands)
        await testInstantWithTheChatClosed(harness, hands)
        await testInstantAndClaude(harness, hands)
        await testInstantRulesInTheApp(harness, hands)
        await testInstantThatFails(harness, hands)
        await testInstantStopping(harness, hands)
        await testInstantByVoice(harness, hands)
        await testInstantAboutWingsuit(harness, hands)
        await testInstantTimers(harness, hands)
        await testUndoThat(harness, hands)
        await testNowCloseIt(harness, hands)
        await testClosingRealWindows()

        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        check("the log says what kind of thing was done, and never which app or words",
              log.contains("Done instantly: app") && !log.contains("Zyxpad") && !log.contains("zyxpad") && !log.contains("banana bread"))
    }

    /// The text of the last line about something done instantly.
    private func lastInstant(_ harness: TestHarness) -> InstantRow? {
        for kind in harness.kinds.reversed() { if case .instant(let row) = kind { return row } }
        return nil
    }

    /// Sends `text` as typed in the chat, and waits until it has been done instantly. Nil if it went to Claude.
    private func instantly(_ harness: TestHarness, _ text: String) async -> InstantRow? {
        let state = harness.state, rows = state.items.count
        state.draft = text
        state.submitDraft()
        guard state.phase == .idle else {
            _ = await waitUntil(10) { state.phase == .idle }
            return nil
        }
        _ = await waitUntil(3) { !state.instant.isRunning && state.items.count >= rows + 2 }
        return state.items.count >= rows + 2 ? lastInstant(harness) : nil
    }

    private func testInstantSettings() {
        let suite = NSTemporaryDirectory() + "wingsuit-instant-settings-\(getpid())"
        guard let fresh = UserDefaults(suiteName: suite) else { return }
        defer { fresh.removePersistentDomain(forName: suite) }
        let first = AppState(defaults: fresh)
        check("at first, simple things are done instantly", first.doesSimpleThingsInstantly)
        first.setDoesSimpleThingsInstantly(false)
        check("and the switch is remembered", !AppState(defaults: fresh).doesSimpleThingsInstantly)
        check("before it has started, nothing on the Mac was looked at", first.instant.catalog.apps.apps.isEmpty)
    }

    // MARK: In the chat

    private func testInstantInTheChat(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        state.showPanel(focus: false)
        let asked = harness.received.count
        hands.forget()
        let opened = await instantly(harness, "Open Safari, please.")
        check("“open Safari” is done, and Claude isn’t asked", opened == InstantRow(text: "Opened Safari.", state: .done)
              && hands.done == ["open Safari"]
              && harness.received.count == asked && state.phase == .idle, otherwise: "\(hands.done); \(harness.summary())")
        check("the text field is empty again", state.draft.isEmpty)
        check("the chat shows the words, then one line", harness.summary(last: 2) == "user · instant(Opened Safari.)", otherwise: harness.summary())

        hands.forget()
        let again = await instantly(harness, "open safari")
        check("an app that is open already only comes to the front", again?.text == "Switched to Safari.", otherwise: again?.text ?? "nothing")
        hands.forget()
        let several = await instantly(harness, "open Notes and set the volume to 30")
        check("several things are done in order", several?.text == "Opened Notes. Volume 30%."
              && hands.done == ["open Notes", "volume 30"], otherwise: "\(hands.done), \(several?.text ?? "nothing")")
        hands.forget()
        let french = await instantly(harness, "Monte le son un peu")
        check("asked in French, it answers in French", french?.text == "Volume à 36\u{00A0}%." && hands.done == ["volume 36"],
              otherwise: "\(hands.done), \(french?.text ?? "nothing")")

        let answer = await instantly(harness, "What’s 15% of 80?")
        check("sums are answered", answer?.text == "15% of 80 = 12.", otherwise: answer?.text ?? "nothing")
        let time = await instantly(harness, "what time is it in Tokyo")
        check("and the time elsewhere", time?.text.contains("6:32") == true && time?.text.contains("Tokyo") == true,
              otherwise: time?.text ?? "nothing")

        // Shortcuts in the app in front, and only where they mean that.
        hands.front = InstantFrontApp(bundleID: "com.apple.Safari", name: "Safari", processID: 1)
        hands.forget()
        let tab = await instantly(harness, "new tab")
        check("“new tab” presses the shortcut in the browser in front", tab?.text == "Opened a new tab."
              && hands.done == ["press cmd+t in Safari"], otherwise: "\(hands.done)")
        hands.forget()
        _ = await instantly(harness, "open Notes and scroll down a bit")
        check("what comes after opening an app is meant for that app", hands.done == ["open Notes", "scroll down 2 in Notes"],
              otherwise: "\(hands.done)")
        hands.front = InstantFrontApp(bundleID: "com.apple.mail", name: "Mail", processID: 1)
        hands.forget()
        let received = harness.received.count
        let refresh = await instantly(harness, "refresh")
        check("where a shortcut means something else, as ⌘R does in Mail, Claude is asked", refresh == nil && hands.done.isEmpty
              && harness.received.count == received + 1,
              otherwise: "\(hands.done); \(harness.summary())")
        hands.copies = false
        let copy = await instantly(harness, "copy this")
        hands.copies = true
        check("nothing is said to be copied that wasn’t", copy?.state == .failed && copy?.text == "Nothing was selected.",
              otherwise: copy?.text ?? "nothing")

        // The history.
        let entries = state.history.entries
        check("the history keeps them as done instantly",
              entries.contains { $0.instant && $0.text == "open Notes and set the volume to 30"
                                && $0.actions.map(\.text) == ["Opened Notes", "Volume 30%"] },
              otherwise: "\(entries.prefix(3).map { ($0.text, $0.instant) })")
        check("but not turning the sound up", !entries.contains { $0.text == "Monte le son un peu" })
        check("an answer is kept with its answer", entries.contains { $0.instant && $0.reply == "15% of 80 = 12." && $0.actions.isEmpty })
    }

    // MARK: With the chat closed

    private func testInstantWithTheChatClosed(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state, pill = state.instant.pill
        state.hidePanel()
        hands.forget()
        let asked = harness.received.count
        let sent = state.sendWithChatClosed("volume 40%", mode: .act)
        let shown = await waitUntil(2) { pill.isShowing }
        check("with the chat closed it stays closed, and a pill says what was done", sent && shown && !harness.panel.isVisible
              && pill.model.text == "Volume 40%." && hands.done == ["volume 40"]
              && harness.received.count == asked, otherwise: "\(pill.model.text), \(hands.done)")
        let screen = pill.screensForTesting?.screens.first?.frame ?? .zero
        check("the pill is at the top middle, below the menu bar", pill.frames.count == 1
              && pill.frames.allSatisfy { screen.contains($0) && abs($0.midX - screen.midX) <= 1 && $0.maxY < screen.maxY - 24
                                         && $0.maxY > screen.maxY - 60 },
              otherwise: "\(pill.frames) in \(screen)")
        let windows = NSApp.windows.filter { pill.windowNumbers.contains($0.windowNumber) }
        check("clicks go through it, and pictures of the screen are without it", !windows.isEmpty
              && windows.allSatisfy { $0.ignoresMouseEvents && !$0.canBecomeKey && $0.sharingType == .none })
        check("and it fades by itself", await waitUntil(3) { !pill.isShowing })
        check("no reply waits in the menu bar", !state.replyWaiting)
        check("the chat has the line for later", lastInstant(harness)?.text == "Volume 40%.")

        // The pill isn't in the way of a picture the user is about to take.
        pill.hide()
        hands.forget()
        _ = state.sendWithChatClosed("take a screenshot of an area", mode: .act)
        _ = await waitUntil(2) { !state.instant.isRunning }
        check("no pill shows while the user takes a picture of the screen", hands.done == ["system screenshotArea"] && !pill.isShowing
              && lastInstant(harness)?.text == "Drag over the part you want.", otherwise: "\(hands.done), \(pill.isShowing)")

        // A saved request goes the same way.
        hands.forget()
        let saved = SavedRequest(id: UUID(), name: "Quiet", text: "Turn the volume down to 10", mode: "act")
        check("a saved request that is simple is done instantly too", state.runSavedRequest(saved) && harness.received.count == asked)
        _ = await waitUntil(2) { !state.instant.isRunning }
        check("with the chat left closed", hands.done == ["volume 10"] && !harness.panel.isVisible, otherwise: "\(hands.done)")
        pill.hide()
        state.showPanel(focus: false)
    }

    // MARK: What Claude hears of it

    private func testInstantAndClaude(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        state.startNewConversation()
        _ = await waitUntil(10) { state.session.isAlive }
        _ = await instantly(harness, "open Safari")
        let dividers = harness.dividerCount
        _ = await turn(harness, "Now close it", [["say": "Closed."]])
        let first = harness.received.last ?? ""
        check("Claude hears what was done just before", first.contains(InstantNotes.tag) && first.contains("\"open Safari\" - ")
              && first.contains("Now close it"), otherwise: String(first.prefix(300)))
        check("which was no conversation with Claude: nothing says a new one began", harness.dividerCount == dividers)
        _ = await turn(harness, "Thanks", [["say": "Sure."]])
        check("once", !(harness.received.last ?? "").contains(InstantNotes.tag))
        let copied = await instantly(harness, "copy that"), selected = await instantly(harness, "copy this")
        check("right after a reply, “copy that” may be about it, and goes to Claude; “copy this” is on the screen", copied == nil
              && selected?.text == "Copied.", otherwise: harness.summary())

        // What Claude asked may well be answered with such words.
        _ = await turn(harness, "Open it", [["say": "Which app do you mean?"]])
        let asked = harness.received.count
        hands.forget()
        let answer = await instantly(harness, "open Safari")
        check("after a question of Claude’s, “open Safari” may be the answer: it goes to Claude", answer == nil
              && harness.received.count == asked + 1 && hands.done.isEmpty, otherwise: "\(hands.done)")
        _ = await turn(harness, "Open it", [["say": "Which app do you mean?"]])
        let volume = await instantly(harness, "volume up")
        check("“volume up” can’t be", volume != nil && !hands.done.isEmpty)

        // While Claude works.
        hands.forget()
        _ = state.send(TestHarness.request("Take your time", [["say": "Working on it"], ["sleep": 4], ["say": "Done"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.lastAssistantText == "Working on it" }
        let turnedDown = state.send("turn the volume down", mode: .act), openedApp = state.send("open Safari", mode: .act)
        _ = await waitUntil(2) { !state.instant.isRunning }
        check("while Claude works, the sound can be changed, and it goes on working", turnedDown && hands.done.count == 1
              && hands.done.first?.hasPrefix("volume") == true && state.phase == .working,
              otherwise: "\(hands.done), \(state.phase)")
        check("but nothing gets in its way", !openedApp && !hands.done.contains("open Safari"))
        state.draft = "stop"
        state.submitDraft()
        check("and “stop” stops it", state.phase == .stopping)
        _ = await waitUntil(10) { state.phase == .idle }
        check("as the Stop button does", harness.summary(last: 1) == "note(Stopped.)", otherwise: harness.summary())
        state.draft = ""

        // What was stopped may be what is to go on.
        hands.playerIsOpen = true
        hands.forget()
        let stopped = harness.received.count
        let resumed = await instantly(harness, "Resume.")
        check("after a stop, “resume” is for Claude, and starts no music", resumed == nil && harness.received.count == stopped + 1 && hands.done.isEmpty,
              otherwise: "\(hands.done); \(harness.summary())")
        let music = await instantly(harness, "resume the music")
        check("“resume the music” is about the music", music?.text == "Playing." && hands.done == ["media key playPause"], otherwise: "\(hands.done)")
        hands.playerIsOpen = false
    }

    // MARK: When not

    private func testInstantRulesInTheApp(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        func goesToClaude(_ text: String, mode: AssistMode = .act) async -> Bool {
            let before = harness.received.count
            hands.forget()
            guard state.send(text, mode: mode), state.phase == .working else { return false }
            _ = await waitUntil(10) { state.phase == .idle }
            return harness.received.count == before + 1 && hands.done.isEmpty
        }
        check("in “Show me how”, nothing is done for the user", await goesToClaude("open Safari", mode: .guide))
        state.dismissHighlights()
        check("nor in “Just answer”", await goesToClaude("open Safari", mode: .answer))
        let received = harness.received.count
        check("answers are instant in every mode", state.send("what’s 2 + 2", mode: .answer) && state.phase == .idle
              && harness.received.count == received)
        _ = await waitUntil(2) { !state.instant.isRunning }
        state.setAskLevel(.everyAction)
        check("with “Before every action”, Claude asks first", await goesToClaude("open Safari"))
        state.setAskLevel(.changes)
        for text in ["paste", "undo", "save this", "turn on dark mode", "close the window", "quit Safari"] {
            check("with “Before changing anything”, “\(text)” goes to Claude, who asks first", await goesToClaude(text), otherwise: "\(hands.done)")
        }
        hands.forget()
        let looked = await instantly(harness, "open Safari and scroll down")
        check("while looking around needs no asking", looked != nil && hands.done == ["open Safari", "scroll down 5 in Safari"], otherwise: "\(hands.done)")
        state.setAskLevel(.standard)
        check("what isn’t simple goes to Claude", await goesToClaude("Find a banana bread recipe"))
        check("so does half a sentence", await goesToClaude("mute the"))

        // “Close the chat” is about Wingsuit's own only while that is there.
        state.hidePanel()
        check("with the chat closed, “close the chat” is about another", await goesToClaude("close the chat"), otherwise: harness.summary())
        state.showPanel(focus: false)
        check("with it open, “open the chat” is", await goesToClaude("open the chat"), otherwise: harness.summary())
        check("and “close the chat” closes it", state.send("close the chat", mode: .act) && !harness.panel.isVisible)
        state.showPanel(focus: false)
        state.setDoesSimpleThingsInstantly(false)
        check("and with the switch off, everything does", await goesToClaude("open Safari"))
        state.setDoesSimpleThingsInstantly(true)

        // Something attached goes with the request, so it is about that.
        state.showPanel(focus: false)
        var file = Attachment(kind: .textFile, name: "note.txt")
        file.text = "Some text"
        _ = state.tray.add(file)
        check("with something attached, Claude gets the request", await goesToClaude("copy that"))
        state.tray.clear()

        // Off-limits apps.
        state.offLimits.add(AppIdentity(bundleID: "test.wingsuit.zyxpad", name: "Zyxpad"))
        hands.forget()
        let refused = await instantly(harness, "open Zyxpad")
        check("an off-limits app isn’t opened, and that is said plainly", refused?.state == .failed
              && refused?.text == "Zyxpad is off limits, so Wingsuit leaves it alone." && refused?.forClaude == nil
              && hands.done.isEmpty,
              otherwise: "\(hands.done), \(refused?.text ?? "nothing")")
        hands.front = InstantFrontApp(bundleID: "test.wingsuit.zyxpad", name: "Zyxpad", processID: 1)
        for text in ["paste", "scroll down", "left half", "quit this app"] {
            hands.forget()
            let row = await instantly(harness, text)
            check("“\(text)” does nothing in one", row?.state == .failed && hands.done.isEmpty, otherwise: "\(hands.done)")
        }
        hands.forget()
        let both = await instantly(harness, "open Zyxpad and new tab")
        check("and what was meant for it reaches no other app", both == nil || hands.done.isEmpty, otherwise: "\(hands.done)")
        state.offLimits.remove("test.wingsuit.zyxpad")
        hands.front = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1)
    }

    // MARK: When it doesn't work

    private func testInstantThatFails(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        state.showPanel(focus: false)
        hands.opensApps = false
        let failed = await instantly(harness, "open Notes")
        check("an app that doesn’t open is said not to, and Claude is offered", failed?.state == .failed
              && failed?.text == "Wingsuit couldn’t open Notes." && failed?.forClaude?.words == "open Notes",
              otherwise: failed?.text ?? "nothing")
        var before = harness.received.count
        if let row = state.items.last(where: { if case .instant = $0.kind { return true } else { return false } }) { state.askClaudeInstead(row.id) }
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("the button gives Claude the request", harness.received.count == before + 1
              && harness.received.last?.hasSuffix("open Notes") == true && lastInstant(harness)?.forClaude == nil,
              otherwise: harness.summary())

        // With the chat closed there is no button: Claude gets it at once, knowing what was tried.
        state.hidePanel()
        before = harness.received.count
        _ = state.sendWithChatClosed("open Notes", mode: .act)
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("with the chat closed, Claude goes on by itself, and hears what happened", harness.received.count == before + 1
              && harness.received.last?.contains("Wingsuit couldn’t open Notes.") == true && !harness.panel.isVisible,
              otherwise: String((harness.received.last ?? "").prefix(300)))
        hands.opensApps = true
        state.showPanel(focus: false)

        // It only turns out on the way that Claude is needed.
        hands.darkOutcome = .forClaude
        before = harness.received.count
        let rows = state.items.count
        state.draft = "dark mode"
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        hands.darkOutcome = .done
        check("what macOS doesn’t let Wingsuit do goes to Claude, with the words in the chat once", harness.received.count == before + 1
              && state.items.dropFirst(rows).filter { if case .user = $0.kind { return true } else { return false } }.count == 1,
              otherwise: harness.summary())
        hands.playing = []
        let nothing = await instantly(harness, "pause the music")
        check("with nothing playing, the key that would start it isn’t pressed", nothing?.text == "Nothing is playing."
              && !hands.done.contains { $0.hasPrefix("media") }, otherwise: "\(hands.done)")
        hands.playing = ["com.apple.Music"]
        let paused = await instantly(harness, "pause the music")
        check("and while it plays, it is", paused?.text == "Paused." && hands.done.last == "media key playPause", otherwise: "\(hands.done)")
        hands.playing = nil
        before = harness.received.count
        _ = await instantly(harness, "pause the music")
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        hands.playing = []
        check("where macOS doesn’t say what plays, Claude has a look", harness.received.count == before + 1)
    }

    // MARK: Stopping

    private func testInstantStopping(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        hands.openingTakes = 0.8
        defer { hands.openingTakes = 0 }
        hands.forget()
        state.draft = "open Notes and mute"
        state.submitDraft()
        check("while a large app opens, the chat says it is on it", await waitUntil(1) { self.lastInstant(harness)?.state == .running })
        state.instant.cancel()
        _ = await waitUntil(3) { self.lastInstant(harness)?.state != .running }
        check("stopped, the rest isn’t done, and the chat says so", hands.done == ["open Notes"]
              && lastInstant(harness)?.text == "Switched to Notes. Stopped.",
              otherwise: "\(hands.done), \(lastInstant(harness)?.text ?? "nothing")")
        // The chat may have the keyboard again, however something that pressed keys ended.
        state.draft = "open Notes and scroll down"
        state.submitDraft()
        _ = await waitUntil(1) { hands.done.last == "open Notes" }
        state.instant.cancel()
        _ = await waitUntil(3) { self.lastInstant(harness)?.state != .running }
        check("and the chat may have the keyboard again", harness.panel.window.allowsKeyStatus)
        // A new conversation meanwhile stays empty.
        state.draft = "open Notes"
        state.submitDraft()
        state.startNewConversation()
        await snooze(1.2)
        check("a line that comes late doesn’t end up in a new conversation", state.items.isEmpty, otherwise: harness.summary())
        // The line is under the words it is about, whatever has come since.
        state.draft = "open Notes"
        state.submitDraft()
        _ = state.send(TestHarness.request("Meanwhile", [["say": "Here."]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle && !state.instant.isRunning }
        check("a line that comes late goes under its words", harness.summary(last: 4).hasPrefix("user · instant(")
              && harness.summary(last: 2) == "user · assistant(Here.)", otherwise: harness.summary())
        // One that needs the app in front waits for the one before it.
        hands.forget()
        state.draft = "open Safari"
        state.submitDraft()
        state.draft = "scroll down"
        state.submitDraft()
        _ = await waitUntil(4) { !state.instant.isRunning }
        check("two in a row are done one after the other", hands.done == ["open Safari", "scroll down 5 in Safari"], otherwise: "\(hands.done)")
        state.presence.onAway(.locked)
        check("the Mac locking ends what is going on", !state.instant.isRunning)
        state.presence.onBack()
    }

    // MARK: By voice

    private func testInstantByVoice(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state, speech = state.speech
        let usual = state.pressOnceTimings
        state.pressOnceTimings = .pressOnce
        defer { state.pressOnceTimings = usual }
        state.hidePanel()
        func press() {
            state.hotKeyDown()
            state.hotKeyUp()
        }
        func listening() async -> Bool { await waitUntil(2) { state.voiceState == .listening } }
        let asked = harness.received.count

        hands.forget()
        press()
        _ = await listening()
        let heardAt = SpeechController.clock()
        speech.rehearse(hearing: "Volume")
        speech.rehearse(hearing: "Volume up")
        let done = await waitUntil(1) { hands.done.count == 1 && state.voiceState == .off }
        let took = SpeechController.clock() - heardAt
        check("said, a whole command goes well before the usual 3 seconds of quiet", done && took < 2.5
              && harness.received.count == asked, "\(took) s")
        check("with the chat left closed", !harness.panel.isVisible)

        // Half a sentence is no command, however long the user thinks about the rest of it.
        hands.forget()
        press()
        _ = await listening()
        speech.rehearse(hearing: "Mute")
        speech.rehearse(hearing: "Mute the")
        await snooze(1.3)
        check("“Mute the…” waits for more words", state.voiceState == .listening && hands.done.isEmpty, otherwise: "\(state.voiceState), \(hands.done)")
        speech.rehearse(hearing: "Mute the sound")
        check("and goes with them", await waitUntil(1.5) { hands.done == ["mute"] && state.voiceState == .off }, "\(hands.done)")
        // Recognition may write “pause” as “cause”. While music plays, and Claude has just said nothing, that is what was meant.
        state.startNewConversation()
        state.hidePanel()
        hands.forget()
        hands.playing = ["com.apple.Music"]
        press()
        _ = await listening()
        speech.rehearse(hearing: "Cause.")
        check("“cause”, as recognition may write it, pauses the music", await waitUntil(2.5) { hands.done == ["media key playPause"] && state.voiceState == .off },
              "\(hands.done), \(state.voiceState)")
        hands.playing = []
        // Every beginning of what is said is read on the way: this one ended Wingsuit once.
        press()
        _ = await listening()
        for words in ["Google", "Google la", "Google la météo"] { speech.rehearse(hearing: words) }
        check("“Google la…” is read without a hitch", state.voiceState == .listening && state.draft == "Google la météo", otherwise: state.draft)
        state.cancelVoice()
        // A conversation can't be brought back: more words are given more time.
        let items = state.items.count
        press()
        _ = await listening()
        speech.rehearse(hearing: "Start a new conversation")
        await snooze(1.15)
        check("“Start a new conversation…” may go on with “with Anna”", state.voiceState == .listening && state.items.count == items && items > 0,
              otherwise: "\(state.voiceState), \(state.items.count) of \(items)")
        state.cancelVoice()

        // More words are waited for as usual.
        hands.forget()
        press()
        _ = await listening()
        speech.rehearse(hearing: "Open Safari")
        await snooze(0.3)
        speech.rehearse(hearing: "Open Safari and find a banana bread recipe")
        await snooze(1.4)
        check("with more words, it listens on as usual", state.voiceState == .listening && hands.done.isEmpty,
              otherwise: "\(state.voiceState), \(hands.done)")
        state.cancelVoice()

        // What was typed before and is still there isn't part of it, but the mode is.
        state.mode = .answer
        press()
        _ = await listening()
        speech.rehearse(hearing: "Open Safari")
        await snooze(1.4)
        check("in “Just answer” it is a request like any other", state.voiceState == .listening && hands.done.isEmpty)
        state.cancelVoice()
        state.mode = .act

        // Held down, it goes once the shortcut is let go, without waiting for the last words any longer.
        state.setPressOnceToTalk(false)
        hands.forget()
        state.hotKeyDown()
        _ = await waitUntil(1) { state.voiceState == .listening }
        speech.rehearse(hearing: "Mute")
        await snooze(1.3)
        check("while the shortcut is held, nothing goes yet", hands.done.isEmpty && state.voiceState == .listening)
        state.hotKeyUp()
        check("let go, it goes at once", await waitUntil(0.5) { hands.done == ["mute"] && state.voiceState == .off }, "\(hands.done)")
        // Let go with the last word, that is still being worked out.
        hands.forget()
        state.hotKeyDown()
        _ = await waitUntil(1) { state.voiceState == .listening }
        speech.rehearse(hearing: "Turn the volume up")
        state.hotKeyUp()
        await snooze(0.6)
        check("let go with the last word, it waits for the final text", hands.done.isEmpty && state.voiceState == .finishing, otherwise: "\(hands.done), \(state.voiceState)")
        speech.rehearse(hearing: "Turn the volume up to thirty", isFinal: true)
        check("which has all of it", await waitUntil(0.5) { hands.done == ["volume 30"] && state.voiceState == .off }, "\(hands.done)")
        hands.forget()
        state.hotKeyDown()
        _ = await waitUntil(1) { state.voiceState == .listening }
        speech.rehearse(hearing: "Mute")
        state.hotKeyUp()
        check("and without one it goes after a second", await waitUntil(1.8) { hands.done == ["mute"] && state.voiceState == .off }, "\(hands.done), \(state.voiceState)")
        state.setPressOnceToTalk(true)

        // Cut short, it isn't done by itself.
        hands.forget()
        press()
        _ = await listening()
        speech.rehearse(hearing: "Open Notes")
        speech.finish(cutShort: true)
        await snooze(1.2)
        speech.rehearse(hearing: nil, isFinal: true)
        _ = await waitUntil(2) { state.voiceState == .off }
        check("when listening was cut short, the user has a look first", hands.done.isEmpty && state.draft == "Open Notes",
              otherwise: "\(hands.done), “\(state.draft)”")
        state.draft = ""
        state.hidePanel()

        // “Hey Wingsuit, volume up”
        let listener = state.wakeListener, language = state.voiceLanguage
        state.setVoiceLanguage(.english)
        listener.rehearses = true
        state.setListensForWakeWord(true)
        state.updateWakeListening()
        _ = await waitUntil(2) { listener.isListening }
        hands.forget()
        listener.rehearse(hearing: "Hey Wingsuit, volume up")
        check("and after “Hey Wingsuit” too", await waitUntil(2) { hands.done.count == 1 && state.voiceState == .off },
              "\(hands.done), \(state.voiceState)")
        check("which goes on listening for the next", listener.isListening)
        state.setListensForWakeWord(false)
        listener.rehearses = false
        state.setVoiceLanguage(language)
        state.updateWakeListening()

        // An answer may be asked about further; something done, not.
        state.setKeepsListeningAfterReplies(true)
        press()
        _ = await listening()
        speech.rehearse(hearing: "What’s 12 times 8")
        check("after an answer, Wingsuit listens on", await waitUntil(3) { state.voiceSource == .followUp && state.voiceState == .listening })
        state.cancelVoice()
        press()
        _ = await listening()
        speech.rehearse(hearing: "Mute")
        _ = await waitUntil(2) { state.voiceState == .off }
        await snooze(0.6)
        check("after something it did, it doesn’t", state.voiceState == .off)
        state.setKeepsListeningAfterReplies(false)
        state.showPanel(focus: false)
    }

    // MARK: Wingsuit itself, and timers

    private func testInstantAboutWingsuit(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        let openSettings = state.openSettings
        var opened = 0
        state.openSettings = { opened += 1 }
        defer { state.openSettings = openSettings }
        _ = await instantly(harness, "open your voice settings")
        check("its own Settings open at the tab that was asked for", opened == 1 && state.settingsTabs.current == .voice)
        _ = await instantly(harness, "switch to show me how")
        check("its mode changes", state.mode == .guide)
        state.mode = .act
        _ = state.send("hide the chat", mode: .act)
        check("the chat goes away", !harness.panel.isVisible)
        _ = state.send("open the chat", mode: .act)
        check("and comes back", harness.panel.isVisible)
        _ = state.send("new conversation", mode: .act)
        check("a new conversation begins, with no line left of it", state.items.isEmpty)
    }

    private func testInstantTimers(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        // Those Wingsuit keeps itself, beside what it waits for.
        let kept = state.instantTimers
        defer {
            state.instantTimers = kept
            _ = state.waiting.stopAll()
        }
        _ = state.waiting.stopAll()
        let real = await instantly(harness, "set a timer for 5 minutes")
        check("“set a timer for 5 minutes” sets one, without Claude", real == InstantRow(text: "Timer set for 5 minutes.", state: .done)
              && state.waiting.waits.count == 1 && state.waiting.waits.first?.countdown?.seconds == 300, otherwise: "\(state.waiting.waits), \(real?.text ?? "nothing")")
        let gone = await instantly(harness, "cancel the timer")
        check("“cancel the timer” takes it away again", gone?.text == "Canceled the timer." && state.waiting.waits.isEmpty, otherwise: gone?.text ?? "nothing")
        for text in ["set a timer for 5 minutes", "remind me in 20 minutes to check the oven"] { _ = await instantly(harness, text) }
        check("a reminder keeps what it is for", state.waiting.waits.map(\.say).contains("Check the oven."), otherwise: "\(state.waiting.waits)")
        let asked = harness.received.count
        _ = await instantly(harness, "cancel the timer")
        _ = await waitUntil(5) { harness.received.count > asked && state.phase == .idle }
        check("with two running, Claude is asked, as it can ask which one", harness.received.count == asked + 1 && state.waiting.waits.count == 2,
              otherwise: "asked \(harness.received.count - asked) times, \(state.waiting.waits.count) running; \(harness.summary())")

        state.instantTimers = nil
        let before = harness.received.count
        _ = await instantly(harness, "set a timer for 5 minutes")
        check("without anything that keeps timers, Claude is asked", harness.received.count == before + 1)
        var started: [String] = [], running = 1
        state.instantTimers = InstantTimers(start: { seconds, label in
            started.append("\(Int(seconds)) \(label)")
            return true
        }, cancel: {
            defer { running = 0 }
            return running
        })
        let set = await instantly(harness, "remind me in 20 minutes to check the oven")
        check("with it, the timer is handed over", started == ["1200 check the oven"]
              && set?.text == "Reminder in 20 minutes: check the oven.", otherwise: "\(started), \(set?.text ?? "nothing")")
        let cancelled = await instantly(harness, "cancel the timer"), none = await instantly(harness, "cancel the timer")
        check("and cancelled", cancelled?.text == "Canceled the timer." && none?.text == "No timer is running.",
              otherwise: "\(cancelled?.text ?? "") / \(none?.text ?? "")")
    }
}
