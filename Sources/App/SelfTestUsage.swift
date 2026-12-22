import AppKit
import SwiftUI

// How much of the user's Claude plan is used, and looking things up on the web, with the stand-in for Claude
// Code: when it is asked, what holds up nothing, what shows in Settings, in the menu and in the chat, and what the
// log and the history never hold. The chat stays closed throughout, and the keyboard is left alone.

extension SelfTest {
    func testPlanUsage() async {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else {
            skip("the stand-in for Claude Code", "it is written in Python, which this Mac does not have")
            return
        }
        let suite = defaultsSuite + "-usage"
        guard let harness = TestHarness(root: root.appendingPathComponent("usage", isDirectory: true), defaultsSuite: suite) else {
            check("the stand-in for Claude Code can be set up", false)
            return
        }
        let state = harness.state
        state.panel = nil    // the chat stays closed
        state.secondsBeforeStartingAgain = 0.5
        state.start(registersHotKey: false)
        _ = await waitUntil(30) { state.setup.hasCheckedCLI }
        if check("the stand-in is taken for Claude Code", state.setup.isReady, "version \(state.setup.cliVersion ?? "?")") {
            await testLookingThingsUp(harness)
            await testWebLookupSwitch(harness)
            await testAskingForPlanUsage(harness)
            await testPlanUsageInSettings(harness)
            await testPlanUsageHoldsUpNothing(harness)
            await testPlanWarnings(harness)
            await testPlanLimitReached(harness)
            await testPlanUsageAndAccounts(harness)
            testNoUsageInTheLog()
        }
        state.shutDown()
        UserDefaults().removePersistentDomain(forName: suite)
    }

    // MARK: Helpers

    /// A word no log may hold, and that the history never adds: what Claude searched for.
    private static let searchedFor = "Zarquon-8842"

    /// What Claude Code answers about the plan, with made-up numbers, graded the way the server does.
    private func planUsage(session: Int? = nil, sessionResets: Double = 3, week: Int? = nil, weekResets: Double = 100, fable: Int? = nil) -> JSONValue {
        func row(_ kind: String, _ group: String, _ used: Int, hours: Double, model: String? = nil) -> JSONValue {
            ["kind": .string(kind), "group": .string(group), "percent": .int(used), "percent_precise": .double(Double(used)),
             "severity": .string(used >= 90 ? "critical" : used >= 75 ? "warning" : "normal"),
             "resets_at": .string(ISO8601DateFormatter().string(from: hour(hours))), "is_active": .bool(model != nil),
             "scope": model.map { ["model": ["id": nil, "display_name": .string($0)], "surface": nil] } ?? nil]
        }
        let rows = [session.map { row("session", "session", $0, hours: sessionResets) },
                    week.map { row("weekly_all", "weekly", $0, hours: weekResets) },
                    fable.map { row("weekly_scoped", "weekly", $0, hours: weekResets, model: "Fable") }].compactMap { $0 }
        return ["rate_limits_available": true, "subscription_type": "max", "rate_limits": ["limits": .array(rows)]]
    }

    /// The full hour about that many hours from when the test began: the same one all along.
    private func hour(_ hours: Double) -> Date {
        Date(timeIntervalSince1970: ((startedAt.timeIntervalSince1970 / 3600).rounded() + hours) * 3600)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Starts another Claude Code by starting a new conversation, or by `change`, and waits until it is ready.
    @discardableResult
    private func freshClaude(_ harness: TestHarness, _ change: (() -> Void)? = nil) async -> Bool {
        let state = harness.state
        let launches = harness.launches.count
        if let change { change() } else { state.startNewConversation() }
        let ready = await waitUntil(8) { harness.launches.count == launches + 1 && state.session.isAlive && state.session.hasAnswered }
        // With Auto, it switches to each model and back ahead of any request.
        if state.modelID == ModelCatalog.autoID {
            _ = await waitUntil(5) { state.claudeProcess?.settings.model == state.autoModels.full }
            await snooze(0.3)
        }
        return ready
    }

    /// Has it asked as soon as that is due, until `wanted` holds of what is known of the plan.
    @discardableResult
    private func waitForPlan(_ harness: TestHarness, _ wanted: (PlanUsage?) -> Bool) async -> Bool {
        await waitUntil(6) {
            harness.state.refreshPlanUsage()
            return wanted(harness.state.planUsage.usage)
        }
    }

    /// How much of the week is used, as far as is known.
    private func week(_ usage: PlanUsage?) -> Int? { usage?.meters.first { $0.kind == "weekly_all" }?.percent }

    /// The line about the plan in the menu bar menu, right under Model, or nil if there is none.
    private func planUsageItem(_ menus: MenuController) -> NSMenuItem? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menus.fillMainMenu(menu, includesShow: false)
        guard let model = menu.items.firstIndex(where: { $0.title == "Model" }), menu.items.indices.contains(model + 1),
              menu.items[model + 1].title != "Settings…" else { return nil }
        return menu.items[model + 1]
    }

    private func notes(_ harness: TestHarness) -> [String] {
        harness.kinds.compactMap { if case .note(let text) = $0 { return text } else { return nil } }
    }

    private func searches(_ harness: TestHarness) -> [(title: String, state: TranscriptItem.ActionState)] {
        harness.kinds.compactMap { if case .action(let title, WebLookup.symbol, let state) = $0 { return (title, state) } else { return nil } }
    }

    // MARK: Looking things up

    /// A request that shows in the chat as `words` alone: what the user said decides how a reply shows, and the script for
    /// the stand-in is none of that.
    private func request(_ words: String, _ steps: JSONValue) -> RequestWords {
        .madeUp(TestHarness.request(words, steps), shown: words)
    }

    /// What the chat shows of Claude's reply to it.
    private func reply(_ harness: TestHarness, to words: String, _ said: String, mode: AssistMode = .answer) async -> String? {
        guard harness.state.send(request(words, [["say": .string(said)]]), mode: mode),
              await waitUntil(10, { harness.state.phase == .idle }) else { return nil }
        return harness.lastAssistantText
    }

    private func testLookingThingsUp(_ harness: TestHarness) async {
        let state = harness.state
        _ = await waitUntil(10) { harness.launches.count == 1 && state.session.hasAnswered }
        let arguments = harness.launchArguments(0)
        check("on at first, Claude Code is started with its web search, allowed without asking, and no other tool of its own",
              state.looksThingsUp && value(after: "--tools", in: arguments) == "WebSearch"
                  && value(after: "--allowedTools", in: arguments) == "mcp__wingsuit,WebSearch",
              otherwise: "\(value(after: "--tools", in: arguments) ?? "none"), \(value(after: "--allowedTools", in: arguments) ?? "none")")
        check("and is told how to use it", value(after: "--system-prompt", in: arguments) == Prompts.system(webLookups: true))

        // While it searches, and afterwards.
        var toolsUsed = harness.toolResults.count
        let sent = state.send(request("When does it open?", [
            ["search": .string("\(Self.searchedFor) opening hours"), "seconds": 1],
            ["say": "It opens at 10, [the museum](https://www.museum.example/visit) says.\n\nSources:\n- [Visit](https://www.museum.example/visit)"],
        ]), mode: .answer)
        let title = "Searching the web for “\(Self.searchedFor) opening hours”"
        let showed = await waitUntil(5) { state.statusLine == title + "…" }
        let running = searches(harness)
        _ = await waitUntil(10) { state.phase == .idle }
        check("a search shows in the status line and as a step in the chat", sent && showed && running.count == 1
              && running.first?.title == title && running.first?.state == .running, otherwise: harness.summary())
        check("which is ticked once it is done", searches(harness).map(\.state) == [.done], otherwise: harness.summary())
        check("the answer shows as plain text, whatever Markdown the tool asked for, and no address is lost",
              harness.lastAssistantText == "It opens at 10, the museum (https://www.museum.example/visit) says.\n\nSource: museum.example",
              otherwise: harness.lastAssistantText ?? "nothing")
        check("nothing of it goes through Wingsuit’s own tools", harness.toolResults.count == toolsUsed)
        let kept = state.history.entries.first
        check("the history keeps that Claude searched, not what for",
              kept?.actions == [HistoryAction(text: "Searched the web", symbol: WebLookup.symbol, state: .done)]
                  && kept?.reply == harness.lastAssistantText, otherwise: "\(kept?.actions.map(\.text) ?? []); \(kept?.reply ?? "no reply")")

        // From then on the tool's order is in the conversation, also when an answer needs no search of its own.
        let list = "\n\nSources:\n- [Visit](https://www.museum.example/visit)"
        let followUp = await reply(harness, to: "And on Sunday?", "On Sundays too.\(list)")
        check("an answer from what was found before shows as plain text too", followUp == "On Sundays too.\n\nSource: museum.example", otherwise: followUp ?? "nothing")
        let link = await reply(harness, to: "What’s the link?", "Here it is: [Visit](https://www.museum.example/visit)\(list)")
        check("asked for the link, Claude gives its address, in the chat and in the history",
              link == "Here it is: Visit (https://www.museum.example/visit)\n\nSources:\n- Visit (https://www.museum.example/visit)"
                  && state.history.entries.first?.reply == link, otherwise: "\(link ?? "nothing"); \(state.history.entries.first?.reply ?? "no history")")
        let corrected = await reply(harness, to: "Correct this: See [the doc](https://docs.example/a).", "See [the docs](https://docs.example/a).")
        check("links the user has written in Markdown come back that way", corrected == "See [the docs](https://docs.example/a).", otherwise: corrected ?? "nothing")
        state.setAdvancesStepsByItself(false)
        let step = await reply(harness, to: "Show me", "Click the button.\(list)\n\n[step 1/2]", mode: .guide)
        check("in Show me how, a step is one with the sources before its mark", step == "Click the button.\n\nSource: museum.example"
              && state.stepIsWaiting && state.stepProgress?.title == "Step 1 of 2", otherwise: "\(step ?? "nothing"); \(state.stepProgress?.title ?? "no step")")
        state.dismissHighlights()
        state.setAdvancesStepsByItself(true)

        // One that fails, and two at once with something done on the Mac.
        toolsUsed = harness.toolResults.count
        let failed = await turn(harness, "Look it up", [["search": "nothing there", "fails": true], ["say": "I couldn't find it."]], mode: .act)
        check("a search that fails says so", failed && searches(harness).last?.state == .failed, otherwise: harness.summary())
        let both = await turn(harness, "Find it and wait", [["search": "one"], ["search": "two"], ["tool": "wait", "args": ["seconds": 0.2]],
                                                               ["say": "Done."]], mode: .act)
        check("in Do it for me, searches and actions go together", both && searches(harness).suffix(2).map(\.state) == [.done, .done]
              && harness.toolResults.count == toolsUsed + 1, otherwise: harness.summary())
        // Some versions of Claude Code ask whether a tool may be used, whatever they were started with.
        await turn(harness, "May you search?", [["permission": "WebSearch"]])
        let mayLookUp = harness.lastAssistantText
        await turn(harness, "May you open pages?", [["permission": "WebFetch"]])
        check("asked whether it may search, the answer is yes, but not for opening pages itself",
              mayLookUp == "PERMISSION allow" && harness.lastAssistantText == "PERMISSION deny",
              otherwise: "\(mayLookUp ?? "nothing"), \(harness.lastAssistantText ?? "nothing")")

        // Stopped while it searches: nothing was done, so the words are there to send again.
        state.draft = ""
        let words = "Stop the search"
        let sentToStop = state.send(TestHarness.request(words, [["search": "something slow", "seconds": 15], ["say": "NOT STOPPED"]]), mode: .act)
        let searching = await waitUntil(5) { state.statusLine.hasPrefix("Searching the web") }
        state.stop()
        let stopped = await waitUntil(8) { state.phase == .idle }
        check("stopped while Claude searches, the request comes to nothing, and its words are back in the text field",
              sentToStop && searching && stopped && searches(harness).last?.state == .stopped && state.draft.hasPrefix(words)
                  && harness.kinds.last == .note("Stopped."), otherwise: "\(harness.summary()); “\(state.draft.prefix(40))”")
        state.draft = ""
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        check("its search is no surprise to the log, which never holds what it was for, or what was found",
              !log.isEmpty && !log.contains("tools that are not Wingsuit") && !log.contains(Self.searchedFor) && !log.contains("opening hours")
                  && !log.contains("museum.example"))

        // Another Claude Code hasn't searched yet: its words are its own.
        await freshClaude(harness)
        let own = await reply(harness, to: "Write one", "Like [this](https://www.museum.example/visit).")
        check("before Claude has searched, its words are left alone", own == "Like [this](https://www.museum.example/visit).", otherwise: own ?? "nothing")
    }

    private func testWebLookupSwitch(_ harness: TestHarness) async {
        let state = harness.state
        // Not while Claude works: it would lose the conversation it is in.
        var launches = harness.launches.count
        await turn(harness, "Busy", [["sleep": 0.6], ["say": "Done"]]) { state.setLooksThingsUp(false) }
        check("the switch can’t be changed while Claude works", state.looksThingsUp && harness.launches.count == launches)

        let restarted = await freshClaude(harness) { state.setLooksThingsUp(false) }
        let arguments = harness.launchArguments(harness.launches.count - 1)
        check("switched off, Claude Code starts again without its search, and isn’t told about it",
              restarted && value(after: "--tools", in: arguments) == "" && value(after: "--allowedTools", in: arguments) == "mcp__wingsuit"
                  && value(after: "--system-prompt", in: arguments) == Prompts.system(webLookups: false),
              otherwise: "\(value(after: "--tools", in: arguments) ?? "none"), \(value(after: "--allowedTools", in: arguments) ?? "none")")
        await turn(harness, "May you search now?", [["permission": "WebSearch"]])
        check("nor allowed to search should it ask", harness.lastAssistantText == "PERMISSION deny", otherwise: harness.lastAssistantText ?? "nothing")
        check("and stays off after a restart", !AppState(defaults: harness.defaults).looksThingsUp)
        launches = harness.launches.count
        state.setLooksThingsUp(false)
        await snooze(0.5)
        check("chosen again, it changes nothing", harness.launches.count == launches)
        let back = await freshClaude(harness) { state.setLooksThingsUp(true) }
        check("switched on again, it is back", back && value(after: "--tools", in: harness.launchArguments(harness.launches.count - 1)) == "WebSearch"
              && AppState(defaults: harness.defaults).looksThingsUp)
    }

    // MARK: When Claude Code is asked

    private func testAskingForPlanUsage(_ harness: TestHarness) async {
        let state = harness.state
        let menus = MenuController(app: state)
        // The ones so far didn't say they can tell.
        check("a Claude Code that doesn’t say it can tell how much of the plan is used is never asked, and nothing shows",
              harness.launches.count > 1 && harness.planUsageAsks.isEmpty && state.planUsage.usage == nil && planUsageItem(menus) == nil,
              otherwise: "asked \(harness.planUsageAsks.count) times")

        // One that can is asked as soon as it is ready, before any request.
        harness.setPlanUsage(planUsage(week: 23, fable: 3))
        await freshClaude(harness)
        let known = await waitUntil(5) { state.planUsage.usage != nil }
        check("one that can is asked once it is ready", known && harness.planUsageAsks.count == 1 && harness.planUsageAsks.first?.pid == Int(harness.currentPID),
              otherwise: "asked \(harness.planUsageAsks.count) times")
        check("in a way that nothing sent after it waits for the answer", harness.planUsageAsks.first?.request == ClaudeStream.usageRequest(),
              otherwise: harness.planUsageAsks.first?.request.serializedString() ?? "not asked")
        check("its limits are known, in its order", state.planUsage.usage?.meters.map(\.kind) == ["weekly_all", "weekly_scoped"],
              otherwise: "\(state.planUsage.usage?.meters.map(\.kind) ?? [])")
        check("and it still takes changes for a request", state.claudeProcess?.answersControls == true)

        // In the menu: the limit that counts for the models in use.
        let item = planUsageItem(menus)
        check("the menu says how much is used, under Model", item?.title == "23% of this week used" && item?.isEnabled == true, otherwise: item?.title ?? "nothing")
        check("with every limit when the pointer rests on it", item?.toolTip?.split(separator: "\n").count == 2
              && item?.toolTip?.hasPrefix("This week, all models: 23% used, resets ") == true, otherwise: item?.toolTip ?? "nothing")
        check("opening the menu soon after doesn’t ask again", harness.planUsageAsks.count == 1, otherwise: "asked \(harness.planUsageAsks.count) times")

        // Not more often than it finds out anew, and never during a request.
        state.planUsage.forget()
        state.planUsage.secondsBetweenAnswers = 2.5
        let before = harness.planUsageAsks.count
        await turn(harness, "One", [["say": "1"]])
        let first = await waitUntil(3) { harness.planUsageAsks.count == before + 1 && state.planUsage.usage != nil }
        await turn(harness, "Two", [["say": "2"]])
        await turn(harness, "Three", [["say": "3"]])
        let second = await waitUntil(4) { harness.planUsageAsks.count == before + 2 }
        let times = harness.planUsageAsks.dropFirst(before).map(\.at)
        check("after a request it is asked again, and after a few in a row only once there can be something new",
              first && second && times.count == 2 && times[1] - times[0] >= 2.4,
              otherwise: "\(times.count) times, \(zip(times.dropFirst(), times).map { String(format: "%.1f s", $0 - $1) }) apart")

        // Due for long, but Claude is at work: opening the menu, or Settings, waits until it is done.
        state.planUsage.secondsBetweenAnswers = 0.3
        await snooze(1)
        let asks = harness.planUsageAsks.count
        await turn(harness, "Long", [["sleep": 1.5], ["say": "Long done"]]) {
            state.refreshPlanUsage()
            _ = self.planUsageItem(menus)
        }
        let arrived = harness.receivedTimes.last ?? 0
        let askedAfter = await waitUntil(3) { harness.planUsageAsks.count > asks }
        let next = harness.planUsageAsks.dropFirst(asks).first?.at ?? 0
        check("never while Claude works on a request, however due it is", askedAfter && next - arrived >= 1.4,
              otherwise: askedAfter ? String(format: "%.1f s after the request arrived, which took 1.5 s", next - arrived) : "not asked again")

        // While the menu is open, its line follows the news. Then with a model that has a limit of its own.
        let open = planUsageItem(menus)
        harness.setPlanUsage(planUsage(week: 9, fable: 61))
        let moved = await waitForPlan(harness) { week($0) == 9 }
        check("the line in the open menu follows the news", moved && open?.title == "9% of this week used", otherwise: open?.title ?? "nothing")
        await freshClaude(harness) { state.setModel("fable") }
        check("with a model that has a limit of its own, that one counts too", planUsageItem(menus)?.title == "61% of this week’s Fable limit used",
              otherwise: planUsageItem(menus)?.title ?? "nothing")
        await freshClaude(harness) { state.setModel(ModelCatalog.autoID) }
        check("and no longer with others", planUsageItem(menus)?.title == "9% of this week used", otherwise: planUsageItem(menus)?.title ?? "nothing")
    }

    // MARK: In Settings

    private func testPlanUsageInSettings(_ harness: TestHarness) async {
        let state = harness.state
        let menus = MenuController(app: state)
        var opened = 0
        menus.openSettings = { opened += 1 }
        state.settingsTabs.show(.general)
        if let item = planUsageItem(menus), let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        check("clicking the line in the menu opens Settings at Claude, where the plan is", opened == 1 && state.settingsTabs.current == .claude
              && state.planUsage.wantsToBeShown, otherwise: "opened \(opened) times, at \(state.settingsTabs.current.title)")

        // A Settings window nobody sees, on a small screen, made as the app makes it.
        let view = SettingsView(app: state, recorder: ShortcutRecorder(app: state, systemShortcuts: { [] }), actions: SettingsActions())
        let window = SettingsWindowController.makeWindow(app: state, view: view)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.heightLimit = 420
        window.fitHeight(animated: false)
        window.layoutIfNeeded()
        defer { window.close() }
        func scroller() -> NSScrollView? {
            func scrollers(_ view: NSView?) -> [NSScrollView] {
                guard let view else { return [] }
                return ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers)
            }
            return scrollers(window.contentView).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        }
        func height() async -> CGFloat {
            await snooze(0.4)
            window.layoutIfNeeded()
            return scroller()?.documentView?.frame.height ?? 0
        }
        let withPlan = await height()
        let shown = await waitUntil(2) { !state.planUsage.wantsToBeShown }
        await snooze(0.3)
        if let scroller = scroller(), let document = scroller.documentView {
            let visible = scroller.documentVisibleRect
            let below = document.isFlipped ? document.frame.height - visible.maxY : visible.minY
            check("and Settings scrolls to it, at the end of the tab", shown && withPlan > visible.height && below < 40,
                  otherwise: "\(Int(below)) points left below, of \(Int(withPlan))")
        } else {
            check("the settings of the Claude tab can be found", false)
        }
        state.planUsage.forget()
        let without = await height()
        check("with nothing known of the plan, Settings has no section for it", without > 0 && withPlan > without + 80,
              otherwise: "\(Int(without)) points without, \(Int(withPlan)) with")
        harness.setPlanUsage(planUsage(session: 45, week: 82, fable: 3))
        await waitForPlan(harness) { $0?.meters.count == 3 }
        let again = await height()
        check("once it is known, a row shows for each limit", again > withPlan + 20, otherwise: "\(Int(again)) points with three limits, \(Int(withPlan)) with two")
    }

    // MARK: Slow answers

    private func testPlanUsageHoldsUpNothing(_ harness: TestHarness) async {
        let state = harness.state
        harness.setPlanUsage(planUsage(week: 9))
        await freshClaude(harness)
        _ = await waitUntil(4) { state.planUsage.secondsUntilDue(at: Date()) == 0 }
        harness.setPlanUsageDelay(4)
        state.planUsage.forget()
        let asks = harness.planUsageAsks.count
        state.refreshPlanUsage()
        let asked = await waitUntil(2) { harness.planUsageAsks.count > asks }
        let answered = await turn(harness, "Meanwhile", [["say": "Right away"]])
        let unknownYet = state.planUsage.usage == nil
        check("a request made while Claude Code finds out doesn’t wait for that",
              asked && answered && unknownYet && harness.lastAssistantText == "Right away", otherwise: "\(harness.summary(last: 2)); known by then: \(!unknownYet)")
        let known = await waitUntil(6) { state.planUsage.usage != nil }
        check("and the answer counts when it comes", known)

        // It takes longer than anybody waits for it: it counts all the same. A Claude Code of its own, as the look
        // after the request before this may still be on its way.
        harness.setPlanUsageDelay(nil)
        await freshClaude(harness)
        _ = await waitUntil(4) { state.planUsage.secondsUntilDue(at: Date()) == 0 }
        state.planUsage.longestWait = 0.5
        harness.setPlanUsageDelay(2)
        state.planUsage.forget()
        state.refreshPlanUsage()
        await snooze(1)
        let gaveUp = state.planUsage.usage == nil && state.planUsage.secondsUntilDue(at: Date()) == 0
        let late = await waitUntil(4) { state.planUsage.usage != nil }
        check("an answer later than that counts too, and changes nothing about how requests run",
              gaveUp && late && state.claudeProcess?.answersControls == true)
        state.planUsage.longestWait = 30
        harness.setPlanUsageDelay(nil)
    }

    // MARK: Warnings in the chat

    private func testPlanWarnings(_ harness: TestHarness) async {
        let state = harness.state
        state.setAdvancesStepsByItself(false)
        state.planUsage.secondsBetweenAnswers = 0.2
        harness.setPlanUsage(planUsage(week: 40, fable: 95))
        await freshClaude(harness)
        /// A request, and the look after it, which finds that much of the week used.
        func ask(_ words: String, _ steps: JSONValue = [["say": "Done"]], mode: AssistMode = .act, finding percent: Int) async {
            let asks = harness.planUsageAsks.count
            await turn(harness, words, steps, mode: mode)
            _ = await waitUntil(3) { harness.planUsageAsks.count > asks && week(state.planUsage.usage) == percent }
            await snooze(0.3)
        }
        func warnings() -> [String] { notes(harness).filter { $0.contains("Claude limit") } }

        await ask("Nothing to say", finding: 40)
        check("the chat says nothing while there is plenty left, nor about a model that isn’t in use", warnings().isEmpty, otherwise: warnings().joined(separator: " | "))
        harness.setPlanUsage(planUsage(week: 82, fable: 95))
        await ask("Getting close", finding: 82)
        check("once the server warns, the chat says how much is used and when it starts again, under the answer",
              warnings().count == 1 && warnings()[0].hasPrefix("You’ve used 82% of your Claude limit for this week. It resets ")
                  && harness.kinds.last == .note(warnings()[0]), otherwise: harness.summary(last: 3))
        harness.setPlanUsage(planUsage(week: 91))
        await ask("Closer", finding: 91)
        await ask("Closer still", finding: 91)
        check("only once for as long as the limit runs", warnings().count == 1, otherwise: warnings().joined(separator: " | "))
        // As Wingsuit opened again on the same settings, and one that never said anything.
        let otherSuite = defaultsSuite + "-usage-other"
        let stores = [harness.defaults, UserDefaults(suiteName: otherSuite)].compactMap { $0 }.map(PlanUsageStore.init(defaults:))
        for store in stores { store.setForPreview(state.planUsage.usage) }
        check("also after Wingsuit has been opened again", stores.count == 2
              && stores.map { $0.toWarnAbout(for: ["sonnet"], now: Date()) == nil } == [true, false])
        UserDefaults().removePersistentDomain(forName: otherSuite)

        // The next week: another run. Not under a request that went wrong, nor in the middle of a task with steps.
        harness.setPlanUsage(planUsage(week: 76, weekResets: 268))
        await ask("Fail", [["error": "Overloaded"]], finding: 76)
        let afterFailure = warnings().count
        await ask("Show me", [["say": "Click the button. [step 1/2]"]], mode: .guide, finding: 76)
        let inTheMiddle = warnings().count
        check("not after a request that went wrong, nor while a step waits for the user", afterFailure == 1 && inTheMiddle == 1 && state.stepIsWaiting,
              otherwise: "\(afterFailure), then \(inTheMiddle); a step waits: \(state.stepIsWaiting)")
        state.dismissHighlights()
        await ask("Now", finding: 76)
        check("but once there is a good moment, for the next run of the limit", warnings().count == 2 && warnings()[1].hasPrefix("You’ve used 76%"),
              otherwise: warnings().joined(separator: " | "))

        // What the server passes on while Claude answers is enough, also from a Claude Code that can't be asked.
        harness.setPlanUsage(nil)
        await freshClaude(harness)
        state.planUsage.forget()
        func news(_ status: String, _ used: Double, of limit: String = "five_hour", resets: Double = 4) -> JSONValue {
            ["limit": ["status": .string(status), "rateLimitType": .string(limit), "utilization": .double(used),
                       "resetsAt": .int(Int(hour(resets).timeIntervalSince1970))]]
        }
        await turn(harness, "Fine", [news("allowed", 0.5), ["say": "Done"]])
        let whileFine = warnings().count
        await turn(harness, "Close", [news("allowed_warning", 0.81), ["say": "Done"]])
        let session = warnings()
        await turn(harness, "Closer", [news("allowed_warning", 0.93), ["say": "Done"]])
        check("news of a limit while Claude answers does the same, once",
              whileFine == 0 && session.count == 1 && session[0].hasPrefix("You’ve used 81% of your Claude limit for this session. It resets ")
                  && warnings().count == 1, otherwise: warnings().joined(separator: " | "))

        // Early in a week, an older Claude Code warns when it is used up faster than the days go by. And with the answer of
        // one model can come a warning about a limit that only another has.
        await freshClaude(harness)
        var tooEarly = 0
        for (used, limit) in [(0.26, "seven_day"), (0.5, "seven_day"), (0.9, "seven_day_overage_included")] {
            await turn(harness, "Early", [news("allowed_warning", used, of: limit, resets: 50), ["say": "Done"]])
            tooEarly += warnings().count
        }
        await turn(harness, "Late", [news("allowed_warning", 0.82, of: "seven_day", resets: 50), ["say": "Done"]])
        check("a warning early in the week says nothing, nor one about another model’s limit, and neither is told instead of the one that matters",
              tooEarly == 0 && warnings().count == 1 && warnings()[0].hasPrefix("You’ve used 82% of your Claude limit for this week. It resets "),
              otherwise: "\(tooEarly) too early; \(warnings().joined(separator: " | "))")
        await freshClaude(harness)
        await freshClaude(harness) { state.setModel("fable") }
        await turn(harness, "With Fable", [news("allowed_warning", 0.8, of: "seven_day_overage_included", resets: 60), ["say": "Done"]])
        await turn(harness, "More", [news("allowed_warning", 0.84, of: "seven_day", resets: 60), ["say": "Done"]])
        check("Fable’s own limit goes by its name, and the whole week’s is still mentioned after it",
              warnings().count == 2 && warnings()[0].hasPrefix("You’ve used 80% of your Claude limit for Fable this week. It resets ")
                  && warnings()[1].hasPrefix("You’ve used 84% of your Claude limit for this week. It resets "), otherwise: warnings().joined(separator: " | "))
        await freshClaude(harness) { state.setModel(ModelCatalog.autoID) }
        state.setAdvancesStepsByItself(true)
    }

    // MARK: A limit is reached

    private func testPlanLimitReached(_ harness: TestHarness) async {
        let resets = hour(3)
        let refusal: JSONValue = ["error": "You've hit your session limit · resets 3:45pm"]
        func problem() -> String { if case .problem(let text)? = harness.kinds.last { return text } else { return harness.summary(last: 2) } }
        let expected = "You’ve reached your Claude usage limit for now. " + PlanUsageWording.sentence("It resets \(ResetTime.words(resets, now: Date()))")

        // As the server says it with the request itself.
        await turn(harness, "Too much", [["limit": ["status": "rejected", "rateLimitType": "five_hour", "resetsAt": .int(Int(resets.timeIntervalSince1970))]], refusal])
        check("a request turned away because a limit is reached says when Claude can go on", problem() == expected, otherwise: problem())
        await turn(harness, "Again", [refusal])
        check("without that, Claude Code’s own words say when", problem().hasSuffix("Claude Code says: “You've hit your session limit · resets 3:45pm”"), otherwise: problem())

        // Or as it is known from before.
        harness.setPlanUsage(planUsage(session: 100, week: 40))
        await freshClaude(harness)
        await waitForPlan(harness) { $0 != nil }
        await turn(harness, "Still too much", [refusal])
        await snooze(0.5)
        check("or what is known of the plan does, without a remark about the limit as well", problem() == expected, otherwise: problem())
        await turn(harness, "Paid for", [["error": "You've hit your monthly spend limit · raise it at claude.ai/settings/usage"]])
        check("a limit on what is paid on top of the plan is another matter", problem().contains("monthly spend limit"), otherwise: problem())
    }

    // MARK: Another account

    private func testPlanUsageAndAccounts(_ harness: TestHarness) async {
        let state = harness.state
        harness.setPlanUsage(planUsage(week: 12))
        await freshClaude(harness)
        let known = await waitForPlan(harness) { week($0) == 12 }
        harness.setSignedOut(true)
        let signedOut = await recheck(harness) { state.setup.signedIn == false }
        await snooze(0.5)
        check("signed out, nothing of the plan is shown any more", known && signedOut && state.planUsage.usage == nil)
        harness.setPlanUsage(planUsage(week: 33))
        harness.setSignedOut(false)
        let signedIn = await recheck(harness) { state.setup.isReady }
        let back = await waitUntil(8) { week(state.planUsage.usage) == 33 }
        check("signed in again, the plan is that of the account in use", signedIn && back,
              otherwise: "signed in: \(signedIn), \(state.planUsage.usage?.meters.count ?? 0) limits")

        // No connection, then an account without a plan.
        state.planUsage.secondsBeforeTryingAgain = 0.2
        harness.setPlanUsage(["rate_limits_available": true, "rate_limits": ["limits": nil]])
        let asks = harness.planUsageAsks.count
        let triedTwice = await waitUntil(6) {
            state.refreshPlanUsage()
            return harness.planUsageAsks.count >= asks + 2
        }
        check("when Claude Code can’t find out just now, what was known stays", triedTwice && week(state.planUsage.usage) == 33)
        harness.setPlanUsage(["rate_limits_available": false, "rate_limits": nil])
        let gone = await waitForPlan(harness) { $0 == nil }
        check("an account without a plan has nothing to show", gone)
    }

    private func testNoUsageInTheLog() {
        Log.flush()
        let log = (try? String(contentsOf: AppPaths.logFile, encoding: .utf8)) ?? ""
        let found = ["23%", "82%", "91%", "76%", "81%", "weekly_all", "utilization", "rate_limits", "percent", "Claude limit"].filter { log.contains($0) }
        check("the log holds nothing about how much of the plan is used", !log.isEmpty && found.isEmpty, otherwise: found.joined(separator: ", "))
    }
}
