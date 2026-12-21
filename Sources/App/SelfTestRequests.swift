import AppKit

/// Requests made again (saved requests and Do Again), and the files the history and memory are kept in.
extension SelfTest {
    func testRequests() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        // Whatever the group before left going comes to an end first.
        await snooze(0.5)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty && state.phase == .idle }

        var informed: [String] = []
        var dialogs: [SavedRequestDraft] = []
        let formerUI = state.historyUI
        state.historyUI = HistoryUI(
            openHistory: {},
            editSavedRequest: { draft in
                dialogs.append(draft)
                return nil
            },
            askToTurnOffHistory: { _ in .cancel },
            confirmClearHistory: { _ in false },
            inform: { title, _ in informed.append(title) },
            copy: { _ in },
            openNotificationSettings: {},
            openSettings: {}
        )
        let formerMode = state.mode
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = practicePicture()
        var added: [UUID] = []
        defer {
            state.historyUI = formerUI
            state.router.capturer.pictureForTesting = formerPicture
            state.router.mappingForTesting = nil
            state.selectionReader.accessibilityForTesting = nil
            state.selectionReader.frontAppForTesting = nil
            state.setup.override?.canControl = true
            state.setup.refreshPermissions()
            for id in added { state.savedRequests.remove(id: id) }
            state.tray.clear()
            state.draft = ""
            state.mode = formerMode
            state.setHint(nil)
            state.dismissHighlights()
            state.showPanel(focus: false)
        }
        state.setKeepsHistory(true)
        state.history.clear()

        func save(_ name: String, _ text: String, _ mode: AssistMode) -> SavedRequest? {
            guard case .added(let saved) = state.savedRequests.add(name: name, text: text, mode: mode.rawValue) else { return nil }
            added.append(saved.id)
            return saved
        }

        await testSavedRequestModes(harness, save: save)
        await testDoingAgainWithAttachments(harness)
        await testDoingQuickActionsAgain(harness)
        await testRequestsMadeAgainLeaveTheTray(harness, save: save)
        await testSavingRequestsWithAttachments(harness, informed: { informed }, dialogs: { dialogs })
        await testRequestsWhileSetupIsUnfinished(harness, save: save)
        testHistoryFileCopies(harness)
        testMemoryFileProblems(harness)
        testHistoryWording()
    }

    // MARK: Saved requests run in their mode, that request only

    private func testSavedRequestModes(_ harness: TestHarness, save: (String, String, AssistMode) -> SavedRequest?) async {
        let state = harness.state
        state.mode = .answer
        state.hidePanel()
        let tidy = save("Tidy", TestHarness.request("Tidy the desk", [["say": "Tidied."]]), .act)
        var before = harness.received.count
        let sent = tidy.map { state.runSavedRequest($0) } ?? false
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("a saved request runs in its own mode, while the mode chosen stays as it was",
              sent && (harness.received.last ?? "").hasPrefix("[mode: do]") && state.mode == .answer
                  && state.history.entries.first?.mode == "act",
              otherwise: "mode \(state.mode); \(String((harness.received.last ?? "").prefix(40)))")
        before = harness.received.count
        state.showPanel(focus: false)
        state.draft = TestHarness.request("And the next one", [["say": "Answered."]])
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("and the next request goes in the mode chosen", (harness.received.last ?? "").hasPrefix("[mode: answer]"),
              otherwise: String((harness.received.last ?? "").prefix(40)))

        // A saved Show me how, run while Do it for me is chosen: still a guided task, step after step.
        state.mode = .act
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        let guided = save("Guide me", TestHarness.request("Show me the way", [
            ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]],
            ["say": "Click Here."], ["then": [[["say": "That was it."]]]],
        ]), .guide)
        before = harness.received.count
        let guidedSent = guided.map { state.runSavedRequest($0) } ?? false
        _ = await waitUntil(10) { state.phase == .idle && state.hasHighlights }
        check("a saved Show me how request shows its step, and offers the next, in Show me how only for it",
              guidedSent && (harness.received.last ?? "").hasPrefix("[mode: show]") && state.offersNextStep && state.mode == .act,
              otherwise: "next step \(state.offersNextStep), mode \(state.mode); \(harness.summary())")
        state.userClicked(atOverlayPoint: CGPoint(x: 400, y: 300))
        let followed = await waitUntil(10) { state.phase == .idle && harness.lastAssistantText == "That was it." }
        check("the step done, the next comes in Show me how, and the mode chosen stays",
              followed && harness.received.count == before + 2 && (harness.received.last ?? "").hasPrefix("[mode: show]")
                  && state.mode == .act,
              otherwise: harness.summary())
        state.dismissHighlights()

        // Picking another mode still ends a guided task.
        _ = await turn(harness, "Again, guided", [["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]],
                                                  ["say": "Click it."]], mode: .guide)
        let offered = state.offersNextStep
        state.mode = .answer
        check("picking another mode ends the guided task, as before", offered && !state.offersNextStep,
              otherwise: "offered \(offered); \(harness.summary())")
        state.router.mappingForTesting = nil
        state.dismissHighlights()
        state.mode = .act
    }

    // MARK: Do Again, for a request that had attachments

    private func testDoingAgainWithAttachments(_ harness: TestHarness) async {
        let state = harness.state
        state.history.clear()
        state.startNewConversation()
        state.mode = .act
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        var selection = Attachment(kind: .selection)
        selection.text = "Some words the user selected"
        state.tray.clear()
        _ = state.tray.add(selection)
        let words = TestHarness.request("Is this right?", [["say": "It is."]])
        state.draft = words
        var before = harness.received.count
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        let entry = state.history.entries.first
        check("the history keeps what kinds of things went with a request, never what they were",
              entry?.attached == AttachedKinds(selections: 1) && entry?.attachments == 1 && entry?.origin == .user
                  && !(String(data: (try? Data(contentsOf: AppPaths.historyFile)) ?? Data(), encoding: .utf8) ?? "").contains("selected"),
              otherwise: "\(String(describing: entry?.attached)) \(String(describing: entry?.origin))")
        guard let entry else { return }

        // Done again in another mode than the one chosen now.
        state.mode = .answer
        state.setHint(nil)
        before = harness.received.count
        let waits = state.doAgain(entry)
        await snooze(0.6)
        let hint = RedoWording.attachAgain(AttachedKinds(selections: 1), count: 1, selectionShortcut: state.selectionHotKey?.title)
        check("Do Again doesn’t send a request without what went with it: its words wait in the chat",
              waits && harness.received.count == before && state.draft == words && state.phase == .idle && harness.panel.isVisible,
              otherwise: "sent \(harness.received.count - before); draft \(state.draft.prefix(30))")
        check("and the chat says what to attach or select again", state.hint?.text == hint && hint.contains("Select the text again"),
              otherwise: state.hint?.text ?? "no hint")
        check("the chat’s mode switch shows the request’s mode, for it only", state.chatMode == .act && state.mode == .answer)

        _ = state.tray.add(selection)
        before = harness.received.count
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        let request = harness.receivedBlocks.last?.last?["text"]?.stringValue ?? ""
        check("sent once it is attached again, in the request’s mode, with it",
              request.hasPrefix("[mode: do]") && request.contains("Is this right?") && harness.receivedBlocks.last?.count == 2,
              otherwise: String(request.prefix(40)))
        check("and the next request goes in the mode chosen", state.mode == .answer && state.chatMode == .answer)

        // What the user is writing stays.
        state.draft = "My own words"
        state.setHint(nil)
        before = harness.received.count
        let tookField = state.doAgain(entry)
        await snooze(0.4)
        check("Do Again leaves the user’s own words in the text field, and says so",
              !tookField && state.draft == "My own words" && state.hint?.text == AppState.fieldInUseHint
                  && state.chatMode == .answer && harness.received.count == before,
              otherwise: state.hint?.text ?? "no hint")
        state.draft = ""

        // Attachments sent on their own: no words wait, only what to attach.
        let alone = HistoryEntry(date: Date(), text: "Have a look at what I attached.", mode: "act", attachments: 2,
                                 origin: .attachmentsAlone, attached: AttachedKinds(files: 1, pictures: 1))
        state.setHint(nil)
        let aloneWaits = state.doAgain(alone)
        await snooze(0.4)
        check("for attachments sent on their own, the text field stays empty, and the chat says what to attach",
              aloneWaits && state.draft.isEmpty && state.hint?.text == "Wingsuit doesn’t keep attachments. Attach the file and the picture again, then press Return."
                  && state.chatMode == .act && harness.received.count == before,
              otherwise: state.hint?.text ?? "no hint")
        state.mode = .act
        state.setHint(nil)
    }

    // MARK: Do Again, for the buttons for selected text

    private func testDoingQuickActionsAgain(_ harness: TestHarness) async {
        let state = harness.state
        state.mode = .act
        state.tray.clear()
        state.selectionReader.frontAppForTesting = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.selectionReader.accessibilityForTesting = { .text("The quick brown fox") }
        state.askAboutSelection()
        _ = await waitUntil(3) { state.tray.hasSelection }
        var before = harness.received.count
        state.runQuickAction(.explain)
        _ = await waitUntil(15) { state.phase == .idle && harness.received.count > before }
        state.selectionReader.accessibilityForTesting = nil
        state.selectionReader.frontAppForTesting = nil
        let explained = state.history.entries.first
        check("the history knows a request made with a button for selected text",
              explained?.origin == .quickAction(.explain) && explained?.attached == AttachedKinds(selections: 1)
                  && explained?.canBeSaved == false,
              otherwise: "\(String(describing: explained?.origin))")

        // Kept before the history said where the words came from.
        let older = #"{"version": 1, "entries": [{"text": "Rewrite the selected text in TextEdit.", "date": 800000000, "mode": "act", "attachments": 1}]}"#
        let olderRewrite = HistoryLog.decoded(from: Data(older.utf8))?.entries.first
        for entry in [explained, olderRewrite].compactMap({ $0 }) {
            guard case .quickAction(let action) = entry.origin else {
                check("an older entry’s Rewrite is known by its words", false, otherwise: "\(entry.origin)")
                continue
            }
            state.draft = ""
            state.setHint(nil)
            before = harness.received.count
            let waits = state.doAgain(entry)
            await snooze(0.6)
            check("Do Again for \(action.title) sends nothing blind, and says to select the text and press the shortcut again",
                  waits && harness.received.count == before && state.draft.isEmpty && state.phase == .idle
                      && state.hint?.text == RedoWording.useButtonAgain(action, selectionShortcut: state.selectionHotKey?.title)
                      && (state.hint?.text.contains("Select it again") ?? false),
                  otherwise: "sent \(harness.received.count - before); \(state.hint?.text ?? "no hint")")
        }
        state.setHint(nil)

        // A saved request whose words are a button's, saved before such requests couldn't be.
        let rewrite = SavedRequest(name: "Rewrite", text: "Rewrite the selected text in Mail.", mode: "act")
        state.hidePanel()
        before = harness.received.count
        let waits = state.runSavedRequest(rewrite)
        await snooze(0.6)
        check("a saved request with Rewrite’s words isn’t sent without the text: the chat says what to do",
              waits && harness.received.count == before && harness.panel.isVisible
                  && state.hint?.text == RedoWording.useButtonAgain(.rewrite, selectionShortcut: state.selectionHotKey?.title),
              otherwise: state.hint?.text ?? "no hint")
        state.setHint(nil)
    }

    // MARK: What is attached in the chat meanwhile stays

    private func testRequestsMadeAgainLeaveTheTray(_ harness: TestHarness, save: (String, String, AssistMode) -> SavedRequest?) async {
        let state = harness.state
        state.mode = .act
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        var chip = Attachment(kind: .selection)
        chip.text = "For something else"
        state.tray.clear()
        _ = state.tray.add(chip)

        let plain = HistoryEntry(date: Date(), text: TestHarness.request("Plain again", [["say": "Again."]]), mode: "act")
        var before = harness.received.count
        let sent = state.doAgain(plain)
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("Do Again leaves what is attached in the chat for something else",
              sent && state.tray.chips.count == 1 && harness.receivedBlocks.last?.count == 1,
              otherwise: "chips \(state.tray.chips.count); blocks \(harness.receivedBlocks.last?.count ?? 0)")

        let menu = save("From the menu", TestHarness.request("From the menu", [["say": "Done."]]), .act)
        before = harness.received.count
        let ran = menu.map { state.runSavedRequest($0) } ?? false
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("and so does a saved request run from the menu",
              ran && state.tray.chips.count == 1 && harness.receivedBlocks.last?.count == 1,
              otherwise: "chips \(state.tray.chips.count); blocks \(harness.receivedBlocks.last?.count ?? 0)")
        state.tray.clear()
    }

    // MARK: Save Request… is off for requests with attachments

    private func testSavingRequestsWithAttachments(_ harness: TestHarness, informed: () -> [String],
                                                   dialogs: () -> [SavedRequestDraft]) async {
        let state = harness.state
        state.mode = .act
        state.startNewConversation()
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        var chip = Attachment(kind: .selection)
        chip.text = "Words to check"
        state.tray.clear()
        _ = state.tray.add(chip)
        state.draft = TestHarness.request("Check these", [["say": "Checked."]])
        let before = harness.received.count
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        await snooze(0.5)
        let row = state.items.last { if case .user = $0.kind { return true } else { return false } }
        check("a request with attachments can’t be saved from the chat", row.map { !state.history.canSave(row: $0.id) } ?? false)

        let message = userMessages(in: harness.panel.window).first
        let chatMenu = message.flatMap { menuForRightClick(at: CGPoint(x: $0.midX, y: $0.midY), in: harness.panel.window) }
        let saveItem = chatMenu?.items.first { $0.title == "Save Request…" }
        check("its Save Request… is off, and the menu says why",
              saveItem?.isEnabled == false && chatMenu?.items.contains { $0.title == RedoWording.cantSaveShort } == true,
              otherwise: "\(chatMenu?.items.map { "\($0.title) \($0.isEnabled)" } ?? [])")

        let informedBefore = informed().count, dialogsBefore = dialogs().count
        if let row { state.saveRequestFromChat(rowID: row.id, text: "Check these") }
        if let entry = state.history.entries.first { state.saveHistoryEntry(entry) }
        check("should it be asked for anyway, it isn’t saved, and Wingsuit says why",
              dialogs().count == dialogsBefore && informed().suffix(from: informedBefore) == ["This request can’t be saved", "This request can’t be saved"],
              otherwise: "\(informed())")

        state.tray.clear()
        _ = await turn(harness, "Nothing attached", [["say": "Fine."]])
        let plainRow = state.items.last { if case .user = $0.kind { return true } else { return false } }
        check("one without attachments can still be saved", plainRow.map { state.history.canSave(row: $0.id) } ?? false)
    }

    // MARK: Waiting while setup is unfinished

    private func testRequestsWhileSetupIsUnfinished(_ harness: TestHarness, save: (String, String, AssistMode) -> SavedRequest?) async {
        let state = harness.state
        state.mode = .act
        state.draft = ""
        state.startNewConversation()
        let words = TestHarness.request("Answer me later", [["say": "Answered later."]])
        guard let saved = save("Later", words, .answer) else {
            check("a saved request can be added", false)
            return
        }
        state.setup.override?.canControl = false
        state.setup.refreshPermissions()
        let before = harness.received.count
        let sent = state.runSavedRequest(saved)
        await snooze(0.4)
        check("while setup is unfinished, a saved request’s words wait in the chat, in its mode",
              !sent && harness.received.count == before && state.draft == words && state.chatMode == .answer && state.mode == .act,
              otherwise: "draft \(state.draft.prefix(20)); chat mode \(state.chatMode)")

        // Cleared, as the user would before writing something else: the mode goes with the words.
        state.editDraft("")
        let clearedMode = state.chatMode
        state.editDraft("Something of my own")
        _ = state.runSavedRequest(saved)
        await snooze(0.3)
        check("words of the user’s own in the text field stay, and so does the mode",
              clearedMode == .act && state.draft == "Something of my own" && state.chatMode == .act,
              otherwise: "cleared \(clearedMode); \(state.draft.prefix(20)) in \(state.chatMode)")
        state.draft = ""
        _ = state.runSavedRequest(saved)
        state.setup.override?.canControl = true
        state.setup.refreshPermissions()
        state.finishSetup()
        _ = await waitUntil(3) { state.setup.isReady }
        state.submitDraft()
        _ = await waitUntil(10) { state.phase == .idle && harness.received.count > before }
        check("once setup is done, the words go in the saved request’s mode, and the chosen one stays",
              (harness.received.last ?? "").hasPrefix("[mode: answer]") && state.mode == .act && state.chatMode == .act,
              otherwise: String((harness.received.last ?? "").prefix(40)))

        _ = state.putInTextField("Waiting", mode: .guide)
        state.mode = .answer
        check("picking a mode is a choice for the words waiting in the chat too", state.chatMode == .answer)
        state.draft = ""
        state.mode = .act
    }

    // MARK: The history file

    private func testHistoryFileCopies(_ harness: TestHarness) {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("requests-history", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("history.json")
        func history() -> RequestHistory {
            let made = RequestHistory(defaults: harness.defaults, file: { file })
            made.loadIfNeeded()
            return made
        }
        func copies() -> [(text: String, reason: KeptCopies.Reason)] {
            FileKeeping.copies(of: file).map { (String(data: (try? Data(contentsOf: $0.url)) ?? Data(), encoding: .utf8) ?? "", $0.reason) }
        }
        func onDisk() -> String { String(data: (try? Data(contentsOf: file)) ?? Data(), encoding: .utf8) ?? "" }

        // Two damaged files, one after the other: both are kept.
        let first = "{\"version\":1,\"entries\":[{\"broken first"
        let second = "{\"version\":1,\"entries\":[{\"broken second"
        try? Data(first.utf8).write(to: file)
        _ = history()
        try? Data(second.utf8).write(to: file)
        let afterSecond = history()
        afterSecond.requestBegan("After both", mode: .act, model: "Sonnet 5.5", rowID: nil)
        afterSecond.requestEnded(.done, reply: "Fine")
        check("a second damaged history file is set aside next to the first, which is kept",
              Set(copies().map(\.text)) == [first, second] && copies().allSatisfy { $0.reason == .unreadable }
                  && history().entries.map(\.text) == ["After both"] && afterSecond.hasKeptCopies,
              otherwise: "\(copies().map(\.text))")

        // One that can't even be set aside is never written over.
        let locked = root.appendingPathComponent("requests-history-locked", isDirectory: true)
        try? manager.createDirectory(at: locked, withIntermediateDirectories: true)
        let lockedFile = locked.appendingPathComponent("history.json")
        try? Data(first.utf8).write(to: lockedFile)
        try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        let stuck = RequestHistory(defaults: harness.defaults, file: { lockedFile })
        stuck.requestBegan("Kept in memory", mode: .act, model: "Sonnet 5.5", rowID: nil)
        stuck.requestEnded(.done, reply: "Fine")
        let untouched = (try? String(contentsOf: lockedFile, encoding: .utf8)) == first
        try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        check("a damaged history file that can’t be set aside is left as it is, not written over",
              untouched && stuck.entries.map(\.text) == ["Kept in memory"])

        // Partly damaged: what can't be read is kept in a copy before the file is written again.
        let partly = """
        {"version":1,"entries":[{"text":"Readable","date":800000000,"mode":"act"},{"date":"not a date"}]}
        """
        try? Data(partly.utf8).write(to: file)
        let beforeCopies = copies().count
        let fromPartly = history()
        check("of a history file partly damaged, what can be read is read, and the file is left alone until it changes",
              fromPartly.entries.map(\.text) == ["Readable"] && onDisk() == partly && copies().count == beforeCopies)
        fromPartly.requestBegan("Newest", mode: .act, model: "Sonnet 5.5", rowID: nil)
        fromPartly.requestEnded(.done, reply: "Fine")
        check("then a copy of it is kept, as it was",
              copies().count == beforeCopies + 1 && copies().contains { $0.text == partly && $0.reason == .unreadable }
                  && history().entries.map(\.text) == ["Newest", "Readable"])

        // Written by a later version, with what this one doesn't know of.
        let newer = """
        {"version":2,"entries":[{"text":"From later","date":800000000,"mode":"act","pinned":true}]}
        """
        try? Data(newer.utf8).write(to: file)
        let fromNewer = history()
        fromNewer.requestBegan("From now", mode: .act, model: "Sonnet 5.5", rowID: nil)
        fromNewer.requestEnded(.done, reply: "Fine")
        check("a history file from a later version is copied before it is first written over",
              copies().contains { $0.text == newer && $0.reason == .newerVersion }
                  && history().entries.map(\.text) == ["From now", "From later"],
              otherwise: "\(copies().map(\.reason))")
        let secondSave = copies().count
        fromNewer.requestBegan("And again", mode: .act, model: "Sonnet 5.5", rowID: nil)
        fromNewer.requestEnded(.done, reply: "Fine")
        check("once only", copies().count == secondSave)

        // An earlier test version's name for it counts too.
        try? Data(first.utf8).write(to: folder.appendingPathComponent("history (unreadable).json"))
        let clearing = history()
        let hadCopies = clearing.hasKeptCopies
        clearing.clear()
        check("Clear History deletes the copies too, and only them",
              hadCopies && !clearing.hasKeptCopies && FileKeeping.copies(of: file).isEmpty && !manager.fileExists(atPath: file.path)
                  && ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty,
              otherwise: "\((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])")
        try? manager.removeItem(at: folder)
        try? manager.removeItem(at: locked)
    }

    // MARK: The memory file

    private func testMemoryFileProblems(_ harness: TestHarness) {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("requests-memory", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("memory.json")
        let suiteName = defaultsSuite + "-requests-memory"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("memory files can be tried on their own settings", false)
            return
        }
        defer {
            suite.removePersistentDomain(forName: suiteName)
            try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? manager.removeItem(at: folder)
        }
        func copies() -> [KeptCopies.Reason] { FileKeeping.copies(of: file).map(\.reason) }
        func setPermissions(_ permissions: Int) {
            try? manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        }
        let good = #"{"version": 1, "nextNumber": 2, "items": [{"id": "m1", "text": "Likes tea", "source": "user", "created": "2027-01-15T08:00:00Z", "updated": "2027-01-15T08:00:00Z"}]}"#

        // Can't be opened for now: left as it is, and memory is off meanwhile.
        try? Data(good.utf8).write(to: file)
        setPermissions(0o000)
        let locked = MemoryStore(file: file, defaults: suite)
        var notices: [String] = []
        locked.onNotice = { notices.append($0) }
        let refused = locked.add("Something new")
        locked.reloadIfUnavailable()
        setPermissions(0o600)
        check("a memory file that can’t be opened is left where it is, not set aside, and nothing is written over it",
              locked.isUnavailable && manager.fileExists(atPath: file.path) && copies().isEmpty
                  && (try? String(contentsOf: file, encoding: .utf8)) == good && refused == MemoryStore.unavailableReason,
              otherwise: "unavailable \(locked.isUnavailable); copies \(copies())")
        check("meanwhile Claude is told memory is off, and the user is told why, once",
              locked.forClaude == .off && notices == [MemoryStore.unavailableNotice], otherwise: "\(notices)")
        locked.reloadIfUnavailable()
        check("once it can be opened, memory is back", !locked.isUnavailable && locked.items.map(\.text) == ["Likes tea"]
              && locked.forClaude != .off && notices.count == 1)

        // In the app: the chat says so, Claude's tools say so, and the message tells Claude memory is off.
        setPermissions(0o000)
        let app = AppState(defaults: suite, memoryFile: file)
        app.connectMemoryAndOffLimits()
        let line = app.items.contains { $0.kind == .memory(MemoryStore.unavailableNotice) }
        let tool = app.carryOutMemory(.remember(text: "Lives in Lyon", id: nil))
        let message = app.messageWithNotes("Hello")
        setPermissions(0o600)
        check("in the app, the chat says once that memory can’t be opened; Claude is told memory is off, and its tools say why",
              line && tool == .failure(MemoryReplies.unavailable) && message.text.contains("[memory: off]")
                  && (try? String(contentsOf: file, encoding: .utf8)) == good,
              otherwise: "\(app.items.map(\.kind)); \(message.text.prefix(80))")

        // Damaged, and set aside: the user is told, and Forget Everything deletes the copy.
        try? Data("{ not memory".utf8).write(to: file)
        let damaged = MemoryStore(file: file, defaults: suite)
        notices = []
        damaged.onNotice = { notices.append($0) }
        check("a damaged memory file is set aside, the user is told once, and Forget Everything is offered for the copy",
              copies() == [.unreadable] && damaged.items.isEmpty && notices == [MemoryStore.setAsideNotice]
                  && damaged.hasAnythingToForget && damaged.keptCopies == [.unreadable],
              otherwise: "\(copies()); \(notices)")
        try? Data("{ not memory either".utf8).write(to: file)
        _ = MemoryStore(file: file, defaults: suite)
        check("a second one is kept next to the first", copies() == [.unreadable, .unreadable])
        damaged.forgetEverything()
        check("Forget Everything deletes the copies of earlier memory files too",
              copies().isEmpty && damaged.keptCopies.isEmpty && !damaged.hasAnythingToForget)

        // Written by a later version: copied before it is first written over.
        let newer = #"{"version": 2, "nextNumber": 2, "items": [{"id": "m1", "text": "Likes tea", "source": "user", "created": "2027-01-15T08:00:00Z", "updated": "2027-01-15T08:00:00Z", "pinned": true}]}"#
        try? Data(newer.utf8).write(to: file)
        let later = MemoryStore(file: file, defaults: suite)
        let untouched = copies().isEmpty && (try? String(contentsOf: file, encoding: .utf8)) == newer
        later.add("Works late")
        let kept = FileKeeping.copies(of: file).first.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
        check("a memory file from a later version is read, and copied before it is first written over",
              untouched && later.items.count == 2 && copies() == [.newerVersion] && kept == newer
                  && MemoryStore(file: file, defaults: suite).items.map(\.text) == ["Likes tea", "Works late"],
              otherwise: "\(copies())")
        later.add("Walks to work")
        check("once only", copies() == [.newerVersion])

        // Forget Everything while the file can't be opened: everything goes.
        setPermissions(0o000)
        let forgetting = MemoryStore(file: file, defaults: suite)
        let wasUnavailable = forgetting.isUnavailable
        forgetting.forgetEverything()
        setPermissions(0o600)
        check("Forget Everything deletes even a memory file that can’t be opened, and its copies",
              wasUnavailable && !forgetting.isUnavailable && copies().isEmpty
                  && MemoryStore(file: file, defaults: suite).items.isEmpty)

        // Can't be set aside: left as it is.
        try? Data("{ damaged".utf8).write(to: file)
        try? manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let stuck = MemoryStore(file: file, defaults: suite)
        let refusedStuck = stuck.add("Anything")
        try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        check("a damaged memory file that can’t be set aside is left as it is, and nothing is saved over it",
              stuck.isUnavailable && refusedStuck != nil && (try? String(contentsOf: file, encoding: .utf8)) == "{ damaged")
    }

    // MARK: Words

    private func testHistoryWording() {
        let alert = HistoryDialogs.makeTurnOffHistoryAlert(3)
        check("turning off history: both buttons turn it off, as the title says, and Return keeps the requests",
              alert.messageText == "Turn off history?" && alert.buttons.map(\.title) == ["Turn Off and Keep", "Turn Off and Delete", "Cancel"]
                  && alert.buttons.first?.keyEquivalent == "\r" && alert.buttons[1].hasDestructiveAction
                  && alert.informativeText.contains("keep the 3 requests"),
              otherwise: "\(alert.buttons.map(\.title)); \(alert.informativeText)")
        check("for one request, the question says so",
              HistoryDialogs.makeTurnOffHistoryAlert(1).informativeText.contains("keep the request it has kept, or delete it?"))
        let clearing = HistoryDialogs.makeClearHistoryAlert(4, alsoCopies: true)
        let onlyCopy = HistoryDialogs.makeClearHistoryAlert(0, alsoCopies: true)
        check("clearing the history says a copy of an earlier file goes too, and with only the copy left, that it goes",
              clearing.informativeText.contains("all 4 requests in your history, and the copy")
                  && onlyCopy.informativeText.hasPrefix("This deletes the copy") && onlyCopy.buttons.first?.title == "Delete"
                  && onlyCopy.buttons.first?.hasDestructiveAction == true,
              otherwise: "\(clearing.informativeText) / \(onlyCopy.informativeText)")
        let edit = HistoryDialogs.makeSavedRequestAlert(SavedRequestDraft(purpose: .edit, name: "Tidy", text: "Tidy my desk", mode: .act)).0
        check("the edit dialog says what the name and the request are for",
              edit.informativeText == "The name is what you see in the menu and the chat. The request is what Claude is asked.",
              otherwise: edit.informativeText)

        // The outcome words in History, in light mode: at least 4.5 : 1, also on a selected row and on the badge's tint.
        func luminance(_ color: NSColor) -> Double {
            guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ value: CGFloat) -> Double {
                let value = Double(value)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
        }
        func contrast(_ one: NSColor, _ other: NSColor) -> Double {
            let (a, b) = (luminance(one), luminance(other))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        func grey(_ value: CGFloat) -> NSColor { NSColor(srgbRed: value / 255, green: value / 255, blue: value / 255, alpha: 1) }
        var lowest = Double.infinity
        for color in [OutcomeStyle.lightGreen, OutcomeStyle.lightOrange, OutcomeStyle.lightRed] {
            for background in [grey(255), grey(227), grey(236)] {
                lowest = min(lowest, contrast(color, background))
                if background != grey(227), let tint = background.blended(withFraction: 0.13, of: color) {
                    lowest = min(lowest, contrast(color, tint))
                }
            }
        }
        check("History’s outcome words can be read in light mode", lowest >= 4.5, otherwise: String(format: "%.2f : 1", lowest))
    }
}
