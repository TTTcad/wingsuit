import Foundation

// Copying files and folders: whole, or not at all.
//
// A copy is made under a hidden name, one thing after another, each reached by its name from the folder it is in
// (see FolderDisk.swift). It gets its real name only once it is found to have all that is in the original, as that may well
// go to the Trash next. One that can't be finished, because something in it can't be read, the disk is full or the user
// pressed Stop, is cleared away.

/// What came of a copy.
struct CopiedItem: Equatable {
    /// The name it got.
    var name: String
    /// Things in it that were left out, as there is nothing in them to copy: pipes, sockets and the like.
    var leftOut = 0
}

extension FolderDisk {
    /// The start of the names of files Wingsuit is still writing. They are hidden, and get their name once they are whole.
    static let unfinishedPrefix = ".wingsuit-unfinished-"
    /// Unfinished files at least this old, in seconds, were left behind: Wingsuit was ended, or the disk pulled out.
    nonisolated(unsafe) static var oldestUnfinished: TimeInterval = 24 * 60 * 60

    /// Makes a new file, under the first of `names` that isn't taken. It appears whole, or not at all, and never in place
    /// of another. Returns the name it got.
    static func makeFile(as names: (Int) -> String?, in folder: OpenFolder, _ data: Data) throws -> String {
        let wanted = "“\(names(0) ?? "")”"
        let unfinished = unfinishedPrefix + UUID().uuidString
        let descriptor = openat(folder.descriptor, unfinished, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else { throw FileErrors.problem(errno, wanted) }
        var code: Int32 = 0
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = write(descriptor, bytes.baseAddress! + done, bytes.count - done)
                if count > 0 { done += count } else if count < 0, errno == EINTR { continue } else { code = errno; return }
            }
        }
        if close(descriptor) != 0, code == 0 { code = errno }
        do {
            guard code == 0 else { throw FileErrors.problem(code, wanted) }
            return try giveName(names, to: unfinished, in: folder)
        } catch {
            throw clearing(unfinished, in: folder, after: error, called: wanted)
        }
    }

    /// Copies something, under the first of `names` that isn't taken: whole or not at all, and never onto something else.
    /// On the same disk that takes hardly any time or space. `stopped` is asked along the way of a copy that does take time;
    /// `copied` is told how much of it there is by then, in bytes.
    static func copy(_ name: String, in folder: OpenFolder, to newFolder: OpenFolder, as names: (Int) -> String?,
                     stopped: @escaping () -> Bool = { false }, copied: @escaping (Int64) -> Void = { _ in }) throws -> CopiedItem {
        var found = stat()
        guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { throw FileErrors.problem(errno, "“\(name)”") }
        // A single file on the same disk, in one go. A folder is copied file by file, as macOS wants it: in one go, it would
        // hold up the disk for everybody.
        if found.st_mode & S_IFMT != S_IFDIR, !actsAsSimpleDisk {
            var code: Int32 = 0
            let given = try firstFree(of: names) { newName in
                code = clonefileat(folder.descriptor, name, newFolder.descriptor, newName, UInt32(CLONE_NOFOLLOW)) == 0 ? 0 : errno
                if code == EEXIST { throw FileErrors.problem(code, "“\(newName)”") }
            }
            if code == 0 { return CopiedItem(name: given) }
            if code == EDEADLK { throw FileErrors.problem(code, "“\(name)”") }
        }

        // Otherwise, or to another disk, step by step.
        let unfinished = unfinishedPrefix + UUID().uuidString
        let copier = FolderCopier(whole: name, stopped: stopped, copied: copied)
        var started = timespec()
        clock_gettime(CLOCK_REALTIME, &started)
        do {
            let flags = try copier.copy(name, in: folder, to: unfinished, in: newFolder)
            if found.st_mode & S_IFMT == S_IFDIR, let lacking = try lacking(in: unfinished, newFolder, of: name, folder, since: started) {
                throw FileProblem("“\(lacking)” in “\(name)” did not make it into the copy, so none was kept.")
            }
            if stopped() { throw FileErrors.problem(ECANCELED, "“\(name)”") }
            let given = try giveName(names, to: unfinished, in: newFolder)
            // Locked as the original is only now: what is locked can't get another name.
            if let flags { setFlags(flags, of: given, in: newFolder) }
            return CopiedItem(name: given, leftOut: copier.leftOut)
        } catch {
            throw clearing(unfinished, in: newFolder, after: error, called: "“\(name)”")
        }
    }

    /// Tries one name after another for as long as they are taken, and returns the one that wasn't.
    static func firstFree(of names: (Int) -> String?, _ use: (String) throws -> Void) throws -> String {
        var number = 0
        while let name = names(number) {
            do {
                try use(name)
                return name
            } catch let problem as FileProblem where problem.nameIsTaken && names(number + 1) != nil {
                number += 1
            }
        }
        throw FileProblem("it has no name.")
    }

    /// Gives something finished its name.
    private static func giveName(_ names: (Int) -> String?, to unfinished: String, in folder: OpenFolder) throws -> String {
        try firstFree(of: names) { try move(unfinished, in: folder, to: $0, in: folder) }
    }

    // MARK: Clearing away

    /// Clears away what couldn't be finished, and returns what to say about it: by the name of the thing, never by the one
    /// it had meanwhile, and that some of it is still there if it is.
    private static func clearing(_ unfinished: String, in folder: OpenFolder, after error: Error, called what: String) -> FileProblem {
        var problem = error as? FileProblem ?? FileProblem("that did not work.")
        if problem.message.contains(unfinishedPrefix), let code = problem.code { problem = FileErrors.problem(code, what) }
        if !clear(unfinished, in: folder) { problem.leftIn = FolderRules.name(forPath: folder.path) }
        return problem
    }

    /// Clears away files Wingsuit left unfinished in a folder long ago. Nobody else's names start as theirs do.
    static func clearLeftovers(in folder: OpenFolder) {
        for name in (try? names(in: folder)) ?? [] where name.hasPrefix(unfinishedPrefix) {
            var found = stat()
            // When it was last changed in any way, which isn't copied along with the dates of the original.
            guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0,
                  Date().timeIntervalSince(date(found.st_ctimespec)) >= oldestUnfinished else { continue }
            clear(name, in: folder)
        }
    }

    /// Takes away something Wingsuit itself has half made, with all that is in it: also what is locked or can't be written
    /// to, as in the original. False if some of it is still there.
    @discardableResult
    private static func clear(_ unfinished: String, in folder: OpenFolder) -> Bool {
        guard unfinished.hasPrefix(unfinishedPrefix) else { return false }
        func remove(_ name: String, in folder: OpenFolder) -> Bool {
            var found = stat()
            guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { return errno == ENOENT }
            if found.st_flags & locks != 0 { setFlags(found.st_flags & ~locks, of: name, in: folder) }
            guard found.st_mode & S_IFMT == S_IFDIR else { return unlinkat(folder.descriptor, name, 0) == 0 }
            if found.st_mode & S_IRWXU != S_IRWXU { fchmodat(folder.descriptor, name, found.st_mode & 0o7777 | S_IRWXU, AT_SYMLINK_NOFOLLOW) }
            if let inner = try? inner(name, of: folder) {
                for name in (try? names(in: inner)) ?? [] { _ = remove(name, in: inner) }
            }
            return unlinkat(folder.descriptor, name, AT_REMOVEDIR) == 0
        }
        return remove(unfinished, in: folder)
    }

    // MARK: Comparing

    /// The first thing in a folder that what should be a copy of it doesn't have: it isn't there, is something else, or is a
    /// file of another size. Nil if the copy has everything. What has been added to the original or changed in it since
    /// `started` doesn't count, nor what the Finder and macOS keep there for themselves, pipes and sockets.
    static func lacking(in copy: String, _ copyFolder: OpenFolder, of name: String, _ folder: OpenFolder, since started: timespec) throws -> String? {
        func isSince(_ time: timespec) -> Bool { (time.tv_sec, time.tv_nsec) >= (started.tv_sec, started.tv_nsec) }
        let original = try inner(name, of: folder), other = try inner(copy, of: copyFolder)
        for name in try names(in: original) where !finderFiles.contains(name) && !name.hasPrefix(companionPrefix) {
            var found = stat(), copied = stat()
            guard fstatat(original.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { continue }    // gone since
            let kind = found.st_mode & S_IFMT
            guard kind == S_IFREG || kind == S_IFDIR || kind == S_IFLNK else { continue }
            let isThere = fstatat(other.descriptor, name, &copied, AT_SYMLINK_NOFOLLOW) == 0 && copied.st_mode & S_IFMT == kind
            if !isThere || (kind == S_IFREG && copied.st_size != found.st_size) {
                if isSince(found.st_ctimespec) || isSince(found.st_mtimespec) { continue }
                return name
            }
            if kind == S_IFDIR, let inside = try lacking(in: name, other, of: name, original, since: started) { return inside }
        }
        return nil
    }

    /// Where macOS keeps what a disk can't keep with a file, such as its tags: “._a.pdf”, beside “a.pdf”.
    static let companionPrefix = "._"
}

/// Copies one thing, with everything that is in it.
private final class FolderCopier {
    /// The name of the whole of it.
    private let whole: String
    private let stopped: () -> Bool
    private let copied: (Int64) -> Void
    private(set) var leftOut = 0
    /// How much has been copied, in bytes, the file under way aside.
    private var bytes: Int64 = 0

    /// Each folder on the way down stays open, and so does its copy. A program can have only so many: 256, for most.
    private static let deepest = 60
    /// How often a file is copied that changes meanwhile.
    private static let mostTries = 3

    init(whole: String, stopped: @escaping () -> Bool, copied: @escaping (Int64) -> Void) {
        self.whole = whole
        self.stopped = stopped
        self.copied = copied
    }

    private func problem(_ code: Int32, _ name: String, _ depth: Int) -> FileProblem {
        FileErrors.problem(code, depth == 0 ? "“\(whole)”" : "“\(name)” in “\(whole)”")
    }

    /// Returns the flags the copy is still to get, if it is to be locked: what is in it has them by then.
    @discardableResult
    func copy(_ name: String, in folder: OpenFolder, to newName: String, in newFolder: OpenFolder, depth: Int = 0) throws -> UInt32? {
        if stopped() { throw problem(ECANCELED, name, depth) }
        var found = stat()
        guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { throw problem(errno, name, depth) }
        switch found.st_mode & S_IFMT {
        case S_IFDIR: return try copyFolder(name, in: folder, to: newName, in: newFolder, depth)
        case S_IFREG: return try copyFile(name, in: folder, to: newName, in: newFolder, depth)
        case S_IFLNK: try copyLink(name, in: folder, to: newName, in: newFolder, depth)
        default:
            guard depth > 0 else { throw FileProblem("“\(name)” isn't an ordinary file.") }
            leftOut += 1
        }
        return nil
    }

    /// Takes the lock off the whole of a copy, which can't get its name otherwise, and returns the flags it had.
    private func unlocked(_ descriptor: Int32, _ name: String, _ depth: Int) throws -> UInt32? {
        var made = stat()
        guard depth == 0, fstat(descriptor, &made) == 0, made.st_flags & FolderDisk.locks != 0 else { return nil }
        guard fchflags(descriptor, made.st_flags & ~FolderDisk.locks) == 0 else { throw problem(errno, name, depth) }
        return made.st_flags
    }

    /// What is copied beside what is in a file or a folder: its dates, its tags and so on. Not its access list, which is up to
    /// the folder it goes to, as in the Finder: Documents, say, has one that lets nobody move or delete it.
    private static let about = COPYFILE_STAT | COPYFILE_XATTR

    private func copyFolder(_ name: String, in folder: OpenFolder, to newName: String, in newFolder: OpenFolder, _ depth: Int) throws -> UInt32? {
        guard depth < Self.deepest else { throw problem(EMFILE, name, depth) }
        let from: OpenFolder, to: OpenFolder
        var names: [String]
        do {
            from = try FolderDisk.inner(name, of: folder)
            names = try FolderDisk.names(in: from)
        } catch {
            throw problem((error as? FileProblem)?.code ?? EACCES, name, depth)
        }
        guard mkdirat(newFolder.descriptor, newName, 0o700) == 0 else { throw problem(errno, name, depth) }
        do { to = try FolderDisk.inner(newName, of: newFolder) } catch { throw problem((error as? FileProblem)?.code ?? EACCES, name, depth) }
        // What macOS keeps beside a file on a simple disk comes last: it has been copied with the file by then.
        names.sort { !$0.hasPrefix(FolderDisk.companionPrefix) && $1.hasPrefix(FolderDisk.companionPrefix) }
        for child in names {
            do {
                try copy(child, in: from, to: child, in: to, depth: depth + 1)
            } catch let problem as FileProblem where problem.nameIsTaken && child.hasPrefix(FolderDisk.companionPrefix) {
                continue
            }
        }
        // Only once nothing more goes into it: that would change its date, and couldn't be done if it is locked.
        let watch = CopyWatch(stopped: stopped)
        guard fcopyfile(from.descriptor, to.descriptor, watch.state, copyfile_flags_t(Self.about)) == 0 else { throw problem(watch.code(errno), name, depth) }
        return try unlocked(to.descriptor, name, depth)
    }

    private func copyFile(_ name: String, in folder: OpenFolder, to newName: String, in newFolder: OpenFolder, _ depth: Int) throws -> UInt32? {
        // In one go, with all that belongs to it. For something that is a single file, that has been tried.
        if depth > 0, !FolderDisk.actsAsSimpleDisk {
            if clonefileat(folder.descriptor, name, newFolder.descriptor, newName, UInt32(CLONE_NOFOLLOW)) == 0 { return nil }
            if errno == EDEADLK { throw problem(EDEADLK, name, depth) }
        }
        for _ in 1...Self.mostTries {
            // Not to be kept waiting, should a pipe have taken its place.
            let from = openat(folder.descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard from >= 0 else { throw problem(errno, name, depth) }
            defer { close(from) }
            var before = stat(), after = stat(), made = stat()
            guard fstat(from, &before) == 0, before.st_mode & S_IFMT == S_IFREG else { throw problem(ELOOP, name, depth) }
            let to = openat(newFolder.descriptor, newName, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard to >= 0 else { throw problem(errno, name, depth) }

            var flags: UInt32?
            do {
                let watch = CopyWatch(stopped: stopped) { [bytes = self.bytes, copied = self.copied] in copied(bytes + $0) }
                guard fcopyfile(from, to, watch.state, copyfile_flags_t(Self.about | COPYFILE_DATA)) == 0 else { throw problem(watch.code(errno), name, depth) }
                guard fstat(from, &after) == 0, fstat(to, &made) == 0 else { throw problem(errno, name, depth) }
                flags = try unlocked(to, name, depth)
            } catch {
                close(to)
                throw error
            }
            // Some disks, such as those in the network, say only now that there was no room.
            guard close(to) == 0 else { throw problem(errno, name, depth) }
            let stayedTheSame = before.st_size == after.st_size && before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec
                && before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec
            if made.st_size == after.st_size, stayedTheSame {
                bytes += Int64(made.st_size)
                copied(bytes)
                return flags
            }
            // Somebody was writing to it: the copy may be part old and part new.
            FolderDisk.setFlags(0, of: newName, in: newFolder)
            guard unlinkat(newFolder.descriptor, newName, 0) == 0 else { throw problem(errno, name, depth) }
        }
        throw FileProblem((depth == 0 ? "“\(whole)”" : "“\(name)” in “\(whole)”") + " kept changing while it was being copied. Try again once nothing is working on it.")
    }

    private func copyLink(_ name: String, in folder: OpenFolder, to newName: String, in newFolder: OpenFolder, _ depth: Int) throws {
        if !FolderDisk.actsAsSimpleDisk, clonefileat(folder.descriptor, name, newFolder.descriptor, newName, UInt32(CLONE_NOFOLLOW)) == 0 { return }
        var target = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        guard readlinkat(folder.descriptor, name, &target, Int(MAXPATHLEN)) >= 0,
              symlinkat(target, newFolder.descriptor, newName) == 0 else { throw problem(errno, name, depth) }
    }
}

/// What copyfile asks and tells along the way of one file.
private final class CopyWatch {
    let state = copyfile_state_alloc()
    private let stopped: () -> Bool
    private let copied: (Int64) -> Void
    private var wasStopped = false
    private var problem: Int32 = 0

    init(stopped: @escaping () -> Bool, copied: @escaping (Int64) -> Void = { _ in }) {
        self.stopped = stopped
        self.copied = copied
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(Self.ask, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
    }

    deinit { copyfile_state_free(state) }

    /// Why it ended, given what copyfile itself says.
    func code(_ code: Int32) -> Int32 {
        wasStopped ? ECANCELED : problem != 0 ? problem : code
    }

    private static let ask: copyfile_callback_t = { what, stage, state, _, _, context in
        let code = errno
        guard let context else { return COPYFILE_QUIT }
        let watch = Unmanaged<CopyWatch>.fromOpaque(context).takeUnretainedValue()
        if stage == COPYFILE_ERR {
            // Told to go on, copyfile would write the same thing again, for ever if the disk is full. Only what is kept
            // beside a file may be left out, on a disk that can't have it, and not if it is half of an old Mac file.
            if what == COPYFILE_COPY_XATTR, ![ENOSPC, EDQUOT, EIO, ENXIO, ENODEV, EROFS].contains(code), !watch.isResourceFork(state) {
                return COPYFILE_CONTINUE
            }
            if watch.problem == 0 { watch.problem = code == 0 ? EIO : code }
            return COPYFILE_QUIT
        }
        if watch.stopped() {
            watch.wasStopped = true
            return COPYFILE_QUIT
        }
        if stage == COPYFILE_PROGRESS, what == COPYFILE_COPY_DATA {
            var done: off_t = 0
            if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &done) == 0 { watch.copied(Int64(done)) }
        }
        return COPYFILE_CONTINUE
    }

    private func isResourceFork(_ state: copyfile_state_t?) -> Bool {
        var name: UnsafePointer<CChar>?
        guard copyfile_state_get(state, UInt32(COPYFILE_STATE_XATTRNAME), &name) == 0, let name else { return false }
        return String(cString: name) == XATTR_RESOURCEFORK_NAME
    }
}
