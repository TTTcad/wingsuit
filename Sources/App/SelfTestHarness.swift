import AppKit
import SwiftUI

/// The whole app, wired up as usual, talking to a stand-in for Claude Code
/// that does what the test's messages tell it to.
@MainActor
final class TestHarness {
    let directory: URL
    let cliPath: String
    let defaults: UserDefaults
    let state: AppState
    let panel: PanelController
    /// The file Claude Code finds the app's tools by, as it was before. There is one per process: this app writes its own
    /// when it starts, and takes it away when it quits.
    private let toolSettingsBefore = try? Data(contentsOf: AppPaths.mcpConfigFile)

    /// `program` is what to use as Claude Code.
    init?(root: URL, defaultsSuite: String, program: String = StandInClaude.source) {
        // A name with a space and an apostrophe, to see that every path is passed on correctly.
        directory = root.appendingPathComponent("stand-in's folder", isDirectory: true)
        let script = directory.appendingPathComponent("claude")
        cliPath = script.path
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.install(program, at: script)
        } catch {
            return nil
        }
        UserDefaults().removePersistentDomain(forName: defaultsSuite)
        guard let defaults = UserDefaults(suiteName: defaultsSuite) else { return nil }
        self.defaults = defaults

        state = AppState(defaults: defaults)
        // Voice is taken as allowed, whatever this Mac says about the test's build, so that the
        // shortcut behaves the same everywhere; the "listening" group tries the other cases.
        state.setup.override = SetupChecker.Override(cliPath: script.path, canSeeScreen: true, canControl: true, voice: .allowed)
        state.setup.refreshPermissions()
        // Listening on after replies would follow every spoken request; the groups written before it
        // expect none. The "wake" group tries it.
        state.setKeepsListeningAfterReplies(false)
        // Nor do they expect “open Safari” to be done without Claude: the "instant" group tries that.
        state.setDoesSimpleThingsInstantly(false)
        // Nor a picture of the screen with what is asked for: the "together14" group tries that.
        state.sendsFirstLook = false
        // Nor that the shortcut does nothing right after listening has ended by itself: the "quickend" group tries that.
        state.pressesDoNothingFor = 0
        // Nor that Claude has tools for helpers: the "helpers" group tries that. What a helper does there is in the task it is given: the
        // stand-in follows the first script in a message, and that of a helper is in the script of the one that starts it.
        state.setUsesHelpers(false)
        panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
    }

    /// Quits this app. Another one in this process, started before it, goes on: it gets its tools back.
    func quit() {
        state.shutDown()
        guard let toolSettingsBefore else { return }
        try? toolSettingsBefore.write(to: AppPaths.mcpConfigFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: AppPaths.mcpConfigFile.path)
    }

    private static func install(_ program: String, at script: URL) throws {
        try Data(program.utf8).write(to: script, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    // MARK: Changing the stand-in

    private func put(_ text: String?, into name: String) {
        let file = directory.appendingPathComponent(name)
        if let text {
            try? text.write(to: file, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Puts another build in its place, the way an update does. Nil brings back the usual one.
    func setVersion(_ version: String?) {
        put(version, into: "version")
        try? Self.install(StandInClaude.source, at: URL(fileURLWithPath: cliPath))
    }

    /// Another version, with the program found staying as it is: a small launcher, such as Volta's, never changes.
    func setVersionBehindLauncher(_ version: String) {
        put(version, into: "version")
    }

    /// The models it says it offers from its next start. Nil brings back the usual ones.
    func setModels(_ models: JSONValue?) {
        put(models?.serializedString(), into: "models.json")
    }

    func setSignedOut(_ signedOut: Bool) {
        put(signedOut ? "" : nil, into: "signed-out")
    }

    /// From its next start, it does not get through to the app's tools.
    func setToolsFail(_ fail: Bool) {
        put(fail ? "" : nil, into: "tools-fail")
    }

    /// From now on, it turns down a change of model or of thinking.
    func setRefusesControls(_ refuses: Bool) {
        put(refuses ? "" : nil, into: "refuse-controls")
    }

    /// From now on, it leaves a change of model or of thinking unanswered.
    func setIgnoresControls(_ ignores: Bool) {
        put(ignores ? "" : nil, into: "ignore-controls")
    }

    /// From its next start, it ends at once without a word, the way one that cannot start does.
    func setEndsAtStart(_ ends: Bool) {
        put(ends ? "" : nil, into: "exit-at-start")
    }

    /// From its next start, it takes this many seconds to start up before it reads anything.
    func setStartUpTime(_ seconds: Double?) {
        put(seconds.map { String($0) }, into: "slow-start")
    }

    /// From now on, a request that goes to this model fails the way it does for a model
    /// the plan does not include. Nil lets every model answer again.
    func setRefusedModel(_ model: String?) {
        put(model, into: "refuse-model")
    }

    /// From its next start, one started on this model says nothing for a moment, then ends,
    /// saying that it cannot use that model: a request may be waiting for it by then. Nil
    /// lets it start as usual again.
    func setRefusedLaunchModel(_ model: String?) {
        put(model, into: "refuse-launch-model")
    }

    /// From now on, it takes this many seconds to answer each change of model or of thinking,
    /// and each question about them, one after the other, while it reads on. Nil: at once.
    func setControlDelay(_ seconds: Double?) {
        put(seconds.map { String($0) }, into: "slow-controls")
    }

    /// From now on, it says yes to a change of thinking, but keeps thinking as before.
    func setIgnoresEffort(_ ignores: Bool) {
        put(ignores ? "" : nil, into: "ignore-effort")
    }

    /// What it says about how much of the plan is used: the answer to `ClaudeStream.usageRequest()`. From its next
    /// start it also says that it can answer that. Nil, as at first: it is one that doesn't know the question.
    func setPlanUsage(_ answer: JSONValue?) {
        put(answer?.serializedString(), into: "usage.json")
    }

    /// From now on, it takes this many seconds to answer that.
    func setPlanUsageDelay(_ seconds: Double?) {
        put(seconds.map { String($0) }, into: "slow-usage")
    }

    /// What the one that writes up a taught task does with it: steps, as in a request. Nil: it writes a short request.
    func setTeachScript(_ steps: JSONValue?) {
        put(steps?.serializedString(), into: "teach-script.json")
    }

    /// From now on, it switches models when asked, but answers with its fixed error, which names the new model.
    func setFailsAfterSwitch(_ fails: Bool) {
        put(fails ? "" : nil, into: "fail-after-switch")
    }

    /// From now on, what it is sent during a turn waits for a turn of its own, even when tools are used meanwhile.
    func setLeavesAdditions(_ leaves: Bool) {
        put(leaves ? "" : nil, into: "leave-additions")
    }

    /// From now on, it never goes on with what it was sent during a turn, and doesn't say so either.
    func setLosesAdditions(_ loses: Bool) {
        put(loses ? "" : nil, into: "lose-additions")
    }

    /// From now on, what Wingsuit tells it of its helpers in a message of its own stays in its queue: no turn begins with it.
    func setHoldsReports(_ holds: Bool) {
        put(holds ? "" : nil, into: "hold-reports")
    }

    /// From now on, it says what it knows the way an older Claude Code does: not which messages a turn answered, nor how
    /// many wait; and Stop does not withdraw those that wait.
    func setSaysLittle(_ littles: Bool) {
        put(littles ? "" : nil, into: "say-little")
    }

    /// From now on, it says as little as one from before 2.1.205: its answer to Stop doesn't mention messages either.
    func setSaysNothing(_ nothing: Bool) {
        put(nothing ? "" : nil, into: "say-nothing")
    }

    /// From now on, it says back what it was sent during a turn, as Claude gets it.
    func setSaysBack(_ says: Bool) {
        put(says ? "" : nil, into: "say-back")
    }

    // MARK: What the stand-in recorded

    private func records(_ name: String) -> [JSONValue] {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONValue.parse(String($0)) }
    }

    /// One entry for every time the stand-in was started as Claude Code.
    var launches: [JSONValue] { records("launches.jsonl") }
    /// The process ids of the relays it started as its tool server.
    var relays: [Int] { records("relays.jsonl").compactMap { $0["pid"]?.intValue } }
    /// The process now standing in for the Claude Code the user talks to.
    var currentPID: pid_t { pid_t(launches.last { !Self.isHelper($0) }?["pid"]?.intValue ?? 0) }
    /// The processes started for helpers, in order.
    var helperPIDs: [pid_t] { launches.filter(Self.isHelper).map { pid_t($0["pid"]?.intValue ?? 0) } }
    private static func isHelper(_ launch: JSONValue) -> Bool {
        launch["args"]?.arrayValue?.contains { $0.stringValue?.contains("/\(AppPaths.helperConfigPrefix)") == true } ?? false
    }
    /// The text of every request that reached it.
    var received: [String] { records("received.jsonl").compactMap { $0["text"]?.stringValue } }
    /// The model and the level of thinking each request that reached it went to.
    var receivedSettings: [(model: String, effort: String)] {
        records("received.jsonl").map { ($0["model"]?.stringValue ?? "?", $0["effort"]?.stringValue ?? "?") }
    }
    /// Every change of model or of thinking it was asked for, with the process that was asked.
    var controls: [(request: JSONValue, pid: Int)] {
        records("controls.jsonl").compactMap { entry in entry["request"].map { ($0, entry["pid"]?.intValue ?? 0) } }
    }
    /// The processes asked how they run, once for each time.
    var readBacks: [Int] { records("readbacks.jsonl").compactMap { $0["pid"]?.intValue } }
    /// What the ones that wrote up a taught task were told, with the content blocks, the model and the process.
    var teachMessages: [(text: String, blocks: [JSONValue], model: String, pid: Int)] {
        records("teach.jsonl").map { ($0["text"]?.stringValue ?? "", $0["blocks"]?.arrayValue ?? [], $0["model"]?.stringValue ?? "?",
                                      $0["pid"]?.intValue ?? 0) }
    }
    /// When each control request was answered, and what it was (such as “set_model”), in order.
    var controlAnswers: [(subtype: String, at: Double)] {
        records("answers.jsonl").map { ($0["subtype"]?.stringValue ?? "?", $0["at"]?.doubleValue ?? 0) }
    }
    /// Every time it was asked how much of the plan is used: what exactly, when, and the process that was asked.
    var planUsageAsks: [(request: JSONValue, at: Double, pid: Int)] {
        records("usage-asks.jsonl").map { ($0["request"] ?? .null, $0["at"]?.doubleValue ?? 0, $0["pid"]?.intValue ?? 0) }
    }
    /// When each request reached it.
    var receivedTimes: [Double] { records("received.jsonl").map { $0["at"]?.doubleValue ?? 0 } }
    /// Every message that reached Claude as it was sent: “text”, “uuid”, “priority”, “origin”, and “mid_turn”, true for
    /// one that Claude read during a turn.
    var receivedMessages: [JSONValue] { records("received.jsonl") }
    /// The process each request reached.
    var receivedPIDs: [Int] { records("received.jsonl").map { $0["pid"]?.intValue ?? 0 } }
    /// The content blocks of every request that reached it: the text of each, and what each picture was.
    var receivedBlocks: [[JSONValue]] { records("received.jsonl").map { $0["blocks"]?.arrayValue ?? [] } }
    /// The tools it had when each request reached it.
    var receivedTools: [[String]] { records("received.jsonl").map { ($0["tools"]?.arrayValue ?? []).compactMap(\.stringValue) } }
    /// What each tool it called answered, in order: the tool, the text, and whether it was an error.
    var toolResults: [(tool: String, text: String, isError: Bool)] {
        records("results.jsonl").map { ($0["tool"]?.stringValue ?? "?", $0["text"]?.stringValue ?? "", $0["error"]?.boolValue ?? false) }
    }
    /// The process each of these was for: Claude's, or a helper's.
    var toolResultPIDs: [pid_t] { records("results.jsonl").map { pid_t($0["pid"]?.intValue ?? 0) } }

    /// Of the records kept of all of them, those of helpers, or those of the Claude the user talks to.
    private func records(_ name: String, ofHelpers: Bool) -> [JSONValue] {
        let helpers = Set(helperPIDs)
        return records(name).filter { helpers.contains(pid_t($0["pid"]?.intValue ?? 0)) == ofHelpers }
    }
    /// What reached the Claude the user talks to, and what reached its helpers, as in `receivedMessages`.
    var messagesToClaude: [JSONValue] { records("received.jsonl", ofHelpers: false) }
    var messagesToHelpers: [JSONValue] { records("received.jsonl", ofHelpers: true) }
    /// What the tools answered that Claude called itself, with how many pictures.
    var claudesResults: [(tool: String, text: String, isError: Bool, pictures: Int)] {
        records("results.jsonl", ofHelpers: false).map { ($0["tool"]?.stringValue ?? "?", $0["text"]?.stringValue ?? "", $0["error"]?.boolValue ?? false, $0["pictures"]?.intValue ?? 0) }
    }
    /// What each helper was started with.
    var helperArguments: [[String]] { launches.filter(Self.isHelper).map { ($0["args"]?.arrayValue ?? []).compactMap(\.stringValue) } }
    var lateToolAnswer: String? {
        try? String(contentsOf: directory.appendingPathComponent("late.txt"), encoding: .utf8)
    }

    func launchArguments(_ index: Int) -> [String] {
        guard launches.indices.contains(index) else { return [] }
        return (launches[index]["args"]?.arrayValue ?? []).compactMap(\.stringValue)
    }

    // MARK: Reading the conversation

    var kinds: [TranscriptItem.Kind] { state.items.map(\.kind) }

    var lastAssistantText: String? {
        for kind in kinds.reversed() {
            if case .assistant(let text) = kind { return text }
        }
        return nil
    }

    var dividerCount: Int {
        kinds.filter { if case .divider = $0 { return true } else { return false } }.count
    }

    func summary(last count: Int = 6) -> String {
        kinds.suffix(count).map { kind -> String in
            switch kind {
            case .user: return "user"
            case .assistant(let text): return "assistant(\(text.prefix(60)))"
            case .action(let title, _, let state): return "action(\(title), \(state))"
            case .approval(let action, let answer): return "approval(\(action.prefix(40)), \(answer))"
            case .note(let text): return "note(\(text))"
            case .problem(let text): return "problem(\(text.prefix(80)))"
            case .divider(let text): return "divider(\(text))"
            case .memory(let text): return "memory(\(text))"
            case .told(let text, _, _, let offer): return "told(\(text.prefix(80))\(offer == nil ? "" : ", with a button"))"
            case .instant(let row): return "instant(\(row.text))"
            case .fileChange(let line): return "files(\(line.text), \(line.state))"
            case .chooseFolder(let wish): return "choose folder(\(wish.path ?? "any"))"
            }
        }.joined(separator: " · ")
    }

    /// The text of a request that tells the stand-in what to do.
    static func request(_ words: String, _ steps: JSONValue) -> String {
        "\(words)\nFAKE:\(steps.serializedString())"
    }
}

// MARK: - The stand-in

enum StandInClaude {
    /// A small program that speaks Claude Code's line-by-line JSON and follows
    /// the script embedded in each request (after the word FAKE:).
    static let source = #"""
    #!/usr/bin/python3
    # A stand-in for Claude Code, used only by Wingsuit's self-test.
    import base64, json, os, queue, signal, subprocess, sys, threading, time

    here = os.path.dirname(os.path.abspath(__file__))
    args = sys.argv[1:]

    def contents(name, otherwise):
        try:
            with open(os.path.join(here, name)) as source:
                return source.read().strip()
        except OSError:
            return otherwise

    if args[:1] == ["--version"]:
        print(contents("version", "9.9.9") + " (Claude Code)")
        sys.exit(0)

    if args[:2] == ["auth", "login"]:
        print("Login successful.")
        sys.exit(0 if contents("refuse-login", None) is None else 1)

    if args[:2] == ["auth", "status"]:
        signed_in = not os.path.exists(os.path.join(here, "signed-out"))
        print(json.dumps({"loggedIn": signed_in}))
        sys.exit(0 if signed_in else 1)

    def value_after(flag):
        if flag in args and args.index(flag) + 1 < len(args):
            return args[args.index(flag) + 1]
        return None

    def note(name, entry):
        with open(os.path.join(here, name), "a") as record:
            record.write(json.dumps(entry) + "\n")

    note("launches.jsonl", {"args": args, "env": sorted(os.environ.keys()), "cwd": os.getcwd(), "pid": os.getpid()})
    if os.path.exists(os.path.join(here, "exit-at-start")):
        sys.exit(1)
    if value_after("--model") and contents("refuse-launch-model", None) == value_after("--model"):
        # It ends, saying that it cannot use the model it was started with, after a moment in
        # which it says nothing: a request may be waiting for it by then.
        time.sleep(1.5)
        sys.stderr.write("There's an issue with the selected model (%s). It may not exist or you may not have access to it. "
                         "Run --model to pick a different model.\n" % value_after("--model"))
        sys.stderr.flush()
        sys.exit(1)
    if contents("slow-start", None):
        time.sleep(float(contents("slow-start", "0")))

    out_lock = threading.Lock()

    def emit_raw(text):
        with out_lock:
            sys.stdout.write(text + "\n")
            sys.stdout.flush()

    def emit(message):
        emit_raw(json.dumps(message))

    class ToolServer:
        def __init__(self, config_path):
            self.name = "wingsuit"
            self.status = "failed"
            self.names = []
            self.next_id = 0
            self.process = None
            self.lock = threading.Lock()
            self.waiting = {}
            self.longest = {}
            if os.path.exists(os.path.join(here, "tools-fail")):
                return
            try:
                with open(config_path) as source:
                    config = json.load(source)
                self.name, server = next(iter(config["mcpServers"].items()))
                environment = dict(os.environ)
                environment.update(server.get("env", {}))
                self.process = subprocess.Popen([server["command"]] + server.get("args", []),
                                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=environment)
                threading.Thread(target=self.read, daemon=True).start()
                hello = self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                                    "clientInfo": {"name": "stand-in", "version": "9.9.9"}})
                if hello and "result" in hello:
                    self.write({"jsonrpc": "2.0", "method": "notifications/initialized"})
                    self.list_tools()
                    self.status = "connected"
            except Exception as error:
                sys.stderr.write("stand-in: tool server: %s\n" % error)

        def list_tools(self):
            listed = self.request("tools/list", {})
            self.longest = {tool["name"]: tool.get("_meta", {}).get("anthropic/maxResultSizeChars") for tool in listed["result"]["tools"]}
            self.names = [tool["name"] for tool in listed["result"]["tools"]]

        def shortened(self, tool, text):
            # Claude Code puts a longer text into a file, and gives Claude only the start of it, unless the tool says how long its answers can be.
            longest = min(self.longest.get(tool) or 50000, 500000)
            if len(text.encode("utf-16-le")) // 2 <= longest:
                return text
            return "<persisted-output>\nOutput too large. Full output saved to: /stand-in/%s.txt\nPreview (first 2000 characters):\n%s" % (tool, text[:2000])

        def read(self):
            # Each reply goes to whoever waits for it. Told that the tools are others now, it asks for them again, as Claude Code does.
            for line in self.process.stdout:
                try:
                    reply = json.loads(line)
                except ValueError:
                    continue
                if reply.get("method") == "notifications/tools/list_changed":
                    threading.Thread(target=self.list_tools, daemon=True).start()
                    continue
                with self.lock:
                    waiting = self.waiting.pop(reply.get("id"), None)
                if waiting:
                    waiting.put(reply)
            with self.lock:
                left, self.waiting = self.waiting, None
            for waiting in left.values():
                waiting.put(None)

        def write(self, message):
            self.process.stdin.write((json.dumps(message) + "\n").encode())
            self.process.stdin.flush()

        def request(self, method, params):
            waiting = queue.Queue()
            with self.lock:
                if self.waiting is None:
                    return None
                self.next_id += 1
                self.waiting[self.next_id] = waiting
                self.write({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
            return waiting.get()

    offered = json.loads(contents("models.json", "null")) or [
        {"value": "default", "resolvedModel": "claude-opus-5-5[1m]", "displayName": "Default (recommended)",
         "description": "Opus 5.5 with 1M context \u00b7 Most capable for complex work"},
        {"value": "opus[1m]", "resolvedModel": "claude-opus-5-5[1m]", "displayName": "Opus (1M context)",
         "description": "Opus 5.5 with 1M context \u00b7 Most capable for complex work"},
        {"value": "sonnet", "resolvedModel": "claude-sonnet-5-5", "displayName": "Sonnet",
         "description": "Sonnet 5.5 \u00b7 Efficient for routine tasks"},
        {"value": "haiku", "resolvedModel": "claude-haiku-5-5", "displayName": "Haiku",
         "description": "Haiku 5.5 \u00b7 Fastest for quick answers"},
    ]
    models = {"sonnet": "claude-sonnet-5-5", "opus": "claude-opus-5-5", "haiku": "claude-haiku-5-5", "fable": "claude-fable-5-2"}
    for entry in offered:
        models[entry["value"].split("[")[0]] = entry["resolvedModel"]
    # One that is gone: the newest runs in its place, and nothing is listed for it.
    models.setdefault("claude-opus-4-1", models["opus"])
    asked_model = value_after("--model") or "unknown"
    # A larger memory makes no other model of it.
    model = models.get(asked_model.split("[")[0], asked_model)
    # What it was started on without knowing it is listed too, by that very name, whether there is such a model or not.
    known = set(models) | set(name.split("[")[0] for name in models.values())
    if value_after("--model") and asked_model.split("[")[0] not in known:
        offered.append({"value": asked_model, "resolvedModel": asked_model, "displayName": asked_model, "description": "Custom model"})
    session_id = "stand-in-%d" % os.getpid()
    tools = ToolServer(value_after("--mcp-config"))
    if tools.process:
        note("relays.jsonl", {"pid": tools.process.pid})

    inbox = queue.Queue()
    control_replies = queue.Queue()
    interrupted = threading.Event()
    input_ended = threading.Event()
    state = {"deaf": False, "busy": False, "counter": 0, "quit": None, "late": None, "effort": value_after("--effort") or "unknown"}
    followups = []

    def answer(response, subtype):
        note("answers.jsonl", {"subtype": subtype, "at": time.time(), "pid": os.getpid()})
        emit({"type": "control_response", "response": response})

    def answer_control(message):
        # A change of model or of thinking, or a question about them, answered the way Claude Code 2.1.353 does.
        global model
        request = message["request"]
        subtype = request["subtype"]
        request_id = message.get("request_id")
        if state["deaf"] or os.path.exists(os.path.join(here, "ignore-controls")):
            return
        if subtype == "get_settings":
            answer({"subtype": "success", "request_id": request_id,
                    "response": {"applied": {"model": model, "effort": state["effort"]},
                                 "effective": {"effortLevel": state["effort"]}, "sources": []}}, subtype)
        elif os.path.exists(os.path.join(here, "refuse-controls")):
            answer({"subtype": "error", "request_id": request_id, "error": "Not now, says the stand-in", "model": model}, subtype)
        elif subtype == "set_model":
            model = models.get(str(request.get("model")), str(request.get("model")))
            if os.path.exists(os.path.join(here, "fail-after-switch")):
                # Its fixed error, which can follow a switch that went through: it names the model all the same.
                answer({"subtype": "error", "request_id": request_id, "error": "set_model failed", "model": model}, subtype)
            else:
                answer({"subtype": "success", "request_id": request_id, "response": {"model": model}}, subtype)
        else:
            if not os.path.exists(os.path.join(here, "ignore-effort")):
                state["effort"] = str(request.get("settings", {}).get("effortLevel"))
            answer({"subtype": "success", "request_id": request_id}, subtype)

    def answer_usage(message):
        # How much of the plan is used, the way Claude Code 2.1.354 answers.
        if state["deaf"]:
            return
        time.sleep(float(contents("slow-usage", "0") or "0"))
        usage = contents("usage.json", None)
        if usage is None:
            emit({"type": "control_response", "response": {"subtype": "error", "request_id": message.get("request_id"),
                  "error": "Unsupported control request subtype: get_usage"}})
        else:
            emit({"type": "control_response", "response": {"subtype": "success", "request_id": message.get("request_id"),
                  "response": json.loads(usage)}})

    slow_controls = queue.Queue()

    def answer_slowly():
        # One after another, while what comes in meanwhile is read on.
        while True:
            message = slow_controls.get()
            time.sleep(float(contents("slow-controls", "0") or "0"))
            answer_control(message)

    threading.Thread(target=answer_slowly, daemon=True).start()

    def withdraw_waiting():
        # Takes the messages that wait out of the queue, and says which they were.
        waiting = []
        ended = False
        while True:
            try:
                message = inbox.get_nowait()
            except queue.Empty:
                break
            if message is None:
                ended = True
            else:
                waiting.append(message)
        if ended:
            inbox.put(None)
        return waiting

    def flag(name):
        return os.path.exists(os.path.join(here, name))

    def read_input():
        global model
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            try:
                message = json.loads(raw)
            except ValueError:
                continue
            kind = message.get("type")
            if kind == "control_request":
                if message.get("request", {}).get("subtype") == "initialize":
                    hello = {"commands": [], "agents": [], "models": offered, "account": {}, "pid": os.getpid()}
                    if contents("usage.json", None) is not None:
                        hello["capabilities"] = ["interrupt_receipt_v1", "get_usage_detached_v1"]
                    emit({"type": "control_response", "response": {"subtype": "success", "request_id": message.get("request_id"),
                          "response": hello}})
                elif message.get("request", {}).get("subtype") == "get_usage":
                    asked = message["request"]
                    note("usage-asks.jsonl", {"request": asked, "at": time.time(), "pid": os.getpid()})
                    if asked.get("detached") and asked.get("skip_behaviors"):
                        threading.Thread(target=answer_usage, args=(message,), daemon=True).start()
                    else:
                        answer_usage(message)    # what comes after it waits, as it does in the real one
                elif message.get("request", {}).get("subtype") == "interrupt" and not state["deaf"]:
                    # What waits is withdrawn if asked to, or else goes on by itself afterwards.
                    waiting = withdraw_waiting()
                    receipt = {"still_queued": []}
                    if message["request"].get("cancel_queued") and not flag("say-little") and not flag("say-nothing"):
                        receipt["cancelled"] = [entry.get("uuid") for entry in waiting]
                    else:
                        receipt["still_queued"] = [entry.get("uuid") for entry in waiting]
                        for entry in waiting:
                            inbox.put(entry)
                    if flag("say-nothing"):
                        receipt = {}
                    if state["busy"]:
                        interrupted.set()
                    emit({"type": "control_response", "response": {"subtype": "success",
                          "request_id": message.get("request_id"), "response": receipt}})
                elif message.get("request", {}).get("subtype") in ("set_model", "apply_flag_settings", "get_settings"):
                    request = message["request"]
                    if request["subtype"] == "get_settings":
                        note("readbacks.jsonl", {"pid": os.getpid(), "at": time.time()})
                    else:
                        note("controls.jsonl", {"request": request, "pid": os.getpid(), "at": time.time()})
                    if contents("slow-controls", None):
                        slow_controls.put(message)
                    else:
                        answer_control(message)
            elif kind == "control_response":
                control_replies.put(message)
            elif kind == "user":
                inbox.put(message)
        input_ended.set()
        inbox.put(None)

    threading.Thread(target=read_input, daemon=True).start()

    class Stopped(Exception):
        pass

    def text_of(message):
        content = message.get("message", {}).get("content", [])
        if isinstance(content, str):
            return content
        return "".join(block.get("text", "") for block in content if block.get("type") == "text")

    def picture_size(data):
        if data[:8] == b"\x89PNG\r\n\x1a\n" and len(data) >= 24:
            return int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
        if data[:2] == b"\xff\xd8":
            index = 2
            while index + 9 < len(data):
                if data[index] != 0xFF:
                    index += 1
                    continue
                marker = data[index + 1]
                if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                    return int.from_bytes(data[index + 7:index + 9], "big"), int.from_bytes(data[index + 5:index + 7], "big")
                if marker in (0x01, 0xD8, 0xFF) or 0xD0 <= marker <= 0xD7:
                    index += 1 if marker == 0xFF else 2
                    continue
                index += 2 + int.from_bytes(data[index + 2:index + 4], "big")
        return None, None

    def blocks_of(message):
        # What each block of a request was: the text, or what a picture turned out to be.
        content = message.get("message", {}).get("content", [])
        if isinstance(content, str):
            return [{"type": "text", "text": content}]
        described = []
        for block in content:
            kind = block.get("type")
            if kind == "image":
                source = block.get("source", {})
                try:
                    data = base64.b64decode(source.get("data", ""), validate=True)
                except Exception:
                    data = b""
                width, height = picture_size(data)
                magic = "png" if data[:8] == b"\x89PNG\r\n\x1a\n" else "jpeg" if data[:3] == b"\xff\xd8\xff" else "other"
                described.append({"type": "image", "source_type": source.get("type"), "media_type": source.get("media_type"),
                                  "bytes": len(data), "magic": magic, "width": width, "height": height})
            else:
                described.append({"type": kind, "text": block.get("text", "")})
        return described

    # Started to write up a task the user has shown Wingsuit (TeachWriter.swift), it does that and nothing else.
    writes_up = (value_after("--system-prompt") or "").startswith("You turn notes of a task")

    def script_for(text):
        if writes_up:
            return json.loads(contents("teach-script.json", "null")) or [
                {"say": "<name>Taught task</name>\n<request>Do the task I showed you.\n1. Open the app.</request>"}]
        marker = text.find("FAKE:")
        if marker >= 0:
            # Something the user added to it can follow.
            return json.JSONDecoder().raw_decode(text[marker + 5:])[0]
        if followups:
            return followups.pop(0)
        return [{"say": "(no script)"}]

    def new_id(kind):
        state["counter"] += 1
        return "%s_%d_%d" % (kind, os.getpid(), state["counter"])

    def say(blocks, message_id=None):
        emit({"type": "assistant", "message": {"id": message_id or new_id("msg"), "type": "message",
              "role": "assistant", "model": model, "content": blocks}, "session_id": session_id})

    def ask_control(request):
        ident = new_id("ctl")
        emit({"type": "control_request", "request_id": ident, "request": request})
        try:
            answer = control_replies.get(timeout=4)
        except queue.Empty:
            return None
        return answer.get("response", {})

    def ask_for_tool(step, message_id=None):
        ident = new_id("toolu")
        say([{"type": "tool_use", "id": ident, "name": "mcp__%s__%s" % (tools.name, step["tool"]),
              "input": step.get("args", {})}], message_id)
        return ident

    def carry_out(step, ident):
        if interrupted.is_set():
            raise Stopped()
        reply = tools.request("tools/call", {"name": step["tool"], "arguments": step.get("args", {}),
                                             "_meta": {"claudecode/toolUseId": ident}}) or {}
        result = reply.get("result")
        if result is None:
            failed = True
            said = json.dumps(reply.get("error", "no reply"))
        else:
            failed = bool(result.get("isError"))
            said = " ".join(block.get("text", "") for block in result.get("content", []) if block.get("type") == "text")
            if not failed and all(block.get("type") == "text" for block in result.get("content", [])):
                said = tools.shortened(step["tool"], said)
        pictures = sum(1 for block in (result or {}).get("content", []) if block.get("type") == "image")
        note("results.jsonl", {"tool": step["tool"], "text": said, "error": failed, "at": time.time(), "pid": os.getpid(), "pictures": pictures})
        content = [{"type": "text", "text": said}]
        if step.get("pad"):
            content.append({"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "A" * int(step["pad"])}})
        emit({"type": "user", "message": {"role": "user", "content": [
              {"type": "tool_result", "tool_use_id": ident, "is_error": failed, "content": content}]},
              "session_id": session_id})
        return said

    def search(step):
        # Claude Code's own web search: it never reaches Wingsuit's tools. What for, or just how long it takes.
        is_time = isinstance(step["search"], (int, float))
        words = "made up" if is_time else step["search"]
        ident = new_id("toolu")
        say([{"type": "tool_use", "id": ident, "name": "WebSearch", "input": {"query": words}}])
        if interrupted.wait(float(step["search"] if is_time else step.get("seconds", 0))):
            raise Stopped()
        failed = bool(step.get("fails"))
        said = "Web search error" if failed else 'Web search results for query: "%s"' % words
        emit({"type": "user", "message": {"role": "user", "content": [
              {"type": "tool_result", "tool_use_id": ident, "is_error": failed, "content": [{"type": "text", "text": said}]}]},
              "session_id": session_id})

    def use_tool(step):
        said = ""
        for _ in range(int(step.get("repeat", 1))):
            if interrupted.is_set():
                raise Stopped()
            said = carry_out(step, ask_for_tool(step))
        return said

    def record_message(message, mid_turn):
        answered.append(message.get("uuid"))
        note("teach.jsonl" if writes_up else "received.jsonl", {"text": text_of(message), "pid": os.getpid(), "model": model, "effort": state["effort"],
                                "at": time.time(), "blocks": blocks_of(message), "uuid": message.get("uuid"),
                                "priority": message.get("priority"), "origin": message.get("origin"), "mid_turn": mid_turn,
                                "tools": tools.names})

    def take_in(steps):
        # The tools asked for are done: what was sent meanwhile goes to Claude along with their results. Its own
        # script, or the next one kept for later, takes the place of what was still to come.
        if flag("leave-additions") or flag("lose-additions"):
            return steps
        for message in withdraw_waiting():
            record_message(message, True)
            if flag("say-back"):
                emit(dict(message, session_id=session_id, isReplay=True))
            text = text_of(message)
            if "FAKE:" in text or followups:
                steps = list(script_for(text))
            else:
                steps = [{"say": "HEARD " + text.split("\n", 1)[-1]}] + steps
        return steps

    def use_tools_together(steps):
        # Several tools in one message, the way Claude sometimes asks for them.
        message_id = new_id("msg")
        idents = [ask_for_tool(step, message_id) for step in steps]
        return [carry_out(step, ident) for step, ident in zip(steps, idents)]

    def run(steps):
        last = ""
        closing = None
        steps = list(steps)
        while steps:
            step = steps.pop(0)
            if interrupted.is_set():
                raise Stopped()
            if "say" in step:
                last = step["say"] * int(step.get("times", 1))
                say([{"type": "text", "text": last}])
            elif "tool" in step:
                said = use_tool(step)
                steps = take_in(steps)
                if step.get("echo"):
                    last = "RESULT " + said
                    say([{"type": "text", "text": last}])
            elif "limit" in step:
                # What the server says about the plan's limits while it answers.
                emit({"type": "rate_limit_event", "rate_limit_info": step["limit"], "uuid": new_id("event"), "session_id": session_id})
            elif "together" in step:
                last = "TOGETHER " + " | ".join(use_tools_together(step["together"]))
                steps = take_in(steps)
                say([{"type": "text", "text": last}])
            elif "search" in step:
                search(step)
                steps = take_in(steps)
            elif "missed" in step:
                # A search that ends just as something is sent to it: that comes too late to go along with the result.
                ident = new_id("toolu")
                say([{"type": "tool_use", "id": ident, "name": "WebSearch", "input": {"query": "made up"}}])
                while inbox.qsize() == 0:
                    if interrupted.wait(0.002):
                        raise Stopped()
                emit({"type": "user", "message": {"role": "user", "content": [
                      {"type": "tool_result", "tool_use_id": ident, "is_error": False, "content": [{"type": "text", "text": "Found it"}]}]},
                      "session_id": session_id})
            elif "streamed" in step:
                # One message, part by part: a tool is used as soon as Claude has asked for it, while the message goes on.
                message_id = new_id("msg")
                for part in step["streamed"]:
                    if "say" in part:
                        say([{"type": "text", "text": part["say"]}], message_id)
                    else:
                        carry_out(part, ask_for_tool(part, message_id))
                    time.sleep(0.05)
                steps = take_in(steps)
            elif "sleep" in step:
                if interrupted.wait(float(step["sleep"])):
                    raise Stopped()
            elif "hang" in step:
                state["deaf"] = True
                if step["hang"] == "ignore-term":
                    signal.signal(signal.SIGTERM, signal.SIG_IGN)
                if step["hang"] == "slow-goodbye":
                    # Winds up only once it is told to end, and takes its time to go.
                    signal.signal(signal.SIGTERM, signal.SIG_IGN)
                    input_ended.wait()
                    say([{"type": "text", "text": "A last word"}])
                    emit({"type": "result", "subtype": "error_during_execution", "is_error": True, "session_id": session_id})
                    time.sleep(1.5)
                    os._exit(0)
                while True:
                    time.sleep(3600)
            elif "exit" in step:
                if step.get("stderr"):
                    sys.stderr.write(step["stderr"])
                    sys.stderr.flush()
                if step.get("stderr_later"):
                    # Why it ended gets through only a moment after it has gone.
                    subprocess.Popen(["/bin/sh", "-c", 'sleep 0.4; printf %s "$0" >&2', step["stderr_later"]],
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
                sys.stdout.flush()
                os._exit(int(step["exit"]))
            elif "permission" in step:
                answer = ask_control({"subtype": "can_use_tool", "tool_name": step["permission"], "input": {"x": 1}})
                if answer is None:
                    last = "PERMISSION timeout"
                elif answer.get("subtype") != "success":
                    last = "PERMISSION error"
                else:
                    verdict = answer.get("response", {})
                    intact = verdict.get("behavior") != "allow" or verdict.get("updatedInput") == {"x": 1}
                    last = "PERMISSION " + str(verdict.get("behavior")) + ("" if intact else " (input changed)")
                say([{"type": "text", "text": last}])
            elif "unsupported" in step:
                answer = ask_control({"subtype": step["unsupported"]})
                last = "UNSUPPORTED " + ("timeout" if answer is None else str(answer.get("subtype")))
                say([{"type": "text", "text": last}])
            elif "raw" in step:
                emit_raw(step["raw"])
            elif "retry" in step:
                emit({"type": "system", "subtype": "api_retry", "attempt": 1, "max_retries": 10, "retry_delay_ms": 500,
                      "error": step["retry"], "error_status": step.get("status"), "session_id": session_id})
            elif "tidying" in step:
                emit({"type": "system", "subtype": "status", "status": "compacting" if step["tidying"] else None,
                      "session_id": session_id})
            elif "then" in step:
                followups.extend(step["then"])
            elif "quit" in step:
                state["quit"] = int(step["quit"])
            elif "late" in step:
                state["late"] = step["late"]
            elif "result" in step:
                closing = (False, step["result"])
            elif "error" in step:
                closing = (True, step["error"])
        return closing or (False, last)

    answered = []

    def closing_facts():
        # Which messages the turn answered, and how many of the user's still wait.
        if flag("say-little") or flag("say-nothing"):
            return {}
        waiting = 0 if flag("lose-additions") else inbox.qsize() - (1 if input_ended.is_set() else 0)
        return {"user_message_uuid": answered[-1], "user_message_uuids": list(answered), "queued_turn_count": max(waiting, 0)}

    while True:
        message = inbox.get()
        if message is None:
            break
        if flag("lose-additions") and message.get("priority"):
            continue
        text = text_of(message)
        if flag("hold-reports") and "(Automatic message.) Your helpers are done." in text:
            # Back where it was, until it is withdrawn.
            with inbox.mutex:
                inbox.queue.appendleft(message)
            while message in list(inbox.queue) and flag("hold-reports") and not input_ended.is_set():
                time.sleep(0.01)
            continue
        interrupted.clear()
        state["busy"] = True
        answered.clear()
        record_message(message, False)
        emit({"type": "system", "subtype": "init", "cwd": os.getcwd(), "session_id": session_id,
              "tools": ["mcp__%s__%s" % (tools.name, name) for name in tools.names]
                       + [name for name in (value_after("--tools") or "").split(",") if name],
              "mcp_servers": [{"name": tools.name, "status": tools.status}], "model": model,
              "permissionMode": "default"})
        try:
            steps = script_for(text)
            if contents("refuse-model", None) == model:
                steps = [{"error": "There's an issue with the selected model (%s). It may not exist or you may not have access to it. Run --model to pick a different model." % model}]
            failed, closing = run(steps)
            if failed:
                # The way the real program reports a failed request: a made-up reply, then the result.
                emit({"type": "assistant", "message": {"id": "synthetic", "type": "message", "role": "assistant",
                      "model": "<synthetic>", "content": [{"type": "text", "text": closing}]}, "session_id": session_id})
            emit(dict({"type": "result", "subtype": "success", "is_error": failed, "result": closing,
                       "session_id": session_id, "terminal_reason": "api_error" if failed else "completed"}, **closing_facts()))
        except Stopped:
            emit(dict({"type": "result", "subtype": "error_during_execution", "is_error": True, "session_id": session_id},
                      **closing_facts()))
        state["busy"] = False
        interrupted.clear()
        if state["late"] is not None:
            late, state["late"] = state["late"], None
            time.sleep(0.4)    # by then the app has noticed that the request is over
            reply = tools.request("tools/call", {"name": late["tool"], "arguments": late.get("args", {})}) or {}
            content = (reply.get("result") or {}).get("content", [])
            with open(os.path.join(here, "late.txt"), "w") as record:
                record.write(" ".join(block.get("text", "") for block in content) or json.dumps(reply))
        if state["quit"] is not None:
            sys.stdout.flush()
            os._exit(state["quit"])

    sys.exit(0)
    """#
}
