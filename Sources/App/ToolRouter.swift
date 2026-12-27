import AppKit

/// A tool call that could not be carried out, explained for Claude.
struct ToolFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// How a request for the user's permission ended.
enum ApprovalAnswer: Equatable {
    case allowed
    case denied
    /// The user did not react in time.
    case noAnswer
    /// The request it belonged to was stopped, or ended.
    case cancelled
}

/// Carries out the tool calls Claude makes, and enforces the rules that do not
/// depend on Claude behaving: the chosen mode, Stop, permissions and a step limit.
@MainActor
final class ToolRouter {
    static let maximumActionsPerRequest = 150
    /// Every kind of tool call counts toward this one, including looking and waiting.
    static let maximumCallsPerRequest = 300
    static let maximumTextLength = 5000
    /// A wait no longer than this, in seconds, isn't worth a word of its own.
    static let shortWait = 2.0
    static let stoppedMessage = "This request was stopped: the user pressed Stop, or the Mac was locked. Do not continue with it. End your turn now."
    static let refusedMessage = "The user has not allowed something in this request, so nothing more is done on the computer until their next message. Tell them where things stand, ask what they would like instead, and end your turn."
    static let outdatedMessage = "This was not done. You sent it before the user had answered your question, and the screen may have changed since. Look at the newest screenshot, then do it again if it is still right."
    static let keyboardIsOursMessage = "Not done: one of Wingsuit's own windows, such as Settings, has the keyboard, so the keys would have gone there. Tell the user to close it, then end your turn."
    static let ownWindowInTheWayMessage = "Not done: one of Wingsuit's own windows, such as Settings or History, is in front at that spot, and screenshots leave Wingsuit's windows out. Tell the user to move it or close it, then end your turn."

    let capturer: ScreenCapturer
    let input: InputController
    let overlay: OverlayController

    /// Shows the request to the user and returns their answer.
    var requestApproval: (String) async -> ApprovalAnswer = { _ in .cancelled }
    /// The same for a change to files, with a list of every one of them to look at.
    var requestFileApproval: (String, FilePreview) async -> ApprovalAnswer = { _, _ in .cancelled }
    /// Works with the files in the folders the user chose. Supplied by the app. See ToolRouter+Files.swift.
    var files: FileDesk?
    /// Whether the floating bar covers a point on the screen.
    var isUnderBar: (CGPoint) -> Bool = { _ in false }
    /// Whether another of Wingsuit's own windows, such as Settings or History, is in front at a
    /// point on the screen. Screenshots leave them out, so Claude can't see them.
    var ownWindowCovers: (CGPoint) -> Bool = { _ in false }
    /// Lets clicks reach whatever lies under the floating bar.
    var setBarPassesClicksThrough: (Bool) -> Void = { _ in }
    /// Where typed text goes at this moment.
    var keyboardFocus: () -> KeyboardFocus = { KeyboardFocus.current(clicks: 0) }
    /// Makes sure keys go to the user's app, and not to one of Wingsuit's own windows,
    /// such as Settings, opened while Claude works. False if that could not be done.
    var handKeyboardBack: () async -> Bool = {
        guard !SafeMode.isOn, NSRunningApplication.current.isActive else { return true }
        ActiveApp.giveBack()
        for _ in 0..<100 {
            await snooze(0.01)
            if !NSRunningApplication.current.isActive { return true }
        }
        return false
    }
    /// The app in front at this moment, whose window has the keys.
    var frontAppProcessID: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    /// Called when a tool could not run because a macOS permission is missing.
    var onPermissionProblem: () -> Void = {}
    /// Called after circles are drawn or removed.
    var onHighlightsChanged: () -> Void = {}
    /// Whether the Mac is locked, or another user has it, at this moment.
    var absence: () -> Absence? = { PresenceWatcher.current() }
    /// Called when Claude would have acted although nobody can see the screen.
    var onAway: (Absence) -> Void = { _ in }
    /// Bundle identifiers of the apps the user has put off limits. Nothing is done in them.
    var offLimitsApps: () -> [String] = { [] }
    /// Carries out the remember and forget tools. Supplied by the app.
    var carryOutMemory: (MemoryRequest) -> MCPToolResult = { _ in .failure("Memory isn't available.") }
    /// Carries out the tools that have Wingsuit wait for something (AppState+Waiting.swift). Supplied by the app.
    var carryOutWaiting: (_ tool: ToolName, _ arguments: ToolArguments, _ stopped: @escaping () -> Bool) async -> MCPToolResult = { _, _, _ in
        .failure("Waiting isn't available.")
    }
    /// Carries out the learn_task tool (AppState+Teach.swift). Supplied by the app.
    var learnTask: () -> MCPToolResult = { .failure("Teaching isn't available.") }
    /// Carries out start_helper and wait_for_helpers. This and the next three are supplied by HelperCenter.
    var carryOutHelpers: (_ tool: ToolName, _ arguments: ToolArguments, _ useID: String?, _ stopped: @escaping () -> Bool) async -> MCPToolResult = { _, _, _, _ in
        .failure("Helpers aren't available.")
    }
    /// Whether helpers are at work: the lead leaves the screen to the user then.
    var helpersAreWorking: () -> Bool = { false }
    /// What helpers report that have ended since the lead was last told, for the answer to its call. It counts as told from then on.
    var takeHelperReports: () -> [MCPContent] = { [] }
    /// Called as the user has said no to something, or hasn't answered, so that nothing more is done for this request. Before Claude
    /// hears of it. If they said more than no, `talk.hasWordsForClaude` is true already.
    var onRefused: () -> Void = {}
    /// Called right before something is done at a place in a window in the background, with that place.
    var onSpot: (HelperSpot) -> Void = { _ in }
    /// Counts the user's own clicks and key presses while Claude works.
    let userInput = UserInputWatch()
    /// What the user says or types while Claude works, which Claude gives way to (ToolRouter+Talking.swift).
    let talk = TalkGate()
    /// How many times the user has clicked or pressed a key by their own hand, so far: what an
    /// action brings about while it stays the same is Claude's doing.
    var userInputCount: () -> Int = { 0 }
    /// The same without keys such as ⌘ and ⌥ by themselves: while it stays the same, they haven't begun to work anywhere.
    var userTouchCount: () -> Int = { 0 }
    /// Hides an app, as ⌘H would, and says whether that could be asked for. Never in the self-test's safe mode.
    var hideApp: (AppIdentity) -> Bool = { app in
        guard !SafeMode.isOn else { return false }
        var hidden = false
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) where running.hide() {
            hidden = true
        }
        return hidden
    }
    /// Called as each action begins, once it is known to be allowed, with the words that say what it does:
    /// Claude's own, or “Clicking” and the like. Each action of a list has its own.
    var onActing: (String) -> Void = { _ in }
    /// The apps whose menus choose_menu uses (ToolRouter+Menus.swift).
    var menuHooks = MenuHooks.current
    /// What macOS says about Spaces and full screen (ToolRouter+FullScreen.swift).
    var spaces = SpaceHooks.current
    /// The app in front as Claude's last action began, and the app in full screen Claude was told about
    /// during this request.
    var frontBeforeAction: pid_t?
    var toldOfFullScreen: pid_t?
    /// Working in one app's window while the user goes on in another (ToolRouter+Background.swift).
    let background: BackgroundWork
    /// Set if this router is a helper's: what that may do, and where (ToolRouter+Helpers.swift).
    let helper: HelperLimit?
    /// Who else works in an app, or has just done so. Supplied by HelperCenter.
    var occupant: (MenuApp) -> AppOccupant? = { _ in nil }
    var backgroundHooks = BackgroundHooks.current
    /// Called when Claude begins to work in an app in the background, and with nil once it no longer does.
    var onBackgroundChanged: (MenuApp?) -> Void = { _ in }
    /// Called with true as Claude is about to do something with the pointer, the keyboard or what is in front, and with
    /// false as it leaves all that to the user.
    var onTakingScreen: (Bool) -> Void = { _ in }
    /// Called with true just before Claude takes over the screen without a question, for the user to know, and with false once
    /// that has been long enough.
    var onNeedingScreen: (Bool) -> Void = { _ in }
    /// How things stood once Claude's last action of this request was over: an off-limits app
    /// it opened may only come to the front after that (ToolRouter+OffLimits.swift).
    var afterLastAction: AppsInFront?

    private(set) var mode: AssistMode = .act
    /// How often the user wants to be asked first, for the request in progress.
    private(set) var askLevel: AskLevel = .standard
    /// The level the request in progress was sent with, which Claude goes by.
    private var askLevelSent: AskLevel = .standard
    /// The user has just allowed what Claude asked about. With "Before every
    /// action" chosen, that covers the next action, and only that one.
    private var approvalCoversNextAction = false
    private(set) var isTurnActive = false
    private(set) var isCancelled = false
    /// Goes up with every request, so a tool call left over from an earlier
    /// request can tell that it no longer belongs.
    private(set) var turnSerial = 0
    private(set) var actionCount = 0
    private var callCount = 0
    /// How many of them there may be.
    var maximumActions = ToolRouter.maximumActionsPerRequest
    var maximumCalls = ToolRouter.maximumCallsPerRequest
    /// How often Claude has read something more from the user.
    private(set) var timesUserSaidMore = 0
    /// The user said no to something, or did not answer. Nothing more is done for this request, unless they
    /// say something more, and Claude has read that.
    private(set) var wasRefused = false {
        didSet { if wasRefused, !oldValue { onRefused() } }
    }
    /// The actions not done during this request because of that, by Claude Code's name for the call.
    private var refusedActions: Set<String> = []
    /// The actions that ended part-way during this request, such as a list of
    /// actions or some typing cut short, by Claude Code's name for the call.
    private var actionsEndedEarly: Set<String> = []
    /// How far each list of actions of this request got, by Claude Code's name for the call.
    var listProgress: [String: ActionBatch.Progress] = [:]
    /// The calls of use_app that went on in front of the user after all, with the app: the history doesn't say “in the background” then.
    var wentOnInFront: [String: String] = [:]
    /// The user has answered a question during this request.
    private var hasAnswered = false
    /// The actions Claude has announced during this request, by Claude Code's
    /// name for the call: true for those sent in one go with a question, after it.
    private var announced: [String: Bool] = [:]
    /// Screenshots handed to Claude since the count was last reset. A single
    /// conversation can only hold so many pictures.
    private(set) var imagesReturned = 0
    /// How to convert coordinates from the screenshot Claude saw last.
    private(set) var lastMapping: ScreenMapping?
    /// The latest picture taken of the display Claude is working on during this
    /// request: what the screen looked like before the next action.
    private(set) var lastPicture: CGImage?
    /// Where in Claude's work the next wait is, and in a list, the picture Claude had as it began (ToolRouter+Wait.swift).
    var waitPlace = WaitPlace.byItself
    var pictureBeforeList: CGImage?
    /// The display Claude is working on.
    private(set) var displayID = CGMainDisplayID()
    /// For Rewrite: during this request, keys go only to this app, where the text to type over is selected.
    private(set) var keysOnlyFor: SelectionSource?

    init(capturer: ScreenCapturer, input: InputController, overlay: OverlayController, background: BackgroundWork? = nil, helper: HelperLimit? = nil) {
        self.capturer = capturer
        self.input = input
        self.overlay = overlay
        self.background = background ?? BackgroundWork()
        self.helper = helper
        userInputCount = { [weak self] in self?.userInput.count ?? 0 }
        userTouchCount = { [weak self] in self?.userInput.touches ?? 0 }
        keyboardFocus = { [weak input] in KeyboardFocus.current(clicks: input?.mouse.presses.countOffChat ?? 0) }
        input.mouse.windowInFront = { [weak self] point in self?.windowsInFront(at: [point]).first??.number }
        // However long the pointer rested somewhere, the cursor stays for a while after that.
        input.lending.onHoldEnded = { [weak overlay] in overlay?.cursor.stay() }
        input.keysMustWait = { [weak self] in self.map { $0.isTurnActive && $0.talk.keysMustWait() } ?? false }
        input.beforeKeysGo = { [weak self] in await self?.talk.takeKeyboardBack() }
    }

    // MARK: Request lifecycle

    /// `display` is the one the floating bar is on: the one the user is looking at.
    func beginTurn(mode: AssistMode, ask: AskLevel = .standard, display: CGDirectDisplayID = CGMainDisplayID()) {
        self.mode = mode
        // A helper has neither the pointer nor the keyboard.
        if mode.mayOperate, helper == nil {
            overlay.cursor.begin()    // ready before the first click needs it
            input.mouse.start()
            input.hand.start()
        }
        askLevel = ask
        askLevelSent = ask
        approvalCoversNextAction = false
        workOn(Displays.connected(display))
        turnSerial += 1
        isTurnActive = true
        isCancelled = false
        actionCount = 0
        callCount = 0
        wasRefused = false
        refusedActions = []
        actionsEndedEarly = []
        listProgress = [:]
        wentOnInFront = [:]
        hasAnswered = false
        announced = [:]
        keysOnlyFor = nil
        afterLastAction = nil
        frontBeforeAction = nil
        toldOfFullScreen = nil
        beginBackground()
        if helper == nil { userInput.start() }
        // The screen may have changed since the last request, so coordinates
        // must come from a screenshot taken during this one.
        lastMapping = mappingForTesting
        lastPicture = nil
    }

    /// The user picked another "Ask before acting" while Claude works. Wingsuit's own part
    /// applies at once: asking before every action, or answering Claude's questions itself.
    /// Claude hears of it with the next request.
    func changeAskLevel(_ level: AskLevel) {
        // Told that Wingsuit asks before every action, Claude asks nothing itself during this
        // request: until it is done, only Never stops Wingsuit's questions.
        let level = askLevelSent == .everyAction && level != .never ? .everyAction : level
        guard level != askLevel else { return }
        askLevel = level
        approvalCoversNextAction = false
    }

    /// Whether an action was left undone because the user said no, or did not answer.
    func didRefuse(_ useID: String) -> Bool {
        refusedActions.contains(useID)
    }

    /// Whether an action ended part-way: Claude hears how far it got, with a
    /// screenshot, but it was not done.
    func didEndEarly(_ useID: String) -> Bool {
        actionsEndedEarly.contains(useID)
    }

    func noteEndedEarly(_ useID: String?) {
        if let useID { actionsEndedEarly.insert(useID) }
    }

    /// For the request in progress, lets keys go only to this app: typing over a selection must
    /// never land anywhere else. Nil lets them go wherever the user is.
    func sendKeysOnly(to app: SelectionSource?) {
        keysOnlyFor = app
    }

    /// Why keys can't go to the app in front now, if they can't. Asked before every key
    /// that goes, by itself or in a list of actions.
    func keysGoElsewhere() -> String? {
        guard let target = keysOnlyFor else { return nil }
        if let processID = target.processID, frontAppProcessID() == processID { return nil }
        let app = target.appName.map { "“\($0)”, where the text to rewrite is selected," }
            ?? "the app where the text to rewrite is selected"
        return "Not done: \(app) is no longer in front, so the keys would have gone to another app. Don't bring it back "
            + "or type anywhere else: give the new version in your reply, tell the user to select the text again and press "
            + "Rewrite if they want it replaced, and end your turn."
    }

    /// The user answered a question of Wingsuit's own: what Claude decided on before that is out of date.
    func noteAnswered() { hasAnswered = true }
    /// They didn't answer one that nothing more can be done without.
    func refuseTheRest() { wasRefused = true }

    /// What Claude saw last no longer says where anything is, as it looks at something else now.
    func forgetPicture() {
        lastMapping = nil
        lastPicture = nil
    }
    /// The latest picture of the window Claude works in in the background, to tell when an action has shown.
    func notePicture(_ image: CGImage) { lastPicture = image }

    /// The user pressed Stop: whatever is running ends, and nothing further is carried out.
    func cancelTurn() {
        isCancelled = true
        background.brake.pull()
        putPointersAway()
    }

    /// Claude has read something more from the user, which may change what it does next: an earlier no no longer
    /// keeps it from acting, and an earlier yes covers nothing more.
    func userSaidMore() {
        timesUserSaidMore += 1
        wasRefused = false
        approvalCoversNextAction = false
        background.claudeHasRead()
    }

    /// The user has just said something more, on its way to Claude. It can say where they want it done: “do it here instead”, or
    /// “in the background, please”. Then they keep the screen from this moment on. Not for a Rewrite, which types over the
    /// selection in front.
    func userAdded(_ words: String) {
        guard isTurnActive, mode.mayOperate, keysOnlyFor == nil else { return }
        let wasBeside = background.isBeside
        background.addedIn = usersOwnApp()
        background.hears(words)
        if background.isBeside, !wasBeside { onTakingScreen(false) }
    }

    /// Claude Code has announced an action. If Claude sent it in one go with a
    /// question to the user, it was decided without the answer, and will not be carried out.
    func noteAction(_ useID: String, sentWithQuestion: Bool) {
        announced[useID] = sentWithQuestion
    }

    /// Whether an action was decided before the user answered. Its announcement
    /// and the call itself come by different ways, so either can be first.
    private func isOutdated(_ useID: String?, stopped: () -> Bool) async -> Bool {
        guard hasAnswered, let useID else { return false }
        let deadline = Date().addingTimeInterval(1)
        while announced[useID] == nil, !stopped(), Date() < deadline { await snooze(0.005) }
        return announced[useID] ?? false
    }

    /// Called when a new Claude Code process starts with an empty conversation, or shortens a long one.
    func resetImageCount(isNewConversation: Bool = true) {
        imagesReturned = 0
        background.forgetConversation(isNew: isNewConversation)
    }

    /// Pictures the user attached to a request count towards what the conversation holds.
    func noteImagesSent(_ count: Int) {
        imagesReturned += max(count, 0)
    }

    func endTurn() {
        isTurnActive = false
        isCancelled = false
        keysOnlyFor = nil
        afterLastAction = nil
        userInput.stop()
        input.mouse.stop()
        input.hand.stop()
        endBackground()
        letThroughBar(false)
        putPointersAway()
        input.restoreInputSource()
    }

    /// What has been done so far doesn't count any more, against how much may be.
    func countAnew() { (actionCount, callCount) = (0, 0) }

    // MARK: Entry point

    func call(name: String, arguments: JSONValue, useID: String? = nil) async -> MCPToolResult {
        guard let helper else { return await carryOut(name: name, arguments: arguments, useID: useID) }
        return Self.withoutWaysOut(await carryOut(name: name, arguments: helper.inItsApp(name, arguments), useID: useID))
    }

    private func carryOut(name: String, arguments: JSONValue, useID: String?) async -> MCPToolResult {
        guard let tool = ToolName(rawValue: name) else {
            return .failure("Unknown tool \(name).")
        }
        guard isTurnActive else {
            return .failure("No request from the user is in progress.")
        }
        if isCancelled || stopIfAway() {
            return .failure(Self.stoppedMessage)
        }
        callCount += 1
        if callCount > maximumCalls {
            helper?.onOutOfSteps()
            return .failure("This request has reached the limit of \(maximumCalls) steps. Stop and tell the user where things stand.")
        }

        // True once this call should go no further: the user pressed Stop, the
        // Mac was locked, or the request it belongs to is over.
        let serial = turnSerial
        let stopped: () -> Bool = { [weak self] in
            guard let self else { return true }
            return self.isCancelled || !self.isTurnActive || self.turnSerial != serial || self.stopIfAway()
        }

        if let helper {
            if let refusal = HelperRules.refusal(for: tool, hasPlace: background.isOn) { return .failure(refusal) }
            await helper.giveWay(unless: stopped)
            if stopped() { return .failure(Self.stoppedMessage) }
        }
        // A list of nothing but waits goes by the rules for a wait.
        let operates = tool == .doActions ? ActionBatch.operatesComputer(arguments) : tool.operatesComputer
        // What the chosen mode does not allow (AssistModeRules.swift), whatever Claude tries.
        if tool != .doActions || operates, let refusal = mode.refusal(for: tool) {
            return .failure(refusal)
        }
        if operates {
            if let refusal = refusalToAct(tool, useID) { return refusal }
            if await isOutdated(useID, stopped: stopped) {
                return .failure(Self.outdatedMessage)
            }
            if stopped() {
                return .failure(Self.stoppedMessage)
            }
            // An off-limits app that Claude's last action opened may only have come to the front since. (While Claude works
            // in the background, what is in front is the user's doing, and working with files touches nothing on the screen.)
            if !background.isOn, tool.usesScreen, let late = await offLimitsAppOpenedLate() { return .failure(late) }
            // The actions of a list count one by one, as each is done.
            if tool != .doActions, let limit = countAction() { return limit }
        }
        // Another Claude does the work, and this one goes on, or waits for it.
        if tool.managesHelpers {
            Log.write("Tool: \(name)")
            return await carryOutHelpers(tool, ToolArguments(arguments), useID, stopped)
        }
        // In the background, everything goes a way of its own, which leaves the pointer, the keyboard and what is in
        // front to the user.
        if goesToBackground(tool) {
            let covered = operates && approvalCoversNextAction
            if operates { approvalCoversNextAction = false }
            Log.write("Tool: \(name), in the background")
            let result = await callInBackground(tool, arguments, coveredByApproval: covered, useID: useID, stopped: stopped)
            if wasRefused, let useID { refusedActions.insert(useID) }
            if result.isError { Log.write("Tool \(name) reported a problem") }
            return result
        }
        if operates, tool.usesScreen {
            if let refusal = refusalToTakeScreen(tool, arguments) { return .failure(refusal) }
            if let notNow = await whyNotSeenNow(tool, useID: useID, stopped: stopped) { return notNow }
            takeScreen(for: tool)
        }
        // Kept for the next action, to notice an off-limits app that this one opened late.
        defer {
            if operates, tool.usesScreen {
                afterLastAction = appsInFront()
                background.touchesAfterAction = userTouchCount()
            }
        }

        Log.write("Tool: \(name)")
        // What is carried out. Asked first, the user allows the very menu item they were shown.
        var toDo = arguments
        do {
            // Keys go to the active app, which must not be Wingsuit itself. So does what is chosen from its menus.
            if tool == .typeText || tool == .pressKey || tool == .chooseMenu, !(await handKeyboardBack()) {
                Log.write("Not done: a Wingsuit window has the keyboard")
                return .failure(Self.keyboardIsOursMessage)
            }
            if stopped() { return .failure(Self.stoppedMessage) }
            if operates {
                // What the user allowed covers the next action only, whatever it is.
                let covered = approvalCoversNextAction
                approvalCoversNextAction = false
                if tool == .doActions {
                    // Each action of the list is checked for off-limits apps as it would be by itself
                    // (see `act`), and the list ends should it bring one forward (ToolRouterBatch.swift).
                    let result = await doActions(arguments, coveredByApproval: covered, useID: useID, stopped: stopped)
                    if wasRefused, let useID { refusedActions.insert(useID) }
                    return result
                }
                if tool.worksWithFiles {
                    // Asks by itself, about every file at once, also when Claude has asked about it already.
                    let result = await changeFiles(tool, arguments, useID: useID, stopped: stopped)
                    if wasRefused, let useID { refusedActions.insert(useID) }
                    if result.isError { Log.write("Tool \(name) reported a problem") }
                    return result
                }
                if askLevel == .everyAction, !covered {
                    switch try await askFirst(tool, name: name, input: arguments, useID: useID, stopped: stopped) {
                    case .allowed(let allowed):
                        toDo = allowed
                    case .refused(let refusal):
                        if wasRefused, let useID { refusedActions.insert(useID) }
                        return refusal
                    }
                }
                // While the user decided, a window of Wingsuit's may have got the keyboard.
                if tool == .typeText || tool == .pressKey || tool == .chooseMenu, !(await handKeyboardBack()) {
                    Log.write("Not done: a Wingsuit window has the keyboard")
                    return .failure(Self.keyboardIsOursMessage)
                }
            }
            // Typing over a selection: only into the app it is in, checked just before the keys go.
            if ActionBatch.sendsKeys(ActionBatch.Step(tool: tool, arguments: arguments)), let elsewhere = keysGoElsewhere() {
                Log.write("Not done: the app with the selection is no longer in front")
                return .failure(elsewhere)
            }
            // An action can bring an off-limits app forward without touching its windows:
            // a click on a document of it, a shortcut, a link, Spotlight. It is hidden again
            // when that is Claude's doing, and Claude is told. Done whether the action went
            // as planned or not: stopped after Return in Spotlight, it may still have opened one.
            // (A list of nothing but waits brings nothing forward.)
            let before = operates && Self.mayBringAppsForward(tool) ? appsInFront() : nil
            var result = try await perform(tool, ToolArguments(toDo), useID: useID, stopped: stopped)
            if let before { result = await tellingOfOffLimitsApp(broughtForwardSince: before, result, stopped: stopped) }
            // From the picture of the whole screen, Claude knows that it no longer works in a window of its own.
            if !result.isError, [.screenshot, .wait, .openApp, .openURL].contains(tool) { background.windowWasLeft = false }
            if result.isError { Log.write("Tool \(name) reported a problem") }
            return result
        } catch let error as ToolFailure {
            Log.write("Tool \(name) failed: \(error.message)")
            return .failure(error.message)
        } catch let error as ToolArguments.ArgumentError {
            return .failure(error.description)
        } catch let error as KeyCombo.ParseError {
            return .failure(error.description)
        } catch let error as InputError {
            return .failure(error.description)
        } catch {
            Log.write("Tool \(name) failed: \(error)")
            return .failure("That did not work: \(error.localizedDescription)")
        }
    }

    // MARK: Tools

    func perform(_ tool: ToolName, _ arguments: ToolArguments, useID: String?,
                 stopped: @escaping () -> Bool) async throws -> MCPToolResult {
        switch tool {
        case .screenshot:
            if let number = try arguments.optionalInt("display") {
                let displays = Displays.all()
                guard displays.indices.contains(number - 1) else {
                    throw ToolFailure(displays.count == 1
                        ? "This Mac has only one display. Leave display out."
                        : "This Mac has \(displays.count) displays. display must be a number from 1 to \(displays.count).")
                }
                workOn(displays[number - 1])
            }
            let shot = try await capture(stopped: stopped)
            return try screenshotResult("Screenshot", shot)

        case .click, .drag, .scroll, .typeText, .pressKey, .chooseMenu, .moveMouse, .wait:
            // A pointer that was moved somewhere to rest has rested there until its picture was taken.
            defer { input.lending.endHold() }
            return try await act(tool, arguments, keysGoTo: nil, stopped: stopped) { outcome, stopped in
                await self.report(outcome, useID: useID, stopped: stopped)
            }

        case .doActions:
            // Only a list of waits comes this way: the others are carried out where the user is asked.
            return await doActions(.object(arguments.members), coveredByApproval: false, useID: useID, stopped: stopped)

        case .openApp:
            let name = try appName(arguments)
            if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return .failure(refusal) }
            saysWhatItDoes(tool, arguments)
            frontBeforeAction = frontAppProcessID()
            let windowsBefore = AppLookup.current.windowsInFront()
            if SafeMode.isOn {
                openingRecorder?(.app(name))
                return await afterBringingForward("Opened \(name).", windowsBefore: windowsBefore, stopped: stopped)
            }
            let inFront = AppLookup.current.frontmostApp()
            let inputBefore = userInputCount()
            let outcome = await Subprocess.run("/usr/bin/open", ["-a", name], timeout: 15)
            if let outcome, outcome.timedOut {
                return await afterAction("\(name) is slow to open and may still be starting.", settle: .none, stopped: stopped)
            }
            guard let outcome, outcome.status == 0 else {
                throw ToolFailure("No application named “\(name)” was found on this Mac.")
            }
            await waitUntilFrontmost(named: name, timeout: 3, stopped: stopped)
            // It went by another name than the ones the list knows.
            if let app = offLimitsAppInFront(), app.bundleID != inFront?.bundleID {
                Log.write("An app that was opened turned out to be off limits")
                if userInputCount() == inputBefore, await hideAgain(app) { return .failure(OffLimits.hiddenAgain(app.name)) }
                return .failure("That opened \(app.name), which the user has put off limits. Don't use it; tell the user to do that part themselves.")
            }
            return await afterBringingForward("Opened \(name).", windowsBefore: windowsBefore, stopped: stopped)

        case .openURL:
            let (url, host) = try webAddress(arguments)
            if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return .failure(refusal) }
            saysWhatItDoes(tool, arguments)
            frontBeforeAction = frontAppProcessID()
            if SafeMode.isOn {
                openingRecorder?(.webPage(url))
                return await afterAction("Opened \(host).", settle: .loadingPage, stopped: stopped)
            }
            guard NSWorkspace.shared.open(url) else {
                throw ToolFailure("The address could not be opened.")
            }
            return await afterAction("Opened \(host).", settle: .loadingPage, stopped: stopped)

        case .useApp, .bringToFront:
            throw ToolFailure("That can't be done here.")    // every call of theirs goes to ToolRouter+Background.swift

        case .highlight:
            let entries = try arguments.array("items")
            guard !entries.isEmpty else { throw ToolFailure("items must contain at least one circle.") }
            var items: [HighlightItem] = []
            for entry in entries.prefix(ToolCatalog.maximumHighlights) {
                let fields = ToolArguments(entry)
                let point = try screenPoint(fields, x: "x", y: "y")
                let label = ActionDescriber.preview(try fields.optionalString("label") ?? "", limit: 80)
                items.append(HighlightItem(point: overlayPoint(point), label: label,
                                           clickCompletesStep: try fields.optionalBool("click") ?? true))
                if let refusal = try offLimitsRefusal(tool, arguments, points: [point]) { return .failure(refusal) }
            }
            overlay.showHighlights(items)
            onHighlightsChanged()
            return .text(items.count == 1
                ? "A circle is now showing on the user's screen."
                : "\(items.count) circles are now showing on the user's screen.")

        case .clearHighlights:
            overlay.clearHighlights()
            onHighlightsChanged()
            return .text("The circles have been removed.")

        case .requestApproval:
            let action = ActionDescriber.preview(try arguments.string("action"), limit: 240)
            guard !action.isEmpty else { throw ToolFailure("Describe the action you want approved.") }
            if askLevel == .never {
                Log.write("Approval: not asked, as the user chose")
                return .text("APPROVED. The user chose in Wingsuit's settings never to be asked first, so go ahead with “\(action)” without waiting for an answer. Do not call request_approval again during this request.")
            }
            putPointersAway()    // it is the user's turn
            let answer = await askUser(action)
            Log.write("Approval: \(answer)")
            if stopped() { return .failure(Self.stoppedMessage) }
            hasAnswered = true
            wasRefused = answer != .allowed
            switch answer {
            case .allowed:
                // While deciding, the user may have scrolled or switched windows.
                // Coordinates from before no longer count, and Claude sees how things are now.
                lastMapping = mappingForTesting
                approvalCoversNextAction = true
                let scope = askLevel == .everyAction ? " This covers your next action only: ask again before the one after it." : ""
                return await afterAction("APPROVED. The user allowed exactly this: “\(action)”.\(scope)", settle: .none, stopped: stopped)
            case .denied:
                return .text("DENIED. The user does not want this done. Do not do it, and do not look for another way to get the same result. Nothing more can be done on the computer during this request: ask what they would like instead, and end your turn.")
            case .noAnswer:
                return .text("NO ANSWER. The user did not respond in time; they may be away. Do not do it. Nothing more can be done on the computer during this request: say what is waiting for their OK, and end your turn.")
            case .cancelled:
                return .failure("The question was withdrawn before the user answered. Do not do it.")
            }

        case .remember, .forget:
            return carryOutMemory(try memoryRequest(tool, arguments))

        case .watchFor, .setTimer, .stopWaiting:
            // What Claude is to do later is done on the computer too: after the user's no, only telling them is left.
            if wasRefused, tool != .stopWaiting, WaitOrder.line(try arguments.optionalString("then"), limit: 1) != nil {
                if let useID { refusedActions.insert(useID) }
                return .failure(Self.refusedMessage)
            }
            return await carryOutWaiting(tool, arguments, stopped)
        case .listFiles, .readFile:
            return await lookAtFiles(tool, arguments, stopped: stopped)

        case .changeFiles, .newFile, .undoFiles:
            // Carried out where the user is asked.
            return await changeFiles(tool, .object(arguments.members), useID: useID, stopped: stopped)
        case .learnTask:
            return learnTask()

        case .startHelper, .waitForHelpers:
            // They go their own way before (see `call`).
            throw ToolFailure("\(tool.rawValue) can't be done here.")
        }
    }

    // MARK: Helpers

    /// What came of asking the user before an action.
    private enum AskedFirst {
        /// They allowed it: just what is to be done.
        case allowed(JSONValue)
        /// It isn't to be done, and what to tell Claude.
        case refused(MCPToolResult)
    }

    /// With "Before every action" chosen, Wingsuit asks the user itself before
    /// any action Claude did not ask about. The spots it would act on are circled
    /// while the question is up.
    private func askFirst(_ tool: ToolName, name: String, input: JSONValue, useID: String?,
                          stopped: @escaping () -> Bool) async throws -> AskedFirst {
        let arguments = ToolArguments(input)
        // Nothing is asked about that would only fail.
        try validate(tool, arguments)
        let step = ActionBatch.Step(tool: tool, arguments: input)
        let spots = try spots(of: step)
        // Nothing is asked about that would be refused.
        if let refusal = try offLimitsRefusal(tool, arguments, points: spots) ?? ownWindowRefusal(tool, points: spots) {
            return .refused(.failure(refusal))
        }
        var asked = input, allowed = input
        if tool == .chooseMenu {
            let item = try await menuItemToAskAbout(input, stopped: stopped)
            if let problem = item.problem { return .refused(.failure(problem)) }
            (asked, allowed) = (item.asked, item.allowed)
        }
        let question = ActionDescriber.approvalQuestion(toolName: name, input: asked)
        let refusal = await ask(question, circling: circles(for: [step], at: spots), watchingKeys: ActionBatch.sendsKeys(step),
                                before: tool.rawValue, useID: useID, stopped: stopped)
        return refusal.map(AskedFirst.refused) ?? .allowed(allowed)
    }

    /// The spots on the screen an action works on, from the places in the latest screenshot it names.
    func spots(of step: ActionBatch.Step) throws -> [CGPoint] {
        let arguments = ToolArguments(step.arguments)
        switch ActionBatch.spotCount(step) {
        case 1: return [try screenPoint(arguments, x: "x", y: "y")]
        case 2: return [try screenPoint(arguments, x: "from_x", y: "from_y"), try screenPoint(arguments, x: "to_x", y: "to_y")]
        default: return []
        }
    }

    /// The circles to show while the user is asked about actions: one for each place
    /// they work on, numbered the way the question names them. `spots`: where the
    /// actions' spots are on the screen, in order (see `ActionBatch.spots`).
    func circles(for steps: [ActionBatch.Step], at spots: [CGPoint]) -> [CGPoint] {
        var circles: [CGPoint] = []
        // Numbered in the order the circles first come up, so a new one is the next number.
        for (spot, number) in zip(spots, ActionBatch.circleNumbers(ActionBatch.spots(steps))) where number > circles.count {
            circles.append(spot)
        }
        return circles
    }

    /// Shows a question to the user. Once they have allowed it, their click on Allow is none of their own moves in the window behind.
    func askUser(_ question: String, about files: FilePreview? = nil) async -> ApprovalAnswer {
        let answer: ApprovalAnswer
        if let files { answer = await requestFileApproval(question, files) } else { answer = await requestApproval(question) }
        if answer == .allowed { background.front.moves.answered() }
        return answer
    }

    /// Asks the user about an action, or a list of them, with the spots it works on
    /// circled meanwhile. Returns what to tell Claude if it is not to be done.
    ///
    /// The user can take a while to decide. Allowed, the action is only done if things at the
    /// circled spots look as they did while the question was up: a list may have moved down a
    /// row, or another window come over a spot. Otherwise Claude gets a new screenshot instead,
    /// to do it again with new positions, which the user is asked about again.
    ///
    /// `about`: for a change to files, all of them, for the user to look at.
    func ask(_ question: String, about files: FilePreview? = nil, circling spots: [CGPoint], watchingKeys: Bool, before what: String, useID: String?,
             stopped: @escaping () -> Bool) async -> MCPToolResult? {
        // Keys go wherever the keyboard is when they are pressed. Should the user go to
        // another app, or click somewhere, while deciding, they would land somewhere else.
        let keyboardMoved = watchingKeys ? watchingFocus(or: { false }) : nil
        // Looked at all along, not only once the user has answered: another app may have
        // come to the front meanwhile, and gone again. The click on Allow doesn't count.
        let focusWatch: Task<Bool, Never>? = keyboardMoved.map { moved in
            Task { @MainActor in
                while !Task.isCancelled {
                    if moved() { return true }
                    await snooze(0.1)
                }
                return false
            }
        }
        putPointersAway()    // it is the user's turn
        if !spots.isEmpty {
            overlay.showHighlights(spots.map { HighlightItem(point: overlayPoint($0), label: "", clickCompletesStep: false) })
            onHighlightsChanged()
        }
        // How things look at the circled spots while the user decides, to compare with once they allow it.
        let answered = AnswerFlag()
        let spotsWatch = spots.isEmpty ? nil : watchingSpots(spots, answered: answered, stopped: stopped)
        let answer = await askUser(question, about: files)
        answered.set()
        focusWatch?.cancel()
        let movedMeanwhile = await focusWatch?.value ?? false
        if !spots.isEmpty {
            overlay.clearHighlights()
            onHighlightsChanged()
        }
        Log.write("Approval before \(what): \(answer)")
        // Not needed unless allowed. A look under way is waited for all the same, so that none ends later.
        if stopped() || answer != .allowed { spotsWatch?.cancel() }
        let asked = await spotsWatch?.value ?? nil
        if stopped() { return .failure(Self.stoppedMessage) }
        switch answer {
        case .allowed:
            if let keyboardMoved, movedMeanwhile || keyboardMoved() {
                Log.write("Not done: the keyboard went elsewhere while the user decided")
                return .failure("Not done: while the user was deciding, another app came to the front or they clicked somewhere, so the keys would have gone somewhere else. Take a screenshot to see where things stand, then do it again if it is still right.")
            }
            if let asked {
                let now = await lookAtSpots(spots, stopped: stopped)
                if stopped() { return .failure(Self.stoppedMessage) }
                if spotsChanged(spots, while: asked, now: now) {
                    // Not a failure for Claude, which goes on from what it sees, but not done either. Done
                    // again at new positions, it is asked about again: the user allowed what was circled.
                    Log.write("Not done: the screen changed at a circled spot while the user decided")
                    noteEndedEarly(useID)
                    return await afterAction(Self.changedWhileDeciding, settle: .none, stopped: stopped)
                }
            }
            return nil
        case .denied:
            wasRefused = true
            return .text("DENIED. The user did not allow this: “\(question)”. It was not done. Do not do it, and do not look for another way to get the same result. Nothing more can be done on the computer during this request: ask what they would like instead, and end your turn.")
        case .noAnswer:
            wasRefused = true
            return .text("NO ANSWER. The user did not respond in time to the question “\(question)”; they may be away. It was not done. Nothing more can be done on the computer during this request: say what is waiting for their OK, and end your turn.")
        case .cancelled:
            return .failure("The question was withdrawn before the user answered. It was not done.")
        }
    }

    /// Asked before every single key and click: the lock screen takes both.
    private func stopIfAway() -> Bool {
        guard let absence = absence() else { return false }
        cancelTurn()
        onAway(absence)
        return true
    }

    static let focusMoved = "another app came to the front, or the user clicked somewhere, and the rest would have ended up there. See where things stand before you go on."

    /// True as well once the keyboard may no longer belong to the app that had
    /// it at the start: the user has gone to another app, or clicked somewhere.
    /// Not on the floating bar: a click on it doesn't count (`KeyboardFocus`), as it does no harm. While Claude
    /// works, the bar takes the keyboard only if the user clicks in its text field; the keys wait then, and the
    /// keyboard is taken back before they go on (`TalkGate`).
    /// `start`: where things stood at the start, when not now.
    func watchingFocus(from start: KeyboardFocus? = nil, or stopped: @escaping () -> Bool) -> () -> Bool {
        let before = start ?? keyboardFocus()
        return { [weak self] in
            guard let self, !stopped() else { return true }
            return self.keyboardFocus() != before
        }
    }

    /// Runs an action that may have to reach something under the floating bar.
    ///
    /// The bar lets clicks through only while it covers one of these points. At
    /// any other time a click on the bar must stay one: it is how the user
    /// presses Stop. The bar grows and shrinks while Claude works, so where it
    /// is gets looked at before every step, along with `stopped`.
    ///
    /// `restingAt`: where the action leaves the pointer to rest, for a menu or a tip under the
    /// bar to show (move_mouse), and goes on waiting. Once the user takes the mouse meanwhile,
    /// to press Stop perhaps, the bar takes clicks again at once, for the rest of the action.
    ///
    /// Once the action is over, the bar takes clicks again whatever becomes of the `stopped` that
    /// the action was given: that one no longer changes anything about the bar then.
    func reachingUnderBar<Result>(_ points: [CGPoint], restingAt rest: CGPoint? = nil, stopped: @escaping () -> Bool,
                                  _ action: (_ stopped: @escaping () -> Bool) async -> Result) async -> Result {
        let underBar = points.contains(where: isUnderBar)
        var isOver = false
        letThroughBar(underBar)
        defer {
            isOver = true
            letThroughBar(false)
        }
        // The pointer no longer takes its time on the way, so the window server
        // gets a moment to let clicks through before the first one comes.
        if underBar { await snooze(0.04) }
        // Looked at often: waiting for the screen to settle looks at `stopped` only now and then.
        let resting = rest.map { PointerRest(at: $0) }
        let watch: Task<Void, Never>? = resting.map { resting in
            Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    if resting.hasLeft(at: self.input.pointerLocation()) {
                        self.letThroughBar(false)
                        return
                    }
                    await snooze(PointerRest.lookInterval)
                }
            }
        }
        defer { watch?.cancel() }
        return await action { [weak self] in
            if let self, !isOver, resting?.left != true { self.letThroughBar(points.contains(where: self.isUnderBar)) }
            return stopped()
        }
    }

    private var barLetsThrough = false

    private func letThroughBar(_ on: Bool) {
        guard on != barLetsThrough else { return }
        barLetsThrough = on
        setBarPassesClicksThrough(on)
    }

    /// Makes a display the one Claude sees, clicks and draws on.
    func workOn(_ display: CGDirectDisplayID) {
        if displayID != display {
            displayID = display
            // Coordinates from a picture of the other display mean nothing here.
            lastMapping = nil
            lastPicture = nil
        }
        let hadCircles = overlay.hasHighlights
        overlay.use(display)
        if hadCircles, !overlay.hasHighlights { onHighlightsChanged() }
    }

    func capture(stopped: @escaping () -> Bool) async throws -> Screenshot {
        do {
            let shot = try await standingStill(displayID, stopped: stopped) {
                try await self.capturer.capture(displayID: self.displayID, shouldAbort: stopped)
            }
            // Taking the picture takes a moment. It must not count for a request that began since.
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            workOn(shot.displayID)    // the main display, if the wanted one has been unplugged
            lastMapping = shot.mapping
            lastPicture = shot.image
            noteAppThatCameUp()
            return shot
        } catch let error as CaptureError {
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            if case .notPermitted = error { onPermissionProblem() }
            throw ToolFailure(error.description)
        }
    }

    /// A picture of the screen taken between the actions of a list was not of the
    /// display Claude works on, or that display has moved or changed size.
    struct DisplayChanged: Error {}

    /// A picture only to compare with others, between the actions of a list or while Claude waits. Unlike a
    /// screenshot for Claude, it changes nothing about which display Claude works on, or
    /// how coordinates from Claude's screenshot map to it. Throws `DisplayChanged` once the
    /// display is gone, or no longer as `mapping` has it.
    func glance(at display: CGDirectDisplayID, as mapping: ScreenMapping?, showsPointer: Bool = false,
                stopped: @escaping () -> Bool) async throws -> Screenshot {
        let shot = try await standingStill(display, stopped: stopped) {
            try await self.capturer.capture(displayID: display, showsPointer: showsPointer, shouldAbort: stopped)
        }
        if stopped() { throw ToolFailure(Self.stoppedMessage) }
        guard shot.displayID == display, mapping?.covers(Displays.bounds(display)) ?? true else { throw DisplayChanged() }
        if display == displayID { lastPicture = shot.image }
        return shot
    }

    func screenshotResult(_ lead: String, _ shot: Screenshot, counts: Bool = true) throws -> MCPToolResult {
        guard let jpeg = shot.jpegData() else {
            throw ToolFailure("The screenshot could not be encoded.")
        }
        let size = "\(shot.mapping.imageWidth)×\(shot.mapping.imageHeight)"
        if counts { imagesReturned += 1 }
        var caption = "\(lead), \(size) pixels. Coordinates are pixels in this image, from its top-left corner."
        let displays = Displays.all()
        if displays.count > 1, let index = displays.firstIndex(of: shot.displayID) {
            caption += " This is display \(index + 1) of \(displays.count). If what you need is not on it, call screenshot with another display number."
        }
        if let hidden = OffLimits.caption(hiddenApps: shot.hiddenApps) { caption += " " + hidden }
        if let note = fullScreenNote(on: shot.displayID) { caption += " " + note }
        if let empty = Self.emptiness(of: shot, bytes: jpeg.count) { caption += " " + empty.note }
        return MCPToolResult(content: [
            .text(caption),
            .image(base64: jpeg.base64EncodedString(), mimeType: "image/jpeg"),
        ], isError: false)
    }

    /// Lets the screen settle after an action, then reports it with a fresh screenshot.
    /// `isThere`: see `settledPicture`.
    func afterAction(_ summary: String, settle: SettleRule, stopped: @escaping () -> Bool, isThere: (() -> Bool)? = nil) async -> MCPToolResult {
        // Claude sees the window it works in, and nothing else of the screen.
        if background.isOn { return await afterBackgroundAction(summary, settle: settle, stopped: stopped) }
        do {
            let shot = try await settledPicture(settle, stopped: stopped, isThere: isThere)
            let summary = summary + noteOnDisturbedHover()
            return try screenshotResult("\(summary) The screen now", shot)
        } catch let failure as ToolFailure {
            if stopped() { return .failure("\(summary) \(Self.stoppedMessage)") }
            return .text("\(summary) A screenshot could not be taken afterwards: \(failure.message)")
        } catch {
            return .text("\(summary) A screenshot could not be taken afterwards.")
        }
    }

    /// Waits for the screen to settle by the rule, looking at it again and again,
    /// and returns the last picture taken. Only the first look must succeed.
    /// `look` takes each picture; by default, the screenshot Claude gets. `isThere`: whether what was opened has a
    /// window by now, asked before each picture.
    func settledPicture(_ rule: SettleRule, stopped: @escaping () -> Bool, look: (() async throws -> Screenshot)? = nil,
                        isThere: (() -> Bool)? = nil) async throws -> Screenshot {
        let start = Date()
        // The screen as it was before the action, to tell when the action has shown.
        var watch = SettleWatch(rule, before: rule.waitsForChange ? lastPicture.map { ScreenSignature($0) } : nil)
        await snooze(watch.firstPause - Date().timeIntervalSince(start))
        if stopped() { throw ToolFailure(Self.stoppedMessage) }
        let take = look ?? { try await self.capture(stopped: stopped) }
        var began = Date()
        var hasWindow = isThere?() ?? true
        var shot = try await take()
        var took = Date().timeIntervalSince(began)
        guard !rule.looksOnce else { return shot }
        while let pause = watch.pause(afterSeeing: ScreenSignature(shot.image), at: Date().timeIntervalSince(start), lookTook: took, isThere: hasWindow) {
            await snooze(pause)
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            began = Date()
            hasWindow = isThere?() ?? true
            // Should a later look fail, the picture before it is still good.
            guard let next = try? await take() else {
                if stopped() { throw ToolFailure(Self.stoppedMessage) }
                break
            }
            took = Date().timeIntervalSince(began)
            shot = next
        }
        // An app that has come to the front may only now begin to slide into view.
        if await anotherSpaceIsComing(stopped: stopped), let next = try? await take() { shot = next }
        if stopped() { throw ToolFailure(Self.stoppedMessage) }
        return shot
    }

    /// Converts coordinates from the latest screenshot into a point on the screen.
    func screenPoint(_ arguments: ToolArguments, x xKey: String, y yKey: String) throws -> CGPoint {
        let x = try arguments.double(xKey)
        let y = try arguments.double(yKey)
        guard let mapping = lastMapping else {
            throw ToolFailure("Take a screenshot first, so coordinates can be matched to the screen.")
        }
        // A display that was unplugged, moved or given another resolution since
        // the screenshot would put every point in the wrong place.
        guard mapping.covers(Displays.bounds(displayID)) else {
            lastMapping = nil
            throw ToolFailure("The display has changed since the last screenshot. Take a new screenshot first.")
        }
        guard mapping.contains(imageX: x, imageY: y) else {
            let place = String(format: "(%.0f, %.0f)", x, y)
            throw ToolFailure("\(place) is outside the latest screenshot, which is \(mapping.imageWidth)×\(mapping.imageHeight) pixels. Use coordinates from that screenshot.")
        }
        let point = mapping.screenPoint(imageX: x, imageY: y)
        return CGPoint(x: point.x, y: point.y)
    }

    /// The overlay covers one display, so its coordinates start at that display's corner.
    func overlayPoint(_ screenPoint: CGPoint) -> CGPoint {
        let origin = Displays.bounds(displayID).origin
        return CGPoint(x: screenPoint.x - origin.x, y: screenPoint.y - origin.y)
    }

    // MARK: Arguments

    /// The checks `perform` makes before it does anything, made before the user is asked.
    /// Coordinates are checked where the spots to circle are worked out.
    func validate(_ tool: ToolName, _ arguments: ToolArguments) throws {
        switch tool {
        case .click:
            _ = try mouseButton(arguments)
            _ = try arguments.optionalInt("clicks")
            _ = try clickFlags(arguments)
            _ = try ClickHow(checking: arguments)
        case .scroll:
            _ = try scrollDirection(arguments)
            _ = try arguments.optionalInt("amount")
        case .typeText:
            _ = try textToType(arguments)
            _ = try arguments.optionalBool("press_enter")
        case .pressKey:
            // Also whether this keyboard has the keys at all.
            let keys = try KeyPresses(arguments)
            if let combo = keys.combo { _ = try input.resolve(combo, byPlace: !keys.isPlain) }
            for case .key(let key) in keys.held { _ = try input.resolve(KeyCombo(modifiers: [], key: key), byPlace: true) }
        case .chooseMenu:
            _ = try MenuPath(arguments)
            _ = try MenuPath.namedApp(arguments)
        case .drag:
            _ = try mouseButton(arguments)
            _ = try dragSeconds(arguments)
        case .moveMouse:
            _ = try MouseMove.amount(arguments)
        case .openApp:
            _ = try appName(arguments)
        case .openURL:
            _ = try webAddress(arguments)
        case .wait:
            _ = try WaitCall(arguments)
        case .screenshot, .highlight, .clearHighlights, .requestApproval, .useApp, .bringToFront, .doActions, .remember, .forget,
             .watchFor, .setTimer, .stopWaiting, .learnTask, .listFiles, .readFile, .changeFiles, .newFile, .undoFiles, .startHelper, .waitForHelpers:
            break
        }
        if !background.isOn, arguments.has("control") { throw ToolFailure(BackgroundWording.noControls) }
    }

    private func mouseButton(_ arguments: ToolArguments) throws -> MouseButton {
        let name = try arguments.optionalString("button")?.lowercased() ?? "left"
        guard let button = MouseButton(rawValue: name) else {
            throw ToolFailure("button must be left, right or middle.")
        }
        return button
    }

    /// How long a drag takes, if Claude says so.
    private func dragSeconds(_ arguments: ToolArguments) throws -> Double? {
        guard let seconds = try arguments.optionalDouble("seconds"), seconds > InputController.dragTravel else { return nil }
        return min(seconds, HandTiming.longestDrag)
    }

    func scrollDirection(_ arguments: ToolArguments) throws -> String {
        let direction = try arguments.string("direction").lowercased()
        guard ToolCatalog.scrollDirections.contains(direction) else {
            throw ToolFailure("direction must be up, down, left or right.")
        }
        return direction
    }

    func textToType(_ arguments: ToolArguments) throws -> String {
        let text = try arguments.string("text")
        guard !text.isEmpty else { throw ToolFailure("text is empty.") }
        guard text.count <= Self.maximumTextLength else {
            throw ToolFailure("text is too long. Type at most \(Self.maximumTextLength) characters at a time.")
        }
        // Apps can take some characters for keys, such as Enter (U+0003), Escape or an arrow,
        // which the user would not see when asked. Line breaks and tabs are pressed as Return and Tab.
        for character in text where !character.isNewline && character != "\t" {
            if let key = character.unicodeScalars.first(where: {
                $0.properties.generalCategory == .control || (0xF700...0xF74F).contains($0.value)
            }) {
                throw ToolFailure("text contains \(String(format: "U+%04X", key.value)), which apps can take for a key. Press keys with press_key.")
            }
        }
        return text
    }

    func appName(_ arguments: ToolArguments) throws -> String {
        var name = try arguments.string("name").trimmed
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        guard !name.isEmpty, name.count <= 100, !name.hasPrefix("-"),
              !name.contains("/"), !name.contains("\0") else {
            throw ToolFailure("Give the application's name, such as Safari.")
        }
        return name
    }

    func webAddress(_ arguments: ToolArguments) throws -> (url: URL, host: String) {
        var address = try arguments.string("url").trimmed
        if !address.contains("://") { address = "https://" + address }
        guard let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let url = components.url else {
            throw ToolFailure("Only http and https web addresses can be opened.")
        }
        return (url, host)
    }

    private func clickFlags(_ arguments: ToolArguments) throws -> CGEventFlags {
        var modifiers = Set<KeyModifier>()
        for entry in try arguments.optionalArray("modifiers") ?? [] {
            guard let name = entry.stringValue, let modifier = KeyModifier.aliases[name.lowercased()] else {
                throw ToolFailure("modifiers may contain cmd, shift, alt and ctrl.")
            }
            modifiers.insert(modifier)
        }
        return InputController.eventFlags(for: modifiers)
    }

    private func waitUntilFrontmost(named name: String, timeout: Double, stopped: () -> Bool) async {
        let wanted = name.lowercased()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let app = NSWorkspace.shared.frontmostApplication
            let front = app?.localizedName?.lowercased() ?? ""
            if !front.isEmpty && (front == wanted || front.contains(wanted) || wanted.contains(front)) { return }
            // In another language, an app goes by another name than its file, which it can be opened by as well: by all of it,
            // so nothing less will do.
            if app?.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == wanted { return }
            if stopped() { return }
            await snooze(0.1)
        }
    }

    // MARK: Used by the self-test

    /// Pretends that every request starts with a screenshot like this one. Always nil in the app itself.
    var mappingForTesting: ScreenMapping?

    /// What open_app and open_url open.
    enum Opening: Equatable {
        case app(String)
        case webPage(URL)
    }

    /// In the self-test's safe mode nothing is opened, as no clicks or keys are sent:
    /// whatever the mode allows, no app or web page appears on the user's screen.
    /// A test can look at what would have been opened.
    var openingRecorder: ((Opening) -> Void)?
}

// MARK: - Pointer and keyboard

extension ToolRouter {
    /// How an action of the pointer or the keyboard went.
    enum ActOutcome {
        /// It was done: what to tell Claude, and how long the screen may take to show it.
        case done(String, settle: SettleRule)
        /// It ended part-way, as the keys would have gone somewhere else, or Stop came meanwhile;
        /// or it was left for later, as the user was using the mouse. Claude gets a picture with it.
        case cutShort(String)
        /// Stop came before anything was done: the whole message for Claude.
        case notDone(String)
    }

    /// Carries out one action that moves the pointer, clicks, scrolls, types, presses
    /// keys or waits, whether by itself or as part of a list.
    ///
    /// `keysGoTo` turns true once keys would no longer go where they should; without
    /// it, that is watched from the start of this action. `then` gets the outcome while
    /// the pointer is still where the action left it: when that is under the floating
    /// bar, the bar still lets it through then.
    ///
    /// Nothing is done in an app the user has put off limits (ToolRouter+OffLimits.swift):
    /// that is checked before the action, and again along the way.
    func act<Result>(_ tool: ToolName, _ arguments: ToolArguments, keysGoTo watch: (() -> Bool)?,
                     stopped: @escaping () -> Bool,
                     then: (ActOutcome, _ stopped: @escaping () -> Bool) async -> Result) async throws -> Result {
        frontBeforeAction = frontAppProcessID()
        switch tool {
        case .click:
            let how = try ClickHow(checking: arguments)
            let button = try mouseButton(arguments)
            let clicks = min(max(try arguments.optionalInt("clicks") ?? 1, 1), 3)
            let flags = try clickFlags(arguments)
            let point = how.inPlace ? try await placeInApp(stopped: stopped).point : try screenPoint(arguments, x: "x", y: "y")

            let bringsUpMenu = button == .right || flags.contains(.maskControl)
            let offLimitsWatch = OffLimitsWatch(points: [point])
            let use = try await usingPointer(for: tool, arguments, at: [point], inPlace: how.inPlace,
                                             givingBackAfter: bringsUpMenu ? PointerLoan.restAfterMenuClick : PointerLoan.restAfterAction,
                                             stopped: stopped) { stopped in
                if let seconds = how.seconds, !how.inPlace { overlay.cursor.holdDown(for: seconds) }
                return await input.click(at: point, button: button, count: clicks, flags: flags, inPlace: how.inPlace, holding: how.seconds,
                                         shouldAbort: watchingOffLimits(offLimitsWatch, or: stopped))
            }
            let held: InputController.Held
            switch use {
            case .notUsed(let outcome): return await then(outcome, stopped)
            case .used(let done):
                if how.seconds != nil, !how.inPlace { overlay.cursor.letGo(at: overlayPoint(point)) }
                if let app = offLimitsWatch.app { return await then(.notDone(OffLimits.refusal(app.name)), stopped) }
                guard let done else { return await then(.notDone("Nothing was clicked. \(Self.stoppedMessage)"), stopped) }
                held = done
            }
            // Drawn once the click is made, so that it never holds the click up.
            if how.seconds != nil || how.inPlace { overlay.ripple(at: overlayPoint(point)) } else { overlay.clicked(at: overlayPoint(point), times: clicks) }
            return await then(Self.clickOutcome(held, of: how.seconds), stopped)

        case .drag:
            let start = try screenPoint(arguments, x: "from_x", y: "from_y")
            let end = try screenPoint(arguments, x: "to_x", y: "to_y")
            let button = try mouseButton(arguments)
            let seconds = try dragSeconds(arguments)
            // Both ends are looked at until the button goes down, then only where the drag ends:
            // what it moves, such as a window, uncovers whatever was behind where it began.
            // Stopped on the way, by Stop, the Mac locking or an off-limits app, it goes back and
            // lets go where it began, so nothing is dropped anywhere (InputController.drag).
            let offLimitsWatch = OffLimitsWatch(points: [start, end])
            let use = try await usingPointer(for: tool, arguments, at: [start, end], stopped: stopped) { stopped in
                await input.drag(from: start, to: end, button: button, taking: seconds,
                                 shouldAbort: watchingOffLimits(offLimitsWatch, or: stopped)) {
                    offLimitsWatch.points = [end]
                    overlay.cursor.drag(to: overlayPoint(end), after: InputController.holdBeforeDrag, lasting: seconds ?? InputController.dragTravel)
                }
            }
            let dragged: InputController.DragOutcome
            switch use {
            case .notUsed(let outcome): return await then(outcome, stopped)
            case .used(let outcome): dragged = outcome
            }
            if dragged != .notStarted { overlay.cursor.letGo(at: overlayPoint(dragged == .done ? end : start)) }
            if let app = offLimitsWatch.app {
                return await then(.notDone((dragged == .takenBack ? Self.dragTakenBack : "") + OffLimits.refusal(app.name)), stopped)
            }
            switch dragged {
            case .leftToUser:
                Log.write("A long drag ended early: the user took the mouse")
                return await then(.cutShort(Self.dragTakenBack + Self.userTookMouse), stopped)
            case .notStarted:
                return await then(.notDone("Nothing was dragged. \(Self.stoppedMessage)"), stopped)
            case .takenBack:
                return await then(.notDone(Self.dragTakenBack + Self.stoppedMessage), stopped)
            case .done:
                return await then(.done("Dragged.", settle: .pointer), stopped)
            }

        case .scroll:
            let point = try screenPoint(arguments, x: "x", y: "y")
            let direction = try scrollDirection(arguments)
            let amount = min(max(try arguments.optionalInt("amount") ?? 5, 1), 30)
            var vertical = 0
            var horizontal = 0
            switch direction {
            case "down": vertical = amount
            case "up": vertical = -amount
            case "right": horizontal = amount
            default: horizontal = -amount    // left
            }
            let offLimitsWatch = OffLimitsWatch(points: [point])
            let use: PointerUse<Void> = try await usingPointer(for: tool, arguments, at: [point],
                                                               givingBackAfter: PointerLoan.restAfterScroll, stopped: stopped) { stopped in
                await input.scroll(at: point, vertical: vertical, horizontal: horizontal,
                                   shouldAbort: watchingOffLimits(offLimitsWatch, or: stopped))
            }
            if case .notUsed(let outcome) = use { return await then(outcome, stopped) }
            if let app = offLimitsWatch.app { return await then(.notDone(OffLimits.refusal(app.name)), stopped) }
            return await then(.done("Scrolled \(direction).", settle: .light), stopped)

        case .typeText:
            let text = try textToType(arguments)
            let pressEnter = try arguments.optionalBool("press_enter") ?? false
            if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return await then(.notDone(refusal), stopped) }
            // What is typed goes where the keyboard is, whatever the pointer rests on, and can take a while.
            input.lending.endHold()
            let offLimitsWatch = OffLimitsWatch()
            talk.keysBegin()
            let interrupted = watchingOffLimitsForKeys(offLimitsWatch, or: givingWay(or: watch ?? watchingFocus(or: stopped)))
            saysWhatItDoes(tool, arguments, lasting: Double(text.count) * InputController.secondsPerCharacter)
            let typed = await input.type(text, shouldAbort: interrupted)
            talk.keysEnded()
            if let app = offLimitsWatch.app {
                return await then(.notDone("Typing stopped after \(typed) of \(text.count) characters. " + OffLimits.keysRefusal(app.name)), stopped)
            }
            guard typed == text.count else {
                return await then(.cutShort("Typing ended after \(typed) of \(text.count) characters: \(whyKeysGiveWay ?? Self.focusMoved)"), stopped)
            }
            if pressEnter {
                let pressed = try await input.press(KeyCombo(modifiers: [], key: .named(.returnKey)), repeatCount: 1, rhythm: .brief, shouldAbort: interrupted)
                talk.keysEnded()
                if let app = offLimitsWatch.app {
                    return await then(.notDone("The text was typed, but Return was not pressed. " + OffLimits.keysRefusal(app.name)), stopped)
                }
                guard pressed == 1 else {
                    return await then(.cutShort("The text was typed, but Return was not pressed: \(whyKeysGiveWay ?? Self.focusMoved)"), stopped)
                }
            }
            return await then(.done(pressEnter ? "Typed the text and pressed Return." : "Typed the text.", settle: .light), stopped)

        case .pressKey:
            let keys = try KeyPresses(arguments)
            if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return await then(.notDone(refusal), stopped) }
            // A shortcut may be meant to change what is in front. A plain key is meant for what is there.
            let isShortcut = keys.isShortcut
            let offLimitsWatch = OffLimitsWatch()
            talk.keysBegin()
            let interrupted = givingWay(or: isShortcut ? stopped : watch ?? watchingFocus(or: stopped))
            guard let combo = keys.combo, keys.isPlain else {
                return await then(try await holdKeys(keys, arguments, offLimitsWatch, or: interrupted), stopped)
            }
            let repeatCount = keys.times
            saysWhatItDoes(tool, arguments)
            let pressed = try await input.press(combo, repeatCount: repeatCount, rhythm: repeatCount > 1 && aGameSeemsToBeInFront ? .game : .ordinary,
                                                shouldAbort: watchingOffLimitsForKeys(offLimitsWatch, or: interrupted))
            talk.keysEnded()
            if let app = offLimitsWatch.app {
                return await then(.notDone((pressed > 0 ? "Pressed \(combo.displayString) \(pressed) of \(repeatCount) times. " : "")
                                           + OffLimits.keysRefusal(app.name)), stopped)
            }
            guard pressed == repeatCount else {
                return await then(.cutShort("Pressed \(combo.displayString) \(pressed) of \(repeatCount) times: \(whyKeysGiveWay ?? Self.focusMoved)"), stopped)
            }
            let times = repeatCount > 1 ? " \(repeatCount) times" : ""
            return await then(.done("Pressed \(combo.displayString)\(times).", settle: .light), stopped)

        case .chooseMenu:
            if let refusal = try offLimitsRefusal(tool, arguments, points: []) { return await then(.notDone(refusal), stopped) }
            saysWhatItDoes(tool, arguments)
            // Meant for the app in front, unless Claude names one: then it is brought to the front.
            let elsewhere = try MenuPath.namedApp(arguments) != nil ? { false } : watch ?? watchingFocus(or: stopped)
            let outcome = try await chooseMenuItem(arguments, keysMoved: elsewhere, stopped: stopped)
            return await then(outcome, stopped)

        case .moveMouse:
            if let amount = try MouseMove.amount(arguments) {
                return try await moveMouse(by: amount, arguments, stopped: stopped, then: then)
            }
            let wanted = try screenPoint(arguments, x: "x", y: "y")
            // Right at the edge of the display, for a hidden menu bar or Dock to come out.
            let edge = edgeToPushAgainst(at: wanted)
            let point = edge?.place(near: wanted, of: Displays.bounds(displayID)) ?? wanted
            let offLimitsWatch = OffLimitsWatch(points: [point])
            // The pointer stays there for the picture, and in a list until something else needs it:
            // whoever carries out the action or the list ends that (`PointerLending.endHold`). It rests
            // there after this action is over, so it goes by the request's own `stopped`, not the action's.
            let requestStopped = stopped
            let use = try await usingPointer(for: tool, arguments, at: [point], resting: true, stopped: stopped) { stopped in
                // Looked at once more just before the move: what is under the point can change.
                let refused = watchingOffLimits(offLimitsWatch, or: stopped)
                if refused() {
                    input.lending.giveBack()    // it never moved, so that is at once
                    let refusal = offLimitsWatch.app.map { OffLimits.refusal($0.name) }
                    return await then(.notDone(refusal ?? "The pointer was not moved. \(Self.stoppedMessage)"), stopped)
                }
                input.move(to: point)
                if let edge { await input.push(against: edge, at: point, shouldAbort: refused) }
                input.lending.hold(at: point, stopped: requestStopped)
                // Claude's cursor shows where for as long as the pointer rests there, and a while longer.
                overlay.cursor.stay(CursorGlide.staysFor + input.lending.longestHold)
                let settle = edge == nil ? SettleRule.hover : await waitForBar(at: edge, stopped: stopped)
                return await then(.done("Moved the pointer.", settle: settle), stopped)
            }
            switch use {
            case .used(let result): return result
            case .notUsed(let outcome): return await then(outcome, stopped)
            }

        case .wait:
            let call = try WaitCall(arguments)
            let hasLabel = ActionLabel.given(in: arguments) != nil
            if hasLabel {
                saysWhatItDoes(tool, arguments, lasting: call.seconds)
            } else if call.seconds > Self.shortWait {
                // Nothing to point out, but in a list the chat would go on saying what the action before it was. In the words it
                // has for a wait by itself.
                onActing(ActionLabel.words(tool, arguments))
            }
            // Not of another display than the one Claude works on, or once that has changed: `glance` fails then.
            let display = displayID, mapping = lastMapping
            // Begun in the background, and in no window: Claude may be waiting for the user to leave the only one it could use. Their own typing
            // there changes the screen, and says nothing of that.
            let isFree = { [background] in !background.hasBegun || background.consent == .given && background.front.isLent }
            let waited = await carryOutWait(call, mayEnd: isFree, stopped: stopped) { over in
                // With the pointer, as in the picture Claude has: the largest that macOS offers would count as a change.
                try await self.glance(at: display, as: mapping, showsPointer: true, stopped: over).image
            }
            if hasLabel { overlay.cursor.stay() }    // not for the rest of the time it might have taken
            return await then(.done(waited, settle: .none), stopped)

        case .screenshot, .openApp, .openURL, .useApp, .bringToFront, .doActions, .highlight, .clearHighlights, .requestApproval,
             .remember, .forget, .watchFor, .setTimer, .stopWaiting, .learnTask, .listFiles, .readFile, .changeFiles, .newFile, .undoFiles,
             .startHelper, .waitForHelpers:
            throw ToolFailure("\(tool.rawValue) cannot be part of a list.")
        }
    }

    /// What Claude hears of an action done by itself: what happened, with a
    /// picture of the screen once it has settled.
    private func report(_ outcome: ActOutcome, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult {
        switch outcome {
        case .done(let summary, let settle):
            return await afterAction(summary, settle: settle, stopped: stopped)
        case .cutShort(let summary):
            noteEndedEarly(useID)
            return await afterAction(summary, settle: .none, stopped: stopped)
        case .notDone(let message):
            return .failure(message)
        }
    }

    /// The rules every action must pass, by itself or in a list: the mode the user
    /// chose (AssistModeRules.swift), the permission to control the Mac, and the user's no.
    func refusalToAct(_ tool: ToolName, _ useID: String?) -> MCPToolResult? {
        if let refusal = mode.refusal(for: tool) {
            return .failure(refusal)
        }
        // Changing files takes no leave to control the Mac.
        guard tool.worksWithFiles || input.isAvailable else {
            onPermissionProblem()
            return .failure("Wingsuit is not allowed to control this Mac yet. The user needs to turn on Accessibility for Wingsuit in the setup checklist. Tell them, then end your turn.")
        }
        if wasRefused {
            if let useID { refusedActions.insert(useID) }
            return .failure(Self.refusedMessage)
        }
        return nil
    }

    /// Counts one more action. Returns what to tell Claude once there have been too many.
    func countAction() -> MCPToolResult? {
        actionCount += 1
        guard actionCount > maximumActions else { return nil }
        helper?.onOutOfSteps()
        return .failure("This request has reached the limit of \(maximumActions) actions. Stop and tell the user where things stand.")
    }
}
