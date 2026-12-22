import AppKit

// “Tell me when…” and timers, as the rest of the app uses them: what Claude's three tools do, telling the user,
// going on with what comes next, and the timers of instant commands. WaitingCenter.swift does the waiting.
extension AppState {
    /// Wires up what is waited for, and goes on with what was when Wingsuit closed. Called once, from `start`.
    func startWaiting() {
        let checker = QuickChecker(systemPrompt: WaitPrompts.checkSystem, what: "wait")
        checker.cliPath = { [weak self] in self?.setup.cliPath }
        checker.chosenModel = { [weak self] in self?.concreteModel ?? AutoModels.fallback.full }
        waiting.looker = PlaceLooker(capturer: router.capturer)
        waiting.ask = { [weak self] question, pictures in
            // The self-test never asks the real Claude.
            guard let self, !SafeMode.isOn else { return .failed(.other) }
            return await self.askWhetherItHappened(checker, question, pictures)
        }
        waiting.getReadyToAsk = { soon in
            guard !SafeMode.isOn else { return }
            if soon { checker.prepare() } else { checker.dropSpare() }
        }
        waiting.stopAsking = { checker.stopNow() }
        waiting.isAway = { [weak self] in self?.presence.absenceNow != nil }
        waiting.isAsleep = { [weak self] in self?.presence.isAsleep ?? false }
        waiting.lacks = { [weak self] in self?.whatWaitingLacks }
        waiting.refreshSetup = { [weak self] in self?.refreshClaudeSoon() }
        // As when a request is turned away: the checklist says what to do about it, and the watching goes on once that is done.
        waiting.signInRejected = { [weak self] lacksPlan in self?.setup.noteSignInRejected(lacksPlan: lacksPlan) }
        waiting.signInWorks = { [weak self] in self?.setup.noteSignInAccepted() }
        // While the user shows Wingsuit a task, what comes next waits as well, and isn't late for that.
        waiting.isBusy = { [weak self] in self.map { $0.isBusy || $0.teaching.isInUse } ?? false }
        waiting.mayGoOn = { [weak self] in self?.mayGoOnAfterWaiting ?? false }
        waiting.goOn = { [weak self] wait in self?.goOnAfterWaiting(wait) }
        waiting.tell = { [weak self] news, quietly in self?.tellOfWaiting(news, quietly: quietly) }
        waiting.hands = { [weak self] in
            // In the self-test only what the test does counts, never the keyboard and mouse of whoever is at the Mac.
            var hands = SafeMode.isOn ? Hands.away : Hands.now()
            hands.sinceTypingInChat = self?.secondsSinceTypingInChat
            return hands
        }
        // As `begin` has it: what the user keeps the screen for doesn't take it from them. Should Claude need it after all, or
        // open something for them to see, it waits for a pause in their typing then (`ToolRouter.whyNotSeenNow`).
        waiting.takesHands = { [weak self] wait in BackgroundWish.of(wait.then ?? "", always: self?.worksInBackground ?? false) == .none }
        waiting.follow(panel)
        if !SafeMode.isOn {
            let wakefulness = Wakefulness()
            waiting.stayAwake = { wakefulness.keep($0) }
        }
        router.carryOutWaiting = { [weak self] tool, arguments, stopped in
            await self?.carryOutWaiting(tool, arguments, stopped: stopped) ?? .failure("Wingsuit is closing.")
        }
        // macOS was to ring these while Wingsuit was closed.
        for wait in waiting.resume() { notifier.poster?.withdraw(id: Self.timerNoticeID(wait)) }
    }

    private func askWhetherItHappened(_ checker: QuickChecker, _ question: String, _ pictures: [Data]) async -> WatchVerdict {
        switch await checker.ask(question, jpegImages: pictures) {
        // None of the words it was given: it couldn't tell.
        case .answer(let text): return WaitPrompts.verdict(text) ?? .no
        case .failed(_, let kind): return .failed(kind)
        }
    }

    /// What is missing to look at the screen and ask Claude about it, if anything is.
    private var whatWaitingLacks: WaitHold? {
        if setup.signInSatisfied, !setup.needsUpdate, setup.canSeeScreen { return nil }
        return setup.hasCheckedCLI && setup.hasCLI && !setup.signInSatisfied ? .signedOut : .notSetUp
    }

    /// As Wingsuit quits: macOS rings the timers meanwhile, if it may.
    func shutDownWaiting() {
        let poster = notifier.permission == .allowed ? notifier.poster : nil
        let timers = waiting.shutDown(handsOver: poster != nil).compactMap { wait -> TimedNotice? in
            guard let due = wait.countdown?.due else { return nil }
            let words = WaitWording.whileClosed(wait)
            return TimedNotice(notice: DoneNotice(kind: .waited, title: words.title, subtitle: "", body: words.body, playsSound: true),
                               id: Self.timerNoticeID(wait), date: due)
        }
        if !timers.isEmpty { poster?.schedule(timers) }
    }

    private static func timerNoticeID(_ wait: Wait) -> String { "wingsuit-timer-\(wait.id)" }

    // MARK: Claude's tools

    /// watch_for, set_timer and stop_waiting.
    private func carryOutWaiting(_ tool: ToolName, _ arguments: ToolArguments, stopped: () -> Bool) async -> MCPToolResult {
        do {
            switch try WaitOrder.read(tool, arguments, now: Date()) {
            case .watch(let order): return try await startWatching(order, stopped: stopped)
            case .timer(let order): return try await setTimer(order, stopped: stopped)
            case .stop(let ids): return stopWaiting(ids)
            }
        } catch {
            return .failure(ToolRouter.explanation(of: error))
        }
    }

    private func startWatching(_ order: WatchOrder, stopped: () -> Bool) async throws -> MCPToolResult {
        guard order.then == nil || router.mode.mayOperate else { return .failure(WaitPrompts.nothingAfterwards(in: router.mode)) }
        if let problem = waiting.noRoomToWatch { throw problem }
        guard let looker = waiting.looker else { return .failure("Wingsuit is closing.") }

        let place: WatchedPlace
        let picture: PlacePicture
        var others = 0
        if let app = order.app {
            if let offLimits = router.offLimitsApp(named: app) { return refusalToWatch(offLimits.name) }
            // Working in one of its windows in the background, Claude means that one, whichever the user has in front.
            let title = order.window ?? router.titleInBackground(of: app)
            var found = await looker.choose(app: app, titled: title)
            if order.window == nil, title != nil, case .failure(.noWindow) = found { found = await looker.choose(app: app, titled: nil) }
            switch found {
            case .success(let chosen):
                (place, picture, others) = (.window(chosen.window), chosen.picture, chosen.others)
            case .failure(.offLimits(let name)):
                return refusalToWatch(name)
            case .failure(.notOpen):
                return .failure(WaitPrompts.notOpen(app))
            case .failure(.noWindow(let name)):
                return .failure(WaitPrompts.noWindow(name, titled: order.window))
            case .failure(.cannotSee(let name, let trouble)):
                return .failure(WaitPrompts.cannotSee(name, trouble))
            case .failure(.notAllowed):
                return notAllowedToSee()
            }
        } else {
            place = .screen(router.displayID)
            switch await looker.look(at: place, closely: true) {
            case .seen(let seen): picture = seen
            case .notAllowed: return notAllowedToSee()
            case .cannotSee(let trouble): return .failure(WaitPrompts.cannotSee("", trouble))
            case .gone, .failed, .unsure: return .failure("macOS gave no picture of the screen. Try again.")
            }
        }
        guard !stopped() else { return .failure(ToolRouter.stoppedMessage) }
        let notifying = await notifier.canTellLater()
        guard !stopped() else { return .failure(ToolRouter.stoppedMessage) }
        // The user may have put it off limits just now.
        if case .window(let window) = place, !looker.maySend(place, takenWithout: picture.offLimits) { return refusalToWatch(window.appName) }

        let wait = try waiting.watch(order, at: place, first: picture)
        let said = WaitPrompts.watching(wait, others: others, notifying: notifying, now: wait.since)
        // Of the whole screen, Claude has a picture already.
        guard case .window = place, let jpeg = picture.jpegData() else { return .text(said) }
        router.noteImagesSent(1)
        return MCPToolResult(content: [.text(said), .image(base64: jpeg.base64EncodedString(), mimeType: "image/jpeg")], isError: false)
    }

    private func refusalToWatch(_ app: String) -> MCPToolResult {
        Log.write("Not done: watching a window of an off-limits app")
        return .failure(OffLimits.refusal(app))
    }

    private func notAllowedToSee() -> MCPToolResult {
        setup.refreshPermissions()
        return .failure(CaptureError.notPermitted.description)
    }

    private func setTimer(_ order: TimerOrder, stopped: () -> Bool) async throws -> MCPToolResult {
        guard order.then == nil || router.mode.mayOperate else { return .failure(WaitPrompts.nothingAfterwards(in: router.mode)) }
        let notifying = await notifier.canTellLater()
        guard !stopped() else { return .failure(ToolRouter.stoppedMessage) }
        let wait = try waiting.setTimer(order)
        return .text(WaitPrompts.timerSet(wait, notifying: notifying, now: wait.since))
    }

    /// `ids` nil: everything.
    private func stopWaiting(_ ids: [String]?) -> MCPToolResult {
        guard let ids else { return .text(WaitPrompts.stopped(waiting.stopAll(), left: [], now: Date())) }
        let stopped = ids.compactMap { waiting.stop($0) }
        guard !stopped.isEmpty else { return .failure(WaitPrompts.unknownIDs(ids, waits: waiting.waits, now: Date())) }
        return .text(WaitPrompts.stopped(stopped, left: waiting.waits, now: Date()))
    }

    // MARK: Telling the user

    /// A line in the chat, and a notification with a sound: they asked to be told, so that comes whatever the switch for
    /// done notifications says. Without notifications, the chat opens, and Wingsuit plays a sound of its own.
    /// `quietly`: only the line, as for what macOS told them while Wingsuit was closed.
    private func tellOfWaiting(_ news: WaitNews, quietly: Bool) {
        let telling = WaitWording.telling(news, now: Date())
        // Its Do It Now button is only in the chat. A timer that has rung has nothing to come back to.
        if telling.offer != nil { waiting.lastNewsAt = Date() }
        if telling.isInChat { tellInChat(telling) }
        guard !quietly else { return }
        Task {
            guard let poster = notifier.poster, await poster.permission() == .allowed else {
                waiting.lastNewsAt = Date()    // nothing else says it
                showPanel(focus: false)
                playAlertSound(.waited)
                return
            }
            // One sound for several that come at once.
            let sounds = waiting.steady() - waiting.soundedAt > 2
            if sounds { waiting.soundedAt = waiting.steady() }
            poster.post(DoneNotice(kind: .waited, title: telling.title, subtitle: "", body: telling.body, playsSound: sounds),
                        id: "wingsuit-waited-\(UUID().uuidString)")
            Log.write("Posted a notification (\(DoneNotice.Kind.waited.rawValue))")
            if notifier.chatVisibility() == .closed { waiting.hasNews = true }
        }
    }

    // MARK: Going on

    /// Whether Claude can start on what comes next: nothing is going on, and the user is in the middle of nothing.
    /// As Wingsuit opens, not before it has found Claude Code: the checklist would come up instead.
    private var mayGoOnAfterWaiting: Bool {
        phase == .idle && approval == nil && voiceState == .off && !stepIsWaiting && !followUpIsPlanned && !hotKeyIsSetAside
            && !areaPicker.isShowing && NSApp.modalWindow == nil && setup.hasCheckedCLI
            // What is being done instantly was asked for just now, and goes first.
            && !instant.isRunning && !teaching.isInUse
    }

    /// “Never mind”, “stop” or “cancel”, said or typed while Claude is about to go on by itself with something: it doesn't.
    /// Returns false if `words` say anything else, or there is no such thing. `isLate`: they were meant for what Claude has
    /// only just finished. Nor are they about what comes next while Claude waits for an answer: then “no thanks” is that.
    func callsOffWhatComesNext(_ words: String, isLate: Bool) -> Bool {
        guard phase == .idle, !isLate, !claudeAwaitsAnswer, SaidWhileWorking.onlyStops(words), let wait = waiting.callOffNext() else { return false }
        // The user has just said so: a line is enough.
        if panel?.isVisible != true {
            tellInPill(WaitWording.telling(.didNotGoOn(wait, .calledOff), now: Date()).line, isAnswer: false, hasFailed: false)
        }
        return true
    }

    /// Asks Claude for what the user wanted done once something had happened: a request of its own, in “Do it for me”,
    /// with the usual questions. The chat stays closed if it is.
    private func goOnAfterWaiting(_ wait: Wait) {
        guard let then = wait.then else { return }
        var words = RequestWords(then)
        words.context = WaitPrompts.goingOnNote(wait, now: Date())
        guard !sendWithChatClosed(words, mode: .act, takesAttachments: false) else { return }
        // The chat says what is in the way.
        tellOfWaiting(.didNotGoOn(wait, .turnedAway), quietly: false)
    }

    /// How long ago the user last typed in the chat, if the chat has the keyboard now.
    private var secondsSinceTypingInChat: Double? {
        guard panel?.isVisible == true, panel?.isKey == true else { return nil }
        return typedInChatAt.map { SpeechController.clock() - $0 }
    }

    /// “Do It Now”, under something that Claude didn't go on with by itself. Returns whether it has begun.
    func doNow(_ request: String) -> Bool {
        send(RequestWords(request, madeAgain: true), mode: .act, takesAttachments: false)
    }

    // MARK: For instant commands

    /// “Set a timer for 5 minutes”, “remind me in 20 minutes to check the oven” (`label`: “check the oven”), without
    /// Claude. Returns whether the timer runs: if it can't, Claude gets the request, and is told why.
    func startInstantTimer(seconds: Double, label: String?) -> Bool {
        do {
            var order = try TimerOrder(seconds: seconds, name: label, now: Date())
            // The name is short; what the user is told is all of it.
            order.say = WaitOrder.line(label, limit: WaitOrder.longestSay).map(WaitWording.sentence)
            _ = try waiting.setTimer(order)
            // macOS asks the user whether Wingsuit may notify them, if it never has.
            Task { _ = await notifier.canTellLater() }
            return true
        } catch {
            return false
        }
    }

    /// Those that run, and those that have rung with something to come next that Claude hasn't started on.
    var timersToCancel: [Wait] { waiting.waits.filter { $0.countdown != nil } }

    /// “Cancel the timer”. Returns how many there were; nil with more than one, as only Claude can ask which.
    func stopInstantTimer() -> Int? {
        let timers = timersToCancel
        guard timers.count <= 1 else { return nil }
        return timers.compactMap { waiting.stop($0.id) }.count
    }
}

extension Hands {
    /// What they are doing now, in any app. It asks macOS only how long ago something was pressed, never what.
    @MainActor
    static func now() -> Hands {
        func since(_ kinds: [CGEventType]) -> Double {
            kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 1e9
        }
        return Hands(sinceKey: since([.keyDown, .flagsChanged]),
                     sinceClick: since([.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
                                        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]),
                     holdsButton: NSEvent.pressedMouseButtons != 0)
    }
}

/// Asks macOS not to slow Wingsuit down while it waits, or, with a timer about to ring, not to let the Mac go to
/// sleep by itself.
@MainActor
private final class Wakefulness {
    private var activity: NSObjectProtocol?

    func keep(_ awake: WaitingCenter.Awake) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        switch awake {
        case .nothing:
            activity = nil
        case .wingsuit:
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                             reason: "Waiting for something the user asked about")
        case .mac:
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "A timer rings soon")
        }
    }
}
