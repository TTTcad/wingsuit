import Foundation

// Helpers in the life of a request: see HelperCenter.swift.

extension AppState {
    /// Gives the helpers what they need of the app, and hears of them. Called once, before Claude Code can reach the tools.
    func connectHelpers() {
        HelperCenter.removeLeftovers()
        helperCenter.isOn = { [weak self] in self?.usesHelpers ?? false }
        helperCenter.cliPath = { [weak self] in self?.setup.cliPath }
        // A part that is worth a helper is no quick request.
        helperCenter.settings = { [weak self] in
            self?.launchSettings(quick: false) ?? ClaudeSettings(model: AutoModels.fallback.full, effort: .standard, tier: nil)
        }
        helperCenter.onChange = { [weak self] helpers in self?.showHelpers(helpers) }
        helperCenter.onEnded = { [weak self] helper, how, useID in self?.helperEnded(helper, how, useID: useID) }
        helperCenter.onPlanLimit = { [weak self] news in self?.planLimitChanged(news) }
    }

    /// Whether Claude has the tools for helpers. Kept on until it has heard of all it has, whatever the user switches meanwhile.
    var offersHelpers: Bool {
        usesHelpers && askLevel.allowsHelpers || phase != .idle && helperCenter.hasSomethingToTell
    }

    // MARK: In the chat

    /// Claude has announced start_helper or wait_for_helpers. Neither gets a row now: while helpers work, the chat has a line for each,
    /// and one that wasn't started is nothing for the user.
    func helpersCalled(_ tool: ToolName, id: String, name: String, input: JSONValue) {
        guard tool == .startHelper else { return showStatus(status(HelperWording.waiting(helpers.count))) }
        history.actionStarted(id: id, toolName: name, input: input)
        // The call itself comes by another way than its announcement: the helper may have ended by now.
        if let end = helperEnds[id] { history.actionEnded(id: id, state: end) }
        showStatus(status(ActionLabel.status(toolName: name, input: input)))
    }

    /// Now it gets its row, among what Claude did.
    private func helperEnded(_ helper: HelperOnShow, _ how: HelperEnd, useID: String?) {
        let state: TranscriptItem.ActionState = switch how {
        case .done: .done
        case .stopped: .stopped
        case .gaveUp, .outOfTime, .outOfSteps: .failed
        }
        append(.action(title: HelperWording.row(app: helper.app, label: helper.label), symbol: "person.2", state: state))
        guard let useID else { return }
        helperEnds[useID] = state
        history.actionEnded(id: useID, state: state)
    }

    // MARK: Between two turns

    /// Claude has ended its turn, but helpers are still at work, or it hasn't heard what they report. The request goes on until then.
    func goOnOnceHelpersAreDone() {
        resolveApproval(.cancelled)    // a question whose tool call is over
        textsBeforeTurn = turnTexts.count
        isBetweenTurns = true
        if helperCenter.isWorking { showStatus(HelperWording.waiting(helpers.count)) }
        Log.write("Claude's turn is over, and the request goes on until it has heard of its helpers")
        let turn = turnCounter
        func isStillSo() -> Bool { phase == .working && turnCounter == turn && isBetweenTurns }
        Task {
            while isStillSo(), helperCenter.isWorking, !router.talk.hasWordsForClaude { await snooze(0.1) }
            guard isStillSo() else { return }
            isBetweenTurns = false
            // The user's words first. What helpers report goes along with a later answer, or comes here again.
            if router.talk.hasWordsForClaude { return goOn(.sendWaiting) }
            sendReports()
        }
    }

    /// Tells Claude what its helpers report, in a message of Wingsuit's own that starts another turn.
    private func sendReports() {
        let reports = helperCenter.takeReports()
        guard !reports.isEmpty else { return finishTurn() }
        showStatus("Thinking…")
        let id = ClaudeStream.newMessageID()
        // With the tags the request had. What the user has changed since, Claude hears with the next one.
        let words = Prompts.userMessage(Prompts.helpersAreDone, mode: turnMode, ask: askLevelSent, time: Prompts.timeStamp(Date()),
                                        background: alwaysInBackground(typesOver: router.keysOnlyFor != nil))
        do {
            try session.send(ClaudeStream.userMessageLine(content: [AttachmentMessage.textBlock(words)] + reports.map(AttachmentMessage.block), id: id))
        } catch {
            // Claude Code has just ended. The report of that says so, in a moment.
            return failOnceClaudeCodeHasEnded()
        }
        router.talk.additions.sent(messageID: id)
        awaitTurnWithReports(id)
    }

    /// Not with `awaitAnotherTurn`: that turn begins with something the user said, which lifts an earlier no of theirs.
    private func awaitTurnWithReports(_ messageID: String) {
        reportsMessageID = messageID
        Task {
            await snooze(router.talk.longestUntilAnotherTurn)
            guard reportsMessageID == messageID, phase == .working else { return }
            Log.write("Claude Code has not gone on with what helpers report")
            withdrawAdditions()    // it must not begin with it later, all by itself
            finishTurn()
        }
    }

    /// Called with everything Claude Code says: most of it shows that a turn is going on.
    func noteForReports(_ event: ClaudeEvent) {
        guard reportsMessageID != nil else { return }
        switch event {
        case .sessionStarted, .assistantText, .toolUse, .toolResult, .retrying, .messageTaken, .tidying(true), .turnFinished:
            reportsMessageID = nil
        case .tidying(false), .modelsListed, .introduced, .planLimit, .permissionRequest, .unsupportedRequest:
            break
        }
    }
}
