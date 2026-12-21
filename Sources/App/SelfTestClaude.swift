import AppKit

extension SelfTest {
    /// Claude Code kept ready, less thinking on quick requests, and Auto, with the stand-in for
    /// Claude Code. The chat stays closed throughout, and the keyboard is left alone.
    func testClaudeReadiness() async {
        testMovingToAuto()
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else {
            skip("the stand-in for Claude Code", "it is written in Python, which this Mac does not have")
            return
        }
        let suite = defaultsSuite + "-claude"
        guard let harness = TestHarness(root: root.appendingPathComponent("claude", isDirectory: true), defaultsSuite: suite) else {
            check("the stand-in for Claude Code can be set up", false)
            return
        }
        let state = harness.state
        state.panel = nil    // the chat stays closed
        state.secondsBeforeStartingAgain = 0.5
        state.start(registersHotKey: false)
        _ = await waitUntil(30) { state.setup.hasCheckedCLI }
        if check("the stand-in is taken for Claude Code", state.setup.isReady, "version \(state.setup.cliVersion ?? "?")") {
            await testKeptReady(harness)
            await testSettingsForEachRequest(harness)
            await testWhenClaudeCodeSaysNo(harness)
            await testWhenClaudeCodeIsSlowOrOdd(harness)
            await testConversationsEnding(harness)
            await testClaudeCodeUpdated(harness)
            await testClaudeCodeEnding(harness)
        }
        let pids = harness.launches.compactMap { $0["pid"]?.intValue }
        state.shutDown()
        let gone = await waitUntil(4) { pids.allSatisfy { kill(pid_t($0), 0) != 0 } }
        check("quitting leaves no Claude Code running", gone, otherwise: "\(pids.filter { kill(pid_t($0), 0) == 0 })")
        UserDefaults().removePersistentDomain(forName: suite)
    }

    // MARK: Helpers

    /// The changes of model and of thinking the stand-in was asked for, from the `start`th on.
    private func controls(_ harness: TestHarness, from start: Int) -> [String] {
        harness.controls.dropFirst(start).map { entry in
            let request = entry.request
            switch request["subtype"]?.stringValue {
            case "set_model": return "model " + (request["model"]?.stringValue ?? "?")
            case "apply_flag_settings": return "effort " + (request["settings"]?["effortLevel"]?.stringValue ?? "?")
            default: return request["subtype"]?.stringValue ?? "?"
            }
        }
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// The Claude Code processes started by the stand-in that are still running.
    private func running(_ harness: TestHarness) -> [Int] {
        harness.launches.compactMap { $0["pid"]?.intValue }.filter { kill(pid_t($0), 0) == 0 }
    }

    /// Sends a request with the chat closed and waits for the answer.
    @discardableResult
    private func ask(_ harness: TestHarness, _ words: String, mode: AssistMode = .act) async -> Bool {
        harness.state.draft = ""
        guard harness.state.send(words, mode: mode) else { return false }
        return await waitUntil(10) { harness.state.phase == .idle }
    }

    /// A request that is not quick: it runs over two lines, as the stand-in's scripts do.
    private func fullRequest(_ words: String) -> String {
        TestHarness.request(words, [["say": "Done: \(words)"]])
    }

    /// Waits for a new Claude Code, ready for the next request: with Auto, once it has
    /// switched to each model and back. Returns the number of changes asked for by then.
    private func waitForReadyClaudeCode(_ harness: TestHarness, launches: Int) async -> Int? {
        let controlsBefore = harness.controls.count
        let started = await waitUntil(8) { harness.launches.count == launches + 1 && harness.state.session.isAlive }
        guard started else { return nil }
        if harness.state.modelID == ModelCatalog.autoID {
            let auto = harness.state.autoModels
            guard await waitUntil(5, {
                controls(harness, from: controlsBefore).suffix(2) == ["model \(auto.quick)", "model \(auto.full)"]
                    && harness.state.claudeProcess?.settings.model == auto.full
            }) else { return nil }
        }
        await snooze(0.1)
        return harness.controls.count
    }

    // MARK: Kept ready

    private func testKeptReady(_ harness: TestHarness) async {
        let state = harness.state
        let started = await waitUntil(10) { harness.launches.count == 1 && state.session.isAlive && !state.listedModels.isEmpty }
        let arguments = harness.launchArguments(0)
        check("Claude Code is started as Wingsuit starts, with the chat closed",
              started && state.panel?.isVisible != true, "\(harness.launches.count) started")
        check("it starts on Auto’s stronger model, by its family’s name as Claude Code hasn’t listed its models yet, at the chosen level of thinking",
              value(after: "--model", in: arguments) == "sonnet" && value(after: "--effort", in: arguments) == "medium",
              otherwise: arguments.joined(separator: " "))
        check("Auto is where a new install starts", state.modelID == ModelCatalog.autoID && state.modelTitle == "Auto", state.modelTitle)
        check("Auto’s two models come from Claude Code’s own list",
              state.autoModels == AutoModels(quick: "claude-haiku-5-5", full: "claude-sonnet-5-5", quickTitle: "Haiku 5.5", fullTitle: "Sonnet 5.5"),
              state.autoModels.summary)
        let warmedUp = await waitUntil(5) {
            controls(harness, from: 0) == ["model claude-haiku-5-5", "model claude-sonnet-5-5"]
                && state.claudeProcess?.settings.model == "claude-sonnet-5-5"
        }
        check("ahead of any request, it switches to each model once, and back", warmedUp, otherwise: "\(controls(harness, from: 0))")

        // Nothing closes it for being idle, however long the quiet spell.
        state.quietSecondsBeforeFreshConversation = 1
        let pid = harness.currentPID
        await snooze(3)
        check("a Claude Code no request has used yet is kept, however quiet it is",
              harness.launches.count == 1 && harness.currentPID == pid && running(harness) == [Int(pid)],
              "\(harness.launches.count) started, \(running(harness).count) running")
        state.quietSecondsBeforeFreshConversation = AppState.idleMinutesBeforeFreshStart * 60
    }

    // MARK: Model and thinking for each request

    private func testSettingsForEachRequest(_ harness: TestHarness) async {
        let state = harness.state
        let haiku = "claude-haiku-5-5", sonnet = "claude-sonnet-5-5"
        var asked = harness.controls.count
        /// The changes asked for since the last call.
        func newControls() -> [String] {
            defer { asked = harness.controls.count }
            return controls(harness, from: asked)
        }
        func lastReceived(_ model: String, _ effort: String) -> Bool {
            guard let last = harness.receivedSettings.last else { return false }
            return last.model == model && last.effort == effort
        }
        func received() -> String {
            harness.receivedSettings.last.map { "\($0.model), \($0.effort)" } ?? "nothing"
        }

        // The first request of a conversation decides. Claude Code takes a moment to answer
        // each change here, and reads on meanwhile, the way the real one may.
        var launches = harness.launches.count
        let readBacks = harness.readBacks.count
        let answersBefore = harness.controlAnswers.count
        harness.setControlDelay(0.3)
        var answered = await ask(harness, "open Safari")
        harness.setControlDelay(nil)
        check("a quick request is answered by the Claude Code kept ready", answered && harness.launches.count == launches
              && harness.lastAssistantText == "(no script)", harness.summary())
        var sent = newControls()
        check("for a quick request, Auto switches to Haiku and Claude thinks less", sent == ["model \(haiku)", "effort low"],
              otherwise: "\(sent)")
        let answeredAt = harness.controlAnswers.dropFirst(answersBefore).map(\.at)
        let arrivedAt = harness.receivedTimes.last ?? 0
        check("the request reaches Claude Code only once it has switched",
              lastReceived(haiku, "low") && answeredAt.count == 3 && answeredAt.allSatisfy { $0 <= arrivedAt },
              otherwise: "\(received()); \(answeredAt.filter { $0 <= arrivedAt }.count) of \(answeredAt.count) answers before it")
        check("and Claude Code says how it will run, which agrees",
              harness.readBacks.count == readBacks + 1 && state.claudeProcess?.settings == ClaudeSettings(model: haiku, effort: .low, tier: .quick),
              otherwise: "\(harness.readBacks.count - readBacks) asked; \(state.claudeProcess.map { "\($0.settings)" } ?? "none")")
        check("the header says which model answered", state.modelTitle == "Auto · Haiku 5.5", state.modelTitle)

        answered = await ask(harness, "scroll down")
        sent = newControls()
        check("another quick request changes nothing", answered && sent.isEmpty && lastReceived(haiku, "low"),
              otherwise: "\(sent); \(received())")

        answered = await ask(harness, fullRequest("Plan a trip"))
        sent = newControls()
        check("a bigger request moves up to Sonnet, at the chosen level of thinking",
              answered && sent == ["model \(sonnet)", "effort medium"] && lastReceived(sonnet, "medium"), otherwise: "\(sent); \(received())")
        check("and the header follows", state.modelTitle == "Auto · Sonnet 5.5", state.modelTitle)

        answered = await ask(harness, "open Safari")
        sent = newControls()
        check("a quick request after that thinks less, but stays on Sonnet",
              answered && sent == ["effort low"] && lastReceived(sonnet, "low"), otherwise: "\(sent); \(received())")
        answered = await ask(harness, fullRequest("Compare two flights"))
        sent = newControls()
        check("and the next bigger one thinks fully again", answered && sent == ["effort medium"] && lastReceived(sonnet, "medium"),
              otherwise: "\(sent); \(received())")

        // A new conversation starts on a Claude Code that is ready at once.
        launches = harness.launches.count
        state.startNewConversation()
        guard let readyAt = await waitForReadyClaudeCode(harness, launches: launches) else {
            check("a new conversation gets a Claude Code of its own at once", false, "\(harness.launches.count - launches) started")
            return
        }
        check("a new conversation gets a Claude Code of its own at once", true)
        asked = readyAt
        answered = await ask(harness, fullRequest("Write a letter"))
        sent = newControls()
        check("a bigger first request needs no change at all", answered && sent.isEmpty && lastReceived(sonnet, "medium")
              && harness.launches.count == launches + 1, otherwise: "\(sent); \(received())")

        // With the switch off, every request thinks at the chosen level.
        state.setThinksLessOnQuickRequests(false)
        check("the switch is kept", harness.defaults.object(forKey: ClaudeSettingsKeys.thinksLess) as? Bool == false)
        launches = harness.launches.count
        state.startNewConversation()
        if let ready = await waitForReadyClaudeCode(harness, launches: launches) { asked = ready }
        answered = await ask(harness, "open Safari")
        let quickOne = newControls()
        answered = await ask(harness, fullRequest("Plan a party")) && answered
        let fullOne = newControls()
        check("with “Think less on quick requests” off, the thinking is never changed",
              answered && quickOne == ["model \(haiku)"] && fullOne == ["model \(sonnet)"] && lastReceived(sonnet, "medium"),
              otherwise: "\(quickOne), \(fullOne); \(received())")
        state.setThinksLessOnQuickRequests(true)
        answered = await ask(harness, "scroll down")
        sent = newControls()
        check("turned on again, it counts from the next request on", answered && sent == ["effort low"] && lastReceived(sonnet, "low"),
              otherwise: "\(sent); \(received())")

        // Show me how explains each step, so it always thinks fully.
        launches = harness.launches.count
        state.startNewConversation()
        if let ready = await waitForReadyClaudeCode(harness, launches: launches) { asked = ready }
        answered = await ask(harness, "open Safari", mode: .guide)
        sent = newControls()
        check("in Show me how, a quick request is not treated as one", answered && sent.isEmpty && lastReceived(sonnet, "medium"),
              otherwise: "\(sent); \(received())")

        // A model of the user's own choosing stays; only the thinking changes.
        launches = harness.launches.count
        state.setModel("opus")
        let opusReady = await waitForReadyClaudeCode(harness, launches: launches)
        let arguments = harness.launchArguments(harness.launches.count - 1)
        check("another model starts a Claude Code of its own, with no switching ahead",
              opusReady != nil && value(after: "--model", in: arguments) == "opus" && controls(harness, from: asked).isEmpty,
              otherwise: "\(arguments.prefix(8)); \(controls(harness, from: asked))")
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        let quickOnOpus = newControls()
        let quickReceived = received()
        answered = await ask(harness, fullRequest("Plan a dinner")) && answered
        let fullOnOpus = newControls()
        // The stand-in takes “opus” to be the Opus with the larger memory, as Claude Code lists it.
        check("with a model of your own, quick requests only think less",
              answered && quickOnOpus == ["effort low"] && quickReceived == "claude-opus-5-5[1m], low"
                  && fullOnOpus == ["effort medium"] && lastReceived("claude-opus-5-5[1m]", "medium"),
              otherwise: "\(quickOnOpus) \(quickReceived), \(fullOnOpus) \(received())")
        check("and the header shows that model", state.modelTitle == "Opus 5.5", state.modelTitle)
        launches = harness.launches.count
        state.setModel(ModelCatalog.autoID)
        if let ready = await waitForReadyClaudeCode(harness, launches: launches) { asked = ready }
        check("back on Auto, which starts on its stronger model by the family’s name", state.modelID == ModelCatalog.autoID
              && value(after: "--model", in: harness.launchArguments(harness.launches.count - 1)) == "sonnet")
    }

    // MARK: Turned down or unanswered

    private func testWhenClaudeCodeSaysNo(_ harness: TestHarness) async {
        let state = harness.state
        // It turns the changes down: the request goes ahead as it is.
        var launches = harness.launches.count
        harness.setRefusesControls(true)
        state.startNewConversation()
        _ = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        let refusedWarmUp = await waitUntil(5) { state.claudeProcess?.refusedModels == ["claude-haiku-5-5"] }
        check("a model Claude Code turns down ahead of a request is not asked for again", refusedWarmUp,
              otherwise: "\(state.claudeProcess.map { "\($0.refusedModels)" } ?? "none")")
        var asked = harness.controls.count
        var answered = await ask(harness, "open Safari")
        var sent = controls(harness, from: asked)
        check("when Claude Code turns a change down, the request is still answered",
              answered && harness.lastAssistantText == "(no script)" && sent == ["effort low"]
                  && harness.receivedSettings.last.map { $0.model == "claude-sonnet-5-5" && $0.effort == "medium" } == true,
              otherwise: "\(sent); \(harness.summary(last: 2))")
        asked = harness.controls.count
        answered = await ask(harness, "scroll down")
        check("and it is not asked again", answered && controls(harness, from: asked).isEmpty, otherwise: "\(controls(harness, from: asked))")
        harness.setRefusesControls(false)

        // Claude turns Auto's quick model away: quick requests go to the other one for now.
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        harness.setRefusedModel("claude-haiku-5-5")
        answered = await ask(harness, "open Safari")
        check("when Claude can’t use Auto’s quick model, the bar says what happens next",
              answered && harness.kinds.last == .problem("Claude can't use Haiku 5.5. It may not exist, or your plan may not include it. For now, Auto uses Sonnet 5.5 for every request."),
              harness.summary(last: 1))
        check("and Auto leaves that model alone for now, which Settings says",
              state.autoModels.quick == "claude-sonnet-5-5" && state.modelID == ModelCatalog.autoID
                  && state.autoSkipped == ["claude-haiku-5-5"] && state.autoSkippedTitle == "Haiku 5.5",
              state.autoModels.summary)
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        sent = controls(harness, from: asked)
        check("the next quick request goes to Sonnet, in the same conversation",
              answered && harness.lastAssistantText == "(no script)" && sent == ["model claude-sonnet-5-5"]
                  && harness.receivedSettings.last.map { $0.model == "claude-sonnet-5-5" && $0.effort == "low" } == true,
              otherwise: "\(sent); \(harness.summary(last: 2))")
        check("the step checker never gets Auto as a model name", state.concreteModel == "claude-sonnet-5-5", state.concreteModel)
        harness.setRefusedModel(nil)
        // Picking Auto again in the menu, while it is chosen, gives that model another try at once.
        MenuController(app: state).choose(ModelCatalog.autoID, title: "Auto", mayCostExtra: false)
        check("picking Auto again gives that model another try",
              state.autoModels.quick == "claude-haiku-5-5" && state.autoSkipped.isEmpty && state.autoSkippedTitle == nil
                  && harness.defaults.object(forKey: ClaudeSettingsKeys.autoRefused) == nil, state.autoModels.summary)
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        sent = controls(harness, from: asked)
        check("and the next quick request goes to it, still in the same conversation",
              answered && sent == ["model claude-haiku-5-5"]
                  && harness.receivedSettings.last.map { $0.model == "claude-haiku-5-5" && $0.effort == "low" } == true,
              otherwise: "\(sent); \(harness.summary(last: 2))")
        // Choosing Auto again after another model does the same.
        harness.defaults.set(AutoRefusals.adding("claude-haiku-5-5", to: nil, now: Date()), forKey: ClaudeSettingsKeys.autoRefused)
        launches = harness.launches.count
        state.setModel("opus")
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        launches = harness.launches.count
        state.setModel(ModelCatalog.autoID)
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        check("choosing Auto again gives that model another try",
              state.autoModels.quick == "claude-haiku-5-5" && harness.defaults.object(forKey: ClaudeSettingsKeys.autoRefused) == nil,
              state.autoModels.summary)
        // Nor is it left alone for ever.
        harness.defaults.set(["claude-haiku-5-5": Date().addingTimeInterval(-AutoRefusals.lifetime - 60)], forKey: ClaudeSettingsKeys.autoRefused)
        check("a model turned down long ago is tried again", state.autoSkipped.isEmpty && state.autoModels.quick == "claude-haiku-5-5",
              state.autoModels.summary)
        harness.defaults.removeObject(forKey: ClaudeSettingsKeys.autoRefused)

        // It does not answer: the request waits a moment, then goes ahead.
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        harness.setIgnoresControls(true)
        state.controlTimeout = 1
        asked = harness.controls.count
        let began = Date()
        answered = await ask(harness, "open Safari")
        let took = Date().timeIntervalSince(began)
        sent = controls(harness, from: asked)
        check("when Claude Code does not answer a change, the request goes ahead after a moment",
              answered && harness.lastAssistantText == "(no script)" && sent == ["model claude-haiku-5-5", "effort low"]
                  && took >= 1 && took < 4, otherwise: String(format: "%.1f s; ", took) + "\(sent)")
        asked = harness.controls.count
        let againBegan = Date()
        answered = await ask(harness, fullRequest("Plan a garden"))
        check("and nothing more is asked of that Claude Code, so nothing waits again",
              answered && controls(harness, from: asked).isEmpty && Date().timeIntervalSince(againBegan) < 1,
              otherwise: "\(controls(harness, from: asked))")

        // It takes a while to start up: that is not taken for a missing answer.
        harness.setIgnoresControls(false)
        harness.setStartUpTime(2)
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        sent = controls(harness, from: asked)
        check("a quick request sent while Claude Code starts up still gets Haiku, once it has started",
              answered && sent == ["model claude-haiku-5-5", "effort low"]
                  && harness.receivedSettings.last.map { $0.model == "claude-haiku-5-5" && $0.effort == "low" } == true,
              otherwise: "\(sent); \(harness.summary(last: 2))")
        harness.setStartUpTime(nil)

        // Stopped while it waits for an answer: nothing is sent, and the next request is not held up for long.
        state.controlTimeout = 2
        launches = harness.launches.count
        harness.setIgnoresControls(false)
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        harness.setIgnoresControls(true)
        let receivedBefore = harness.received.count
        let sentStopped = state.send("open Safari", mode: .act)
        await snooze(0.3)
        state.stop()
        let stopped = await waitUntil(2) { state.phase == .idle }
        await snooze(2.5)
        check("a request stopped while Claude Code is being switched never reaches it",
              sentStopped && stopped && harness.received.count == receivedBefore && harness.kinds.last == .note("Stopped."),
              harness.summary(last: 2))
        harness.setIgnoresControls(false)
        state.controlTimeout = 5
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
    }

    // MARK: Slow, or not quite as it says

    private func testWhenClaudeCodeIsSlowOrOdd(_ harness: TestHarness) async {
        let state = harness.state
        let haiku = "claude-haiku-5-5", sonnet = "claude-sonnet-5-5"
        func ran(_ model: String, _ effort: String) -> Bool {
            harness.receivedSettings.last.map { $0.model == model && $0.effort == effort } == true
        }
        func process() -> String {
            state.claudeProcess.map { "\($0.settings.model), \($0.settings.effort), answers \($0.answersControls)" } ?? "none"
        }

        // It answers, but only after the request has stopped waiting: what it says still counts.
        var launches = harness.launches.count
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        state.controlTimeout = 0.5
        harness.setControlDelay(0.8)
        var asked = harness.controls.count
        let answersBefore = harness.controlAnswers.count
        var answered = await ask(harness, "open Safari")
        let ranAsItWas = ran(sonnet, "medium")
        let caughtUp = await waitUntil(5) {
            harness.controlAnswers.count == answersBefore + 3
                && state.claudeProcess.map { $0.answersControls && $0.settings.model == haiku && $0.settings.effort == .low } == true
        }
        check("when Claude Code answers late, the request has gone ahead as it was, and the answers still count",
              answered && ranAsItWas && caughtUp && controls(harness, from: asked) == ["model \(haiku)", "effort low"],
              otherwise: "\(harness.summary(last: 1)); \(process())")
        harness.setControlDelay(nil)
        state.controlTimeout = 5
        asked = harness.controls.count
        answered = await ask(harness, fullRequest("Plan a picnic"))
        check("so a bigger request after that still moves it up to Sonnet",
              answered && controls(harness, from: asked) == ["model \(sonnet)", "effort medium"] && ran(sonnet, "medium"),
              otherwise: "\(controls(harness, from: asked)); \(harness.summary(last: 1))")

        // It leaves a switch made ahead of any request unanswered: a fresh one takes its place, once.
        harness.setIgnoresControls(true)
        state.controlTimeout = 1
        launches = harness.launches.count
        asked = harness.controls.count
        state.startNewConversation()
        let replaced = await waitUntil(8) { harness.launches.count == launches + 2 && state.session.isAlive }
        await snooze(2.5)
        check("when Claude Code leaves a switch made ahead of a request unanswered, a fresh one takes its place, left as it starts",
              replaced && harness.launches.count == launches + 2 && controls(harness, from: asked) == ["model \(haiku)"]
                  && state.claudeProcess?.runs(sonnet, listed: state.listedModels) == true,
              otherwise: "\(harness.launches.count - launches) started; \(controls(harness, from: asked)); \(process())")
        harness.setIgnoresControls(false)
        state.controlTimeout = 5
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        check("and the next request is set up as usual", answered && controls(harness, from: asked) == ["model \(haiku)", "effort low"]
              && ran(haiku, "low"), otherwise: "\(controls(harness, from: asked)); \(harness.summary(last: 1))")
        state.warmUpFailedAt = .distantPast

        // It switches, but answers with its fixed error, which names the model it now runs.
        harness.setFailsAfterSwitch(true)
        launches = harness.launches.count
        state.startNewConversation()
        let warmedUp = await waitForReadyClaudeCode(harness, launches: launches)
        check("a switch answered with an error that names the new model counts as made",
              warmedUp != nil && state.claudeProcess.map { $0.refusedModels.isEmpty && $0.settings.model == sonnet } == true,
              otherwise: process())
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        let quickSent = controls(harness, from: asked)
        let quickRan = ran(haiku, "low")
        asked = harness.controls.count
        answered = await ask(harness, fullRequest("Plan a holiday")) && answered
        check("so a quick request goes to Haiku, and the next bigger one back to Sonnet",
              answered && quickSent == ["model \(haiku)", "effort low"] && quickRan
                  && controls(harness, from: asked) == ["model \(sonnet)", "effort medium"] && ran(sonnet, "medium"),
              otherwise: "\(quickSent), \(controls(harness, from: asked)); \(harness.summary(last: 1))")
        harness.setFailsAfterSwitch(false)

        // It says yes to thinking less, but does not: what it reads back shows it.
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        harness.setIgnoresEffort(true)
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        let firstSent = controls(harness, from: asked)
        check("when Claude Code agrees to think less but does not, Wingsuit knows from what it reads back",
              answered && firstSent == ["model \(haiku)", "effort low"] && ran(haiku, "medium")
                  && state.claudeProcess.map { $0.refusesEffort && $0.settings.effort == .medium } == true,
              otherwise: "\(firstSent); \(process())")
        asked = harness.controls.count
        answered = await ask(harness, fullRequest("Plan a walk")) && answered
        answered = await ask(harness, "scroll down") && answered
        check("and does not ask it again", answered && controls(harness, from: asked) == ["model \(sonnet)"],
              otherwise: "\(controls(harness, from: asked))")
        harness.setIgnoresEffort(false)

        // It says nothing for a long while after it starts: a request waits for it a moment at most.
        state.startUpWait = 1
        harness.setStartUpTime(4)
        launches = harness.launches.count
        state.startNewConversation()
        _ = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        asked = harness.controls.count
        answered = await ask(harness, "open Safari")
        check("a Claude Code that says nothing as it starts gets the request as it is, after a moment",
              answered && controls(harness, from: asked).isEmpty && ran(sonnet, "medium") && state.claudeProcess?.startUpTimedOut == true,
              otherwise: "\(controls(harness, from: asked)); \(harness.summary(last: 1))")
        asked = harness.controls.count
        answered = await ask(harness, "scroll down")
        check("and once it has said something, requests are set up as usual",
              answered && controls(harness, from: asked) == ["model \(haiku)", "effort low"] && ran(haiku, "low"),
              otherwise: "\(controls(harness, from: asked)); \(harness.summary(last: 1))")
        harness.setStartUpTime(nil)
        state.startUpWait = 5

        // It cannot run the chosen model, and ends while the request waits for it to start up.
        let nope = "claude-nope-1"
        harness.setRefusedLaunchModel(nope)
        launches = harness.launches.count
        state.setModel(nope)
        let nopeStarted = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive }
        launches = harness.launches.count
        answered = await ask(harness, "open Safari")
        let said: String
        if case .problem(let text) = harness.kinds.last { said = text } else { said = harness.summary(last: 1) }
        check("when Claude Code ends while a request waits for it, the request says why, and goes back to a model that works",
              nopeStarted && answered && said.hasPrefix("Claude can't use ") && said.hasSuffix(" You're back on Auto.")
                  && state.modelID == ModelCatalog.autoID, said)
        harness.setRefusedLaunchModel(nil)
        _ = await waitForReadyClaudeCode(harness, launches: launches)
    }

    // MARK: A newer Claude Code

    private func testClaudeCodeUpdated(_ harness: TestHarness) async {
        let state = harness.state
        await ask(harness, fullRequest("Before the update"))
        var launches = harness.launches.count
        harness.setVersion("9.9.10")
        state.refreshClaudeSoon()
        let noticed = await waitUntil(8) { state.setup.cliVersion == "9.9.10" }
        await snooze(1)
        check("a newer Claude Code waits until the conversation in progress is over",
              noticed && harness.launches.count == launches && state.session.isAlive, "\(harness.launches.count - launches) started")

        // After a quiet spell, the conversation is over: a fresh one is ready, with the rows still there.
        state.quietSecondsBeforeFreshConversation = 1
        _ = await waitForReadyClaudeCode(harness, launches: launches)
        state.quietSecondsBeforeFreshConversation = AppState.idleMinutesBeforeFreshStart * 60
        launches = harness.launches.count
        harness.setVersion(nil)
        state.refreshClaudeSoon()
        let replaced = await waitForReadyClaudeCode(harness, launches: launches)
        check("one kept ready that has served no request makes way for a newer Claude Code at once, also with rows on screen",
              replaced != nil && !state.items.isEmpty && state.setup.cliVersion == "9.9.9" && state.claudeProcess?.requests == 0,
              "\(harness.launches.count - launches) started, \(state.items.count) rows")
    }

    // MARK: Conversations ending

    private func testConversationsEnding(_ harness: TestHarness) async {
        let state = harness.state
        await ask(harness, fullRequest("Before the quiet"))
        let before = Int(harness.currentPID)
        let launches = harness.launches.count
        let dividers = harness.dividerCount
        state.quietSecondsBeforeFreshConversation = 2
        let replaced = await waitUntil(5) { harness.launches.count == launches + 1 && state.session.isAlive }
        _ = await waitUntil(4) { kill(pid_t(before), 0) != 0 }
        check("after a quiet spell, a fresh Claude Code takes the place of the one that held the conversation",
              replaced && running(harness) == [Int(harness.currentPID)] && Int(harness.currentPID) != before,
              "\(harness.launches.count - launches) started, running \(running(harness))")
        await snooze(4)
        check("and stays, ready, while nothing more is asked", harness.launches.count == launches + 1 && state.session.isAlive,
              "\(harness.launches.count - launches) started")
        state.quietSecondsBeforeFreshConversation = AppState.idleMinutesBeforeFreshStart * 60
        let answered = await ask(harness, fullRequest("After the quiet"))
        check("the next request does not wait for one to start, and begins a new conversation",
              answered && harness.launches.count == launches + 1 && harness.dividerCount == dividers + 1
                  && harness.lastAssistantText == "Done: After the quiet", harness.summary(last: 3))
    }

    // MARK: Claude Code ending by itself

    private func testClaudeCodeEnding(_ harness: TestHarness) async {
        let state = harness.state
        state.automaticRestarts = []

        // It ends between requests: another is started at once.
        var launches = harness.launches.count
        kill(harness.currentPID, SIGKILL)
        var ready = await waitForReadyClaudeCode(harness, launches: launches)
        check("if Claude Code ends by itself, another one is started at once", ready != nil && running(harness).count == 1,
              "\(harness.launches.count - launches) started, \(running(harness).count) running")

        // It ends during a request: the request says so, and another one is started.
        launches = harness.launches.count
        await ask(harness, TestHarness.request("Vanish", [["exit": 0]]))
        let said = harness.kinds.last == .problem("Claude Code stopped unexpectedly. Try again.")
        ready = await waitForReadyClaudeCode(harness, launches: launches)
        check("if it ends during a request, the next one is ready all the same", said && ready != nil,
              "\(harness.summary(last: 1)); \(harness.launches.count - launches) started")

        // One that cannot start is not started over and over.
        launches = harness.launches.count
        harness.setEndsAtStart(true)
        kill(harness.currentPID, SIGKILL)
        _ = await waitUntil(5) { harness.launches.count == launches + 1 }
        await snooze(3)
        check("one that ends as soon as it starts is not started over and over",
              harness.launches.count == launches + 1 && !state.session.isAlive, "\(harness.launches.count - launches) started")
        harness.setEndsAtStart(false)
        var answered = await ask(harness, fullRequest("Try again"))
        check("the next request starts it again, and is answered", answered && harness.lastAssistantText == "Done: Try again",
              harness.summary(last: 2))

        // Once it works again, it is kept ready again: here after a Stop it does not listen to.
        launches = harness.launches.count
        let sent = state.send(TestHarness.request("Stuck", [["say": "Stuck"], ["hang": "deaf"]]), mode: .act)
        _ = await waitUntil(5) { harness.lastAssistantText == "Stuck" }
        state.stop()
        let stopped = await waitUntil(8) { state.phase == .idle }
        ready = await waitForReadyClaudeCode(harness, launches: launches)
        check("once it works again, it is kept ready again, also after a Stop that ended it",
              sent && stopped && ready != nil && running(harness).count == 1,
              "\(harness.launches.count - launches) started, \(running(harness).count) running")

        // Not in a loop, however often it ends.
        state.automaticRestarts = []
        launches = harness.launches.count
        for _ in 0..<ClaudeRestartPolicy.maximumRestarts {
            let count = harness.launches.count
            kill(harness.currentPID, SIGKILL)
            _ = await waitForReadyClaudeCode(harness, launches: count)
        }
        kill(harness.currentPID, SIGKILL)
        await snooze(3)
        check("if it keeps ending, it is started again only a few times",
              harness.launches.count == launches + ClaudeRestartPolicy.maximumRestarts && !state.session.isAlive,
              "\(harness.launches.count - launches) started")
        answered = await ask(harness, fullRequest("Still there"))
        check("and a request still starts one", answered && harness.lastAssistantText == "Done: Still there", harness.summary(last: 2))
    }

    // MARK: Moving to Auto

    private func testMovingToAuto() {
        let suite = defaultsSuite + "-moving"
        func startingModel(stored: String?, moved: Bool = false) -> (model: String, stored: String?, moved: Bool) {
            UserDefaults().removePersistentDomain(forName: suite)
            guard let defaults = UserDefaults(suiteName: suite) else { return ("?", nil, false) }
            if let stored { defaults.set(stored, forKey: "model") }
            if moved { defaults.set(true, forKey: ClaudeSettingsKeys.movedToAuto) }
            let state = AppState(defaults: defaults)
            return (state.modelID, defaults.string(forKey: "model"), defaults.bool(forKey: ClaudeSettingsKeys.movedToAuto))
        }
        var result = startingModel(stored: nil)
        check("a new install starts on Auto", result.model == "auto" && result.moved, "\(result)")
        result = startingModel(stored: "sonnet")
        check("the earlier default, Sonnet, moves to Auto, and that is kept",
              result.model == "auto" && result.stored == "auto" && result.moved, "\(result)")
        result = startingModel(stored: "sonnet", moved: true)
        check("Sonnet chosen again afterwards stays", result.model == "sonnet" && result.stored == "sonnet", "\(result)")
        result = startingModel(stored: "opus")
        check("any other choice stays", result.model == "opus" && result.stored == "opus" && result.moved, "\(result)")
        result = startingModel(stored: "claude-sonnet-5-5")
        check("an exact model typed in stays", result.model == "claude-sonnet-5-5", "\(result)")
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
