import AppKit

/// Updates: the Updater, from finding a new version to quitting to install it, with GitHub, code signatures
/// and the installer stood in for. Downloads are real zip archives, made here with ditto and unpacked by the
/// Updater as any update is, in the test's own folder. Nothing reaches the network.
extension SelfTest {
    func testUpdates() async {
        await testUpdatesStayOffline()
        guard let file = await makeUpdateFile("1.2.0") else {
            check("an update file can be made for the update checks", false)
            return
        }
        await testUpdateInstallsWhenIdle(file)
        await testInstallNowWithUpdatesOff(file)
        await testSwitchingOffWhileInstalling(file)
        await testRefusedUpdates(file)
        await testDamagedDownload()
        await testFailedInstall(file)
        testUpdatedVersionStarting()
        await testTellingOfUpdate()
        // The test's own folder only: never the real downloads.
        if AppPaths.testRoot != nil { try? FileManager.default.removeItem(at: UpdatePaths.root) }
    }

    // MARK: Stand-ins

    /// Settings of their own, for one Updater.
    private func updateSettings(_ name: String) -> UpdateTestSettings? {
        let suiteName = defaultsSuite + "-updates-" + name
        guard let suite = UserDefaults(suiteName: suiteName) else {
            check("the update checks have settings of their own", false)
            return nil
        }
        suite.removePersistentDomain(forName: suiteName)
        return UpdateTestSettings(suite: suite, name: suiteName)
    }

    /// An Updater for the test, with the stand-ins given.
    private func makeUpdater(_ suite: UserDefaults, _ github: FakeGitHub, _ installer: FakeInstaller,
                             _ signatures: FakeSignatures, running: String = "1.1.0",
                             arguments: [String] = ["Wingsuit"]) -> Updater {
        let updater = Updater(defaults: suite, automaticKey: "updatesAutomatically", running: running,
                              repository: "TTTcad/wingsuit", arguments: arguments)
        updater.connection = github.connection
        updater.signatures = signatures.signatures
        updater.installer = installer.installer
        return updater
    }

    /// A Wingsuit.app of the version given, as small as can be, zipped as release.sh zips one.
    private func makeUpdateFile(_ version: String) async -> URL? {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("update-build-\(version)", isDirectory: true)
        try? manager.removeItem(at: folder)
        let app = folder.appendingPathComponent("Wingsuit.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let info: [String: Any] = ["CFBundleIdentifier": UpdateRules.bundleIdentifier, "CFBundleShortVersionString": version,
                                   "CFBundleExecutable": "Wingsuit", "CFBundlePackageType": "APPL"]
        guard (try? manager.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)) != nil,
              let plist = try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0),
              (try? plist.write(to: contents.appendingPathComponent("Info.plist"))) != nil,
              (try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: contents.appendingPathComponent("MacOS/Wingsuit"))) != nil
        else { return nil }
        let zip = root.appendingPathComponent("Wingsuit-\(version).zip")
        try? manager.removeItem(at: zip)
        let made = await Subprocess.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", app.path, zip.path],
                                        timeout: 30)
        return made?.status == 0 ? zip : nil
    }

    /// The latest release, as GitHub would describe it, with the file given, or one that is only named.
    private func release(_ version: String, file: URL? = nil, identifier: Int = 1) -> Release {
        let size = file.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? NSNumber }?.intValue ?? 1000
        let name = "Wingsuit-\(version).zip"
        let asset = ReleaseAsset(name: name, size: size,
                                 downloadURL: URL(string: "https://github.com/TTTcad/wingsuit/releases/download/v\(version)/\(name)")!,
                                 isUploaded: true, identifier: identifier)
        return Release(tag: "v\(version)", isDraft: false, isPrerelease: false, assets: [asset], notes: "")
    }

    // MARK: Never the network

    private func testUpdatesStayOffline() async {
        guard let settings = updateSettings("offline") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let updater = Updater(defaults: suite, automaticKey: "updatesAutomatically", running: "1.1.0",
                              repository: "TTTcad/wingsuit", arguments: ["Wingsuit"])
        updater.start()
        updater.checkNow()
        let offline = await waitUntil(2) { updater.status == .problem(.offline) }
        check("in the self-test, an Updater's own connection never reaches the network", offline,
              otherwise: "\(updater.status)")
        check("and its own installer touches nothing", updater.installer.cleanUp(nil)
              && updater.installer.replaceability() == .fine)
    }

    // MARK: Found, downloaded, checked, installed once Wingsuit is idle

    private func testUpdateInstallsWhenIdle(_ file: URL) async {
        guard let settings = updateSettings("idle") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let github = FakeGitHub(release("1.2.0", file: file), file: file)
        let installer = FakeInstaller()
        let updater = makeUpdater(suite, github, installer, FakeSignatures())
        let flags = IdleFlags()
        updater.isIdle = flags.answer
        updater.chatIsOpen = { true }

        updater.checkNow()
        updater.tick()
        check("nothing left behind is cleaned up while a check is under way", installer.cleanUps.isEmpty)
        let waiting = await waitUntil(10) { updater.status == .waitingToInstall(newer) }
        check("a newer release is downloaded, unpacked, checked, and waits for Wingsuit to be idle",
              waiting && updater.ready?.version == newer && github.downloads == 1 && installer.staged == 0,
              otherwise: "\(updater.status), \(github.downloads) downloads")
        check("what was unpacked is the one Wingsuit.app of that version",
              updater.ready.map { UpdateFiles.version(ofApp: $0.app) == newer && $0.app.lastPathComponent == "Wingsuit.app" } == true)
        check("it would install by itself, so it waits for Wingsuit to have been left alone", flags.asked.last == true)

        updater.tick()
        check("then what an install cut short left behind goes, once, keeping the download that is ready",
              installer.cleanUps == [updater.ready?.folder], otherwise: "\(installer.cleanUps)")
        check("while Wingsuit is busy, nothing is installed", installer.staged == 0 && updater.status == .waitingToInstall(newer))

        flags.idle = true
        updater.tick()
        let began = await waitUntil(5) { installer.marks.count == 1 && installer.quits == 1 }
        check("once Wingsuit is idle, the copy is made, the helper started, and Wingsuit quits",
              began && installer.staged == 1 && installer.discarded == 0 && installer.cleanUps.count == 1,
              otherwise: "staged \(installer.staged), helpers \(installer.marks.count), quits \(installer.quits)")
        let mark = suite.string(forKey: "updateBeingInstalledMark").flatMap(UpdatePaths.mark(named:))
        check("the Wingsuit that opens next is told the version, its file, the mark to leave and that the chat was open",
              suite.string(forKey: "updateBeingInstalled") == "1.2.0" && suite.bool(forKey: "updateBeingInstalledWithChat")
                  && suite.string(forKey: "updateBeingInstalledFile") == github.release?.assets.first?.fingerprint
                  && mark != nil && mark == installer.marks.first)
    }

    // MARK: Install Now with updating by itself off, for that version only

    private func testInstallNowWithUpdatesOff(_ file: URL) async {
        guard let settings = updateSettings("install-now") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        suite.set(false, forKey: "updatesAutomatically")
        let newer = AppVersion("1.2.0")!
        let github = FakeGitHub(release("1.2.0", file: file), file: file)
        let installer = FakeInstaller()
        let updater = makeUpdater(suite, github, installer, FakeSignatures())
        let flags = IdleFlags()
        updater.isIdle = flags.answer

        updater.checkNow()
        let available = await waitUntil(5) { updater.status == .available(newer) }
        check("with updating by itself off, Check Now only says there is a new version, and offers Install Now",
              available && updater.canInstallNow && github.downloads == 0, otherwise: "\(updater.status)")
        updater.installNow()
        let waiting = await waitUntil(10) { updater.status == .waitingToInstall(newer) }
        check("Install Now downloads it, and it then waits only for nothing to be going on",
              waiting && flags.asked.last == false && installer.staged == 0, otherwise: "\(updater.status)")

        // GitHub takes it back. Install Now was for that version only.
        github.release = release("1.1.0", file: file)
        updater.checkNow()
        let upToDate = await waitUntil(5) { updater.status == .upToDate }
        github.release = release("1.3.0")
        updater.checkNow()
        let found = await waitUntil(5) { updater.status == .available(AppVersion("1.3.0")!) }
        check("a version taken back is let go of, and a newer one found later waits to be asked for",
              upToDate && found && updater.ready == nil && github.downloads == 1 && installer.staged == 0,
              otherwise: "\(updater.status), \(github.downloads) downloads")
        flags.idle = true
        updater.tick()
        await snooze(0.3)
        check("nothing is installed without Install Now", installer.staged == 0 && updater.status == .available(AppVersion("1.3.0")!))
    }

    // MARK: Updating by itself switched off while the copy is made

    private func testSwitchingOffWhileInstalling(_ file: URL) async {
        guard let settings = updateSettings("switch-off") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let github = FakeGitHub(release("1.2.0", file: file), file: file)
        let installer = FakeInstaller()
        let updater = makeUpdater(suite, github, installer, FakeSignatures())
        let flags = IdleFlags()
        updater.isIdle = flags.answer
        updater.checkNow()
        let waiting = await waitUntil(10) { updater.status == .waitingToInstall(newer) }
        installer.duringStage = { [weak updater] in
            updater?.setAutomatic(false)
            flags.idle = false
        }
        flags.idle = true
        updater.tick()
        let discarded = await waitUntil(5) { installer.discarded == 1 }
        check("switched off while the copy is made, with Wingsuit busy again: the copy goes, and Settings says it is ready to install",
              waiting && discarded && installer.marks.isEmpty && installer.quits == 0 && updater.status == .readyToInstall(newer),
              otherwise: "\(updater.status)")
        flags.idle = true
        updater.tick()
        await snooze(0.3)
        check("and it isn't installed by itself any more", installer.staged == 1 && installer.marks.isEmpty)
    }

    // MARK: A file refused isn't downloaded again by itself

    private func testRefusedUpdates(_ file: URL) async {
        guard let settings = updateSettings("refused") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let github = FakeGitHub(release("1.2.0", file: file), file: file)
        let installer = FakeInstaller()
        let signatures = FakeSignatures()
        signatures.matches.withValue { $0 = false }
        let updater = makeUpdater(suite, github, installer, signatures)
        updater.isIdle = { _ in true }

        updater.checkNow()
        let refused = await waitUntil(10) { updater.status == .problem(.wrongSignature(newer)) }
        check("an update not signed like the running Wingsuit is refused, and Settings offers to try again",
              refused && updater.canInstallNow && github.downloads == 1 && installer.staged == 0, otherwise: "\(updater.status)")
        check("and its download goes", !FileManager.default.fileExists(atPath: UpdatePaths.folder(for: newer).path))
        updater.checkNow()
        let checked = await waitUntil(5) { !updater.status.isWorking && github.checks == 2 }
        check("the next check doesn't download that file again, and says why",
              checked && github.downloads == 1 && updater.status == .problem(.wrongSignature(newer)) && updater.canInstallNow,
              otherwise: "\(updater.status), \(github.downloads) downloads")
        let reopened = makeUpdater(suite, github, installer, signatures)
        check("Wingsuit remembers it when it opens again", reopened.refused?.version == newer
              && reopened.refused?.problem == .wrongSignature(newer))

        github.release = release("1.2.0", file: file, identifier: 2)
        updater.checkNow()
        let uploadedAgain = await waitUntil(10) { github.downloads == 2 && !updater.status.isWorking }
        check("a file uploaded again is downloaded again", uploadedAgain && updater.status == .problem(.wrongSignature(newer)),
              otherwise: "\(updater.status), \(github.downloads) downloads")

        signatures.matches.withValue { $0 = true }
        updater.installNow()
        let installed = await waitUntil(10) { installer.quits == 1 }
        check("Try Again downloads it again, and installs it once it checks out",
              installed && github.downloads == 3 && updater.refused == nil, otherwise: "\(updater.status)")
    }

    // MARK: A damaged download

    private func testDamagedDownload() async {
        guard let settings = updateSettings("damaged") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let garbage = root.appendingPathComponent("damaged-Wingsuit-1.2.0.zip")
        try? Data(repeating: 0x41, count: 4096).write(to: garbage)
        let github = FakeGitHub(release("1.2.0", file: garbage), file: garbage)
        let installer = FakeInstaller()
        let updater = makeUpdater(suite, github, installer, FakeSignatures())
        updater.isIdle = { _ in true }
        updater.checkNow()
        let damaged = await waitUntil(10) { updater.status == .problem(.damaged(newer)) }
        check("a download that isn't a zip archive of Wingsuit is refused, and nothing is unpacked or installed",
              damaged && installer.staged == 0 && !FileManager.default.fileExists(atPath: UpdatePaths.folder(for: newer).path),
              otherwise: "\(updater.status)")
        check("Settings doesn't promise to try again by itself",
              !updater.status.text(running: "1.1.0", automatic: true).contains("try again later"))
        updater.checkNow()
        let checked = await waitUntil(5) { !updater.status.isWorking && github.checks == 2 }
        check("and it isn't downloaded again by itself", checked && github.downloads == 1 && updater.status == .problem(.damaged(newer)))
        try? FileManager.default.removeItem(at: garbage)
    }

    // MARK: Opened again as the old version

    private func testFailedInstall(_ file: URL) async {
        guard let settings = updateSettings("failed") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let latest = release("1.2.0", file: file)
        let fingerprint = latest.assets.first?.fingerprint ?? ""
        suite.set("1.2.0", forKey: "updateBeingInstalled")
        suite.set(Date(), forKey: "updateBeingInstalledAt")
        suite.set(true, forKey: "updateBeingInstalledWithChat")
        suite.set(fingerprint, forKey: "updateBeingInstalledFile")
        suite.set(UUID().uuidString, forKey: "updateBeingInstalledMark")
        let github = FakeGitHub(latest, file: file)
        let installer = FakeInstaller()
        let updater = makeUpdater(suite, github, installer, FakeSignatures(),
                                  arguments: ["Wingsuit", AppRelauncher.relaunchFlag, UpdateInstalling.reopenFlag])
        check("opened by the update helper as the old version, Wingsuit says the update didn't install, and opens the chat it had",
              updater.relaunch == .failed(newer) && updater.status == .problem(.installFailed(newer))
                  && updater.openedByHelper && updater.reopensChat)
        check("it remembers that file as one that didn't install, and the word left for it goes",
              updater.refused == RefusedUpdate(version: newer, file: fingerprint, problem: .installFailed(newer))
                  && suite.string(forKey: "updateBeingInstalled") == nil && suite.string(forKey: "updateBeingInstalledMark") == nil)
        updater.isIdle = { _ in true }
        updater.checkNow()
        let checked = await waitUntil(5) { !updater.status.isWorking && github.checks == 1 }
        check("so the next check doesn't install it again by itself, and offers Try Again",
              checked && github.downloads == 0 && updater.status == .problem(.installFailed(newer)) && updater.canInstallNow,
              otherwise: "\(updater.status)")
        let byHand = makeUpdater(suite, github, installer, FakeSignatures())
        check("opened by the user, Wingsuit isn't told it was the update helper", !byHand.openedByHelper && !byHand.reopensChat)
    }

    // MARK: Opened as the new version

    private func testUpdatedVersionStarting() {
        guard let settings = updateSettings("updated") else { return }
        defer { settings.discard() }
        let suite = settings.suite
        let newer = AppVersion("1.2.0")!
        let markName = UUID().uuidString
        suite.set("1.2.0", forKey: "updateBeingInstalled")
        suite.set(Date(), forKey: "updateBeingInstalledAt")
        suite.set(markName, forKey: "updateBeingInstalledMark")
        let updater = makeUpdater(suite, FakeGitHub(nil, file: nil), FakeInstaller(), FakeSignatures(), running: "1.2.0",
                                  arguments: ["Wingsuit", AppRelauncher.relaunchFlag, UpdateInstalling.reopenFlag])
        let mark = UpdatePaths.mark(named: markName)
        check("opened as the new version, Wingsuit was updated, and keeps the word left for it until it has started",
              updater.relaunch == .updated(newer) && updater.status == .updated(newer) && updater.hasChatNote
                  && updater.startedMark != nil && updater.startedMark == mark && suite.string(forKey: "updateBeingInstalled") == "1.2.0")
        updater.confirmStarted()
        check("once it has started, it leaves the mark the update helper waits for, and the word goes",
              mark.map { FileManager.default.fileExists(atPath: $0.path) } == true && updater.startedMark == nil
                  && suite.string(forKey: "updateBeingInstalled") == nil && suite.string(forKey: "updateBeingInstalledMark") == nil)
        if let mark { try? FileManager.default.removeItem(at: mark) }
        check("a mark can only be named by a UUID", UpdatePaths.mark(named: "../../x") == nil && UpdatePaths.mark(named: nil) == nil)
    }

    /// In a notification, and in the chat the first time it opens, each with what is new a click away.
    private func testTellingOfUpdate() async {
        guard let settings = updateSettings("told"), let harness = await sharedHarness() else {
            check("the app can be told that it was updated", false)
            return
        }
        defer { settings.discard() }
        let version = AppState.version
        let page = "https://github.com/TTTcad/wingsuit/releases/tag/v\(version)"
        var pages: [String] = []
        settings.suite.set(version, forKey: "updateBeingInstalled")
        settings.suite.set(Date(), forKey: "updateBeingInstalledAt")
        let updated = AppState(defaults: settings.suite), poster = RecordingPoster()
        updated.notifier.poster = poster
        updated.updater.openPage = { pages.append($0.absoluteString) }
        await updated.announceUpdate()
        check("a notification tells of the update, and that a click shows what is new", poster.posted.map(\.id) == [DoneNotifier.updatedID]
              && poster.posted.first?.notice.body == "You’re now using Wingsuit \(version). Click to see what’s new." && updated.updater.hasChatNote,
              otherwise: "\(poster.posted.map(\.notice.body))")
        updated.updateNoticeClicked()
        check("which it does, and then the chat needn't say it any more", pages == [page] && !updated.updater.hasChatNote, otherwise: "\(pages)")

        let state = harness.state, before = state.updater.openPage
        state.updater.openPage = { pages.append($0.absoluteString) }
        state.hidePanel()
        state.updater.setUpdatedForPreview(AppVersion(version)!)
        state.showPanel(focus: false)
        check("opened for the first time, the chat says so, with What’s New beside it",
              state.hint == Hint(text: "Wingsuit was updated to \(version).", action: .whatsNew, isNews: true) && !state.updater.hasChatNote,
              otherwise: state.hint?.text ?? "no remark")
        state.followHint()
        check("which shows it, and is gone then", pages == [page, page] && state.hint == nil, otherwise: "\(pages)")
        state.setHint(Hint(text: "News", action: .whatsNew, isNews: true), seconds: 0.2)
        await snooze(0.5)
        let newsStays = state.hint != nil
        state.setHint(Hint(text: "Trouble", action: .openVoiceSettings), seconds: 0.2)
        await snooze(0.5)
        check("news goes away by itself, and what is to be put right doesn't", !newsStays && state.hint?.text == "Trouble")
        state.setHint(nil)
        state.updater.openPage = before
        state.updater.setStatusForPreview(.notChecked, automatic: state.updater.isAutomatic)
    }

    /// Opened by hand, Wingsuit shows the chat, ready to type in. While the user is away, it must not hold an update back for hours.
    /// Part of the group “panel”: here, the chat never gets the keyboard, as other groups run beside this one.
    func testUpdateWithOpenChat(_ state: AppState) async {
        let before = state.waiting.hands
        defer {
            state.waiting.hands = before
            state.draft = ""
            state.hidePanel()
        }
        state.draft = ""
        state.startNewConversation()
        state.showPanel(focus: true)
        guard await waitUntil(3, { state.panel?.isKey == true && state.items.isEmpty }) else {
            check("the chat opens with the keyboard in it", false)
            return
        }
        let hour = Date().addingTimeInterval(3_600)
        state.waiting.hands = { Hands(sinceKey: 700, sinceClick: 300) }
        check("an update leaves an open chat alone while somebody is at the Mac", !state.isIdleForUpdate(automatic: true, now: hour))
        state.waiting.hands = { Hands(sinceKey: 700, sinceClick: 650) }
        check("but not once nobody has touched the Mac for ten minutes", state.isIdleForUpdate(automatic: true, now: hour),
              otherwise: "phase \(state.phase), voice \(state.voiceState), news \(state.newsWaitsForTheUser)")
        let row = state.addInstantRow(.note("An answer"))
        check("an answer in it is kept for longer", !state.isIdleForUpdate(automatic: true, now: hour))
        state.waiting.hands = { Hands(sinceKey: 90_000, sinceClick: 90_000) }
        check("for a day at most", state.isIdleForUpdate(automatic: true, now: hour))
        if let row { state.changeInstantRow(row, to: nil) }
        state.draft = "Half a request"
        check("nor does it ever take away something half written there", !state.isIdleForUpdate(automatic: true, now: hour))
    }
}

/// Settings of their own, for one Updater in the self-test, thrown away afterwards.
private struct UpdateTestSettings {
    let suite: UserDefaults
    let name: String

    func discard() {
        suite.removePersistentDomain(forName: name)
    }
}

/// GitHub, for the self-test: the release it says is the latest, and the file it hands out for any download.
private final class FakeGitHub: @unchecked Sendable {
    private struct State {
        var release: Release?
        var file: URL?
        var checks = 0
        var downloads = 0
    }

    private let state: Locked<State>

    init(_ release: Release?, file: URL?) {
        state = Locked(State(release: release, file: file))
    }

    var release: Release? {
        get { state.withValue { $0.release } }
        set { state.withValue { $0.release = newValue } }
    }

    var checks: Int { state.withValue { $0.checks } }
    var downloads: Int { state.withValue { $0.downloads } }

    var connection: UpdateConnection {
        UpdateConnection(latestRelease: { _, _ in
            let release = self.state.withValue { state -> Release? in
                state.checks += 1
                return state.release
            }
            guard let release else { throw UpdateProblem.noReleases }
            return release
        }, download: { _, destination, _ in
            let file = self.state.withValue { state -> URL? in
                state.downloads += 1
                return state.file
            }
            guard let file else { throw DownloadFailure.failed }
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.copyItem(at: file, to: destination)
            } catch {
                throw DownloadFailure.failed
            }
        })
    }
}

/// Code signatures, for the self-test: the running Wingsuit is signed, and updates match it or not.
private final class FakeSignatures: Sendable {
    let matches = Locked(true)

    var signatures: UpdateSignatures {
        let answer = matches
        return UpdateSignatures(runningIsSigned: { true }, matchesRunning: { _ in answer.withValue { $0 } })
    }
}

/// The installer, for the self-test: it counts what it is asked to do, and does none of it.
@MainActor
private final class FakeInstaller {
    var staged = 0
    var discarded = 0
    /// The marks the helpers it started were to wait for.
    var marks: [URL] = []
    var quits = 0
    var cleanUps: [URL?] = []
    /// What the user does while the copy is made.
    var duringStage: () -> Void = {}

    var installer: UpdateInstaller {
        UpdateInstaller(replaceability: { .fine },
                        stage: { update in
                            self.staged += 1
                            self.duringStage()
                            return InstallPlan(update: update, current: update.app, staged: update.app)
                        },
                        discard: { _ in self.discarded += 1 },
                        begin: { _, mark in self.marks.append(mark) },
                        quit: { self.quits += 1 },
                        cleanUp: { keeping in
                            self.cleanUps.append(keeping)
                            return true
                        })
    }
}

/// Whether Wingsuit is idle, as the test says, and how the Updater asked.
@MainActor
private final class IdleFlags {
    var idle = false
    /// `automatic`, each time the Updater asked.
    var asked: [Bool] = []

    var answer: (Bool) -> Bool {
        { automatic in
            self.asked.append(automatic)
            return self.idle
        }
    }
}
