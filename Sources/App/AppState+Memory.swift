import AppKit

// Memory and off-limits apps: what Claude is told about them with each message,
// and what happens when Claude saves or forgets something.
extension AppState {
    /// Called once, from start().
    func connectMemoryAndOffLimits() {
        router.offLimitsApps = { [weak self] in self?.offLimits.bundleIDs ?? [] }
        // Text selected in an off-limits app is never read, nor typed over.
        selectionReader.offLimitsApps = { [weak self] in self?.offLimits.bundleIDs ?? [] }
        router.carryOutMemory = { [weak self] request in
            self?.carryOutMemory(request) ?? .failure("Wingsuit is closing.")
        }
        // Once, in the chat: memory.json couldn't be read. The line opens Memory in Settings, which says more.
        memory.onNotice = { [weak self] notice in self?.noteMemoryChange(notice) }
    }

    /// Whether one of Wingsuit's own windows that takes clicks is in front at a point on the
    /// screen, such as Settings, History or a dialog: not the chat bar, which steps aside for
    /// Claude's clicks, nor the windows every click goes through, such as the overlay.
    func ownWindowCovers(_ point: CGPoint) -> Bool {
        var passThrough = Set(NSApp.windows.filter(\.ignoresMouseEvents).compactMap { UInt32(exactly: $0.windowNumber) })
        if let bar = panel.flatMap({ UInt32(exactly: $0.windowNumber) }) { passThrough.insert(bar) }
        return OwnWindows.cover(point, windows: AppLookup.current.windows(at: point), me: getpid(), passThrough: passThrough)
    }

    /// The message with what Claude has not heard yet in this conversation about its memory,
    /// the off-limits apps, the folders it can work in and what Wingsuit waits for, and of what was done instantly; and what it
    /// will then have heard.
    func messageWithNotes(_ message: String) -> (text: String, notes: ConversationNotes) {
        // A memory file that couldn't be opened may open now.
        memory.reloadIfUnavailable()
        var notes = conversationNotes
        let lines = [notes.lines(memory: memory.forClaude, offLimits: offLimits.names, folders: files.folders.forClaude,
                                 waiting: WaitPrompts.tag(waiting.waits, now: Date())),
                     instant.notes.line(now: Date())]
            .compactMap { $0 }.joined(separator: "\n")
        return (ConversationNotes.inserting(lines, into: message), notes)
    }

    /// Claude's remember and forget tools.
    func carryOutMemory(_ request: MemoryRequest) -> MCPToolResult {
        guard memory.isOn else {
            Log.write("Memory: Claude asked to change memory while it is switched off")
            return .failure(MemoryReplies.switchedOff)
        }
        memory.reloadIfUnavailable()
        guard !memory.isUnavailable else {
            Log.write("Memory: Claude asked to change memory while its file can't be opened")
            return .failure(MemoryReplies.unavailable)
        }
        do {
            let change: MemoryBook.Change
            switch request {
            case .remember(let text, let id):
                change = try memory.remember(text, replacing: id)
            case .forget(let id):
                change = try memory.forget(id: id)
            }
            // Claude has this change in the tool's reply, so it isn't told again with the next message.
            conversationNotes.noteClaudesChange(change)
            switch change {
            case .added: noteMemoryChange("Saved to memory")
            case .updated: noteMemoryChange("Memory updated")
            case .removed: noteMemoryChange("Removed from memory")
            case .alreadyThere: break
            }
            return .text(MemoryReplies.reply(change))
        } catch let problem as MemoryBook.Problem {
            Log.write("Memory: Claude's change was not made (\(problem.logName))")
            return .failure(MemoryReplies.problem(problem))
        } catch {
            return .failure("That did not work.")
        }
    }

    /// Opens Settings at Memory: the line in the chat that says something was saved.
    func openMemorySettings() {
        memory.wantsToBeShown = true
        openSettings(at: .memory)
    }
}

private extension MemoryBook.Problem {
    /// For the log, which never holds what was to be remembered.
    var logName: String {
        switch self {
        case .empty: return "empty"
        case .tooLong: return "too long"
        case .full: return "full"
        case .unknownID: return "no such item"
        }
    }
}
