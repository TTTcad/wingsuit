import AppKit
import SwiftUI

/// One row of the conversation shown in the floating bar.
struct TranscriptItem: Identifiable, Equatable {
    enum ActionState: Equatable {
        case running, done, failed, stopped
    }

    enum Kind: Equatable {
        case user(String)
        case assistant(String)
        /// Something Claude did, such as a click.
        case action(title: String, symbol: String, state: ActionState)
        /// How the user answered when Claude asked for their OK.
        case approval(action: String, answer: ApprovalAnswer)
        /// A quiet remark from the app itself.
        case note(String)
        case problem(String)
        /// Marks where Claude's memory of the conversation starts over.
        case divider(String)
    }

    let id = UUID()
    var kind: Kind
    var toolUseID: String?
}

/// Something Claude wants the user's permission for.
struct ApprovalRequest: Identifiable, Equatable {
    let id = UUID()
    let action: String
}

/// A short remark under the text field.
struct Hint: Equatable {
    enum Action: Equatable {
        /// Comes with a button that leads to the voice permissions in System Settings.
        case openVoiceSettings
        /// Comes with a button that leads to the Keyboard page, where Dictation is.
        case openDictationSettings
    }

    var text: String
    var action: Action?
}

enum VoiceState: Equatable {
    case off
    /// Waiting for permission or for the microphone to start.
    case starting
    case listening
    /// The microphone is off, and the last words are still being worked out.
    case finishing
}

/// The app's state and behaviour: what the bar shows, and what happens when
/// the user asks for something, presses Stop, or answers an approval.
@MainActor
final class AppState: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working
        /// Stop was pressed; waiting for Claude to wind up.
        case stopping
    }

    /// What Claude is being asked.
    private enum Request {
        /// The user's own words.
        case words(String)
        /// Sent by the app in "Show me how" mode: the user has done the step.
        case nextStep(StepDone)
    }

    // MARK: What the interface shows

    @Published private(set) var items: [TranscriptItem] = []
    @Published var draft = ""
    @Published var mode: AssistMode {
        didSet {
            defaults.set(mode.rawValue, forKey: Keys.mode)
            if mode == .guide { watchStepIfWanted() } else { stepWatcher.stop() }
        }
    }
    @Published private(set) var phase: Phase = .idle { didSet { keepScreenOn(phase == .working) } }
    /// What Claude is doing right now, e.g. "Clicking…".
    @Published private(set) var statusLine = ""
    @Published private(set) var approval: ApprovalRequest?
    /// False for a moment after a question has appeared. Its Allow button comes
    /// up where the Stop button was, and a click meant for Stop must not allow anything.
    @Published private(set) var approvalCanBeAllowed = false
    @Published private(set) var voiceState: VoiceState = .off
    @Published private(set) var voiceLevel: Float = 0
    @Published private(set) var modelID: String
    @Published private(set) var effort: EffortLevel
    @Published private(set) var voiceLanguage: VoiceLanguage
    @Published private(set) var hotKey: HotKeyChoice
    /// False if macOS refused the shortcut.
    @Published private(set) var hotKeyWorks = true
    /// The exact model Claude Code says it is using, once known.
    @Published private(set) var resolvedModel: String?
    /// The models Claude Code last said it offers.
    @Published private(set) var listedModels: [ListedModel]
    /// The user asked to see the checklist although everything is set up, or
    /// has only just finished it.
    @Published private(set) var showsSetupOnRequest = false
    @Published private(set) var hasHighlights = false
    /// Claude has shown a step and waits for the user to do it.
    @Published private(set) var stepIsWaiting = false {
        didSet {
            guard stepIsWaiting != oldValue else { return }
            if stepIsWaiting { watchStepIfWanted() } else { stepWatcher.stop() }
        }
    }
    /// Wingsuit watches for the user to do the step that is showing.
    @Published private(set) var isWatchingStep = false
    /// A second Claude is looking at whether the step is done.
    @Published private(set) var isCheckingStep = false
    /// Clicking a circle that is showing counts as doing the step.
    @Published private(set) var clickFinishesStep = false
    /// The user is holding the shortcut down to talk.
    @Published private(set) var pushToTalkActive = false
    /// Claude has answered a request made while the bar was closed, and the
    /// bar has not been opened since. The menu bar icon says so.
    @Published private(set) var replyWaiting = false
    /// Chosen in Settings.
    @Published private(set) var accent: AccentColor
    /// Talking with the shortcut opens the bar, as it did at first. Off: the bar stays closed.
    @Published private(set) var opensBarWhileTalking: Bool
    @Published private(set) var playsApprovalSound: Bool
    @Published private(set) var playsDoneSound: Bool
    /// How often Claude asks before acting.
    @Published private(set) var askLevel: AskLevel
    /// The level Claude was told with the request in progress, or the last one.
    @Published private(set) var askLevelSent: AskLevel
    /// In "Show me how", the next step follows by itself once the user has done one.
    @Published private(set) var advancesStepsByItself: Bool
    /// The shortcut is switched off while a new one is being recorded in Settings.
    @Published private(set) var hotKeyIsSetAside = false
    /// A short message under the text field.
    @Published private(set) var hint: Hint?

    let setup: SetupChecker

    // MARK: Parts

    let overlay = OverlayController()
    let speech = SpeechController()
    private let capturer = ScreenCapturer()
    private let input = InputController()
    private(set) lazy var router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
    private let session = ClaudeSession()
    let stepWatcher = StepWatcher()
    private let stepChecker = StepChecker()
    /// Stands in for the second Claude in the self-test.
    var stepCheckForTesting: ((WatchedStep, Screenshot?, Screenshot) async -> StepCheckAnswer)?
    /// The step Claude showed last, for watching.
    private var waitingStep: WatchedStep?
    /// When Claude showed the step of the request in progress, or the last one.
    private var stepShownAt: Date?
    /// The screen as that step appeared, and a number that goes up whenever a picture of it
    /// still on its way would no longer be of the step.
    private var stepPictureAsShown: Screenshot?
    private var stepPictureSerial = 0
    /// What Claude has said during the request in progress.
    private var turnTexts: [String] = []
    /// Claude marked what it said as a step that has nothing to circle.
    private var turnMarkedStep = false
    private let hotKeyCenter = HotKeyCenter()
    let presence = PresenceWatcher()
    private var bridge: BridgeServer?
    weak var panel: PanelController?
    /// Opens the Settings window; supplied by the app.
    var openSettings: () -> Void = {}

    private let defaults: UserDefaults
    private enum Keys {
        static let mode = "mode"
        static let model = "model"
        static let lastGoodModel = "lastGoodModel"
        static let extraCostAccepted = "extraCostAccepted"
        static let exactModels = "exactModels"
        static let listedModels = "listedModels"
        static let effort = "effort"
        static let voiceLanguage = "voiceLanguage"
        static let hotKey = "hotKey"
        static let accent = "accent"
        static let opensBarWhileTalking = "opensBarWhileTalking"
        static let playsApprovalSound = "playsApprovalSound"
        static let playsDoneSound = "playsDoneSound"
        static let askLevel = "askLevel"
        static let advancesSteps = "advancesStepsByItself"
    }

    // MARK: Bookkeeping

    static let idleMinutesBeforeFreshStart = 15.0
    /// Circles nobody has clicked are removed after this long, unless they
    /// mark a step that is still to be done.
    static let minutesBeforeCirclesFade = 5.0
    static let maximumGuideFollowUps = 30
    static let maximumItems = 300
    static let minutesToAnswerApproval = 5
    static let secondsBeforeAllowing = 0.7
    /// Claude Code shortens a long conversation by itself. Should that ever not
    /// happen, the request after this many screenshots starts a fresh one,
    /// before there are more of them than Claude accepts.
    static let screenshotsBeforeFreshStart = 90

    /// Goes up with every request, so late timers can tell they are out of date.
    private var turnCounter = 0
    private var turnMode: AssistMode = .act
    private var turnRequest: Request = .words("")
    private var turnWasSent = false
    private var turnSawReply = false
    private var turnSawAction = false
    /// Work on the Claude Code process that must finish before the next request is sent.
    private var sessionWork: Task<Void, Never>?
    /// Goes up each time a Claude Code process is started. A new process remembers nothing.
    private var sessionEpoch = 0
    /// The process the rows on screen belong to.
    private var conversationEpoch = 0
    /// The row added for the request now being sent.
    private var requestRowID: UUID?
    private var prewarmFailed = false
    private var lastActivity = Date()
    private var lastClaudeCheck = Date.distantPast
    private var approvalContinuation: CheckedContinuation<ApprovalAnswer, Never>?
    /// The message in which Claude last asked for the user's OK.
    private var questionMessageID: String?
    /// What the conversation will say once the request being stopped has ended.
    private var stopNote = ""
    /// Keeps the screen from turning itself off.
    private var screenStaysOn: NSObjectProtocol?

    private var guideFollowUps = 0
    /// Goes up whenever a planned next step is replaced or no longer wanted.
    private var followUpSerial = 0
    private var followUpIsPlanned = false
    /// The user clicked the circled spot while Claude was still explaining it.
    private var circleWasClickedDuringTurn = false
    private var circleClickMonitor: Any?
    private var barReturn: Task<Void, Never>?

    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    /// How often the app has started listening for Esc in other apps. For the self-test.
    private(set) var timesListenedForEscape = 0
    private var housekeeping: Task<Void, Never>?
    private var hintSerial = 0
    private var hotKeyIsDown = false
    private var hotKeySerial = 0
    /// The shortcut can be held this long to talk, in seconds.
    var longestHold = 60.0
    /// What was in the text field before the user started talking.
    private var draftBeforeVoice = ""
    /// The user is talking with the shortcut while the bar is closed. It stays
    /// closed, and only what is said is sent.
    private var voiceInBackground = false
    /// The request was spoken while the bar was closed. Its answer does not open the bar.
    private var turnInBackground = false
    /// Set while such a request is being sent.
    private var sendingInBackground = false
    private static let plainStopNote = "Stopped."
    private var isStarted = false
    /// The self-test leaves the system-wide shortcut alone.
    private var registersHotKey = false

    /// The checklist has been on screen with something missing.
    private var sawUnfinishedSetup = false
    /// The text field should get the keyboard as soon as it takes the checklist's place.
    private var wantsFocusWhenReady = false
    private var barLastOpened = Date.distantPast

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        setup = SetupChecker(defaults: defaults)
        mode = AssistMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .act
        let savedModel = defaults.string(forKey: Keys.model) ?? ""
        modelID = ModelCatalog.isPlausibleModelID(savedModel) ? savedModel : ModelCatalog.defaultID
        listedModels = defaults.data(forKey: Keys.listedModels)
            .flatMap { try? JSONDecoder().decode([ListedModel].self, from: $0) } ?? []
        effort = EffortLevel(rawValue: defaults.string(forKey: Keys.effort) ?? "") ?? .standard
        voiceLanguage = VoiceLanguage(rawValue: defaults.string(forKey: Keys.voiceLanguage) ?? "") ?? .system
        hotKey = HotKeyChoice.choice(id: defaults.string(forKey: Keys.hotKey)) ?? HotKeyChoice.firstAvailable()
        accent = AccentColor(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .standard
        opensBarWhileTalking = defaults.bool(forKey: Keys.opensBarWhileTalking)
        playsApprovalSound = defaults.object(forKey: Keys.playsApprovalSound) as? Bool ?? true
        playsDoneSound = defaults.bool(forKey: Keys.playsDoneSound)
        let savedAskLevel = AskLevel(rawValue: defaults.string(forKey: Keys.askLevel) ?? "") ?? .standard
        askLevel = savedAskLevel
        askLevelSent = savedAskLevel
        advancesStepsByItself = defaults.object(forKey: Keys.advancesSteps) as? Bool ?? true
        overlay.model.accent = accent
    }

    // MARK: Derived

    var isBusy: Bool { phase != .idle }
    /// While Claude works, its place belongs to the Stop button and to Claude's questions.
    var showsChecklist: Bool { phase == .idle && (!setup.isReady || showsSetupOnRequest) }
    /// Whether to offer the "Next Step" button.
    var offersNextStep: Bool { stepIsWaiting && phase == .idle && mode == .guide }

    /// The model's name for the header: the exact one as far as it is known, e.g. "Sonnet 5.5".
    var modelTitle: String {
        if let resolvedModel { return ModelCatalog.displayName(forResolved: resolvedModel) }
        let isListed = listedModels.contains { $0.value == modelID }
        if !isListed, let exact = (defaults.dictionary(forKey: Keys.exactModels) as? [String: String])?[modelID] {
            return ModelCatalog.displayName(forResolved: exact)
        }
        return ModelCatalog.title(for: modelID, listed: listedModels)
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    // MARK: Start-up

    /// Wires everything together. Called once, after the floating bar exists.
    /// The self-test leaves the shortcut alone so it cannot collide with the real app's.
    func start(registersHotKey: Bool = true) {
        guard !isStarted else { return }
        isStarted = true

        capturer.excludedWindowNumbers = { [weak self] in
            guard let self else { return [] }
            return [self.panel?.windowNumber, self.overlay.windowNumber].compactMap { $0 }
        }

        router.requestApproval = { [weak self] action in
            await self?.askForApproval(action) ?? .cancelled
        }
        router.isUnderBar = { [weak self] point in self?.panel?.covers(point) ?? false }
        router.setBarPassesClicksThrough = { [weak self] on in
            self?.panel?.setClickThrough(on)
        }
        router.onPermissionProblem = { [weak self] in
            self?.setup.refreshPermissions()
        }
        router.onAway = { [weak self] absence in self?.userIsAway(absence) }
        presence.onAway = { [weak self] absence in self?.userIsAway(absence) }
        presence.start()
        router.onHighlightsChanged = { [weak self] in
            guard let self else { return }
            // A click on an earlier circle says nothing about the new ones.
            if self.overlay.hasHighlights { self.circleWasClickedDuringTurn = false }
            if self.overlay.hasHighlights, self.phase == .working, self.turnMode == .guide {
                self.stepAppeared(on: self.overlay.displayID)
            }
            self.circlesChanged()
        }

        startBridge()
        setUpStepWatcher()

        session.onEvent = { [weak self] event in self?.handle(event) }
        session.onExit = { [weak self] exit in self?.handleExit(exit) }

        speech.onStarted = { [weak self] in
            guard let self, self.voiceState == .starting else { return }
            self.voiceState = .listening
        }
        speech.onPartial = { [weak self] text in
            guard let self, self.voiceState != .off else { return }
            if self.voiceState == .starting { self.voiceState = .listening }
            self.draft = self.voiceInBackground ? text : Self.joined(self.draftBeforeVoice, text)
        }
        speech.onFinishing = { [weak self] in
            guard let self, self.voiceState != .off else { return }
            self.voiceState = .finishing
            self.voiceLevel = 0
        }
        speech.onLevel = { [weak self] level in
            guard let self else { return }
            self.voiceLevel = self.voiceState == .listening ? level : 0
        }
        speech.onFinished = { [weak self] text, isComplete in self?.voiceFinished(text, isComplete: isComplete) }
        speech.onFailure = { [weak self] message, remedy in self?.voiceFailed(message, remedy: remedy) }

        setup.onClaudeChanged = { [weak self] mustRestart in self?.claudeChanged(mustRestart: mustRestart) }

        hotKeyCenter.onPressed = { [weak self] in self?.hotKeyDown() }
        hotKeyCenter.onReleased = { [weak self] in self?.hotKeyUp() }
        self.registersHotKey = registersHotKey
        if registersHotKey {
            // Which shortcuts are free can change. Once one has been picked, it stays.
            if defaults.string(forKey: Keys.hotKey) == nil { defaults.set(hotKey.id, forKey: Keys.hotKey) }
            hotKeyWorks = hotKeyCenter.register(hotKey)
        }

        installKeyMonitors()
        startHousekeeping()
        refreshClaudeSoon()
    }

    /// Shows the bar when the app has just been opened.
    func presentAtLaunch(openedAtLogin: Bool, afterRestart: Bool) {
        Task {
            if openedAtLogin {
                // Stay out of the way, unless there is still something to set up.
                ActiveApp.giveBack()
                let deadline = Date().addingTimeInterval(45)
                while !self.setup.hasCheckedCLI, Date() < deadline { await snooze(0.2) }
                if self.setup.isReady { return }
            } else if self.setup.canSeeScreen, self.setup.canControl {
                // Probably all set. A moment's patience, so the checklist does not flash by.
                let deadline = Date().addingTimeInterval(1.5)
                while !self.setup.hasCheckedCLI, Date() < deadline { await snooze(0.05) }
            }
            if afterRestart { self.showsSetupOnRequest = true }
            self.showPanel(focus: true)
        }
    }

    private func startBridge() {
        let core = MCPServerCore(name: ToolCatalog.serverName, version: Self.version, tools: ToolCatalog.tools) { [weak self] name, arguments, useID in
            guard let self else { return .failure("Wingsuit is closing.") }
            return await self.router.call(name: name, arguments: arguments, useID: useID)
        }
        let server = BridgeServer(core: core)
        do {
            try server.start()
            let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
            let config = ClaudeLaunch.mcpConfig(executablePath: executable, port: server.port, token: server.token)
            let url = AppPaths.mcpConfigFile
            try config.serialized().write(to: url, options: .atomic)
            // The file holds this launch's secret: readable by the user only.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            bridge = server
            Log.write("Tool bridge listening on 127.0.0.1:\(server.port)")
        } catch {
            Log.write("Tool bridge could not start: \(error)")
        }
    }

    /// Called when the app is about to quit.
    func shutDown() {
        housekeeping?.cancel()
        speech.cancel()
        router.cancelTurn()
        resolveApproval(.cancelled)
        input.releaseEverything()
        input.restoreInputSource()
        // While it still holds them: stopping the watcher lets the checkers go only later.
        stepChecker.stopNow()
        stepWatcher.stop()
        session.stopNow()
        bridge?.stop()
        hotKeyCenter.unregister()
        try? FileManager.default.removeItem(at: AppPaths.mcpConfigFile)
        Log.write("Wingsuit quit")
        Log.flush()
    }

    // MARK: Asking Claude

    /// Sends what is in the text field.
    func submitDraft() {
        let text = draft.trimmed
        guard !text.isEmpty else { return }
        if send(text, mode: mode) { draft = "" }
    }

    /// Asks Claude for something in the user's words. Returns false if it could not be started.
    @discardableResult
    func send(_ text: String, mode requestMode: AssistMode) -> Bool {
        begin(.words(text), mode: requestMode)
    }

    private func begin(_ request: Request, mode requestMode: AssistMode) -> Bool {
        guard phase == .idle else { return false }

        setup.refreshPermissions()
        guard setup.isReady else {
            panel?.show(focus: false)
            return false
        }
        guard bridge != nil else {
            append(.problem("Wingsuit couldn't start its connection to Claude Code. Quit Wingsuit and open it again."))
            return false
        }

        cancelVoice()
        cancelFollowUp()
        stepIsWaiting = false
        waitingStep = nil
        stepWatcher.stop()
        circleWasClickedDuringTurn = false
        if overlay.hasHighlights { clearCircles() }
        showsSetupOnRequest = false
        setHint(nil)

        let message: String
        var display = panel?.displayID ?? CGMainDisplayID()
        switch request {
        case .words(let text):
            requestRowID = append(.user(text))
            guideFollowUps = 0
            askLevelSent = askLevel
            message = Prompts.userMessage(text, mode: requestMode, ask: askLevel, time: Prompts.timeStamp(Date()),
                                          watchesSteps: advancesStepsByItself)
        case .nextStep(let how):
            let note: String
            switch how {
            case .clicked: note = "You clicked it. Looking for the next step…"
            case .pressedNextStep: note = "Step done. Looking for the next one…"
            case .seen: note = "That looks done. Looking for the next step…"
            }
            requestRowID = append(.note(note))
            message = Prompts.guideFollowUp(how, watchesSteps: advancesStepsByItself)
            display = router.displayID    // where the last step was
        }

        turnCounter += 1
        let turn = turnCounter
        if case .nextStep = request {
            // The next step of a task asked for with the chat closed keeps it closed, as the first did.
            turnInBackground = turnInBackground && panel?.isVisible != true
        } else {
            turnInBackground = sendingInBackground && panel?.isVisible != true
        }
        stepShownAt = nil
        stepPictureAsShown = nil
        stepPictureSerial += 1
        replyWaiting = false
        turnMode = requestMode
        turnRequest = request
        turnWasSent = false
        turnSawReply = false
        turnSawAction = false
        turnTexts = []
        turnMarkedStep = false
        questionMessageID = nil
        phase = .working
        statusLine = "Thinking…"
        lastActivity = Date()

        // Not in the middle of a guided task: a fresh conversation would not know what the task is.
        if case .words = request, session.isAlive, router.imagesReturned > Self.screenshotsBeforeFreshStart {
            Log.write("This conversation holds many screenshots; starting a fresh one")
            endSession()
        }

        router.beginTurn(mode: requestMode, ask: askLevel, display: display)
        if requestMode == .act { overlay.setControlGlow(true) }
        // Claude's typing must go to the user's app, not into this bar.
        panel?.releaseKeyboard()
        ActiveApp.giveBack()

        let line = ClaudeStream.userMessageLine(message)
        let pending = sessionWork
        Task {
            await pending?.value
            await self.session.waitUntilGone()    // after a Stop it may still be on its way out
            guard self.phase == .working, self.turnCounter == turn else { return }
            do {
                try self.ensureSession()
                self.markConversationBoundary()
                try self.session.send(line)
                self.turnWasSent = true
            } catch {
                let reason = (error as? ClaudeSession.LaunchError)?.description ?? error.localizedDescription
                self.finishTurn(problem: reason)
            }
        }
        return true
    }

    private func ensureSession() throws {
        guard !session.isAlive else { return }
        guard let cliPath = setup.cliPath else {
            throw ClaudeSession.LaunchError(description: "Claude Code isn't installed.")
        }
        let options = ClaudeLaunchOptions(model: modelID, effort: effort,
                                          mcpConfigPath: AppPaths.mcpConfigFile.path,
                                          systemPrompt: Prompts.system)
        try session.start(executable: cliPath, options: options, workingDirectory: AppPaths.sessionDirectory)
        sessionEpoch += 1
        router.resetImageCount()
    }

    /// A newly started Claude Code remembers nothing of the rows already on
    /// screen. When the request being sent is its first, a divider shows that.
    private func markConversationBoundary() {
        defer { conversationEpoch = sessionEpoch }
        guard conversationEpoch != sessionEpoch, let requestRowID,
              let index = items.firstIndex(where: { $0.id == requestRowID }), index > 0 else { return }
        if case .divider = items[index - 1].kind { return }
        items.insert(TranscriptItem(kind: .divider("New conversation"), toolUseID: nil), at: index)
    }

    /// Starts Claude Code ahead of the first request, so that request is answered sooner.
    func prewarmIfUseful() {
        guard isStarted, phase == .idle, setup.isReady, bridge != nil,
              !session.isAlive, !prewarmFailed, panel?.isVisible == true || voiceState != .off else { return }
        let pending = sessionWork
        Task {
            await pending?.value
            guard self.phase == .idle, self.setup.isReady, !self.session.isAlive, !self.prewarmFailed else { return }
            do {
                try self.ensureSession()
                self.lastActivity = Date()
            } catch {
                self.prewarmFailed = true
                Log.write("Could not start Claude Code ahead of time: \(error)")
            }
        }
    }

    /// Ends the Claude Code process. The next request starts a new one.
    private func endSession() {
        let pending = sessionWork
        sessionWork = Task {
            await pending?.value
            await self.session.stop()
            self.prewarmFailed = false
        }
    }

    // MARK: What Claude says back

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .sessionStarted(_, let model, let bridgeConnected, let tools):
            if !model.isEmpty, resolvedModel != model { resolvedModel = model }
            let others = tools.filter { !$0.hasPrefix(ToolCatalog.qualifiedPrefix) }
            if !others.isEmpty {
                Log.write("Claude Code also offers tools that are not Wingsuit's: \(others.joined(separator: ", "))")
            }
            if bridgeConnected == false {
                Log.write("Claude Code reports that Wingsuit's tools did not connect")
                // Without them Claude can neither see nor do anything, only talk about it.
                guard phase == .working, turnWasSent else { return }
                finishTurn(problem: "Claude Code couldn't reach Wingsuit's tools. Try again.")
                restartForNewSettings()
            }

        case .modelsListed(let models):
            guard models != listedModels else { return }
            listedModels = models
            if let data = try? JSONEncoder().encode(models) { defaults.set(data, forKey: Keys.listedModels) }

        case .assistantText(let text):
            guard phase == .working else { return }
            let (shown, isStep) = Prompts.withoutStepMarker(text)
            if isStep {
                turnMarkedStep = true
                if stepShownAt == nil { stepAppeared(on: router.displayID) }
            }
            guard !shown.isEmpty else { return }
            append(.assistant(shown))
            turnTexts.append(shown)
            turnSawReply = true
            statusLine = "Thinking…"

        case .toolUse(let id, let name, let input, let messageID):
            guard phase == .working else { return }
            turnSawAction = true
            let tool = ToolName(qualifiedName: name)
            // Asking for permission has a card of its own, and a row once it is answered.
            if tool == .requestApproval {
                questionMessageID = messageID
                return
            }
            if tool?.operatesComputer == true {
                router.noteAction(id, sentWithQuestion: messageID != nil && messageID == questionMessageID)
            }
            let description = ActionDescriber.describe(toolName: name, input: input)
            append(.action(title: description.title, symbol: description.symbol, state: .running), toolUseID: id)
            statusLine = description.title + "…"

        case .toolResult(let toolUseID, let isError):
            // What Stop cut short, or the user did not allow, did not fail.
            let state: TranscriptItem.ActionState = router.didRefuse(toolUseID) ? .stopped
                : !isError ? .done : phase == .stopping ? .stopped : .failed
            setActionState(state, toolUseID: toolUseID)
            if phase == .working, approval == nil { statusLine = "Thinking…" }

        case .retrying(let attempt, _, let reason):
            guard phase == .working else { return }
            Log.write("Claude Code is trying again (\(reason), attempt \(attempt))")
            switch reason {
            case .offline: statusLine = "No connection. Trying again…"
            case .busy: statusLine = "Claude is busy. Trying again…"
            case .limit, .other: statusLine = "Trying again…"
            }

        case .tidying(let isTidying):
            // Afterwards the conversation holds a summary instead of all its screenshots.
            if isTidying { router.resetImageCount() }
            if phase == .working { statusLine = isTidying ? "Tidying up a long conversation…" : "Thinking…" }

        case .turnFinished(let result):
            guard phase != .idle, turnWasSent else { return }
            if phase == .stopping {
                finishTurn(stopped: true)
            } else if result.isError {
                turnFailed(ClaudeFailure.classify(result.text, terminalReason: result.terminalReason))
            } else {
                let (closing, isStep) = Prompts.withoutStepMarker(result.text.trimmed)
                if isStep { turnMarkedStep = true }
                if !turnSawReply, !closing.isEmpty {
                    append(.assistant(closing))
                    turnTexts.append(closing)
                }
                noteModelWorks()
                setup.noteSignInWorks()
                finishTurn()
            }

        case .permissionRequest, .unsupportedRequest:
            break    // answered by the session itself
        }
    }

    private func handleExit(_ exit: ClaudeSession.Exit) {
        resolvedModel = nil

        // An exit only concerns the current request if that request had reached Claude Code.
        guard phase != .idle, turnWasSent else {
            if !exit.wasRequested {
                // It ended by itself while nothing was happening. Do not restart in a loop.
                prewarmFailed = true
                if ClaudeFailure.classify(exit.errorOutput).kind == .signedOut { setup.noteSignInRejected() }
            }
            return
        }

        if phase == .stopping {
            finishTurn(stopped: true)
        } else if exit.errorOutput.isEmpty {
            finishTurn(problem: "Claude Code stopped unexpectedly. Try again.")
        } else {
            turnFailed(ClaudeFailure.classify(exit.errorOutput))
        }
    }

    /// The current request ended with an error from Claude Code.
    private func turnFailed(_ failure: ClaudeFailure) {
        var message = failure.message
        var restarts = false
        switch failure.kind {
        case .signedOut, .noAccess:
            setup.noteSignInRejected(lacksPlan: failure.kind == .noAccess)
            refreshClaudeSoon()
        case .conversationTooLong:
            restarts = true
        case .model:
            // Go back to the model that worked before, rather than leave the user stuck.
            let fallback = defaults.string(forKey: Keys.lastGoodModel) ?? ModelCatalog.defaultID
            if fallback != modelID {
                let refused = ModelCatalog.title(for: modelID, listed: listedModels)
                changeModel(to: fallback)
                message = "Claude can't use \(refused). It may not exist, or your plan may not include it. You're back on \(modelTitle)."
                restarts = true
            }
        case .usageLimit, .busy, .offline, .refused, .other:
            break
        }
        finishTurn(problem: message)
        if restarts { restartForNewSettings() }
    }

    /// A request was answered: this is a model to go back to if another one turns out not to work.
    private func noteModelWorks() {
        defaults.set(modelID, forKey: Keys.lastGoodModel)
        guard let resolvedModel else { return }
        var exact = defaults.dictionary(forKey: Keys.exactModels) as? [String: String] ?? [:]
        guard exact[modelID] != resolvedModel else { return }
        exact[modelID] = resolvedModel
        defaults.set(exact, forKey: Keys.exactModels)
    }

    /// Closes out the current request, however it ended.
    private func finishTurn(stopped: Bool = false, problem: String? = nil) {
        guard phase != .idle else { return }

        for index in items.indices {
            if case .action(let title, let symbol, .running) = items[index].kind {
                items[index].kind = .action(title: title, symbol: symbol, state: stopped || problem != nil ? .stopped : .done)
            }
        }
        if stopped { append(.note(stopNote)) }
        if let problem { append(.problem(problem)) }

        resolveApproval(.cancelled)
        router.endTurn()
        overlay.setControlGlow(false)
        panel?.allowKeyboard()
        phase = .idle
        statusLine = ""
        lastActivity = Date()

        // The answer is in the bar, so bring it back if it was closed in the meantime.
        // After a request made with the bar closed, it comes only if something needs
        // the user. Otherwise the menu bar icon tells of the reply.
        if let panel, !panel.isVisible {
            let needsUser = problem != nil || (stopped && stopNote != Self.plainStopNote)
            if !turnInBackground || needsUser {
                panel.show(focus: false)
            } else if turnSawReply {
                replyWaiting = true
            }
        }
        if playsDoneSound, !stopped, problem == nil, !SafeMode.isOn {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        if problem != nil {
            switch turnRequest {
            case .words(let text):
                // Nothing came of it: put the words back, ready to be sent again.
                if draft.isEmpty, !turnSawReply, !turnSawAction { draft = text }
            case .nextStep:
                stepIsWaiting = true
            }
        } else if turnMode == .guide, !stopped {
            if circleWasClickedDuringTurn {
                planFollowUp(.clicked)
            } else if overlay.hasHighlights || turnMarkedStep {
                let circles = overlay.model.highlights
                waitingStep = WatchedStep(instructions: turnTexts.joined(separator: "\n"),
                                          labels: circles.map(\.label), spots: circles.map(\.point),
                                          displayID: circles.isEmpty ? router.displayID : overlay.displayID)
                stepIsWaiting = true
            }
        }
        circleWasClickedDuringTurn = false
    }

    // MARK: Stop

    func stop() {
        stop(note: Self.plainStopNote)
    }

    /// The Mac is locked, asleep or in someone else's hands. Whatever Claude
    /// was doing ends, and nothing listens to the room any more.
    private func userIsAway(_ absence: Absence) {
        cancelVoice()
        stop(note: absence.note)
    }

    /// The screen would otherwise turn off, and the Mac lock itself, in the
    /// middle of a longer request.
    private func keepScreenOn(_ on: Bool) {
        if on, screenStaysOn == nil {
            screenStaysOn = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                                  reason: "Claude is working on a request")
        } else if !on, let activity = screenStaysOn {
            ProcessInfo.processInfo.endActivity(activity)
            screenStaysOn = nil
        }
    }

    private func stop(note: String) {
        guard phase == .working else { return }
        Log.write("Stopping: \(note)")
        stopNote = note
        phase = .stopping
        statusLine = "Stopping…"
        router.cancelTurn()
        resolveApproval(.cancelled)

        guard turnWasSent else {
            finishTurn(stopped: true)    // nothing had reached Claude yet
            return
        }
        session.interrupt()

        // If nothing confirms the stop, do not leave the bar stuck.
        let turn = turnCounter
        Task {
            await snooze(8)
            guard self.phase == .stopping, self.turnCounter == turn else { return }
            await self.session.stop()
            if self.phase == .stopping, self.turnCounter == turn { self.finishTurn(stopped: true) }
        }
    }

    // MARK: Approvals

    private func askForApproval(_ action: String) async -> ApprovalAnswer {
        guard phase == .working else { return .cancelled }
        resolveApproval(.cancelled)

        let request = ApprovalRequest(action: action)
        approvalCanBeAllowed = false
        approval = request
        statusLine = "Waiting for your OK…"
        panel?.show(focus: false)
        if playsApprovalSound, !SafeMode.isOn { NSSound(named: NSSound.Name("Tink"))?.play() }

        Task {
            await snooze(Self.secondsBeforeAllowing)
            if self.approval?.id == request.id { self.approvalCanBeAllowed = true }
        }
        // The user may have walked away. Then it is not done, and Claude is told why.
        Task {
            await snooze(Double(Self.minutesToAnswerApproval) * 60)
            if self.approval?.id == request.id { self.resolveApproval(.noAnswer) }
        }
        return await withCheckedContinuation { continuation in
            approvalContinuation = continuation
        }
    }

    /// The user's answer, from the buttons in the bar.
    func answerApproval(_ allowed: Bool) {
        answerApproval(allowed, event: NSApp.currentEvent)
    }

    /// `event` is the click that gave the answer.
    func answerApproval(_ allowed: Bool, event: NSEvent?) {
        // Only a real click counts, never one Claude produced.
        if let event, InputController.isSynthetic(event) {
            Log.write("Ignored a click on \(allowed ? "Allow" : "Don't Allow") that Wingsuit made itself")
            return
        }
        if allowed, !approvalCanBeAllowed { return }
        resolveApproval(allowed ? .allowed : .denied)
    }

    func resolveApproval(_ answer: ApprovalAnswer) {
        guard approval != nil || approvalContinuation != nil else { return }
        if let approval, answer != .cancelled {
            append(.approval(action: approval.action, answer: answer))
        }
        approval = nil
        approvalCanBeAllowed = false
        let continuation = approvalContinuation
        approvalContinuation = nil
        continuation?.resume(returning: answer)
        if phase == .working { statusLine = "Thinking…" }
    }

    // MARK: Circles

    /// Circles were drawn or removed.
    private func circlesChanged() {
        let showing = overlay.hasHighlights
        if hasHighlights != showing { hasHighlights = showing }
        let clickable = overlay.model.highlights.contains(where: \.clickCompletesStep)
        if clickFinishesStep != clickable { clickFinishesStep = clickable }
        if showing {
            barReturn?.cancel()
            watchForCircleClicks()
            panel?.avoid(overlay.highlightAreas())
        } else {
            stopWatchingForCircleClicks()
            returnBarSoon()
        }
    }

    private func clearCircles() {
        overlay.clearHighlights()
        circlesChanged()
    }

    /// The "Hide Circles" button.
    func dismissHighlights() {
        stepIsWaiting = false
        clearCircles()
    }

    /// Lets the bar go back to its usual place. Not right away: the user may be
    /// in the middle of a double click, or the next circles may be on their way,
    /// and the bar should never appear under the pointer just then.
    private func returnBarSoon() {
        barReturn?.cancel()
        barReturn = Task { [weak self] in
            var quiet = 0.0
            while quiet < 0.9 {
                await snooze(0.1)
                guard let self, !Task.isCancelled else { return }
                let isQuiet = self.phase == .idle && !self.followUpIsPlanned && NSEvent.pressedMouseButtons == 0
                quiet = isQuiet ? quiet + 0.1 : 0
            }
            self?.panel?.avoid([])
        }
    }

    private func watchForCircleClicks() {
        guard circleClickMonitor == nil else { return }
        circleClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, !InputController.isSynthetic(event) else { return }
            // An event on its way to another app has no window here; its position is one on the screen.
            let position = event.window == nil ? event.locationInWindow : NSEvent.mouseLocation
            self.userClicked(atOverlayPoint: self.overlay.overlayPoint(fromAppKit: position))
        }
    }

    private func stopWatchingForCircleClicks() {
        if let circleClickMonitor { NSEvent.removeMonitor(circleClickMonitor) }
        circleClickMonitor = nil
    }

    /// The user pressed a mouse button, at a point measured from the top-left
    /// corner of the display that has the circles.
    func userClicked(atOverlayPoint point: CGPoint) {
        guard phase != .stopping, let circle = overlay.highlight(containing: point) else { return }
        let isGuiding = phase == .working ? turnMode == .guide : stepIsWaiting
        // Typing somewhere also starts with a click there, but is not done with it.
        // And the spots Wingsuit circles for its own question stay until it is answered.
        if isGuiding || approval != nil, !circle.clickCompletesStep { return }

        // The circles have served their purpose.
        clearCircles()
        if phase == .working {
            circleWasClickedDuringTurn = turnMode == .guide
        } else if stepIsWaiting {
            planFollowUp(.clicked)
        }
    }

    /// The "Next Step" button.
    func nextStep() {
        guard offersNextStep else { return }
        clearCircles()
        planFollowUp(.pressedNextStep)
    }

    /// Asks Claude what comes next, now that the user has done a step.
    private func planFollowUp(_ how: StepDone) {
        stepIsWaiting = false
        guard mode == .guide else { return }    // the user has switched to "Do it for me"
        guard guideFollowUps < Self.maximumGuideFollowUps else {
            append(.note("That's a lot of steps. Ask again to keep going."))
            return
        }
        guideFollowUps += 1
        followUpSerial += 1
        followUpIsPlanned = true
        let serial = followUpSerial
        let epoch = sessionEpoch
        Task {
            if how == .clicked { await snooze(0.9) }    // let the click take effect on screen first
            guard self.followUpSerial == serial else { return }
            self.followUpIsPlanned = false
            guard self.phase == .idle, self.mode == .guide else { return }
            guard self.voiceState == .off else {
                // The user has started to talk. Should nothing come of that, the step is still there.
                self.guideFollowUps -= 1
                self.stepIsWaiting = true
                return
            }
            // Only the Claude Code that gave the step remembers what the user is trying to do.
            guard self.session.isAlive, self.sessionEpoch == epoch else {
                self.append(.note("Claude no longer remembers this task. Ask again to keep going."))
                return
            }
            _ = self.begin(.nextStep(how), mode: .guide)
        }
    }

    // MARK: Watching steps

    private func setUpStepWatcher() {
        stepWatcher.capture = { [weak self] display in
            guard let self else { throw CaptureError.noDisplay }
            return try await self.capturer.capture(displayID: display, showsPointer: false)
        }
        stepWatcher.check = { [weak self] step, before, now in
            guard let self else { return .failed("Wingsuit is closing.") }
            if let standIn = self.stepCheckForTesting { return await standIn(step, before, now) }
            guard !SafeMode.isOn else { return .failed("The self-test never asks the real Claude about steps.") }
            return await self.stepChecker.check(step, before: before, now: now)
        }
        stepWatcher.mustWait = { [weak self] in
            guard let self else { return true }
            return self.phase != .idle || self.voiceState != .off || self.followUpIsPlanned || self.router.absence() != nil
        }
        stepWatcher.onDone = { [weak self] in self?.stepLooksDone() }
        stepWatcher.onGaveUp = { [weak self] reason in
            Log.write(reason == .tooManyChecks ? "The step was checked often enough; Next Step is the way on"
                                               : "Steps cannot be checked just now; Next Step is the way on")
            self?.stepWatchChanged()
        }
        stepWatcher.onStateChanged = { [weak self] in self?.stepWatchChanged() }
        stepChecker.cliPath = { [weak self] in self?.setup.cliPath }
        stepChecker.chosenModel = { [weak self] in self?.modelID ?? ModelCatalog.defaultID }
        // In the self-test only what the test does counts, never the keyboard and mouse of whoever is at the Mac.
        if SafeMode.isOn { stepWatcher.secondsSinceInput = { 1e9 } }
    }

    private func watchStepIfWanted() {
        guard stepIsWaiting, phase == .idle, let waitingStep else { return }
        // Watching that starts as soon as Claude is done counts what the user did from when
        // the step appeared, also before Claude had finished, and compares with the screen as
        // it was then. Watching that starts later, such as once it is switched on, counts only
        // what they do from then on.
        let shownAt = stepShownAt ?? Date()
        let asShown = stepShownAt == nil ? nil : stepPictureAsShown
        stepShownAt = nil
        stepPictureAsShown = nil
        stepPictureSerial += 1    // a picture still on its way belongs to no step now
        guard advancesStepsByItself, mode == .guide, !stepWatcher.isWatching else { return }
        stepWatcher.watch(waitingStep, shownAt: shownAt, asShown: asShown)
    }

    /// A step has just been shown, with circles or in words. What the user does from now on
    /// counts towards it, and the screen as it is now is what the step watcher compares with.
    private func stepAppeared(on display: CGDirectDisplayID) {
        stepShownAt = Date()
        stepPictureAsShown = nil
        stepPictureSerial += 1
        guard advancesStepsByItself else { return }
        let serial = stepPictureSerial
        Task {
            let shot = try? await self.capturer.capture(displayID: display, showsPointer: false)
            guard self.stepPictureSerial == serial else { return }
            self.stepPictureAsShown = shot
        }
    }

    private func stepWatchChanged() {
        let watching = stepWatcher.isWatching
        let checking = stepWatcher.isChecking
        if isWatchingStep != watching { isWatchingStep = watching }
        if isCheckingStep != checking { isCheckingStep = checking }
        if !watching {
            stepChecker.stop()
        } else if !checking, stepCheckForTesting == nil, !SafeMode.isOn {
            stepChecker.prepare()
        }
    }

    /// The second Claude saw that the user has done the step.
    private func stepLooksDone() {
        guard offersNextStep else { return }
        Log.write("The step looks done; asking for the next one")
        clearCircles()
        planFollowUp(.seen)
    }

    private func cancelFollowUp() {
        followUpSerial += 1
        followUpIsPlanned = false
    }

    // MARK: Displays

    /// A display was added, removed or changed.
    func displaysChanged() {
        // Circles that no longer point at the right place are gone; the step they showed can go on.
        if overlay.screenParametersChanged() { circlesChanged() }
        panel?.displaysChanged()
        if overlay.hasHighlights { panel?.avoid(overlay.highlightAreas()) }
    }

    // MARK: Voice

    /// The microphone button: starts listening, or sends what was heard so far.
    func toggleVoice() {
        if voiceState == .off {
            startVoice(pushToTalk: false)
        } else {
            speech.finish()
        }
    }

    /// Stops listening. The text field goes back to what it was before.
    func cancelVoice() {
        guard voiceState != .off else { return }
        speech.cancel()
        endVoice()
        draft = draftBeforeVoice
    }

    private func startVoice(pushToTalk: Bool) {
        if setup.isReady { showsSetupOnRequest = false }    // "You're all set" makes way
        // Talking with the bar closed leaves it closed; the menu bar icon shows that
        // Wingsuit listens. If something is missing, or Claude is busy, the bar says so.
        setup.refreshPermissions()
        let inBackground = pushToTalk && !opensBarWhileTalking && panel?.isVisible != true && phase == .idle && setup.isReady
        if !inBackground { showPanel(focus: false) }
        guard phase == .idle, voiceState == .off, !showsChecklist else { return }
        setHint(nil)
        draftBeforeVoice = draft
        voiceInBackground = inBackground
        voiceState = .starting
        speech.start(language: voiceLanguage, stopsOnSilence: !pushToTalk)
        if inBackground { prewarmIfUseful() }
    }

    private func endVoice() {
        voiceState = .off
        voiceLevel = 0
        voiceInBackground = false
    }

    private func voiceFinished(_ text: String, isComplete: Bool) {
        guard voiceState != .off else { return }
        // Begun with the chat closed: only what was said is sent, also if the chat has been opened since.
        let spokeInBackground = voiceInBackground
        let inBackground = spokeInBackground && panel?.isVisible != true
        endVoice()
        setup.refreshPermissions()
        guard !text.isEmpty else {
            draft = draftBeforeVoice
            // With the bar closed, the remark would only turn up later, out of place.
            if !inBackground {
                setHint(Hint(text: "Claude didn't catch that. Try again, or type instead."))
                panel?.focusComposer()
            }
            return
        }
        if isComplete, spokeInBackground {
            // Only what was said is sent. Anything typed before stays in the text field for later.
            draft = draftBeforeVoice
            sendingInBackground = inBackground
            let sent = send(text, mode: mode)
            sendingInBackground = false
            if !sent {
                // The bar says why, with the words ready to send again.
                draft = Self.joined(draftBeforeVoice, text)
                showPanel(focus: true)
            }
            return
        }
        draft = Self.joined(draftBeforeVoice, text)
        if isComplete {
            submitDraft()
        } else {
            // Half a request can mean something else altogether. The user has a look at it first.
            showPanel(focus: true)
            setHint(Hint(text: "Claude may have missed the end. Check the text, then press Return."), seconds: 12)
        }
    }

    private func voiceFailed(_ message: String, remedy: Hint.Action?) {
        endVoice()
        draft = draftBeforeVoice
        setup.refreshPermissions()
        // Something needs fixing, so the bar says what, also after talking with it closed.
        if panel?.isVisible != true { showPanel(focus: false) }
        setHint(Hint(text: message, action: remedy), seconds: 9)
        panel?.focusComposer()
    }

    /// Spoken words follow whatever had been typed before.
    private static func joined(_ typed: String, _ heard: String) -> String {
        typed.trimmed.isEmpty ? heard : typed.trimmed + " " + heard
    }

    // MARK: The shortcut: tap to open, hold to talk

    func hotKeyDown() {
        hotKeyIsDown = true
        hotKeySerial += 1
        let serial = hotKeySerial
        Task {
            await snooze(0.35)
            guard self.hotKeyIsDown, self.hotKeySerial == serial else { return }
            self.pushToTalkActive = true
            self.startVoice(pushToTalk: true)
            // In case the key's release is never reported.
            await snooze(self.longestHold)
            if self.pushToTalkActive, self.hotKeySerial == serial { self.hotKeyUp(tookTooLong: true) }
        }
    }

    func hotKeyUp(tookTooLong: Bool = false) {
        guard hotKeyIsDown else { return }
        hotKeyIsDown = false
        if pushToTalkActive {
            pushToTalkActive = false
            if voiceState != .off { speech.finish(cutShort: tookTooLong) }
        } else {
            hotKeyTapped()
        }
    }

    private func hotKeyTapped() {
        guard let panel else { return }
        // The checklist never has the keyboard, so for that it is enough to be there.
        if panel.isVisible, panel.isKey || showsChecklist, phase == .idle, voiceState == .off {
            hidePanel()
        } else {
            showPanel(focus: phase == .idle)
        }
    }

    func setHotKey(_ choice: HotKeyChoice) {
        guard choice != hotKey || !hotKeyWorks else { return }
        hotKey = choice
        defaults.set(choice.id, forKey: Keys.hotKey)
        hotKeyWorks = registersHotKey ? hotKeyCenter.register(choice) : true
    }

    /// While a new shortcut is recorded in Settings, pressing the old one must not open the bar.
    func setHotKeyAside(_ aside: Bool) {
        guard aside != hotKeyIsSetAside else { return }
        hotKeyIsSetAside = aside
        guard registersHotKey else { return }
        if aside {
            hotKeyCenter.unregister()
        } else if hotKeyCenter.registered != hotKey {
            hotKeyWorks = hotKeyCenter.register(hotKey)
        }
    }

    /// Makes a shortcut recorded in Settings the one in use. Returns why it can't
    /// be, in a sentence for the user, or nil once it is in use.
    func useRecordedHotKey(_ choice: HotKeyChoice, systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> String? {
        if let problem = choice.problem(systemShortcuts: systemShortcuts) { return problem }
        if registersHotKey {
            guard hotKeyCenter.register(choice) else {
                // The one in use stays, switched on again unless recording goes on.
                if !hotKeyIsSetAside { hotKeyWorks = hotKeyCenter.register(hotKey) }
                return "Another app is using \(choice.title). Pick another."
            }
        }
        hotKeyIsSetAside = false
        hotKey = choice
        defaults.set(choice.id, forKey: Keys.hotKey)
        hotKeyWorks = true
        Log.write("Shortcut changed to \(choice.title)")
        return nil
    }

    func setAccent(_ choice: AccentColor) {
        accent = choice
        overlay.model.accent = choice
        defaults.set(choice.rawValue, forKey: Keys.accent)
    }

    func setOpensBarWhileTalking(_ on: Bool) {
        opensBarWhileTalking = on
        defaults.set(on, forKey: Keys.opensBarWhileTalking)
    }

    func setPlaysApprovalSound(_ on: Bool) {
        playsApprovalSound = on
        defaults.set(on, forKey: Keys.playsApprovalSound)
    }

    func setPlaysDoneSound(_ on: Bool) {
        playsDoneSound = on
        defaults.set(on, forKey: Keys.playsDoneSound)
    }

    /// Claude is told with each request. While it works, Wingsuit's own part applies
    /// at once: asking before every action itself, or answering Claude's questions.
    func setAskLevel(_ level: AskLevel) {
        guard level != askLevel else { return }
        askLevel = level
        defaults.set(level.rawValue, forKey: Keys.askLevel)
        Log.write("Ask before acting: \(level.rawValue)")
        if router.isTurnActive { router.changeAskLevel(level) }
    }

    /// Under "Ask before acting" in Settings, when the level was changed while Claude works.
    var askLevelNote: String? {
        guard isBusy, turnMode == .act, askLevel != askLevelSent else { return nil }
        switch askLevel {
        case .never, .everyAction: return "Already for what Claude is doing now."
        case .important, .changes:
            // Claude was told that Wingsuit asks before every action, and asks nothing itself.
            return askLevelSent == .everyAction
                ? "From your next request. Until then, Wingsuit still asks before every action."
                : "Claude goes by this from your next request."
        }
    }

    func setAdvancesStepsByItself(_ on: Bool) {
        guard on != advancesStepsByItself else { return }
        advancesStepsByItself = on
        defaults.set(on, forKey: Keys.advancesSteps)
        if on { watchStepIfWanted() } else { stepWatcher.stop() }
    }

    // MARK: The bar itself

    func showPanel(focus: Bool) {
        if replyWaiting { replyWaiting = false }
        if panel?.isVisible != true { barLastOpened = Date() }
        wantsFocusWhenReady = focus && showsChecklist
        panel?.show(focus: focus && phase == .idle && !showsChecklist)
        setup.refreshPermissions()
        setupMayHaveChanged()
        if Date().timeIntervalSince(lastClaudeCheck) > 60 { refreshClaudeSoon() }
        prewarmIfUseful()
    }

    /// Closing the bar also ends whatever the user was in the middle of in it.
    /// Claude carries on if it is working, and the bar comes back with the answer.
    func hidePanel() {
        cancelVoice()
        if phase == .idle {
            cancelFollowUp()
            if overlay.hasHighlights || stepIsWaiting { dismissHighlights() }
        }
        showsSetupOnRequest = false
        wantsFocusWhenReady = false
        panel?.hide()
        // From the Settings window, the user stays there. Otherwise, back to the app they were in.
        if NSApp.isActive, let settings = NSApp.windows.first(where: { $0 is SettingsWindow && $0.isVisible }) {
            settings.makeKeyAndOrderFront(nil)
        } else {
            ActiveApp.giveBack()
        }
    }

    /// The Settings window is opening. An idle bar would only be in front of it,
    /// so it goes, with everything in it kept for when it comes back.
    func makeWayForSettings() {
        guard let panel, panel.isVisible, phase == .idle, approval == nil, voiceState == .off else { return }
        panel.hide()
    }

    func showSetup() {
        cancelVoice()
        showsSetupOnRequest = true
        showPanel(focus: false)
        barLastOpened = Date()
        refreshClaudeSoon()
    }

    /// The "Done" button of the checklist.
    func finishSetup() {
        showsSetupOnRequest = false
        sawUnfinishedSetup = false
        showPanel(focus: true)
    }

    /// The bar measured its content.
    func contentHeightChanged(_ height: CGFloat) {
        panel?.setContentHeight(height)
    }

    // MARK: Settings

    func startNewConversation() {
        guard phase == .idle else { return }
        cancelVoice()
        cancelFollowUp()
        dismissHighlights()
        items.removeAll()
        replyWaiting = false
        requestRowID = nil
        setHint(nil)
        restartForNewSettings()
    }

    /// Changing the model starts Claude Code again, so the conversation starts over.
    func setModel(_ id: String) {
        guard phase == .idle, ModelCatalog.isPlausibleModelID(id), id != modelID else { return }
        changeModel(to: id)
        restartForNewSettings()
    }

    /// Whether the user has agreed before to use a model that may cost more than their plan.
    func hasAcceptedExtraCost(of id: String) -> Bool {
        (defaults.stringArray(forKey: Keys.extraCostAccepted) ?? []).contains(id)
    }

    func acceptExtraCost(of id: String) {
        guard !hasAcceptedExtraCost(of: id) else { return }
        defaults.set((defaults.stringArray(forKey: Keys.extraCostAccepted) ?? []) + [id], forKey: Keys.extraCostAccepted)
    }

    private func changeModel(to id: String) {
        modelID = id
        defaults.set(id, forKey: Keys.model)
        resolvedModel = nil
    }

    func setEffort(_ level: EffortLevel) {
        guard phase == .idle, level != effort else { return }
        effort = level
        defaults.set(level.rawValue, forKey: Keys.effort)
        restartForNewSettings()
    }

    func setVoiceLanguage(_ language: VoiceLanguage) {
        voiceLanguage = language
        defaults.set(language.rawValue, forKey: Keys.voiceLanguage)
    }

    private func restartForNewSettings() {
        endSession()
        let pending = sessionWork
        Task {
            await pending?.value
            self.prewarmIfUseful()
        }
    }

    // MARK: Keeping setup up to date

    private func claudeChanged(mustRestart: Bool) {
        if phase == .idle, session.isAlive {
            // A different Claude Code or a new sign-in: start afresh. A mere update
            // can wait until the conversation is over.
            if mustRestart || items.isEmpty { restartForNewSettings() }
        } else if !session.isAlive {
            prewarmFailed = false
            prewarmIfUseful()
        }
    }

    func refreshClaudeSoon() {
        lastClaudeCheck = Date()
        Task {
            await self.setup.refreshClaude()
            self.setupMayHaveChanged()
            self.prewarmIfUseful()
        }
    }

    /// Follows the checklist: it says so when everything is done, and makes way
    /// for the text field when it was only passing by.
    private func setupMayHaveChanged() {
        guard panel?.isVisible == true else { return }
        if !setup.isReady {
            if setup.hasCheckedCLI { sawUnfinishedSetup = true }
        } else if sawUnfinishedSetup {
            sawUnfinishedSetup = false
            // "You're all set", until the user presses Done. While Claude works,
            // it is the answer that the user is waiting for.
            if phase == .idle { showsSetupOnRequest = true }
        }
        if wantsFocusWhenReady, !showsChecklist, phase == .idle {
            wantsFocusWhenReady = false
            panel?.show(focus: true)
        }
    }

    private func startHousekeeping() {
        housekeeping = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                await snooze(1)
                guard let self, !Task.isCancelled else { return }
                tick += 1
                self.housekeepingTick(tick)
            }
        }
    }

    private func housekeepingTick(_ tick: Int) {
        let panelVisible = panel?.isVisible == true
        let watchingSetup = panelVisible && showsChecklist

        if watchingSetup || tick % 20 == 0 {
            let wasReady = setup.isReady
            setup.refreshPermissions()
            setupMayHaveChanged()
            if !wasReady, setup.isReady { prewarmIfUseful() }
        }
        // While the checklist waits for Claude Code or a sign-in, look again every
        // few seconds, and less often once it seems nobody is busy with it.
        if watchingSetup, !setup.claudeIsSettled {
            let somebodyIsBusyWithIt = setup.terminalTask != nil || !setup.hasCLI
                || Date().timeIntervalSince(barLastOpened) < 180
            if tick % (somebodyIsBusyWithIt ? 3 : 15) == 0 { refreshClaudeSoon() }
        }
        if tick % 60 == 40, phase == .idle, voiceState == .off {
            Task { await self.setup.updateClaudeCodeIfDue() }
        }

        let quietFor = Date().timeIntervalSince(lastActivity)

        // Circles nobody clicked do not stay on the screen for ever.
        let circlesMayStay = (stepIsWaiting ? Self.idleMinutesBeforeFreshStart : Self.minutesBeforeCirclesFade) * 60
        if phase == .idle, overlay.hasHighlights, quietFor > circlesMayStay {
            dismissHighlights()
        }

        // After a long quiet spell, let Claude Code go. The next request starts a fresh conversation.
        if phase == .idle, session.isAlive, voiceState == .off,
           quietFor > Self.idleMinutesBeforeFreshStart * 60 {
            Log.write("Idle for a while; closing Claude Code until the next request")
            stepIsWaiting = false
            endSession()
        }
    }

    // MARK: Keys

    private static let escapeKey: UInt16 = 53

    private func installKeyMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyInBar(event) ? nil : event
        }
        listenForEscapeEverywhere()
        setup.onPermissionsChanged = { [weak self] in self?.listenForEscapeEverywhere() }
    }

    /// Esc stops Claude from anywhere. macOS passes keys pressed in other apps on
    /// only to those who started to listen after Accessibility had been allowed,
    /// so the app starts again whenever that changes.
    private func listenForEscapeEverywhere() {
        timesListenedForEscape += 1
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        globalKeyMonitor = nil
        // Without the permission nothing would be heard anyway, and macOS must not
        // ask the user about it out of the blue. The self-test's safe mode never listens.
        guard !SafeMode.isOn, setup.canControl else { return }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.keyCode == Self.escapeKey, !InputController.isSynthetic(event) else { return }
            self.endWhatIsGoingOn()
        }
    }

    /// What Esc does first, wherever it is pressed. Other keys may be down as
    /// well, such as the shortcut that is held to talk.
    /// Returns false if there was nothing to end.
    @discardableResult
    private func endWhatIsGoingOn() -> Bool {
        if voiceState != .off {
            cancelVoice()
        } else if phase == .working {
            stop()
        } else {
            return false
        }
        return true
    }

    /// Keys pressed while the bar has the keyboard. Returns true if the key was used up.
    private func handleKeyInBar(_ event: NSEvent) -> Bool {
        guard let panel, !InputController.isClaudes(event) else { return false }
        // Esc stops Claude, or the listening, from any of Wingsuit's windows too, such as Settings.
        // Not in a dialog, nor while a new shortcut is recorded: there it means Cancel. With
        // nothing going on, it does what it usually does.
        if event.keyCode == Self.escapeKey, NSApp.modalWindow == nil, !hotKeyIsSetAside,
           endWhatIsGoingOn() { return true }

        guard event.window === panel.window else { return false }
        // An input method is in the middle of putting a character together: every key is meant for it.
        if (panel.window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }

        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == Self.escapeKey, modifiers.isEmpty {
            // One thing at a time: first the circles, then the bar.
            if phase == .idle {
                if overlay.hasHighlights { dismissHighlights() } else { hidePanel() }
            }
            return true
        }

        // An app that lives in the menu bar has no menus of its own, so the
        // usual shortcuts are handled by hand.
        if modifiers == [.command] || modifiers == [.command, .shift] {
            let key = Self.shortcutLetter(event)
            // ⌘, opens Settings, as the menus say.
            if modifiers == [.command], Self.shortcutCharacter(event) == "," {
                openSettings()
                return true
            }
            if modifiers == [.command] {
                switch key {
                case "w":
                    hidePanel()
                    return true
                case "n":
                    startNewConversation()
                    return true
                case "q":
                    NSApp.terminate(nil)
                    return true
                default:
                    break
                }
            }
            let action: Selector?
            switch (key, modifiers.contains(.shift)) {
            case ("v", false): action = #selector(NSText.paste(_:))
            case ("c", false): action = #selector(NSText.copy(_:))
            case ("x", false): action = #selector(NSText.cut(_:))
            case ("a", false): action = #selector(NSText.selectAll(_:))
            case ("z", false): action = Selector(("undo:"))
            case ("z", true): action = Selector(("redo:"))
            default: action = nil
            }
            if let action { return NSApp.sendAction(action, to: nil, from: nil) }
        }
        return false
    }

    /// The letter a shortcut is meant with. A key of a Greek or Bengali layout
    /// has another letter on it; with Command held, macOS tells which one of
    /// ours it stands for.
    static func shortcutLetter(_ event: NSEvent) -> String {
        let character = shortcutCharacter(event)
        return character >= "a" && character <= "z" ? character : ""
    }

    /// The character of a shortcut. With Command held, macOS gives it in `characters`, from
    /// the layout's Command keys: a Latin letter on layouts such as Greek, the QWERTY one on
    /// Dvorak – QWERTY ⌘. The key's own character is the second choice.
    static func shortcutCharacter(_ event: NSEvent) -> String {
        let candidates = [event.characters, event.charactersIgnoringModifiers].compactMap { $0?.lowercased() }
        return candidates.first { $0.count == 1 && $0.unicodeScalars.allSatisfy(\.isASCII) } ?? ""
    }

    // MARK: Small helpers

    @discardableResult
    private func append(_ kind: TranscriptItem.Kind, toolUseID: String? = nil) -> UUID {
        let item = TranscriptItem(kind: kind, toolUseID: toolUseID)
        items.append(item)
        if items.count > Self.maximumItems {
            items.removeFirst(items.count - Self.maximumItems)
        }
        return item.id
    }

    private func setActionState(_ state: TranscriptItem.ActionState, toolUseID: String) {
        guard let index = items.lastIndex(where: { $0.toolUseID == toolUseID }),
              case .action(let title, let symbol, _) = items[index].kind else { return }
        items[index].kind = .action(title: title, symbol: symbol, state: state)
    }

    /// Shows a remark under the text field. It goes away by itself, unless it offers something to press.
    private func setHint(_ newHint: Hint?, seconds: Double = 5) {
        hintSerial += 1
        hint = newHint
        guard let newHint, newHint.action == nil else { return }
        let serial = hintSerial
        Task {
            await snooze(seconds)
            if self.hintSerial == serial { self.hint = nil }
        }
    }

    /// The button beside a remark.
    func followHint() {
        guard let action = hint?.action else { return }
        switch action {
        case .openVoiceSettings: setup.requestVoiceAccess()
        case .openDictationSettings: SetupChecker.openKeyboardSettings()
        }
        setHint(nil)
    }

    // MARK: For snapshots

    func setStateForPreview(items: [TranscriptItem.Kind] = [], draft: String = "", mode: AssistMode = .act,
                            phase: Phase = .idle, statusLine: String = "", approval: String? = nil,
                            voice: VoiceState = .off, voiceLevel: Float = 0, hint: Hint? = nil,
                            hasHighlights: Bool = false, stepIsWaiting: Bool = false, clickFinishesStep: Bool = true,
                            resolvedModel: String? = nil, showsSetup: Bool = false, hotKeyWorks: Bool = true,
                            pushToTalk: Bool = false, watchingStep: Bool = false, checkingStep: Bool = false) {
        self.items = items.map { TranscriptItem(kind: $0, toolUseID: nil) }
        self.draft = draft
        self.mode = mode
        self.phase = phase
        self.statusLine = statusLine
        self.approval = approval.map { ApprovalRequest(action: $0) }
        self.approvalCanBeAllowed = approval != nil
        self.voiceState = voice
        self.voiceLevel = voiceLevel
        self.hint = hint
        self.hasHighlights = hasHighlights
        self.stepIsWaiting = stepIsWaiting
        self.clickFinishesStep = clickFinishesStep
        self.pushToTalkActive = pushToTalk
        self.resolvedModel = resolvedModel
        self.showsSetupOnRequest = showsSetup
        self.hotKeyWorks = hotKeyWorks
        self.isWatchingStep = watchingStep
        self.isCheckingStep = checkingStep
    }
}
