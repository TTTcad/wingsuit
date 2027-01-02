import AppKit

// Whole requests with helpers, from the first word to the answer, with the stand-in for Claude Code. This shows the chat and takes the
// keyboard, so it goes one after the other with the groups that do. In safe mode only: the apps are made up.

/// What this group plays and records.
@MainActor
private final class HelpersWorld {
    let harness: TestHarness
    /// The user's Mac: they are in Pages, with Notes, Post and Lists beside it.
    let rig: BackgroundRig
    var alerts: [AlertSound] = []
    /// Whether the Mac is locked, for whoever looks before the news of it comes.
    var absence: Absence?
    private var earlierRows: Set<UUID> = []
    private var earlier = (messages: 0, results: 0, toHelpers: 0, launches: 0, entries: 0)

    static let lists = MenuApp(processID: 990_006, name: "Lists", bundleID: "test.wingsuit.lists")
    static let atlas = MenuApp(processID: 990_007, name: "Atlas", bundleID: "test.wingsuit.atlas")
    /// What helpers find their tools by, one file for each.
    static var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.supportDirectory.path)) ?? []).filter { $0.hasPrefix(AppPaths.helperConfigPrefix) } }
    static let wait: JSONValue = ["tool": "wait_for_helpers"]
    static let pinning = "Helper in Notes: Pinning it", flagging = "Helper in Post: Flagging it"

    init(_ harness: TestHarness, screen: CGImage) {
        self.harness = harness
        rig = BackgroundRig(screen)
    }

    var state: AppState { harness.state }

    /// Everything as it was at first. What is recorded counts from here on.
    func forget() {
        rig.fresh()
        rig.running.append(Self.lists)
        rig.interfaces[BackgroundRig.mail.processID] = Self.app("New Letter", [
            Self.field("To", 100), Self.field("Body", 140),
            BackgroundRig.Node("AXCheckBox", "", "Flag", CGRect(x: 120, y: 200, width: 80, height: 20)).set { $0.number = 0; $0.actions = [.press] },
            BackgroundRig.button("Send", 120, 240)])
        rig.interfaces[Self.lists.processID] = Self.app("Groceries", [Self.field("Item", 100), BackgroundRig.button("Add", 120, 140)])
        state.router.background.front.moves.forget()
        alerts = []
        absence = nil
        earlierRows = Set(state.items.map(\.id))
        earlier = (harness.messagesToClaude.count, harness.claudesResults.count, harness.messagesToHelpers.count, harness.helperPIDs.count, state.history.entries.count)
    }

    private static func field(_ name: String, _ y: CGFloat) -> BackgroundRig.Node {
        BackgroundRig.Node("AXTextField", "", name, CGRect(x: 120, y: y, width: 400, height: 24)).set { $0.text = "" }
    }
    private static func app(_ title: String, _ controls: [BackgroundRig.Node]) -> PracticeInterface {
        let window = BackgroundRig.window(title, controls), app = PracticeInterface([window])
        app.change { $0.more[.mainWindow] = .element(AppElement(window)) }
        return app
    }

    // MARK: Scripts

    /// The middle of a control, as a place in the picture Claude gets of the window. In Notes, unless another app is named.
    func at(_ control: String, in app: MenuApp? = nil) -> JSONValue {
        let app = app ?? BackgroundRig.notes
        guard let interface = rig.interfaces[app.processID], let window = interface.windows.first?.frame, let frame = interface.find(control)?.frame else { return [:] }
        let size = ImageSizing.screenshotSize(width: Int(window.width) * 2, height: Int(window.height) * 2)
        let scale = Double(size.width) / Double(window.width)
        return ["x": .double((Double(frame.midX - window.minX) * scale).rounded()), "y": .double((Double(frame.midY - window.minY) * scale).rounded())]
    }
    func click(_ control: String, in app: MenuApp? = nil, times: Int = 1) -> JSONValue {
        ["tool": "click", "args": at(control, in: app), "repeat": .int(times)]
    }
    /// Claude has a helper do a part, which does what `steps` say.
    func helper(in app: String, _ label: String, _ steps: [JSONValue]) -> JSONValue {
        ["tool": "start_helper", "args": ["app": .string(app), "label": .string(label), "task": .string(TestHarness.request("Do your part.", .array(steps)))]]
    }
    /// One that has its hands full for a while, in Notes, and one in Post.
    func pinning(times: Int = 80) -> JSONValue { helper(in: "Notes", "Pinning it", [click("Pinned", times: times), ["say": "It is pinned."]]) }
    func flagging(times: Int = 80) -> JSONValue { helper(in: "Post", "Flagging it", [click("Flag", in: BackgroundRig.mail, times: times), ["say": "It is flagged."]]) }

    // MARK: What came of it

    func text(_ control: String, in app: MenuApp) -> String { rig.interfaces[app.processID]?.find(control)?.text ?? "" }
    private func presses(_ control: String, _ app: MenuApp) -> Int { rig.interfaces[app.processID]?.log.filter { $0 == "AXPress \(control)" }.count ?? 0 }
    var pinned: Int { presses("Pinned", BackgroundRig.notes) }
    var flagged: Int { presses("Flag", BackgroundRig.mail) }

    /// What was added to the chat since.
    var rows: [TranscriptItem] { state.items.filter { !earlierRows.contains($0.id) } }
    var said: [String] { rows.compactMap { if case .assistant(let text) = $0.kind { return text } else { return nil } } }
    var problems: [String] { rows.compactMap { if case .problem(let text) = $0.kind { return text } else { return nil } } }
    var notes: [String] { rows.compactMap { if case .note(let text) = $0.kind { return text } else { return nil } } }
    /// The rows of helpers, by what they say, each with how it ended.
    var helperRows: [String: TranscriptItem.ActionState] {
        rows.reduce(into: [:]) { if case .action(let title, "person.2", let state) = $1.kind { $0[title] = state } }
    }
    var isAnyRowRunning: Bool { rows.contains { if case .action(_, _, .running) = $0.kind { return true } else { return false } } }

    /// What reached Claude since, what its tools answered, and what reached its helpers.
    var messages: [String] { harness.messagesToClaude.dropFirst(earlier.messages).map { $0["text"]?.stringValue ?? "" } }
    var results: [(tool: String, text: String, isError: Bool, pictures: Int)] { Array(harness.claudesResults.dropFirst(earlier.results)) }
    func answer(of tool: String) -> String { results.last { $0.tool == tool }?.text ?? "" }
    var toHelpers: [String] { harness.messagesToHelpers.dropFirst(earlier.toHelpers).map { $0["text"]?.stringValue ?? "" } }
    var helperPIDs: [pid_t] { Array(harness.helperPIDs.dropFirst(earlier.launches)) }
    var newEntries: [HistoryEntry] { Array(state.history.entries.prefix(max(state.history.entries.count - earlier.entries, 0))) }
    var isAnyHelperRunning: Bool { helperPIDs.contains { kill($0, 0) == 0 } }

    /// For a check that fails.
    var summary: String {
        "\(harness.summary(last: 8)); helpers \(helperRows.map { "\($0.key): \($0.value)" }.sorted()), \(helperPIDs.count) started; pinned \(pinned), flagged \(flagged); "
            + results.map { "\($0.tool)\($0.isError ? " (error)" : ""): \($0.text.prefix(160))" }.joined(separator: " | ")
    }
}

extension SelfTest {
    func testHelpers() async {
        guard SafeMode.isOn else {
            skip("whole requests with helpers", "rehearsed in safe mode only")
            return
        }
        guard let harness = await sharedHarness(), let screen = practicePicture() else {
            check("the whole app, with a stand-in for Claude Code and for the Mac", false)
            return
        }
        let state = harness.state, router = state.router
        let lookup = AppLookup.override
        let world = HelpersWorld(harness, screen: screen)
        let before = (menus: router.menuHooks, background: router.backgroundHooks, picture: router.capturer.pictureForTesting, recorder: router.input.recorder,
                      opening: router.openingRecorder, absence: router.absence, alertSound: state.playAlertSound, doneSound: state.playsDoneSound,
                      poster: state.notifier.poster, longest: router.talk.longestUntilAnotherTurn, ask: state.askLevel)
        connect(state, world, screen)
        state.playAlertSound = { [world] in world.alerts.append($0) }
        state.setPlaysDoneSound(true)
        state.notifier.poster = RecordingPoster()
        state.setAskLevel(.important)
        state.mode = .act
        state.setUsesHelpers(true)
        state.presence.center.post(name: PresenceWatcher.unlockedNotification, object: nil)
        await tidy(world)
        state.startNewConversation()

        await testAllGoesWell(world)
        await testStoppingAll(world)
        await testNobodyThere(world)
        await testHelpersThatFail(world)
        await testClaudeFails(world)
        await testClaudeEndsTooSoon(world)
        await testWordsMeanwhile(world)
        await testQuestionMeanwhile(world)
        await testSettingsMeanwhile(world)
        await testTheRestMeanwhile(world)
        await testWhereThereAreNone(world)
        await testInstantBesideHelper(world)
        await testQuittingWithHelpers(world, screen)

        await tidy(world)
        state.setUsesHelpers(false)
        state.setAskLevel(before.ask)
        (router.menuHooks, router.backgroundHooks) = (before.menus, before.background)
        router.capturer.pictureForTesting = before.picture
        router.input.recorder = before.recorder
        router.openingRecorder = before.opening
        router.absence = before.absence
        router.talk.longestUntilAnotherTurn = before.longest
        AppLookup.override = lookup
        state.playAlertSound = before.alertSound
        state.setPlaysDoneSound(before.doneSound)
        state.notifier.poster = before.poster
        state.showPanel(focus: false)
    }

    // MARK: Helpers of the test

    /// Has an app work on the made-up Mac.
    private func connect(_ state: AppState, _ world: HelpersWorld, _ screen: CGImage) {
        let router = state.router
        router.menuHooks = world.rig.router.menuHooks
        router.backgroundHooks = world.rig.router.backgroundHooks
        router.capturer.pictureForTesting = screen
        router.input.recorder = { [world] _ in world.rig.events += 1 }
        router.openingRecorder = { _ in }
        router.absence = { [world] in world.absence }
    }

    /// Idle, with the chat closed and nothing in it, and the Mac as it was at first.
    private func tidy(_ world: HelpersWorld) async {
        let state = world.state
        if state.phase != .idle { state.stop() }
        // The last thing a helper leaves behind goes once its app is free for the next one.
        _ = await waitUntil(5) { state.phase == .idle && HelpersWorld.files.isEmpty }
        state.cancelVoice()
        _ = state.waiting.stopAll()
        state.draft = ""
        state.tray.clear()
        state.setHint(nil)
        state.hidePanel()
        state.router.background.front.stop()
        world.forget()
    }

    private func begin(_ world: HelpersWorld, _ words: String, _ steps: [JSONValue], mode: AssistMode = .act) -> Bool {
        world.state.sendWithChatClosed(TestHarness.request(words, .array(steps)), mode: mode)
    }

    /// Two helpers have their hands full, in Notes and in Post, and Claude does `rest`.
    private func beginWithTwo(_ world: HelpersWorld, _ words: String, _ rest: [JSONValue]) async -> Bool {
        guard begin(world, words, [world.pinning(), world.flagging()] + rest) else { return false }
        return await waitUntil(8) { world.pinned > 1 && world.flagged > 1 && world.state.helpers.count == 2 }
    }

    private func ended(_ world: HelpersWorld) async -> Bool { await waitUntil(20) { world.state.phase == .idle } }

    /// Whether helpers do nothing more from a tenth of a second on.
    private func isQuietSoon(_ world: HelpersWorld) async -> Bool {
        await snooze(0.1)
        let done = world.pinned + world.flagged
        await snooze(1.5)
        return world.pinned + world.flagged == done
    }

    private func pressEscape(in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    // MARK: All goes well

    private func testAllGoesWell(_ world: HelpersWorld) async {
        let (state, lists) = (world.state, HelpersWorld.lists)
        _ = begin(world, "Get the harbour party ready", [
            world.helper(in: "Notes", "Naming the list", [world.click("Title"), ["tool": "type_text", "args": ["text": " of 5"]], ["say": "The list is called List of 5."]]),
            world.helper(in: "Post", "Writing the letter", [world.click("Body", in: BackgroundRig.mail), ["tool": "type_text", "args": ["text": "See you on Friday"]], ["sleep": 1.5], ["say": "The letter is written."]]),
            ["tool": "use_app", "args": ["app": "Lists"]], world.click("Item", in: lists), ["tool": "type_text", "args": ["text": "Milk"]],
            HelpersWorld.wait, ["say": "All three are ready."],
        ])
        var most = 0, lines: Set<String> = []
        let isOver = await waitUntil(20) {
            most = max(most, state.helpers.count)
            lines.insert(state.statusLine)
            return state.phase == .idle && most > 0
        }
        check("two helpers and Claude itself each do their part, at the same time", isOver && most == 2 && world.text("Title", in: BackgroundRig.notes) == "List of 5"
              && world.text("Body", in: BackgroundRig.mail) == "See you on Friday" && world.text("Item", in: lists) == "Milk",
              otherwise: "at most \(most) at work; “\(world.text("Title", in: BackgroundRig.notes))”, “\(world.text("Body", in: BackgroundRig.mail))”, “\(world.text("Item", in: lists))”; \(world.summary)")
        check("the user gets one answer, and a row for each helper once it is done", world.said == ["All three are ready."] && !world.isAnyRowRunning
              && world.helperRows == ["Helper in Notes: Naming the list": .done, "Helper in Post: Writing the letter": .done], otherwise: world.summary)
        check("while Claude waits, the chat says what for", lines.contains(HelperWording.waiting(1)) || lines.contains(HelperWording.waiting(2)), otherwise: lines.sorted().joined(separator: " | "))
        check("one sound says that it is done", world.alerts == [.done], otherwise: "\(world.alerts)")
        let entry = world.newEntries.first
        check("the history has one request, with a line for each helper, and nothing of what they were told",
              world.newEntries.count == 1 && entry?.outcome == .done && entry?.actions.filter { $0.text.hasPrefix("A helper worked in ") && $0.state == .done }.count == 2
                  && !String(describing: entry?.actions ?? []).contains("Naming"), otherwise: "\(world.newEntries.map { $0.actions.map { "\($0.text) (\($0.state))" } })")
        let heard = world.results.map(\.text).joined(separator: "\n")
        check("Claude hears of each once, with a picture of what it left", heard.components(separatedBy: "[helper 1, in Notes").count == 2 && heard.components(separatedBy: "[helper 2, in Post").count == 2
              && heard.contains("The list is called List of 5.") && heard.contains("The letter is written.") && world.results.contains { $0.tool == "wait_for_helpers" && $0.pictures > 0 },
              otherwise: world.summary)
        check("a helper gets its part, and nothing the user said", world.toHelpers.count == 2 && world.toHelpers.allSatisfy { $0.contains("Do your part.") && !$0.contains("harbour party") }
              && ["[app: Notes]", "[app: Post]"].allSatisfy { app in world.toHelpers.contains { $0.hasPrefix(app) } }, otherwise: world.toHelpers.map { String($0.prefix(200)) }.joined(separator: " | "))
        let tools = (world.harness.messagesToHelpers.last?["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
        check("nor any tool to start one itself, or to ask", !tools.isEmpty && Set(tools).isDisjoint(with: ["start_helper", "wait_for_helpers", "request_approval", "bring_to_front", "open_app"]), otherwise: tools.joined(separator: " "))
        check("the screen stayed the user's", world.rig.leftUserAlone, otherwise: "\(world.rig.events) events, \(world.rig.front.name) in front")
        check("afterwards there is none left", state.helpers.isEmpty && !state.helperCenter.isWorking && !state.helperCenter.hasSomethingToTell)
        check("nor its Claude Code", await waitUntil(3) { !world.isAnyHelperRunning })
        let settings = state.launchSettings(quick: false), arguments = world.harness.helperArguments.last ?? []
        check("a helper thinks as Claude does for a request that isn't quick", arguments.joined(separator: " ").contains("--model \(settings.model)") && arguments.contains(settings.effort.rawValue),
              otherwise: "\(settings); \(arguments.filter { $0.count < 60 })")
    }

    // MARK: Stop

    private func testStoppingAll(_ world: HelpersWorld) async {
        let (state, harness, panel) = (world.state, world.harness, world.harness.panel)
        let ways: [(String, () async -> Void)] = [
            ("Stop", { state.stop() }),
            ("Esc in the chat", {
                state.showPanel(focus: true)
                await self.pressEscape(in: panel.window)
            }),
            ("“stop” in the chat", {
                state.showPanel(focus: true)
                state.editDraft("stop")
                state.submitDraft()
            }),
        ]
        for (name, stops) in ways {
            await tidy(world)
            let isUnderWay = await beginWithTwo(world, "Pin and flag", [["sleep": 60], ["say": "Both done"]]), claude = harness.currentPID
            await stops()
            _ = await waitUntil(0.5) { state.phase != .working }
            let isQuiet = await isQuietSoon(world)
            check("\(name) stops the helpers with Claude, in the middle of what they do", isUnderWay && isQuiet, otherwise: world.summary)
            // Three seconds at most, however busy this Mac is.
            check("their Claude Codes are gone soon after", await waitUntil(0.75) { !world.isAnyHelperRunning }, otherwise: "\(world.helperPIDs.filter { kill($0, 0) == 0 }.count) left")
            _ = await ended(world)
            check("the chat says that each was stopped", world.helperRows == [HelpersWorld.pinning: .stopped, HelpersWorld.flagging: .stopped] && !world.isAnyRowRunning && world.said.isEmpty
                  && world.notes == ["Stopped."] && state.helpers.isEmpty, otherwise: world.summary)
            check("and the history that neither got to its end", world.newEntries.first?.actions.filter { $0.text.hasPrefix("A helper worked in ") }.map(\.state) == [.notDone, .notDone],
                  otherwise: "\(world.newEntries.map(\.actions))")
            check("Claude itself is kept for the next request", harness.currentPID == claude && kill(claude, 0) == 0)
        }

        // Esc in the user's own app is for that, as ever while Claude works in the background.
        await tidy(world)
        _ = await beginWithTwo(world, "Pin and flag", [["sleep": 60]])
        let isTaken = state.escapePressedElsewhere(), done = world.pinned
        check("Esc in the user's own app stops nobody", !isTaken && state.phase == .working && state.helpers.count == 2)
        check("and they go on", await waitUntil(4) { world.pinned > done })

        // Between two actions of a list.
        await tidy(world)
        let list: JSONValue = ["tool": "do_actions", "args": ["actions": [["action": "click", "x": world.at("Pinned")["x"] ?? 0, "y": world.at("Pinned")["y"] ?? 0], ["action": "wait", "seconds": 2],
                                                                           ["action": "click", "x": world.at("New Note")["x"] ?? 0, "y": world.at("New Note")["y"] ?? 0]]]]
        _ = begin(world, "Pin it", [world.helper(in: "Notes", "Pinning it", [list, ["say": "Pinned."]]), ["sleep": 30]])
        let isInList = await waitUntil(6) { world.pinned == 1 }
        state.stop()
        await snooze(3)
        check("the rest of a helper's list isn't done", isInList && world.rig.app.log.filter { $0.hasPrefix("AXPress") } == ["AXPress Pinned"] && world.helperRows == [HelpersWorld.pinning: .stopped],
              otherwise: "\(world.rig.app.log); \(world.summary)")

        // While its app opens.
        await tidy(world)
        world.rig.installed = [("Atlas", HelpersWorld.atlas, after: 2)]
        _ = begin(world, "Find the harbour", [world.helper(in: "Atlas", "Finding it", [["tool": "screenshot"], ["say": "Found it."]]), ["sleep": 30]])
        let isOpening = await waitUntil(5) { !world.rig.opened.isEmpty }
        state.stop()
        check("a helper whose app is still opening is stopped as well", isOpening && state.helpers.isEmpty && world.helperRows == ["Helper in Atlas: Finding it": .stopped], otherwise: world.summary)
        await snooze(3)
        check("and does nothing once that has opened", world.toHelpers.isEmpty && !world.isAnyHelperRunning && state.phase == .idle, otherwise: world.summary)

        // Claude's turn is over already: there is nothing to interrupt.
        await tidy(world)
        _ = begin(world, "Pin it", [world.pinning(), ["say": "I’ve started a helper."]])
        let isBetween = await waitUntil(8) { state.isBetweenTurns && world.pinned > 1 }, claude = harness.currentPID
        state.stop()
        check("Stop ends the request at once when only helpers are at work", isBetween && state.phase == .idle && !state.isBetweenTurns && world.helperRows == [HelpersWorld.pinning: .stopped], otherwise: world.summary)
        await snooze(4)
        check("and leaves Claude itself running, as nothing of its was to stop", kill(claude, 0) == 0 && world.messages.count == 1)
        await turn(harness, "And now?", [["say": "Here."]])
        check("which goes on with the next request", harness.lastAssistantText == "Here." && harness.currentPID == claude, otherwise: harness.summary())
    }

    // MARK: Nobody is there

    private func testNobodyThere(_ world: HelpersWorld) async {
        let state = world.state
        for (name, message, note) in [("locked", PresenceWatcher.lockedNotification, Absence.locked.note), ("asleep", NSWorkspace.willSleepNotification, Absence.asleep.note),
                                      ("taken by another user", NSWorkspace.sessionDidResignActiveNotification, Absence.switchedUser.note)] {
            await tidy(world)
            let isUnderWay = await beginWithTwo(world, "Pin and flag", [["sleep": 60]])
            state.presence.center.post(name: message, object: nil)
            let isQuiet = await isQuietSoon(world)
            check("with the Mac \(name), helpers stop with Claude", isUnderWay && isQuiet && world.helperRows == [HelpersWorld.pinning: .stopped, HelpersWorld.flagging: .stopped], otherwise: world.summary)
            _ = await ended(world)
            check("and the chat says why", world.notes == [note], otherwise: "\(world.notes)")
            for back in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, PresenceWatcher.unlockedNotification] { state.presence.center.post(name: back, object: nil) }
        }

        // Before the news of it comes, a helper is the first to look.
        await tidy(world)
        let isUnderWay = await beginWithTwo(world, "Pin and flag", [["sleep": 60]])
        world.absence = .locked
        let isOver = await waitUntil(5) { state.phase == .idle }
        world.absence = nil
        check("a helper that finds the Mac locked ends it all, once", isUnderWay && isOver && world.notes == [Absence.locked.note]
              && world.helperRows == [HelpersWorld.pinning: .stopped, HelpersWorld.flagging: .stopped], otherwise: world.summary)
        check("and no Claude Code of theirs is left", await waitUntil(3) { !world.isAnyHelperRunning })
    }

    // MARK: Something goes wrong

    private func testHelpersThatFail(_ world: HelpersWorld) async {
        let (state, harness) = (world.state, world.harness)
        let resets = Int(Date().addingTimeInterval(3 * 3600).timeIntervalSince1970)
        let ways: [(String, [JSONValue])] = [
            ("crashes", [world.click("Pinned"), ["exit": 3, "stderr": "Something broke"]]),
            ("can't reach Claude", [["retry": "unknown"], ["error": "API Error: Connection error."]]),
            ("reaches the limit of the plan", [["limit": ["status": "rejected", "rateLimitType": "five_hour", "resetsAt": .int(resets)]], ["error": "You've hit your session limit · resets 3:45pm"]]),
            ("says nothing in the end", [world.click("Pinned")]),
        ]
        for (name, steps) in ways {
            await tidy(world)
            state.planUsage.forget()
            _ = begin(world, "Pin and flag", [world.helper(in: "Notes", "Pinning it", steps), world.flagging(times: 6), HelpersWorld.wait, ["say": "One of two."]])
            // Once the request is over, what was heard about the plan during it is forgotten.
            var countsForPlan = false
            let isOver = await waitUntil(20) {
                countsForPlan = countsForPlan || state.planLimitResets != nil
                return state.phase == .idle
            }
            let heard = world.results.map(\.text).joined(separator: "\n")
            check("a helper that \(name): its row says so, and the other goes on to its end", isOver && world.helperRows == [HelpersWorld.pinning: .failed, HelpersWorld.flagging: .done] && world.flagged == 6,
                  otherwise: world.summary)
            check("Claude hears of it, and answers", heard.contains("[helper 1, in Notes: Pinning it] Ended early") && heard.contains("It is flagged.") && world.said == ["One of two."] && world.problems.isEmpty,
                  otherwise: world.summary)
            if name.contains("limit") { check("what it heard of the limit counts for the plan", countsForPlan) }
        }
        state.planUsage.forget()

        // Those that never get going. Claude Code runs already, so this is only for the ones started from here on.
        let model = state.launchSettings(quick: false).model
        for (name, sets) in [("ends as it starts", { harness.setEndsAtStart($0) }), ("is refused its model", { harness.setRefusedLaunchModel($0 ? model : nil) })] as [(String, (Bool) -> Void)] {
            await tidy(world)
            await turn(harness, "To begin with", [["say": "Hello"]])
            world.forget()
            sets(true)
            _ = begin(world, "Pin it", [world.pinning(), ["tool": "use_app", "args": ["app": "Lists"]], HelpersWorld.wait, ["say": "Not this time."]])
            let isOver = await ended(world)
            sets(false)
            check("a helper whose Claude Code \(name) is reported, too", isOver && world.helperRows == [HelpersWorld.pinning: .failed] && world.said == ["Not this time."] && world.problems.isEmpty
                  && world.results.map(\.text).joined().contains("[helper 1, in Notes: Pinning it] Ended early"), otherwise: world.summary)
        }
    }

    private func testClaudeFails(_ world: HelpersWorld) async {
        for (name, step) in [("crashes", ["exit": 3, "stderr": "Something broke"]), ("is turned down", ["error": "API Error: 529 overloaded_error"])] as [(String, JSONValue)] {
            await tidy(world)
            let isUnderWay = begin(world, "Pin and flag", [world.pinning(), world.flagging(), ["sleep": 3], step])
            _ = await waitUntil(6) { world.state.helpers.count == 2 }
            let isOver = await ended(world), isQuiet = await isQuietSoon(world)
            check("when Claude itself \(name), its helpers end with the request", isUnderWay && isOver && isQuiet && world.helperRows == [HelpersWorld.pinning: .stopped, HelpersWorld.flagging: .stopped],
                  otherwise: world.summary)
            check("the chat says what went wrong, once", world.problems.count == 1 && !world.isAnyRowRunning && world.newEntries.count == 1, otherwise: world.summary)
            check("and none of theirs is left", await waitUntil(3) { !world.isAnyHelperRunning })
        }
    }

    // MARK: Claude ends its turn too soon

    private func testClaudeEndsTooSoon(_ world: HelpersWorld) async {
        let (state, harness) = (world.state, world.harness)
        await tidy(world)
        _ = begin(world, "Pin it", [["then": [[["say": "It is pinned now."]]]], world.pinning(times: 6), ["say": "I’ve started a helper."]])
        let waits = await waitUntil(6) { state.isBetweenTurns }
        check("a request isn't over while a helper is at work, although Claude has ended its turn", waits && state.phase == .working && state.statusLine == HelperWording.waiting(1) && world.alerts.isEmpty,
              otherwise: "“\(state.statusLine)”; \(world.summary)")
        _ = await ended(world)
        let message = world.messages.last ?? "", blocks = harness.messagesToClaude.last?["blocks"]?.arrayValue ?? []
        check("once it is done, Claude is told what it reports, with the tags every message has", world.messages.count == 2 && message.hasPrefix("[mode: do] [ask: important]")
              && message.contains("\n" + Prompts.helpersAreDone) && message.contains("It is pinned.") && blocks.contains { $0["type"]?.stringValue == "image" },
              otherwise: "\(world.messages.count) messages; \(message.prefix(500)); \(blocks.compactMap { $0["type"]?.stringValue })")
        check("and gives the answer in a turn of its own", world.said == ["I’ve started a helper.", "It is pinned now."] && world.helperRows == [HelpersWorld.pinning: .done] && world.alerts == [.done],
              otherwise: world.summary)
        check("the history has it as one request, with that answer", world.newEntries.count == 1 && world.newEntries.first?.reply == "It is pinned now.", otherwise: "\(world.newEntries.map(\.reply))")

        // It had ended before Claude did, without Claude having called anything since.
        await tidy(world)
        _ = begin(world, "Pin it", [["then": [[["say": "Pinned."]]]], world.pinning(times: 1), ["sleep": 6], ["say": "I wonder how it went."]])
        _ = await ended(world)
        check("so it is with one that was done before", world.messages.count == 2 && world.said.last == "Pinned.", otherwise: world.summary)

        // Claude Code never goes on with it.
        await tidy(world)
        let longest = state.router.talk.longestUntilAnotherTurn
        state.router.talk.longestUntilAnotherTurn = 1
        harness.setHoldsReports(true)
        _ = begin(world, "Pin it", [world.pinning(times: 2), ["say": "I’ve started a helper."]])
        let isOver = await waitUntil(8) { state.phase == .idle }
        check("if nothing comes of that, the request ends with what there is", isOver && world.said == ["I’ve started a helper."] && world.problems.isEmpty && world.helperRows == [HelpersWorld.pinning: .done],
              otherwise: world.summary)
        state.router.talk.longestUntilAnotherTurn = longest
        await turn(harness, "And now?", [["say": "Here."]])
        check("and the next one is as any other", world.said.last == "Here." && state.phase == .idle, otherwise: world.summary)

        // Stop, just as Claude Code has been sent it.
        await tidy(world)
        _ = begin(world, "Pin it", [world.pinning(times: 2), ["say": "I’ve started a helper."]])
        let isSent = await waitUntil(8) { state.reportsMessageID != nil }, claude = harness.currentPID
        await snooze(0.3)
        state.stop()
        let isStopped = await waitUntil(2) { state.phase == .idle }
        check("Stop ends the request at once when Claude hasn't begun with that", isSent && isStopped && world.messages.count == 1 && world.problems.isEmpty, otherwise: world.summary)
        harness.setHoldsReports(false)
        await snooze(3.5)
        check("and leaves Claude itself running", kill(claude, 0) == 0 && world.messages.count == 1, otherwise: world.summary)
        await turn(harness, "And now?", [["say": "Here again."]])
        check("which goes on with the next request", world.said.last == "Here again." && harness.currentPID == claude, otherwise: world.summary)
    }

    // MARK: The user says something more

    private func testWordsMeanwhile(_ world: HelpersWorld) async {
        let (state, talk) = (world.state, world.state.router.talk)
        func add(_ words: String) {
            state.showPanel(focus: true)
            state.editDraft(words)
            state.submitDraft()
        }
        // While Claude does its own part.
        await tidy(world)
        _ = begin(world, "Pin it", [["then": [[HelpersWorld.wait, ["say": "Pinned, for Friday."]]]], world.pinning(times: 20), ["sleep": 3], ["tool": "use_app", "args": ["app": "Lists"]], ["say": "Not heard"]])
        _ = await waitUntil(8) { world.pinned > 1 }
        add("and call it Friday")
        _ = await ended(world)
        check("what the user adds goes to Claude, with its next answer", world.messages.count == 2 && world.messages.last?.contains("and call it Friday") == true && world.said == ["Pinned, for Friday."],
              otherwise: world.summary)
        check("never to a helper, which finishes its part", world.toHelpers.count == 1 && !world.toHelpers.joined().contains("call it") && world.pinned == 20, otherwise: world.summary)

        // While it waits for them.
        await tidy(world)
        _ = begin(world, "Pin it", [["then": [[HelpersWorld.wait, ["say": "Pinned, for Friday."]]]], world.pinning(times: 20), HelpersWorld.wait, ["say": "Not heard"]])
        _ = await waitUntil(8) { world.pinned > 1 && state.statusLine == HelperWording.waiting(1) }
        let since = Date()
        add("and call it Friday")
        let isHeard = await waitUntil(3) { world.messages.count == 2 }, seconds = Date().timeIntervalSince(since)
        check("Claude hears it at once while it waits for a helper", isHeard && seconds < 3 && world.answer(of: "wait_for_helpers").contains("still at work"), otherwise: "\(seconds) s; \(world.summary)")
        _ = await ended(world)
        check("and goes on waiting", world.said == ["Pinned, for Friday."] && world.helperRows == [HelpersWorld.pinning: .done], otherwise: world.summary)

        // After its turn.
        await tidy(world)
        _ = begin(world, "Pin it", [["then": [[HelpersWorld.wait, ["say": "Pinned, for Friday."]]]], world.pinning(times: 20), ["say": "I’ve started a helper."]])
        _ = await waitUntil(8) { state.isBetweenTurns && world.pinned > 1 }
        add("and call it Friday")
        let isTold = await waitUntil(3) { world.messages.count == 2 }
        check("said once Claude's turn is over, it starts another right away", isTold && world.messages.last?.contains("and call it Friday") == true && state.helpers.count == 1, otherwise: world.summary)
        _ = await ended(world)
        check("and the helper's report still gets there", world.said.last == "Pinned, for Friday." && world.answer(of: "wait_for_helpers").contains("It is pinned.") && world.messages.count == 2, otherwise: world.summary)

        // While they are speaking, nobody does anything.
        await tidy(world)
        _ = await beginWithTwo(world, "Pin and flag", [["sleep": 60]])
        talk.listeningBegan()
        talk.heard(words: true)
        await snooze(1)
        let held = world.pinned + world.flagged
        await snooze(2)
        let isHeld = world.pinned + world.flagged == held
        talk.listeningEnded()
        let goesOn = await waitUntil(5) { world.pinned + world.flagged > held + 1 }
        check("helpers hold back while the user is saying something, and go on after", isHeld && goesOn, otherwise: "\(held) before; \(world.summary)")
        state.showPanel(focus: true)
        state.editDraft("and the")
        let typing = world.pinned
        check("typing in the chat holds nobody up", await waitUntil(5) { world.pinned > typing + 1 } && state.draft == "and the", otherwise: world.summary)
        state.editDraft("")
    }

    // MARK: Claude has a question

    private func testQuestionMeanwhile(_ world: HelpersWorld) async {
        let state = world.state
        let ask: JSONValue = ["tool": "request_approval", "args": ["action": "Send the letter to Dana"]]
        func beginAsking(_ rest: [JSONValue], times: Int = 80) async -> Bool {
            await tidy(world)
            _ = begin(world, "Pin it, and send the letter", [world.pinning(times: times), ["sleep": 1], ask] + rest)
            return await waitUntil(8) { state.approval != nil && world.pinned > 1 }
        }
        // Yes.
        var isAsked = await beginAsking([HelpersWorld.wait, ["say": "Sent, and pinned."]], times: 20)
        let done = world.pinned, goesOn = await waitUntil(5) { world.pinned > done + 1 }
        check("helpers go on while Claude's question waits for its answer", isAsked && goesOn && state.approval != nil, otherwise: world.summary)
        _ = await waitUntil(2) { state.approvalCanBeAllowed }
        state.answerApproval(true, event: nil)
        _ = await ended(world)
        check("a yes changes nothing for them", world.said == ["Sent, and pinned."] && world.helperRows == [HelpersWorld.pinning: .done], otherwise: world.summary)

        // No, and no answer.
        for (name, answer) in [("no", { state.answerApproval(false, event: nil) }), ("no answer", { state.resolveApproval(.noAnswer) })] as [(String, () -> Void)] {
            isAsked = await beginAsking([["say": "Not sent."]])
            answer()
            let isQuiet = await isQuietSoon(world)
            _ = await ended(world)
            let told = world.answer(of: "request_approval")
            check("after \(name), helpers do nothing more either", isAsked && isQuiet && world.helperRows == [HelpersWorld.pinning: .stopped], otherwise: world.summary)
            check("Claude hears with the answer what they had done, and ends there", told.contains("[helper 1, in Notes: Pinning it] Stopped") && told.contains(ToolRouter.tellWhatIsDone)
                  && world.messages.count == 1 && world.said == ["Not sent."], otherwise: world.summary)
        }

        // More than no.
        await tidy(world)
        _ = begin(world, "Pin it, and send the letter", [["then": [[HelpersWorld.wait, ["say": "Pinned, and not sent yet."]]]], world.pinning(times: 20), ["sleep": 1], ask, ["say": "Not heard"]])
        _ = await waitUntil(8) { state.approval != nil && world.pinned > 1 }
        state.showPanel(focus: true)
        state.editDraft("call it Friday first")
        state.submitDraft()
        _ = await waitUntil(3) { world.messages.count == 2 }
        check("with a word about what they want instead, helpers go on", state.helpers.count == 1 && world.helperRows.isEmpty, otherwise: world.summary)
        _ = await ended(world)
        check("and Claude goes by that", world.said == ["Pinned, and not sent yet."] && world.helperRows == [HelpersWorld.pinning: .done], otherwise: world.summary)
    }

    // MARK: Settings

    private func testSettingsMeanwhile(_ world: HelpersWorld) async {
        let (state, harness) = (world.state, world.harness)
        func toolsNow() async -> [String] {
            await turn(harness, "Which tools?", [["say": "These."]])
            return (harness.messagesToClaude.last?["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
        }
        let without = ToolCatalog.offered(withFolders: false).map(\.name), with = ToolCatalog.offered(withFolders: false, withHelpers: true).map(\.name)
        await tidy(world)
        let atFirst = await toolsNow()
        check("with the switch on, Claude has the tools for helpers", atFirst == with, otherwise: atFirst.joined(separator: " "))

        await tidy(world)
        _ = begin(world, "Pin and flag", [world.pinning(times: 12), ["sleep": 7], world.flagging(times: 2), HelpersWorld.wait, ["say": "Pinned."]])
        let isAtWork = await waitUntil(6) { world.pinned > 1 }
        state.setUsesHelpers(false)
        check("switched off, Claude keeps them until it has heard of the one at work", isAtWork && state.offersHelpers)
        _ = await ended(world)
        check("which finishes its part, while no other is started", world.helperRows == [HelpersWorld.pinning: .done] && world.pinned == 12 && world.flagged == 0 && world.helperPIDs.count == 1
              && world.results.contains { $0.tool == "start_helper" && $0.text.hasPrefix("Not started") }, otherwise: world.summary)
        let switchedOff = await toolsNow()
        check("from the next request on, it doesn't have them", !state.offersHelpers && switchedOff == without, otherwise: switchedOff.joined(separator: " "))
        state.setUsesHelpers(true)
        let switchedOn = await toolsNow()
        check("and with the switch on again, it does", switchedOn == with, otherwise: switchedOn.joined(separator: " "))

        for level in [AskLevel.changes, .everyAction] {
            await tidy(world)
            _ = begin(world, "Pin it", [world.pinning(), ["sleep": 3], HelpersWorld.wait, ["say": "Not all of it."]])
            let isUnderWay = await waitUntil(8) { world.pinned > 1 }
            state.setAskLevel(level)
            let isQuiet = await isQuietSoon(world)
            _ = await ended(world)
            check("“\(level.title)”, chosen meanwhile, ends a helper: it can't ask", isUnderWay && isQuiet && world.helperRows == [HelpersWorld.pinning: .stopped] && world.said == ["Not all of it."]
                  && world.results.map(\.text).joined().contains("wants to be asked before changes"), otherwise: world.summary)
            let tools = await toolsNow()
            check("and with it, Claude has no tools for them", tools == without, otherwise: tools.joined(separator: " "))
            state.setAskLevel(.important)
        }
        await tidy(world)
        _ = begin(world, "Pin it", [world.pinning(times: 12), HelpersWorld.wait, ["say": "Pinned."]])
        _ = await waitUntil(8) { world.pinned > 1 }
        state.setAskLevel(.never)
        _ = await ended(world)
        state.setAskLevel(.important)
        check("“\(AskLevel.never.title)” changes nothing for one at work", world.helperRows == [HelpersWorld.pinning: .done] && world.pinned == 12, otherwise: world.summary)

        await tidy(world)
        let effort = state.effort, other: EffortLevel = effort == .high ? .low : .high
        state.setEffort(other)
        _ = begin(world, "Pin it", [world.pinning(times: 1), HelpersWorld.wait, ["say": "Pinned."]])
        _ = await ended(world)
        let arguments = harness.helperArguments.last ?? []
        check("another amount of thinking holds for the next helper", world.helperPIDs.count == 1 && arguments.contains(other.rawValue) && !arguments.contains(effort.rawValue), otherwise: "\(arguments.filter { $0.count < 60 })")
        state.setEffort(effort)
    }

    // MARK: The rest of the app

    private func testTheRestMeanwhile(_ world: HelpersWorld) async {
        let state = world.state
        await tidy(world)
        _ = begin(world, "Pin it", [world.pinning(), ["say": "I’ve started a helper."]])
        let isBetween = await waitUntil(8) { state.isBetweenTurns && world.pinned > 1 }
        check("while only a helper is at work, no update is installed", isBetween && !state.isIdleForUpdate(automatic: false) && !state.isIdleForUpdate(automatic: true))
        let (rows, model) = (state.items.count, state.modelID)
        state.startNewConversation()
        check("no new conversation begins, and no other model or request", state.items.count == rows && !state.send("Something else", mode: .act), otherwise: world.summary)
        state.setModel(model == "haiku" ? "sonnet" : "haiku")
        check("nor is another model chosen", state.modelID == model)
        let started = state.startInstantTimer(seconds: 1, label: "check the oven")
        let rang = await waitUntil(3) { state.waiting.waits.isEmpty }, done = world.pinned
        check("a timer goes off as ever", started && rang && state.isBetweenTurns, otherwise: "\(state.waiting.waits)")
        check("and doesn't disturb the helper", await waitUntil(4) { world.pinned > done + 1 } && state.helpers.count == 1, otherwise: world.summary)
    }

    private func testWhereThereAreNone(_ world: HelpersWorld) async {
        let (state, harness) = (world.state, world.harness)
        for mode in [AssistMode.guide, .answer] {
            await tidy(world)
            _ = begin(world, "Pin it", [world.pinning(), ["say": "Without one."]], mode: mode)
            _ = await ended(world)
            check("in \(mode.title), no helper is started", world.helperPIDs.isEmpty && world.helperRows.isEmpty && world.results.first?.isError == true && world.pinned == 0, otherwise: world.summary)
        }
        await tidy(world)
        _ = begin(world, "Make it shorter", [["sleep": 1.5], world.pinning(), ["say": "Without one."]])
        _ = await waitUntil(4) { world.messages.count == 1 }
        state.router.sendKeysOnly(to: SelectionSource(appName: "Pages", processID: BackgroundRig.pages.processID, bundleID: BackgroundRig.pages.bundleID))
        _ = await ended(world)
        check("nor for a Rewrite", world.helperPIDs.isEmpty && world.helperRows.isEmpty && world.answer(of: "start_helper").hasPrefix("Not started"), otherwise: world.summary)
        check("one that wasn't started has no row, and isn't done in the history", world.newEntries.first?.actions.allSatisfy { $0.state != .done } == true, otherwise: "\(world.newEntries.map(\.actions))")

        // Without the switch, all is as it was before there were any.
        await tidy(world)
        let arguments = harness.launches.last { ($0["pid"]?.intValue).map(pid_t.init) == harness.currentPID }?["args"]
        state.setUsesHelpers(false)
        state.startNewConversation()
        await turn(harness, "Hello", [["say": "Hello."]])
        let now = harness.launches.last { ($0["pid"]?.intValue).map(pid_t.init) == harness.currentPID }?["args"]
        let tools = (harness.messagesToClaude.last?["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
        check("without helpers, Claude Code starts the same way, and Claude has the tools it had", now != nil && now == arguments && tools == ToolCatalog.offered(withFolders: false).map(\.name), otherwise: tools.joined(separator: " "))
        check("and what the user sends says nothing of them", harness.received.last.map { !$0.localizedCaseInsensitiveContains("helper") } == true, otherwise: harness.received.last ?? "")
        state.setUsesHelpers(true)
    }

    // MARK: Done instantly

    private func testInstantBesideHelper(_ world: HelpersWorld) async {
        let state = world.state
        func app(_ app: MenuApp) -> InstantApp { InstantApp(bundleID: app.bundleID ?? "", name: app.name) }
        state.setDoesSimpleThingsInstantly(true)
        state.instant.catalog.use([app(BackgroundRig.notes), app(BackgroundRig.mail), app(HelpersWorld.lists)])
        defer { state.setDoesSimpleThingsInstantly(false) }
        func isInstant(_ words: String) -> Bool { state.instantRequest(in: words, mode: .act, hasAttachments: false, spoken: false) != nil }
        await tidy(world)
        _ = begin(world, "Pin it", [world.pinning(), ["tool": "use_app", "args": ["app": "Lists"]], ["sleep": 60]])
        let isUnderWay = await waitUntil(8) { world.pinned > 1 && state.backgroundApp == "Lists" }
        check("beside a helper, what gets into its app goes to Claude", isUnderWay && !isInstant("hide Notes"), otherwise: world.summary)
        check("so does what gets into Claude's own", !isInstant("hide Lists"))
        check("any other app is the user's to hide or to open", isInstant("hide Post") && isInstant("open Notes"))
        if let hands = state.instant.hands as? InstantStandIn {
            hands.forget()
            let helpers = state.helpers.count
            state.showPanel(focus: true)
            state.editDraft("open Post")
            state.submitDraft()
            _ = await waitUntil(3) { !hands.done.isEmpty }
            check("which is done at once, and disturbs nobody", hands.done == ["open Post"] && state.helpers.count == helpers && state.phase == .working && world.messages.count == 1, otherwise: "\(hands.done); \(world.summary)")
        }
    }

    // MARK: Quitting

    /// Another Wingsuit, never shown, that quits with two helpers at work.
    private func testQuittingWithHelpers(_ shared: HelpersWorld, _ screen: CGImage) async {
        await tidy(shared)
        let suite = defaultsSuite + "-helpers"
        // As one that ended suddenly leaves it.
        try? Data("{}".utf8).write(to: AppPaths.supportDirectory.appendingPathComponent(AppPaths.helperConfigPrefix + "99.json"))
        guard let harness = TestHarness(root: root.appendingPathComponent("helpers", isDirectory: true), defaultsSuite: suite) else {
            check("another app, to quit it", false)
            return
        }
        let (state, wasThere) = (harness.state, !HelpersWorld.files.isEmpty)
        state.panel = nil
        state.start(registersHotKey: false)
        check("files of helpers left behind by a Wingsuit that ended suddenly go at the next start", wasThere && HelpersWorld.files.isEmpty, otherwise: "\(HelpersWorld.files)")
        _ = await waitUntil(30) { state.setup.hasCheckedCLI }
        let world = HelpersWorld(harness, screen: screen)
        connect(state, world, screen)
        state.setUsesHelpers(true)
        world.forget()
        let isUnderWay = await beginWithTwo(world, "Pin and flag", [["sleep": 60]])
        let filesBefore = HelpersWorld.files.count
        harness.quit()
        let done = world.pinned + world.flagged
        check("quitting takes away what helpers find their tools by", isUnderWay && filesBefore == 2 && HelpersWorld.files.isEmpty, otherwise: "\(filesBefore) before, \(HelpersWorld.files.count) after; \(world.summary)")
        check("and ends their Claude Codes", await waitUntil(3) { !world.isAnyHelperRunning }, otherwise: "\(world.helperPIDs.filter { kill($0, 0) == 0 }.count) left")
        check("after that, nothing more is done", world.pinned + world.flagged == done)
        let entry = world.newEntries.first
        check("the history says that the request didn't finish, nor did they", entry?.outcome == .didNotFinish(AppState.quitNote) && entry?.actions.filter { $0.text.hasPrefix("A helper worked in ") }.map(\.state) == [.notDone, .notDone],
              otherwise: "\(world.newEntries.map { ($0.outcome, $0.actions.map(\.state)) })")
        UserDefaults().removePersistentDomain(forName: suite)
        // The made-up Mac of the other tests again.
        AppLookup.override = nil
    }
}
