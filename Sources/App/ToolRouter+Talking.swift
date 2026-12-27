import Foundation

// The user comes first: while they are saying something to Claude, or typing it in the chat, nothing more is started on
// the Mac. Once they have said it, what Claude was about to do is not done, and Claude reads their words before it does
// anything else. See TalkGate.swift, and Additions.swift for how the words reach Claude.

extension ToolRouter {
    private static let itFollows = "It follows this result, marked \(Prompts.additionTag)."
    /// Why an action was not done, or not finished: there are words of the user's Claude hasn't read.
    static let userSpoke = "the user has just said something more. \(itFollows) Read it before you do anything else, then do this again only if it is still right."
    static let userSpokeMessage = "Not done: \(userSpoke)"
    /// The same, of something that was under way: part of it may be done.
    static let userSpokeMidway = "the user has just said something more. \(itFollows) Read it before you do anything else, then do only what is left of this, if it is still right."
    static let userSpokeMidwayMessage = "Not done: \(userSpokeMidway)"
    /// The same, while the user is still at it, or is about to begin, with the keyboard in the chat's text field.
    static let userStillTalks = "the user is telling you something right now, which you will get once they are done. Until then, do nothing on the computer: call wait. If nothing has come after you have waited twice, go on."
    static let userStillTalksMessage = "Not done yet: \(userStillTalks)"
    /// Why keys ended part-way when the user only opened the chat, which took the keyboard, and has said nothing.
    static let userOnlyLooked = "the user opened Wingsuit's chat to see how it is going, and the keyboard went there. They have said nothing, so go on: do only what is left of this."
    /// Added to a result that says something else.
    static let wordsFollow = "The user has just said something more. \(itFollows) Take it into account before you go on."
    /// Added when the user said no to something, and more than that.
    static let wordsFollowNo = "But the user said more than no. \(itFollows) Go by that instead of ending your turn: once you have read it, you can act again."
    /// Added after what helpers report who were stopped because the user said no.
    static let tellWhatIsDone = "Tell the user what is done and what isn't."

    /// A tool call from Claude. It waits while the user is saying something; and just before it is answered, what they
    /// said goes to Claude Code, which gives it to Claude along with the answer.
    func answer(name: String, arguments: JSONValue, useID: String? = nil) async -> MCPToolResult {
        let serial = turnSerial
        let over = { [weak self] in self.map { $0.isCancelled || !$0.isTurnActive || $0.turnSerial != serial } ?? true }
        var result: MCPToolResult?
        if let tool = ToolName(rawValue: name), !talk.isQuiet(sharingKeyboard: !leavesUserAlone(tool)), !over() {
            result = await givingWay(tool, arguments, useID: useID, unless: over)
        }
        let answer: MCPToolResult
        if let result { answer = result } else { answer = await call(name: name, arguments: arguments, useID: useID) }
        guard !over() else { return answer }
        let whole = withReports(answer)
        guard talk.hasWordsForClaude else { return whole }
        return await withWords(whole, useID: useID)
    }

    /// The answer to a tool call, with what helpers report that have ended meanwhile.
    private func withReports(_ result: MCPToolResult) -> MCPToolResult {
        // Of something that failed, Claude Code may pass on the first words alone. The reports wait for the next answer then.
        guard !result.isError else { return result }
        let reports = takeHelperReports()
        guard !reports.isEmpty else { return result }
        let goesOn = !wasRefused || talk.hasWordsForClaude
        return MCPToolResult(content: result.content + reports + (goesOn ? [] : [.text(Self.tellWhatIsDone)]), isError: false)
    }

    /// Waits while the user is saying something. Returns what to tell Claude if the call is not to be carried out: Claude
    /// decided on it without having read what they said.
    private func givingWay(_ tool: ToolName, _ arguments: JSONValue, useID: String?, unless over: () -> Bool) async -> MCPToolResult? {
        let verdict = await talk.waitForUser(sharingKeyboard: !leavesUserAlone(tool), unless: over)
        if talk.additions.areUnread, let useID {
            // Which message of Claude's the call came in tells whether Claude had read the words by then. That comes by
            // another way than the call itself, so either can be first.
            let deadline = Date().addingTimeInterval(1)
            while talk.additions.areUnread, !talk.additions.isAnnounced(useID), !over(), Date() < deadline { await snooze(0.005) }
        }
        // Looking and waiting do nothing on the Mac: done as asked, and the words go along with a picture of how things are now.
        let doesNothing = tool == .doActions ? !ActionBatch.operatesComputer(arguments) : tool.onlyLooks
        guard !over(), !doesNothing else { return nil }
        let message: String
        if talk.hasWordsForClaude {
            message = Self.userSpokeMessage
        } else if verdict == .tellClaude {
            message = Self.userStillTalksMessage
        } else {
            return nil
        }
        noteEndedEarly(useID)
        Log.write("Not done: \(tool.rawValue), as the user \(talk.hasWordsForClaude ? "has just said" : "is saying") something")
        return .text(message)
    }

    /// The answer to a tool call, with word of what the user said, which Claude Code is handed first.
    private func withWords(_ result: MCPToolResult, useID: String?) async -> MCPToolResult {
        await talk.handOver()
        guard talk.additions.areUnread else { return result }    // it could not be handed over after all
        let said = result.content.contains { if case .text(let text) = $0 { return text.contains(Prompts.additionTag) } else { return false } }
        guard !said else { return result }
        return MCPToolResult(content: result.content + [.text(wasRefused ? Self.wordsFollowNo : Self.wordsFollow)], isError: result.isError)
    }

    /// Whether what a tool call does now needs neither the keyboard nor the screen the user has before them: Claude works in an
    /// app in the background, and they are in another. Then it goes on while they type in the chat, which has the keyboard.
    /// What is for the user, such as a question, and all that Claude does where they are themselves waits for them.
    func leavesUserAlone(_ tool: ToolName) -> Bool {
        switch tool {
        case .bringToFront, .requestApproval: return false
        case .useApp, .startHelper, .waitForHelpers: return true
        default:
            if let place = background.place, goesToBackground(tool) { return !background.front.userIsIn(place.app.processID, backgroundHooks) }
            return background.isBeside && !tool.usesScreen
        }
    }

    /// Between two actions of a list: waits while the user is saying something. Returns why the list ends here, if it does.
    /// Likewise right before what an action has been getting ready for, such as a menu item, by itself or in a list.
    /// `leavingUserAlone`: see `leavesUserAlone`.
    func givingWayInList(leavingUserAlone: Bool = false, stopped: () -> Bool) async -> String? {
        // What they say is for the lead. A helper only waits until that has read it.
        if let helper {
            await helper.giveWay(unless: stopped)
            return nil
        }
        guard !talk.isQuiet(sharingKeyboard: !leavingUserAlone) else { return nil }
        let verdict = await talk.waitForUser(sharingKeyboard: !leavingUserAlone, unless: stopped)
        if stopped() { return nil }
        if talk.hasWordsForClaude { return Self.userSpokeMidwayMessage }
        return verdict == .tellClaude ? Self.userStillTalksMessage : nil
    }

    /// What a list of changes to files does before its next one, while it goes on by itself: the same as a list of actions.
    func paceOfFiles() -> FileRunner.Pace {
        switch talk.nextOfList(sharingKeyboard: !leavesUserAlone(.changeFiles)) {
        case .goAhead: return .goOn
        case .wait: return .wait
        case .tellClaude: return .end
        }
    }

    /// Why keys that are going, one after another, end part-way for the user, if they do.
    var whyKeysGiveWay: String? {
        if talk.hasWordsForClaude { return Self.userSpokeMidway }
        guard talk.gaveUpWaiting else { return nil }
        return talk.userOnlyLooked ? Self.userOnlyLooked : Self.userStillTalks
    }

    /// True once keys end part-way for the user, or `stopped` is.
    func givingWay(or stopped: @escaping () -> Bool) -> () -> Bool {
        { [weak self] in self?.whyKeysGiveWay != nil || stopped() }
    }
}
