import AppKit

// The folders the user has chosen for Claude to work in, and what working with files needs from the Mac.

/// What working with files needs from the Mac besides the files themselves. The self-test puts in stand-ins: it
/// has a home folder and a Trash of its own, and no panel opens.
struct FileHooks {
    /// The user's home folder, without links in its path.
    var home: String
    /// Puts something in the Trash, and says where it went.
    var trash: @Sendable (URL) throws -> URL?
    /// Asks the user to pick a folder, starting at one. `refusal` says why one can't be picked, which the panel shows.
    var choose: @MainActor (_ start: String?, _ refusal: @escaping @MainActor (URL) -> (name: String, why: FolderRefusal)?,
                            _ done: @escaping @MainActor (URL?) -> Void) -> Void
    /// Opens System Settings where macOS keeps which folders an app may get into.
    var openPrivacySettings: @MainActor () -> Void
    /// Whether something in a cloud drive is shared with other people.
    var isShared: @Sendable (_ path: String) -> Bool = { _ in false }
    /// The cloud drive a folder is in, if it is in one.
    var cloudDrive: @Sendable (_ path: String) -> CloudDrive? = { _ in nil }

    /// Used instead of the real ones while set.
    @MainActor static var override: FileHooks?

    @MainActor static var current: FileHooks {
        if let override { return override }
        if let root = AppPaths.testRoot { return .standIns(in: root) }
        return SafeMode.isOn ? .standIns(in: FileManager.default.temporaryDirectory) : .live
    }

    static let live = FileHooks(
        home: FolderFinder.realPath(NSHomeDirectory()) ?? NSHomeDirectory(),
        trash: { url in
            var there: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &there)
            return there as URL?
        },
        choose: { start, refusal, done in FolderPanel.open(start, refusal, done) },
        openPrivacySettings: { SetupChecker.openPrivacySettings("Privacy_FilesAndFolders") },
        isShared: { path in
            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.ubiquitousItemIsSharedKey]))?.ubiquitousItemIsShared ?? false
        },
        cloudDrive: { FolderDisk.cloudDrive(of: $0) }
    )

    static func standIns(in root: URL) -> FileHooks {
        let root = URL(fileURLWithPath: FolderFinder.realPath(root.path) ?? root.path)
        let trash = root.appendingPathComponent("Trash", isDirectory: true)
        return FileHooks(
            home: root.appendingPathComponent("home").path,
            trash: { url in
                try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                let there = trash.appendingPathComponent("\(UUID().uuidString) \(url.lastPathComponent)")
                try FileManager.default.moveItem(at: url, to: there)
                return there
            },
            choose: { _, _, done in done(nil) },
            openPrivacySettings: {}
        )
    }
}

/// The panel to pick a folder in.
@MainActor
private final class FolderPanel: NSObject, NSOpenSavePanelDelegate {
    private let refusal: @MainActor (URL) -> (name: String, why: FolderRefusal)?

    private init(_ refusal: @escaping @MainActor (URL) -> (name: String, why: FolderRefusal)?) {
        self.refusal = refusal
    }

    /// Over Settings, as a sheet, when it was asked for there; otherwise on its own, in front of the chat. (Settings can be
    /// open behind other windows while the user clicks the button in the chat.)
    static func open(_ start: String?, _ refusal: @escaping @MainActor (URL) -> (name: String, why: FolderRefusal)?,
                     _ done: @escaping @MainActor (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Choose a Folder"
        panel.message = "Claude can then look through this folder and change the files in it. Nothing is deleted for good."
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        let delegate = FolderPanel(refusal)
        panel.delegate = delegate
        // The panel doesn't keep it.
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            withExtendedLifetime(delegate) {}
            done(response == .OK ? panel.url : nil)
        }
        if let window = NSApp.keyWindow as? SettingsWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            // Once the click has been handled. Not on the main queue, where everything else would wait for the panel to close.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    NSApp.activate(ignoringOtherApps: true)
                    let response = panel.runModal()
                    // Back to the app the user was in, before Claude goes on.
                    if !SettingsWindow.isOpen, !HistoryWindow.isOpen { ActiveApp.giveBack() }
                    finish(response)
                }
            }
        }
    }

    /// Asked once the user presses Choose: the panel stays open, and says why, if the folder can't be chosen.
    nonisolated func panel(_ sender: Any, validate url: URL) throws {
        let found = MainActor.assumeIsolated { refusal(url) }
        guard let found else { return }
        throw NSError(domain: "Wingsuit", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "“\(found.name)” can’t be chosen.", NSLocalizedRecoverySuggestionErrorKey: found.why.reason,
        ])
    }
}

/// Does the work with files, away from the main thread and one thing after another. Nothing is ever downloaded for it.
@MainActor
final class FileWorker {
    /// A new one after work was left behind, which may wait for ever for a disk that doesn't answer.
    private var queue = FileWorker.freshQueue()
    private let isQuitting = Locked(false)

    /// How often the main thread is asked whether to stop, in seconds.
    private static let lookInterval = 0.02

    private static func freshQueue() -> DispatchQueue { DispatchQueue(label: "wingsuit.files", qos: .userInitiated) }

    /// Does `work`, which is told whether to stop, and returns what came of it. `stopped` is asked meanwhile.
    /// `leavesOnStop`: once stopped, the work isn't waited for any longer, and there is no answer. Only for work that
    /// changes nothing: what comes next doesn't wait for it either.
    func run<Answer>(stopped: (@MainActor () -> Bool)? = nil, leavesOnStop: Bool = false,
                     _ work: @escaping (_ isStopped: @escaping () -> Bool) -> Answer) async -> Answer? {
        let stop = Locked(false)
        let isQuitting = self.isQuitting
        let isStopped = { stop.withValue { $0 } || isQuitting.withValue { $0 } }
        let queue = self.queue
        return await withCheckedContinuation { (continuation: CheckedContinuation<Answer?, Never>) in
            let waiting = Locked<CheckedContinuation<Answer?, Never>?>(continuation)
            // Returns false if it was answered already.
            let finish = { (answer: Answer?) -> Bool in
                let continuation = waiting.withValue { waiting -> CheckedContinuation<Answer?, Never>? in
                    defer { waiting = nil }
                    return waiting
                }
                continuation?.resume(returning: answer)
                return continuation != nil
            }
            queue.async {
                // Not at all if it was left before it began.
                _ = finish(leavesOnStop && isStopped() ? nil : FolderDisk.withoutDownloading { work(isStopped) })
            }
            guard let stopped else { return }
            Task { @MainActor in
                while waiting.withValue({ $0 != nil }) {
                    if stopped() {
                        stop.withValue { $0 = true }
                        if leavesOnStop, finish(nil), self.queue === queue { self.queue = Self.freshQueue() }
                        return
                    }
                    await snooze(Self.lookInterval)
                }
            }
        }
    }

    /// Wingsuit quits: whatever is under way ends after the file it is at. Waits for that, a moment at most.
    func finishForQuitting(waits: Bool = true) {
        isQuitting.withValue { $0 = true }
        guard waits else { return }
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        _ = done.wait(timeout: .now() + 1)
    }
}

/// The folders the user has chosen for Claude to work in, kept in the settings. None at first.
@MainActor
final class WorkFolders: ObservableObject {
    enum State: Equatable {
        case ready
        /// It was deleted, or its disk isn't connected.
        case missing
        /// macOS doesn't let Wingsuit into it. The user can change that in System Settings.
        case denied
    }

    struct Folder: Identifiable, Equatable {
        let id: UUID
        /// What it is called, by Claude too: no two are called the same.
        var label: String
        /// Where it is, or was last.
        var path: String
        var state: State
    }

    /// As the settings keep a folder: where it was last, and what it takes to find it under another name or in another place.
    private struct Kept: Codable, Equatable {
        var id: UUID
        var path: String
        var mark: FolderFinder.Mark
    }

    static let key = "workFolders"

    @Published private(set) var folders: [Folder] = []
    /// Folders to choose with one click: those in the home folder that aren't on the list yet, by name.
    @Published private(set) var suggestions: [String] = []
    /// Why the last folder couldn't be chosen, in words for the user.
    @Published private(set) var problem: String?
    /// Called when a folder is added, taken off, or goes by another name.
    var onChange: () -> Void = {}

    /// Only the self-test changes any of them.
    var hooks: FileHooks
    private let defaults: UserDefaults
    private var kept: [Kept] {
        didSet {
            guard kept != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(kept), forKey: Self.key)
        }
    }
    private var states: [UUID: State] = [:]
    /// The folders are made up, for a snapshot: they aren't looked for.
    private var isForPreview = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        hooks = .current
        kept = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Lenient<Kept>].self, from: $0) }?.compactMap(\.value) ?? []
        show()
    }

    var isEmpty: Bool { kept.isEmpty }

    /// Those Claude can work in now.
    var forWork: [WorkFolder] {
        folders.filter { $0.state != .missing }.map { WorkFolder(id: $0.id, label: $0.label, path: $0.path) }
    }

    /// For the note Claude gets about them.
    var forClaude: [String] { forWork.map { FolderNotes.entry($0, home: hooks.home) } }

    func shownPath(_ folder: Folder) -> String { FolderRules.shownPath(folder.path, home: hooks.home) }

    private func show() {
        let labels = FolderRules.labels(forPaths: kept.map(\.path))
        let fresh = zip(kept, labels).map { Folder(id: $0.id, label: $1, path: $0.path, state: states[$0.id] ?? .ready) }
        guard fresh != folders else { return }
        folders = fresh
        onChange()
    }

    // MARK: Choosing

    /// Why a folder can't be chosen, if it can't, and what it is called.
    func refusal(for url: URL) -> (name: String, why: FolderRefusal)? {
        let name = FolderRules.name(forPath: url.path)
        guard let path = FolderFinder.realPath(url.path) else { return (name, .notFound) }
        if let why = FolderRules.refusal(forRealPath: path, home: hooks.home) { return (name, why) }
        guard FolderFinder.isPlainFolder(path) else { return (name, .notAFolder) }
        // An app or a photo library, or a folder in one.
        var above = path
        while above.count > 1, above != hooks.home {
            let isPackage = (try? URL(fileURLWithPath: above).resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
            if isPackage || FileNames.isPackageByName((above as NSString).lastPathComponent) { return (name, .package) }
            above = (above as NSString).deletingLastPathComponent
        }
        let parts = FolderRules.parts(of: path)
        for folder in folders where FolderRules.starts(parts, with: FolderRules.parts(of: folder.path)) {
            if folder.path == path || FolderRules.parts(of: folder.path).count == parts.count { return (name, .alreadyChosen) }
            if folder.state != .missing { return (name, .inside(folder.label)) }
        }
        return nil
    }

    /// Adds a folder. False if it can't be chosen; `problem` then says why.
    @discardableResult
    func add(_ url: URL) -> Bool {
        if let refusal = refusal(for: url) {
            problem = refusal.why.text(for: refusal.name)
            Log.write("Folders: one could not be chosen")
            return false
        }
        problem = nil
        guard let path = FolderFinder.realPath(url.path) else { return false }
        let folder = Kept(id: UUID(), path: path, mark: FolderFinder.mark(ofFolderAt: path))
        kept.append(folder)
        show()
        updateSuggestions()
        Log.write("Folders: one added; \(kept.count) in all")
        // macOS may have a question about Downloads, Desktop or Documents. It comes now, as the user chooses the folder,
        // rather than in the middle of a request.
        Task { await tryOpening(only: folder.id) }
        return true
    }

    /// One of the suggestions, by name.
    func addSuggestion(_ name: String) {
        add(URL(fileURLWithPath: hooks.home).appendingPathComponent(name, isDirectory: true))
    }

    /// Lets the user pick a folder. `start`: where the panel opens. `done` gets what it is called, or nil if none was chosen.
    /// `orListed`: one that is on the list already, or in a folder that is, will do as well.
    func choose(startingAt start: String? = nil, orListed: Bool = false, _ done: @escaping @MainActor (String?) -> Void = { _ in }) {
        problem = nil
        hooks.choose(start, { [weak self] url in
            guard let self, let refusal = self.refusal(for: url) else { return nil }
            return orListed && self.listed(url) != nil ? nil : refusal
        }, { [weak self] url in
            guard let self, let url else { return done(nil) }
            guard orListed, let id = self.listed(url) else { return done(self.add(url) ? self.folders.last?.label : nil) }
            Task {
                // It may have been missing until now.
                await self.refresh()
                done(self.folders.first { $0.id == id }?.label)
            }
        })
    }

    /// The folder on the list that this one is, or is in.
    private func listed(_ url: URL) -> UUID? {
        guard let path = FolderFinder.realPath(url.path) else { return nil }
        let parts = FolderRules.parts(of: path)
        return folders.first { folder in
            let listed = FolderRules.parts(of: folder.path)
            return FolderRules.starts(parts, with: listed) && (folder.state != .missing || listed.count == parts.count)
        }?.id
    }

    func remove(_ id: UUID) {
        guard let index = kept.firstIndex(where: { $0.id == id }) else { return }
        problem = nil
        states[id] = nil
        kept.remove(at: index)
        looks[id] = nil
        show()
        updateSuggestions()
        Log.write("Folders: one taken off; \(kept.count) in all")
    }

    // MARK: How things are

    /// Looking after one folder: where it is, and whether it can be opened. Each has a queue of its own, as a disk in the
    /// network can take for ever to answer, and macOS waits for the user's answer before it lets Wingsuit into a folder. The
    /// other folders, and Claude's work in them, don't wait for that.
    private struct Looks {
        let queue = DispatchQueue(label: "wingsuit.folder", qos: .userInitiated)
        var asked = 0
        var answered = 0
        /// Since when there is one without an answer.
        var waitingSince: Date?
        /// What is still to be looked at, and hasn't begun: another look of the kind would say nothing else.
        let inLine = Locked(Set<LookKind>())
    }
    private enum LookKind { case place, opening }
    private var looks: [UUID: Looks] = [:]

    /// The longest a folder is waited for that doesn't answer, in seconds. After that it isn't waited for again until it does.
    nonisolated static let longestWait = 1.0
    /// Called before looking where a folder is, for the self-test. Not on the main thread.
    var beforeLooking: (@Sendable (_ path: String) -> Void)?

    /// Does something about a folder in the background, and then something with what came of it.
    private func look<Answer>(at id: UUID, _ kind: LookKind, _ work: @escaping () -> Answer, _ then: @escaping @MainActor (Answer) -> Void) {
        var mine = looks[id] ?? Looks()
        guard mine.inLine.withValue({ $0.insert(kind).inserted }) else { return }
        mine.asked += 1
        mine.waitingSince = mine.waitingSince ?? Date()
        looks[id] = mine
        mine.queue.async { [inLine = mine.inLine] in
            inLine.withValue { _ = $0.remove(kind) }
            let answer = FolderDisk.withoutDownloading(work)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // It may have been taken off the list meanwhile.
                    guard var mine = self.looks[id] else { return }
                    mine.answered += 1
                    mine.waitingSince = mine.answered < mine.asked ? Date() : nil
                    self.looks[id] = mine
                    then(answer)
                }
            }
        }
    }

    /// Waits until all that has been asked about these folders so far is answered. Not for longer than `seconds`, and not
    /// for a folder that has kept others waiting for that long before.
    private func answers(for ids: [UUID], atMost seconds: Double, stopped: @MainActor () -> Bool) async {
        let started = Date()
        let wanted = ids.compactMap { id -> (id: UUID, number: Int)? in
            guard let mine = looks[id], started.timeIntervalSince(mine.waitingSince ?? started) < Self.longestWait else { return nil }
            return (id, mine.asked)
        }
        while wanted.contains(where: { looks[$0.id].map { mine in mine.answered } ?? .max < $0.number }), Date().timeIntervalSince(started) < seconds, !stopped() {
            await snooze(0.001)
        }
    }

    /// Looks where the folders are now, and which are there. Asks macOS for nothing. Whoever waits for this goes on after a
    /// moment with what is known; what a folder that takes longer answers in the end counts from then on.
    func refresh(atMost seconds: Double = WorkFolders.longestWait, stopped: @MainActor () -> Bool = { false }) async {
        guard !isForPreview, !isEmpty else { return }
        let home = hooks.home
        let before = beforeLooking
        for folder in kept {
            look(at: folder.id, .place) { () -> (path: String, isThere: Bool, mark: FolderFinder.Mark) in
                before?(folder.path)
                guard let path = FolderFinder.path(of: folder.mark, last: folder.path, home: home),
                      FolderRules.refusal(forRealPath: path, home: home) == nil else { return (folder.path, false, folder.mark) }
                return (path, true, FolderFinder.mark(ofFolderAt: path))
            } _: { [self] now in
                guard let index = kept.firstIndex(where: { $0.id == folder.id }) else { return }
                kept[index].path = now.path
                kept[index].mark = now.mark
                if !now.isThere { states[folder.id] = .missing } else if states[folder.id] == .missing { states[folder.id] = .ready }
                show()
            }
        }
        await answers(for: kept.map(\.id), atMost: seconds, stopped: stopped)
    }

    /// Looks how things are for Settings, also whether macOS lets Wingsuit by now into folders it was kept out of.
    func refreshForSettings() async {
        await refresh()
        updateSuggestions()
        if !isForPreview, folders.contains(where: { $0.state == .denied }) { await tryOpening() }
    }

    private func updateSuggestions() {
        guard !isForPreview else { return }
        let chosen = folders.map { FolderRules.parts(of: $0.path) }
        let left = FolderRules.suggestions.filter { name in
            let path = hooks.home + "/" + name
            return !chosen.contains { FolderRules.starts(FolderRules.parts(of: path), with: $0) } && FolderFinder.isPlainFolder(path)
        }
        if left != suggestions { suggestions = left }
    }

    /// Opens the folders, or only one, as Claude's tools will, which is when macOS asks the user, if it does. Notes
    /// which ones it doesn't let Wingsuit into. The user can take their time to answer.
    func tryOpening(only id: UUID? = nil) async {
        let tried = forWork.filter { id == nil || $0.id == id }
        let home = hooks.home
        for folder in tried {
            look(at: folder.id, .opening) { () -> Bool in
                do {
                    _ = try FolderDisk.names(in: try FolderDisk(folders: [folder], home: home).top(folder.id))
                    return false
                } catch {
                    return (error as? FileProblem)?.isDenied == true
                }
            } _: { [self] isDenied in
                guard states[folder.id] != .missing, kept.contains(where: { $0.id == folder.id }) else { return }
                if isDenied, states[folder.id] != .denied { Log.write("Folders: macOS doesn't let Wingsuit into one") }
                states[folder.id] = isDenied ? .denied : .ready
                show()
            }
        }
        await answers(for: tried.map(\.id), atMost: Self.longestWait, stopped: { false })
    }

    // MARK: For snapshots

    func setForPreview(_ folders: [(path: String, state: State)], suggestions: [String] = [], problem: String? = nil) {
        isForPreview = true
        states = [:]
        kept = folders.map { Kept(id: UUID(), path: $0.path, mark: .init()) }
        for (folder, wanted) in zip(kept, folders) { states[folder.id] = wanted.state }
        self.suggestions = suggestions
        self.problem = problem
        show()
    }
}
