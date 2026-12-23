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
            await testSayingWhichModel(harness)
            await testModelBesideClaude(harness)
            await testMadeUpModel(harness, poster)
            await testAutoWithoutItsSonnet(harness)
            await testNewerClaudeCodeMeanwhile(harness, poster)
            await testLookingForUpdates(harness, looks)
        }
        // What was to change once Claude is done holds for the next time, if Wingsuit quits before that.
        harness.state.setDoesSimpleThingsInstantly(true)
        _ = harness.state.send(TestHarness.request("Something that isn’t done yet", [["sleep": 20], ["say": "Never said"]]), mode: .act)
        _ = await waitUntil(5) { harness.state.phase == .working && harness.received.last?.contains("isn’t done yet") == true }
        harness.state.draft = "switch to Haiku"
        harness.state.submitDraft()
        _ = await waitUntil(3) { harness.state.nextModel != nil }
        harness.panel.hide()
        let pids = harness.launches.compactMap { $0["pid"]?.intValue }
        harness.quit()
        let gone = await waitUntil(4) { pids.allSatisfy { kill(pid_t($0), 0) != 0 } }
        check("a model asked for while Claude worked is there the next time", UserDefaults(suiteName: suite)?.string(forKey: "model") == "haiku",
              otherwise: UserDefaults(suiteName: suite)?.string(forKey: "model") ?? "none")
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

    // MARK: Asked for by name, and a model there isn't

    /// “Switch to Opus”: Wingsuit does it by itself, and the conversation goes on.
    private func testSayingWhichModel(_ harness: TestHarness) async {
        let state = harness.state
        state.setDoesSimpleThingsInstantly(true)
        defer {
            state.setDoesSimpleThingsInstantly(false)
            state.agreesToExtraCost = nil
            harness.setRefusesControls(false)
        }
        func say(_ words: String) async -> InstantRow? { await self.say(words, harness) }
        func runs(_ model: String) async -> Bool { await waitUntil(5) { state.claudeProcess?.settings.model == model } }

        let launches = harness.launches.count, asked = harness.received.count, controls = harness.controls.count
        let switched = await say("switch to Opus")
        let isLive = await runs("opus")
        check("“switch to Opus” is done at once, without Claude: the running Claude Code goes on with it",
              switched == InstantRow(text: "Switched to Opus 5.6.", state: .done) && state.modelID == "opus" && state.modelTitle == "Opus 5.6" && isLive
                  && harness.received.count == asked && harness.launches.count == launches && harness.controls.count == controls + 1,
              otherwise: "\(switched?.text ?? "nothing"), \(state.modelID), \(harness.launches.count - launches) started, \(harness.controls.count - controls) changes")
        let rows = state.items.count
        let answered = await askFully(harness, "And on Opus")
        let goesOn = !harness.kinds.dropFirst(rows).contains { if case .divider = $0 { return true } else { return false } }
        check("the next request goes to it, in the same conversation", answered && goesOn && harness.launches.count == launches
              && ["opus", "claude-opus-5-6"].contains(harness.receivedSettings.last?.model ?? "none") && isTickedOnce("Opus 5.6", state),
              otherwise: "\(harness.receivedSettings.last?.model ?? "none"), \(harness.launches.count - launches) started; \(harness.summary(last: 3))")
        let again = await say("use the Opus model")
        check("asked for again, it says it is in use already", again?.text == "Already using Opus 5.6.", otherwise: again?.text ?? "nothing")
        let missing = await say("switch to Opus 4.1")
        check("one that isn’t in Claude Code’s list is not switched to, and the line says where its name can be typed",
              missing?.text == "Opus 4.1 isn’t in Claude Code’s list. You can type its name under Model." && missing?.state == .failed && state.modelID == "opus",
              otherwise: "\(missing?.text ?? "nothing"), \(state.modelID)")

        // One that may cost extra: the user is asked once.
        var questions: [String] = [], agrees = false
        state.agreesToExtraCost = { model in
            questions.append(model.title)
            if agrees { state.acceptExtraCost(of: model.id) }
            return agrees
        }
        let declined = await say("switch to Fable")
        check("for a model that may cost extra, the user is asked first, and a no leaves it as it was", questions == ["Fable 5.2"] && state.modelID == "opus"
              && declined?.text == "Still using Opus 5.6.", otherwise: "\(questions), \(state.modelID), \(declined?.text ?? "nothing")")

        // In the middle of what Claude does, there is no such question.
        state.draft = ""
        _ = state.send(TestHarness.request("Something long", [["sleep": 1.5], ["say": "Done with that one."]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("Something long") == true }
        let notNow = await say("switch to Fable")
        check("while Claude works, one that may cost extra has to wait, and no question comes up", notNow?.text.hasPrefix("Fable 5.2 may cost extra") == true
              && notNow?.state == .failed && questions.count == 1 && state.nextModel == nil, otherwise: "\(notNow?.text ?? "nothing"), \(questions)")
        _ = await waitUntil(8) { state.phase == .idle }

        // Where models are what Claude works on, “use Opus” is for Claude.
        _ = state.send(TestHarness.request("Compare the Sonnet model with the others", [["sleep": 1.5], ["say": "Compared."]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("Compare the Sonnet") == true }
        state.draft = "use Haiku instead"
        state.submitDraft()
        await snooze(0.3)
        let isAdded = state.items.contains { $0.isAddition && $0.kind == .user("use Haiku instead") }
        check("while Claude works on something about models, it gets “use Haiku instead”", isAdded && state.nextModel == nil && state.modelID == "opus",
              otherwise: "\(state.nextModel?.title ?? "no other model"), \(harness.summary(last: 3))")
        _ = await waitUntil(12) { state.phase == .idle && !state.instant.isRunning }
        await snooze(0.3)
        _ = await waitUntil(12) { state.phase == .idle }
        agrees = true
        let fable = await say("switch to Fable")
        let isFable = await runs("fable")
        _ = await say("switch to Opus")
        _ = await runs("opus")
        let fableAgain = await say("switch to Fable")
        let back = await say("undo that")
        check("“undo that” goes back to the model before it", back?.text == "Back to Opus 5.6." && state.modelID == "opus", otherwise: "\(back?.text ?? "nothing"), \(state.modelID)")
        _ = await say("switch to Fable")
        check("after a yes it is switched to, and never asked about again", fable?.text == "Switched to Fable 5.2." && isFable
              && fableAgain?.text == "Switched to Fable 5.2." && questions == ["Fable 5.2", "Fable 5.2"], otherwise: "\(questions), \(fable?.text ?? "nothing")")
        _ = await runs("fable")

        // While Claude works, the request under way is left alone.
        state.draft = ""
        _ = state.send(TestHarness.request("Something longer", [["sleep": 1.5], ["say": "Done with that."]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("Something longer") == true }
        let meanwhile = await say("switch to Haiku")
        check("while Claude works, it says that the other model comes after that", meanwhile?.text == "Switching to Haiku 5.5 once Claude is done."
              && state.modelID == "fable" && state.phase == .working, otherwise: "\(meanwhile?.text ?? "nothing"), \(state.modelID)")
        let then = await waitUntil(8) { state.phase == .idle && state.modelID == "haiku" }
        let isHaiku = await runs("haiku")
        check("and then it does", then && isHaiku && state.nextModel == nil && harness.launches.count == launches, otherwise: "\(state.modelID), \(harness.summary(last: 2))")

        // A Claude Code that won't switch makes way for one that is started on that model.
        harness.setRefusesControls(true)
        let started = await startsAnother(harness) {
            state.draft = "switch to Sonnet"
            state.submitDraft()
        }
        check("one that turns the switch down makes way for one started on it", started && startedOn(harness) == "sonnet" && state.modelID == "sonnet",
              otherwise: "started on \(startedOn(harness)), \(state.modelID)")
        harness.setRefusesControls(false)

        // Back on Auto, a conversation that has needed the stronger model keeps it.
        _ = await say("switch to Opus")
        _ = await runs("opus")
        _ = await askFully(harness, "The hard part")
        let auto = await say("switch back to Auto")
        let isBack = await runs("claude-sonnet-5-6")
        check("back on Auto, the running Claude Code goes on with the stronger model at once", isBack && state.claudeProcess?.settings.tier == .full,
              otherwise: "\(state.claudeProcess?.settings.model ?? "none")")
        _ = await say("switch to Fable")
        _ = await runs("fable")
        _ = await askFully(harness, "Something for Fable")
        harness.setRefusesControls(true)
        let another = await startsAnother(harness) {
            state.draft = "switch back to Auto"
            state.submitDraft()
        }
        check("if it won’t, one started for Auto takes its place, and nothing more goes to Fable", another && startedOn(harness) == "sonnet"
              && state.modelID == ModelCatalog.autoID, otherwise: "started on \(startedOn(harness)), \(state.modelID)")
        harness.setRefusesControls(false)
        let onAuto = await askFully(harness, "Back on Auto once more")
        check("“switch back to Auto” does that too", auto?.text == "Switched to Auto." && state.modelID == ModelCatalog.autoID && onAuto
              && harness.receivedSettings.last?.model == "claude-sonnet-5-6", otherwise: "\(auto?.text ?? "nothing"), \(harness.receivedSettings.last?.model ?? "none")")
    }

    /// Types `words`, which are done right here, and returns the line that says so; nil if there is none.
    private func say(_ words: String, _ harness: TestHarness) async -> InstantRow? {
        let state = harness.state, rows = state.items.count
        state.draft = words
        state.submitDraft()
        _ = await waitUntil(3) { !state.instant.isRunning && state.items.count >= rows + 2 }
        for kind in harness.kinds.dropFirst(rows).reversed() { if case .instant(let row) = kind { return row } }
        return nil
    }

    /// What the name of a model is about while something is attached, once Claude has asked something, and while it works.
    private func testModelBesideClaude(_ harness: TestHarness) async {
        let state = harness.state
        state.setDoesSimpleThingsInstantly(true)
        defer { state.setDoesSimpleThingsInstantly(false) }
        /// Types `words`, and tells whether Claude got them.
        func goesToClaude(_ words: String) async -> Bool {
            let asked = harness.received.count
            state.draft = words
            state.submitDraft()
            let came = await waitUntil(5) { harness.received.count > asked && harness.received.last?.contains(words) == true }
            _ = await waitUntil(8) { state.phase == .idle && !state.instant.isRunning }
            return came
        }

        // Something attached waits for what is asked about it.
        let wasOpen = harness.panel.isVisible
        state.showPanel(focus: false)
        _ = await waitUntil(2) { harness.panel.isVisible }
        var passage = Attachment(kind: .selection)
        passage.text = "A passage"
        passage.source = SelectionSource(appName: "TextEdit", processID: 4242, bundleID: "com.apple.TextEdit")
        state.tray.add(passage)
        let asked = harness.received.count
        let switched = await say("switch to Opus", harness)
        check("with something attached, “switch to Opus” is done at once, and what is attached stays", switched?.text == "Switched to Opus 5.6." && state.modelID == "opus"
              && state.tray.attachments.count == 1 && harness.received.count == asked, otherwise: "\(switched?.text ?? "nothing"), \(state.tray.attachments.count) attached")
        let withIt = await goesToClaude("use haiku")
        check("but “use haiku” may be about it, and goes to Claude with it", withIt && state.modelID == "opus" && state.tray.isEmpty, otherwise: "\(state.modelID), \(harness.summary(last: 2))")
        state.tray.clear()
        if !wasOpen { state.hidePanel() }

        // The answer to a question that is open, or a yes to one that isn't, is Claude's.
        _ = await turn(harness, "Something about snow", [["say": "Sure. What style would you like?"]])
        let style = await goesToClaude("use haiku")
        check("“use haiku” is the answer to “What style would you like?”", style && state.modelID == "opus", otherwise: "\(state.modelID), \(harness.summary(last: 2))")
        _ = await turn(harness, "Export the song", [["say": "Which codec should I use?\n- AAC\n- Opus\n- MP3"]])
        let codec = await goesToClaude("use Opus")
        check("so is “use Opus” where a list comes after the question", codec, otherwise: harness.summary(last: 2))
        _ = await turn(harness, "Tidy up my files", [["say": "I found 12 files. Should I rename them all?"]])
        let beside = await say("switch to Haiku", harness)
        let back = await say("undo that", harness)
        check("after a question that wants a yes, “switch to Haiku” is done at once, and so is “undo that”", beside?.text == "Switched to Haiku 5.5." && back?.text == "Back to Opus 5.6."
              && state.modelID == "opus", otherwise: "\(beside?.text ?? "nothing"), \(back?.text ?? "nothing"), \(state.modelID)")
        let yes = await goesToClaude("Yes, and use Haiku")
        check("“Yes, and use Haiku” goes to Claude, with the yes", yes && state.modelID == "opus", otherwise: "\(state.modelID), \(harness.summary(last: 2))")

        // A model that is to come once Claude is done can be taken back until then.
        state.draft = ""
        _ = state.send(TestHarness.request("Something that takes long", [["sleep": 15], ["say": "Never said"]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("that takes long") == true }
        for words in ["cancel that", "undo that"] {
            let waits = await say("switch to Haiku", harness)
            let stays = await say(words, harness)
            check("“\(words)”, right after “switch to Haiku” while Claude works, takes that back, and Claude works on", waits?.text == "Switching to Haiku 5.5 once Claude is done."
                  && stays?.text == "Still using Opus 5.6." && state.nextModel == nil && state.phase == .working, otherwise: "\(waits?.text ?? "nothing"), \(stays?.text ?? "nothing"), \(state.phase)")
        }
        _ = await say("switch to Sonnet", harness)
        _ = await say("switch to Haiku", harness)
        let former = await say("undo that", harness)
        check("the one asked for before it comes next again", former?.text == "Switching to Sonnet 5.6 once Claude is done." && state.nextModel?.id == "sonnet" && state.phase == .working,
              otherwise: "\(former?.text ?? "nothing"), \(state.nextModel?.title ?? "none")")
        let rather = await say("use Haiku instead", harness)
        check("“use Haiku instead” is about the switch then, and not about Claude’s work", rather?.text == "Switching to Haiku 5.5 once Claude is done." && state.nextModel?.id == "haiku",
              otherwise: "\(rather?.text ?? "nothing"), \(state.nextModel?.title ?? "none")")
        state.draft = "cancel"
        state.submitDraft()
        let stopped = await waitUntil(5) { state.phase == .idle }
        check("“cancel” still stops Claude, right after a switch as well", stopped && state.modelID == "haiku" && !harness.summary(last: 3).contains("Never said"),
              otherwise: "\(state.phase), \(state.modelID), \(harness.summary(last: 3))")

        // A question stays open while something runs that came by itself, such as after a timer.
        _ = await turn(harness, "Make a table", [["say": "Should I put Opus or Sonnet in it?"]])
        var later = RequestWords(TestHarness.request("What was to come later", [["sleep": 1.5], ["say": "Did that."]]))
        later.context = "The timer is over."
        _ = state.send(later, mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("What was to come later") == true }
        state.draft = "use Opus"
        state.submitDraft()
        await snooze(0.3)
        let isAdded = state.items.contains { $0.isAddition && $0.kind == .user("use Opus") }
        check("the answer to what Claude asked before that is still Claude’s", isAdded && state.nextModel == nil && state.modelID == "haiku",
              otherwise: "\(state.nextModel?.title ?? "no other model"), \(harness.summary(last: 3))")
        _ = await waitUntil(12) { state.phase == .idle && !state.instant.isRunning }
        await snooze(0.3)
        _ = await waitUntil(12) { state.phase == .idle }

        // Once the user has allowed something, “undo that” may be about that.
        state.draft = ""
        _ = state.send(TestHarness.request("Send the note", [["sleep": 1.5], ["tool": "request_approval", "args": ["action": "Send it"]], ["sleep": 3], ["say": "Sent."]]), mode: .act)
        _ = await waitUntil(5) { state.phase == .working && harness.received.last?.contains("Send the note") == true }
        _ = await say("switch to Opus", harness)
        let asks = await waitUntil(8) { state.approval != nil }
        state.resolveApproval(.allowed)
        state.draft = "undo that"
        state.submitDraft()
        await snooze(0.3)
        let isAboutThat = state.items.contains { $0.isAddition && $0.kind == .user("undo that") }
        check("after an OK, “undo that” goes to Claude, and the switch stays", asks && isAboutThat && state.nextModel?.id == "opus",
              otherwise: "\(asks), \(state.nextModel?.title ?? "no other model"), \(harness.summary(last: 3))")
        _ = await waitUntil(12) { state.phase == .idle && !state.instant.isRunning }
        await snooze(0.3)
        _ = await waitUntil(12) { state.phase == .idle }
        _ = await startsAnother(harness) { state.setModel(ModelCatalog.autoID) }
        _ = await waitUntil(5) { state.claudeProcess?.settings.model == "claude-sonnet-5-6" }
        _ = await askFully(harness, "On Auto again")
    }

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
              == .problem("Claude can’t use Sonnet 56. It may not exist, or your plan may not include it. You’re back on Auto."), harness.summary(last: 1))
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
              harness.kinds.last == .problem("Claude can’t use Sonnet 5.6. It may not exist, or your plan may not include it. For now, Auto uses Sonnet 5.5 instead.")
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
