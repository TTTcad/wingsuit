import Foundation

// The helpers of the request in progress (Helpers.swift): the lead starts them with start_helper and hears what came of them with
// wait_for_helpers, or along with the answer to any other tool.

/// The app a helper works in.
struct HelperApp: Equatable {
    var name: String
    /// Of an app that isn't open yet, that of the one installed under this name. Nil if none was found so far.
    var bundleID: String?
    /// Nil while it isn't open.
    var processID: pid_t?

    /// Whether it is this one: by bundle identifier if both have one, else by process, else by name.
    func isSame(as app: MenuApp) -> Bool {
        if let bundleID, let other = app.bundleID { return bundleID.lowercased() == other.lowercased() }
        if let processID { return processID == app.processID }
        return name.lowercased() == app.name.lowercased()
    }
}

/// Starts the helpers of the request in progress, waits for them, and ends them.
@MainActor
final class HelperCenter {
    // MARK: Supplied by the app

    /// Whether the user has helpers switched on. How often they want to be asked, the lead's router knows.
    var isOn: () -> Bool = { false }
    /// Where Claude Code is, or nil if it is not installed.
    var cliPath: () -> String? = { nil }
    /// The model and the thinking a helper gets, asked as each is started.
    var settings: () -> ClaudeSettings = { ClaudeSettings(model: AutoModels.fallback.full, effort: .standard, tier: nil) }
    /// Those at work, in the order they were started. Called on every change, also of what one is doing, and last when one ends.
    var onChange: ([HelperOnShow]) -> Void = { _ in }
    /// Called exactly once for each that was started, whatever ends it but quitting, before the function that ended it returns.
    /// `useID`: Claude Code's name for the call of start_helper.
    var onEnded: (HelperOnShow, HelperEnd, _ useID: String?) -> Void = { _, _, _ in }
    /// Claude Code has said something about the limits of the user's plan to one of them.
    var onPlanLimit: (PlanLimitNews) -> Void = { _ in }

    private let lead: ToolRouter
    private let cursors: HelperCursors

    /// Those at work, in the order they were started.
    private var runs: [HelperRun] = []
    /// Those that have ended, and are still being tidied up.
    private var leaving: [HelperRun] = []
    /// What the lead hasn't been told yet.
    private var reports: [HelperReport] = []
    /// How many this request has had.
    private var started = 0
    private var lastID = 0

    /// Connects itself with the lead's router. What it needs of the rest of the app, that supplies (AppState+Helpers.swift).
    init(lead: ToolRouter, cursors: HelperCursors) {
        self.lead = lead
        self.cursors = cursors
        lead.carryOutHelpers = { [weak self] tool, arguments, useID, stopped in
            await self?.carryOut(tool, arguments, useID: useID, stopped: stopped) ?? .failure("Wingsuit is closing.")
        }
        lead.helpersAreWorking = { [weak self] in self?.isWorking ?? false }
        lead.takeHelperReports = { [weak self] in self?.takeReports() ?? [] }
        lead.onRefused = { [weak self] in self?.leadWasRefused() }
        lead.occupant = { [weak self] in self?.occupant(of: $0, for: nil) }
        lead.onSpot = { [weak cursors] in cursors?.point(0, at: $0) }
    }

    // MARK: For the lead

    /// Carries out start_helper and wait_for_helpers. `stopped`: as for every tool of the router.
    func carryOut(_ tool: ToolName, _ arguments: ToolArguments, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult {
        do {
            switch tool {
            case .startHelper: return try start(arguments, useID: useID)
            case .waitForHelpers: return try await wait(arguments, stopped: stopped)
            default: return .failure("Unknown tool.")
            }
        } catch let error as ToolArguments.ArgumentError {
            return .failure(error.description)
        } catch {
            return .failure("That did not work: \(error.localizedDescription)")
        }
    }

    // MARK: Starting one

    private struct NotStarted: Error { var why: String }

    private func start(_ arguments: ToolArguments, useID: String?) throws -> MCPToolResult {
        func given(_ key: String) throws -> String {
            let text = try arguments.string(key).trimmed
            guard !text.isEmpty else { throw ToolArguments.ArgumentError(description: "\"\(key)\" must not be empty.") }
            return text
        }
        let name = try given("app"), label = ActionDescriber.preview(try given("label"), limit: 80), task = try given("task")
        do {
            let run = try start(in: name, label: label, task: task, useID: useID)
            Log.write("Helper \(run.show.number) has started")
            return .text(HelperPrompts.started(run.show.number, in: run.show.app))
        } catch let refusal as NotStarted {
            Log.write("A helper was not started")
            lead.noteEndedEarly(useID)
            return .text("Not started: \(refusal.why)")
        }
    }

    private func start(in name: String, label: String, task: String, useID: String?) throws -> HelperRun {
        guard isOn() else { throw NotStarted(why: "the user has switched helpers off. Do this part yourself.") }
        guard lead.askLevel.allowsHelpers else { throw NotStarted(why: "the user wants to be asked before changes, which a helper can't do. Do this part yourself.") }
        guard lead.keysOnlyFor == nil else { throw NotStarted(why: "this request is only about the selected text.") }
        guard runs.count < Helpers.atOnce else { throw NotStarted(why: "two helpers are at work already. Do this part yourself, or call wait_for_helpers first.") }
        guard started < Helpers.perRequest else { throw NotStarted(why: "this request has had \(Helpers.perRequest) helpers, which is the most. Do the rest yourself.") }
        guard task.count <= Self.longestTask else { throw NotStarted(why: "the task is too long. Keep it under \(Self.longestTask) characters.") }
        let app = try freeApp(name)
        let couldNotStart = NotStarted(why: "a second Claude Code couldn't be started. Do this part yourself.")
        guard let executable = cliPath() else { throw couldNotStart }

        lastID += 1
        let seat = runs.contains { $0.show.seat == 0 } ? 1 : 0
        let run = HelperRun(show: HelperOnShow(id: lastID, number: started + 1, seat: seat, app: app.name, label: label), useID: useID, app: app, limits: limits, besides: lead)
        connect(run)
        let open = app.processID.map { MenuApp(processID: $0, name: app.name, bundleID: app.bundleID) }
        do {
            try run.start(task: task, executable: executable, settings: settings()) { [weak lead] in await lead?.handScreenBack(for: open, forHelper: true, unless: $0) }
        } catch {
            Log.write("A helper's Claude Code could not start: \(error)")
            throw couldNotStart
        }
        // The user keeps the screen from here on.
        lead.leaveScreenToUser()
        started += 1
        runs.append(run)
        if runs.count == 1, let place = lead.background.place { showLead(in: place.app) }
        changed()
        return run
    }

    /// In characters.
    private static let longestTask = 8000

    private func connect(_ run: HelperRun) {
        let show = run.show
        run.onStep = { [weak self, weak run] in
            guard let self, let run else { return }
            self.cursors.say(show.id, run.show.step ?? show.label)
            self.changed()
        }
        run.onEnd = { [weak self, weak run] how in
            if let self, let run { self.end(run, how) }
        }
        run.onPlanLimit = { [weak self] in self?.onPlanLimit($0) }
        run.onToolCall = { [weak self] in self?.onToolCall?(show.number, $0, $1, $2) }
        run.router.occupant = { [weak self, weak run] app in run.flatMap { self?.occupant(of: app, for: $0) } }
        run.router.onSpot = { [weak self] in self?.cursors.point(show.id, at: $0) }
        run.router.onBackgroundChanged = { [weak self] app in
            if let app { self?.cursors.begin(show.id, seat: show.seat, label: show.label, app: app.processID) } else { self?.cursors.leave(show.id) }
        }
    }

    /// The app by that name, if a helper can work there.
    private func freeApp(_ name: String) throws -> HelperApp {
        func own() -> NotStarted { NotStarted(why: "helpers can't use Wingsuit itself.") }
        guard !OffLimits.namesMatch(name, "Wingsuit") else { throw own() }
        if let refusal = try lead.offLimitsRefusal(.useApp, ToolArguments(["app": .string(name)]), points: []) { throw NotStarted(why: refusal) }
        let hooks = lead.backgroundHooks, isInstalled = hooks.isInstalled(name)
        // An app by that very name comes first, open or not, as for use_app.
        let open = lead.menuHooks.app(name) ?? (isInstalled ? nil : lead.similarApp(to: name))
        guard open.map({ !CommandApps.contains($0.bundleID) }) ?? !CommandApps.hasOne(called: name) else {
            throw NotStarted(why: "\(BackgroundWording.shown(open?.name ?? name)) is made for running commands, which a helper can't do. Do this part yourself.")
        }
        guard open != nil || isInstalled else { throw NotStarted(why: "“\(BackgroundWording.shown(name))” couldn't be found for a helper. Do this part yourself with use_app.") }
        let app = open.map { HelperApp(name: $0.name, bundleID: $0.bundleID, processID: $0.processID) } ?? HelperApp(name: name, bundleID: hooks.installedID(name), processID: nil)
        guard app.processID != getpid(), app.bundleID == nil || app.bundleID != Bundle.main.bundleIdentifier else { throw own() }
        // It may go by another name than the ones the lists know.
        if OffLimits.contains(lead.offLimitsApps(), app.bundleID) { throw NotStarted(why: OffLimits.refusal(app.name)) }

        let meant = MenuApp(processID: app.processID ?? 0, name: app.name, bundleID: app.bundleID)
        switch occupant(of: meant, for: nil) {
        case .helper(let number)?: throw NotStarted(why: "helper \(number) works in \(app.name). Two never work in the same app. Do this part yourself once it is done.")
        case .leaving?: throw NotStarted(why: "\(app.name) is still being tidied up. Try again in a moment, or do this part yourself.")
        default: break
        }
        if let place = lead.background.place, app.isSame(as: place.app) {
            throw NotStarted(why: "you work in \(app.name) yourself. Give the helper another app, or do this part yourself.")
        }
        // Their window is theirs, and it may be the one that is meant.
        if lead.background.askedIn.map(app.isSame) == true || app.processID.map({ lead.background.front.userIsIn($0, hooks) && !lead.givesWay($0) }) == true {
            throw NotStarted(why: "the user is in \(app.name) themselves. Do this part yourself.")
        }
        return app
    }

    /// Who else is in an app: for the lead, or for one of the helpers.
    private func occupant(of app: MenuApp, for run: HelperRun?) -> AppOccupant? {
        if let other = runs.first(where: { $0 !== run && $0.limit.app.isSame(as: app) }) { return .helper(other.show.number) }
        if leaving.contains(where: { !$0.hasLeftApp && $0.limit.app.isSame(as: app) }) { return .leaving }
        return run != nil && lead.background.place?.app.processID == app.processID ? .lead : nil
    }

    // MARK: Waiting for them

    private func wait(_ arguments: ToolArguments, stopped: () -> Bool) async throws -> MCPToolResult {
        var words: [String] = []
        for number in try arguments.optionalArray("stop")?.compactMap(\.intValue) ?? [] {
            if let run = runs.first(where: { $0.show.number == number }) {
                end(run, .stopped(.byLead))
                words.append("Helper \(number) has been stopped.")
            } else {
                words.append("Helper \(number) isn't at work.")
            }
        }
        let deadline = Date().addingTimeInterval(longestWait)
        while isWorking, !stopped(), !lead.talk.hasWordsForClaude, Date() < deadline { await snooze(0.1) }
        // What they report is kept for the next answer.
        if stopped() { return .failure(ToolRouter.stoppedMessage) }

        let told = takeReports()
        let last: String
        if !isWorking {
            last = told.isEmpty ? "No helper is at work, and there is nothing new to report." : "All helpers are done. Their apps are yours again."
        } else if lead.talk.hasWordsForClaude {
            last = HelperPrompts.dontHear(runs.map(\.show.number))
        } else {
            last = (runs.map(\.progress) + ["Call wait_for_helpers again, or stop \(runs.count == 1 ? "it" : "one") with stop."]).joined(separator: "\n")
        }
        return MCPToolResult(content: words.map { .text($0) } + told + [.text(last)], isError: false)
    }

    /// The user said no to something the lead asked, or didn't answer: the parts of the helpers end with the rest, before the lead
    /// hears of it. Unless the user said more than no. Then the lead reads that first, and decides.
    private func leadWasRefused() {
        guard !lead.talk.hasWordsForClaude else { return }
        stopAll(.refused)
    }

    // MARK: The lead's own cursor

    /// The app the lead works in, in the background. Nil once it no longer does. While there are helpers, it has a cursor there as they have.
    func leadWorks(in app: MenuApp?) {
        guard isWorking else { return }
        if let app { showLead(in: app) } else { cursors.leave(0) }
    }
    private func showLead(in app: MenuApp) { cursors.begin(0, seat: nil, label: "", app: app.processID) }

    /// What the lead is about to do, in the words the chat shows.
    func leadSays(_ words: String) {
        if isWorking { cursors.say(0, words) }
    }

    // MARK: How things stand

    /// At least one is at work. One that has ended no longer is, also while its app is still being tidied up.
    var isWorking: Bool { !runs.isEmpty }
    /// The apps of those at work, in the order they were started.
    var apps: [HelperApp] { runs.map(\.limit.app) }
    /// One is at work, or has ended without the lead having been told.
    var hasSomethingToTell: Bool { isWorking || !reports.isEmpty }
    /// Whether the helper started with this call is still at work.
    func isAtWork(useID: String) -> Bool { runs.contains { $0.useID == useID } }

    private func changed() { onChange(runs.map(\.show)) }

    /// What the lead hasn't been told yet of those that have ended, in the order they did, each with a picture of its window if there is
    /// one. It counts as told from then on, and the pictures count among those the conversation can hold.
    func takeReports() -> [MCPContent] {
        let told = reports
        reports = []
        lead.noteImagesSent(told.filter { $0.picture != nil }.count)
        return told.flatMap { [.text($0.words)] + [$0.picture].compactMap { $0 } }
    }

    // MARK: Ending

    /// The one way a helper ends. Nothing more is done from the moment this returns; what takes a while comes after it.
    private func end(_ run: HelperRun, _ how: HelperEnd) {
        guard let index = runs.firstIndex(where: { $0 === run }) else { return }
        runs.remove(at: index)
        leaving.append(run)
        run.cancel()
        cursors.leave(run.show.id)
        if runs.isEmpty { cursors.leave(0) }
        reports.append(run.report(how))
        Log.write("Helper \(run.show.number) has ended after \(run.actions) actions: \(Self.name(of: how))")
        onEnded(run.show, how, run.useID)
        changed()
        Task {
            await run.cleanUp()
            leaving.removeAll { $0 === run }
            // The lead's request can be over by now, and with it the time these were needed.
            if !lead.isTurnActive { lead.background.switches.turnOffLater() }
        }
    }

    /// For the log. Why one gave up can name an app or a window, which is never written down.
    private static func name(of end: HelperEnd) -> String {
        if case .gaveUp = end { return "gave up" }
        return "\(end)"
    }

    // MARK: The request

    /// Their numbers begin at 1 again.
    func requestBegan() { requestIsOver() }

    /// Ends all at once: nothing more is done from the moment this returns. What they did is kept for the lead.
    func stopAll(_ why: HelperStop) {
        for run in runs { end(run, .stopped(why)) }
    }

    /// The same, and nothing of them is kept. Harmless if there are none.
    func requestIsOver() {
        stopAll(.requestOver)
        reports = []
        started = 0
    }

    /// At quit: ends their processes, also of those still being tidied up, and takes their files away. Waits for nothing, and calls
    /// nothing back.
    func stopNow() {
        let all = runs + leaving
        (runs, leaving, reports) = ([], [], [])
        for run in all { run.endNow() }
        cursors.leaveAll()
    }

    /// Takes away the files that find a helper its tools, left behind by a Wingsuit that ended suddenly. Before any helper is started.
    static func removeLeftovers() {
        let folder = AppPaths.supportDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(AppPaths.helperConfigPrefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: For the self-test

    var limits = HelperLimits()
    /// How long wait_for_helpers waits at most, in seconds.
    var longestWait = 240.0
    /// Called after each call of a helper's, with the name of the tool as Wingsuit has it.
    var onToolCall: ((_ number: Int, _ tool: String, _ arguments: JSONValue, _ isError: Bool) -> Void)?
}
