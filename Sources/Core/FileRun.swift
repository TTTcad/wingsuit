import Foundation

// Making the changes of a plan, one after another, and taking them back again.

/// A folder the user chose, as it was when something in it was changed: enough to find it again, also once it has
/// been taken off the list.
struct ChangedFolder: Equatable, Sendable {
    var id: UUID
    var label: String
    var path: String
    var mark: FolderFinder.Mark
}

/// Something that was done, with what it takes to undo it.
struct DoneStep: Equatable {
    var action: FileStep.Action
    /// Where it was. For a new folder, where it is.
    var place: FilePlace
    /// Where it went.
    var target: FilePlace?
    /// Where in the Trash it is, if macOS said so.
    var inTrash: String?
    /// The thing as it was right afterwards: what is there now must still be that.
    var facts: FileFacts?
    /// For a copy of a folder or a package: what was in it then (`FolderDisk.contents`).
    var contents: Int?
    var isFolder: Bool
    /// The name it was meant to have, when that one was taken.
    var wantedName: String?
    /// For a copy: the original as it was, and what was in it.
    var original: FileFacts?
    var originalContents: Int?
    /// For a copy: how many things in it were left out, such as pipes.
    var leftOut = 0
    /// When it was put in the folder it was in before, which macOS forgets as it goes.
    var added: FileTime?
    /// For a folder in the Trash: it had hidden files in it and nothing else.
    var heldOnlyHidden = false
}

/// What came of a plan.
struct FileRun: Equatable {
    var done: [DoneStep] = []
    /// The change that didn't work, and why. Those after it were not tried.
    var failed: (step: FileStep, problem: FileProblem)?
    /// Stop came first. What was done stays done.
    var wasStopped = false
    /// The user said something more, which Claude is to hear before it goes on: the same.
    var gaveWay = false
    /// How many changes there were.
    var total = 0
    /// The folder in which part of a copy that didn't come to its end is still there, hidden, as it couldn't be cleared away.
    var leftIn: String?

    var isWhole: Bool { failed == nil && !wasStopped && !gaveWay }

    static func == (left: FileRun, right: FileRun) -> Bool {
        left.done == right.done && left.wasStopped == right.wasStopped && left.gaveWay == right.gaveWay && left.total == right.total && left.leftIn == right.leftIn
            && left.failed?.step == right.failed?.step && left.failed?.problem == right.failed?.problem
    }
}

/// Makes changes to files, and takes them back.
struct FileRunner {
    let disk: FolderDisk
    /// Puts a file in the Trash, and says where it went. The self-test has a Trash of its own.
    let trash: (URL) throws -> URL?
    /// Asked before each change, and along the way of a long one.
    var isStopped: () -> Bool = { false }
    /// What a list does before its next change, as the user is saying something, or has said it.
    enum Pace {
        case goOn, wait, end
    }
    /// Asked before each change but the first. The one under way is finished: a large copy given up would have to begin anew.
    var pace: () -> Pace = { .goOn }
    private static let waitInterval = 0.02
    /// Told how many are done, before each one.
    var progress: (Int) -> Void = { _ in }
    /// Told how much of a copy there is by then, in bytes: which change it is, by its number, and how much.
    var copied: (Int, Int64) -> Void = { _, _ in }

    /// The most numbers tried for a name that somebody else takes at the last moment.
    static let mostNumbers = 1000

    // MARK: Doing

    /// What the list itself has made so far, by where it was to be: what comes next means those very things, and not something
    /// that somebody else has put there. And the copies made, by where their originals are by then.
    private struct Made {
        var places: [FilePlace: FileIdentity] = [:]
        var copies: [FilePlace: DoneStep] = [:]

        /// Folders get other names and places on the way, with all that is in them.
        mutating func note(_ step: FileStep, _ done: DoneStep) {
            // An original in which the list itself changes something is no longer what was copied, and is meant not to be.
            copies = copies.filter { original, _ in
                ![step.place, step.target].contains { $0 != original && $0?.isIn(original) == true }
            }
            switch step.action {
            case .newFolder, .newFile: places[step.place] = done.facts?.identity
            case .copy:
                if let target = step.target { places[target] = done.facts?.identity }
                copies[step.place] = done
            case .move, .rename:
                guard let target = step.target else { break }
                func moved(_ place: FilePlace) -> FilePlace { place.isIn(step.place) ? place.moved(from: step.place, to: target) : place }
                places = Dictionary(places.map { (moved($0), $1) }, uniquingKeysWith: { $1 })
                copies = Dictionary(copies.map { (moved($0), $1) }, uniquingKeysWith: { $1 })
            case .trash:
                places = places.filter { !$0.key.isIn(step.place) }
                copies = copies.filter { !$0.key.isIn(step.place) }
            }
        }
    }

    /// Does what the plan says, in order, and stops at the first change that doesn't work.
    func run(_ plan: FilePlan) -> FileRun {
        disk.startAfresh()
        var run = FileRun(total: plan.steps.count)
        var made = Made()
        for (index, step) in plan.steps.enumerated() {
            var next = index == 0 ? Pace.goOn : pace()
            while next == .wait, !isStopped() {
                Thread.sleep(forTimeInterval: Self.waitInterval)
                next = pace()
            }
            guard !isStopped() else {
                run.wasStopped = true
                break
            }
            guard next != .end else {
                run.gaveWay = true
                break
            }
            progress(index)
            do {
                let done = try self.do(step, made) { copied(index, $0) }
                run.done.append(done)
                made.note(step, done)
                // Its name or place may be on the way to others.
                if step.isFolder, step.action != .newFolder { disk.foldersChanged() }
            } catch let problem as FileProblem {
                run.leftIn = problem.leftIn
                if problem.code == ECANCELED || isStopped() { run.wasStopped = true } else { run.failed = (step, problem) }
                break
            } catch {
                run.failed = (step, FileProblem("that did not work."))
                break
            }
        }
        return run
    }

    private func `do`(_ step: FileStep, _ made: Made, copied: @escaping (Int64) -> Void) throws -> DoneStep {
        let folder = try open(step.place.parent, step.folder, made)
        let name = step.place.name
        if step.action == .newFolder {
            try FolderDisk.makeFolder(name, in: folder)
            return DoneStep(action: .newFolder, place: step.place, facts: try FolderDisk.facts(of: name, in: folder), isFolder: true)
        }

        // Still the very thing that was looked at when the list was checked, or that the list has made since.
        guard let facts = try FolderDisk.facts(of: name, in: folder) else { throw disk.missing(step.place) }
        let known = step.item.flatMap { $0.identity == .unknown ? nil : $0.identity } ?? made.places[step.place]
        if let known, known != facts.identity { throw FileProblem("“\(name)” isn't the one it was when the list was checked.") }
        var done = DoneStep(action: step.action, place: step.place, facts: facts, isFolder: step.isFolder)
        done.added = step.action == .copy ? nil : FolderDisk.dateAdded(of: name, in: folder)
        if step.action == .trash {
            // Copied by this very list, as to another disk: once it is thrown away, that copy is all there is.
            if let copy = made.copies[step.place], copy.original?.identity == facts.identity, !isAsCopied(name, in: folder, facts, copy, orTooMuch: true) {
                throw FileProblem("“\(name)” has changed since it was copied, so it stays where it is.")
            }
            done.heldOnlyHidden = step.holdsOnlyHidden
            done.inTrash = try FolderDisk.moveToTrash(name, in: folder, facts.identity, trash: trash)?.path
            return done
        }

        guard let target = step.target else { throw FileProblem("that did not work.") }
        let targetFolder = try open(target.parent, step.targetFolder, made)
        // Somebody may have put something there under that name since. Only a new name isn't given with a number.
        let wanted = step.wantedName ?? target.name
        let names = { (attempt: Int) -> String? in
            if attempt == 0 { return target.name }
            return step.action == .rename || attempt >= Self.mostNumbers ? nil : FileNames.numbered(wanted, attempt + 1, isFolder: step.isFolder)
        }
        let newName: String
        if step.action == .copy {
            let isDirectory = facts.kind == .folder || facts.kind == .package
            done.original = facts
            if isDirectory { done.originalContents = FolderDisk.contents(of: name, in: folder) }
            disk.clearLeftovers(in: targetFolder)
            let copy = try FolderDisk.copy(name, in: folder, to: targetFolder, as: names, stopped: isStopped, copied: copied)
            newName = copy.name
            done.leftOut = copy.leftOut
            done.facts = try FolderDisk.facts(of: newName, in: targetFolder)
            if isDirectory { done.contents = FolderDisk.contents(of: newName, in: targetFolder) }
        } else {
            newName = try FolderDisk.firstFree(of: names) { try FolderDisk.move(name, in: folder, to: $0, in: targetFolder) }
        }
        done.wantedName = newName == wanted ? nil : wanted
        done.target = target.parent.child(newName)
        return done
    }

    /// Opens a folder, which must be the one it was when the list was checked, or that the list has made since: not another
    /// one put in its place. Of what is in a folder the list has copied, only that folder is known.
    private func open(_ place: FilePlace, _ identity: FileIdentity?, _ made: Made) throws -> OpenFolder {
        let folder = try disk.open(place)
        var known = identity ?? made.places[place]
        var at = place
        while known == nil, !at.isTop {
            at = at.parent
            known = made.places[at]
        }
        if let known, try disk.open(at).identity != known {
            throw FileProblem("the folder “\(at.isTop ? disk.reader.label(of: at) : at.name)” isn't the one it was when the list was checked.")
        }
        return folder
    }

    /// Whether an original is still as it was when it was copied. `orTooMuch`: what to say if there is too much in it to tell.
    private func isAsCopied(_ name: String, in folder: OpenFolder, _ now: FileFacts, _ copy: DoneStep, orTooMuch: Bool) -> Bool {
        guard let original = copy.original, now.kind == original.kind else { return false }
        guard now.kind == .folder || now.kind == .package else { return now.size == original.size && now.modified == original.modified }
        guard let contents = copy.originalContents else { return orTooMuch }
        return FolderDisk.contents(of: name, in: folder) == contents
    }

    /// Makes a new text file, under the name wanted or, if that is taken, with a number.
    func makeFile(_ data: Data, at place: FilePlace) throws -> DoneStep {
        let folder = try disk.open(place.parent)
        disk.clearLeftovers(in: folder)
        let name = try FolderDisk.makeFile(as: { attempt in
            attempt == 0 ? place.name : attempt < Self.mostNumbers ? FileNames.numbered(place.name, attempt + 1, isFolder: false) : nil
        }, in: folder, data)
        return DoneStep(action: .newFile, place: place, target: place.parent.child(name), facts: try FolderDisk.facts(of: name, in: folder),
                        isFolder: false, wantedName: name == place.name ? nil : place.name)
    }

    // MARK: Undoing

    /// Why something couldn't be taken back.
    enum Obstacle: Error, Equatable {
        /// The chosen folder it is in can't be found: it was deleted, or its disk isn't connected.
        case folderGone(String)
        /// macOS doesn't allow it.
        case denied
        case locked
        /// Something else has its old name now.
        case nameTaken
        /// The disk can only be read.
        case readOnly
        case failed
        /// It has been changed or moved since, or put in the Trash.
        case changed
        case notInTrash
        /// It is a copy, and what it was made of isn't where it was, or not as it was.
        case originalGone
        /// It is a copy of a folder with too much in it to tell whether that was changed.
        case tooMuch
        /// Its disk has no Trash for what should go.
        case noTrash

        /// It may well work later, once the disk is back or the user has made room.
        var mayPass: Bool {
            switch self {
            case .folderGone, .denied, .locked, .nameTaken, .readOnly, .failed: return true
            case .changed, .notInTrash, .originalGone, .tooMuch, .noTrash: return false
            }
        }
    }

    /// What came of taking changes back.
    struct Undone: Equatable {
        /// How many were taken back.
        var back = 0
        /// Why the others weren't, one for each.
        var obstacles: [Obstacle] = []
        /// New folders that stay, as there is something else in them now.
        var foldersKept = 0
        /// What another try may still take back, in the order it was done.
        var rest: [DoneStep] = []

        var left: Int { obstacles.count }
    }

    /// Takes changes back, the last one first. What has been changed since by somebody else stays as it is.
    func undo(_ steps: [DoneStep]) -> Undone {
        disk.startAfresh()
        var undone = Undone()
        var rest: [DoneStep] = []
        for step in steps.reversed() {
            do {
                if isStopped() { throw Obstacle.failed }
                if try undo(step) { undone.back += 1 } else {
                    undone.foldersKept += 1
                    rest.append(step)
                }
            } catch {
                undone.obstacles.append(obstacle(error))
                rest.append(step)
            }
            if step.isFolder { disk.foldersChanged() }
        }
        // One thing in the way can keep others from going back, too. So as long as any of it may pass, all of them get another try.
        if undone.obstacles.contains(where: \.mayPass) { undone.rest = rest.reversed() }
        return undone
    }

    private func obstacle(_ error: Error) -> Obstacle {
        if let obstacle = error as? Obstacle { return obstacle }
        switch (error as? FileProblem)?.code {
        case EEXIST: return .nameTaken
        case EPERM, EACCES: return .denied
        case EROFS: return .readOnly
        case ENOTSUP: return .noTrash
        case nil, ENOENT, ENOTDIR, ELOOP: return .changed
        default: return .failed
        }
    }

    /// Opens a folder something is in or goes back to. The one the user chose can be missing for a while, as when it is on a disk.
    private func openForUndo(_ place: FilePlace) throws -> OpenFolder {
        do { _ = try disk.top(place.folder) } catch {
            throw (error as? FileProblem)?.isDenied == true ? Obstacle.denied : Obstacle.folderGone(disk.reader.label(of: place))
        }
        return try disk.open(place)
    }

    /// Whether what is there now is what the change left there, by its number on its disk. The disk itself can have another number by
    /// now, as a network drive has each time it is connected: the chosen folder, through which everything is reached, is known by more.
    private func isStill(_ now: FileFacts, _ then: FileFacts) -> Bool { now.identity.number == then.identity.number }

    /// Returns false for a new folder that stays.
    private func undo(_ step: DoneStep) throws -> Bool {
        guard let facts = step.facts else { throw Obstacle.changed }
        switch step.action {
        case .move, .rename:
            guard let target = step.target else { throw Obstacle.changed }
            let from = try openForUndo(target.parent), to = try openForUndo(step.place.parent)
            guard let now = try FolderDisk.facts(of: target.name, in: from), isStill(now, facts) else { throw Obstacle.changed }
            if now.isLocked || from.isLocked || to.isLocked { throw Obstacle.locked }
            try FolderDisk.move(target.name, in: from, to: step.place.name, in: to)
            restoreDate(of: step, in: to)

        case .trash:
            let to = try openForUndo(step.place.parent)
            var there = stat()
            // Each disk has a Trash of its own.
            guard let path = step.inTrash, lstat(path, &there) == 0,
                  there.st_dev == to.identity.device, UInt64(there.st_ino) == facts.identity.number else { throw Obstacle.notInTrash }
            if there.st_flags & FolderDisk.locks != 0 || to.isLocked { throw Obstacle.locked }
            try FolderDisk.putBack(path, to: step.place.name, in: to)
            restoreDate(of: step, in: to)

        case .copy, .newFile:
            // Into the Trash, unless somebody has worked on it since.
            guard let target = step.target else { throw Obstacle.changed }
            let folder = try openForUndo(target.parent)
            guard let now = try FolderDisk.facts(of: target.name, in: folder), isStill(now, facts) else { throw Obstacle.changed }
            if now.kind == .folder || now.kind == .package {
                guard let contents = step.contents else { throw Obstacle.tooMuch }
                guard FolderDisk.contents(of: target.name, in: folder) == contents else { throw Obstacle.changed }
            } else {
                guard now.modified == facts.modified, now.size == facts.size else { throw Obstacle.changed }
            }
            // It may be the only one there is by now: the original went to the Trash, and the Trash was emptied.
            if step.action == .copy, try !originalIsThere(step) { throw Obstacle.originalGone }
            // Locked only as the original is, it may go. Locked by the user, it stays.
            if (now.isLocked && !facts.isLocked) || folder.isLocked { throw Obstacle.locked }
            let flags = FolderDisk.flags(of: target.name, in: folder)
            if now.isLocked { FolderDisk.setFlags(flags & ~FolderDisk.locks, of: target.name, in: folder) }
            do {
                try FolderDisk.moveToTrash(target.name, in: folder, now.identity, trash: trash)
            } catch {
                if now.isLocked { FolderDisk.setFlags(flags, of: target.name, in: folder) }
                throw error
            }

        case .newFolder:
            let folder = try openForUndo(step.place.parent)
            guard let now = try FolderDisk.facts(of: step.place.name, in: folder), isStill(now, facts) else { throw Obstacle.changed }
            if now.isLocked || folder.isLocked { throw Obstacle.locked }
            if try FolderDisk.removeEmptyFolder(step.place.name, in: folder) { return true }
            // All but empty: the Finder keeps how a folder looks in a hidden file in it.
            let names = try FolderDisk.names(in: try disk.open(step.place))
            guard names.allSatisfy(FolderDisk.finderFiles.contains) else { return false }
            try FolderDisk.moveToTrash(step.place.name, in: folder, now.identity, trash: trash)
        }
        return true
    }

    /// Whether what a copy was made of is where it was, and as it was. Throws if its folder can't be found for now.
    private func originalIsThere(_ step: DoneStep) throws -> Bool {
        let folder: OpenFolder
        do {
            folder = try openForUndo(step.place.parent)
        } catch let problem as FileProblem where problem.isMissing {
            return false
        }
        guard let now = try FolderDisk.facts(of: step.place.name, in: folder) else { return false }
        return isAsCopied(step.place.name, in: folder, now, step, orTooMuch: false)
    }

    /// Sorted by Date Added, a folder is to look as it did before.
    private func restoreDate(of step: DoneStep, in folder: OpenFolder) {
        if let added = step.added { FolderDisk.setDateAdded(added, of: step.place.name, in: folder) }
    }
}
