import AppKit

/// “Teach Wingsuit…”, from the first click it watches to the request that comes of it.
///
/// What is noted lives here and in the watcher, in memory only, until the request is saved or the user cancels.
/// Nothing of it goes to Claude before the user has pressed Done and, if they typed anything, has said what is to
/// become of each text.
@MainActor
final class TeachingCenter: ObservableObject {
    enum Stage: Equatable {
        case off
        case watching
        /// The user looks at the texts they typed. `why`: Wingsuit stopped watching by itself, and this is the reason.
        case reviewing(why: String?)
        case writing
        /// Claude couldn't write it, for this reason. Everything noted is still there.
        case failed(String)
        /// The request is there, to look over and change.
        case written
        /// It is in the saved requests.
        case saved(SavedRequest)
    }

    @Published private(set) var stage = Stage.off
    @Published private(set) var stepCount = 0
    /// The step noted last, in words.
    @Published private(set) var lastStep = ""
    @Published private(set) var lookingAway: TeachWording.LookingAway?
    /// Esc was pressed, and pressed again it cancels.
    @Published private(set) var escapeCancels = false
    /// What was noted, once watching is over.
    @Published private(set) var notes = TeachNotes()
    /// What Claude wrote, as the user changes it.
    @Published var name = ""
    @Published var request = ""
    /// Why it can't be saved as it is.
    @Published var problem: String?
    /// While Claude writes: that Claude Code is trying again, and why.
    @Published private(set) var retrying: String?

    let watcher = TeachWatcher()
    let writer = TeachWriter()
    /// The language the request is to be in, such as "en-CA".
    var language: () -> String = { AppState.userLanguage }
    /// Called once Claude has answered: nil if it wrote the request, or what kept it from that.
    var onAnswer: (ClaudeFailure?) -> Void = { _ in }
    /// How long watching goes on at most, and how long Esc waits for a second press, in seconds.
    var timeLimit = TeachLimits.seconds
    var escapeWait = 3.0

    /// Called once a stage has begun.
    var onStage: (Stage) -> Void = { _ in }
    /// Its bar and cards, and what they took the place of: see AppState+Teach.swift.
    var panel: PanelController?
    var bringsBack: AppState.TeachingBringsBack = .nothing
    /// Claude was asked to have Wingsuit watch, which begins once Claude's turn is over.
    var beginsAfterTurn = false
    /// Goes up when something else was asked of Wingsuit meanwhile: the bar calls attention to itself.
    @Published private(set) var calls = 0

    /// Goes up whenever a stage begins or is over, so whatever comes late can tell.
    private var serial = 0
    private var clock: Task<Void, Never>?
    /// Watching is over, and the last answers are on their way.
    private var isEnding = false
    /// What Claude wrote, as it was.
    private var asWritten: TeachReply?
    /// While it writes the request once more: the one there is, to go back to.
    private var former: TeachReply?

    var isActive: Bool { stage != .off }
    /// Nothing else can begin. Not once the request is saved: then it is only the bar that says so.
    var isInUse: Bool {
        if case .saved = stage { return false }
        return isActive
    }
    var isWatching: Bool { stage == .watching }
    /// There is something the user would miss.
    var hasSomethingToLose: Bool {
        switch stage {
        case .off, .saved: return false
        case .watching: return stepCount > 0
        case .reviewing, .writing, .failed, .written: return true
        }
    }

    /// Claude can write the request once more: the user hasn't changed anything in it, which would be lost.
    var canWriteAgain: Bool {
        stage == .written && asWritten.map { $0.name == name && $0.request == request } ?? false
    }

    init() {
        watcher.onChange = { [weak self] in self?.noticeSteps() }
        // Going on with the task takes back an Esc that was only for the task.
        watcher.onGoingOn = { [weak self] in
            guard let self, self.isWatching, self.escapeCancels else { return }
            self.escapeCancels = false
        }
        writer.onRetry = { [weak self] reason in
            guard let self, self.stage == .writing else { return }
            self.retrying = reason.map(TeachWording.retrying)
        }
    }

    private func enter(_ next: Stage) {
        serial += 1
        isEnding = false
        escapeCancels = false
        problem = nil
        retrying = nil
        stage = next
        onStage(next)
    }

    func callAttention() { calls += 1 }

    // MARK: Watching

    func start() {
        guard !isActive else { return }
        beginWatching()
    }

    private func beginWatching() {
        forget()
        enter(.watching)
        watcher.start()
        Log.write("Teaching: watching")
        let current = serial
        let end = Date().addingTimeInterval(timeLimit)
        clock = Task { [weak self] in
            while !Task.isCancelled {
                await snooze(0.5)
                guard let self, self.serial == current, !Task.isCancelled else { return }
                self.watcher.noticePasswordField()
                if Date() >= end { return self.stopWatching(because: TeachWording.timeIsUp) }
            }
        }
    }

    private func noticeSteps() {
        guard isWatching, !isEnding else { return }
        let count = watcher.notes.steps.count + (watcher.isTyping ? 1 : 0)
        if count != stepCount { stepCount = count }
        let last = watcher.isTyping ? "Typing…" : watcher.notes.steps.last.map(TeachWording.line) ?? ""
        if last != lastStep { lastStep = last }
        if lookingAway != watcher.lookingAway { lookingAway = watcher.lookingAway }
        if watcher.notes.isFull { stopWatching(because: TeachWording.isFull) }
    }

    /// The Done button. Without a single step there is nothing to write up, and watching goes on.
    func finishWatching() {
        guard isWatching, stepCount > 0 else { return }
        stopWatching(because: nil)
    }

    /// The user can no longer be shown to be there: the Mac was locked, say.
    func userWentAway(_ absence: Absence) {
        guard isWatching else { return }
        stopWatching(because: absence.whyTeachingStopped)
    }

    /// Watching is over. `because`: it ended by itself, for this reason; nothing goes on then until the user says so.
    private func stopWatching(because reason: String?) {
        guard isWatching, !isEnding else { return }
        // Until the last answers are in, the bar stays as it is. Nothing is noted any more.
        isEnding = true
        clock?.cancel()
        watcher.stop()
        serial += 1
        let current = serial
        Task {
            await self.watcher.settled()
            guard self.serial == current, self.isWatching else { return }
            self.notes = self.watcher.notes
            self.stepCount = self.notes.steps.count
            self.lookingAway = nil
            Log.write("Teaching: \(self.notes.steps.count) steps, \(self.notes.texts.count) texts, \(self.watcher.pictureCount) pictures\(reason == nil ? "" : "; stopped by itself")")
            guard !self.notes.steps.isEmpty else {
                // What looked like a step was a password, say: Done was pressed too soon. Otherwise nobody was doing anything.
                return reason == nil ? self.beginWatching() : self.cancel()
            }
            if reason == nil, self.notes.texts.isEmpty {
                self.write()
            } else {
                self.writer.prepare()
                self.enter(.reviewing(why: reason))
            }
        }
    }

    // MARK: The request

    func setUse(_ use: TaughtText.Use, ofText id: Int) {
        guard case .reviewing = stage else { return }
        notes.setUse(use, ofText: id)
    }

    /// Leaves out a text that isn't wanted, or that was no text at all.
    func leaveOut(text id: Int) {
        guard case .reviewing = stage else { return }
        notes.leaveOut(text: id)
        stepCount = notes.steps.count
    }

    /// Continue, and Try Again: Claude writes the request.
    func write() {
        switch stage {
        case .watching, .reviewing, .failed: break
        case .written: guard canWriteAgain else { return }
        case .off, .writing, .saved: return
        }
        // Everything was left out.
        guard !notes.steps.isEmpty else { return }
        former = stage == .written ? asWritten : nil
        enter(.writing)
        let current = serial
        let pictures = watcher.picturesForClaude(notes)
        let message = Prompts.teachMessage(notes, pictures: pictures.map(\.step), language: language())
        Log.write("Teaching: asking Claude to write it up (\(notes.steps.count) steps, \(pictures.count) pictures)")
        Task {
            let answer = await self.writer.write(message, pictures: pictures.map(\.picture))
            guard self.serial == current, self.stage == .writing else { return }
            switch answer {
            case .written(let reply):
                Log.write("Teaching: the request is written (\(reply.request.count) characters)")
                self.show(reply)
                self.onAnswer(nil)
            case .failed(let failure):
                Log.write("Teaching: Claude could not write it up (\(failure.kind))")
                if let former = self.former {
                    // The one there was is still good.
                    self.show(former)
                    self.problem = failure.message
                } else {
                    self.enter(.failed(failure.message))
                }
                self.onAnswer(failure)
            }
        }
    }

    /// The request is there, to look over.
    private func show(_ reply: TeachReply) {
        former = nil
        enter(.written)
        name = reply.name
        request = reply.request
        asWritten = reply
    }

    /// Cancel, and Esc, while Claude writes the request once more: the one there was comes back. Otherwise it is the end of it all.
    func cancelWriting() {
        guard stage == .writing, let former else { return cancel() }
        writer.stop()
        show(former)
    }

    /// The request is saved: nothing else of what was noted is needed.
    func wasSaved(as saved: SavedRequest) {
        guard stage == .written else { return }
        forget()
        enter(.saved(saved))
    }

    // MARK: Ending

    /// Esc. Once there is something to lose it has to be pressed twice, as the task itself can need the key.
    /// Returns whether it was for this.
    func escapePressed() -> Bool {
        guard isActive else { return false }
        guard hasSomethingToLose, !escapeCancels else {
            cancelWriting()
            return true
        }
        escapeCancels = true
        escapes += 1
        let (current, escape) = (serial, escapes)
        Task {
            await snooze(self.escapeWait)
            // Taken back meanwhile, and pressed again, it has a wait of its own.
            if self.serial == current, self.escapes == escape { self.escapeCancels = false }
        }
        return true
    }

    private var escapes = 0

    /// Ends it, whatever the stage, and forgets everything.
    func cancel() {
        guard isActive else { return }
        if hasSomethingToLose { Log.write("Teaching: cancelled") }
        forget()
        enter(.off)
    }

    /// Lets go of everything noted.
    private func forget() {
        clock?.cancel()
        clock = nil
        watcher.forget()
        writer.stop()
        notes = TeachNotes()
        stepCount = 0
        lastStep = ""
        lookingAway = nil
        name = ""
        request = ""
        problem = nil
        asWritten = nil
        former = nil
    }

    /// When the app quits.
    func stopNow() {
        clock?.cancel()
        watcher.forget(atOnce: true)
        writer.stopNow()
        stage = .off
    }

    // MARK: For snapshots

    func setStateForPreview(_ stage: Stage, notes: TeachNotes = TeachNotes(), lookingAway: TeachWording.LookingAway? = nil,
                            escapeCancels: Bool = false, name: String = "", request: String = "", problem: String? = nil, retrying: String? = nil) {
        self.stage = stage
        self.notes = notes
        stepCount = notes.steps.count
        lastStep = notes.steps.last.map(TeachWording.line) ?? ""
        self.lookingAway = lookingAway
        self.escapeCancels = escapeCancels
        self.name = name
        self.request = request
        self.problem = problem
        self.retrying = retrying
        asWritten = TeachReply(name: name, request: request)
    }
}

extension Absence {
    /// What the user finds when they come back to a task they were showing.
    var whyTeachingStopped: String {
        switch self {
        case .locked: return "Wingsuit stopped watching when your Mac was locked."
        case .screenOff: return "Wingsuit stopped watching when your screen turned off."
        case .asleep: return "Wingsuit stopped watching when your Mac went to sleep."
        case .switchedUser: return "Wingsuit stopped watching when another user logged in."
        }
    }
}
