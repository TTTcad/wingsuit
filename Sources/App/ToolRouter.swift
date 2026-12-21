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
    static let stoppedMessage = "This request was stopped: the user pressed Stop, or the Mac was locked. Do not continue with it. End your turn now."
    static let refusedMessage = "The user has not allowed something in this request, so nothing more is done on the computer until their next message. Tell them where things stand, ask what they would like instead, and end your turn."
    static let outdatedMessage = "This was not done. You sent it before the user had answered your question, and the screen may have changed since. Look at the newest screenshot, then do it again if it is still right."
    static let keyboardIsOursMessage = "Not done: one of Wingsuit's own windows, such as Settings, has the keyboard, so the keys would have gone there. Tell the user to close it, then end your turn."

    let capturer: ScreenCapturer
    let input: InputController
    let overlay: OverlayController

    /// Shows the request to the user and returns their answer.
    var requestApproval: (String) async -> ApprovalAnswer = { _ in .cancelled }
    /// Whether the floating bar covers a point on the screen.
    var isUnderBar: (CGPoint) -> Bool = { _ in false }
    /// Lets clicks reach whatever lies under the floating bar.
    var setBarPassesClicksThrough: (Bool) -> Void = { _ in }
    /// Where typed text goes at this moment.
    var keyboardFocus: () -> KeyboardFocus = { KeyboardFocus.current() }
    /// Makes sure keys go to the user's app, and not to one of Wingsuit's own windows,
    /// such as Settings, opened while Claude works. False if that could not be done.
    var handKeyboardBack: () async -> Bool = {
        guard !SafeMode.isOn, NSRunningApplication.current.isActive else { return true }
        ActiveApp.giveBack()
        for _ in 0..<20 {
            await snooze(0.05)
            if !NSRunningApplication.current.isActive { return true }
        }
        return false
    }
    /// Called when a tool could not run because a macOS permission is missing.
    var onPermissionProblem: () -> Void = {}
    /// Called after circles are drawn or removed.
    var onHighlightsChanged: () -> Void = {}
    /// Whether the Mac is locked, or another user has it, at this moment.
    var absence: () -> Absence? = { PresenceWatcher.current() }
    /// Called when Claude would have acted although nobody can see the screen.
    var onAway: (Absence) -> Void = { _ in }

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
    private var turnSerial = 0
    private var actionCount = 0
    private var callCount = 0
    /// The user said no to something, or did not answer. Nothing more is done for this request.
    private var wasRefused = false
    /// The actions not done during this request because of that, by Claude Code's name for the call.
    private var refusedActions: Set<String> = []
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
    /// The display Claude is working on.
    private(set) var displayID = CGMainDisplayID()

    init(capturer: ScreenCapturer, input: InputController, overlay: OverlayController) {
        self.capturer = capturer
        self.input = input
        self.overlay = overlay
    }

    // MARK: Request lifecycle

    /// `display` is the one the floating bar is on: the one the user is looking at.
    func beginTurn(mode: AssistMode, ask: AskLevel = .standard, display: CGDirectDisplayID = CGMainDisplayID()) {
        self.mode = mode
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
        hasAnswered = false
        announced = [:]
        // The screen may have changed since the last request, so coordinates
        // must come from a screenshot taken during this one.
        lastMapping = mappingForTesting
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

    /// The user pressed Stop: whatever is running ends, and nothing further is carried out.
    func cancelTurn() {
        isCancelled = true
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
        while announced[useID] == nil, !stopped(), Date() < deadline { await snooze(0.02) }
        return announced[useID] ?? false
    }

    /// Called when a new Claude Code process starts with an empty conversation.
    func resetImageCount() {
        imagesReturned = 0
    }

    func endTurn() {
        isTurnActive = false
        isCancelled = false
        letThroughBar(false)
        input.restoreInputSource()
    }

    // MARK: Entry point

    func call(name: String, arguments: JSONValue, useID: String? = nil) async -> MCPToolResult {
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
        if callCount > Self.maximumCallsPerRequest {
            return .failure("This request has reached the limit of \(Self.maximumCallsPerRequest) steps. Stop and tell the user where things stand.")
        }

        // True once this call should go no further: the user pressed Stop, the
        // Mac was locked, or the request it belongs to is over.
        let serial = turnSerial
        let stopped: () -> Bool = { [weak self] in
            guard let self else { return true }
            return self.isCancelled || !self.isTurnActive || self.turnSerial != serial || self.stopIfAway()
        }

        if tool.operatesComputer {
            if mode == .guide {
                return .failure("The user chose \"Show me how\" for this request, so you must not operate the computer. Use highlight to circle what they should click, and explain the step.")
            }
            guard input.isAvailable else {
                onPermissionProblem()
                return .failure("Wingsuit is not allowed to control this Mac yet. The user needs to turn on Accessibility for Wingsuit in the setup checklist. Tell them, then end your turn.")
            }
            if wasRefused {
                if let useID { refusedActions.insert(useID) }
                return .failure(Self.refusedMessage)
            }
            if await isOutdated(useID, stopped: stopped) {
                return .failure(Self.outdatedMessage)
            }
            if stopped() {
                return .failure(Self.stoppedMessage)
            }
            actionCount += 1
            if actionCount > Self.maximumActionsPerRequest {
                return .failure("This request has reached the limit of \(Self.maximumActionsPerRequest) actions. Stop and tell the user where things stand.")
            }
        }

        Log.write("Tool: \(name)")
        do {
            // Keys go to the active app, which must not be Wingsuit itself.
            if tool == .typeText || tool == .pressKey, !(await handKeyboardBack()) {
                Log.write("Not done: a Wingsuit window has the keyboard")
                return .failure(Self.keyboardIsOursMessage)
            }
            if stopped() { return .failure(Self.stoppedMessage) }
            if tool.operatesComputer {
                // What the user allowed covers the next action only, whatever it is.
                let covered = approvalCoversNextAction
                approvalCoversNextAction = false
                if askLevel == .everyAction, !covered,
                   let refusal = try await askFirst(tool, name: name, input: arguments, stopped: stopped) {
                    if wasRefused, let useID { refusedActions.insert(useID) }
                    return refusal
                }
            }
            let result = try await perform(tool, ToolArguments(arguments), stopped: stopped)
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

    private func perform(_ tool: ToolName, _ arguments: ToolArguments,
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

        case .click:
            let point = try screenPoint(arguments, x: "x", y: "y")
            let button = try mouseButton(arguments)
            let clicks = min(max(try arguments.optionalInt("clicks") ?? 1, 1), 3)
            let flags = try clickFlags(arguments)

            overlay.ripple(at: overlayPoint(point))
            let clicked = await reachingUnderBar([point], stopped: stopped) { stopped in
                await input.click(at: point, button: button, count: clicks, flags: flags, shouldAbort: stopped)
            }
            guard clicked else { return .failure("Nothing was clicked. \(Self.stoppedMessage)") }
            return await afterAction("Clicked.", settle: 0.6, stopped: stopped)

        case .drag:
            let start = try screenPoint(arguments, x: "from_x", y: "from_y")
            let end = try screenPoint(arguments, x: "to_x", y: "to_y")
            let dragged = await reachingUnderBar([start, end], stopped: stopped) { stopped in
                await input.drag(from: start, to: end, shouldAbort: stopped)
            }
            guard dragged else { return .failure("Nothing was dragged. \(Self.stoppedMessage)") }
            return await afterAction("Dragged.", settle: 0.6, stopped: stopped)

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
            await reachingUnderBar([point], stopped: stopped) { stopped in
                await input.scroll(at: point, vertical: vertical, horizontal: horizontal, shouldAbort: stopped)
            }
            return await afterAction("Scrolled \(direction).", settle: 0.5, stopped: stopped)

        case .typeText:
            let text = try textToType(arguments)
            let pressEnter = try arguments.optionalBool("press_enter") ?? false
            let interrupted = watchingFocus(or: stopped)
            let typed = await input.type(text, shouldAbort: interrupted)
            guard typed == text.count else {
                return await afterAction("Typing ended after \(typed) of \(text.count) characters: \(Self.focusMoved)", settle: 0, stopped: stopped)
            }
            if pressEnter {
                let pressed = try await input.press(KeyCombo(modifiers: [], key: .named(.returnKey)), repeatCount: 1, shouldAbort: interrupted)
                guard pressed == 1 else {
                    return await afterAction("The text was typed, but Return was not pressed: \(Self.focusMoved)", settle: 0, stopped: stopped)
                }
            }
            return await afterAction(pressEnter ? "Typed the text and pressed Return." : "Typed the text.",
                                     settle: 0.5, stopped: stopped)

        case .pressKey:
            let combo = try KeyCombo.parse(try arguments.string("keys"))
            let repeatCount = min(max(try arguments.optionalInt("repeat") ?? 1, 1), 50)
            // A shortcut may be meant to change what is in front. A plain key is meant for what is there.
            let isShortcut = combo.modifiers.contains(.command) || combo.modifiers.contains(.control)
            let pressed = try await input.press(combo, repeatCount: repeatCount,
                                                shouldAbort: isShortcut ? stopped : watchingFocus(or: stopped))
            guard pressed == repeatCount else {
                return await afterAction("Pressed \(combo.displayString) \(pressed) of \(repeatCount) times: \(Self.focusMoved)", settle: 0, stopped: stopped)
            }
            let times = repeatCount > 1 ? " \(repeatCount) times" : ""
            return await afterAction("Pressed \(combo.displayString)\(times).", settle: 0.5, stopped: stopped)

        case .moveMouse:
            let point = try screenPoint(arguments, x: "x", y: "y")
            return await reachingUnderBar([point], stopped: stopped) { stopped in
                await input.glide(to: point, shouldAbort: stopped)
                return await afterAction("Moved the pointer.", settle: 0.5, stopped: stopped)
            }

        case .openApp:
            let name = try appName(arguments)
            let outcome = await Subprocess.run("/usr/bin/open", ["-a", name], timeout: 15)
            if let outcome, outcome.timedOut {
                return await afterAction("\(name) is slow to open and may still be starting.", settle: 0, stopped: stopped)
            }
            guard let outcome, outcome.status == 0 else {
                throw ToolFailure("No application named “\(name)” was found on this Mac.")
            }
            await waitUntilFrontmost(named: name, timeout: 3, stopped: stopped)
            return await afterAction("Opened \(name).", settle: 0.9, stopped: stopped)

        case .openURL:
            let (url, host) = try webAddress(arguments)
            guard NSWorkspace.shared.open(url) else {
                throw ToolFailure("The address could not be opened.")
            }
            return await afterAction("Opened \(host).", settle: 1.8, stopped: stopped)

        case .wait:
            let seconds = min(max(try arguments.optionalDouble("seconds") ?? 1, 0.2), 10)
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline && !stopped() {
                await snooze(min(0.1, max(deadline.timeIntervalSinceNow, 0.01)))
            }
            return await afterAction("Waited.", settle: 0, stopped: stopped)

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
            let answer = await requestApproval(action)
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
                return await afterAction("APPROVED. The user allowed exactly this: “\(action)”.\(scope)", settle: 0, stopped: stopped)
            case .denied:
                return .text("DENIED. The user does not want this done. Do not do it, and do not look for another way to get the same result. Nothing more can be done on the computer during this request: ask what they would like instead, and end your turn.")
            case .noAnswer:
                return .text("NO ANSWER. The user did not respond in time; they may be away. Do not do it. Nothing more can be done on the computer during this request: say what is waiting for their OK, and end your turn.")
            case .cancelled:
                return .failure("The question was withdrawn before the user answered. Do not do it.")
            }
        }
    }

    // MARK: Helpers

    /// With "Before every action" chosen, Wingsuit asks the user itself before
    /// any action Claude did not ask about. The spots it would act on are circled
    /// while the question is up. Returns what to tell Claude if it is not to be done.
    private func askFirst(_ tool: ToolName, name: String, input: JSONValue,
                          stopped: @escaping () -> Bool) async throws -> MCPToolResult? {
        let arguments = ToolArguments(input)
        // Nothing is asked about that would only fail.
        try validate(tool, arguments)
        var spots: [CGPoint] = []
        switch tool {
        case .click, .scroll, .moveMouse:
            spots = [try screenPoint(arguments, x: "x", y: "y")]
        case .drag:
            spots = [try screenPoint(arguments, x: "from_x", y: "from_y"), try screenPoint(arguments, x: "to_x", y: "to_y")]
        default:
            break
        }
        let question = ActionDescriber.approvalQuestion(toolName: name, input: input)
        // Keys go wherever the keyboard is when they are pressed. Should the user go to
        // another app, or click somewhere, while deciding, they would land somewhere else.
        let keyboardMoved = tool == .typeText || tool == .pressKey ? watchingFocus(or: { false }) : nil
        // Looked at all along, not only once the user has answered: a click somewhere
        // else counts, even though the pointer is back on the chat to click Allow.
        let focusWatch: Task<Bool, Never>? = keyboardMoved.map { moved in
            Task { @MainActor in
                while !Task.isCancelled {
                    if moved() { return true }
                    await snooze(0.1)
                }
                return false
            }
        }
        if !spots.isEmpty {
            overlay.showHighlights(spots.map { HighlightItem(point: overlayPoint($0), label: "", clickCompletesStep: false) })
            onHighlightsChanged()
        }
        let answer = await requestApproval(question)
        focusWatch?.cancel()
        let movedMeanwhile = await focusWatch?.value ?? false
        if !spots.isEmpty {
            overlay.clearHighlights()
            onHighlightsChanged()
        }
        Log.write("Approval before \(tool.rawValue): \(answer)")
        if stopped() { return .failure(Self.stoppedMessage) }
        switch answer {
        case .allowed:
            if let keyboardMoved, movedMeanwhile || keyboardMoved() {
                Log.write("Not done: the keyboard went elsewhere while the user decided")
                return .failure("Not done: while the user was deciding, another app came to the front or they clicked somewhere, so the keys would have gone somewhere else. Take a screenshot to see where things stand, then do it again if it is still right.")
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
    private func watchingFocus(or stopped: @escaping () -> Bool) -> () -> Bool {
        var before = keyboardFocus()
        return { [weak self] in
            guard let self, !stopped() else { return true }
            let now = self.keyboardFocus()
            if now == before { return false }
            // The floating bar never takes the keyboard while Claude is working, so a click on it does no harm.
            if now.app == before.app, self.isUnderBar(self.input.pointerLocation()) {
                before = now
                return false
            }
            return true
        }
    }

    /// Runs an action that may have to reach something under the floating bar.
    ///
    /// The bar lets clicks through only while it covers one of these points. At
    /// any other time a click on the bar must stay one: it is how the user
    /// presses Stop. The bar grows and shrinks while Claude works, so where it
    /// is gets looked at before every step, along with `stopped`.
    private func reachingUnderBar<Result>(_ points: [CGPoint], stopped: @escaping () -> Bool,
                                          _ action: (_ stopped: @escaping () -> Bool) async -> Result) async -> Result {
        letThroughBar(points.contains(where: isUnderBar))
        defer { letThroughBar(false) }
        return await action { [weak self] in
            if let self { self.letThroughBar(points.contains(where: self.isUnderBar)) }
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
    private func workOn(_ display: CGDirectDisplayID) {
        if displayID != display {
            displayID = display
            // Coordinates from a picture of the other display mean nothing here.
            lastMapping = nil
        }
        let hadCircles = overlay.hasHighlights
        overlay.use(display)
        if hadCircles, !overlay.hasHighlights { onHighlightsChanged() }
    }

    private func capture(stopped: @escaping () -> Bool) async throws -> Screenshot {
        do {
            let shot = try await capturer.capture(displayID: displayID, shouldAbort: stopped)
            // Taking the picture takes a moment. It must not count for a request that began since.
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            workOn(shot.displayID)    // the main display, if the wanted one has been unplugged
            lastMapping = shot.mapping
            return shot
        } catch let error as CaptureError {
            if stopped() { throw ToolFailure(Self.stoppedMessage) }
            if case .notPermitted = error { onPermissionProblem() }
            throw ToolFailure(error.description)
        }
    }

    private func screenshotResult(_ lead: String, _ shot: Screenshot) throws -> MCPToolResult {
        guard let jpeg = shot.jpegData() else {
            throw ToolFailure("The screenshot could not be encoded.")
        }
        let size = "\(shot.mapping.imageWidth)×\(shot.mapping.imageHeight)"
        imagesReturned += 1
        var caption = "\(lead), \(size) pixels. Coordinates are pixels in this image, from its top-left corner."
        let displays = Displays.all()
        if displays.count > 1, let index = displays.firstIndex(of: shot.displayID) {
            caption += " This is display \(index + 1) of \(displays.count). If what you need is not on it, call screenshot with another display number."
        }
        return MCPToolResult(content: [
            .text(caption),
            .image(base64: jpeg.base64EncodedString(), mimeType: "image/jpeg"),
        ], isError: false)
    }

    /// Lets the screen settle after an action, then reports it with a fresh screenshot.
    private func afterAction(_ summary: String, settle: Double, stopped: @escaping () -> Bool) async -> MCPToolResult {
        await snooze(settle)
        if stopped() {
            return .failure("\(summary) \(Self.stoppedMessage)")
        }
        do {
            let shot = try await capture(stopped: stopped)
            return try screenshotResult("\(summary) The screen now", shot)
        } catch let failure as ToolFailure {
            if stopped() { return .failure("\(summary) \(Self.stoppedMessage)") }
            return .text("\(summary) A screenshot could not be taken afterwards: \(failure.message)")
        } catch {
            return .text("\(summary) A screenshot could not be taken afterwards.")
        }
    }

    /// Converts coordinates from the latest screenshot into a point on the screen.
    private func screenPoint(_ arguments: ToolArguments, x xKey: String, y yKey: String) throws -> CGPoint {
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
    private func overlayPoint(_ screenPoint: CGPoint) -> CGPoint {
        let origin = Displays.bounds(displayID).origin
        return CGPoint(x: screenPoint.x - origin.x, y: screenPoint.y - origin.y)
    }

    // MARK: Arguments

    /// The checks `perform` makes before it does anything, made before the user is asked.
    /// Coordinates are checked where the spots to circle are worked out.
    private func validate(_ tool: ToolName, _ arguments: ToolArguments) throws {
        switch tool {
        case .click:
            _ = try mouseButton(arguments)
            _ = try arguments.optionalInt("clicks")
            _ = try clickFlags(arguments)
        case .scroll:
            _ = try scrollDirection(arguments)
            _ = try arguments.optionalInt("amount")
        case .typeText:
            _ = try textToType(arguments)
            _ = try arguments.optionalBool("press_enter")
        case .pressKey:
            // Also whether this keyboard has the key at all.
            _ = try input.resolve(try KeyCombo.parse(try arguments.string("keys")))
            _ = try arguments.optionalInt("repeat")
        case .openApp:
            _ = try appName(arguments)
        case .openURL:
            _ = try webAddress(arguments)
        case .drag, .moveMouse, .screenshot, .wait, .highlight, .clearHighlights, .requestApproval:
            break
        }
    }

    private func mouseButton(_ arguments: ToolArguments) throws -> MouseButton {
        let name = try arguments.optionalString("button")?.lowercased() ?? "left"
        guard let button = MouseButton(rawValue: name) else {
            throw ToolFailure("button must be left, right or middle.")
        }
        return button
    }

    private func scrollDirection(_ arguments: ToolArguments) throws -> String {
        let direction = try arguments.string("direction").lowercased()
        guard ToolCatalog.scrollDirections.contains(direction) else {
            throw ToolFailure("direction must be up, down, left or right.")
        }
        return direction
    }

    private func textToType(_ arguments: ToolArguments) throws -> String {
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

    private func appName(_ arguments: ToolArguments) throws -> String {
        var name = try arguments.string("name").trimmed
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        guard !name.isEmpty, name.count <= 100, !name.hasPrefix("-"),
              !name.contains("/"), !name.contains("\0") else {
            throw ToolFailure("Give the application's name, such as Safari.")
        }
        return name
    }

    private func webAddress(_ arguments: ToolArguments) throws -> (url: URL, host: String) {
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
            let front = NSWorkspace.shared.frontmostApplication?.localizedName?.lowercased() ?? ""
            if !front.isEmpty && (front == wanted || front.contains(wanted) || wanted.contains(front)) { return }
            if stopped() { return }
            await snooze(0.1)
        }
    }

    // MARK: Used by the self-test

    /// Pretends that every request starts with a screenshot like this one. Always nil in the app itself.
    var mappingForTesting: ScreenMapping?
}
