import Foundation

// change_files: a list of changes to files, checked as a whole before the first one is made.
//
// The plan is worked out on paper first: each change is looked at as things will be once those before it are
// done. If any isn't right, nothing is done at all, and Claude hears of each. Running it is in FileRun.swift.

/// The list as Claude sent it.
struct FileChangeInput: Equatable {
    enum Action: String, CaseIterable {
        case move, rename, copy, trash
        case newFolder = "new_folder"
    }

    struct Change: Equatable {
        var action: Action
        /// What it is done to. Several go to the same folder, or all to the Trash.
        var from: [String] = []
        var to: String?
    }

    /// The most files and folders one list may change.
    static let most = 300

    /// What the whole of it is for, in Claude's words, for the user.
    var summary: String
    /// Where the paths in it start from, if not from the top.
    var folder: String?
    var changes: [Change]

    /// How many things it changes.
    var count: Int { changes.reduce(0) { $0 + max($1.from.count, 1) } }

    init(summary: String = "", folder: String? = nil, changes: [Change]) {
        self.summary = summary
        self.folder = folder
        self.changes = changes
    }

    /// Reads what Claude sent.
    init(_ input: JSONValue) throws {
        let arguments = ToolArguments(input)
        let list: [JSONValue]
        do {
            summary = Self.summary(try arguments.optionalString("summary") ?? "")
            folder = try arguments.optionalString("folder").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            list = try arguments.array("changes")
        } catch let error as ToolArguments.ArgumentError {
            throw FileProblem(error.description)
        }
        guard !list.isEmpty else { throw FileProblem("\"changes\" is empty. Give at least one change.") }
        changes = try list.enumerated().map { index, item in
            do {
                return try Self.change(ToolArguments(item))
            } catch let problem as FileProblem {
                throw FileProblem("Change \(index + 1): \(problem.message)")
            } catch let error as ToolArguments.ArgumentError {
                throw FileProblem("Change \(index + 1): \(error.description)")
            }
        }
        guard count <= Self.most else {
            throw FileProblem("The list changes \(count) files and folders. Give at most \(Self.most) at a time, and the others in the next call.")
        }
    }

    /// One line, not too long.
    static func summary(_ text: String) -> String {
        let shown = String(text.unicodeScalars.map { FileNames.isUnseen($0) ? " " : Character($0) })
        return ActionDescriber.preview(shown, limit: 120)
    }

    private static func change(_ fields: ToolArguments) throws -> Change {
        let name = try fields.string("do").trimmingCharacters(in: .whitespaces).lowercased()
        guard let action = Action(rawValue: name) else {
            throw FileProblem("“\(ActionDescriber.preview(name, limit: 40))” isn't something that can be done. “do” must be one of "
                              + Action.allCases.map(\.rawValue).joined(separator: ", ") + ".")
        }
        let from = try paths(fields, "from")
        let to = try fields.optionalString("to").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        switch action {
        case .newFolder:
            // Either says which.
            guard let folder = to ?? from.first, from.count <= 1 else { throw FileProblem("say in “to” which folder to make.") }
            return Change(action: action, to: folder)
        case .move, .rename:
            guard !from.isEmpty else { throw FileProblem("say in “from” what to \(action.rawValue).") }
            guard let to else { throw FileProblem(action == .move ? "say in “to” which folder it goes into." : "say in “to” what its new name is.") }
            guard action == .move || from.count == 1 else { throw FileProblem("only one thing at a time can be renamed.") }
            return Change(action: action, from: from, to: to)
        case .copy, .trash:
            guard !from.isEmpty else { throw FileProblem("say in “from” what to \(action == .copy ? "copy" : "put in the Trash").") }
            return Change(action: action, from: from, to: action == .copy ? to : nil)
        }
    }

    /// One path, or a list of them.
    private static func paths(_ fields: ToolArguments, _ key: String) throws -> [String] {
        let value = fields.members[key] ?? .null
        let list: [JSONValue]
        switch value {
        case .null: return []
        case .array(let several): list = several
        case .string(let text) where text.hasPrefix("["):
            // A list written out as text, unless that is what a file is called.
            list = (try? JSONValue.parse(text))?.arrayValue ?? [value]
        default: list = [value]
        }
        return try list.map { item in
            guard let path = try ToolArguments([key: item]).optionalString(key), !path.isEmpty else {
                throw FileProblem("“\(key)” must be a path, or a list of paths.")
            }
            return path
        }
    }
}

/// One change as it will be made: what it is done to, where that is by then, and where it goes.
struct FileStep: Equatable {
    /// `newFile`: a text file made with new_file, which is never part of a list.
    enum Action: Equatable { case move, rename, copy, newFolder, trash, newFile }

    var action: Action
    /// Where it is when its turn comes. For a new folder, where that will be.
    var place: FilePlace
    /// Where it is now, before anything of the list is done. Nil for what the list itself makes.
    var onDisk: FilePlace?
    /// What it is. Nil for a folder that is only made on the way.
    var item: FileFacts?
    /// Where it goes, by the name it gets there. Nil for the Trash and for a new folder.
    var target: FilePlace?
    /// The folder it is in, and the one it goes to, if they are there already: they must still be the same then.
    var folder: FileIdentity?
    var targetFolder: FileIdentity?
    /// The name it was meant to have, when that one is taken.
    var wantedName: String?
    /// For a copy that has to be written out, such as to another disk: how much that is, in bytes.
    var bytes: Int64?
    /// For a folder on its way to the Trash: it has hidden files in it and nothing else, so it looks empty.
    var holdsOnlyHidden = false

    var isFolder: Bool { item?.isFolder ?? (action == .newFolder) }

    /// The same thing is done to the same file. What is in it may have changed: a file can be worked on all the while.
    static func == (left: FileStep, right: FileStep) -> Bool {
        left.action == right.action && left.place == right.place && left.target == right.target && left.wantedName == right.wantedName
            && left.item?.identity == right.item?.identity && left.item?.kind == right.item?.kind
            && left.folder == right.folder && left.targetFolder == right.targetFolder
    }
}

/// A list of changes that can be made as it is.
struct FilePlan: Equatable {
    var summary = ""
    var steps: [FileStep] = []
    /// How many things are where they should be already.
    var alreadyThere = 0
}

/// What isn't right in a list, each in words for Claude.
struct FileProblems: Error, Equatable {
    /// More than these aren't told one by one.
    static let mostTold = 12

    var list: [String]

    var message: String {
        var lines = ["Nothing was changed: \(list.count == 1 ? "one of the changes isn't" : "\(list.count) of the changes aren't") right."]
        lines += list.prefix(Self.mostTold)
        if list.count > Self.mostTold { lines.append("And \(list.count - Self.mostTold) more like these.") }
        lines.append("Send the whole list again with \(list.count == 1 ? "that" : "those") put right or left out.")
        return lines.joined(separator: "\n")
    }
}

/// Works out what a list of changes comes to.
final class FilePlanner {
    private let disk: FolderDisk
    private let reader: PathReader
    /// What must stay where it is, as Wingsuit itself runs from it.
    private let untouchable: Set<FileIdentity>
    /// What macOS says of the disk a folder is on, and of the cloud drive it is in, by its path. The tests have their own.
    private let room: (String) -> DiskRoom
    private let cloudDrive: (String) -> CloudDrive?
    private let isStopped: () -> Bool

    init(disk: FolderDisk, untouchable: Set<FileIdentity> = [], room: @escaping (String) -> DiskRoom = { DiskRoom(at: $0) },
         cloudDrive: @escaping (String) -> CloudDrive? = FolderDisk.cloudDrive(of:), isStopped: @escaping () -> Bool = { false }) {
        self.disk = disk
        reader = disk.reader
        self.untouchable = untouchable
        self.room = room
        self.cloudDrive = cloudDrive
        self.isStopped = isStopped
    }

    // MARK: Things as they will be

    /// A file or folder as it will be when its turn comes.
    private final class Node {
        /// Where it is on disk now, or for a copy, where the original is. Nil for a new folder.
        let onDisk: FilePlace?
        /// What is there. Nil for a new folder.
        let facts: FileFacts?
        /// The list itself makes it, as a copy of that. So it is like the original, and not the original.
        let isCopy: Bool
        let isFolder: Bool
        /// What it is called by then.
        var name: String
        /// What is known of the names in it: what will be there, or that nothing will. The rest is as it is on disk.
        var children: [String: Node?] = [:]
        /// The names in it on disk, once they were needed, and by how they look.
        var namesOnDisk: [String]?
        lazy var namesByLook = Dictionary(grouping: (namesOnDisk ?? []).filter { !FileNames.isHidden($0) }, by: FileNames.plain)
        /// Whether macOS lets Wingsuit change what is in it, once that was asked.
        var canBeChanged: Bool?

        init(onDisk: FilePlace? = nil, facts: FileFacts? = nil, isCopy: Bool = false, name: String, isFolder: Bool) {
            self.onDisk = onDisk
            self.facts = facts
            self.isCopy = isCopy
            self.name = name
            self.isFolder = isFolder
        }

        /// Which one it is, and where. Nil if it isn't there yet.
        var identity: FileIdentity? { isCopy ? nil : facts?.identity }
        var placeNow: FilePlace? { isCopy ? nil : onDisk }

        /// What it is, also when it is the list itself that makes it.
        var item: FileFacts {
            var item = facts ?? FileFacts(kind: isFolder ? .folder : .file, name: name, identity: .unknown, size: 0, modified: .distantPast)
            if isCopy { item.identity = .unknown }
            return item
        }

        /// What a copy of it will be like, with all that will be in it by then.
        func copied(as name: String) -> Node {
            let copy = Node(onDisk: onDisk, facts: facts, isCopy: true, name: name, isFolder: isFolder)
            copy.children = children.mapValues { child in child.map { $0.copied(as: $0.name) } }
            return copy
        }

        /// What is in it by then that isn't in it on disk.
        var added: [Node] { children.values.compactMap { $0 }.filter { $0.onDisk == nil || $0.onDisk?.parent != onDisk } }
    }

    /// Something in a folder: where, with every name as it is written there, and the two themselves.
    private struct Found {
        var place: FilePlace
        var node: Node
        var folder: Node
    }

    private var tops: [UUID: Node] = [:]
    private var tellsCaseApart: Set<UUID> = []

    private func top(_ id: UUID) throws -> Node {
        if let node = tops[id] { return node }
        if FolderDisk.tellsCaseApart(try disk.top(id)) { tellsCaseApart.insert(id) }
        let place = FilePlace(folder: id)
        let node = Node(onDisk: place, facts: try disk.facts(at: place), name: reader.label(of: place), isFolder: true)
        tops[id] = node
        return node
    }

    /// A name as its disk tells names apart.
    private func key(_ name: String, _ place: FilePlace) -> String {
        tellsCaseApart.contains(place.folder) ? name.precomposedStringWithCanonicalMapping : FileNames.folded(name)
    }

    /// What will be called this in a folder, or nil if nothing will. `place`: any place in the same chosen folder.
    private func child(_ name: String, of node: Node, _ place: FilePlace) throws -> Node? {
        let key = key(name, place)
        if let known = node.children[key] { return known }
        guard let onDisk = node.onDisk else { return nil }
        let found = try disk.facts(at: onDisk.child(name)).map {
            Node(onDisk: onDisk.child($0.name), facts: $0, isCopy: node.isCopy, name: $0.name, isFolder: $0.isFolder)
        }
        node.children[key] = .some(found)
        return found
    }

    /// The same for a name as Claude has written it. If nothing is called just that, the one thing that looks the same is meant.
    private func childLike(_ name: String, of node: Node, _ place: FilePlace) throws -> Node? {
        if let child = try child(name, of: node, place) { return child }
        let look = FileNames.plain(name)
        if !namesOnDisk(node).isEmpty { for other in node.namesByLook[look] ?? [] { _ = try child(other, of: node, place) } }
        let like = node.children.values.compactMap { $0 }.filter { FileNames.plain($0.name) == look }
        return like.count == 1 ? like[0] : nil
    }

    /// The names in a folder on disk. None if it can't be looked through, or is only made by the list.
    private func namesOnDisk(_ node: Node) -> [String] {
        if let names = node.namesOnDisk { return names }
        let names = node.onDisk.flatMap { try? disk.names(at: $0) } ?? []
        node.namesOnDisk = names
        return names
    }

    /// Why something can't be gone into, if it can't.
    private func closed(_ node: Node) -> FileProblem? {
        guard node.isFolder else {
            switch node.facts?.kind {
            case .package:
                return FileProblem("“\(node.name)” is an app or another package. It goes as a whole: what is in it is left alone.")
            case .link: return FileProblem("“\(node.name)” is a link to somewhere else, and links aren't followed.")
            default: return FileProblem("“\(node.name)” is a file, not a folder.")
            }
        }
        return node.facts?.isHidden == true ? FileProblem("“\(node.name)” is hidden, and hidden files and folders are left alone.") : nil
    }

    /// Throws if nothing can be put in a folder, or taken out of it: all of the list would come to an end there, half done.
    private func mustBeOpen(_ node: Node) throws {
        if node.facts?.isLocked == true {
            throw FileProblem("the folder “\(node.name)” is locked. The user can unlock it in the Finder, with Get Info.")
        }
        guard let onDisk = node.onDisk, !node.isCopy else { return }
        let canBeChanged = try node.canBeChanged ?? disk.mayBePutInto(onDisk)
        node.canBeChanged = canBeChanged
        if !canBeChanged { throw FileProblem("macOS doesn't let Wingsuit change what is in the folder “\(node.name)”.") }
    }

    /// The folder at a place, gone to name by name as the disk does, or nil if there will be none.
    private func folder(at place: FilePlace) throws -> (node: Node, place: FilePlace)? {
        var node = try top(place.folder)
        var here = FilePlace(folder: place.folder)
        for name in place.names {
            guard let next = try childLike(name, of: node, here) else { return nil }
            if let problem = closed(next) { throw problem }
            node = next
            here = here.child(next.name)
        }
        return (node, here)
    }

    /// What will be at a place below the top, or nil if nothing will.
    private func find(_ place: FilePlace) throws -> Found? {
        guard let (folder, above) = try folder(at: place.parent), let node = try childLike(place.name, of: folder, above) else { return nil }
        return Found(place: above.child(node.name), node: node, folder: folder)
    }

    /// Says which name on the way to a place isn't there.
    private func missing(_ place: FilePlace) -> FileProblem {
        var place = place
        while !place.parent.isTop, !exists(place.parent) { place = place.parent }
        return disk.missing(place)
    }

    private func exists(_ place: FilePlace) -> Bool {
        ((try? find(place)) ?? nil) != nil
    }

    // MARK: The plan

    private var steps: [FileStep] = []
    private var alreadyThere = 0
    private var newFolders = 0
    /// The chosen folders that are in other chosen ones, and where they are by then.
    private var chosen: [(label: String, place: FilePlace)] = []
    /// How much is to be written to each disk, and one of the folders on it.
    private var needs: [Int32: (folder: UUID, bytes: Int64)] = [:]
    private var rooms: [UUID: DiskRoom] = [:]
    private var drives: [UUID: CloudDrive?] = [:]
    /// Looking through folders ends then.
    private var deadline = Date.distantFuture

    /// Checks the list, and says what it comes to. Throws `FileProblems` if anything in it isn't right.
    func plan(_ input: FileChangeInput) throws -> FilePlan {
        tops = [:]
        steps = []
        alreadyThere = 0
        newFolders = 0
        chosen = reader.chosenWithin
        needs = [:]
        rooms = [:]
        drives = [:]
        deadline = Date().addingTimeInterval(FolderDisk.longestLook)
        var problems: [String] = []
        let base: FilePlace?
        do {
            base = try input.folder.map { given in
                let place = try reader.place(given)
                guard let found = try folder(at: place) else { throw missing(place) }
                return found.place
            }
        } catch let problem as FileProblem {
            throw FileProblems(list: ["“folder”: \(problem.message)"])
        }
        for (index, change) in input.changes.enumerated() {
            for path in change.from.isEmpty ? [""] : change.from {
                if isStopped() { throw FileProblems(list: ["It was stopped."]) }
                do {
                    try add(change, path, several: change.from.count > 1, base)
                } catch let problem as FileProblem {
                    let what = change.from.isEmpty ? change.to ?? "" : path
                    problems.append("\(index + 1). \(change.action.rawValue) “\(Self.lastName(what))”: \(problem.message)")
                    // Without its folder, everything else would only fail the same way.
                    if problem.isDenied { throw FileProblems(list: problems) }
                }
            }
        }
        for need in needs.values {
            guard let free = try room(for: need.folder).tooLittle(for: need.bytes) else { continue }
            problems.append("There isn't enough room on the disk “\(reader.label(of: FilePlace(folder: need.folder)))” is on: the copies take "
                            + "\(TextClipping.size(Int(need.bytes))), and \(TextClipping.size(Int(free))) are free.")
        }
        guard problems.isEmpty else { throw FileProblems(list: problems) }
        return FilePlan(summary: input.summary, steps: steps, alreadyThere: alreadyThere)
    }

    private static func lastName(_ path: String) -> String {
        ActionDescriber.preview(FolderRules.parts(of: path).last ?? path, limit: 60)
    }

    private func read(_ path: String, _ base: FilePlace?) throws -> FilePlace {
        try reader.place(path, from: base, exists: exists)
    }

    private func add(_ change: FileChangeInput.Change, _ path: String, several: Bool, _ base: FilePlace?) throws {
        switch change.action {
        case .newFolder:
            let way = try way(downTo: try read(change.to ?? "", base))
            if way.missing.isEmpty { alreadyThere += 1 } else { _ = try makeFolders(way) }
        case .trash:
            let found = try movable(path, base)
            // It would go along, and could no longer be worked in.
            if let inside = chosen.first(where: { $0.place.isIn(found.place) }) {
                throw FileProblem("“\(inside.label)”, which is in it, is a folder the user chose. What is in it can be changed, but it can't go to the Trash as a whole.")
            }
            try maySwitchFolders(found.node)
            steps.append(FileStep(action: .trash, place: found.place, onDisk: found.node.placeNow, item: found.node.item, folder: found.folder.identity,
                                  holdsOnlyHidden: holdsOnlyHidden(found.node, found.place)))
            found.folder.children[key(found.place.name, found.place)] = .some(nil)
        case .rename:
            try rename(path, to: change.to ?? "", base)
        case .move, .copy:
            try transfer(path, to: change.to, copies: change.action == .copy, several: several, base)
        }
    }

    private func existing(_ path: String, _ base: FilePlace?) throws -> Found {
        let place = try read(path, base)
        let itself = FileProblem("this is a folder the user chose. What is in it can be changed, but not the folder itself.")
        if place.isTop { throw itself }
        guard let found = try find(place) else { throw missing(place) }
        if chosen.contains(where: { $0.place.isIn(found.place) && found.place.isIn($0.place) }) { throw itself }
        if found.node.item.isHidden { throw FileProblem("it is hidden, and hidden files and folders are left alone.") }
        if found.node.item.kind == .other { throw FileProblem("it isn't an ordinary file.") }
        if FileNames.isStillDownloading(found.node.name) { throw FileProblem("it is still being downloaded.") }
        return found
    }

    /// Something that may be moved, renamed or put in the Trash.
    private func movable(_ path: String, _ base: FilePlace?) throws -> Found {
        let found = try existing(path, base)
        if found.node.item.isLocked { throw FileProblem("it is locked. The user can unlock it in the Finder, with Get Info.") }
        if untouchable.contains(found.node.item.identity) { throw FileProblem("Wingsuit itself is running from there, so it stays where it is.") }
        try mustBeOpen(found.folder)
        if let onDisk = found.node.onDisk, !found.node.isCopy, try !disk.mayBeTakenAway(onDisk) {
            throw FileProblem("macOS doesn't let Wingsuit move it or give it another name.")
        }
        return found
    }

    /// Throws if macOS wouldn't let a folder or a package go to another folder, or to the Trash.
    private func maySwitchFolders(_ node: Node) throws {
        guard node.isFolder || isPackage(node), !node.isCopy, let onDisk = node.onDisk, try !disk.maySwitchFolders(onDisk) else { return }
        throw FileProblem("macOS doesn't let Wingsuit put it anywhere else, as it can only be read.")
    }

    /// Whether a folder looks empty by then without being so. What the Finder leaves in one doesn't count.
    private func holdsOnlyHidden(_ node: Node, _ place: FilePlace) -> Bool {
        guard node.isFolder, node.added.isEmpty else { return false }
        let names = namesOnDisk(node)
        let isSeen = names.contains { name in
            if FileNames.isHidden(name) { return false }
            if case .some(.none) = node.children[key(name, place)] { return false }    // gone by then
            return true
        }
        return !isSeen && names.contains { FileNames.isHidden($0) && !FolderDisk.finderFiles.contains($0) }
    }

    private func isPackage(_ node: Node) -> Bool {
        !node.isFolder && (node.facts?.kind == .package || (node.facts == nil && FileNames.isPackageByName(node.name)))
    }

    private func rename(_ path: String, to newName: String, _ base: FilePlace?) throws {
        let found = try movable(path, base)
        let old = found.node.name
        var name = newName
        if FileNames.tidied(name).isEmpty { throw FileProblem("The new name is empty.") }
        if name.contains("/") {
            // The whole path is fine, as long as only the name is another.
            let target = try read(name, base)
            guard !target.isTop, try folder(at: target.parent)?.node === found.folder else {
                throw FileProblem("“to” must be just the new name. To put it in another folder, use move.")
            }
            name = target.name
        }
        if !found.node.isFolder, !isPackage(found.node) { name = FileNames.keepingExtension(of: old, in: FileNames.tidied(name)) }
        name = try self.newName(name, for: found.node)
        guard name != old else { alreadyThere += 1; return }
        if let there = try child(name, of: found.folder, found.place), there !== found.node {
            throw FileProblem("there is a “\(there.name)” already, and nothing is ever overwritten. Give it another name.")
        }
        let folder = found.folder.identity
        steps.append(FileStep(action: .rename, place: found.place, onDisk: found.node.placeNow, item: found.node.item, target: found.place.parent.child(name),
                              folder: folder, targetFolder: folder))
        put(found, called: name, into: found.folder, at: found.place.parent)
    }

    private func transfer(_ path: String, to: String?, copies: Bool, several: Bool, _ base: FilePlace?) throws {
        let found = try copies ? existing(path, base) : movable(path, base)
        var name = found.node.name
        var into = found.place.parent
        if let to {
            let target = try read(to, base)
            let there = target.isTop ? try top(target.folder) : try find(target)?.node
            // Written like a folder, it is one.
            let isForAFolder = to.hasSuffix("/")
            if let there, there.isFolder, there !== found.node {
                into = target
            } else if !several, !target.isTop, !isForAFolder, isItsOwn(target.name, found.node) {
                // Its whole new path, name and all.
                name = try newName(target.name, for: found.node)
                into = target.parent
            } else if let there {
                throw there === found.node ? FileProblem("a folder can't go into itself.")
                    : closed(there) ?? FileProblem("“\(there.name)” isn't a folder.")
            } else if isForAFile(target.name), !isForAFolder {
                if FileNames.isPackageByName(target.name) { throw Self.passesForAPackage(target.name) }
                // “Claude.ai” can be a folder for its invoices. Taken for the name of one of them, that would lose its “.pdf”.
                let end = isPackage(found.node) ? FileNames.packageExtension(found.node.name) ?? "" : FileNames.split(found.node.name).extension
                throw FileProblem("“\(target.name)” is what a file could be called, too. For a folder of that name, put a slash at the end: “\(to)/”."
                                  + (several || found.node.isFolder || end.isEmpty ? "" : " As the file's new name, it would have to end in “.\(end)”."))
            } else {
                into = target
            }
        }

        let way = try way(downTo: into)
        if way.nodes.contains(where: { $0 === found.node }) { throw FileProblem("a folder can't go into itself.") }
        let bytes = try mayGo(found, to: into, copies: copies)
        let (target, targetPlace) = try makeFolders(way)
        if target === found.folder, !copies, name == found.node.name { alreadyThere += 1; return }
        try mustBeOpen(target)
        if !copies, target !== found.folder { try maySwitchFolders(found.node) }

        // A taken name gets a number.
        let wanted = name
        var number = 2
        while let there = try child(name, of: target, targetPlace), copies || there !== found.node {
            name = FileNames.numbered(wanted, number, isFolder: found.node.isFolder)
            number += 1
        }
        steps.append(FileStep(action: copies ? .copy : .move, place: found.place, onDisk: found.node.placeNow, item: found.node.item, target: targetPlace.child(name),
                              folder: found.folder.identity, targetFolder: target.identity, wantedName: name == wanted ? nil : wanted, bytes: bytes))
        if copies {
            target.children[key(name, targetPlace)] = found.node.copied(as: name)
        } else {
            put(found, called: name, into: target, at: targetPlace)
        }
    }

    /// From here on, it is there, by that name.
    private func put(_ found: Found, called name: String, into folder: Node, at place: FilePlace) {
        found.folder.children[key(found.place.name, found.place)] = .some(nil)
        folder.children[key(name, place)] = .some(found.node)
        found.node.name = name
        // Chosen folders in it go along.
        for index in chosen.indices where chosen[index].place.isIn(found.place) {
            chosen[index].place = chosen[index].place.moved(from: found.place, to: place.child(name))
        }
    }

    // MARK: Disks and cloud drives

    private func room(for folder: UUID) throws -> DiskRoom {
        if let room = rooms[folder] { return room }
        let room = room(try disk.top(folder).path)
        rooms[folder] = room
        return room
    }

    private func drive(of folder: UUID) throws -> CloudDrive? {
        if let drive = drives[folder] { return drive }
        let drive = cloudDrive(try disk.top(folder).path)
        drives[folder] = .some(drive)
        return drive
    }

    /// Throws if its disk, or a cloud drive, stands in the way. For a copy that has to be written out, returns how much that is.
    private func mayGo(_ found: Found, to: FilePlace, copies: Bool) throws -> Int64? {
        let source = try disk.top(found.place.folder), target = try disk.top(to.folder)
        let isSameDisk = source.identity.device == target.identity.device
        guard copies else {
            guard isSameDisk else {
                throw FileProblem("“\(reader.label(of: to))” is on another disk. Copy it there, then put the original in the Trash.")
            }
            // Out of a cloud drive, macOS would have to fetch what isn't on this Mac.
            if found.place.folder != to.folder, let drive = try drive(of: found.place.folder), try self.drive(of: to.folder) != drive {
                let survey = try survey(found.node, forReading: false)
                if let name = survey.onlyInCloud {
                    throw FileProblem((name == found.node.name ? "it" : "“\(name)” in it") + " is only in \(drive.name), not on this Mac, and moving it out of there would download it.")
                }
                if !survey.isWhole { throw FileProblem("there is too much in it to tell whether all of it is on this Mac, and moving it out of \(drive.name) would download the rest.") }
            }
            return nil
        }

        let survey = try survey(found.node, forReading: true)
        if let name = survey.onlyInCloud { throw disk.onlyInCloud(name == found.node.name ? "it" : "“\(name)” in it", found.place) }
        if let name = survey.closed { throw FileProblem("macOS doesn't let Wingsuit read \(name == found.node.name ? "it" : "“\(name)” in it"), so it can't be copied.") }
        let room = try room(for: to.folder)
        if isSameDisk, room.makesClones, !FolderDisk.actsAsSimpleDisk { return nil }
        if let most = room.largestFile, survey.largest > most {
            throw FileProblem("“\(survey.largestName)” is too large for the disk “\(reader.label(of: to))” is on, which takes files of up to \(TextClipping.size(Int(most))).")
        }
        let need = needs[target.identity.device]
        needs[target.identity.device] = (need?.folder ?? to.folder, (need?.bytes ?? 0) + survey.bytes)
        return survey.bytes
    }

    /// What there is in something by then: on disk, and what the list has put there. What it has taken out still counts.
    private func survey(_ node: Node, forReading: Bool) throws -> FolderSurvey {
        var survey = FolderSurvey()
        func add(_ node: Node, countsItself: Bool) throws {
            if countsItself, let onDisk = node.onDisk, !onDisk.isTop {
                let own = FolderDisk.survey(onDisk.name, in: try disk.open(onDisk.parent), forReading: forReading, until: deadline, isStopped: isStopped)
                survey.bytes += own.bytes
                if own.largest > survey.largest { (survey.largest, survey.largestName) = (own.largest, own.largestName) }
                survey.onlyInCloud = survey.onlyInCloud ?? own.onlyInCloud
                survey.closed = survey.closed ?? own.closed
                survey.isWhole = survey.isWhole && own.isWhole
            }
            for child in node.children.values.compactMap({ $0 }) {
                try add(child, countsItself: child.onDisk == nil || child.onDisk?.parent != node.onDisk)
            }
        }
        try add(node, countsItself: true)
        return survey
    }

    // MARK: Names

    /// Whether the last name of a path is for the thing itself, rather than for a folder it goes into.
    private func isItsOwn(_ name: String, _ node: Node) -> Bool {
        if FileNames.folded(name) == FileNames.folded(node.name) { return true }
        if isPackage(node) {
            guard let end = FileNames.packageExtension(node.name) else { return false }
            return FileNames.packageExtension(name)?.lowercased() == end.lowercased()
        }
        return !node.isFolder && FileNames.isNewName(name, for: node.name)
    }

    private func isForAFile(_ name: String) -> Bool {
        FileNames.hasKnownExtension(name) || FileNames.isPackageByName(name)
    }

    private static func passesForAPackage(_ name: String) -> FileProblem {
        FileProblem("called “\(name)”, it would pass for an app or another package.")
    }

    /// The name something gets, as it will be written. Throws if it can't have it.
    private func newName(_ name: String, for node: Node) throws -> String {
        var name = FileNames.tidied(name)
        if isPackage(node) {
            // Called “Photos Library.zip”, it would be a plain folder, and what is in it within reach.
            guard let kept = FileNames.keepingPackage(of: node.name, in: name) else {
                throw FileProblem("it is an app or another package, and only stays one with “.\(FileNames.packageExtension(node.name) ?? "")” at the end of its name.")
            }
            name = kept
        } else if FileNames.isPackageByName(name), FileNames.packageExtension(name)?.lowercased() != FileNames.packageExtension(node.name)?.lowercased() {
            // (Many a “Report.pages” is a single file, and may well get another name.)
            throw Self.passesForAPackage(name)
        }
        if let problem = FileNames.problem(withNew: name) { throw FileProblem(problem) }
        return name
    }

    // MARK: The way to a folder

    /// The way to a folder something goes into.
    private struct Way {
        /// The folders that are there by then, from the top down, and where the last of them is.
        var nodes: [Node]
        var place: FilePlace
        /// The names of those after it, which are still to be made.
        var missing: [String] = []
    }

    private func way(downTo place: FilePlace) throws -> Way {
        var way = Way(nodes: [try top(place.folder)], place: FilePlace(folder: place.folder))
        for given in place.names {
            if way.missing.isEmpty, let next = try folderCalled(given, in: way.nodes[way.nodes.count - 1], way.place) {
                if let problem = closed(next) { throw problem }
                way.nodes.append(next)
                way.place = way.place.child(next.name)
            } else {
                way.missing.append(try newName(given, for: Node(name: "", isFolder: true)))
            }
        }
        return way
    }

    /// What is in the place of a folder with this name, or nil if one can be made.
    private func folderCalled(_ given: String, in node: Node, _ place: FilePlace) throws -> Node? {
        if let there = try child(given, of: node, place) { return there }
        // Something else than a folder is only in the way if it is called just that, not if it looks the same.
        if let like = try childLike(given, of: node, place), like.isFolder { return like }
        // As it would be called, without the spaces around it.
        return try child(FileNames.tidied(given), of: node, place)
    }

    /// Adds the folders that are missing on the way, and returns the last one.
    private func makeFolders(_ way: Way) throws -> (node: Node, place: FilePlace) {
        var node = way.nodes[way.nodes.count - 1]
        var here = way.place
        if !way.missing.isEmpty { try mustBeOpen(node) }
        for name in way.missing {
            guard newFolders < FileChangeInput.most else { throw FileProblem("that would make more than \(FileChangeInput.most) new folders.") }
            let new = Node(name: name, isFolder: true)
            steps.append(FileStep(action: .newFolder, place: here.child(name), folder: node.identity))
            node.children[key(name, here)] = .some(new)
            node = new
            here = here.child(name)
            newFolders += 1
        }
        return (node, here)
    }
}
