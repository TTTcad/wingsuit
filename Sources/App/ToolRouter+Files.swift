import Foundation

// The tools for files in the folders the user chose (FileDesk.swift does the work). What they say can hold names
// of files, so it goes to Claude and never into the log, which has only counts.

extension ToolRouter {
    /// What Claude hears when the files were no longer the same by the time the user allowed a change to them.
    static let filesChangedWhileDeciding = "Not done: something in the folder changed while the user was deciding, so it would no longer have been what they allowed. List the folder again, and send the list again as it is right now. The user will be asked again."

    /// list_files and read_file. Allowed in every mode, and never asked about: the user chose the folder for that.
    func lookAtFiles(_ tool: ToolName, _ arguments: ToolArguments, stopped: @escaping () -> Bool) async -> MCPToolResult {
        guard let files, !files.folders.isEmpty else { return .failure(Self.noFolders) }
        if tool == .listFiles {
            let request: FileListRequest
            do {
                request = try FileListRequest(arguments)
            } catch {
                return .failure((error as? FileProblem)?.message ?? "That did not work.")
            }
            guard let result = await files.list(request, stopped: stopped), !stopped() else { return .failure(Self.stoppedMessage) }
            switch result {
            case .success(let text): return .text(text)
            case .failure(let problem): return .failure(problem.asSentence)
            }
        }

        let path = ((try? arguments.optionalString("path")) ?? nil) ?? ""
        guard let result = await files.read(path, stopped: stopped), !stopped() else { return .failure(Self.stoppedMessage) }
        switch result {
        case .failure(let problem): return .failure(problem.asSentence)
        case .success(let file):
            Log.write("Files: read one (\(file.kind.rawValue))")
            if let picture = file.picture {
                noteImagesSent(PictureBudget.screenshotsWorth(bytes: picture.data.count, screenshotBytes: Screenshot.comfortableSize))
                return MCPToolResult(content: [.text(FileReading.introduction(of: file)),
                                               .image(base64: picture.data.base64EncodedString(), mimeType: picture.mediaType)], isError: false)
            }
            return FileReading.text(of: file).map(MCPToolResult.text) ?? .failure(FileReading.introduction(of: file))
        }
    }

    static let noFolders = "\(PathReader.noFolders) If the user wants something done in a folder, say so, and end your reply with \(ChooseFolderMark.example), with that folder: they get a button to choose it."

    /// change_files, new_file and undo_files. The user is asked by Wingsuit itself, about the whole of it at once, whenever
    /// they want to be asked before something is changed.
    func changeFiles(_ tool: ToolName, _ input: JSONValue, useID: String?, stopped: @escaping () -> Bool) async -> MCPToolResult {
        guard let files, !files.folders.isEmpty else { return .failure(Self.noFolders) }
        // One that was stopped may still be ending. Claude hears so before anything is worked out, and before the user is asked.
        if let whyNot = files.whyNotNow { return stillUnderWay(whyNot) }
        switch tool {
        case .changeFiles:
            let asks = askLevel != .never
            guard let checked = await files.plan(input, asks: asks, stopped: stopped), !stopped() else { return .failure(Self.stoppedMessage) }
            var planned: PlannedChange
            switch checked {
            case .success(let plan): planned = plan
            case .failure(let problems): return .failure(problems.message)
            }
            let nothingToDo = MCPToolResult.text("Nothing had to be changed: everything is where it should be already.")
            guard !planned.plan.steps.isEmpty else { return nothingToDo }
            let isAsked = asksBeforeChangingFiles(shared: planned.isShared)
            if isAsked, let refusal = await ask(planned.question, about: planned.preview, circling: [], watchingKeys: false,
                                                before: "changing files", useID: useID, stopped: stopped) { return refusal }
            let (whyNot, hasWaited) = await givingWayBeforeFiles(useID, stopped: stopped)
            if let whyNot { return whyNot }
            if isAsked || hasWaited {
                // That took a while. What the user allowed is done only if it still comes to exactly that.
                guard let again = await files.plan(input, asks: false, stopped: stopped), !stopped() else { return .failure(Self.stoppedMessage) }
                switch again {
                case .success(let now) where now.plan == planned.plan || !isAsked:
                    planned = now
                case .failure(let problems) where !isAsked:
                    return .failure(problems.message)
                default:
                    Log.write("Not done: the files changed while the user decided")
                    noteEndedEarly(useID)
                    return .text(Self.filesChangedWhileDeciding)
                }
                guard !planned.plan.steps.isEmpty else { return nothingToDo }
            }
            let change = planned, pace = { [weak self] in self?.paceOfFiles() ?? .end }
            let made = await unlessLeft(stopped) { await files.make(change, useID: useID, pace: pace, stopped: stopped) }
            talk.listEnded()
            guard let made else { return leftUnderWay() }
            guard let (run, reply) = made else { return stillUnderWay(files.whyNotNow) }
            if run.wasStopped || stopped() { return .failure("\(reply) \(Self.stoppedMessage)") }
            if run.gaveWay {
                noteEndedEarly(useID)
                return .text("\(reply) The rest was not done: \(talk.hasWordsForClaude ? Self.userSpokeMidway : Self.userStillTalks)")
            }
            return run.isWhole ? .text(reply) : .failure(reply)

        case .newFile:
            let arguments = ToolArguments(input)
            guard let path = try? arguments.string("path"), let text = try? arguments.string("text") else {
                return .failure("Give both \"path\" and \"text\".")
            }
            guard text.utf8.count <= NewTextFile.mostBytes else { return .failure("That is too much text for one file: \(TextClipping.size(NewTextFile.mostBytes)) at most.") }
            guard let checked = await files.planFile(path, stopped: stopped), !stopped() else { return .failure(Self.stoppedMessage) }
            let place: FilePlace
            switch checked {
            case .failure(let problem): return .failure(problem.asSentence)
            case .success(let planned):
                place = planned.place
                if asksBeforeChangingFiles(shared: planned.isShared) {
                    let question = "Make the text file \(FileWording.quoted(planned.place.name)) in \(FileWording.quoted(planned.folder))"
                        + (planned.isShared ? FileWording.sharedRemark : "")
                    let preview = FilePreview(groups: [.init(symbol: "doc.text", title: "What it says", lines: FileReading.lines(of: text), areFiles: false)])
                    if let refusal = await ask(question, about: preview, circling: [], watchingKeys: false,
                                               before: "making a file", useID: useID, stopped: stopped) { return refusal }
                    if stopped() { return .failure(Self.stoppedMessage) }
                }
            }
            if let whyNot = await givingWayBeforeFiles(useID, stopped: stopped).whyNot { return whyNot }
            guard let answer = await unlessLeft(stopped, { await files.makeFile(text, at: place, useID: useID) }) else { return leftUnderWay() }
            guard let made = answer else { return stillUnderWay(files.whyNotNow) }
            switch made {
            case .success(let path): return .text("Made “\(path)”. The user sees that in the chat, with an Undo button.")
            case .failure(let problem): return .failure(problem.asSentence)
            }

        default:
            guard let last = files.undoable.first else { return .failure("There is no change of yours to files that can be undone.") }
            if files.takeNothingCameOfLast() { return .failure(FileWording.nothingToUndo(before: last.plainText)) }
            guard files.isStillOpenToClaude(last) else {
                return .failure("Your last change was in a folder that is no longer among those you can work in. The user can still undo it with the button in the chat.")
            }
            if asksBeforeChangingFiles(shared: false) {
                let what = last.text.prefix(1).lowercased() + last.text.dropFirst()
                if let refusal = await ask("Undo the last change to your files: \(what)", circling: [], watchingKeys: false,
                                           before: "undoing a change", useID: useID, stopped: stopped) { return refusal }
                if stopped() { return .failure(Self.stoppedMessage) }
            }
            if let whyNot = await givingWayBeforeFiles(useID, stopped: stopped).whyNot { return whyNot }
            guard let answer = await unlessLeft(stopped, { await files.undo(last.id) }) else { return leftUnderWay() }
            guard let undone = answer else {
                return files.whyNotNow.map { stillUnderWay($0) } ?? .failure("That change is no longer the last one. Nothing was undone.")
            }
            let reply = FileWording.undoReply(last.plainText, undone, of: undone.back + undone.left + undone.foldersKept)
            return undone.back > 0 ? .text(reply) : .failure(reply)
        }
    }

    /// After Stop, a change isn't waited for: a large copy that was half made is cleared away file by file, and a disk may not answer at all.
    /// Until Claude Code has an answer, it makes no other call, also not for the next request. The change ends by itself, and the chat
    /// shows what came of it then.
    private func leftUnderWay() -> MCPToolResult {
        Log.write("Files: a change is still ending after Stop, and isn't waited for")
        files?.waitNoLonger()
        return .failure(Self.stoppedMessage)
    }

    /// Nothing is changed or undone while another change is still ending: it may be about the same files, and what it comes to isn't known yet.
    private func stillUnderWay(_ whyNot: String?) -> MCPToolResult {
        Log.write("Not done: another change to files is still ending")
        return .failure(whyNot ?? FileWording.stillEnding(isUndo: false))
    }

    /// Looking at the folders, and the user's answer to a question, take a moment. If they have begun to say something meanwhile,
    /// the change waits for that, and isn't made once there are words for Claude, as with every other action. `whyNot`: what
    /// Claude hears then. `hasWaited`: things may be different by now.
    private func givingWayBeforeFiles(_ useID: String?, stopped: () -> Bool) async -> (whyNot: MCPToolResult?, hasWaited: Bool) {
        let leavesUserAlone = leavesUserAlone(.changeFiles)
        let mustWait = !talk.isQuiet(sharingKeyboard: !leavesUserAlone)
        if let said = await givingWayInList(leavingUserAlone: leavesUserAlone, stopped: stopped) {
            noteEndedEarly(useID)
            return (.text(said), mustWait)
        }
        return (stopped() ? .failure(Self.stoppedMessage) : nil, mustWait)
    }

    /// Changing files is asked about at every level at which the user wants to be asked before something is changed. At
    /// “For important things” it isn't, as nothing is overwritten or deleted for good, and each change can be undone:
    /// only in a folder shared with other people, who see it too.
    private func asksBeforeChangingFiles(shared: Bool) -> Bool {
        switch askLevel {
        case .never: return false
        case .important: return shared
        case .changes, .everyAction: return true
        }
    }
}
