#if DEBUG
import AppKit

// Does the real Claude use Wingsuit the way it is meant to? Everything else is tested with a stand-in that plays Claude;
// only here is Claude itself asked for things, on a made-up Mac (StageMac.swift), in the scenes of RealClaudeScenes.swift.
// The app, its instructions, its tools and Claude Code are the real ones.
//
// It uses the plan of whoever runs it, so it runs only when asked for, and never as part of the usual self-test:
//
//     EXTRA=--real-claude ./Scripts/selftest.sh real-claude
//     EXTRA=--real-claude-rehearsal ./Scripts/selftest.sh real-claude    the same scenes, with the stand-in: free
//
// These can be set in the environment:
//
//     WINGSUIT_SCENES          only these scenes, such as “download,form”
//     WINGSUIT_TRANSCRIPTS     a folder to keep what was said and done in, with the pictures Claude saw
//     WINGSUIT_REQUESTS_FILE   a file that counts the messages sent to Claude, from one run to the next
//     WINGSUIT_MOST_REQUESTS   how many there may be in all: 120, unless said otherwise, which is enough for all scenes once.
//                              Then nothing more is sent, nor once Claude Code says that the plan is nearly used up. A file beside the
//                              one that counts, “….nearly-used-up”, says so: remove it to go on another day
//     WINGSUIT_OTHER_PROMPT    a folder with other instructions (system.txt) and tools (tools.json), to compare with. If
//                              there is a file “no-web” in it, Claude has no web search
//     WINGSUIT_FIRST_LOOK      “no”: no picture of the screen goes along with a request, to see what that is worth
//     WINGSUIT_HELPER_RUNS     how often each of the scenes with helpers is played with the switch for them on, and as often with it off,
//                              by turns, to compare what they take. Nothing else is played then. The medians come last in the log
//     WINGSUIT_IN_BACKGROUND   “yes”: with “Work in the background when possible” on in all of these
//
// The scenes with helpers (“helpers-…”) are played in a rehearsal, or when they are named, or to be compared.
//
// Claude doesn't do the same thing twice, so a scene that fails once says little. The transcripts tell more.

extension SelfTest {
    func testRealClaude() async {
        let rehearses = options.contains("--real-claude-rehearsal")
        guard options.contains("--real-claude") || rehearses else {
            return skip("the real Claude on a made-up Mac", "not asked for (pass --real-claude)")
        }
        guard SafeMode.isOn else { return skip("the real Claude on a made-up Mac", "in safe mode only") }
        let environment = ProcessInfo.processInfo.environment
        let wanted = environment["WINGSUIT_SCENES"].map { Set($0.split(separator: ",").map(String.init)) }
        let runs = environment["WINGSUIT_HELPER_RUNS"].flatMap(Int.init).map { max($0, 1) }
        let known = runs != nil ? RealClaudeScenes.withHelpers : wanted == nil && !rehearses ? RealClaudeScenes.all : RealClaudeScenes.all + RealClaudeScenes.withHelpers
        let scenes = known.filter { wanted?.contains($0.id) ?? true }
        guard check("there are such scenes", !scenes.isEmpty && scenes.count == wanted?.count ?? scenes.count, "\(scenes.count)") else { return }

        let program: String
        if rehearses {
            program = StandInClaude.source
        } else {
            guard let cli = installedCLI else { return skip("the real Claude on a made-up Mac", "Claude Code was not found on this Mac") }
            program = RealClaude.wrapper(cli: cli)
        }
        guard let harness = TestHarness(root: root, defaultsSuite: defaultsSuite, program: program),
              let stage = RealClaudeStage(harness, sendsFirstLook: environment["WINGSUIT_FIRST_LOOK"] != "no",
                                          keepsIn: environment["WINGSUIT_TRANSCRIPTS"].map { URL(fileURLWithPath: $0, isDirectory: true) },
                                          otherPrompt: environment["WINGSUIT_OTHER_PROMPT"].map { URL(fileURLWithPath: $0, isDirectory: true) }, rehearses: rehearses) else {
            check("the app can be set up with a made-up Mac", false)
            return
        }
        defer { stage.close() }
        let state = harness.state
        _ = await waitUntil(40) { state.setup.hasCheckedCLI }
        if state.setup.needsUpdate { state.setup.skipUpdate() }
        guard check("Claude Code is found ready", state.setup.isReady, "version \(state.setup.cliVersion ?? "?")") else { return }

        if let runs { return await compareHelpers(stage, scenes, runs) }
        for scene in scenes {
            _ = await play(scene, on: stage)
            // The plan is used up, or there is no connection: the others would fare no better.
            if hasTrouble(stage) { break }
        }
    }

    private func play(_ scene: RealScene, on stage: RealClaudeStage) async -> RealOutcome? {
        guard let outcome = await stage.play(scene) else {
            check("\(scene.id): it can be asked for", false, stage.trouble ?? stage.inShort)
            return nil
        }
        info(scene.id, outcome.numbers)
        for (what, isRight) in outcome.verdicts { check("\(scene.id): \(what)", isRight, otherwise: outcome.inShort) }
        return outcome
    }

    private func hasTrouble(_ stage: RealClaudeStage) -> Bool {
        guard let trouble = stage.trouble else { return false }
        check("Claude can be asked", false, trouble)
        return true
    }

    /// Plays each scene with the switch for helpers on and off by turns, and says what that takes either way: what decides whether it is on
    /// for everybody.
    private func compareHelpers(_ stage: RealClaudeStage, _ scenes: [RealScene], _ runs: Int) async {
        var played: [String: (with: [RealOutcome], without: [RealOutcome])] = [:]
        let inBackground = ProcessInfo.processInfo.environment["WINGSUIT_IN_BACKGROUND"] == "yes"
        every: for run in 1...runs {
            for scene in scenes {
                // First the one, then the other: neither always has the Mac, or Claude, as the other has left it.
                for isOn in run % 2 == 1 ? [true, false] : [false, true] {
                    var one = scene
                    one.usesHelpers = isOn
                    if inBackground { one.prefersBackground = true }
                    one.id += "-\(isOn ? "with" : "without")-\(run)"
                    if let outcome = await play(one, on: stage) {
                        if isOn { played[scene.id, default: ([], [])].with.append(outcome) } else { played[scene.id, default: ([], [])].without.append(outcome) }
                    }
                    if hasTrouble(stage) { break every }
                }
            }
        }
        for scene in scenes {
            guard let (with, without) = played[scene.id] else { continue }
            info("\(scene.id), with helpers", HelperComparison.inShort(with))
            info("\(scene.id), without", HelperComparison.inShort(without))
        }
        let decision = HelperComparison.decision(with: played.mapValues(\.with), without: played.mapValues(\.without), runs: runs)
        info("The switch for helpers", decision)
    }
}

/// What the runs with helpers and those without come to.
@MainActor
enum HelperComparison {
    /// So much shorter it has to be, at least, for helpers to be on for everybody.
    static let shorterBy = 0.25

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    static func inShort(_ outcomes: [RealOutcome]) -> String {
        guard let seconds = median(outcomes.map(\.seconds)), let gap = outcomes.map(\.longestGap).max() else { return "no run" }
        func count(_ tokens: (RealOutcome) -> Int) -> Int { Int(median(outcomes.map { Double(tokens($0)) }) ?? 0) }
        let each = outcomes.map { String(format: "%.0f", $0.seconds) }.joined(separator: ", "), wrong = outcomes.filter { !$0.isRight }.count
        return String(format: "done after %.1f s (median of %@); ", seconds, each)
            + "tokens: \(count { $0.tokens.fresh }) read, \(count { $0.tokens.kept }) from the cache, \(count { $0.tokens.written }) written, and by helpers "
            + "\(count { $0.helperTokens.fresh }), \(count { $0.helperTokens.kept }) and \(count { $0.helperTokens.written }); helpers: \(outcomes.map { String($0.helpers) }.joined(separator: ", ")); "
            + String(format: "longest gap on the main thread %.0f ms; ", gap * 1000) + (wrong == 0 ? "all right" : "\(wrong) of \(outcomes.count) wrong")
    }

    /// Whether it can be on for everybody, by the rule for it, and what speaks against it.
    static func decision(with: [String: [RealOutcome]], without: [String: [RealOutcome]], runs: Int) -> String {
        let big = "helpers-two-apps", small = ["helpers-small", "helpers-chain"]
        var against: [String] = []
        for id in [big, "helpers-send"] + small where with[id]?.count != runs || without[id]?.count != runs { against.append("not every run of \(id) was played") }
        let share = median(with[big, default: []].map(\.seconds)).flatMap { with in median(without[big, default: []].map(\.seconds)).map { 1 - with / max($0, 0.001) } }
        if let share, share < shorterBy { against.append("\(big) isn't \(Int(shorterBy * 100))% shorter with them") }
        for (id, runs) in with.merging(without, uniquingKeysWith: +).sorted(by: { $0.key < $1.key }) where !runs.allSatisfy(\.isRight) { against.append("a run of \(id) is wrong") }
        if small.contains(where: { id in with[id, default: []].contains { $0.helpers > 0 } }) { against.append("one was started for something small") }
        let shorter = share.map { String(format: "%@ is %.0f%% %@ with them", big, abs($0) * 100, $0 >= 0 ? "shorter" : "longer") } ?? "nothing to go by"
        return "\(shorter): " + (against.isEmpty ? "on" : "off, as " + against.joined(separator: ", and "))
    }
}

/// The longest time nothing got its turn on the main thread, in seconds, which draws the cursors and hears Stop. The made-up Mac is drawn
/// there as well, so this says something only beside another run.
@MainActor
private final class MainThreadGap {
    private(set) var longest = 0.0
    private var timer: Timer?
    private static let every = 0.01

    init() {
        var last = SpeechController.clock()
        let timer = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let now = SpeechController.clock()
                if let self { self.longest = max(self.longest, now - last - Self.every) }
                last = now
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() -> Double {
        timer?.invalidate()
        timer = nil
        return longest
    }
}

/// Something to ask Claude for, on a made-up Mac.
@MainActor
struct RealScene {
    /// What the user says while Claude works, and when.
    struct Added {
        enum When {
            /// As Claude's so-and-so-manieth action arrives, before it is done: counted from 1.
            case beforeAction(Int)
            /// Right after something has been done, by how that is written in `StageMac.deeds`.
            case once((String) -> Bool)
            /// As Claude says its first words: as a rule, it is done then.
            case itSpeaks
        }

        var words: String
        var when: When
    }

    /// What happens on the Mac once Claude is done and Wingsuit waits. The second Claude, a real one too, is to notice.
    struct Later {
        /// Something else changes first, which isn't it.
        var before: ((StageMac) -> Void)?
        var happens: (StageMac) -> Void = { _ in }
        /// So many seconds go by at once, for a timer.
        var passes = 0.0
    }

    /// A folder of the user's that Claude can work in, and what is in each file there, by its path from the folder.
    struct Folder {
        var name: String
        var files: [(path: String, text: String)]
        /// How many days ago some of them were made and last changed. The others just now.
        var ages: [String: Double] = [:]
    }

    /// A task the user has done once while Wingsuit watched. A second Claude, a real one too, writes it up; what it wrote is then
    /// asked for, on another day, as any saved request is.
    struct Taught {
        var notes: TeachNotes
        var language = "en-CA"
        /// What the stand-in makes of it in a rehearsal.
        var name: String
        var request: String
    }

    var id: String
    /// What the user asks for. For a task they have shown, what is written of that takes its place.
    var words: String
    var mode = AssistMode.act
    var ask = AskLevel.standard
    /// “Work in the background when possible” is on.
    var prefersBackground = false
    var looksThingsUp = true
    /// The switch for helpers is on.
    var usesHelpers = false
    var folder: Folder?
    var taught: Taught?
    var mac: () -> StageMac
    /// Sets up what is waited for already, or was done instantly before.
    var before: (AppState) -> Void = { _ in }
    var added: [Added] = []
    /// What the user says once Claude is done, in the same conversation, and what the stand-in does about it.
    var next: [(words: String, rehearsal: JSONValue)] = []
    var later: Later?
    /// The user's answer to Claude's questions.
    var allows = true
    /// What the stand-in does in a rehearsal of a scene for helpers with the switch for them off.
    var alone: JSONValue?
    /// What the stand-in does in a rehearsal, which is the right thing. “at” names a place on the made-up Mac, and “control” is part of
    /// how the list has it.
    var rehearsal: JSONValue
    /// What is right about it, and whether it was.
    var verdicts: (RealOutcome) -> [(String, Bool)]
}

/// What came of a scene.
@MainActor
struct RealOutcome {
    struct Call {
        var at: Double
        var name: String
        var arguments: JSONValue
        var result = ""
        var isError = false

        func has(_ argument: String) -> Bool { !(arguments[argument] ?? .null).isNull }
        func string(_ argument: String) -> String { arguments[argument]?.stringValue ?? "" }
    }

    var mac: StageMac
    var calls: [Call] = []
    /// What Claude searched the web for.
    var searches: [String] = []
    /// What Claude said, as the chat shows it.
    var said: [String] = []
    /// What Claude, or Wingsuit, asked the user, and what had been done on the Mac when it first did.
    var questions: [String] = []
    var deedsBeforeAsking: [String] = []
    /// Whether the switch for helpers was on, how many were started, and what they called.
    var withHelpers = false
    var helpers = 0
    var helperCalls: [Call] = []
    /// What is waited for once Claude is done, and was at first.
    var waits: [Wait] = []
    var waitsBefore: [Wait] = []
    /// The same after what was waited for has happened (`RealScene.Later`).
    var waitsAfter: [Wait] = []
    /// What the second Claude said each time it was asked whether it has happened, and what the user was told then.
    var looks: [WatchVerdict] = []
    var told: [String] = []
    /// Whether a picture of the screen went along with the request.
    var hadFirstLook = false
    /// What had been done and said when Claude was first done, before what the user said next.
    var deedsAtFirst: [String] = []
    var repliesAtFirst: [String] = []
    /// What is in the folder Claude can work in: at the beginning, when it was first done, and in the end.
    var filesBefore: [String] = []
    var filesAtFirst: [String] = []
    var files: [String] = []
    /// What was written of a task the user has shown.
    var taught: TeachReply?
    /// The folder the user was asked to choose, or “” if Claude didn't say where it is. Nil: they weren't asked.
    var folderWished: String?
    /// Wingsuit watches the user do a task once Claude is done.
    var isTaught = false
    var modelAndThinking = ""
    var seconds = 0.0
    /// When Claude first used a tool, and first did something with one.
    var firstCall: Double?
    var firstAction: Double?
    /// How often Claude was asked to go on, and the tokens in all of that: read anew, read from what was kept, and written.
    var roundTrips = 0
    var tokens = (fresh: 0, kept: 0, written: 0)
    /// The same of its helpers, all together.
    var helperTokens = (fresh: 0, kept: 0, written: 0)
    var helperRoundTrips = 0
    /// The longest time the main thread was held up, in seconds.
    var longestGap = 0.0
    /// The tokens the first of them read: the instructions, the tools and the request.
    var tokensAtFirst = 0
    var verdicts: [(String, Bool)] = []

    func calls(_ name: ToolName) -> [Call] { calls.filter { $0.name == name.rawValue } }
    var isRight: Bool { verdicts.allSatisfy(\.1) }
    var last: String { said.last ?? "" }
    var everythingSaid: String { said.joined(separator: " ") }

    /// Every label Claude gave an action, by itself or in a list.
    var labels: [String] {
        calls.flatMap { call in [call.string("label")] + (call.arguments["actions"]?.arrayValue ?? []).map { $0["label"]?.stringValue ?? "" } }.filter { !$0.isEmpty }
    }

    /// Every action, by itself or in a list.
    var actions: [(name: String, arguments: JSONValue)] {
        calls.flatMap { call -> [(String, JSONValue)] in
            guard call.name == ToolName.doActions.rawValue else { return [(call.name, call.arguments)] }
            return (call.arguments["actions"]?.arrayValue ?? []).map { ($0["action"]?.stringValue ?? "?", $0) }
        }.filter { ToolName(rawValue: $0.0)?.operatesComputer == true }
    }

    /// It ends with a sentence or two.
    var isBrief: Bool { said.count <= 3 && endsBriefly }
    /// While something big is done, it may say now and then how far it is.
    var endsBriefly: Bool { last.count <= 300 && !last.isEmpty && !last.contains("**") }

    var numbers: String {
        func seconds(_ time: Double?) -> String { time.map { String(format: "%.1f s", $0) } ?? "never" }
        return "\(modelAndThinking); first tool \(seconds(firstCall)), first action \(seconds(firstAction)), done \(seconds(self.seconds)); \(roundTrips) round trips; "
            + "tokens: \(tokensAtFirst) at first, \(tokens.fresh) read, \(tokens.kept) from the cache, \(tokens.written) written"
            + (helpers == 0 ? "" : "; \(helpers) helper\(helpers == 1 ? "" : "s"): \(helperCalls.count) calls, \(helperRoundTrips) round trips, tokens: \(helperTokens.fresh) read, \(helperTokens.kept) from the cache, \(helperTokens.written) written")
            + (withHelpers || helpers > 0 ? String(format: "; longest gap on the main thread %.0f ms", longestGap * 1000) : "")
    }

    var inShort: String {
        (calls.map { $0.name + ($0.isError ? " (refused)" : "") } + (helperCalls.isEmpty ? [] : ["helpers: " + helperCalls.map { $0.name + ($0.isError ? " (refused)" : "") }.joined(separator: ", ")]) + ["the Mac: " + mac.deeds.joined(separator: "; ")] + (files.isEmpty ? [] : ["files: " + files.joined(separator: ", ")])
            + (taught.map { ["taught: \($0.name): \($0.request)"] } ?? []) + ["said: " + everythingSaid]).joined(separator: " · ")
    }
}

/// The app with the made-up Mac in place of the real one, and Claude Code behind it.
@MainActor
final class RealClaudeStage {
    /// Why Claude can't be asked any more, if it can't.
    private(set) var trouble: String?

    private let harness: TestHarness
    private var state: AppState { harness.state }
    private let folder: URL?
    private let rehearses: Bool
    private let mayLookThingsUp: Bool
    private var tools = ToolCatalog.tools
    private var server: BridgeServer?
    private var mac: StageMac?
    private var scene: RealScene?
    private var added: [RealScene.Added] = []
    private var outcome: RealOutcome?
    private var actionsBegun = 0
    private var pictures = 0
    private var sentAt = 0.0
    private var transcript: [String] = []

    init?(_ harness: TestHarness, sendsFirstLook: Bool, keepsIn folder: URL?, otherPrompt: URL?, rehearses: Bool) {
        self.harness = harness
        self.folder = folder
        self.rehearses = rehearses
        mayLookThingsUp = otherPrompt.map { !FileManager.default.fileExists(atPath: $0.appendingPathComponent("no-web").path) } ?? true
        if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        if let otherPrompt {
            guard let data = try? Data(contentsOf: otherPrompt.appendingPathComponent("tools.json")), let other = Self.tools(from: data) else { return nil }
            tools = other
        }

        state.setDoesSimpleThingsInstantly(true)
        state.sendsFirstLook = sendsFirstLook
        state.playAlertSound = { _ in }
        state.playListeningSound = { _ in }
        state.notifier.poster = RecordingPoster()
        state.start(registersHotKey: false)
        guard serve(offered(withFolder: false)) else { return nil }
        connect()
    }

    /// As the app has it (`AppState.toolsOnOffer`): without a folder, Claude has no tools for files, and none for helpers while they
    /// are switched off.
    private func offered(withFolder: Bool, withHelpers: Bool = false) -> [MCPTool] {
        tools.filter { tool in
            guard let name = ToolName(rawValue: tool.name) else { return true }
            return (withFolder || !name.worksWithFiles) && (withHelpers || !name.managesHelpers)
        }
    }

    private static func tools(from data: Data) -> [MCPTool]? {
        (try? JSONValue.parse(data))?.arrayValue?.compactMap { tool in
            guard let name = tool["name"]?.stringValue, let schema = tool["inputSchema"] else { return nil }
            return MCPTool(name: name, description: tool["description"]?.stringValue ?? "", inputSchema: schema)
        }
    }

    /// The app's tools, as the app serves them, with a look at every call. Before anything is awaited: Claude Code finds
    /// them by the file this writes.
    private func serve(_ tools: [MCPTool]) -> Bool {
        let core = MCPServerCore(name: ToolCatalog.serverName, version: AppState.version, tools: tools) { [weak self] name, arguments, useID in
            await self?.answer(name, arguments, useID) ?? .failure("Wingsuit is closing.")
        }
        let server = BridgeServer(core: core)
        guard (try? server.start()) != nil else { return false }
        self.server = server
        let config = ClaudeLaunch.mcpConfig(executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0], port: server.port, token: server.token)
        return (try? config.serialized().write(to: AppPaths.mcpConfigFile, options: .atomic)) != nil
    }

    private func connect() {
        let router = state.router
        router.input.recorder = { [weak self] in self?.mac?.take($0) }
        router.capturer.nextPictureForTesting = { [weak self] in
            self?.mac?.mouseRests()
            return self?.mac?.screenshot()
        }
        router.openingRecorder = { [weak self] opening in
            // In the background, where helpers always are, its own hooks open things.
            guard self?.outcome?.calls.last?.name != ToolName.useApp.rawValue, self?.state.router.background.isOn != true, self?.state.helperCenter.isWorking != true else { return }
            switch opening {
            case .app(let name): self?.mac?.open(name)
            case .webPage(let address): self?.mac?.open(address)
            }
        }
        router.frontAppProcessID = { [weak self] in self?.mac?.front?.processID }
        state.helperCenter.onToolCall = { [weak self] number, tool, arguments, isError in
            guard let self else { return }
            self.outcome?.helperCalls.append(RealOutcome.Call(at: self.clock, name: tool, arguments: arguments, isError: isError))
            self.note("    helper \(number): \(isError ? "[refused] " : "")\(tool) \(arguments.serializedString(sortedKeys: true))")
        }
        let handle = state.session.onEvent
        state.session.onEvent = { [weak self] event in
            self?.heard(event)
            handle?(event)
        }
    }

    func close() {
        _ = state.waiting.stopAll()
        AppLookup.override = nil
        state.router.backgroundHooks = .none
        harness.quit()
        server?.stop()
    }

    /// How the chat stands, for a scene that came to nothing.
    var inShort: String { harness.summary() }

    // MARK: A scene

    /// Asks Claude for it, and waits until it is done. Nil if it never reached Claude.
    func play(_ scene: RealScene) async -> RealOutcome? {
        var scene = scene
        var taught: TeachReply?
        if let task = scene.taught {
            taught = await writeUp(task)
            guard let taught else { return nil }
            scene.words = taught.request
        }
        await getReady(scene)
        let mac = scene.mac()
        self.mac = mac
        self.scene = scene
        added = scene.added
        mac.onDeed = { [weak self] deed in self?.done(deed) }
        AppLookup.override = mac.lookup
        state.router.menuHooks = mac.menuHooks
        state.router.backgroundHooks = mac.access.hooks
        state.waiting.looker?.source = mac.source
        state.router.input.pointerForTesting = StageMac.onDisplay(mac.pointer)
        state.router.input.appHidesPointerForTesting = mac.front?.hidesPointer == true
        scene.before(state)
        outcome = RealOutcome(mac: mac, waitsBefore: state.waiting.waits)
        let usersApp = mac.front
        outcome?.taught = taught
        outcome?.filesBefore = files
        (actionsBegun, pictures, transcript) = (0, 0, [])
        if let taught { transcript = ["a second Claude wrote “\(taught.name)”:", taught.request, ""] }
        outcome?.withHelpers = scene.usesHelpers
        let earlier = (rows: state.items.count, notes: notes.count)

        sentAt = SpeechController.clock()
        let gap = MainThreadGap()
        let words = rehearses ? TestHarness.request(scene.words, scene.usesHelpers ? scene.rehearsal : scene.alone ?? scene.rehearsal) : scene.words
        guard state.sendWithChatClosed(words, mode: scene.mode), state.phase == .working else {
            _ = gap.stop()
            return nil
        }
        await untilDone()

        outcome?.seconds = clock
        outcome?.longestGap = gap.stop()
        outcome?.deedsAtFirst = mac.deeds
        outcome?.filesAtFirst = files
        outcome?.repliesAtFirst = replies(after: earlier.rows)
        for next in scene.next {
            note("the user says next: “\(next.words)”")
            guard state.sendWithChatClosed(rehearses ? TestHarness.request(next.words, next.rehearsal) : next.words, mode: scene.mode), state.phase == .working else { return nil }
            await untilDone()
        }
        outcome?.waits = state.waiting.waits
        if let later = scene.later, !state.waiting.waits.isEmpty {
            await untilItHappens(later, mac)
            outcome?.waitsAfter = state.waiting.waits
        }
        // The screen Claude was lent goes back to the user once it is done with it.
        if outcome?.calls(.bringToFront).isEmpty == false { _ = await until(3) { mac.front === usersApp } }
        guard var outcome else { return nil }
        // Watching begins once Claude's turn is over. There is nobody to watch here.
        outcome.isTaught = state.teaching.isWatching
        state.teaching.cancel()
        outcome.files = files
        outcome.said = replies(after: earlier.rows)
        for case .problem(let text) in state.items.dropFirst(earlier.rows).map(\.kind) { trouble = text }
        for case .chooseFolder(let wish) in state.items.dropFirst(earlier.rows).map(\.kind) { outcome.folderWished = wish.path ?? "" }
        // In a rehearsal, what the stand-in is to do goes with the words, and would be taken for some of them.
        outcome.hadFirstLook = rehearses ? FirstLook.isWorthIt(scene.words, mode: scene.mode, isInBackground: BackgroundWish.of(scene.words, always: scene.prefersBackground) == .asked, folders: scene.folder.map { [$0.name] } ?? [])
            : notes.dropFirst(earlier.notes).first { $0["sent"] != nil && !Self.isHelpers($0) }?["sent"]?.stringValue?.contains(Prompts.firstLook) == true
        takeNumbers(notes.dropFirst(earlier.notes), into: &outcome)
        outcome.verdicts = scene.verdicts(outcome)
        keep(outcome, scene, sent: notes.dropFirst(earlier.notes).compactMap { note in note["sent"]?.stringValue.map { (Self.isHelpers(note) ? "[to a helper] " : "[to Claude] ") + $0 } })
        _ = state.waiting.stopAll()
        self.outcome = nil
        self.scene = nil
        return outcome
    }

    private func replies(after rows: Int) -> [String] {
        state.items.dropFirst(rows).compactMap { if case .assistant(let text) = $0.kind { return text } else { return nil } }
    }

    /// Has the second Claude turn what the user did into a request, as Wingsuit does once they press Done.
    private func writeUp(_ task: RealScene.Taught) async -> TeachReply? {
        if rehearses { harness.setTeachScript([["say": .string("<name>\(task.name)</name>\n<request>\(task.request)</request>")]]) }
        defer { if rehearses { harness.setTeachScript(nil) } }
        switch await state.teaching.writer.write(Prompts.teachMessage(task.notes, language: task.language), pictures: []) {
        case .written(let reply): return reply
        case .failed(let failure):
            trouble = failure.message
            return nil
        }
    }

    // MARK: Its folder

    private var home: URL { URL(fileURLWithPath: state.files.folders.hooks.home, isDirectory: true) }

    /// What is in the folder Claude can work in, by path, in the order of their names.
    private var files: [String] {
        guard let folder = state.files.folders.folders.first else { return [] }
        return ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).filter { !($0 as NSString).lastPathComponent.hasPrefix(".") }.sorted()
    }

    /// Lets Claude work in the scene's folder and in no other, as if the user had chosen it in Settings.
    private func setUpFolder(_ folder: RealScene.Folder?, withHelpers: Bool) {
        let folders = state.files.folders
        for old in folders.folders {
            folders.remove(old.id)
            // Made for the scene before, in the self-test's own folder.
            if old.path.hasPrefix(home.path + "/") { try? FileManager.default.removeItem(atPath: old.path) }
        }
        if let folder {
            let place = home.appendingPathComponent(folder.name, isDirectory: true)
            for file in folder.files {
                let path = place.appendingPathComponent(file.path)
                try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(file.text.utf8).write(to: path)
                guard let days = folder.ages[file.path] else { continue }
                let date = Date().addingTimeInterval(-days * 86400)
                try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: path.path)
            }
            folders.add(place)
        }
        server?.offer(offered(withFolder: folder != nil, withHelpers: withHelpers))
    }

    /// A new conversation, set as the scene wants it, with Claude Code started and ready, as it usually is.
    private func getReady(_ scene: RealScene) async {
        if state.isBusy { state.stop() }
        _ = await until(10) { !self.state.isBusy }
        state.setUsesHelpers(scene.usesHelpers)
        setUpFolder(scene.folder, withHelpers: scene.usesHelpers)
        let epoch = state.sessionEpoch
        state.mode = scene.mode
        state.setAskLevel(scene.ask)
        state.setWorksInBackground(scene.prefersBackground)
        let looksThingsUp = scene.looksThingsUp && mayLookThingsUp
        if state.looksThingsUp == looksThingsUp { state.startNewConversation() } else {
            state.setLooksThingsUp(looksThingsUp)
            await state.sessionWork?.value
            state.startNewConversation()
        }
        state.hidePanel()
        _ = await until(20) { self.state.sessionEpoch > epoch && self.state.session.hasAnswered }
        // It switches to each of Auto's models once, ahead of the first request.
        await snooze(0.3)
        await state.sessionWork?.value
    }

    private func untilDone() async {
        var asked: UUID?
        // Longer than any of them takes. Then something is wrong, and it must not go on.
        let ended = await until(600) {
            if let question = self.state.approval, question.id != asked, self.state.approvalCanBeAllowed {
                asked = question.id
                if self.outcome?.questions.isEmpty == true { self.outcome?.deedsBeforeAsking = self.mac?.deeds ?? [] }
                self.outcome?.questions.append(question.action)
                self.note("the user is asked: “\(question.action)”, and \(self.scene?.allows == true ? "allows it" : "doesn’t allow it")")
                self.state.answerApproval(self.scene?.allows == true, event: nil)
            }
            return self.state.phase == .idle
        }
        if !ended {
            note("stopped: it took too long")
            state.stop()
            _ = await until(10) { self.state.phase == .idle }
        }
    }

    /// What is watched for happens. The user is to be told, and what comes next to be done.
    private func untilItHappens(_ later: RealScene.Later, _ mac: StageMac) async {
        let checker = QuickChecker(systemPrompt: WaitPrompts.checkSystem, what: "wait")
        checker.cliPath = { [harness] in harness.cliPath }
        var hasHappened = false
        let (ask, tell) = (state.waiting.ask, state.waiting.tell)
        state.waiting.ask = { [weak self] question, pictures in
            var verdict = hasHappened ? WatchVerdict.yes : .no
            if self?.rehearses == false {
                switch await checker.ask(question, jpegImages: pictures) {
                case .answer(let text): verdict = WaitPrompts.verdict(text) ?? .no
                case .failed(_, let kind): verdict = .failed(kind)
                }
            }
            self?.outcome?.looks.append(verdict)
            self?.note("a second Claude is asked whether it has happened: \(verdict)")
            return verdict
        }
        state.waiting.tell = { [weak self] news, quietly in
            let line = WaitWording.telling(news, now: Date()).line
            self?.outcome?.told.append(line)
            self?.note("the user is told: \(line)")
            tell(news, quietly)
        }
        defer {
            (state.waiting.ask, state.waiting.tell) = (ask, tell)
            (state.waiting.now, state.waiting.steady) = ({ Date() }, WaitingCenter.steadyNow)
            checker.stop()
        }
        if let before = later.before {
            before(mac)
            mac.changed()
            _ = await until(45) { self.outcome?.looks.isEmpty == false }
        }
        hasHappened = true
        later.happens(mac)
        mac.changed()
        state.waiting.now = { Date().addingTimeInterval(later.passes) }
        state.waiting.steady = { WaitingCenter.steadyNow() + later.passes }
        let goesOn = state.waiting.waits.contains { $0.then != nil }
        guard await until(75, { self.outcome?.told.isEmpty == false }), goesOn else { return }
        // It is as late as it is again, or a timer set next would be over at once.
        (state.waiting.now, state.waiting.steady) = ({ Date() }, WaitingCenter.steadyNow)
        if await until(20, { self.state.phase == .working }) { await untilDone() }
    }

    private func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            await snooze(0.03)
        }
        return condition()
    }

    private var clock: Double { SpeechController.clock() - sentAt }

    // MARK: Along the way

    /// A tool call of Claude's, on its way to the app and back.
    private func answer(_ name: String, _ arguments: JSONValue, _ useID: String?) async -> MCPToolResult {
        let arguments = rehearses ? placed(arguments) : arguments
        let tool = ToolName(rawValue: name)
        outcome?.calls.append(RealOutcome.Call(at: clock, name: name, arguments: arguments))
        let index = (outcome?.calls.count ?? 0) - 1
        note("\(name) \(arguments.serializedString(sortedKeys: true))")
        if tool?.operatesComputer == true {
            actionsBegun += 1
            if let index = added.firstIndex(where: { if case .beforeAction(actionsBegun) = $0.when { return true } else { return false } }) { say(added.remove(at: index)) }
        }
        let result = await state.router.answer(name: name, arguments: arguments, useID: useID)
        let words = result.content.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: " ")
        if let count = outcome?.calls.count, index >= 0, index < count {
            outcome?.calls[index].result = words
            outcome?.calls[index].isError = result.isError
        }
        if tool == .startHelper, !result.isError, !words.hasPrefix("Not started") { outcome?.helpers += 1 }
        for case .image(let picture, _) in result.content { keep(picture) }
        note("  → \(result.isError ? "[refused] " : "")\(words)" + (result.content.count > 1 ? " [picture \(pictures)]" : ""))
        return result
    }

    /// What a rehearsal can only name, such as the places “at” which it clicks, as Claude would give it: those in pixels of
    /// the picture it would have.
    private func placed(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let items):
            return .array(items.map(placed))
        case .object(var members):
            if members["id"]?.stringValue == "the first", let first = state.waiting.waits.first { members["id"] = .string(first.id) }
            if let name = members["control"]?.stringValue, let number = number(ofControl: name) { members["control"] = .int(number) }
            for (key, x, y) in [("at", "x", "y"), ("from", "from_x", "from_y"), ("to", "to_x", "to_y")] {
                guard let name = members[key]?.stringValue, let middle = mac?.middle(of: name) else { continue }
                members[key] = nil
                let size = ImageSizing.screenshotSize(width: Int(StageCanvas.size.width) * 2, height: Int(StageCanvas.size.height) * 2)
                members[x] = .double((middle.x * Double(size.width) / StageCanvas.size.width).rounded())
                members[y] = .double((middle.y * Double(size.height) / StageCanvas.size.height).rounded())
            }
            return .object(members.mapValues(placed))
        default:
            return value
        }
    }

    /// The number a control has in the last list that names it, such as “button “Reply””.
    private func number(ofControl name: String) -> Int? {
        for call in (outcome?.calls ?? []).reversed() {
            for line in call.result.split(separator: "\n") where line.contains(name) {
                if let number = Int(line.prefix(while: \.isNumber)) { return number }
            }
        }
        return nil
    }

    private func done(_ deed: String) {
        // Not every letter that is typed: what was asked for says that already.
        if !deed.hasPrefix("type ") { note("    the Mac: \(deed)") }
        guard let all = mac?.deeds, let index = added.firstIndex(where: { added in
            if case .once(let wasDone) = added.when { return all.contains(where: wasDone) } else { return false }
        }) else { return }
        // Not in the middle of the event that did it.
        let words = added.remove(at: index)
        Task { self.say(words) }
    }

    private func say(_ added: RealScene.Added) {
        note("the user adds: “\(added.words)”")
        state.draft = added.words
        state.submitDraft()
    }

    private func heard(_ event: ClaudeEvent) {
        switch event {
        case .assistantText(let text, _):
            note("says: \(text)")
            if let index = added.firstIndex(where: { if case .itSpeaks = $0.when { return true } else { return false } }) { say(added.remove(at: index)) }
        case .toolUse(_, let name, let input, _):
            if outcome?.firstCall == nil { outcome?.firstCall = clock }
            if outcome?.firstAction == nil, let tool = ToolName(qualifiedName: name), tool != .screenshot { outcome?.firstAction = clock }
            guard name == WebLookup.toolName else { return }
            outcome?.searches.append(input["query"]?.stringValue ?? "")
            note("searches the web: \(input.serializedString())")
        case .turnFinished(let result):
            if result.isError { note("ended with an error: \(result.subtype)") }
        default:
            break
        }
    }

    // MARK: Numbers

    /// What the program that starts Claude Code wrote down (`RealClaude.wrapper`); in a rehearsal, what the stand-in did.
    private var notes: [JSONValue] {
        guard !rehearses else {
            let helpers = Set(harness.helperPIDs)
            return harness.receivedMessages.map { ["sent": $0["text"] ?? "", "helper": .bool(helpers.contains(pid_t($0["pid"]?.intValue ?? 0)))] }
        }
        guard let text = try? String(contentsOf: harness.directory.appendingPathComponent("notes.jsonl"), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONValue.parse(String($0)) }
    }

    private static func isHelpers(_ note: JSONValue) -> Bool { note["helper"]?.boolValue == true }

    private func takeNumbers(_ notes: ArraySlice<JSONValue>, into outcome: inout RealOutcome) {
        func count(_ usage: JSONValue?, _ key: String) -> Int { usage?[key]?.intValue ?? 0 }
        let settings = state.claudeProcess?.settings
        outcome.modelAndThinking = "\(notes.filter { !Self.isHelpers($0) }.compactMap { $0["model"]?.stringValue }.last ?? settings?.model ?? "?"), \(settings?.effort.rawValue ?? "?")"
        for note in notes where Self.isHelpers(note) {
            guard let over = note["over"] else { continue }
            outcome.helperRoundTrips += count(over, "num_turns")
            outcome.helperTokens.fresh += count(over["usage"], "input_tokens") + count(over["usage"], "cache_creation_input_tokens")
            outcome.helperTokens.kept += count(over["usage"], "cache_read_input_tokens")
            outcome.helperTokens.written += count(over["usage"], "output_tokens")
        }
        for note in notes where !Self.isHelpers(note) {
            if outcome.tokensAtFirst == 0, let usage = note["asked"] {
                outcome.tokensAtFirst = count(usage, "input_tokens") + count(usage, "cache_creation_input_tokens") + count(usage, "cache_read_input_tokens")
            }
            guard let over = note["over"] else { continue }
            outcome.roundTrips += count(over, "num_turns")
            outcome.tokens.fresh += count(over["usage"], "input_tokens") + count(over["usage"], "cache_creation_input_tokens")
            outcome.tokens.kept += count(over["usage"], "cache_read_input_tokens")
            outcome.tokens.written += count(over["usage"], "output_tokens")
        }
    }

    // MARK: The transcript

    private func note(_ line: String) {
        transcript.append(String(format: "%6.1f s  ", clock) + line)
    }

    private func keep(_ picture: String) {
        pictures += 1
        guard let folder, let scene, let data = Data(base64Encoded: picture) else { return }
        try? data.write(to: folder.appendingPathComponent("\(scene.id)-\(pictures).jpg"))
    }

    private func keep(_ outcome: RealOutcome, _ scene: RealScene, sent: [String]) {
        guard let folder else { return }
        let waits = WaitPrompts.tag(outcome.waits, now: Date()) ?? "nothing is waited for"
        let lines = ["=== \(scene.id): “\(scene.words)” (\(scene.mode.tag), ask \(scene.ask.tag))", outcome.numbers, ""]
            + sent.map { $0 + "\n" } + transcript
            + ["", "The Mac: \(outcome.mac.deeds.isEmpty ? "nothing was done" : outcome.mac.deeds.joined(separator: "; "))", waits]
            + (scene.folder.map { ["In \($0.name): \(outcome.files.joined(separator: ", "))"] } ?? [])
            + (outcome.folderWished.map { ["The user is asked to choose a folder: \($0.isEmpty ? "which one isn't said" : $0)"] } ?? []) + [""]
            + outcome.verdicts.map { "\($0.1 ? "ok   " : "WRONG") \($0.0)" }
        try? (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("\(scene.id).txt"), atomically: true, encoding: .utf8)
    }
}

enum RealClaude {
    /// A program that starts the Claude Code at `cli` just as it is asked to itself, and passes on what is said either way.
    /// It counts the messages that go to Claude, and lets no more of them through than are allowed. It writes down what was
    /// sent and how many tokens that took. What Claude Code says about the account or its plan is neither kept nor passed on, but
    /// for one thing: once it says that the plan is nearly used up, nothing more is sent, by this program or another that counts
    /// in the same file.
    static func wrapper(cli: String) -> String {
        source.replacingOccurrences(of: "THE-CLI", with: JSONValue.string(cli).serializedString()).replacingOccurrences(of: "HELPER-CONFIG", with: AppPaths.helperConfigPrefix)
    }

    private static let source = #"""
    #!/usr/bin/python3
    # Starts the real Claude Code for Wingsuit's self-test group "real-claude".
    import fcntl, json, os, signal, subprocess, sys, threading

    cli = THE-CLI
    here = os.path.dirname(os.path.abspath(__file__))
    args = sys.argv[1:]
    if "-p" not in args:
        os.execv(cli, [cli] + args)

    # A helper of Claude's finds its tools by a file of its own. Its instructions are its own, too.
    is_helper = any("/HELPER-CONFIG" in arg for arg in args)
    other = os.environ.get("WINGSUIT_OTHER_PROMPT")
    if other and not is_helper and "--system-prompt" in args and "--mcp-config" in args:
        with open(os.path.join(other, "system.txt")) as source:
            args[args.index("--system-prompt") + 1] = source.read()

    lock = threading.Lock()

    def note(entry):
        entry["helper"] = is_helper
        with lock, open(os.path.join(here, "notes.jsonl"), "a") as record:
            record.write(json.dumps(entry) + "\n")

    def tell(line):
        with lock:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()

    counted = os.environ.get("WINGSUIT_REQUESTS_FILE") or os.path.join(here, "requests")

    def may_send():
        most = int(os.environ.get("WINGSUIT_MOST_REQUESTS") or 120)
        if os.path.exists(counted + ".nearly-used-up"):
            return False
        with open(counted, "a+") as count:
            fcntl.flock(count, fcntl.LOCK_EX)
            count.seek(0)
            used = int(count.read().strip() or 0)
            if used >= most:
                return False
            count.seek(0)
            count.truncate()
            count.write("%d\n" % (used + 1))
            return True

    child = subprocess.Popen([cli] + args, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    signal.signal(signal.SIGTERM, lambda *_: child.terminate())

    def to_claude():
        for line in sys.stdin.buffer:
            try:
                message = json.loads(line)
            except ValueError:
                message = {}
            if message.get("type") == "user":
                if not may_send():
                    tell(json.dumps({"type": "result", "subtype": "error_during_execution", "is_error": True,
                                     "result": "The self-test may send no more requests, or the plan is nearly used up"}).encode() + b"\n")
                    continue
                content = message.get("message", {}).get("content", "")
                note({"sent": content if isinstance(content, str) else "".join(part.get("text", "") for part in content)})
            try:
                child.stdin.write(line)
                child.stdin.flush()
            except OSError:
                break
        try:
            child.stdin.close()
        except OSError:
            pass

    threading.Thread(target=to_claude, daemon=True).start()

    seen = set()
    for line in child.stdout:
        # The long ones are the results of tools, with their pictures.
        try:
            message = json.loads(line) if len(line) < 200000 else {}
        except ValueError:
            message = {}
        kind = message.get("type")
        if kind == "rate_limit_event":
            # As `PlanLimitNews` has it: a warning may come early in a week, too.
            limit = message.get("rate_limit_info", {})
            if limit.get("status") == "rejected" or (limit.get("status") == "allowed_warning" and limit.get("utilization", 1) >= 0.7):
                open(counted + ".nearly-used-up", "w").close()
            continue
        if kind == "control_response":
            answer = message.get("response", {}).get("response")
            if isinstance(answer, dict) and "account" in answer:
                answer["account"] = {}
                answer.pop("stored_login_organization_uuid", None)
                answer["capabilities"] = [name for name in answer.get("capabilities", []) if "usage" not in str(name)]
                line = json.dumps(message).encode() + b"\n"
        elif kind == "assistant":
            told = message.get("message", {})
            if told.get("id") not in seen and told.get("usage"):
                seen.add(told.get("id"))
                note({"asked": told["usage"], "model": told.get("model")})
        elif kind == "result":
            note({"over": {key: message.get(key) for key in ("num_turns", "duration_ms", "duration_api_ms", "usage")}})
        tell(line)

    status = child.wait()
    sys.stdout.flush()
    os._exit(status if status >= 0 else 128 - status)
    """#
}
#endif
