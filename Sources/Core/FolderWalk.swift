import Foundation

// Looking through everything in a folder, all the way down and without following links: what a copy of it will take, whether
// some of it is only in a cloud drive or can't be read, and whether it is as it was.

/// What there is in a file or a folder that is to be copied, or moved out of a cloud drive.
struct FolderSurvey: Equatable {
    /// How much room its files take, in bytes.
    var bytes: Int64 = 0
    /// The largest of them.
    var largest: Int64 = 0
    var largestName = ""
    /// The first thing in it that is only in the cloud drive, by name.
    var onlyInCloud: String?
    /// The first thing in it that macOS doesn't let Wingsuit read.
    var closed: String?
    /// False if not all of it was looked at: there is a great deal, or it took too long.
    var isWhole = true
}

/// How much room there is on the disk a folder is on, as far as macOS knows.
struct DiskRoom {
    var free: Int64?
    /// The same with what macOS would make room for, such as old backups. It takes a while to work that out, so it is asked
    /// only if there isn't enough otherwise.
    var freeAtMost: () -> Int64? = { nil }
    /// The largest file it can hold. 4 GB on many memory cards.
    var largestFile: Int64?
    /// Copies on it take hardly any time or room.
    var makesClones = false

    init(free: Int64? = nil, freeAtMost: Int64? = nil, largestFile: Int64? = nil, makesClones: Bool = false) {
        self.free = free
        self.freeAtMost = { freeAtMost }
        self.largestFile = largestFile
        self.makesClones = makesClones
    }

    init(at path: String) {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeMaximumFileSizeKey, .volumeSupportsFileCloningKey])
        // Some disks in the network don't say how large they are, and then neither how full.
        if (values?.volumeTotalCapacity ?? 0) > 0 { free = values?.volumeAvailableCapacity.map(Int64.init) }
        freeAtMost = { (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage }
        largestFile = values?.volumeMaximumFileSize.map(Int64.init).flatMap { $0 > 0 ? $0 : nil }
        makesClones = values?.volumeSupportsFileCloning ?? false
    }

    /// How much is free if that isn't enough for `bytes`. Nil if it is, or if it isn't known.
    func tooLittle(for bytes: Int64) -> Int64? {
        guard let free, bytes > free else { return nil }
        let most = max(free, freeAtMost() ?? 0)
        return bytes > most ? most : nil
    }
}

extension FolderDisk {
    /// What the Finder leaves in a folder that has been looked at.
    static let finderFiles: Set<String> = [".DS_Store", ".localized", "Icon\r"]
    /// The most files looked at in one go, and how deep.
    static let mostWalked = 200_000
    private static let deepestWalked = 90

    /// Something come across in a folder.
    struct Walked {
        var name: String
        var facts: stat
        /// The folder it is in.
        var folder: OpenFolder
        /// A folder that couldn't be looked into.
        var isClosed: Bool
        var isDirectory: Bool { facts.st_mode & S_IFMT == S_IFDIR }
    }

    /// Goes through all that is in a folder or a package until `visit` returns false. Returns false if there may be things
    /// in it that weren't come across: there is a great deal, it took too long, or something couldn't be looked into.
    @discardableResult
    static func walk(_ name: String, in folder: OpenFolder, most: Int = mostWalked, until deadline: Date = .distantFuture,
                     _ visit: (Walked) -> Bool) -> Bool {
        var left = most
        var isWhole = true
        /// Returns false once nothing more is to be looked at.
        func look(in folder: OpenFolder, depth: Int) -> Bool {
            guard depth < deepestWalked, let names = try? names(in: folder) else {
                isWhole = false
                return true
            }
            for name in names {
                left -= 1
                guard left >= 0, Date() < deadline else {
                    isWhole = false
                    return false
                }
                var found = stat()
                guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                // To look into one that is only in the cloud, macOS would have to fetch it.
                let isFolder = found.st_mode & S_IFMT == S_IFDIR && !isOnlyInCloud(found, name)
                let inner = isFolder ? try? inner(name, of: folder) : nil
                guard visit(Walked(name: name, facts: found, folder: folder, isClosed: isFolder && inner == nil)) else { return false }
                if let inner { if !look(in: inner, depth: depth + 1) { return false } } else if isFolder { isWhole = false }
            }
            return true
        }
        guard let top = try? inner(name, of: folder) else { return false }
        _ = look(in: top, depth: 0)
        return isWhole
    }

    /// What there is in something. `forReading`: also whether all of it can be read, as a copy needs it. That ends it, as
    /// does something that is only in the cloud.
    static func survey(_ name: String, in folder: OpenFolder, forReading: Bool, until deadline: Date = .distantFuture,
                       isStopped: () -> Bool = { false }) -> FolderSurvey {
        var survey = FolderSurvey()
        let asks = forReading && folder.isLocal
        func add(_ name: String, _ found: stat, in folder: OpenFolder) -> Bool {
            if isOnlyInCloud(found, name) {
                survey.onlyInCloud = name
                return false
            }
            guard found.st_mode & S_IFMT == S_IFREG else { return true }
            survey.bytes += Int64(found.st_size)
            if Int64(found.st_size) > survey.largest { (survey.largest, survey.largestName) = (Int64(found.st_size), name) }
            if asks, faccessat(folder.descriptor, name, R_OK, AT_SYMLINK_NOFOLLOW | AT_EACCESS) != 0 {
                survey.closed = name
                return false
            }
            return true
        }
        var found = stat()
        guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0, add(name, found, in: folder), found.st_mode & S_IFMT == S_IFDIR else {
            return survey
        }
        let isWhole = walk(name, in: folder, until: deadline) { one in
            if forReading, one.isClosed {
                survey.closed = one.name
                return false
            }
            return add(one.name, one.facts, in: one.folder) && !isStopped()
        }
        survey.isWhole = isWhole && !isStopped()
        // A folder that can't be opened itself.
        if forReading, !isWhole, survey.closed == nil, survey.onlyInCloud == nil, (try? names(in: inner(name, of: folder))) == nil { survey.closed = name }
        return survey
    }

    /// What is in a folder or a package, as one number: the same for as long as nothing has been put in, taken out or
    /// changed. Nil if that can't be told, such as when there is too much in it. For this run of Wingsuit only.
    static func contents(of name: String, in folder: OpenFolder) -> Int? {
        var left = mostWalked
        var sum = 0
        func add(_ name: String, in folder: OpenFolder, path: String, depth: Int) -> Bool {
            guard depth < deepestWalked, let inner = try? inner(name, of: folder), let names = try? names(in: inner) else { return false }
            for name in names where !finderFiles.contains(name) {
                left -= 1
                var found = stat()
                guard left >= 0, fstatat(inner.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
                let isDirectory = found.st_mode & S_IFMT == S_IFDIR
                let path = path + "/" + name
                var hasher = Hasher()
                hasher.combine(path)
                hasher.combine(found.st_ino)
                // The Finder changes a folder's date just by looking into it.
                if !isDirectory {
                    hasher.combine(found.st_size)
                    hasher.combine(found.st_mtimespec.tv_sec)
                    hasher.combine(found.st_mtimespec.tv_nsec)
                }
                // In whichever order the names come.
                sum &+= hasher.finalize()
                if isDirectory, !add(name, in: inner, path: path, depth: depth + 1) { return false }
            }
            return true
        }
        return add(name, in: folder, path: "", depth: 0) ? sum : nil
    }
}
