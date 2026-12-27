import AppKit

// A helper has a tool router of its own, which only ever goes the way of the background (ToolRouter+Background.swift), in one app. What there is
// only once on a Mac it shares with the lead's: who is in front, what has been switched on in other apps, and what the user says.

/// Who else is in an app that one of them wants to go to.
enum AppOccupant: Equatable {
    case lead
    /// By its number.
    case helper(Int)
    /// A helper that has ended, and is still putting things back there.
    case leaving
}

/// What keeps a helper to its part.
@MainActor
final class HelperLimit {
    /// Never 0, which is the lead.
    let id: Int
    private(set) var app: HelperApp
    /// What it is doing now, in Claude's own words, or nil if Claude gave none.
    var onStep: (String?) -> Void = { _ in }
    /// It has used up its actions, or its calls.
    var onOutOfSteps: () -> Void = {}

    init(id: Int, app: HelperApp) {
        self.id = id
        self.app = app
    }

    // MARK: Its app

    /// Whether an app is its own. One that was opened under the name it was given is, whatever it is called itself. One without an identifier is another
    /// process once it has been opened again.
    func allows(_ app: MenuApp) -> Bool { !isKnown || self.app.isSame(as: app) || self.app.bundleID == nil && self.app.name == app.name }
    private var isKnown: Bool { app.bundleID != nil || app.processID != nil }

    func isIn(_ app: MenuApp) { self.app = HelperApp(name: app.name, bundleID: app.bundleID ?? self.app.bundleID, processID: app.processID) }

    /// The arguments of a call, with its own app in place of any it names.
    func inItsApp(_ name: String, _ arguments: JSONValue) -> JSONValue {
        guard name == ToolName.useApp.rawValue else { return arguments }
        var members = arguments.objectValue ?? [:]
        members["app"] = .string(app.name)
        return .object(members)
    }

    // MARK: The user speaks

    /// Whom the user speaks to.
    fileprivate(set) weak var lead: ToolRouter?
    /// For how long it waits for them each time, in seconds.
    var longestWait = 12.0
    /// Until when it does this time, and how often the lead had read something of theirs by then.
    private var waits: (until: Double, read: Int)?

    /// Waits while the user is saying something to the lead, and until the lead has read it: that may change what is to be done. Afterwards it goes on,
    /// unless the lead has stopped it.
    func giveWay(unless stopped: () -> Bool) async {
        guard let lead else { return }
        let talk = lead.talk
        guard !talk.isQuiet(sharingKeyboard: false) else { return waits = nil }
        // The next thing they say is waited for anew.
        if waits?.read != lead.timesUserSaidMore { waits = nil }
        let until = waits?.until ?? talk.now() + longestWait
        waits = (until, lead.timesUserSaidMore)
        func isOver() -> Bool { stopped() || talk.now() >= until }
        guard !isOver() else { return }
        _ = await talk.waitForUser(sharingKeyboard: false, unless: isOver)
        while talk.hasWordsForClaude, !isOver() { await snooze(0.02) }
    }
}

/// First come, first served. What waits for its turn has to look, once it has it, whether it is still wanted. One inside another would wait for ever.
@MainActor
final class OneAtATime {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<Result>(_ work: () async throws -> Result) async rethrows -> Result {
        if isBusy { await withCheckedContinuation { waiting.append($0) } } else { isBusy = true }
        defer { if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() } }
        return try await work()
    }
}

extension ToolRouter {
    /// For a helper. Whatever draws or presses something is its own, and does neither: the cursor, the pointer and the keyboard of the lead's are none of
    /// its business.
    convenience init(helper: HelperLimit, besides lead: ToolRouter) {
        let input = InputController(), capturer = ScreenCapturer()
        input.isMuted = true
        input.recorder = lead.input.recorder
        capturer.excludedWindowNumbers = lead.capturer.excludedWindowNumbers
        capturer.offLimitsApps = lead.capturer.offLimitsApps
        capturer.pictureForTesting = lead.capturer.pictureForTesting
        self.init(capturer: capturer, input: input, overlay: OverlayController(),
                  background: BackgroundWork(front: lead.background.front, switches: lead.background.switches, worker: helper.id), helper: helper)
        helper.lead = lead
        // What isn't here stays as it is in any router: a helper asks nobody, remembers nothing and has no files.
        offLimitsApps = { [weak lead] in lead?.offLimitsApps() ?? [] }
        absence = { [weak lead] in lead?.absence() }
        onAway = { [weak lead] in lead?.onAway($0) }
        hideApp = lead.hideApp
        menuHooks = lead.menuHooks
        backgroundHooks = lead.backgroundHooks
        spaces = lead.spaces
        userInputCount = { [weak lead] in lead?.userInputCount() ?? 0 }
        userTouchCount = { [weak lead] in lead?.userTouchCount() ?? 0 }
        frontAppProcessID = lead.frontAppProcessID
        onPermissionProblem = { [weak lead] in lead?.onPermissionProblem() }
        openingRecorder = lead.openingRecorder
    }

    // MARK: Whose app it is

    /// How long is waited for an app that a helper is still putting things back in, in seconds.
    static let longestTidying = 9.0

    /// Why nothing is done in an app, if somebody else works there. Of a helper that has just ended there, the end is waited for.
    func whyNotIn(_ app: MenuApp, stopped: () -> Bool) async -> String? {
        if let helper, !helper.allows(app) { return HelperPrompts.onlyItsApp(helper.app.name) }
        guard occupant(app) != nil else { return nil }
        _ = await waiting(Self.longestTidying, stopped, looking: 0.03) { self.occupant(app) != .leaving ? true : nil }
        if stopped() { return Self.stoppedMessage }
        return whyTaken(app)
    }

    /// The same, as it is at this moment.
    func whyTaken(_ app: MenuApp) -> String? {
        switch occupant(app) {
        case nil: return nil
        case .leaving?: return HelperPrompts.isBeingTidied(app.name)
        case .lead?: return HelperPrompts.leadWorks(in: app.name)
        case .helper(let number)?: return helper == nil ? HelperPrompts.helper(number, worksIn: app.name) : HelperPrompts.anotherHelperWorks(in: app.name)
        }
    }

    /// Why a web page isn't opened in the app it would open in, if it isn't: that is somebody else's, or there is no telling which one it is.
    func whyNotOpened(in browser: AppIdentity?) -> String? {
        guard let browser else { return helper != nil ? HelperPrompts.pagesOpenElsewhere : helpersAreWorking() ? HelperPrompts.noTellingWhere : nil }
        let app = MenuApp(processID: backgroundHooks.runningApps().first { $0.bundleID == browser.bundleID }?.processID ?? 0, name: browser.name, bundleID: browser.bundleID)
        if let helper { return helper.app.isSame(as: app) ? nil : HelperPrompts.pagesOpenElsewhere }
        return whyTaken(app)
    }

    // MARK: What a helper leaves

    /// Why Return or Space isn't pressed, if one of the buttons it would press is a step for the lead.
    func whyNotPressed(_ key: NamedKey, typingIn kind: ControlKind?, in place: BackgroundWork.Place) async -> String? {
        guard let window = place.window?.element else { return nil }
        return await whyLeft(place) { ControlTyping.pressed(by: key, typingIn: kind, window: window, $0) }
    }

    /// The same for a click.
    func whyNotClicked(_ element: AppElement, in window: AppElement, of place: BackgroundWork.Place) async -> String? {
        await whyLeft(place) { ControlHand.pressed(by: element, in: window, $0) }
    }

    /// What the app didn't say in time could have been such a step.
    private func whyLeft(_ place: BackgroundWork.Place, _ pressed: @escaping @Sendable (AppInterface) -> [WindowControl]) async -> String? {
        guard helper != nil else { return nil }
        guard let pressed = await place.ui.asking({ $0.surely(pressed) }) else { return BackgroundWording.notAnswering(place.app.name) }
        return pressed.lazy.compactMap { HelperRules.refusal(toPress: $0.name, kind: $0.kind) }.first
    }

    /// Some answers tell of ways that only the lead has.
    static func withoutWaysOut(_ result: MCPToolResult) -> MCPToolResult {
        let names = [ToolName.bringToFront.rawValue, ToolName.requestApproval.rawValue]
        let tells = result.content.contains { if case .text(let text) = $0 { return names.contains(where: text.contains) } else { return false } }
        return tells ? MCPToolResult(content: result.content + [.text(HelperRules.noWayOut)], isError: result.isError) : result
    }

    // MARK: What the user sees

    /// What is said of an action as it begins. Of a helper's, only what Claude calls it: “Typing” says less than what the helper is there for.
    func says(_ tool: ToolName, _ arguments: ToolArguments) {
        if let helper { helper.onStep(ActionLabel.given(in: arguments)) } else { onActing(ActionLabel.words(tool, arguments)) }
    }

    /// Shows where something is about to be done, while more than one is at work.
    /// - Parameter element: what it is done to, unless the place itself is known.
    func pointOut(_ element: AppElement? = nil, at point: CGPoint? = nil, from: CGPoint? = nil, presses: Int = 0, in place: BackgroundWork.Place) async {
        guard helper != nil || helpersAreWorking(), let window = place.window?.element else { return }
        let (whole, part) = await place.ui.asking { ui in (ui.frame(window), point == nil ? element.flatMap { ui.frame($0) } : nil) }
        // A long text goes on beyond the window.
        guard let whole, let to = point ?? part?.intersection(whole).middle else { return }
        onSpot(HelperSpot(from: from, to: to, window: whole, presses: presses))
    }
}

private extension CGRect {
    /// Nil if there is nothing of it.
    var middle: CGPoint? { isNull || isEmpty ? nil : CGPoint(x: midX, y: midY) }
}
