import AppKit

// “Undo that” and “now close it”, right after something was done instantly, in the whole app: what goes back to how it was or is
// closed at once, and what goes to Claude all the same. Part of the group “instant”; where Claude is in play, see SelfTestSeams.swift.
extension SelfTest {
    /// What came of `text`, typed in the chat: the line in it, or nil if it went to Claude.
    private func now(_ text: String, _ harness: TestHarness, _ hands: InstantStandIn) async -> InstantRow? {
        let state = harness.state, asked = harness.received.count
        hands.forget()
        state.draft = text
        state.submitDraft()
        _ = await waitUntil(10) { !state.instant.isRunning && state.phase == .idle }
        guard harness.received.count == asked, case .instant(let row)? = harness.kinds.last else { return nil }
        return row
    }

    private func freshMac(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        _ = await waitUntil(10) { !state.instant.isRunning && state.phase == .idle }
        state.startNewConversation()
        state.secondsAhead = 0
        state.showPanel(focus: false)
        (hands.sound, hands.light, hands.isDark, hands.usersWork, hands.hidden, hands.windowPlace) = (InstantVolume(level: 0.65), 0.5, false, UsersWork(), [], 0)
        (hands.openApps, hands.windowsOf, hands.keepsClosedWindows, hands.closesSlowly, hands.beforeTabCloses) = (["com.example.editor", InstantApp.finderID], [:], false, false, {})
        hands.front = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1)
        hands.forget()
    }

    // MARK: “Undo that”

    func testUndoThat(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state
        defer { state.secondsAhead = 0 }
        // One after the other: what is asked first, what then puts it back, what that says, and what is done.
        for (first, undo, says, done) in [
            ("volume 40%", "undo that", "Volume is back to 65%.", ["volume 65"]), ("volume 40%", "Undo", "Volume is back to 65%.", ["volume 65"]), ("mute", "put it back", "Volume is back to 65%.", ["volume 65", "unmute"]),
            ("brightness 90", "undo it", "Brightness is back to 50%.", ["brightness 50"]), ("turn on dark mode", "undo that, please", "Dark Mode is off again.", ["dark off"]),
            ("mets le volume à 20", "annule ça", "Le volume est revenu à 65\u{00A0}%.", ["volume 65"]), ("volume 40%", "remets ça comme avant", "Le volume est revenu à 65\u{00A0}%.", ["volume 65"]),
            ("left half", "put it back", "The window is back where it was.", ["put the window of Editor back"]), ("volume 40% and turn on dark mode", "undo that", "Dark Mode is off again. Volume is back to 65%.", ["dark off", "volume 65"]),
            ("hide this app", "undo that", "Editor is showing again.", ["show com.example.editor again in front"]), ("hide the other apps", "undo that", "Your other apps are showing again.", ["show com.apple.finder again"]),
        ] as [(String, String, String, [String])] {
            await freshMac(harness, hands)
            let changed = await now(first, harness, hands)
            let row = await now(undo, harness, hands)
            check("“\(undo)” after “\(first)” puts it back at once, without Claude", changed?.state == .done && row == InstantRow(text: says, state: .done) && hands.done == done,
                  otherwise: "\(changed?.text ?? "nothing"), \(row?.text ?? "nothing"), \(hands.done)")
        }

        // Three steps up are three steps back. ⌘Z isn't pressed after that, either.
        await freshMac(harness, hands)
        hands.sound?.level = 0.5
        for _ in 0..<3 { _ = await now("volume up", harness, hands) }
        var texts: [String] = []
        for _ in 0..<4 { texts.append(await now("undo that", harness, hands)?.text ?? "nothing") }
        check("after “volume up” three times, each “undo that” takes back one", texts == ["Volume is back to 75%.", "Volume is back to 63%.", "Volume is back to 50%.", "There’s nothing more to put back."],
              otherwise: texts.joined(separator: " "))
        let more = await now("undo", harness, hands)
        check("and with nothing left, no ⌘Z takes back words of the user's", more?.text == "There’s nothing more to put back." && hands.done.isEmpty, otherwise: "\(hands.done)")
        let redo = await now("redo that", harness, hands)
        check("nor does ⇧⌘Z bring any back: “redo that” is for Claude", redo == nil && hands.done.isEmpty, otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        for _ in 0..<3 { _ = await now("turn it down a bit", harness, hands) }
        let twice = await now("undo undo", harness, hands)
        check("“undo undo” takes back two, and says where that got", twice?.text == "Volume is back to 59%.", otherwise: twice?.text ?? "nothing")

        // Changed by hand since, or on another output, it stays.
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.sound?.level = 0.3
        var row = await now("undo that", harness, hands)
        check("a volume the user has changed since stays as it is, and that is said", row?.text == "The volume has been changed since, so it stays at 30%." && row?.forClaude == nil && hands.done.isEmpty && hands.sound?.level == 0.3,
              otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await freshMac(harness, hands)
        _ = await now("volume 10%", harness, hands)
        hands.sound = InstantVolume(level: 0.1, output: 7)
        row = await now("undo that", harness, hands)
        check("headphones plugged in since don't get the volume of the speakers", row?.text == "The volume has been changed since, so it stays as it is." && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await freshMac(harness, hands)
        _ = await now("turn on dark mode", harness, hands)
        hands.isDark = false
        row = await now("undo that", harness, hands)
        check("nor is Dark Mode switched once the user has done so", row?.text == "Dark Mode has been switched since, so it stays as it is." && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await freshMac(harness, hands)
        _ = await now("right half", harness, hands)
        hands.windowPlace = 5
        row = await now("undo that", harness, hands)
        check("nor is a window moved that the user has moved since", row?.text == "The window has been moved since, so it stays where it is." && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // What ⌘Z is for stays with ⌘Z.
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.userWorks()
        row = await now("undo", harness, hands)
        check("with something clicked in an app since, “undo” is ⌘Z there", row?.text == "Undid the last change." && hands.done == ["press cmd+z in Editor"], otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.userWorks()
        row = await now("undo that", harness, hands)
        check("while “undo that” is still the volume", hands.done == ["volume 65"], otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.userWorks(writes: true)
        row = await now("undo that", harness, hands)
        check("with something written since, “undo that” goes to Claude, who hears how loud it was", row == nil && hands.done.isEmpty && harness.received.last?.contains("\"volume 40%\" - Volume 40%. (The volume was 65% before.)") == true,
              otherwise: "\(hands.done), \(String((harness.received.last ?? "").prefix(300)))")
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.userWorks(writes: true)
        row = await now("undo", harness, hands)
        check("and “undo” takes back what was written", hands.done == ["press cmd+z in Editor"], otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        row = await now("undo and open Notes", harness, hands)
        check("“undo and open Notes” right after a volume presses no ⌘Z: Claude does both", row == nil && hands.done.isEmpty, otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        _ = await now("paste", harness, hands)
        row = await now("undo that", harness, hands)
        check("“undo that” after “paste” is ⌘Z, whatever was done before it", hands.done == ["press cmd+z in Editor"], otherwise: "\(hands.done)")
        for text in ["what time is it", "set a timer for 5 minutes", "open Safari"] {
            await freshMac(harness, hands)
            _ = await now("volume 40%", harness, hands)
            _ = await now(text, harness, hands)
            row = await now("undo that", harness, hands)
            check("“undo that” after “\(text)” isn't the volume from before", row == nil && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
            _ = state.waiting.stopAll()
        }
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        state.secondsAhead = 130
        row = await now("undo", harness, hands)
        check("two minutes later “undo” is what it always is", hands.done == ["press cmd+z in Editor"], otherwise: "\(hands.done)")

        // With the volume back, “that” may be what was clicked in between, such as a mail that was archived. Nobody is stuck with “nothing more”.
        for text in ["undo that", "undo"] {
            await freshMac(harness, hands)
            _ = await now("volume 40%", harness, hands)
            hands.userWorks()
            _ = await now("undo that", harness, hands)
            row = await now(text, harness, hands)
            check("“\(text)” once more, with something clicked before the volume went back, is for Claude", row == nil && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        }
        for (text, done) in [("undo that", []), ("undo", ["press cmd+z in Editor"])] {
            await freshMac(harness, hands)
            _ = await now("volume 40%", harness, hands)
            _ = await now("undo that", harness, hands)
            hands.userWorks()
            row = await now(text, harness, hands)
            check("“\(text)” once more, with something clicked after the volume went back, is what it always is", (row == nil) == done.isEmpty && hands.done == done, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        }
        // Switched off with the Mac's own key since.
        await freshMac(harness, hands)
        _ = await now("volume up", harness, hands)
        hands.sound?.isMuted = true
        row = await now("undo that", harness, hands)
        check("a sound that was switched off since stays off, and that is said", row?.text == "The sound is off now, so it stays that way." && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        _ = await now("volume up", harness, hands)
        hands.sound?.isMuted = true
        row = await now("bring the sound back", harness, hands)
        check("“bring the sound back” turns it on, also right after “volume up”", hands.done == ["unmute"] && hands.sound?.isMuted == false, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await freshMac(harness, hands)
        hands.sound = InstantVolume(level: 0.8, isMuted: true)
        _ = await now("volume 10", harness, hands)
        hands.sound?.isMuted = false
        row = await now("undo that", harness, hands)
        check("what was off is off again before it is loud", row?.text == "Muted again." && hands.done == ["mute", "volume 80"], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // As careful as the rest.
        await freshMac(harness, hands)
        state.setAskLevel(.changes)
        _ = await now("volume 40%", harness, hands)
        row = await now("undo that", harness, hands)
        check("with “Before changing anything”, the volume goes back without a question, as it was changed", hands.done == ["volume 65"], otherwise: "\(hands.done)")
        state.setAskLevel(.standard)
        _ = await now("turn on dark mode", harness, hands)
        state.setAskLevel(.changes)
        row = await now("undo that", harness, hands)
        check("and Dark Mode goes to Claude, who asks", row == nil && hands.done.isEmpty && hands.isDark, otherwise: "\(hands.done)")
        state.setAskLevel(.standard)
        await freshMac(harness, hands)
        _ = await now("volume 40%", harness, hands)
        hands.sound = nil
        row = await now("undo that", harness, hands)
        check("what can't be put back is said, and offered to Claude", row?.state == .failed && row?.text == "Wingsuit couldn’t put the volume back." && row?.forClaude != nil, otherwise: row?.text ?? "nothing")

        // Said, with the chat closed.
        await freshMac(harness, hands)
        state.hidePanel()
        _ = state.sendWithChatClosed("volume 40%", mode: .act)
        _ = await waitUntil(2) { !state.instant.isRunning }
        let quiet = await said("undo that", harness, hands)
        check("said, it is as quick as other commands, and the pill says what it did", quiet.map { $0.seconds <= 0.6 && $0.goesAtOnce } == true && hands.done == ["volume 65"] && state.instant.pill.model.text == "Volume is back to 65%."
              && !harness.panel.isVisible, otherwise: "\(hands.done), “\(state.instant.pill.model.text)”, \(quiet?.seconds ?? -1) s")
        state.instant.pill.hide()
        state.showPanel(focus: false)
    }

    /// Says `words` after a press of the shortcut, and waits until they are done. Returns how long a quiet was enough.
    private func said(_ words: String, _ harness: TestHarness, _ hands: InstantStandIn) async -> CommandQuiet? {
        let state = harness.state, usual = state.pressOnceTimings
        state.pressOnceTimings = .pressOnce
        defer { state.pressOnceTimings = usual }
        hands.forget()
        state.hotKeyDown()
        state.hotKeyUp()
        guard await waitUntil(2, { state.voiceState == .listening }) else { return nil }
        state.speech.rehearse(hearing: words)
        let quiet = state.quietForWhatIsSaid()
        _ = await waitUntil(4) { state.voiceState == .off && !state.instant.isRunning && state.phase == .idle }
        return quiet
    }

    // MARK: “Now close it”

    func testNowCloseIt(_ harness: TestHarness, _ hands: InstantStandIn) async {
        let state = harness.state, safari = "com.apple.Safari", notes = "com.apple.Notes"
        // An app that wasn't open: its window goes, and the app stays.
        await freshMac(harness, hands)
        _ = await now("open Notes", harness, hands)
        var row = await now("Now close it", harness, hands)
        check("“now close it” after “open Notes” closes the window that came, and doesn't quit the app", row == InstantRow(text: "Closed the Notes window.", state: .done) && hands.done == ["close a window of Notes"]
              && hands.windowsOf[notes]?.isEmpty == true && hands.openApps.contains(notes), otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        row = await now("close it", harness, hands)
        check("said once more, there is nothing of ours to close: Claude looks", row == nil && hands.done.isEmpty, otherwise: "\(hands.done)")
        _ = await now("open Notes", harness, hands)
        row = await now("close it", harness, hands)
        check("open without a window, it gets a new one, which is closed as well", row?.text == "Closed the Notes window." && hands.done == ["close a window of Notes"], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // One that was there already: whatever is on the screen is the user's.
        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox")
        _ = await now("open Safari", harness, hands)
        row = await now("now close it", harness, hands)
        check("“open Safari” that only brought it to the front opened nothing: “close it” goes to Claude, who hears that", row == nil && hands.done.isEmpty && hands.windowsOf[safari]?.count == 1
              && harness.received.last?.contains("\"open Safari\" - Switched to Safari. (Safari was open already, with windows of the user's: this brought them to the front, and opened no other.)") == true,
              otherwise: "\(row?.text ?? "nothing"), \(hands.done), \(String((harness.received.last ?? "").prefix(400)))")

        // A page has a tab of its own beside what the user has open.
        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox")
        _ = await now("go to YouTube", harness, hands)
        row = await now("close it", harness, hands)
        check("a page closes as the tab it is in, and the user's stay", row?.text == "Closed YouTube." && hands.done == ["press cmd+w in Safari"] && hands.windowsOf[safari]?.map(\.tabs) == [["Inbox"]], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        // The user swipes to another Space, where a window of theirs has a new title by now. That is no click and no key.
        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox (3)")
        hands.addWindow(safari, "News")
        hands.windowsOf[safari]?[0].isAway = true
        _ = await now("go to YouTube", harness, hands)
        hands.windowsOf[safari]?[1].isAway = true
        hands.windowsOf[safari]?[0].isAway = false
        hands.windowsOf[safari]?[0].tabs = ["Inbox (4)"]
        row = await now("close it", harness, hands)
        check("another window of the browser is never taken for the page's", row == nil && hands.done.isEmpty && hands.windowsOf[safari]?.map(\.tabs.count) == [1, 2], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        // The browser is asked once more before ⌘W goes, and hangs. What happens meanwhile decides.
        for (what, change) in [
            ("the user goes to another app", { hands.front = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1) }), ("another window of the browser comes to the front", { hands.addWindow(safari, "Mail") }),
            ("the user clicks on another tab", { hands.userWorks() }), ("the browser is closed", { hands.windowsOf[safari] = [] }),
        ] as [(String, () -> Void)] {
            await freshMac(harness, hands)
            hands.openApps.insert(safari)
            hands.addWindow(safari, "Inbox")
            _ = await now("go to YouTube", harness, hands)
            hands.beforeTabCloses = change
            row = await now("close it", harness, hands)
            check("no ⌘W goes anywhere when \(what) right before it", row == nil && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        }
        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox")
        _ = await now("go to YouTube", harness, hands)
        hands.beforeTabCloses = { state.instant.cancel() }
        row = await now("close it", harness, hands)
        check("nor once it has been stopped", row?.text == "Stopped." && hands.done.isEmpty && hands.windowsOf[safari]?.first?.tabs.count == 2, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        // The browser is slow, and no tab has come yet: only the user's mailbox has another number in its title.
        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox (3)")
        _ = await now("go to YouTube", harness, hands)
        hands.windowsOf[safari]?[0].tabs = ["Inbox (4)"]
        row = await now("close it", harness, hands)
        check("a mailbox that only counts on is never taken for the page", row == nil && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await testLastLookBeforeKeys(state)

        await freshMac(harness, hands)
        hands.openApps.insert(safari)
        hands.addWindow(safari, "Inbox")
        _ = await now("search for banana bread", harness, hands)
        hands.userWorks()
        row = await now("close it", harness, hands)
        check("once the user has clicked there, it may be another page: Claude looks", row == nil && hands.done.isEmpty && hands.windowsOf[safari]?.first?.tabs.count == 2, otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("search for banana bread", harness, hands)
        row = await now("close it", harness, hands)
        check("a search closes too, with the window that came with it", row?.text == "Closed the search." && hands.windowsOf[safari]?.isEmpty == true, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // Folders and System Settings.
        await freshMac(harness, hands)
        hands.addWindow(InstantApp.finderID, "Projects")
        _ = await now("ouvre les téléchargements", harness, hands)
        row = await now("ferme-le", harness, hands)
        check("“ferme-le” closes the folder, and no other", row?.text == "J’ai fermé Téléchargements." && hands.windowsOf[InstantApp.finderID]?.map(\.tabs) == [["Projects"]], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        await freshMac(harness, hands)
        hands.addWindow(InstantApp.finderID, "downloads")
        _ = await now("open Downloads", harness, hands)
        row = await now("close it", harness, hands)
        check("a folder that was open already only came to the front", row == nil && hands.done.isEmpty && hands.windowsOf[InstantApp.finderID]?.count == 1, otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("open Wi-Fi settings", harness, hands)
        let isKnown = await waitUntil(2) { state.instant.lastDone.opened?.cameIn != nil }
        hands.userWorks()
        row = await now("now close it", harness, hands)
        check("System Settings closes, also once something was clicked in it: it is the window that came", isKnown && row?.text == "Closed System Settings." && hands.done == ["close a window of System Settings"], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // The app's first window gives way to one the user opens there.
        await freshMac(harness, hands)
        _ = await now("open Notes", harness, hands)
        _ = await waitUntil(2) { state.instant.lastDone.opened?.cameIn != nil }
        hands.userWorks()
        hands.windowsOf[notes] = []
        hands.addWindow(notes, "Letter to the bank")
        row = await now("close it", harness, hands)
        check("one the user has opened there since is theirs: Claude looks", row == nil && hands.done.isEmpty && hands.windowsOf[notes]?.count == 1, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // An app that keeps the window it closes, and shows it again.
        await freshMac(harness, hands)
        hands.keepsClosedWindows = true
        _ = await now("open Notes", harness, hands)
        _ = await now("close it", harness, hands)
        _ = await now("open Notes", harness, hands)
        row = await now("close it", harness, hands)
        check("a window that its app has kept closes again", row?.text == "Closed the Notes window." && hands.done == ["close a window of Notes"], otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
        // Opened by the user from the Dock, and put away once more.
        hands.userWorks()
        _ = await now("open Notes", harness, hands)
        row = await now("close it", harness, hands)
        check("but not once the user may have opened it again themselves", row == nil && hands.done.isEmpty && hands.windowsOf[notes]?.first?.isAway == false, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // One that is slow to close may be gone by the time Claude looks: it isn't asked, not even with the chat closed.
        await freshMac(harness, hands)
        _ = await now("open Notes", harness, hands)
        hands.closesSlowly = true
        state.hidePanel()
        let asked = harness.received.count
        _ = state.sendWithChatClosed("close it", mode: .act)
        _ = await waitUntil(3) { !state.instant.isRunning && state.phase == .idle }
        check("a window that is slow to close is no reason to ask Claude to close it", harness.received.count == asked && state.instant.pill.model.text == "Notes is taking a while to close.", otherwise: "\(harness.received.count - asked) sent, “\(state.instant.pill.model.text)”")
        state.instant.pill.hide()

        // Its app asks first; the user is somewhere else; something came in between.
        await freshMac(harness, hands)
        _ = await now("open Notes", harness, hands)
        hands.windowsOf[notes]?[0].isUnsaved = true
        row = await now("close it", harness, hands)
        check("what isn't saved is asked about by its app, and that is said", row?.state == .failed && row?.text == "Notes is asking you something before it closes." && row?.forClaude == nil && hands.windowsOf[notes]?.count == 1, otherwise: row?.text ?? "nothing")
        for (what, change) in [
            ("the user is in another app", { hands.front = InstantFrontApp(bundleID: "com.example.editor", name: "Editor", processID: 1) }), ("the app has another new window", { hands.addWindow(notes, "Another") }),
            ("the window has tabs", { hands.windowsOf[notes]?[0].tabs = ["One", "Two"] }), ("Wingsuit may not control the Mac", { hands.canControl = false }), ("the user has “Before changing anything” on", { state.setAskLevel(.changes) }),
        ] as [(String, () -> Void)] {
            await freshMac(harness, hands)
            _ = await now("open Notes", harness, hands)
            change()
            let windows = hands.windowsOf
            row = await now("close it", harness, hands)
            check("when \(what), “close it” goes to Claude", row == nil && hands.done.isEmpty && hands.windowsOf == windows, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")
            hands.canControl = true
            state.setAskLevel(.standard)
        }
        for text in ["volume 40%", "what time is it", "scroll down"] {
            await freshMac(harness, hands)
            _ = await now("open Notes", harness, hands)
            _ = await now(text, harness, hands)
            row = await now("close it", harness, hands)
            check("so it does with “\(text)” in between", row == nil && hands.done.isEmpty, otherwise: "\(hands.done)")
        }
        await freshMac(harness, hands)
        _ = await now("open Notes and Safari", harness, hands)
        row = await now("close it", harness, hands)
        check("and with two that were opened, as “it” may be either", row == nil && hands.done.isEmpty, otherwise: "\(hands.done)")
        await freshMac(harness, hands)
        _ = await now("open Notes and set the volume to 30", harness, hands)
        row = await now("close it", harness, hands)
        check("“it” is Notes after “open Notes and set the volume to 30”", row?.text == "Closed the Notes window.", otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // An app put off limits meanwhile.
        await freshMac(harness, hands)
        _ = await now("open Zyxpad", harness, hands)
        state.offLimits.add(AppIdentity(bundleID: "test.wingsuit.zyxpad", name: "Zyxpad"))
        row = await now("close it", harness, hands)
        state.offLimits.remove("test.wingsuit.zyxpad")
        check("an app that is off limits by then is left alone", row?.text == "Zyxpad is off limits, so Wingsuit leaves it alone." && hands.done.isEmpty, otherwise: "\(row?.text ?? "nothing"), \(hands.done)")

        // Said, with the chat closed.
        await freshMac(harness, hands)
        state.hidePanel()
        _ = state.sendWithChatClosed("open Notes", mode: .act)
        _ = await waitUntil(2) { !state.instant.isRunning }
        let quiet = await said("Now close it", harness, hands)
        check("said, it is as quick as other commands, and the pill says what it did", quiet.map { $0.seconds <= 0.6 && $0.goesAtOnce } == true && hands.done == ["close a window of Notes"]
              && state.instant.pill.model.text == "Closed the Notes window." && !harness.panel.isVisible, otherwise: "\(hands.done), “\(state.instant.pill.model.text)”")
        state.instant.pill.hide()
        await freshMac(harness, hands)
        hands.forget()
    }

    /// Whether a shortcut may go is asked with ⌘ down already, and nothing but the key itself comes after it.
    private func testLastLookBeforeKeys(_ state: AppState) async {
        let input = state.router.input, before = input.recorder
        var seen: [String] = []
        input.recorder = { event in
            // ⌘ by itself only changes the flags.
            let isDown = event.type == .flagsChanged ? event.flags.contains(.maskCommand) : event.type == .keyDown
            seen.append("\(isDown ? "down" : "up") \(event.getIntegerValueField(.keyboardEventKeycode))")
        }
        defer { input.recorder = before }
        guard let combo = try? KeyCombo.parse("cmd+w"), let key = try? input.resolve(combo).keyCode else {
            check("⌘W has a key", false)
            return
        }
        for mayGo in [true, false] {
            seen = []
            let pressed = try? await input.press(combo, repeatCount: 1, mayGo: {
                seen.append("asked")
                return mayGo
            })
            check(mayGo ? "a shortcut is asked about at the very last" : "and isn't pressed on a no: only ⌘ comes up again", pressed == (mayGo ? 1 : 0)
                  && seen == ["down 55", "asked"] + (mayGo ? ["down \(key)", "up \(key)"] : []) + ["up 55"], otherwise: "\(pressed ?? -1), \(seen)")
        }
    }

    // MARK: Real windows

    /// The real thing behind it, on windows of the test's own that are see-through and never have the keyboard: an app may ask
    /// Accessibility about itself without any permission.
    func testClosingRealWindows() async {
        final class Asking: NSObject, NSWindowDelegate {
            var asks = false
            func windowShouldClose(_ window: NSWindow) -> Bool {
                guard asks else { return true }
                let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
                sheet.alphaValue = 0
                sheet.isReleasedWhenClosed = false
                window.beginSheet(sheet)
                return false
            }
        }
        let delegate = Asking()
        let real = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 420, height: 300), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        real.title = "Real Window \(getpid())"
        real.isReleasedWhenClosed = false
        real.animationBehavior = .none
        real.alphaValue = 0
        real.ignoresMouseEvents = true
        real.delegate = delegate
        real.orderFrontRegardless()
        defer {
            if let sheet = real.attachedSheet { real.endSheet(sheet) }
            real.orderOut(nil)
        }
        await snooze(0.3)
        let ui = AppInterface.live(getpid())
        guard let element = (ui.value(ui.app, .windows)?.elements ?? []).first(where: { ui.value($0, .title)?.text == real.title }) else {
            check("a real window is found", false)
            return
        }
        let window = BackgroundWindow.one(element, of: ui)
        check("a real window has the number macOS lists it by", window.flatMap { AppInterface.number(of: $0, in: getpid()) } == UInt32(real.windowNumber) && ui.value(element, .closeButton)?.element != nil && !ui.hasSeveralTabs(element))
        // Moved, and back; and left alone once it has been moved again.
        let before = WindowState(of: element, ui), place = real.frame
        real.setFrame(place.offsetBy(dx: 80, dy: 40).insetBy(dx: 20, dy: 10), display: false)
        if let before, let after = WindowState(of: element, ui) {
            let change = WindowChange(processID: getpid(), bundleID: "test.real", app: "Real", window: element, before: before, after: after)
            check("a real window goes back where it was", !before.isAbout(after) && ui.putBack(change) == .back && real.frame == place, otherwise: "\(real.frame), not \(place)")
            real.setFrame(place.offsetBy(dx: 30, dy: 0), display: false)
            check("and stays where it was moved to since", ui.putBack(change) == .changedSince && real.frame.minX == place.minX + 30)
        } else {
            check("a real window says where it is", false)
        }
        // With another window as a tab beside it, as in the Finder: closing it would close both.
        let beside = NSWindow(contentRect: real.frame, styleMask: real.styleMask, backing: .buffered, defer: false)
        beside.title = "Beside \(getpid())"
        beside.isReleasedWhenClosed = false
        beside.animationBehavior = .none
        beside.alphaValue = 0
        beside.ignoresMouseEvents = true
        real.addTabbedWindow(beside, ordered: .above)
        await snooze(0.3)
        let tabbed = (ui.value(ui.app, .windows)?.elements ?? []).filter { [real.title, beside.title].contains(ui.value($0, .title)?.text ?? "") }
        check("a real window with two tabs is known by them", !tabbed.isEmpty && tabbed.allSatisfy(ui.hasSeveralTabs) && real.tabbedWindows?.count == 2,
              otherwise: "\(tabbed.map { (ui.value($0, .children)?.elements ?? []).map { "\(ui.value($0, .role)?.text ?? "")/\(ui.value($0, .subrole)?.text ?? "")" } }), \(real.tabbedWindows?.count ?? 0) tabs")
        beside.close()
        real.orderFrontRegardless()
        await snooze(0.3)
        delegate.asks = true
        check("a real window that asks first isn't closed", ui.close(element) == .asks && real.isVisible, otherwise: "\(real.attachedSheet == nil ? "no sheet" : "a sheet"), \(real.isVisible)")
        if let sheet = real.attachedSheet {
            real.endSheet(sheet)
            sheet.orderOut(nil)
        }
        delegate.asks = false
        check("and one that doesn't is", ui.close(element) == .closed && !real.isVisible, otherwise: "\(real.isVisible)")
    }
}
