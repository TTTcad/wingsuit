import AppKit
import Security

// Wingsuit updates itself: it looks for a newer release on GitHub every few hours, downloads it, checks
// that it is a Wingsuit signed with the very identity the running Wingsuit is signed with, and once
// Wingsuit is idle, starts a small helper that swaps it in and opens it, and quits. Which release and
// which file are decided in Core/Updates.swift. The self-test and snapshots never reach the network or
// touch real folders: their connection is offline and their installer does nothing.

/// An update downloaded, unpacked and checked, waiting to be installed.
struct ReadyUpdate: Equatable {
    let version: AppVersion
    /// The file it came from, as the release listed it.
    let asset: ReleaseAsset
    /// The checked Wingsuit.app.
    let app: URL
    /// Its download folder, deleted once it is installed.
    let folder: URL
}

/// Where everything goes for an install: the running Wingsuit, and the checked copy of the update beside
/// it, which the two swap places with. After the swap, the old Wingsuit is where the copy was.
struct InstallPlan: Equatable {
    let update: ReadyUpdate
    let current: URL
    let staged: URL
}

/// Why a download didn't work, before the updater knows which version it was for.
enum DownloadFailure: Error, Equatable {
    case offline
    case failed
    /// More bytes came than the release said the file has.
    case tooBig
}

/// Reaches GitHub for updates: the latest release, and the file to download. The self-test and
/// snapshots use `offline`, which never reaches the network.
struct UpdateConnection {
    /// The latest release, from the address given, with the User-Agent given. Throws an UpdateProblem.
    var latestRelease: (_ url: URL, _ userAgent: String) async throws -> Release
    /// Downloads the file to the destination given. Throws a DownloadFailure or an UpdateProblem.
    var download: (_ asset: ReleaseAsset, _ destination: URL, _ userAgent: String) async throws -> Void

    static let offline = UpdateConnection(latestRelease: { _, _ in throw UpdateProblem.offline },
                                          download: { _, _, _ in throw DownloadFailure.offline })

    static func live() -> UpdateConnection {
        let network = UpdateNetwork()
        return UpdateConnection(latestRelease: { try await network.latestRelease(at: $0, userAgent: $1) },
                                download: { try await network.download($0, to: $1, userAgent: $2) })
    }
}

/// Checks code signatures. The self-test can stand in for them.
struct UpdateSignatures: Sendable {
    /// The running Wingsuit is validly signed with “Wingsuit Local Signing”, rather than for this Mac only
    /// (“ad hoc”): only then is there something to check an update against.
    var runningIsSigned: @Sendable () -> Bool
    /// The app is validly signed, strictly and for every architecture, and meets the running Wingsuit's
    /// designated requirement: its identifier and the certificate it is signed with.
    var matchesRunning: @Sendable (URL) -> Bool

    static let live = UpdateSignatures(runningIsSigned: { CodeSignature.runningIsSignedWithIdentity() },
                                       matchesRunning: { CodeSignature.matchesRunning($0) })
}

/// Puts an update in place of the running Wingsuit. The self-test and snapshots use `inert`, which
/// touches nothing and never quits.
struct UpdateInstaller {
    /// Whether the running Wingsuit can be replaced where it is.
    var replaceability: @MainActor () -> Replaceability
    /// Copies the update beside the running Wingsuit and checks the copy again. Throws an UpdateProblem.
    var stage: @MainActor (ReadyUpdate) async throws -> InstallPlan
    /// Deletes a copy that won't be used after all.
    var discard: @MainActor (InstallPlan) -> Void
    /// Starts the helper that swaps the copy in once Wingsuit has quit, and waits for the new Wingsuit to
    /// leave the mark given. Throws an UpdateProblem.
    var begin: @MainActor (_ plan: InstallPlan, _ mark: URL) throws -> Void
    /// Quits Wingsuit the usual way, so that Claude Code ends cleanly.
    var quit: @MainActor () -> Void
    /// Removes what an install that was cut short left behind, and every download but the folder given.
    /// False, having done nothing, while an update helper may still be at work: then it is tried again later.
    var cleanUp: @MainActor (_ keeping: URL?) -> Bool

    static let live = UpdateInstaller(replaceability: { UpdateInstalling.replaceability(of: UpdateInstalling.runningBundle) },
                                      stage: { try await UpdateInstalling.stage($0) },
                                      discard: { UpdateInstalling.discard($0) },
                                      begin: { try UpdateInstalling.begin($0, mark: $1) },
                                      quit: { NSApp.terminate(nil) },
                                      cleanUp: { UpdateInstalling.cleanUpLeftovers(keeping: $0) })

    static let inert = UpdateInstaller(replaceability: { .fine },
                                       stage: { InstallPlan(update: $0, current: $0.app, staged: $0.app) },
                                       discard: { _ in }, begin: { _, _ in }, quit: {}, cleanUp: { _ in true })
}

/// Where downloads are kept: one update at a time. The update helper and the marks new versions leave for
/// it are kept here too, as files beside the download folders.
enum UpdatePaths {
    static var root: URL {
        if let testRoot = AppPaths.testRoot {
            return testRoot.appendingPathComponent("Caches/Updates", isDirectory: true)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches")
        return caches.appendingPathComponent("\(UpdateRules.bundleIdentifier)/Updates", isDirectory: true)
    }

    static func folder(for version: AppVersion) -> URL {
        root.appendingPathComponent(version.description, isDirectory: true)
    }

    /// The mark the new Wingsuit leaves for the update helper once it has started, by its name: a UUID,
    /// so that it can't name anything else. Nil for any other name.
    static func mark(named name: String?) -> URL? {
        guard let name, let id = UUID(uuidString: name) else { return nil }
        return root.appendingPathComponent("started-\(id.uuidString)")
    }

    /// Removes the download folders, all but the one given.
    static func removeDownloads(keeping keep: URL?) {
        let manager = FileManager.default
        let kept = keep?.standardizedFileURL.path
        for name in (try? manager.contentsOfDirectory(atPath: root.path)) ?? [] {
            let item = root.appendingPathComponent(name)
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true, item.standardizedFileURL.path != kept else { continue }
            try? manager.removeItem(at: item)
        }
    }
}

/// Wingsuit's updates: when to check, downloading and checking, and installing once Wingsuit is idle.
@MainActor
final class Updater: ObservableObject {
    /// What Settings says.
    @Published private(set) var status: UpdateStatus = .notChecked
    /// "Update Wingsuit automatically", in Settings. On at first. Off: Wingsuit only checks when asked.
    @Published private(set) var isAutomatic: Bool
    /// An update is there to install now, downloaded or not: Settings offers Install Now, or Try Again.
    @Published private(set) var canInstallNow = false

    /// The running version, as Info.plist says it. Nil if it can't be read, and then there are no updates.
    let running: AppVersion?
    /// The repository whose releases are Wingsuit's updates, as Info.plist names it.
    let repository: String?
    /// What happened to the update Wingsuit quit to install, if it just did.
    let relaunch: RelaunchOutcome
    /// The update helper opened Wingsuit, just now. It stays out of the way, as at login.
    let openedByHelper: Bool
    /// The chat was open when Wingsuit quit to install the update, so it opens again.
    let reopensChat: Bool

    // Supplied by the app. The self-test supplies stand-ins.
    var connection: UpdateConnection
    var signatures: UpdateSignatures
    var installer: UpdateInstaller
    /// Whether Wingsuit can quit now without getting in the user's way. `automatic`: by itself, rather
    /// than because the user pressed Install Now.
    var isIdle: (_ automatic: Bool) -> Bool = { _ in false }
    /// Whether the chat is open, to open it again after the update.
    var chatIsOpen: () -> Bool = { false }

    /// How often the schedule looks at whether to check or install.
    static let tick: TimeInterval = 20

    private enum Keys {
        /// The version Wingsuit quit to install, when, whether the chat was open, its file, and the name of
        /// the mark the new Wingsuit leaves for the update helper. They stay until that mark is left, so
        /// that, should the new Wingsuit not get that far, the old one, put back, knows.
        static let pending = "updateBeingInstalled"
        static let pendingAt = "updateBeingInstalledAt"
        static let pendingWithChat = "updateBeingInstalledWithChat"
        static let pendingFile = "updateBeingInstalledFile"
        static let pendingMark = "updateBeingInstalledMark"
        /// The update refused, or that didn't install, and why.
        static let refused = "updateRefused"

        static let allPending = [pending, pendingAt, pendingWithChat, pendingFile, pendingMark]
    }

    private let defaults: UserDefaults
    private let automaticKey: String
    /// Found newer, not downloaded yet.
    private var found: (version: AppVersion, asset: ReleaseAsset)?
    /// Downloaded and checked.
    private(set) var ready: ReadyUpdate?
    /// The update refused, or that didn't install: that very file isn't downloaded again by itself.
    private(set) var refused: RefusedUpdate?
    /// The user pressed Install Now: it installs as soon as nothing is going on, even if Wingsuit was
    /// used a moment ago, and with updating by itself off too. Only for the update there was then.
    private var installRequested = false
    /// What the updater is doing: checking, downloading or installing. One thing at a time.
    private var work: Task<Void, Never>?
    private var schedule: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var nextCheck = Date.distantFuture
    private var lastCheck: Date?
    /// The note for the chat about the update, until the chat first opens.
    private var chatNote: String?
    private var hasCleanedUp = false
    /// Where this Wingsuit, just installed, leaves word for the update helper that it has started properly.
    private(set) var startedMark: URL?

    /// For the app itself: the running version and the repository as Info.plist gives them.
    convenience init(defaults: UserDefaults, automaticKey: String) {
        let bundle = Bundle.main
        self.init(defaults: defaults, automaticKey: automaticKey,
                  running: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  repository: bundle.object(forInfoDictionaryKey: UpdateRules.repositoryKey) as? String,
                  arguments: CommandLine.arguments)
    }

    /// `arguments`: what Wingsuit was opened with, which says whether the update helper opened it.
    init(defaults: UserDefaults, automaticKey: String, running runningText: String?, repository repositoryText: String?,
         arguments: [String]) {
        self.defaults = defaults
        self.automaticKey = automaticKey
        isAutomatic = defaults.object(forKey: automaticKey) as? Bool ?? true
        let running = runningText.flatMap(AppVersion.init)
        self.running = running
        repository = UpdateRules.repository(repositoryText)
        let isolated = SafeMode.isOn || AppPaths.testRoot != nil
        connection = isolated ? .offline : .live()
        signatures = .live
        installer = isolated ? .inert : .live

        // Wingsuit quit to install an update: did it work?
        let pending = defaults.string(forKey: Keys.pending)
        let pendingAt = defaults.object(forKey: Keys.pendingAt) as? Date
        let relaunch = running.map { RelaunchOutcome.after(pending: pending, at: pendingAt, now: Date(), running: $0) } ?? .none
        self.relaunch = relaunch
        openedByHelper = arguments.contains(UpdateInstalling.reopenFlag)
        reopensChat = openedByHelper && relaunch != .none && defaults.bool(forKey: Keys.pendingWithChat)
        refused = RefusedUpdate(saved: defaults.dictionary(forKey: Keys.refused) as? [String: String])
        switch relaunch {
        case .updated(let version):
            status = .updated(version)
            chatNote = Self.updatedNote(version)
            startedMark = UpdatePaths.mark(named: defaults.string(forKey: Keys.pendingMark))
            Log.write("Updates: Wingsuit was updated to \(version)")
        case .failed(let version):
            status = .problem(.installFailed(version))
            refuse(RefusedUpdate(version: version, file: defaults.string(forKey: Keys.pendingFile), problem: .installFailed(version)))
            Log.write("Updates: Wingsuit \(version) didn't install")
        case .none:
            break
        }
        if startedMark == nil { clearPending() }
        // What was refused is no longer of interest once this version is as new.
        if let refused, let running, refused.version <= running { forgetRefusal() }
    }

    static func updatedNote(_ version: AppVersion) -> String { "Wingsuit was updated to \(version)." }

    var runningText: String { running?.description ?? AppState.version }

    /// Wingsuit is about to quit, to install an update.
    var isInstalling: Bool {
        if case .installing = status { return true }
        return false
    }

    private var userAgent: String { "Wingsuit-Updater/\(runningText)" }

    private func waitingStatus(_ version: AppVersion) -> UpdateStatus {
        isAutomatic || installRequested ? .waitingToInstall(version) : .readyToInstall(version)
    }

    private func refuse(_ update: RefusedUpdate) {
        refused = update
        defaults.set(update.saved, forKey: Keys.refused)
    }

    private func forgetRefusal() {
        refused = nil
        defaults.removeObject(forKey: Keys.refused)
    }

    private func clearPending() {
        for key in Keys.allPending { defaults.removeObject(forKey: key) }
    }

    // MARK: Schedule

    /// Starts checking by itself: a minute after Wingsuit opens, then every few hours and after the Mac
    /// wakes. Never in the self-test or for snapshots.
    func start() {
        guard schedule == nil, !SafeMode.isOn, AppPaths.testRoot == nil else { return }
        nextCheck = Date().addingTimeInterval(UpdateSchedule.firstCheck)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.macWoke() }
        }
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                await snooze(Self.tick)
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    /// One beat of the schedule: what an install that was cut short left behind goes, once nothing is
    /// under way; then a check, if one is due, or else the update that is ready, if Wingsuit is idle.
    /// The self-test beats it itself.
    func tick() {
        if !hasCleanedUp, work == nil {
            hasCleanedUp = installer.cleanUp(ready?.folder)
        }
        if isAutomatic, work == nil, Date() >= nextCheck {
            check()
        } else {
            installIfIdle()
        }
    }

    private func macWoke() {
        guard isAutomatic else { return }
        nextCheck = UpdateSchedule.nextCheck(afterWakeAt: Date(), lastCheck: lastCheck, planned: nextCheck)
    }

    /// This Wingsuit, just installed, has run a few seconds without trouble: it tells the update helper,
    /// which then lets go of the old Wingsuit. Should the mark not be left, the helper puts the old one back.
    func confirmStarted() {
        guard let mark = startedMark else { return }
        startedMark = nil
        let manager = FileManager.default
        try? manager.createDirectory(at: mark.deletingLastPathComponent(), withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        if manager.createFile(atPath: mark.path, contents: Data("\(getpid())\n".utf8), attributes: [.posixPermissions: 0o600]) {
            clearPending()
            Log.write("Updates: this version has started, as the update helper is told")
        } else {
            Log.write("Updates: couldn't tell the update helper that this version has started")
        }
    }

    // MARK: What the user does

    func setAutomatic(_ on: Bool) {
        guard on != isAutomatic else { return }
        isAutomatic = on
        defaults.set(on, forKey: automaticKey)
        Log.write("Automatic updates switched \(on ? "on" : "off")")
        if on {
            // While it was off, Wingsuit only checked when asked: catch up soon.
            let now = Date()
            if lastCheck.map({ now.timeIntervalSince($0) >= UpdateSchedule.shortestGap }) ?? true {
                nextCheck = min(nextCheck, now.addingTimeInterval(5))
            }
            if case .readyToInstall(let version) = status { status = .waitingToInstall(version) }
            if case .available = status, let found, work == nil { fetch(found.version, found.asset) }
        } else if case .waitingToInstall(let version) = status, !installRequested {
            status = .readyToInstall(version)
        }
    }

    /// Check Now in Settings, and Check for Updates… in the menu.
    func checkNow() {
        check()
    }

    /// Install Now in Settings, or Try Again after a problem with the update.
    func installNow() {
        guard work == nil else { return }
        guard ready != nil || found != nil else { return }
        // The user wants this one, even if it was refused before.
        forgetRefusal()
        installRequested = true
        if let ready {
            status = .waitingToInstall(ready.version)
            installIfIdle()
        } else if let found {
            fetch(found.version, found.asset)
        }
    }

    /// Says what is new in the version running, on GitHub. Nil if there is no telling which that is.
    var whatsNewPage: URL? {
        guard let repository, let running else { return nil }
        return UpdateRules.releasePage(repository: repository, version: running)
    }

    /// Opens a page in the user's browser. The self-test never does.
    var openPage: (URL) -> Void = { page in
        guard !SafeMode.isOn else { return }
        NSWorkspace.shared.open(page)
    }

    /// What's New: under the note about an update, in Settings, or by clicking the notification.
    func showWhatsNew() {
        if let page = whatsNewPage { openPage(page) }
    }

    /// The note the chat shows the first time it opens after an update, once.
    func takeChatNote() -> String? {
        defer { chatNote = nil }
        return chatNote
    }

    var hasChatNote: Bool { chatNote != nil }

    /// The user has seen what is new already.
    func dropChatNote() {
        chatNote = nil
    }

    // MARK: Checking

    private func check() {
        guard work == nil else { return }
        let now = Date()
        lastCheck = now
        nextCheck = now.addingTimeInterval(UpdateSchedule.interval)
        guard let repository, let running, let url = UpdateRules.latestReleaseURL(repository: repository) else {
            status = .problem(.notSetUp)
            return
        }
        status = .checking
        Log.write("Updates: checking for a newer Wingsuit than \(running)")
        let connection = connection
        let userAgent = userAgent
        work = Task {
            let release: Release
            do {
                release = try await connection.latestRelease(url, userAgent)
            } catch {
                self.work = nil
                self.checkFailed(error as? UpdateProblem ?? .unreachable)
                return
            }
            self.work = nil
            self.decide(UpdateRules.decide(release, running: running, repository: repository))
        }
    }

    private func checkFailed(_ problem: UpdateProblem) {
        Log.write("Updates: the check didn't work (\(Self.logName(problem)))")
        if let ready {
            // An update that is ready stays ready: the check can wait.
            status = waitingStatus(ready.version)
            installIfIdle()
        } else {
            // What was found before may be out of date by now.
            forget()
            status = .problem(problem)
        }
    }

    private func decide(_ decision: UpdateDecision) {
        switch decision {
        case .noRelease:
            forget()
            fail(.noReleases)
        case .notAVersion:
            forget()
            fail(.notAVersion)
        case .upToDate:
            // Anything downloaded was taken back on GitHub, or is installed already.
            forget()
            status = .upToDate
            Log.write("Updates: Wingsuit \(runningText) is up to date")
        case .nothingToDownload(let version):
            forget()
            fail(.nothingToDownload(version))
        case .update(let version, let asset):
            Log.write("Updates: Wingsuit \(version) is available")
            if let ready, ready.version == version {
                status = waitingStatus(version)
                installIfIdle()
                return
            }
            forget()
            guard signatures.runningIsSigned() else {
                fail(.needsSigningIdentity(version))
                return
            }
            if let problem = installer.replaceability().problem(version) {
                fail(problem)
                return
            }
            found = (version, asset)
            canInstallNow = true
            if let refused, refused.matches(version, asset) {
                // Refused before: that very file isn't downloaded again by itself. Try Again does.
                status = .problem(refused.problem)
                Log.write("Updates: \(version) was refused before (\(Self.logName(refused.problem))), so it isn't downloaded again by itself")
            } else if isAutomatic {
                fetch(version, asset)
            } else {
                status = .available(version)
            }
        }
    }

    private func fail(_ problem: UpdateProblem) {
        Log.write("Updates: \(Self.logName(problem))")
        status = .problem(problem)
        installRequested = false
    }

    /// Lets go of an update found or downloaded before, its download, and Install Now having been pressed for it.
    private func forget() {
        if let ready { try? FileManager.default.removeItem(at: ready.folder) }
        ready = nil
        found = nil
        canInstallNow = false
        installRequested = false
    }

    // MARK: Downloading

    private func fetch(_ version: AppVersion, _ asset: ReleaseAsset) {
        guard work == nil, let running else { return }
        status = .downloading(version)
        Log.write("Updates: downloading Wingsuit \(version) (\(asset.size) bytes)")
        let connection = connection
        let signatures = signatures
        let userAgent = userAgent
        work = Task {
            do {
                let update = try await Self.download(version, asset, running: running, connection: connection,
                                                     signatures: signatures, userAgent: userAgent)
                self.work = nil
                self.ready = update
                self.found = nil
                self.canInstallNow = true
                self.status = self.waitingStatus(version)
                Log.write("Updates: Wingsuit \(version) is downloaded and checked")
                self.installIfIdle()
            } catch {
                self.work = nil
                try? FileManager.default.removeItem(at: UpdatePaths.folder(for: version))
                let problem = error as? UpdateProblem ?? .damaged(version)
                if problem.isTheNetwork {
                    // Downloaded again at the next check.
                    self.found = nil
                    self.canInstallNow = false
                } else {
                    // The file itself is wrong: it isn't downloaded again by itself, only with Try Again.
                    self.refuse(RefusedUpdate(version: version, file: asset.fingerprint, problem: problem))
                    self.found = (version, asset)
                    self.canInstallNow = true
                }
                self.fail(problem)
            }
        }
    }

    /// Downloads the update into a folder of its own, checks it is the size it should be and holds exactly
    /// what it lists, safe to unpack, unpacks it, checks that what was unpacked is what was listed, and that
    /// it is exactly one Wingsuit.app, of this version, signed like the running Wingsuit. Throws an UpdateProblem.
    nonisolated private static func download(_ version: AppVersion, _ asset: ReleaseAsset, running: AppVersion,
                                             connection: UpdateConnection, signatures: UpdateSignatures,
                                             userAgent: String) async throws -> ReadyUpdate {
        let manager = FileManager.default
        // One update at a time: older downloads go.
        UpdatePaths.removeDownloads(keeping: nil)
        let folder = UpdatePaths.folder(for: version)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw UpdateProblem.downloadFailed(version)
        }

        let archive = folder.appendingPathComponent(UpdateRules.assetName(for: version))
        do {
            try await connection.download(asset, archive, userAgent)
        } catch let failure as DownloadFailure {
            switch failure {
            case .offline: throw UpdateProblem.offline
            case .failed: throw UpdateProblem.downloadFailed(version)
            case .tooBig: throw UpdateProblem.damaged(version)
            }
        } catch {
            throw error as? UpdateProblem ?? .downloadFailed(version)
        }

        // Read here, all of it, before ditto unpacks anything: nothing in it may unpack bigger than listed,
        // or under another name.
        let listed = await Task.detached { () -> [ZipEntry]? in
            let size = ((try? FileManager.default.attributesOfItem(atPath: archive.path))?[.size] as? NSNumber)?.intValue
            guard size == asset.size, let data = try? Data(contentsOf: archive, options: .alwaysMapped) else { return nil }
            return ZipListing.verify(data)
        }.value
        guard let entries = listed else { throw UpdateProblem.damaged(version) }

        let unpacked = folder.appendingPathComponent("unpacked", isDirectory: true)
        try? manager.createDirectory(at: unpacked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let unzipped = await Subprocess.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path], timeout: 180)
        try? manager.removeItem(at: archive)
        guard let unzipped, unzipped.status == 0, !unzipped.timedOut else { throw UpdateProblem.damaged(version) }

        let names = (try? manager.contentsOfDirectory(atPath: unpacked.path)) ?? []
        guard names.filter({ $0 != "__MACOSX" }) == [UpdateRules.appName] else { throw UpdateProblem.damaged(version) }
        let matches = await Task.detached { () -> Bool in
            UnpackedTree.items(in: unpacked).map { ZipListing.unpackedMatches($0, entries) } ?? false
        }.value
        guard matches else { throw UpdateProblem.damaged(version) }
        let app = unpacked.appendingPathComponent(UpdateRules.appName, isDirectory: true)
        guard UpdateFiles.bundleIdentifier(ofApp: app) == UpdateRules.bundleIdentifier,
              let found = UpdateFiles.version(ofApp: app), found == version, running < found else {
            throw UpdateProblem.damaged(version)
        }
        let signed = await Task.detached { signatures.matchesRunning(app) }.value
        guard signed else { throw UpdateProblem.wrongSignature(version) }
        return ReadyUpdate(version: version, asset: asset, app: app, folder: folder)
    }

    // MARK: Installing

    /// Installs the update that is ready, if it is wanted now and Wingsuit is idle.
    private func installIfIdle() {
        guard let ready, work == nil, isAutomatic || installRequested else { return }
        if case .problem = status { return }
        let automatic = !installRequested
        guard isIdle(automatic) else { return }
        status = .installing(ready.version)
        Log.write("Updates: installing Wingsuit \(ready.version)")
        let installer = installer
        work = Task {
            do {
                let plan = try await installer.stage(ready)
                // Copying took a moment: the user may have started something meanwhile.
                guard self.isIdle(automatic), self.ready == ready else {
                    installer.discard(plan)
                    self.work = nil
                    if self.ready == ready { self.status = self.waitingStatus(ready.version) }
                    return
                }
                let markName = UUID().uuidString
                guard let mark = UpdatePaths.mark(named: markName) else {
                    installer.discard(plan)
                    throw UpdateProblem.installFailed(ready.version)
                }
                // Before the helper starts: the Wingsuit that opens next, new or old, reads them.
                self.defaults.set(ready.version.description, forKey: Keys.pending)
                self.defaults.set(Date(), forKey: Keys.pendingAt)
                self.defaults.set(self.chatIsOpen(), forKey: Keys.pendingWithChat)
                self.defaults.set(ready.asset.fingerprint, forKey: Keys.pendingFile)
                self.defaults.set(markName, forKey: Keys.pendingMark)
                do {
                    try installer.begin(plan, mark)
                } catch {
                    self.clearPending()
                    installer.discard(plan)
                    throw error
                }
                Log.write("Updates: quitting, so that Wingsuit \(ready.version) can take its place")
                Log.flush()
                self.work = nil
                installer.quit()
            } catch {
                self.work = nil
                let problem = error as? UpdateProblem ?? .installFailed(ready.version)
                self.forget()
                // Not downloaded again by itself: Try Again does.
                self.refuse(RefusedUpdate(version: ready.version, file: ready.asset.fingerprint, problem: problem))
                self.found = (ready.version, ready.asset)
                self.canInstallNow = true
                self.fail(problem)
            }
        }
    }

    // MARK: For the log and snapshots

    /// The problem in a few words, without anything personal.
    static func logName(_ problem: UpdateProblem) -> String {
        switch problem {
        case .offline: return "offline"
        case .unreachable: return "GitHub unreachable"
        case .rateLimited: return "rate limited"
        case .noReleases: return "no releases found"
        case .unreadable: return "unreadable answer"
        case .notAVersion: return "latest release not named for a version"
        case .nothingToDownload(let version): return "\(version) has no file to download"
        case .downloadFailed(let version): return "\(version) couldn’t be downloaded"
        case .damaged(let version): return "\(version) was damaged or incomplete"
        case .wrongSignature(let version): return "\(version) isn’t signed with the same identity"
        case .needsSigningIdentity(let version): return "\(version) is out, but this build is signed for this Mac only"
        case .cannotReplace(let version): return "\(version) is out, but Wingsuit’s folder can’t be changed"
        case .applicationsFolderLocked(let version): return "\(version) is out, but this account can’t change the Applications folder"
        case .installFailed(let version): return "\(version) didn’t install"
        case .notSetUp: return "no repository in Info.plist"
        }
    }

    func setStatusForPreview(_ status: UpdateStatus, automatic: Bool = true, canInstallNow: Bool = false) {
        self.status = status
        isAutomatic = automatic
        self.canInstallNow = canInstallNow
    }

    /// As if Wingsuit had just been updated, for the self-test: the chat has yet to say so.
    func setUpdatedForPreview(_ version: AppVersion) {
        status = .updated(version)
        chatNote = Self.updatedNote(version)
    }
}

/// What an app's Info.plist says.
enum UpdateFiles {
    static func info(ofApp app: URL) -> [String: Any]? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }

    static func bundleIdentifier(ofApp app: URL) -> String? {
        info(ofApp: app)?["CFBundleIdentifier"] as? String
    }

    static func version(ofApp app: URL) -> AppVersion? {
        (info(ofApp: app)?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }
}

/// What ditto unpacked, item by item, for `ZipListing.unpackedMatches`.
enum UnpackedTree {
    /// Everything in the folder, at any depth, by its path inside it. Nil if some of it can't be read.
    static func items(in folder: URL) -> [UnpackedItem]? {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        var items: [UnpackedItem] = []
        func walk(_ directory: URL, _ prefix: String) -> Bool {
            guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return false }
            for name in names {
                let item = directory.appendingPathComponent(name)
                let path = prefix + name
                guard let values = try? item.resourceValues(forKeys: keys) else { return false }
                if values.isSymbolicLink == true {
                    items.append(.other(path))
                } else if values.isDirectory == true {
                    items.append(.folder(path))
                    guard walk(item, path + "/") else { return false }
                } else if values.isRegularFile == true, let size = values.fileSize {
                    items.append(.file(path, size: UInt64(size)))
                } else {
                    items.append(.other(path))
                }
            }
            return true
        }
        return walk(folder, "") ? items : nil
    }
}

/// Code signatures: the running Wingsuit's, and an update's against it.
enum CodeSignature {
    private static func runningStaticCode() -> SecStaticCode? {
        var me: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &me) == errSecSuccess, let me,
              SecCodeCheckValidity(me, SecCSFlags(), nil) == errSecSuccess else { return nil }
        var staticMe: SecStaticCode?
        guard SecCodeCopyStaticCode(me, SecCSFlags(), &staticMe) == errSecSuccess else { return nil }
        return staticMe
    }

    static func runningIsSignedWithIdentity() -> Bool {
        guard let me = runningStaticCode() else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(me, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let details = information as? [String: Any] else { return false }
        let flags = (details[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        guard !SecCodeSignatureFlags(rawValue: flags).contains(.adhoc),
              details[kSecCodeInfoIdentifier as String] as? String == UpdateRules.bundleIdentifier,
              let certificates = details[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return false }
        return SecCertificateCopySubjectSummary(leaf) as String? == UpdateRules.signingIdentity
    }

    static func matchesRunning(_ app: URL) -> Bool {
        guard let me = runningStaticCode() else { return false }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(me, SecCSFlags(), &requirement) == errSecSuccess, let requirement else { return false }
        var candidate: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, SecCSFlags(), &candidate) == errSecSuccess, let candidate else { return false }
        let checks = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(candidate, checks, requirement) == errSecSuccess
    }
}

/// Swapping the update in: the copy beside the running Wingsuit, and the helper that finishes the job.
enum UpdateInstalling {
    /// The checked copy of the update, beside the running Wingsuit; after the swap, the old Wingsuit,
    /// until the new one has started. Hidden, and only ever Wingsuit's own.
    static let stagedName = ".Wingsuit-update.app"
    static let helperName = "install-update.sh"
    /// What the update helper opens Wingsuit with, besides `AppRelauncher.relaunchFlag`.
    static let reopenFlag = "--after-update"
    /// Runs Wingsuit as a tool that swaps two apps, for the update helper: see `swapIfAsked`.
    static let swapFlag = "--swap-update"

    /// The running Wingsuit, where it really is.
    static var runningBundle: URL {
        Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
    }

    /// Whether the running Wingsuit can be replaced: an app, not run from a temporary place macOS made for
    /// it, on a disk that can be changed and can swap apps in a single step, in a folder that can be changed.
    static func replaceability(of bundle: URL) -> Replaceability {
        let manager = FileManager.default
        let folder = bundle.deletingLastPathComponent()
        let volume = try? folder.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeSupportsSwapRenamingKey])
        return UpdateRules.replaceability(folder: folder.standardizedFileURL.path, isApp: bundle.pathExtension == "app",
                                          isTranslocated: bundle.path.contains("/AppTranslocation/"),
                                          isReadOnlyVolume: volume?.volumeIsReadOnly == true,
                                          swaps: volume?.volumeSupportsSwapRenaming == true,
                                          writable: manager.isWritableFile(atPath: folder.path)
                                            && manager.isWritableFile(atPath: bundle.path))
    }

    static func plan(for update: ReadyUpdate, replacing current: URL) -> InstallPlan {
        InstallPlan(update: update, current: current, staged: staged(beside: current))
    }

    static func staged(beside current: URL) -> URL {
        current.deletingLastPathComponent().appendingPathComponent(stagedName, isDirectory: true)
    }

    static func stage(_ update: ReadyUpdate) async throws -> InstallPlan {
        let current = runningBundle
        if let problem = replaceability(of: current).problem(update.version) { throw problem }
        let plan = plan(for: update, replacing: current)
        discard(plan)
        // ditto would copy into whatever is still there.
        guard !FileManager.default.fileExists(atPath: plan.staged.path) else { throw UpdateProblem.installFailed(update.version) }
        let copied = await Subprocess.run("/usr/bin/ditto", [update.app.path, plan.staged.path], timeout: 180)
        guard let copied, copied.status == 0, !copied.timedOut else {
            discard(plan)
            throw UpdateProblem.installFailed(update.version)
        }
        let checked = await Task.detached {
            UpdateFiles.version(ofApp: plan.staged) == update.version && CodeSignature.matchesRunning(plan.staged)
        }.value
        guard checked else {
            discard(plan)
            throw UpdateProblem.damaged(update.version)
        }
        return plan
    }

    static func discard(_ plan: InstallPlan) {
        guard plan.staged != plan.current, plan.staged.lastPathComponent == stagedName else { return }
        try? FileManager.default.removeItem(at: plan.staged)
    }

    /// Writes the helper and starts it on its own, so that it outlives Wingsuit.
    static func begin(_ plan: InstallPlan, mark: URL) throws {
        let version = plan.update.version
        // The program inside the app, which the helper runs to swap the apps: the old one knows how.
        guard let program = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
              !program.isEmpty, !program.contains("/") else { throw UpdateProblem.installFailed(version) }
        let manager = FileManager.default
        let script = UpdatePaths.root.appendingPathComponent(helperName)
        do {
            try manager.createDirectory(at: UpdatePaths.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? manager.removeItem(at: mark)
            try helperScript.write(to: script, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            throw UpdateProblem.installFailed(version)
        }
        let arguments = ["/bin/sh", script.path, String(getpid()), plan.current.path, plan.staged.path,
                         "Contents/MacOS/\(program)", mark.path, plan.update.folder.path, AppPaths.logFile.path]
        guard spawnDetached(arguments) else {
            try? manager.removeItem(at: script)
            Log.write("Updates: the update helper couldn't start")
            throw UpdateProblem.installFailed(version)
        }
    }

    /// Starts a program in a session of its own, with nothing open but /dev/null, so it carries on after
    /// Wingsuit has quit.
    private static func spawnDetached(_ arguments: [String]) -> Bool {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in 0...2 {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", descriptor == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var environment: [UnsafeMutablePointer<CChar>?] = [strdup("PATH=/usr/bin:/bin:/usr/sbin:/sbin"), nil]
        defer { environment.forEach { free($0) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, arguments[0], &actions, &attributes, &argv, &environment) == 0
    }

    /// What an install that was cut short may have left beside the running Wingsuit, and in the downloads.
    /// While an update helper may still be at work (its script is there, and young), nothing is touched,
    /// and it returns false: it is tried again later.
    static func cleanUpLeftovers(keeping keep: URL?) -> Bool {
        let manager = FileManager.default
        let script = UpdatePaths.root.appendingPathComponent(helperName)
        if let created = (try? script.resourceValues(forKeys: [.creationDateKey]))?.creationDate {
            let age = Date().timeIntervalSince(created)
            if age > -60, age < UpdateSchedule.helperLifetime { return false }
        }
        let current = runningBundle
        let staged = staged(beside: current)
        if staged != current, manager.fileExists(atPath: staged.path) {
            try? manager.removeItem(at: staged)
            Log.write("Updates: removed what an earlier install left behind")
        }
        for name in (try? manager.contentsOfDirectory(atPath: UpdatePaths.root.path)) ?? []
        where name == helperName || name.hasPrefix("started-") {
            try? manager.removeItem(at: UpdatePaths.root.appendingPathComponent(name))
        }
        UpdatePaths.removeDownloads(keeping: keep)
        return true
    }

    /// When the update helper runs Wingsuit as `Wingsuit --swap-update <app> <app>`: swaps the two apps,
    /// which must be in the same folder, in a single step, so that the folder never lacks a Wingsuit, even
    /// for a moment. Returns the exit status, or nil when not asked to.
    static func swapIfAsked(_ arguments: [String]) -> Int32? {
        guard let index = arguments.firstIndex(of: swapFlag) else { return nil }
        guard arguments.count == index + 3 else { return 64 }
        let paths = [arguments[index + 1], arguments[index + 2]]
        let apps = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        guard paths.allSatisfy({ $0.hasPrefix("/") }), apps.allSatisfy({ $0.pathExtension == "app" }),
              apps[0].path != apps[1].path,
              apps[0].deletingLastPathComponent().path == apps[1].deletingLastPathComponent().path else { return 64 }
        return renamex_np(apps[0].path, apps[1].path, UInt32(RENAME_SWAP)) == 0 ? 0 : 1
    }

    /// The helper. Arguments: Wingsuit's process id, the running Wingsuit, the checked copy beside it, the
    /// program inside an app, the mark the new Wingsuit leaves once it has started, the download folder, and
    /// the log file.
    static let helperScript = #"""
    #!/bin/sh
    # Wingsuit's update helper. Wingsuit starts it, then quits. Once Wingsuit has quit, the old Wingsuit,
    # run as a tool, swaps itself with the new one, already copied beside it and checked, in a single step,
    # so that the folder never lacks a Wingsuit. The new Wingsuit is opened, and leaves a mark once it has
    # run a few seconds. Without the mark, it is stopped, and the old one is swapped back and opened. If
    # any step fails, the old Wingsuit stays, or is put back, and is opened. Then the copy no longer
    # needed, the download, the mark and this script go.
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    export PATH
    pid=$1
    current=$2
    staged=$3
    program=$4
    mark=$5
    download=$6
    log=$7

    note() {
        printf '%s Update helper: %s\n' "$(date '+%Y-%m-%d %H:%M:%S.000')" "$1" >> "$log" 2>/dev/null
    }

    # A new copy, in the background, so it doesn't take over from the app in front, told that the update
    # helper opened it. As after a restart, it gives the old one a moment to be gone.
    reopen() {
        /usr/bin/open -n -g "$current" --args \#(AppRelauncher.relaunchFlag) \#(reopenFlag)
    }

    # Swaps the apps at $staged and $current in a single step, run by the Wingsuit in the app given: the old one.
    swap_with() {
        "$1/$program" \#(swapFlag) "$staged" "$current" >/dev/null 2>&1
    }

    finish() {
        rm -rf -- "${download:?}"
        rm -f -- "$mark" "$0"
        exit "$1"
    }

    give_up() {
        note "$1"
        rm -rf -- "${staged:?}"
        if [ -d "$current" ]; then reopen; fi
        finish 1
    }

    # The processes of the Wingsuit in the app at $current, by where their program is.
    running_copies() {
        /bin/ps -axo pid=,comm= | inside="$current/Contents/MacOS/" /usr/bin/awk '{ pid = $1; sub(/^[ \t]*[0-9]+[ \t]+/, ""); if (index($0, ENVIRON["inside"]) == 1) print pid }'
    }

    stop_copies() {
        for copy in $(running_copies); do kill -TERM "$copy" 2>/dev/null; done
        tries=0
        while [ -n "$(running_copies)" ] && [ "$tries" -lt 40 ]; do sleep 0.25; tries=$((tries + 1)); done
        for copy in $(running_copies); do kill -KILL "$copy" 2>/dev/null; done
    }

    # Back to the old Wingsuit, now at $staged, which swaps itself back in.
    roll_back() {
        note "$1"
        if swap_with "$staged"; then
            rm -rf -- "${staged:?}"
        else
            note "the old version couldn't be put back"
        fi
        reopen
        finish 1
    }

    # Wingsuit quits within moments. Should something hold it up, the helper waits a while, then gives up.
    tries=0
    while kill -0 "$pid" 2>/dev/null; do
        tries=$((tries + 1))
        if [ "$tries" -gt \#(Int(UpdateSchedule.helperWaitsForQuit * 4)) ]; then
            note "Wingsuit didn't quit, so the update wasn't installed"
            rm -rf -- "${staged:?}"
            finish 1
        fi
        sleep 0.25
    done

    if [ ! -d "$staged/Contents/MacOS" ] || [ ! -x "$current/$program" ]; then
        give_up "the new or the old version is missing, so the update wasn't installed"
    fi
    rm -f -- "$mark"
    if ! swap_with "$current"; then
        give_up "the new version couldn't be swapped in, so the update wasn't installed"
    fi
    # Now $current is the new Wingsuit, and $staged the old one.
    if ! reopen; then
        roll_back "the new version couldn't be opened, so the old one was put back"
    fi
    tries=0
    while [ ! -e "$mark" ] && [ "$tries" -lt \#(Int(UpdateSchedule.helperWaitsForStart * 4)) ]; do
        sleep 0.25
        tries=$((tries + 1))
    done
    if [ ! -e "$mark" ]; then
        stop_copies
        if [ ! -e "$mark" ]; then
            roll_back "the new version didn't start, so the old one was put back"
        fi
        # It started after all, just as it was stopped.
        reopen
    fi
    note "the update is installed"
    rm -rf -- "${staged:?}"
    finish 0

    """#
}

/// GitHub, for the updater: the latest release, and downloads. Never with cookies, a cache, a sign-in or
/// anything that says who the user is.
final class UpdateNetwork: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private static let downloadTag = "download"
    private static let timeout: TimeInterval = 30

    private struct Job {
        let continuation: CheckedContinuation<Void, Error>
        let destination: URL
        /// The file's size, as the release gives it: more than that is not the file.
        let limit: Int64
        var saved = false
        var failure: DownloadFailure?
    }

    private let jobs = Locked([Int: Job]())
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = 20 * 60
        configuration.waitsForConnectivity = false
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    func latestRelease(at url: URL, userAgent: String) async throws -> Release {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: Self.timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.isOffline(error) ? UpdateProblem.offline : UpdateProblem.unreachable
        }
        guard let http = response as? HTTPURLResponse, let answeredBy = http.url, UpdateRules.isGitHubAPI(answeredBy) else {
            throw UpdateProblem.unreadable
        }
        switch http.statusCode {
        case 200:
            guard data.count <= UpdateRules.largestAnswer, let release = Release.parse(data) else { throw UpdateProblem.unreadable }
            return release
        case 404: throw UpdateProblem.noReleases
        case 403, 429: throw UpdateProblem.rateLimited
        case 500...599: throw UpdateProblem.unreachable
        default: throw UpdateProblem.unreadable
        }
    }

    func download(_ asset: ReleaseAsset, to destination: URL, userAgent: String) async throws {
        var request = URLRequest(url: asset.downloadURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: Self.timeout)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        task.taskDescription = Self.downloadTag
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                jobs.withValue { $0[task.taskIdentifier] = Job(continuation: continuation, destination: destination,
                                                                limit: Int64(asset.size)) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff].contains(error.code)
    }

    // MARK: URLSession's delegate

    /// Questions about releases stay on api.github.com; downloads go from github.com on to GitHub's own storage only.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url else { return completionHandler(nil) }
        let allowed = task.taskDescription == Self.downloadTag ? UpdateRules.isDownloadHost(url) : UpdateRules.isGitHubAPI(url)
        completionHandler(allowed ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let tooBig = jobs.withValue { jobs -> Bool in
            guard var job = jobs[downloadTask.taskIdentifier], job.failure == nil,
                  totalBytesWritten > job.limit || totalBytesExpectedToWrite > job.limit else { return false }
            job.failure = .tooBig
            jobs[downloadTask.taskIdentifier] = job
            return true
        }
        if tooBig { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let response = downloadTask.response as? HTTPURLResponse
        let answered = response?.statusCode == 200 && response?.url.map(UpdateRules.isDownloadHost) == true
        jobs.withValue { jobs in
            guard var job = jobs[downloadTask.taskIdentifier], job.failure == nil else { return }
            if answered {
                // The file is gone once this returns: it is moved now.
                do {
                    try? FileManager.default.removeItem(at: job.destination)
                    try FileManager.default.moveItem(at: location, to: job.destination)
                    job.saved = true
                } catch {
                    job.failure = .failed
                }
            } else {
                job.failure = .failed
            }
            jobs[downloadTask.taskIdentifier] = job
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = jobs.withValue({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let failure = job.failure {
            job.continuation.resume(throwing: failure)
        } else if let error {
            job.continuation.resume(throwing: Self.isOffline(error) ? DownloadFailure.offline : DownloadFailure.failed)
        } else if job.saved {
            job.continuation.resume()
        } else {
            job.continuation.resume(throwing: DownloadFailure.failed)
        }
    }
}
