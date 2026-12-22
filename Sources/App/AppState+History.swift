import AppKit

// The request history, saved requests and done notifications, as the rest of the app uses them.

/// What the history and saved requests need from parts of the app that show windows and
/// dialogs, or use the clipboard. The app supplies them (see HistoryDialogs); the self-test
/// puts stand-ins in their place. Until then nothing is shown and everything is declined.
struct HistoryUI {
    var openHistory: () -> Void = {}
    /// Asks for a saved request's name, words and mode. Nil if the user cancels.
    var editSavedRequest: (SavedRequestDraft) -> SavedRequestDraft? = { _ in nil }
    /// Turning history off: whether to delete what has been kept.
    var askToTurnOffHistory: (_ count: Int) -> HistoryTurnOffChoice = { _ in .cancel }
    var confirmClearHistory: (_ count: Int) -> Bool = { _ in false }
    /// Tells the user something, such as that there is no room for another saved request.
    var inform: (_ title: String, _ message: String) -> Void = { _, _ in }
    /// Puts text on the clipboard.
    var copy: (String) -> Void = { _ in }
    var openNotificationSettings: () -> Void = {}
    var openSettings: () -> Void = {}
}

/// A saved request as the user fills it in.
struct SavedRequestDraft: Equatable {
    enum Purpose: Equatable {
        /// Saving a request from the chat or the history: its words are set.
        case save
        /// Changing a saved one.
        case edit
        /// A new one, from Settings.
        case add
    }

    var purpose: Purpose
    var name: String
    var text: String
    var mode: AssistMode
}

enum HistoryTurnOffChoice: Equatable {
    case deleteHistory, keepHistory, cancel
}

extension AppState {
    /// The app itself, not the self-test nor snapshots: the History window, dialogs, the
    /// clipboard, and the Mac's notifications.
    func installHistoryUI(openSettings: @escaping () -> Void) {
        let window = HistoryWindowController(app: self)
        historyUI = HistoryDialogs.live(app: self, openHistory: { window.show() }, openSettings: openSettings)
        let notifications = SystemNotifications()
        notifications.onClick = { [weak self] id in self?.notifier.clicked(id) }
        notifications.install()
        notifier.poster = notifications
    }

    /// Wires up the history and notifications. Called once, from `start`.
    func startHistoryFeatures() {
        notifier.chatVisibility = { [weak self] in
            guard let panel = self?.panel, panel.isVisible else { return .closed }
            return panel.window.occlusionState.contains(.visible) ? .seen : .unseen
        }
        notifier.onClick = { [weak self] id in
            if id == DoneNotifier.updatedID { self?.updateNoticeClicked() } else { self?.showPanel(focus: true) }
        }
    }

    // MARK: Requests ending

    /// Why a request that was under way when Wingsuit quit didn't finish.
    static let quitNote = "Wingsuit quit before Claude was done."

    /// A request ended, however it did: it goes into the history, and the user hears of it
    /// if they can't see the chat. Called once the chat has come back, if it does.
    /// The next step of a task in "Show me how" is told of only if it went wrong:
    /// the user is doing the task on screen, with the circles to follow. So is a step the user
    /// did while Claude was finishing, as the next one then comes by itself.
    /// `showsStep`: in "Show me how", it ended with a step on the screen for the user to do.
    /// `sounds`: Wingsuit's own sounds for it, which a notification doesn't play over. `holdsNoticeBack`: which
    /// of them play is not known yet, as listening on after the reply is only starting; see `notifier.postHeldBack`.
    func requestEnded(_ outcome: RequestOutcome, reply: String, isNextStep: Bool, showsStep: Bool, sounds: EndOfRequestSounds,
                      holdsNoticeBack: Bool = false) {
        let request = history.currentText
        settleFileChangesInHistory()
        let kept = history.requestEnded(outcome, reply: reply, lists: router.listProgress)
        guard !isNextStep || !outcome.isDone else { return }
        notifier.requestEnded(outcome, reply: reply, request: request, doneSoundPlays: sounds.doneSound,
                              showsStep: showsStep, entryID: kept?.id, quiet: sounds.quietNotification, holdsBack: holdsNoticeBack)
    }

    /// Wingsuit quits in the middle of a request: it goes into the history as one that didn't
    /// finish, and a notification says so if the chat can't be seen.
    func requestEndedAtQuit(_ outcome: RequestOutcome, reply: String) {
        let request = history.currentText
        settleFileChangesInHistory()
        let kept = history.requestEnded(outcome, reply: reply, lists: router.listProgress)
        notifier.requestEndedAtQuit(outcome, reply: reply, request: request, entryID: kept?.id)
    }

    /// Claude Code said which model it is using: the request in progress is kept with that one.
    func modelReportedForHistory() {
        history.modelReported(modelTitle)
    }

    /// Claude asks for the user's OK, and the chat has been brought up for it.
    func approvalAppeared() {
        let id = approval?.id
        notifier.approvalWaiting(request: history.currentText, approvalSoundPlays: playsApprovalSound,
                                 stillWaiting: { [weak self] in id != nil && self?.approval?.id == id })
    }

    // MARK: Running requests again

    /// How long the chat says what to attach or select again, for a request made again.
    static let redoHintSeconds = 30.0

    /// Runs a saved request in its mode, for that request only: the mode the user has chosen stays for
    /// every later one. With the chat closed it stays closed, as for a request spoken with the chat
    /// closed, and the menu bar icon or a notification tells of the answer. It never takes what is
    /// attached in the chat, which is for something else. If Claude is busy, or something isn't set up,
    /// the chat opens and says why. `fromChat`: clicked in the empty chat, where it goes as if typed:
    /// with what is attached there.
    @discardableResult
    func runSavedRequest(_ saved: SavedRequest, fromChat: Bool = false) -> Bool {
        // Nothing starts in the middle of a task the user is showing, nor takes the keyboard from it.
        guard !teachingIsInTheWay() else { return false }
        Log.write("Running a saved request (\(saved.text.count) characters)")
        let requestMode = AssistMode(rawValue: saved.mode) ?? mode
        let plan = RedoPlan.forSaved(text: saved.text, selectionShortcut: selectionHotKey?.title)
        guard plan == .send else { return prepareToRedo(plan, mode: requestMode, name: saved.name) }
        // Something simple needn't wait for Claude to be ready.
        if doInstantly(RequestWords(saved.text), mode: requestMode, takesAttachments: fromChat, spoken: false) { return true }
        guard isReadyForRequest(saved.text, name: saved.name, mode: requestMode) else { return false }
        let words = RequestWords(saved.text, madeAgain: true)
        let sent = fromChat ? send(words, mode: requestMode)
            : sendWithChatClosed(words, mode: requestMode, takesAttachments: false)
        if !sent { whyNotSent(saved.text, mode: requestMode) }
        return sent
    }

    /// "Do Again" in the History window: the same words in the same mode, as if typed in the chat, the
    /// mode for that request only. What is attached in the chat meanwhile is for something else, and
    /// stays. A request that had attachments or selected text isn't sent without them, as Wingsuit
    /// doesn't keep them: the chat opens with its words waiting and says what to attach or select again.
    /// Returns true once it is sent, or waits in the chat for what went with it.
    @discardableResult
    func doAgain(_ entry: HistoryEntry) -> Bool {
        guard !teachingIsInTheWay() else { return false }
        // With what the user added while Claude was working on it: as they wanted it in the end.
        let text = entry.wholeText
        Log.write("Doing a request again (\(text.count) characters)")
        let requestMode = AssistMode(rawValue: entry.mode) ?? mode
        let name = ActionDescriber.preview(entry.text, limit: 40)
        let plan = entry.redoPlan(selectionShortcut: selectionHotKey?.title)
        guard plan == .send else { return prepareToRedo(plan, mode: requestMode, name: name) }
        // Something simple needn't wait for Claude to be ready. The pill, or the chat if it is open, says what was done.
        if doInstantly(RequestWords(text), mode: requestMode, takesAttachments: false, spoken: false) { return true }
        guard isReadyForRequest(text, name: name, mode: requestMode) else { return false }
        showPanel(focus: false)
        let sent = send(RequestWords(text, madeAgain: true), mode: requestMode, takesAttachments: false)
        if !sent { whyNotSent(text, mode: requestMode) }
        return sent
    }

    /// A request made again that needs what went with it, which Wingsuit didn't keep. The chat opens and
    /// says what to attach or select again; the words wait in the text field, in the request's mode for
    /// when the user sends them. Returns whether the request waits in the chat.
    private func prepareToRedo(_ plan: RedoPlan, mode requestMode: AssistMode, name: String) -> Bool {
        if isBusy {
            showPanel(focus: false)
            noteInChat("Claude is still busy, so “\(name)” didn’t start. Try again once it’s done.")
            return false
        }
        switch plan {
        case .send:
            return false
        case .runSaved(let taught, let id):
            showPanel(focus: false)
            // Several can have one name, and one can have been given another since.
            guard let saved = id.map(savedRequests.item(id:)) ?? savedRequests.items.first(where: { $0.name == taught }) else {
                setHint(Hint(text: RedoWording.savedIsGone), seconds: Self.redoHintSeconds)
                return false
            }
            return runSavedRequest(saved)
        case .selectAgain(_, let hint):
            // Not the words in the text field: sent from there, they would skip what the button makes
            // sure of, that the text is still selected and the keys go nowhere else.
            Log.write("A request made with a button for selected text waits for the text to be selected again")
            showPanel(focus: false)
            setHint(Hint(text: hint), seconds: Self.redoHintSeconds)
            return true
        case .attachAgain(let words, let hint):
            guard putInTextField(words, mode: requestMode) else {
                // What the user is writing stays.
                showPanel(focus: true)
                setHint(Hint(text: Self.fieldInUseHint), seconds: Self.redoHintSeconds)
                return false
            }
            Log.write("A request made again waits in the chat for its attachments")
            showPanel(focus: true)
            setHint(Hint(text: hint), seconds: Self.redoHintSeconds)
            return true
        }
    }

    /// When the words of a request made again can't go in the text field, as something else is there.
    static let fieldInUseHint = "There’s already something in the text field. Send or clear it, then click Do Again."

    /// Whether a request can start now. If not, the chat opens and says why.
    private func isReadyForRequest(_ text: String, name: String, mode requestMode: AssistMode) -> Bool {
        if isBusy {
            showPanel(focus: false)
            noteInChat("Claude is still busy, so “\(name)” didn’t start. Try again once it’s done.")
            return false
        }
        setup.refreshPermissions()
        guard setup.isReady else {
            // The checklist says what is missing; the words wait in the text field until then, in their mode.
            putInTextField(text, mode: requestMode)
            showPanel(focus: false)
            return false
        }
        return true
    }

    private func whyNotSent(_ text: String, mode requestMode: AssistMode) {
        putInTextField(text, mode: requestMode)
        showPanel(focus: true)
    }

    // MARK: Dialogs wait for Claude

    /// Whether a dialog must wait until Claude is done. While one is open, the chat's Stop and Allow
    /// buttons can't be clicked, and Claude's typing would take the keyboard from it. The buttons
    /// that open them are off meanwhile; should one get through, the chat says why nothing opened.
    func dialogMustWait(_ why: String) -> Bool {
        guard isBusy else { return false }
        Log.write("A dialog waits until Claude is done")
        showPanel(focus: false)
        noteInChat(why)
        return true
    }

    // MARK: Saving requests

    /// "Save Request…" on one of the user's own messages in the chat. Not for one that had attachments
    /// or selected text: a saved request runs with nothing attached.
    func saveRequestFromChat(rowID: UUID, text: String) {
        guard history.canSave(row: rowID) else {
            historyUI.inform("This request can’t be saved", RedoWording.cantSave)
            return
        }
        offerToSave(text: text, mode: history.mode(forRow: rowID) ?? mode)
    }

    /// "Save Request…" in History. Not for a request that had attachments or selected text.
    func saveHistoryEntry(_ entry: HistoryEntry) {
        guard entry.canBeSaved else {
            historyUI.inform("This request can’t be saved", RedoWording.whyNotSaved(entry.redoPlan(selectionShortcut: nil)))
            return
        }
        offerToSave(text: entry.wholeText, mode: AssistMode(rawValue: entry.mode) ?? mode)
    }

    /// Asks for a name and mode, then saves the request. Returns it once it is saved, or if it was already.
    @discardableResult
    func offerToSave(text: String, mode requestMode: AssistMode) -> SavedRequest? {
        let text = SavedRequest.cleanText(text)
        guard !text.isEmpty, !dialogMustWait("You can save requests once Claude is done.") else { return nil }
        if let existing = savedRequests.existing(text: text, mode: requestMode.rawValue) {
            historyUI.inform("Already saved", "This request is in your saved requests as “\(existing.name)”.")
            return existing
        }
        guard !savedRequests.isFull else {
            tellSavedRequestsAreFull()
            return nil
        }
        let asked = SavedRequestDraft(purpose: .save, name: SavedRequest.defaultName(for: text), text: text, mode: requestMode)
        guard let answer = historyUI.editSavedRequest(asked) else { return nil }
        return add(answer)
    }

    /// "Add…" in Settings.
    @discardableResult
    func addSavedRequest() -> SavedRequest? {
        guard !dialogMustWait("You can add or edit saved requests once Claude is done.") else { return nil }
        guard !savedRequests.isFull else {
            tellSavedRequestsAreFull()
            return nil
        }
        guard let answer = historyUI.editSavedRequest(SavedRequestDraft(purpose: .add, name: "", text: "", mode: mode)) else { return nil }
        return add(answer)
    }

    private func add(_ answer: SavedRequestDraft) -> SavedRequest? {
        switch savedRequests.add(name: answer.name, text: answer.text, mode: answer.mode.rawValue) {
        case .added(let saved):
            return saved
        case .alreadySaved(let existing):
            historyUI.inform("Already saved", "This request is in your saved requests as “\(existing.name)”.")
            return existing
        case .full:
            tellSavedRequestsAreFull()
            return nil
        case .empty:
            return nil
        }
    }

    func tellSavedRequestsAreFull() {
        historyUI.inform("No room for another saved request",
                         "Wingsuit keeps up to \(SavedRequestList.limit) saved requests. Delete one in Settings, under Saved, to make room.")
    }

    /// "Edit…" in Settings: its name, words and mode.
    func editSavedRequest(_ id: UUID) {
        guard let saved = savedRequests.item(id: id),
              !dialogMustWait("You can add or edit saved requests once Claude is done.") else { return }
        let asked = SavedRequestDraft(purpose: .edit, name: saved.name, text: saved.text,
                                      mode: AssistMode(rawValue: saved.mode) ?? mode)
        guard let answer = historyUI.editSavedRequest(asked) else { return }
        // A mode this version doesn't know stays as it was, unless another one was picked.
        let modeKept = AssistMode(rawValue: saved.mode) == nil && answer.mode == asked.mode
        savedRequests.update(id: id, name: answer.name, text: answer.text, mode: modeKept ? saved.mode : answer.mode.rawValue)
    }

    // MARK: History settings and actions

    /// "Keep a history of my requests". Turning it off asks whether to delete what is kept.
    func setKeepsHistory(_ on: Bool) {
        guard on != history.isOn else { return }
        guard !on else {
            history.setOn(true)
            return
        }
        history.loadIfNeeded()
        let count = history.entries.count
        if count > 0 {
            guard !dialogMustWait("You can turn off your history once Claude is done.") else { return }
            switch historyUI.askToTurnOffHistory(count) {
            case .cancel: return
            case .keepHistory: break
            case .deleteHistory: deleteAllHistory()
            }
        }
        history.setOn(false)
    }

    /// "Clear History…", after asking. Also when only a copy of an earlier history file is left.
    func clearHistory() {
        history.loadIfNeeded()
        history.refreshKeptCopies()
        let count = history.entries.count
        guard count > 0 || history.hasKeptCopies, !dialogMustWait("You can clear your history once Claude is done."),
              historyUI.confirmClearHistory(count) else { return }
        deleteAllHistory()
    }

    /// The requests kept, and the notifications about them, which hold their words too.
    private func deleteAllHistory() {
        history.clear()
        notifier.withdrawAll()
    }

    func deleteHistoryEntry(_ id: UUID) {
        history.delete(id)
        notifier.withdrawRequest(entryID: id)
    }

    /// "Copy": the request, what was done, and Claude's reply, as plain text.
    func copyHistoryEntry(_ entry: HistoryEntry) {
        historyUI.copy(HistoryWording.summary(of: entry, when: Self.historyDate(entry.date)))
    }

    /// "Notify me when Claude is done or needs me".
    func setNotifiesWhenDone(_ on: Bool) {
        notifier.setOn(on)
    }

    /// A request's date and time, written out, such as "December 21, 2026 at 3:42 PM".
    static func historyDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}
