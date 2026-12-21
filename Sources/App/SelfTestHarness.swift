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
        state.setup.override = SetupChecker.Override(cliPath: script.path, canSeeScreen: true, canControl: true)
        state.setup.refreshPermissions()
        panel = PanelController(defaults: defaults)
        state.panel = panel
        panel.setContent(PanelRootView(app: state, setup: state.setup, menus: MenuActions()))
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

    // MARK: What the stand-in recorded

    private func records(_ name: String) -> [JSONValue] {
        guard let text = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONValue.parse(String($0)) }
    }

    /// One entry for every time the stand-in was started as Claude Code.
    var launches: [JSONValue] { records("launches.jsonl") }
    /// The process ids of the relays it started as its tool server.
    var relays: [Int] { records("relays.jsonl").compactMap { $0["pid"]?.intValue } }
    /// The process now standing in for Claude Code.
    var currentPID: pid_t { pid_t(launches.last?["pid"]?.intValue ?? 0) }
    /// The text of every request that reached it.
    var received: [String] { records("received.jsonl").compactMap { $0["text"]?.stringValue } }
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
    import json, os, queue, signal, subprocess, sys, threading, time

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
                hello = self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                                    "clientInfo": {"name": "stand-in", "version": "9.9.9"}})
                if hello and "result" in hello:
                    self.write({"jsonrpc": "2.0", "method": "notifications/initialized"})
                    listed = self.request("tools/list", {})
                    self.names = [tool["name"] for tool in listed["result"]["tools"]]
                    self.status = "connected"
            except Exception as error:
                sys.stderr.write("stand-in: tool server: %s\n" % error)

        def write(self, message):
            self.process.stdin.write((json.dumps(message) + "\n").encode())
            self.process.stdin.flush()

        def request(self, method, params):
            self.next_id += 1
            ident = self.next_id
            self.write({"jsonrpc": "2.0", "id": ident, "method": method, "params": params})
            while True:
                line = self.process.stdout.readline()
                if not line:
                    return None
                try:
                    reply = json.loads(line)
                except ValueError:
                    continue
                if reply.get("id") == ident:
                    return reply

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
    asked_model = value_after("--model") or "unknown"
    model = models.get(asked_model, asked_model)
    session_id = "stand-in-%d" % os.getpid()
    tools = ToolServer(value_after("--mcp-config"))
    if tools.process:
        note("relays.jsonl", {"pid": tools.process.pid})

    inbox = queue.Queue()
    control_replies = queue.Queue()
    interrupted = threading.Event()
    input_ended = threading.Event()
    state = {"deaf": False, "busy": False, "counter": 0, "quit": None, "late": None}
    followups = []

    def read_input():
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
                    emit({"type": "control_response", "response": {"subtype": "success", "request_id": message.get("request_id"),
                          "response": {"commands": [], "agents": [], "models": offered, "account": {}, "pid": os.getpid()}}})
                elif message.get("request", {}).get("subtype") == "interrupt" and not state["deaf"]:
                    if state["busy"]:
                        interrupted.set()
                    emit({"type": "control_response", "response": {"subtype": "success",
                          "request_id": message.get("request_id"), "response": {"still_queued": []}}})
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

    def script_for(text):
        marker = text.find("FAKE:")
        if marker >= 0:
            return json.loads(text[marker + 5:])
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
        content = [{"type": "text", "text": said}]
        if step.get("pad"):
            content.append({"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "A" * int(step["pad"])}})
        emit({"type": "user", "message": {"role": "user", "content": [
              {"type": "tool_result", "tool_use_id": ident, "is_error": failed, "content": content}]},
              "session_id": session_id})
        return said

    def use_tool(step):
        said = ""
        for _ in range(int(step.get("repeat", 1))):
            if interrupted.is_set():
                raise Stopped()
            said = carry_out(step, ask_for_tool(step))
        return said

    def use_tools_together(steps):
        # Several tools in one message, the way Claude sometimes asks for them.
        message_id = new_id("msg")
        idents = [ask_for_tool(step, message_id) for step in steps]
        return [carry_out(step, ident) for step, ident in zip(steps, idents)]

    def run(steps):
        last = ""
        closing = None
        for step in steps:
            if interrupted.is_set():
                raise Stopped()
            if "say" in step:
                last = step["say"] * int(step.get("times", 1))
                say([{"type": "text", "text": last}])
            elif "tool" in step:
                said = use_tool(step)
                if step.get("echo"):
                    last = "RESULT " + said
                    say([{"type": "text", "text": last}])
            elif "together" in step:
                last = "TOGETHER " + " | ".join(use_tools_together(step["together"]))
                say([{"type": "text", "text": last}])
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

    while True:
        message = inbox.get()
        if message is None:
            break
        text = text_of(message)
        note("received.jsonl", {"text": text, "pid": os.getpid()})
        interrupted.clear()
        state["busy"] = True
        emit({"type": "system", "subtype": "init", "cwd": os.getcwd(), "session_id": session_id,
              "tools": ["mcp__%s__%s" % (tools.name, name) for name in tools.names],
              "mcp_servers": [{"name": tools.name, "status": tools.status}], "model": model,
              "permissionMode": "default"})
        try:
            failed, closing = run(script_for(text))
            if failed:
                # The way the real program reports a failed request: a made-up reply, then the result.
                emit({"type": "assistant", "message": {"id": "synthetic", "type": "message", "role": "assistant",
                      "model": "<synthetic>", "content": [{"type": "text", "text": closing}]}, "session_id": session_id})
            emit({"type": "result", "subtype": "success", "is_error": failed, "result": closing,
                  "session_id": session_id, "terminal_reason": "api_error" if failed else "completed"})
        except Stopped:
            emit({"type": "result", "subtype": "error_during_execution", "is_error": True, "session_id": session_id})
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
