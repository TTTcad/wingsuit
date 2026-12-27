import Foundation

/// One helper from its start to its end: a Claude Code of its own, a tool router of its own that only works in the background in one app, and the
/// server between the two. HelperCenter starts and ends it.
@MainActor
final class HelperRun {
    private(set) var show: HelperOnShow
    /// Claude Code's name for the call of start_helper.
    let useID: String?
    let limit: HelperLimit
    let router: ToolRouter
    private let limits: HelperLimits

    /// What it does has changed.
    var onStep: () -> Void = {}
    /// It has come to its end by itself. Called at most once, and never after `cancel`.
    var onEnd: (HelperEnd) -> Void = { _ in }
    var onPlanLimit: (PlanLimitNews) -> Void = { _ in }
    var onToolCall: (_ tool: String, _ arguments: JSONValue, _ isError: Bool) -> Void = { _, _, _ in }

    /// Nothing more is done for it: every later call of its Claude Code is turned down.
    private(set) var isOver = false
    /// Nothing of it is left in its app, which can be used by others again.
    private(set) var hasLeftApp = false

    private let session = ClaudeSession()
    private var server: BridgeServer?
    private var configFile: URL { AppPaths.helperConfigFile(show.id) }
    /// The latest message of its Claude, which is its report once it has ended.
    private var message = (id: String?.none, text: "")
    private var picture: MCPContent?
    private var windowTitle = ""
    /// When it did something last.
    private var actedAt: Date?
    private var callsUnderWay = 0

    init(show: HelperOnShow, useID: String?, app: HelperApp, limits: HelperLimits, besides lead: ToolRouter) {
        self.show = show
        self.useID = useID
        self.limits = limits
        limit = HelperLimit(id: show.id, app: app)
        router = ToolRouter(helper: limit, besides: lead)
        router.maximumActions = limits.actions
        router.maximumCalls = limits.calls
        limit.onStep = { [weak self] in self?.does($0) }
        limit.onOutOfSteps = { [weak self] in self?.ends(.outOfSteps) }
    }

    // MARK: Starting

    /// Starts its Claude Code, which takes a few seconds to be ready. Meanwhile it goes to its app and looks at it, so that Claude can begin with an action.
    /// - Parameter ready: waits until the screen is the user's, unless this has come to its end by then.
    func start(task: String, executable: String, settings: ClaudeSettings, once ready: @escaping (_ isOver: () -> Bool) async -> Void) throws {
        let core = MCPServerCore(name: ToolCatalog.serverName, version: AppState.version, tools: ToolCatalog.forHelpers) { [weak self] name, arguments, useID in
            await self?.call(name, arguments, useID: useID) ?? .failure(HelperPrompts.hasEnded)
        }
        let server = BridgeServer(core: core)
        do {
            try server.start()
            self.server = server
            let config = ClaudeLaunch.mcpConfig(executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0], port: server.port, token: server.token)
            try config.serialized().write(to: configFile, options: .atomic)
            // The file holds a secret: readable by the user only.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)
            session.onEvent = { [weak self] in self?.heard($0) }
            session.onExit = { [weak self] exit in
                self?.ends(.gaveUp(HelperPrompts.why(exit.errorOutput.isEmpty ? ClaudeFailure(kind: .other, message: "") : ClaudeFailure.classify(exit.errorOutput))))
            }
            try session.start(executable: executable, options: ClaudeLaunchOptions(model: settings.model, effort: settings.effort, mcpConfigPath: configFile.path, systemPrompt: HelperPrompts.app),
                              workingDirectory: AppPaths.sessionDirectory)
        } catch {
            cancel()
            server.stop()
            removeConfig()
            throw error
        }
        router.beginTurn(mode: .act, ask: .important)
        Task { [weak self, limits] in
            await snooze(limits.seconds)
            self?.ends(.outOfTime)
        }
        Task { [weak self] in
            await ready { self?.isOver ?? true }
            await self?.lookFirst(task: task)
        }
    }

    private func lookFirst(task: String) async {
        guard !isOver else { return }
        callsUnderWay += 1
        let look = await router.call(name: ToolName.useApp.rawValue, arguments: .object([:]))
        callsUnderWay -= 1
        guard !isOver else { return }
        // Getting there is no part of what it does.
        router.countAnew()
        actedAt = nil
        note(look)
        var words = "", shown: MCPContent?
        for content in look.content {
            switch content {
            case .text(let text): if words.isEmpty { words = text }
            case .image: shown = content
            }
        }
        // It can go by another name than the one the lead asked for.
        if show.app != limit.app.name {
            show.app = limit.app.name
            onStep()
        }
        guard !look.isError, router.background.isOn else { return ends(.gaveUp(HelperPrompts.whyNotThere(words))) }
        let first = HelperPrompts.message(app: limit.app.name, time: Prompts.timeStamp(Date()), task: task, firstLook: words)
        do {
            try session.send(ClaudeStream.userMessageLine(content: ([.text(first)] + [shown].compactMap { $0 }).map(AttachmentMessage.block)))
        } catch {
            ends(.gaveUp(HelperPrompts.why(ClaudeFailure(kind: .other, message: ""))))
        }
    }

    // MARK: At work

    private func call(_ name: String, _ arguments: JSONValue, useID: String?) async -> MCPToolResult {
        guard !isOver else { return .failure(HelperPrompts.hasEnded) }
        callsUnderWay += 1
        defer { callsUnderWay -= 1 }
        let result = await router.call(name: name, arguments: arguments, useID: useID)
        guard !isOver else { return .failure(HelperPrompts.hasEnded) }
        note(result)
        onToolCall(name, arguments, result.isError)
        return result
    }

    private func note(_ result: MCPToolResult) {
        if let image = result.content.last(where: { if case .image = $0 { return true } else { return false } }) { picture = image }
        if let place = router.background.place { windowTitle = place.window?.title ?? "" }
    }

    private func does(_ step: String?) {
        guard !isOver else { return }
        actedAt = Date()
        guard step != show.step else { return }
        show.step = step
        onStep()
    }

    private func heard(_ event: ClaudeEvent) {
        guard !isOver else { return }
        switch event {
        case .sessionStarted(_, _, let bridgeConnected, _):
            if bridgeConnected == false { ends(.gaveUp("it couldn't reach Wingsuit's tools")) }
        case .assistantText(let text, let id):
            message = id != nil && id == message.id ? (id, message.text + text) : (id, text)
        case .planLimit(let news):
            onPlanLimit(news)
        case .tidying(true):
            // Its conversation goes on from a summary: the pictures and lists in it are gone.
            router.resetImageCount(isNewConversation: false)
        case .retrying(let attempt, _, let reason):
            Log.write("Helper \(show.number)'s Claude Code is trying again (\(reason), attempt \(attempt))")
        case .turnFinished(let result):
            if result.isError { return ends(.gaveUp(HelperPrompts.why(ClaudeFailure.classify(result.text, terminalReason: result.terminalReason)))) }
            if !result.text.trimmed.isEmpty { message.text = result.text }
            ends(message.text.trimmed.isEmpty ? .gaveUp("it said nothing") : .done)
        default: break
        }
    }

    /// How many actions it has done, without the one too many that ended it.
    var actions: Int { min(router.actionCount, limits.actions) }

    /// For the lead, which has waited for it as long as may be.
    var progress: String {
        HelperPrompts.stillAtWork(show.number, in: show.app, actions: actions, acted: actedAt.map { Date().timeIntervalSince($0) }, show.step)
    }

    // MARK: Ending

    private func ends(_ how: HelperEnd) {
        guard !isOver else { return }
        onEnd(how)
    }

    /// Nothing more is done from the moment this returns.
    func cancel() {
        isOver = true
        session.onEvent = nil
        session.onExit = nil
        router.cancelTurn()
    }

    func report(_ end: HelperEnd) -> HelperReport {
        HelperReport(number: show.number, app: show.app, label: show.label, end: end, text: message.text, actions: actions, window: windowTitle, picture: picture)
    }

    /// Ends its Claude Code, and leaves its app as the user would want to find it.
    func cleanUp() async {
        let ending = Task { await session.stop() }
        router.endTurn()
        // An app that doesn't answer holds a call up. It isn't waited for any longer than the lead waits for the app.
        let deadline = Date().addingTimeInterval(8)
        while callsUnderWay > 0, Date() < deadline { await snooze(0.02) }
        for task in router.background.tidying { await task.value }
        // One that was slow to open is still closed as it comes.
        await router.background.lateMenu?.value
        // A call that was under way can have said once more that it acts there.
        router.background.front.leaves(show.id)
        hasLeftApp = true
        await ending.value
        server?.stop()
        removeConfig()
    }

    /// At quit: nothing is waited for.
    func endNow() {
        cancel()
        session.stopNow()
        server?.stop()
        removeConfig()
    }

    private func removeConfig() { try? FileManager.default.removeItem(at: configFile) }
}
