import AppKit

// Updates, as the rest of the app sees them: checking for them, when Wingsuit may quit to install one
// of its own, and telling the user, once, that it was updated. Updater.swift does the work for
// Wingsuit, and Setup.swift for Claude Code.

extension AppState {
    /// Starts checking for updates. Only for the app itself: never in the self-test or for snapshots.
    func startUpdates() {
        updater.isIdle = { [weak self] automatic in self?.isIdleForUpdate(automatic: automatic) ?? false }
        updater.chatIsOpen = { [weak self] in self?.panel?.isVisible == true }
        updater.start()
        Task {
            // Just installed: a few seconds without trouble, and the update helper may let go of the old
            // Wingsuit. Should this one not get that far, the helper puts the old one back.
            guard updater.startedMark != nil else { return }
            await snooze(UpdateSchedule.startedAfter)
            updater.confirmStarted()
        }
        Task {
            if updater.reopensChat {
                // The chat was open when Wingsuit quit for the update: it is back as it was, without taking
                // the keyboard. As at login, once Wingsuit has found Claude Code, so the checklist doesn't flash by.
                let deadline = Date().addingTimeInterval(45)
                while !setup.hasCheckedCLI, Date() < deadline { await snooze(0.2) }
                if panel?.isVisible != true { showPanel(focus: false) }
            }
            await announceUpdate()
        }
    }

    /// Check Now in Settings: Wingsuit looks for a newer version of itself, and Claude Code, which new
    /// Claude models come with, for one of its own.
    func checkForUpdates() {
        updater.checkNow()
        setup.askForUpdateLook()
        lookForNewerClaudeCodeIfDue()
        // One that is updated some other way may have been, or may only just have been installed.
        if !setup.cliUpdatesItself { refreshClaudeSoon(askingVersion: true) }
    }

    /// "Check for Updates…" in the menu: Settings shows how the check goes.
    func checkForUpdatesFromMenu() {
        checkForUpdates()
        openSettings(at: .general)
    }

    /// Has a Claude Code that updates itself look for a newer version, if it is time or the user asked.
    /// Called every second, and does nothing while Claude works, while Wingsuit listens, or as Wingsuit
    /// is about to quit for an update of its own.
    func lookForNewerClaudeCodeIfDue() {
        guard phase == .idle, voiceState == .off, !updater.isInstalling, setup.updateLookIsDue() else { return }
        Task { await setup.updateClaudeCodeIfDue() }
    }

    /// Whether something the user was told, such as that Claude left something to them, is still to be seen: as Wingsuit
    /// closes, it goes with the chat, and its Do It Now button. After a day it no longer holds an update back.
    var newsWaitsForTheUser: Bool {
        guard let told = waiting.lastNewsAt.map({ Date().timeIntervalSince($0) }) else { return false }
        let hands = waiting.hands()
        let mayHaveSeen = !waiting.hasNews && min(hands.sinceKey, hands.sinceClick) < told
        return told < (mayHaveSeen ? UpdateSchedule.quietBeforeInstalling : 24 * 3600)
    }

    /// Whether Wingsuit can quit now, to install an update, without getting in the user's way: nothing is
    /// going on, and nothing the user started would be lost. `automatic`: by itself, rather than because
    /// the user pressed Install Now. Then Wingsuit must also have been left alone for a while, with none
    /// of its windows in use (the chat isn't, once the user has been away for a while, and longer with something in it), and no
    /// conversation Claude could still carry on: Wingsuit opens again with a
    /// fresh one, so an update waits until the conversation would have ended by itself anyway. `now`: later
    /// than it is, in the self-test.
    func isIdleForUpdate(automatic: Bool, now: Date = Date()) -> Bool {
        guard phase == .idle, voiceState == .off, approval == nil, !stepIsWaiting, !followUpIsPlanned, !hotKeyIsSetAside, !instant.isRunning, !teaching.isActive,
              !files.isWorking,
              draft.trimmed.isEmpty, tray.isEmpty, !areaPicker.isShowing, NSApp.modalWindow == nil,
              // Timers and what is watched for go on afterwards, but not in the middle of a check or a minute before one rings.
              waiting.canCloseForAMoment,
              !NSApp.windows.contains(where: { $0.isVisible && $0.attachedSheet != nil }) else { return false }
        guard automatic else { return true }
        // Claude Code installs a newer version of itself.
        if setup.isUpdatingCLI { return false }
        let quietFor = now.timeIntervalSince(lastActivity)
        let quiet = UpdateSchedule.quietBeforeInstalling
        if quietFor < quiet { return false }
        if let typed = typedInChatAt, SpeechController.clock() + now.timeIntervalSinceNow - typed < quiet { return false }
        if newsWaitsForTheUser { return false }
        let conversationGoesOn = (claudeProcess?.requests ?? 0) > 0 && quietFor <= quietSecondsBeforeFreshConversation
        if conversationGoesOn { return false }
        // The chat still offers to undo what Claude did to the user's files. That waits a day at most.
        if files.holdsUpUpdates(at: now) { return false }
        guard !SettingsWindow.isOpen, !HistoryWindow.isOpen else { return false }
        // Opened by hand, Wingsuit shows the chat with the keyboard in it, and there it stays while the user is away. With nothing in
        // it, nothing is lost: it is open again after the update. An answer they may yet come back to waits a day.
        let hands = waiting.hands()
        return panel?.isKey != true || min(hands.sinceKey, hands.sinceClick) >= (items.isEmpty ? UpdateSchedule.chatLeftAlone : UpdateSchedule.answerLeftAlone)
    }

    /// Wingsuit has just been updated: a notification says so, if notifications are on and allowed. The chat says so as
    /// well, the first time it opens: Wingsuit updates itself when nobody is using it, so the notification is easily missed.
    func announceUpdate() async {
        guard case .updated(let version) = updater.relaunch, updater.hasChatNote, notifier.isOn,
              let poster = notifier.poster, await poster.permission() == .allowed,
              updater.hasChatNote else { return }    // the chat may have opened and said so meanwhile
        let notice = DoneNotice(kind: .done, title: "Wingsuit was updated", subtitle: "",
                                body: "You’re now using Wingsuit \(version)." + (updater.whatsNewPage == nil ? "" : " Click to see what’s new."), playsSound: false)
        poster.post(notice, id: DoneNotifier.updatedID)
    }

    /// The notification about an update was clicked.
    func updateNoticeClicked() {
        guard updater.whatsNewPage != nil else { return showPanel(focus: true) }
        updater.dropChatNote()
        updater.showWhatsNew()
    }

    /// The note about the update, under the text field, the first time the chat opens after it.
    func showUpdateNoteIfWaiting() {
        guard !showsChecklist, panel?.isVisible == true, let note = updater.takeChatNote() else { return }
        let hasPage = updater.whatsNewPage != nil
        setHint(Hint(text: note, action: hasPage ? .whatsNew : nil, isNews: true), seconds: hasPage ? 30 : 8)
    }
}
