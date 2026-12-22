import AppKit

// The user's pointer and Claude's own cursor, around every action that needs the pointer: a
// click, a drag, a scroll, or moving it somewhere. See PointerLending.swift and ClaudeCursor.swift.

extension ToolRouter {
    static let userHasMouseMessage = "Not done: the user is using the mouse, in the middle of a click or a drag of their own, so the pointer was left to them. If it is still right, do it again in a moment."
    static let movedByUserMessage = "Not done: the user was using the mouse just then, and what was at that spot has moved, or may have changed. Go by this screenshot, and do it again if it is still right."
    /// What showed while the pointer rested somewhere may be what the next action of a list is for.
    static let hoverDisturbedMessage = "Not done: the user has used the mouse since the pointer was moved there, so what showed there may have closed. Go by this screenshot, and do it again if it is still right."
    static let hoverDisturbedNote = "The user used the mouse meanwhile, so the pointer went back to them, and what showed while it rested there may have closed."

    /// What came of borrowing the user's pointer for an action.
    enum PointerUse<Result> {
        /// The action had it, and how that ended.
        case used(Result)
        /// Nothing was done, and why.
        case notUsed(ActOutcome)
    }

    /// Carries out an action with the user's pointer, borrowed for as long as it takes: hidden
    /// meanwhile, and given back a moment after, which nothing waits for. Claude's cursor sets out
    /// as the action begins, and never holds it up.
    ///
    /// Right before that, the spots are checked for off-limits apps and Wingsuit's own windows.
    /// The user's own click or drag comes first: it is waited for, a few seconds at most. If it was
    /// in a window that the action is for, nothing is done: Claude looks again first. The same goes
    /// once the user has used the mouse since the list had the pointer rest somewhere (move_mouse).
    ///
    /// - Parameters:
    ///   - points: the spots on the screen the action works on. The cursor goes to the first.
    ///   - inPlace: that is any place in the app, for what has none of its own: Claude's cursor doesn't go there.
    ///   - resting: the pointer stays at the first until something else is done (`PointerLending.hold`).
    ///   - rest: how long the pointer stays where the action left it before it goes back.
    ///   - action: asks its `stopped` before it does anything, and along the way.
    func usingPointer<Result>(for tool: ToolName, _ arguments: ToolArguments, at points: [CGPoint], inPlace: Bool = false, resting: Bool = false,
                              givingBackAfter rest: Double = PointerLoan.restAfterAction, stopped: @escaping () -> Bool,
                              _ action: (_ stopped: @escaping () -> Bool) async -> Result) async throws -> PointerUse<Result> {
        let deadline = Date().addingTimeInterval(input.lending.longestWait)
        while true {
            if let refusal = try offLimitsRefusal(tool, arguments, points: points) ?? ownWindowRefusal(tool, points: points) {
                return .notUsed(.notDone(refusal))
            }
            if !input.lending.isFree, !stopped() {
                let windows = windowsInFront(at: points)
                let waited = await input.lending.waitUntilFree(by: deadline, shouldAbort: stopped)
                if stopped() { continue }
                if waited == .notFree {
                    Log.write("Not done: the user is clicking or dragging")
                    return .notUsed(.cutShort(Self.userHasMouseMessage))
                }
                // What Claude aims at may just have been dragged somewhere else, or covered. Or the user
                // has clicked in that very window, and what Claude chose there is no longer chosen.
                if waited == .free(userPressed: true), windowsInFront(at: points) != windows || userHasJustUsed(windows) {
                    Log.write("Not done: the user has just used the window at the spot")
                    return .notUsed(.cutShort(Self.movedByUserMessage))
                }
                continue    // things may have changed meanwhile: checked once more
            }
            if !stopped(), input.lending.restWasDisturbed() {
                Log.write("Not done: the user used the mouse while the pointer rested somewhere")
                input.lending.endHold()    // said here, and not once more
                return .notUsed(.cutShort(Self.hoverDisturbedMessage))
            }
            // Nil if the user pressed a button, or took back a pointer that rested, at the last moment.
            let result: Result? = await reachingUnderBar(points, restingAt: resting ? points.first : nil, stopped: stopped) { stopped in
                // Stopped by now, the action sees that for itself, and nothing has to be borrowed.
                if stopped() { return await action(stopped) }
                guard !input.lending.restWasDisturbed(), input.borrowPointer() else { return nil }
                defer { if !input.lending.isHeld { input.lending.giveBack(after: rest) } }
                if inPlace {
                    saysWhatItDoes(tool, arguments)
                } else if let spot = points.first {
                    let words = ActionLabel.words(tool, arguments)
                    onActing(words)
                    // A drag sets out from there once its button has been held for a moment.
                    let limit = tool == .drag ? InputController.restBeforePress + InputController.holdBeforeDrag : CursorGlide.slowest
                    overlay.point(at: overlayPoint(spot), within: limit, saying: words)
                }
                return await action(stopped)
            }
            if let result { return .used(result) }
        }
    }

    /// Says what Claude does now that needs no pointer, such as typing: in the chat's status line, and beside
    /// Claude's cursor if it has one by now. `seconds`: how long it goes on.
    func saysWhatItDoes(_ tool: ToolName, _ arguments: ToolArguments, lasting seconds: Double = 0) {
        let words = ActionLabel.words(tool, arguments)
        onActing(words)
        overlay.cursor.say(words, lasting: seconds)
    }

    /// The window in front at each spot, leaving out Wingsuit's own, such as its chat and the overlay.
    func windowsInFront(at spots: [CGPoint]) -> [SpotsLook.Window?] {
        let me = ProcessInfo.processInfo.processIdentifier
        let lookup = AppLookup.current
        return spots.map { spot in
            lookup.windows(at: spot).first { $0.processID != me }.map { SpotsLook.Window(number: $0.windowID, frame: $0.frame) }
        }
    }

    /// Whether the user's last press was in one of these windows, or they let go in one of them of
    /// what they dragged from somewhere else. Not on Wingsuit's own windows, such as on Allow.
    private func userHasJustUsed(_ windows: [SpotsLook.Window?]) -> Bool {
        // A press that was made before Wingsuit began to listen could have been anywhere.
        guard let press = input.mouse.presses.last else { return true }
        guard case .elsewhere(let pressed) = press.target else { return false }
        let letGo = windowsInFront(at: [input.pointerLocation()]).first??.number
        return windows.contains { $0?.number == pressed || $0?.number == letGo }
    }

    /// What Claude hears with the picture after an action or a list, if the user has used the mouse
    /// while the pointer rested somewhere: once.
    func noteOnDisturbedHover() -> String {
        guard input.lending.restWasDisturbed() else { return "" }
        input.lending.endHold()
        return " " + Self.hoverDisturbedNote
    }

    /// Claude's cursor goes, and a pointer Claude left resting somewhere is the user's again: the
    /// request is over or stopped, the user is away, or it is their turn to answer a question.
    func putPointersAway() {
        overlay.cursor.leave()
        input.lending.endHold()
    }
}
