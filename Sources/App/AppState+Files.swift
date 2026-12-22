import AppKit

// The folders Claude can work in, as the rest of the app sees them: which tools Claude has for them, the lines
// in the chat about what was changed, Undo, and the button to choose a folder Claude asks for.

/// A change to files, as the chat shows it.
struct FileChangeLine: Equatable {
    /// The change it is about (`FileDesk.changes`).
    let id: UUID
    var text: String
    var state = State.made

    enum State: Equatable {
        /// It can't be undone from here: there is a later one that comes first, or it is too long ago.
        case made
        case canUndo
        case undoing
        case undone
        /// Some of it couldn't be taken back. `canGoOn`: that may still work.
        case partlyUndone(canGoOn: Bool)

        /// Once it is too long ago to be undone.
        var forGood: State {
            switch self {
            case .undone: return .undone
            case .partlyUndone: return .partlyUndone(canGoOn: false)
            case .made, .canUndo, .undoing: return .made
            }
        }
    }

    var canUndo: Bool { state == .canUndo || state == .partlyUndone(canGoOn: true) }
}

/// A folder Claude asked for, to do what the user wants.
struct FolderWish: Equatable {
    /// Where it is, as Claude has it, if it said.
    var path: String?
    /// The mode of the request it is for, which goes on in it.
    var mode: AssistMode
    /// What the folder is called, once Claude can work in it because the user has added it in Settings.
    var chosen: String?
}

extension AppState {
    /// Called once, from start().
    func connectFiles() {
        router.files = files
        files.folders.onChange = { [weak self] in
            self?.updateToolsOnOffer()
            self?.updateFolderWishes()
        }
        files.onChange = { [weak self] change in self?.fileChangeChanged(change) }
        files.onProgress = { [weak self] text in self?.showFileProgress(text) }
        files.onNote = { [weak self] text in self?.append(.note(text)) }
        Task { await files.folders.refresh() }
    }

    // MARK: The lines in the chat

    /// A change was made, is being undone, or has been.
    private func fileChangeChanged(_ change: FileChange) {
        if let useID = change.useID { showFileChange(ofCall: useID) }
        updateFileLines()
        // The request may be in the history already, if the user pressed Stop meanwhile.
        if let useID = change.useID { history.actionEndedLate(id: useID, text: change.plainText) }
        guard !isShown(change) else { return }
        // Its call may not have been announced yet. Or the request it was made for is over already: it was stopped while
        // the change was under way, and no call will be announced any more.
        Task {
            if isBusy { await snooze(2) }
            guard files.change(change.id) != nil, !isShown(change) else { return }
            append(.fileChange(line(for: change)), toolUseID: change.useID)
            updateFileLines()
        }
    }

    private func isShown(_ change: FileChange) -> Bool {
        items.contains { if case .fileChange(let line) = $0.kind { return line.id == change.id } else { return false } }
    }

    /// Puts what was done in the place of the row that says what is being done. Claude Code announces a call and makes
    /// it by different ways, so either can be first.
    func showFileChange(ofCall useID: String) {
        guard let change = files.change(useID: useID), !isShown(change) else { return }
        changeRows { row in
            guard row.toolUseID == useID, case .action = row.kind else { return nil }
            return .fileChange(line(for: change))
        }
    }

    /// Only the last change that hasn't been undone can be: what came after it may have built on it.
    private func updateFileLines() {
        changeRows { row in
            guard case .fileChange(var line) = row.kind else { return nil }
            line.state = files.change(line.id).map { state(of: $0) } ?? line.state.forGood
            return .fileChange(line)
        }
    }

    private func line(for change: FileChange) -> FileChangeLine {
        FileChangeLine(id: change.id, text: change.text, state: state(of: change))
    }

    private func state(of change: FileChange) -> FileChangeLine.State {
        let canUndo = files.undoable.contains { $0.id == change.id }
        switch change.state {
        case .made: return canUndo ? .canUndo : .made
        case .undoing: return .undoing
        case .undone: return .undone
        case .partlyUndone: return .partlyUndone(canGoOn: canUndo)
        case .stuck: return .made
        }
    }

    /// The button beside a change. Claude hears of it with the next message.
    func undoFileChange(_ id: UUID) {
        guard !isBusy, files.undoable.contains(where: { $0.id == id }) else { return }
        // One that was stopped comes after it, and may have built on it.
        guard !files.isWorking else { return setHint(Hint(text: FileWording.undoHasToWait, isNews: true), seconds: 8) }
        Task {
            // Not after a new conversation has begun meanwhile.
            guard let undone = await files.undo(id), let change = files.change(id) else { return }
            if undone.back > 0 {
                conversationNotes.noteUndone(.init(id: id, what: change.plainText, back: change.state == .undone ? change.count : change.back, count: change.count))
            }
            if let note = FileWording.undoNote(undone) { append(.note(note)) }
        }
    }

    private func showFileProgress(_ text: String) {
        showStatus(status(text))
    }

    // MARK: The history

    /// The history says what was done, which can be less than what Claude set out to do. Never with a name.
    func rewordFileChangeInHistory(ofCall useID: String) {
        guard let change = files.change(useID: useID) else { return }
        history.actionReworded(id: useID, text: change.plainText)
    }

    /// A request ends: changes whose results never came back, as after Stop, were made all the same.
    func settleFileChangesInHistory() {
        for change in files.changes {
            guard let useID = change.useID else { continue }
            history.actionReworded(id: useID, text: change.plainText)
            history.actionEnded(id: useID, state: .done)
        }
    }

    // MARK: Choosing a folder Claude asks for

    /// Takes the mark for that out of what Claude says, and remembers it until the request has ended.
    func takingFolderWish(from text: String) -> String {
        let (shown, mark) = ChooseFolderMark.removed(from: text)
        if let mark, chosenFolder(at: mark.path) == nil { turnFolderWish = FolderWish(path: mark.path, mode: turnMode) }
        return shown
    }

    /// What the chosen folder is called that this path leads into. Nil if Claude can't work there.
    private func chosenFolder(at path: String?) -> String? {
        guard let path, !files.folders.isEmpty else { return nil }
        let folders = files.folders.forWork
        guard let place = try? PathReader(folders: folders, home: files.folders.hooks.home).place(path) else { return nil }
        return folders.first { $0.id == place.folder }?.label
    }

    /// The folders have changed: one that Claude asked for may be among them now, or no longer. The button then only says to go
    /// ahead. That isn't done unasked: the user may have added the folder for something else, long after the request.
    func updateFolderWishes() {
        changeRows { row in
            guard case .chooseFolder(var wish) = row.kind else { return nil }
            wish.chosen = chosenFolder(at: wish.path)
            return .chooseFolder(wish)
        }
    }

    private func folderWish(ofRow rowID: UUID) -> FolderWish? {
        guard case .chooseFolder(let wish)? = items.first(where: { $0.id == rowID })?.kind else { return nil }
        return wish
    }

    /// The button under Claude's reply. Once the user has picked a folder, Claude goes on by itself with what they asked for.
    func chooseFolder(forRow rowID: UUID) {
        guard !isBusy, folderWish(ofRow: rowID) != nil, !teachingIsInTheWay() else { return }
        // A second click, before the panel is there.
        if let clicked = files.folderButtonClickedAt, Date().timeIntervalSince(clicked) < 2 { return }
        files.folderButtonClickedAt = Date()
        let chatHadKeyboard = panel?.isKey == true
        Task { [weak self] in
            // Claude may be able to work there by now: the folder was added in Settings, or its disk is connected again.
            await self?.files.folders.refresh()
            guard let self else { return }
            guard !isBusy, let wish = folderWish(ofRow: rowID), wish.chosen == nil else {
                files.folderButtonClickedAt = nil
                if let wish = folderWish(ofRow: rowID), let name = wish.chosen { folderWasChosen(name, for: wish, rowID: rowID) }
                return
            }
            // One that is on the list already will do as well: all the panel could say is that it can't be chosen again.
            files.folders.choose(startingAt: startOfPanel(for: wish.path), orListed: true) { [weak self] name in
                guard let self else { return }
                self.files.folderButtonClickedAt = nil
                if let name { return self.folderWasChosen(name, for: wish, rowID: rowID) }
                // It says so in the panel itself, unless the folder has changed since.
                if let problem = self.files.folders.problem { self.setHint(Hint(text: problem, isNews: true), seconds: 12) }
                guard chatHadKeyboard else { return }
                Task {
                    await snooze(0.2)    // by then the app the user was in is active again
                    self.showPanel(focus: true)
                }
            }
        }
    }

    private func folderWasChosen(_ name: String, for wish: FolderWish, rowID: UUID) {
        // Another request may have been made by voice while the panel was open.
        guard !isBusy, items.contains(where: { $0.id == rowID }) else { return }
        showPanel(focus: false)
        if goOn(withFolder: name, mode: wish.mode) { return }
        // The conversation is over: Claude would no longer know what to go on with.
        changeRows { $0.id == rowID ? .note("Claude can work in “\(name)” now.") : nil }
        let words = lastWords
        guard words.areTheUsers, putInTextField(words.text, mode: wish.mode) else { return }
        setHint(Hint(text: "Press Return to ask Claude again.", isNews: true), seconds: 12)
    }

    /// Where the panel opens: at the folder Claude asked for, if it is there, so that one click chooses it.
    private func startOfPanel(for path: String?) -> String? {
        guard let path else { return nil }
        let home = files.folders.hooks.home
        let whole = path.hasPrefix("~") ? home + path.dropFirst() : path.hasPrefix("/") ? path : home + "/" + path
        return FolderFinder.realPath(whole).flatMap { FolderFinder.isPlainFolder($0) ? $0 : nil }
    }
}
