import Foundation
import UniformTypeIdentifiers

// Folders Claude can work in directly: which ones the user may choose, what each is called, and how
// the paths Claude gives are read. Nothing here touches the disk; FolderDisk.swift does.

/// Why a folder can't be chosen for Claude to work in.
enum FolderRefusal: Error, Equatable {
    case wholeDisk
    /// The home folder, or a folder that holds it.
    case home
    case library
    case apps
    case system
    case otherAccount
    case hidden
    case trash
    /// An app, or a document made of many files.
    case package
    case notAFolder
    case notFound
    /// It is on the list already.
    case alreadyChosen
    /// It is in a folder on the list, by that folder's name.
    case inside(String)

    /// In words for the user, after “Library” can’t be chosen.
    var reason: String {
        switch self {
        case .wholeDisk: return "That’s a whole disk. Choose a folder on it instead."
        case .home: return "That holds your whole home folder. Choose a folder in it instead, such as Downloads."
        case .library: return "Your apps keep their settings and data in there, so Claude stays out of it."
        case .apps: return "Apps are kept in there, and moving them around could break them."
        case .system: return "It belongs to macOS or an app, so Claude stays out of it."
        case .otherAccount: return "It belongs to another account on this Mac."
        case .hidden: return "It’s hidden, and Claude leaves hidden files and folders alone."
        case .trash: return "It’s in the Trash."
        case .package: return "It’s an app or a document made of many files, not a plain folder."
        case .notAFolder: return "It isn’t a folder."
        case .notFound: return "It can’t be found."
        case .alreadyChosen: return "It’s on the list already."
        case .inside(let name): return "It’s in “\(name)”, which Claude can work in already."
        }
    }

    /// The whole sentence, naming the folder.
    func text(for name: String) -> String {
        switch self {
        case .alreadyChosen: return "“\(name)” is on the list already."
        default: return "“\(name)” can’t be chosen. \(reason)"
        }
    }
}

enum FolderRules {
    /// The folders offered with one click in Settings, by their names in the home folder.
    static let suggestions = ["Downloads", "Desktop", "Documents"]

    static func parts(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    /// Why the folder at `path` can't be chosen, if it can't. `path` and `home` are real paths, with no links
    /// left in them. What isn't known to be the user's own is refused: only folders in the home folder, in
    /// iCloud Drive or another cloud drive, in the shared folder, and on other disks can be chosen.
    static func refusal(forRealPath path: String, home: String) -> FolderRefusal? {
        let parts = parts(of: path)
        let home = Self.parts(of: home)
        guard !parts.isEmpty else { return .wholeDisk }
        if starts(home, with: parts) { return .home }
        if starts(parts, with: home) { return inHome(Array(parts.dropFirst(home.count))) }

        switch parts[0].lowercased() {
        case "users":
            guard parts.count > 1, parts[1].lowercased() == "shared" else { return .otherAccount }
            return hidden(parts)
        case "volumes":
            guard parts.count > 2 else { return .wholeDisk }
            return onOtherDisk(Array(parts.dropFirst(2)))
        default:
            return .system
        }
    }

    /// `parts`: from the home folder down, at least one.
    private static func inHome(_ parts: [String]) -> FolderRefusal? {
        if let refusal = hidden(parts) { return refusal }
        switch parts[0].lowercased() {
        case "library": return isInCloudDrive(parts) ? nil : .library
        case "applications": return .apps
        default: return nil
        }
    }

    /// On a disk under /Volumes: `parts`, at least one, from the disk down. It may hold another macOS, or old home folders.
    private static func onOtherDisk(_ parts: [String]) -> FolderRefusal? {
        if let refusal = hidden(parts) { return refusal }
        switch parts[0].lowercased() {
        case "users":
            // The home folder of an account there.
            guard parts.count > 2 else { return .home }
            return parts[1].lowercased() == "shared" ? nil : inHome(Array(parts.dropFirst(2)))
        case "applications": return .apps
        case "library": return .library
        case "system", "private", "usr", "bin", "sbin", "etc", "var", "tmp", "opt", "cores", "dev", "backups.backupdb": return .system
        default: return nil
        }
    }

    private static func hidden(_ parts: [String]) -> FolderRefusal? {
        if parts.contains(where: { [".trash", ".trashes"].contains($0.lowercased()) }) { return .trash }
        return parts.contains(where: FileNames.isHidden) ? .hidden : nil
    }

    /// iCloud Drive, and the drives of other services such as Dropbox, are kept in Library, though what is in them is the
    /// user's. The folders apps keep beside iCloud Drive are not. `parts`: from the home folder down.
    static func isInCloudDrive(_ parts: [String]) -> Bool {
        guard parts.count > 2, parts[0].lowercased() == "library" else { return false }
        switch parts[1].lowercased() {
        case "mobile documents": return parts[2].lowercased() == iCloudDrive.lowercased()
        case "cloudstorage": return true
        default: return false
        }
    }

    /// The name iCloud Drive has on disk.
    private static let iCloudDrive = "com~apple~CloudDocs"

    /// Whether a folder is where the drives of iCloud and of other services are kept.
    static func isAmongCloudDrives(_ path: String) -> Bool {
        let parts = parts(of: path).map { $0.lowercased() }
        return parts.indices.contains { $0 > 0 && parts[$0 - 1] == "library" && ["mobile documents", "cloudstorage"].contains(parts[$0]) }
    }

    /// The cloud drive a folder is in, given that it is in one. iCloud also has Desktop and Documents, if the user
    /// wants that; the drives of the others are all kept in one place.
    static func cloudDrive(ofPath path: String) -> CloudDrive {
        let parts = parts(of: path)
        guard let index = parts.indices.first(where: { $0 > 0 && parts[$0].lowercased() == "cloudstorage" && parts[$0 - 1].lowercased() == "library" }),
              parts.indices.contains(index + 1) else { return .iCloud }
        return CloudDrive(id: parts[index + 1], name: name(forPath: "/" + parts[...(index + 1)].joined(separator: "/")))
    }

    /// Whether `whole` begins with all of `start`, whatever the case.
    static func starts(_ whole: [String], with start: [String]) -> Bool {
        whole.count >= start.count && zip(whole, start).allSatisfy { FileNames.folded($0) == FileNames.folded($1) }
    }

    // MARK: Names

    /// What a chosen folder is called: its name, or the service's for a cloud drive.
    static func name(forPath path: String) -> String {
        let parts = parts(of: path)
        guard let last = parts.last else { return "Folder" }
        if last == iCloudDrive { return "iCloud Drive" }
        if parts.count > 1, parts[parts.count - 2].lowercased() == "cloudstorage" {
            // “GoogleDrive-sam@example.com”, “OneDrive-Personal”, “Dropbox”.
            let service = last.split(separator: "-").first.map(String.init) ?? last
            return ["GoogleDrive": "Google Drive", "ProtonDrive": "Proton Drive"][service] ?? cleaned(service)
        }
        return cleaned(last)
    }

    /// On one line, and without square brackets or slashes: it goes into a tag for Claude, and starts paths.
    private static func cleaned(_ name: String) -> String {
        let name = String(name.unicodeScalars.filter { !FileNames.isUnseen($0) }.map(Character.init))
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            .replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Folder" : name
    }

    /// A name for each folder that no other has: two called “Invoices” are “Invoices (Work)” and “Invoices (Home)”,
    /// after the folders they are in.
    static func labels(forPaths paths: [String]) -> [String] {
        let names = paths.map(name(forPath:))
        func count(_ name: String, in names: [String]) -> Int { names.filter { FileNames.folded($0) == FileNames.folded(name) }.count }
        let longer = zip(names, paths).map { name, path -> String in
            guard count(name, in: names) > 1 else { return name }
            let above = Array(parts(of: path).dropLast())
            return above.isEmpty ? name : "\(name) (\(Self.name(forPath: "/" + above.joined(separator: "/"))))"
        }
        var taken: [String] = []
        for name in longer {
            var label = name
            var number = 2
            while count(label, in: taken) > 0 || (label != name && count(label, in: longer) > 0) {
                label = "\(name) \(number)"
                number += 1
            }
            taken.append(label)
        }
        return taken
    }

    /// Where a folder is, for people: “~/Documents/Invoices”, “iCloud Drive/Taxes”.
    static func shownPath(_ path: String, home: String) -> String {
        let parts = parts(of: path)
        let homeParts = Self.parts(of: home)
        guard starts(parts, with: homeParts) else { return path }
        let rest = Array(parts.dropFirst(homeParts.count))
        if isInCloudDrive(rest) {
            let drive = name(forPath: "/" + (homeParts + rest.prefix(3)).joined(separator: "/"))
            return ([drive] + rest.dropFirst(3)).joined(separator: "/")
        }
        return (["~"] + rest).joined(separator: "/")
    }
}

/// iCloud, or the drive of another service.
struct CloudDrive: Equatable, Sendable {
    /// What tells it from any other: somebody can have two of the same service.
    var id: String
    /// What people call it: “iCloud”, “Dropbox”.
    var name: String

    static let iCloud = CloudDrive(id: "iCloud", name: "iCloud")
}

// MARK: - File names

/// What names say about files, and which names a file may be given.
enum FileNames {
    /// A name as names are compared, on the usual kind of disk: case and the way accents are written make no difference.
    static func folded(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    /// A name as it looks: every kind of space counts as a space, curly quotes as straight ones, and what can't be seen not
    /// at all, nor do spaces around it. macOS puts a narrow no-break space before the “PM” in the name of a screenshot, and Claude, who has just been
    /// shown that name, writes an ordinary space.
    static func plain(_ name: String) -> String {
        var plain = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where !isUnseen(scalar) {
            switch scalar {
            case "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}", "\u{02BC}", "\u{2032}": plain.append("'")
            case "\u{201C}", "\u{201D}", "\u{201E}", "\u{201F}", "\u{2033}": plain.append("\"")
            case "\u{2010}", "\u{2011}": plain.append("-")    // a hyphen, and one that keeps a line together
            default: plain.append(scalar.properties.generalCategory == .spaceSeparator ? " " : scalar)
            }
        }
        return folded(String(plain).trimmingCharacters(in: .whitespaces))
    }

    /// Control characters, and those that change how the text around them is shown, such as writing it backwards:
    /// with them, a name could pass for another.
    static func isUnseen(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator, .surrogate: return true
        case .format: return scalar.value != 0x200D && scalar.value != 0x200C    // part of emoji and of some scripts
        default: return false
        }
    }

    /// Whether a name alone makes a file hidden: it starts with a dot, or can't be read as a name, such as
    /// the one macOS gives a folder's own icon, or one with a line break in it, which could pass for two files.
    static func isHidden(_ name: String) -> Bool {
        name.hasPrefix(".") || name.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    /// The name and its extension, without the dot: “Report.pdf” is “Report” and “pdf”, “a.tar.gz” is “a” and
    /// “tar.gz”. What follows the last dot is an extension only if it could be one: not in “Mr. Smith” or “Budget v1.2”.
    static func split(_ name: String) -> (base: String, extension: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let end = name[name.index(after: dot)...]
        guard (1...12).contains(end.count), end.contains(where: \.isLetter),
              end.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-!~".contains($0)) }) else { return (name, "") }
        let base = name[..<dot]
        if base.lowercased().hasSuffix(".tar"), base.count > 4 {
            return (String(base.dropLast(4)), "\(base.suffix(3)).\(end)")
        }
        return (String(base), String(end))
    }

    /// The same name with a number, for when it is taken: “Report 2.pdf”. A folder's name has no extension.
    static func numbered(_ name: String, _ number: Int, isFolder: Bool) -> String {
        let (base, end) = isFolder ? (name, "") : split(name)
        let tail = " \(number)" + (end.isEmpty ? "" : ".\(end)")
        var start = base
        while (start + tail).utf8.count > longestName, !start.isEmpty { start.removeLast() }
        return start + tail
    }

    /// In bytes, as the Mac's disks have it.
    static let longestName = 255

    /// A new name as it will be used: without the spaces around it.
    static func tidied(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    /// Why a file can't be given this name, in words for Claude; nil if it can.
    static func problem(withNew name: String) -> String? {
        if name.isEmpty { return "The new name is empty." }
        if name.hasPrefix(".") { return "“\(name)” starts with a dot, which would hide it." }
        if name.contains("/") || name.contains(":") { return "“\(name)” has a / or : in it, which a name can't have." }
        if name.unicodeScalars.contains(where: isUnseen) { return "The new name has characters in it that can't be seen." }
        if name.utf8.count > longestName { return "“\(name.prefix(40))…” is too long for a name." }
        return nil
    }

    /// A new name that lost its extension on the way gets the old one: a file without one no longer opens. Nor does an
    /// invoice called “Invoice Claude.ai”, though “.ai” is an extension too: another one is a choice only if nothing else is
    /// new, as in “notes.md” for “notes.txt”, if it is for the same kind of file, or if the old one said nothing.
    static func keepingExtension(of old: String, in new: String) -> String {
        let (base, end) = split(old)
        let (newBase, newEnd) = split(new)
        guard !end.isEmpty, newEnd.lowercased() != end.lowercased() else { return new }
        if hasKnownExtension(new), !hasKnownExtension(old) || folded(newBase) == folded(base) || areAlike(end, newEnd) { return new }
        return "\(new).\(end)"
    }

    /// Whether files with these two extensions are of the same kind, as “jpg” and “jpeg” are, or are both text.
    static func areAlike(_ one: String, _ other: String) -> Bool {
        let one = one.lowercased(), other = other.lowercased()
        if one == other || [one, other].allSatisfy(AttachmentFiles.textExtensions.contains) { return true }
        guard let type = UTType(filenameExtension: one), !type.isDynamic else { return false }
        return type == UTType(filenameExtension: other)
    }

    /// Whether a single file that is moved to a place where nothing is yet is to be called what that place is, rather than to
    /// go into a new folder of that name: it is called the same up to the extension, or has the same one. A name doesn't
    /// take a known extension from a file: “Claude.ai” is no new name for “Claude.pdf”.
    static func isNewName(_ new: String, for old: String) -> Bool {
        if folded(new) == folded(old) { return true }
        let (base, end) = split(old)
        let (newBase, newEnd) = split(new)
        if !end.isEmpty, newEnd.lowercased() == end.lowercased() { return true }
        return hasKnownExtension(new) && folded(newBase) == folded(base) && (!hasKnownExtension(old) || areAlike(end, newEnd))
    }

    /// What follows the last dot in the name of an app or another package. Without it, most of them are plain folders, with
    /// all that is in them within reach.
    static func packageExtension(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex, dot != name.index(before: name.endIndex) else { return nil }
        return String(name[name.index(after: dot)...])
    }

    /// The new name of a package, which gets its extension if it has none. Nil if it has another: then it would no longer be one.
    static func keepingPackage(of old: String, in new: String) -> String? {
        guard let end = packageExtension(old), packageExtension(new)?.lowercased() != end.lowercased() else { return new }
        return hasKnownExtension(new) || isPackageByName(new) ? nil : "\(new).\(end)"
    }

    /// Whether a name ends the way files of some kind do: “a.pdf”, but not “Q3.final”.
    static func hasKnownExtension(_ name: String) -> Bool {
        let end = split(name).extension.lowercased()
        guard !end.isEmpty else { return false }
        return AttachmentFiles.textExtensions.contains(end) || end.hasPrefix("tar.") || UTType(filenameExtension: end)?.isDynamic == false
    }

    /// Extensions of files that a web browser or another app is still downloading.
    private static let unfinished: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "aria2", "!ut", "filepart"]

    static func isStillDownloading(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return unfinished.contains(name[name.index(after: dot)...].lowercased())
    }

    /// Extensions of folders that macOS shows as one file, also when it doesn't know the app they belong to.
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "prefpane", "component", "vst", "vst3", "saver", "appex", "xpc", "pkg", "mpkg",
        "workflow", "action", "scptd", "rtfd", "pages", "numbers", "key", "photoslibrary", "photolibrary", "aplibrary",
        "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "logicx", "band", "garageband", "playground", "xcodeproj",
        "xcworkspace", "xcassets", "xcarchive", "dsym", "docarchive", "sparsebundle", "download", "oo3", "ooutline", "graffle",
        "omnifocus", "devonthink", "dtbase2", "lrdata", "lrlibrary", "cocatalog", "theater", "scriv", "ulysses",
    ]

    static func isPackageByName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }
}

// MARK: - Places

/// A folder Claude can work in, as things stand now.
struct WorkFolder: Equatable, Identifiable {
    let id: UUID
    /// What Claude and the user call it: the start of every path in it.
    var label: String
    /// Its real path.
    var path: String
}

/// A place in one of the folders Claude can work in: which one, and the names from there down.
/// It can't name anything outside them: there is no way up in it.
struct FilePlace: Hashable {
    var folder: UUID
    var names: [String] = []

    /// The folder the user chose itself.
    var isTop: Bool { names.isEmpty }
    var name: String { names.last ?? "" }
    /// The folder it is in. The top is in itself.
    var parent: FilePlace { FilePlace(folder: folder, names: Array(names.dropLast())) }

    func child(_ name: String) -> FilePlace {
        FilePlace(folder: folder, names: names + [name])
    }

    /// Whether it is in another place, or is that place itself.
    func isIn(_ other: FilePlace) -> Bool {
        folder == other.folder && FolderRules.starts(names, with: other.names)
    }

    /// Where it is once `old`, which it is in, is at `new`.
    func moved(from old: FilePlace, to new: FilePlace) -> FilePlace {
        FilePlace(folder: new.folder, names: new.names + names.dropFirst(old.names.count))
    }
}

/// Something about files that isn't possible or allowed, in words for Claude. It can hold names of files, so it
/// never goes into the log.
struct FileProblem: Error, Equatable {
    var message: String
    /// What the disk said, if it was the disk: ENOENT, say. Nil for a rule of Wingsuit's.
    var code: Int32?
    /// The folder in which part of an unfinished copy, hidden, is still there because it couldn't be cleared away.
    var leftIn: String?

    init(_ message: String, code: Int32? = nil) {
        self.message = message
        self.code = code
    }

    /// Nothing is there, rather than something in the way.
    var isMissing: Bool { code == ENOENT }
    var nameIsTaken: Bool { code == EEXIST }
    /// macOS doesn't let Wingsuit in: the user can change that in System Settings.
    var isDenied: Bool { code == EPERM || code == EACCES }

    /// By itself, as a sentence. A name such as macOS or iCloud starts one as it is.
    var asSentence: String {
        let first = message.prefix { !$0.isWhitespace }
        return first.contains(where: \.isUppercase) ? message : message.prefix(1).uppercased() + message.dropFirst()
    }
}

/// Reads the paths Claude gives. They start with the name of a chosen folder, such as “Downloads/Invoices/a.pdf”,
/// or are full paths into one, such as “~/Downloads/a.pdf”.
struct PathReader {
    let folders: [WorkFolder]
    let home: String
    /// A chosen folder that is in another chosen one goes by its place in that one: so everything has one place only,
    /// however Claude gets to it.
    private let nested: [UUID: FilePlace]

    static let mostNames = 60

    init(folders: [WorkFolder], home: String) {
        self.folders = folders
        self.home = home
        var nested: [UUID: FilePlace] = [:]
        let parts = folders.map { FolderRules.parts(of: $0.path) }
        for (index, folder) in folders.enumerated() {
            let holding = folders.indices.filter { parts[$0].count < parts[index].count && FolderRules.starts(parts[index], with: parts[$0]) }
            guard let outer = holding.min(by: { parts[$0].count < parts[$1].count }) else { continue }
            nested[folder.id] = FilePlace(folder: folders[outer].id, names: Array(parts[index].dropFirst(parts[outer].count)))
        }
        self.nested = nested
    }

    /// Whether a place is one of the folders the user chose, also when that is in another one.
    func isChosen(_ place: FilePlace) -> Bool {
        place.isTop || nested.values.contains { $0.isIn(place) && place.isIn($0) }
    }

    /// The chosen folders that are in other chosen ones, and where in those.
    var chosenWithin: [(label: String, place: FilePlace)] {
        folders.compactMap { folder in nested[folder.id].map { (folder.label, $0) } }
    }

    func label(of place: FilePlace) -> String {
        folders.first { $0.id == place.folder }?.label ?? "?"
    }

    /// The whole path of a place, such as “~/Downloads/Invoices”, which can be read in one way only.
    func fullText(_ place: FilePlace) -> String {
        guard let folder = folders.first(where: { $0.id == place.folder }) else { return text(place) }
        let parts = FolderRules.parts(of: folder.path)
        let homeParts = FolderRules.parts(of: home)
        let isAtHome = FolderRules.starts(parts, with: homeParts)
        return ((isAtHome ? ["~"] + parts.dropFirst(homeParts.count) : [folder.path]) + place.names).joined(separator: "/")
    }

    /// As Claude writes it.
    func text(_ place: FilePlace) -> String {
        ([label(of: place)] + place.names).joined(separator: "/")
    }

    /// The names the user knows the folders by, for a message.
    var listed: String { folders.map { "“\($0.label)”" }.joined(separator: ", ") }

    /// A path from the top of a chosen folder.
    func place(_ text: String) throws -> FilePlace {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.trimmingCharacters(in: .whitespaces).isEmpty else { throw FileProblem("The path is empty.") }
        guard !folders.isEmpty else { throw FileProblem(Self.noFolders) }

        if trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") {
            let whole = trimmed.hasPrefix("~") ? home + trimmed.dropFirst() : trimmed
            let names = try names(in: whole, given: trimmed)
            // The deepest, should one chosen folder be in another.
            let holding = folders.filter { FolderRules.starts(names, with: FolderRules.parts(of: $0.path)) }
                .max { FolderRules.parts(of: $0.path).count < FolderRules.parts(of: $1.path).count }
            guard let folder = holding else { throw outside(trimmed) }
            return try checked(FilePlace(folder: folder.id, names: Array(names.dropFirst(FolderRules.parts(of: folder.path).count))))
        }

        let names = try names(in: trimmed, given: trimmed)
        guard let first = names.first, let folder = folder(called: first) else { throw outside(trimmed) }
        return try checked(FilePlace(folder: folder.id, names: Array(names.dropFirst())))
    }

    /// A path from `base` down, unless it is a full one. `exists`: whether something is called that in `base`.
    /// Claude may start from the top again although it needn't: “Downloads/a.pdf”, from “Downloads”, is that file
    /// unless there is a “Downloads” in there too. But “Documents”, from “Downloads”, can be a new folder in there as well as
    /// the other folder the user chose: taken for the wrong one, the files would end up where nobody looks for them.
    func place(_ text: String, from base: FilePlace?, exists: (FilePlace) -> Bool) throws -> FilePlace {
        guard let base, !text.hasPrefix("/"), text != "~", !text.hasPrefix("~/") else { return try place(text) }
        let names = try names(in: text.trimmingCharacters(in: .newlines), given: text)
        guard let first = names.first else { return base }
        if let named = folder(called: first), !exists(base.child(first)) {
            let place = nested[named.id] ?? FilePlace(folder: named.id)
            if base.isIn(place) { return try self.place(text) }
            let here = fullText(FilePlace(folder: base.folder, names: base.names + names))
            let there = fullText(FilePlace(folder: named.id, names: Array(names.dropFirst())))
            throw FileProblem("there is no “\(first)” in “\(self.text(base))”, but “\(named.label)” is also another folder you can work in. "
                              + "Give the whole path: “\(here)” for a new one in there, or “\(there)” for the other.")
        }
        return try checked(FilePlace(folder: base.folder, names: base.names + names))
    }

    static let noFolders = "The user hasn't chosen any folder for you to work in."

    private func folder(called name: String) -> WorkFolder? {
        if let exact = folders.first(where: { $0.label == name }) { return exact }
        if let same = folders.first(where: { FileNames.folded($0.label) == FileNames.folded(name) }) { return same }
        // Its name on disk, such as “com~apple~CloudDocs”, as long as only one has it.
        let named = folders.filter { FileNames.folded(FolderRules.parts(of: $0.path).last ?? "") == FileNames.folded(name) }
        return named.count == 1 ? named.first : nil
    }

    private func names(in path: String, given: String) throws -> [String] {
        guard !path.contains("\0") else { throw FileProblem("The path has a character in it that no path can have.") }
        let names = FolderRules.parts(of: path)
        // Never worked out: a way up could lead out of the folder.
        if names.contains("..") || names.contains(".") {
            throw FileProblem("“\(given)” has “.” or “..” in it, which isn't allowed. Give the path from the folder down.")
        }
        return names
    }

    private func checked(_ place: FilePlace) throws -> FilePlace {
        guard place.names.count <= Self.mostNames else { throw FileProblem("The path is too long.") }
        if let hidden = place.names.first(where: FileNames.isHidden) {
            throw FileProblem("“\(hidden)” is hidden, and hidden files and folders are left alone.")
        }
        return nested[place.folder].map { FilePlace(folder: $0.folder, names: $0.names + place.names) } ?? place
    }

    private func outside(_ path: String) -> FileProblem {
        FileProblem("“\(path)” isn't in a folder you can work in. Those are: \(listed). Start each path with one of these names.")
    }
}
