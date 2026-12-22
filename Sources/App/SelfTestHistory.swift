import AppKit

/// Stands in for the Mac's notifications: records what would have been posted.
@MainActor
final class RecordingPoster: NotificationPosting {
    var permissionNow: NotificationPermission = .allowed
    /// What comes back when Wingsuit asks: the user's answer, `.notAsked` if they closed the
    /// question, or `.unavailable` if macOS couldn't ask.
    var answerWhenAsked: NotificationPermission = .allowed
    /// The question stays on screen until `answerQuestion()`, as it does until the user answers.
    var holdsQuestion = false
    private var waitingForAnswer: [CheckedContinuation<Void, Never>] = []
    private(set) var timesAsked = 0
    private(set) var posted: [(notice: DoneNotice, id: String)] = []
    private(set) var postedAtQuit: [(notice: DoneNotice, id: String)] = []
    private(set) var scheduled: [TimedNotice] = []
    private(set) var withdrawn: [String] = []
    private(set) var timesWithdrawnAll = 0

    var isAsking: Bool { !waitingForAnswer.isEmpty }

    func permission() async -> NotificationPermission { permissionNow }

    func askPermission() async -> NotificationPermission {
        timesAsked += 1
        if holdsQuestion { await withCheckedContinuation { waitingForAnswer.append($0) } }
        // As macOS does: only an answer is remembered.
        if answerWhenAsked == .allowed || answerWhenAsked == .denied { permissionNow = answerWhenAsked }
        return answerWhenAsked
    }

    func answerQuestion() {
        holdsQuestion = false
        let waiting = waitingForAnswer
        waitingForAnswer = []
        for question in waiting { question.resume() }
    }

    func post(_ notice: DoneNotice, id: String) {
        posted.append((notice, id))
    }

    func postBeforeQuitting(_ notice: DoneNotice, id: String) {
        postedAtQuit.append((notice, id))
    }

    func schedule(_ notices: [TimedNotice]) {
        scheduled += notices
    }

    func withdraw(id: String) {
        withdrawn.append(id)
    }

    func withdrawAll() {
        timesWithdrawnAll += 1
    }
}

extension SelfTest {
    /// For the quitting test: a request under way, with the chat closed, as Wingsuit quits.
    /// Returns the checks to make once it has.
    func requestUnderWayAtQuit(_ harness: TestHarness) async -> () -> Void {
        let state = harness.state
        let poster = RecordingPoster()
        state.notifier.poster = poster
        state.notifier.chatVisibility = { harness.panel.isVisible ? .seen : .closed }
        _ = await waitUntil(2) { state.notifier.permission == .allowed }
        state.hidePanel()
        let sent = state.sendWithChatClosed(TestHarness.request("Quit midway", [["say": "Halfway there"], ["sleep": 30]]), mode: .act)
        let started = await waitUntil(5) { harness.lastAssistantText == "Halfway there" }
        return { [self] in
            let kept = state.history.entries.first
            let inFile = (try? Data(contentsOf: AppPaths.historyFile)).flatMap(HistoryLog.decoded(from:))?.entries.first
            check("a request under way when Wingsuit quits is kept in the history as one that didn’t finish, in its file too",
                  sent && started && kept?.text.hasPrefix("Quit midway") == true && kept?.outcome == .didNotFinish(AppState.quitNote)
                      && kept?.reply == "Halfway there" && inFile == kept,
                  otherwise: "\(String(describing: kept))")
            let notice = poster.postedAtQuit.first
            check("and, with the chat closed, a notification says so, quietly, before Wingsuit is gone",
                  poster.postedAtQuit.count == 1 && poster.posted.isEmpty && notice?.notice.title == "Didn’t finish"
                      && notice?.notice.body == AppState.quitNote && notice?.notice.playsSound == false
                      && notice?.id == DoneNotifier.requestID(for: kept?.id),
                  otherwise: "\(poster.postedAtQuit.map { $0.notice })")
            state.notifier.poster = nil
        }
    }

    // MARK: Right-clicking in the chat

    /// The menu a right-click at `point`, in the window, brings up: found as AppKit finds it,
    /// from the view under the pointer up.
    func menuForRightClick(at point: CGPoint, in window: NSWindow) -> NSMenu? {
        guard let top = window.contentView?.superview ?? window.contentView, let hit = top.hitTest(point),
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        var view: NSView? = hit
        while let current = view {
            if let menu = current.menu(for: event) { return menu }
            view = current.superview
        }
        return nil
    }

    private func menuTitles(at point: CGPoint, in window: NSWindow) -> [String] {
        menuForRightClick(at: point, in: window)?.items.map(\.title) ?? []
    }

    /// The user's own messages in the chat, found as the user would: where right-clicking brings up
    /// Save Request…, down a line near the right edge, where they are. The newest, at the bottom, first.
    func userMessages(in window: NSWindow) -> [CGRect] {
        let bounds = CGRect(origin: .zero, size: window.frame.size)
        func saves(_ x: CGFloat, _ y: CGFloat) -> Bool { menuTitles(at: CGPoint(x: x, y: y), in: window).contains("Save Request…") }
        for x in stride(from: bounds.maxX - 30, to: bounds.midX, by: -10) {
            var runs: [ClosedRange<CGFloat>] = []
            var start: CGFloat?
            var last: CGFloat = 0
            for y in stride(from: bounds.minY + 1, to: bounds.maxY - 1, by: 2) {
                if saves(x, y) {
                    if start == nil { start = y }
                    last = y
                } else if let begun = start {
                    runs.append(begun...last)
                    start = nil
                }
            }
            if let begun = start { runs.append(begun...last) }
            guard !runs.isEmpty else { continue }
            return runs.map { run in
                let y = (run.lowerBound + run.upperBound) / 2
                var minX = x, maxX = x
                while minX > bounds.minX + 2, saves(minX - 2, y) { minX -= 2 }
                while maxX < bounds.maxX - 2, saves(maxX + 2, y) { maxX += 2 }
                return CGRect(x: minX, y: run.lowerBound, width: maxX - minX, height: run.upperBound - run.lowerBound)
            }
        }
        return []
    }

    /// What right-clicking brings up across a message, at a quarter, half and three quarters of its height,
    /// away from its rounded corners.
    private func rightClickMenus(in window: NSWindow, across message: CGRect) -> [[String]] {
        guard message.width > 40 else { return [] }
        return [0.25, 0.5, 0.75].flatMap { part in
            stride(from: message.minX + 16, through: message.maxX - 16, by: 5).map {
                menuTitles(at: CGPoint(x: $0, y: message.minY + message.height * part), in: window)
            }
        }
    }

    /// What right-clicking brings up down the middle of a message, from top to bottom.
    private func rightClickMenus(in window: NSWindow, down message: CGRect) -> [[String]] {
        guard message.height > 20 else { return [] }
        return stride(from: message.minY + 1, through: message.maxY - 1, by: 2).map {
            menuTitles(at: CGPoint(x: message.midX, y: $0), in: window)
        }
    }

    /// The request history, saved requests and done notifications, with stand-ins for
    /// dialogs, the clipboard and the Mac's notifications.
    func testHistory() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        let panel = harness.panel

        // Stand-ins for everything the app would show or post.
        var opened = 0, copied: [String] = [], informed: [String] = [], cleared = 0, askedToTurnOff = 0
        var dialogs: [SavedRequestDraft] = []
        var answer: (SavedRequestDraft) -> SavedRequestDraft? = { $0 }
        var turnOffChoice = HistoryTurnOffChoice.cancel
        var confirmsClear = false
        let formerUI = state.historyUI
        state.historyUI = HistoryUI(
            openHistory: { opened += 1 },
            editSavedRequest: { draft in
                dialogs.append(draft)
                return answer(draft)
            },
            askToTurnOffHistory: { _ in
                askedToTurnOff += 1
                return turnOffChoice
            },
            confirmClearHistory: { _ in
                cleared += 1
                return confirmsClear
            },
            inform: { title, _ in informed.append(title) },
            copy: { copied.append($0) },
            openNotificationSettings: {},
            openSettings: {}
        )
        let poster = RecordingPoster()
        let realVisibility = state.notifier.chatVisibility
        let formerMode = state.mode
        var clicks = 0, keys = 0
        let formerPicture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = practicePicture()
        state.router.input.recorder = { event in
            if event.type == .leftMouseDown { clicks += 1 }
            if event.type == .keyDown { keys += 1 }
        }
        defer {
            state.historyUI = formerUI
            state.notifier.poster = nil
            state.notifier.chatVisibility = realVisibility
            state.router.capturer.pictureForTesting = formerPicture
            state.router.input.recorder = nil
            state.mode = formerMode
            state.setPlaysDoneSound(false)
            state.setNotifiesWhenDone(true)
            state.setKeepsHistory(true)
            state.showPanel(focus: false)
        }

        check("nothing reaches the Mac's notifications unless the app itself supplies them",
              AppState(defaults: harness.defaults).notifier.poster == nil && state.notifier.poster == nil)
        check("history and notifications are on at first",
              state.history.isOn && state.notifier.isOn && AppState(defaults: harness.defaults).history.isOn)
        state.showPanel(focus: false)
        state.history.clear()

        // MARK: What a request leaves in the history

        let secret = "s3cret words"
        let tidy = TestHarness.request("Tidy up", [
            ["tool": "screenshot"],
            ["tool": "click", "args": ["x": 120, "y": 80]],
            ["tool": "type_text", "args": ["text": .string(secret), "press_enter": true]],
            ["tool": "press_key", "args": ["keys": "cmd+t"]],
            ["say": "All tidy."],
        ])
        state.draft = ""
        var sent = state.send(tidy, mode: .act)
        var done = await waitUntil(10) { state.phase == .idle }
        let tidied = state.history.entries.first
        check("a request is kept when it ends, with its words, mode, model, outcome and reply",
              sent && done && state.history.entries.count == 1 && tidied?.text == tidy && tidied?.mode == "act"
                  && tidied?.model == state.modelTitle && tidied?.outcome == .done && tidied?.reply == "All tidy."
                  && abs(tidied?.date.timeIntervalSinceNow ?? 99) < 30,
              otherwise: "\(String(describing: tidied)); \(harness.summary())")
        let lines = tidied?.actions.map(\.text) ?? []
        check("with one line for each thing Wingsuit did, and no line for looking at the screen",
              lines == ["Clicked", "Typed text (12 characters) and pressed Return", "Pressed ⌘T"]
                  && tidied?.actions.allSatisfy { $0.state == .done } == true && clicks == 1 && keys > 0,
              otherwise: "\(lines); clicks \(clicks)")
        let file = AppPaths.historyFile
        let kept = (try? Data(contentsOf: file)).flatMap(HistoryLog.decoded(from:))
        var withoutRequests = kept?.entries ?? []
        for index in withoutRequests.indices { withoutRequests[index].text = "" }
        let keptElsewhere = String(decoding: HistoryLog(entries: withoutRequests).encoded(), as: UTF8.self)
        check("it is kept in a file in Wingsuit's folder, never with the text Claude typed",
              file.path.hasPrefix(root.path) && kept?.entries == state.history.entries && !keptElsewhere.contains(secret)
                  && !lines.joined().contains(secret),
              otherwise: file.path)
        let reread = RequestHistory(defaults: harness.defaults, file: { AppPaths.historyFile })
        reread.loadIfNeeded()
        check("and read back as it was", reread.entries == state.history.entries)

        // Stopped by the user.
        sent = state.send(TestHarness.request("Long one", [["say": "Working"], ["sleep": 30], ["say": "Finished"]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        state.stop()
        done = await waitUntil(5) { state.phase == .idle }
        check("a request the user stopped is kept as Stopped", sent && done && state.history.entries.first?.outcome == .stopped
              && state.history.entries.first?.reply == "Working", otherwise: "\(String(describing: state.history.entries.first))")

        // Ended by Claude Code with an error.
        await turn(harness, "Limit", [["tool": "clear_highlights"], ["error": "You've hit your session limit · resets 3pm (America/Toronto)"]])
        if case .failed(let reason)? = state.history.entries.first?.outcome {
            check("one that failed is kept as Failed, with the reason in plain words",
                  reason.hasPrefix("You’ve reached your Claude usage limit for now."), reason)
        } else {
            check("one that failed is kept as Failed, with the reason in plain words", false,
                  "\(String(describing: state.history.entries.first?.outcome))")
        }
        state.draft = ""

        // A model Claude can't use: Wingsuit goes back to one that works, but the request went to that one.
        let formerModel = state.modelID
        state.setModel("claude-nope-1")
        await turn(harness, "Wrong model", [
            ["error": "There's an issue with the selected model (claude-nope-1). It may not exist or you may not have access to it. Run --model to pick a different model."],
        ])
        let wrongModel = state.history.entries.first
        var wrongModelFailed = false
        if case .failed? = wrongModel?.outcome { wrongModelFailed = true }
        let nope = ModelCatalog.displayName(forResolved: "claude-nope-1")
        check("a request is kept with the model it went to, also when Wingsuit then goes back to another",
              wrongModel?.text.hasPrefix("Wrong model") == true && wrongModelFailed && wrongModel?.model == nope
                  && state.modelID != "claude-nope-1" && state.modelTitle != nope,
              otherwise: "kept with \(wrongModel?.model ?? "nothing"); now on \(state.modelTitle)")
        state.setModel(formerModel)
        state.draft = ""

        // The Mac locked in the middle.
        sent = state.send(TestHarness.request("Lock", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        done = await waitUntil(5) { state.phase == .idle }
        check("one cut short by the Mac locking is kept as Didn’t finish, with why",
              sent && done && state.history.entries.first?.outcome == .didNotFinish("Stopped, because your Mac was locked."),
              otherwise: "\(String(describing: state.history.entries.first?.outcome))")

        // A question answered.
        sent = state.send(TestHarness.request("Ask first", [["tool": "request_approval", "args": ["action": "Delete the files"]],
                                                            ["say": "Deleted."]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        state.answerApproval(true, event: nil)
        done = await waitUntil(5) { state.phase == .idle }
        let askedLines = state.history.entries.first?.actions.map(\.text) ?? []
        check("a question Claude asked is kept as such, without its words", sent && done
              && askedLines == ["Asked for your OK, and you allowed it"], otherwise: "\(askedLines)")

        // MARK: Do Again

        let again = state.history.entries.first { $0.text == tidy }
        let received = harness.received.count
        clicks = 0
        state.hidePanel()
        let resent = again.map { state.doAgain($0) } ?? false
        done = await waitUntil(10) { state.phase == .idle }
        check("Do Again sends the same words in the same mode, in the open chat",
              resent && done && harness.received.count == received + 1 && (harness.received.last ?? "").hasPrefix("[mode: do]")
                  && (harness.received.last ?? "").hasSuffix("\n" + tidy) && panel.isVisible && clicks == 1,
              otherwise: "\(harness.received.last ?? "")")
        check("and is kept again", state.history.entries.first?.text == tidy && state.history.entries.filter { $0.text == tidy }.count == 2)

        await turn(harness, "Guided", [["say": "Look at the top right."]], mode: .guide)
        let guided = state.history.entries.first
        state.mode = .act
        let beforeGuided = harness.received.count
        let resentGuided = guided.map { state.doAgain($0) } ?? false
        _ = await waitUntil(10) { state.phase == .idle }
        // In its mode for that request only: the mode chosen stays for later ones.
        check("one asked in Show me how is done again in Show me how, and the chosen mode stays",
              guided?.mode == "guide" && resentGuided && harness.received.count == beforeGuided + 1
                  && (harness.received.last ?? "").hasPrefix("[mode: show]") && state.mode == .act,
              otherwise: "\(harness.received.last ?? "")")
        state.mode = .act

        sent = state.send(TestHarness.request("Busy", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        let busyCount = harness.received.count
        let refused = again.map { state.doAgain($0) } ?? true
        var busyNote = false
        if case .note(let text)? = harness.kinds.last { busyNote = text.hasPrefix("Claude is still busy, so “") && text.hasSuffix("didn’t start. Try again once it’s done.") }
        check("while Claude is busy, Do Again says so in the chat instead", sent && !refused && busyNote
              && harness.received.count == busyCount && panel.isVisible, otherwise: harness.summary())
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }

        // MARK: Copy, delete, clear

        if let entry = state.history.entries.first(where: { $0.text == tidy }) {
            state.copyHistoryEntry(entry)
            check("Copy puts the request, what was done and the reply on the clipboard as text",
                  copied.count == 1 && copied[0].hasPrefix("Tidy up") && copied[0].contains("What Wingsuit did:\n• Clicked\n")
                      && copied[0].contains("• Typed text (12 characters) and pressed Return\n• Pressed ⌘T\n")
                      && copied[0].contains("Claude’s reply:\nAll tidy."),
                  otherwise: copied.first ?? "nothing")
            let count = state.history.entries.count
            state.deleteHistoryEntry(entry.id)
            let afterDelete = (try? Data(contentsOf: file)).flatMap(HistoryLog.decoded(from:))?.entries.count
            check("Delete takes one away, also from the file", state.history.entries.count == count - 1
                  && !state.history.entries.contains { $0.id == entry.id } && afterDelete == count - 1)
        }
        confirmsClear = false
        let beforeClear = state.history.entries.count
        state.clearHistory()
        check("Clear History asks first, and Cancel keeps everything", cleared == 1 && state.history.entries.count == beforeClear)
        confirmsClear = true
        state.clearHistory()
        check("once confirmed, everything goes, the file too", cleared == 2 && state.history.entries.isEmpty
              && !FileManager.default.fileExists(atPath: file.path))

        // MARK: Keeping a history, or not

        await turn(harness, "Keep me", [["say": "Kept."]])
        turnOffChoice = .cancel
        state.setKeepsHistory(false)
        check("turning history off asks first; Cancel leaves it on", state.history.isOn && state.history.entries.count == 1)
        turnOffChoice = .keepHistory
        state.setKeepsHistory(false)
        check("it can be turned off, keeping what is there", !state.history.isOn && state.history.entries.count == 1
              && harness.defaults.object(forKey: RequestHistory.key) as? Bool == false && !AppState(defaults: harness.defaults).history.isOn)
        await turn(harness, "Forget me", [["say": "Not kept."]])
        check("while it is off, nothing new is kept", state.history.entries.count == 1 && state.history.entries[0].reply == "Kept.")
        state.setKeepsHistory(true)
        await turn(harness, "Keep me too", [["say": "Kept too."]])
        check("on again, requests are kept again", state.history.isOn && state.history.entries.count == 2
              && AppState(defaults: harness.defaults).history.isOn)
        turnOffChoice = .deleteHistory
        state.setKeepsHistory(false)
        check("turning it off can delete it all", !state.history.isOn && state.history.entries.isEmpty
              && !FileManager.default.fileExists(atPath: file.path))
        state.setKeepsHistory(true)

        // A damaged file is set aside, not lost, and the history starts afresh.
        let damagedFolder = root.appendingPathComponent("damaged-history", isDirectory: true)
        try? FileManager.default.createDirectory(at: damagedFolder, withIntermediateDirectories: true)
        let damaged = damagedFolder.appendingPathComponent("history.json")
        try? Data("{\"version\":1,\"entries\":[{\"broken".utf8).write(to: damaged)
        let fromDamaged = RequestHistory(defaults: harness.defaults, file: { damaged })
        fromDamaged.loadIfNeeded()
        fromDamaged.requestBegan("After the damage", mode: .act, model: "Sonnet 5.5", rowID: nil)
        fromDamaged.requestEnded(.done, reply: "Fine")
        let rereadDamaged = RequestHistory(defaults: harness.defaults, file: { damaged })
        rereadDamaged.loadIfNeeded()
        check("a damaged history file is set aside, and a new one started",
              FileKeeping.copies(of: damaged).count == 1 && FileKeeping.copies(of: damaged).first?.reason == .unreadable
                  && rereadDamaged.entries.map(\.text) == ["After the damage"])

        // A file that can't be opened for now, such as while its permissions are wrong, is never
        // written over: what is kept meanwhile joins what is in it once it can be read.
        let lockedFolder = root.appendingPathComponent("locked-history", isDirectory: true)
        try? FileManager.default.createDirectory(at: lockedFolder, withIntermediateDirectories: true)
        let locked = lockedFolder.appendingPathComponent("history.json")
        let older = RequestHistory(defaults: harness.defaults, file: { locked })
        older.requestBegan("Before the lock", mode: .act, model: "Sonnet 5.5", rowID: nil)
        older.requestEnded(.done, reply: "Kept")
        func onDisk() -> [String]? { (try? Data(contentsOf: locked)).flatMap(HistoryLog.decoded(from:))?.entries.map(\.text) }
        func setPermissions(_ permissions: Int) {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: locked.path)
        }
        setPermissions(0o000)
        let meanwhile = RequestHistory(defaults: harness.defaults, file: { locked })
        meanwhile.requestBegan("While it was locked", mode: .act, model: "Sonnet 5.5", rowID: nil)
        meanwhile.requestEnded(.done, reply: "In memory")
        setPermissions(0o600)
        check("a history file that can't be opened is left as it is, not written over with the newest request",
              onDisk() == ["Before the lock"] && meanwhile.entries.map(\.text) == ["While it was locked"],
              otherwise: "\(onDisk() ?? []); \(meanwhile.entries.map(\.text))")
        meanwhile.requestBegan("Once it opened", mode: .act, model: "Sonnet 5.5", rowID: nil)
        meanwhile.requestEnded(.done, reply: "Joined")
        check("once it opens, the requests kept meanwhile join those in it",
              onDisk() == ["Once it opened", "While it was locked", "Before the lock"] && meanwhile.entries.count == 3,
              otherwise: "\(onDisk() ?? [])")
        setPermissions(0o000)
        let clearing = RequestHistory(defaults: harness.defaults, file: { locked })
        clearing.clear()
        check("Clear History deletes even a file that can't be opened", !FileManager.default.fileExists(atPath: locked.path))
        setPermissions(0o600)

        // MARK: Saved requests

        state.history.clear()
        // Only this request's message in the chat, to right-click.
        state.startNewConversation()
        state.showPanel(focus: false)
        await turn(harness, "Show me the way", [["say": "Over there."]], mode: .guide)
        state.mode = .act
        await snooze(0.4)
        let row = state.items.last { if case .user = $0.kind { return true } else { return false } }
        answer = { draft in
            var named = draft
            named.name = "The way"
            return named
        }
        // Right-clicked as the user would: anywhere on the message, words and all.
        let message = userMessages(in: panel.window).first
        let across = message.map { rightClickMenus(in: panel.window, across: $0) } ?? []
        let down = message.map { rightClickMenus(in: panel.window, down: $0) } ?? []
        let everywhere = !across.isEmpty && !down.isEmpty && (across + down).allSatisfy { $0.contains("Save Request…") }
        check("right-clicking anywhere on a message in the chat, its words too, brings up Copy and Save Request…",
              userMessages(in: panel.window).count == 1 && everywhere,
              otherwise: "\(message.map { "\($0)" } ?? "no message found"); across \(Set(across)); down \(Set(down))")
        let middle = message.map { CGPoint(x: $0.midX, y: $0.midY) }
        let chatMenu = middle.flatMap { menuForRightClick(at: $0, in: panel.window) }
        let saveIndex = chatMenu?.items.firstIndex { $0.title == "Save Request…" }
        chatMenu?.update()
        if let chatMenu, let saveIndex, chatMenu.items[saveIndex].isEnabled {
            chatMenu.performActionForItem(at: saveIndex)
            _ = await waitUntil(2) { !dialogs.isEmpty }
        } else if let row, case .user(let words) = row.kind {
            // Not found: the checks below still run, from the same place the menu leads to.
            state.saveRequestFromChat(rowID: row.id, text: words)
        }
        let saved = state.savedRequests.items.first
        check("Save Request… on a message in the chat asks for a name, suggesting its first words, in the mode it was sent in",
              saveIndex != nil && dialogs.count == 1 && dialogs[0].purpose == .save && dialogs[0].mode == .guide
                  && dialogs[0].name == SavedRequest.defaultName(for: dialogs[0].text) && dialogs[0].text.hasPrefix("Show me the way"),
              otherwise: "\(chatMenu?.items.map(\.title) ?? []); \(dialogs)")
        check("and saves it", state.savedRequests.items.count == 1 && saved?.name == "The way" && saved?.mode == "guide"
              && saved?.text.hasPrefix("Show me the way") == true)
        if let row, case .user(let words) = row.kind {
            state.saveRequestFromChat(rowID: row.id, text: words)
        }
        check("saving it again only says it is saved already", dialogs.count == 1 && informed.last == "Already saved"
              && state.savedRequests.items.count == 1)
        answer = { _ in nil }
        _ = state.offerToSave(text: "Something else", mode: .act)
        check("Cancel saves nothing", dialogs.count == 2 && state.savedRequests.items.count == 1)

        // From the history, with its mode.
        await turn(harness, "Tidy my desk", [["say": "Tidied."]])
        answer = { $0 }
        if let entry = state.history.entries.first {
            _ = state.offerToSave(text: entry.text, mode: AssistMode(rawValue: entry.mode) ?? .act)
        }
        let desk = state.savedRequests.items.last
        check("Save Request… in History saves it the same way", dialogs.count == 3 && state.savedRequests.items.count == 2
              && desk?.mode == "act" && desk?.text.hasPrefix("Tidy my desk") == true)

        // Changing them.
        if let desk {
            answer = { draft in SavedRequestDraft(purpose: draft.purpose, name: "Desk", text: "Tidy my desk, please", mode: .guide) }
            state.editSavedRequest(desk.id)
            let changed = state.savedRequests.item(id: desk.id)
            check("Edit… renames one, changes its words and its mode", dialogs.last?.purpose == .edit && changed?.name == "Desk"
                  && changed?.text == "Tidy my desk, please" && changed?.mode == "guide")
            state.savedRequests.move(id: desk.id, by: -1)
            check("they can be put in another order", state.savedRequests.items.first?.id == desk.id)
            check("and are kept that way", AppState(defaults: harness.defaults).savedRequests.items == state.savedRequests.items)
        }
        answer = { $0 }
        var made = 0
        while !state.savedRequests.isFull, made < 40 {
            made += 1
            _ = state.savedRequests.add(name: "", text: "Request number \(made)", mode: "act")
        }
        let dialogsBeforeFull = dialogs.count
        _ = state.offerToSave(text: "One too many", mode: .act)
        check("there is room for \(SavedRequestList.limit); then Wingsuit says so instead of asking",
              state.savedRequests.items.count == SavedRequestList.limit && dialogs.count == dialogsBeforeFull
                  && informed.last == "No room for another saved request")
        for item in state.savedRequests.items where item.text.hasPrefix("Request number ") {
            state.savedRequests.remove(id: item.id)
        }
        check("and deleting makes room again", state.savedRequests.items.count == 2 && !state.savedRequests.isFull)

        // MARK: Dialogs wait until Claude is done

        // While one is open, the chat's Stop and Allow can't be clicked, and Claude's typing would
        // take the keyboard from it.
        func lastNote() -> String? {
            if case .note(let text)? = harness.kinds.last { return text }
            return nil
        }
        state.showPanel(focus: false)
        let dialogsBeforeBusy = dialogs.count, clearedBeforeBusy = cleared, turnOffBeforeBusy = askedToTurnOff
        let keptBeforeBusy = state.history.entries.count
        sent = state.send(TestHarness.request("Busy with dialogs", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        await snooze(0.4)
        let busyMessage = userMessages(in: panel.window).first
        let busyMenu = busyMessage.flatMap { menuForRightClick(at: CGPoint(x: $0.midX, y: $0.midY), in: panel.window) }
        busyMenu?.update()
        let busySave = busyMenu?.items.first { $0.title == "Save Request…" }
        check("while Claude is busy, Save Request… on a message in the chat is off", busySave != nil && busySave?.isEnabled == false,
              otherwise: "\(busyMenu?.items.map { "\($0.title) \($0.isEnabled)" } ?? [])")
        var notes: [String?] = []
        if let row, case .user(let words) = row.kind { state.saveRequestFromChat(rowID: row.id, text: words) }
        notes.append(lastNote())
        _ = state.addSavedRequest()
        notes.append(lastNote())
        if let first = state.savedRequests.items.first { state.editSavedRequest(first.id) }
        notes.append(lastNote())
        state.clearHistory()
        notes.append(lastNote())
        state.setKeepsHistory(false)
        notes.append(lastNote())
        check("and no dialog opens meanwhile: saving, adding and editing requests, clearing or turning off the history wait",
              sent && state.phase == .working && dialogs.count == dialogsBeforeBusy && cleared == clearedBeforeBusy
                  && askedToTurnOff == turnOffBeforeBusy && state.history.isOn && state.history.entries.count == keptBeforeBusy,
              otherwise: harness.summary())
        check("the chat says why", panel.isVisible && notes == [
            "You can save requests once Claude is done.", "You can add or edit saved requests once Claude is done.",
            "You can add or edit saved requests once Claude is done.", "You can clear your history once Claude is done.",
            "You can turn off your history once Claude is done.",
        ], otherwise: "\(notes)")
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
        answer = { _ in nil }
        _ = state.offerToSave(text: "Something not saved yet", mode: .act)
        check("once Claude is done, they open again", dialogs.count == dialogsBeforeBusy + 1 && dialogs.last?.purpose == .save,
              otherwise: "\(dialogs.count - dialogsBeforeBusy) opened")
        answer = { $0 }

        // MARK: Editing in a dialog

        // The app has no Edit menu: Wingsuit gives the dialogs ⌘A and the other editing keys itself.
        let (nameAlert, nameForm, _) = HistoryDialogs.makeSavedRequestAlert(
            SavedRequestDraft(purpose: .edit, name: "Morning news", text: "Read me the news", mode: .act))
        nameAlert.layout()
        let dialog = nameAlert.window
        let modal = NSApp.beginModalSession(for: dialog)
        dialog.makeFirstResponder(nameForm.nameField)
        nameForm.nameField.currentEditor()?.selectedRange = NSRange(location: 0, length: 0)
        let whole = NSRange(location: 0, length: ("Morning news" as NSString).length)
        if let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: dialog.windowNumber,
                                            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0) {
            NSApp.postEvent(selectAll, atStart: false)
        }
        for _ in 0..<50 where nameForm.nameField.currentEditor()?.selectedRange != whole {
            _ = NSApp.runModalSession(modal)
            await snooze(0.02)
        }
        let selected = nameForm.nameField.currentEditor()?.selectedRange
        NSApp.endModalSession(modal)
        dialog.orderOut(nil)
        check("⌘A selects all of a field in a dialog", NSApp.modalWindow == nil && selected == whole,
              otherwise: "\(String(describing: selected))")

        // Running one from the menu bar menu, with the chat closed.
        let menus = MenuController(app: state)
        func savedMenu() -> NSMenu? {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menus.fillMainMenu(menu)
            return menu.items.first { $0.title == "Saved Requests" }?.submenu
        }
        func click(_ item: NSMenuItem?) {
            guard let item, let action = item.action else { return }
            NSApp.sendAction(action, to: item.target, from: item)
        }
        let mainTitles: [String] = {
            let menu = NSMenu()
            menus.fillMainMenu(menu)
            return menu.items.map(\.title)
        }()
        check("the menu bar menu has Saved Requests and History…, before Settings…",
              (mainTitles.firstIndex(of: "Saved Requests") ?? 99) < (mainTitles.firstIndex(of: "History…") ?? 0)
                  && (mainTitles.firstIndex(of: "History…") ?? 99) < (mainTitles.firstIndex(of: "Settings…") ?? 0),
              otherwise: mainTitles.joined(separator: " | "))
        let listed = savedMenu()?.items.map(\.title) ?? []
        check("Saved Requests lists them by name, in their order", Array(listed.prefix(2)) == ["Desk", "The way"]
              && listed.last == "Manage Saved Requests…", otherwise: listed.joined(separator: " | "))
        let menu = NSMenu()
        menus.fillMainMenu(menu)
        click(menu.items.first { $0.title == "History…" })
        check("History… opens the History window", opened == 1)

        let runner = SavedRequest(name: "Run me", text: TestHarness.request("Run me", [["say": "Ran it for you."]]), mode: "act")
        _ = state.savedRequests.add(name: runner.name, text: runner.text, mode: runner.mode)
        state.notifier.poster = poster
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        _ = await waitUntil(2) { state.notifier.permission == .allowed }
        state.hidePanel()
        let beforeRun = harness.received.count
        click(savedMenu()?.items.first { $0.title == "Run me" })
        done = await waitUntil(10) { state.phase == .idle && harness.received.count == beforeRun + 1 }
        _ = await waitUntil(3) { !poster.posted.isEmpty }
        check("one click runs it, with the chat closed, as when spoken with it closed",
              done && (harness.received.last ?? "").hasSuffix("\n" + runner.text) && (harness.received.last ?? "").hasPrefix("[mode: do]")
                  && !panel.isVisible && state.replyWaiting && harness.lastAssistantText == "Ran it for you.",
              otherwise: harness.summary())
        let ran = poster.posted.last?.notice
        check("and a notification says it is done, with the start of Claude's reply",
              poster.posted.count == 1 && ran?.kind == .done && ran?.title == "Done" && ran?.body == "Ran it for you."
                  && ran?.subtitle.hasPrefix("Run me") == true && ran?.playsSound == true,
              otherwise: "\(poster.posted.map { $0.notice })")
        state.notifier.clicked("wingsuit-request-1")
        check("clicking the notification opens the chat, with the reply", panel.isVisible && !state.replyWaiting)

        // In Show me how: in its mode.
        if let way = state.savedRequests.items.first(where: { $0.name == "The way" }) {
            state.hidePanel()
            let beforeWay = harness.received.count
            let ranWay = state.runSavedRequest(way)
            _ = await waitUntil(10) { state.phase == .idle }
            check("a saved request runs in its own mode", ranWay && harness.received.count == beforeWay + 1
                  && (harness.received.last ?? "").hasPrefix("[mode: show]"), otherwise: harness.received.last ?? "")
            state.mode = .act
        }

        // Busy, or not set up: the chat opens and says why.
        state.hidePanel()
        sent = state.send(TestHarness.request("Busy again", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        let beforeBusy = harness.received.count
        click(savedMenu()?.items.first { $0.title == "Run me" })
        var saysBusy = false
        if case .note(let text)? = harness.kinds.last { saysBusy = text == "Claude is still busy, so “Run me” didn’t start. Try again once it’s done." }
        check("while Claude is busy, the chat opens and says why", sent && saysBusy && panel.isVisible
              && harness.received.count == beforeBusy, otherwise: harness.summary())
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }

        state.hidePanel()
        state.draft = ""
        state.setup.override?.canControl = false
        state.setup.refreshPermissions()
        let beforeSetup = harness.received.count
        let ranUnready = state.runSavedRequest(runner)
        check("when something isn't set up, the chat opens on the checklist, with the words waiting",
              !ranUnready && panel.isVisible && state.showsChecklist && state.draft == runner.text && harness.received.count == beforeSetup)
        state.setup.override?.canControl = true
        state.setup.refreshPermissions()
        state.finishSetup()
        state.draft = ""
        await snooze(0.3)

        // MARK: Notifications

        poster.permissionNow = .allowed
        var posted = poster.posted.count
        state.showPanel(focus: false)
        await turn(harness, "In view", [["say": "You saw this."]])
        await snooze(0.8)
        check("no notification while the chat is open and seen", poster.posted.count == posted)

        // A question waits for the user, so the chat comes up for it, as it does when Claude needs their OK.
        state.hidePanel()
        sent = state.sendWithChatClosed(TestHarness.request("Which one", [["say": "I found two folders. Which one should I tidy?"]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        await snooze(0.8)
        check("a reply that asks something opens the chat, without the keyboard, and needs no notification then", sent && panel.isVisible && !panel.isKey
              && !state.replyWaiting && poster.posted.count == posted, otherwise: "\(poster.posted.count - posted) posted, visible \(panel.isVisible)")
        // Should it not be seen all the same, a notification says so.
        state.hidePanel()
        state.notifier.chatVisibility = { panel.isVisible ? .unseen : .closed }
        sent = state.sendWithChatClosed(TestHarness.request("Which one", [["say": "I found two folders. Which one should I tidy?"]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        let question = poster.posted.last?.notice
        check("a reply that asks something says Claude needs your answer", sent && poster.posted.count == posted + 1
              && question?.kind == .needsAnswer && question?.title == "Claude needs your answer"
              && question?.body == "I found two folders. Which one should I tidy?", otherwise: "\(String(describing: question))")
        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        state.hidePanel()

        posted = poster.posted.count
        state.setPlaysDoneSound(true)
        sent = state.sendWithChatClosed(TestHarness.request("Quiet", [["say": "Done quietly."]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        check("with the done sound on, the notification itself makes no sound", poster.posted.count == posted + 1
              && poster.posted.last?.notice.playsSound == false && poster.posted.last?.notice.title == "Done")
        state.setPlaysDoneSound(false)

        // In Show me how, a step on the screen: the task isn't done, it's the user's turn.
        posted = poster.posted.count
        state.hidePanel()
        let screen = Displays.bounds(CGMainDisplayID())
        state.router.mappingForTesting = ScreenMapping(imageWidth: Int(screen.width), imageHeight: Int(screen.height),
                                                       displayX: 0, displayY: 0,
                                                       displayWidth: Double(screen.width), displayHeight: Double(screen.height))
        sent = state.sendWithChatClosed(TestHarness.request("Show me where", [
            ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]],
            ["say": "Click Here."],
        ]), mode: .guide)
        _ = await waitUntil(10) { state.phase == .idle }
        let showedStep = state.hasHighlights
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        let stepNotice = poster.posted.last?.notice
        check("in Show me how, a step to do with the chat closed says it’s the user’s turn, not Done",
              sent && showedStep && poster.posted.count == posted + 1 && stepNotice?.kind == .step && stepNotice?.title == "Your turn"
                  && stepNotice?.body == "Click Here." && stepNotice?.subtitle.hasPrefix("Show me where") == true,
              otherwise: "circles \(showedStep); \(poster.posted.map { $0.notice })")
        state.dismissHighlights()

        // Done already, while Claude was finishing: the next step comes by itself, as the user follows along.
        posted = poster.posted.count
        state.mode = .guide
        sent = state.sendWithChatClosed(TestHarness.request("Quick one", [
            ["tool": "highlight", "args": ["items": [["x": 400, "y": 300, "label": "Here"]]]], ["sleep": 1.2],
            ["say": "Click Here."], ["then": [[["say": "That was quick."]]]],
        ]), mode: .guide)
        _ = await waitUntil(5) { state.hasHighlights }
        state.userClicked(atOverlayPoint: CGPoint(x: 400, y: 300))
        let followedOn = await waitUntil(10) { state.phase == .idle && harness.lastAssistantText == "That was quick." }
        await snooze(0.8)
        check("a step done while Claude was finishing: no notification, as the next one comes by itself",
              sent && followedOn && poster.posted.count == posted, otherwise: "\(poster.posted.map { $0.notice }); \(harness.summary())")
        state.router.mappingForTesting = nil
        state.dismissHighlights()
        state.mode = .act

        posted = poster.posted.count
        state.hidePanel()
        sent = state.sendWithChatClosed(TestHarness.request("Stop me", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        state.stop()
        _ = await waitUntil(5) { state.phase == .idle }
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        check("a request stopped with the chat closed: Stopped", sent && poster.posted.last?.notice.title == "Stopped"
              && poster.posted.last?.notice.playsSound == false && !panel.isVisible, otherwise: "\(poster.posted.map { $0.notice })")

        // The chat comes back for these, but the screen is locked: nobody sees it.
        state.notifier.chatVisibility = { panel.isVisible ? .unseen : .closed }
        posted = poster.posted.count
        state.hidePanel()
        sent = state.sendWithChatClosed(TestHarness.request("Locked out", [["say": "Working"], ["sleep": 30]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Working" }
        state.presence.center.post(name: PresenceWatcher.lockedNotification, object: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        check("one cut short while nobody could see the chat: Didn’t finish, with why",
              sent && poster.posted.count == posted + 1 && poster.posted.last?.notice.title == "Didn’t finish"
                  && poster.posted.last?.notice.body == "Stopped, because your Mac was locked.",
              otherwise: "\(poster.posted.map { $0.notice })")

        posted = poster.posted.count
        state.hidePanel()
        sent = state.sendWithChatClosed(TestHarness.request("OK?", [["tool": "request_approval", "args": ["action": "Send the email"]],
                                                                  ["say": "Sent."]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        _ = await waitUntil(3) { poster.posted.count == posted + 1 }
        let ask = poster.posted.last
        check("a question for the user, while nobody can see the chat: Claude needs your OK",
              sent && ask?.id == DoneNotifier.approvalID && ask?.notice.kind == .needsAnswer
                  && ask?.notice.title == "Claude needs your OK", otherwise: "\(poster.posted.map { $0.notice })")
        state.answerApproval(true, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        check("once answered, that notification is taken back", poster.withdrawn.contains(DoneNotifier.approvalID))

        state.notifier.chatVisibility = { panel.isVisible ? .seen : .closed }
        posted = poster.posted.count
        state.showPanel(focus: false)
        sent = state.send(TestHarness.request("OK here?", [["tool": "request_approval", "args": ["action": "Send it"]], ["say": "Sent."]]), mode: .act)
        _ = await waitUntil(5) { state.approval != nil && state.approvalCanBeAllowed }
        await snooze(0.8)
        check("a question in the open chat is not repeated in a notification", sent && poster.posted.count == posted)
        state.answerApproval(false, event: nil)
        _ = await waitUntil(5) { state.phase == .idle }
        await snooze(0.3)

        // A notification holds the request's words: it goes with the request.
        let lastAbout = poster.posted.last { $0.id.hasPrefix("wingsuit-request-") }
        let aboutEntry = state.history.entries.first { DoneNotifier.requestID(for: $0.id) == lastAbout?.id }
        check("a notification is known by its request in the history", lastAbout != nil && aboutEntry != nil,
              otherwise: "\(poster.posted.map(\.id))")
        if let aboutEntry {
            state.deleteHistoryEntry(aboutEntry.id)
            check("deleting the request takes back its notification", poster.withdrawn.last == DoneNotifier.requestID(for: aboutEntry.id))
        }
        let withdrawnAll = poster.timesWithdrawnAll
        confirmsClear = true
        state.clearHistory()
        check("clearing the history takes back every notification", state.history.entries.isEmpty
              && poster.timesWithdrawnAll == withdrawnAll + 1)
        state.showPanel(focus: false)
        await turn(harness, "Kept a while", [["say": "Kept."]])
        turnOffChoice = .keepHistory
        state.setKeepsHistory(false)
        let afterKeeping = poster.timesWithdrawnAll
        state.setKeepsHistory(true)
        turnOffChoice = .deleteHistory
        state.setKeepsHistory(false)
        check("turning the history off takes them back if it is deleted too, and only then",
              afterKeeping == withdrawnAll + 1 && poster.timesWithdrawnAll == withdrawnAll + 2 && state.history.entries.isEmpty)
        state.setKeepsHistory(true)

        // Off, and permission refused.
        state.setNotifiesWhenDone(false)
        posted = poster.posted.count
        state.hidePanel()
        sent = state.sendWithChatClosed(TestHarness.request("Silent", [["say": "No news."]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        await snooze(0.8)
        check("switched off, there are none", sent && poster.posted.count == posted
              && harness.defaults.object(forKey: DoneNotifier.key) as? Bool == false && !AppState(defaults: harness.defaults).notifier.isOn)
        state.setNotifiesWhenDone(true)
        check("and the switch is kept on again", AppState(defaults: harness.defaults).notifier.isOn)

        poster.permissionNow = .denied
        state.notifier.refreshPermission()
        sent = state.sendWithChatClosed(TestHarness.request("Refused", [["say": "Nobody hears."]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        await snooze(0.8)
        check("when macOS doesn't allow them, nothing is posted, and Settings can say so",
              sent && poster.posted.count == posted && state.notifier.permission == .denied && poster.timesAsked == 0)
        poster.permissionNow = .allowed
        state.showPanel(focus: false)

        // Asking for permission: once, when one is first needed, or when switched on.
        let defaults = harness.defaults
        let fresh = DoneNotifier(defaults: defaults)
        let asking = RecordingPoster()
        asking.permissionNow = .notAsked
        fresh.poster = asking
        fresh.chatVisibility = { .closed }
        fresh.requestEnded(.done, reply: "First.", request: "One", doneSoundPlays: false)
        _ = await waitUntil(3) { asking.posted.count == 1 }
        fresh.requestEnded(.done, reply: "Second.", request: "Two", doneSoundPlays: false)
        _ = await waitUntil(3) { asking.posted.count == 2 }
        check("permission is asked for the first time a notification is needed, and only then",
              asking.timesAsked == 1 && asking.posted.count == 2 && fresh.permission == .allowed)
        let refusing = DoneNotifier(defaults: defaults)
        let refused2 = RecordingPoster()
        refused2.permissionNow = .notAsked
        refused2.answerWhenAsked = .denied
        refusing.poster = refused2
        refusing.chatVisibility = { .closed }
        refusing.requestEnded(.didNotFinish("Stopped."), reply: "", request: "One", doneSoundPlays: false)
        _ = await waitUntil(3) { refusing.permission == .denied }
        refusing.requestEnded(.done, reply: "Again", request: "Two", doneSoundPlays: false)
        await snooze(0.3)
        check("a refusal is respected quietly: not asked again, nothing posted",
              refused2.timesAsked == 1 && refused2.posted.isEmpty && refusing.permission == .denied)
        let switching = DoneNotifier(defaults: defaults)
        let switched = RecordingPoster()
        switched.permissionNow = .notAsked
        switching.poster = switched
        switching.setOn(false)
        switching.setOn(true)
        _ = await waitUntil(3) { switched.timesAsked == 1 }
        check("switching notifications on asks for permission then", switched.timesAsked == 1 && switching.permission == .allowed)
        switching.setOn(true)

        // While macOS asks, things move on.
        let slow = DoneNotifier(defaults: defaults)
        let slowPoster = RecordingPoster()
        slowPoster.permissionNow = .notAsked
        slowPoster.holdsQuestion = true
        slow.poster = slowPoster
        slow.chatVisibility = { .closed }
        var stillWaiting = true
        slow.approvalWaiting(request: "Send the email", approvalSoundPlays: false, stillWaiting: { stillWaiting })
        _ = await waitUntil(3) { slowPoster.isAsking }
        stillWaiting = false
        slow.approvalEnded()
        slowPoster.answerQuestion()
        _ = await waitUntil(3) { slow.permission == .allowed }
        await snooze(0.3)
        check("a question answered while macOS asked for permission is not posted once it is allowed",
              slowPoster.timesAsked == 1 && slowPoster.posted.isEmpty && slow.permission == .allowed
                  && slowPoster.withdrawn == [DoneNotifier.approvalID], otherwise: "\(slowPoster.posted.map { $0.notice })")

        let twice = DoneNotifier(defaults: defaults)
        let twicePoster = RecordingPoster()
        twicePoster.permissionNow = .notAsked
        twicePoster.holdsQuestion = true
        twice.poster = twicePoster
        var twiceSeen = ChatVisibility.closed
        twice.chatVisibility = { twiceSeen }
        twice.approvalWaiting(request: "Delete the files", approvalSoundPlays: false, stillWaiting: { true })
        _ = await waitUntil(3) { twicePoster.isAsking }
        twice.requestEnded(.done, reply: "Finished.", request: "Tidy up", doneSoundPlays: false)
        await snooze(0.2)
        twicePoster.answerQuestion()
        _ = await waitUntil(3) { twicePoster.posted.count == 2 }
        check("two notifications while macOS asks: one question, and both are posted once allowed",
              twicePoster.timesAsked == 1 && twicePoster.posted.count == 2, otherwise: "asked \(twicePoster.timesAsked), \(twicePoster.posted.map { $0.notice })")
        twicePoster.holdsQuestion = true
        twicePoster.permissionNow = .notAsked
        twice.setOn(false)
        twice.setOn(true)
        _ = await waitUntil(3) { twicePoster.isAsking }
        twice.requestEnded(.done, reply: "Again.", request: "Tidy up again", doneSoundPlays: false)
        twiceSeen = .seen
        twicePoster.answerQuestion()
        await snooze(0.3)
        check("nor one that comes once the chat can be seen", twicePoster.posted.count == 2)

        let failing = DoneNotifier(defaults: defaults)
        let failingPoster = RecordingPoster()
        failingPoster.permissionNow = .notAsked
        failingPoster.answerWhenAsked = .unavailable
        failing.poster = failingPoster
        failing.chatVisibility = { .closed }
        failing.requestEnded(.done, reply: "Lost?", request: "One", doneSoundPlays: false)
        _ = await waitUntil(3) { failing.permission == .unavailable }
        failing.refreshPermission()
        await snooze(0.2)
        failing.requestEnded(.done, reply: "Still lost?", request: "Two", doneSoundPlays: false)
        await snooze(0.3)
        check("when macOS can't ask for permission, nothing is posted, and Settings can say so",
              failingPoster.timesAsked == 1 && failingPoster.posted.isEmpty && failing.permission == .unavailable)
        failingPoster.answerWhenAsked = .allowed
        failing.setOn(false)
        failing.setOn(true)
        _ = await waitUntil(3) { failing.permission == .allowed }
        check("switching notifications off and on again asks again", failingPoster.timesAsked == 2 && failing.permission == .allowed)

        // As Wingsuit quits, there is no time to ask macOS, nor to look at the chat again.
        let quitting = DoneNotifier(defaults: defaults)
        let quitPoster = RecordingPoster()
        quitting.poster = quitPoster
        _ = await waitUntil(2) { quitting.permission == .allowed }
        var quitSees = ChatVisibility.seen
        quitting.chatVisibility = { quitSees }
        quitting.requestEndedAtQuit(.didNotFinish(AppState.quitNote), reply: "", request: "One", entryID: nil)
        quitSees = .unseen
        quitting.requestEndedAtQuit(.didNotFinish(AppState.quitNote), reply: "", request: "Two", entryID: nil)
        quitPoster.permissionNow = .notAsked
        quitting.refreshPermission()
        _ = await waitUntil(2) { quitting.permission == .notAsked }
        quitting.requestEndedAtQuit(.didNotFinish(AppState.quitNote), reply: "", request: "Three", entryID: nil)
        check("at quit, a notification goes only if the chat can't be seen and macOS already allows it",
              quitPoster.postedAtQuit.map(\.notice.subtitle) == ["Two"] && quitPoster.timesAsked == 0 && quitPoster.posted.isEmpty,
              otherwise: "\(quitPoster.postedAtQuit.map(\.notice))")

        // The real check of the chat: closed when hidden.
        state.notifier.chatVisibility = realVisibility
        state.hidePanel()
        check("a hidden chat counts as closed", realVisibility() == .closed)
        state.showPanel(focus: false)
        info("the chat on screen counts as", "\(realVisibility())")
        // Covered by another window: open, but unseen. Only while the screen is on, to see it at all.
        if await waitUntil(2, { realVisibility() == .seen }) {
            let cover = NSWindow(contentRect: panel.window.frame.insetBy(dx: -30, dy: -30), styleMask: .borderless,
                                 backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false
            cover.level = NSWindow.Level(rawValue: panel.window.level.rawValue + 1)
            cover.backgroundColor = .black
            cover.isOpaque = true
            cover.ignoresMouseEvents = true
            cover.orderFrontRegardless()
            let covered = await waitUntil(3) { realVisibility() == .unseen }
            cover.orderOut(nil)
            let uncovered = await waitUntil(3) { realVisibility() == .seen }
            check("a chat covered by another window counts as unseen, and as seen again once uncovered", covered && uncovered,
                  otherwise: "covered \(covered), uncovered \(uncovered)")
        } else {
            skip("a chat covered by another window counts as unseen", "the chat can't be seen just now, such as while the display sleeps")
        }

        // A fresh start has both switches on.
        let suiteName = NSTemporaryDirectory() + "wingsuit-fresh-history-\(getpid())"
        if let freshDefaults = UserDefaults(suiteName: suiteName) {
            let freshState = AppState(defaults: freshDefaults)
            check("on a new Mac, history and notifications are on, and nothing is saved yet",
                  freshState.history.isOn && freshState.notifier.isOn && freshState.savedRequests.items.isEmpty)
            freshDefaults.removePersistentDomain(forName: suiteName)
        }
        state.history.clear()
    }
}
