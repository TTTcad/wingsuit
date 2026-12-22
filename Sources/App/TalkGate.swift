import Foundation

/// Lets the user have their say while Claude works: whether they are saying or typing something now, which Claude's next
/// action waits for, and what they said, on its way to Claude. The tool router asks it before and after every tool call
/// (ToolRouter+Talking.swift); the app keeps it up to date (AppState+Talking.swift).
@MainActor
final class TalkGate {
    private(set) var floor = Floor()
    /// What the user added to the request in progress.
    var additions = AdditionQueue()

    /// Hands what waits to Claude Code, and is done once it has read all it was handed. Supplied by the app.
    var handOver: () async -> Void = {}
    /// Takes the keyboard back from the chat, where the user may have left it. Supplied by the app.
    var takeKeyboardBack: () async -> Void = {}
    /// Something of Claude's waits for the user, or no longer does.
    var onWaitingChanged: (Bool) -> Void = { _ in }

    /// Seconds on a clock that only goes forward. The self-test can move it on.
    var now: () -> Double = { SpeechController.clock() }
    // The self-test makes these short.
    /// How long an action waits for someone who goes on talking, in seconds.
    var longestWait = Floor.longestWait
    /// How long Claude Code gets to begin a turn it said would follow, or was just handed the words for. It says so as
    /// soon as it does...
    var longestUntilAnotherTurn = 30.0
    /// ...and one of which it is not known whether it follows.
    var longestWhenUnsure = 4.0

    /// Nobody is saying anything, and nothing is on its way: Claude simply goes on. Nothing else is looked at then, so
    /// that nothing ever takes longer for this.
    var isQuiet: Bool { isQuiet(sharingKeyboard: true) }
    /// The same for something that may not need the keyboard the user types with: see `Floor.isTaken`.
    func isQuiet(sharingKeyboard: Bool) -> Bool { additions.isSettled && !floor.isTaken(at: now(), sharesKeyboard: sharingKeyboard) }
    /// Claude has not read something the user said.
    var hasWordsForClaude: Bool { !additions.isSettled }
    /// The user is typing in the chat, or thinking there: the keyboard is not to be taken from them now.
    var isTyping: Bool { floor.isTyping(at: now()) }

    // MARK: What the user does

    /// A request begins: whatever was being said before belongs to it, or is over.
    func requestBegins(messageID: String) {
        floor = Floor()
        additions.begin(messageID: messageID)
        keysWaitSince = nil
        listWaitsSince = nil
        gaveUpWaiting = false
        userOnlyLooked = false
        setWaiting(0)
    }

    /// The user pressed the shortcut, to talk or to open the chat.
    func shortcutPressed() { floor.shortcutPressed(at: now()) }

    /// Wingsuit listens to the user from now on, or is about to.
    func listeningBegan() { floor.talkingBegan() }

    /// `words`: some were made out.
    func heard(words: Bool) { floor.heard(words: words) }

    /// Listening is over, whatever came of it.
    func listeningEnded() { floor.talkingEnded() }

    /// The user did something in the chat's text field, or is about to type in it.
    func typed() { floor.typed(at: now()) }

    /// The user opened the chat, which gets the keyboard, and may type in it.
    func opened() { floor.opened(at: now()) }

    /// The chat has lost the keyboard, what was typed has been sent, or the user lets Claude go on.
    func typingEnded() { floor.typingEnded() }

    // MARK: What waits for them

    private var waiting = 0 {
        didSet { if (waiting > 0) != (oldValue > 0) { onWaitingChanged(waiting > 0) } }
    }

    private func setWaiting(_ count: Int) {
        if waiting != count { waiting = count }
    }

    /// Waits while the user is saying or typing something, or until `over`. Returns what becomes of the action that waited.
    func waitForUser(sharingKeyboard: Bool = true, unless over: () -> Bool) async -> Floor.Verdict {
        let since = now()
        var verdict = floor.verdict(waitingSince: since, now: since, longest: longestWait, sharesKeyboard: sharingKeyboard)
        guard verdict == .wait else { return verdict }
        Log.write("An action waits: the user is saying something")
        waiting += 1
        defer { setWaiting(max(waiting - 1, 0)) }
        while verdict == .wait, !over() {
            await snooze(0.02)
            verdict = floor.verdict(waitingSince: since, now: now(), longest: longestWait, sharesKeyboard: sharingKeyboard)
        }
        return verdict
    }

    /// Since when a list of changes to files waits, which goes on by itself meanwhile.
    private var listWaitsSince: Double?

    /// Whether the next change of such a list may begin. Asked all along, until `listEnded`.
    func nextOfList(sharingKeyboard: Bool) -> Floor.Verdict {
        guard listWaitsSince != nil || !isQuiet(sharingKeyboard: sharingKeyboard) else { return .goAhead }
        guard !hasWordsForClaude else {
            listEnded()
            return .tellClaude
        }
        let now = self.now(), since = listWaitsSince ?? now
        let verdict = floor.verdict(waitingSince: since, now: now, longest: longestWait, sharesKeyboard: sharingKeyboard)
        guard verdict == .wait else {
            listEnded()
            return verdict
        }
        if listWaitsSince == nil {
            waiting += 1
            listWaitsSince = since
        }
        return .wait
    }

    /// It is over, perhaps stopped while it waited.
    func listEnded() {
        guard listWaitsSince != nil else { return }
        listWaitsSince = nil
        setWaiting(max(waiting - 1, 0))
    }

    /// Since when typing under way waits.
    private var keysWaitSince: Double?
    /// Typing under way waited as long as it may, for someone who is still at it: it ends there.
    private(set) var gaveUpWaiting = false
    /// It was for someone who had opened the chat and done nothing in it: as far as Wingsuit knows, they have nothing to say.
    private(set) var userOnlyLooked = false

    /// Whether the next key has to wait. Asked before each.
    func keysMustWait() -> Bool {
        // The usual case, at next to no cost.
        guard keysWaitSince != nil || floor.isTaken(at: now()) else { return false }
        guard !hasWordsForClaude, !gaveUpWaiting else { return keysGoOn() }
        let now = self.now()
        let since = keysWaitSince ?? now
        switch floor.verdict(waitingSince: since, now: now, longest: longestWait) {
        case .wait:
            if keysWaitSince == nil { waiting += 1 }
            keysWaitSince = since
            return true
        case .goAhead:
            // Nothing has come. But someone who is still in the chat's text field may begin any moment, and would do so in the
            // app Claude types in, were the keyboard taken from them now. It is theirs: the typing under way ends instead.
            if floor.isInTextField {
                gaveUpWaiting = true
                userOnlyLooked = floor.onlyLooks
            }
            return keysGoOn()
        case .tellClaude:
            gaveUpWaiting = true
            return keysGoOn()
        }
    }

    @discardableResult
    private func keysGoOn() -> Bool {
        if keysWaitSince != nil {
            keysWaitSince = nil
            setWaiting(max(waiting - 1, 0))
        }
        return false
    }

    /// An action that presses keys starts: what the one before waited for is over.
    func keysBegin() {
        gaveUpWaiting = false
        userOnlyLooked = false
        keysGoOn()
    }

    /// It is over, perhaps stopped while it waited: nothing of it waits any more. Why it ended can still be asked.
    func keysEnded() { keysGoOn() }
}
