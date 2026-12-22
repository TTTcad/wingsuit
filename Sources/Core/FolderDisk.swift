import Foundation

// The files in the folders Claude can work in, as they are on disk.
//
// Everything is reached from the folder the user chose, one name at a time, and each folder on the way is opened
// without following links (openat with O_NOFOLLOW). What happens then happens in the folders that were opened, not
// at a path that is looked up once more: a link, or a folder put in the place of another one meanwhile, leads
// nowhere. Nothing here deletes anything of the user's, or writes over it.

/// Which file or folder something is, whatever it is called and wherever it is moved to on its disk.
struct FileIdentity: Hashable, Sendable {
    var device: Int32
    var number: UInt64

    /// That of something that isn't there yet.
    static let unknown = FileIdentity(device: 0, number: 0)
}

/// A moment as a disk keeps it.
struct FileTime: Equatable, Sendable {
    var seconds: Int
    var nanoseconds: Int
}

/// What is at a place.
struct FileFacts: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case file, folder
        /// A folder macOS shows as one file, such as an app.
        case package
        /// A symbolic link. It is never followed.
        case link
        /// A pipe, a socket or a device.
        case other
    }

    var kind: Kind
    /// As it is written on disk.
    var name: String
    var identity: FileIdentity
    var size: Int64
    var modified: Date
    /// Its name or a flag says it is hidden.
    var isHidden = false
    var isLocked = false
    /// Only in iCloud, or in another cloud drive: what is in it isn't on this Mac.
    var isOnlyInCloud = false

    /// Shown and counted as a folder, rather than as a file.
    var isFolder: Bool { kind == .folder }
}

/// A folder that has been opened, and stays the same one whatever becomes of its name.
final class OpenFolder {
    let descriptor: Int32
    let identity: FileIdentity

    /// Takes over the descriptor, and closes it in the end.
    init(descriptor: Int32) throws {
        var facts = stat()
        guard fstat(descriptor, &facts) == 0 else {
            let problem = FileErrors.problem(errno, "the folder")
            close(descriptor)
            throw problem
        }
        self.descriptor = descriptor
        identity = FileIdentity(device: facts.st_dev, number: UInt64(facts.st_ino))
    }

    deinit { close(descriptor) }

    /// Where it is now, without any links.
    var path: String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return "" }
        return text(buffer)
    }

    func path(of name: String) -> String {
        let path = path
        return path.hasSuffix("/") ? path + name : path + "/" + name
    }

    /// Nothing can be put in a locked folder, nor taken out of it.
    var isLocked: Bool {
        var facts = stat()
        return fstat(descriptor, &facts) == 0 && facts.st_flags & FolderDisk.locks != 0
    }

    /// On a disk of this Mac's, rather than over the network.
    var isLocal: Bool {
        var system = statfs()
        return fstatfs(descriptor, &system) == 0 && system.f_flags & UInt32(MNT_LOCAL) != 0
    }
}

/// What went wrong on disk, in words for Claude. `what` is what it happened to, such as a name in quotes.
enum FileErrors {
    static func problem(_ code: Int32, _ what: String) -> FileProblem {
        let message: String
        switch code {
        case ENOENT: message = "\(what) isn't there any more."
        case EEXIST, ENOTEMPTY: message = "there is something else called \(what) already, and nothing is ever overwritten."
        case EPERM, EACCES: message = "macOS doesn't allow that with \(what)."
        case EROFS: message = "the disk \(what) is on can only be read."
        case ENOSPC, EDQUOT: message = "there isn't enough space on the disk for \(what)."
        case EFBIG: message = "\(what) is too large for that disk, which can't hold files as large as that."
        case EXDEV: message = "\(what) would have to go to another disk."
        case EDEADLK: message = onlyInCloud(what, "the cloud")
        case ENAMETOOLONG: message = "\(what) is too long for a name."
        case EINVAL: message = "\(what) can't go there: a folder can't go into itself, and the disk must be able to have the name."
        case EBUSY, ETXTBSY: message = "\(what) is in use."
        case ELOOP, ENOTDIR: message = "\(what) is no longer what it was."
        case EIO, ENXIO, ENODEV, ETIMEDOUT: message = "the disk \(what) is on doesn't answer. It may have been disconnected."
        case EMFILE: message = "\(what) has too many folders inside one another."
        case ECANCELED: message = "it was stopped."
        default: message = "that did not work with \(what) (error \(code))."
        }
        return FileProblem(message, code: code)
    }

    /// `drive`: the cloud drive it is in, by name.
    static func onlyInCloud(_ what: String, _ drive: String) -> String {
        "\(what) is only in \(drive), not on this Mac, and nothing is downloaded just for this."
    }
}

/// Text that C wrote into a buffer.
private func text(_ buffer: [CChar]) -> String {
    buffer.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } ?? "" }
}

/// Finding a chosen folder again: by what it is first, so it may be renamed or moved, and by where it was second.
enum FolderFinder {
    /// The number a folder has on its disk, and the disk's own number, for finding it again later.
    struct Mark: Equatable, Codable, Sendable {
        var disk: String?
        var number: UInt64?
    }

    static func mark(ofFolderAt path: String) -> Mark {
        var facts = stat()
        guard lstat(path, &facts) == 0 else { return Mark() }
        return Mark(disk: disk(at: path), number: UInt64(facts.st_ino))
    }

    private static func disk(at path: String) -> String? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    /// Where the folder is now, or nil if it can't be found. Asks only for names and numbers: what is in it isn't
    /// looked at, so macOS asks the user nothing. One that went to the Trash gives way to one made again in its place.
    static func path(of mark: Mark, last path: String, home: String) -> String? {
        let found = byNumber(mark, last: path)
        if let found, FolderRules.refusal(forRealPath: found, home: home) == nil { return found }
        // A folder at the same place, such as one made again, or a Mac's Downloads folder on another Mac. On a disk that
        // isn't the Mac's own, it must be the same disk: another memory card can have the same name.
        guard isPlainFolder(path) else { return found }
        let isElsewhere = FolderRules.parts(of: path).first == "Volumes"
        return isElsewhere && mark.disk != nil && disk(at: path) != mark.disk ? found : path
    }

    private static func byNumber(_ mark: Mark, last path: String) -> String? {
        guard let disk = mark.disk, let number = mark.number else { return nil }
        // Its disk: the one it was on, or the same one under another name.
        var above = path
        while above.count > 1, !isThere(above) { above = (above as NSString).deletingLastPathComponent }
        guard let place = [above, NSHomeDirectory()].first(where: { Self.disk(at: $0) == disk })
            ?? (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []).map(\.path)
            .first(where: { Self.disk(at: $0) == disk }) else { return nil }
        var system = statfs()
        guard statfs(place, &system) == 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        if fsgetpath(&buffer, buffer.count, &system.f_fsid, number) > 0 {
            let found = text(buffer)
            if isPlainFolder(found), Self.mark(ofFolderAt: found).number == number { return found }
        }
        // Not known by its number there: the same place on the disk, which may go by another name now.
        let parts = FolderRules.parts(of: path)
        let mounted = withUnsafePointer(to: &system.f_mntonname) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        guard parts.first == "Volumes", parts.count > 2, mounted.hasPrefix("/Volumes/") else { return nil }
        let moved = mounted + "/" + parts.dropFirst(2).joined(separator: "/")
        return isPlainFolder(moved) ? moved : nil
    }

    private static func isThere(_ path: String) -> Bool {
        var facts = stat()
        return lstat(path, &facts) == 0
    }

    /// A folder, reached without any link on the way.
    static func isPlainFolder(_ path: String) -> Bool {
        var facts = stat()
        guard lstat(path, &facts) == 0, facts.st_mode & S_IFMT == S_IFDIR else { return false }
        return realPath(path) == path
    }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}

/// The folders Claude can work in, opened as they are needed.
final class FolderDisk {
    let folders: [WorkFolder]
    let home: String
    let reader: PathReader
    /// Asked as each folder on the way is opened. For the tests: things that change at just that moment.
    var onOpening: ((FilePlace) -> Void)?

    private var tops: [UUID: OpenFolder] = [:]
    /// The folders opened last: one file after another is usually in the same one, and goes to the same one.
    private var latest: [(place: FilePlace, folder: OpenFolder)] = []
    private static let keptOpen = 4

    init(folders: [WorkFolder], home: String) {
        self.folders = folders
        self.home = home
        reader = PathReader(folders: folders, home: home)
    }

    private var clearedOfLeftovers: Set<FileIdentity> = []

    /// Before Wingsuit writes something in a folder: clears away what it left unfinished there long ago. Once is enough.
    func clearLeftovers(in folder: OpenFolder) {
        if clearedOfLeftovers.insert(folder.identity).inserted { Self.clearLeftovers(in: folder) }
    }

    /// Forgets what is open, so it is all looked up afresh.
    func startAfresh() {
        tops = [:]
        latest = []
    }

    /// Folders have other names or places now, or are gone.
    func foldersChanged() {
        latest = []
    }

    private func quoted(_ name: String) -> String { "“\(name)”" }

    /// A folder the user chose. It must still be a plain folder, in a place that can be chosen.
    func top(_ id: UUID) throws -> OpenFolder {
        if let open = tops[id] { return open }
        guard let folder = folders.first(where: { $0.id == id }) else { throw FileProblem(PathReader.noFolders) }
        // No link anywhere on the way to it.
        let descriptor = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { throw Self.cantOpen(folder.label, errno) }
        let opened = try OpenFolder(descriptor: descriptor)
        guard FolderRules.refusal(forRealPath: opened.path, home: home) == nil else {
            throw FileProblem("“\(folder.label)” is no longer in a place you can work in.", code: ENOENT)
        }
        tops[id] = opened
        return opened
    }

    static func cantOpen(_ label: String, _ code: Int32) -> FileProblem {
        switch code {
        case EPERM, EACCES:
            return FileProblem("macOS doesn't let Wingsuit into “\(label)”. The user can allow it in System Settings › Privacy & Security › "
                               + "Files & Folders. Tell them, then end your turn.", code: code)
        case ENOENT, ENOTDIR, ELOOP:
            return FileProblem("The folder “\(label)” can't be found right now. It may have been deleted, or its disk isn't connected.",
                               code: ENOENT)
        default:
            return FileProblem("The folder “\(label)” can't be opened right now (error \(code)).")
        }
    }

    /// Opens the folder at a place, one name after another. Never through a link, into a package, or onto another disk.
    func open(_ place: FilePlace) throws -> OpenFolder {
        if let index = latest.firstIndex(where: { $0.place == place }) {
            // Still where it was? Moved out of the chosen folder a moment ago, it is no longer one to work in.
            let known = latest[index].folder
            if known.path == ([try top(place.folder).path] + place.names).joined(separator: "/") { return known }
            latest.remove(at: index)
        }
        var folder = try top(place.folder)
        let device = folder.identity.device
        var here = FilePlace(folder: place.folder)
        for name in place.names {
            here = here.child(name)
            onOpening?(here)
            guard let facts = try Self.facts(of: name, in: folder) else {
                throw missing(here)
            }
            switch facts.kind {
            case .folder: break
            case .package:
                throw FileProblem("\(quoted(name)) is an app or another package. It goes as a whole: what is in it is left alone.")
            case .link: throw FileProblem("\(quoted(name)) is a link to somewhere else, and links aren't followed.")
            case .file, .other: throw FileProblem("\(quoted(name)) is a file, not a folder.")
            }
            if facts.isHidden { throw FileProblem("\(quoted(name)) is hidden, and hidden files and folders are left alone.") }
            if facts.isOnlyInCloud { throw onlyInCloud(quoted(name), here) }
            let next = try Self.inner(name, of: folder)
            guard next.identity == facts.identity else { throw FileErrors.problem(ELOOP, quoted(name)) }
            // Another disk, or a disk image, that shows up in the folder is not in it.
            guard next.identity.device == device else { throw FileProblem("\(quoted(name)) is another disk, not a folder in here.") }
            folder = next
        }
        latest.insert((place, folder), at: 0)
        if latest.count > Self.keptOpen { latest.removeLast() }
        return folder
    }

    /// What is at a place, or nil if nothing is. The top of a chosen folder is a folder.
    func facts(at place: FilePlace) throws -> FileFacts? {
        guard !place.isTop else {
            let folder = try top(place.folder)
            return FileFacts(kind: .folder, name: reader.label(of: place), identity: folder.identity, size: 0, modified: .distantPast,
                             isLocked: folder.isLocked)
        }
        return try Self.facts(of: place.name, in: try open(place.parent))
    }

    func missing(_ place: FilePlace) -> FileProblem {
        FileProblem("there is no \(quoted(place.name)) in \(quoted(reader.text(place.parent))).", code: ENOENT)
    }

    /// What can't be done with something that is only in a cloud drive. `place`: where it is, or a place in the same chosen folder.
    func onlyInCloud(_ what: String, _ place: FilePlace) -> FileProblem {
        let path = folders.first { $0.id == place.folder }?.path ?? ""
        return FileProblem(FileErrors.onlyInCloud(what, FolderRules.cloudDrive(ofPath: path).name), code: EDEADLK)
    }

    /// A place with every name as it is on disk, where Claude has written one only as it looks (`FileNames.plain`). A name
    /// that nothing there looks like stays as it is.
    func asOnDisk(_ place: FilePlace) throws -> FilePlace {
        var here = FilePlace(folder: place.folder)
        for name in place.names {
            let folder = try open(here)
            let isThere = try Self.facts(of: name, in: folder) != nil
            here = here.child(isThere ? name : Self.only(try Self.names(in: folder), like: name) ?? name)
        }
        return here
    }

    /// The names in the folder at a place, hidden ones too.
    func names(at place: FilePlace) throws -> [String] {
        try Self.names(in: try open(place))
    }

    /// The one name among these that looks like `name`. Nil if there is none, or more than one.
    static func only(_ names: [String], like name: String) -> String? {
        let plain = FileNames.plain(name)
        let like = names.filter { !FileNames.isHidden($0) && FileNames.plain($0) == plain }
        return like.count == 1 ? like[0] : nil
    }

    // MARK: Asking beforehand

    /// Whether macOS lets Wingsuit take something out of the folder it is in: to move it, give it another name or put it in
    /// the Trash. Over the network only trying can tell.
    func mayBeTakenAway(_ place: FilePlace) throws -> Bool {
        let folder = try open(place.parent)
        // What <sys/unistd.h> has as _DELETE_OK: all that macOS goes by, also locks and access lists.
        return !folder.isLocal || faccessat(folder.descriptor, place.name, Int32(1 << 12), AT_SYMLINK_NOFOLLOW | AT_EACCESS) == 0
    }

    /// Whether macOS lets Wingsuit put something in the folder at a place.
    func mayBePutInto(_ place: FilePlace) throws -> Bool {
        let folder = try open(place)
        return !folder.isLocal || faccessat(folder.descriptor, ".", W_OK | X_OK, AT_EACCESS) == 0
    }

    /// Whether macOS lets Wingsuit put a folder or a package somewhere else, also in the Trash: it holds the way back up, which
    /// changes. One of the user's own that can only be read is no problem (see `rename`).
    func maySwitchFolders(_ place: FilePlace) throws -> Bool {
        let folder = try open(place.parent)
        if !folder.isLocal || faccessat(folder.descriptor, place.name, W_OK, AT_SYMLINK_NOFOLLOW | AT_EACCESS) == 0 { return true }
        var found = stat()
        return fstatat(folder.descriptor, place.name, &found, AT_SYMLINK_NOFOLLOW) == 0 && Self.isOwnToRead(found)
    }

    // MARK: One name in an open folder

    static func facts(of name: String, in folder: OpenFolder) throws -> FileFacts? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw FileProblem("“\(name)” isn't a name a file can have.")
        }
        var found = stat()
        guard fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw FileErrors.problem(code, "“\(name)”")
        }
        return facts(found, name: Self.nameOnDisk(name, in: folder) ?? name, in: folder)
    }

    static func facts(_ found: stat, name: String, in folder: OpenFolder) -> FileFacts {
        let kind: FileFacts.Kind
        switch found.st_mode & S_IFMT {
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .link
        case S_IFDIR: kind = isPackage(name, in: folder) ? .package : .folder
        default: kind = .other
        }
        return FileFacts(kind: kind, name: name, identity: FileIdentity(device: found.st_dev, number: UInt64(found.st_ino)),
                         size: Int64(found.st_size), modified: date(found.st_mtimespec),
                         isHidden: FileNames.isHidden(name) || found.st_flags & UInt32(UF_HIDDEN) != 0,
                         isLocked: found.st_flags & locks != 0, isOnlyInCloud: isOnlyInCloud(found, name))
    }

    static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
    }

    /// The flags that keep something from being changed. The Finder's “Locked” is the first.
    static let locks = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)

    /// The cloud drive a folder is in, as macOS has it. Nil if it is only on this Mac.
    static func cloudDrive(of path: String) -> CloudDrive? {
        if !FolderRules.isAmongCloudDrives(path) {
            // Desktop and Documents stay where they are, also when iCloud has them.
            let values = try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isUbiquitousItemKey])
            guard values?.isUbiquitousItem == true else { return nil }
        }
        return FolderRules.cloudDrive(ofPath: path)
    }

    /// What is in it isn't on this Mac.
    static func isOnlyInCloud(_ found: stat, _ name: String) -> Bool {
        found.st_flags & UInt32(SF_DATALESS) != 0 || actsAsOnlyInCloud?(name) == true
    }

    /// For the tests: files that count as being only in the cloud, by name. Only macOS itself can make one.
    nonisolated(unsafe) static var actsAsOnlyInCloud: ((String) -> Bool)?

    private static func isPackage(_ name: String, in folder: OpenFolder) -> Bool {
        if FileNames.isPackageByName(name) { return true }
        // Only the disk can tell of a package without a known extension, or with one that belongs to an app on this Mac.
        let url = URL(fileURLWithPath: folder.path(of: name), isDirectory: true)
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }

    /// The name as it is on disk: “invoice.PDF” finds “Invoice.pdf” on the usual kind of disk, and moving it must not rename it.
    private static func nameOnDisk(_ name: String, in folder: OpenFolder) -> String? {
        var wanted = attrlist()
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_NAME)
        // Its length, where the name is, and the name.
        var buffer = [UInt8](repeating: 0, count: 4 + MemoryLayout<attrreference_t>.size + Int(NAME_MAX) * 3 + 1)
        let size = buffer.count
        guard getattrlistat(folder.descriptor, name, &wanted, &buffer, size, UInt(FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes -> String? in
            let place = bytes.loadUnaligned(fromByteOffset: 4, as: attrreference_t.self)
            let start = 4 + Int(place.attr_dataoffset)
            let length = Int(place.attr_length) - 1    // it ends with a zero
            guard length > 0, start >= 0, start + length <= size else { return nil }
            return String(decoding: bytes[start..<(start + length)], as: UTF8.self)
        }
    }

    /// Whether “a.txt” and “A.txt” can be two files in this folder.
    static func tellsCaseApart(_ folder: OpenFolder) -> Bool {
        fpathconf(folder.descriptor, _PC_CASE_SENSITIVE) == 1
    }

    // MARK: Changing things

    /// For the tests: as if on a memory card, which can neither refuse a taken name by itself nor copy without copying.
    nonisolated(unsafe) static var actsAsSimpleDisk = false

    /// Moves or renames something, and never onto something else: should the name be taken, it stays where it is.
    static func move(_ name: String, in folder: OpenFolder, to newName: String, in newFolder: OpenFolder) throws {
        let code = rename(name, from: folder.descriptor, to: newName, in: newFolder, itself: { try facts(of: name, in: folder)?.identity })
        if code != 0 { throw FileErrors.problem(code, code == EEXIST ? "“\(newName)”" : "“\(name)”") }
    }

    /// Takes something out of the Trash again, by its path there, as macOS doesn't let apps open the Trash. Never onto something else.
    static func putBack(_ path: String, to name: String, in folder: OpenFolder) throws {
        let code = rename(path, from: AT_FDCWD, to: name, in: folder, itself: { nil })
        if code != 0 { throw FileErrors.problem(code, "“\(name)”") }
    }

    /// A folder of the user's own that can only be read, by its permissions.
    private static func isOwnToRead(_ found: stat) -> Bool {
        found.st_mode & S_IFMT == S_IFDIR && found.st_mode & S_IWUSR == 0 && found.st_uid == geteuid()
    }

    /// Returns 0, or why it didn't work. `itself`: what is moved, for giving it a name that differs from its own only in case.
    private static func rename(_ name: String, from: Int32, to newName: String, in newFolder: OpenFolder,
                               itself: () throws -> FileIdentity?) -> Int32 {
        var found = stat()
        guard fstatat(from, name, &found, AT_SYMLINK_NOFOLLOW) == 0, isOwnToRead(found) else {
            return renamed(name, from: from, to: newName, in: newFolder, itself: itself)
        }
        // A folder that goes to another one must be one that can be written to. It is made so for just that moment. (Not by
        // opening it, which macOS doesn't allow in the Trash.)
        let mode = found.st_mode & 0o7777
        fchmodat(from, name, mode | S_IWUSR, AT_SYMLINK_NOFOLLOW)
        let code = renamed(name, from: from, to: newName, in: newFolder, itself: itself)
        if code == 0 { fchmodat(newFolder.descriptor, newName, mode, AT_SYMLINK_NOFOLLOW) } else { fchmodat(from, name, mode, AT_SYMLINK_NOFOLLOW) }
        return code
    }

    private static func renamed(_ name: String, from: Int32, to newName: String, in newFolder: OpenFolder,
                                itself: () throws -> FileIdentity?) -> Int32 {
        if !actsAsSimpleDisk {
            if renameatx_np(from, name, newFolder.descriptor, newName, UInt32(RENAME_EXCL)) == 0 { return 0 }
            let code = errno
            guard code == ENOTSUP else { return code }
        }
        // A disk that can't make sure of that itself, such as a memory card: looked at just before.
        do {
            if let there = try facts(of: newName, in: newFolder), there.identity != (try itself()) { return EEXIST }
        } catch {
            return (error as? FileProblem)?.code ?? EINVAL
        }
        return renameat(from, name, newFolder.descriptor, newName) == 0 ? 0 : errno
    }

    static func makeFolder(_ name: String, in folder: OpenFolder) throws {
        guard mkdirat(folder.descriptor, name, 0o777) == 0 else { throw FileErrors.problem(errno, "“\(name)”") }
    }

    /// Takes away a folder that has nothing in it. False if there is something in it, seen or unseen.
    static func removeEmptyFolder(_ name: String, in folder: OpenFolder) throws -> Bool {
        if unlinkat(folder.descriptor, name, AT_REMOVEDIR) == 0 { return true }
        guard errno == ENOTEMPTY || errno == EEXIST else { throw FileErrors.problem(errno, "“\(name)”") }
        return false
    }

    /// Whether something is locked, hidden and so on, as the disk keeps it.
    static func flags(of name: String, in folder: OpenFolder) -> UInt32 {
        var found = stat()
        return fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 ? found.st_flags : 0
    }

    @discardableResult
    static func setFlags(_ flags: UInt32, of name: String, in folder: OpenFolder) -> Bool {
        setAttribute(attrgroup_t(ATTR_CMN_FLAGS), flags, of: name, in: folder)
    }

    /// When something was put in the folder it is in: the Finder's “Date Added”. Nil on a disk that doesn't keep it.
    static func dateAdded(of name: String, in folder: OpenFolder) -> FileTime? {
        var wanted = attrlist()
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_ADDEDTIME)
        // How much there is, and the time, which isn't there if the disk doesn't keep it.
        var buffer = [UInt8](repeating: 0, count: 4 + MemoryLayout<timespec>.size)
        let size = buffer.count
        guard getattrlistat(folder.descriptor, name, &wanted, &buffer, size, UInt(FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes in
            let time = bytes.loadUnaligned(fromByteOffset: 4, as: timespec.self)
            guard bytes.loadUnaligned(as: UInt32.self) >= UInt32(size), time.tv_sec > 0 else { return nil }
            return FileTime(seconds: time.tv_sec, nanoseconds: time.tv_nsec)
        }
    }

    @discardableResult
    static func setDateAdded(_ time: FileTime, of name: String, in folder: OpenFolder) -> Bool {
        setAttribute(attrgroup_t(ATTR_CMN_ADDEDTIME), timespec(tv_sec: time.seconds, tv_nsec: time.nanoseconds), of: name, in: folder)
    }

    private static func setAttribute<Value>(_ attribute: attrgroup_t, _ value: Value, of name: String, in folder: OpenFolder) -> Bool {
        var wanted = attrlist()
        wanted.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attribute
        var value = value
        return withUnsafeMutableBytes(of: &value) { bytes in
            setattrlistat(folder.descriptor, name, &wanted, bytes.baseAddress, bytes.count, UInt32(FSOPT_NOFOLLOW)) == 0
        }
    }

    /// Puts something in the Trash, through `trash`, which returns where it went. What went there must be what was
    /// meant: should something else have taken its place at the last moment, that goes back.
    @discardableResult
    static func moveToTrash(_ name: String, in folder: OpenFolder, _ identity: FileIdentity, trash: (URL) throws -> URL?) throws -> URL? {
        let path = folder.path(of: name)
        let there: URL?
        do {
            // As with any other folder (`rename`), but kept open, as nothing can be changed by its place in the Trash.
            var found = stat()
            let isOwnToRead = fstatat(folder.descriptor, name, &found, AT_SYMLINK_NOFOLLOW) == 0 && Self.isOwnToRead(found)
            let open = isOwnToRead ? try? inner(name, of: folder) : nil
            if let open { fchmod(open.descriptor, found.st_mode & 0o7777 | S_IWUSR) }
            defer { if let open { fchmod(open.descriptor, found.st_mode & 0o7777) } }
            there = try trash(URL(fileURLWithPath: path))
        } catch let problem as FileProblem {
            throw problem
        } catch {
            let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? (error as NSError).code
            throw (error as NSError).code == NSFeatureUnsupportedError
                ? FileProblem("the disk “\(name)” is on has no Trash, and nothing is deleted for good.", code: ENOTSUP)
                : FileErrors.problem(Int32(truncatingIfNeeded: code), "“\(name)”")
        }
        guard let there else { return nil }
        var found = stat()
        if lstat(there.path, &found) == 0, FileIdentity(device: found.st_dev, number: UInt64(found.st_ino)) != identity {
            try? putBack(there.path, to: name, in: folder)
            throw FileErrors.problem(ELOOP, "“\(name)”")
        }
        return there
    }

    // MARK: Looking around

    /// A folder or a package in an open folder. Never through a link.
    static func inner(_ name: String, of folder: OpenFolder) throws -> OpenFolder {
        let descriptor = openat(folder.descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw FileErrors.problem(errno, "“\(name)”") }
        return try OpenFolder(descriptor: descriptor)
    }

    /// The names in an open folder, in no order, without “.” and “..”.
    static func names(in folder: OpenFolder) throws -> [String] {
        // A descriptor of its own, as reading moves on in it.
        let descriptor = openat(folder.descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw FileErrors.problem(errno, "the folder") }
        guard let stream = fdopendir(descriptor) else {
            let code = errno
            close(descriptor)
            throw FileErrors.problem(code, "the folder")
        }
        defer { closedir(stream) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != ".", name != ".." { names.append(name) }
            errno = 0
        }
        if errno != 0 { throw FileErrors.problem(errno, "the folder") }
        return names
    }

    /// Work done with this never makes macOS download a file that is only in iCloud: what would need it fails instead.
    static func withoutDownloading<Answer>(_ work: () throws -> Answer) rethrows -> Answer {
        let before = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                           before >= 0 ? before : IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT)
        }
        return try work()
    }
}
