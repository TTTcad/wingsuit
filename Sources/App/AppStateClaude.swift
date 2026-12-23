import Foundation

/// Where the Claude section of Settings keeps what is not in `AppState`'s own keys.
enum ClaudeSettingsKeys {
    static let thinksLess = "thinksLessOnQuickRequests"
    /// Set once the stored model has been looked at since Auto became the default.
    static let movedToAuto = "modelMovedToAuto"
    /// Models Claude turned down while Auto used them, and when: see `AutoRefusals`.
    static let autoRefused = "autoRefusedModels"
}

// Keeping Claude Code ready, and setting it up for each request: which model
// answers, and how much Claude thinks.
extension AppState {
    /// After switching models ahead of a request went wrong, it is not tried again for this long.
    static let warmUpPause: TimeInterval = 10 * 60

    // MARK: Auto

    /// The models Auto chooses between, from what this Claude Code offers.
    var autoModels: AutoModels {
        AutoModels.pick(from: listedModels, avoiding: autoSkipped)
    }

    /// The models Auto leaves alone for now, because Claude turned them down.
    var autoSkipped: Set<String> {
        AutoRefusals.current(defaults.object(forKey: ClaudeSettingsKeys.autoRefused), now: Date())
    }

    /// For Settings, e.g. “Haiku 5.5”: the models Auto leaves alone for now.
    var autoSkippedTitles: [String] {
        guard modelID == ModelCatalog.autoID else { return [] }
        return Set(autoSkipped.map { ModelCatalog.title(for: $0, listed: listedModels) }).sorted()
    }

    /// The same as one name, such as “Haiku 5.5 and Sonnet 5.6”, or nil if there is none.
    var autoSkippedTitle: String? {
        autoSkippedTitles.isEmpty ? nil : ModelNews.joined(autoSkippedTitles)
    }

    /// The model in use, never Auto itself, for what needs a single one.
    var concreteModel: String {
        modelID == ModelCatalog.autoID ? autoModels.full : modelID
    }

    /// The header's name for Auto, with the model that answered once one has.
    var autoTitle: String {
        guard let resolvedModel else { return "Auto" }
        return "Auto · \(ModelCatalog.title(for: resolvedModel, listed: listedModels))"
    }

    /// The model choice to start with. A Mac on the old default moves to Auto, once:
    /// see `ModelCatalog.startingChoice`.
    static func startingModel(in defaults: UserDefaults, key: String) -> String {
        let movedToAuto = defaults.bool(forKey: ClaudeSettingsKeys.movedToAuto)
        let stored = defaults.string(forKey: key)
        let choice = ModelCatalog.startingChoice(stored: stored, movedToAuto: movedToAuto)
        if !movedToAuto {
            defaults.set(true, forKey: ClaudeSettingsKeys.movedToAuto)
            if let stored, stored != choice {
                defaults.set(choice, forKey: key)
                Log.write("The model choice moves from \(ModelCatalog.isPlausibleModelID(stored) ? stored : "an unusable name") to Auto")
            }
        }
        return choice
    }

    /// With Auto, Claude turned down the model the request went to. It is left alone for a
    /// while, and Auto uses another one in its place meanwhile, if there is one. Returns what
    /// to tell the user, or nil when Auto is not in use.
    func autoModelRefused() -> String? {
        guard modelID == ModelCatalog.autoID else { return nil }
        let before = autoModels
        // Its exact name, as a family's name may stand for a newer model later, which Claude hasn't turned down.
        let refused = ModelCatalog.exactName(claudeProcess?.settings.model ?? before.full, listed: listedModels)
        let name = ModelCatalog.title(for: refused, listed: listedModels)
        let refusal = "Claude can’t use \(name). It may not exist, or your plan may not include it."
        guard let now = AutoModels.pick(from: listedModels, avoiding: autoSkipped, andNow: refused) else {
            return "\(refusal) You can pick another model at the top of this window."
        }
        if now != before {
            defaults.set(AutoRefusals.adding(refused, to: defaults.object(forKey: ClaudeSettingsKeys.autoRefused), now: Date()),
                         forKey: ClaudeSettingsKeys.autoRefused)
            Log.write("Auto leaves \(refused) alone for now: Claude turned it down")
        }
        if now.quick == now.full { return "\(refusal) For now, Auto uses \(now.fullTitle) for every request." }
        return now.quick != before.quick ? "\(refusal) For now, Auto uses \(now.quickTitle) for quick requests."
                                         : "\(refusal) For now, Auto uses \(now.fullTitle) instead."
    }

    /// Gives the models Auto left alone another try, from the next request on: the user
    /// picked Auto again, or pressed the button in Settings.
    func retryAutoModels() {
        guard !autoSkipped.isEmpty else { return }
        defaults.removeObject(forKey: ClaudeSettingsKeys.autoRefused)
        claudeProcess?.refusedModels.removeAll()    // also the one running may be asked again
        objectWillChange.send()    // Settings and the model menu say what Auto uses
        Log.write("Auto gives the models Claude turned down another try")
    }

    // MARK: Before a request

    /// How a Claude Code started now is set up: for a request (`quick` says whether
    /// it is a quick one), or ahead of any request when `quick` is nil.
    ///
    /// With Auto, it starts on the family's name, “sonnet”, where that stands for the model:
    /// one that was just updated then takes the newest it has, although the list Wingsuit
    /// knows, from the last one, still says it is an earlier version.
    func launchSettings(quick: Bool?) -> ClaudeSettings {
        var settings = ClaudeSettings.forRequest(quick: quick, chosenModel: modelID, chosenEffort: effort,
                                                 thinksLess: thinksLessOnQuickRequests, auto: autoModels, current: nil)
        if modelID == ModelCatalog.autoID { settings.model = ModelCatalog.familyName(for: settings.model, listed: listedModels) }
        return settings
    }

    /// Sets the running Claude Code up for the request about to be sent, and is done once
    /// it has taken the changes, or after `controlTimeout` without an answer. It waits for
    /// other work on the process, and later work waits for it in turn, so changes never
    /// cross. Whatever happens, the request goes ahead. Nothing is changed for a request
    /// that is no longer `wanted` by then, such as one the user has stopped.
    func prepareClaude(quick: Bool, wanted: @escaping () -> Bool) -> Task<Void, Never> {
        let pending = sessionWork
        let work = Task {
            await pending?.value
            guard wanted() else { return }
            await self.tuneClaude(quick: quick, wanted: wanted)
        }
        sessionWork = work
        return work
    }

    /// What a request wants of the running Claude Code.
    private func settings(forQuick quick: Bool?, current: ClaudeSettings) -> ClaudeSettings {
        ClaudeSettings.forRequest(quick: quick, chosenModel: modelID, chosenEffort: effort,
                                  thinksLess: thinksLessOnQuickRequests, auto: autoModels, current: current)
    }

    /// Claude Code reads what it is sent once it has started up, which can take a few
    /// seconds. Waits for that, for at most `startUpWait` seconds, as long as `still()`
    /// holds. False if it has not started up by then, has ended, or the wait is no longer
    /// wanted. One that has not started up in that time is not waited for again until it
    /// says something: it may not do so before it has a request.
    private func claudeHasStartedUp(epoch: Int, while still: () -> Bool) async -> Bool {
        if !session.hasAnswered, claudeProcess?.startUpTimedOut == true { return false }
        let deadline = Date().addingTimeInterval(startUpWait)
        while !session.hasAnswered {
            guard still(), sessionEpoch == epoch, session.isAlive else { return false }
            guard Date() < deadline else {
                claudeProcess?.startUpTimedOut = true
                Log.write("Claude Code has said nothing for \(Int(startUpWait)) s since it started; requests go to it as they are until it does")
                return false
            }
            await snooze(0.02)
        }
        return still() && sessionEpoch == epoch && session.isAlive
    }

    /// Claude Code takes about half a second to switch to Sonnet or Haiku the first time
    /// (version 2.1.353), and a millisecond after that. With Auto, a Claude Code started
    /// ahead of a request switches to each of the two models once, so that later switches
    /// keep nobody waiting: the slow first switch, which a quick request would otherwise wait
    /// for, is made while nobody does. It ends up on the stronger one, as it was started: or on
    /// a newer version of it, should this Claude Code be the first to have that. If it does not
    /// get there, or does not say where it is, it has served no request: a fresh one takes
    /// its place, and models are not switched ahead for a while, so this never loops.
    func warmUpModelSwitches() {
        guard modelID == ModelCatalog.autoID, let process = claudeProcess, process.requests == 0,
              process.answersControls, Date().timeIntervalSince(warmUpFailedAt) >= Self.warmUpPause else { return }
        let epoch = sessionEpoch
        let pending = sessionWork
        sessionWork = Task {
            await pending?.value
            // A request that comes meanwhile goes first; the switches it needs are made for it.
            guard await self.claudeHasStartedUp(epoch: epoch, while: { self.phase == .idle }),
                  let ready = self.claudeProcess else { return }
            // Only now has it said which models it offers. One just updated can offer newer ones than the last.
            let auto = self.autoModels
            var models = auto.quick == auto.full || ready.refuses(auto.quick, listed: self.listedModels) ? [] : [auto.quick]
            if !models.isEmpty || !ready.runs(auto.full, listed: self.listedModels) { models.append(auto.full) }
            guard !models.isEmpty else { return }
            let started = Date()
            for model in models {
                guard self.phase == .idle, self.sessionEpoch == epoch, self.session.isAlive, let current = self.claudeProcess,
                      current.requests == 0, current.answersControls else { return }
                let change = ClaudeSettingsChange.model(model)
                let answer = await self.session.control([change.request], timeout: self.controlTimeout).first ?? nil
                guard self.sessionEpoch == epoch, var latest = self.claudeProcess else { return }
                latest.apply([change], answers: [answer], listed: self.listedModels)
                self.claudeProcess = latest
                guard let answer else {
                    self.warmUpFailed(epoch: epoch, "did not answer a switch to \(model) in time")
                    return
                }
                if latest.settings.model == model { continue }
                if model != auto.full {
                    // Turned down: this conversation leaves the quick model alone, and stays on the stronger one.
                    Log.write("Claude Code turned down model \(model) ahead of a request: \(answer.error?.prefix(200) ?? "no reason given")")
                    if latest.runs(auto.full, listed: self.listedModels) { return }
                    continue
                }
                self.warmUpFailed(epoch: epoch, "did not get to \(auto.full) (\(answer.error?.prefix(200) ?? "no reason given"))")
                return
            }
            Log.write("Claude Code is ready to switch models quickly (\(Int(Date().timeIntervalSince(started) * 1000)) ms)")
        }
    }

    /// Switching models ahead of any request left Claude Code on another model than the
    /// one it was started with, or on one nobody knows.
    private func warmUpFailed(epoch: Int, _ what: String) {
        warmUpFailedAt = Date()
        // A request on its way has it set up as it needs; otherwise a fresh one takes its place.
        guard phase == .idle, sessionEpoch == epoch, session.isAlive, claudeProcess?.requests == 0 else {
            Log.write("Claude Code \(what) while getting ready; models are not switched ahead for a while")
            return
        }
        Log.write("Claude Code \(what) while getting ready; a fresh one takes its place, and models are not switched ahead for a while")
        restartForNewSettings()
    }

    /// Has the running Claude Code go on with the conversation on the model just chosen, right away rather than with the next request, which would
    /// wait for it. If it can't, it makes way for one that is started on that model: should Claude turn that down as well, the request says so.
    func switchRunningClaude() {
        let epoch = sessionEpoch, pending = sessionWork, chosen = modelID
        // Back on Auto, a conversation that is under way goes on with the stronger model, whichever model it has had since.
        if chosen == ModelCatalog.autoID, let process = claudeProcess, process.requests > 0, process.settings.tier == nil { claudeProcess?.settings.tier = .full }
        sessionWork = Task {
            await pending?.value
            @MainActor func isWanted() -> Bool { self.modelID == chosen && self.sessionEpoch == epoch && self.session.isAlive }
            guard await self.claudeHasStartedUp(epoch: epoch, while: isWanted), let before = self.claudeProcess else {
                // It takes long to start up, and would get the first request as it is.
                guard isWanted(), self.claudeProcess?.requests == 0 else { return }
                Log.write("Claude Code is not ready to switch to model \(chosen); a fresh one is started on it")
                return await self.startAfresh()
            }
            let model = self.settings(forQuick: nil, current: before.settings).model
            if before.runs(model, listed: self.listedModels) { return }
            let change = ClaudeSettingsChange.model(model)
            let answer = await self.session.control([change.request], timeout: self.controlTimeout).first ?? nil
            guard self.sessionEpoch == epoch, self.session.isAlive, var process = self.claudeProcess else { return }
            process.apply([change], answers: [answer], listed: self.listedModels)
            self.claudeProcess = process
            if answer != nil, process.runs(model, listed: self.listedModels) { return Log.write("Claude Code goes on with model \(model)") }
            Log.write("Claude Code \(answer == nil ? "did not answer a switch to" : "turned down") model \(model); a fresh one is started on it")
            await self.startAfresh()
        }
    }

    /// Another Claude Code, set as it is chosen now, takes the place of the one running. A request that waits for this starts it itself.
    private func startAfresh() async {
        if phase == .idle { restartForNewSettings() } else { await session.stop() }
    }

    private func tuneClaude(quick: Bool, wanted: () -> Bool) async {
        let epoch = sessionEpoch
        guard session.isAlive, var process = claudeProcess else { return }
        var changes = process.changes(toward: settings(forQuick: quick, current: process.settings), listed: listedModels)
        claudeProcess = process    // with the tier the request decided, whatever comes of the changes
        guard !changes.isEmpty else { return }
        // Its answers would otherwise be late by as long as it takes to start up.
        guard await claudeHasStartedUp(epoch: epoch, while: wanted), var latest = claudeProcess else { return }
        // An answer that came late in the meantime may have changed what is needed.
        changes = latest.changes(toward: settings(forQuick: quick, current: latest.settings), listed: listedModels)
        claudeProcess = latest
        guard !changes.isEmpty else { return }

        // Afterwards it says how the request will run, which counts whatever it answered.
        let readsBack = latest.readsBack
        let requests = changes.map(\.request) + (readsBack ? [ClaudeStream.settingsRequest()] : [])
        let asked = Date()
        let answers = await session.control(requests, timeout: controlTimeout)
        // It may have ended meanwhile; then nothing of this applies to the next one.
        guard sessionEpoch == epoch, var current = claudeProcess else { return }
        current.apply(changes, answers: Array(answers.prefix(changes.count)), listed: listedModels)
        let surprises = readsBack ? current.takeReadBack(answers.count > changes.count ? answers[changes.count] : nil,
                                                         after: changes, listed: listedModels) : []
        claudeProcess = current

        let took = Int(Date().timeIntervalSince(asked) * 1000)
        for (index, change) in changes.enumerated() {
            let answer = index < answers.count ? answers[index] : nil
            let what: String
            switch change {
            case .model(let model): what = "model \(model)"
            case .effort(let effort): what = "\(effort.rawValue) effort"
            }
            if let answer, answer.succeeded {
                Log.write("Claude Code switched to \(what) for a \(quick ? "quick" : "full") request (\(took) ms)")
            } else if let answer {
                Log.write("Claude Code turned down \(what): \(answer.error?.prefix(200) ?? "no reason given"); carrying on")
            } else {
                Log.write("Claude Code did not answer a switch to \(what) in time; carrying on without it")
            }
        }
        if !surprises.isEmpty { Log.write("Claude Code read back other settings: \(surprises.joined(separator: "; "))") }
        if changes.contains(where: { if case .model = $0 { return true } else { return false } }) {
            resolvedModel = current.settings.model
        }
    }

    /// The answer to a change that came after the request had stopped waiting for it.
    func lateControlAnswer(_ answer: ControlAnswer, to request: JSONValue) {
        // No request waits for this one, and it says nothing about how requests run.
        if request == ClaudeStream.usageRequest() { return planUsageAnswered(answer.usage) }
        guard session.isAlive, var process = claudeProcess else { return }
        let before = process.settings
        process.takeLateAnswer(answer, to: request, listed: listedModels)
        claudeProcess = process
        Log.write("Claude Code answered \(request["subtype"]?.stringValue ?? "a control request") late"
                  + "\(answer.succeeded ? "" : ", with an error"); it may be asked for changes again")
        if process.settings.model != before.model, phase == .idle { resolvedModel = process.settings.model }
    }

    // MARK: Keeping one ready

    /// Claude Code ended without being asked to. Unless that would go on in a loop,
    /// a new one is started shortly, by the housekeeping.
    func claudeEndedUnexpectedly(_ exit: ClaudeSession.Exit) {
        let now = Date()
        let signedOut = ClaudeFailure.classify(exit.errorOutput).kind == .signedOut
        automaticRestarts.removeAll { now.timeIntervalSince($0) >= ClaudeRestartPolicy.window }
        if ClaudeRestartPolicy.restartsAfterUnexpectedExit(hadAnswered: exit.hadAnswered, signedOut: signedOut,
                                                           earlierRestarts: automaticRestarts, now: now) {
            automaticRestarts.append(now)
            prewarmFailed = false
            Log.write("Claude Code ended by itself; a new one is started in a moment")
        } else {
            prewarmFailed = true
            Log.write("Claude Code ended by itself; the next request starts a new one")
        }
    }
}
