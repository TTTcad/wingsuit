import AppKit

/// Stands in for `claude update` in the self-test: counts the looks for a newer Claude Code, and
/// brings one when told to.
@MainActor
private final class StandInLooks {
    private(set) var count = 0
    /// Whether they work out.
    var works = true
    /// They go on until `letGo()`, as while a newer version downloads.
    var holds = false
    /// What they bring.
    var brings: () -> Void = {}
    private var held: [CheckedContinuation<Void, Never>] = []

    func look() async -> Bool {
        count += 1
        if holds { await withCheckedContinuation { held.append($0) } }
        brings()
        return works
    }

    func letGo() {
        holds = false
        let waiting = held
        held = []
        for look in waiting { look.resume() }
    }
}

extension SelfTest {
    /// New Claude models, with a stand-in for Claude Code: the newer Claude Code they come with takes
    /// over, the user is told of them once, and the menu has each model once. The chat shows for some
    /// of it, and the keyboard is left alone.
    func testModels() async {
        guard SafeMode.isOn else {
            skip("new Claude models", "rehearsed in safe mode only")
            return
        }
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else {
            skip("the stand-in for Claude Code", "it is written in Python, which this Mac does not have")
            return
        }
        let suite = defaultsSuite + "-models"
        guard let harness = TestHarness(root: root.appendingPathComponent("models", isDirectory: true), defaultsSuite: suite) else {
            check("the stand-in for Claude Code can be set up", false)
            return
        }
        let state = harness.state
        let looks = StandInLooks()
        let poster = RecordingPoster()
        harness.setModels(Self.formerModels)
        state.setup.override?.update = { await looks.look() }
        state.secondsBeforeStartingAgain = 0.5
        state.start(registersHotKey: false)
        state.notifier.poster = poster
        // Open is seen, also on a Mac whose screen is off.
        state.notifier.chatVisibility = { [panel = harness.panel] in panel.isVisible ? .seen : .closed }
        _ = await waitUntil(30) { state.setup.hasCheckedCLI }
        if check("the stand-in is taken for a Claude Code that updates itself", state.setup.isReady && state.setup.cliUpdatesItself,
                 "version \(state.setup.cliVersion ?? "?")") {
            await testFirstModels(harness, poster)
            await testNewModelsArriving(harness, looks, poster)
            await testModelMenu(harness)
            await testMadeUpModel(harness, poster)
            await testAutoWithoutItsSonnet(harness)
            await testNewerClaudeCodeMeanwhile(harness, poster)
            await testLookingForUpdates(harness, looks)
        }
        harness.panel.hide()
        let pids = harness.launches.compactMap { $0["pid"]?.intValue }
        harness.quit()
        let gone = await waitUntil(4) { pids.allSatisfy { kill(pid_t($0), 0) != 0 } }
        check("quitting leaves no Claude Code running", gone, otherwise: "\(pids.filter { kill(pid_t($0), 0) == 0 })")
        UserDefaults().removePersistentDomain(forName: suite)
    }

    // MARK: What the stand-in lists

    private static func model(_ value: String, _ resolved: String, _ name: String, _ description: String) -> JSONValue {
        ["value": .string(value), "resolvedModel": .string(resolved), "displayName": .string(name), "description": .string(description)]
    }

    /// As on the day before Opus 5.6 and Sonnet 5.6 came out.
    private static let formerModels: JSONValue = [
        model("default", "claude-opus-5-5", "Default (recommended)", "Opus 5.5 · For complex work and everyday tasks"),
        model("opus", "claude-opus-5-5", "Opus 5.5", "For complex work and everyday tasks"),
        model("fable", "claude-fable-5-2", "Fable 5.2", "For your toughest challenges"),
        model("sonnet", "claude-sonnet-5-5", "Sonnet 5.5", "Most efficient for simpler tasks"),
        model("haiku", "claude-haiku-5-5", "Haiku 5.5", "Fastest for quick answers"),
    ]

    /// Then, and `newerStill`, with an Opus 5.7.
    private static let newModels = list(opus: "5-6", "5.6")
    private static let newerStill = list(opus: "5-7", "5.7")

    private static func list(opus: String, _ title: String) -> JSONValue {
        [
            model("default", "claude-opus-\(opus)", "Default (recommended)", "Opus \(title) · For complex work and everyday tasks"),
            model("opus", "claude-opus-\(opus)", "Opus \(title)", "For complex work and everyday tasks"),
            model("claude-opus-5-5", "claude-opus-5-5", "Opus 5.5", "For complex work and everyday tasks"),
            model("fable", "claude-fable-5-2", "Fable 5.2", "For your toughest challenges"),
            model("sonnet", "claude-sonnet-5-6", "Sonnet 5.6", "Most efficient for simpler tasks"),
            model("claude-sonnet-5-5", "claude-sonnet-5-5", "Sonnet 5.5", "Most efficient for simpler tasks"),
            model("haiku", "claude-haiku-5-5", "Haiku 5.5", "Fastest for quick answers"),
            model("claude-haiku-4-5-20251001", "claude-haiku-4-5-20251001", "Haiku 4.5", "Fastest for quick answers"),
        ]
    }

    // MARK: Helpers

    /// The model the stand-in was started with the last time.
    private func startedOn(_ harness: TestHarness) -> String {
        let arguments = harness.launchArguments(harness.launches.count - 1)
        guard let index = arguments.firstIndex(of: "--model"), index + 1 < arguments.count else { return "none" }
        return arguments[index + 1]
    }

    /// Sends a request that is not quick, and waits for the answer.
    private func askFully(_ harness: TestHarness, _ words: String) async -> Bool {
        await turn(harness, words, [["say": .string("Done: \(words)")]]) && harness.lastAssistantText == "Done: \(words)"
    }

    /// Makes a change that starts another Claude Code, and waits for that one.
    private func startsAnother(_ harness: TestHarness, _ change: () -> Void) async -> Bool {
        let launches = harness.launches.count
        change()
        return await waitUntil(8) { harness.launches.count == launches + 1 && harness.state.session.isAlive }
    }

    /// The part of the model menu about the model, above how carefully Claude thinks.
    private func modelMenu(_ state: AppState) -> [NSMenuItem] {
        let menu = NSMenu()
        let menus = MenuController(app: state)
        // It stays until the menu is filled: an optimised build would let it go as soon as it can.
        return withExtendedLifetime(menus) {
            menus.fillModelMenu(menu)
            return Array(menu.items.prefix { !$0.isSeparatorItem })
        }
    }

    /// The models' names, without what they are good for.
    private func names(_ items: [NSMenuItem]) -> [String] { items.map { $0.title.components(separatedBy: "  —  ")[0] } }
    private func ticked(_ items: [NSMenuItem]) -> [String] { names(items.filter { $0.state == .on }) }
    private func earlierVersions(_ state: AppState) -> NSMenuItem? { modelMenu(state).first { $0.title == "Earlier Versions" } }

    /// Whether the menu has a model of that name once, and only that one ticked.
    private func isTickedOnce(_ name: String, _ state: AppState) -> Bool {
        let items = modelMenu(state)
        return ticked(items) == [name] && names(items).filter { $0 == name }.count == 1
    }

    // MARK: The first list

    private func testFirstModels(_ harness: TestHarness, _ poster: RecordingPoster) async {
        let state = harness.state
        let ready = await waitUntil(10) { state.claudeProcess?.settings.model == "claude-sonnet-5-5" && harness.controls.count == 2 }
        check("until Claude Code has listed its models, Auto goes by the families’ names, and by the exact ones after that",
              ready && harness.launches.count == 1 && startedOn(harness) == "sonnet", "started on \(startedOn(harness)), \(state.autoModels.summary)")
        await snooze(1)
        check("the very first list is no news", !state.modelNews.hasNews && state.modelNews.seen["opus"] == [5, 5]
              && state.hint == nil && poster.posted.isEmpty, otherwise: "\(state.modelNews)")
    }

    // MARK: New models arriving

    private func testNewModelsArriving(_ harness: TestHarness, _ looks: StandInLooks, _ poster: RecordingPoster) async {
        let state = harness.state
        let controls = harness.controls.count
        let launches = harness.launches.count
        looks.brings = {
            harness.setModels(Self.newModels)
            harness.setVersion("9.9.10")
        }
        looks.holds = true
        state.checkForUpdates()
        let looking = await waitUntil(5) { looks.count == 1 }
        state.checkForUpdates()
        await snooze(1.5)
        check("Check Now has Claude Code look for a newer version of itself too, one look at a time, which Settings shows",
              looking && looks.count == 1 && state.setup.isUpdatingCLI, "\(looks.count) looks")
        looks.letGo()

        let replaced = await waitUntil(10) { harness.launches.count == launches + 1 && state.listedModels.count == 8 }
        let ready = await waitUntil(5) { state.claudeProcess?.settings.model == "claude-sonnet-5-6" && harness.controls.count == controls + 2 }
        check("a newer Claude Code takes the place of one that has served no request at once, and gets ready on the newest Sonnet",
              replaced && ready && state.setup.cliVersion == "9.9.10" && !state.setup.isUpdatingCLI && looks.count == 1,
              "\(harness.launches.count - launches) started; on \(state.claudeProcess?.settings.model ?? "none")")

        let words = "Claude Opus 5.6 and Sonnet 5.6 are here. Auto now uses Sonnet 5.6."
        let posted = await waitUntil(3) { !poster.posted.isEmpty }
        let notice = poster.posted.first
        check("with the chat closed, a notification tells of the new models, without a sound",
              posted && notice?.id == AppState.newModelsNoticeID && notice?.notice.title == "New Claude models"
                  && notice?.notice.body == words && notice?.notice.playsSound == false, otherwise: "\(poster.posted.map(\.notice))")
        check("and the chat is still to say so, also after a restart", state.hint == nil && AppState.savedModelNews(in: harness.defaults).hasNews)
        state.showPanel(focus: false)
        let told = await waitUntil(3) { state.hint == Hint(text: words, isNews: true) }
        check("the chat says so when it opens", told && poster.withdrawn.contains(AppState.newModelsNoticeID), state.hint?.text ?? "no remark")
        state.setHint(nil)
        state.hidePanel()
        state.showPanel(focus: false)
        await snooze(2.5)
        check("and never again", state.hint == nil && poster.posted.count == 1 && !AppState.savedModelNews(in: harness.defaults).hasNews,
              state.hint?.text ?? "no remark")

        let before = harness.controls.count
        let answered = await askFully(harness, "Plan a trip")
        check("the next request goes to the new model, with no switch to wait for",
              answered && harness.controls.count == before && harness.receivedSettings.last?.model == "claude-sonnet-5-6"
                  && state.modelTitle == "Auto · Sonnet 5.6", "\(harness.receivedSettings.last?.model ?? "none"), \(state.modelTitle)")
    }

    // MARK: The menu

    private func testModelMenu(_ harness: TestHarness) async {
        let state = harness.state
        let all = modelMenu(state)
        var earlier = earlierVersions(state)
        check("the menu has the newest of each kind of model, and the earlier versions apart, newest first",
              names(all) == ["Claude model", "Auto", "Sonnet 5.6", "Opus 5.6", "Haiku 5.5", "Fable 5.2", "Earlier Versions", "Other Model…"]
                  && names(earlier?.submenu?.items ?? []) == ["Sonnet 5.5", "Opus 5.5", "Haiku 4.5"] && earlier?.state == .off,
              otherwise: names(all).joined(separator: " | ") + "; " + names(earlier?.submenu?.items ?? []).joined(separator: " | "))

        var ready = await startsAnother(harness) { state.setModel("claude-opus-5-5") }
        earlier = earlierVersions(state)
        check("an exact earlier version stays the one chosen, and is ticked there",
              ready && startedOn(harness) == "claude-opus-5-5" && state.modelTitle == "Opus 5.5" && ticked(modelMenu(state)) == ["Earlier Versions"]
                  && ticked(earlier?.submenu?.items ?? []) == ["Opus 5.5"], otherwise: "\(ticked(modelMenu(state))), \(state.modelTitle)")
        ready = await startsAnother(harness) { state.setModel("claude-opus-5-6") }
        check("the newest one by its exact name is ticked where it is, and isn’t there twice",
              ready && startedOn(harness) == "claude-opus-5-6" && isTickedOnce("Opus 5.6", state),
              otherwise: names(modelMenu(state)).joined(separator: " | "))
        ready = await startsAnother(harness) { state.setModel("opus[1m]") }
        let beforeAnswer = isTickedOnce("Opus 5.6", state) && state.modelTitle == "Opus 5.6"
        let answered = await askFully(harness, "With a larger memory")
        check("nor is the same with a larger memory, before a request and after",
              ready && startedOn(harness) == "opus[1m]" && beforeAnswer && answered && isTickedOnce("Opus 5.6", state),
              otherwise: names(modelMenu(state)).joined(separator: " | "))
        // Claude Code runs the newest in its place, and says so with the first request.
        ready = await startsAnother(harness) { state.setModel("claude-opus-4-1") }
        let ownLine = isTickedOnce("Opus 4.1", state)
        let answeredToo = await askFully(harness, "With one that is gone")
        check("one that is gone has a line of its own until Claude Code says which one runs in its place",
              ready && ownLine && answeredToo && isTickedOnce("Opus 5.6", state) && !names(modelMenu(state)).contains("Opus 4.1"),
              otherwise: names(modelMenu(state)).joined(separator: " | "))
        ready = await startsAnother(harness) { state.startNewConversation() }
        check("which is remembered", ready && state.resolvedModel == nil && isTickedOnce("Opus 5.6", state) && state.modelTitle == "Opus 5.6",
              otherwise: names(modelMenu(state)).joined(separator: " | "))
        ready = await startsAnother(harness) { state.setModel("opus") }
        check("and by its family’s name, Claude Code picks the newest", ready && startedOn(harness) == "opus" && state.modelTitle == "Opus 5.6"
              && isTickedOnce("Opus 5.6", state), otherwise: state.modelTitle)
        _ = await startsAnother(harness) { state.setModel(ModelCatalog.autoID) }
        _ = await waitUntil(5) { state.claudeProcess?.settings.model == "claude-sonnet-5-6" }
        // Auto is what the next model that can't be used gives way to.
        _ = await askFully(harness, "Back on Auto")
    }

    // MARK: A model there isn't

    /// “Sonnet 56”, typed in for 5.6. Claude Code lists it all the same, for as long as it is started on it.
    private func testMadeUpModel(_ harness: TestHarness, _ poster: RecordingPoster) async {
        let state = harness.state
        let madeUp = "claude-sonnet-56"
        let listed = state.listedModels
        let posted = poster.posted.count
        harness.setRefusedModel(madeUp)
        let ready = await startsAnother(harness) { state.setModel(madeUp) }
        let added = await waitUntil(5) { state.listedModels.count == listed.count + 1 }
        await snooze(1.5)    // new models are told of within a second
        check("a model typed in that doesn’t exist is no news, although Claude Code then lists it",
              ready && added && startedOn(harness) == madeUp && !state.modelNews.hasNews && state.modelNews.seen["sonnet"] == [5, 6]
                  && state.hint == nil && poster.posted.count == posted, otherwise: state.hint?.text ?? "\(state.modelNews.seen)")
        check("while it is chosen, the menu has it, ticked", isTickedOnce("Sonnet 56", state),
              otherwise: names(modelMenu(state)).joined(separator: " | "))

        let launches = harness.launches.count
        _ = await turn(harness, "Plan a trip", [["say": "Never said"]])
        check("once Claude has turned it down, Wingsuit goes back to Auto", state.modelID == ModelCatalog.autoID && harness.kinds.last
              == .problem("Claude can't use Sonnet 56. It may not exist, or your plan may not include it. You're back on Auto."), harness.summary(last: 1))
        // The list still has it as this one starts: Auto must not take it for the newest Sonnet, now or ever after.
        let back = await waitUntil(8) { harness.launches.count == launches + 1 && state.listedModels == listed }
        let answered = await askFully(harness, "Plan it again")
        check("and Auto uses the newest Sonnet there is", back && startedOn(harness) == "sonnet" && answered
              && harness.receivedSettings.last?.model == "claude-sonnet-5-6" && !names(modelMenu(state)).contains("Sonnet 56"),
              otherwise: "started on \(startedOn(harness)); \(state.autoModels.summary); \(harness.summary(last: 1))")
        harness.setRefusedModel(nil)
    }

    // MARK: Auto, with its Sonnet turned down

    private func testAutoWithoutItsSonnet(_ harness: TestHarness) async {
        let state = harness.state
        harness.setRefusedModel("claude-sonnet-5-6")
        _ = await turn(harness, "Compare two flights", [["say": "Never said"]])
        check("when Claude can’t use Auto’s stronger model, the chat says which one Auto uses instead, and Settings that it skips one",
              harness.kinds.last == .problem("Claude can't use Sonnet 5.6. It may not exist, or your plan may not include it. For now, Auto uses Sonnet 5.5 instead.")
                  && state.modelID == ModelCatalog.autoID && state.autoModels.full == "claude-sonnet-5-5" && state.autoSkippedTitle == "Sonnet 5.6",
              otherwise: "\(harness.summary(last: 1)); \(state.autoModels.summary)")
        let launches = harness.launches.count
        var answered = await askFully(harness, "Compare them again")
        check("the next request goes to that one, in the same conversation", answered && harness.launches.count == launches
              && harness.receivedSettings.last?.model == "claude-sonnet-5-5", harness.receivedSettings.last?.model ?? "none")
        let ready = await startsAnother(harness) { state.startNewConversation() }
        answered = await askFully(harness, "Compare two trains")
        check("and so does the next conversation, by its exact name", ready && startedOn(harness) == "claude-sonnet-5-5" && answered
              && harness.receivedSettings.last?.model == "claude-sonnet-5-5", "started on \(startedOn(harness))")
        harness.setRefusedModel(nil)
        state.retryAutoModels()
        answered = await askFully(harness, "Compare two buses")
        check("until it is given another try", answered && state.autoSkippedTitle == nil && harness.receivedSettings.last?.model == "claude-sonnet-5-6",
              harness.receivedSettings.last?.model ?? "none")
    }

    // MARK: A newer Claude Code during a conversation

    private func testNewerClaudeCodeMeanwhile(_ harness: TestHarness, _ poster: RecordingPoster) async {
        let state = harness.state
        var answered = await askFully(harness, "Before the update")
        var launches = harness.launches.count
        harness.setModels(Self.newerStill)
        harness.setVersion("9.9.11")
        // Not brought by Wingsuit: Claude Code updated itself in Terminal, say.
        let noticed = await waitUntil(3) { state.setup.cliWasReplaced() }
        state.refreshClaudeSoon()
        let known = await waitUntil(8) { state.setup.cliVersion == "9.9.11" }
        await snooze(1.5)
        check("another build is noticed, whoever put it there", noticed && known && !state.setup.cliWasReplaced())
        answered = await askFully(harness, "After the update") && answered
        check("a conversation carries on with the Claude Code it has", answered && harness.launches.count == launches
              && state.listedModels.count == 8 && state.modelNews.seen["opus"] == [5, 6], "\(harness.launches.count - launches) started")

        let postedBefore = poster.posted.count
        let controls = harness.controls.count
        let started = await startsAnother(harness) { state.startNewConversation() }
        let words = "Claude Opus 5.7 is here. Pick it in Settings › Claude."
        let told = await waitUntil(5) { state.hint == Hint(text: words, isNews: true) }
        await snooze(1)
        check("the next one has the new build, and with the chat open, the chat alone tells of its models",
              started && told && poster.posted.count == postedBefore, state.hint?.text ?? "no remark")
        state.setHint(nil)

        // One that comes while a request is still on its way to Claude Code, and is then stopped.
        _ = await waitUntil(5) { harness.controls.count == controls + 2 && state.claudeProcess?.settings.model == "claude-sonnet-5-6" }
        await snooze(0.3)
        state.controlTimeout = 12
        harness.setIgnoresControls(true)
        launches = harness.launches.count
        let received = harness.received.count
        let sent = state.send("open Safari", mode: .act)    // quick: it waits for the switch to Haiku
        harness.setVersion("9.9.12")
        state.refreshClaudeSoon()
        let came = await waitUntil(2.5) { state.setup.cliVersion == "9.9.12" }
        let onItsWay = state.phase == .working && harness.launches.count == launches
        state.stop()
        harness.setIgnoresControls(false)
        let replaced = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        check("one that comes while a request is on its way takes over all the same, should that request never go",
              sent && came && onItsWay && replaced && harness.received.count == received,
              "\(harness.launches.count - launches) started, \(harness.received.count - received) received")
        state.controlTimeout = 5
        state.draft = ""
    }

    // MARK: Looking for updates

    private func testLookingForUpdates(_ harness: TestHarness, _ looks: StandInLooks) async {
        let state = harness.state
        let setup = state.setup
        looks.brings = {}
        /// In how many seconds the next look is due.
        func next() -> TimeInterval { (harness.defaults.object(forKey: "nextClaudeUpdateLook") as? Date)?.timeIntervalSinceNow ?? 0 }
        func looked(_ count: Int) async -> Bool { await waitUntil(6) { looks.count == count && !setup.isUpdatingCLI } }

        var count = looks.count
        let sent = state.send(TestHarness.request("Busy", [["sleep": 1.5], ["say": "Not any more"]]), mode: .act)
        state.checkForUpdates()
        await snooze(1)
        let waited = state.phase == .working && looks.count == count
        let after = await looked(count + 1)
        check("while Claude works, the look the user asked for waits", sent && waited && after && state.phase == .idle, "\(looks.count - count) looks")
        check("the next one comes by itself, in four hours", abs(next() - ClaudeCodeUpdates.interval) < 60 && !setup.updateLookIsDue()
              && setup.updateLookIsDue(now: Date().addingTimeInterval(ClaudeCodeUpdates.interval + 1)), otherwise: "\(next()) s")

        count = looks.count
        let rows = state.items.count
        looks.works = false
        state.checkForUpdates()
        let failed = await looked(count + 1)
        check("one that goes wrong is tried again sooner, and nothing is said about it",
              failed && abs(next() - ClaudeCodeUpdates.retry) < 60 && state.hint == nil && state.items.count == rows, otherwise: "\(next()) s")
        state.checkForUpdates()
        let failedAgain = await looked(count + 2)
        check("but later and later, if it keeps going wrong, also after a restart",
              failedAgain && abs(next() - 2 * ClaudeCodeUpdates.retry) < 60
                  && harness.defaults.object(forKey: "claudeUpdateLookWait") as? Double == 2 * ClaudeCodeUpdates.retry, otherwise: "\(next()) s")
        // One that works out, and brings a newer Claude Code behind a program that looks the same.
        looks.works = true
        looks.brings = { harness.setVersionBehindLauncher("9.9.13") }
        state.checkForUpdates()
        let worked = await looked(count + 3)
        check("one that works out makes it four hours again, and Claude Code is asked for its version afterwards",
              worked && abs(next() - ClaudeCodeUpdates.interval) < 60 && harness.defaults.object(forKey: "claudeUpdateLookWait") == nil
                  && setup.cliVersion == "9.9.13", otherwise: "\(next()) s, version \(setup.cliVersion ?? "?")")
        looks.brings = {}

        // The user updates it in Terminal, from the checklist.
        let later = Date().addingTimeInterval(ClaudeCodeUpdates.interval * 10)
        func isDue(whileUpdatingInTerminal updating: Bool) -> Bool {
            setup.setStateForPreview(cliPath: harness.cliPath, version: setup.cliVersion, signedIn: true, canSeeScreen: true, canControl: true,
                                     voice: .allowed, terminalTask: updating ? .update : nil, install: .updatesItself)
            return setup.updateLookIsDue(now: later)
        }
        check("no look comes while Claude Code is being updated in Terminal", !isDue(whileUpdatingInTerminal: true) && isDue(whileUpdatingInTerminal: false))

        // One that Homebrew updates, say.
        count = looks.count
        setup.override?.update = nil
        await setup.refreshClaude()
        state.checkForUpdates()
        await snooze(1.5)
        check("a Claude Code that is updated some other way is left alone", !setup.cliUpdatesItself && looks.count == count
              && !setup.updateLookIsDue(now: later))
        // What Volta puts in the place of Claude Code stays the same when Claude Code changes.
        await setup.refreshClaude(askingVersion: true)    // the look just asked for is over by then
        harness.setVersionBehindLauncher("9.9.14")
        await setup.refreshClaude()
        let looksTheSame = setup.cliVersion == "9.9.13"
        state.checkForUpdates()
        let asked = await waitUntil(5) { setup.cliVersion == "9.9.14" }
        check("but Check Now asks it for its version, also if the program looks the same", looksTheSame && asked && looks.count == count,
              "version \(setup.cliVersion ?? "?")")
    }
}
