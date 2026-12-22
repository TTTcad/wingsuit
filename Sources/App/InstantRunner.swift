import AppKit

/// Timers for instant commands such as “set a timer for 5 minutes”. Another part of Wingsuit keeps them, and puts this in
/// `AppState.instantTimers`; until then, such requests go to Claude.
@MainActor
struct InstantTimers {
    /// Starts one. `label`: what it is for, in the user's words; empty for a plain timer. False if it can't: the request
    /// then goes to Claude.
    var start: (_ seconds: Double, _ label: String) -> Bool
    /// Cancels the one that is running, and says how many there were: none or one. Nil if there are more, as only Claude can
    /// ask which one is meant.
    var cancel: () -> Int?
    /// Whether `cancel` is sure to know which one: asked before anything else of the request is done.
    var knowsWhich: () -> Bool = { true }
}

/// Carries out what `InstantParser` understood, on the user's Mac, one command after the other. When it may, and what the
/// chat, the history and Claude hear of it, is in AppState+Instant.swift.
@MainActor
final class InstantRunner {
    /// What came of a request.
    struct Report {
        var language: InstantLanguage
        var lines: [InstantLine] = []
        var failures: [InstantFailure] = []
        /// For the history: a line for each command, but for answers and what is about Wingsuit itself.
        var actions: [HistoryAction] = []
        /// It turned out not to be so simple: Claude gets the request, and hears what was done of it.
        var isForClaude = false
        /// It was stopped before everything was done.
        var wasStopped = false

        var hasFailed: Bool { !failures.isEmpty }

        /// What the user is told: what was done, then what wasn't.
        var text: String {
            var parts = lines.isEmpty ? [] : [InstantWording.text(lines, language)]
            parts += failures.map { InstantWording.text(for: $0, language) }
            if wasStopped { parts.append(language == .french ? "Arrêté." : "Stopped.") }
            return parts.joined(separator: " ")
        }
    }

    private enum Outcome: Equatable {
        case done(InstantDetail)
        case failed(InstantFailure)
        case forClaude
        /// Stopped before it was done.
        case stopped
    }

    // MARK: Parts

    private let input: InputController
    /// What touches the Mac: in the self-test's safe mode, a stand-in that does nothing.
    lazy var hands: InstantHands = SafeMode.isOn ? InstantStandIn() : InstantMacHands(input: input)
    let catalog = InstantAppCatalog()
    let pill = InstantPillController()
    /// What was done lately, for Claude's next request.
    var notes = InstantNotes()

    // Supplied by the app; see `AppState.connectInstantCommands`.
    var offLimitsApps: () -> [String] = { [] }
    /// The off-limits app keys would go to now, if they would.
    var offLimitsAppForKeys: () -> String? = { nil }
    /// Makes sure the app in front has the keyboard, rather than the chat or Settings. False if that can't be done.
    var letGoOfKeyboard: () async -> Bool = { true }
    /// The chat has the keyboard back, if it had it and what was done doesn't go on in the app.
    var keyboardIsFree: (_ goesOnInTheApp: Bool) -> Void = { _ in }
    /// Something in front changes now because the user has asked for it, and the app that comes forward, if one does. Claude may
    /// be at work in the background, where the user's app is kept in front.
    var frontChanges: (_ bundleID: String?) -> Void = { _ in }
    /// Takes the chat out of a picture of the screen that is about to be taken, and puts it back.
    var chatIsInPictures: (Bool) -> Void = { _ in }
    var carryOutOwn: (InstantOwnAction) -> Void = { _ in }
    var timers: () -> InstantTimers? = { nil }
    var region: () -> String = { Locale.current.region?.identifier ?? "US" }
    /// Now; the self-test's own time stands still.
    var now: () -> Date = { Date() }
    var random: (Int, Int) -> Int = { Int.random(in: $0...$1) }
    /// VoiceOver reads out what is said here.
    var voiceOverIsOn: () -> Bool = { !SafeMode.isOn && NSWorkspace.shared.isVoiceOverEnabled }

    // MARK: Bookkeeping

    /// The requests being carried out, by number.
    private var active: Set<Int> = []
    private var lastID = 0
    /// The last request that changed what is in front: the next one waits for it.
    private var lastInFront: Task<Void, Never>?
    /// When Wingsuit last paused music or a video, on the clock below, if nothing has been played since.
    private var pausedAt: Double?

    init(input: InputController) {
        self.input = input
    }

    private static func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    var isRunning: Bool { !active.isEmpty }

    /// Nothing more is done of what is going on: the user pressed Esc, or asked for something else, or the Mac is locked.
    func cancel() {
        active = []
    }

    // MARK: What is understood

    /// `language`: the one to answer in when the words don't tell.
    func context(_ language: InstantLanguage) -> InstantContext {
        let region = region()
        return InstantContext(apps: catalog.apps, region: region, language: language, locale: { Self.locale($0, region: region) })
    }

    /// Numbers and dates as the user has set them, or as they are written in the other language where they live.
    nonisolated static func locale(_ language: InstantLanguage, region: String) -> Locale {
        let current = Locale.current
        if InstantLanguage(identifier: current.language.languageCode?.identifier ?? "en") == language { return current }
        return Locale(identifier: (language == .french ? "fr_" : "en_") + region)
    }

    /// Whether all of it can be done here, as far as can be told now. Not where a shortcut would do something else in the
    /// app in front, for one: Claude looks first.
    func canDo(_ commands: [InstantCommand]) -> Bool {
        var front = hands.appInFront.map { InstantApp(bundleID: $0.bundleID, name: $0.name) }
        for command in commands {
            switch command {
            case .app(.open, let app): front = app
            case .frontApp(let action):
                // The Finder is always there.
                guard let front, action != .quit || front.bundleID.lowercased() != InstantApp.finderID else { return false }
            case .browser:
                guard let browser = hands.usualBrowser else { return false }
                front = browser
            case .website(let site, let browser):
                guard site.url != nil else { return false }
                front = app(for: browser, front) ?? front
            case .search(let search, let browser):
                guard search.url != nil else { return false }
                front = app(for: browser, front) ?? front
            case .folder: front = InstantApp(bundleID: InstantApp.finderID, name: "Finder")
            case .settingsPage(let page):
                guard page.url != nil else { return false }
                front = InstantApp(bundleID: InstantApp.systemSettingsID, name: "System Settings")
            case .window: guard front != nil, hands.canControl else { return false }
            case .page(let action):
                guard let front, hands.canControl else { return false }
                switch action {
                case .scrollUp, .scrollDown: break
                default: guard InstantKeys.forPage(action, in: front.bundleID) != nil else { return false }
                }
            case .media: guard hands.canControl else { return false }
            case .system(let action):
                if [.spotlight, .emoji, .screenshot, .screenshotArea].contains(action), !hands.canControl { return false }
            case .timer(let timer):
                guard let timers = timers(), timer != .cancel || timers.knowsWhich() else { return false }
            case .app, .sound, .brightness, .display, .answer, .wingsuit: break
            }
        }
        return true
    }

    /// The browser a page opens in; `front`: the app in front by then.
    private func app(for browser: InstantBrowser, _ front: InstantApp?) -> InstantApp? {
        switch browser {
        case .named(let app): return app
        case .inFront: return front.flatMap { InstantBrowsers.isBrowser($0.bundleID) ? $0 : nil } ?? hands.usualBrowser
        case .usual: return hands.usualBrowser
        }
    }

    // MARK: Doing it

    /// Carries out `request`, and says what came of it once it is done. Something that needs the app in front waits until
    /// what is still being done there is.
    func start(_ request: InstantRequest, finished: @escaping (Report) -> Void) {
        lastID += 1
        let id = lastID
        active.insert(id)
        let changesTheFront = request.commands.contains { $0.needsTheAppInFront || $0.bringsSomethingForward }
        let before = changesTheFront ? lastInFront : nil
        let task = Task {
            await before?.value
            let report = await self.run(request, id)
            self.active.remove(id)
            finished(report)
        }
        if changesTheFront { lastInFront = task }
    }

    private func run(_ request: InstantRequest, _ id: Int) async -> Report {
        var report = Report(language: request.language)
        /// The app that must be in front for what comes next: the one just opened.
        var expected: InstantApp?
        for (index, command) in request.commands.enumerated() {
            guard active.contains(id) else {
                report.wasStopped = true
                break
            }
            // Meant for an app that didn't open, it would reach another one.
            if report.hasFailed, command.needsTheAppInFront { continue }
            let needsItNext = request.commands.dropFirst(index + 1).first?.needsTheAppInFront ?? false
            let outcome = await carryOut(command, request.language, id: id, expected: &expected, needsItNext: needsItNext)
            switch outcome {
            case .done(let detail):
                if let line = InstantWording.line(for: command, detail, request.language) { report.lines.append(line) }
                if let line = InstantWording.historyLine(for: command, detail) {
                    report.actions.append(HistoryAction(text: line.text, symbol: line.symbol, state: .done))
                }
            case .failed(let failure):
                report.failures.append(failure)
                if let line = InstantWording.historyLine(for: command, .none) {
                    if case .offLimits = failure {
                        report.actions.append(HistoryAction(text: line.text, symbol: line.symbol, state: .notDone))
                    } else {
                        report.actions.append(HistoryAction(text: line.text, symbol: line.symbol, state: .failed))
                    }
                }
            case .forClaude:
                report.isForClaude = true
                report.wasStopped = !active.contains(id)
                return report
            case .stopped:
                report.wasStopped = true
                return report
            }
        }
        // Given up while the last of it came to nothing: Claude isn't to try it after that.
        if report.hasFailed, !active.contains(id) { report.wasStopped = true }
        return report
    }

    /// The app in front that what comes next is for: the one that was just opened, if one was.
    private func front(_ expected: InstantApp?) -> InstantFrontApp? {
        guard let front = hands.appInFront else { return nil }
        guard let expected else { return front }
        return front.bundleID.lowercased() == expected.bundleID.lowercased() ? front : nil
    }

    private func isOffLimits(_ bundleID: String) -> Bool { OffLimits.contains(offLimitsApps(), bundleID) }

    /// The app that will come to the front.
    private func appToCome(for command: InstantCommand, _ expected: InstantApp?) -> String? {
        let front = expected ?? hands.appInFront.map { InstantApp(bundleID: $0.bundleID, name: $0.name) }
        switch command {
        case .app(.open, let app): return app.bundleID
        case .browser: return hands.usualBrowser?.bundleID
        case .website(_, let browser): return app(for: browser, front)?.bundleID
        case .search(let search, let browser):
            let isSpotifys = browser == .usual && search.addressInApp != nil && hands.isInstalled(InstantMediaApps.spotifyID)
            return isSpotifys ? InstantMediaApps.spotifyID : app(for: browser, front)?.bundleID
        case .folder: return InstantApp.finderID
        case .settingsPage: return InstantApp.systemSettingsID
        default: return nil
        }
    }

    private func carryOut(_ command: InstantCommand, _ language: InstantLanguage, id: Int, expected: inout InstantApp?,
                          needsItNext: Bool) async -> Outcome {
        if command.needsTheAppInFront || command.bringsSomethingForward || command.kind == .app { frontChanges(appToCome(for: command, expected)) }
        switch command {
        case .app(.open, let app):
            let outcome = await open(app, id: id, waits: needsItNext)
            if case .done = outcome { expected = app }
            return outcome
        case .app(.quit, let app): return await quit(app.bundleID, app.name, named: false)
        case .app(.hide, let app):
            if isOffLimits(app.bundleID) { return .failed(.offLimits(app.name)) }
            if hands.hide(app.bundleID) { return .done(.none) }
            return .failed(hands.isOpen(app.bundleID) ? .other : .notOpen(app.name))
        case .frontApp(let action):
            guard let front = front(expected) else { return .forClaude }
            if isOffLimits(front.bundleID) { return .failed(.offLimits(front.name)) }
            switch action {
            case .quit: return await quit(front.bundleID, front.name, named: true)
            case .hide: return hands.hide(front.bundleID) ? .done(.app(front.name)) : .failed(.other)
            case .hideOthers: return hands.hideOthers(than: front) ? .done(.none) : .failed(.other)
            }

        case .browser:
            guard let browser = hands.usualBrowser else { return .forClaude }
            let outcome = await open(browser, id: id, waits: needsItNext)
            guard case .done = outcome else { return outcome }
            expected = browser
            return .done(.app(browser.name))
        case .website(let site, let browser):
            guard let address = site.url else { return .forClaude }
            return await go(to: address, in: browser, name: site.name, id: id, expected: &expected, waits: needsItNext)
        case .search(let search, let browser):
            guard let address = search.url else { return .forClaude }
            // Spotify's own app, where it is there.
            if browser == .usual, let inside = search.addressInApp.flatMap(URL.init(string:)), hands.isInstalled(InstantMediaApps.spotifyID) {
                if isOffLimits(InstantMediaApps.spotifyID) { return .failed(.offLimits(search.engine.name)) }
                return await hands.open(inside, in: nil) ? .done(.none) : .failed(.didNotOpen(search.engine.name))
            }
            return await go(to: address, in: browser, name: search.engine.name, id: id, expected: &expected, waits: needsItNext)
        case .folder(let folder):
            if isOffLimits(InstantApp.finderID) { return .failed(.offLimits("Finder")) }
            guard await hands.show(folder) else { return .failed(.didNotOpen(folder.name(in: language))) }
            let finder = InstantApp(bundleID: InstantApp.finderID, name: "Finder")
            expected = finder
            if needsItNext { await waitUntilInFront(finder, id: id, seconds: 3) }
            return .done(.none)
        case .settingsPage(let page):
            if isOffLimits(InstantApp.systemSettingsID) { return .failed(.offLimits("System Settings")) }
            guard let address = page.url, await hands.open(address, in: nil) else { return .failed(.didNotOpen(page.name(in: language))) }
            let settings = InstantApp(bundleID: InstantApp.systemSettingsID, name: "System Settings")
            expected = settings
            if needsItNext { await waitUntilInFront(settings, id: id, seconds: 5) }
            return .done(.none)

        case .sound(let level): return await sound(level)
        case .media(let media): return await play(media)
        case .brightness(let level):
            // At nothing at all, the display is black, and nobody finds the way back.
            guard let now = hands.brightness(),
                  let wanted = level.target(from: now).map({ max($0, 1.0 / 16) }) else { return .failed(.brightnessIsFixed) }
            return hands.setBrightness(wanted) ? .done(.level(wanted)) : .failed(.brightnessIsFixed)
        case .display(let display): return await show(display)

        case .window(let action):
            guard let front = front(expected) else { return expected.map { .failed(.noWindow($0.name)) } ?? .forClaude }
            if isOffLimits(front.bundleID) { return .failed(.offLimits(front.name)) }
            switch await hands.window(action, of: front) {
            case .done: return .done(.none)
            case .noWindow: return .failed(.noWindow(front.name))
            case .stays: return .failed(.windowStays(front.name))
            case .oneDisplay: return .failed(.oneDisplay)
            }
        case .page(let action): return await page(action, expected, id: id)
        case .system(let action): return await system(action, id: id)

        case .answer(let question):
            let facts = await facts(for: question, language)
            return InstantAnswers.text(for: question, facts).map { .done(.answer($0)) } ?? .forClaude
        case .timer(let timer):
            guard let timers = timers() else { return .forClaude }
            switch timer {
            case .start(let seconds, let label): return timers.start(seconds, label) ? .done(.none) : .forClaude
            case .cancel:
                guard let count = timers.cancel() else { return .forClaude }
                return count > 0 ? .done(.count(count)) : .failed(.noTimer)
            }
        case .wingsuit(let action):
            carryOutOwn(action)
            return .done(.none)
        }
    }

    // MARK: Apps and pages

    private func open(_ app: InstantApp, id: Int, waits: Bool) async -> Outcome {
        // The log never says which app that is.
        if isOffLimits(app.bundleID) { return .failed(.offLimits(app.name)) }
        let wasOpen = hands.isOpen(app.bundleID)
        switch await hands.open(app) {
        case .opened: break
        case .refused: return .failed(.wasNotLetOpen(app.name))
        case .failed: return .failed(.didNotOpen(app.name))
        }
        if waits { await waitUntilInFront(app, id: id, seconds: wasOpen ? 3 : 12) }
        return .done(wasOpen ? .wasOpen : .none)
    }

    private func quit(_ bundleID: String, _ name: String, named: Bool) async -> Outcome {
        if isOffLimits(bundleID) { return .failed(.offLimits(name)) }
        switch await hands.quit(bundleID) {
        case .quit: return .done(named ? .app(name) : .none)
        case .asks: return .failed(.asksBeforeQuitting(name))
        case .notOpen: return .failed(.notOpen(name))
        case .takesLong: return .failed(.takesLongToQuit(name))
        }
    }

    private func go(to address: URL, in browser: InstantBrowser, name: String, id: Int, expected: inout InstantApp?, waits: Bool) async -> Outcome {
        let front = hands.appInFront.map { InstantApp(bundleID: $0.bundleID, name: $0.name) }
        let app = app(for: browser, expected ?? front)
        if let app, isOffLimits(app.bundleID) { return .failed(.offLimits(app.name)) }
        guard await hands.open(address, in: browser == .usual ? nil : app) else { return .failed(.didNotOpen(name)) }
        expected = app
        if waits, let app { await waitUntilInFront(app, id: id, seconds: 8) }
        return .done(.none)
    }

    /// Waits until an app that has been opened is in front, with a window: what comes next is for that.
    private func waitUntilInFront(_ app: InstantApp, id: Int, seconds: Double) async {
        let deadline = Self.clock() + seconds
        while Self.clock() < deadline, active.contains(id) {
            if let front = front(app), await hands.hasWindow(front) {
                await snooze(0.15)    // it takes the keyboard a moment later
                return
            }
            await snooze(0.05)
        }
    }

    // MARK: Sound and picture

    private func sound(_ level: InstantLevel) async -> Outcome {
        guard let now = await hands.volume() else { return .failed(.volumeIsFixed) }
        switch level {
        case .mute:
            if await hands.setMuted(true) { return .done(.none) }
            return await hands.setVolume(0) ? .done(.none) : .failed(.volumeIsFixed)
        case .unmute:
            // Turned all the way down, nothing would be heard even so.
            let audible = now.level < 0.01 ? 0.25 : now.level
            let isOn = await hands.setMuted(false)
            if audible != now.level || !isOn, !(await hands.setVolume(audible)) { return .failed(.volumeIsFixed) }
            return .done(.level(audible))
        case .up, .down, .to:
            guard let wanted = level.target(from: now.level), await hands.setVolume(wanted) else { return .failed(.volumeIsFixed) }
            // Turning it down is no reason to be heard again.
            if now.isMuted, case .down = level { _ = await hands.setMuted(true) }
            return .done(.level(wanted))
        }
    }

    private func play(_ media: InstantMedia) async -> Outcome {
        guard let playing = await hands.appsPlaying() else {
            // No telling what plays: only going on to another song does what was asked either way.
            guard media == .next || media == .previous, hands.playerIsOpen else { return .forClaude }
            return hands.press(media == .next ? .next : .previous) ? .done(.none) : .failed(.other)
        }
        let players = playing.map(InstantMediaRules.owner(of:))
        // Not even to pause it.
        if let app = players.first(where: isOffLimits) {
            return .failed(.offLimits(catalog.apps.apps.first { $0.bundleID.lowercased() == app }?.name ?? app))
        }
        let scene = InstantMediaRules.Scene(playing: playing, playerIsOpen: hands.playerIsOpen, pausedAgo: pausedAt.map { Self.clock() - $0 },
                                            frontAppGoesOn: hands.appInFront.map { InstantMediaRules.hasNextOfItsOwn($0.bundleID) } ?? false)
        switch InstantMediaRules.step(for: media, in: scene) {
        case .press(let key):
            guard hands.press(key) else { return .failed(.other) }
            pausedAt = [.pause, .pauseIfPlaying].contains(media) ? Self.clock() : nil
            return .done(.none)
        case .nothingToDo: return .done(.none)
        case .nothingPlaying: return .failed(.nothingPlaying)
        case .forClaude: return .forClaude
        }
    }

    private func show(_ display: InstantDisplay) async -> Outcome {
        switch display {
        case .darkMode(let wanted):
            let isOn = wanted ?? !hands.isDark
            switch await hands.setDark(isOn) {
            case .done: return .done(.darkMode(isOn))
            case .failed: return .failed(.other)
            case .forClaude: return .forClaude
            }
        case .off: return await hands.turnDisplayOff() ? .done(.none) : .failed(.other)
        case .screenSaver: return await hands.startScreenSaver() ? .done(.none) : .failed(.other)
        case .lock: return await hands.lock() ? .done(.none) : .failed(.other)
        }
    }

    // MARK: In the app in front

    /// Lets go of the keyboard for `body`, which presses keys, and gives it back afterwards, stopped or not. Nothing is
    /// pressed while an off-limits app has it, nor once the request has been stopped.
    private func pressing(goesOnInTheApp: Bool, id: Int, _ body: () async -> Outcome) async -> Outcome {
        guard await letGoOfKeyboard() else { return .forClaude }
        defer { keyboardIsFree(goesOnInTheApp) }
        if let app = offLimitsAppForKeys() { return .failed(.offLimits(app)) }
        guard active.contains(id) else { return .stopped }
        return await body()
    }

    private func page(_ action: InstantPageAction, _ expected: InstantApp?, id: Int) async -> Outcome {
        guard let front = front(expected) else { return expected.map { .failed(.noWindow($0.name)) } ?? .forClaude }
        if isOffLimits(front.bundleID) { return .failed(.offLimits(front.name)) }
        return await pressing(goesOnInTheApp: action.goesOnInTheApp, id: id) {
            switch action {
            case .scrollUp(let amount): return await hands.scroll(down: false, amount: amount, in: front) ? .done(.none) : .failed(.other)
            case .scrollDown(let amount): return await hands.scroll(down: true, amount: amount, in: front) ? .done(.none) : .failed(.other)
            case .copy, .cut:
                guard let keys = InstantKeys.forPage(action, in: front.bundleID) else { return .forClaude }
                let before = hands.clipboardCount
                guard await hands.press(keys) else { return .failed(.other) }
                // Whether something was copied shows on the clipboard, a moment later.
                for _ in 0..<20 where hands.clipboardCount == before { await snooze(0.03) }
                return hands.clipboardCount == before ? .failed(.nothingCopied) : .done(.none)
            default:
                guard let keys = InstantKeys.forPage(action, in: front.bundleID) else { return .forClaude }
                return await hands.press(keys) ? .done(.app(front.name)) : .failed(.other)
            }
        }
    }

    private func system(_ action: InstantSystemAction, id: Int) async -> Outcome {
        func result(_ outcome: InstantTry) -> Outcome {
            switch outcome {
            case .done: return .done(.none)
            case .failed: return .failed(.other)
            case .forClaude: return .forClaude
            }
        }
        switch action {
        case .missionControl, .showDesktop, .apps, .screenshotPanel: return result(await hands.system(action))
        case .spotlight, .emoji, .screenshotArea:
            return await pressing(goesOnInTheApp: true, id: id) { result(await hands.system(action)) }
        case .screenshot:
            // The picture is of the user's screen: without the chat, and once the dot and the pill have faded.
            chatIsInPictures(false)
            pill.hide()
            await snooze(0.3)
            defer { chatIsInPictures(true) }
            let outcome = await pressing(goesOnInTheApp: false, id: id) { result(await hands.system(action)) }
            await snooze(0.4)
            return outcome
        }
    }

    // MARK: Facts

    private func facts(for question: InstantQuestion, _ language: InstantLanguage) async -> InstantFacts {
        let region = region()
        var facts = InstantFacts(now: now(), locale: Self.locale(language, region: region), region: region, language: language, random: random)
        switch question {
        case .battery, .charging: facts.battery = hands.battery()
        case .freeSpace: facts.space = await hands.space()
        default: break
        }
        return facts
    }
}

extension InstantPageAction {
    /// What the user does next belongs in the app: typing an address into a new tab, or what to find. After the rest, such
    /// as scrolling, the chat keeps the keyboard if it had it.
    var goesOnInTheApp: Bool {
        switch self {
        case .newTab, .newWindow, .newPrivateWindow, .paste, .cut, .selectAll, .undo, .redo, .save, .find, .print: return true
        default: return false
        }
    }
}
