import AppKit

/// A list of changes that has been checked, ready to be asked about and made.
struct PlannedChange {
    let plan: FilePlan
    /// What the user is asked: “Move 34 files into 5 folders and put 3 in the Trash”.
    let question: String
    /// Every file it is about.
    let preview: FilePreview
    /// In iCloud Drive, other people have one of the folders too.
    var isShared = false
}

/// A new text file that can be made.
struct PlannedFile {
    let place: FilePlace
    /// The folder it goes into, by name.
    let folder: String
    var isShared = false
}

/// A change to files that has been made, for as long as Wingsuit runs: the chat shows it with an Undo button.
struct FileChange: Identifiable, Equatable {
    /// `stuck`: nothing of it could be taken back, and nothing ever will be.
    enum State: Equatable { case made, undoing, undone, partlyUndone, stuck }

    let id: UUID
    /// The call it came from, by Claude Code's name for it.
    let useID: String?
    /// As the chat says it, and as the history and the notes to Claude do: without any name.
    let text: String
    let plainText: String
    let madeAt = Date()
    /// When the request it belongs to was over.
    fileprivate(set) var endedAt: Date?
    fileprivate(set) var state: State = .made
    /// What can still be taken back.
    fileprivate var steps: [DoneStep]
    /// How many changes it was, and how many of them have been taken back.
    let count: Int
    fileprivate(set) var back = 0
    /// It couldn't be taken back just now, and may be later: when its disk is connected again, say.
    fileprivate(set) var isWaiting = false
    /// The chosen folders it was made in, as they were then.
    fileprivate let folders: [ChangedFolder]

    init(useID: String?, text: String, plainText: String, steps: [DoneStep], folders: [ChangedFolder]) {
        id = UUID()
        self.useID = useID
        self.text = text
        self.plainText = plainText
        self.steps = steps
        count = steps.count
        self.folders = folders
    }
}

/// Where Claude's work with files is done: the folders chosen for it, the tools for them, and the changes made so far.
@MainActor
final class FileDesk {
    let folders: WorkFolders
    private let worker = FileWorker()
    /// Looking changes nothing, and has a line of its own: a change can take long to end after Stop, on a disk that doesn't answer for ever.
    private let looker = FileWorker()
    /// The changes made, the last one last. Kept in memory only.
    private(set) var changes: [FileChange] = []
    /// A change has been made, or is being undone, or has been.
    var onChange: (FileChange) -> Void = { _ in }
    /// Says how far a change is that takes its time.
    var onProgress: (String) -> Void = { _ in }
    /// Something the user should know, though Claude's turn may be over.
    var onNote: (String) -> Void = { _ in }
    /// Called before each change to a file, for the self-test: things happen in between. Not on the main thread.
    nonisolated(unsafe) var beforeEachStep: (@Sendable (Int) -> Void)?

    /// When the button in the chat to choose a folder was clicked, until the user has answered the panel.
    var folderButtonClickedAt: Date?

    /// A change that is being made, or taken back. There is one at a time, and what comes in between is told so rather than kept waiting:
    /// after Stop nobody waits for one any more, though it may still be ending, and only then is it known what it came to.
    struct Work: Equatable {
        let id = UUID()
        let isUndo: Bool
        let beganAt = Date()
        /// When the request it belongs to was over.
        fileprivate(set) var endedAt: Date?
        /// It has been waited for, and didn't end.
        fileprivate(set) var hasKeptWaiting = false
    }
    private(set) var underWay: Work?
    /// Wingsuit doesn't quit for an update meanwhile.
    var isWorking: Bool { underWay != nil }
    /// Why nothing can be changed or undone right now, if it can't, for Claude.
    var whyNotNow: String? { underWay.map { FileWording.stillEnding(isUndo: $0.isUndo) } }

    /// False while there is another.
    private func begin(isUndo: Bool) -> Bool {
        guard underWay == nil else { return false }
        underWay = Work(isUndo: isUndo)
        return true
    }

    /// The last change was stopped before anything had come of it, which Claude hasn't been told: “undo that” may be about that one, and
    /// not about the one that is the last now.
    private var nothingCameOfLast = false
    /// Whether that is so. Claude is told then, and only once.
    func takeNothingCameOfLast() -> Bool {
        defer { nothingCameOfLast = false }
        return nothingCameOfLast
    }

    /// Waits for a change to end, as they mostly do within a moment. Not for one that has been waited for before.
    func waitForChange(until deadline: Date) async {
        guard let work = underWay, !work.hasKeptWaiting else { return }
        while underWay?.id == work.id, Date() < deadline { await snooze(0.005) }
        if underWay?.id == work.id { waitNoLonger() }
    }

    /// Nobody waits for the change under way any longer. It ends by itself.
    func waitNoLonger() { underWay?.hasKeptWaiting = true }

    /// Older changes can no longer be undone.
    static let mostChanges = 50
    /// A change under way for this long, in seconds, says how far it is, and a large copy again this often.
    nonisolated static let secondsBeforeProgress = 1.0
    nonisolated static let secondsBetweenProgress = 0.5
    /// For how long an update waits while something can still be undone, in seconds: a day.
    static let secondsUndoHoldsUpdates: TimeInterval = 24 * 60 * 60

    init(defaults: UserDefaults) {
        folders = WorkFolders(defaults: defaults)
    }

    /// Wingsuit itself, and every folder it is in: moving one would pull the running app out from under itself.
    private static let ownPlace: Set<FileIdentity> = {
        var identities: Set<FileIdentity> = []
        var path = Bundle.main.bundlePath
        while path.count > 1 {
            var facts = stat()
            if lstat(path, &facts) == 0 { identities.insert(FileIdentity(device: facts.st_dev, number: UInt64(facts.st_ino))) }
            path = (path as NSString).deletingLastPathComponent
        }
        return identities
    }()

    /// What a tool is given to work with: the folders as they are now, or as they were last if that can't be told soon.
    private func area(stopped: @escaping @MainActor () -> Bool = { false }) async -> (folders: [WorkFolder], home: String) {
        await folders.refresh(stopped: stopped)
        return (folders.forWork, folders.hooks.home)
    }

    // MARK: Looking

    func list(_ request: FileListRequest, stopped: @escaping @MainActor () -> Bool) async -> Result<String, FileProblem>? {
        let (folders, home) = await area(stopped: stopped)
        let result = await looker.run(stopped: stopped, leavesOnStop: true) { isStopped -> Result<String, FileProblem> in
            let disk = FolderDisk(folders: folders, home: home)
            do {
                let place = try disk.asOnDisk(try disk.reader.place(request.folder))
                let listing = try disk.list(place, request, isStopped: isStopped)
                return .success(listing.text(disk.reader.text(place), withInside: request.inside))
            } catch {
                return .failure(error as? FileProblem ?? FileProblem("That did not work."))
            }
        }
        // Settings says so when macOS doesn't let Wingsuit into a folder.
        if case .failure(let problem)? = result, problem.isDenied { Task { await self.folders.tryOpening() } }
        return result
    }

    /// Reads a file as an attachment is read: the text of it, or a picture.
    func read(_ path: String, stopped: @escaping @MainActor () -> Bool) async -> Result<Attachment, FileProblem>? {
        let (folders, home) = await area(stopped: stopped)
        return await looker.run(stopped: stopped, leavesOnStop: true) { _ -> Result<Attachment, FileProblem> in
            let disk = FolderDisk(folders: folders, home: home)
            do {
                let place = try disk.asOnDisk(try disk.reader.place(path))
                guard !place.isTop else { throw FileProblem("That is a folder: list_files says what is in it.") }
                let folder = try disk.open(place.parent)
                guard let facts = try FolderDisk.facts(of: place.name, in: folder) else { throw disk.missing(place) }
                let name = "“\(facts.name)”"
                if facts.isHidden { throw FileProblem("\(name) is hidden, and hidden files are left alone.") }
                switch facts.kind {
                case .folder: throw FileProblem("\(name) is a folder: list_files says what is in it.")
                case .link: throw FileProblem("\(name) is a link to somewhere else, and links aren't followed.")
                case .other: throw FileProblem("\(name) isn't an ordinary file.")
                case .package where FileNames.split(facts.name).extension.lowercased() != "rtfd":
                    throw FileProblem("\(name) is an app or another package, which can't be read.")
                case .file, .package: break
                }
                if facts.isOnlyInCloud { throw disk.onlyInCloud(name, place) }
                if FileNames.isStillDownloading(facts.name) { throw FileProblem("\(name) is still being downloaded.") }
                let read = AttachmentLoader.load(fileAt: URL(fileURLWithPath: folder.path(of: facts.name))).attachment
                // It was read by its path: what is there must still be that file, in that folder.
                disk.startAfresh()
                guard try disk.facts(at: place)?.identity == facts.identity else { throw FileErrors.problem(ELOOP, name) }
                return .success(read)
            } catch {
                return .failure(error as? FileProblem ?? FileProblem("That did not work."))
            }
        }
    }

    // MARK: Changing

    /// Checks a list of changes as a whole. Nothing is changed. `asks`: whether the user may be asked about it, and then has to
    /// hear if other people will see it.
    func plan(_ input: JSONValue, asks: Bool, stopped: @escaping @MainActor () -> Bool) async -> Result<PlannedChange, FileProblems>? {
        let (folders, home) = await area(stopped: stopped)
        let own = Self.ownPlace
        let hooks = self.folders.hooks
        return await looker.run(stopped: stopped, leavesOnStop: true) { isStopped -> Result<PlannedChange, FileProblems> in
            do {
                let list = try FileChangeInput(input)
                let disk = FolderDisk(folders: folders, home: home)
                let plan = try FilePlanner(disk: disk, untouchable: own, cloudDrive: hooks.cloudDrive, isStopped: isStopped).plan(list)
                let counts = FileCounts(plan.steps) { disk.reader.label(of: $0) }
                let remark = asks ? FileSharing(disk: disk, cloudDrive: hooks.cloudDrive, isShared: hooks.isShared, isStopped: isStopped).remark(on: plan) : nil
                return .success(PlannedChange(plan: plan, question: FileWording.sentence(counts, .todo) + (remark ?? ""),
                                              preview: FilePreview(plan, reader: disk.reader), isShared: remark != nil))
            } catch let problems as FileProblems {
                return .failure(problems)
            } catch {
                return .failure(FileProblems(list: [(error as? FileProblem)?.message ?? "That did not work."]))
            }
        }
    }

    /// Makes the changes, and says what came of them, for Claude. Those made stay, also after Stop. `pace`: asked all along, as
    /// the list waits for a user who is saying something, and ends after the change it is at once they have said it. Nil, and
    /// nothing is changed, while there is another change under way.
    func make(_ planned: PlannedChange, useID: String?, pace: @escaping @MainActor () -> FileRunner.Pace = { .goOn },
              stopped: @escaping @MainActor () -> Bool) async -> (run: FileRun, reply: String)? {
        guard begin(isUndo: false) else { return nil }
        defer { underWay = nil }
        let (folders, home) = await area()
        let trash = self.folders.hooks.trash
        let between = beforeEachStep
        let steps = planned.plan.steps
        let total = steps.count
        // Asked along with Stop, on the main thread. Once the list is to end, that stands.
        let paceNow = Locked(FileRunner.Pace.goOn)
        let done = await worker.run(stopped: {
            if paceNow.withValue({ $0 }) != .end {
                let now = pace()
                paceNow.withValue { $0 = now }
            }
            return stopped()
        }) { [weak self] isStopped in
            let disk = FolderDisk(folders: folders, home: home)
            var runner = FileRunner(disk: disk, trash: trash, isStopped: isStopped, pace: { paceNow.withValue { $0 } })
            var nextWord = Date().addingTimeInterval(Self.secondsBeforeProgress)
            func say(_ text: String) {
                nextWord = Date().addingTimeInterval(Self.secondsBetweenProgress)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.onProgress(text) } }
            }
            runner.progress = { index in
                between?(index)
                if index > 0, Date() >= nextWord { say(FileWording.progress(steps, index)) }
            }
            runner.copied = { index, bytes in
                if let size = steps[index].bytes, size > 0, Date() >= nextWord { say(FileWording.progress(copying: steps[index].place.name, bytes, of: size)) }
            }
            let run = runner.run(planned.plan)
            return (run: run, reply: FileWording.reply(run, alreadyThere: planned.plan.alreadyThere, reader: disk.reader),
                    text: FileWording.line(run) { disk.reader.label(of: $0) },
                    plainText: FileWording.historyLine(FileCounts(run.done) { disk.reader.label(of: $0) }) + (run.isWhole ? "" : ", then stopped"),
                    folders: Self.changedFolders(run.done, disk))
        }
        guard let done else { return (FileRun(total: total), "Nothing was changed.") }
        Log.write("Files: \(done.run.done.count) of \(total) changes made\(done.run.wasStopped ? ", then stopped" : done.run.gaveWay ? ", then the user had something to say" : done.run.failed != nil ? ", then one did not work" : "")")
        nothingCameOfLast = done.run.done.isEmpty && done.run.wasStopped
        if !done.run.done.isEmpty { keep(FileChange(useID: useID, text: done.text, plainText: done.plainText, steps: done.run.done, folders: done.folders)) }
        if let folder = done.run.leftIn { onNote(FileWording.leftoverNote(folder)) }
        return (done.run, done.reply)
    }

    private nonisolated static func changedFolders(_ steps: [DoneStep], _ disk: FolderDisk) -> [ChangedFolder] {
        let used = Set(steps.flatMap { [$0.place.folder, $0.target?.folder].compactMap { $0 } })
        return disk.folders.filter { used.contains($0.id) }.map { folder in
            ChangedFolder(id: folder.id, label: folder.label, path: folder.path, mark: FolderFinder.mark(ofFolderAt: folder.path))
        }
    }

    private func keep(_ change: FileChange) {
        nothingCameOfLast = false
        changes.append(change)
        if changes.count > Self.mostChanges { changes.removeFirst(changes.count - Self.mostChanges) }
        onChange(change)
    }

    /// Where a new text file would go, checked, with the name it gets there.
    func planFile(_ path: String, stopped: @escaping @MainActor () -> Bool) async -> Result<PlannedFile, FileProblem>? {
        let (folders, home) = await area(stopped: stopped)
        let hooks = self.folders.hooks
        return await looker.run(stopped: stopped, leavesOnStop: true) { _ in
            let disk = FolderDisk(folders: folders, home: home)
            do {
                let given = try disk.reader.place(path)
                guard !given.isTop else { throw FileProblem("Say what the file is called too, such as \(path)/Notes.txt.") }
                let place = try disk.asOnDisk(given.parent).child(try NewTextFile.name(given.name))
                _ = try disk.open(place.parent)
                return .success(PlannedFile(place: place, folder: place.parent.isTop ? disk.reader.label(of: place) : place.parent.name,
                                            isShared: FileSharing(disk: disk, cloudDrive: hooks.cloudDrive, isShared: hooks.isShared).isShared([place.parent])))
            } catch {
                return .failure(error as? FileProblem ?? FileProblem("That did not work."))
            }
        }
    }

    /// Makes a new text file. Returns the path it got; nil, and there is none, while there is another change under way.
    func makeFile(_ text: String, at place: FilePlace, useID: String?) async -> Result<String, FileProblem>? {
        guard begin(isUndo: false) else { return nil }
        defer { underWay = nil }
        let (folders, home) = await area()
        let trash = self.folders.hooks.trash
        let done = await worker.run { _ -> Result<(step: DoneStep, path: String, folders: [ChangedFolder]), FileProblem> in
            let disk = FolderDisk(folders: folders, home: home)
            do {
                let step = try FileRunner(disk: disk, trash: trash).makeFile(Data(text.utf8), at: place)
                return .success((step, disk.reader.text(step.target ?? place), Self.changedFolders([step], disk)))
            } catch {
                return .failure(error as? FileProblem ?? FileProblem("That did not work."))
            }
        } ?? .failure(FileProblem("That did not work."))
        switch done {
        case .failure(let problem):
            Log.write("Files: a new file could not be made")
            if let folder = problem.leftIn { onNote(FileWording.leftoverNote(folder)) }
            return .failure(problem)
        case .success(let made):
            Log.write("Files: made a new file")
            keep(FileChange(useID: useID, text: "Made \(FileWording.quoted(made.step.target?.name ?? place.name))", plainText: "Made a text file",
                            steps: [made.step], folders: made.folders))
            return .success(made.path)
        }
    }

    // MARK: Undoing

    /// Claude's request is over: “undo” may still be about what it did with files for a while.
    func requestEnded() {
        if underWay?.endedAt == nil { underWay?.endedAt = Date() }
        for index in changes.indices where changes[index].endedAt == nil { changes[index].endedAt = Date() }
    }

    /// The changes the chat offers to undo, the last one first. That is the last one that hasn't been, as it may have built on
    /// those before it. While that one has to wait for something, such as its disk, the one before it can be undone too.
    /// While another change is under way, none of them is undone, whoever asks for it hears why (`whyNotNow`).
    var undoable: [FileChange] {
        guard !changes.contains(where: { $0.state == .undoing }) else { return [] }
        var undoable: [FileChange] = []
        for change in changes.reversed() where !change.steps.isEmpty && (change.state == .made || change.state == .partlyUndone) {
            undoable.append(change)
            if !change.isWaiting { break }
        }
        return undoable
    }

    /// Whether an update that would quit Wingsuit by itself has to wait: what was changed can only be undone for as long as it runs.
    func holdsUpUpdates(at now: Date) -> Bool {
        undoable.contains { now.timeIntervalSince($0.madeAt) < Self.secondsUndoHoldsUpdates }
    }

    func change(_ id: UUID) -> FileChange? { changes.first { $0.id == id } }
    func change(useID: String) -> FileChange? { changes.last { $0.useID == useID } }

    /// Whether the folders a change was made in are still among those the user has chosen. One that can't be found just now is:
    /// undoing it then says so.
    func isStillOpenToClaude(_ change: FileChange) -> Bool {
        let chosen = Set(folders.folders.map(\.id))
        return change.folders.allSatisfy { chosen.contains($0.id) }
    }

    /// Takes a change back, as far as nobody has changed the files again since. What only had to wait can be tried again. Nil if it
    /// can't be taken back now, which it never can while there is another change under way: that one will be the last.
    func undo(_ id: UUID) async -> FileRunner.Undone? {
        guard undoable.contains(where: { $0.id == id }), let index = changes.firstIndex(where: { $0.id == id }), begin(isUndo: true) else { return nil }
        defer { underWay = nil }
        nothingCameOfLast = false
        changes[index].state = .undoing
        onChange(changes[index])
        let change = changes[index]
        let hooks = folders.hooks
        // The folders are found again by what they are: they may have another name by now, or be off the list. One that isn't
        // found is looked for where it was, which then says that it isn't there.
        let undone = await worker.run { isStopped -> FileRunner.Undone in
            let folders = change.folders.map { folder in
                WorkFolder(id: folder.id, label: folder.label, path: FolderFinder.path(of: folder.mark, last: folder.path, home: hooks.home) ?? folder.path)
            }
            return FileRunner(disk: FolderDisk(folders: folders, home: hooks.home), trash: hooks.trash, isStopped: isStopped).undo(change.steps)
        } ?? FileRunner.Undone(obstacles: change.steps.map { _ in .failed }, rest: change.steps)
        Log.write("Files: \(undone.back) of \(change.steps.count) changes undone")
        if let index = changes.firstIndex(where: { $0.id == id }) {
            changes[index].back += undone.back
            changes[index].steps = undone.rest
            changes[index].isWaiting = !undone.rest.isEmpty
            let isAnyBack = changes[index].back > 0
            changes[index].state = isAnyBack ? (undone.left == 0 ? .undone : .partlyUndone) : undone.rest.isEmpty ? .stuck : .made
            onChange(changes[index])
        }
        return undone
    }

    /// A new conversation: what was changed before it can't be undone from it.
    func forgetChanges() {
        changes = []
        nothingCameOfLast = false
    }

    func finishForQuitting() {
        looker.finishForQuitting(waits: false)
        worker.finishForQuitting()
    }
}
