import Foundation

// What the review of the folders Claude can work in found, one test for each. Called from runFoldersTests().

func runFoldersFixTests() {
    for isSimple in [false, true] {
        FolderDisk.actsAsSimpleDisk = isSimple
        testWholeCopies()
        testLockedCopies()
        testCopiesByTheList()
        testUndoingLater()
    }
    FolderDisk.actsAsSimpleDisk = false
    testDisksThatFillUp()
    testLongAnswers()
    testNamesThatLookTheSame()
    testWhichDocuments()
    testNamesWithDots()
    testPackagesStayPackages()
    testHiddenOnly()
    testPlansThatWouldFailHalfway()
    testCloudDrives()
    testSharing()
    testDateAdded()
    testWordsForFiles()
}

private func list(_ changes: JSONValue...) -> JSONValue { ["folder": "Downloads", "changes": .array(changes)] }

private func isLocked(_ test: FoldersTestHome, _ path: String) -> Bool {
    var facts = stat()
    return lstat(test.home + "/" + path, &facts) == 0 && facts.st_flags & UInt32(UF_IMMUTABLE) != 0
}

@discardableResult
private func lock(_ test: FoldersTestHome, _ path: String, _ isOn: Bool = true) -> Bool { lchflags(test.home + "/" + path, isOn ? UInt32(UF_IMMUTABLE) : 0) == 0 }

/// Everything in the home folder, and in the Trash, with what the files say.
private func everything(_ test: FoldersTestHome) -> [String] {
    [test.home, test.trashFolder].flatMap { top in
        ((try? FileManager.default.subpathsOfDirectory(atPath: top)) ?? []).map { path in
            "\((top as NSString).lastPathComponent)/\(path)" + ((try? String(contentsOfFile: top + "/" + path, encoding: .utf8)).map { " = \($0)" } ?? "")
        }
    }.sorted()
}

/// Writes to a file where it is, as an app does that has it open.
private func add(_ text: String, to path: String, _ test: FoldersTestHome) {
    guard let file = FileHandle(forWritingAtPath: test.home + "/" + path) else { return }
    file.seekToEndOfFile()
    file.write(Data(text.utf8))
    try? file.close()
}

private func unfinished(_ test: FoldersTestHome) -> [String] { everything(test).filter { $0.contains(FolderDisk.unfinishedPrefix) } }

// MARK: - Copies

private func testWholeCopies() {
    section("Files: a copy is whole, or there is none")
    /// A folder to copy, and what is wrong with it from the moment the list has been checked.
    func copying(thenTrash: Bool, _ spoil: (FoldersTestHome) -> Void) -> (run: FileRun?, test: FoldersTestHome) {
        let test = FoldersTestHome()
        test.choose("Downloads")
        test.choose("Stick")
        for name in ["one", "two", "three"] { test.write("Downloads/Taxes/\(name).txt", name) }
        test.write("Downloads/Taxes/2025/four.txt", "four")
        var changes: [JSONValue] = [["do": "copy", "from": ["Taxes"], "to": "~/Stick"]]
        if thenTrash { changes.append(["do": "trash", "from": ["Taxes"]]) }
        let disk = test.disk()
        guard case .success(let plan) = test.plan(["folder": "Downloads", "changes": .array(changes)], on: disk) else { return (nil, test) }
        spoil(test)
        return (test.runner(disk).run(plan), test)
    }
    for (what, name) in [("a file", "two.txt"), ("a folder", "2025")] {
        let (run, test) = copying(thenTrash: true) { chmod($0.home + "/Downloads/Taxes/" + name, 0) }
        expect(run?.done.isEmpty == true && run?.failed?.step.action == .copy && run?.failed?.problem.message == "macOS doesn't allow that with “\(name)” in “Taxes”.",
               "\(what) in it that can't be read ends the copy: \(run?.failed?.problem.message ?? "done")")
        expect(test.has("Downloads/Taxes/two.txt") && test.inTrash.isEmpty && test.names("Stick").isEmpty && run?.leftIn == nil,
               "the original stays where it is, and no part of a copy is left: \(everything(test))")
    }
    for name in ["two.txt", "2025"] {
        let test = FoldersTestHome()
        test.choose("Downloads")
        test.write("Downloads/Taxes/two.txt")
        test.write("Downloads/Taxes/2025/four.txt")
        chmod(test.home + "/Downloads/Taxes/" + name, 0)
        expectEqual(test.problem(list(["do": "copy", "from": ["Taxes"]])), "1. copy “Taxes”: macOS doesn't let Wingsuit read “\(name)” in it, so it can't be copied.",
                    "and is found out beforehand")
    }
    let (fine, moved) = copying(thenTrash: true) { _ in }
    expect(fine?.isWhole == true && moved.read("Stick/Taxes/2025/four.txt") == "four" && moved.inTrash == ["Taxes"], "whole, it lets the original go: \(fine?.failed?.problem.message ?? "")")

    // Worked on between the copy and the Trash, the original has something that the copy doesn't.
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.write("Downloads/Taxes/one.txt", "one")
    test.write("Downloads/note.txt", "note")
    let disk = test.disk()
    for (name, inside) in [("Taxes", "Taxes/new.txt"), ("note.txt", "note.txt")] {
        guard case .success(let plan) = test.plan(list(["do": "copy", "from": [.string(name)], "to": "Copies"], ["do": "trash", "from": [.string(name)]]), on: disk) else {
            expect(false, "that can be planned")
            continue
        }
        var runner = test.runner(disk)
        runner.progress = { index in
            guard plan.steps[index].action == .trash else { return }
            if name == inside { add("written just now", to: "Downloads/" + name, test) } else { test.write("Downloads/" + inside, "written just now") }
        }
        let run = runner.run(plan)
        expect(run.failed?.problem.message == "“\(name)” has changed since it was copied, so it stays where it is." && test.has("Downloads/" + name) && test.inTrash.isEmpty,
               "\(name): \(run.failed?.problem.message ?? "gone")")
    }
    // The list may change something in it itself.
    test.write("Downloads/Plans/a.txt")
    let own = test.change(list(["do": "copy", "from": ["Plans"], "to": "Copies"], ["do": "rename", "from": ["Plans/a.txt"], "to": "b"], ["do": "trash", "from": ["Plans"]]))
    expect(own?.isWhole == true && test.inTrash == ["Plans"], own?.failed?.problem.message ?? "no plan")

    // What belongs to a file goes along: its dates, its tags, whether it can be run, and that it came from the internet.
    let kept = FoldersTestHome()
    kept.choose("Downloads")
    kept.write("Downloads/Set/tool", "run me")
    let tool = kept.home + "/Downloads/Set/tool", quarantine = "0083;00000000;Safari;", tag = "com.example.tag"
    for path in [tool, kept.home + "/Downloads/Set"] { setxattr(path, tag, "blue", 4, 0, 0) }
    setxattr(tool, "com.apple.quarantine", quarantine, quarantine.utf8.count, 0, 0)
    chmod(tool, 0o755)
    let day = [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)]
    for path in [tool, kept.home + "/Downloads/Set"] { utimes(path, day) }
    expect(kept.change(list(["do": "copy", "from": ["Set"]], ["do": "copy", "from": ["Set/tool"], "to": "Copies"]))?.isWhole == true)
    for path in ["Set 2/tool", "Copies/tool", "Set 2"] {
        var facts = stat()
        let full = kept.home + "/Downloads/" + path
        expect(lstat(full, &facts) == 0 && facts.st_mtimespec.tv_sec == 1_600_000_000 && facts.st_mode & 0o777 == 0o755 && getxattr(full, tag, nil, 0, 0, 0) == 4,
               "\(path): \(facts.st_mtimespec.tv_sec) \(String(facts.st_mode & 0o777, radix: 8))")
        if path != "Set 2" { expect(getxattr(full, "com.apple.quarantine", nil, 0, 0, 0) > 0, "\(path) still counts as downloaded") }
    }

    // What isn't a file has nothing in it to copy. That is said.
    let odd = FoldersTestHome()
    odd.choose("Downloads")
    odd.write("Downloads/Work/a.txt", "a")
    mkfifo(odd.home + "/Downloads/Work/pipe", 0o644)
    if let run = odd.change(list(["do": "copy", "from": ["Work"]])) {
        expect(run.isWhole && odd.names("Downloads/Work 2") == ["a.txt"], "a pipe is left out: \(run.failed?.problem.message ?? "")")
        let reply = FileWording.reply(run, alreadyThere: 0, reader: odd.disk().reader)
        expect(reply.contains("1 thing in what was copied is not in the copy"), reply)
    } else { expect(false, "that can be planned") }

    // Folders in folders in folders: as deep as anybody has them, and beyond that, there is no copy rather than part of one.
    for (depth, isFine) in [(50, true), (70, false)] {
        let deep = FoldersTestHome()
        deep.choose("Downloads")
        deep.write("Downloads/D" + String(repeating: "/d", count: depth) + "/end.txt", "the end")
        let run = deep.change(list(["do": "copy", "from": ["D"]]))
        expect(run?.isWhole == isFine && deep.names("Downloads") == (isFine ? ["D", "D 2"] : ["D"]) && unfinished(deep).isEmpty
               && (isFine || run?.failed?.problem.message.contains("too many folders inside one another") == true), "\(depth): \(run?.failed?.problem.message ?? "done")")
        if isFine { expectEqual(deep.read("Downloads/D 2" + String(repeating: "/d", count: depth) + "/end.txt"), "the end") }
    }

    // The comparison by itself, with something missing, something cut short, and something that is new since.
    let compared = FoldersTestHome()
    compared.choose("Downloads")
    for folder in ["A", "B"] { for name in ["one", "In/two"] { compared.write("Downloads/\(folder)/\(name).txt", name) } }
    func lacking(since seconds: Int) -> String? {
        let disk = compared.disk()
        guard let folder = try? disk.open(FilePlace(folder: compared.folders[0].id)) else { return "no folder" }
        return try? FolderDisk.lacking(in: "B", folder, of: "A", folder, since: timespec(tv_sec: seconds, tv_nsec: 0))
    }
    let later = Int(Date().timeIntervalSince1970) + 100
    expectEqual(lacking(since: later), nil, "it has everything")
    compared.write("Downloads/B/In/two.txt", "cut")
    expectEqual(lacking(since: later), "two.txt", "a file that is shorter")
    unlink(compared.home + "/Downloads/B/one.txt")
    unlink(compared.home + "/Downloads/B/In/two.txt")
    expect(lacking(since: later) != nil, "files that aren't there")
    expectEqual(lacking(since: 0), nil, "what was changed since is no fault of the copy")
}

private func testLockedCopies() {
    section("Files: locked things are copied, too")
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.write("Downloads/Contracts/a.txt", "a")
    test.write("Downloads/Contracts/In/b.txt", "b")
    test.write("Downloads/one.txt", "one")
    for path in ["Contracts/In/b.txt", "Contracts/In", "Contracts", "one.txt"] { lock(test, "Downloads/" + path) }
    let run = test.change(list(["do": "copy", "from": ["Contracts", "one.txt"], "to": "Copies"]))
    expect(run?.isWhole == true && test.names("Downloads/Copies") == ["Contracts", "one.txt"], "\(run?.failed?.problem.message ?? "") \(test.names("Downloads/Copies"))")
    expect(test.read("Downloads/Copies/Contracts/In/b.txt") == "b" && test.read("Downloads/Copies/Contracts/a.txt") == "a" && test.read("Downloads/Copies/one.txt") == "one",
           "with all that is in them: \(everything(test))")
    expect(["Contracts", "Contracts/In", "Contracts/In/b.txt", "one.txt"].allSatisfy { isLocked(test, "Downloads/Copies/" + $0) } && !isLocked(test, "Downloads/Copies/Contracts/a.txt"),
           "and locked as they are")
    expectEqual(unfinished(test), [], "nothing hidden stays behind")
    // Undo isn't kept from it by a lock that is only a copy, too.
    let undone = test.runner(test.disk()).undo(run?.done ?? [])
    expect(undone == FileRunner.Undone(back: 3) && test.inTrash == ["Contracts", "one.txt"] && !test.has("Downloads/Copies"), "\(undone)")

    // Stopped anywhere, or failed: nothing of it is left, though much of it is locked.
    for stopAt in 1...14 {
        let test = FoldersTestHome()
        test.choose("Downloads")
        for number in 0..<4 {
            test.write("Downloads/Contracts/\(number)/\(number).txt", String(repeating: "\(number)", count: 3000))
            lock(test, "Downloads/Contracts/\(number)/\(number).txt")
            lock(test, "Downloads/Contracts/\(number)")
        }
        lock(test, "Downloads/Contracts")
        let disk = test.disk()
        guard case .success(let plan) = test.plan(list(["do": "copy", "from": ["Contracts"]]), on: disk) else { return expect(false, "that can be planned") }
        var asked = 0
        var runner = test.runner(disk)
        runner.isStopped = { asked += 1; return asked > stopAt }
        let run = runner.run(plan)
        expect(run.isWhole || (run.wasStopped && test.names("Downloads") == ["Contracts"] && run.leftIn == nil), "stopped at \(stopAt): \(test.names("Downloads"))")
        expectEqual(unfinished(test), [])
    }
    let failing = FoldersTestHome()
    failing.choose("Downloads")
    failing.write("Downloads/Contracts/a.txt")
    failing.write("Downloads/Contracts/z/b.txt")
    let disk = failing.disk()
    if case .success(let plan) = failing.plan(list(["do": "copy", "from": ["Contracts"]]), on: disk) {
        for path in ["Contracts/a.txt", "Contracts"] { lock(failing, "Downloads/" + path) }
        chmod(failing.home + "/Downloads/Contracts/z/b.txt", 0)
        let run = failing.runner(disk).run(plan)
        expect(run.failed != nil && !(run.failed?.problem.message.contains("wingsuit-unfinished") ?? true) && unfinished(failing).isEmpty,
               "what it is called meanwhile is nobody's business: \(run.failed?.problem.message ?? "done")")
    } else { expect(false, "that can be planned") }

    // The folder it goes to is locked while the copy is made. It can't get its name then, nor be cleared away: that is said.
    let shut = FoldersTestHome()
    shut.choose("Downloads")
    shut.write("Downloads/Work/a.txt", "a")
    shut.folder("Downloads/In")
    if let folder = try? shut.disk().open(FilePlace(folder: shut.folders[0].id)), let target = try? FolderDisk.inner("In", of: folder) {
        do {
            _ = try FolderDisk.copy("Work", in: folder, to: target, as: onlyName("Work"), stopped: {
                // Asked for each thing on the way, and once more before it gets its name.
                if !shut.names("Downloads/In").isEmpty, unfinished(shut).contains(where: { $0.contains("a.txt") }) { lock(shut, "Downloads/In") }
                return false
            })
            expect(false, "it can't be finished")
        } catch {
            let problem = error as? FileProblem
            expect(problem?.message == "macOS doesn't allow that with “Work”." && problem?.leftIn == "In", "\(problem?.message ?? "\(error)"), left in \(problem?.leftIn ?? "no folder")")
        }
        expect(!unfinished(shut).isEmpty, "some of it is still there")
    } else { expect(false, "there is a folder") }

    // What was left behind long ago goes the next time something is written there.
    let left = FoldersTestHome()
    left.choose("Downloads")
    left.write("Downloads/a.txt", "a")
    left.write("Downloads/\(FolderDisk.unfinishedPrefix)old/big.bin", "half of it")
    lock(left, "Downloads/\(FolderDisk.unfinishedPrefix)old/big.bin")
    _ = left.change(list(["do": "copy", "from": ["a.txt"]]))
    expectEqual(unfinished(left).count, 2, "not what is fresh: another Wingsuit may be at it")
    let before = FolderDisk.oldestUnfinished
    FolderDisk.oldestUnfinished = -1
    _ = left.change(list(["do": "copy", "from": ["a.txt"]]))
    FolderDisk.oldestUnfinished = before
    expect(unfinished(left).isEmpty && left.names("Downloads") == ["a 2.txt", "a 3.txt", "a.txt"], "\(left.names("Downloads"))")
}

private func testCopiesByTheList() {
    section("Files: what comes after a copy in the list")
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.write("Downloads/Template/Contracts/blank.txt", "blank")
    test.write("Downloads/Template/cover.txt", "cover")
    test.write("Downloads/Template/old.txt", "old")
    test.write("Downloads/signed.txt", "signed")
    let run = test.change(list(
        ["do": "trash", "from": ["Template/old.txt"]],
        ["do": "copy", "from": ["Template"], "to": "Clients/New"],
        ["do": "move", "from": ["signed.txt"], "to": "Clients/New/Template/Contracts"],
        ["do": "rename", "from": ["Clients/New/Template/cover.txt"], "to": "Cover for New"],
        ["do": "trash", "from": ["Clients/New/Template/Contracts/blank.txt"]]
    ))
    expect(run?.isWhole == true, run?.failed?.problem.message ?? "no plan: \(test.problem(list(["do": "copy", "from": ["Template"], "to": "Clients/New"])))")
    expect(test.names("Downloads/Clients/New/Template") == ["Contracts", "Cover for New.txt"] && test.names("Downloads/Clients/New/Template/Contracts") == ["signed.txt"],
           "what is in a copy is known, as it is by then: \(everything(test))")
    expect(test.names("Downloads/Template") == ["Contracts", "cover.txt"] && test.read("Downloads/Template/Contracts/blank.txt") == "blank", "the original stays as it is")
    expect(test.problem(list(["do": "copy", "from": ["Template"], "to": "Clients/Old"], ["do": "trash", "from": ["Clients/Old/Template/nothing.txt"]]))
        .contains("there is no “nothing.txt”"), "nor is something in it that isn't in the original")
    expect(test.problem(list(["do": "trash", "from": ["Template/cover.txt"]], ["do": "copy", "from": ["Template"], "to": "X"], ["do": "trash", "from": ["X/Template/cover.txt"]]))
        .contains("there is no “cover.txt”"), "nor what was gone before it was copied")

    // Somebody puts something else in the place of what the list has made: what comes next doesn't get at that.
    func intruding(_ changes: JSONValue..., at index: Int, _ intrude: @escaping (FoldersTestHome) -> Void) -> (run: FileRun?, test: FoldersTestHome) {
        let test = FoldersTestHome()
        test.choose("Downloads")
        test.write("Downloads/Template/In/a.txt", "ours")
        test.write("Downloads/b.txt", "ours")
        let disk = test.disk()
        guard case .success(let plan) = test.plan(["folder": "Downloads", "changes": .array(changes)], on: disk) else { return (nil, test) }
        var runner = test.runner(disk)
        runner.progress = { if $0 == index { intrude(test) } }
        return (runner.run(plan), test)
    }
    func swap(_ path: String, _ inside: String) -> (FoldersTestHome) -> Void {
        { test in
            rename(test.home + "/Downloads/" + path, test.home + "/Before")
            test.write("Downloads/\(path)\(inside)", "theirs")
        }
    }
    var (outcome, there) = intruding(["do": "copy", "from": ["Template"], "to": "New"], ["do": "trash", "from": ["New/Template/In/a.txt"]], at: 2, swap("New/Template", "/In/a.txt"))
    expect(outcome?.failed?.problem.message == "the folder “Template” isn't the one it was when the list was checked." && there.read("Downloads/New/Template/In/a.txt") == "theirs",
           "another folder in the place of a copy: \(outcome?.failed?.problem.message ?? "done")")
    (outcome, there) = intruding(["do": "copy", "from": ["b.txt"], "to": "New"], ["do": "trash", "from": ["New/b.txt"]], at: 2, swap("New/b.txt", ""))
    expect(outcome?.failed?.problem.message.contains("isn't the one it was") == true && there.read("Downloads/New/b.txt") == "theirs",
           "another file in the place of a copy: \(outcome?.failed?.problem.message ?? "done")")
    (outcome, there) = intruding(["do": "new_folder", "to": "Bills"], ["do": "rename", "from": ["Bills"], "to": "Paid"], ["do": "move", "from": ["b.txt"], "to": "Paid"], at: 2, swap("Paid", "/x.txt"))
    expect(outcome?.failed?.problem.message.contains("isn't the one it was") == true && there.read("Downloads/b.txt") == "ours",
           "another folder in the place of a new one that has got another name: \(outcome?.failed?.problem.message ?? "done")")
}

private func testDisksThatFillUp() {
    section("Files: a disk that is full, or holds no large files")
    // A limit on how large a file may get stands in for a full disk: writing more fails, again and again.
    FolderDisk.actsAsSimpleDisk = true
    defer { FolderDisk.actsAsSimpleDisk = false }
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.write("Downloads/Film/lake.mov", String(repeating: "0123456789", count: 200_000))
    test.write("Downloads/Film/a.txt")
    signal(SIGXFSZ, SIG_IGN)
    var limit = rlimit()
    getrlimit(RLIMIT_FSIZE, &limit)
    let before = limit
    for name in ["Film", "Film/lake.mov"] {
        let disk = test.disk()
        guard case .success(let plan) = test.plan(list(["do": "copy", "from": [.string(name)], "to": "Copies"]), on: disk) else {
            expect(false, "that can be planned")
            continue
        }
        limit.rlim_cur = 500_000
        setrlimit(RLIMIT_FSIZE, &limit)
        var runner = test.runner(disk)
        // Should it go on for ever, this ends it.
        let deadline = Date().addingTimeInterval(10)
        runner.isStopped = { Date() > deadline }
        let run = runner.run(plan)
        limit = before
        setrlimit(RLIMIT_FSIZE, &limit)
        expect(!run.wasStopped && run.failed?.problem.code == EFBIG && run.failed?.problem.message.contains("too large for that disk") == true,
               "\(name): a copy that can't be written ends at once: \(run.failed?.problem.message ?? (run.wasStopped ? "it went on until it was stopped" : "done"))")
        expect(test.names("Downloads/Copies").isEmpty && unfinished(test).isEmpty, "with nothing left of it")
    }

    // Known beforehand, nothing is done at all.
    let small = FoldersTestHome()
    small.choose("Downloads")
    small.choose("Stick")
    small.write("Downloads/Film/lake.mov", String(repeating: "x", count: 6_000))
    small.write("Downloads/b.txt", String(repeating: "x", count: 5_000))
    let copy = list(["do": "copy", "from": ["Film", "b.txt"], "to": "~/Stick"], ["do": "trash", "from": ["Film"]])
    small.room = { _ in DiskRoom(free: 10_999) }
    expectEqual(small.problem(copy), "There isn't enough room on the disk “Stick” is on: the copies take 11 KB, and 11 KB are free.", "all copies together")
    small.room = { _ in DiskRoom(free: 11_000) }
    expectEqual(small.problem(copy), "no problem: 3 steps")
    small.room = { _ in DiskRoom(free: 2_000, freeAtMost: 11_000) }
    expectEqual(small.problem(copy), "no problem: 3 steps", "macOS makes room")
    small.room = { _ in DiskRoom(free: 2_000, freeAtMost: 9_000) }
    expectEqual(small.problem(copy), "There isn't enough room on the disk “Stick” is on: the copies take 11 KB, and 9 KB are free.")
    small.room = { _ in DiskRoom(largestFile: 5_500) }
    expectEqual(small.problem(copy), "1. copy “Film”: “lake.mov” is too large for the disk “Stick” is on, which takes files of up to 6 KB.")
    small.room = { _ in DiskRoom() }
    expectEqual(small.problem(copy), "no problem: 3 steps", "what isn't known stands in nobody's way")
    if case .success(let plan) = small.plan(copy) { expectEqual(plan.steps.map(\.bytes), [6_000, 5_000, nil], "how much there is to write is known, to say how far it is") }
    FolderDisk.actsAsSimpleDisk = false
    small.room = { _ in DiskRoom(free: 10, makesClones: true) }
    expectEqual(small.problem(copy), "no problem: 3 steps", "on the same disk, copies take no room")
    let here = DiskRoom(at: small.home)
    expect((here.free ?? 0) > 0 && (here.largestFile ?? 0) > 1_000_000_000, "this disk says how much room it has: \(here)")
}

// MARK: - Undo

private func testUndoingLater() {
    section("Files: undoing it later")
    // The only copy left isn't thrown away.
    func copiedAway(_ then: (FoldersTestHome) -> Void) -> (undone: FileRunner.Undone, test: FoldersTestHome) {
        let test = FoldersTestHome()
        test.choose("Downloads")
        test.choose("Stick")
        test.write("Downloads/Lake/1.jpg", "one")
        test.write("Downloads/b.txt", "b")
        let run = test.change(list(["do": "copy", "from": ["Lake", "b.txt"], "to": "~/Stick"], ["do": "trash", "from": ["Lake", "b.txt"]]))
        expect(run?.isWhole == true, run?.failed?.problem.message ?? "no plan")
        then(test)
        return (test.runner(test.disk()).undo(run?.done ?? []), test)
    }
    var (undone, test) = copiedAway { _ in }
    expect(undone == .init(back: 4) && test.read("Downloads/Lake/1.jpg") == "one" && test.names("Stick").isEmpty && test.inTrash == ["Lake", "b.txt"],
           "with the originals back, the copies go: \(undone.obstacles)")
    (undone, test) = copiedAway { test in
        for name in test.inTrash { try? FileManager.default.removeItem(atPath: test.trashFolder + "/" + name) }
    }
    expect(undone.back == 0 && undone.obstacles == [.notInTrash, .notInTrash, .originalGone, .originalGone] && undone.rest.isEmpty, "\(undone.obstacles)")
    expect(test.read("Stick/Lake/1.jpg") == "one" && test.read("Stick/b.txt") == "b" && test.inTrash.isEmpty, "the Trash was emptied, so the copies are all there is: \(everything(test))")
    expectEqual(FileWording.undoNote(undone), "2 files couldn’t be brought back, as they’re no longer in the Trash. "
                + "2 copies were kept, as what they were made from isn’t there any more, or was changed since.")
    // The same for an original that was worked on: only the copy still has it as it was.
    let since = FoldersTestHome()
    since.choose("Downloads")
    since.write("Downloads/Work/a.txt", "a")
    let backup = since.change(list(["do": "copy", "from": ["Work"]]))
    since.write("Downloads/Work/a.txt", "another a")
    expectEqual(since.runner(since.disk()).undo(backup?.done ?? []).obstacles, [.originalGone])
    expect(since.read("Downloads/Work 2/a.txt") == "a")

    // The disk isn't connected: nothing is lost by that, and later it all goes back.
    let away = FoldersTestHome()
    away.choose("Downloads")
    away.choose("Stick")
    for name in ["a", "b", "c"] { away.write("Stick/\(name).txt", name) }
    let start = everything(away)
    let sorted = away.change(["changes": [["do": "move", "from": ["Stick/a.txt", "Stick/b.txt"], "to": "Stick/New"], ["do": "trash", "from": ["Stick/c.txt"]], ["do": "rename", "from": ["Stick/New"], "to": "Old"]]])
    rename(away.home + "/Stick", away.root.path + "/unplugged")
    var first = away.runner(away.disk()).undo(sorted?.done ?? [])
    expect(first.back == 0 && first.obstacles == Array(repeating: .folderGone("Stick"), count: 5) && first.rest == sorted?.done, "\(first.obstacles)")
    expectEqual(FileWording.undoNote(first), "“Stick” can’t be found right now. If it’s on a disk, connect it. Then click Undo again.")
    expectEqual(FileWording.undoReply("Moved 2 files", first, of: 5), "Nothing was taken back. “Stick” can’t be found right now. If it’s on a disk, connect it. "
                + "After that, undo_files can take back the rest.")
    rename(away.root.path + "/unplugged", away.home + "/Stick")
    first = away.runner(away.disk()).undo(first.rest)
    expect(first == .init(back: 5) && everything(away) == start, "connected again: \(first.obstacles)")

    // Only the original's disk is away: whether the copy may go can't be told until it is back.
    let stick = FoldersTestHome()
    stick.choose("Downloads")
    stick.choose("Stick")
    stick.write("Stick/a.txt", "a")
    let fetched = stick.change(["changes": [["do": "copy", "from": ["Stick/a.txt"], "to": "Downloads"]]])
    rename(stick.home + "/Stick", stick.root.path + "/unplugged")
    let unsure = stick.runner(stick.disk()).undo(fetched?.done ?? [])
    expect(unsure.obstacles == [.folderGone("Stick")] && unsure.rest.count == 1 && stick.has("Downloads/a.txt"), "\(unsure.obstacles)")
    rename(stick.root.path + "/unplugged", stick.home + "/Stick")
    expectEqual(stick.runner(stick.disk()).undo(unsure.rest), .init(back: 1))

    // Another file has the old name: that one stays, and what else can go back does. Once it is out of the way, so does the last.
    let taken = FoldersTestHome()
    taken.choose("Downloads")
    for name in ["a", "b"] { taken.write("Downloads/\(name).txt", name) }
    let before = everything(taken)
    let moved = taken.change(list(["do": "move", "from": ["a.txt", "b.txt"], "to": "New"]))
    taken.write("Downloads/a.txt", "theirs")
    var some = taken.runner(taken.disk()).undo(moved?.done ?? [])
    expect(some.back == 1 && some.obstacles == [.nameTaken] && some.foldersKept == 1 && taken.read("Downloads/a.txt") == "theirs", "\(some.obstacles)")
    expectEqual(FileWording.undoNote(some), "One file couldn’t go back, as something else has its old name now. Move that, or give it another name. Then click Undo again.",
                "the folder isn't worth a word yet: it goes as well")
    expect(FileWording.undoReply("Moved 2 files into 1 new folder", some, of: 3).hasPrefix("Only 1 of 3 changes were taken back, of what was: moved 2 files into 1 new folder. One file"),
           FileWording.undoReply("Moved 2 files into 1 new folder", some, of: 3))
    unlink(taken.home + "/Downloads/a.txt")
    some = taken.runner(taken.disk()).undo(some.rest)
    expect(some == .init(back: 2) && everything(taken) == before, "then the rest goes back too: \(some.obstacles)")

    // Locked by the user since, or the folder is.
    for path in ["Downloads/New/a.txt", "Downloads/New", "Downloads"] {
        let test = FoldersTestHome()
        test.choose("Downloads")
        test.write("Downloads/a.txt", "a")
        let run = test.change(list(["do": "move", "from": ["a.txt"], "to": "New"]))
        lock(test, path)
        let undone = test.runner(test.disk()).undo(run?.done ?? [])
        expect(undone.back == 0 && undone.obstacles.contains(.locked) && undone.obstacles.allSatisfy(\.mayPass) && undone.rest.count == 2, "\(path): \(undone.obstacles)")
        lock(test, path, false)
        expectEqual(test.runner(test.disk()).undo(undone.rest), .init(back: 2), "unlocked again: \(path)")
    }
    // Not allowed by macOS for now.
    let denied = FoldersTestHome()
    denied.choose("Downloads")
    denied.write("Downloads/a.txt", "a")
    let run = denied.change(list(["do": "rename", "from": ["a.txt"], "to": "b"]))
    chmod(denied.home + "/Downloads", 0o555)
    let refused = denied.runner(denied.disk()).undo(run?.done ?? [])
    chmod(denied.home + "/Downloads", 0o755)
    expect(refused.obstacles == [.denied] && refused.rest.count == 1 && FileWording.undoNote(refused) == "macOS didn’t allow one change to be undone. Click Undo to try again.", "\(refused.obstacles)")

    // Changed since: that is for good.
    let changed = FoldersTestHome()
    changed.choose("Downloads")
    changed.write("Downloads/a.txt", "a")
    let last = changed.change(list(["do": "copy", "from": ["a.txt"]]))
    changed.write("Downloads/a 2.txt", "worked on")
    expectEqual(changed.runner(changed.disk()).undo(last?.done ?? []), .init(obstacles: [.changed]))
}

private func testDateAdded() {
    section("Files: back in the order they were in")
    let test = FoldersTestHome()
    test.choose("Downloads")
    for name in ["a.txt", "b.txt", "Album/1.jpg"] { test.write("Downloads/\(name)") }
    let disk = test.disk()
    guard let folder = try? disk.open(FilePlace(folder: test.folders[0].id)) else { return expect(false, "there is a folder") }
    let names = ["a.txt", "b.txt", "Album"]
    for (index, name) in names.enumerated() { FolderDisk.setDateAdded(FileTime(seconds: 1_700_000_000 + index * 100, nanoseconds: 7), of: name, in: folder) }
    func dates() -> [FileTime?] { names.map { FolderDisk.dateAdded(of: $0, in: folder) } }
    let before = dates()
    guard before.first == FileTime(seconds: 1_700_000_000, nanoseconds: 7) else { return expect(false, "this disk keeps when a file was added: \(before)") }
    let run = test.change(list(["do": "move", "from": ["a.txt", "Album"], "to": "New"], ["do": "trash", "from": ["b.txt"]]))
    expectEqual(test.runner(test.disk()).undo(run?.done ?? []), .init(back: 4))
    expectEqual(dates(), before, "sorted by Date Added, the folder looks as it did")
}

// MARK: - Names

private func testNamesThatLookTheSame() {
    section("Files: names that look the same")
    expect(FileNames.plain("Screenshot 2026-12-20 at 9.22.31\u{202F}PM.png") == FileNames.plain("Screenshot 2026-12-20 at 9.22.31 PM.png"))
    expect(FileNames.plain("Sam’s “list”\u{00A0}1\u{2011}2\u{200E}.txt") == FileNames.plain("Sam's \"list\" 1-2.txt"), FileNames.plain("Sam’s “list”\u{00A0}1\u{2011}2\u{200E}.txt"))
    expect(FileNames.plain("a  b") != FileNames.plain("a b") && FileNames.plain("a_b") != FileNames.plain("a b"), "but nothing more than that")

    let test = FoldersTestHome()
    test.choose("Desktop")
    let shot = "Screenshot 2026-12-20 at 9.22.31\u{202F}PM.png", written = "Screenshot 2026-12-20 at 9.22.31 PM.png"
    test.write("Desktop/" + shot, "shot")
    test.write("Desktop/Sam’s\u{00A0}photos/a.jpg")
    test.write("Desktop/x.txt")
    let disk = test.disk()
    func onDisk(_ path: String) -> [String]? { (try? disk.asOnDisk(try disk.reader.place(path)))?.names }
    expectEqual(onDisk("Desktop/" + written), [shot], "for list_files and read_file")
    expectEqual(onDisk("Desktop/Sam's photos/a.jpg"), ["Sam’s\u{00A0}photos", "a.jpg"])
    expectEqual(onDisk("Desktop/Sam's photos/none.jpg"), ["Sam’s\u{00A0}photos", "none.jpg"], "what isn't there keeps the name it was given")
    guard case .success(let plan) = test.plan(["folder": "Desktop", "changes": [["do": "move", "from": [.string(written), "x.txt"], "to": "Sam's photos"]]]) else {
        return expect(false, test.problem(["folder": "Desktop", "changes": [["do": "move", "from": [.string(written), "x.txt"], "to": "Sam's photos"]]]))
    }
    expectEqual(plan.steps.map(\.action), [.move, .move], "it goes into the folder that is there, rather than a new one that looks the same")
    expectEqual(FilePreview(plan, reader: disk.reader).groups, [.init(symbol: "arrow.right", title: "Into “Sam’s\u{00A0}photos”", lines: [shot, "x.txt"])], "the user sees the names as they are")
    let run = test.runner(disk).run(plan)
    expect(run.isWhole && test.names("Desktop") == ["Sam’s\u{00A0}photos"] && test.names("Desktop/Sam’s\u{00A0}photos").count == 3, "\(test.names("Desktop"))")

    // Two that look the same: which one is meant can't be told, unless one is called just that.
    let two = FoldersTestHome()
    two.choose("Desktop")
    two.write("Desktop/a\u{202F}b.txt")
    two.write("Desktop/a\u{00A0}b.txt")
    expect(two.problem(["changes": [["do": "trash", "from": ["Desktop/a b.txt"]]]]).contains("there is no “a b.txt”"))
    two.write("Desktop/a b.txt", "this one")
    expectEqual(two.change(["changes": [["do": "trash", "from": ["Desktop/a b.txt"]]]])?.done.first?.place.name, "a b.txt")
    // A folder may be made beside a file that looks the same.
    two.write("Desktop/Rent\u{00A0}2026")
    expectEqual(two.problem(["changes": [["do": "new_folder", "to": "Desktop/Rent 2026"]]]), "no problem: 1 steps")
    // A chosen folder in another one stays, however its name is written.
    two.choose("Desktop/My\u{202F}site")
    expect(two.problem(["changes": [["do": "trash", "from": ["Desktop/My site"]]]]).contains("a folder the user chose"))
}

private func testWhichDocuments() {
    section("Files: which folder is meant")
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.choose("Documents")
    for name in ["letter.docx", "offer.docx", "shot.png"] { test.write("Downloads/\(name)") }
    test.write("Documents/old.docx")
    let sort = list(["do": "move", "from": ["letter.docx", "offer.docx"], "to": "Documents"], ["do": "move", "from": ["shot.png"], "to": "Images"])
    let problem = test.problem(sort)
    expect(problem.contains("there is no “Documents” in “Downloads”, but “Documents” is also another folder you can work in") && problem.contains("“~/Downloads/Documents” for a new one")
           && problem.contains("“~/Documents” for the other"), problem)
    expect(test.problem(list(["do": "trash", "from": ["Documents/old.docx"]])).contains("“~/Downloads/Documents/old.docx”"), "nor is something thrown away in the wrong one")
    let run = test.change(list(["do": "move", "from": ["letter.docx", "offer.docx"], "to": "~/Downloads/Documents"], ["do": "move", "from": ["shot.png"], "to": "Downloads/Images"],
                               ["do": "copy", "from": ["Downloads/Documents/letter.docx"], "to": "~/Documents"]))
    expect(run?.isWhole == true && test.names("Downloads/Documents") == ["letter.docx", "offer.docx"] && test.names("Downloads/Images") == ["shot.png"]
           && test.names("Documents") == ["letter.docx", "old.docx"], "with the whole path, each goes where it is meant to: \(run?.failed?.problem.message ?? test.problem(sort))")
    expectEqual(test.problem(list(["do": "move", "from": ["Documents/letter.docx"], "to": "Images"])), "no problem: 1 steps", "and with one in there, that is it")
    if let run {
        let reply = FileWording.reply(run, alreadyThere: 0, reader: test.disk().reader)
        expect(reply.contains("Into: “Downloads/Documents” (new), “Downloads/Images” (new), “Documents”."), "Claude hears where it all is: \(reply)")
    }
    // By the names the folders have in the end.
    let renamed = test.change(list(["do": "new_folder", "to": "A"], ["do": "move", "from": ["Images/shot.png"], "to": "A"], ["do": "rename", "from": ["A"], "to": "B"]))
    expect(renamed.map { FileWording.reply($0, alreadyThere: 0, reader: test.disk().reader) }?.contains("Into: “Downloads/B” (new).") == true)

    let nested = PathReader(folders: [WorkFolder(id: UUID(), label: "Downloads", path: "/Users/sam/Downloads"), WorkFolder(id: UUID(), label: "Site", path: "/Users/sam/Downloads/Work/Site"),
                                      WorkFolder(id: UUID(), label: "Photos", path: "/Volumes/Card/Photos")], home: "/Users/sam")
    let site = try? nested.place("Site")
    func read(_ text: String, from base: FilePlace?) -> String {
        do { return nested.text(try nested.place(text, from: base) { _ in false }) } catch { return (error as? FileProblem)?.message ?? "" }
    }
    expectEqual(read("Site/a.html", from: site), "Downloads/Work/Site/a.html", "a folder's own name first is no other folder")
    expectEqual(read("Downloads/a.html", from: site), "Downloads/a.html", "nor is that of the one it is in")
    expect(read("Photos", from: site).contains("“~/Downloads/Work/Site/Photos”") && read("Photos", from: site).contains("“/Volumes/Card/Photos”"), read("Photos", from: site))
}

private func testNamesWithDots() {
    section("Files: folders named like files")
    let test = FoldersTestHome()
    test.choose("Downloads")
    for name in ["receipt.pdf", "other.pdf", "notes.txt", "LICENSE", "photo.jpeg"] { test.write("Downloads/\(name)", name) }
    func steps(_ change: JSONValue) -> String {
        switch test.plan(list(change)) {
        case .failure(let problems): return problems.list.joined(separator: " | ")
        case .success(let plan): return plan.steps.map { "\($0.action) \(($0.target ?? $0.place).names.joined(separator: "/"))" }.joined(separator: ", ")
        }
    }
    for name in ["Claude.ai", "Node.js", "Vue.js", "Photos.raw", "Room.C"] {
        let problem = steps(["do": "move", "from": ["receipt.pdf"], "to": .string(name)])
        expect(problem.contains("“\(name)” is what a file could be called, too") && problem.contains("“\(name)/”") && problem.contains("end in “.pdf”"), problem)
        expectEqual(steps(["do": "move", "from": ["receipt.pdf"], "to": .string(name + "/")]), "newFolder \(name), move \(name)/receipt.pdf", "with a slash, it is a folder")
        expectEqual(steps(["do": "move", "from": ["receipt.pdf"], "to": .string(name + "/receipt.pdf")]), "newFolder \(name), move \(name)/receipt.pdf")
    }
    expect(steps(["do": "move", "from": ["receipt.pdf", "other.pdf"], "to": "Claude.ai"]).contains("put a slash at the end"))
    expectEqual(steps(["do": "move", "from": ["receipt.pdf", "other.pdf"], "to": "Claude.ai/"]), "newFolder Claude.ai, move Claude.ai/receipt.pdf, move Claude.ai/other.pdf")
    if case .success(let plan) = test.plan(list(["do": "new_folder", "to": "Claude.ai"], ["do": "move", "from": ["receipt.pdf"], "to": "Claude.ai"])) {
        expectEqual(plan.steps.last?.target?.names, ["Claude.ai", "receipt.pdf"], "as with a folder made first")
    } else { expect(false, "that can be planned") }
    // New names that are meant as such.
    expectEqual(steps(["do": "move", "from": ["receipt.pdf"], "to": "Claude.pdf"]), "move Claude.pdf")
    expectEqual(steps(["do": "move", "from": ["notes.txt"], "to": "notes.md"]), "move notes.md")
    expectEqual(steps(["do": "move", "from": ["LICENSE"], "to": "LICENSE.txt"]), "move LICENSE.txt")
    expectEqual(steps(["do": "move", "from": ["photo.jpeg"], "to": "photo.jpg"]), "move photo.jpg")
    expect(steps(["do": "move", "from": ["receipt.pdf"], "to": "receipt.ai"]).contains("could be called, too"), "no move takes a “.pdf” away")

    expectEqual(FileNames.keepingExtension(of: "receipt.pdf", in: "Invoice Claude.ai"), "Invoice Claude.ai.pdf")
    expectEqual(FileNames.keepingExtension(of: "IMG_1.jpeg", in: "Beach.jpg"), "Beach.jpg", "the same kind of file")
    expectEqual(FileNames.keepingExtension(of: "notes.txt", in: "Meeting.md"), "Meeting.md", "text stays text")
    expectEqual(FileNames.keepingExtension(of: "song.mp4", in: "song.m4a"), "song.m4a", "only the extension is new, so that is what is wanted")
    expectEqual(FileNames.keepingExtension(of: "scan.xyz9", in: "Rent.pdf"), "Rent.pdf", "the old one said nothing")
}

private func testPackagesStayPackages() {
    section("Files: packages stay packages")
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.write("Downloads/Photos Library.photoslibrary/database/Photos.sqlite", "photos")
    test.write("Downloads/Tool.app/Contents/Info.plist")
    test.folder("Downloads/In")
    func names(_ change: JSONValue) -> String {
        switch test.plan(list(change)) {
        case .failure(let problems): return problems.list.joined(separator: " | ")
        case .success(let plan): return plan.steps.compactMap { $0.target?.names.joined(separator: "/") }.joined(separator: ", ")
        }
    }
    for to in ["Photos Library.zip", "Photos.txt", "Tool.photoslibrary/../x", "Photos.app"] {
        let said = names(["do": "rename", "from": ["Photos Library.photoslibrary"], "to": .string(to)])
        expect(said.contains("only stays one with “.photoslibrary”") || said.contains("isn't allowed"), "\(to): \(said)")
    }
    expect(names(["do": "move", "from": ["Photos Library.photoslibrary"], "to": "In/Photos.zip"]).contains("what a file could be called"), names(["do": "move", "from": ["Photos Library.photoslibrary"], "to": "In/Photos.zip"]))
    expect(names(["do": "copy", "from": ["Tool.app"], "to": "In/Tool.zip"]).contains("what a file could be called"))
    expectEqual(names(["do": "rename", "from": ["Photos Library.photoslibrary"], "to": "Photos 2026"]), "Photos 2026.photoslibrary", "without one, it keeps its own")
    expectEqual(names(["do": "rename", "from": ["Tool.app"], "to": "Old tool v1.2"]), "Old tool v1.2.app")
    expectEqual(names(["do": "move", "from": ["Tool.app"], "to": "In/Better tool.APP"]), "In/Better tool.APP")
    // Documents of apps such as Pages are often single files, though others of the kind are packages.
    test.write("Downloads/Report.pages", "pages")
    expectEqual(names(["do": "rename", "from": ["Report.pages"], "to": "Summary"]), "Summary.pages")
    expectEqual(names(["do": "rename", "from": ["Report.pages"], "to": "Summary.PAGES"]), "Summary.PAGES")
    expectEqual(names(["do": "move", "from": ["Report.pages"], "to": "In/Summary.pages"]), "In/Summary.pages")
    expectEqual(names(["do": "copy", "from": ["Report.pages"]]), "Report 2.pages")
    test.write("Downloads/plain.txt")
    expect(names(["do": "rename", "from": ["plain.txt"], "to": "plain.app"]).contains("pass for an app"))
    let run = test.change(list(["do": "rename", "from": ["Photos Library.photoslibrary"], "to": "Old"], ["do": "move", "from": ["Old.photoslibrary"], "to": "In"]))
    expect(run?.isWhole == true && test.names("Downloads/In") == ["Old.photoslibrary"])
}

// MARK: - Before anything is done

private func testHiddenOnly() {
    section("Files: folders that only look empty")
    let test = FoldersTestHome()
    test.choose("Downloads")
    test.folder("Downloads/really empty")
    test.write("Downloads/looked at/.DS_Store")
    test.write("Downloads/dotfiles/.zshrc")
    test.write("Downloads/old project/.git/config")
    test.write("Downloads/full/a.txt")
    chmod(test.home + "/Downloads/full", 0o755)
    test.folder("Downloads/shut")
    chmod(test.home + "/Downloads/shut", 0)
    func text(_ folder: String, inside: Bool = false) -> String {
        let disk = test.disk()
        let request = FileListRequest(folder: folder, inside: inside)
        guard let place = try? disk.reader.place(folder), let listing = try? disk.list(place, request) else { return "none" }
        return listing.text(folder, withInside: inside).replacingOccurrences(of: #", \d{4}-\d\d-\d\d\)"#, with: ")", options: .regularExpression)
    }
    for inside in [false, true] {
        let lines = Set(text("Downloads", inside: inside).components(separatedBy: "\n"))
        expect(lines.isSuperset(of: ["really empty/ (empty)", "looked at/ (empty)", "dotfiles/ (only hidden files)", "old project/ (only hidden files)", "shut/ (can't be looked into)"]),
               "with what is inside: \(inside)\n\(text("Downloads", inside: inside))")
    }
    expect(text("Downloads", inside: true).contains("full/a.txt (text"))
    expect(text("Downloads/dotfiles").hasPrefix("Downloads/dotfiles isn't empty: it has hidden files in it") && text("Downloads/looked at") == "Downloads/looked at is empty.", text("Downloads/dotfiles"))

    // Thrown away all the same, the question and the reply say so. Also when the list itself has taken out all that could be seen.
    test.write("Downloads/site/.env")
    test.write("Downloads/site/index.html")
    let changes = list(["do": "move", "from": ["site/index.html"], "to": "full"], ["do": "trash", "from": ["site", "dotfiles", "really empty", "looked at"]])
    guard case .success(let plan) = test.plan(changes) else { return expect(false, test.problem(changes)) }
    expectEqual(FilePreview(plan, reader: test.disk().reader).groups.last?.lines, ["site (has hidden files in it)", "dotfiles (has hidden files in it)", "really empty", "looked at"])
    let run = test.runner(test.disk()).run(plan)
    let reply = FileWording.reply(run, alreadyThere: 0, reader: test.disk().reader)
    expect(run.isWhole && reply.contains("There were hidden files in “site”, “dotfiles”, which only looked empty."), reply)
    test.write("Downloads/site/.env")
    test.write("Downloads/site/index.html")
    if case .success(let plan) = test.plan(list(["do": "trash", "from": ["site"]])) { expect(!plan.steps[0].holdsOnlyHidden, "one that doesn't look empty is no surprise") }
}

private func testPlansThatWouldFailHalfway() {
    section("Files: what would fail halfway is found out beforehand")
    func tried(_ prepare: (FoldersTestHome) -> Void, _ changes: JSONValue...) -> (problem: String, test: FoldersTestHome) {
        let test = FoldersTestHome()
        test.choose("Downloads")
        for name in ["a.txt", "b.txt", "In/c.txt", "Invoices/d.txt"] { test.write("Downloads/\(name)", name) }
        prepare(test)
        return (test.problem(["folder": "Downloads", "changes": .array(changes)]), test)
    }
    let trash: JSONValue = ["do": "trash", "from": ["a.txt"]], move: JSONValue = ["do": "move", "from": ["b.txt"], "to": "In"]
    expectEqual(tried({ _ in }, trash, move).problem, "no problem: 2 steps")
    expectEqual(tried({ lock($0, "Downloads/In") }, trash, move).problem, "2. move “b.txt”: the folder “In” is locked. The user can unlock it in the Finder, with Get Info.")
    expectEqual(tried({ lock($0, "Downloads/In") }, trash, ["do": "new_folder", "to": "In/New"]).problem, "2. new_folder “New”: the folder “In” is locked. The user can unlock it in the Finder, with Get Info.")
    expect(tried({ lock($0, "Downloads/In") }, trash, ["do": "move", "from": ["In/c.txt"], "to": "Invoices"]).problem.contains("“In” is locked"), "nor can anything be taken out of it")
    expect(tried({ lock($0, "Downloads") }, trash).problem.contains("“Downloads” is locked"), "the chosen folder itself")
    expectEqual(tried({ chmod($0.home + "/Downloads/In", 0o555) }, trash, move).problem, "2. move “b.txt”: macOS doesn't let Wingsuit change what is in the folder “In”.")
    expect(tried({ chmod($0.home + "/Downloads/In", 0o555) }, ["do": "rename", "from": ["In/c.txt"], "to": "d"]).problem.contains("change what is in the folder “In”"))
    // The folder itself, though, may go elsewhere, and into the Trash, and stays one that can only be read.
    let (fine, readOnly) = tried({ chmod($0.home + "/Downloads/In", 0o555) }, ["do": "move", "from": ["In"], "to": "Invoices"], ["do": "copy", "from": ["Invoices/In"], "to": "Copies"],
                                 ["do": "rename", "from": ["Invoices/In"], "to": "Out"], ["do": "trash", "from": ["Invoices/Out"]])
    expectEqual(fine, "no problem: 5 steps")
    func mode(_ path: String) -> mode_t { var facts = stat(); return lstat(path, &facts) == 0 ? facts.st_mode & 0o777 : 0 }
    let whole = readOnly.change(list(["do": "move", "from": ["In"], "to": "Invoices"], ["do": "copy", "from": ["Invoices/In"], "to": "Copies"], ["do": "trash", "from": ["Invoices/In"]]))
    expect(whole?.isWhole == true && readOnly.inTrash == ["In"] && mode(readOnly.trashFolder + "/In") == 0o555 && mode(readOnly.home + "/Downloads/Copies/In") == 0o555,
           whole?.failed?.problem.message ?? "\(readOnly.inTrash)")
    expectEqual(readOnly.runner(readOnly.disk()).undo(whole?.done ?? []), .init(back: 4))
    expect(mode(readOnly.home + "/Downloads/In") == 0o555 && readOnly.read("Downloads/In/c.txt") == "In/c.txt" && !readOnly.has("Downloads/Copies"), "\(everything(readOnly))")

    // By its access list, nobody may delete it, and so neither move it: macOS makes folders such as Documents that way.
    func keep(_ test: FoldersTestHome) {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "group:everyone deny delete", test.home + "/Downloads/Invoices"]
        try? chmod.run()
        chmod.waitUntilExit()
    }
    expectEqual(tried(keep, trash, ["do": "trash", "from": ["Invoices"]]).problem, "2. trash “Invoices”: macOS doesn't let Wingsuit move it or give it another name.")
    let copied = tried(keep, ["do": "copy", "from": ["Invoices"], "to": "In"])
    expect(copied.test.change(list(["do": "copy", "from": ["Invoices"], "to": "In"]))?.isWhole == true && copied.test.has("Downloads/In/Invoices/d.txt"), "a copy of it is like any other folder")

    // Spaces around a name are taken off, and then there may be one of that name.
    let spaced = tried({ _ in }, trash, ["do": "move", "from": ["b.txt"], "to": "Invoices "], ["do": "new_folder", "to": " In "])
    expectEqual(spaced.problem, "no problem: 2 steps")
    let run = spaced.test.change(list(trash, ["do": "move", "from": ["b.txt"], "to": "Invoices "]))
    expect(run?.isWhole == true && spaced.test.names("Downloads/Invoices") == ["b.txt", "d.txt"], run?.failed?.problem.message ?? "no plan")

    // Written with a space after it, a folder is still that folder, and can't go into itself.
    for action in ["copy", "move"] {
        expectEqual(tried({ _ in }, ["do": .string(action), "from": ["In"], "to": "In "]).problem, "1. \(action) “In”: a folder can't go into itself.")
        expectEqual(tried({ $0.folder("Downloads/In\u{00A0}") }, ["do": .string(action), "from": ["In"], "to": "In /New"]).problem, "1. \(action) “In”: a folder can't go into itself.")
    }

    // The folder the user chose goes along with the one it is in.
    let test = FoldersTestHome()
    test.choose("Downloads/Projects/Site")
    test.choose("Downloads")
    test.write("Downloads/Projects/Site/index.html")
    test.write("Downloads/Projects/other.txt")
    expectEqual(test.problem(list(["do": "trash", "from": ["Projects"]])),
                "1. trash “Projects”: “Site”, which is in it, is a folder the user chose. What is in it can be changed, but it can't go to the Trash as a whole.")
    for detour in [["do": "rename", "from": ["Projects"], "to": "Old"], ["do": "move", "from": ["Projects"], "to": "Old"]] as [JSONValue] {
        expect(test.problem(list(detour, ["do": "trash", "from": ["Old"]])).contains("“Site”, which is in it"), "nor under another name, or in another folder")
    }
    expect(test.problem(list(["do": "rename", "from": ["Projects"], "to": "Old"], ["do": "trash", "from": ["Old/Site"]])).contains("this is a folder the user chose"), "nor by itself")
    expectEqual(test.problem(list(["do": "rename", "from": ["Projects"], "to": "Old"], ["do": "trash", "from": ["Old/other.txt"]])), "no problem: 2 steps")
}

private func testCloudDrives() {
    section("Files: only in a cloud drive")
    FolderDisk.actsAsOnlyInCloud = { $0.hasPrefix("far away") }
    defer { FolderDisk.actsAsOnlyInCloud = nil }
    let test = FoldersTestHome()
    test.choose("iCloud")
    test.choose("Downloads")
    test.choose("Dropbox")
    test.cloudDrive = { path in ["iCloud": CloudDrive.iCloud, "Dropbox": CloudDrive(id: "Dropbox", name: "Dropbox")][(path as NSString).lastPathComponent] }
    test.write("iCloud/Photos/2025/far away.jpg")
    test.write("iCloud/Photos/near.jpg")
    test.write("iCloud/far away.txt")
    test.write("iCloud/Here/a.txt")
    func problem(_ from: String, _ to: String, _ action: String = "move") -> String { test.problem(["changes": [["do": .string(action), "from": [.string(from)], "to": .string(to)]]]) }
    expectEqual(problem("iCloud/Photos", "Downloads"), "1. move “Photos”: “far away.jpg” in it is only in iCloud, not on this Mac, and moving it out of there would download it.")
    expectEqual(problem("iCloud/far away.txt", "Downloads"), "1. move “far away.txt”: it is only in iCloud, not on this Mac, and moving it out of there would download it.")
    expect(problem("iCloud/Photos", "Dropbox").contains("only in iCloud"), "another cloud drive is somewhere else, too")
    expectEqual(problem("iCloud/Photos", "iCloud/Here"), "no problem: 1 steps", "within the drive, nothing has to be fetched")
    expectEqual(problem("iCloud/Here", "Downloads"), "no problem: 1 steps", "all of it is here")
    expect(problem("iCloud/Photos", "iCloud/Here", "copy").contains("“far away.jpg” in it is only in iCloud, not on this Mac, and nothing is downloaded just for this"), problem("iCloud/Photos", "iCloud/Here", "copy"))
    // Put there by the list itself.
    expect(test.problem(["folder": "iCloud", "changes": [["do": "new_folder", "to": "New"], ["do": "move", "from": ["far away.txt"], "to": "New"], ["do": "move", "from": ["New"], "to": "~/Downloads"]]])
        .contains("“far away.txt” in it is only in iCloud"))
    let disk = test.disk()
    if let text = (try? disk.list(FilePlace(folder: test.folders[0].id), FileListRequest(folder: "iCloud")))?.text("iCloud", withInside: false) {
        expect(text.contains("far away.txt (text, 1 bytes, ") && text.contains("only in iCloud)"), text)
    }

    let box = "/Users/sam/Library/CloudStorage/Dropbox/Shared"
    expectEqual(FolderRules.cloudDrive(ofPath: box), CloudDrive(id: "Dropbox", name: "Dropbox"))
    expectEqual(FolderRules.cloudDrive(ofPath: "/Users/sam/Library/CloudStorage/GoogleDrive-sam@example.com/My Drive").name, "Google Drive")
    expect(FolderRules.cloudDrive(ofPath: "/Users/sam/Library/CloudStorage/GoogleDrive-sam@example.com") != FolderRules.cloudDrive(ofPath: "/Users/sam/Library/CloudStorage/GoogleDrive-alex@example.com"))
    expectEqual(FolderRules.cloudDrive(ofPath: "/Users/sam/Documents"), .iCloud)
    expect(FolderRules.isAmongCloudDrives(box) && FolderRules.isAmongCloudDrives("/Users/sam/Library/Mobile Documents/com~apple~CloudDocs/Taxes")
           && !FolderRules.isAmongCloudDrives("/Users/sam/Documents/CloudStorage"))
    expect(FileDiskWords.onlyInCloud(box).contains("“a” is only in Dropbox, not on this Mac"), "Dropbox isn't iCloud: \(FileDiskWords.onlyInCloud(box))")
    expect(FolderDisk.cloudDrive(of: test.home) == nil, "a folder that is only on this Mac")
}

private enum FileDiskWords {
    static func onlyInCloud(_ path: String) -> String {
        let folder = WorkFolder(id: UUID(), label: "Shared", path: path)
        return FolderDisk(folders: [folder], home: "/Users/sam").onlyInCloud("“a”", FilePlace(folder: folder.id)).message
    }
}

private func testSharing() {
    section("Files: what other people see too")
    let test = FoldersTestHome()
    test.choose("iCloud")
    test.choose("Downloads")
    test.write("iCloud/Team/plan.txt")
    test.write("iCloud/Projects/2026/Joint/plan.txt")
    test.write("iCloud/mine.txt")
    test.write("iCloud/ours.txt")
    test.folder("iCloud/Archive")
    var asked: [String] = []
    func remark(_ changes: JSONValue..., most: Int? = nil) -> String? {
        let disk = test.disk()
        guard case .success(let plan) = test.plan(["folder": "iCloud", "changes": .array(changes)], on: disk) else { return "no plan" }
        asked = []
        return FileSharing(disk: disk, cloudDrive: { $0.contains("/iCloud") ? .iCloud : nil }, isShared: { path in
            asked.append(path)
            return path.contains("/Team") || path.contains("/Joint") || path.hasSuffix("/ours.txt")
        }).remark(on: plan)
    }
    expectEqual(remark(["do": "trash", "from": ["mine.txt"]]), nil)
    expectEqual(remark(["do": "trash", "from": ["Team"]]), FileWording.sharedItemRemark, "what goes is shared, though the folder it is in isn't")
    expectEqual(remark(["do": "rename", "from": ["Team"], "to": "Our team"]), FileWording.sharedItemRemark)
    expectEqual(remark(["do": "move", "from": ["ours.txt", "mine.txt"], "to": "Archive"]), FileWording.sharedItemsRemark, "one of several")
    expectEqual(remark(["do": "trash", "from": ["Projects"]]), FileWording.sharedItemsRemark, "something in it is")
    expectEqual(remark(["do": "rename", "from": ["Projects"], "to": "Work"]), nil, "which has no part in what the folder around it is called")
    expectEqual(remark(["do": "move", "from": ["mine.txt"], "to": "Team"]), FileWording.sharedRemark, "into a folder they have")
    expectEqual(remark(["do": "trash", "from": ["Team/plan.txt"]]), FileWording.sharedRemark)
    expectEqual(remark(["do": "copy", "from": ["Team/plan.txt"], "to": "Archive"]), nil, "a copy takes nothing from them")
    // What is in a folder that isn't on this Mac can't be seen, so the user is asked.
    test.write("iCloud/Years/2019/far away/plan.txt")
    test.write("iCloud/far away too/plan.txt")
    FolderDisk.actsAsOnlyInCloud = { $0.hasPrefix("far away") }
    expectEqual(remark(["do": "trash", "from": ["Years"]]), FileWording.maybeSharedRemark)
    expectEqual(remark(["do": "trash", "from": ["far away too"]]), FileWording.maybeSharedRemark)
    expectEqual(remark(["do": "rename", "from": ["Years"], "to": "Long ago"]), nil)
    FolderDisk.actsAsOnlyInCloud = nil
    expectEqual(remark(["do": "trash", "from": ["Years"]]), nil)
    // Under another name by its turn, it is still the same thing.
    expectEqual(remark(["do": "rename", "from": ["Archive"], "to": "Old"], ["do": "move", "from": ["ours.txt"], "to": "Old"]), FileWording.sharedItemsRemark)
    // Nothing on this Mac alone can be shared, and nobody is asked about it.
    test.write("Downloads/Team/plan.txt")
    let disk = test.disk()
    if case .success(let plan) = test.plan(["changes": [["do": "trash", "from": ["Downloads/Team"]]]], on: disk) {
        var count = 0
        let sharing = FileSharing(disk: disk, cloudDrive: { _ in nil }, isShared: { _ in count += 1; return true })
        expect(sharing.remark(on: plan) == nil && !sharing.isShared([plan.steps[0].place]) && count == 0)
    } else { expect(false, "that can be planned") }
    expect(FileWording.sharedItemRemark.hasPrefix(" (") && !FileWording.maybeSharedRemark.isEmpty)
}

// MARK: - What Claude and the user are told

private func testLongAnswers() {
    section("Files: long answers reach Claude whole")
    for tool in ToolCatalog.tools {
        let mark = tool.json["_meta"]?["anthropic/maxResultSizeChars"]?.intValue
        let saysALot = tool.name == "list_files" || tool.name == "read_file"
        expectEqual(mark, saysALot ? ToolCatalog.longestAnswerAboutFiles : nil, "\(tool.name): Claude Code puts longer answers than 50,000 characters into a file, unless told")
    }
    expect(ToolCatalog.longestAnswerAboutFiles <= 500_000, "it takes no more than that")
    expect(max(FileReading.mostText, FileListing.mostText) + 5_000 < ToolCatalog.longestAnswerAboutFiles)

    var file = Attachment(kind: .textFile, name: "long.txt")
    file.text = String(repeating: "A line of a long text.\n", count: 12_000)
    file.byteCount = 276_000
    let long = FileReading.text(of: file) ?? ""
    expect(long.hasPrefix("The start of the text of “long.txt” (276 KB); the rest is left out:\n\nA line") && long.utf16.count < FileReading.mostText + 1_000 && long.utf16.count > FileReading.mostText - 3_000,
           "\(long.utf16.count) characters")
    file.text = "Short."
    expectEqual(FileReading.text(of: file), "The text of “long.txt” (276 KB):\n\nShort.")
    file.text = ""
    expectEqual(FileReading.text(of: file), "The file “long.txt” is empty.")
    expectEqual(FileReading.text(of: Attachment(kind: .otherFile, name: "a.zip")), nil)

    // A list that would be too long goes on with the next call, without a gap.
    let test = FoldersTestHome()
    test.choose("Downloads")
    for number in 0..<60 { test.write("Downloads/File number \(number) with a long name.txt") }
    let disk = test.disk()
    var seen: [String] = []
    var calls = 0
    var skip = 0
    while calls < 20 {
        calls += 1
        guard let listing = try? disk.list(FilePlace(folder: test.folders[0].id), FileListRequest(folder: "Downloads", skip: skip)) else { return expect(false, "it can be listed") }
        let text = listing.text("Downloads", withInside: false, most: 1_000)
        expect(text.utf16.count < 1_200, "\(text.utf16.count)")
        seen += text.components(separatedBy: "\n").filter { $0.hasPrefix("File number") }.compactMap { $0.components(separatedBy: " (").first }
        guard let next = text.range(of: #"with skip (\d+)\.$"#, options: .regularExpression) else { break }
        skip = Int(text[next].filter(\.isNumber)) ?? 0
    }
    expect(calls > 3 && seen.count == 60 && Set(seen).count == 60, "\(seen.count) in \(calls) calls")

    let server = ClaudeLaunch.mcpConfig(executablePath: "/x", port: 1, token: "t")["mcpServers"]?["wingsuit"]
    expect((server?["timeout"]?.intValue ?? 0) >= 12 * 60 * 60 * 1000, "a copy to another disk may take hours")
    var asked = 0
    let slow = try? disk.list(FilePlace(folder: test.folders[0].id), FileListRequest(folder: "Downloads")) { asked += 1; return asked > 80 }
    expect(slow?.isCutShort == true && (slow?.entries.count ?? 99) < 60, "Stop ends a list also while it is put together: \(slow?.entries.count ?? -1)")
}

private func testWordsForFiles() {
    section("Files: words for what goes on")
    let id = UUID()
    func step(_ action: FileStep.Action) -> FileStep { FileStep(action: action, place: FilePlace(folder: id, names: ["a"])) }
    expectEqual(FileWording.progress([step(.newFolder), step(.move), step(.move)], 1), "Moving files (1 of 3)…")
    expectEqual(FileWording.progress([step(.copy), step(.copy)], 1), "Copying files (1 of 2)…")
    expectEqual(FileWording.progress([step(.trash), step(.trash)], 1), "Changing files (1 of 2)…", "what goes to the Trash isn't “moved”")
    expectEqual(FileWording.progress([step(.move), step(.rename)], 1), "Changing files (1 of 2)…")
    expectEqual(FileWording.progress(copying: "Lake.mov", 12_000_000_000, of: 60_000_000_000), "Copying “Lake.mov” (12.0 GB of 60.0 GB)…")
    expect(FileWording.leftoverNote("Documents").contains("hidden in “Documents”"))

    func mark(_ text: String) -> (String, String?) { let (shown, mark) = ChooseFolderMark.removed(from: text); return (shown, mark?.path) }
    expect(mark("Choose it. [choose folder: ~/Projects [2024]]") == ("Choose it.", "~/Projects [2024]"), "\(mark("Choose it. [choose folder: ~/Projects [2024]]"))")
    expect(mark("[choose folder: ~/[a] b [c [d]]]") == ("", "~/[a] b [c [d]]"), "\(mark("[choose folder: ~/[a] b [c [d]]]"))")
    expect(mark("A [choose folder: ~/x [1]] B [choose folder: ~/y [2]]") == ("A B", "~/y [2]"))
    expect(mark("[choose folder: ~/a") == ("[choose folder: ~/a", nil))
    let started = Date()
    for piece in ["[", "[a", " ", "] ["] { _ = mark("[choose folder: " + String(repeating: piece, count: 20_000)) }
    expect(Date().timeIntervalSince(started) < 5, "and one that never ends is given up soon")

    expectEqual(FolderNotes.undone("Moved 34 files into 5 folders", back: 1, of: 34), "[undone by the user in part, 1 of 34 changes: moved 34 files into 5 folders]")
    var notes = ConversationNotes()
    _ = notes.lines(memory: .on([]), offLimits: [])
    notes.noteUndone(.init(id: id, what: "Moved 3 files", back: 1, count: 3))
    notes.noteUndone(.init(id: id, what: "Moved 3 files", back: 3, count: 3))
    expectEqual(notes.lines(memory: .on([]), offLimits: []), "[undone by the user: moved 3 files]", "in two tries, but it is one change")
    for obstacle in [.folderGone("X"), .denied, .locked, .nameTaken, .readOnly, .failed, .changed, .notInTrash, .originalGone, .tooMuch, .noTrash] as [FileRunner.Obstacle] {
        for count in [1, 3] {
            var undone = FileRunner.Undone(back: 1, obstacles: Array(repeating: obstacle, count: count))
            if obstacle.mayPass { undone.rest = [DoneStep(action: .move, place: FilePlace(folder: id), isFolder: false)] }
            let note = FileWording.undoNote(undone) ?? ""
            expect(note.hasSuffix(".") && !note.contains("'") && !note.contains("\"") && note.contains("Undo") == obstacle.mayPass, note)
        }
    }
}
