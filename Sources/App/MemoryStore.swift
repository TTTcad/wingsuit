import Foundation

/// What Wingsuit remembers about the user, kept in memory.json in its Application
/// Support folder, and whether the user lets Claude remember things at all.
///
/// Claude adds to it with its remember and forget tools; the user sees, changes and
/// deletes everything in Settings. Every request carries the list, as long as memory is on.
@MainActor
final class MemoryStore: ObservableObject {
    /// Oldest first.
    @Published private(set) var items: [MemoryItem] = []
    /// "Let Claude remember things about you". Off: Claude gets nothing and can save nothing.
    @Published private(set) var isOn: Bool
    /// Someone asked to see the memory in Settings, which scrolls there once it is open.
    @Published var wantsToBeShown = false
    /// memory.json is there, but couldn't be opened, such as while its permissions are wrong. It is
    /// left as it is, never written over, and tried again before each request and when Settings
    /// shows memory. Meanwhile memory is unavailable: Claude is told it is off, and nothing is saved.
    @Published private(set) var isUnavailable = false
    /// Why copies of earlier memory files are kept next to memory.json, if any are.
    @Published private(set) var keptCopies: Set<KeptCopies.Reason> = []
    /// Tells the user something about memory.json, once: that it couldn't be read, for example.
    /// What comes before it is set waits until it is.
    var onNotice: ((String) -> Void)? {
        didSet { tellWhatWaits() }
    }
    private var untold: [String] = []
    /// The file holds what a later version of Wingsuit wrote: a copy of it is kept before it is
    /// first written over.
    private var copyBeforeSaving: KeptCopies.Reason?

    private var book = MemoryBook()
    let file: URL
    private let defaults: UserDefaults
    static let isOnKey = "remembersThings"
    /// The time used for new and changed items, in whole seconds, the way the file keeps it.
    var now: () -> Date = { Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)) }

    init(file: URL, defaults: UserDefaults) {
        self.file = file
        self.defaults = defaults
        isOn = defaults.object(forKey: Self.isOnKey) as? Bool ?? true
        load()
    }

    /// What Claude is told: the list, or that memory is off, as it is while it can't be opened.
    var forClaude: ConversationNotes.Memory {
        isOn && !isUnavailable ? .on(items.map(MemoryNote.init)) : .off
    }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.isOnKey)
        Log.write("Memory switched \(on ? "on" : "off")")
    }

    // MARK: Claude's tools

    /// Saves something new, or with `id`, changes something already remembered. While the file can't
    /// be opened (`isUnavailable`), nothing is kept: Claude is told memory is off, and its tools say so.
    func remember(_ text: String, replacing id: String?) throws -> MemoryBook.Change {
        var changed = book
        let change: MemoryBook.Change
        if let id, !id.trimmingCharacters(in: .whitespaces).isEmpty {
            change = try changed.update(id: id, text: text, by: .claude, at: now())
        } else {
            change = try changed.add(text, source: .claude, at: now())
        }
        commit(changed, change, by: "Claude")
        return change
    }

    func forget(id: String) throws -> MemoryBook.Change {
        var changed = book
        let change = try changed.remove(id: id)
        commit(changed, change, by: "Claude")
        return change
    }

    // MARK: The user, in Settings

    /// Returns why it could not be added, if it could not.
    @discardableResult
    func add(_ text: String) -> String? {
        reloadIfUnavailable()
        guard !isUnavailable else { return Self.unavailableReason }
        var changed = book
        do {
            let change = try changed.add(text, source: .user, at: now())
            commit(changed, change, by: "the user")
            return nil
        } catch let problem as MemoryBook.Problem {
            return Self.explanation(problem)
        } catch {
            return "That couldn’t be added."
        }
    }

    /// Returns why it could not be changed, if it could not. What the user changes is theirs
    /// from then on, even if Claude saved it.
    @discardableResult
    func edit(id: String, text: String) -> String? {
        guard !isUnavailable else { return Self.unavailableReason }
        var changed = book
        do {
            let change = try changed.update(id: id, text: text, by: .user, at: now())
            commit(changed, change, by: "the user")
            return nil
        } catch let problem as MemoryBook.Problem {
            return Self.explanation(problem)
        } catch {
            return "That couldn’t be changed."
        }
    }

    func delete(id: String) {
        guard !isUnavailable else { return }
        var changed = book
        guard let change = try? changed.remove(id: id) else { return }
        commit(changed, change, by: "the user")
    }

    /// Everything remembered, and the copies kept of earlier memory files, which hold it too. Also
    /// a memory.json that can't be opened: everything goes.
    func forgetEverything() {
        let hadCopies = !keptCopies.isEmpty
        FileKeeping.removeCopies(of: file, what: "memory")
        refreshKeptCopies()
        if hadCopies { Log.write("Memory: the copies of earlier memory files were deleted") }
        guard !book.items.isEmpty || isUnavailable else { return }
        var changed = book
        changed.removeAll()
        let count = book.items.count
        book = changed
        items = book.items
        // A file that couldn't be opened is written over now, with nothing in it.
        let wasUnavailable = isUnavailable
        isUnavailable = false
        copyBeforeSaving = nil
        // Should that fail, it is still there as it was, and still can't be opened.
        if !save(), wasUnavailable { isUnavailable = true }
        Log.write("Memory: the user removed all \(count) items")
    }

    /// Whether Forget Everything has anything to delete: what is remembered, a memory.json that can't be
    /// opened, or a copy of an earlier file.
    var hasAnythingToForget: Bool { !items.isEmpty || isUnavailable || !keptCopies.isEmpty }

    /// Why nothing can be added or changed while memory.json can't be opened.
    static let unavailableReason = "Wingsuit can’t open your memory file right now, so nothing can be added or changed."

    static func explanation(_ problem: MemoryBook.Problem) -> String {
        switch problem {
        case .empty: return "Write something first."
        case .tooLong: return "That’s too long. Keep it under \(MemoryBook.maximumLength) characters."
        case .full: return "Memory is full. Delete something first."
        case .unknownID: return "That has already been deleted."
        }
    }

    // MARK: Keeping it

    private func commit(_ changed: MemoryBook, _ change: MemoryBook.Change, by whom: String) {
        // Never in place of a file that couldn't be opened; Claude is told memory is off meanwhile.
        guard !isUnavailable else { return }
        let what: String
        switch change {
        case .alreadyThere:
            return
        case .added(let item, let dropped):
            what = "added an item (\(item.text.count) characters)" + (dropped.isEmpty ? "" : ", letting \(dropped.count) old one go")
        case .updated(let item):
            what = "changed an item (\(item.text.count) characters)"
        case .removed:
            what = "removed an item"
        }
        book = changed
        items = book.items
        save()
        Log.write("Memory: \(whom) \(what); \(items.count) in all")
    }

    /// memory.json can't be opened: tries again. Before each request, and when Settings shows memory.
    func reloadIfUnavailable() {
        guard isUnavailable else { return }
        load()
    }

    private func load() {
        defer { refreshKeptCopies() }
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else {
            isUnavailable = false
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            // Perhaps for now, such as while its permissions are wrong: left as it is, not set aside,
            // so it reads again once they are put right.
            if !isUnavailable {
                Log.write("Memory: memory.json could not be opened (error \((error as NSError).code)); it is left as it is and tried again later")
                tell(Self.unavailableNotice)
            }
            isUnavailable = true
            return
        }
        do {
            let (read, repaired) = try MemoryBook.decoded(from: data, now: now())
            isUnavailable = false
            book = read
            items = read.items
            let version = StoredVersion.read(from: data)
            if StoredVersion.isNewer(version, than: MemoryBook.writtenVersion) {
                // A later version may have written more than this one knows of: a copy of it is kept
                // before this one writes over it.
                copyBeforeSaving = .newerVersion
                Log.write("Memory: memory.json is from a later version (\(version ?? 0)); a copy is kept before it is changed")
            }
            if repaired {
                // Put right at once, once a copy of the file as it was is kept, with what couldn't be used.
                copyBeforeSaving = copyBeforeSaving ?? .unreadable
                Log.write("Memory: some of memory.json could not be read; a copy of it is kept, and the rest is used")
                if save() { tell(Self.partlyReadNotice) }
            }
        } catch {
            // Nothing in it can be used. It is set aside, not written over, and memory starts empty.
            guard FileKeeping.keepCopy(of: file, reason: .unreadable, move: true, what: "memory") != nil else {
                // It can't even be set aside: left as it is, as one that can't be opened is.
                if !isUnavailable {
                    Log.write("Memory: memory.json could not be read nor set aside; it is left as it is")
                    tell(Self.unavailableNotice)
                }
                isUnavailable = true
                return
            }
            isUnavailable = false
            book = MemoryBook()
            items = []
            Log.write("Memory: memory.json could not be read, so memory starts empty; the file was kept as a backup")
            tell(Self.setAsideNotice)
        }
    }

    // MARK: Telling the user

    /// The line in the chat, once, when memory.json can't be opened. Clicking it shows Memory in
    /// Settings, which says more.
    static let unavailableNotice = "Your memory file can’t be opened right now, so memory is off for now"
    static let setAsideNotice = "Your memory file couldn’t be read, so memory starts empty. A copy was kept"
    static let partlyReadNotice = "Part of your memory file couldn’t be read. A copy was kept"

    private func tell(_ notice: String) {
        untold.append(notice)
        tellWhatWaits()
    }

    private func tellWhatWaits() {
        guard let onNotice, !untold.isEmpty else { return }
        let notices = untold
        untold = []
        notices.forEach(onNotice)
    }

    private func refreshKeptCopies() {
        let reasons = Set(FileKeeping.copies(of: file).map(\.reason))
        if reasons != keptCopies { keptCopies = reasons }
    }

    // MARK: For snapshots

    /// As if memory.json couldn't be opened, or copies of earlier files were kept. Nothing on disk changes.
    func setFileStateForPreview(unavailable: Bool, copies: Set<KeptCopies.Reason>) {
        isUnavailable = unavailable
        keptCopies = copies
        items = unavailable ? [] : book.items
    }

    /// Writes the file. Returns false if it couldn't, or mustn't: never over what isn't kept elsewhere.
    @discardableResult
    private func save() -> Bool {
        guard !isUnavailable else { return false }
        if let reason = copyBeforeSaving, FileManager.default.fileExists(atPath: file.path) {
            guard FileKeeping.keepCopy(of: file, reason: reason, move: false, what: "memory") != nil else { return false }
            refreshKeptCopies()
        }
        copyBeforeSaving = nil
        do {
            let data = try book.encoded()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            // What is remembered about the user is for the user's eyes only.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            Log.write("Memory: could not be saved (error \((error as NSError).code))")
            return false
        }
    }
}
