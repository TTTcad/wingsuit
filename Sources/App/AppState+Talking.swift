import AppKit

// Talking to Claude while it works. What the user says or types then goes to Claude as part of the same request, stops
// it, or answers its question. Claude gives way meanwhile: see TalkGate.swift, and ToolRouter+Talking.swift for its actions.

extension AppState {
    /// What the chat says Claude is doing, until it has read what was added and goes on.
    static let takingInLine = "Taking that into account…"
    /// While something Claude was about to do waits for the user.
    static let waitingForYouLine = "Waiting for you to finish…"
    static let missedTheEndHint = "Claude may have missed the end. Check the text, then press Return."
    /// A “yes” allows nothing when it may have been the start of more, or was begun before the question was there.
    static let sayItAgainHint = "Say it once more to be sure, or use the buttons."
    /// Nor does something close to it, such as “yes, send it” or “sounds good”.
    static let plainAnswerHint = "Say just “yes” or “no”, or use the buttons."
    /// Typing never allows anything: only the button does, or saying yes.
    static let clickAllowHint = "To say yes, click Allow."
    /// What was added never reached Claude, and is in the text field again.
    static let notReadHint = "Claude didn’t get to what you added. It’s here again, ready to send."
    /// macOS asks about the microphone the first time: not in the middle of what Claude does.
    static let voiceLaterHint = "The first time you talk, macOS asks about the microphone. Try it once Claude is done, or type here."

    /// Called once, from `start()`.
    func connectTalking() {
        let talk = router.talk
        talk.handOver = { [weak self] in await self?.handOverAdditions() }
        talk.takeKeyboardBack = { [weak self] in await self?.takeKeyboardFromChat() }
        talk.onWaitingChanged = { [weak self] waits in self?.claudeWaitsForUser = waits }
        let handBack = router.handKeyboardBack
        router.handKeyboardBack = { [weak self] in
            await self?.takeKeyboardFromChat()
            return await handBack()
        }
        session.hasMessagesClaudeHasNotRead = { [weak self] in self.map { $0.router.talk.additions.areUnread || $0.reportsMessageID != nil } ?? false }
        session.onInterruptAnswered = { [weak self] answer in self?.interruptAnswered(answer) }
    }

    /// The line beside the Stop button.
    var workingLine: String {
        if needsScreen { return BackgroundWording.needsScreen + "…" }
        return claudeWaitsForUser && phase == .working ? Self.waitingForYouLine : statusLine.isEmpty ? "Working…" : statusLine
    }

    /// What the chat says Claude is doing now: `usual`, or that it takes in what the user added, until it has.
    func status(_ usual: String) -> String {
        router.talk.hasWordsForClaude ? Self.takingInLine : usual
    }

    // MARK: Saying something

    /// Words were made out while Claude works: from now on it starts nothing until it is known what they come to. Returns
    /// true if they stopped it: “Hey Wingsuit, stop” does without waiting for the end of listening.
    func heardWhileWorking(_ words: String) -> Bool {
        guard phase == .working else {
            voiceInput.quietThatEnds = nil    // it is a request of its own by now, and may go on after a pause
            return false
        }
        router.talk.heard(words: !words.trimmed.isEmpty)
        if voiceSource == .wakeWord, stopsNow(words) {
            stopByVoice()
            return true
        }
        voiceInput.quietThatEnds = SaidWhileWorking.quietThatEnds(words)
        return false
    }

    /// Whether what was heard is no request, and nothing for Claude: “yes” or “no” to a question, “stop” while it works, or “never mind”.
    func isForWingsuitItself(_ heard: String) -> Bool {
        let words = spokenRequest(heard, from: voiceSource).words
        if WakePhrase.asksNothing(words, saidWords: false, secondsAfterTurn: nil) { return true }
        guard phase == .working else { return false }
        if case .addition = SaidWhileWorking.of(words, question: approval?.action) { return ApprovalPhrase.answer(in: words) != nil }
        return true
    }

    /// Whether what was heard says yes to Claude's question.
    func allowsWhatClaudeAsks(_ heard: String) -> Bool {
        guard phase == .working, let approval, case .allow = SaidWhileWorking.of(spokenRequest(heard, from: voiceSource).words, question: approval.action) else { return false }
        return true
    }

    /// What “stop” comes to after “Hey Wingsuit”: with simple things done instantly, it may be the start of “stop the music”.
    func stopHeard(_ words: String) -> StopHeard? {
        StopHeard.of(words, knowing: doesSimpleThingsInstantly ? instantContext(spoken: true) : nil)
    }

    /// Whether `words`, said after “Hey Wingsuit”, stop Claude now. If they only may, it is stopped in a moment, whatever is
    /// still heard then: a voice nearby could go on for long.
    private func stopsNow(_ words: String) -> Bool {
        stopTimer?.cancel()
        guard let heard = stopHeard(words), heard != .somethingElse else {
            stopHeardAt = nil
            return false
        }
        let now = SpeechController.clock(), since = stopHeardAt ?? now
        guard case .soon(let seconds) = heard, now < since + seconds else { return true }
        stopHeardAt = since
        let serial = voiceSerial
        stopTimer = Task {
            await snooze(since + seconds - now)
            guard !Task.isCancelled, self.voiceSerial == serial else { return }
            self.stopByVoice()
        }
        return false
    }

    /// The user has said something while Claude works. `alone`: only that counts, and what had been typed in the chat stays
    /// there. `question`: the one on screen when they began to say it.
    func finishedTalkingWhileWorking(_ text: String, isComplete: Bool, alone: Bool, typedBefore: String, question: UUID?) {
        // Unless it is something to add, what had been typed stays there.
        draft = typedBefore
        if approval?.id != question, let allowed = ApprovalPhrase.answer(in: text) {
            // Answered with the buttons meanwhile, or not in time: it is about nothing any more.
            guard approval != nil else { return Log.write("An answer to a question that is gone") }
            // Another question came up while the user was talking. They may not have seen it, so “yes” allows nothing.
            if allowed { return setHint(Hint(text: Self.sayItAgainHint), seconds: 8) }
        }
        var said = SaidWhileWorking.of(text, question: approval?.action)
        // Said before that question was there, it is about something else: Claude hears it.
        if said == .almostAllow, approval?.id != question { said = .addition(text.trimmed) }
        switch said {
        case .nothing:
            break
        case .stop:
            if takesBackNextModel(text, spoken: true) { return typingEndedUnlessMoreIsWritten() }
            stop()
        case .almostAllow:
            setHint(Hint(text: Self.plainAnswerHint), seconds: 8)
        case .allow:
            // Only one of the two recognitions heard a “yes”: that allows nothing. A mumble can sound like one.
            let isCertain = !voiceInput.isDisputed || voiceInput.otherReading.flatMap { ApprovalPhrase.answer(in: spokenRequest($0, from: voiceSource).words) } == true
            guard isComplete, isCertain else { return setHint(Hint(text: Self.sayItAgainHint), seconds: 8) }
            Log.write("The user said yes to the question")
            resolveApproval(.allowed)
        case .dontAllow:
            Log.write("The user said no to the question")
            resolveApproval(.denied)
        case .addition(let said):
            // Half of it can mean something else altogether: the user has a look at it first. Claude waits as for
            // someone typing. So also while an attachment is still being added.
            let isLoading = panel?.isVisible == true && tray.isLoading
            guard isComplete, !isLoading else {
                draft = Self.joined(typedBefore, said)
                draftIsForTurn = true
                showPanel(focus: false)
                setHint(Hint(text: isComplete ? AttachmentTray.stillLoadingHint : Self.missedTheEndHint), seconds: 12)
                typeWhileWorking()
                return
            }
            var words = RequestWords(alone ? said : Self.joined(typedBefore, said))
            words.spoken = (alone ? nil : spokenWords(in: words.text)) ?? wordsJustSpoken
            if !alone { editDraft("") }
            // “Volume down” is done right here, and is nothing for Claude to take into account.
            if doInstantly(words, mode: alone ? mode : chatMode, takesAttachments: true, spoken: true) { return typingEndedUnlessMoreIsWritten() }
            if approval != nil { resolveApproval(.denied) }
            addToRequest(words, spoken: true)
        }
    }

    /// Return in the chat's text field, or its Send button, while Claude works.
    func submitWhileWorking() {
        var words = RequestWords(draft.trimmed)
        if words.text.isEmpty, !tray.isEmpty, panel?.isVisible == true {
            words = .madeUp(AttachmentRequests.standard(for: tray.attachments))
        }
        switch SaidWhileWorking.of(words.text, question: approval?.action) {
        case .nothing:
            return
        case .stop:
            editDraft("")
            if takesBackNextModel(words.text, spoken: false) { return router.talk.typingEnded() }
            stop()
        case .allow, .almostAllow:
            editDraft("")
            setHint(Hint(text: Self.clickAllowHint))
        case .dontAllow:
            editDraft("")
            resolveApproval(.denied)
            router.talk.typingEnded()
        case .addition:
            words.spoken = spokenWords(in: words.text)
            guard panel?.isVisible != true || !tray.isLoading else {
                return setHint(Hint(text: AttachmentTray.stillLoadingHint), seconds: 3)
            }
            editDraft("")
            if doInstantly(words, mode: chatMode, takesAttachments: true, spoken: false) { return router.talk.typingEnded() }
            if approval != nil { resolveApproval(.denied) }
            addToRequest(words, spoken: false)
        }
    }

    /// Adds something to the request in progress: it shows in the chat where it was said, and Claude gets it as soon as it can.
    /// `alreadyDone`: what was done of it instantly.
    func addToRequest(_ words: RequestWords, spoken: Bool, alreadyDone: InstantNotes.Thing? = nil) {
        instant.lastDone.forget()    // “undo that” is about what comes now
        // What is attached goes along while it shows, as with a request.
        let attached = panel?.isVisible == true ? tray.takeAll() : []
        let row = append(.user(words.shown), attachments: attached.map(\.label), isAddition: true)
        history.requestAddedTo(words.shown, rowID: row, attached: AttachedKinds(attached.map(\.kind)))
        turnWasSpoken = spoken    // whether Wingsuit listens on after the reply goes by what was said last
        if words.areTheUsers {
            router.userAdded(words.text)
            placeSaid = BackgroundWish.place(in: words.text) ?? placeSaid
        }
        router.talk.additions.add(Addition(rowID: row, text: words.text, attachments: attached, areTheUsersWords: words.areTheUsers,
                                              alreadyDone: alreadyDone, spoken: words.spoken))
        showStatus(Self.takingInLine)
        setHint(nil)
        Log.write("The user added something while Claude works (\(words.text.count) characters, \(attached.count) attachment(s))")
        // Claude goes on once it has read that. The chat keeps the keyboard, for what else there may be to say, until Claude
        // needs it (`takeKeyboardFromChat`) or the user goes elsewhere.
        typingEndedUnlessMoreIsWritten()
        // Usually it waits for a tool call to answer, or for the end of the turn. A tool that isn't Wingsuit's ends without
        // Wingsuit knowing beforehand: Claude Code gets it now, and passes it on then.
        if router.talk.additions.canGoNow { Task { await self.handOverAdditions() } }
    }

    /// What was typed has gone, or been done. Not if this was said out loud while half a sentence stands in the text field:
    /// the user is still at that.
    private func typingEndedUnlessMoreIsWritten() {
        if draft.trimmed.isEmpty { router.talk.typingEnded() }
    }

    // MARK: To Claude

    /// The longest a tool call's answer waits for Claude Code to say that it has read what it was just handed, in seconds.
    static let longestHandOver = 0.5
    /// Without word of it after this long, it is taken to have read that all the same: Claude must not be held back for ever.
    static let longestArrival = 10.0

    /// What waits goes to Claude Code. Done once Claude Code has read it, and all it was handed before, so that what is sent
    /// to it next by another way, such as the answer to a tool call, comes after; or after a moment, should it be slow.
    func handOverAdditions() async {
        if let message = sendAdditions() { noteArrival(of: message.id) }
        let deadline = Date().addingTimeInterval(Self.longestHandOver)
        while router.talk.additions.areOnTheirWay, Date() < deadline { await snooze(0.005) }
    }

    /// Notes when Claude Code has read a message it was sent, which can be after it has gone on without it.
    private func noteArrival(of messageID: String) {
        Task {
            if let process = claudeProcess, process.readsBack, process.answersControls {
                // It reads what it is sent in order: it has the words once it answers a question that came after them.
                _ = await session.control([ClaudeStream.settingsRequest()], timeout: Self.longestArrival)
            } else {
                await snooze(0.15)
            }
            router.talk.additions.arrived(messageID)
        }
    }

    /// Returns what was sent, or nil: nothing waits, or Claude Code is gone. Then it all waits on.
    private func sendAdditions() -> AdditionQueue.Message? {
        guard phase == .working, turnWasSent,
              let message = router.talk.additions.handOver(messageID: ClaudeStream.newMessageID()) else { return nil }
        // What it says here may never be read, so the next request says it again.
        let waits = WaitPrompts.tag(waiting.waits, now: Date())
        let content = AdditionQueue.content(message.additions, background: router.mode.mayOperate ? alwaysInBackground(typesOver: router.keysOnlyFor != nil) : nil,
                                            waiting: waits == conversationNotes.waiting ? nil : waits ?? WaitPrompts.nothingTag, done: instant.notes)
        do {
            try session.send(ClaudeStream.userMessageLine(content: content, id: message.id, whileWorking: true))
        } catch {
            router.talk.additions.takeBack(message)
            return nil
        }
        router.noteImagesSent(AttachmentMessage.screenshotsWorth(message.additions.flatMap(\.attachments),
                                                                 screenshotBytes: Screenshot.comfortableSize))
        Log.write("Handed what the user added to Claude Code (\(message.additions.count))")
        return message
    }

    /// What Claude Code says shows whether Claude has read what the user added. Called with everything it says, before that
    /// is dealt with. Returns whether Claude has just read something.
    func noteForAdditions(_ event: ClaudeEvent) -> Bool {
        guard phase == .working else { return false }
        var wasRead = false
        // The turn that was to begin with them has begun: whatever Claude says or does in it, it has read them by then.
        func awaitedTurnBegan() {
            guard awaitsAnotherTurn else { return }
            awaitsAnotherTurn = false
            router.talk.additions.anotherTurnBegan()
            wasRead = true
        }
        switch event {
        case .toolUse(let id, let name, _, let messageID):
            awaitedTurnBegan()
            if router.talk.additions.called(id, message: messageID, isOurs: ToolName(qualifiedName: name) != nil) { wasRead = true }
            if router.talk.additions.canGoNow { Task { await self.handOverAdditions() } }
        case .toolResult(let id, _):
            router.talk.additions.resultIsIn(id)
        case .assistantText(_, let messageID):
            awaitedTurnBegan()
            if router.talk.additions.claudeSpoke(message: messageID) { wasRead = true }
        case .messageTaken(let id):
            wasRead = router.talk.additions.taken(id)
            guard wasRead else { return false }    // not one of these: it says nothing about them
        case .sessionStarted, .retrying, .tidying(true):
            break
        case .turnFinished, .tidying(false), .modelsListed, .introduced, .planLimit, .permissionRequest, .unsupportedRequest:
            return false    // no sign that a turn is going on
        }
        awaitedTurnBegan()
        guard wasRead else { return false }
        // What an earlier no kept from being done, these words may ask for.
        router.userSaidMore()
        showStatus(status("Thinking…"))
        Log.write("Claude has read what the user added")
        return true
    }

    // MARK: The end of a turn

    /// A turn is over, but Claude has not read all the user said: the request goes on with another turn.
    func goOn(_ after: AdditionQueue.AfterTurn) {
        resolveApproval(.cancelled)    // a question whose tool call is over
        showStatus(Self.takingInLine)
        switch after {
        case .isOver:
            return
        case .anotherTurn(let isSure):
            awaitAnotherTurn(isSure: isSure)
        case .sendWaiting:
            if sendAdditions() != nil { return awaitAnotherTurn(isSure: true) }
            // Claude Code has just ended. The report of that says so, in a moment.
            failOnceClaudeCodeHasEnded()
        }
    }

    /// Something could not be sent to Claude Code. Usually the report of its end comes first, and says why.
    func failOnceClaudeCodeHasEnded() {
        let turn = turnCounter
        Task {
            await self.waitForExitReport()
            guard self.phase == .working, self.turnCounter == turn else { return }
            self.finishTurn(problem: "Claude Code stopped unexpectedly. Try again.")
        }
    }

    private func awaitAnotherTurn(isSure: Bool) {
        awaitsAnotherTurn = true
        anotherTurnSerial += 1
        let serial = anotherTurnSerial
        Task {
            await snooze(isSure ? self.router.talk.longestUntilAnotherTurn : self.router.talk.longestWhenUnsure)
            guard self.awaitsAnotherTurn, self.anotherTurnSerial == serial, self.phase == .working else { return }
            // What came before is answered. The words go back into the text field, so they must not go on by themselves.
            Log.write("Claude Code has not gone on with what the user added; it is withdrawn")
            self.withdrawAdditions()
            self.finishTurn()
        }
    }

    /// Makes sure that Claude Code forgets what it was handed and Claude has not read. The next request waits until it has.
    func withdrawAdditions() {
        let pending = sessionWork
        let handedOver = router.talk.additions
        sessionWork = Task {
            await pending?.value
            guard self.session.isAlive else { return }
            let answer = await self.session.control([ClaudeStream.interruptRequest], timeout: 2).first ?? nil
            guard let answer, answer.stillQueued?.isEmpty == true else {
                // An older Claude Code goes on with it all the same, or doesn't say.
                Log.write("Claude Code would go on with what was withdrawn; ending the process")
                return await self.session.stop()
            }
            // A turn that had just begun with it all the same is on its way out. The last it says must not come so late
            // that it is taken for the end of the next request.
            if !handedOver.isAllHandedOver(answer.withdrawn ?? []) { await snooze(0.5) }
        }
    }

    /// Claude Code says what became of a stop. Pressed between two turns, there was nothing to stop, and what the user had
    /// added, or what helpers report, no longer starts another: no more is coming.
    func interruptAnswered(_ answer: ControlAnswer) {
        let withdrawn = answer.withdrawn ?? []
        guard phase == .stopping, awaitsAnotherTurn && router.talk.additions.isAllHandedOver(withdrawn)
                || reportsMessageID.map({ id in withdrawn.contains { $0.caseInsensitiveCompare(id) == .orderedSame } }) == true else { return }
        session.nothingToInterrupt()
        finishTurn(stopped: true)
    }

    /// The request is over without Claude having read this: it goes back into the text field, ahead of what is there.
    func putBack(_ unread: [Addition]) {
        guard !unread.isEmpty else { return }
        Log.write("What the user added was not read; it is put back")
        tray.putBack(unread.flatMap(\.attachments))
        for done in unread.compactMap(\.alreadyDone) { instant.notes.add(done) }
        draft = Self.lines(Self.usersWords(unread) + [draft])
        for one in unread where one.areTheUsersWords { noteSpoken(one.text, one.spoken) }
        setHint(Hint(text: Self.notReadHint), seconds: 12)
    }

    /// The user's own words among these, and not those Wingsuit made up for attachments sent without any.
    static func usersWords(_ additions: [Addition]) -> [String] {
        additions.filter(\.areTheUsersWords).map(\.text)
    }

    /// Each on a line of its own, without those that are empty.
    static func lines(_ texts: [String]) -> String {
        texts.filter { !$0.trimmed.isEmpty }.joined(separator: "\n")
    }

    // MARK: Typing in the chat while Claude works

    /// The user clicked in the chat's text field, or opened the chat with the shortcut to type. Claude gives way before the
    /// chat gets the keyboard, so that nothing it is typing into the user's app ends up in the chat. While it works in the
    /// background, its keys go to one app alone: then the chat has the keyboard at once, and nothing waits for what is typed
    /// there (`ToolRouter.leavesUserAlone`). `justOpened`: with the shortcut, perhaps only to see how it is going.
    func typeWhileWorking(justOpened: Bool = false) {
        guard phase == .working, voiceState == .off, panel?.isVisible == true else { return }
        if justOpened { router.talk.opened() } else { router.talk.typed() }
        guard !typesWhileWorking else { return }
        typingSerial += 1
        guard !leavesScreenToUser else { return giveChatTheKeyboard() }
        let serial = typingSerial
        Task {
            // The key under way, and those that macOS is still passing on.
            let deadline = Date().addingTimeInterval(3)
            while self.router.input.isPressingKeys, Date() < deadline { await snooze(0.01) }
            await snooze(0.05)
            // Not if Claude goes on by now, as the user has allowed what it asked, or another request has begun.
            guard self.typingSerial == serial, self.phase != .stopping, self.router.talk.floor.isInTextField else { return }
            self.giveChatTheKeyboard()
        }
    }

    func giveChatTheKeyboard() {
        guard let panel, panel.isVisible else { return }
        // To write with their own input method, if that has made way for Claude's keys.
        router.input.restoreInputSource()
        typesWhileWorking = phase == .working
        panel.allowKeyboard()
        panel.show(focus: true)
    }

    /// The chat gives the keyboard back to the user's app, where Claude's keys go; or has lost it.
    func stopTypingWhileWorking() {
        typingSerial += 1
        router.talk.typingEnded()
        if typesWhileWorking { typesWhileWorking = false }
        if phase == .working { panel?.releaseKeyboard() }
    }

    /// Before Claude's keys go to the user's app: the user may have left the keyboard in the chat, as after sending something.
    /// Never while they are typing there: the keys wait for that (`InputController.keysMustWait`), and ask again then.
    func takeKeyboardFromChat() async {
        guard phase == .working, typesWhileWorking || panel?.isKey == true, !router.talk.isTyping else { return }
        Log.write("The keyboard goes back from the chat to the app in front")
        stopTypingWhileWorking()
        await snooze(0.05)    // macOS takes a moment to hand it over
    }
}
