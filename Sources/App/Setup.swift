import AppKit
import AVFoundation
import Speech

/// Whether voice input has been allowed.
enum VoicePermission: Equatable {
    case notAsked
    case allowed
    case denied
}

/// Keeps track of everything the app needs before it can help: Claude Code,
/// a signed-in Claude account, and the two macOS permissions.
@MainActor
final class SetupChecker: ObservableObject {
    /// Path of the Claude Code program, once found.
    @Published private(set) var cliPath: String?
    @Published private(set) var cliVersion: String?
    /// How Claude Code got on this Mac, which says how it is updated.
    @Published private(set) var cliInstall = ClaudeCodeInstall.other
    /// Claude Code is looking for a newer version of itself, or installing one: Wingsuit had it do so.
    @Published private(set) var isUpdatingCLI = false
    /// False until the first look for Claude Code has finished.
    @Published private(set) var hasCheckedCLI = false
    /// nil while unknown; a request is still attempted when it cannot be determined.
    @Published private(set) var signedIn: Bool?
    /// A request was turned away for want of a sign-in, although Claude Code says
    /// it is signed in. Until the user has signed in again, this counts as signed out.
    @Published private(set) var signInRejected = false
    /// It was turned away because the account may not use Claude Code, usually for want of a paid plan.
    @Published private(set) var accountLacksPlan = false
    /// Signing in again made no difference.
    @Published private(set) var signInKeepsFailing = false
    @Published private(set) var canSeeScreen = false
    @Published private(set) var canControl = false
    @Published private(set) var voice: VoicePermission = .notAsked

    /// Set once the user has been sent to System Settings for a permission, so
    /// the row can explain what to do there.
    @Published private(set) var askedForScreen: Bool
    @Published private(set) var askedForControl: Bool

    /// Something the user started in Terminal, while its result is awaited.
    enum TerminalTask: Equatable {
        case signIn, update
    }
    @Published private(set) var terminalTask: TerminalTask?

    /// Called when the Claude Code program or the sign-in state changes. The
    /// argument is false if only a newer version has arrived: a Claude Code that
    /// is already running can then carry on.
    var onClaudeChanged: ((_ mustRestart: Bool) -> Void)?

    /// Called when one of the two macOS permissions has been given or taken away.
    var onPermissionsChanged: (() -> Void)?
    /// Called when the microphone and Speech Recognition have been allowed or turned off.
    var onVoiceChanged: (() -> Void)?

    /// Stand-ins for the outside world, used only by the app's self-test: which
    /// program to treat as Claude Code, and what to report for the permissions.
    struct Override {
        var cliPath: String?
        var canSeeScreen: Bool
        var canControl: Bool
        /// Nil: what macOS says.
        var voice: VoicePermission? = nil
        /// Stands in for `claude update`, and says whether it worked. The program is then taken for a
        /// Claude Code that updates itself. Nil: it isn't one.
        var update: (@MainActor () async -> Bool)? = nil
    }
    var override: Override?

    private var isRefreshingCLI = false
    /// The next look at Claude Code asks for its version, also if it looks the same.
    private var versionIsAsked = false
    /// The build of Claude Code that `cliVersion` was read from.
    private var versionFingerprint: String?
    /// The build that was there when `cliWasReplaced` was last asked.
    private var lastSeenBuild: String?
    /// When Claude Code is next to look for a newer version of itself. Nil until it has once.
    private var nextUpdateLook: Date?
    /// How long it waits for that look, if the last one didn't work. Nil if it did.
    private var updateLookWait: TimeInterval?
    /// The user has asked for that look: it comes as soon as nothing is going on.
    private var updateLookAsked = false
    private let openedAt = Date()
    /// The user chose to stay on this version of Claude Code although it is old.
    @Published private var skippedVersion: String?
    /// The user has signed in again since a request was last turned away.
    private var hasSignedInAgain = false
    private var terminalTaskSerial = 0
    /// Path and version of Claude Code when an update was started in Terminal.
    private var updateStartedFrom = ""
    private let defaults: UserDefaults
    private enum Keys {
        static let askedForScreen = "askedForScreen"
        static let askedForControl = "askedForControl"
        static let skippedVersion = "skippedClaudeVersion"
        static let nextUpdateLook = "nextClaudeUpdateLook"
        static let updateLookWait = "claudeUpdateLookWait"
        /// Kept instead of the one above by Wingsuit 1.1.1 and earlier, which looked once a day.
        static let formerUpdateCheck = "lastClaudeUpdateCheck"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        askedForScreen = defaults.bool(forKey: Keys.askedForScreen)
        askedForControl = defaults.bool(forKey: Keys.askedForControl)
        skippedVersion = defaults.string(forKey: Keys.skippedVersion)
        nextUpdateLook = defaults.object(forKey: Keys.nextUpdateLook) as? Date
        updateLookWait = defaults.object(forKey: Keys.updateLookWait) as? TimeInterval
        refreshPermissions()
    }

    // MARK: Summary

    var hasCLI: Bool { cliPath != nil }
    /// Claude Code is there but too old for the newest models, and the user has not chosen to keep it.
    var needsUpdate: Bool { isOutdated && cliVersion != skippedVersion }
    /// Claude Code is too old for the newest models.
    var isOutdated: Bool {
        guard hasCLI, let cliVersion else { return false }
        return !ClaudeLaunch.isVersion(cliVersion, atLeast: ClaudeLaunch.minimumVersion)
    }
    /// Signed in, or at least not known to be signed out.
    var signInSatisfied: Bool { hasCLI && signedIn != false && !signInRejected }
    /// Nothing about Claude Code is waiting to change.
    var claudeIsSettled: Bool { signInSatisfied && signedIn != nil && !needsUpdate && terminalTask == nil }
    var isReady: Bool { signInSatisfied && !needsUpdate && canSeeScreen && canControl }

    /// True when Claude Code is the build that can keep itself up to date, so
    /// new models arrive without the user doing anything.
    var cliUpdatesItself: Bool { hasCLI && cliInstall == .updatesItself }

    static var screenRecordingSettingName: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15
            ? "Screen & System Audio Recording" : "Screen Recording"
    }

    // MARK: macOS permissions

    /// Cheap enough to call every second while the checklist is showing. Never shows a prompt.
    func refreshPermissions() {
        let screen = override?.canSeeScreen ?? ScreenCapturer.hasPermission
        let control = override?.canControl ?? InputController.hasPermission
        let hasChanged = screen != canSeeScreen || control != canControl
        if screen != canSeeScreen { canSeeScreen = screen }
        if control != canControl { canControl = control }
        if hasChanged { onPermissionsChanged?() }

        let newVoice = override?.voice ?? Self.voicePermission()
        if newVoice != voice {
            voice = newVoice
            onVoiceChanged?()
        }
    }

    private static func voicePermission() -> VoicePermission {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let speech = SFSpeechRecognizer.authorizationStatus()
        if microphone == .authorized && speech == .authorized { return .allowed }
        if microphone == .denied || microphone == .restricted || speech == .denied || speech == .restricted { return .denied }
        return .notAsked
    }

    /// The first time, macOS shows its own prompt. After that it stays silent,
    /// so System Settings is opened at the right page instead.
    func requestScreenAccess() {
        if askedForScreen {
            Self.openPrivacySettings("Privacy_ScreenCapture")
        } else {
            _ = CGRequestScreenCaptureAccess()
            askedForScreen = true
            defaults.set(true, forKey: Keys.askedForScreen)
        }
    }

    func requestControlAccess() {
        if askedForControl {
            Self.openPrivacySettings("Privacy_Accessibility")
        } else {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            askedForControl = true
            defaults.set(true, forKey: Keys.askedForControl)
        }
    }

    /// Asks for the microphone and speech recognition, or opens System Settings if they were refused before.
    func requestVoiceAccess() {
        if voice == .denied {
            // Speech recognition is asked about first. If that was refused, the
            // microphone page does not even list Wingsuit yet.
            let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
            Self.openPrivacySettings(microphone == .denied || microphone == .restricted
                ? "Privacy_Microphone" : "Privacy_SpeechRecognition")
            return
        }
        Task {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            _ = await Self.requestSpeechAuthorization()
            self.refreshPermissions()
        }
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    static func openPrivacySettings(_ anchor: String) {
        openFirst(of: [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)",
            "x-apple.systempreferences:com.apple.preference.security?\(anchor)",
        ])
    }

    /// The page with the switch for Dictation.
    static func openKeyboardSettings() {
        openFirst(of: [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.keyboard",
        ])
    }

    private static func openFirst(of addresses: [String]) {
        for address in addresses {
            if let url = URL(string: address), NSWorkspace.shared.open(url) { return }
        }
    }

    // MARK: Claude Code

    /// Finds Claude Code and asks it whether it is signed in. Safe to call often:
    /// overlapping calls are skipped.
    ///
    /// `askingVersion`: it is asked for its version as well, even if the program looks the same as when it
    /// last was. What was found may be a small launcher, such as Volta's, which stays the same when the
    /// Claude Code behind it changes. That look isn't skipped, and is over when this returns.
    func refreshClaude(askingVersion: Bool = false) async {
        if askingVersion {
            versionIsAsked = true
            // A look that is under way may still be at the Claude Code from before.
            while isRefreshingCLI, !Task.isCancelled { await snooze(0.1) }
            guard versionIsAsked else { return }    // one that came after it has asked already
        }
        guard !isRefreshingCLI else { return }
        isRefreshingCLI = true
        defer { isRefreshingCLI = false }
        let asksVersion = versionIsAsked
        versionIsAsked = false

        let previous = (path: cliPath, version: cliVersion, satisfied: signInSatisfied, signedIn: signedIn)

        let path: String?
        if let override { path = override.cliPath } else { path = await Self.findCLI() }

        var version = cliVersion
        var status: Bool?
        if let path {
            // Asking for the version takes a moment, so it is only done for a new build, or when told to.
            let fingerprint = Self.fingerprint(of: path)
            let isNewBuild = versionFingerprint != fingerprint
            if isNewBuild || asksVersion {
                let output = await Subprocess.run(path, ["--version"],
                                                  environment: ClaudeSession.childEnvironment(), timeout: 15)
                let said = output.flatMap { ClaudeLaunch.parseVersion($0.standardOutput) }
                // Without an answer, a new build is asked again next time. One that looks the same keeps its version.
                if said != nil || isNewBuild {
                    version = said
                    versionFingerprint = said == nil ? nil : fingerprint
                }
            }
            let output = await Subprocess.run(path, ["auth", "status"],
                                              environment: ClaudeSession.childEnvironment(), timeout: 20)
            status = output.flatMap { ClaudeLaunch.parseAuthStatus($0.combined) }
        } else {
            version = nil
            versionFingerprint = nil
        }

        // Shown together, so the checklist never flashes a state in between.
        let install = path.map(howInstalled) ?? .other
        if install != cliInstall { cliInstall = install }
        if path != cliPath { cliPath = path }
        if version != cliVersion { cliVersion = version }
        if status != signedIn { signedIn = status }
        let hasReceipt = takeSignInReceipt()
        if signedIn == false {
            if signInRejected { signInRejected = false }    // it now says so itself
        } else if hasReceipt || previous.signedIn == false {
            signInWasRenewed()
        }
        if terminalTask == .update, hasCLI, !isOutdated, updateStartedFrom != "\(cliPath ?? "") \(cliVersion ?? "")" {
            terminalTask = nil
        }
        if !hasCheckedCLI { hasCheckedCLI = true }

        let accountChanged = previous.path != cliPath || previous.satisfied != signInSatisfied
        if accountChanged || previous.version != cliVersion {
            Log.write("Claude Code: \(cliPath ?? "not found"), version \(cliVersion ?? "?"), signed in: \(signedIn.map(String.init) ?? "unknown")")
            onClaudeChanged?(accountChanged)
        }
    }

    /// Different for every build of Claude Code, also when a new one takes the place of the old.
    nonisolated private static func fingerprint(of path: String) -> String {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let attributes = try? FileManager.default.attributesOfItem(atPath: file)
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let number = (attributes?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
        return "\(file) \(date) \(size) \(number)"
    }

    private func howInstalled(_ path: String) -> ClaudeCodeInstall {
        if let override { return override.update == nil ? .other : .updatesItself }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return ClaudeCodeInstall.of(path: path, file: file, home: NSHomeDirectory())
    }

    /// Whether another build has taken the place of the one last looked at, such as when Claude Code
    /// updated itself while the user worked with it in Terminal, or Homebrew updated it. Only once
    /// that same build was there the last time this was asked too, so that one still being put in
    /// place is left alone. Asked every minute; nothing is run for it.
    func cliWasReplaced() -> Bool {
        guard let cliPath, let versionFingerprint, !isRefreshingCLI, !isUpdatingCLI,
              FileManager.default.isExecutableFile(atPath: cliPath) else { return false }
        let build = Self.fingerprint(of: cliPath)
        defer { lastSeenBuild = build }
        return build != versionFingerprint && build == lastSeenBuild
    }

    /// The "Skip" button beside the update.
    func skipUpdate() {
        guard let cliVersion else { return }
        skippedVersion = cliVersion
        defaults.set(cliVersion, forKey: Keys.skippedVersion)
        if terminalTask == .update { terminalTask = nil }
    }

    // MARK: A newer Claude Code

    /// The user checked for updates: Claude Code looks for a newer version of itself too, whenever it
    /// last did, as soon as nothing is going on. Only one that updates itself.
    func askForUpdateLook() {
        guard cliUpdatesItself, !isUpdatingCLI else { return }
        updateLookAsked = true
    }

    /// Whether Claude Code is to look for a newer version of itself now, should nothing be going on.
    /// Only the build that is meant to update itself, and one look at a time, nor while the user updates
    /// it in Terminal: one of the two would fail. Never in the self-test, unless it has a stand-in for
    /// that, nor for snapshots.
    func updateLookIsDue(now: Date = Date()) -> Bool {
        guard cliUpdatesItself, !isUpdatingCLI, !isRefreshingCLI, terminalTask != .update,
              override != nil || (!SafeMode.isOn && AppPaths.testRoot == nil) else { return false }
        return ClaudeCodeUpdates.isDue(now: now, openedAt: openedAt, next: nextUpdateLook, asked: updateLookAsked)
    }

    /// Has Claude Code look for a newer version of itself, and install it, if that is due. New Claude
    /// models need a recent Claude Code, and it only updates itself reliably when someone uses it in
    /// Terminal. What goes wrong is only logged, and tried again: see `ClaudeCodeUpdates.wait`.
    func updateClaudeCodeIfDue(now: Date = Date()) async {
        guard updateLookIsDue(now: now), let cliPath else { return }
        updateLookAsked = false
        isUpdatingCLI = true
        // Now already, should Wingsuit quit before it is over.
        planUpdateLook(at: now.addingTimeInterval(ClaudeCodeUpdates.interval))
        // By a clock that stands still while the Mac is asleep.
        let began = ProcessInfo.processInfo.systemUptime
        let worked: Bool
        if let override {
            worked = await override.update?() ?? false
        } else {
            let output = await Subprocess.run(cliPath, ["update"], environment: ClaudeSession.childEnvironment(),
                                              timeout: ClaudeCodeUpdates.timeLimit)
            worked = output.map { $0.status == 0 && !$0.timedOut } ?? false
            Log.write("Checked for a newer Claude Code (status \(output.map { String($0.status) } ?? "could not run"))")
        }
        if worked {
            keepUpdateLookWait(nil)
        } else {
            let wait = ClaudeCodeUpdates.wait(afterFailing: ProcessInfo.processInfo.systemUptime - began, last: updateLookWait)
            keepUpdateLookWait(wait)
            planUpdateLook(at: Date().addingTimeInterval(wait))
            Log.write("That didn't work; the next one is in \(Int(wait / 60)) minutes")
        }
        await refreshClaude(askingVersion: true)
        isUpdatingCLI = false
    }

    private func planUpdateLook(at date: Date) {
        nextUpdateLook = date
        defaults.set(date, forKey: Keys.nextUpdateLook)
        defaults.removeObject(forKey: Keys.formerUpdateCheck)
    }

    private func keepUpdateLookWait(_ wait: TimeInterval?) {
        guard wait != updateLookWait else { return }
        updateLookWait = wait
        defaults.set(wait, forKey: Keys.updateLookWait)
    }

    // MARK: Signing in

    /// A request was turned away because of the sign-in, whatever Claude Code says about it.
    func noteSignInRejected(lacksPlan: Bool = false) {
        guard !signInRejected, signedIn != false else { return }
        Log.write("Claude Code's sign-in was not accepted\(lacksPlan ? ": this account may not use it" : "")")
        accountLacksPlan = lacksPlan
        signInKeepsFailing = hasSignedInAgain
        signInRejected = true
        onClaudeChanged?(true)
    }

    /// A request was answered, so the sign-in is fine.
    func noteSignInWorks() {
        hasSignedInAgain = false
        if signInKeepsFailing { signInKeepsFailing = false }
    }

    /// Claude has answered something else than a request, such as whether something waited for has happened, although the
    /// sign-in was not accepted before. It works again, as when the user has signed in in their own Terminal.
    func noteSignInAccepted() {
        guard signInRejected else { return }
        Log.write("Claude Code's sign-in is accepted again")
        signInRejected = false
        noteSignInWorks()
        onClaudeChanged?(true)
    }

    /// The "Try Again" button: the next request will show whether the sign-in works now.
    func trySignInAgain() {
        signInWasRenewed()
        onClaudeChanged?(true)
    }

    private func signInWasRenewed() {
        if signInRejected {
            hasSignedInAgain = true
            signInRejected = false
        }
        if terminalTask == .signIn { terminalTask = nil }
    }

    /// Left behind by the sign-in in Terminal when it has succeeded. It is the
    /// only sign of a new sign-in when Claude Code already called itself signed in.
    private static var signInReceipt: URL { AppPaths.supportDirectory.appendingPathComponent("signed-in") }

    private func takeSignInReceipt() -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: Self.signInReceipt.path) else { return false }
        try? manager.removeItem(at: Self.signInReceipt)
        return true
    }

    nonisolated private static func findCLI() async -> String? {
        let manager = FileManager.default
        for candidate in ClaudeLaunch.candidateCLIPaths(home: NSHomeDirectory())
        where manager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        // Somewhere less usual: ask the shell's search path.
        let found = await Subprocess.run("/usr/bin/which", ["claude"],
                                         environment: ClaudeSession.childEnvironment(), timeout: 5)
        if let found, found.status == 0 {
            let path = found.standardOutput.trimmed
            if path.hasPrefix("/"), manager.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    // MARK: Things that happen in Terminal

    /// Opens Terminal and runs Claude Code's own sign-in there. The app never
    /// sees the account's password or sign-in code.
    func signInWithTerminal() {
        try? FileManager.default.removeItem(at: Self.signInReceipt)
        let script = terminalScript(intro: "Signing in to Claude for Wingsuit.",
                                    arguments: ["auth", "login"],
                                    outro: "When it says you are signed in, close this window and go back to Wingsuit.",
                                    receipt: Self.signInReceipt)
        openInTerminal(script, fileName: "Sign in to Claude.command", task: .signIn)
    }

    /// Opens Terminal and installs the Claude Code that can update itself. Not while Wingsuit is having it
    /// update itself already: one of the two would fail.
    func updateClaudeCodeWithTerminal() {
        guard !isUpdatingCLI else { return }
        let script = terminalScript(intro: "Installing the newest Claude Code.",
                                    arguments: ["install"],
                                    outro: "When it has finished, close this window and go back to Wingsuit.")
        openInTerminal(script, fileName: "Update Claude Code.command", task: .update)
    }

    /// A small script that runs Claude Code. With a receipt, it creates that file when Claude Code succeeds.
    func terminalScript(intro: String, arguments: [String], outro: String, receipt: URL? = nil) -> String {
        var command = ([cliPath ?? "claude"] + arguments).map(Self.shellQuoted).joined(separator: " ")
        if let receipt { command += " && /usr/bin/touch " + Self.shellQuoted(receipt.path) }
        return """
        #!/bin/zsh
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        clear
        echo \(Self.shellQuoted(intro))
        echo
        \(command)
        echo
        echo \(Self.shellQuoted(outro))

        """
    }

    private func openInTerminal(_ script: String, fileName: String, task: TerminalTask) {
        guard cliPath != nil else { return }
        let url = AppPaths.supportDirectory.appendingPathComponent(fileName)
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            Log.write("Could not write \(fileName): \(error.localizedDescription)")
            return
        }
        guard NSWorkspace.shared.open(url) else {
            Log.write("Could not open \(fileName) in Terminal")
            return
        }
        if task == .update { updateStartedFrom = "\(cliPath ?? "") \(cliVersion ?? "")" }
        terminalTask = task
        terminalTaskSerial += 1
        let serial = terminalTaskSerial
        Task {
            await snooze(10 * 60)    // by then it is not going to happen
            if self.terminalTaskSerial == serial { self.terminalTask = nil }
        }
    }

    /// Wraps text in single quotes so the shell takes it literally.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func openClaudeCodeDownloadPage() {
        if let url = URL(string: "https://claude.com/product/claude-code") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: For previews and snapshots

    func setStateForPreview(cliPath: String?, version: String?, signedIn: Bool?,
                            canSeeScreen: Bool, canControl: Bool, voice: VoicePermission,
                            askedForScreen: Bool = false, askedForControl: Bool = false,
                            signInRejected: Bool = false, accountLacksPlan: Bool = false, terminalTask: TerminalTask? = nil,
                            install: ClaudeCodeInstall? = nil, isUpdatingCLI: Bool = false) {
        self.signInRejected = signInRejected
        self.accountLacksPlan = accountLacksPlan
        self.terminalTask = terminalTask
        self.cliPath = cliPath
        self.cliInstall = install ?? cliPath.map { ClaudeCodeInstall.of(path: $0, file: $0, home: NSHomeDirectory()) } ?? .other
        self.isUpdatingCLI = isUpdatingCLI
        self.cliVersion = version
        self.hasCheckedCLI = true
        self.signedIn = signedIn
        self.canSeeScreen = canSeeScreen
        self.canControl = canControl
        self.askedForScreen = askedForScreen
        self.askedForControl = askedForControl
        setVoiceForPreview(voice)
    }

    func setVoiceForPreview(_ voice: VoicePermission) {
        guard voice != self.voice else { return }
        self.voice = voice
        onVoiceChanged?()
    }
}
