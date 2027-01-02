import AppKit

// Instant commands: simple things, such as “open Safari”, “volume 40%” or “what’s 15% of 80?”, that Wingsuit does itself
// the moment they are asked for, without asking Claude. Typed or said, from a saved request or Do Again, they all come
// through `send`, which asks here first. What is understood is in Sources/Core/Instant*.swift, and InstantRunner does it.
extension AppState {
    /// Called once, from start().
    func connectInstantCommands() {
        instant.offLimitsApps = { [weak self] in self?.offLimits.bundleIDs ?? [] }
        instant.offLimitsAppForKeys = { [weak self] in self?.router.offLimitsAppForKeys()?.name }
        instant.letGoOfKeyboard = { [weak self] in await self?.handKeyboardToApp() ?? false }
        instant.keyboardIsFree = { [weak self] goesOnInTheApp in self?.takeKeyboardBack(goesOnInTheApp: goesOnInTheApp) }
        instant.chatIsInPictures = { [weak self] on in
            // Seen through rather than taken away, which would lose its place in front.
            self?.panel?.window.alphaValue = on ? 1 : 0
        }
        instant.carryOutOwn = { [weak self] action in
            switch action {
            case .model(let model): return await self?.use(model) ?? .stopped
            case .missingModel(let model, let others): return .failed(.noSuchModel(model, others: others))
            default:
                self?.carryOut(action)
                return .done(.none)
            }
        }
        instant.modelInUse = { [weak self] in self?.modelInUse }
        instant.goBackToModel = { [weak self] model in
            guard let self, self.phase == .idle else { return false }
            self.switchModel(to: model.id)
            return self.modelID == model.id
        }
        instant.nextModel = { [weak self] in self?.nextModel }
        instant.changeNextModel = { [weak self] model in
            guard let self, self.phase != .idle else { return false }
            self.nextModel = model
            return true
        }
        instant.frontChanges = { [weak self] app in self?.router.background.front.userAsks(for: app) }
        instant.timers = { [weak self] in self?.instantTimers }
        instantTimers = InstantTimers(
            start: { [weak self] seconds, label in self?.startInstantTimer(seconds: seconds, label: label.isEmpty ? nil : label) ?? false },
            cancel: { [weak self] in self?.stopInstantTimer() },
            knowsWhich: { [weak self] in (self?.timersToCancel.count ?? 0) <= 1 })
        // While someone is talking: a whole command goes after a shorter quiet than other words.
        speech.quietForCommand = { [weak self] in self?.quietForWhatIsSaid() }
        wakeListener.quietForCommand = { [weak self] in self?.quietForWhatIsSaid() }
        speech.mayBecomeCommand = { [weak self] in self?.mayBecomeCommand() ?? false }
        wakeListener.mayBecomeCommand = { [weak self] in self?.mayBecomeCommand() ?? false }
        wakeListener.stopHeard = { [weak self] words in self?.stopHeard(words) }
        guard !SafeMode.isOn else { return }
        instant.catalog.start()
        instant.hands.prepare()
    }

    // MARK: Whether something is one

    /// A question of Claude's counts as waiting for its answer this long, in seconds. After that, “open Safari” is about Safari.
    static let secondsToAnswerClaude = 180.0
    /// And its reply, or what it did, is what “that” stands for this long.
    static let secondsClaudeIsMeant = 120.0

    /// Claude has asked the user something with its last reply, and what they say now may be the answer.
    var claudeAwaitsAnswer: Bool { canBeAnswered(claudeAskedAt) }

    /// Whether what Claude asked then still waits for its answer.
    func canBeAnswered(_ askedAt: Date?) -> Bool {
        askedAt.map { Date().timeIntervalSince($0) + secondsAhead < Self.secondsToAnswerClaude } ?? false
    }

    /// Where Claude and its helpers work in the background, while the user has the screen.
    private var claudesPlaces: [ClaudesPlace] {
        guard phase == .working, leavesScreenToUser, !needsScreen else { return [] }
        func place(_ bundleID: String?, _ processID: pid_t?) -> ClaudesPlace {
            ClaudesPlace(app: bundleID, isUsualBrowser: bundleID?.lowercased() == instant.hands.usualBrowser?.bundleID.lowercased(),
                         hasUser: processID.map { router.background.front.userIsIn($0, router.backgroundHooks) } ?? false)
        }
        let own = router.background.place.map { place($0.app.bundleID, $0.app.processID) } ?? ClaudesPlace()
        return [own] + helperCenter.apps.map { place($0.bundleID, $0.processID) }
    }

    /// The change to files that “undo that” may be about: when Claude made it, and when it was done with that request.
    /// One that is still being made, or ending after Stop, will be the last: Claude hears that it has to wait for it, and ⌘Z isn't meant.
    private var filesChange: (at: Date, endedAt: Date?)? {
        files.underWay.map { ($0.beganAt, $0.endedAt) } ?? files.undoable.first.map { ($0.madeAt, $0.endedAt) }
    }

    /// What was done right here just before, for as long as “undo that” and “now close it” are about that. Not while Claude works, when
    /// they are for Claude, but for a model that is to come next; nor once it has done something since.
    private var justDone: InstantJustDone? {
        guard !instant.isRunning else { return nil }
        let now = Date().addingTimeInterval(secondsAhead)
        // A question of Claude's that has come or gone since is what “cancel that” is about.
        guard phase == .idle else { return approval?.id == questionBesideNextModel ? instant.lastDone.meantWhileWorking(at: now) : nil }
        let filesAt = files.isWorking ? .distantFuture : filesChange.map { max($0.at, $0.endedAt ?? $0.at) }
        return instant.lastDone.meant(at: now, claudeEndedAt: secondsSinceClaude.map { now.addingTimeInterval(-$0) }, filesChangedAt: filesAt, work: instant.hands.usersWork)
    }

    /// `choosesModel`: whether it matters what has been said of models.
    private func instantSituation(mode requestMode: AssistMode, hasAttachments: Bool, choosesModel: Bool) -> InstantRules.Situation {
        let isWaiting = approval != nil || stepIsWaiting || followUpIsPlanned
        let hasJustReplied = secondsSinceClaude.map { $0 < Self.secondsClaudeIsMeant } ?? false, question = openQuestion
        let talk = choosesModel ? ModelTalk(exchange: latestExchange, question: question ?? (hasJustReplied ? questionInReply : nil),
                                            told: String(turnTexts.joined(separator: "\n").suffix(4_000)), isIdle: phase == .idle && !isWaiting, offered: modelChoices)
            : ModelTalk()
        let justDone = self.justDone
        let undoKeyAt = instant.notes.things.last { $0.isForUndoKey }?.date
        let change = filesChange
        let undo = change.map { InstantRules.undoIsForFiles(changedAt: $0, endedAt: $1, undoKeyAt: undoKeyAt,
                                                            now: Date().addingTimeInterval(secondsAhead), seconds: Self.secondsClaudeIsMeant) }
        return InstantRules.Situation(mode: requestMode, ask: askLevel, isWorking: phase != .idle, claudesPlaces: claudesPlaces,
                               isWaitingForUser: isWaiting, claudeAsked: question != nil,
                               asksToUndo: question.map(InstantAfterwards.isAsked) ?? false, talk: talk,
                               choseModelLast: justDone?.steps.first == [.model], claudeJustReplied: hasJustReplied,
                               claudeChangedFiles: undo?.alone ?? false, filesCanBeUndone: undo?.that ?? false,
                               undoKeyIsForSomethingElse: instant.notes.things.last.map { !$0.isForUndoKey && Date().timeIntervalSince($0.date) < Self.secondsClaudeIsMeant } ?? false,
                               undoIsThis: justDone?.undoIsThis ?? false, wentBack: justDone?.wentBack ?? false, hasAttachments: hasAttachments, hasTimers: instantTimers != nil, chatIsOpen: panel?.isVisible == true)
    }

    /// What `text` asks for, if all of it is something simple that can be done right here, now; nil if it is for Claude.
    func instantRequest(in text: String, mode requestMode: AssistMode, hasAttachments: Bool, spoken: Bool) -> InstantRequest? {
        guard doesSimpleThingsInstantly else { return nil }
        var context = instantContext(spoken: spoken)
        if let request = instantRequest(in: text, knowing: context, mode: requestMode, hasAttachments: hasAttachments) { return request }
        // “Undo”, where it isn't about what was just done here, is what it always is.
        guard context.justDone != nil else { return nil }
        context.justDone = nil
        return instantRequest(in: text, knowing: context, mode: requestMode, hasAttachments: hasAttachments)
    }

    private func instantRequest(in text: String, knowing context: InstantContext, mode requestMode: AssistMode, hasAttachments: Bool) -> InstantRequest? {
        guard let request = InstantParser.parse(text, knowing: context),
              // “Search for cats in the background”: Claude does that, where the user asked for it.
              request.commands.allSatisfy(\.leavesScreenAlone) || !BackgroundWish.isAsked(text),
              InstantRules.allows(request, in: instantSituation(mode: requestMode, hasAttachments: hasAttachments,
                                                                choosesModel: request.commands.contains(where: \.choosesModel))),
              instant.canDo(request.commands) else { return nil }
        return request
    }

    func instantContext(spoken: Bool) -> InstantContext {
        var context = instant.context(InstantLanguage(identifier: spoken && voiceLanguage != .system ? voiceLanguage.identifier : Self.userLanguage))
        context.models = modelChoices
        context.isSpoken = spoken
        context.justDone = justDone
        return context
    }

    /// Whether something is attached in the chat that would go with a request.
    private func hasAttachments(_ takesAttachments: Bool) -> Bool {
        takesAttachments && panel?.isVisible == true && !tray.isEmpty
    }

    /// What was said so far, with what it would be sent with, is a whole command: how long a quiet after it is enough. Nil for
    /// everything else, when there is more to it than words, and after “remind me in 20 minutes…”: of what?
    func quietForWhatIsSaid() -> CommandQuiet? {
        let text = draft.trimmed
        guard voiceState != .off, !text.isEmpty,
              let request = instantRequest(in: text, mode: modeForWhatIsSaid, hasAttachments: hasAttachments(true), spoken: true),
              !request.leavesOutWhat else { return nil }
        return InstantQuiet.quiet(for: request, words: text.split(whereSeparator: \.isWhitespace).count)
    }

    /// What was said so far is no whole command, but may be the beginning of one that goes at once, such as “volume”.
    func mayBecomeCommand() -> Bool {
        // While Claude works, hardly anything is done here, and in other modes nothing that goes at once.
        guard voiceState != .off, phase == .idle, doesSimpleThingsInstantly, modeForWhatIsSaid.mayOperate, !hasAttachments(true) else { return false }
        let text = draft.trimmed
        // Asked again and again while the quiet lasts, and it takes a while to tell.
        if let known = knownBeginning, known.text == text { return known.isOne }
        let isOne = InstantBeginnings.isOne(text, knowing: instantContext(spoken: true))
        knownBeginning = (text, isOne)
        return isOne
    }

    // MARK: Doing it

    /// Does what `words` ask for right here, without Claude, if it is that simple. Returns false if it is for Claude.
    /// With the chat closed it stays closed, and a pill at the top of the screen says what was done.
    @discardableResult
    func doInstantly(_ words: RequestWords, mode requestMode: AssistMode, takesAttachments: Bool, spoken: Bool) -> Bool {
        // What comes with a note for Claude, such as what was waited for, is Claude's.
        guard words.areTheUsers, words.keysOnlyFor == nil, words.context == nil,
              let request = instantRequest(in: words.text, mode: requestMode, hasAttachments: hasAttachments(takesAttachments),
                                           spoken: spoken) else { return false }
        // Only what kinds of things: never the words, nor which app or page.
        Log.write("Done instantly: \(request.commands.map(\.kind.rawValue).joined(separator: ", "))")
        // As with any other request. During Claude's turn, it is only something beside it.
        if phase == .idle { teaching.beginsAfterTurn = false }
        cancelVoice()
        setHint(nil)

        // A new conversation takes every row away, and the chat being there, or gone, says it all.
        if request.commands.count == 1, case .wingsuit(let action)? = request.commands.first, action.showsItself {
            instant.lastDone.forget()
            carryOut(action)
            if panel?.isVisible != true, let line = InstantWording.line(for: .wingsuit(action), .none, request.language) {
                tellInPill(line.text, isAnswer: false, hasFailed: false)
            }
            return true
        }

        guard let wordsRow = addInstantRow(.user(words.shown)) else { return true }
        history.instantRequestBegan(rowID: wordsRow, mode: requestMode)
        var row: UUID?
        var isOver = false
        Task {
            // Most are done before anyone could read this.
            await snooze(0.4)
            if !isOver { row = self.addInstantRow(.instant(.waiting), under: wordsRow) }
        }
        instant.start(request) { [weak self] report in
            isOver = true
            self?.instantRequestEnded(report, request: request, words: words, mode: requestMode, spoken: spoken, wordsRow: wordsRow, row: row)
        }
        return true
    }

    /// “Cancel that”, right after “Switching to Haiku once Claude is done”, is about that, and Claude goes on. “Stop”, “stop that” and “cancel” stop it.
    func takesBackNextModel(_ text: String, spoken: Bool) -> Bool {
        guard phase == .working, instantRequest(in: text, mode: mode, hasAttachments: false, spoken: spoken)?.commands == [.putBack([[.model]])] else { return false }
        return doInstantly(RequestWords(text), mode: mode, takesAttachments: false, spoken: spoken)
    }

    private func instantRequestEnded(_ report: InstantRunner.Report, request: InstantRequest, words: RequestWords,
                                     mode requestMode: AssistMode, spoken: Bool, wordsRow: UUID, row: UUID?) {
        let chatIsOpen = panel?.isVisible == true
        // Claude does better, and with the chat closed there is no button to ask it with: it gets the request now, as if it
        // had been sent there at first.
        let goesOn = report.isForClaude || (!chatIsOpen && report.failures.contains(where: \.isForClaude))
        if goesOn, !report.wasStopped, phase == .idle || phase == .working, voiceState == .off {
            let done = report.text.isEmpty ? nil : InstantNotes.Thing(date: Date(), request: words.text, outcome: report.text, more: InstantAfterwards.note(report.changes, report.opened))
            Log.write("What was to be done instantly goes to Claude")
            for id in [row, wordsRow].compactMap({ $0 }) { changeInstantRow(id, to: nil) }
            if phase == .working { return addToRequest(words, spoken: spoken, alreadyDone: done) }
            if let done { instant.notes.add(done) }
            if !sendToClaude(words, mode: requestMode, spoken: spoken, chatWasClosed: !chatIsOpen) {
                putInTextField(words, mode: requestMode)
                showPanel(focus: true)
            }
            return
        }

        // Claude is busy, or the user has moved on: what there is to say says so.
        let text = report.isForClaude && report.text.isEmpty ? InstantWording.text(for: .other, report.language) : report.text
        let hasFailed = report.hasFailed || report.isForClaude
        // “Undo that”, said next, is about this. Later on, nothing of it is kept, such as what the windows were called.
        let now = Date()
        instant.lastDone.note(request.commands, changes: report.changes, opened: report.opened, work: instant.hands.usersWork, at: now)
        instant.followOpened()
        knownBeginning = nil
        Task { [weak self] in
            await snooze(InstantLastDone.secondsItIsMeant)
            if self?.instant.lastDone.at == now { self?.instant.lastDone.forget() }
        }
        guard !text.isEmpty else {
            if let row { changeInstantRow(row, to: nil) }
            return
        }
        let offers = report.isForClaude || report.failures.contains(where: \.isForClaude)
        let line = InstantRow(text: text, state: hasFailed ? .failed : .done,
                              forClaude: offers ? InstantRow.Handover(words: words.text, mode: requestMode, spoken: words.spoken) : nil)
        if let row { changeInstantRow(row, to: .instant(line)) } else { addInstantRow(.instant(line), under: wordsRow) }

        let answers = request.commands.contains { $0.kind == .answer }
        // Some versions of macOS put the pill in the user's picture: macOS shows itself that it is ready to take one.
        let isInTheWay = !hasFailed && request.commands.contains(where: \.takesPictureNext)
        if !chatIsOpen, !isInTheWay { tellInPill(text, isAnswer: answers, hasFailed: hasFailed) }
        InstantPillController.announce(text)
        instant.notes.add(InstantNotes.Thing(date: Date(), request: words.text, outcome: text, isForUndoKey: request.commands.allSatisfy(\.isForUndoKey),
                                             more: InstantAfterwards.note(report.changes, report.opened)))
        if request.commands.contains(where: \.isWorthKeeping) {
            let problems = report.failures.map { InstantWording.text(for: $0, .english) }.joined(separator: " ")
            history.recordInstant(words.shown, mode: requestMode, spoken: spoken, reply: answers ? text : "", actions: report.actions,
                                  outcome: report.wasStopped ? .stopped : hasFailed ? .failed(problems) : .done)
        }
        // An answer to something said may be asked about further. After something that was done, there is nothing to say. Nor
        // while VoiceOver reads the answer out: the microphone would hear that.
        if spoken, answers, !hasFailed, !report.wasStopped, !instant.voiceOverIsOn(), request.commands.allSatisfy({ !$0.actsOnTheMac }) {
            listenOnAfterInstantAnswer()
        }
    }

    func tellInPill(_ text: String, isAnswer: Bool, hasFailed: Bool) {
        let seconds = InstantWording.pillSeconds(text, isAnswer: isAnswer || hasFailed)
        // The one that says where Claude works in the background is in the same place.
        backgroundPill.giveWay(for: seconds + InstantPillView.fadeDuration)
        instant.pill.show(text, seconds: seconds, hasFailed: hasFailed, accent: accent, scale: chatSize.scale)
    }

    /// The button beside something that didn't work: Claude gets the request, as it was made.
    func askClaudeInstead(_ rowID: UUID) {
        guard phase == .idle, let item = items.first(where: { $0.id == rowID }), case .instant(var line) = item.kind,
              let handover = line.forClaude else { return }
        line.forClaude = nil
        changeInstantRow(rowID, to: .instant(line))
        var words = RequestWords(handover.words)
        words.spoken = handover.spoken
        if !sendToClaude(words, mode: handover.mode, spoken: false, chatWasClosed: false) {
            putInTextField(words, mode: handover.mode)
        }
    }

    // MARK: Wingsuit itself

    private func carryOut(_ action: InstantOwnAction) {
        switch action {
        case .stop: stop()
        case .newConversation: startNewConversation()
        case .settings(let tab): if let tab { openSettings(at: tab) } else { openSettings() }
        case .history: historyUI.openHistory()
        case .mode(let chosen): mode = chosen
        case .hideChat: hidePanel()
        case .showChat: showPanel(focus: true)
        case .model, .missingModel: break    // see `use`
        }
    }

    /// The models to choose from, as the menu has them.
    var modelChoices: [ModelOption] { ModelCatalog.choices(listed: listedModels, auto: autoModels) }

    /// The one in use, by the name it is chosen by.
    private var modelInUse: ModelOption {
        ModelOption(id: modelID, title: choiceInUse(among: modelChoices)?.title ?? ModelCatalog.title(for: modelID, listed: listedModels), detail: "")
    }

    /// “Switch to Opus”. Of a model that may cost extra, the user is asked once, as in the menu.
    private func use(_ model: ModelOption) async -> InstantRunner.Outcome {
        func isInUse() -> Bool { modelID == model.id || choiceInUse(among: modelChoices)?.id == model.id }
        if !isInUse(), model.mayCostExtra, !hasAcceptedExtraCost(of: model.id) {
            // Not in the middle of what Claude does: the question would take the keyboard from it, and it would take it back.
            guard phase == .idle else { return .failed(.asksAboutCost(model.title)) }
            guard let agreesToExtraCost else { return .stopped }
            // Not from within a task: nothing else would go on while the question is there.
            let agrees = await withCheckedContinuation { answer in
                RunLoop.main.perform { MainActor.assumeIsolated { answer.resume(returning: agreesToExtraCost(model)) } }
            }
            guard agrees else { return .done(.modelStays(modelInUse.title)) }
        }
        if phase != .idle {
            nextModel = isInUse() ? nil : model
            questionBesideNextModel = approval?.id
            return .done(.model(isInUse: nextModel == nil, waits: true))
        }
        if isInUse() {
            // Asked for again, Auto gives the models Claude turned down another try.
            if model.id == ModelCatalog.autoID { retryAutoModels() }
            return .done(.model(isInUse: true, waits: false))
        }
        switchModel(to: model.id)
        return .done(.model(isInUse: false, waits: false))
    }

    // MARK: The keyboard

    /// Keys are about to be pressed that are meant for the app in front: neither the chat nor another window of Wingsuit's
    /// may have the keyboard. False if that can't be done.
    private func handKeyboardToApp() async -> Bool {
        chatHadKeyboard = panel?.isKey == true
        if chatHadKeyboard { panel?.releaseKeyboard() }
        guard await router.handKeyboardBack() else {
            takeKeyboardBack(goesOnInTheApp: true)
            return false
        }
        // macOS gives the keyboard back to the app in front.
        if chatHadKeyboard { await snooze(0.1) }
        return true
    }

    private func takeKeyboardBack(goesOnInTheApp: Bool) {
        // While Claude works, its typing must not land in the chat.
        guard phase == .idle else { return }
        panel?.allowKeyboard()
        if chatHadKeyboard, !goesOnInTheApp, panel?.isVisible == true { panel?.show(focus: true) }
        chatHadKeyboard = false
    }
}
