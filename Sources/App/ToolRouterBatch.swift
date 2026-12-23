import AppKit

/// do_actions: a few actions in one tool call, with one screenshot at the end.
/// Each action goes through the same rules as it would by itself.
extension ToolRouter {
    /// Where a list stands after one of its actions.
    private enum StepEnd {
        case next
        case finished(MCPToolResult)
    }

    static let displayChangedMessage = "The display has changed since the last screenshot. Take a new screenshot first."

    /// `coveredByApproval`: the user has just allowed what Claude asked about,
    /// which with "Before every action" covers a list of one action only.
    func doActions(_ input: JSONValue, coveredByApproval: Bool, useID: String?,
                   stopped: @escaping () -> Bool) async -> MCPToolResult {
        // The whole list is checked before anything is done.
        let steps: [ActionBatch.Step]
        do {
            steps = try ActionBatch.steps(from: input)
        } catch {
            return .failure("Nothing was done: \(Self.explanation(of: error))")
        }
        // What was done, in order: the history shows each action of the list, and how far it got.
        var done: [String] = []
        var failedAt: Int?
        defer {
            if let useID { listProgress[useID] = ActionBatch.Progress(done: done.count, failedAt: failedAt) }
        }
        var spots: [CGPoint] = []
        var stepSpots: [[CGPoint]] = []
        for (index, step) in steps.enumerated() {
            do {
                stepSpots.append(try spotsAfterChecking(step))
                spots += stepSpots[index]
            } catch {
                return .failure("Nothing was done. " + ActionBatch.problem(at: index, step, Self.explanation(of: error)))
            }
        }
        Log.write("A list of \(steps.count) actions")
        // Waiting is not an action: like a wait by itself, it is neither asked about nor counted.
        let actions = steps.filter { $0.tool.operatesComputer }.count

        // With "Before every action" chosen, the user is asked once, about the whole list.
        let mustAsk = { [weak self] in
            self?.askLevel == .everyAction && actions > 0 && !(coveredByApproval && actions == 1)
        }
        let asked = mustAsk()
        // Keys that come before anything moves the keyboard go wherever it is now.
        var keysFirst = false
        for step in steps {
            if ActionBatch.sendsKeys(step) { keysFirst = true }
            if keysFirst || ActionBatch.movesKeyboard(step) { break }
        }
        // Nothing is asked about that would be refused, as for an action by itself: the spots of the
        // list, and the keys that go where the keyboard is now. Each action is checked again as it is
        // done: the screen may have changed by then.
        if asked {
            let firstKeys = keysFirst ? steps.firstIndex(where: ActionBatch.sendsKeys) : nil
            for (index, step) in steps.enumerated() where ActionBatch.spotCount(step) > 0 || index == firstKeys {
                let arguments = ToolArguments(step.arguments)
                let refusal: String?
                do {
                    refusal = try offLimitsRefusal(step.tool, arguments, points: stepSpots[index])
                        ?? ownWindowRefusal(step.tool, points: stepSpots[index])
                } catch {
                    refusal = Self.explanation(of: error)
                }
                if let refusal { return .failure("Nothing was done. " + ActionBatch.problem(at: index, step, refusal)) }
            }
        }
        if asked, let refusal = await ask(ActionDescriber.listQuestion(input), circling: circles(for: steps, at: spots),
                                          watchingKeys: keysFirst, before: "a list", useID: useID, stopped: stopped) {
            return refusal
        }

        // The places in the list are in the latest screenshot, of this display.
        let display = displayID
        let mapping = lastMapping
        var displayChanged = false
        pictureBeforeList = lastPicture
        defer { (waitPlace, pictureBeforeList) = (.byItself, nil) }
        // To tell whether the list brings an off-limits app forward (ToolRouter+OffLimits.swift).
        let appsBefore = appsInFront()
        /// Ends the list before its end, saying how far it got. Should an action of the list have
        /// brought an off-limits app forward, it is hidden again, and Claude is told.
        func stop(_ reason: String, partly: Bool = false) async -> MCPToolResult {
            await tellingOfOffLimitsApp(broughtForwardSince: appsBefore,
                                        await stopHere(done, of: steps.count, reason, partly: partly, useID: useID, stopped: stopped),
                                        stopped: stopped)
        }

        // While set, true once keys would no longer go where the list means them to: since the
        // list began, or since an action of its own last put the keyboard somewhere, another app
        // has come to the front, or the user has clicked somewhere. Waits and scrolls included:
        // it is looked at all along (KeysWatch).
        var keysGoTo: KeysWatch?
        defer { keysGoTo?.stop() }
        // Moved somewhere by the list (move_mouse), the pointer rests there through the actions after it,
        // for what shows only while it does, until one of them needs it or types, or the list is over.
        // Should the user use the mouse meanwhile, the list ends at the next action that needs the
        // pointer (`usingPointer`): what showed may have closed, and it would click whatever is there now.
        defer { self.input.lending.endHold() }
        if keysFirst {
            guard await handKeyboardBack() else {
                Log.write("Not done: a Wingsuit window has the keyboard")
                return await stop(Self.keyboardIsOursMessage)
            }
            keysGoTo = KeysWatch(watchingFocus(or: stopped))
        }
        for (index, step) in steps.enumerated() {
            // The user is saying something: the list waits. Once there are words for Claude, it ends here.
            if index > 0, let said = await givingWayInList(stopped: stopped) { return await stop(said) }
            // Planned for the app that was in front, the rest of the list would go wherever an
            // off-limits app came forward. It is hidden again when that is the list's doing.
            if index > 0, let came = await offLimitsAppCameForward(since: appsBefore, waitsForOpening: false, stopped: stopped) {
                return await stopHere(done, of: steps.count, came.hidden ? OffLimits.hiddenAgain(came.app.name) : OffLimits.cameForward(came.app.name),
                                      useID: useID, stopped: stopped)
            }
            let operates = step.tool.operatesComputer
            if let refusal = (operates ? refusalToAct(step.tool, useID) : nil) ?? (stopped() ? .failure(Self.stoppedMessage) : nil)
                ?? (operates ? countAction() : nil) {
                return await stop(refusal.firstText)
            }
            if operates, !asked, mustAsk() {
                return await stop("The user has just chosen to be asked before every action, so the rest was not done. Do the rest again: Wingsuit asks the user first.")
            }
            // Places worked out from a screenshot of a display as it no longer is would be off.
            if ActionBatch.spotCount(step) > 0, displayChanged || displayID != display || lastMapping != mapping {
                Log.write("Not done: the display changed during a list")
                return await stop(Self.displayChangedMessage)
            }
            if ActionBatch.sendsKeys(step) || step.tool == .chooseMenu, !(await handKeyboardBack()) {
                Log.write("Not done: a Wingsuit window has the keyboard")
                return await stop(Self.keyboardIsOursMessage)
            }
            if ActionBatch.sendsKeys(step) {
                // Typing over a selection: only into the app it is in, checked just before the keys go.
                if let elsewhere = keysGoElsewhere() {
                    Log.write("Not done: the app with the selection is no longer in front")
                    return await stop(elsewhere)
                }
                if let watch = keysGoTo, watch.check() {
                    Log.write("Not done: the keyboard went elsewhere during a list")
                    return await stop("Not done: \(Self.focusMoved)")
                }
                if keysGoTo == nil { keysGoTo = KeysWatch(watchingFocus(or: stopped)) }
            }
            let isLast = index == steps.count - 1
            let keysLater = steps[(index + 1)...].contains(where: ActionBatch.sendsKeys)
            let end: StepEnd
            let watch = keysGoTo
            waitPlace = ActionBatch.waitPlace(at: index, in: steps)
            do {
                end = try await act(step.tool, ToolArguments(step.arguments), keysGoTo: watch.map { watch in { watch.check() } },
                                    stopped: stopped) { outcome, stopped in
                    switch outcome {
                    case .notDone(let message):
                        return .finished(await stop(message))
                    case .cutShort(let summary):
                        return .finished(await stop(summary, partly: true))
                    case .done(let summary, let settle):
                        done.append(summary)
                        if isLast {
                            let result = await self.afterAction(Self.account(done, of: steps.count), settle: settle, stopped: stopped)
                            return .finished(await self.tellingOfOffLimitsApp(broughtForwardSince: appsBefore, result, stopped: stopped))
                        }
                        // The keyboard is where this action put it. A click from now on is not its own.
                        let clicks = keysLater && ActionBatch.movesKeyboard(step) ? self.keyboardFocus().clicks : nil
                        if let rule = ActionBatch.settleRule(after: step, before: steps[index + 1], pointed: settle),
                           !(await self.settleBetween(rule, on: display, as: mapping, stopped: stopped)) {
                            displayChanged = true
                        }
                        if let clicks {
                            // Whatever app is in front once the screen has settled is where the
                            // action took the keyboard: the keys after it go there, and only there.
                            keysGoTo?.stop()
                            keysGoTo = KeysWatch(self.watchingFocus(from: KeyboardFocus(app: self.keyboardFocus().app, clicks: clicks),
                                                                    or: stopped))
                        }
                        return .next
                    }
                }
            } catch {
                failedAt = index
                return await stop(Self.explanation(of: error))
            }
            if case .finished(let result) = end {
                Log.write("Did \(done.count) of \(steps.count) actions")
                return result
            }
        }
        return .failure("Nothing was done: the list is empty.")
    }

    /// The checks an action of a list makes before anything is done, the same as
    /// by itself, and the spots on the screen it works on.
    private func spotsAfterChecking(_ step: ActionBatch.Step) throws -> [CGPoint] {
        try validate(step.tool, ToolArguments(step.arguments))
        return try spots(of: step)
    }

    /// Gives the screen a moment between two actions, by the rule, until it looks still.
    /// Returns false once a picture shows that the display the list works on has changed.
    private func settleBetween(_ rule: SettleRule, on display: CGDirectDisplayID, as mapping: ScreenMapping?,
                               stopped: @escaping () -> Bool) async -> Bool {
        let start = Date()
        var changed = false
        do {
            _ = try await settledPicture(rule, stopped: stopped) { [self] in
                do {
                    return try await glance(at: display, as: mapping, stopped: stopped)
                } catch let error as DisplayChanged {
                    changed = true
                    throw error
                }
            }
        } catch {
            // Without pictures to go by, the whole moment.
            if !changed, !stopped() { await snooze(rule.maximum - Date().timeIntervalSince(start)) }
        }
        return !changed
    }

    /// Ends the list before its end: how far it got, then why it ends there. Once
    /// something has been done, Claude also sees the screen as it is now.
    private func stopHere(_ done: [String], of total: Int, _ reason: String, partly: Bool = false, useID: String?,
                          stopped: @escaping () -> Bool) async -> MCPToolResult {
        let lead = Self.account(done, of: total)
        if stopped() {
            let reason = reason.contains(Self.stoppedMessage) ? reason : "\(reason) \(Self.stoppedMessage)"
            return .failure("\(lead) Then: \(reason)")
        }
        guard partly || !done.isEmpty else { return .failure("\(lead) Then: \(reason)") }
        // Not a failure for Claude, which goes on from what it sees, but not done either.
        noteEndedEarly(useID)
        return await afterAction("\(lead) Then: \(reason)", settle: .none, stopped: stopped)
    }

    /// "Did 2 of 4: 1. Clicked. 2. Typed the text."
    static func account(_ done: [String], of total: Int) -> String {
        let list = done.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: " ")
        if done.count == total, total == 1, let only = done.first { return only }
        if done.count == total { return "Did all \(total) actions: \(list)" }
        if done.isEmpty { return "Did 0 of \(total)." }
        return "Did \(done.count) of \(total): \(list)"
    }

    static func explanation(of error: Error) -> String {
        switch error {
        case let failure as ToolFailure: return failure.message
        case let described as CustomStringConvertible: return described.description
        default: return error.localizedDescription
        }
    }
}

private extension MCPToolResult {
    /// The words of a result, without its pictures.
    var firstText: String {
        content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
    }
}
