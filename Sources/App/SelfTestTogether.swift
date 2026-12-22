import AppKit

extension SelfTest {
    // MARK: - How the features work together

    /// The features of the different lanes, together, in the whole app with a stand-in for Claude Code:
    /// Claude Code kept ready and memory, Stop in the middle of a list of actions, requests run again in their
    /// own mode and model, off-limits apps and Wingsuit's own windows everywhere, what the history keeps,
    /// one sound at a time, the menu bar menu, and the log. Nothing here takes the keyboard.
    func testTogether() async {
        guard SafeMode.isOn else {
            skip("how the features work together", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness(), let picture = practicePicture() else {
            check("the whole app, with a stand-in for Claude Code and a practice picture", false)
            return
        }
        let state = harness.state
        let world = TogetherWorld(picture: picture)
        // Everything this group changes is put back for any group that comes after it.
        let lookupBefore = AppLookup.override
        let pictureBefore = state.router.capturer.pictureForTesting
        let recorderBefore = state.router.input.recorder
        let listeningSoundsBefore = state.playListeningSound
        let alertSoundsBefore = state.playAlertSound
        let effortBefore = state.effort
        let modelBefore = state.modelID
        let memoryWasOn = state.memory.isOn
        AppLookup.override = world.lookup
        state.router.capturer.pictureForTesting = picture
        state.router.input.recorder = { [world] event in world.events.append(event.type) }
        state.playAlertSound = { [world] sound in world.alerts.append(sound) }
        state.playListeningSound = { [world] sound in world.listening.append(sound) }
        state.memory.forgetEverything()
        state.memory.setOn(true)
        state.mode = .act
        state.draft = ""
        state.tray.clear()
        state.showPanel(focus: false)
        defer {
            state.playListeningSound = listeningSoundsBefore
            state.playAlertSound = alertSoundsBefore
            state.router.input.recorder = recorderBefore
            state.router.capturer.pictureForTesting = pictureBefore
            state.router.capturer.windowsForTesting = []
            state.areaForTesting = nil
            for bundleID in state.offLimits.bundleIDs where bundleID == world.vault.bundleID { state.offLimits.remove(bundleID) }
            AppLookup.override = lookupBefore
            state.memory.forgetEverything()
            state.memory.setOn(memoryWasOn)
            state.setModel(modelBefore)
            state.setEffort(effortBefore)
            state.mode = .act
            state.draft = ""
            state.tray.clear()
            state.showPanel(focus: false)
        }

        await testReadyClaudeHearsTheLatest(harness, world)
        await testStopInTheMiddleOfAList(harness, world)
        await testRunAgainInItsModeAndModel(harness, world)
        await testOffLimitsEverywhere(harness, world)
        await testStepCheckLeavesOffLimitsOut(harness, world)
        await testOwnWindowsInTheWay(harness, world)
        await testJustAnswer(harness, world)
        await testOneSoundAtATime(harness, world)
        testMenuOrder(harness)
        testNothingPersonalInTheLog()
    }

    /// Words no log may hold: they stand for what the user said, typed, attached, saved or keeps.
    private static let togetherSecret = "Zarquon-4417"

    /// Makes a change that starts another Claude Code, and waits until that one is kept ready:
    /// running, with Auto's switches ahead of the first request done.
    private func restartsClaude(_ harness: TestHarness, _ change: () -> Void) async -> Bool {
        let state = harness.state
        let launches = harness.launches.count
        let controls = harness.controls.count
        change()
        guard await waitUntil(8, { harness.launches.count == launches + 1 && state.session.isAlive }) else { return false }
        if state.modelID == ModelCatalog.autoID {
            let full = state.autoModels.full
            _ = await waitUntil(5) { harness.controls.count >= controls + 2 && state.claudeProcess?.settings.model == full }
        }
        await snooze(0.2)
        return state.session.isAlive && state.phase == .idle
    }

    // MARK: Claude Code kept ready, and what it hears first

    private func testReadyClaudeHearsTheLatest(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        var ready = await restartsClaude(harness) { state.startNewConversation() }
        let launches = harness.launches.count
        let warmPID = harness.currentPID
        // While it waits, the user changes what Claude remembers and which apps are off limits.
        _ = state.memory.add("Keeps the spare keys in the blue bowl, \(Self.togetherSecret)")
        state.offLimits.add(world.vault)
        var done = await turn(harness, "Where are my keys?", [["say": "In the blue bowl."]])
        let first = harness.received.last ?? ""
        check("Claude Code kept ready before the memory changed starts with what is remembered now",
              ready && done && harness.currentPID == warmPID && harness.launches.count == launches
                  && first.contains("\n[memory]\n") && first.contains("Keeps the spare keys in the blue bowl"),
              otherwise: String(first.prefix(400)))
        check("and with the apps that are off limits now", first.contains("\n[off-limits apps: \(world.vault.name)]\n"),
              otherwise: String(first.prefix(400)))

        // Another level of thinking, then another model: each starts another Claude Code, kept ready.
        let effort: EffortLevel = state.effort == .high ? .low : .high
        ready = await restartsClaude(harness) { state.setEffort(effort) }
        ready = await restartsClaude(harness) { state.setModel("opus") } && ready
        let opusPID = harness.currentPID
        _ = state.memory.add("Prefers green tea")
        done = await turn(harness, "Plan my morning", [["say": "Here is a plan."]])
        let second = harness.received.last ?? ""
        let settings = harness.receivedSettings.last
        check("one kept ready before a change of model and thinking runs as chosen now",
              ready && done && harness.currentPID == opusPID && settings?.model == "claude-opus-5-5[1m]"
                  && settings?.effort == effort.rawValue,
              otherwise: String(describing: settings))
        check("and hears everything remembered, the latest too",
              second.contains("\n[memory]\n") && second.contains("Prefers green tea") && second.contains("Keeps the spare keys"),
              otherwise: String(second.prefix(400)))

        // Memory switched off while one waits.
        ready = await restartsClaude(harness) { state.startNewConversation() }
        state.memory.setOn(false)
        done = await turn(harness, "Anything about me?", [["say": "Nothing."]])
        let third = harness.received.last ?? ""
        check("one kept ready before memory was switched off hears only that it is off",
              ready && done && third.contains("\n[memory: off]\n") && !third.contains("blue bowl"), otherwise: String(third.prefix(300)))
        state.memory.setOn(true)
        state.offLimits.remove(world.vault.bundleID)
        _ = await restartsClaude(harness) { state.setModel(ModelCatalog.autoID) }
        _ = await restartsClaude(harness) { state.setEffort(EffortLevel.standard) }
    }

    // MARK: Stop in the middle of a list of actions

    private func testStopInTheMiddleOfAList(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let listener = state.wakeListener
        let list: JSONValue = ["actions": [
            ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
            ["action": "wait", "seconds": 4],
            ["action": "click", "x": world.besideLower["x"] ?? 0, "y": world.besideLower["y"] ?? 0],
        ]]
        let steps: JSONValue = [["tool": "screenshot"], ["tool": "do_actions", "args": list], ["say": "Both clicked."]]
        let stopped = "Did 2 of 3: 1. Clicked. 2. Waited. Then: \(ToolRouter.stoppedMessage)"

        /// Sends the list, and once its first click is made and the wait is under way, `stop`s it.
        func stopTheList(_ words: String, _ stop: () -> Void) async -> (ended: Bool, result: (tool: String, text: String, isError: Bool)?) {
            world.events = []
            let results = harness.toolResults.count
            state.draft = ""
            guard state.send(TestHarness.request(words, steps), mode: .act) else { return (false, nil) }
            _ = await waitUntil(5) { world.clicks == 1 }
            await snooze(1)    // the list settles for at most 0.3 s after a click: well into the wait
            stop()
            let ended = await waitUntil(5) { state.phase == .idle }
            _ = await waitUntil(3) { harness.toolResults.count >= results + 2 }
            await snooze(0.5)    // anything that would still come
            return (ended, harness.toolResults.dropFirst(results).last { $0.tool == "do_actions" })
        }

        // The Stop button.
        var (ended, result) = await stopTheList("Click both, \(Self.togetherSecret)") { state.stop() }
        check("Stop in the middle of a list: no action of it is done after that",
              ended && world.clicks == 1 && harness.kinds.last == .note("Stopped."), otherwise: "\(world.clicks) clicks; \(harness.summary())")
        check("and Claude is told how many were done", result?.isError == true && result?.text.hasPrefix(stopped) == true,
              otherwise: result?.text ?? "no result")
        let entry = state.history.entries.first
        check("the history has a line for each action of the list, and which were done",
              entry?.outcome == .stopped && entry?.actions.map(\.text) == ["Clicked", "Clicked"]
                  && entry?.actions.map(\.state) == [.done, .notDone],
              otherwise: "\(String(describing: entry?.actions)), \(String(describing: entry?.outcome))")

        // “Hey Wingsuit, stop”.
        state.setup.override?.voice = .allowed
        state.setup.refreshPermissions()
        listener.rehearses = true    // the test plays the part of the microphone
        state.setListensForWakeWord(true)
        let listens = listener.isListening
        (ended, result) = await stopTheList("Click both again") {
            listener.rehearse(hearing: "Hey Wingsuit")
            listener.rehearse(hearing: "Hey Wingsuit, stop.")
        }
        check("“Hey Wingsuit, stop” ends a list between two of its actions too, and nothing more is done",
              listens && ended && world.clicks == 1 && harness.kinds.last == .note("Stopped."),
              otherwise: "listening \(listens), \(world.clicks) clicks; \(harness.summary())")
        check("and Claude is told how many were done there too", result?.isError == true && result?.text.hasPrefix(stopped) == true,
              otherwise: result?.text ?? "no result")
        _ = await waitUntil(3) { !listener.awaitsStopWord }
        state.setListensForWakeWord(false)
        listener.rehearses = false

        // A list done whole: each of its actions is done.
        world.events = []
        let done = await turn(harness, "Click and open a tab", [
            ["tool": "screenshot"],
            ["tool": "do_actions", "args": ["actions": [
                ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
                ["action": "press_key", "keys": "cmd+t"],
            ]]],
            ["say": "Done."],
        ])
        let whole = state.history.entries.first
        check("a list done whole: each of its actions, done, in the history", done && world.clicks == 1
              && whole?.actions.map(\.text) == ["Clicked", "Pressed ⌘T"] && whole?.actions.allSatisfy { $0.state == .done } == true,
              otherwise: "\(String(describing: whole?.actions))")
    }

    // MARK: Saved requests and Do Again: their mode, and Auto's choice of model

    private func testRunAgainInItsModeAndModel(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let panel = harness.panel
        let auto = state.autoModels
        let fullEffort = state.effort.rawValue
        let quickEffort = state.thinksLessOnQuickRequests ? EffortLevel.low.rawValue : fullEffort
        func received() -> String { harness.receivedSettings.last.map { "\($0.model), \($0.effort)" } ?? "nothing" }
        func ranOn(_ model: String, _ effort: String) -> Bool {
            harness.receivedSettings.last.map { $0.model == model && $0.effort == effort } ?? false
        }
        func sentIn(_ tag: String) -> Bool { (harness.received.last ?? "").hasPrefix(tag) }
        /// Auto decides with the first request of a conversation: each of these starts one.
        func fresh() async -> Bool { await restartsClaude(harness) { state.startNewConversation() } }
        /// Waits for a request just started to be answered, and a moment more.
        func answered(after before: Int, started: Bool) async -> Bool {
            guard started, await waitUntil(10, { state.phase == .idle && harness.received.count == before + 1 }) else { return false }
            await snooze(0.5)
            return true
        }
        check("Auto is chosen, with a quicker model for quick requests", state.modelID == ModelCatalog.autoID && auto.quick != auto.full,
              otherwise: "\(state.modelID): \(auto.summary)")
        state.setKeepsListeningAfterReplies(true)
        state.setPlaysListeningSounds(true)
        defer { state.setKeepsListeningAfterReplies(false) }

        // A quick saved request in Do it for me, and one in Just answer.
        let quickName = "Browser", answerName = "Ask \(Self.togetherSecret)"
        _ = state.savedRequests.add(name: quickName, text: "open Safari", mode: AssistMode.act.rawValue)
        _ = state.savedRequests.add(name: answerName, text: "open Safari", mode: AssistMode.answer.rawValue)
        let quickOne = state.savedRequests.items.first { $0.name == quickName }
        let answerOne = state.savedRequests.items.first { $0.name == answerName }
        defer { for saved in [quickOne, answerOne].compactMap({ $0 }) { state.savedRequests.remove(id: saved.id) } }

        var ready = await fresh()
        state.hidePanel()
        world.listening = []
        var before = harness.received.count
        var done = await answered(after: before, started: quickOne.map { state.runSavedRequest($0) } ?? false)
        check("a saved request runs in its mode, and with Auto a quick one goes to the quicker model, as when typed",
              ready && done && sentIn("[mode: do]") && ranOn(auto.quick, quickEffort), otherwise: received())
        check("the history keeps the model that answered", state.history.entries.first?.model == "Auto · \(auto.quickTitle)",
              otherwise: state.history.entries.first?.model ?? "nothing kept")
        check("it isn't spoken, so nothing listens on after the reply, and the chat stays closed",
              state.voiceState == .off && world.listening.isEmpty && !panel.isVisible,
              otherwise: "\(state.voiceState), \(world.listening.map(\.rawValue))")

        ready = await fresh()
        state.mode = .act
        before = harness.received.count
        done = await answered(after: before, started: answerOne.map { state.runSavedRequest($0) } ?? false)
        let answeredEntry = state.history.entries.first
        check("one saved in Just answer runs in Just answer, which is never quick",
              ready && done && sentIn("[mode: answer]") && ranOn(auto.full, fullEffort), otherwise: received())
        check("and is kept as asked in Just answer, with the model that answered",
              answeredEntry?.mode == AssistMode.answer.rawValue && answeredEntry?.model == "Auto · \(auto.fullTitle)",
              otherwise: "\(answeredEntry?.mode ?? "?"), \(answeredEntry?.model ?? "?")")

        // Do Again, from the History window.
        ready = await fresh()
        state.mode = .act
        before = harness.received.count
        done = await answered(after: before, started: answeredEntry.map { state.doAgain($0) } ?? false)
        // In that mode for that request only: the mode chosen stays for later ones.
        check("Do Again runs a request in the mode it was asked in, Just answer too, as a new request would",
              ready && done && sentIn("[mode: answer]") && ranOn(auto.full, fullEffort) && state.mode == .act && panel.isVisible,
              otherwise: received())
        ready = await fresh()
        state.mode = .answer
        before = harness.received.count
        let quickEntry = state.history.entries.first { $0.mode == AssistMode.act.rawValue && $0.text == "open Safari" }
        done = await answered(after: before, started: quickEntry.map { state.doAgain($0) } ?? false)
        check("and a quick one in Do it for me goes to the quicker model, as a new request would",
              ready && done && sentIn("[mode: do]") && ranOn(auto.quick, quickEffort) && state.mode == .answer, otherwise: received())

        // With something attached, a request is about it, unless it clearly isn't.
        func attachNotes() {
            var notes = Attachment(kind: .textFile, name: "\(Self.togetherSecret)-notes.txt")
            notes.text = "Shopping: eggs, milk."
            notes.path = "/Users/nobody/\(Self.togetherSecret)-notes.txt"
            notes.byteCount = 21
            state.tray.add(notes)
        }
        /// Sends what is typed in the open chat, with what is attached.
        func sendTyped(_ words: String) async -> Bool {
            state.showPanel(focus: false)
            attachNotes()
            state.draft = words
            let before = harness.received.count
            state.submitDraft()
            return await answered(after: before, started: true)
        }
        state.mode = .act
        ready = await fresh()
        done = await sendTyped("what is this?")
        check("with something attached, a question about it is not quick, and goes to the stronger model",
              ready && done && ranOn(auto.full, fullEffort), otherwise: received())
        let attachedEntry = state.history.entries.first
        check("the history keeps how many things went with it, never what they were",
              attachedEntry?.attachments == 1 && attachedEntry?.text == "what is this?"
                  && !(attachedEntry.map { HistoryWording.summary(of: $0, when: "now") } ?? "").contains(Self.togetherSecret),
              otherwise: "\(attachedEntry?.attachments ?? -1) attachments")
        ready = await fresh()
        done = await sendTyped("open Safari")
        check("but a simple action that clearly isn't about it stays quick", ready && done && ranOn(auto.quick, quickEffort),
              otherwise: received())
        ready = await fresh()
        done = await sendTyped("")
        check("attachments sent on their own, with words Wingsuit makes up for them, are never taken for a quick request",
              ready && done && ranOn(auto.full, fullEffort) && state.history.entries.first?.attachments == 1, otherwise: received())
        var selection = Attachment(kind: .selection)
        selection.text = "Bonjour tout le monde"
        selection.source = SelectionSource(appName: "TextEdit", processID: 4343, bundleID: "com.apple.TextEdit")
        ready = await fresh()
        state.showPanel(focus: false)
        state.tray.add(selection)
        before = harness.received.count
        state.runQuickAction(.translate)
        done = await answered(after: before, started: true)
        check("nor is a button for selected text", ready && done && ranOn(auto.full, fullEffort), otherwise: received())
        state.tray.clear()
        state.mode = .act
    }

    // MARK: Off-limits apps everywhere

    private func testOffLimitsEverywhere(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let vault = world.vault
        state.offLimits.add(vault)
        defer { state.offLimits.remove(vault.bundleID) }
        let refusal = OffLimits.refusal(vault.name)
        state.showPanel(focus: false)

        // Each action of a list is checked as it would be by itself.
        world.events = []
        var done = await turn(harness, "Click both", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [
            ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
            ["action": "click", "x": world.inVault["x"] ?? 0, "y": world.inVault["y"] ?? 0],
        ]], "echo": true]])
        check("a list stops at a click on an off-limits app's window, and Claude is told why",
              done && world.clicks == 1 && (harness.lastAssistantText ?? "").hasPrefix("RESULT Did 1 of 2: 1. Clicked. Then: \(refusal)"),
              otherwise: "\(world.clicks) clicks: \(harness.lastAssistantText ?? "")")
        var refused: [String] = []
        let others: [(String, JSONValue)] = [
            ("drag", ["action": "drag", "from_x": world.beside["x"] ?? 0, "from_y": world.beside["y"] ?? 0,
                      "to_x": world.inVault["x"] ?? 0, "to_y": world.inVault["y"] ?? 0]),
            ("scroll", ["action": "scroll", "x": world.inVault["x"] ?? 0, "y": world.inVault["y"] ?? 0, "direction": "down"]),
            ("move_mouse", ["action": "move_mouse", "x": world.inVault["x"] ?? 0, "y": world.inVault["y"] ?? 0]),
        ]
        for (name, action) in others {
            world.events = []
            let finished = await turn(harness, "Do it", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [action]], "echo": true]])
            if finished, harness.lastAssistantText == "RESULT Did 0 of 1. Then: \(refusal)", world.events.isEmpty { refused.append(name) }
        }
        check("so are dragging into it, scrolling and moving the pointer there, in a list", refused.count == others.count,
              otherwise: "only \(refused.joined(separator: ", ")): \(harness.lastAssistantText ?? "")")
        world.events = []
        world.keysTo = vault
        done = await turn(harness, "Type it", [["tool": "do_actions", "args": ["actions": [
            ["action": "type_text", "text": "hunter2"], ["action": "press_key", "keys": "return"],
        ]], "echo": true]])
        world.keysTo = nil
        check("and typing in a list, while a window of it has the keyboard",
              done && world.keys == 0 && harness.lastAssistantText == "RESULT Did 0 of 2. Then: \(OffLimits.keysRefusal(vault.name))",
              otherwise: harness.lastAssistantText ?? "")

        // With “Before every action”, a list with an action that would be refused isn't asked about.
        state.setAskLevel(.everyAction)
        world.events = []
        done = await turn(harness, "Click both again", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [
            ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
            ["action": "click", "x": world.inVault["x"] ?? 0, "y": world.inVault["y"] ?? 0],
        ]], "echo": true]], timeout: 5)
        let asked = state.approval != nil
        if asked { state.resolveApproval(.cancelled) }
        _ = await waitUntil(5) { state.phase == .idle }
        check("with “Before every action”, a list that would be refused is refused before anyone is asked",
              done && !asked && world.events.isEmpty && harness.lastAssistantText == "RESULT Nothing was done. Action 2 (click): \(refusal)",
              otherwise: harness.lastAssistantText ?? "")
        world.keysTo = vault
        done = await turn(harness, "Type it again", [["tool": "do_actions", "args": ["actions": [
            ["action": "wait", "seconds": 0.1], ["action": "type_text", "text": "hunter2"],
        ]], "echo": true]], timeout: 5)
        let askedAboutKeys = state.approval != nil
        if askedAboutKeys { state.resolveApproval(.cancelled) }
        _ = await waitUntil(5) { state.phase == .idle }
        world.keysTo = nil
        state.setAskLevel(.standard)
        check("so is one whose keys would go to an off-limits app that has the keyboard now",
              done && !askedAboutKeys && world.keys == 0
                  && harness.lastAssistantText == "RESULT Nothing was done. Action 2 (type_text): \(OffLimits.keysRefusal(vault.name))",
              otherwise: harness.lastAssistantText ?? "")

        // A part of the screen the user marks.
        let me = getpid()
        state.router.capturer.windowsForTesting = world.windows(me: me)
        defer { state.router.capturer.windowsForTesting = [] }
        state.areaForTesting = { displayID in
            let display = Displays.bounds(displayID)
            return CGRect(x: display.minX + 40, y: display.minY + 30, width: 300, height: 200)
        }
        defer { state.areaForTesting = nil }
        state.tray.clear()
        state.askAboutArea()
        _ = await waitUntil(5) { state.tray.chips.count == 1 && !state.tray.isLoading }
        let area = state.tray.attachments.first
        let areaFilter = state.router.capturer.lastFilter
        let caption = OffLimits.caption(hiddenApps: [vault.name]) ?? "?"
        check("a marked part of the screen leaves out the off-limits app's windows, and Wingsuit's, and says so",
              area?.kind == .area && area?.remark == caption
                  && areaFilter?.excludedApps.contains(4242) == true && areaFilter?.excludedApps.contains(me) == true,
              otherwise: "\(area?.remark ?? "no remark"), \(String(describing: areaFilter))")
        done = await turn(harness, "What is in it?", [["say": "A chart."]])
        let line = harness.receivedBlocks.last?.first?["text"]?.stringValue ?? ""
        check("and Claude is told, as with a screenshot", done && line.hasSuffix(caption), otherwise: String(line.suffix(200)))
        state.tray.clear()

        // Selected text.
        let reader = state.selectionReader
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("wingsuit-selftest-\(getpid())-together"))
        let readerBefore = (reader.frontAppForTesting, reader.accessibilityForTesting, reader.pasteboardForTesting,
                            reader.sendCopyForTesting, reader.bringToFrontForTesting)
        defer {
            reader.frontAppForTesting = readerBefore.0
            reader.accessibilityForTesting = readerBefore.1
            reader.pasteboardForTesting = readerBefore.2
            reader.sendCopyForTesting = readerBefore.3
            reader.bringToFrontForTesting = readerBefore.4
            pasteboard.releaseGlobally()
        }
        var readings = 0, copies = 0, broughtForward = 0
        reader.frontAppForTesting = SelectionSource(appName: vault.name, processID: 4242, bundleID: vault.bundleID)
        reader.accessibilityForTesting = {
            readings += 1
            return .text("The vault's own words, \(Self.togetherSecret)")
        }
        reader.pasteboardForTesting = pasteboard
        reader.sendCopyForTesting = { copies += 1 }
        reader.bringToFrontForTesting = { _ in broughtForward += 1 }
        let hint = AppState.offLimitsSelectionHint(app: vault.name)
        state.setHint(nil)
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        check("text selected in an off-limits app is never read, nor copied; the chat says why",
              readings == 0 && copies == 0 && state.tray.isEmpty && state.hint?.text == hint,
              otherwise: "\(readings) read, \(copies) copied, \(state.hint?.text ?? "no remark")")
        state.setHint(nil)
        reader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4343, bundleID: "com.apple.TextEdit")
        reader.accessibilityForTesting = { .nothing }
        world.keysTo = vault
        state.askAboutSelection()
        _ = await waitUntil(3) { state.hint != nil }
        world.keysTo = nil
        check("nor copied from a window of it that has the keyboard, though another app is in front",
              copies == 0 && state.tray.isEmpty && state.hint?.text == hint, otherwise: "\(copies) copied, \(state.hint?.text ?? "no remark")")
        state.setHint(nil)
        var selected = Attachment(kind: .selection)
        selected.text = "Old words"
        selected.source = SelectionSource(appName: vault.name, processID: 4242, bundleID: vault.bundleID)
        let typingOver = await reader.prepareToTypeOver(selected)
        check("and text read before its app was put off limits is neither brought forward nor typed over",
              typingOver == .offLimits && broughtForward == 0, otherwise: "\(typingOver), brought forward \(broughtForward) times")
    }

    // MARK: The quick step check in Show me how

    /// The step check compares the screen as the step was shown with the screen now: both
    /// pictures leave the off-limits app out, and Wingsuit's own windows.
    private func testStepCheckLeavesOffLimitsOut(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let watcher = state.stepWatcher
        let vault = world.vault
        guard let shown = plainScreen(variant: 0), let later = plainScreen(variant: 2) else {
            check("pictures of a screen can be made for the step check", false)
            return
        }
        let me = getpid()
        state.offLimits.add(vault)
        state.router.capturer.windowsForTesting = world.windows(me: me)
        state.router.capturer.pictureForTesting = shown
        var lastInput = Date.distantPast
        var looked: [(before: [String]?, now: [String], filter: CaptureExclusions.Filter?)] = []
        let watcherBefore = (watcher.secondsSinceInput, watcher.settleSeconds, watcher.secondsBetweenChecks, watcher.pollInterval,
                             watcher.capture)
        let advancesBefore = state.advancesStepsByItself
        // The watcher takes a picture of the screen as the step was shown, unless the chat had one already.
        var watcherPictures = 0
        watcher.capture = { display in
            let shot = try await watcherBefore.4(display)
            watcherPictures += 1
            return shot
        }
        watcher.secondsSinceInput = { Date().timeIntervalSince(lastInput) }
        watcher.settleSeconds = 0.25
        watcher.secondsBetweenChecks = 0.1
        watcher.pollInterval = 0.05
        state.stepCheckForTesting = { _, before, now in
            looked.append((before?.hiddenApps, now.hiddenApps, state.router.capturer.lastFilter))
            return .waiting
        }
        state.setAdvancesStepsByItself(true)
        defer {
            state.stepCheckForTesting = nil
            watcher.secondsSinceInput = watcherBefore.0
            watcher.settleSeconds = watcherBefore.1
            watcher.secondsBetweenChecks = watcherBefore.2
            watcher.pollInterval = watcherBefore.3
            watcher.capture = watcherBefore.4
            state.setAdvancesStepsByItself(advancesBefore)
            state.mode = .act
            state.router.capturer.pictureForTesting = world.picture
            state.router.capturer.windowsForTesting = []
            state.offLimits.remove(vault.bundleID)
        }

        state.mode = .guide
        // In the right half of the screen, where Notes is.
        let box: JSONValue = ["tool": "highlight", "args": ["items": [["x": .int(shown.width * 3 / 4), "y": .int(shown.height / 2),
                                                                         "label": "Name", "click": false]]]]
        let done = await turn(harness, "Show me where my name goes", [["tool": "screenshot"], box, ["say": "Type your name in the Name box."]],
                              mode: .guide)
        let watching = await waitUntil(3) { state.isWatchingStep && watcher.isWatching }
        // Once the screen as the step was shown is known: from the chat, or from a first picture of the watcher's.
        _ = await waitUntil(0.25) { watcherPictures > 0 }
        // The user does something that changes the screen.
        state.router.capturer.pictureForTesting = later
        lastInput = Date()
        let checked = await waitUntil(4) { !looked.isEmpty }
        let first = looked.first
        check("the quick step check in Show me how compares two pictures that both leave the off-limits app out, and Wingsuit",
              done && watching && checked && first?.before == [vault.name] && first?.now == [vault.name]
                  && first?.filter?.excludedApps.contains(4242) == true && first?.filter?.excludedApps.contains(me) == true,
              otherwise: "watching \(watching), \(looked.count) checks: \(String(describing: first))")
    }

    // MARK: Wingsuit's own windows, which no picture shows

    private func testOwnWindowsInTheWay(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let spot = world.onScreen(world.beside)
        // Settings or History open where Claude is about to click: screenshots leave it out.
        world.ownWindows = [WindowFacts(windowID: 987_654, bundleID: Bundle.main.bundleIdentifier, appName: "Wingsuit",
                                        processID: getpid(), frame: CGRect(x: spot.x - 60, y: spot.y - 60, width: 120, height: 120),
                                        layer: 0)]
        defer { world.ownWindows = [] }
        state.showPanel(focus: false)
        world.events = []
        var done = await turn(harness, "Click there", [["tool": "screenshot"], ["tool": "click", "args": world.beside, "echo": true]])
        check("a click where one of Wingsuit's own windows is in front is refused, and Claude is told why",
              done && world.events.isEmpty && harness.lastAssistantText == "RESULT " + ToolRouter.ownWindowInTheWayMessage,
              otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Click there in a list", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [
            ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
        ]], "echo": true]])
        check("in a list too", done && world.events.isEmpty
              && harness.lastAssistantText == "RESULT Did 0 of 1. Then: \(ToolRouter.ownWindowInTheWayMessage)",
              otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Point at it", [["tool": "screenshot"], ["tool": "move_mouse", "args": world.beside, "echo": true]])
        check("moving the pointer over it does no harm, and is done", done && (harness.lastAssistantText ?? "").hasPrefix("RESULT Moved the pointer."),
              otherwise: harness.lastAssistantText ?? "")
        world.ownWindows = []
        world.events = []
        done = await turn(harness, "Click there now", [["tool": "screenshot"], ["tool": "click", "args": world.beside, "echo": true]])
        check("once it is out of the way, the click is made", done && world.clicks == 1, otherwise: harness.lastAssistantText ?? "")
        let numbers = state.router.capturer.excludedWindowNumbers()
        check("every window of Wingsuit's is named to be left out of pictures, not only the chat and its overlay",
              NSApp.windows.filter { $0.windowNumber > 0 }.allSatisfy { numbers.contains($0.windowNumber) },
              otherwise: "\(numbers.count) named of \(NSApp.windows.count)")
    }

    // MARK: Just answer

    private func testJustAnswer(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        world.events = []
        var done = await turn(harness, "Click it for me", [["tool": "screenshot"], ["tool": "do_actions", "args": ["actions": [
            ["action": "click", "x": world.beside["x"] ?? 0, "y": world.beside["y"] ?? 0],
        ]], "echo": true]], mode: .answer)
        check("in Just answer a list of actions is refused, like every action",
              done && world.events.isEmpty && harness.lastAssistantText == "RESULT " + (AssistMode.answer.refusal(for: .doActions) ?? "?"),
              otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Wait a moment", [["tool": "do_actions", "args": ["actions": [["action": "wait", "seconds": 0.2]]],
                                                      "echo": true]], mode: .answer)
        check("a list of nothing but waits goes by the rules for a wait", done && (harness.lastAssistantText ?? "").hasPrefix("RESULT Waited. "),
              otherwise: harness.lastAssistantText ?? "")
        done = await turn(harness, "Remember my tea", [["tool": "remember", "args": ["text": "Drinks green tea"], "echo": true]],
                          mode: .answer)
        check("while what Claude remembers works in every mode", done && state.memory.items.contains { $0.text == "Drinks green tea" },
              otherwise: harness.lastAssistantText ?? "")
    }

    // MARK: One sound at a time

    private func testOneSoundAtATime(_ harness: TestHarness, _ world: TogetherWorld) async {
        let state = harness.state
        let panel = harness.panel
        let speech = state.speech
        let poster = RecordingPoster()
        let posterBefore = state.notifier.poster
        let visibilityBefore = state.notifier.chatVisibility
        let notifiedBefore = state.notifier.isOn
        let timingsBefore = state.pressOnceTimings
        let pressOnceBefore = state.pressOnceToTalk
        let opensBarBefore = state.opensBarWhileTalking
        let doneSoundBefore = state.playsDoneSound
        let approvalSoundBefore = state.playsApprovalSound
        state.notifier.poster = poster
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        state.setNotifiesWhenDone(true)
        _ = await waitUntil(2) { state.notifier.permission == .allowed }
        state.setPressOnceToTalk(false)    // held down to talk
        state.setOpensBarWhileTalking(false)
        state.setPlaysListeningSounds(true)
        state.pressOnceTimings = ListeningTimings(firstWords: 1.4, longestWithoutWords: 3, quiet: 1.0, longest: 20, hearsSound: true)
        defer {
            state.cancelVoice()
            state.setKeepsListeningAfterReplies(false)
            state.setPlaysListeningSounds(true)
            state.setPlaysDoneSound(doneSoundBefore)
            state.setPlaysApprovalSound(approvalSoundBefore)
            state.setPressOnceToTalk(pressOnceBefore)
            state.setOpensBarWhileTalking(opensBarBefore)
            state.pressOnceTimings = timingsBefore
            state.setNotifiesWhenDone(notifiedBefore)
            state.notifier.chatVisibility = visibilityBefore
            state.notifier.poster = posterBefore
            state.showPanel(focus: false)
        }

        /// Holds the shortcut with the chat closed, says `words`, lets go. The reply comes a moment later.
        func askAloud(_ words: String, _ reply: JSONValue) async -> Bool {
            let before = harness.received.count
            state.hidePanel()
            state.hotKeyDown()
            let listening = await waitUntil(2) { state.voiceState == .listening }
            speech.rehearse(hearing: TestHarness.request(words, [["sleep": 1], reply]))
            state.hotKeyUp()
            speech.rehearse(hearing: nil, isFinal: true)
            let sent = await waitUntil(6) { harness.received.count > before && state.phase == .working }
            // Listening has sounds of its own; from here on only the end of the request counts.
            world.alerts = []
            world.listening = []
            let answered = await waitUntil(8) { state.phase == .idle }
            return listening && sent && answered
        }
        /// The notifications posted since `count`, once they are in.
        func posted(since count: Int) async -> [DoneNotice] {
            _ = await waitUntil(2) { poster.posted.count > count }
            await snooze(0.3)
            return Array(poster.posted.dropFirst(count).map(\.notice))
        }
        func listensOn() async -> Bool { await waitUntil(3) { state.voiceSource == .followUp && state.voiceState == .listening } }
        func heard(_ notices: [DoneNotice]) -> String {
            "alerts \(world.alerts.map(\.rawValue)), listening \(world.listening.map(\.rawValue)), "
                + "notifications \(notices.map { "\($0.title) \($0.playsSound ? "with" : "without") sound" })"
        }
        func stopListening() async {
            state.cancelVoice()
            _ = await waitUntil(2) { state.voiceState == .off }
            await snooze(0.2)
        }

        // Listening on after a spoken reply, with the done sound on: only the sound that says it listens.
        state.setKeepsListeningAfterReplies(true)
        state.setPlaysDoneSound(true)
        var count = poster.posted.count
        var asked = await askAloud("Tidy my desk, \(Self.togetherSecret)", ["say": "Your desk is tidy."])
        var listening = await listensOn()
        _ = await waitUntil(2) { world.listening.contains(.start) }
        var notices = await posted(since: count)
        check("after a spoken reply: listening on, the done sound and a notification, yet one sound only, listening's",
              asked && listening && world.listening == [.start] && world.alerts.isEmpty
                  && notices.count == 1 && notices.first?.title == "Done" && notices.first?.playsSound == false,
              otherwise: heard(notices))
        let spokenEntry = state.history.entries.first
        check("the history keeps that it was spoken", spokenEntry?.spoken == true && spokenEntry?.attachments == 0,
              otherwise: String(describing: spokenEntry))
        await stopListening()

        // A reply that asks something, with the done sound off. The chat comes up for it, but can't be seen, say.
        state.setPlaysDoneSound(false)
        state.notifier.chatVisibility = { panel.isVisible ? .unseen : .closed }
        count = poster.posted.count
        asked = await askAloud("Tidy my folders", ["say": "I found two folders. Which one should I tidy?"])
        listening = await listensOn()
        _ = await waitUntil(2) { world.listening.contains(.start) }
        notices = await posted(since: count)
        check("a reply that asks something, listening on: the notification asks quietly",
              asked && listening && panel.isVisible && world.listening == [.start] && world.alerts.isEmpty
                  && notices.first?.kind == .needsAnswer && notices.allSatisfy { !$0.playsSound },
              otherwise: heard(notices))
        await stopListening()
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }

        // Listening on without its sound: the done sound alone.
        state.setPlaysListeningSounds(false)
        state.setPlaysDoneSound(true)
        count = poster.posted.count
        asked = await askAloud("Tidy my downloads", ["say": "Your downloads are tidy."])
        listening = await listensOn()
        notices = await posted(since: count)
        check("listening on without its sound: the done sound alone",
              asked && listening && world.alerts == [.done] && world.listening.isEmpty && notices.allSatisfy { !$0.playsSound },
              otherwise: heard(notices))
        await stopListening()
        state.setPlaysListeningSounds(true)

        // Not listening on.
        state.setKeepsListeningAfterReplies(false)
        count = poster.posted.count
        asked = await askAloud("Tidy my photos", ["say": "Your photos are tidy."])
        notices = await posted(since: count)
        check("without listening on: the done sound, and the notification comes quietly",
              asked && state.voiceState == .off && world.alerts == [.done] && world.listening.isEmpty
                  && notices.count == 1 && notices.first?.playsSound == false,
              otherwise: heard(notices))
        state.setPlaysDoneSound(false)
        count = poster.posted.count
        asked = await askAloud("Tidy my music", ["say": "Your music is tidy."])
        notices = await posted(since: count)
        check("and with the done sound off, the notification's own sound",
              asked && world.alerts.isEmpty && world.listening.isEmpty && notices.count == 1 && notices.first?.playsSound == true,
              otherwise: heard(notices))

        // Said aloud while the chat shows something attached: it goes with the request, as with typed words.
        var list = Attachment(kind: .textFile, name: "\(Self.togetherSecret)-list.txt")
        list.text = "Shopping: eggs, milk."
        list.path = "/Users/nobody/\(Self.togetherSecret)-list.txt"
        list.byteCount = 21
        state.showPanel(focus: false)
        state.tray.add(list)
        let beforeAloud = harness.received.count
        state.hotKeyDown()
        let listeningWithChat = await waitUntil(2) { state.voiceState == .listening }
        speech.rehearse(hearing: "What is this?")
        state.hotKeyUp()
        speech.rehearse(hearing: nil, isFinal: true)
        let sentWithChat = await waitUntil(6) { harness.received.count > beforeAloud }
        _ = await waitUntil(8) { state.phase == .idle }
        let aloud = harness.received.last ?? ""
        let aloudEntry = state.history.entries.first
        check("said aloud while the chat shows something attached, it goes with the request, and the history keeps both facts",
              listeningWithChat && sentWithChat && aloud.contains("What is this?") && aloud.contains("Shopping: eggs, milk.")
                  && state.tray.isEmpty && aloudEntry?.spoken == true && aloudEntry?.attachments == 1,
              otherwise: "\(String(aloud.prefix(300))) / \(String(describing: aloudEntry))")
        state.tray.clear()

        // Claude asks for the user's OK: the chat comes up for it, with its sound. While the chat
        // can't be seen, such as on another desktop, a notification says so too, without a sound of its own.
        state.setPlaysApprovalSound(true)
        world.alerts = []
        count = poster.posted.count
        state.hidePanel()
        state.notifier.chatVisibility = { .closed }
        let sent = state.sendWithChatClosed(TestHarness.request("Ask me", [
            ["tool": "request_approval", "args": ["action": "Delete the old files"]], ["say": "Deleted."],
        ]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        let alertsWhileAsking = world.alerts
        let noticesWhileAsking = await posted(since: count)
        state.answerApproval(true, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        check("Claude asking for the user's OK: its sound, once, and its notification comes quietly",
              sent && alertsWhileAsking == [.approval] && noticesWhileAsking.count == 1 && noticesWhileAsking.allSatisfy { !$0.playsSound },
              otherwise: "alerts \(alertsWhileAsking.map(\.rawValue)), \(noticesWhileAsking.map(\.title))")
    }

    // MARK: The menu bar menu

    private func testMenuOrder(_ harness: TestHarness) {
        let state = harness.state
        let menus = MenuController(app: state)
        func titles(includesShow: Bool) -> [String] {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu, includesShow: includesShow)
            return menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        }
        let main = titles(includesShow: true)
        let talk = state.pressOnceTalks ? ["Talk to Wingsuit"] : []
        let rest = ["Ask About an Area…", "New Conversation", "—", "Saved Requests", "Teach Wingsuit…", "History…", "—",
                    "Model", "Settings…", "Check for Updates…", "Setup Checklist…", "—", "Wingsuit \(AppState.version)", "Quit Wingsuit"]
        check("the menu bar menu: ways to ask, then requests from before, then how Wingsuit works",
              main == ["Show Wingsuit"] + talk + rest, otherwise: main.joined(separator: " | "))
        let fromBar = titles(includesShow: false)
        check("and the menu opened from the chat bar, the same without Show Wingsuit", fromBar == rest,
              otherwise: fromBar.joined(separator: " | "))
        // How much of the plan is used, once that is known.
        state.planUsage.setForPreview(PlanUsage(meters: [PlanUsage.Meter(kind: "weekly_all", span: .week, percent: 23, fraction: 0.23)]))
        let withPlan = titles(includesShow: false)
        state.planUsage.setForPreview(nil)
        check("with how much of the plan is used right under Model, once that is known",
              withPlan == rest.flatMap { $0 == "Model" ? [$0, "23% of this week used"] : [$0] }, otherwise: withPlan.joined(separator: " | "))
    }

    // MARK: The log

    private func testNothingPersonalInTheLog() {
        guard !Log.isDebug else {
            info("the log holds nothing the user said, typed, attached or keeps", "not looked at: debug logging is on")
            return
        }
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let personal = [Self.togetherSecret, "Qx Vault", "blue bowl", "green tea", "Bonjour", "Tidy my", "Shopping",
                        "Delete the old files", "where my name goes"]
        let found = personal.filter { log.contains($0) }
        check("the log holds nothing the user said, typed, attached, saved or keeps, nor which apps are off limits",
              !log.isEmpty && found.isEmpty, otherwise: "\(log.count) characters; found \(found.count) of them")
    }
}

/// The screen as this group shows it: an off-limits vault on the left half, Notes on the right,
/// and whatever of Wingsuit's own windows a test puts in front. It records what Claude's clicks
/// and keys would have done, and the sounds Wingsuit would have played.
@MainActor
private final class TogetherWorld {
    let vault = AppIdentity(bundleID: "test.wingsuit.together.qxvault", name: "Qx Vault")
    let notes = AppIdentity(bundleID: "com.apple.Notes", name: "Notes")
    let picture: CGImage
    let vaultFrame: CGRect
    let mapping: ScreenMapping
    var events: [CGEventType] = []
    var alerts: [AlertSound] = []
    var listening: [ListeningSound] = []
    /// A window of this app has the keyboard, though another app is in front.
    var keysTo: AppIdentity?
    /// Wingsuit's own windows on the screen, front to back.
    var ownWindows: [WindowFacts] = []

    init(picture: CGImage) {
        self.picture = picture
        let bounds = Displays.bounds(CGMainDisplayID())
        vaultFrame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width / 2, height: bounds.height)
        mapping = ScreenMapping(imageWidth: picture.width, imageHeight: picture.height,
                                displayX: Double(bounds.minX), displayY: Double(bounds.minY),
                                displayWidth: Double(bounds.width), displayHeight: Double(bounds.height))
    }

    var clicks: Int { events.filter { $0 == .leftMouseDown }.count }
    var keys: Int { events.filter { $0 == .keyDown }.count }

    /// Spots in the practice picture, as Claude gives them.
    var inVault: JSONValue { ["x": .int(picture.width / 10), "y": .int(picture.height / 2)] }
    var beside: JSONValue { ["x": .int(picture.width * 9 / 10), "y": .int(picture.height / 2)] }
    var besideLower: JSONValue { ["x": .int(picture.width * 9 / 10), "y": .int(picture.height * 3 / 4)] }

    func onScreen(_ spot: JSONValue) -> CGPoint {
        let point = mapping.screenPoint(imageX: Double(spot["x"]?.intValue ?? 0), imageY: Double(spot["y"]?.intValue ?? 0))
        return CGPoint(x: point.x, y: point.y)
    }

    /// The windows a picture would be taken of: one of the vault's, and one of Wingsuit's.
    func windows(me: pid_t) -> [WindowFacts] {
        let bounds = Displays.bounds(CGMainDisplayID())
        return [
            WindowFacts(windowID: 9101, bundleID: vault.bundleID, appName: vault.name, processID: 4242, frame: vaultFrame, layer: 0),
            WindowFacts(windowID: 9102, bundleID: Bundle.main.bundleIdentifier, appName: "Wingsuit", processID: me,
                        frame: CGRect(x: bounds.midX, y: bounds.midY, width: 300, height: 200), layer: 0),
        ]
    }

    var lookup: AppLookup {
        AppLookup(
            appAtPoint: { [unowned self] point in vaultFrame.contains(point) ? vault : notes },
            frontmostApp: { [unowned self] in notes },
            keyboardApp: { [unowned self] in keysTo },
            namesOf: { [unowned self] in $0 == vault.bundleID ? [vault.name] : [] },
            appForURL: { _ in nil },
            isInstalled: { _ in false },
            name: { [unowned self] in $0 == vault.bundleID ? vault.name : nil },
            icon: { _ in nil },
            runningApps: { [unowned self] in [vault, notes] },
            anyRunning: { _ in true },
            chooseApp: { done in done(nil) },
            windowsInFront: { [unowned self] in ownWindows })
    }
}
