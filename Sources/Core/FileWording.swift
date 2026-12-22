import Foundation

// The words for changes to files: the question before them, the line in the chat afterwards, what the
// history keeps (counts, never names), and what Claude hears.

/// How many of what a list of changes comes to.
struct FileCounts: Equatable {
    struct Group: Equatable {
        var files = 0
        var folders = 0
        var total: Int { files + folders }
        /// The only one there is, by name.
        var name: String?

        mutating func add(isFolder: Bool, name: String) {
            self.name = total == 0 ? name : nil
            if isFolder { folders += 1 } else { files += 1 }
        }
    }

    var moved = Group()
    var renamed = Group()
    /// What it is called now, if only one is renamed.
    var newName: String?
    var copied = Group()
    var trashed = Group()
    /// The folders things go into: how many, how many of them are new, and the name if there is only one.
    var into = 0
    var intoNew = 0
    var intoName: String?
    /// Only copied where they are.
    var copiesInPlace = false
    /// New folders nothing goes into right away.
    var otherNew = 0
    var otherNewName: String?

    var isEmpty: Bool { moved.total + renamed.total + copied.total + trashed.total + into + otherNew == 0 }

    init() {}

    private init(_ parts: [(action: FileStep.Action, place: FilePlace, target: FilePlace?, isFolder: Bool)], label: (FilePlace) -> String) {
        let made = parts.filter { $0.action == .newFolder }.map(\.place)
        var folders: [FilePlace] = []
        var inPlace = true
        for part in parts {
            switch part.action {
            case .move, .copy:
                if part.action == .move { moved.add(isFolder: part.isFolder, name: part.place.name) }
                if part.action == .copy { copied.add(isFolder: part.isFolder, name: part.place.name) }
                guard let folder = part.target?.parent else { break }
                if folder != part.place.parent { inPlace = false }
                if !folders.contains(folder) { folders.append(folder) }
            case .rename:
                renamed.add(isFolder: part.isFolder, name: part.place.name)
                newName = renamed.total == 1 ? part.target?.name : nil
            case .trash: trashed.add(isFolder: part.isFolder, name: part.place.name)
            case .newFolder, .newFile: break
            }
        }
        copiesInPlace = copied.total > 0 && moved.total == 0 && inPlace
        into = copiesInPlace ? 0 : folders.count
        intoNew = folders.filter { made.contains($0) }.count
        if into == 1, let only = folders.first { intoName = only.isTop ? label(only) : only.name }
        // A folder made only to hold another new one isn't worth a word.
        let others = made.filter { new in
            !folders.contains(new) && !(folders + made).contains { $0 != new && $0.folder == new.folder && $0.names.starts(with: new.names) }
        }
        otherNew = others.count
        otherNewName = others.count == 1 ? others[0].name : nil
    }

    init(_ steps: [FileStep], label: (FilePlace) -> String) {
        self.init(steps.map { ($0.action, $0.place, $0.target, $0.isFolder) }, label: label)
    }

    init(_ steps: [DoneStep], label: (FilePlace) -> String) {
        self.init(steps.map { ($0.action, $0.place, $0.target, $0.isFolder) }, label: label)
    }

    /// From the list as Claude sent it, before anything has been looked at: for the status while it works.
    init(_ input: FileChangeInput) {
        var folders: [String] = []
        for change in input.changes {
            for path in change.from {
                let name = FolderRules.parts(of: path).last ?? path
                switch change.action {
                case .move: moved.add(isFolder: false, name: name)
                case .copy: copied.add(isFolder: false, name: name)
                case .rename:
                    renamed.add(isFolder: false, name: name)
                    newName = renamed.total == 1 ? change.to.flatMap { FolderRules.parts(of: $0).last } : nil
                case .trash: trashed.add(isFolder: false, name: name)
                case .newFolder: break
                }
            }
            if change.action == .move || change.action == .copy, let to = change.to {
                var parts = FolderRules.parts(of: to)
                // Its whole new path, rather than the folder it goes into.
                if change.from.count == 1, let old = FolderRules.parts(of: change.from[0]).last, let new = parts.last,
                   FileNames.folded(old) == FileNames.folded(new)
                    || (!FileNames.split(old).extension.isEmpty && FileNames.split(old).extension == FileNames.split(new).extension) {
                    parts.removeLast()
                }
                let folder = parts.joined(separator: "/")
                if !folders.contains(folder) { folders.append(folder) }
            }
            if change.action == .newFolder {
                otherNew += 1
                otherNewName = otherNew == 1 ? change.to.flatMap { FolderRules.parts(of: $0).last } : nil
            }
        }
        into = folders.count
        intoName = into == 1 ? FolderRules.parts(of: folders[0]).last ?? input.folder : nil
        copiesInPlace = copied.total > 0 && moved.total == 0 && into == 0
        // Whether anything goes into them isn't known yet: only worth a word when nothing else happens.
        if moved.total + copied.total > 0 { otherNew = 0 }
    }
}

enum FileWording {
    /// “1 file”, “34 files”.
    static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted(.number.locale(Locale(identifier: "en_US")))) \(noun)\(number == 1 ? "" : "s")"
    }

    /// The form of the sentence: what is to be done, what is being done, or what was done.
    enum Form { case todo, doing, done }

    /// “Move 34 files into 5 folders (3 new) and put 3 in the Trash”. `names`: whether a single file or folder goes by
    /// its name, as the user sees it; the history has only counts.
    static func sentence(_ counts: FileCounts, _ form: Form, names: Bool = true) -> String {
        func verb(_ todo: String, _ doing: String, _ done: String) -> String {
            switch form {
            case .todo: return todo
            case .doing: return doing
            case .done: return done
            }
        }
        /// What was named last, so “3 files” right after “34 files” is only “3”.
        var noun = ""
        func things(_ group: FileCounts.Group) -> String {
            if names, group.total == 1, let name = group.name { return quoted(name) }
            let own = group.folders == 0 ? "file" : group.files == 0 ? "folder" : "item"
            defer { noun = own }
            return own == noun ? "\(group.total)" : count(group.total, own)
        }
        var into = ""
        if counts.into > 0 {
            if names, let name = counts.intoName {
                into = counts.intoNew > 0 ? " into the new folder \(quoted(name))" : " into \(quoted(name))"
            } else {
                into = " into " + count(counts.into, counts.intoNew == counts.into ? "new folder" : "folder")
                if counts.intoNew > 0, counts.intoNew < counts.into { into += " (\(counts.intoNew) new)" }
            }
        }

        var clauses: [String] = []
        if counts.moved.total > 0 {
            clauses.append(verb("move", "moving", "moved") + " " + things(counts.moved) + (counts.copied.total == 0 ? into : ""))
        }
        if counts.copied.total > 0 {
            clauses.append(counts.copiesInPlace
                           ? verb("make a copy of", "making a copy of", "made a copy of") + " " + things(counts.copied)
                           : verb("copy", "copying", "copied") + " " + things(counts.copied) + into)
        }
        if counts.renamed.total > 0 {
            var clause = verb("rename", "renaming", "renamed") + " " + things(counts.renamed)
            if names, counts.renamed.total == 1, let newName = counts.newName { clause += " to \(quoted(newName))" }
            clauses.append(clause)
        }
        if counts.otherNew > 0 {
            let folder = names && counts.otherNewName != nil ? "the folder \(quoted(counts.otherNewName ?? ""))" : count(counts.otherNew, "new folder")
            clauses.append(verb("make", "making", "made") + " " + folder)
        }
        if counts.trashed.total > 0 {
            clauses.append(verb("put", "putting", "put") + " " + things(counts.trashed) + " in the Trash")
        }
        guard let last = clauses.popLast() else { return verb("Change nothing", "Changing nothing", "Changed nothing") }
        let whole = clauses.isEmpty ? last : clauses.joined(separator: ", ") + " and " + last
        return whole.prefix(1).uppercased() + whole.dropFirst()
    }

    /// A name in quotes, on one line and not too long, with nothing in it that can't be seen.
    static func quoted(_ name: String, limit: Int = 60) -> String {
        "“\(shown(name, limit: limit))”"
    }

    /// A name as people see it: on disk a “/” in a name is a “:”.
    static func shown(_ name: String, limit: Int = 200) -> String {
        let seen = String(name.unicodeScalars.map { FileNames.isUnseen($0) ? "�" : Character($0) }).replacingOccurrences(of: ":", with: "/")
        guard seen.count > limit else { return seen }
        // The end of a name says what kind of file it is.
        return "\(seen.prefix(limit - 13))…\(seen.suffix(12))"
    }

    /// After the question about a change that other people will see too: in a folder they have as well, or to something in it.
    static let sharedRemark = ", in a folder you share with other people"
    static let sharedItemRemark = " (you share it with other people)"
    static let sharedItemsRemark = " (you share some of it with other people)"
    /// There is too much in what goes to the Trash, or to another folder, to look at all of it before asking.
    static let maybeSharedRemark = " (you may share some of it with other people)"

    /// How far a list is that takes its time: “Moving files (120 of 300)…”.
    static func progress(_ steps: [FileStep], _ index: Int) -> String {
        let actions = steps.map(\.action).filter { $0 != .newFolder }
        let verb = actions.allSatisfy { $0 == .move } ? "Moving" : actions.allSatisfy { $0 == .copy } ? "Copying" : "Changing"
        return "\(verb) files (\(index) of \(steps.count))…"
    }

    /// How far a single large copy is: “Copying “Lake.mov” (12.0 GB of 60.0 GB)…”.
    static func progress(copying name: String, _ done: Int64, of total: Int64) -> String {
        "Copying \(quoted(name, limit: 40)) (\(TextClipping.size(Int(min(done, total)))) of \(TextClipping.size(Int(total))))…"
    }

    /// For the user, when part of a copy couldn't be cleared away.
    static func leftoverNote(_ folder: String) -> String {
        "Part of a copy that didn’t come to its end couldn’t be cleared away. It’s hidden in \(quoted(folder)): press ⇧⌘. in the Finder to see it. Its name starts with “\(FolderDisk.unfinishedPrefix)”."
    }

    // MARK: In the chat

    /// The line about changes that were made, without names it could do without.
    static func line(_ run: FileRun, label: (FilePlace) -> String) -> String {
        let done = sentence(FileCounts(run.done, label: label), .done)
        return run.isWhole ? done : done + ", then stopped"
    }

    /// What the history keeps: never a name.
    static func historyLine(_ counts: FileCounts, _ form: Form = .done) -> String {
        sentence(counts, form, names: false)
    }

    /// Beside a line whose changes were taken back, all of them or some.
    static let undone = "Undone"
    static let partlyUndone = "Partly undone"

    /// What the chat says when not everything could be taken back: why, and what to do about it. `again`: how to try again.
    static func undoNote(_ undone: FileRunner.Undone, again: (after: String, now: String) = ("Then click Undo again.", "Click Undo to try again.")) -> String? {
        let mayGoOn = !undone.rest.isEmpty
        if undone.back == 0, !undone.obstacles.isEmpty, undone.obstacles.allSatisfy({ $0 == .changed }) {
            return "This can’t be undone any more: the files were changed or moved since."
        }
        // While something can be done about it, that is what counts. The others may well go back along with it.
        var reasons: [(why: FileRunner.Obstacle, count: Int)] = []
        for obstacle in undone.obstacles where !mayGoOn || obstacle.mayPass {
            if let index = reasons.firstIndex(where: { $0.why == obstacle }) { reasons[index].count += 1 } else { reasons.append((obstacle, 1)) }
        }
        var parts = reasons.map { sentence($0.why, $0.count) }
        if mayGoOn {
            let isUpToTheUser = reasons.contains { $0.why != .denied && $0.why != .failed }
            parts.append(isUpToTheUser ? again.after : again.now)
        } else if undone.foldersKept > 0 {
            parts.append(undone.foldersKept == 1 ? "One new folder stays, as there’s something else in it now."
                         : "\(undone.foldersKept) new folders stay, as there’s something else in them now.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func sentence(_ obstacle: FileRunner.Obstacle, _ count: Int) -> String {
        let isOne = count == 1
        switch obstacle {
        case .folderGone(let name): return "\(quoted(name)) can’t be found right now. If it’s on a disk, connect it."
        case .denied: return "macOS didn’t allow \(isOne ? "one change" : "\(count) changes") to be undone."
        case .locked:
            return isOne ? "One file couldn’t go back, as it or its folder is locked. Unlock it in the Finder, with Get Info."
                : "\(count) files couldn’t go back, as they or their folders are locked. Unlock them in the Finder, with Get Info."
        case .nameTaken:
            return isOne ? "One file couldn’t go back, as something else has its old name now. Move that, or give it another name."
                : "\(count) files couldn’t go back, as other files have their old names now. Move those, or give them other names."
        case .readOnly: return "The disk can only be read right now, so \(isOne ? "one change" : "\(count) changes") couldn’t be undone. Make it writable."
        case .failed: return "Something went wrong with \(isOne ? "one change" : "\(count) changes")."
        case .changed:
            return isOne ? "One change couldn’t be undone, as that file was changed or moved since."
                : "\(count) changes couldn’t be undone, as those files were changed or moved since."
        case .notInTrash:
            return isOne ? "One file couldn’t be brought back, as it’s no longer in the Trash." : "\(count) files couldn’t be brought back, as they’re no longer in the Trash."
        case .originalGone:
            return isOne ? "One copy was kept, as what it was made from isn’t there any more, or was changed since."
                : "\(count) copies were kept, as what they were made from isn’t there any more, or was changed since."
        case .tooMuch:
            return isOne ? "One copied folder was kept, as there’s too much in it to tell whether it was changed since."
                : "\(count) copied folders were kept, as there’s too much in them to tell whether they were changed since."
        case .noTrash: return isOne ? "One copy was kept, as its disk has no Trash." : "\(count) copies were kept, as their disk has no Trash."
        }
    }

    /// Clicked while the change after it is still ending, as it can for a while after Stop.
    static let undoHasToWait = "Claude’s last change to your files is still ending. Try Undo again in a moment."

    // MARK: For Claude

    /// Why nothing is changed or undone right now: another change is still being made, or taken back.
    static func stillEnding(isUndo: Bool) -> String {
        "Not done: an earlier change to files is still \(isUndo ? "being taken back" : "ending, and what it comes to isn't known yet"). Until that is over, nothing else is changed or undone; looking works. "
            + "Try again in a moment. If it goes on, its disk may not be answering: then leave it, and tell the user to connect that again, or to quit Wingsuit and open it again."
    }

    /// The last change was stopped before anything had come of it. `before`: the one that undo_files would take back in its place.
    static func nothingToUndo(before: String) -> String {
        "Nothing was undone: the last change to files was stopped before anything was changed. The one before it was: \(before.prefix(1).lowercased() + before.dropFirst()). Call undo_files again only if the user means that one."
    }

    /// What Claude hears once a list has been carried out, or part of it.
    static func reply(_ run: FileRun, alreadyThere: Int, reader: PathReader) -> String {
        let label = { (place: FilePlace) in reader.label(of: place) }
        var parts: [String] = []
        let did = sentence(FileCounts(run.done, label: label), .done, names: false)
        if run.isWhole {
            parts.append("Done: \(did.prefix(1).lowercased() + did.dropFirst()). The user sees that in the chat, with an Undo button.")
        } else {
            let how = run.wasStopped ? "It was stopped" : "It ended"
            parts.append("\(how) after \(run.done.count) of \(run.total) changes, in the order of the list.")
            if !run.done.isEmpty { parts.append("Done so far: \(did.prefix(1).lowercased() + did.dropFirst()).") }
            if let failed = run.failed {
                parts.append("What did not work: \(reader.text(failed.step.place)): \(failed.problem.message)")
                parts.append("The rest was not tried. List the folder again before you go on, or take back what was done with undo_files.")
            }
        }
        let folders = foldersFilled(run.done)
        if !folders.isEmpty {
            // By name: “Documents” can be the folder the user chose, or a new one in Downloads.
            parts.append("Into: " + folders.prefix(20).map { "“\(reader.text($0.place))”" + ($0.isNew ? " (new)" : "") }.joined(separator: ", ")
                         + (folders.count > 20 ? " and \(folders.count - 20) more" : "") + ".")
        }
        let renamed = run.done.filter { $0.wantedName != nil }
        if !renamed.isEmpty {
            let names = renamed.prefix(20).compactMap { step in step.target.map { "“\(step.wantedName ?? "")” is “\(reader.text($0))”" } }
            parts.append("Names that were taken got a number: \(names.joined(separator: ", "))"
                         + (renamed.count > 20 ? " and \(renamed.count - 20) more" : "") + ".")
        }
        if alreadyThere > 0 { parts.append("\(count(alreadyThere, "thing")) \(alreadyThere == 1 ? "was" : "were") that way already.") }
        let leftOut = run.done.reduce(0) { $0 + $1.leftOut }
        if leftOut > 0 { parts.append("\(count(leftOut, "thing")) in what was copied \(leftOut == 1 ? "is" : "are") not in the copy, as there is nothing in a pipe or a socket.") }
        let hidden = run.done.filter(\.heldOnlyHidden)
        if !hidden.isEmpty {
            parts.append("There were hidden files in \(hidden.prefix(20).map { "“\($0.place.name)”" }.joined(separator: ", ")), which only looked empty. Tell the user: they can still take \(hidden.count == 1 ? "it" : "them") out of the Trash.")
        }
        if let folder = run.leftIn { parts.append("Part of a copy that did not come to its end is still in “\(folder)”, hidden, as it could not be cleared away. The chat tells the user.") }
        return parts.joined(separator: " ")
    }

    /// The folders things went into, by the names they have in the end.
    private static func foldersFilled(_ done: [DoneStep]) -> [(place: FilePlace, isNew: Bool)] {
        var folders: [(place: FilePlace, isNew: Bool)] = []
        var new: Set<FilePlace> = []
        for step in done {
            switch step.action {
            case .newFolder: new.insert(step.place)
            case .trash: folders.removeAll { $0.place.isIn(step.place) }
            case .newFile: break
            case .move, .copy, .rename:
                guard let target = step.target else { break }
                if step.isFolder, step.action != .copy {
                    func moved(_ place: FilePlace) -> FilePlace { place.isIn(step.place) ? place.moved(from: step.place, to: target) : place }
                    folders = folders.map { (moved($0.place), $0.isNew) }
                    new = Set(new.map(moved))
                }
                if step.action != .rename, !folders.contains(where: { $0.place == target.parent }) {
                    folders.append((target.parent, new.contains(target.parent)))
                }
            }
        }
        return folders
    }

    /// What Claude hears after undo_files. `count`: how many changes there were to take back.
    static func undoReply(_ what: String, _ undone: FileRunner.Undone, of count: Int) -> String {
        let what = what.prefix(1).lowercased() + what.dropFirst()
        let note = undoNote(undone, again: ("After that, undo_files can take back the rest.", "undo_files can try again."))
        if undone.left == 0, undone.back > 0 { return ["Taken back: \(what).", note].compactMap { $0 }.joined(separator: " ") }
        let lead = undone.back == 0 ? "Nothing was taken back." : "Only \(undone.back) of \(count) changes were taken back, of what was: \(what)."
        return [lead, note, undone.rest.isEmpty ? "List the folder to see how things are." : nil].compactMap { $0 }.joined(separator: " ")
    }
}

// MARK: - The list under a question

/// Every file a question is about, for its “Show” button: what happens to each, by name.
struct FilePreview: Equatable {
    struct Group: Equatable {
        /// SF Symbol name.
        var symbol: String
        var title: String
        var lines: [String]
        /// The lines are files, and how many there are is worth a word. Not for the text of a new file.
        var areFiles = true
    }

    /// What it is for, in Claude's words.
    var summary: String
    var groups: [Group]

    init(summary: String = "", groups: [Group]) {
        self.summary = summary
        self.groups = groups
    }

    init(_ plan: FilePlan, reader: PathReader) {
        summary = plan.summary
        // With only one chosen folder in it, what is right in there needs no more than its name.
        let several = Set(plan.steps.flatMap { [$0.place.folder] + ($0.target.map { [$0.folder] } ?? []) }).count > 1
        func text(_ place: FilePlace) -> String {
            let names = several || place.isTop ? [reader.label(of: place)] + place.names : place.names
            return names.map { FileWording.shown($0) }.joined(separator: "/")
        }
        var groups: [Group] = []
        func add(_ symbol: String, _ title: String, _ line: String) {
            if let index = groups.firstIndex(where: { $0.title == title }) {
                groups[index].lines.append(line)
            } else {
                groups.append(Group(symbol: symbol, title: title, lines: [line]))
            }
        }
        let new = Set(plan.steps.filter { $0.action == .newFolder }.map(\.place))
        var used: Set<FilePlace> = []
        for step in plan.steps {
            switch step.action {
            case .move, .copy:
                guard let target = step.target else { continue }
                used.insert(target.parent)
                let folder = "“\(text(target.parent))”" + (new.contains(target.parent) ? " (new)" : "")
                let isSame = target.name == step.place.name
                add(step.action == .move ? "arrow.right" : "plus.square.on.square",
                    (step.action == .move ? "Into " : "Copied into ") + folder,
                    text(step.place) + (isSame ? "" : " → \(FileWording.shown(target.name))"))
            case .rename:
                add("pencil", "Renamed", "\(text(step.place)) → \(FileWording.shown(step.target?.name ?? ""))")
            case .trash:
                add("trash", "Into the Trash", text(step.place) + (step.holdsOnlyHidden ? " (has hidden files in it)" : ""))
            case .newFolder, .newFile:
                break
            }
        }
        let others = plan.steps.filter { $0.action == .newFolder && !used.contains($0.place) }
        for step in others { add("folder.badge.plus", others.count == 1 ? "New folder" : "New folders", text(step.place)) }
        self.groups = groups
    }

    var count: Int { groups.reduce(0) { $0 + $1.lines.count } }
}
