import Foundation

/// Something simple Wingsuit does itself, at once, without asking Claude.
enum InstantCommand: Equatable {
    case app(InstantAppAction, InstantApp)
    /// The app in front, or all the others.
    case frontApp(InstantFrontAction)
    /// The web browser the user has chosen in macOS.
    case browser
    case website(InstantSite, InstantBrowser)
    case search(InstantSearch, InstantBrowser)
    case folder(InstantFolder)
    /// A page of the Mac's System Settings.
    case settingsPage(InstantSettingsPage)
    case sound(InstantLevel)
    case media(InstantMedia)
    case brightness(InstantLevel)
    case display(InstantDisplay)
    case window(InstantWindowAction)
    /// Something in the app in front that a shortcut of its own does, such as a new tab.
    case page(InstantPageAction)
    /// Something of macOS's own, such as Mission Control.
    case system(InstantSystemAction)
    case answer(InstantQuestion)
    case timer(InstantTimer)
    /// Something about Wingsuit itself.
    case wingsuit(InstantOwnAction)
    /// “Undo that”: what was changed right here a moment ago goes back to how it was. What each step puts back, the next one first; empty
    /// for one there is nothing left for.
    case putBack([Set<InstantChangeKind>])
    /// “Now close it”: what was opened right here a moment ago.
    case closeOpened
}

enum InstantAppAction: String, Equatable { case open, quit, hide }

/// An app on this Mac, and the names it goes by.
struct InstantApp: Equatable {
    var bundleID: String
    /// As the user knows it, such as “Visual Studio Code”.
    var name: String
    var path: String?
    /// Other names it has in its own files, or in another language.
    var otherNames: [String] = []

    /// The Finder never quits.
    static let finderID = "com.apple.finder"
    static let systemSettingsID = "com.apple.systempreferences"
}

enum InstantFrontAction: String, Equatable { case quit, hide, hideOthers }

/// Where a web page opens.
enum InstantBrowser: Equatable {
    /// In the user's own browser.
    case usual
    /// In the one they named.
    case named(InstantApp)
    /// In the one in front, if that is a browser, as after “open a new tab”; or else their own.
    case inFront
}

/// How much something goes up or down.
enum InstantAmount: Equatable {
    case bit, normal, lot
    /// By this many percent.
    case percent(Int)
}

/// The volume, or how bright the screen is.
enum InstantLevel: Equatable {
    case up(InstantAmount)
    case down(InstantAmount)
    /// To this many percent, from 0 to 100.
    case to(Int)
    /// The sound only.
    case mute
    case unmute

    /// How far one step goes, from 0 to 1. A press of the Mac's own keys is a sixteenth.
    static func step(_ amount: InstantAmount) -> Double {
        switch amount {
        case .bit: return 1.0 / 16
        case .normal: return 2.0 / 16
        case .lot: return 4.0 / 16
        case .percent(let percent): return Double(percent) / 100
        }
    }

    /// The level this comes to, from 0 to 1, from what it is now; nil for muting. Going up or down stops at the ends.
    func target(from current: Double) -> Double? {
        let wanted: Double
        switch self {
        case .up(let amount): wanted = current + Self.step(amount)
        case .down(let amount): wanted = current - Self.step(amount)
        case .to(let percent): wanted = Double(percent) / 100
        case .mute, .unmute: return nil
        }
        return min(max(wanted, 0), 1)
    }
}

enum InstantMedia: String, Equatable {
    case play, pause, next, previous
    /// “Play the video”: the one that was just paused. Which other one is meant is on the screen, and the key would start the
    /// music.
    case playVideo
    /// “Next” and “skip” on their own: the next song while music plays, and otherwise anything, such as the next page.
    case nextIfPlaying, previousIfPlaying
    /// “Cause”, as recognition may write “pause”: with nothing to pause, it is something else (`InstantMisheard`).
    case pauseIfPlaying
}

enum InstantDisplay: Equatable {
    /// On, off, or nil: the other way round.
    case darkMode(Bool?)
    case off
    case screenSaver
    case lock

    /// After it, nobody sees the screen: nothing more is done.
    var endsTheShow: Bool { self == .off || self == .screenSaver || self == .lock }
}

/// Where a window goes.
enum InstantPlace: String, Equatable, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight, maximized, centered

    /// The frame for a window that is `size` now, in the part of the screen windows can use. Both with y growing downward.
    func frame(for size: CGSize, in area: CGRect) -> CGRect {
        let halfWidth = (area.width / 2).rounded(.down), halfHeight = (area.height / 2).rounded(.down)
        let middleX = area.minX + halfWidth, middleY = area.minY + halfHeight
        let restWidth = area.width - halfWidth, restHeight = area.height - halfHeight
        switch self {
        case .leftHalf: return CGRect(x: area.minX, y: area.minY, width: halfWidth, height: area.height)
        case .rightHalf: return CGRect(x: middleX, y: area.minY, width: restWidth, height: area.height)
        case .topHalf: return CGRect(x: area.minX, y: area.minY, width: area.width, height: halfHeight)
        case .bottomHalf: return CGRect(x: area.minX, y: middleY, width: area.width, height: restHeight)
        case .topLeft: return CGRect(x: area.minX, y: area.minY, width: halfWidth, height: halfHeight)
        case .topRight: return CGRect(x: middleX, y: area.minY, width: restWidth, height: halfHeight)
        case .bottomLeft: return CGRect(x: area.minX, y: middleY, width: halfWidth, height: restHeight)
        case .bottomRight: return CGRect(x: middleX, y: middleY, width: restWidth, height: restHeight)
        case .maximized: return area
        case .centered:
            let width = min(size.width, area.width), height = min(size.height, area.height)
            return CGRect(x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(), width: width, height: height)
        }
    }

    /// The frame for a window going from one screen to another: as large, and in the same spot, as far as the other has room.
    static func moving(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        // One that fills its screen, or half of it, fills the same part of the other.
        func fills(_ length: CGFloat, _ whole: CGFloat) -> Bool { length >= whole - 24 }
        let width = fills(frame.width, from.width) ? to.width : min(frame.width, to.width)
        let height = fills(frame.height, from.height) ? to.height : min(frame.height, to.height)
        func share(_ start: CGFloat, _ room: CGFloat) -> CGFloat { room > 1 ? min(max(start / room, 0), 1) : 0 }
        let x = to.minX + share(frame.minX - from.minX, from.width - frame.width) * (to.width - width)
        let y = to.minY + share(frame.minY - from.minY, from.height - frame.height) * (to.height - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }
}

enum InstantWindowAction: Equatable {
    case minimize
    case close
    case fullScreen(Bool)
    case place(InstantPlace)
    case nextDisplay
}

enum InstantPageAction: Equatable {
    case newTab, closeTab, reopenTab, nextTab, previousTab
    /// The first to the eighth; the ninth is the last one, as in every browser.
    case tab(Int)
    case newWindow, newPrivateWindow
    case zoomIn(InstantAmount), zoomOut(InstantAmount), zoomReset
    case refresh, back, forward
    case scrollUp(InstantAmount), scrollDown(InstantAmount)
    case pageUp, pageDown, top, bottom
    case copy, cut, paste, selectAll, undo, redo, save, find, print
}

enum InstantSystemAction: String, Equatable, CaseIterable {
    case missionControl, showDesktop
    /// All the apps: Launchpad, or Apps on newer Macs.
    case apps
    case spotlight, emoji
    case screenshot, screenshotArea
    /// The panel for taking pictures and recordings of the screen.
    case screenshotPanel
}

enum InstantFolder: String, Equatable, CaseIterable {
    case downloads, documents, desktop, pictures, movies, music, applications, home, iCloudDrive, trash, recents
}

enum InstantTimer: Equatable {
    /// `label`: what to say when it goes off, in the user's words; empty for a plain timer.
    case start(seconds: Double, label: String)
    case cancel
}

enum InstantOwnAction: Equatable {
    /// Claude is stopped. Understood here so that it is taken for nothing else, but never done as a command: while Claude works
    /// `SaidWhileWorking` says what it comes to, and with nothing going on, it may be about anything.
    case stop
    case newConversation
    /// Wingsuit's own Settings, at a tab, or wherever they were.
    case settings(SettingsTab?)
    case history
    case mode(AssistMode)
    case hideChat, showChat
    /// Another Claude model: see `InstantModels`.
    case model(ModelOption)
    /// One that Claude Code doesn't have, such as “Opus 4.1”, and those of that name it does have.
    case missingModel(String, others: [String])

    /// What comes of it can be seen in the chat itself: it is empty, or there, or gone.
    var showsItself: Bool { self == .newConversation || self == .hideChat || self == .showChat }
}

/// What a request comes to: its commands, in order, and the language to answer in.
struct InstantRequest: Equatable {
    /// The most done in one go; more than this is a task for Claude.
    static let mostCommands = 5

    var commands: [InstantCommand]
    var language: InstantLanguage
    /// The words could go on, as “Google” may be the start of “Google Docs”: worth a moment more while the user talks.
    var mayGoOn = false
    /// “Copy that”, “undo it”, “resume”: about what is on the screen or playing, or about what Claude has just said or done.
    var pointsBack = false
    /// “Open the chat”, which may be another one, such as a live stream's. “Open Wingsuit” can't be.
    var mayMeanAnotherChat = false
    /// “Pause”, “the next one”, “darker”: what it is about goes without saying (`InstantBareWords`).
    var namesNothing = false
    /// “Remind me in 20 minutes”: of what is most likely still to come.
    var leavesOutWhat = false
    /// “And the date too”, “also the time”: said as going on from something.
    var joinsOn = false
    /// Recognition wrote something else, and this is most likely what was said (`InstantMisheard`).
    var isGuess = false
    /// “Yes, and use Opus”: with a question of Claude's open, the “yes” is the answer to that.
    var agreesFirst = false
    /// How a model was asked for, if one was.
    var model: InstantModelWords?
}

/// How a model was asked for, which tells whether something else may be meant: see `ModelTalk`.
struct InstantModelWords: Equatable {
    /// By its name alone, as in “use haiku”: without “model”, “Claude”, “Wingsuit” or a version.
    var isBare = false
    /// “Use Opus instead”, “use Opus too”: that goes on from something that was said.
    var goesOn = false
    /// “Switch Wingsuit to Opus”: its own model, whatever has been said.
    var isWingsuits = false
}

// MARK: - Rules

/// What kind of thing a command is, for the rules below and for the log, which never says more than this.
enum InstantKind: String, Equatable {
    case app, website, search, folder, settings, sound, media, brightness, display, window, page, system, answer, timer, wingsuit
    case puttingBack, closing
}

extension InstantCommand {
    var kind: InstantKind {
        switch self {
        case .app, .frontApp, .browser: return .app
        case .website: return .website
        case .search: return .search
        case .folder: return .folder
        case .settingsPage: return .settings
        case .sound: return .sound
        case .media: return .media
        case .brightness: return .brightness
        case .display: return .display
        case .window: return .window
        case .page: return .page
        case .system: return .system
        case .answer: return .answer
        case .timer: return .timer
        case .wingsuit: return .wingsuit
        case .putBack: return .puttingBack
        case .closeOpened: return .closing
        }
    }

    /// Whether it says which model Claude is to use.
    var choosesModel: Bool {
        switch self {
        case .wingsuit(.model), .wingsuit(.missingModel): return true
        default: return false
        }
    }

    /// The model it chooses, by its name without a version, such as “opus”; “auto” for Auto.
    var modelFamily: String? {
        if case .wingsuit(let action) = self { return InstantModels.family(chosenBy: action) }
        return nil
    }

    /// Whether it puts something back, and nothing but these kinds of things.
    func putsBackOnly(_ kinds: Set<InstantChangeKind>) -> Bool {
        guard case .putBack(let steps) = self, !steps.isEmpty else { return false }
        return steps.allSatisfy { !$0.isEmpty && $0.isSubset(of: kinds) }
    }

    /// Whether it does something on the Mac. An answer doesn't, nor does something about Wingsuit itself.
    var actsOnTheMac: Bool {
        // Which model is used is Wingsuit's own.
        ![.answer, .timer, .wingsuit].contains(kind) && !putsBackOnly([.model])
    }

    /// Whether it changes what is in front, or needs the keyboard there: the chat lets go of the keyboard for it.
    var needsTheAppInFront: Bool {
        switch self {
        case .window, .page, .frontApp, .closeOpened: return true
        case .system(let action): return action != .missionControl && action != .showDesktop && action != .apps
        default: return false
        }
    }

    /// Whether it brings something else to the front, so that what the user types next belongs there.
    var bringsSomethingForward: Bool {
        switch self {
        case .app(let action, _): return action == .open
        case .browser, .website, .search, .folder, .settingsPage, .system: return true
        default: return false
        }
    }

    /// What it changes that “undo that” puts back, as ⌘Z can't. Not music: a player doesn't tell where it was. Nor zooming and the like, which
    /// only the app knows about.
    var changes: InstantChangeKind? {
        switch self {
        case .sound: return .sound
        case .brightness: return .brightness
        case .display(.darkMode): return .darkMode
        case .window(let action): return action == .close ? nil : .window
        case .app(.hide, _), .frontApp(.hide), .frontApp(.hideOthers): return .hiding
        case .wingsuit(.model): return .model
        default: return nil
        }
    }

    /// Whether it opens something that “now close it” closes again.
    var opensSomething: Bool {
        switch self {
        case .app(.open, _), .browser, .website, .search, .folder, .settingsPage: return true
        default: return false
        }
    }

    /// Whether the history keeps it. Turning the sound up, scrolling, copying or closing a tab is done many times over, and
    /// nobody looks for it later; nor for what is about Wingsuit itself.
    var isWorthKeeping: Bool {
        switch self {
        case .sound, .media, .brightness, .page, .window, .wingsuit, .putBack, .closeOpened: return false
        default: return true
        }
    }

    /// Whether something is changed by it, for those whom Claude asks before that (`AskLevel.changes`): what is written or
    /// saved, a setting, or an app or a window that goes away with what was in it. Looking around and opening things change
    /// nothing, and the sound and the brightness are as easily changed back.
    var changesSomething: Bool {
        switch self {
        case .app(let action, _): return action == .quit
        case .frontApp(let action): return action == .quit
        case .display(.darkMode): return true
        case .window(let action): return action == .close
        case .page(let action): return [.closeTab, .cut, .paste, .undo, .redo, .save].contains(action)
        case .putBack(let steps): return steps.contains { $0.contains(.darkMode) }
        case .closeOpened: return true
        default: return false
        }
    }

    /// Whether it may go while Claude works on something: only what can't get in its way.
    var mayGoWhileClaudeWorks: Bool {
        switch kind {
        case .sound, .media, .brightness, .timer: return true
        // Another model takes over once Claude is done. Not “stop”: `SaidWhileWorking` knows it, and that “wait” is for Claude.
        default: return choosesModel || putsBackOnly([.model])
        }
    }

    /// Whether it may also go while Claude works in one app's window in the background: what opens something for the user, who has
    /// the screen, moves the window before them, or answers them. Not what is as likely meant for Claude, such as “scroll down”
    /// or “go back”, nor what closes or changes something; and nothing that would get into the app Claude works in.
    func mayGoBesideClaude(_ place: ClaudesPlace) -> Bool {
        if mayGoWhileClaudeWorks { return true }
        func isClaudes(_ app: String) -> Bool { place.app?.lowercased() == app.lowercased() }
        switch self {
        case .app(.open, _), .browser, .answer, .display(.darkMode): return true
        case .app(.hide, let app): return !isClaudes(app.bundleID)
        case .frontApp(.hide): return !place.hasUser
        // A page opens in the window in use there, which may be Claude's.
        case .website(_, let browser), .search(_, let browser):
            if case .named(let app) = browser { return !isClaudes(app.bundleID) }
            return !place.isUsualBrowser
        case .folder: return !isClaudes(InstantApp.finderID)
        case .settingsPage: return !isClaudes(InstantApp.systemSettingsID)
        case .window(let action): return action != .close
        case .wingsuit(let action):
            switch action {
            case .settings, .history, .hideChat, .showChat, .model, .missingModel: return true
            case .stop, .newConversation, .mode: return false
            }
        default: return false
        }
    }

    /// Whether nothing of it is done on the screen, so that it makes no difference to it whether that is the user's.
    var leavesScreenAlone: Bool { mayGoWhileClaudeWorks || kind == .answer }

    /// Something done to what the user is working on, which “it” and “that” may stand for.
    var isDoneToSomething: Bool {
        guard case .page(let action) = self else { return false }
        return [.copy, .cut, .paste, .undo, .redo, .save, .print].contains(action)
    }

    /// Whether ⌘Z takes it back: something done to a text, or a tab that was closed.
    var isForUndoKey: Bool {
        guard case .page(let action) = self else { return false }
        return [.cut, .paste, .undo, .redo, .closeTab].contains(action)
    }

    /// Whether the user is about to take a picture of the screen, which the pill would be in.
    var takesPictureNext: Bool { self == .system(.screenshotArea) || self == .system(.screenshotPanel) }

    /// Whether it can't be meant as an answer to something Claude asked, as “open Safari” may be. “Use Opus” may be one, too: see `ModelTalk`.
    /// “Undo that”, right after one that can't, is about it.
    var isNoAnswerToClaude: Bool { [.sound, .media, .brightness].contains(kind) || choosesModel || putsBackOnly([.sound, .brightness, .model]) }
}

/// Where Claude, or a helper of its, works in the background while the user goes on in another app.
struct ClaudesPlace: Equatable {
    /// The app, by its bundle identifier. Nil while it has only begun, or is between two.
    var app: String?
    /// It is the browser that web pages open in.
    var isUsualBrowser = false
    /// The user is in that app too, in another window.
    var hasUser = false
}

/// When commands are done at once, and when they go to Claude all the same.
enum InstantRules {
    /// How things stand.
    struct Situation: Equatable {
        /// The mode the request is made in.
        var mode = AssistMode.act
        var ask = AskLevel.standard
        /// Claude is working on a request.
        var isWorking = false
        /// It does so in the background, and the user has the screen: where, and where its helpers do. Empty if it has the screen itself.
        var claudesPlaces: [ClaudesPlace] = []
        /// Claude waits for the user's OK, while it works, or for a step of “Show me how” to be done.
        var isWaitingForUser = false
        /// Claude's last reply ended with a question.
        var claudeAsked = false
        /// And that was whether to undo something, which “undo that” answers.
        var asksToUndo = false
        /// What has been said lately that the name of a model may be about.
        var talk = ModelTalk()
        /// The last thing done right here was to choose a model: “use Sonnet instead” is about that.
        var choseModelLast = false
        /// Claude has just replied, so that “that” may be something it said or did.
        var claudeJustReplied = false
        /// Claude has just changed files, and the chat offers to undo that.
        var claudeChangedFiles = false
        /// The chat offers to undo a change to files, however long ago that was, and nothing has been done right here since that ⌘Z takes back.
        var filesCanBeUndone = false
        /// Something was done right here a moment ago that ⌘Z doesn't take back.
        var undoKeyIsForSomethingElse = false
        /// “Undo” by itself is about something that was done right here a moment ago, and no text; and with that put back, so is “redo”.
        var undoIsThis = false
        var wentBack = false
        /// Something is attached to the request.
        var hasAttachments = false
        /// Another part of Wingsuit keeps timers.
        var hasTimers = false
        /// Wingsuit's own chat is showing.
        var chatIsOpen = false
    }

    static func allows(_ command: InstantCommand, in situation: Situation) -> Bool {
        if situation.asksToUndo, case .putBack = command { return false }
        // What is attached stays for the next request, and so does the step on the screen: Claude goes on with it on the other model. Whether the
        // name is that of a model at all is a matter of what was said: see `mayMeanSomethingElse`.
        if command.choosesModel || command.putsBackOnly([.model]) { return true }
        if situation.hasAttachments { return false }
        // With a question of Claude's on screen, “volume down” is no answer to it, and it stays there. Anything else may be one.
        if situation.isWaitingForUser, !situation.isWorking || !command.isNoAnswerToClaude { return false }
        if command.kind == .timer, !situation.hasTimers { return false }
        if situation.isWorking {
            let isBeside = !situation.claudesPlaces.isEmpty && situation.claudesPlaces.allSatisfy(command.mayGoBesideClaude)
            guard command.mayGoWhileClaudeWorks || isBeside,
                  command != .wingsuit(.hideChat) || situation.chatIsOpen else { return false }
            return actsAreAllowed(command, situation)
        }
        // “Stop” with nothing going on is about something else, such as music.
        if command == .wingsuit(.stop) { return false }
        if situation.claudeAsked, !command.isNoAnswerToClaude { return false }
        // “Close the chat” with none of Wingsuit's own to close is about another, such as a live stream's.
        if command == .wingsuit(.hideChat) { return situation.chatIsOpen }
        return actsAreAllowed(command, situation)
    }

    /// In “Show me how” and “Just answer” nothing is done for the user. With “Before every action” Claude asks first, and with
    /// “Before changing anything” it does before that.
    private static func actsAreAllowed(_ command: InstantCommand, _ situation: Situation) -> Bool {
        guard command.actsOnTheMac else { return true }
        guard situation.mode.mayOperate else { return false }
        switch situation.ask {
        case .never, .important: return true
        case .changes: return !command.changesSomething
        case .everyAction: return false
        }
    }

    /// Whether the name of a model may be about something else: the answer to what Claude has asked, something in its work, or what it has just
    /// written. “Use haiku” answers “What style would you like?”, and “change to haiku”, after a sonnet, asks for another poem.
    private static func mayMeanSomethingElse(_ request: InstantRequest, _ situation: Situation) -> Bool {
        guard let name = request.commands.lazy.compactMap(\.modelFamily).first else { return false }
        let talk = situation.talk, words = request.model ?? InstantModelWords()
        if words.isWingsuits || talk.toldToSay.contains(name) { return false }
        let isPoem = words.isBare && InstantModels.poems.contains(name)
        if isPoem, situation.hasAttachments || (situation.claudeJustReplied && talk.isAboutPoems) { return true }
        guard situation.isWorking || situation.isWaitingForUser || situation.claudeAsked || talk.hasAsked else { return false }
        if talk.isAboutModels { return true }
        guard words.isBare else { return false }
        return talk.asksWhich || (words.goesOn && !situation.choseModelLast) || (isPoem && talk.isAboutWriting) || (name == "auto" && talk.isAboutAuto)
            || (name == "opus" && talk.isAboutAudio)
    }

    static func allows(_ request: InstantRequest, in situation: Situation) -> Bool {
        // “Yes, and turn the volume up”, to “Should I rename them all?”: done here, the “yes” would be lost.
        if request.agreesFirst, situation.claudeAsked || situation.talk.hasAsked { return false }
        if mayMeanSomethingElse(request, situation) { return false }
        if request.pointsBack, situation.claudeJustReplied { return false }
        // “And the date too” is something to add to what Claude does, or has just done, and no question of its own.
        if request.joinsOn, situation.isWorking || situation.claudeJustReplied, request.commands.contains(where: { $0.kind == .answer }) { return false }
        // “Undo” is about those then, and not about what is written in the app in front.
        if situation.claudeChangedFiles || request.pointsBack && situation.filesCanBeUndone, request.commands.contains(.page(.undo)) { return false }
        // “Cause” may be about what Claude is doing, has asked or has just said. With none of that, it is most likely “pause”.
        if request.isGuess, situation.isWorking || situation.isWaitingForUser || situation.claudeAsked || situation.claudeJustReplied { return false }
        // “Undo that”, with Dark Mode just turned on: ⌘Z would take back the last words the user typed. Claude knows what was done.
        if request.pointsBack, situation.undoKeyIsForSomethingElse, request.commands.contains(.page(.undo)) { return false }
        // “Undo and mute”, right after “volume 40%”: ⌘Z would take back words here as well.
        if situation.undoIsThis, request.commands.contains(.page(.undo)) { return false }
        // “Redo that”, once “undo that” has turned the sound down again: ⇧⌘Z would bring back what the user took out of a text.
        if situation.wentBack, request.commands.contains(.page(.redo)) { return false }
        // Nobody asks for the chat that is there already.
        if request.mayMeanAnotherChat, situation.chatIsOpen { return false }
        // “The next one” is what Claude is to click then, or the answer to what it asked. “Pause” is no answer.
        if request.namesNothing, situation.isWorking || (situation.claudeAsked && request.commands != [.media(.pause)]) { return false }
        return allows(request.commands, in: situation)
    }

    /// How “undo” stands to files Claude has changed, for as long as the chat offers to undo that: whether “undo that” is about them, and whether
    /// “undo” by itself is, too.
    /// - Parameters:
    ///   - changedAt: when it changed them, and `endedAt`, when it was done with that request. A longer one goes on after it.
    ///   - undoKeyAt: when something was last done right here that ⌘Z takes back.
    static func undoIsForFiles(changedAt: Date, endedAt: Date?, undoKeyAt: Date?, now: Date, seconds: Double) -> (that: Bool, alone: Bool) {
        if let undoKeyAt, undoKeyAt > changedAt { return (false, false) }
        return (true, now.timeIntervalSince(max(changedAt, endedAt ?? changedAt)) < seconds)
    }

    static func allows(_ commands: [InstantCommand], in situation: Situation) -> Bool {
        !commands.isEmpty && commands.allSatisfy { allows($0, in: situation) }
    }
}

/// How long the user must have been quiet, once what they said is a whole command, for it to go at once. Listening goes
/// on for seconds after other words, in case there is more to come; here, waiting is what the user would notice.
enum InstantQuiet {
    /// Seconds without new words, by what was said: “volume up” is all there is to say, while “open Safari” may go on.
    static func seconds(for request: InstantRequest, words: Int) -> Double {
        guard let last = request.commands.last else { return .infinity }
        var quiet: Double
        switch last {
        case .sound(let level):
            if case .to = level { quiet = 0.6 } else { quiet = 0.5 }
        case .brightness(let level):
            if case .to = level { quiet = 0.6 } else { quiet = 0.5 }
        // “Play” may go on with what to play.
        case .media(let media): quiet = media == .play ? 0.9 : 0.5
        // The words of the chat are gone for good then, and “start a new conversation” may go on with “with Anna”.
        case .wingsuit(.newConversation): quiet = 1.5
        case .window, .page, .system, .wingsuit, .frontApp, .putBack, .closeOpened: quiet = 0.55
        case .display, .settingsPage: quiet = 0.65
        case .app, .browser, .website, .folder: quiet = 0.75
        // “What time is it” may go on with “in Tokyo”, and a sum with another number.
        case .answer: quiet = 0.8
        case .timer(let timer):
            if case .start(_, let label) = timer, !label.isEmpty { quiet = 1.2 } else { quiet = 0.8 }
        // Whatever words come may be more to look for.
        case .search: quiet = 1.2
        }
        // A single word, such as “copy” or “print”, starts many a longer request.
        // “Ferme-le” is two.
        if words <= 1, last != .closeOpened { quiet = max(quiet, 0.9) }
        // “Dark mode” and “full screen” may go on with “off”, which is the other way round.
        if words == 2, [.display(.darkMode(true)), .display(.darkMode(false)), .window(.fullScreen(true))].contains(last) { quiet = max(quiet, 0.9) }
        if request.mayGoOn { quiet = max(quiet, 1.1) }
        return quiet
    }

    /// All of it, as `QuickEnd` needs it.
    static func quiet(for request: InstantRequest, words: Int) -> CommandQuiet {
        CommandQuiet(seconds: seconds(for: request, words: words), goesAtOnce: goesAtOnce(request, words: words), atLeast: atLeast(request, words: words))
    }

    /// “Turn the volume up… to thirty”: how far may be said after a short pause. Whoever says “volume up” has said it all.
    private static func atLeast(_ request: InstantRequest, words: Int) -> Double {
        guard words > 2 else { return 0 }
        switch request.commands.last {
        case .sound(.up(.normal)), .sound(.down(.normal)), .brightness(.up(.normal)), .brightness(.down(.normal)): return 0.6
        default: return 0
        }
    }

    /// Whether nothing is likely to follow, so that a command needs no quiet of its own once it is certain that this is all that was
    /// said (see `QuickEnd`): after “volume up” or “close the tab”, but not after “open Safari” or “what time is it”.
    static func goesAtOnce(_ request: InstantRequest, words: Int) -> Bool {
        // Many a longer request starts with a word such as “copy”, but “mute” and “pause” are mostly all there is to say.
        if words <= 1, !request.mayGoOn, let last = request.commands.last, last != .closeOpened {
            switch last {
            case .sound, .brightness: return true
            case .media(let media): return media != .play
            default: return false
            }
        }
        return seconds(for: request, words: words) <= quietWhenNothingFollows
    }
    /// Commands that nothing is likely to follow have a quiet of this many seconds at most.
    private static let quietWhenNothingFollows = 0.6

    /// Someone whose voice was heard this short a while ago is still talking, or was a moment ago, and recognition has yet to make
    /// out their last words, in seconds. In recordings, it was missing a word after 0.8 seconds in 3 of 100, after 0.6 in 19.
    static let voiceLingers = 0.8
    /// A voice with no new words holds a command back this much longer at most: it may be a television.
    static let longestWaitForVoice = ListeningTimings.longestWaitForWords
    /// Not where the closest voice is told from others: it is the user's. Recognition writes nothing for up to 1.8 seconds now and then, in the middle of
    /// what they say.
    static let longestWaitForClosestVoice = 3.0

    /// An “umm” says that more is to come: it holds a command back this much longer at most, as it does listening itself.
    static let longestWaitForFiller = 4.0

    /// When the command may go by the words that came in, on the same clock as the rest: as a rule it goes sooner, with
    /// recognition's last word (see `QuickEnd`). `lastWordsAt`: when the last new words came in.
    /// `lastVoiceAt`: when a voice was last heard, if it was, and `lastFillerAt`: when an “umm” was; `voicedSince`: since
    /// when voiced sound has been going on, if it is. `isClosestVoice`: others can be heard, too, and that voice is the closest.
    static func end(quiet: Double, lastWordsAt: Double, lastVoiceAt: Double?, lastFillerAt: Double? = nil, voicedSince: Double?,
                    isClosestVoice: Bool = false, now: Double) -> Double {
        let byWords = lastWordsAt + quiet
        var end = byWords
        if let lastVoiceAt, lastVoiceAt > lastWordsAt - voiceLingers { end = max(end, lastVoiceAt + voiceLingers) }
        if voicedSince != nil, now >= end { end = now + 0.1 }    // too short yet to tell whether it is a voice
        end = min(end, byWords + (isClosestVoice ? longestWaitForClosestVoice : longestWaitForVoice))
        if let lastFillerAt, lastFillerAt > lastWordsAt { end = max(end, min(lastFillerAt + quiet, byWords + longestWaitForFiller)) }
        return end
    }
}
