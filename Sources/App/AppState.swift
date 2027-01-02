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
        /// A quiet line saying that Claude saved something to memory, or changed it.
        /// Clicking it opens Memory in Settings.
        case memory(String)
        /// Something the user asked Wingsuit to tell them about, such as a timer, with a smaller line under it.
        /// `offer`: what Claude didn't go on with by itself, for a button to do.
        case told(String, detail: String, symbol: String, offer: String? = nil)
        /// Something simple that Wingsuit did itself, at once, without asking Claude.
        case instant(InstantRow)
        /// A change Claude made to files, with a button to undo it. See AppState+Files.swift.
        case fileChange(FileChangeLine)
        /// Claude needs a folder the user hasn't chosen yet: a button to choose it.
        case chooseFolder(FolderWish)
    }

    let id = UUID()
    var kind: Kind
    var toolUseID: String?
    /// What went with a request of the user's: a few words about each attachment, never its content.
    var attachments: [AttachmentLabel] = []
    /// The user said it while Claude was working, as part of the request above it.
    var isAddition = false
    /// Part of something done instantly, which Claude had no part in.
    var isInstant = false
}

/// Something Claude wants the user's permission for.
struct ApprovalRequest: Identifiable, Equatable {
    let id = UUID()
    let action: String
    /// For a change to files: every one of them, to look at first.
    var files: FilePreview?
}

/// A short remark under the text field.
struct Hint: Equatable {
    enum Action: Equatable, CaseIterable {
        /// Comes with a button that leads to the voice permissions in System Settings.
        case openVoiceSettings
        /// Comes with a button that leads to the Keyboard page, where Dictation is.
        case openDictationSettings
        /// Comes with a button that leads to what is new in this version, on the web.
        case whatsNew

        /// Those that leave Wingsuit for System Settings are named by where they go.
        var buttonTitle: String { self == .whatsNew ? Wording.whatsNew : Wording.openSystemSettings }
    }

    var text: String
    var action: Action?
    /// Good news, such as Wingsuit having been updated, rather than something to put right.
    var isNews = false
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
        /// Words typed, spoken, or made up for a button.
        case words(RequestWords)
        /// Sent by the app in "Show me how" mode: the user has done the step.
        case nextStep(StepDone)
        /// Sent by the app once the user has chosen a folder Claude asked for, by its name: Claude goes on
        /// with what they had asked for in these words.
        case folderChosen(String, RequestWords)

        /// Only the Claude Code that had the request before it knows what this is about.
        var goesOn: Bool { if case .words = self { return false } else { return true } }
    }

    // MARK: What the interface shows

    @Published private(set) var items: [TranscriptItem] = []
    /// What is in the chat's text field. The user's typing goes through `editDraft`.
    @Published var draft = ""
    /// The mode the user has chosen, for every request that doesn't come with one of its own.
    @Published var mode: AssistMode {
        didSet {
            defaults.set(mode.rawValue, forKey: Keys.mode)
            // Picking one is a choice for what waits in the text field too, and for an answer to Claude.
            draftMode = nil
            answerMode = nil
            // Picking another mode ends a task in "Show me how" begun from a saved request or Do Again
            // while this one was chosen, as it ends one begun in "Show me how" itself.
            if mode != oldValue { modeChosenForTask = nil }
            if guidedTaskGoesOn { watchStepIfWanted() } else { stepWatcher.stop() }
        }
    }
    /// The mode of the words Wingsuit put in the text field for a request made again (a saved request
    /// or Do Again) that couldn't go at once. The chat's mode switch shows it, and the next request
    /// sent from the chat goes in it, that one only: the chosen mode stays for every later request.
    /// Nil: the chosen mode.
    @Published private(set) var draftMode: AssistMode?
    /// Claude's last reply ended with a question, and its request went in another mode than the one chosen, as a saved
    /// request can: the answer belongs to that request, so what is typed or said next goes in its mode, that one time. Nil otherwise.
    @Published private(set) var answerMode: AssistMode?
    /// What the chat's mode switch shows: the mode the next request sent from the chat goes in.
    var chatMode: AssistMode { draftMode ?? answeringMode }
    /// The same for words that have nothing to do with what waits in the text field.
    private var answeringMode: AssistMode { answerMode ?? mode }
    /// The same for words that were only spoken. With the chat closed, nothing shows that they would go in another mode than the one
    /// chosen: they do for as long as Claude's question waits for its answer, and no longer.
    var spokenMode: AssistMode { panel?.isVisible == true || claudeAwaitsAnswer ? answeringMode : mode }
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
    /// A model asked for while Claude works: it takes over once that request is done.
    var nextModel: ModelOption?
    /// The question that was on the screen when it was asked for, if one was.
    var questionBesideNextModel: UUID?
    /// Asks the user whether to use a model that may cost more than their plan, and remembers a yes.
    var agreesToExtraCost: ((ModelOption) -> Bool)?
    @Published private(set) var effort: EffortLevel
    @Published private(set) var voiceLanguage: VoiceLanguage
    @Published private(set) var hotKey: HotKeyChoice
    /// False if macOS refused the shortcut.
    @Published private(set) var hotKeyWorks = true
    /// The exact model Claude Code says it is using, once known.
    @Published var resolvedModel: String?
    /// The models Claude Code last said it offers.
    @Published private(set) var listedModels: [ListedModel]
    /// Which of them the user has been told about, and still is to be; see AppState+Models.swift.
    var modelNews: ModelNews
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
    /// Something Claude was about to do waits: the user is saying or typing something to it (AppState+Talking.swift).
    @Published var claudeWaitsForUser = false
    /// The chat has the keyboard although Claude works: the user clicked in its text field.
    @Published var typesWhileWorking = false
    /// Claude has answered a request made while the bar was closed, and the
    /// bar has not been opened since. The menu bar icon says so.
    @Published private(set) var replyWaiting = false
    /// Chosen in Settings.
    @Published private(set) var accent: AccentColor
    /// Talking with the shortcut opens the bar, as it did at first. Off: the bar stays closed.
    @Published private(set) var opensBarWhileTalking: Bool
    @Published private(set) var playsApprovalSound: Bool
    @Published private(set) var playsDoneSound: Bool
    /// A single press of the shortcut starts listening, and what is said is sent once the user
    /// is quiet. Off: a tap of the shortcut opens the chat, and holding it down talks.
    @Published private(set) var pressOnceToTalk: Bool
    /// A soft sound when listening starts and when it stops.
    @Published private(set) var playsListeningSounds: Bool
    /// What is said is sent after a shorter quiet if it sounds finished: see `SoundsFinished`.
    @Published private(set) var sendsSoonerWhenFinished: Bool
    /// Only the closest voice counts while Wingsuit listens; see AppState+ClosestVoice.swift. And how loud that usually is.
    @Published private(set) var focusesOnClosestVoice: Bool
    /// Which microphone it listens with; see `setWantedMicrophone`.
    @Published private(set) var wantedMicrophone: MicrophoneChoice.Wanted
    var usualLoudness: UsualLoudness { didSet { defaults.set(usualLoudness.saved, forKey: Keys.usualLoudness) } }
    /// What was known of the user's voice in what they said last, for what they say after the reply; and until when the done sound can be heard.
    var voiceHeardLast: VoiceHeard?
    var doneSoundEndsAt = 0.0
    /// Wingsuit listens for “Hey Wingsuit”, and takes down what follows as a single press of the shortcut does.
    @Published private(set) var listensForWakeWord: Bool
    /// After a reply to something the user said, Wingsuit listens a few seconds more for what they say next.
    @Published private(set) var keepsListeningAfterReplies: Bool
    /// Why voice can't work right now, as far as Wingsuit can tell. A single press of the shortcut
    /// then does what it does with "Press once to talk" off; see `pressOnceTalks`.
    @Published private(set) var voiceProblem: VoiceProblem?
    /// How often Claude asks before acting.
    @Published private(set) var askLevel: AskLevel
    /// The level Claude was told with the request in progress, or the last one.
    @Published private(set) var askLevelSent: AskLevel
    /// In "Show me how", the next step follows by itself once the user has done one.
    @Published private(set) var advancesStepsByItself: Bool
    /// Quick requests, such as “open Safari”, get less thinking (Settings).
    @Published private(set) var thinksLessOnQuickRequests: Bool
    /// Claude may search the web, in every mode (Settings); see Core/WebLookup.swift.
    @Published private(set) var looksThingsUp: Bool
    /// Simple things, such as “open Safari”, are done right away, without asking Claude (Settings).
    @Published private(set) var doesSimpleThingsInstantly: Bool
    /// Claude works in one app's window while the user goes on in another, whenever it can (Settings).
    @Published private(set) var worksInBackground: Bool
    /// Claude can have helpers do parts of a big request (Settings); see HelperCenter.swift.
    @Published private(set) var usesHelpers: Bool
    /// The helpers at work, in the order they were started.
    @Published private(set) var helpers: [HelperOnShow] = []
    /// The app Claude is working in that way right now, by name.
    @Published private(set) var backgroundApp: String?
    /// The user keeps the screen, the pointer and the keyboard during the request in progress, as far as is known:
    /// nothing glows, and Esc in another app is meant for that app. False once Claude does something on the screen.
    @Published private(set) var leavesScreenToUser = false
    /// Claude takes over the screen in a moment, without a question first: the pill and the chat say so.
    @Published private(set) var needsScreen = false
    /// The chat has the keyboard, so Esc is meant for it.
    @Published var chatHasKeyboard = false
    var chatKeyboardWatch: ChatKeyboardWatch?
    /// The shortcut is switched off while a new one is being recorded in Settings.
    @Published private(set) var hotKeyIsSetAside = false
    /// A short message under the text field.
    @Published private(set) var hint: Hint?
    /// In "Show me how": the number of the step on show, and how many Claude expects.
    @Published private(set) var stepProgress: StepProgress?
    /// Chosen in Settings: how big the chat is drawn.
    @Published private(set) var chatSize: ChatSize
    /// Chosen in Settings: how the edge of the screen glows while Claude works.
    @Published private(set) var glowStyle: GlowStyle
    /// Whether the edge of the screen glows while Claude works.
    @Published private(set) var glowsWhileWorking: Bool
    /// Chosen in Settings: a few words beside Claude's cursor say what it is doing.
    @Published private(set) var showsWhatClaudeDoes: Bool
    /// Chosen in Settings: the shortcut that asks Claude about the text selected in any app. Nil while it is off.
    @Published private(set) var selectionHotKey: HotKeyChoice?
    /// False if macOS refused it.
    @Published private(set) var selectionHotKeyWorks = true

    let setup: SetupChecker
    /// What goes with the next request: pictures, parts of the screen, files and selected text.
    let tray = AttachmentTray()
    let areaPicker = AreaPicker()
    /// “Teach Wingsuit…”: the user does a task once, and it becomes a saved request. See AppState+Teach.swift.
    let teaching = TeachingCenter()
    /// The eye at the top of the screen that shows while Wingsuit watches the user do it.
    let teachingMark = ListeningDotController(mark: .eye)
    private(set) lazy var selectionReader: SelectionReader = {
        let reader = SelectionReader(input: input)
        reader.prepareToCopy = { [weak self] in await self?.letGoOfKeyboardForCopying() }
        return reader
    }()
    /// For the self-test: stands in for the box the user drags out on a display. Nil: the real picker.
    var areaForTesting: (@MainActor (CGDirectDisplayID) async -> CGRect?)?
    /// For the self-test: what ⌘V reads instead of the user's clipboard.
    var pasteboardForTesting: NSPasteboard?
    /// Goes up whenever a selection is read, the area picker opens or Rewrite gets ready, so a late answer can tell it is out of date.
    var attachmentSerial = 0
    /// What Claude remembers about the user.
    let memory: MemoryStore
    /// Apps Wingsuit never looks at or touches.
    let offLimits: OffLimitsApps
    /// The folders Claude can work in, and what it did there; see AppState+Files.swift.
    let files: FileDesk
    /// The requests made and what was done for each; saved requests; done notifications.
    let history: RequestHistory
    let savedRequests: SavedRequestStore
    let notifier: DoneNotifier
    /// The History window, dialogs and clipboard; supplied by the app.
    var historyUI = HistoryUI()
    /// The tab of the Settings window on show, kept for next time; see AppState+Settings.swift.
    let settingsTabs: SettingsTabSelection
    /// Wingsuit's own updates; see Updater.swift and AppState+Updates.swift.
    let updater: Updater
    /// How much of the user's Claude plan is used; see AppState+Usage.swift.
    let planUsage: PlanUsageStore
    /// “Tell me when…” and timers; see WaitingCenter.swift and AppState+Waiting.swift.
    let waiting = WaitingCenter(file: { AppPaths.waitingFile })

    // MARK: Parts

    let overlay = OverlayController()
    let speech = SpeechController()
    /// The dot at the top of the screen that shows while Wingsuit listens.
    let listeningDot = ListeningDotController()
    /// Says at the top of the screen where Claude is at work in the background.
    let backgroundPill = BackgroundPillController()
    /// Listens for “Hey Wingsuit”, and for “Hey Wingsuit, stop” while Claude works; see WakeWords.swift.
    let wakeListener = WakeWordListener()
    private let capturer = ScreenCapturer()
    private let input = InputController()
    private(set) lazy var router = ToolRouter(capturer: capturer, input: input, overlay: overlay)
    /// Shows where Claude and its helpers are at work in the background.
    let helperCursors = HelperCursorController()
    /// The helpers of the request in progress; see AppState+Helpers.swift.
    private(set) lazy var helperCenter = HelperCenter(lead: router, cursors: helperCursors)
    /// Does simple things right away; see AppState+Instant.swift.
    private(set) lazy var instant = InstantRunner(input: input)
    /// The chat had the keyboard when it was handed to the app in front, for keys pressed there instantly.
    var chatHadKeyboard = false
    /// Keeps timers for “set a timer for 5 minutes”. Until something does, those requests go to Claude.
    var instantTimers: InstantTimers?
    let session = ClaudeSession()
    let stepWatcher = StepWatcher()
    private let stepChecker = StepChecker()
    /// Stands in for the second Claude in the self-test.
    var stepCheckForTesting: ((WatchedStep, Screenshot?, Screenshot) async -> StepCheckAnswer)?
    /// The step Claude showed last, for watching.
    private var waitingStep: WatchedStep?
    /// The step on show when Back was pressed: its circles, their display, and the step as watched.
    /// Should going back come to nothing, it is shown, and watched, again.
    private var stepLeftForBack: (circles: [HighlightItem], display: CGDirectDisplayID, watched: WatchedStep?)?
    /// When Claude showed the step of the request in progress, or the last one.
    private var stepShownAt: Date?
    /// The screen as that step appeared, and a number that goes up whenever a picture of it
    /// still on its way would no longer be of the step.
    private var stepPictureAsShown: Screenshot?
    private var stepPictureSerial = 0
    /// What Claude has said during the request in progress.
    private(set) var turnTexts: [String] = []
    /// Claude marked what it said as a step that has nothing to circle.
    private var turnMarkedStep = false
    /// The number Claude gave the step it showed during the request in progress, if any.
    private var turnStepMark: StepMark?
    /// During the request in progress, Claude asked for a folder the user hasn't chosen.
    var turnFolderWish: FolderWish?
    /// A picture of the screen goes along with a request that is about it. Only the self-test turns that off.
    var sendsFirstLook = true
    /// Where the user has said that they want the request done, in it or in what they added to it, if they have. It goes for what
    /// follows from it, too: their answer to what Claude asked, and a folder they choose for it.
    var placeSaid: BackgroundWish.Place?
    private let hotKeyCenter = HotKeyCenter()
    let presence = PresenceWatcher()
    private let frontChanges = FrontChanges()
    private var bridge: BridgeServer?
    weak var panel: PanelController? {
        didSet {
            panel?.setWidth(chatWidth, keepingCentre: false)
            panel?.attachmentReceiver = self
            panel?.window.onKeyboardWanted = { [weak self] in self?.typeWhileWorking() }
            panel?.window.onKeyboardLost = { [weak self] in if self?.typesWhileWorking == true { self?.stopTypingWhileWorking() } }
            followChatKeyboard()
        }
    }
    /// Opens the Settings window; supplied by the app.
    var openSettings: () -> Void = {}

    let defaults: UserDefaults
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
        static let pressOnceToTalk = "pressOnceToTalk"
        static let playsListeningSounds = "playsListeningSounds"
        static let sendsSoonerWhenFinished = "sendsSoonerWhenFinished"
        static let focusesOnClosestVoice = "focusesOnClosestVoice"
        static let wantedMicrophone = "wantedMicrophone"
        static let usualLoudness = "usualLoudness"
        static let listensForWakeWord = "listensForWakeWord"
        static let keepsListeningAfterReplies = "keepsListeningAfterReplies"
        static let askLevel = "askLevel"
        static let advancesSteps = "advancesStepsByItself"
        static let chatSize = "chatSize"
        static let glowStyle = "glowStyle"
        static let glowsWhileWorking = "glowsWhileWorking"
        static let showsWhatClaudeDoes = "showsWhatClaudeDoes"
        static let selectionHotKey = "selectionHotKey"
        static let updatesAutomatically = "updatesAutomatically"
        static let looksThingsUp = "looksThingsUp"
        static let doesSimpleThingsInstantly = "doesSimpleThingsInstantly"
        static let worksInBackground = "worksInBackground"
        static let usesHelpers = "usesHelpers"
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
    private(set) var turnCounter = 0
    private(set) var turnMode: AssistMode = .act
    /// The mode the user had chosen when the request in their words that began the task in progress
    /// was made: a saved request or Do Again can go in another one. Nil once they pick another mode.
    private var modeChosenForTask: AssistMode?
    private var turnRequest: Request = .words(RequestWords(""))
    private(set) var turnWasSent = false
    private var turnSawReply = false
    private var turnSawAction = false
    /// What went with the request in progress, or the last one.
    private var turnAttachments: [Attachment] = []
    /// How much Claude had said by the time its latest turn began, as what the user adds can start another; and by the
    /// time it had last read something they added.
    var textsBeforeTurn = 0
    private var textsBeforeReading = 0
    /// What is in the text field was typed there during the request in progress, or said: it is for that.
    var draftIsForTurn = false
    /// Claude Code is about to start another turn for the request in progress, with what the user added to it.
    var awaitsAnotherTurn = false
    /// A turn of Claude's is over and the request isn't, as helpers are still at work or Claude hasn't heard what they report. Until
    /// Wingsuit has sent it the next message.
    var isBetweenTurns = false
    /// The message with what helpers report that Claude Code has just been sent, as long as nothing has come of it.
    var reportsMessageID: String?
    /// How the helpers of the request in progress ended, by the calls that started them.
    var helperEnds: [String: TranscriptItem.ActionState] = [:]
    /// Go up whenever such a turn is awaited, or typing in the chat while Claude works begins or ends, so late timers can
    /// tell they are out of date.
    var anotherTurnSerial = 0
    var typingSerial = 0
    /// Work on the Claude Code process that must finish before the next request is sent.
    var sessionWork: Task<Void, Never>?
    /// Goes up each time a Claude Code process is started. A new process remembers nothing.
    private(set) var sessionEpoch = 0
    /// The process the rows on screen belong to.
    private var conversationEpoch = 0
    /// What Claude has been told in this conversation about memory and off-limits apps.
    var conversationNotes = ConversationNotes()
    /// The row added for the request now being sent.
    private(set) var requestRowID: UUID?
    var prewarmFailed = false
    /// A newer Claude Code has come during a request. The one running carries on with the conversation,
    /// but makes way once nothing is going on if it hasn't served a request after all.
    private var newerClaudeCodeWaits = false
    private(set) var lastActivity = Date()
    /// What the running Claude Code is set to, and how it has answered. Nil while none runs.
    var claudeProcess: ClaudeProcessState?
    /// The longest wait for Claude Code to take a new model or level of thinking before a request.
    var controlTimeout = 5.0
    /// The longest a request that needs such a change waits for a Claude Code that is still starting up.
    var startUpWait = 5.0
    /// When switching models ahead of a request last left Claude Code in a state nobody knows.
    var warmUpFailedAt = Date.distantPast
    /// The Claude Code process the current request waits for, until it is sent to it.
    var turnBoundEpoch: Int?
    /// A conversation ends after this long without a request, and a fresh Claude Code takes its place.
    var quietSecondsBeforeFreshConversation = AppState.idleMinutesBeforeFreshStart * 60
    /// After Claude Code has ended, a new one is started this much later, ready for the next request.
    /// A request on its way in the meantime starts one itself.
    var secondsBeforeStartingAgain = 1.0
    /// When Claude Code was started again by itself after it had ended without being asked to.
    var automaticRestarts: [Date] = []
    private var claudeEndedAt = Date.distantPast
    /// When Claude's last reply ended with a question, if it did: what comes next may be the answer.
    private(set) var claudeAskedAt: Date?
    /// And what it asked: what the name of a model may be the answer to.
    private var claudesQuestion = ""
    /// For the self-test: how many seconds later it is taken to be, for what counts only for so long after Claude was done.
    var secondsAhead = 0.0
    /// What the user can still answer once a request that has come by itself is over, such as after a timer: when Claude asked, where and
    /// how they wanted that done, in which words, and in which conversation.
    private var questionLeft: (askedAt: Date?, question: String, place: BackgroundWish.Place?, mode: AssistMode?, request: Request, conversation: Int, exchange: String)?
    /// What was said with that request, once it can be answered again.
    private var exchangeLeft = ""
    private var isShutDown = false
    private var lastClaudeCheck = Date.distantPast
    private var approvalContinuation: CheckedContinuation<ApprovalAnswer, Never>?
    /// The message in which Claude last asked for the user's OK.
    private var questionMessageID: String?
    /// The chat was closed, and only came up for Claude's question while the user is at work in another app.
    private var chatOpenedForQuestion = false
    /// What the conversation will say once the request being stopped has ended.
    private var stopNote = ""
    /// Keeps the screen from turning itself off.
    private var screenStaysOn: NSObjectProtocol?

    private var guideFollowUps = 0
    /// Goes up whenever a planned next step is replaced or no longer wanted.
    private var followUpSerial = 0
    private(set) var followUpIsPlanned = false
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
    /// Only what is said is sent, and what was in the text field stays there, as it was, for later: while the user
    /// talks with the bar closed, and after “Hey Wingsuit” with something typed and not sent.
    private var voiceKeepsDraftAside = false
    /// When the user last typed in the chat, on the speech controller's clock. “Hey Wingsuit” never takes that over.
    private(set) var typedInChatAt: Double?
    /// What the end of the request would have played without listening on after the reply, held back for listening
    /// on's own sound. It plays after all if listening on can't start, or ends before its sound; see `releaseEndSounds`.
    private var endSoundsHeldBack: EndOfRequestSounds?
    /// What started the listening going on, or the last.
    private(set) var voiceSource = VoiceSource.microphoneButton
    /// It began while Claude was working, and Claude's question on screen then: “yes” can answer that one only.
    private var voiceBeganWhileWorking = false
    private var questionWhenVoiceStarted: UUID?
    /// Goes up whenever listening starts or ends, so late timers can tell they are out of date.
    private(set) var voiceSerial = 0
    /// “Stop” was made out after “Hey Wingsuit”, at this time, and it stops Claude soon unless more follows: see `StopHeard`.
    var stopHeardAt: Double?
    var stopTimer: Task<Void, Never>?
    /// When the press of the shortcut that started listening came, on the speech controller's
    /// clock. Nil once another press has come. A second press soon after it is a double press.
    private var startingPressAt: Double?
    /// The chat was open and in use at that press, so that a double press puts it away.
    private var chatWasInUseAtPress = false
    /// The user has ended the listening going on, or the last. And when it ended by itself instead, with words to send, on the speech controller's clock: a
    /// press right after that does nothing, see `ShortcutPress.comesTooLateToSend`.
    private var userEndsListening = false
    private var endedByItselfAt: Double?
    var pressesDoNothingFor = ShortcutPress.tooSoonToHaveHeard
    /// The shortcut was pressed that soon, with "Press once to talk" off: let go again before it counts as held down, it does nothing.
    private var tapDoesNothing = false
    /// The start sound played for the listening going on, so the stop sound goes with it.
    private var startSoundPlayed = false
    /// It waits, as a command said in the same breath as “Hey Wingsuit” may be all there is.
    private var startSoundIsHeld = false
    /// The last answer of `mayBecomeCommand`, and what was said then.
    var knownBeginning: (text: String, isOne: Bool)?
    /// Speech recognition said that Dictation is off. So it is taken to be, until words are heard
    /// again, or the user goes to turn it on from the remark that said so.
    private var dictationSeemsOff = false
    /// When listening begun with a single press of the shortcut ends by itself. The self-test makes these short.
    var pressOnceTimings = ListeningTimings.pressOnce
    /// Plays the sounds for listening starting and stopping. The self-test records them instead.
    var playListeningSound: (ListeningSound) -> Void = { ListeningSoundPlayer.play($0) }
    /// Plays the done and approval sounds. The self-test records them instead.
    var playAlertSound: (AlertSound) -> Void = { AlertSound.play($0) }
    /// The request was spoken while the bar was closed. Its answer does not open the bar.
    private var turnInBackground = false
    /// Set while such a request is being sent.
    private var sendingInBackground = false
    /// The request in progress, or the last, was spoken rather than typed, or what was added to it last. Its reply is
    /// listened on after.
    var turnWasSpoken = false
    /// Set while such a request is being sent.
    private var sendingSpoken = false
    /// What is known of the words being sent then.
    var wordsJustSpoken: SpokenWords { SpokenWords(other: voiceInput.otherReading) }
    /// What was spoken of the words that wait in the text field, or may come back there: Claude is told when they go. Words the user has changed since are as
    /// good as typed.
    private var spokenInDraft: [(text: String, words: SpokenWords)] = []
    func noteSpoken(_ text: String, _ words: SpokenWords?) {
        guard let words, !text.trimmed.isEmpty else { return }
        spokenInDraft = spokenInDraft.suffix(9).filter { $0.text != text.trimmed } + [(text.trimmed, words)]
    }
    func spokenWords(in text: String) -> SpokenWords? { SpokenWords.together(spokenInDraft.filter { SpokenWords.holds(text, $0.text) }.map(\.words)) }
    /// Those that have gone, or that the user has changed or taken away.
    private func forgetSpokenWords(notIn text: String) { spokenInDraft.removeAll { !SpokenWords.holds(text, $0.text) } }
    /// When Claude last finished a request, however it ended, and when listening last began; on the speech controller's clock.
    private var turnEndedAt: Double?
    private var voiceStartedAt = 0.0
    private static let plainStopNote = "Stopped."
    private var isStarted = false
    /// The self-test leaves the system-wide shortcut alone.
    private var registersHotKey = false

    /// The checklist has been on screen with something missing.
    private var sawUnfinishedSetup = false
    /// The text field should get the keyboard as soon as it takes the checklist's place.
    private var wantsFocusWhenReady = false
    private var barLastOpened = Date.distantPast

    /// `memoryFile`: where what Claude remembers is kept, if not in the usual place.
    init(defaults: UserDefaults = .standard, memoryFile: URL? = nil) {
        self.defaults = defaults
        setup = SetupChecker(defaults: defaults)
        memory = MemoryStore(file: memoryFile ?? AppPaths.memoryFile, defaults: defaults)
        offLimits = OffLimitsApps(defaults: defaults)
        files = FileDesk(defaults: defaults)
        history = RequestHistory(defaults: defaults, file: { AppPaths.historyFile })
        savedRequests = SavedRequestStore(defaults: defaults)
        notifier = DoneNotifier(defaults: defaults)
        settingsTabs = SettingsTabSelection(defaults: defaults)
        updater = Updater(defaults: defaults, automaticKey: Keys.updatesAutomatically)
        planUsage = PlanUsageStore(defaults: defaults)
        mode = AssistMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .act
        modelID = Self.startingModel(in: defaults, key: Keys.model)
        listedModels = defaults.data(forKey: Keys.listedModels)
            .flatMap { try? JSONDecoder().decode([ListedModel].self, from: $0) } ?? []
        modelNews = Self.savedModelNews(in: defaults)
        effort = EffortLevel(rawValue: defaults.string(forKey: Keys.effort) ?? "") ?? .standard
        voiceLanguage = VoiceLanguage(rawValue: defaults.string(forKey: Keys.voiceLanguage) ?? "") ?? .system
        let mainHotKey = HotKeyChoice.choice(id: defaults.string(forKey: Keys.hotKey)) ?? HotKeyChoice.firstAvailable()
        hotKey = mainHotKey
        selectionHotKey = Self.savedSelectionHotKey(defaults.string(forKey: Keys.selectionHotKey), besides: mainHotKey)
        accent = AccentColor(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .standard
        opensBarWhileTalking = defaults.bool(forKey: Keys.opensBarWhileTalking)
        playsApprovalSound = defaults.object(forKey: Keys.playsApprovalSound) as? Bool ?? true
        playsDoneSound = defaults.bool(forKey: Keys.playsDoneSound)
        pressOnceToTalk = defaults.object(forKey: Keys.pressOnceToTalk) as? Bool ?? true
        playsListeningSounds = defaults.object(forKey: Keys.playsListeningSounds) as? Bool ?? true
        sendsSoonerWhenFinished = defaults.object(forKey: Keys.sendsSoonerWhenFinished) as? Bool ?? true
        focusesOnClosestVoice = defaults.object(forKey: Keys.focusesOnClosestVoice) as? Bool ?? true
        wantedMicrophone = MicrophoneChoice.Wanted(saved: defaults.string(forKey: Keys.wantedMicrophone))
        usualLoudness = UsualLoudness(saved: defaults.stringArray(forKey: Keys.usualLoudness) ?? [])
        listensForWakeWord = defaults.bool(forKey: Keys.listensForWakeWord)
        keepsListeningAfterReplies = defaults.object(forKey: Keys.keepsListeningAfterReplies) as? Bool ?? true
        let savedAskLevel = AskLevel(rawValue: defaults.string(forKey: Keys.askLevel) ?? "") ?? .standard
        askLevel = savedAskLevel
        askLevelSent = savedAskLevel
        advancesStepsByItself = defaults.object(forKey: Keys.advancesSteps) as? Bool ?? true
        thinksLessOnQuickRequests = defaults.object(forKey: ClaudeSettingsKeys.thinksLess) as? Bool ?? true
        looksThingsUp = defaults.object(forKey: Keys.looksThingsUp) as? Bool ?? true
        doesSimpleThingsInstantly = defaults.object(forKey: Keys.doesSimpleThingsInstantly) as? Bool ?? true
        worksInBackground = defaults.bool(forKey: Keys.worksInBackground)
        usesHelpers = defaults.object(forKey: Keys.usesHelpers) as? Bool ?? Helpers.isOnByDefault
        chatSize = ChatSize(rawValue: defaults.string(forKey: Keys.chatSize) ?? "") ?? .standard
        glowStyle = GlowStyle(rawValue: defaults.string(forKey: Keys.glowStyle) ?? "") ?? .standard
        glowsWhileWorking = defaults.object(forKey: Keys.glowsWhileWorking) as? Bool ?? true
        showsWhatClaudeDoes = defaults.object(forKey: Keys.showsWhatClaudeDoes) as? Bool ?? true
        overlay.model.accent = accent
        overlay.model.glowStyle = glowStyle
        overlay.cursor.showsLabel = showsWhatClaudeDoes
        overlay.allowsControlGlow = glowsWhileWorking
        overlay.cursor.labelScale = chatSize.scale
        helperCursors.accent = accent
        helperCursors.showsLabel = showsWhatClaudeDoes
        helperCursors.labelScale = chatSize.scale
        setup.onVoiceChanged = { [weak self] in self?.updateVoiceProblem() }
        updateVoiceProblem()
    }

    // MARK: Derived

    var isBusy: Bool { phase != .idle }
    /// While Claude works, its place belongs to the Stop button and to Claude's questions.
    var showsChecklist: Bool { phase == .idle && (!setup.isReady || showsSetupOnRequest) }
    /// Whether to offer the "Next Step" button.
    var offersNextStep: Bool { stepIsWaiting && phase == .idle && guidedTaskGoesOn }
    /// The task in progress is one in "Show me how", and goes on step by step: "Show me how" is the
    /// mode chosen, or the task came from a saved request or Do Again while another was, and the user
    /// hasn't picked a mode since. Picking another mode ends it.
    private var guidedTaskGoesOn: Bool { turnMode == .guide && (mode == .guide || mode == modeChosenForTask) }
    /// Whether to offer the "Back" button: from the second step on.
    var offersBack: Bool { offersNextStep && stepProgress?.hasStepBefore == true }
    /// The chat's width at the chosen size.
    var chatWidth: CGFloat { chatSize.width(standard: PanelMetrics.width) }

    /// The exact model Claude Code runs for the one chosen: the one it says it is using or, before it has said
    /// so, the one it used the last time, unless its list tells what the name stands for now.
    private var exactModel: String? {
        if let resolvedModel { return resolvedModel }
        guard ModelCatalog.entry(for: modelID, in: listedModels) == nil else { return nil }
        return (defaults.dictionary(forKey: Keys.exactModels) as? [String: String])?[modelID]
    }

    /// The model's name for the header: the exact one as far as it is known, e.g. "Sonnet 5.6".
    var modelTitle: String {
        if modelID == ModelCatalog.autoID { return autoTitle }
        if let exactModel { return ModelCatalog.displayName(forResolved: exactModel) }
        return ModelCatalog.title(for: modelID, listed: listedModels)
    }

    /// Which of the choices in the menu and in Settings is the one in use; see `ModelCatalog.choice`. For a
    /// name typed in that none of them goes by, it is the one Claude Code turns out to run for it, such as
    /// the newest Opus in place of one that is gone. Nil if there is none: it then gets a line of its own,
    /// with `modelTitle`.
    func choiceInUse(among choices: [ModelOption]) -> ModelOption? {
        ModelCatalog.choice(for: modelID, in: choices) ?? exactModel.flatMap { ModelCatalog.choice(for: $0, in: choices) }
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

        // Every window of Wingsuit's stays out of every picture, together with the off-limits apps:
        // the chat, its overlay, the listening dot, the area picker, Settings, History and dialogs.
        capturer.excludedWindowNumbers = { [weak self] in
            guard let self else { return [] }
            var numbers = [self.panel?.windowNumber, self.overlay.windowNumber, self.areaPicker.windowNumber].compactMap { $0 }
                + self.listeningDot.windowNumbers
            for window in NSApp.windows where window.windowNumber > 0 && !numbers.contains(window.windowNumber) {
                numbers.append(window.windowNumber)
            }
            return numbers
        }
        capturer.offLimitsApps = { [weak self] in self?.offLimits.bundleIDs ?? [] }
        connectMemoryAndOffLimits()
        connectInstantCommands()
        connectMicrophone()
        connectClosestVoice()
        connectFiles()

        router.requestApproval = { [weak self] action in
            await self?.askForApproval(action) ?? .cancelled
        }
        router.requestFileApproval = { [weak self] action, files in
            await self?.askForApproval(action, files: files) ?? .cancelled
        }
        router.isUnderBar = { [weak self] point in self?.panel?.covers(point) ?? false }
        router.ownWindowCovers = { [weak self] point in self?.ownWindowCovers(point) ?? false }
        router.setBarPassesClicksThrough = { [weak self] on in
            self?.panel?.setClickThrough(on)
        }
        router.onPermissionProblem = { [weak self] in
            self?.setup.refreshPermissions()
        }
        router.onAway = { [weak self] absence in self?.userIsAway(absence) }
        // The status line says what is said beside Claude's cursor, for each action of a list as it is done.
        router.onActing = { [weak self] words in
            guard let self else { return }
            self.helperCenter.leadSays(words)
            guard self.phase == .working, self.approval == nil else { return }
            let line = self.status(ActionLabel.status(words))
            // As a rule it says so already: drawn once more for nothing, the chat could get in the way of a click.
            if self.statusLine != line { self.statusLine = line }
        }
        router.onBackgroundChanged = { [weak self] app in
            guard let self else { return }
            self.helperCenter.leadWorks(in: app)
            if self.backgroundApp != app?.name { self.backgroundApp = app?.name }
        }
        router.onTakingScreen = { [weak self] takes in self?.leaveScreenToUser(!takes) }
        router.onNeedingScreen = { [weak self] needs in self?.needsScreen = needs }
        backgroundPill.follow(self)
        presence.onAway = { [weak self] absence in self?.userIsAway(absence) }
        presence.start()
        // Over an app in full screen, Wingsuit's windows stay in sight; the self-test's never look at the user's apps.
        if !SafeMode.isOn { frontChanges.follow { [weak self] in self?.windowsStayInSight() } }
        router.onHighlightsChanged = { [weak self] in
            guard let self else { return }
            // A click on an earlier circle says nothing about the new ones.
            if self.overlay.hasHighlights { self.circleWasClickedDuringTurn = false }
            if self.overlay.hasHighlights, self.phase == .working, self.turnMode == .guide {
                self.stepAppeared(on: self.overlay.displayID)
            }
            self.circlesChanged()
        }

        connectHelpers()
        startBridge()
        connectTalking()
        setUpStepWatcher()
        startHistoryFeatures()
        startWaiting()

        session.onEvent = { [weak self] event in self?.handle(event) }
        session.onExit = { [weak self] exit in self?.handleExit(exit) }
        session.onLateControlAnswer = { [weak self] request, answer in self?.lateControlAnswer(answer, to: request) }

        speech.onStarted = { [weak self] in
            guard let self, self.voiceState == .starting else { return }
            self.voiceState = .listening
            self.leaveOutDoneSound()
            self.listeningStarted()
        }
        speech.onPartial = { [weak self] text in
            guard let self, self.voiceState != .off else { return }
            if self.voiceState == .starting {
                self.voiceState = .listening
                self.listeningStarted()
            }
            let shown = self.spokenRequest(text, from: self.voiceSource).words
            if self.heardWhileWorking(shown) { return }    // “Hey Wingsuit, stop”
            self.draft = self.voiceKeepsDraftAside ? shown : Self.joined(self.draftBeforeVoice, shown)
            self.voiceInput.soundsFinished = self.whetherFinished()
            // Words were made out, so Dictation is on.
            if self.dictationSeemsOff, !text.trimmed.isEmpty {
                self.dictationSeemsOff = false
                self.updateVoiceProblem()
            }
        }
        speech.onFinishing = { [weak self] in
            guard let self, self.voiceState != .off else { return }
            self.voiceState = .finishing
            self.voiceLevel = 0
            // What was typed before is in there until the first words come.
            self.noteEnd(withWords: self.draft != self.draftBeforeVoice && !self.draft.trimmed.isEmpty)
            if !self.hotKeyIsDown { self.pushToTalkActive = false }
            self.playStopSoundIfStarted()
        }
        speech.onLevel = { [weak self] level in
            guard let self else { return }
            self.voiceLevel = self.voiceState == .listening ? level : 0
        }
        speech.onFinished = { [weak self] text, isComplete in self?.voiceFinished(text, isComplete: isComplete) }
        speech.meansSomethingItself = { [weak self] text in self?.isForWingsuitItself(text) ?? false }
        speech.allowsSomething = { [weak self] text in self?.allowsWhatClaudeAsks(text) ?? false }
        speech.onFailure = { [weak self] message, remedy in self?.voiceFailed(message, remedy: remedy) }
        listeningDot.follow(self)
        connectTeaching()
        wireWakeListener()

        setup.onClaudeChanged = { [weak self] mustRestart in self?.claudeChanged(mustRestart: mustRestart) }

        hotKeyCenter.onPressed = { [weak self] in self?.hotKeyDown() }
        hotKeyCenter.onReleased = { [weak self] in self?.hotKeyUp() }
        hotKeyCenter.onSelectionPressed = { [weak self] in self?.askAboutSelection() }
        input.ownShortcuts = hotKeysGiveWay()
        self.registersHotKey = registersHotKey
        if registersHotKey {
            // Which shortcuts are free can change. Once one has been picked, it stays.
            if defaults.string(forKey: Keys.hotKey) == nil { defaults.set(hotKey.id, forKey: Keys.hotKey) }
            if defaults.string(forKey: Keys.selectionHotKey) == nil {
                defaults.set(selectionHotKey?.id ?? HotKeyChoice.offID, forKey: Keys.selectionHotKey)
            }
            registerShortcutsAsChosen()
        }
        clearDroppedFiles()

        installKeyMonitors()
        startHousekeeping()
        refreshClaudeSoon()
    }

    /// Shows the bar when the app has just been opened. `afterUpdate`: the update helper opened it, while
    /// the user may well be busy in another app.
    func presentAtLaunch(openedAtLogin: Bool, afterRestart: Bool, afterUpdate: Bool = false) {
        Task {
            if openedAtLogin || afterUpdate {
                // Stay out of the way, unless there is still something to set up.
                ActiveApp.giveBack()
                let deadline = Date().addingTimeInterval(45)
                while !self.setup.hasCheckedCLI, Date() < deadline { await snooze(0.2) }
                if self.setup.isReady { return }
                if afterUpdate {
                    // The checklist, once it knows what is missing, but never taking the keyboard.
                    if self.setup.hasCheckedCLI, self.panel?.isVisible != true { self.showPanel(focus: false) }
                    return
                }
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
        let core = MCPServerCore(name: ToolCatalog.serverName, version: Self.version, tools: toolsOnOffer) { [weak self] name, arguments, useID in
            guard let self else { return .failure("Wingsuit is closing.") }
            return await self.router.answer(name: name, arguments: arguments, useID: useID)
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

    /// Claude has tools for files only while there is a folder for them to work in, and for helpers only while it may have any.
    private var toolsOnOffer: [MCPTool] { ToolCatalog.offered(withFolders: !files.folders.isEmpty, withHelpers: offersHelpers) }

    /// The folders have changed, or whether Claude may have helpers. A Claude Code that is running hears of it at once, and keeps its
    /// conversation.
    func updateToolsOnOffer() {
        bridge?.offer(toolsOnOffer)
    }

    /// Before a request goes to Claude: where the folders it can work in are now, and by which names. And told that the
    /// tools are others now, Claude Code asks for them right away, so that Claude has them from the start. Both take a
    /// moment at most, and without any folders none at all.
    private func waitForFolders() async {
        await files.folders.refresh(atMost: 0.1)
        let deadline = Date().addingTimeInterval(1)
        // Claude hears of a change the user has just taken back, too.
        await files.waitForChange(until: deadline)
        guard bridge?.toolsAreKnown == false else { return }
        while bridge?.toolsAreKnown == false, Date() < deadline { await snooze(0.005) }
        // Sent, and taken in: Claude Code needs a few milliseconds for that, and more on a busy Mac. It is once in a while, with the
        // first folder, that this is waited for.
        await snooze(0.1)
    }

    /// Called when the app is about to quit.
    func shutDown() {
        isShutDown = true
        if phase != .idle {
            // The request in progress ends here: it is kept in the history, as any other.
            let outcome: RequestOutcome = phase == .working ? .didNotFinish(Self.quitNote)
                : stopNote == Self.plainStopNote ? .stopped : .didNotFinish(stopNote)
            requestEndedAtQuit(outcome, reply: turnTexts.last ?? "")
            phase = .idle
            // “Switch to Opus”, said meanwhile, holds for the next time.
            if let nextModel { defaults.set(nextModel.id, forKey: Keys.model) }
        }
        housekeeping?.cancel()
        shutDownWaiting()
        instant.cancel()
        instant.catalog.stop()
        speech.cancel()
        wakeListener.pause()
        router.cancelTurn()
        helperCenter.stopNow()
        router.background.switches.turnOffAtQuit()
        resolveApproval(.cancelled)
        files.finishForQuitting()
        input.releaseEverything()
        input.restoreInputSource()
        // While it still holds them: stopping the watcher lets the checkers go only later.
        stepChecker.stopNow()
        stepWatcher.stop()
        session.stopNow()
        bridge?.stop()
        areaPicker.cancel()
        teaching.stopNow()
        hotKeyCenter.unregisterAll()
        try? FileManager.default.removeItem(at: AppPaths.mcpConfigFile)
        Log.write("Wingsuit quit")
        Log.flush()
    }

    // MARK: Asking Claude

    /// Sends what is in the text field, in the mode the chat's switch shows; or, while Claude works, as something to
    /// add to that.
    func submitDraft() {
        // With an input method, the last character may still be being put together: it belongs to what is sent.
        if router.input.usesInputMethod { panel?.finishComposing() }
        if phase == .working { return submitWhileWorking() }
        var words = RequestWords(draft.trimmed)
        words.spoken = spokenWords(in: words.text) ?? (sendingSpoken ? wordsJustSpoken : nil)
        // Attachments can go on their own, with words Wingsuit makes up for them.
        if words.text.isEmpty, !tray.isEmpty, panel?.isVisible == true {
            words = .madeUp(AttachmentRequests.standard(for: tray.attachments))
        }
        guard !words.text.isEmpty else { return }
        let isLate = turnEndedAt.map { SpeechController.clock() - $0 < WakePhrase.stopTooLate } ?? false
        if callsOffWhatComesNext(words.text, isLate: isLate) { return editDraft("") }
        if send(words, mode: chatMode) {
            draft = ""
            // That was the request its mode was for.
            (draftMode, spokenInDraft) = (nil, [])
        }
    }

    /// Asks Claude for something in the user's words. Returns false if it could not be started.
    /// `takesAttachments`: what is attached in the chat goes with it, if the chat is open. Not for a
    /// request made again, which never takes what was attached for something else.
    @discardableResult
    func send(_ text: String, mode requestMode: AssistMode, takesAttachments: Bool = true) -> Bool {
        send(RequestWords(text), mode: requestMode, takesAttachments: takesAttachments)
    }

    /// Asks Claude for something, or does it right away if it is that simple. Returns false if it could not be started.
    @discardableResult
    func send(_ words: RequestWords, mode requestMode: AssistMode, takesAttachments: Bool = true) -> Bool {
        // “Watch me do this” is for Wingsuit itself.
        if startsTeaching(words, takesAttachments: takesAttachments) { return true }
        // Before anything else is done with the words, here or by Claude.
        guard !teachingIsInTheWay() else { return false }
        // What the chat shows goes with the request, typed or spoken, so it must be ready.
        if takesAttachments, phase == .idle, panel?.isVisible == true, tray.isLoading {
            setHint(Hint(text: AttachmentTray.stillLoadingHint), seconds: 3)
            return false
        }
        if doInstantly(words, mode: requestMode, takesAttachments: takesAttachments, spoken: sendingSpoken) { return true }
        return begin(.words(words), mode: requestMode, takesAttachments: takesAttachments)
    }

    /// The words the last request was made in, also when it has been gone on with since.
    var lastWords: RequestWords {
        switch turnRequest {
        case .words(let words), .folderChosen(_, let words): return words
        case .nextStep: return .madeUp(history.currentText)
        }
    }

    /// The user has chosen the folder Claude asked for: it goes on with what they want done. Returns false if it can't.
    func goOn(withFolder name: String, mode requestMode: AssistMode) -> Bool {
        !stepGiverIsGone && begin(.folderChosen(name, lastWords), mode: requestMode, takesAttachments: false)
    }

    /// Sends a request as one spoken with the chat closed is: if the chat is closed, it stays
    /// closed, and the menu bar icon or a notification tells of the answer.
    @discardableResult
    func sendWithChatClosed(_ text: String, mode requestMode: AssistMode, takesAttachments: Bool = true) -> Bool {
        sendWithChatClosed(RequestWords(text), mode: requestMode, takesAttachments: takesAttachments)
    }

    @discardableResult
    func sendWithChatClosed(_ words: RequestWords, mode requestMode: AssistMode, takesAttachments: Bool = true) -> Bool {
        sendingInBackground = true
        defer { sendingInBackground = false }
        return send(words, mode: requestMode, takesAttachments: takesAttachments)
    }

    /// Gives Claude a request that turned out not to be so simple, as if it had gone there at first.
    func sendToClaude(_ words: RequestWords, mode requestMode: AssistMode, spoken: Bool, chatWasClosed: Bool) -> Bool {
        (sendingSpoken, sendingInBackground) = (spoken, chatWasClosed)
        defer { (sendingSpoken, sendingInBackground) = (false, false) }
        return begin(.words(words), mode: requestMode, takesAttachments: false)
    }

    /// A line from Wingsuit itself in the chat.
    func noteInChat(_ text: String) {
        append(.note(text))
    }

    /// Something the user asked to be told about, in the chat.
    func tellInChat(_ telling: WaitTelling) {
        append(.told(telling.line, detail: telling.detail, symbol: telling.symbol, offer: telling.offer))
    }

    /// A row for something done instantly: the user's words, or with `words`, their row, what came of them. That goes right
    /// under it, whatever has been added since, or nowhere once a new conversation has taken the words away.
    @discardableResult
    func addInstantRow(_ kind: TranscriptItem.Kind, under words: UUID? = nil) -> UUID? {
        // As any request does, it keeps the conversation with Claude going.
        lastActivity = Date()
        guard let words else {
            let id = append(kind)
            items[items.count - 1].isInstant = true
            return id
        }
        guard let index = items.firstIndex(where: { $0.id == words }) else { return nil }
        var row = TranscriptItem(kind: kind, toolUseID: nil)
        row.isInstant = true
        items.insert(row, at: index + 1)
        return row.id
    }

    /// Changes a row that is still there; with nil, takes it away.
    func changeInstantRow(_ id: UUID, to kind: TranscriptItem.Kind?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if let kind { items[index].kind = kind } else { items.remove(at: index) }
    }

    /// Puts the words of a request made again (a saved request or Do Again) in the text field, to go in
    /// `requestMode` when the user sends them: that request only, as the mode switch shows meanwhile.
    /// What the user has written there already stays, and so does the mode then. Returns whether the
    /// words are there. `words` nil: none, as for attachments sent alone, but the mode goes with the field.
    @discardableResult
    func putInTextField(_ words: String?, mode requestMode: AssistMode) -> Bool {
        let waiting = draft.trimmed
        guard waiting.isEmpty || waiting == words?.trimmed else { return false }
        draft = words ?? ""
        draftMode = requestMode == mode && answerMode == nil ? nil : requestMode
        return true
    }

    /// The same for the user's own words, which may have been spoken.
    @discardableResult
    func putInTextField(_ words: RequestWords, mode requestMode: AssistMode) -> Bool {
        guard putInTextField(words.text, mode: requestMode) else { return false }
        noteSpoken(words.text, words.spoken)
        return true
    }

    /// The user typed in the text field, or cleared it. Words of a request made again that the user
    /// clears away take their mode with them: what is written next goes in the mode chosen. Voice and
    /// Wingsuit itself change `draft` directly, and leave the mode alone.
    func editDraft(_ text: String) {
        draft = text
        if phase == .working { draftIsForTurn = true }
        if typesWhileWorking { router.talk.typed() }
        forgetSpokenWords(notIn: text)
        if draftMode != nil, text.trimmed.isEmpty { draftMode = nil }
    }

    /// Another request begins, or the user is about to show Wingsuit a task: what is being said or done instantly makes way, and
    /// so does a step they were being shown.
    func makeWayForSomethingNew() {
        cancelVoice()
        instant.cancel()
        instant.lastDone.forget()    // “undo that” is about what comes now
        cancelFollowUp()
        stepIsWaiting = false
        waitingStep = nil
        stepWatcher.stop()
        if overlay.hasHighlights { clearCircles() }
    }

    private func begin(_ request: Request, mode requestMode: AssistMode, takesAttachments: Bool = true) -> Bool {
        guard phase == .idle else { return false }
        guard !teachingIsInTheWay() else { return false }
        teaching.beginsAfterTurn = false

        setup.refreshPermissions()
        guard setup.isReady else {
            panel?.show(focus: false)
            return false
        }
        guard bridge != nil else {
            append(.problem("Wingsuit couldn’t start its connection to Claude Code. Quit Wingsuit and open it again."))
            return false
        }

        // What comes by itself, such as after a timer, and what is made again with a button have nothing to do with what Claude asked.
        var answersClaude = claudeAwaitsAnswer
        questionLeft = nil
        if case .words(let words) = request {
            if words.context != nil { questionLeft = (claudeAskedAt, claudesQuestion, placeSaid, answerMode, turnRequest, conversationEpoch, latestExchange) }
            if words.context != nil || words.areMadeAgain || words.quickAction != nil { answersClaude = false }
        }
        makeWayForSomethingNew()
        claudeAskedAt = nil
        answerMode = nil
        circleWasClickedDuringTurn = false
        showsSetupOnRequest = false
        setHint(nil)

        let message: String
        // Whether the user wants it done in the background: then the screen stays theirs, and doesn't glow.
        var wish = BackgroundWish.none
        // The app they are in, if Claude is told that it is most likely the one meant.
        var here: MenuApp?
        var display = panel?.displayID ?? CGMainDisplayID()
        var attached: [Attachment] = []
        switch request {
        case .words(let words):
            // What is attached goes with a request made while it shows, typed or spoken.
            if takesAttachments, panel?.isVisible == true { attached = tray.takeAll() }
            requestRowID = append(.user(words.shown), attachments: attached.map(\.label))
            guideFollowUps = 0
            // A folder asked for before is no longer what this is about.
            if questionLeft == nil { items.removeAll { if case .chooseFolder = $0.kind { return true } else { return false } } }
            stepProgress = nil    // a new request is a new task, counted afresh
            stepLeftForBack = nil
            placeSaid = BackgroundWish.place(in: words.text) ?? (answersClaude ? placeSaid : nil)
            askLevelSent = askLevel
            wish = backgroundWish(mode: requestMode, typesOver: words.keysOnlyFor != nil)
            here = appMeantInFront(words, mode: requestMode, wish: wish, attachments: attached.count)
            message = ConversationNotes.inserting(words.context, into:
                Prompts.userMessage(words.text, mode: requestMode, ask: askLevel, time: Prompts.timeStamp(Date()),
                                    watchesSteps: advancesStepsByItself, background: alwaysInBackground(typesOver: words.keysOnlyFor != nil),
                                    inFront: here?.name, spoken: words.spoken))
            // Claude works on the display a marked part of the screen is on.
            if let area = attached.last(where: { $0.area != nil })?.area { display = Displays.connected(area.displayID) }
        case .nextStep(let how):
            let note: String
            switch how {
            case .clicked: note = "You clicked it. Looking for the next step…"
            case .pressedNextStep: note = "Step done. Looking for the next one…"
            case .seen: note = "That looks done. Looking for the next step…"
            case .pressedBack: note = "Going back a step…"
            }
            requestRowID = append(.note(note))
            message = Prompts.guideFollowUp(how, watchesSteps: advancesStepsByItself)
            display = router.displayID    // where the last step was
        case .folderChosen(let name, let words):
            items.removeAll { if case .chooseFolder = $0.kind { return true } else { return false } }
            requestRowID = append(.note("Claude can work in “\(name)” now."))
            askLevelSent = askLevel
            message = Prompts.userMessage(FolderNotes.goAhead, mode: requestMode, ask: askLevel, time: Prompts.timeStamp(Date()),
                                          watchesSteps: advancesStepsByItself, background: alwaysInBackground(typesOver: words.keysOnlyFor != nil))
            // It goes on where the user wanted the request done.
            wish = backgroundWish(mode: requestMode, typesOver: words.keysOnlyFor != nil)
            display = router.displayID
        }

        turnCounter += 1
        let turn = turnCounter
        if case .nextStep = request {
            // The next step of a task asked for with the chat closed keeps it closed, as the first did.
            turnInBackground = turnInBackground && panel?.isVisible != true
        } else {
            turnInBackground = sendingInBackground && panel?.isVisible != true
        }
        turnWasSpoken = sendingSpoken
        stepShownAt = nil
        stepPictureAsShown = nil
        stepPictureSerial += 1
        replyWaiting = false
        turnMode = requestMode
        turnRequest = request
        if case .words(let words) = request {
            modeChosenForTask = mode
            // As the chat shows it, which is what "Save Request…" on that row saves. Attachments only by
            // kind and number, and where the words came from, so they are never sent again without them.
            history.requestBegan(words.shown, mode: requestMode, model: modelTitle, rowID: requestRowID,
                                 spoken: sendingSpoken, attached: AttachedKinds(attached.map(\.kind)), origin: words.origin)
        } else {
            history.followUpBegan(model: modelTitle)
        }
        turnWasSent = false
        turnSawReply = false
        turnSawAction = false
        turnTexts = []
        exchangeLeft = ""
        turnMarkedStep = false
        turnStepMark = nil
        turnFolderWish = nil
        turnAttachments = attached
        textsBeforeTurn = 0
        textsBeforeReading = 0
        draftIsForTurn = false
        awaitsAnotherTurn = false
        isBetweenTurns = false
        reportsMessageID = nil
        helperEnds = [:]
        questionMessageID = nil
        phase = .working
        statusLine = "Thinking…"
        lastActivity = Date()

        // Not in the middle of a guided task: a fresh conversation would not know what the task is.
        // Claude Code shortens a long conversation by itself (see `.tidying`), so this is for when
        // it has not. A conversation no guided task needs is retired as soon as a request ends
        // (`retireIfFull`), with a fresh Claude Code ready at once. Only one kept for a step that
        // was still waiting gets here, and then this request waits for a fresh start: there is one
        // Claude Code at a time, and that one had to stay for the step.
        if case .words = request, session.isAlive, router.imagesReturned > Self.screenshotsBeforeFreshStart {
            Log.write("This conversation holds many screenshots; starting a fresh one")
            endSession()
        }

        router.beginTurn(mode: requestMode, ask: askLevel, display: display)
        helperCenter.requestBegan()
        let messageID = ClaudeStream.newMessageID()
        router.talk.requestBegins(messageID: messageID)
        // Rewrite: keys may go only to the app where the text to type over is selected.
        var keysOnlyFor: SelectionSource?
        if case .words(let words) = request {
            keysOnlyFor = words.keysOnlyFor
            // What comes by itself, as after a timer, doesn't point at what is there by now.
            router.background.pointsAtScreen = words.context == nil && MeantInFront.isPlain(words.text, attachments: attached.count)
            // Nor has the user asked for it from where they are at work by now.
            if words.context != nil { router.background.askedIn = nil }
        }
        router.sendKeysOnly(to: keysOnlyFor)
        router.background.wish = wish
        if let here { (router.background.askedIn, router.background.saysWhatIsInFront) = (here, true) }
        if requestMode.mayOperate { leaveScreenToUser(router.background.isBeside && keysOnlyFor == nil) }
        // Claude's typing must go to the user's app, not into this bar.
        typesWhileWorking = false
        panel?.releaseKeyboard()
        ActiveApp.giveBack(preferring: keysOnlyFor?.processID)

        let pictures = attached.filter(\.isPicture).count
        if !attached.isEmpty { Log.write("The request has \(attached.count) attachment(s), \(pictures) of them pictures") }
        // Words Wingsuit made up, for a button or for attachments sent on their own, are about what is
        // attached: never quick. With attachments, the user's own words are quick only if they clearly are.
        var quick = false
        if case .words(let words) = request, words.areTheUsers {
            quick = QuickRequest.isQuick(words.text, mode: requestMode, attachments: attached.count)
        }
        // What Claude would look at first goes along with the request. It is taken while Claude Code gets ready for that. After a
        // request that was done in the background, Claude may go on there, and would rather see that window. Told what is in front of the user, it
        // is to see that at once.
        var firstLook: Task<[JSONValue], Never>?
        if case .words(let words) = request, sendsFirstLook, words.areTheUsers, words.keysOnlyFor == nil,
           FirstLook.isWorthIt(words.text, mode: requestMode, attachments: attached.count, isInBackground: here == nil && router.background.isUsersScreen, folders: files.folders.folders.map(\.label)) {
            firstLook = Task { await self.router.firstLook() }
        }
        let pending = sessionWork
        turnBoundEpoch = nil
        Task {
            await pending?.value
            await self.session.waitUntilGone()    // after a Stop it may still be on its way out
            guard self.phase == .working, self.turnCounter == turn else { return }
            // The next step is for the Claude Code that gave the last one. One started
            // meanwhile, such as after a change in Settings, knows nothing of the task.
            if request.goesOn, self.stepGiverIsGone {
                self.finishTurn(note: Self.forgottenTaskNote)
                return
            }
            do {
                try self.ensureSession(quick: quick)
                self.turnBoundEpoch = self.sessionEpoch
                await self.waitForFolders()
                // Which model answers, and how much Claude thinks, suit this request.
                await self.prepareClaude(quick: quick) { self.phase == .working && self.turnCounter == turn }.value
                let seen = await firstLook?.value ?? []
                guard self.phase == .working, self.turnCounter == turn else { return }
                // With Auto, the model the request goes to, which may not be the one the last request went to.
                self.modelReportedForHistory()
                self.markConversationBoundary()
                // Only now is it known which conversation the message goes to, and what it has heard.
                let (text, notes) = self.messageWithNotes(message)
                // What the user has added since goes along: Claude reads it all at once.
                let added = self.router.talk.additions.takeForRequest()
                let everything = attached + added.flatMap(\.attachments)
                let content = seen + AttachmentMessage.content(everything, request: AdditionQueue.request(text, with: added))
                try self.session.send(ClaudeStream.userMessageLine(content: content, id: messageID))
                self.conversationNotes = notes
                self.instant.notes.clear()    // Claude knows of them now
                self.turnBoundEpoch = nil
                self.claudeProcess?.requests += 1
                self.turnWasSent = true
                // A large picture counts as the screenshots it is worth, towards what the conversation can hold.
                self.router.noteImagesSent(AttachmentMessage.screenshotsWorth(everything, screenshotBytes: Screenshot.comfortableSize))
                if !seen.isEmpty { self.router.firstLookWasSent() }
                if !added.isEmpty { self.showStatus("Thinking…") }
            } catch {
                // If it has only just ended, the report of its end says why, in a moment.
                if self.turnBoundEpoch != nil { await self.waitForExitReport() }
                guard self.phase == .working, self.turnCounter == turn else { return }
                self.turnBoundEpoch = nil
                let reason = (error as? ClaudeSession.LaunchError)?.description ?? error.localizedDescription
                self.finishTurn(problem: reason)
            }
        }
        return true
    }

    /// Waits, a moment at most, until the end of a Claude Code that has just stopped is reported.
    func waitForExitReport() async {
        let deadline = Date().addingTimeInterval(2)
        while session.isAlive, Date() < deadline { await snooze(0.02) }
    }

    /// What the bar says when the Claude Code that gave a step is no longer there.
    static let forgottenTaskNote = "Claude no longer remembers this task. Ask again to keep going."

    /// Only the Claude Code that gave the step remembers what the user is trying to do: the
    /// one the last request went to. Not once it has ended, or another has taken its place.
    var stepGiverIsGone: Bool { !session.isAlive || sessionEpoch != conversationEpoch }

    /// Starts Claude Code if none is running: set up for a request (`quick` says
    /// whether it is a quick one), or ahead of any request when `quick` is nil.
    private func ensureSession(quick: Bool? = nil) throws {
        guard !session.isAlive else { return }
        guard let cliPath = setup.cliPath else {
            throw ClaudeSession.LaunchError(description: "Claude Code isn’t installed.")
        }
        let settings = launchSettings(quick: quick)
        let options = ClaudeLaunchOptions(model: settings.model, effort: settings.effort,
                                          mcpConfigPath: AppPaths.mcpConfigFile.path,
                                          systemPrompt: Prompts.system(webLookups: looksThingsUp), webLookups: looksThingsUp)
        try session.start(executable: cliPath, options: options, workingDirectory: AppPaths.sessionDirectory)
        sessionEpoch += 1
        newerClaudeCodeWaits = false
        claudeProcess = ClaudeProcessState(settings: settings, readsBack: ClaudeLaunch.readsBack(version: setup.cliVersion))
        router.resetImageCount()
        conversationNotes.reset()
    }

    /// A newly started Claude Code remembers nothing of the rows already on
    /// screen. When the request being sent is its first, a divider shows that.
    private func markConversationBoundary() {
        defer { conversationEpoch = sessionEpoch }
        guard conversationEpoch != sessionEpoch, let requestRowID,
              let index = items.firstIndex(where: { $0.id == requestRowID }),
              // What was done instantly was no conversation with Claude.
              items[..<index].contains(where: { !$0.isInstant }) else { return }
        if case .divider = items[index - 1].kind { return }
        items.insert(TranscriptItem(kind: .divider("New conversation"), toolUseID: nil), at: index)
    }

    /// Starts Claude Code ahead of the next request, so that request does not wait for it.
    /// One is kept ready whenever Wingsuit is, the chat open or not.
    func prewarmIfUseful() {
        guard isStarted, !isShutDown, phase == .idle, setup.isReady, bridge != nil,
              !session.isAlive, !prewarmFailed else { return }
        let pending = sessionWork
        Task {
            await pending?.value
            guard !self.isShutDown, self.phase == .idle, self.setup.isReady, !self.session.isAlive,
                  !self.prewarmFailed else { return }
            do {
                try self.ensureSession()
                self.lastActivity = Date()
                self.warmUpModelSwitches()
            } catch {
                self.prewarmFailed = true
                Log.write("Could not start Claude Code ahead of time: \(error)")
            }
        }
    }

    /// Ends the Claude Code process. The next request starts a new one.
    private func endSession() {
        answerMode = nil    // which knows nothing of what the last one asked
        let pending = sessionWork
        sessionWork = Task {
            await pending?.value
            await self.session.stop()
            self.prewarmFailed = false
        }
    }

    // MARK: What Claude says back

    private func handle(_ event: ClaudeEvent) {
        if noteForAdditions(event) { textsBeforeReading = turnTexts.count }
        noteForReports(event)
        switch event {
        case .sessionStarted(_, let model, let bridgeConnected, let tools):
            if !model.isEmpty, resolvedModel != model { resolvedModel = model }
            if phase != .idle { modelReportedForHistory() }
            let expected = session.options?.webLookups == true ? [WebLookup.toolName] : []
            let others = tools.filter { !$0.hasPrefix(ToolCatalog.qualifiedPrefix) && !expected.contains($0) }
            if !others.isEmpty {
                Log.write("Claude Code also offers tools that are not Wingsuit's: \(others.joined(separator: ", "))")
            }
            if bridgeConnected == false {
                Log.write("Claude Code reports that Wingsuit's tools did not connect")
                // Without them Claude can neither see nor do anything, only talk about it.
                guard phase == .working, turnWasSent else { return }
                finishTurn(problem: "Claude Code couldn’t reach Wingsuit’s tools. Try again.")
                restartForNewSettings()
            }

        case .modelsListed(let models):
            guard models != listedModels else { return }
            let former = listedModels
            listedModels = models
            if let data = try? JSONEncoder().encode(models) { defaults.set(data, forKey: Keys.listedModels) }
            noteNewModels(before: former)

        case .introduced(let capabilities):
            claudeIntroducedItself(capabilities)

        case .planLimit(let news):
            planLimitChanged(news)

        case .assistantText(let text, _):
            guard phase == .working else { return }
            let (said, mark) = StepMark.removed(from: text)
            let shown = withoutMarkdownSources(takingFolderWish(from: said), attachments: turnAttachments)
            if let mark {
                turnMarkedStep = true
                turnStepMark = StepMark.latest(turnStepMark, mark)
                if stepShownAt == nil, turnMode == .guide { stepAppeared(on: router.displayID) }
            }
            guard !shown.isEmpty else { return }
            append(.assistant(shown))
            turnTexts.append(shown)
            turnSawReply = true
            statusLine = status("Thinking…")

        case .toolUse(let id, let name, let input, let messageID):
            // Also while Claude is being stopped: the conversation goes on with the next request.
            if name == WebLookup.toolName { claudeProcess?.hasSearchedTheWeb = true }
            guard phase == .working else { return }
            // Searching the web does nothing on the Mac.
            if name != WebLookup.toolName { turnSawAction = true }
            let tool = ToolName(qualifiedName: name)
            // What Claude remembers gets a quiet line of its own, once it has been saved.
            if tool?.keepsMemory == true { return }
            // Asking for permission has a card of its own, and a row once it is answered.
            if tool == .requestApproval {
                questionMessageID = messageID
                return
            }
            if tool?.operatesComputer == true {
                router.noteAction(id, sentWithQuestion: messageID != nil && messageID == questionMessageID)
                // This one asks the user as well. Whatever comes with it was decided without the answer.
                if tool == .bringToFront { questionMessageID = messageID }
            }
            if let tool, tool.managesHelpers { return helpersCalled(tool, id: id, name: name, input: input) }
            let description = ActionDescriber.describe(toolName: name, input: input)
            append(.action(title: description.title, symbol: description.symbol, state: .running), toolUseID: id)
            showFileChange(ofCall: id)    // made already, before it was announced
            history.actionStarted(id: id, toolName: name, input: input)
            statusLine = status(ActionLabel.status(toolName: name, input: input))

        case .toolResult(let toolUseID, let isError):
            // That a helper has begun is no end of anything: see `helperEnded`.
            if helperCenter.isAtWork(useID: toolUseID) { return showStatus(status("Thinking…")) }
            // What Stop cut short, or the user did not allow, did not fail. Nor did
            // what ended part-way, but it was not done either.
            let state: TranscriptItem.ActionState = router.didRefuse(toolUseID) || router.didEndEarly(toolUseID) ? .stopped
                : !isError ? .done : phase == .stopping ? .stopped : .failed
            setActionState(state, toolUseID: toolUseID)
            rewordFileChangeInHistory(ofCall: toolUseID)
            if let app = router.wentOnInFront[toolUseID] { history.actionReworded(id: toolUseID, text: HistoryWording.workedInFront(app)) }
            // A list of actions: each of them, as far as it got.
            history.actionEnded(id: toolUseID, state: state, progress: router.listProgress[toolUseID])
            if phase == .working, approval == nil { statusLine = status("Thinking…") }

        case .messageTaken:
            break    // see `noteForAdditions`

        case .retrying(let attempt, _, let reason):
            guard phase == .working else { return }
            Log.write("Claude Code is trying again (\(reason), attempt \(attempt))")
            switch reason {
            case .offline: statusLine = "No connection. Trying again…"
            case .busy: statusLine = "Claude is busy. Trying again…"
            case .limit, .other: statusLine = "Trying again…"
            }

        case .tidying(let isTidying):
            // Afterwards the conversation holds a summary instead of all its screenshots,
            // which may leave out what Claude remembers, so the next message tells it again.
            if isTidying {
                router.resetImageCount(isNewConversation: false)
                conversationNotes.reset()
            }
            if phase == .working { statusLine = isTidying ? "Tidying up a long conversation…" : status("Thinking…") }

        case .turnFinished(let result):
            guard phase != .idle, turnWasSent, !router.talk.additions.isOfEarlierRequest(answered: result.answered) else { return }
            awaitsAnotherTurn = false
            let after = router.talk.additions.turnEnded(answered: result.answered, namesAll: result.namesAllAnswered,
                                                        stillQueued: result.stillQueued, failed: result.isError)
            if phase == .stopping {
                finishTurn(stopped: true)
            } else if result.isError {
                // What Claude has not read goes back into the text field, and must not start a turn of its own any more.
                if case .anotherTurn = after { withdrawAdditions() }
                turnFailed(ClaudeFailure.classify(result.text, terminalReason: result.terminalReason, limitResets: planLimitResets))
            } else {
                let (said, mark) = StepMark.removed(from: result.text.trimmed)
                let closing = withoutMarkdownSources(takingFolderWish(from: said), attachments: turnAttachments)
                if let mark {
                    turnMarkedStep = true
                    turnStepMark = StepMark.latest(turnStepMark, mark)
                }
                if turnTexts.count == textsBeforeTurn, !closing.isEmpty {
                    append(.assistant(closing))
                    turnTexts.append(closing)
                    turnSawReply = true
                }
                noteModelWorks()
                setup.noteSignInWorks()
                prewarmFailed = false    // Claude Code works: it may be kept ready again
                guard after == .isOver else {
                    // The user has added something that Claude hasn't read: another turn answers it.
                    textsBeforeTurn = turnTexts.count
                    return goOn(after)
                }
                // After a no there is nothing to go on with: Claude has heard what helpers did along with it.
                if helperCenter.hasSomethingToTell, !router.wasRefused { return goOnOnceHelpersAreDone() }
                finishTurn()
                retireIfFull()
            }

        case .permissionRequest, .unsupportedRequest:
            break    // answered by the session itself
        }
    }

    private func handleExit(_ exit: ClaudeSession.Exit) {
        resolvedModel = nil
        claudeEndedAt = Date()
        if phase == .idle { answerMode = nil }    // nobody knows any more what it had asked
        // A new one is started shortly, unless that would go on in a loop.
        if !exit.wasRequested { claudeEndedUnexpectedly(exit) }
        defer { if !session.isAlive { claudeProcess = nil } }
        // The request was waiting for this one, to start up or to take a new model, say.
        let requestWaited = turnBoundEpoch == sessionEpoch && !turnWasSent && !exit.wasRequested
        if turnBoundEpoch == sessionEpoch { turnBoundEpoch = nil }

        // An exit only concerns the current request if that request had reached Claude
        // Code, or was about to: then what went wrong would have happened to it as well.
        guard phase != .idle, turnWasSent || requestWaited else {
            if !exit.wasRequested, ClaudeFailure.classify(exit.errorOutput).kind == .signedOut {
                setup.noteSignInRejected()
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
            // Auto has a model of its own to give up, rather than the user's choice.
            if let refusal = autoModelRefused() {
                message = refusal
                break
            }
            // Go back to the model that worked before, rather than leave the user stuck.
            let fallback = defaults.string(forKey: Keys.lastGoodModel) ?? ModelCatalog.defaultID
            if fallback != modelID {
                let id = modelID
                var refused = ModelCatalog.title(for: id, listed: listedModels)
                changeModel(to: fallback)
                // “opus[1m]”, with a larger memory, goes by the same title as the one without it.
                if refused == modelTitle { refused = id }
                message = "Claude can’t use \(refused). It may not exist, or your plan may not include it. You’re back on \(modelTitle)."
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
        // Auto's models change from request to request; the header says which answered.
        guard let resolvedModel, modelID != ModelCatalog.autoID else { return }
        var exact = defaults.dictionary(forKey: Keys.exactModels) as? [String: String] ?? [:]
        guard exact[modelID] != resolvedModel else { return }
        exact[modelID] = resolvedModel
        defaults.set(exact, forKey: Keys.exactModels)
    }

    /// Closes out the current request, however it ended. `note` says why a request
    /// came to nothing, without anything having gone wrong.
    func finishTurn(stopped: Bool = false, problem: String? = nil, note: String? = nil) {
        guard phase != .idle else { return }
        helperCenter.requestIsOver()
        let wasAsking = approval != nil
        // What the user added and Claude has not read goes back into the text field, unless they stopped Claude themselves.
        var unread = stopped && stopNote == Self.plainStopNote ? [] : router.talk.additions.unanswered
        // What they are saying was about this. It waits there too then, rather than go on its own.
        let wasSayingMore = (problem != nil || !unread.isEmpty) && keepWhatIsBeingSaid()

        for index in items.indices {
            if case .action(let title, let symbol, .running) = items[index].kind {
                items[index].kind = .action(title: title, symbol: symbol, state: stopped || problem != nil ? .stopped : .done)
            }
        }
        if stopped { append(.note(stopNote)) }
        if let problem { append(.problem(problem)) }
        if let note { append(.note(note)) }
        let wish = !stopped && problem == nil && note == nil ? turnFolderWish : nil
        if let wish {
            append(.chooseFolder(wish))
            updateFolderWishes()    // the user may have added it in Settings meanwhile
        }

        resolveApproval(.cancelled)
        router.endTurn()
        files.requestEnded()
        conversationNotes.requestEnded(finished: !stopped && problem == nil)
        overlay.setControlGlow(false)
        // The user was at work in another app to the end: a chat they have closed doesn't come back over that.
        let staysClosed = turnInBackground || leavesScreenToUser
        leavesScreenToUser = false
        needsScreen = false
        panel?.allowKeyboard()
        awaitsAnotherTurn = false
        isBetweenTurns = false
        reportsMessageID = nil
        phase = .idle
        updateToolsOnOffer()    // for helpers may have been kept for this request only
        typesWhileWorking = false    // the chat keeps the keyboard, if the user is typing there
        statusLine = ""
        lastActivity = Date()
        turnEndedAt = SpeechController.clock()
        instant.lastDone.forget()    // “undo that” is about what Claude did, or comes after it

        // The answer is in the bar, so bring it back if it was closed in the meantime.
        // After a request made with the bar closed, it comes only if something needs
        // the user, or with an answer that is all there is to see (“Just answer”).
        // Otherwise the menu bar icon tells of the reply.
        // A question at the end of a reply waits for the user too, unless it is part of a step they are shown.
        let asksUser = !stopped && problem == nil && note == nil && !(turnMode == .guide && (overlay.hasHighlights || turnMarkedStep))
            && DoneNotice.question(in: turnTexts.last ?? "") != nil
        if let panel, !panel.isVisible {
            let needsUser = problem != nil || note != nil || wish != nil || (stopped && stopNote != Self.plainStopNote) || !unread.isEmpty
            let showsAnswer = turnSawReply && !stopped && turnMode.onlyAnswers
            if !staysClosed || needsUser || showsAnswer || asksUser {
                panel.show(focus: false)
            } else if turnSawReply {
                replyWaiting = true
            }
        } else if panel?.isKey == true {
            panel?.focusComposer()    // the user had opened it while Claude worked in the background, and goes on in it
        }
        let outcome: RequestOutcome = if let problem { .failed(problem) }
            else if stopped { stopNote == Self.plainStopNote ? .stopped : .didNotFinish(stopNote) }
            else if let note { .didNotFinish(note) }    // it came to nothing, as the note says
            else { .done }
        var isNextStep = false
        if case .nextStep = turnRequest { isNextStep = true }
        // In "Show me how", a step on the screen waits for the user: the task isn't done yet. One they
        // did already, while Claude was finishing, is followed by the next step by itself, as a next step is.
        let followsOn = guidedTaskGoesOn && circleWasClickedDuringTurn
        let showsStep = outcome.isDone && turnMode == .guide && (overlay.hasHighlights || turnMarkedStep)

        if problem != nil || stopped {
            switch turnRequest {
            case .words(let words), .folderChosen(_, let words):
                // Nothing came of it, because it failed or was stopped first: put the words back, ready to be
                // sent again, and what went with them. Words Wingsuit made up, for attachments sent on their
                // own or for a button, are not the user's. Either way they go again in the mode they went in,
                // which may not be the one chosen, as for a saved request or Do Again.
                let cameToNothing = !turnSawReply && !turnSawAction
                // All the user added to it since belongs with it, and so does what they were just saying or typing.
                let added = cameToNothing ? router.talk.additions.all : []
                let since = draft
                let hasMore = !added.isEmpty || wasSayingMore || (draftIsForTurn && !since.trimmed.isEmpty)
                if cameToNothing, hasMore { draft = "" }
                if cameToNothing, draft.isEmpty {
                    if words.areTheUsers {
                        putInTextField(words, mode: turnMode)
                    } else if words.quickAction == nil, !turnAttachments.isEmpty {
                        putInTextField(nil, mode: turnMode)
                    }
                    if hasMore { draft = Self.lines([draft] + Self.usersWords(added) + [since]) }
                    for one in added where one.areTheUsersWords { noteSpoken(one.text, one.spoken) }
                }
                if cameToNothing {
                    unread = []
                    tray.putBack(turnAttachments + added.flatMap(\.attachments))
                    // Sent again, Claude is told what of it was done already.
                    for done in added.compactMap(\.alreadyDone) { instant.notes.add(done) }
                }
            case .nextStep(let how):
                guard problem != nil else { break }
                // Going back came to nothing: the step that was on show is there again, as it was.
                if how == .pressedBack { showStepLeftForBack() }
                stepIsWaiting = true
            }
        } else if turnMode == .guide, !stopped {
            // Which step this is: the number Claude gave it, or one counted on from the last.
            let showedStep = circleWasClickedDuringTurn || overlay.hasHighlights || turnMarkedStep
            stepProgress = showedStep ? StepProgress.after(stepProgress, mark: turnStepMark, move: turnStepMove) : nil
            if circleWasClickedDuringTurn {
                planFollowUp(.clicked)
            } else if overlay.hasHighlights || turnMarkedStep {
                let circles = overlay.model.highlights
                // Not what Claude said before it read what the user added: that can have changed the step.
                let latest = turnTexts.dropFirst(textsBeforeReading)
                waitingStep = WatchedStep(instructions: (latest.isEmpty ? turnTexts[...] : latest).joined(separator: "\n"),
                                          labels: circles.map(\.label), spots: circles.map(\.point),
                                          displayID: circles.isEmpty ? router.displayID : overlay.displayID)
                stepIsWaiting = true
            }
        }
        circleWasClickedDuringTurn = false
        turnAttachments = []
        stepLeftForBack = nil
        putBack(unread)
        claudeAskedAt = outcome.isDone && DoneNotice.question(in: turnTexts.last ?? "") != nil ? Date() : nil
        claudesQuestion = ModelTalk.questions(in: turnTexts.last ?? "")
        if asksUser, turnMode != mode { answerMode = turnMode }
        // What Claude asked before a request that came by itself can still be answered, unless it has asked something else since.
        if let left = questionLeft, claudeAskedAt == nil, wish == nil, conversationEpoch == left.conversation, !stepGiverIsGone {
            (claudeAskedAt, claudesQuestion, placeSaid, answerMode, turnRequest, exchangeLeft) = (left.askedAt, left.question, left.place, left.mode, left.request, left.exchange)
        }
        questionLeft = nil

        // One sound at a time: listening on after the reply has a sound of its own, which says it
        // is the user's turn; otherwise the done sound plays, if it is on, and a notification that
        // says it is done then comes without a sound of its own.
        // While the user is talking to Wingsuit there is none at all.
        let listensOn = listensOnAfterReply(stopped: stopped, problem: problem, wasAsking: wasAsking)
        let isTalking = voiceState != .off
        let sounds = EndOfRequestSounds.at(outcome, doneSoundIsOn: playsDoneSound,
                                           listensOnWithSound: isTalking || (listensOn && playsListeningSounds))
        // Listening on may yet not get to play its sound: then what it held back plays after all.
        let withoutListeningOn = EndOfRequestSounds.at(outcome, doneSoundIsOn: playsDoneSound, listensOnWithSound: false)
        endSoundsHeldBack = isTalking || sounds == withoutListeningOn ? nil : withoutListeningOn
        if sounds.doneSound { playDoneSound() }
        requestEnded(outcome, reply: turnTexts.last ?? "", isNextStep: isNextStep || followsOn, showsStep: showsStep, sounds: sounds,
                     holdsNoticeBack: endSoundsHeldBack != nil)
        // After a reply to something the user said, Wingsuit listens a few seconds more, so they can just keep talking.
        if listensOn { startVoice(from: .followUp) }
        // It could not start after all.
        if voiceState == .off { releaseEndSounds(listeningOnSounded: false) }
        planUsageAfterRequest(outcome)
        teachAfterTurnIfAsked(isDone: outcome.isDone)
        switchToNextModel()
    }

    // MARK: Stop

    func stop() {
        stop(note: Self.plainStopNote)
    }

    /// The Mac is locked, asleep or in someone else's hands. Whatever Claude
    /// was doing ends, and nothing listens to the room any more.
    private func userIsAway(_ absence: Absence) {
        cancelVoice()
        instant.cancel()
        stop(note: absence.note)
        teaching.userWentAway(absence)
        updateWakeListening()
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
        cancelVoice()    // whatever is being said was for what stops now
        instant.cancel()
        stopNote = note
        phase = .stopping
        statusLine = "Stopping…"
        router.cancelTurn()
        helperCenter.stopAll(.byUser)
        resolveApproval(.cancelled)

        // Nothing had reached Claude yet, or its turn is over and only helpers were at work: there is none to interrupt.
        guard turnWasSent, !isBetweenTurns else {
            finishTurn(stopped: true)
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

    /// Whether the user goes on in another app while Claude works, or Claude has the screen, which the glow says.
    func leaveScreenToUser(_ leave: Bool) {
        guard phase == .working else { return }
        // From here on, Claude's keys go to whatever has the keyboard. Somebody who is writing to it in the chat keeps that:
        // what Claude does next waits for them, as whenever it has the screen.
        if !leave, leavesScreenToUser, !(typesWhileWorking && router.talk.isTyping) { stopTypingWhileWorking() }
        if leavesScreenToUser != leave { leavesScreenToUser = leave }
        overlay.setControlGlow(!leave && turnMode.mayOperate)
    }

    // MARK: Approvals

    private func askForApproval(_ action: String, files: FilePreview? = nil) async -> ApprovalAnswer {
        guard phase == .working else { return .cancelled }
        resolveApproval(.cancelled)

        let request = ApprovalRequest(action: action, files: files)
        approvalCanBeAllowed = false
        approval = request
        statusLine = "Waiting for your OK…"
        chatOpenedForQuestion = leavesScreenToUser && panel?.isVisible == false
        panel?.show(focus: false)
        // A notification about it, if one is posted, comes without a sound of its own then.
        if playsApprovalSound { playAlertSound(.approval) }
        approvalAppeared()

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
            Log.write("Ignored a click on \(allowed ? "Allow" : "Don’t Allow") that Wingsuit made itself")
            return
        }
        if allowed, !approvalCanBeAllowed { return }
        resolveApproval(allowed ? .allowed : .denied)
    }

    func resolveApproval(_ answer: ApprovalAnswer) {
        guard approval != nil || approvalContinuation != nil else { return }
        instant.lastDone.forget()    // “undo that” is about what they allowed, if anything
        if let approval, answer != .cancelled {
            append(.approval(action: approval.action, answer: answer))
            history.approvalAnswered(answer)
        }
        approval = nil
        approvalCanBeAllowed = false
        // Also if they had clicked in the text field before: what they allowed is done now.
        if answer == .allowed { router.talk.typingEnded() }
        notifier.approvalEnded()
        let continuation = approvalContinuation
        approvalContinuation = nil
        continuation?.resume(returning: answer)
        if phase == .working { statusLine = status("Thinking…") }
        // It goes again once that is answered, unless the user has begun to use it.
        if chatOpenedForQuestion, phase == .working, [.allowed, .denied].contains(answer), panel?.isKey == false { panel?.hide() }
        chatOpenedForQuestion = false
    }

    /// What the chat says Claude is doing now. A question on screen says its own.
    func showStatus(_ line: String) {
        if phase == .working, approval == nil { statusLine = line }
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
        stepLeftForBack = nil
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

    /// The "Back" button: Claude shows the step before the one on show again.
    /// The step on show is no longer watched; the one Claude shows next is.
    func goBackAStep() {
        guard offersBack else { return }
        stepLeftForBack = (overlay.model.highlights, overlay.displayID, waitingStep)
        clearCircles()
        planFollowUp(.pressedBack)
    }

    /// Going back a step came to nothing, or was set aside: the step that was on show when Back
    /// was pressed is shown again, with its circles, and watched as before.
    private func showStepLeftForBack() {
        guard let left = stepLeftForBack else { return }
        stepLeftForBack = nil
        if !left.circles.isEmpty, !overlay.hasHighlights {
            overlay.use(left.display)
            overlay.showHighlights(left.circles)
            circlesChanged()
        }
        if waitingStep == nil { waitingStep = left.watched }
    }

    /// How the step of the request in progress follows on from the one before.
    private var turnStepMove: StepMove {
        if case .nextStep(let how) = turnRequest { return StepMove(how) }
        return .start
    }

    /// Asks Claude what comes next, now that the user has done a step.
    private func planFollowUp(_ how: StepDone) {
        stepIsWaiting = false
        guard guidedTaskGoesOn else { return }    // the user has switched to another mode
        guard guideFollowUps < Self.maximumGuideFollowUps else {
            append(.note("That’s a lot of steps. Ask again to keep going."))
            return
        }
        guideFollowUps += 1
        followUpSerial += 1
        followUpIsPlanned = true
        let serial = followUpSerial
        Task {
            if how == .clicked { await snooze(0.9) }    // let the click take effect on screen first
            guard self.followUpSerial == serial else { return }
            self.followUpIsPlanned = false
            guard self.phase == .idle, self.guidedTaskGoesOn else { return }
            guard self.voiceState == .off else {
                // The user has started to talk. Should nothing come of that, the step is still there,
                // and after Back, the one that was on show, circles and all.
                self.guideFollowUps -= 1
                if how == .pressedBack { self.showStepLeftForBack() }
                self.stepIsWaiting = true
                return
            }
            // Not a Claude Code started after the one that gave the step, such as the one kept
            // ready after that one ended: it would not know what the user is trying to do.
            guard !self.stepGiverIsGone else {
                self.append(.note(Self.forgottenTaskNote))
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
        stepChecker.chosenModel = { [weak self] in self?.concreteModel ?? AutoModels.fallback.full }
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
        guard advancesStepsByItself, guidedTaskGoesOn, !stepWatcher.isWatching else { return }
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

    /// Another app has come to the front, or another Space: Wingsuit's windows go above an app that fills the
    /// screen, and back to their usual place once it no longer does.
    private func windowsStayInSight() {
        if panel?.isVisible == true { panel?.stayInSight() }
        // One left open in another Space stays as it is there.
        for window in NSApp.windows where window.isVisible && window.isOnActiveSpace && (window is SettingsWindow || window is HistoryWindow) {
            window.staysInSight(on: window.screen)
        }
    }

    /// A display was added, removed or changed.
    func displaysChanged() {
        // Circles that no longer point at the right place are gone; the step they showed can go on.
        if overlay.screenParametersChanged() { circlesChanged() }
        panel?.displaysChanged()
        teaching.panel?.displaysChanged()
        if overlay.hasHighlights { panel?.avoid(overlay.highlightAreas()) }
    }

    // MARK: Voice

    /// The microphone button: starts listening, or sends what was heard so far.
    func toggleVoice() {
        if voiceState == .off {
            startVoice(from: .microphoneButton)
        } else {
            finishListening()
        }
    }

    /// The user ends listening, and what was heard goes.
    private func finishListening(cutShort: Bool = false) {
        userEndsListening = true
        voiceInput.finish(cutShort: cutShort)
    }

    /// Listening is over, with words to send or without.
    private func noteEnd(withWords: Bool) {
        if !withWords || userEndsListening || !voiceSource.sendsWithShortcut {
            endedByItselfAt = nil
        } else if endedByItselfAt == nil {
            endedByItselfAt = SpeechController.clock()
        }
    }

    /// "Talk to Wingsuit" in the menu bar menu: listens as a single press of the shortcut does.
    func talkFromMenu() {
        guard voiceState == .off else { return }
        startingPressAt = nil
        startVoice(from: .pressOnce)
    }

    /// Stops listening. The text field goes back to what it was before.
    func cancelVoice() {
        guard voiceState != .off else { return }
        startingPressAt = nil    // a press after this starts afresh
        endedByItselfAt = nil
        voiceInput.cancel()
        endVoice()
        draft = draftBeforeVoice
    }

    func startVoice(from source: VoiceSource) {
        guard !teachingIsInTheWay() else { return }
        if setup.isReady { showsSetupOnRequest = false }    // "You’re all set" makes way
        // Talking with the bar closed leaves it closed; the menu bar icon and the dot at the top of
        // the screen show that Wingsuit listens. If something is missing, the bar says so.
        setup.refreshPermissions()
        let inBackground = source.isFromAnywhere && (!opensBarWhileTalking || source == .followUp) && panel?.isVisible != true
            && (phase == .working || (phase == .idle && setup.isReady))
        if source == .followUp {
            // Listening on after a reply never opens the bar: nobody asked for it.
            guard inBackground || panel?.isVisible == true else { return }
        } else if !inBackground {
            showPanel(focus: false)
        }
        // While Claude works, what is said adds to that, or stops it: see AppState+Talking.swift.
        guard phase != .stopping, voiceState == .off, !showsChecklist else { return }
        if phase == .working, setup.voice == .notAsked {
            // The first time, macOS asks about the microphone, in front of whatever Claude is doing.
            showPanel(focus: false)
            setHint(Hint(text: Self.voiceLaterHint), seconds: 10)
            return
        }
        setHint(nil)
        // With an input method, the last character may still be being put together: it belongs to what was typed.
        if router.input.usesInputMethod { panel?.finishComposing() }
        voiceBeganWhileWorking = phase == .working
        questionWhenVoiceStarted = approvalCanBeAllowed ? approval?.id : nil
        draftBeforeVoice = draft
        voiceInBackground = inBackground
        // “Hey Wingsuit” never sends what was typed: it stays in the text field for later, also with the chat open.
        voiceKeepsDraftAside = inBackground || (source == .wakeWord && wakeWhileTyping != .listens)
        voiceSource = source
        voiceSerial += 1
        voiceStartedAt = SpeechController.clock()
        userEndsListening = false
        endedByItselfAt = nil
        startSoundPlayed = false
        voiceState = .starting
        // Claude starts nothing more from now on, not only once the microphone is on: the user is talking by then.
        if phase == .working { router.talk.listeningBegan() }
        updateWakeListening()    // one microphone at a time: “Hey Wingsuit” waits, unless that is what this is
        let timings: ListeningTimings?
        switch source {
        case .microphoneButton: timings = .microphoneButton
        case .holdingShortcut: timings = nil    // until the shortcut is let go
        case .pressOnce, .wakeWord: timings = pressOnceTimings
        case .followUp: timings = pressOnceTimings.forFollowUp
        }
        // After “Hey Wingsuit”, the listener goes on with what it hears; see `wakePhraseHeard`.
        if source != .wakeWord {
            speech.start(language: voiceLanguage, timings: timings)
            speech.countsOnlySomebodyNear = source == .followUp    // nobody asked for that: a television doesn't count
            speech.voiceBefore = source == .followUp ? voiceHeardLast : nil
        }
        if inBackground { prewarmIfUseful() }
    }

    private func endVoice() {
        voiceState = .off
        voiceLevel = 0
        if !hotKeyIsDown { pushToTalkActive = false }
        stopTimer?.cancel()
        stopHeardAt = nil
        router.talk.listeningEnded()
        questionWhenVoiceStarted = nil
        voiceInBackground = false
        voiceKeepsDraftAside = false
        voiceSerial += 1
        startSoundPlayed = false
        startSoundIsHeld = false
        // Listening on after a reply ended before its start sound: what it held back plays instead.
        releaseEndSounds(listeningOnSounded: false)
        updateWakeListening()
    }

    /// The microphone is on: the start sound says so. After a single press of the shortcut it waits
    /// until a second press could no longer make that a double press, which makes no sound at all.
    private func listeningStarted() {
        // Asked to stop before the microphone was even on: no sounds for that.
        guard !voiceInput.finishesAsSoonAsStarted else { return }
        var wait = 0.0
        if voiceSource == .pressOnce, let pressedAt = startingPressAt {
            wait = pressedAt + doublePressInterval - SpeechController.clock()
        } else if voiceSource == .wakeWord, phase == .working {
            wait = 0.3    // “Hey Wingsuit, stop”, said in one breath, makes the stop sound only
        } else if voiceSource == .wakeWord, !startSoundPlayed, mayBecomeCommand() {
            // So does “Hey Wingsuit, volume up”. The listener knows in a moment whether that is all.
            let serial = voiceSerial
            startSoundIsHeld = wakeListener.holdStartSound { [weak self] in
                guard let self, self.voiceSerial == serial else { return }
                self.startSoundIsHeld = false
                self.playStartSound()
            }
            if startSoundIsHeld { return }
        }
        guard wait > 0 else { return playStartSound() }
        let serial = voiceSerial
        Task {
            await snooze(wait)
            guard self.voiceSerial == serial, self.voiceState == .listening, self.stopHeardAt == nil else { return }
            self.playStartSound()
        }
    }

    private func playStartSound() {
        guard !startSoundPlayed else { return }
        // Switched off meanwhile: what listening on after a reply held back for its sound plays instead.
        guard playsListeningSounds else { return releaseEndSounds(listeningOnSounded: false) }
        startSoundPlayed = true
        // The microphone hears the sound as well. That is not the user talking.
        voiceInput.ignoreSound(for: ListeningSound.start.length)
        playListeningSound(.start)
        releaseEndSounds(listeningOnSounded: true)
    }

    /// Listening on after a reply has played its start sound, which tells the user it is their turn; or it never will.
    /// What the end of the request held back for that sound goes now: the notification about it quietly, or else
    /// with what would have played without listening on, the done sound or the notification's own.
    private func releaseEndSounds(listeningOnSounded: Bool) {
        guard let held = endSoundsHeldBack else { return }
        endSoundsHeldBack = nil
        if listeningOnSounded {
            notifier.postHeldBack(doneSoundPlays: false, quiet: true)
        } else {
            if held.doneSound { playDoneSound() }
            notifier.postHeldBack(doneSoundPlays: held.doneSound, quiet: held.quietNotification)
        }
    }

    /// Whether Wingsuit listens a few seconds more after this reply, so the user can just keep talking: after a
    /// reply to something they said. Not after a request that was stopped or went wrong, nor while Claude waits
    /// for the user: for their OK, or for a step of “Show me how” to be done.
    private func listensOnAfterReply(stopped: Bool, problem: String?, wasAsking: Bool) -> Bool {
        turnWasSpoken && !stopped && problem == nil && !wasAsking && turnSawReply && mayListenOn
    }

    /// The same after an answer Wingsuit had itself, to something the user said.
    func listenOnAfterInstantAnswer() {
        if mayListenOn { startVoice(from: .followUp) }
    }

    /// As far as the last request has no say in it, whether Wingsuit may listen on now.
    private var mayListenOn: Bool {
        keepsListeningAfterReplies
            && !stepIsWaiting && !followUpIsPlanned && phase == .idle && voiceState == .off && voiceProblem == nil
            && !teaching.beginsAfterTurn    // the user is about to show it something
            && setup.voice == .allowed && setup.isReady && presence.absenceNow == nil
            // Something is being written in the chat, and not sent yet: what is heard would be added to it, and sent.
            && (panel?.isVisible != true || (draft.trimmed.isEmpty && panel?.composerField?.isComposing != true))
            // “Hey Wingsuit” was heard while Claude worked, and “stop” may still follow: the listener hears that.
            && !wakeListener.awaitsStopWord
            // As `startVoice` has it: not while the checklist is in the chat's place.
            && !showsChecklist
    }

    /// The mode a request goes in that is being said: with what is typed in the chat, the one the chat shows.
    var modeForWhatIsSaid: AssistMode { voiceKeepsDraftAside ? spokenMode : chatMode }

    /// How long ago Claude last finished a request, in seconds; nil if it never did, or a new conversation has begun since.
    var secondsSinceClaude: Double? { items.contains { !$0.isInstant } ? turnEndedAt.map { SpeechController.clock() + secondsAhead - $0 } : nil }

    /// How long after Claude last finished listening began, in seconds; nil if it has not finished anything yet.
    private var secondsFromTurnToVoice: Double? {
        turnEndedAt.map { voiceStartedAt - $0 }
    }

    /// Whether a request has ended since `time`, on the speech controller's clock.
    func requestEnded(since time: Double) -> Bool {
        turnEndedAt.map { $0 > time } ?? false
    }

    /// Listening stopped, other than by being cancelled. The stop sound goes with a start sound, or stands for both.
    private func playStopSoundIfStarted() {
        guard startSoundPlayed || startSoundIsHeld else { return }
        startSoundPlayed = false
        startSoundIsHeld = false
        if playsListeningSounds { playListeningSound(.stop) }
    }

    private func voiceFinished(_ heard: String, isComplete: Bool) {
        guard voiceState != .off else { return }
        // “Hey Wingsuit” at the start only calls Wingsuit, which was listening already.
        let spoken = spokenRequest(heard, from: voiceSource)
        let question = questionWhenVoiceStarted
        // “Never mind”, or “Hey Wingsuit, stop” said just too late to stop Claude: nothing to ask it. While it works, both
        // still mean something.
        let asksNothing = phase == .idle
            && (WakePhrase.asksNothing(spoken.words, saidWords: spoken.calledWingsuit, secondsAfterTurn: secondsFromTurnToVoice)
                || (voiceBeganWhileWorking && SaidWhileWorking.cameTooLate(spoken.words, answersQuestion: question != nil)))
        // Of those, what Claude was about to go on with by itself is called off, unless they were meant for what it was doing.
        let isLate = voiceBeganWhileWorking
            || (spoken.calledWingsuit && secondsFromTurnToVoice.map { (0..<WakePhrase.stopTooLate).contains($0) } ?? false)
        let text = callsOffWhatComesNext(spoken.words, isLate: isLate) || asksNothing ? "" : spoken.words
        if asksNothing { teaching.beginsAfterTurn = false }    // nor do they want to show it anything any more
        // Begun with the chat closed: only what was said is sent, also if the chat has been opened since. So too
        // after “Hey Wingsuit” with something typed in the chat, which stays there.
        let spokeInBackground = voiceInBackground
        let sendsOnlyWhatWasSaid = voiceKeepsDraftAside
        let inBackground = spokeInBackground && panel?.isVisible != true
        let pressedOnce = voiceSource.endsQuietlyWhenNothingIsSaid
        let listenedOn = voiceSource == .followUp
        // Words were made out, though there is nothing in them for Claude: the user was understood.
        let understood = !heard.trimmed.isEmpty
        // Listening on after a reply may have heard the room rather than the user: nothing is said about it.
        let soundedLikeTalking = voiceInput.heardSpeechLikeSound && !listenedOn && !understood
        noteEnd(withWords: isComplete && !text.isEmpty)
        playStopSoundIfStarted()
        endVoice()
        setup.refreshPermissions()
        guard !text.isEmpty else {
            draft = draftBeforeVoice
            let didNotCatchThat = Hint(text: "Claude didn’t catch that. Try again, or type instead.")
            if pressedOnce || understood {
                // After a single press of the shortcut, saying nothing is the way to change one's mind, and
                // “never mind” is, however listening began: nothing is said about it. Someone who was heard
                // talking, and not understood, is told, with the chat opened for it if need be, as nothing
                // else would show it.
                if soundedLikeTalking {
                    if panel?.isVisible != true { showPanel(focus: false) }
                    setHint(didNotCatchThat)
                    panel?.focusComposer()
                } else if !inBackground, !listenedOn {
                    panel?.focusComposer()
                }
            } else if !inBackground {
                // With the bar closed, the remark would only turn up later, out of place.
                setHint(didNotCatchThat)
                panel?.focusComposer()
            }
            return
        }
        voiceHeardLast = voiceInput.voiceHeard
        if isComplete { learnLoudness() }
        // It may have to wait in the text field. Where that is as it was before, what was said has gone, even if the same words stand there.
        let (typedBefore, spokenBefore) = (draftBeforeVoice, spokenInDraft)
        noteSpoken(text, wordsJustSpoken)
        defer {
            if draft == typedBefore { spokenInDraft = spokenBefore }
            forgetSpokenWords(notIn: draft)
        }
        if phase == .working {
            return finishedTalkingWhileWorking(text, isComplete: isComplete, alone: sendsOnlyWhatWasSaid,
                                               typedBefore: draftBeforeVoice, question: question)
        }
        if listenedOn, !isComplete {
            // Listening on after a reply was cut short, perhaps by the sound of the room: nothing goes to Claude
            // by itself, and nothing takes the keyboard. In the chat, if it is open, what was heard waits to be checked.
            if panel?.isVisible == true {
                draft = Self.joined(draftBeforeVoice, text)
                setHint(Hint(text: Self.missedTheEndHint), seconds: 12)
            } else {
                draft = draftBeforeVoice
            }
            return
        }
        if isComplete, sendsOnlyWhatWasSaid {
            // Only what was said is sent. Anything typed before stays in the text field for later.
            draft = draftBeforeVoice
            sendingInBackground = inBackground
            sendingSpoken = true
            var words = RequestWords(text)
            words.spoken = wordsJustSpoken
            let sent = send(words, mode: spokenMode)
            sendingInBackground = false
            sendingSpoken = false
            if !sent {
                // The bar says why, with the words ready to send again.
                draft = Self.joined(draftBeforeVoice, text)
                showPanel(focus: true)
            }
            return
        }
        draft = Self.joined(draftBeforeVoice, text)
        if isComplete {
            sendingSpoken = true
            submitDraft()
            sendingSpoken = false
        } else {
            // Half a request can mean something else altogether. The user has a look at it first.
            showPanel(focus: true)
            setHint(Hint(text: Self.missedTheEndHint), seconds: 12)
        }
    }

    private func voiceFailed(_ message: String, remedy: Hint.Action?) {
        if remedy == .openDictationSettings {
            // Until it is on, a single press of the shortcut only opens the chat, rather than fail like this again.
            dictationSeemsOff = true
            updateVoiceProblem()
        }
        playStopSoundIfStarted()
        endVoice()
        endedByItselfAt = nil
        draft = draftBeforeVoice
        setup.refreshPermissions()
        // Listening on after a reply was not asked for: it ends without a fuss.
        if voiceSource == .followUp { return }
        // Something needs fixing, so the bar says what, also after talking with it closed.
        if panel?.isVisible != true { showPanel(focus: false) }
        setHint(Hint(text: message, action: remedy), seconds: 9)
        panel?.focusComposer()
    }

    /// The request failed while the user was saying something more: what was made out so far waits in the text field.
    /// Returns false if there was nothing yet.
    private func keepWhatIsBeingSaid() -> Bool {
        guard voiceState != .off else { return false }
        let shown = draft
        let isAlone = voiceKeepsDraftAside
        cancelVoice()
        // Without any words, the text field is as it was before.
        guard shown != draft, !shown.trimmed.isEmpty else { return false }
        noteSpoken(isAlone ? shown : String(shown.dropFirst(shown.hasPrefix(draft) ? draft.count : 0)), SpokenWords())
        draft = isAlone ? Self.joined(draft, shown) : shown
        return true
    }

    /// Spoken words follow whatever had been typed before, on the next line if that ended with a line break.
    static func joined(_ typed: String, _ heard: String) -> String {
        typed.trimmed.isEmpty ? heard : SpokenText.joined(typed.trimmingCharacters(in: .whitespaces), heard, by: " ")
    }

    // MARK: The shortcut: press once to talk; or tap to open, hold to talk

    func hotKeyDown() {
        guard !teachingIsInTheWay() else { return }
        // Pressed to send what has just gone by itself. Letting go does nothing either, as the shortcut doesn't count as held down. With “Press once to
        // talk” off, holding it is how to say something more, and only a tap does nothing.
        if ShortcutPress.comesTooLateToSend(sinceEndedByItself: endedByItselfAt.map { SpeechController.clock() - $0 }, isFinishing: voiceState == .finishing,
                                            within: pressesDoNothingFor) {
            if !pressOnceToTalk { holdToTalkKeyDown(tapDoesNothing: true) }
            return
        }
        if voiceSource == .followUp, voiceState != .off {
            switch PressWhileListeningOn.of(isFinishing: voiceState == .finishing, pressOnceToTalk: pressOnceToTalk) {
            case .goesOnAsPressOnce: return takeOverListeningOn(holding: false)
            case .goesOnWhileHeld: return takeOverListeningOn(holding: true)
            case .asUsual: break    // what was heard goes, as it would have
            }
        }
        // After “Hey Wingsuit”, a request is taken down as after a single press of the shortcut, so a press does what
        // it does then, whatever the switch says: it sends what was heard.
        let duringWakeRequest = voiceSource == .wakeWord && voiceState != .off
        guard ShortcutPress.followsPressOnceRules(pressOnceToTalk: pressOnceToTalk, duringWakeRequest: duringWakeRequest) else {
            return holdToTalkKeyDown()
        }
        let now = SpeechController.clock()
        let press = ShortcutPress.action(sinceStartingPress: startingPressAt.map { now - $0 },
                                         doublePressInterval: doublePressInterval,
                                         isListening: voiceState == .starting || voiceState == .listening,
                                         isFinishing: voiceState == .finishing, isBusy: phase == .stopping)
        startingPressAt = nil
        switch press {
        case .doublePress:
            // Listening stops without a sound, and the press does what a tap does with the switch off.
            cancelVoice()
            hotKeyTapped(putsAway: chatWasInUseAtPress)
        case .finishListening:
            // What was heard goes now. If nothing was, listening stops quietly.
            finishListening()
        case .asWithSwitchOff:
            holdToTalkKeyDown()
        case .startListening:
            startingPressAt = now
            chatWasInUseAtPress = chatIsInUse
            setup.refreshPermissions()
            if voiceProblem != nil {
                // Listening would only fail again. A tap opens the chat, ready to type, and holding the
                // shortcut tries to talk and says why it can't. A double press still opens the chat.
                holdToTalkKeyDown()
            } else if setup.voice == .notAsked, setup.isReady {
                // The first time Wingsuit listens, macOS asks about the microphone and Speech Recognition.
                // Not for the first of two presses, which only open the chat: listening waits until
                // there can be no second press.
                Task {
                    await snooze(max(0, now + self.doublePressInterval - SpeechController.clock()))
                    guard self.startingPressAt == now, self.voiceState == .off, self.pressOnceTalks else { return }
                    self.startVoice(from: .pressOnce)
                }
            } else {
                startVoice(from: .pressOnce)
            }
        }
    }

    /// The shortcut was pressed while Wingsuit listens on after a reply: the user takes over. Listening goes on, with
    /// what was heard so far, as the shortcut makes it go: as after a single press of it; or, `holding` it with
    /// "Press once to talk" off, until it is let go. The microphone is on already, so nothing said from now on is lost.
    private func takeOverListeningOn(holding: Bool) {
        let now = SpeechController.clock()
        Log.write("The shortcut took over listening on after a reply")
        if holding {
            voiceSource = .holdingShortcut
            startingPressAt = nil
            speech.takeOver(timings: nil)
            hotKeyIsDown = true
            pushToTalkActive = true
            hotKeySerial += 1
            let serial = hotKeySerial
            Task {
                // In case the key's release is never reported.
                await snooze(self.longestHold)
                if self.pushToTalkActive, self.hotKeySerial == serial { self.hotKeyUp(tookTooLong: true) }
            }
        } else {
            voiceSource = .pressOnce
            // Another press soon after this one is a double press, which cancels, and opens the chat or puts it away.
            startingPressAt = now
            // As `chatIsInUse` has it, but for the listening going on: the chat open with the keyboard, or the checklist.
            chatWasInUseAtPress = panel.map { $0.isVisible && ($0.isKey || showsChecklist) && phase == .idle } ?? false
            speech.takeOver(timings: pressOnceTimings)
        }
        // As when talking begins with the shortcut, the chat opens if the user wants to see it while they talk. Only what
        // is said goes, all the same: listening on began with it closed.
        if opensBarWhileTalking, panel?.isVisible != true { showPanel(focus: false) }
    }

    /// With "Press once to talk" off: a tap opens the chat, and holding the shortcut down talks. `tapDoesNothing`: a tap was only meant to send
    /// what has gone already.
    private func holdToTalkKeyDown(tapDoesNothing: Bool = false) {
        self.tapDoesNothing = tapDoesNothing
        // Whichever it is, the user has something to say.
        if phase == .working { router.talk.shortcutPressed() }
        hotKeyIsDown = true
        pushToTalkActive = false    // of a press just before, whose last word may still be listened to
        hotKeySerial += 1
        let serial = hotKeySerial
        Task {
            await snooze(0.35)
            guard self.hotKeyIsDown, self.hotKeySerial == serial else { return }
            self.pushToTalkActive = true
            self.startingPressAt = nil    // held down, it is not the first of two presses
            self.startVoice(from: .holdingShortcut)
            // In case the key's release is never reported.
            await snooze(self.longestHold)
            if self.pushToTalkActive, self.hotKeySerial == serial { self.hotKeyUp(tookTooLong: true) }
        }
    }

    func hotKeyUp(tookTooLong: Bool = false) {
        guard hotKeyIsDown else { return }
        hotKeyIsDown = false
        if pushToTalkActive {
            if voiceState != .off { finishListening(cutShort: tookTooLong) }
            // It listens on until the voice is over, for half a second at most. Until then the chat goes on saying “Let go
            // to send”, not what would be true without the shortcut held.
            if voiceState != .listening { pushToTalkActive = false }
        } else if !tapDoesNothing {
            hotKeyTapped()
        }
    }

    /// Opens the chat, ready to type, or puts it away if it is in use. `putsAway` says which, if that was
    /// decided earlier: for a double press, at the first of the two presses.
    private func hotKeyTapped(putsAway: Bool? = nil) {
        guard panel != nil else { return }
        if putsAway ?? chatIsInUse {
            hidePanel()
        } else {
            // With the chat open already, or something written in it, nobody presses it just to see how Claude is doing.
            let onlyLooks = panel?.isVisible != true && draft.trimmed.isEmpty && tray.isEmpty
            showPanel(focus: phase == .idle)
            typeWhileWorking(justOpened: onlyLooks)
        }
    }

    /// The chat is open with the keyboard, or shows the checklist, and nothing is going on. While Claude works: it has the
    /// keyboard, with nothing in it for Claude. Whoever only looked how it is going puts it away again, and Claude goes on.
    private var chatIsInUse: Bool {
        guard let panel else { return false }
        if phase == .working {
            return panel.isVisible && typesWhileWorking && voiceState == .off && approval == nil && draft.trimmed.isEmpty && tray.isEmpty
                && panel.composerField?.isComposing != true
        }
        // The checklist never has the keyboard, so for that it is enough to be there.
        return panel.isVisible && (panel.isKey || showsChecklist) && phase == .idle && voiceState == .off
    }

    func setHotKey(_ choice: HotKeyChoice) {
        guard choice != hotKey || !hotKeyWorks else { return }
        // Two shortcuts can't share their keys: the one for selected text makes way.
        let takesSelectionKeys = choice.hasSameKeys(as: selectionHotKey)
        if takesSelectionKeys { hotKeyCenter.unregister(.selection) }
        hotKey = choice
        defaults.set(choice.id, forKey: Keys.hotKey)
        hotKeyWorks = registersHotKey ? hotKeyCenter.register(choice) : true
        if takesSelectionKeys { useStandardSelectionHotKey() }
    }

    /// While a new shortcut is recorded in Settings, pressing the old one must not open the bar.
    /// Both shortcuts are set aside, so either can be recorded as the other.
    func setHotKeyAside(_ aside: Bool) {
        guard aside != hotKeyIsSetAside else { return }
        hotKeyIsSetAside = aside
        guard registersHotKey else { return }
        if aside {
            hotKeyCenter.unregisterAll()
        } else {
            registerShortcutsAsChosen()
        }
    }

    /// Keys that Claude presses are for the app in front, also those of one of Wingsuit's shortcuts.
    private func hotKeysGiveWay() -> InputController.OwnShortcuts {
        func slots(_ center: HotKeyCenter, _ keyCode: UInt16, _ flags: CGEventFlags) -> [HotKeyCenter.Slot] {
            center.slots(withKey: UInt32(keyCode), NSEvent.ModifierFlags(rawValue: UInt(flags.rawValue)))
        }
        return InputController.OwnShortcuts(
            haveKeys: { [weak hotKeyCenter] keyCode, flags in hotKeyCenter.map { !slots($0, keyCode, flags).isEmpty } ?? false },
            setAside: { [weak self] keys in
                guard let self else { return }
                if let keys { return self.hotKeyCenter.stepAside(slots(self.hotKeyCenter, keys.keyCode, keys.flags)) }
                // Refused, which only another app could have brought about meanwhile: tried once more, and said in Settings.
                if !self.hotKeyCenter.comeBack() { self.registerShortcutsAsChosen() }
            })
    }

    /// Registers the shortcuts as chosen in Settings, those that are not registered already.
    private func registerShortcutsAsChosen() {
        guard registersHotKey, !hotKeyIsSetAside else { return }
        if hotKeyCenter.registered != hotKey { hotKeyWorks = hotKeyCenter.register(hotKey) }
        if let selectionHotKey {
            if hotKeyCenter.registeredChoices[.selection] != selectionHotKey {
                selectionHotKeyWorks = hotKeyCenter.register(selectionHotKey, for: .selection)
            }
        } else {
            hotKeyCenter.unregister(.selection)
            selectionHotKeyWorks = true
        }
    }

    /// Makes a shortcut recorded in Settings the one in use. Returns why it can't
    /// be, in a sentence for the user, or nil once it is in use.
    func useRecordedHotKey(_ choice: HotKeyChoice, systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> String? {
        if let problem = choice.problem(systemShortcuts: systemShortcuts) { return problem }
        if choice.hasSameKeys(as: selectionHotKey) { return "\(choice.title) already asks about selected text. Pick another." }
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
        registerShortcutsAsChosen()
        Log.write("Shortcut changed to \(choice.title)")
        return nil
    }

    /// The shortcut for selected text saved in Settings: nil while it is off. One that can't be
    /// used, or that has become the main shortcut, gives way to the standard one.
    static func savedSelectionHotKey(_ saved: String?, besides main: HotKeyChoice,
                                     systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> HotKeyChoice? {
        if saved == HotKeyChoice.offID { return nil }
        if let choice = HotKeyChoice.choice(id: saved), !choice.hasSameKeys(as: main) { return choice }
        return HotKeyChoice.standardForSelection(besides: main, systemShortcuts: systemShortcuts)
    }

    /// Makes a shortcut recorded in Settings the one that asks about selected text. Returns why
    /// it can't be, in a sentence for the user, or nil once it is in use.
    func useRecordedSelectionHotKey(_ choice: HotKeyChoice,
                                    systemShortcuts: [SystemShortcut] = SystemShortcut.enabled()) -> String? {
        if let problem = choice.problem(systemShortcuts: systemShortcuts) { return problem }
        if choice.hasSameKeys(as: hotKey) { return "\(choice.title) is already Wingsuit’s shortcut. Pick another." }
        if registersHotKey {
            guard hotKeyCenter.register(choice, for: .selection) else {
                // The one in use stays, switched on again unless recording goes on.
                if !hotKeyIsSetAside, let selectionHotKey {
                    selectionHotKeyWorks = hotKeyCenter.register(selectionHotKey, for: .selection)
                }
                return "Another app is using \(choice.title). Pick another."
            }
        }
        selectionHotKey = choice
        defaults.set(choice.id, forKey: Keys.selectionHotKey)
        selectionHotKeyWorks = true
        hotKeyIsSetAside = false
        registerShortcutsAsChosen()
        Log.write("Shortcut for selected text changed to \(choice.title)")
        return nil
    }

    /// Switches the shortcut for selected text off, or back on with the standard keys.
    func setSelectionHotKeyOn(_ on: Bool) {
        guard on != (selectionHotKey != nil) else { return }
        if on {
            useStandardSelectionHotKey()
        } else {
            selectionHotKey = nil
            defaults.set(HotKeyChoice.offID, forKey: Keys.selectionHotKey)
            selectionHotKeyWorks = true
            registerShortcutsAsChosen()
            Log.write("Shortcut for selected text switched off")
        }
    }

    private func useStandardSelectionHotKey() {
        let standard = HotKeyChoice.standardForSelection(besides: hotKey)
        selectionHotKey = standard
        defaults.set(standard.id, forKey: Keys.selectionHotKey)
        if registersHotKey, !hotKeyIsSetAside {
            selectionHotKeyWorks = hotKeyCenter.register(standard, for: .selection)
        } else {
            selectionHotKeyWorks = true
        }
        Log.write("Shortcut for selected text: \(standard.title)")
    }

    func setAccent(_ choice: AccentColor) {
        accent = choice
        overlay.model.accent = choice
        helperCursors.accent = choice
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

    func setPressOnceToTalk(_ on: Bool) {
        pressOnceToTalk = on
        defaults.set(on, forKey: Keys.pressOnceToTalk)
        startingPressAt = nil
    }

    func setPlaysListeningSounds(_ on: Bool) {
        playsListeningSounds = on
        defaults.set(on, forKey: Keys.playsListeningSounds)
    }

    func setSendsSoonerWhenFinished(_ on: Bool) {
        sendsSoonerWhenFinished = on
        defaults.set(on, forKey: Keys.sendsSoonerWhenFinished)
    }

    /// Whether that makes a difference: not in a language other than English and French. For what Settings says of the 3 seconds.
    var maySendSooner: Bool { sendsSoonerWhenFinished && SoundsFinished.knows(voiceLanguage.identifier) }

    /// Whether what was said so far, with what it would be sent with, sounds finished. Nil where it goes by the usual quiet whatever it is: with that
    /// turned off, after the chat's microphone button, while the shortcut is held, and with a question of Claude's on screen, as the words may allow something.
    /// And when Claude has just asked something: “pick up my dry cleaning” may be the first thing for a list, or all of a message, and no request of its own.
    /// So also while it listens on after a reply with nothing to tell the user from a television: nobody asked for that, and it says finished sentences all day.
    private func whetherFinished() -> Bool? {
        guard sendsSoonerWhenFinished, voiceSource.endsQuietlyWhenNothingIsSaid, approval == nil, !claudeAwaitsAnswer,
              voiceSource != .followUp || focusesOnClosestVoice else { return nil }
        return SoundsFinished.isFinished(draft, language: voiceLanguage.identifier)
    }

    /// See `setFocusesOnClosestVoice`.
    func keepFocusOnClosestVoice(_ on: Bool) {
        focusesOnClosestVoice = on
        defaults.set(on, forKey: Keys.focusesOnClosestVoice)
    }

    /// See `setWantedMicrophone`.
    func keepWantedMicrophone(_ wanted: MicrophoneChoice.Wanted) {
        wantedMicrophone = wanted
        defaults.set(wanted.saved, forKey: Keys.wantedMicrophone)
    }

    /// Turning it on asks macOS about the microphone and Speech Recognition if it never has. Should they
    /// be turned off, the switch goes back off, and Settings says what to do.
    func setListensForWakeWord(_ on: Bool) {
        guard on != listensForWakeWord else { return }
        listensForWakeWord = on
        defaults.set(on, forKey: Keys.listensForWakeWord)
        wakeWordSwitched(on)
    }

    func setKeepsListeningAfterReplies(_ on: Bool) {
        keepsListeningAfterReplies = on
        defaults.set(on, forKey: Keys.keepsListeningAfterReplies)
        if !on, voiceSource == .followUp { cancelVoice() }
    }

    /// Keeps `voiceProblem` up to date with the permissions, and with what speech recognition last said.
    private func updateVoiceProblem() {
        let problem: VoiceProblem? = setup.voice == .denied ? .notAllowed : dictationSeemsOff ? .dictationOff : nil
        if problem != voiceProblem { voiceProblem = problem }
    }

    /// What started the listening shown in a snapshot.
    func setVoiceSourceForPreview(_ source: VoiceSource) {
        voiceSource = source
    }

    /// Claude is told with each request. While it works, Wingsuit's own part applies
    /// at once: asking before every action itself, or answering Claude's questions.
    func setAskLevel(_ level: AskLevel) {
        guard level != askLevel else { return }
        askLevel = level
        defaults.set(level.rawValue, forKey: Keys.askLevel)
        Log.write("Ask before acting: \(level.rawValue)")
        if router.isTurnActive { router.changeAskLevel(level) }
        // They want to see each change first from now on, and a helper can't ask.
        if !level.allowsHelpers { helperCenter.stopAll(.asksMoreOften) }
        updateToolsOnOffer()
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

    /// How big the chat is drawn. The bar keeps its middle where it was.
    func setChatSize(_ size: ChatSize) {
        guard size != chatSize else { return }
        chatSize = size
        defaults.set(size.rawValue, forKey: Keys.chatSize)
        panel?.setWidth(chatWidth, keepingCentre: true)
        overlay.cursor.labelScale = size.scale
        helperCursors.labelScale = size.scale
    }

    func setShowsWhatClaudeDoes(_ on: Bool) {
        showsWhatClaudeDoes = on
        overlay.cursor.showsLabel = on
        helperCursors.showsLabel = on
        defaults.set(on, forKey: Keys.showsWhatClaudeDoes)
    }

    func setGlowStyle(_ style: GlowStyle) {
        glowStyle = style
        overlay.model.glowStyle = style
        defaults.set(style.rawValue, forKey: Keys.glowStyle)
    }

    func setGlowsWhileWorking(_ on: Bool) {
        glowsWhileWorking = on
        overlay.allowsControlGlow = on
        defaults.set(on, forKey: Keys.glowsWhileWorking)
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
        if waiting.hasNews { waiting.hasNews = false }
        if panel?.isVisible != true { barLastOpened = Date() }
        wantsFocusWhenReady = focus && showsChecklist
        makeRoomForTeaching()
        panel?.show(focus: focus && phase == .idle && !showsChecklist)
        // While Claude works in the background, the chat may have the keyboard too: none of its keys go there.
        if focus, phase == .working, leavesScreenToUser { typeWhileWorking(justOpened: draft.trimmed.isEmpty && tray.isEmpty) }
        setup.refreshPermissions()
        setupMayHaveChanged()
        if Date().timeIntervalSince(lastClaudeCheck) > 60 { refreshClaudeSoon() }
        prewarmIfUseful()
        showUpdateNoteIfWaiting()
        tellOfNewModelsIfWaiting()
    }

    /// Closing the bar also ends whatever the user was in the middle of in it.
    /// Claude carries on if it is working, and the bar comes back with the answer.
    func hidePanel() {
        cancelVoice()
        if typesWhileWorking { stopTypingWhileWorking() }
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
        instant.notes.clear()
        instant.lastDone.forget()
        claudeAskedAt = nil
        files.forgetChanges()
        replyWaiting = false
        requestRowID = nil
        setHint(nil)
        // Without words waiting in the text field, a request made again waits no more: with its hint
        // gone, nothing would say why the mode switch shows another mode than the one chosen.
        if draft.trimmed.isEmpty { draftMode = nil }
        restartForNewSettings()
    }

    /// Changing the model starts Claude Code again, so the conversation starts over.
    func setModel(_ id: String) {
        guard phase == .idle, ModelCatalog.isPlausibleModelID(id), id != modelID else { return }
        // Chosen again, Auto gives the models Claude turned down another try.
        if id == ModelCatalog.autoID { defaults.removeObject(forKey: ClaudeSettingsKeys.autoRefused) }
        changeModel(to: id)
        restartForNewSettings()
    }

    /// “Switch to Opus”. Unlike a change in the menu, it keeps the conversation: Claude Code goes on with it on the other model, as it does
    /// for Auto. Only one that can't is started again.
    func switchModel(to id: String) {
        guard phase == .idle, ModelCatalog.isPlausibleModelID(id), id != modelID else { return }
        changeModel(to: id)
        Log.write("The user asked for model \(id)")
        if id == ModelCatalog.autoID { retryAutoModels() }
        guard session.isAlive, claudeProcess?.answersControls == true else { return restartForNewSettings() }
        switchRunningClaude()
    }

    /// The model asked for while Claude was at work has its turn.
    private func switchToNextModel() {
        guard let next = nextModel else { return }
        nextModel = nil
        switchModel(to: next.id)
    }

    /// What was said and shown since the user last asked Claude for something: what they asked for and added, what Claude said, did and shows,
    /// and what it asks their OK for.
    var latestExchange: String {
        let rows = items.lastIndex { item in
            if case .user = item.kind { return !item.isInstant && !item.isAddition } else { return false }
        }.map { items[$0...] } ?? []
        let shown = rows.compactMap { item -> String? in
            switch item.kind {
            case .user(let text), .assistant(let text), .action(let text, _, _), .approval(let text, _): return item.isInstant ? nil : text
            default: return nil
            }
        }
        // While a request that has come by itself runs, what Claude asked before it can still be answered.
        let parts = [exchangeLeft, questionLeft?.exchange ?? "", lastWords.text] + router.talk.additions.all.map(\.text) + turnTexts + shown + [approval?.action ?? ""]
        // The newest of a very long one.
        return String(parts.joined(separator: "\n").suffix(20_000))
    }

    /// What Claude has asked, while that waits for its answer; also before a request that has come by itself.
    var openQuestion: String? {
        if let questionLeft { return canBeAnswered(questionLeft.askedAt) ? questionLeft.question : nil }
        return claudeAwaitsAnswer ? claudesQuestion : nil
    }

    /// What Claude has asked in its last reply, also where it doesn't end with that: “Which codec should I use?”, and then a list. Nil if nothing.
    var questionInReply: String? { phase == .idle && !claudesQuestion.isEmpty ? claudesQuestion : nil }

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

    /// Claude Code is given its web search, or not, when it starts: it starts again, so the conversation starts over.
    func setLooksThingsUp(_ on: Bool) {
        guard phase == .idle, on != looksThingsUp else { return }
        looksThingsUp = on
        defaults.set(on, forKey: Keys.looksThingsUp)
        Log.write("Looking things up on the web is \(on ? "on" : "off")")
        restartForNewSettings()
    }

    /// Takes effect with the next request; the conversation carries on.
    func setThinksLessOnQuickRequests(_ on: Bool) {
        guard on != thinksLessOnQuickRequests else { return }
        thinksLessOnQuickRequests = on
        defaults.set(on, forKey: ClaudeSettingsKeys.thinksLess)
    }

    func setDoesSimpleThingsInstantly(_ on: Bool) {
        guard on != doesSimpleThingsInstantly else { return }
        doesSimpleThingsInstantly = on
        defaults.set(on, forKey: Keys.doesSimpleThingsInstantly)
        if !on { instant.cancel() }
        Log.write("Simple things are done \(on ? "instantly" : "by Claude")")
    }

    /// Claude is told with the next request.
    func setWorksInBackground(_ on: Bool) {
        guard on != worksInBackground else { return }
        worksInBackground = on
        defaults.set(on, forKey: Keys.worksInBackground)
        Log.write("Work in the background when possible: \(on ? "on" : "off")")
    }

    /// Holds at once. Helpers at work finish their part.
    func setUsesHelpers(_ on: Bool) {
        guard on != usesHelpers else { return }
        usesHelpers = on
        defaults.set(on, forKey: Keys.usesHelpers)
        Log.write("Helpers for big requests: \(on ? "on" : "off")")
        updateToolsOnOffer()
    }

    /// The helpers at work are these now, or do something else.
    func showHelpers(_ now: [HelperOnShow]) {
        guard helpers != now else { return }
        // Of two that Claude waits for, one is done.
        if !now.isEmpty, statusLine == HelperWording.waiting(helpers.count) { showStatus(HelperWording.waiting(now.count)) }
        helpers = now
    }

    func setVoiceLanguage(_ language: VoiceLanguage) {
        voiceLanguage = language
        defaults.set(language.rawValue, forKey: Keys.voiceLanguage)
        prepareToHear()
        wakeLanguageChanged()
    }

    func restartForNewSettings() {
        endSession()
        let pending = sessionWork
        Task {
            await pending?.value
            self.prewarmIfUseful()
        }
    }

    // MARK: Keeping setup up to date

    private func claudeChanged(mustRestart: Bool) {
        // Signed out, or in again, perhaps with another account: its plan is another one.
        if mustRestart { planUsage.forget() }
        if phase == .idle, session.isAlive {
            // A different Claude Code or a new sign-in: start afresh. A mere update can
            // wait until the conversation is over, unless the Claude Code kept ready has
            // not served one yet: then the next one starts on the new build.
            if mustRestart || items.isEmpty || (claudeProcess?.requests ?? 0) == 0 { restartForNewSettings() }
        } else if !session.isAlive {
            prewarmFailed = false
            prewarmIfUseful()
        } else if !mustRestart {
            newerClaudeCodeWaits = true
        }
    }

    /// Looks at Claude Code again. `askingVersion`: see `SetupChecker.refreshClaude`.
    func refreshClaudeSoon(askingVersion: Bool = false) {
        lastClaudeCheck = Date()
        Task {
            await self.setup.refreshClaude(askingVersion: askingVersion)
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
        // The app in front may have gone into full screen, or out of it, by itself.
        if panelVisible, !SafeMode.isOn { panel?.stayInSight() }
        let watchingSetup = panelVisible && showsChecklist
        if panelVisible, waiting.hasNews { waiting.hasNews = false }    // it came up by itself, with an answer

        if watchingSetup || tick % 20 == 0 {
            let wasReady = setup.isReady
            setup.refreshPermissions()
            setupMayHaveChanged()
            if !wasReady, setup.isReady { prewarmIfUseful() }
        }
        updateWakeListening()
        // While the checklist waits for Claude Code or a sign-in, look again every
        // few seconds, and less often once it seems nobody is busy with it.
        if watchingSetup, !setup.claudeIsSettled {
            let somebodyIsBusyWithIt = setup.terminalTask != nil || !setup.hasCLI
                || Date().timeIntervalSince(barLastOpened) < 180
            if tick % (somebodyIsBusyWithIt ? 3 : 15) == 0 { refreshClaudeSoon() }
        }
        // New Claude models come with a newer Claude Code: one that updates itself looks for one every few
        // hours, and one put in place some other way, such as in Terminal, is noticed too.
        lookForNewerClaudeCodeIfDue()
        if tick % 60 == 40, setup.cliWasReplaced() { refreshClaudeSoon() }
        if newerClaudeCodeWaits, phase == .idle {
            newerClaudeCodeWaits = false
            if session.isAlive, claudeProcess?.requests == 0 { restartForNewSettings() }
        }
        tellOfNewModelsIfWaiting()

        let quietFor = Date().timeIntervalSince(lastActivity)

        // Circles nobody clicked do not stay on the screen for ever.
        let circlesMayStay = (stepIsWaiting ? Self.idleMinutesBeforeFreshStart : Self.minutesBeforeCirclesFade) * 60
        if phase == .idle, overlay.hasHighlights, quietFor > circlesMayStay {
            dismissHighlights()
        }

        // Claude Code is kept ready, so a request never waits for it to start. Once one
        // has ended, a new one follows a moment later: a request on its way starts one anyway.
        if !session.isAlive, Date().timeIntervalSince(claudeEndedAt) >= secondsBeforeStartingAgain {
            prewarmIfUseful()
        }

        // A conversation is over after a long quiet spell, or once it holds a great many
        // screenshots and no guided task needs it. A fresh Claude Code takes the place of
        // the one that held it, ready for the next request, which starts anew.
        if phase == .idle, session.isAlive, voiceState == .off, !followUpIsPlanned,
           (claudeProcess?.requests ?? 0) > 0, quietFor > quietSecondsBeforeFreshConversation {
            Log.write("Quiet for a while; starting a fresh conversation, ready for the next request")
            stepIsWaiting = false
            retireConversation()
        }
        retireIfFull()
    }

    /// A conversation that holds a great many screenshots, and that no guided task needs
    /// any more, is over: a fresh Claude Code takes its place at once, also while the user
    /// is speaking, so that the next request does not wait for one to start.
    private func retireIfFull() {
        guard phase == .idle, session.isAlive, !stepIsWaiting, !followUpIsPlanned, (claudeProcess?.requests ?? 0) > 0,
              router.imagesReturned > Self.screenshotsBeforeFreshStart else { return }
        Log.write("This conversation holds many screenshots; starting a fresh one, ready for the next request")
        retireConversation()
    }

    /// Ends the conversation, and starts the Claude Code for the next one at once.
    private func retireConversation() {
        claudeAskedAt = nil
        // Not once more while this one is on its way out.
        lastActivity = Date()
        router.resetImageCount()
        restartForNewSettings()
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
            self.escapePressedElsewhere(isRepeat: event.isARepeat)
        }
    }

    /// Esc in another app, or in another of Wingsuit's windows than the chat, such as Settings. While Claude leaves the screen
    /// to the user, they are at work there, and it is meant for that: it ends only what they have just begun with Wingsuit
    /// themselves. In the chat it stops Claude, and the chat says so (`escapeStopsClaude`). Returns whether it ended something.
    @discardableResult
    func escapePressedElsewhere(isRepeat: Bool = false) -> Bool {
        guard phase == .working, leavesScreenToUser else { return endWhatIsGoingOn(isRepeat: isRepeat) }
        if voiceState != .off {
            cancelVoice()
        } else if instant.isRunning {
            instant.cancel()
        } else {
            return false
        }
        return true
    }

    /// What Esc does first, wherever it is pressed. Other keys may be down as
    /// well, such as the shortcut that is held to talk.
    /// Returns false if there was nothing to end. `isRepeat`: the key is held down, and comes again by itself.
    @discardableResult
    private func endWhatIsGoingOn(isRepeat: Bool = false) -> Bool {
        if phase == .working {
            stop()    // listening ends with it: Esc always stops Claude, whatever else is going on
        } else if voiceState != .off {
            cancelVoice()
        } else if instant.isRunning {
            instant.cancel()
        } else {
            // The cards that come after watching have an Esc of their own: elsewhere, the key is for something else.
            return teaching.isWatching && (isRepeat || teaching.escapePressed())
        }
        return true
    }

    /// A key pressed in the chat: if it changes the text, the user is typing there. See `WakeWhileTyping`.
    private func noteTypingInChat(_ event: NSEvent) {
        let key = KeyWhileListeningOn.of(characters: event.characters ?? "", ignoringModifiers: event.charactersIgnoringModifiers ?? "",
                                         keyCode: event.keyCode, command: event.modifierFlags.contains(.command),
                                         control: event.modifierFlags.contains(.control))
        if key != .leavesText { typedInChatAt = SpeechController.clock() }
        if phase == .working { router.talk.typed() }
    }

    /// Keys pressed while the bar has the keyboard. Returns true if the key was used up.
    private func handleKeyInBar(_ event: NSEvent) -> Bool {
        guard let panel else { return false }
        // Claude's keys are for the user's app. Should one still get here while the user types in the chat, it goes nowhere.
        guard !InputController.isClaudes(event) else { return phase == .working && event.window === panel.window }
        // An input method is in the middle of putting a character together: every key is meant for it, also Esc, which
        // only takes back what is there of it. With a plain keyboard layout, macOS may just be showing how a word could go
        // on: that doesn't keep Esc from stopping Claude at once.
        if event.window === panel.window, (panel.window.firstResponder as? NSTextView)?.hasMarkedText() == true,
           phase == .idle || event.keyCode != Self.escapeKey || router.input.usesInputMethod {
            noteTypingInChat(event)
            return false
        }
        if let window = event.window, window === teaching.panel?.window { return handleKeyInTeaching(event, in: window) }
        // Esc stops Claude, or the listening, from any of Wingsuit's windows too, such as Settings.
        // Not in a dialog, nor while a new shortcut is recorded: there it means Cancel. With
        // nothing going on, it does what it usually does.
        if event.keyCode == Self.escapeKey, NSApp.modalWindow == nil, !hotKeyIsSetAside,
           event.window === panel.window ? endWhatIsGoingOn(isRepeat: event.isARepeat)
               : escapePressedElsewhere(isRepeat: event.isARepeat) { return true }

        guard event.window === panel.window else {
            // A dialog, such as the one that names a saved request, has no Edit menu to give it these either.
            if let dialog = NSApp.modalWindow, event.window === dialog { return HistoryDialogs.performEditShortcut(event, in: dialog) }
            return false
        }
        noteTypingInChat(event)
        // Typing ends listening on after a reply, and goes into the text field.
        if typedWhileListeningOn(event) { return true }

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
    func append(_ kind: TranscriptItem.Kind, toolUseID: String? = nil, attachments: [AttachmentLabel] = [],
                isAddition: Bool = false) -> UUID {
        var item = TranscriptItem(kind: kind, toolUseID: toolUseID)
        item.attachments = attachments
        item.isAddition = isAddition
        items.append(item)
        if items.count > Self.maximumItems {
            items.removeFirst(items.count - Self.maximumItems)
        }
        return item.id
    }

    /// A quiet line about what Claude saved to memory.
    func noteMemoryChange(_ text: String) {
        append(.memory(text))
    }

    /// Shows rows of the chat another way: those for which `change` returns something.
    func changeRows(_ change: (TranscriptItem) -> TranscriptItem.Kind?) {
        for index in items.indices {
            if let kind = change(items[index]), kind != items[index].kind { items[index].kind = kind }
        }
    }

    private func setActionState(_ state: TranscriptItem.ActionState, toolUseID: String) {
        guard let index = items.lastIndex(where: { $0.toolUseID == toolUseID }),
              case .action(let title, let symbol, _) = items[index].kind else { return }
        items[index].kind = .action(title: title, symbol: symbol, state: state)
    }

    /// Shows a remark under the text field. It goes away by itself, unless there is something to put right.
    func setHint(_ newHint: Hint?, seconds: Double = 5) {
        hintSerial += 1
        hint = newHint
        guard let newHint, newHint.action == nil || newHint.isNews else { return }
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
        case .openDictationSettings:
            SetupChecker.openKeyboardSettings()
            // Off to turn it on: the next press of the shortcut tries again.
            dictationSeemsOff = false
            updateVoiceProblem()
        case .whatsNew: updater.showWhatsNew()
        }
        setHint(nil)
    }

    // MARK: For snapshots

    func setStateForPreview(items: [TranscriptItem.Kind] = [], draft: String = "", mode: AssistMode = .act,
                            phase: Phase = .idle, statusLine: String = "", approval: String? = nil,
                            voice: VoiceState = .off, voiceLevel: Float = 0, hint: Hint? = nil,
                            hasHighlights: Bool = false, stepIsWaiting: Bool = false, clickFinishesStep: Bool = true,
                            resolvedModel: String? = nil, showsSetup: Bool = false, hotKeyWorks: Bool = true,
                            pushToTalk: Bool = false, watchingStep: Bool = false, checkingStep: Bool = false, files: FilePreview? = nil) {
        self.items = items.map { TranscriptItem(kind: $0, toolUseID: nil) }
        self.draft = draft
        self.mode = mode
        // As if the request shown was made in that mode.
        turnMode = mode
        modeChosenForTask = mode
        self.phase = phase
        self.statusLine = statusLine
        self.approval = approval.map { ApprovalRequest(action: $0, files: files) }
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
        self.stepProgress = nil
        tray.clear()
    }

    /// For snapshots: rows of the user's with what went with them.
    func setAttachmentsForPreview(onRow index: Int, _ labels: [AttachmentLabel]) {
        guard items.indices.contains(index) else { return }
        items[index].attachments = labels
    }

    /// For snapshots: rows of the user's that were added while Claude worked.
    func markAdditionsForPreview(_ rows: [Int]) {
        for index in rows where items.indices.contains(index) { items[index].isAddition = true }
    }

    func setSelectionHotKeyForPreview(_ choice: HotKeyChoice?) {
        // Never the keys of the main shortcut, here either.
        guard choice?.hasSameKeys(as: hotKey) != true else { return }
        selectionHotKey = choice
    }

    /// For snapshots: what Claude Code lists.
    func setModelsForPreview(_ models: [ListedModel]) {
        listedModels = models
    }

    /// For snapshots: Claude at work in the background, in an app once it has begun.
    func setBackgroundForPreview(_ app: String?, isOn: Bool = true, needsScreen: Bool = false, chatHasKeyboard: Bool = false) {
        backgroundApp = app
        leavesScreenToUser = isOn
        self.needsScreen = needsScreen
        self.chatHasKeyboard = chatHasKeyboard
    }

    func setStepProgressForPreview(_ progress: StepProgress?) {
        stepProgress = progress
    }
}
