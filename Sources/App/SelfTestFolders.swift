import AppKit
import SwiftUI

// The folders Claude can work in, from the user choosing one to Undo: which tools Claude has, what each does, the
// questions, Stop, and what the chat, the history and the log say. The files are made up, in the test's own folder,
// which has a home folder and a Trash of its own.

extension SelfTest {
    /// Words no log and no history may ever hold.
    private static let secretName = "Quokka-Ledger-5512"

    func testFolders() async {
        guard let harness = await sharedHarness() else { return }
        let state = harness.state
        await snooze(0.3)
        state.dismissHighlights()
        state.startNewConversation()
        _ = await waitUntil(5) { state.items.isEmpty && state.phase == .idle }
        let formerLevel = state.askLevel
        let formerHooks = state.files.folders.hooks
        let formerMode = state.mode
        state.setAskLevel(.standard)
        state.mode = .act
        let home = FileManager.default
        let place = state.files.folders.hooks.home
        try? home.createDirectory(atPath: place, withIntermediateDirectories: true)
        defer {
            state.files.beforeEachStep = nil
            state.files.folders.beforeLooking = nil
            state.files.folders.hooks = formerHooks
            for folder in state.files.folders.folders { state.files.folders.remove(folder.id) }
            state.setAskLevel(formerLevel)
            state.mode = formerMode
            state.draft = ""
        }

        guard check("the test has a home folder and a Trash of its own", place.hasPrefix(FolderFinder.realPath(root.path) ?? "?"), place) else { return }
        await testWithoutFolders(harness)
        await testChoosingFolders(harness)
        await testLookingAtFiles(harness)
        await testLongFiles(harness)
        await testChangingFiles(harness)
        await testUndoingFromTheChat(harness)
        await testUndoingLater(harness)
        await testFileQuestions(harness)
        await testStoppingAChange(harness)
        await testStoppedChangeHoldsNothingUp(harness)
        await testCopying(harness)
        await testADiskThatDoesNotAnswer(harness)
        await testFilesInOtherModes(harness)
        await testNewFiles(harness)
        await testAskingForAFolder(harness)
        await testKeepingFolders(harness)
        await testFolderSettings(harness)
        testNoNamesInTheLog(harness)
        state.startNewConversation()
    }

    // MARK: Small helpers

    private func path(_ harness: TestHarness, _ name: String) -> String { harness.state.files.folders.hooks.home + "/" + name }

    private func put(_ harness: TestHarness, _ name: String, _ text: String = "x") {
        let full = path(harness, name)
        try? FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: full, contents: Data(text.utf8))
    }

    private func names(_ harness: TestHarness, _ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path(harness, folder))) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    private func inTrash() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Trash").path)) ?? []).sorted()
    }

    private func says(_ harness: TestHarness, _ name: String) -> String? {
        try? String(contentsOfFile: path(harness, name), encoding: .utf8)
    }

    private func url(_ harness: TestHarness, _ name: String) -> URL { URL(fileURLWithPath: path(harness, name), isDirectory: true) }

    private func result(_ harness: TestHarness) -> String { harness.toolResults.last?.text ?? "" }

    private func fileLines(_ harness: TestHarness) -> [FileChangeLine] {
        harness.kinds.compactMap { if case .fileChange(let line) = $0 { return line } else { return nil } }
    }

    private func hasFileTools(_ tools: [String]?) -> Bool {
        Set(tools ?? []).isSuperset(of: ToolName.allCases.filter(\.worksWithFiles).map(\.rawValue))
    }

    /// Sends a request that will be asked about, and waits for the question.
    private func question(_ harness: TestHarness, _ words: String, _ steps: JSONValue, mode: AssistMode = .act) async -> Bool {
        harness.state.draft = ""
        guard harness.state.send(TestHarness.request(words, steps), mode: mode) else { return false }
        return await waitUntil(10) { harness.state.approval != nil && harness.state.approvalCanBeAllowed || harness.state.phase == .idle }
            && harness.state.approval != nil
    }

    private func answer(_ harness: TestHarness, _ allowed: Bool) async -> Bool {
        harness.state.answerApproval(allowed, event: nil)
        return await waitUntil(15) { harness.state.phase == .idle }
    }

    // MARK: Choosing

    private func testWithoutFolders(_ harness: TestHarness) async {
        let state = harness.state
        let done = await turn(harness, "What is in my Downloads?", [["tool": "list_files", "args": ["folder": "Downloads"]], ["say": "Hm."]])
        let offered = harness.receivedTools.last ?? []
        check("without a folder, Claude has no tools for files, and hears of no folders",
              done && state.files.folders.isEmpty && !offered.isEmpty && !offered.contains { ToolName(rawValue: $0)?.worksWithFiles == true }
                  && !(harness.received.last ?? "").contains("[folders"), otherwise: offered.joined(separator: ", "))
        check("one it isn't offered can't be called either", harness.toolResults.last?.isError == true && result(harness).contains("Unknown tool"),
              otherwise: result(harness))
    }

    private func testChoosingFolders(_ harness: TestHarness) async {
        let state = harness.state
        let folders = state.files.folders
        put(harness, "Downloads/Rent January.pdf")
        put(harness, "Library/Mail/x.txt")
        put(harness, "Private/diary.txt", "nobody may read this")
        put(harness, "Projects/Tool.app/Contents/Info.plist")
        symlink(path(harness, "Library"), path(harness, "Shortcut"))

        for (name, why) in [("", FolderRefusal.home), ("Library", .library), ("Library/Mail", .library), ("Shortcut", .library), ("Projects/Tool.app", .package),
                            ("Projects/Tool.app/Contents", .package), ("Nowhere", .notFound), ("Private/diary.txt", .notAFolder)] {
            let added = folders.add(url(harness, name))
            check("“\(name.isEmpty ? "the home folder" : name)” can’t be chosen, and Settings says why",
                  !added && folders.isEmpty && folders.problem?.contains(why.reason) == true, otherwise: folders.problem ?? "it was added")
        }
        check("nor a whole disk, nor a folder of the system", !folders.add(URL(fileURLWithPath: "/")) && !folders.add(URL(fileURLWithPath: "/usr"))
              && folders.isEmpty)

        let launches = harness.launches.count
        let dividers = harness.dividerCount
        check("a folder of the user’s can be", folders.add(url(harness, "Downloads")) && folders.folders.map(\.label) == ["Downloads"] && folders.problem == nil,
              otherwise: folders.problem ?? "")
        check("and only once, nor one in it", !folders.add(url(harness, "Downloads")) && folders.problem == "“Downloads” is on the list already.",
              otherwise: folders.problem ?? "")
        // As a request sent right away finds it.
        let done = await turn(harness, "And now?", [["tool": "list_files", "args": ["folder": "Downloads"], "echo": true]])
        check("with the first folder, Claude has the tools for files at once, in the same conversation",
              done && hasFileTools(harness.receivedTools.last) && harness.launches.count == launches && harness.dividerCount == dividers,
              otherwise: "\(harness.receivedTools.last?.count ?? 0) tools, \(harness.launches.count - launches) new launches")
        check("and hears which folder it is, and where", (harness.received.last ?? "").contains("\n[folders you can work in: Downloads (~/Downloads)]\n"),
              otherwise: String((harness.received.last ?? "").prefix(300)))
        check("it can look into it", result(harness).hasPrefix("Downloads has 0 folders and 1 file.") && result(harness).contains("Rent January.pdf (PDF, "),
              otherwise: result(harness))
        _ = await turn(harness, "Thanks", [["say": "Sure."]])
        check("the folders are said once", !(harness.received.last ?? "").contains("[folders"))
    }

    // MARK: Looking

    private func testLookingAtFiles(_ harness: TestHarness) async {
        let state = harness.state
        put(harness, "Downloads/\(Self.secretName).txt", "The \(Self.secretName) says hello")
        put(harness, "Downloads/.hidden.txt", "not for anyone")
        put(harness, "Downloads/empty.txt", "")
        put(harness, "Downloads/data.bin", "\0\0\0\u{1}\u{2}")
        put(harness, "Downloads/Work/plan.md", "# Plan")
        symlink(path(harness, "Private"), path(harness, "Downloads/way out"))
        if let picture = practicePicture(), let encoded = AttachmentLoader.encode(picture) {
            FileManager.default.createFile(atPath: path(harness, "Downloads/shot.jpg"), contents: encoded.data)
        }
        func read(_ file: String, mode: AssistMode = .act) async -> (text: String, isError: Bool) {
            _ = await turn(harness, "Read it", [["tool": "read_file", "args": ["path": .string(file)]], ["say": "Read."]], mode: mode)
            return (result(harness), harness.toolResults.last?.isError ?? true)
        }
        var answer = await read("Downloads/\(Self.secretName).txt")
        check("Claude can read a text file", !answer.isError && answer.text.hasPrefix("The text of “\(Self.secretName).txt” (") && answer.text.hasSuffix("says hello"),
              otherwise: answer.text)
        check("the chat says so, with its name", harness.kinds.contains(.action(title: "Reading “\(Self.secretName).txt”", symbol: "doc.text", state: .done)),
              otherwise: harness.summary())
        let pictures = state.router.imagesReturned
        answer = await read("Downloads/shot.jpg")
        check("and a picture, which counts towards what a conversation can hold", !answer.isError && answer.text.hasPrefix("The picture “shot.jpg” (")
              && state.router.imagesReturned > pictures, otherwise: answer.text)
        answer = await read("Downloads/empty.txt")
        check("an empty file is said to be empty", !answer.isError && answer.text == "The file “empty.txt” is empty.", otherwise: answer.text)
        answer = await read("Downloads/data.bin")
        check("what can’t be read as anything is said to be so", answer.isError && answer.text.contains("can't be read here"), otherwise: answer.text)

        // macOS puts another kind of space before the “PM”, and Claude writes an ordinary one back.
        put(harness, "Downloads/Screenshot 2026-12-20 at 9.22.31\u{202F}PM.txt", "taken in the evening")
        answer = await read("Downloads/Screenshot 2026-12-20 at 9.22.31 PM.txt")
        check("a file is found by the name Claude sees, whatever kind of space is in it", !answer.isError && answer.text.hasSuffix("taken in the evening"), otherwise: answer.text)
        unlink(path(harness, "Downloads/Screenshot 2026-12-20 at 9.22.31\u{202F}PM.txt"))

        var refused: [String] = []
        for (file, why) in [("Downloads/.hidden.txt", "hidden"), ("Downloads/way out/diary.txt", "links aren't followed"), ("Downloads/way out", "links aren't followed"),
                            ("Private/diary.txt", "isn't in a folder you can work in"), ("Downloads/../Private/diary.txt", "isn't allowed"),
                            (path(harness, "Private/diary.txt"), "isn't in a folder you can work in"), ("Downloads/gone.txt", "there is no “gone.txt”"),
                            ("Downloads/Work", "list_files says what is in it"), ("Downloads", "list_files says what is in it")] {
            let answer = await read(file)
            if !answer.isError || !answer.text.lowercased().contains(why.lowercased()) { refused.append("\(file): \(answer.text)") }
        }
        check("nothing outside the folder is read, nor anything hidden or behind a link", refused.isEmpty, otherwise: refused.joined(separator: " | "))
        check("and none of it reached Claude", !harness.toolResults.contains { $0.text.contains("nobody may read this") || $0.text.contains("not for anyone") })

        _ = await turn(harness, "List it all", [["tool": "list_files", "args": ["folder": "Downloads", "inside": true]], ["say": "Listed."]])
        check("a list has what is in its folders, but nothing hidden and nothing behind a link",
              result(harness).contains("Work/plan.md (text, ") && result(harness).contains("way out (link, ") && !result(harness).contains("diary")
                  && !result(harness).contains(".hidden"), otherwise: result(harness))
        check("the history says that files were looked at, without a name",
              state.history.entries.first?.actions.map(\.text) == ["Looked through a folder"], otherwise: "\(state.history.entries.first?.actions.map(\.text) ?? [])")
    }

    /// Claude Code cuts a long answer short unless the tool says how long it can be, and so does the stand-in.
    private func testLongFiles(_ harness: TestHarness) async {
        let last = "The notice period is three months."
        put(harness, "Downloads/contract.txt", String(repeating: "A line of a contract that goes on and on.\n", count: 3_500) + last)
        _ = await turn(harness, "What does it say about notice?", [["tool": "read_file", "args": ["path": "Downloads/contract.txt"]], ["say": "Read."]])
        check("a long file reaches Claude to its end", result(harness).count > 140_000 && result(harness).hasSuffix(last), otherwise: "\(result(harness).count) characters, ending in \(result(harness).suffix(60))")
        for number in 0..<700 { put(harness, "Downloads/Letters/A letter with a rather long name, as downloads often have, number \(number).txt") }
        _ = await turn(harness, "List them", [["tool": "list_files", "args": ["folder": "Downloads/Letters", "limit": 1000]], ["say": "Listed."]])
        check("and so does a long list", result(harness).count > 60_000 && result(harness).contains("number 699.txt (text, "), otherwise: "\(result(harness).count) characters")
        for name in ["contract.txt", "Letters"] { try? FileManager.default.removeItem(atPath: path(harness, "Downloads/" + name)) }
    }

    // MARK: Changing

    private func testChangingFiles(_ harness: TestHarness) async {
        let state = harness.state
        for name in ["one.pdf", "two.pdf", "three.jpg", "\(Self.secretName).zip"] { put(harness, "Downloads/\(name)", name) }
        put(harness, "Downloads/Papers/one.pdf", "the first")
        let trashed = inTrash().count
        let tidy: JSONValue = ["summary": "Sort Downloads by kind", "folder": "Downloads", "changes": [
            ["do": "move", "from": ["one.pdf", "two.pdf"], "to": "Papers"], ["do": "move", "from": ["three.jpg"], "to": "Pictures/New"],
            ["do": "trash", "from": [.string("\(Self.secretName).zip")]],
        ]]
        let done = await turn(harness, "Tidy my Downloads", [["tool": "change_files", "args": tidy, "echo": true]])
        check("Claude tidies a folder in one go, without a question at “For important things”",
              done && names(harness, "Downloads/Papers") == ["one 2.pdf", "one.pdf", "two.pdf"] && names(harness, "Downloads/Pictures/New") == ["three.jpg"]
                  && !harness.kinds.contains { if case .approval = $0 { return true } else { return false } },
              otherwise: harness.summary())
        check("a taken name gets a number, and nothing is overwritten", says(harness, "Downloads/Papers/one.pdf") == "the first"
              && says(harness, "Downloads/Papers/one 2.pdf") == "one.pdf" && result(harness).contains("“one.pdf” is “Downloads/Papers/one 2.pdf”"), otherwise: result(harness))
        check("what is to go is in the Trash", inTrash().count == trashed + 1 && inTrash().contains { $0.hasSuffix("\(Self.secretName).zip") })
        let line = "Moved 3 files into 2 folders (1 new) and put “\(Self.secretName).zip” in the Trash"
        check("the chat has one line about it, with Undo", fileLines(harness).map(\.text) == [line] && fileLines(harness).first?.state == .canUndo
              && !harness.kinds.contains { if case .action(let title, _, _) = $0 { return title.hasPrefix("Moving") } else { return false } },
              otherwise: harness.summary())
        check("the history has it in counts", state.history.entries.first?.actions == [
            HistoryAction(text: "Moved 3 files into 2 folders (1 new) and put 1 in the Trash", symbol: "folder.badge.gearshape", state: .done)],
              otherwise: "\(state.history.entries.first?.actions ?? [])")

        // One thing wrong, and nothing is done.
        let before = names(harness, "Downloads")
        _ = await turn(harness, "More", [["tool": "change_files", "args": ["summary": "More", "folder": "Downloads", "changes": [
            ["do": "move", "from": ["Rent January.pdf", "nope.pdf"], "to": "Papers"], ["do": "move", "from": ["empty.txt"], "to": "way out"]]], "echo": true]])
        check("if anything in the list isn’t right, nothing is done, and Claude hears of each",
              names(harness, "Downloads") == before && harness.toolResults.last?.isError == true && result(harness).contains("there is no “nope.pdf” in “Downloads”")
                  && result(harness).contains("links aren't followed"), otherwise: result(harness))
        check("the chat says that it didn’t work, without Undo", fileLines(harness).count == 1
              && harness.kinds.contains(.action(title: "Moving 3 files into 2 folders", symbol: "folder.badge.gearshape", state: .failed)), otherwise: harness.summary())
        _ = await turn(harness, "Again", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "move", "from": ["Downloads/empty.txt"], "to": "Downloads"]]], "echo": true]])
        check("what is where it should be is left alone, and that is no change", harness.toolResults.last?.isError == false
              && result(harness).hasPrefix("Nothing had to be changed") && fileLines(harness).count == 1, otherwise: result(harness))
    }

    private func testUndoingFromTheChat(_ harness: TestHarness) async {
        let state = harness.state
        _ = await turn(harness, "One more", [["tool": "change_files", "args": ["summary": "Name it", "folder": "Downloads", "changes": [
            ["do": "rename", "from": ["empty.txt"], "to": "Nothing"]]]], ["say": "Renamed."]])
        var lines = fileLines(harness)
        guard check("only the last change can be undone, as later ones may build on earlier ones",
                    lines.map(\.state) == [.made, .canUndo] && lines.last?.text == "Renamed “empty.txt” to “Nothing.txt”", otherwise: harness.summary()),
              let first = lines.first, let last = lines.last else { return }
        state.undoFileChange(first.id)
        await snooze(0.3)
        check("Undo does nothing for an earlier one", fileLines(harness).map(\.state) == [.made, .canUndo] && names(harness, "Downloads").contains("Nothing.txt"))
        state.undoFileChange(last.id)
        _ = await waitUntil(5) { self.fileLines(harness).last?.state == .undone }
        check("Undo takes the last one back, and then the one before can be", fileLines(harness).map(\.state) == [.canUndo, .undone]
              && names(harness, "Downloads").contains("empty.txt"), otherwise: harness.summary())
        state.undoFileChange(first.id)
        _ = await waitUntil(5) { self.fileLines(harness).first?.state == .undone }
        lines = fileLines(harness)
        check("everything is back where it was, also from the Trash, and the new folder is gone",
              lines.map(\.state) == [.undone, .undone] && Set(names(harness, "Downloads")).isSuperset(of: ["one.pdf", "two.pdf", "three.jpg", "\(Self.secretName).zip"])
                  && names(harness, "Downloads/Papers") == ["one.pdf"] && !names(harness, "Downloads").contains("Pictures"),
              otherwise: names(harness, "Downloads").joined(separator: ", "))
        _ = await turn(harness, "What happened?", [["tool": "undo_files", "echo": true]])
        check("Claude hears of both with the next request, in counts",
              (harness.received.last ?? "").contains("\n[undone by the user: renamed 1 file]\n[undone by the user: moved 3 files into 2 folders (1 new) and put 1 in the Trash]\n"),
              otherwise: String((harness.received.last ?? "").prefix(400)))
        check("and has nothing left to undo itself", result(harness).hasPrefix("There is no change of yours"), otherwise: result(harness))

        // Claude undoes it itself.
        _ = await turn(harness, "Move it", [["tool": "change_files", "args": ["summary": "Move it", "changes": [["do": "move", "from": ["Downloads/two.pdf"], "to": "Downloads/Papers"]]]],
                                            ["tool": "undo_files", "echo": true]])
        check("Claude can take back its own change", names(harness, "Downloads/Papers") == ["one.pdf"] && result(harness) == "Taken back: moved 1 file into 1 folder."
              && fileLines(harness).last?.state == .undone && fileLines(harness).last?.text == "Moved “two.pdf” into “Papers”", otherwise: "\(result(harness)); \(harness.summary())")
        _ = await turn(harness, "And?", [["say": "Nothing."]])
        check("which it isn’t told of again", !(harness.received.last ?? "").contains("[undone"))

        // What the user has changed since stays.
        _ = await turn(harness, "Move both", [["tool": "change_files", "args": ["summary": "", "folder": "Downloads", "changes": [["do": "move", "from": ["one.pdf", "two.pdf"], "to": "Sorted"]]]]])
        rename(path(harness, "Downloads/Sorted/one.pdf"), path(harness, "Downloads/Sorted/mine now.pdf"))
        if let change = fileLines(harness).last { state.undoFileChange(change.id) }
        _ = await waitUntil(5) { self.fileLines(harness).last?.state == .partlyUndone(canGoOn: false) }
        await snooze(0.1)
        check("Undo leaves alone what the user has changed since, and says so",
              names(harness, "Downloads/Sorted") == ["mine now.pdf"] && names(harness, "Downloads").contains("two.pdf") && fileLines(harness).last?.state == .partlyUndone(canGoOn: false)
                  && harness.kinds.last == .note("One change couldn’t be undone, as that file was changed or moved since. One new folder stays, as there’s something else in it now."),
              otherwise: harness.summary())
        rename(path(harness, "Downloads/Sorted/mine now.pdf"), path(harness, "Downloads/one.pdf"))
        rmdir(path(harness, "Downloads/Sorted"))
        _ = await turn(harness, "And now?", [["say": "I see."]])
        check("Claude hears that it was only part of it", (harness.received.last ?? "").contains("\n[undone by the user in part, 1 of 3 changes: moved 2 files into 1 new folder]\n"),
              otherwise: String((harness.received.last ?? "").prefix(300)))
    }

    /// What stands in the way of Undo may pass. Then it isn't over with the first try.
    private func testUndoingLater(_ harness: TestHarness) async {
        let state = harness.state
        func move(_ name: String, to folder: String) async {
            _ = await turn(harness, "Move it", [["tool": "change_files", "args": ["summary": "", "folder": "Downloads", "changes": [["do": "move", "from": [.string(name)], "to": .string(folder)]]]]])
        }
        func undo(_ line: FileChangeLine?, until expected: FileChangeLine.State) async -> Bool {
            guard let line else { return false }
            let rows = harness.kinds.count
            state.undoFileChange(line.id)
            // Unless all of it went back, a note says why.
            return await waitUntil(5) {
                self.fileLines(harness).first { $0.id == line.id }?.state == expected && !state.files.isWorking && harness.kinds.count == rows + (expected == .undone ? 0 : 1)
            }
        }
        await move("one.pdf", to: "Held")
        await move("two.pdf", to: "Papers")
        let count = fileLines(harness).count
        let hour = Date().addingTimeInterval(3_600)
        check("an update doesn’t take Undo away: it waits, for a day at most", !state.isIdleForUpdate(automatic: true, now: hour)
              && state.isIdleForUpdate(automatic: true, now: hour.addingTimeInterval(24 * 3_600)), otherwise: "\(state.files.holdsUpUpdates(at: hour))")

        // The folder is away, as on a disk that isn't connected.
        rename(path(harness, "Downloads"), root.appendingPathComponent("unplugged").path)
        let tried = await undo(fileLines(harness).last, until: .canUndo)
        check("with its disk away, nothing is undone, the chat says why, and Undo stays",
              tried && harness.kinds.last == .note("“Downloads” can’t be found right now. If it’s on a disk, connect it. Then click Undo again.")
                  && fileLines(harness).suffix(2).map(\.state) == [.canUndo, .canUndo], otherwise: harness.summary())
        rename(root.appendingPathComponent("unplugged").path, path(harness, "Downloads"))
        let first = await undo(fileLines(harness).dropLast().last, until: .undone)
        check("meanwhile the change before it can be undone", first && names(harness, "Downloads").contains("one.pdf"), otherwise: harness.summary())
        put(harness, "Downloads/two.pdf", "another one")
        let taken = await undo(fileLines(harness).last, until: .canUndo)
        check("a file with the old name stays, and the chat says what to do", taken && says(harness, "Downloads/two.pdf") == "another one"
              && harness.kinds.last == .note("One file couldn’t go back, as something else has its old name now. Move that, or give it another name. Then click Undo again."),
              otherwise: harness.summary())
        unlink(path(harness, "Downloads/two.pdf"))
        let back = await undo(fileLines(harness).last, until: .undone)
        check("with that out of the way, Undo works", back && says(harness, "Downloads/two.pdf") == "two.pdf" && fileLines(harness).count == count, otherwise: harness.summary())

        // Some of it at once, the rest later.
        _ = await turn(harness, "Move both", [["tool": "change_files", "args": ["summary": "", "folder": "Downloads", "changes": [["do": "move", "from": ["one.pdf", "two.pdf"], "to": "Held"]]]]])
        put(harness, "Downloads/one.pdf", "another one")
        let some = await undo(fileLines(harness).last, until: .partlyUndone(canGoOn: true))
        check("what can go back does, and the rest can be tried again", some && says(harness, "Downloads/two.pdf") == "two.pdf" && says(harness, "Downloads/one.pdf") == "another one",
              otherwise: harness.summary())
        // Claude can do that as well.
        unlink(path(harness, "Downloads/one.pdf"))
        _ = await turn(harness, "Try again", [["tool": "undo_files", "echo": true]])
        check("Claude hears of the first try, and can take back the rest", (harness.received.last ?? "").contains("[undone by the user in part, 1 of 3 changes: moved 2 files into 1 new folder]")
              && result(harness).hasPrefix("Taken back: ") && says(harness, "Downloads/one.pdf") == "one.pdf" && !names(harness, "Downloads").contains("Held") && fileLines(harness).last?.state == .undone,
              otherwise: "\(result(harness)); \(harness.summary())")
        check("with nothing left to undo, an update can come", state.files.undoable.isEmpty && state.isIdleForUpdate(automatic: true, now: hour), otherwise: "\(state.files.undoable.map(\.text))")
    }

    // MARK: Questions

    private func testFileQuestions(_ harness: TestHarness) async {
        let state = harness.state
        let move: JSONValue = ["summary": "Papers\ntogether", "folder": "Downloads", "changes": [
            ["do": "move", "from": ["one.pdf", "two.pdf"], "to": "Papers"], ["do": "trash", "from": ["three.jpg"]]]]
        let steps: JSONValue = [["tool": "change_files", "args": move, "echo": true]]
        var heights: [CGFloat] = []
        state.showPanel(focus: false)
        defer { FilePreviewList.startsOpen = false }
        for level in [AskLevel.changes, .everyAction] {
            state.setAskLevel(level)
            // The list under the question is closed at first. The second time, as if the user had clicked Show.
            FilePreviewList.startsOpen = level == .everyAction
            guard check("“\(level.title)”: one question about the whole change", await question(harness, "Sort the papers", steps),
                        otherwise: harness.summary()) else { continue }
            check("it says what and how much, and has every file to show",
                  state.approval?.action == "Move 2 files into “Papers” and put “three.jpg” in the Trash" && state.approval?.files == FilePreview(summary: "Papers together", groups: [
                      .init(symbol: "arrow.right", title: "Into “Papers”", lines: ["one.pdf → one 2.pdf", "two.pdf"]),
                      .init(symbol: "trash", title: "Into the Trash", lines: ["three.jpg"])]),
                  otherwise: "\(String(describing: state.approval))")
            check("nothing has been done yet", names(harness, "Downloads/Papers") == ["one.pdf"])
            await snooze(0.3)
            heights.append(harness.panel.window.frame.height)
            let done = await answer(harness, true)
            check("allowed, it is done", done && names(harness, "Downloads/Papers") == ["one 2.pdf", "one.pdf", "two.pdf"] && fileLines(harness).last?.state == .canUndo,
                  otherwise: harness.summary())
            if let change = fileLines(harness).last { state.undoFileChange(change.id) }
            _ = await waitUntil(5) { self.fileLines(harness).last?.state == .undone }
        }

        // Three files and two headings, or as much of them as there is room for.
        check("Show makes room in the chat for the list, and no more than it needs", heights.count == 2 && heights[1] > heights[0] + 60
              && heights[1] < heights[0] + FilePreviewList.mostHeight * state.chatSize.scale + 40, otherwise: "\(heights)")

        // Not allowed: nothing is done, nor anything after it in this request.
        state.setAskLevel(.changes)
        if await question(harness, "Sort them", [["tool": "change_files", "args": move, "echo": true], ["tool": "new_file", "args": ["path": "Downloads/x.txt", "text": "x"], "echo": true]]) {
            _ = await answer(harness, false)
        }
        check("not allowed, nothing is done, nor anything else in that request", names(harness, "Downloads/Papers") == ["one.pdf"] && !names(harness, "Downloads").contains("x.txt")
              && harness.toolResults.suffix(2).first?.text.hasPrefix("DENIED.") == true && result(harness) == ToolRouter.refusedMessage
              && harness.kinds.contains(.action(title: "Moving 2 files into “Papers” and putting “three.jpg” in the Trash", symbol: "folder.badge.gearshape", state: .stopped)),
              otherwise: "\(harness.toolResults.suffix(2).map(\.text)); \(harness.summary())")

        // Things change while the user decides.
        if await question(harness, "Sort them again", steps) {
            rename(path(harness, "Downloads/two.pdf"), path(harness, "Downloads/two moved on.pdf"))
            _ = await answer(harness, true)
        }
        check("a file that is gone by the time the user allows it: nothing is done, as it is no longer what they allowed",
              result(harness) == ToolRouter.filesChangedWhileDeciding && names(harness, "Downloads/Papers") == ["one.pdf"] && names(harness, "Downloads").contains("one.pdf"),
              otherwise: result(harness))
        rename(path(harness, "Downloads/two moved on.pdf"), path(harness, "Downloads/two.pdf"))
        if await question(harness, "And again", steps) {
            rename(path(harness, "Downloads/Papers"), path(harness, "Downloads/Papers before"))
            symlink(path(harness, "Private"), path(harness, "Downloads/Papers"))
            _ = await answer(harness, true)
        }
        check("a folder swapped for a link meanwhile leads nowhere", result(harness) == ToolRouter.filesChangedWhileDeciding && names(harness, "Private") == ["diary.txt"],
              otherwise: "\(result(harness)); \(names(harness, "Private"))")
        unlink(path(harness, "Downloads/Papers"))
        rename(path(harness, "Downloads/Papers before"), path(harness, "Downloads/Papers"))

        // Claude asking by itself first is no way around the list.
        if await question(harness, "Ask me yourself", [["tool": "request_approval", "args": ["action": "Tidy up a little"]], ["tool": "change_files", "args": move, "echo": true]]) {
            state.answerApproval(true, event: nil)
            let again = await waitUntil(10) { state.approval?.files != nil && state.approvalCanBeAllowed }
            check("the user sees the list also when Claude has asked by itself first", again, otherwise: harness.summary())
            _ = await answer(harness, false)
        }
        // Undoing is a change too.
        state.setAskLevel(.never)
        _ = await turn(harness, "Sort them quietly", steps)
        let quiet = names(harness, "Downloads/Papers").count == 3 && fileLines(harness).last?.state == .canUndo
        check("with “Never”, there is no question", quiet, otherwise: harness.summary())
        state.setAskLevel(.changes)
        let asked = await question(harness, "Undo that", [["tool": "undo_files", "echo": true]])
        check("undo_files is asked about like any change", asked && state.approval?.action == "Undo the last change to your files: moved 2 files into “Papers” and put “three.jpg” in the Trash",
              otherwise: state.approval?.action ?? harness.summary())
        if asked { _ = await answer(harness, true) }
        check("and done once allowed", names(harness, "Downloads/Papers") == ["one.pdf"] && names(harness, "Downloads").contains("three.jpg"), otherwise: result(harness))

        // At the default level: only where other people see it.
        state.setAskLevel(.important)
        state.files.folders.hooks.cloudDrive = { _ in .iCloud }
        state.files.folders.hooks.isShared = { $0.hasSuffix("/Papers") }
        let shared = await question(harness, "Sort them where others see it", steps)
        check("a folder shared with other people is asked about at “For important things” too",
              shared && state.approval?.action == "Move 2 files into “Papers” and put “three.jpg” in the Trash" + FileWording.sharedRemark, otherwise: harness.summary())
        if shared { _ = await answer(harness, false) }
        // Only what is thrown away is shared, not the folder it is in.
        for (way, shared) in [("something shared is thrown away", "/Work"), ("something in it is", "/plan.md")] {
            state.files.folders.hooks.isShared = { $0.hasSuffix(shared) }
            let asked = await question(harness, "Throw it away", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "trash", "from": ["Downloads/Work"]]]], "echo": true]])
            check("\(way), and the user is asked", asked && state.approval?.action.hasPrefix("Put “Work” in the Trash (you share ") == true && names(harness, "Downloads").contains("Work"),
                  otherwise: state.approval?.action ?? harness.summary())
            if asked { _ = await answer(harness, false) }
        }
        state.files.folders.hooks.isShared = { _ in false }
        state.files.folders.hooks.cloudDrive = { _ in nil }
    }

    private func testStoppingAChange(_ harness: TestHarness) async {
        let state = harness.state
        for number in 0..<8 { put(harness, "Downloads/Many/\(number).txt") }
        let isAtFourth = Locked(false)
        let goOn = DispatchSemaphore(value: 0)
        state.files.beforeEachStep = { index in
            guard index == 4 else { return }
            isAtFourth.withValue { $0 = true }
            _ = goOn.wait(timeout: .now() + 10)
        }
        state.draft = ""
        _ = state.send(TestHarness.request("Move them all", [["tool": "change_files", "args": ["summary": "", "folder": "Downloads/Many", "changes": [
            ["do": "move", "from": .array((0..<8).map { .string("\($0).txt") }), "to": "In"]]]], ["say": "Moved."]]), mode: .act)
        let under = await waitUntil(10) { isAtFourth.withValue { $0 } }
        state.stop()
        await snooze(0.15)
        goOn.signal()
        let ended = await waitUntil(10) { state.phase == .idle && self.fileLines(harness).last?.text.hasSuffix("then stopped") == true }
        state.files.beforeEachStep = nil
        // The folder, and the files moved before Stop. The one it was at when Stop came may still be.
        let moved = names(harness, "Downloads/Many/In").count
        check("Stop ends a change after the file it is at, and what was done stays done", under && ended && (3...4).contains(moved)
              && names(harness, "Downloads/Many").count == 8 - moved + 1, otherwise: "\(moved) moved; \(harness.summary())")
        check("the chat says how far it got, and it can be undone", fileLines(harness).last == fileLines(harness).last.map {
            FileChangeLine(id: $0.id, text: "Moved \(moved) files into the new folder “In”, then stopped", state: .canUndo) }, otherwise: harness.summary())
        check("so does the history", state.history.entries.first?.outcome == .stopped
              && state.history.entries.first?.actions.map(\.text) == ["Moved \(moved) files into 1 new folder, then stopped"], otherwise: "\(state.history.entries.first?.actions ?? [])")
        if let change = fileLines(harness).last { state.undoFileChange(change.id) }
        _ = await waitUntil(5) { self.fileLines(harness).last?.state == .undone }
        check("and undoing it puts those back", names(harness, "Downloads/Many") == (0..<8).map { "\($0).txt" }, otherwise: names(harness, "Downloads/Many").joined(separator: ", "))

        // Stop while the question is up.
        state.setAskLevel(.changes)
        if await question(harness, "Move them after asking", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "trash", "from": ["Downloads/Many"]]]]]]) {
            state.stop()
            _ = await waitUntil(10) { state.phase == .idle }
        }
        await snooze(0.2)
        check("Stop while the user is asked does nothing at all", state.approval == nil && names(harness, "Downloads").contains("Many"), otherwise: harness.summary())
        state.setAskLevel(.important)
    }

    /// A change that takes long to end after Stop, as on a disk that no longer answers: the next request doesn't wait for it.
    private func testStoppedChangeHoldsNothingUp(_ harness: TestHarness) async {
        let state = harness.state
        for number in 0..<4 { put(harness, "Downloads/Slow/\(number).txt") }
        // One from before, which nobody means with “undo that” after they have stopped another.
        put(harness, "Downloads/Earlier/a.txt")
        _ = await turn(harness, "Rename it", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "rename", "from": ["Downloads/Earlier/a.txt"], "to": "b.txt"]]]]])
        let earlier = fileLines(harness).last
        let isUnderWay = Locked(false)
        let goOn = DispatchSemaphore(value: 0)
        state.files.beforeEachStep = { index in
            guard index == 2 else { return }
            isUnderWay.withValue { $0 = true }
            _ = goOn.wait(timeout: .now() + 60)
        }
        let changes: JSONValue = ["summary": "", "folder": "Downloads/Slow", "changes": [["do": "move", "from": .array((0..<4).map { .string("\($0).txt") }), "to": "In"]]]
        // The call itself is answered, which is what Claude Code waits for before it makes another.
        let router = state.router
        router.beginTurn(mode: .act)
        var answered: MCPToolResult?
        Task { answered = await router.answer(name: "change_files", arguments: changes) }
        _ = await waitUntil(10) { isUnderWay.withValue { $0 } }
        await snooze(0.3)
        let isWaitedFor = answered == nil
        router.cancelTurn()
        let isLeft = await waitUntil(2) { answered != nil }
        check("after Stop, a change that takes long to end isn't waited for", isWaitedFor && isLeft && answered?.isError == true && state.files.isWorking, otherwise: "waited \(isWaitedFor), answered \(isLeft)")
        router.endTurn()
        goOn.signal()
        _ = await waitUntil(5) { !state.files.isWorking }
        if let change = state.files.undoable.first, change.id != earlier?.id { _ = await state.files.undo(change.id) }
        isUnderWay.withValue { $0 = false }

        state.draft = ""
        let picture = state.router.capturer.pictureForTesting
        state.router.capturer.pictureForTesting = practicePicture()
        defer { state.router.capturer.pictureForTesting = picture }
        _ = state.send(TestHarness.request("Move them all", [["tool": "change_files", "args": changes], ["say": "Moved."]]), mode: .act)
        let under = await waitUntil(10) { isUnderWay.withValue { $0 } }
        state.stop()
        _ = await waitUntil(10) { state.phase == .idle }
        let began = Date()
        _ = await turn(harness, "Look at the screen", [["tool": "screenshot", "echo": true]])
        let took = Date().timeIntervalSince(began)
        check("after Stop, the next request doesn't wait for a change that is still ending", under && state.files.isWorking && result(harness).hasPrefix("Screenshot") && took < 12,
              otherwise: "under way \(under), then \(state.files.isWorking), \(took) s: \(result(harness).prefix(120))")
        await testWhileAChangeIsEnding(harness, earlier)
        goOn.signal()
        state.files.beforeEachStep = nil
        let isTold = await waitUntil(5) { !state.files.isWorking && self.fileLines(harness).last?.state == .canUndo }
        let moved = names(harness, "Downloads/Slow/In").count
        check("what it came to shows in the chat once it is over, and can be undone", isTold && (1...2).contains(moved), otherwise: "\(moved) moved; \(harness.summary())")
        check("the history has it with the request it was for", state.history.entries.first { $0.outcome == .stopped }?.actions.map(\.text) == ["Moved \(moved) files into 1 new folder, then stopped"],
              otherwise: "\(state.history.entries.prefix(4).map { $0.actions.map(\.text) })")
        check("which is then what comes first", fileLines(harness).first { $0.id == earlier?.id }?.state == .made, otherwise: "\(fileLines(harness).suffix(3).map(\.state))")
        _ = await turn(harness, "Undo that", [["tool": "undo_files", "echo": true]])
        check("and what undo_files takes back", names(harness, "Downloads/Slow") == (0..<4).map { "\($0).txt" } && names(harness, "Downloads/Earlier") == ["b.txt"] && harness.toolResults.last?.isError == false,
              otherwise: "\(names(harness, "Downloads/Slow")), \(names(harness, "Downloads/Earlier")): \(result(harness))")
        if let earlier { state.undoFileChange(earlier.id) }
        check("with nothing under way any more, so does the button", await waitUntil(5) { self.names(harness, "Downloads/Earlier") == ["a.txt"] && !state.files.isWorking }, otherwise: harness.summary())
        for name in ["Slow", "Earlier"] { try? FileManager.default.removeItem(atPath: path(harness, "Downloads/\(name)")) }
    }

    /// Meanwhile Claude can look at files, and nothing else is changed or undone. Whoever wants that hears why, at once.
    private func testWhileAChangeIsEnding(_ harness: TestHarness, _ earlier: FileChangeLine?) async {
        let state = harness.state
        let names = names(harness, "Downloads")
        var began = Date()
        _ = await turn(harness, "What is in there now?", [["tool": "list_files", "args": ["folder": "Downloads"]], ["tool": "read_file", "args": ["path": "Downloads/Earlier/b.txt"]]])
        let looks = harness.toolResults.suffix(2)
        check("while a stopped change is still ending, Claude can look at files", looks.count == 2 && looks.first?.text.hasPrefix("Downloads has") == true && looks.last?.isError == false
              && state.files.isWorking && Date().timeIntervalSince(began) < 8, otherwise: "\(looks.map { $0.text.prefix(80) }), \(state.files.isWorking), \(Date().timeIntervalSince(began)) s")

        // Not after the question, either.
        state.setAskLevel(.changes)
        began = Date()
        _ = await turn(harness, "Then only one of them", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "trash", "from": ["Downloads/Slow/3.txt"]]]]],
                                                          ["tool": "new_file", "args": ["path": "Downloads/Left.txt", "text": "x"]], ["tool": "undo_files"]])
        state.setAskLevel(.important)
        let told = harness.toolResults.suffix(3)
        check("another change, a new file and Undo are told at once that it is", told.map(\.tool) == ["change_files", "new_file", "undo_files"]
              && told.allSatisfy { $0.isError && $0.text == FileWording.stillEnding(isUndo: false) } && state.files.isWorking && Date().timeIntervalSince(began) < 8,
              otherwise: "\(told.map { $0.text.prefix(80) }), \(state.files.isWorking), \(Date().timeIntervalSince(began)) s")
        check("so nothing is changed, and nothing from before undone", self.names(harness, "Downloads") == names && self.names(harness, "Downloads/Earlier") == ["b.txt"]
              && self.names(harness, "Downloads/Slow").contains("3.txt"), otherwise: "\(self.names(harness, "Downloads")), \(self.names(harness, "Downloads/Earlier"))")

        guard let earlier else { return _ = check("there is a change from before", false) }
        state.setHint(nil)
        state.undoFileChange(earlier.id)
        await snooze(0.3)
        check("the button beside the one before says so, too, and stays", state.hint?.text == FileWording.undoHasToWait && self.names(harness, "Downloads/Earlier") == ["b.txt"]
              && fileLines(harness).first { $0.id == earlier.id }?.state == .canUndo, otherwise: "“\(state.hint?.text ?? "")”, \(self.names(harness, "Downloads/Earlier"))")
        state.setHint(nil)
        began = Date()
        await state.files.waitForChange(until: began.addingTimeInterval(1))
        check("and the requests after that don’t wait a moment for it each", Date().timeIntervalSince(began) < 0.5, otherwise: "\(Date().timeIntervalSince(began)) s")
    }

    /// A copy that has to be written out, as to another disk: it says how far it is, and Stop leaves nothing of it.
    private func testCopying(_ harness: TestHarness) async {
        let state = harness.state
        FolderDisk.actsAsSimpleDisk = true
        defer { FolderDisk.actsAsSimpleDisk = false }
        for number in 0..<6 { put(harness, "Downloads/Film/\(number).txt", String(repeating: "film ", count: 200_000)) }
        chflags(path(harness, "Downloads/Film/3.txt"), UInt32(UF_IMMUTABLE))
        defer { chflags(path(harness, "Downloads/Film/3.txt"), 0) }
        var said: [String] = []
        let former = state.files.onProgress
        state.files.onProgress = { said.append($0); former($0) }
        defer { state.files.onProgress = former }
        // It takes its time: the first word on how far it is comes after a second.
        state.files.beforeEachStep = { _ in Thread.sleep(forTimeInterval: 1.1) }
        let copy: JSONValue = ["tool": "change_files", "args": ["summary": "", "folder": "Downloads", "changes": [["do": "copy", "from": ["Film"]]]]]
        _ = await turn(harness, "Copy it", [copy, ["say": "Copied."]])
        check("a large copy says how much of it there is", said.first?.hasPrefix("Copying “Film” (") == true && said.first?.hasSuffix(" of 6.0 MB)…") == true, otherwise: "\(said)")
        check("and is whole, also what is locked in it", names(harness, "Downloads/Film 2").count == 6 && says(harness, "Downloads/Film 2/3.txt")?.count == 1_000_000)
        chflags(path(harness, "Downloads/Film 2/3.txt"), 0)
        try? FileManager.default.removeItem(atPath: path(harness, "Downloads/Film 2"))
        state.files.beforeEachStep = nil
        put(harness, "Downloads/Before.txt")
        _ = await turn(harness, "Rename it", [["tool": "change_files", "args": ["summary": "", "changes": [["do": "rename", "from": ["Downloads/Before.txt"], "to": "After.txt"]]]]])

        let isWaiting = Locked(false)
        state.files.beforeEachStep = { _ in
            isWaiting.withValue { $0 = true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        state.draft = ""
        _ = state.send(TestHarness.request("Copy it again", [copy, ["say": "Copied."]]), mode: .act)
        _ = await waitUntil(10) { isWaiting.withValue { $0 } }
        state.stop()
        _ = await waitUntil(10) { state.phase == .idle && !state.files.isWorking }
        state.files.beforeEachStep = nil
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: path(harness, "Downloads"))) ?? []).filter { $0.hasPrefix("Film 2") || $0.hasPrefix(FolderDisk.unfinishedPrefix) }
        check("Stop leaves nothing of a copy", left.isEmpty, otherwise: "\(left)")
        // “Undo that”, said to what came to nothing, isn't about what Claude did before it.
        _ = await turn(harness, "Undo that", [["tool": "undo_files"]])
        check("with nothing of it to undo, Claude hears so before anything else is undone", harness.toolResults.last?.isError == true && result(harness).contains("was stopped before anything was changed")
              && result(harness).contains("renamed 1 file") && names(harness, "Downloads").contains("After.txt"), otherwise: result(harness))
        _ = await turn(harness, "No, the name", [["tool": "undo_files"]])
        check("and can still undo what was before", harness.toolResults.last?.isError == false && names(harness, "Downloads").contains("Before.txt"), otherwise: result(harness))
        try? FileManager.default.removeItem(atPath: path(harness, "Downloads/Before.txt"))
    }

    /// A folder on a disk in the network that has stopped answering holds up neither Stop nor the other folders.
    private func testADiskThatDoesNotAnswer(_ harness: TestHarness) async {
        let state = harness.state
        let folders = state.files.folders
        put(harness, "Network/x.txt")
        guard folders.add(url(harness, "Network")) else { return _ = check("a second folder can be added", false, folders.problem ?? "") }
        await folders.refresh()
        let isHeld = Locked(true)
        let goOn = DispatchSemaphore(value: 0)
        folders.beforeLooking = { path in
            if path.hasSuffix("/Network"), isHeld.withValue({ $0 }) { _ = goOn.wait(timeout: .now() + 60) }
        }
        var took: [Double] = []
        for _ in 1...3 {
            let started = Date()
            _ = await turn(harness, "Look in Downloads", [["tool": "list_files", "args": ["folder": "Downloads"], "echo": true]])
            took.append(Date().timeIntervalSince(started))
            guard result(harness).hasPrefix("Downloads has") else { break }
        }
        check("with one folder’s disk not answering, Claude works on in the others", result(harness).hasPrefix("Downloads has") && took.count == 3 && (took.last ?? 99) < 8,
              otherwise: "\(took): \(result(harness))")
        isHeld.withValue { $0 = false }
        for _ in 1...10 { goOn.signal() }
        rename(path(harness, "Network"), path(harness, "Network again"))
        await folders.refresh()
        _ = await waitUntil(5) { folders.folders.last?.label == "Network again" }
        check("once it answers, it is looked after again", folders.folders.last?.label == "Network again", otherwise: "\(folders.folders.map(\.label))")
        folders.beforeLooking = nil

        // What was left behind on Stop waits by itself.
        let worker = FileWorker()
        let left = DispatchSemaphore(value: 0)
        var isStopped = false
        Task { await snooze(0.1); isStopped = true }
        let began = Date()
        let answer = await worker.run(stopped: { isStopped }, leavesOnStop: true) { _ -> Int in
            _ = left.wait(timeout: .now() + 60)
            return 1
        }
        let next = await worker.run { _ in 2 }
        check("Stop ends the waiting for a disk that doesn’t answer, and what comes next doesn’t wait for it either", answer == nil && next == 2 && Date().timeIntervalSince(began) < 10,
              otherwise: "\(String(describing: answer)), \(String(describing: next)), \(Date().timeIntervalSince(began)) s")
        left.signal()
        if let last = folders.folders.last, last.label.hasPrefix("Network") { folders.remove(last.id) }
    }

    private func testFilesInOtherModes(_ harness: TestHarness) async {
        let state = harness.state
        for mode in [AssistMode.guide, .answer] {
            _ = await turn(harness, "Look and move", [["tool": "list_files", "args": ["folder": "Downloads"]],
                                                      ["tool": "change_files", "args": ["summary": "", "changes": [["do": "trash", "from": ["Downloads/one.pdf"]]]]],
                                                      ["tool": "new_file", "args": ["path": "Downloads/x.txt", "text": "x"]], ["tool": "undo_files"], ["say": "No."]], mode: mode)
            let results = Array(harness.toolResults.suffix(4))
            check("\(mode.title): Claude can look, but not change anything", results.first?.isError == false && results.dropFirst().allSatisfy { $0.isError && $0.text.contains("change files") }
                  && names(harness, "Downloads").contains("one.pdf") && !names(harness, "Downloads").contains("x.txt"), otherwise: "\(results.map(\.text))")
        }
        state.mode = .act
    }

    private func testNewFiles(_ harness: TestHarness) async {
        let state = harness.state
        let list: JSONValue = ["path": "Downloads/Packing list", "text": "Passport\nTickets"]
        _ = await turn(harness, "Make a packing list", [["tool": "new_file", "args": list, "echo": true], ["tool": "new_file", "args": list, "echo": true]])
        check("Claude makes a text file, and never in place of another", says(harness, "Downloads/Packing list.txt") == "Passport\nTickets"
              && says(harness, "Downloads/Packing list 2.txt") == "Passport\nTickets" && fileLines(harness).suffix(2).map(\.text) == ["Made “Packing list.txt”", "Made “Packing list 2.txt”"],
              otherwise: harness.summary())
        check("the history says so without its name", state.history.entries.first?.actions.map(\.text) == ["Made a text file", "Made a text file"],
              otherwise: "\(state.history.entries.first?.actions ?? [])")
        _ = await turn(harness, "Make a program", [["tool": "new_file", "args": ["path": "Downloads/run.command", "text": "echo"], "echo": true]])
        check("only a text file", harness.toolResults.last?.isError == true && !names(harness, "Downloads").contains("run.command"), otherwise: result(harness))
        _ = await turn(harness, "Make it elsewhere", [["tool": "new_file", "args": ["path": "Downloads/way out/x.txt", "text": "x"], "echo": true]])
        check("and only in the folder", harness.toolResults.last?.isError == true && names(harness, "Private") == ["diary.txt"], otherwise: result(harness))
        state.setAskLevel(.changes)
        let asked = await question(harness, "Make another", [["tool": "new_file", "args": ["path": "Downloads/Notes.md", "text": "One\nTwo"], "echo": true]])
        check("before it is made, the user can see what it says", asked && state.approval?.action == "Make the text file “Notes.md” in “Downloads”"
              && state.approval?.files?.groups.first?.lines == ["One", "Two"], otherwise: "\(String(describing: state.approval))")
        if asked { _ = await answer(harness, false) }
        check("not allowed, it isn’t", !names(harness, "Downloads").contains("Notes.md"))
        state.setAskLevel(.important)
    }

    // MARK: Claude asks for a folder

    private func testAskingForAFolder(_ harness: TestHarness) async {
        let state = harness.state
        let folders = state.files.folders
        put(harness, "Desktop/old.txt")
        put(harness, "Documents/letter.txt")
        func wishRow() -> TranscriptItem? { state.items.last { if case .chooseFolder = $0.kind { return true } else { return false } } }

        _ = await turn(harness, "Tidy my desktop", [["say": "I can do that in seconds once you choose it. [choose folder: ~/Desktop]"],
                                                    ["then": [[["tool": "list_files", "args": ["folder": "Desktop"]], ["say": "On it."]]]]])
        check("when Claude needs a folder it hasn’t got, its reply comes with a button, and without the mark",
              harness.lastAssistantText == "I can do that in seconds once you choose it." && wishRow()?.kind == .chooseFolder(FolderWish(path: "~/Desktop", mode: .act))
                  && !(state.history.entries.first?.reply ?? "[").contains("["), otherwise: harness.summary())
        // The panel is closed without choosing.
        var starts: [String?] = []
        var refusedLibrary = false
        folders.hooks.choose = { start, _, done in
            starts.append(start)
            done(nil)
        }
        if let row = wishRow() { state.chooseFolder(forRow: row.id) }
        _ = await waitUntil(3) { !starts.isEmpty }
        check("nothing is chosen until the user has picked one", starts == [path(harness, "Desktop")] && folders.folders.count == 1 && wishRow() != nil && state.phase == .idle,
              otherwise: "\(starts), \(folders.folders.map(\.label))")
        let requests = harness.received.count
        folders.hooks.choose = { [self] start, refusal, done in
            refusedLibrary = refusal(url(harness, "Library"))?.why == .library && refusal(url(harness, "Desktop")) == nil
            done(start.map { URL(fileURLWithPath: $0) })
        }
        if let row = wishRow() { state.chooseFolder(forRow: row.id) }
        _ = await waitUntil(10) { harness.received.count > requests && state.phase == .idle }
        check("the panel says no to folders that can’t be chosen", refusedLibrary)
        check("once the user has picked it, Claude goes on by itself", folders.folders.map(\.label) == ["Downloads", "Desktop"] && wishRow() == nil
              && (harness.received.last ?? "").contains("\n[folders you can work in: Downloads (~/Downloads), Desktop (~/Desktop)]\n\(FolderNotes.goAhead)")
              && harness.kinds.contains(.note("Claude can work in “Desktop” now.")) && result(harness).contains("old.txt") && harness.lastAssistantText == "On it.",
              otherwise: "\(harness.received.last?.prefix(300) ?? ""); \(harness.summary())")
        let kept = state.history.entries.first
        check("all of it is one request in the history, in the user’s words", kept?.text.hasPrefix("Tidy my desktop") == true && kept?.origin == .user
              && kept?.actions.map(\.text) == ["Looked through a folder"] && kept?.reply == "On it." && kept?.outcome.isDone == true,
              otherwise: "\(kept.map { "\($0.text.prefix(40)): \($0.actions.map(\.text)), \($0.reply)" } ?? "none")")
        _ = await turn(harness, "Tidy my desktop again", [["say": "Done. [choose folder: ~/Desktop]"]])
        check("no button for a folder Claude has already", wishRow() == nil && harness.lastAssistantText == "Done.", otherwise: harness.summary())

        // With the chat closed, it opens: the user is needed.
        state.hidePanel()
        _ = state.sendWithChatClosed(TestHarness.request("Tidy my documents", [["say": "Choose it first. [choose folder: ~/Documents]"]]), mode: .act)
        _ = await waitUntil(10) { state.phase == .idle }
        check("a request made with the chat closed opens it when Claude needs a folder", harness.panel.isVisible && wishRow() != nil, otherwise: harness.summary())
        // The user adds the folder in Settings instead. The button then only says to go ahead.
        var panels = 0
        folders.hooks.choose = { _, _, done in
            panels += 1
            done(nil)
        }
        folders.add(url(harness, "Documents"))
        let isOffered = await waitUntil(3) { wishRow()?.kind == .chooseFolder(FolderWish(path: "~/Documents", mode: .act, chosen: "Documents")) }
        let sent = harness.received.count
        check("a folder added in Settings meanwhile is no dead end: the button says to go ahead", isOffered && state.phase == .idle, otherwise: harness.summary())
        if let row = wishRow() { state.chooseFolder(forRow: row.id) }
        _ = await waitUntil(10) { harness.received.count > sent && state.phase == .idle }
        check("and Claude goes on without a panel", panels == 0 && harness.received.count == sent + 1 && (harness.received.last ?? "").contains(FolderNotes.goAhead)
              && harness.kinds.contains(.note("Claude can work in “Documents” now.")) && wishRow() == nil, otherwise: "\(panels) panels; \(harness.summary())")
        // Claude didn't say which: one that is on the list already will do.
        _ = await turn(harness, "Tidy that folder", [["say": "Which one? [choose folder]"]])
        folders.hooks.choose = { [self] _, refusal, done in
            panels += 1
            let isRefused = refusal(url(harness, "Documents")) != nil || refusal(url(harness, "Library")) == nil
            done(isRefused ? nil : url(harness, "Documents"))
        }
        let before2 = harness.received.count
        if let row = wishRow() { state.chooseFolder(forRow: row.id) }
        _ = await waitUntil(10) { harness.received.count > before2 && state.phase == .idle }
        check("nor is picking one that is on the list already", panels == 1 && harness.received.count == before2 + 1 && folders.folders.count == 3 && folders.problem == nil,
              otherwise: "\(panels) panels, \(folders.problem ?? "no problem"); \(harness.summary())")
        if let last = folders.folders.last { folders.remove(last.id) }

        // Another request makes the button go; so does it once the conversation is over.
        _ = await turn(harness, "Never mind", [["say": "OK. [choose folder]"]])
        check("a later request takes the button away", state.items.filter { if case .chooseFolder = $0.kind { return true } else { return false } }.count == 1)
        let before = harness.received.count
        state.restartForNewSettings()
        _ = await waitUntil(10) { state.stepGiverIsGone }
        folders.hooks.choose = { [self] _, _, done in done(url(harness, "Documents")) }
        state.draft = ""
        if let row = wishRow() { state.chooseFolder(forRow: row.id) }
        _ = await waitUntil(5) { !state.draft.isEmpty }
        check("in a conversation that is over, the request waits in the text field instead", harness.received.count == before && state.draft.hasPrefix("Never mind")
              && state.hint?.isNews == true && folders.folders.count == 3, otherwise: "“\(state.draft.prefix(60))”, \(folders.folders.map(\.label))")
        state.draft = ""
        state.setHint(nil)
    }

    // MARK: Keeping them

    private func testKeepingFolders(_ harness: TestHarness) async {
        let state = harness.state
        let folders = state.files.folders
        func again() async -> WorkFolders {
            let desk = FileDesk(defaults: harness.defaults)
            await desk.folders.refresh()
            return desk.folders
        }
        let afresh = await again()
        check("the folders are kept", afresh.folders.map(\.label) == ["Downloads", "Desktop", "Documents"] && afresh.folders.allSatisfy { $0.state == .ready },
              otherwise: "\(afresh.folders)")
        rename(path(harness, "Desktop"), path(harness, "Table top"))
        await folders.refresh()
        check("one that gets another name is still the one the user chose", folders.folders.map(\.label) == ["Downloads", "Table top", "Documents"], otherwise: "\(folders.folders)")
        _ = await turn(harness, "Look at it", [["tool": "list_files", "args": ["folder": "Table top"], "echo": true]])
        check("and Claude hears its new name", (harness.received.last ?? "").contains("Table top (~/Table top)") && result(harness).contains("old.txt"), otherwise: result(harness))

        rename(path(harness, "Documents"), path(harness, "Library/Documents"))
        rename(path(harness, "Table top"), root.appendingPathComponent("Table top").path)
        await folders.refresh()
        check("one that is gone, or somewhere Claude has no business, shows as missing", folders.folders.map(\.state) == [.ready, .missing, .missing],
              otherwise: "\(folders.folders)")
        _ = await turn(harness, "Look again", [["tool": "list_files", "args": ["folder": "Table top"], "echo": true], ["tool": "list_files", "args": ["folder": "Documents"], "echo": true]])
        check("and Claude can’t get at it", (harness.received.last ?? "").contains("[folders you can work in: Downloads (~/Downloads)]")
              && harness.toolResults.suffix(2).allSatisfy { $0.isError && $0.text.contains("isn't in a folder you can work in") }, otherwise: result(harness))
        rename(path(harness, "Library/Documents"), path(harness, "Documents"))
        await folders.refresh()
        check("once it is back, it is there again", folders.folders.map(\.state) == [.ready, .missing, .ready], otherwise: "\(folders.folders)")

        // As when the user says no to macOS's question: the folder can't be opened.
        chmod(path(harness, "Documents"), 0)
        _ = await turn(harness, "Look in my documents", [["tool": "list_files", "args": ["folder": "Documents"], "echo": true]])
        _ = await waitUntil(3) { folders.folders.last?.state == .denied }
        check("a folder macOS doesn’t let Wingsuit into: Claude hears why, and so does the user in Settings", harness.toolResults.last?.isError == true
              && result(harness).contains("macOS doesn't let Wingsuit into “Documents”") && folders.folders.map(\.state) == [.ready, .missing, .denied],
              otherwise: "\(result(harness)); \(folders.folders)")
        chmod(path(harness, "Documents"), 0o755)
        await folders.refreshForSettings()
        check("allowed since, it is ready as soon as Settings is looked at again", folders.folders.map(\.state) == [.ready, .missing, .ready], otherwise: "\(folders.folders)")

        for folder in folders.folders { folders.remove(folder.id) }
        let launches = harness.launches.count
        _ = await turn(harness, "And without any?", [["say": "None."]])
        check("taken off the list, they are out of Claude’s reach at once", (harness.received.last ?? "").contains("\n[folders you can work in: none]\n")
              && !hasFileTools(harness.receivedTools.last) && !(harness.receivedTools.last ?? []).contains("read_file") && harness.launches.count == launches,
              otherwise: (harness.receivedTools.last ?? []).joined(separator: ", "))
        let none = await again()
        check("and stay off", none.isEmpty && state.files.folders.isEmpty)
    }

    private func testFolderSettings(_ harness: TestHarness) async {
        let state = harness.state
        let folders = state.files.folders
        put(harness, "Desktop/x.txt")
        folders.add(url(harness, "Downloads"))
        check("Settings offers the usual folders that aren’t on the list yet", folders.suggestions == ["Desktop", "Documents"], otherwise: "\(folders.suggestions)")
        folders.addSuggestion("Desktop")
        check("and adds one with a click", folders.folders.map(\.label) == ["Downloads", "Desktop"] && folders.suggestions == ["Documents"], otherwise: "\(folders.folders)")
        folders.hooks.choose = { [self] _, _, done in done(url(harness, "Library")) }
        folders.choose()
        check("one picked in the panel is looked at once more", folders.folders.count == 2 && folders.problem?.contains("“Library” can’t be chosen.") == true)

        let tab = state.settingsTabs.current
        state.settingsTabs.show(.privacy)
        let window = SettingsWindowController.makeWindow(app: state, view: SettingsView(
            app: state, recorder: ShortcutRecorder(app: state, systemShortcuts: { [] }), actions: SettingsActions()))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        func scrollViews(_ view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
        }
        /// How much there is in the tab, whether it shows or has to be scrolled to.
        func height() -> CGFloat {
            window.layoutIfNeeded()
            return scrollViews(window.contentView).compactMap(\.documentView?.frame.height).max() ?? 0
        }
        window.fitHeight(animated: false)
        _ = await waitUntil(3) { height() > 200 }
        // The panel is closed without choosing, and what was wrong with the last one is no longer said.
        let withProblem = height()
        folders.hooks.choose = { _, _, done in done(nil) }
        folders.choose()
        _ = await waitUntil(3) { height() < withProblem - 10 }
        let two = height()
        folders.addSuggestion("Documents")
        _ = await waitUntil(3) { height() > two + 20 }
        let three = height()
        if let last = folders.folders.last { folders.remove(last.id) }
        _ = await waitUntil(3) { abs(height() - two) < 2 }
        check("Settings › Privacy has a line for each folder, and one for what was wrong while it matters",
              withProblem > two + 10 && two > 200 && three > two + 20 && abs(height() - two) < 2, otherwise: "\(withProblem), \(two), \(three), \(height())")
        window.close()
        state.settingsTabs.show(tab)
        state.offLimits.stopWatchingRunningApps()
    }

    private func testNoNamesInTheLog(_ harness: TestHarness) {
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        guard !Log.isDebug else { return info("the log never holds the name of a file", "not looked at: debug logging is on") }
        let words = [Self.secretName, "one.pdf", "Papers", "Packing list", "diary", "Table top", "Rent January", "Sort Downloads"]
        let found = words.filter(log.contains)
        check("the log says what was done with files, and never holds a name", log.contains("Files: ") && log.contains("Folders: one added") && found.isEmpty,
              otherwise: found.joined(separator: ", "))
        let history = harness.state.history.entries.flatMap(\.actions).map(\.text).filter { text in words.contains(where: text.contains) }
        check("nor does what the history says was done", history.isEmpty, otherwise: history.joined(separator: ", "))
    }
}
