import Foundation

extension AppPaths {
    /// The request history. The self-test keeps it in its own folder, like everything else.
    static var historyFile: URL { supportDirectory.appendingPathComponent("history.json") }
}

/// The requests the user made and what Wingsuit did for each, kept in a file in
/// Application Support. It also follows the request in progress, and adds it once it ends.
@MainActor
final class RequestHistory: ObservableObject {
    static let key = "keepsHistory"

    /// Newest first.
    @Published private(set) var entries: [HistoryEntry] = []
    /// "Keep a history of my requests", in Settings. On at first.
    @Published private(set) var isOn: Bool
    /// Copies of earlier history files are kept next to it: one that couldn't be read, or one a later
    /// version wrote (see `KeptCopies`). Clear History deletes them too. Known once the file is read.
    @Published private(set) var hasKeptCopies = false

    private var log = HistoryLog() {
        didSet { if log != oldValue { entries = log.entries } }
    }
    private let defaults: UserDefaults
    /// Where the file is, asked only when it is needed. Nil keeps everything in memory.
    private let file: () -> URL?
    /// What is in the file has been read, or there is no file. Until then nothing is written to
    /// it: a file that can't be opened for now is never written over.
    private var isLoaded = false
    private var saidFileIsUnreadable = false
    /// The file holds more than what was read from it: requests that couldn't be read, or what a
    /// later version wrote. A copy of it is kept before it is first written over.
    private var copyBeforeSaving: KeptCopies.Reason?

    /// The request in progress, while it is to be kept.
    private var draft: HistoryDraft?
    /// The model the request in progress went to: as it was named when it was sent, and as
    /// Claude Code then reported it. Not whichever is chosen by the time it ends.
    private var draftModel = ""
    /// The draft adds to an entry that is kept already: the next step of a task in "Show me how".
    private var draftContinues = false
    /// The entry of the last request in the user's words, which its next steps go on.
    private var lastEntryID: UUID?
    /// Actions of the requests kept last that had not reported back when those ended: where their lines are.
    private var unreported: [(entry: UUID, lines: [String: Int])] = []
    /// The words of the request in progress, or the last one, whether it is kept or not.
    private(set) var currentText = ""

    /// What each of the user's rows in the chat was sent as, for saving one of them.
    private var rows: [UUID: RowFacts] = [:]
    private var rowOrder: [UUID] = []

    private struct RowFacts {
        var mode: AssistMode
        /// Only the words alone can be saved: not with attachments, nor words Wingsuit made up.
        var canBeSaved: Bool
    }

    init(defaults: UserDefaults, file: @escaping () -> URL?) {
        self.defaults = defaults
        self.file = file
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    // MARK: Switching it on and off

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.key)
        if !on {
            draft = nil
            lastEntryID = nil
        }
        Log.write("History switched \(on ? "on" : "off")")
    }

    // MARK: The request in progress

    /// A request in the user's words has been sent, to `model` (its name, such as "Sonnet 5.5").
    /// `spoken`: said rather than typed. `attached`: what kinds of things went with it, and how many;
    /// never what they were. `origin`: where its words came from.
    func requestBegan(_ text: String, mode: AssistMode, model: String, rowID: UUID?, spoken: Bool = false,
                      attached: AttachedKinds = AttachedKinds(), origin: WordsOrigin = .user, date: Date = Date()) {
        currentText = text
        let draft = HistoryDraft(text: text, mode: mode.rawValue, date: date, spoken: spoken, attachments: attached.total,
                                 origin: origin, attached: attached)
        if let rowID { remember(rowID, RowFacts(mode: mode, canBeSaved: draft.entry.canBeSaved)) }
        lastEntryID = nil
        draftContinues = false
        draftModel = model
        self.draft = isOn ? draft : nil
    }

    /// The next step of a task in "Show me how" has been asked for. It goes on the task's entry.
    func followUpBegan(model: String) {
        draft = nil
        draftModel = model
        guard isOn, let lastEntryID else { return }
        loadIfNeeded()
        // Deleted in the meantime: then it stays deleted.
        guard let entry = log.entry(id: lastEntryID) else { return }
        draft = HistoryDraft(continuing: entry)
        draftContinues = true
    }

    /// The user added something to the request in progress. `attached`: what kinds of things went with that, and how many.
    /// Its row in the chat can't be saved as a request: it is only part of one.
    func requestAddedTo(_ text: String, rowID: UUID, attached: AttachedKinds = AttachedKinds()) {
        draft?.added(text, attached: attached)
        remember(rowID, RowFacts(mode: .act, canBeSaved: false))
    }

    /// Claude Code said which model it is using for the request in progress.
    func modelReported(_ model: String) {
        if !model.isEmpty { draftModel = model }
    }

    func actionStarted(id: String, toolName: String, input: JSONValue) {
        draft?.actionStarted(id: id, toolName: toolName, input: input)
    }

    /// `progress`: for a list of actions, how far it got (see `ActionBatch.Progress`).
    func actionEnded(id: String, state: TranscriptItem.ActionState, progress: ActionBatch.Progress? = nil) {
        switch state {
        case .running: return
        case .done: draft?.actionEnded(id: id, state: .done, progress: progress)
        case .failed: draft?.actionEnded(id: id, state: .failed, progress: progress)
        case .stopped: draft?.actionEnded(id: id, state: .notDone, progress: progress)
        }
    }

    /// What was really done, in place of what was set out to be. Before the action's end is noted.
    func actionReworded(id: String, text: String) {
        draft?.actionReworded(id: id, text: text)
    }

    /// A change to files that was under way when the user pressed Stop has come to its end since. The request is kept
    /// by then, and says now how far that got.
    func actionEndedLate(id: String, text: String) {
        guard let unreported = unreported.last(where: { $0.lines[id] != nil }), let index = unreported.lines[id], var entry = log.entry(id: unreported.entry),
              entry.actions.indices.contains(index) else { return }
        let before = entry
        entry.actions[index].text = text
        entry.actions[index].state = .done
        guard entry != before, log.update(entry) else { return }
        save()
    }

    func approvalAnswered(_ answer: ApprovalAnswer) {
        switch answer {
        case .allowed: draft?.approvalAnswered(.allowed)
        case .denied: draft?.approvalAnswered(.denied)
        case .noAnswer: draft?.approvalAnswered(.noAnswer)
        case .cancelled: break
        }
    }

    /// The request ended. Returns the entry as it is kept, if it is. `lists`: how far each list of
    /// actions got, by tool use id, for those whose result never came back, as after Stop.
    @discardableResult
    func requestEnded(_ outcome: RequestOutcome, reply: String, lists: [String: ActionBatch.Progress] = [:]) -> HistoryEntry? {
        guard var draft else { return nil }
        self.draft = nil
        guard isOn else { return nil }
        for (id, progress) in lists { draft.actionEnded(id: id, state: .notDone, progress: progress) }
        loadIfNeeded()
        let entry = draft.finish(outcome: outcome, reply: reply, model: draftModel)
        if draftContinues {
            guard log.update(entry) else { return nil }
        } else {
            log.record(entry)
        }
        lastEntryID = entry.id
        // The next request, or a few, can be over before such a change is.
        if !draft.unreported.isEmpty { unreported = unreported.suffix(9) + [(entry.id, draft.unreported)] }
        save()
        Log.write("Kept a request in the history (\(entry.actions.count) actions, \(log.entries.count) kept)")
        return entry
    }

    // MARK: What was done instantly

    /// A request that is done right away, without Claude: its row in the chat can be saved as any other.
    func instantRequestBegan(rowID: UUID, mode: AssistMode) {
        remember(rowID, RowFacts(mode: mode, canBeSaved: true))
    }

    /// It is done. The request to Claude in progress, or the last one, stays the one its next steps go on.
    func recordInstant(_ text: String, mode: AssistMode, spoken: Bool, reply: String, actions: [HistoryAction], outcome: RequestOutcome, date: Date = Date()) {
        guard isOn else { return }
        loadIfNeeded()
        log.record(HistoryEntry(date: date, text: text, mode: mode.rawValue, outcome: outcome, reply: reply, actions: actions, spoken: spoken, instant: true))
        save()
        Log.write("Kept something done instantly in the history (\(log.entries.count) kept)")
    }

    /// Something that wasn't a request to Claude, such as a task the user taught Wingsuit.
    func add(_ entry: HistoryEntry) {
        guard isOn else { return }
        loadIfNeeded()
        log.record(entry)
        save()
        Log.write("Kept an entry in the history (\(log.entries.count) kept)")
    }

    // MARK: Rows of the chat

    private func remember(_ rowID: UUID, _ facts: RowFacts) {
        rows[rowID] = facts
        rowOrder.append(rowID)
        if rowOrder.count > AppState.maximumItems {
            for old in rowOrder.prefix(rowOrder.count - AppState.maximumItems) { rows[old] = nil }
            rowOrder.removeFirst(rowOrder.count - AppState.maximumItems)
        }
    }

    /// The mode one of the user's rows in the chat was sent in.
    func mode(forRow rowID: UUID) -> AssistMode? {
        rows[rowID]?.mode
    }

    /// Whether one of the user's rows in the chat can be saved as a request: its words were the whole
    /// request. Not if something was attached, nor if Wingsuit made the words up for a button.
    func canSave(row rowID: UUID) -> Bool {
        rows[rowID]?.canBeSaved ?? true
    }

    // MARK: Changing what is kept

    func delete(_ id: UUID) {
        loadIfNeeded()
        guard log.entry(id: id) != nil else { return }
        log.remove(id: id)
        if lastEntryID == id { lastEntryID = nil }
        save()
        Log.write("Deleted a request from the history")
    }

    /// Deletes everything kept, and forgets the request in progress too.
    func clear() {
        loadIfNeeded()
        log.removeAll()
        draft = nil
        lastEntryID = nil
        // Everything goes, also a file that couldn't be opened, and the copies kept of earlier ones.
        isLoaded = true
        copyBeforeSaving = nil
        save()
        if let url = file() { FileKeeping.removeCopies(of: url, what: "history") }
        refreshKeptCopies()
        Log.write("Cleared the history")
    }

    /// Looks again for copies of earlier history files, which may have been deleted in the Finder.
    func refreshKeptCopies() {
        let has = file().map { !FileKeeping.copies(of: $0).isEmpty } ?? false
        if has != hasKeptCopies { hasKeptCopies = has }
    }

    // MARK: The file

    /// Reads the file the first time anything needs what is in it. If it can't be opened, such
    /// as while its permissions are wrong, it is left as it is and tried again next time; what is
    /// kept meanwhile stays in memory, and joins what is in the file once it can be read.
    func loadIfNeeded() {
        guard !isLoaded else { return }
        defer { refreshKeptCopies() }
        guard let url = file(), FileManager.default.fileExists(atPath: url.path) else {
            isLoaded = true
            return
        }
        guard let data = try? Data(contentsOf: url) else {
            if !saidFileIsUnreadable { Log.write("The history file could not be opened; it is left as it is") }
            saidFileIsUnreadable = true
            return
        }
        if let (read, leftOut) = HistoryLog.decodedReporting(from: data) {
            isLoaded = true
            saidFileIsUnreadable = false
            // Requests kept while the file couldn't be opened are newer than any in it.
            log = HistoryLog(entries: log.entries + read.entries)
            // What this version can't read, or doesn't know of, is kept in a copy before it would be lost.
            let version = StoredVersion.read(from: data)
            if StoredVersion.isNewer(version, than: HistoryLog.writtenVersion) {
                copyBeforeSaving = .newerVersion
                Log.write("The history file is from a later version (\(version ?? 0)); a copy is kept before it is changed")
            } else if leftOut > 0 {
                copyBeforeSaving = .unreadable
                Log.write("\(leftOut) requests in the history file could not be read; a copy is kept before it is changed")
            }
            return
        }
        // Damaged: set aside, rather than lost to the next save, and start afresh. Should that fail,
        // it is left as it is, as a file that can't be opened is, and never written over.
        guard FileKeeping.keepCopy(of: url, reason: .unreadable, move: true, what: "history") != nil else {
            if !saidFileIsUnreadable { Log.write("The history file could not be read nor set aside; it is left as it is") }
            saidFileIsUnreadable = true
            return
        }
        isLoaded = true
        saidFileIsUnreadable = false
        Log.write("The history file could not be read; it was set aside and a new one started")
    }

    private func save() {
        // A file that couldn't be opened is not written over: the requests are in memory meanwhile.
        guard isLoaded, let url = file() else { return }
        if let reason = copyBeforeSaving, FileManager.default.fileExists(atPath: url.path) {
            // Nor one that holds more than was read from it, until a copy of it is kept.
            guard FileKeeping.keepCopy(of: url, reason: reason, move: false, what: "history") != nil else { return }
            Log.write("Kept a copy of the history file before changing it")
            refreshKeptCopies()
        }
        copyBeforeSaving = nil
        do {
            if log.entries.isEmpty {
                // Nothing kept means nothing left on disk.
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                return
            }
            try log.encoded().write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.write("The history could not be saved (error \((error as NSError).code))")
        }
    }

    // MARK: For snapshots

    func setEntriesForPreview(_ entries: [HistoryEntry]) {
        isLoaded = true
        copyBeforeSaving = nil
        log = HistoryLog(entries: entries)
    }

    /// As if a copy of an earlier history file were kept. Nothing on disk changes.
    func setKeptCopiesForPreview(_ has: Bool) {
        hasKeptCopies = has
    }
}

/// The saved requests, kept in the app's settings, in the order the user put them in.
@MainActor
final class SavedRequestStore: ObservableObject {
    static let key = "savedRequests"

    @Published private(set) var items: [SavedRequest]

    private var list: SavedRequestList {
        didSet {
            items = list.items
            defaults.set(list.encoded(), forKey: Self.key)
        }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let read = defaults.data(forKey: Self.key).map(SavedRequestList.decoded(from:)) ?? SavedRequestList()
        list = read
        items = read.items
    }

    var isFull: Bool { list.isFull }

    func item(id: UUID) -> SavedRequest? {
        list.item(id: id)
    }

    func existing(text: String, mode: String) -> SavedRequest? {
        list.existing(text: text, mode: mode)
    }

    func add(name: String, text: String, mode: String) -> SavedRequestList.AddResult {
        var changed = list
        let result = changed.add(name: name, text: text, mode: mode)
        if case .added = result {
            list = changed
            Log.write("Saved a request (\(list.items.count) saved)")
        }
        return result
    }

    @discardableResult
    func update(id: UUID, name: String, text: String, mode: String) -> Bool {
        var changed = list
        guard changed.update(id: id, name: name, text: text, mode: mode) else { return false }
        if changed != list { list = changed }
        return true
    }

    func remove(id: UUID) {
        guard list.item(id: id) != nil else { return }
        list.remove(id: id)
        Log.write("Deleted a saved request (\(list.items.count) saved)")
    }

    @discardableResult
    func move(id: UUID, by offset: Int) -> Bool {
        var changed = list
        guard changed.move(id: id, by: offset) else { return false }
        list = changed
        return true
    }

    // MARK: For snapshots

    func setItemsForPreview(_ items: [SavedRequest]) {
        list = SavedRequestList(items: items)
    }
}
