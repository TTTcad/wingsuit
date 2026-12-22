import AppKit

// “Teach Wingsuit…” as the rest of the app goes along with it: what makes way for it and comes back
// afterwards, its bar, and what becomes of the request.

extension AppState {
    /// What was open when teaching began. It was in the way, and comes back once that is over.
    enum TeachingBringsBack {
        case nothing, chat, settings
    }

    /// Called once, from `start`.
    func connectTeaching() {
        teaching.watcher.senses = .live(capturer: router.capturer) { [weak self] in self?.offLimits.bundleIDs ?? [] }
        teaching.watcher.offLimitsApps = { [weak self] in self?.offLimits.bundleIDs ?? [] }
        teaching.writer.cliPath = { [weak self] in self?.setup.cliPath }
        // The model the user's requests go to, or else whichever Claude Code has.
        teaching.writer.models = { [weak self] in
            let fallback = AutoModels.fallback
            let models = [self?.concreteModel, fallback.full, fallback.quick].compactMap { $0 }
            return models.enumerated().filter { models.firstIndex(of: $0.element) == $0.offset }.map(\.element)
        }
        teaching.onAnswer = { [weak self] failure in
            guard let self else { return }
            switch failure?.kind {
            case nil:
                // As after any answer. And should the sign-in have been turned down before, it works again.
                if self.setup.signInRejected { self.setup.trySignInAgain() }
                self.setup.noteSignInWorks()
            case .signedOut?, .noAccess?:
                // As for any request: the checklist then says what to do. The notes wait meanwhile.
                self.setup.noteSignInRejected(lacksPlan: failure?.kind == .noAccess)
                self.refreshClaudeSoon()
            default:
                break
            }
        }
        teaching.onStage = { [weak self] stage in self?.teachingStageChanged(stage) }
        router.learnTask = { [weak self] in self?.willTeachAfterTurn() ?? .failure("Wingsuit is closing.") }
        teachingMark.follow(teaching.$stage.map { $0 == .watching }, accent: $accent)
    }

    // MARK: Beginning

    /// "Teach Wingsuit…", wherever it is chosen. Returns whether Wingsuit watches now.
    @discardableResult
    func startTeaching() -> Bool {
        if case .saved = teaching.stage { teaching.cancel() }
        guard !teaching.isActive else {
            teaching.callAttention()
            return false
        }
        guard phase == .idle else {
            showPanel(focus: false)
            noteInChatOnce(TeachWording.busy)
            return false
        }
        setup.refreshPermissions()
        guard setup.isReady else {
            // The checklist says what is missing, such as Accessibility, without which nothing can be noted.
            showPanel(focus: false)
            return false
        }
        // Better now than once the task is done.
        guard !savedRequests.isFull else {
            tellSavedRequestsAreFull()
            return false
        }
        // Nothing of Wingsuit's own happens in the middle of the task, and what comes to the front from now on is the user's doing.
        makeWayForSomethingNew()
        router.background.front.stop()
        let settings = NSApp.windows.first { $0 is SettingsWindow && $0.isVisible }
        teaching.bringsBack = settings != nil ? .settings : panel?.isVisible == true ? .chat : .nothing
        // Wingsuit's own windows would be in the way, and the keyboard is the user's app's.
        settings?.close()
        hidePanel()
        teaching.start()
        return true
    }

    /// “Watch me do this”, typed or spoken: Wingsuit does that itself, at once. Returns whether the words were for that.
    /// About something attached, they are for Claude.
    func startsTeaching(_ words: RequestWords, takesAttachments: Bool) -> Bool {
        guard words.areTheUsers, phase == .idle, setup.isReady, !teaching.isActive, TeachPhrase.isMeant(by: words.text),
              !takesAttachments || tray.isEmpty || panel?.isVisible != true else { return false }
        startTeaching()
        return true
    }

    /// Claude's learn_task tool: the user asked for it in other words. Watching begins once Claude's turn is over, as it
    /// is the user's hands that count.
    private func willTeachAfterTurn() -> MCPToolResult {
        guard !savedRequests.isFull else {
            return .failure("Wingsuit keeps up to \(SavedRequestList.limit) saved requests, and there is no room for another. Tell the user to delete one in Wingsuit's Settings, under Saved, and then to ask again.")
        }
        teaching.beginsAfterTurn = true
        return .text("Wingsuit starts to watch as soon as your turn is over. End it now: tell the user in one short sentence to go ahead, and to click Done when they have finished.")
    }

    /// Whether the user is just saying something to Wingsuit or typing it in the chat, or something simple is being done for them.
    private var userIsTellingSomething: Bool { voiceState != .off || instant.isRunning || (panel?.isKey == true && !draft.trimmed.isEmpty) }

    /// Claude's turn is over. `isDone`: neither stopped nor failed. Whoever is just saying or typing something is heard out first:
    /// watching would cut them off, and their words are a request of their own, after which nothing begins by itself any more (`begin`,
    /// `doInstantly`).
    func teachAfterTurnIfAsked(isDone: Bool) {
        guard teaching.beginsAfterTurn else { return }
        guard isDone else { return teaching.beginsAfterTurn = false }
        guard !userIsTellingSomething else {
            Task {
                while userIsTellingSomething { await snooze(0.05) }
                if phase == .idle { teachAfterTurnIfAsked(isDone: true) }
            }
            return
        }
        teaching.beginsAfterTurn = false
        startTeaching()
    }

    // MARK: Meanwhile

    /// While the user shows a task, or the request that comes of it isn't saved yet, nothing else begins: Claude would work
    /// in the middle of what the user is doing. Returns true if it is so, after saying why.
    func teachingIsInTheWay() -> Bool {
        if case .saved = teaching.stage { teaching.cancel() }
        guard teaching.isActive else { return false }
        if panel?.isVisible == true {
            setHint(Hint(text: teaching.isWatching ? TeachWording.watchingHint : TeachWording.unfinishedHint), seconds: 6)
        }
        teaching.callAttention()
        return true
    }

    /// Keys pressed while a card has the keyboard. Returns true if the key was used up.
    func handleKeyInTeaching(_ event: NSEvent, in window: NSWindow) -> Bool {
        // An input method is in the middle of putting a character together: every key is meant for it.
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        // Held down a little long, the key comes again. That is still one press.
        if event.keyCode == NamedKey.escape.keyCode { return event.isARepeat ? teaching.isActive : teaching.escapePressed() }
        return HistoryDialogs.performEditShortcut(event, in: window)
    }

    // MARK: The bar and the cards

    private func teachingStageChanged(_ stage: TeachingCenter.Stage) {
        // “Hey Wingsuit” waits meanwhile, and so does the microphone.
        updateWakeListening()
        // An app that says what is in its windows since Claude has worked there goes on with that: the steps go by it, too.
        if stage == .watching { router.background.switches.keep() } else { router.background.switches.turnOffLater() }
        guard stage != .off else {
            teaching.panel?.window.allowsKeyStatus = false
            teaching.panel?.hide()
            if !overlay.hasHighlights { panel?.avoid([]) }
            bringBackAfterTeaching(focus: false)
            return
        }
        let bar = teaching.panel ?? makeTeachingPanel()
        teaching.panel = bar
        // While the user does the task, the keyboard is theirs: a click on Done doesn't take it from the field they are in.
        bar.window.allowsKeyStatus = stage != .watching
        switch stage {
        case .off: break
        case .watching, .reviewing(why: .some), .failed, .written:
            // They may be typing elsewhere by now. If the card has the keyboard, it keeps it.
            bar.show(focus: false)
        case .reviewing(why: nil), .writing:
            // They have just pressed Done, or Continue.
            bar.show(focus: true)
        case .saved(let saved):
            // Nothing more to do here: the keyboard goes back to the app the user is in.
            bar.releaseKeyboard()
            bar.show(focus: false)
            wasSavedAfterTeaching(saved)
        }
        makeRoomForTeaching()
    }

    /// The chat and this bar have the same place to begin with. While both are there, the chat makes room.
    func makeRoomForTeaching() {
        guard teaching.isActive, let bar = teaching.panel, bar.isVisible else { return }
        panel?.avoid([bar.window.frame])
    }

    private func makeTeachingPanel() -> PanelController {
        let made = PanelController(defaults: defaults, homeKey: "teachingBarHome")
        made.setWidth(TeachRootView.width(at: chatSize), keepingCentre: false)    // what its saved place is for
        made.setContent(TeachRootView(app: self, teaching: teaching))
        return made
    }

    /// The bar and the cards measured themselves. Their middle stays where it is.
    func teachingSizeChanged(_ size: CGSize) {
        teaching.panel?.setWidth(size.width, keepingCentre: true)    // the chat size was changed
        teaching.panel?.setContentHeight(size.height)
        makeRoomForTeaching()
    }

    private func bringBackAfterTeaching(focus: Bool) {
        let what = teaching.bringsBack
        teaching.bringsBack = .nothing
        switch what {
        case .nothing: break
        case .chat: showPanel(focus: focus)
        case .settings: openSettings(at: .saved)
        }
    }

    // MARK: The request

    /// The Save button. It is a saved request like any other, for Do it for me.
    func saveTaughtRequest() {
        // One that is too long would lose its end.
        guard teaching.stage == .written, !TeachWording.isTooLong(teaching.request) else { return }
        switch savedRequests.add(name: teaching.name, text: teaching.request, mode: AssistMode.act.rawValue) {
        case .added(let saved):
            // That it was taught, and nothing of what was noted.
            history.add(.taught(saved.name, id: saved.id, mode: saved.mode))
            teaching.wasSaved(as: saved)
        case .alreadySaved(let existing):
            teaching.problem = TeachWording.alreadySaved(existing.name)
        case .full:
            teaching.problem = TeachWording.noRoom
        case .empty:
            break    // the button is off
        }
    }

    /// Where the user came from says that it is saved: the chat shows it among the requests, and Settings in the list.
    /// Otherwise the bar does, for a few seconds.
    private func wasSavedAfterTeaching(_ saved: SavedRequest) {
        switch teaching.bringsBack {
        case .settings:
            teaching.cancel()
        case .chat:
            teaching.bringsBack = .nothing
            teaching.cancel()
            showPanel(focus: true)
            setHint(Hint(text: "\(TeachWording.saved(saved.name)). \(TeachWording.savedDetail)", isNews: true), seconds: 10)
        case .nothing:
            Task {
                await snooze(TeachingCenter.savedStays)
                if self.teaching.stage == .saved(saved) { self.teaching.cancel() }
            }
        }
    }

    /// "Try It Now", once it is saved.
    func tryTaughtRequest() {
        guard case .saved(let saved) = teaching.stage else { return }
        teaching.cancel()
        runSavedRequest(saved)
    }

    /// "Setup Checklist…", when Claude Code turns out not to be ready. The notes wait.
    func showSetupWhileTeaching() {
        showPanel(focus: false)
        refreshClaudeSoon()
    }
}

extension TeachingCenter {
    /// How long the bar says that the request is saved, in seconds.
    static let savedStays = 8.0
}

extension MenuController {
    /// While Wingsuit watches, or what comes of it isn't saved yet: the way to end it, at the top of the menu.
    static func addTeachingItems(to menu: NSMenu, app: AppState) {
        let teaching = app.teaching
        if case .saved = teaching.stage { return }
        guard teaching.isActive else { return }
        if teaching.isWatching {
            menu.addItem(ActionMenuItem(TeachWording.menuDone, enabled: teaching.stepCount > 0) { teaching.finishWatching() })
        }
        menu.addItem(ActionMenuItem(TeachWording.menuCancel) { teaching.cancel() })
        menu.addItem(.separator())
    }
}
