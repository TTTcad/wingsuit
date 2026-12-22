import AppKit
import SwiftUI

// The whole chain except Claude itself: this app, the real Claude Code and the
// app's own tools. A small server on this Mac answers in Claude's place, so
// nothing is sent anywhere and no sign-in is needed.

extension SelfTest {
    /// The Claude Code on this Mac. A debug build can be pointed at another copy.
    var installedCLI: String? {
        #if DEBUG
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--cli"), index + 1 < arguments.count { return arguments[index + 1] }
        #endif
        return ClaudeLaunch.candidateCLIPaths(home: NSHomeDirectory())
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A picture the size of a screenshot of the main display.
    func practicePicture() -> CGImage? {
        let bounds = Displays.bounds(CGMainDisplayID())
        let size = ImageSizing.screenshotSize(width: Int(bounds.width) * 2, height: Int(bounds.height) * 2)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        for row in 0..<12 {
            for column in 0..<20 {
                context.setFillColor(CGColor(srgbRed: Double(column) / 20, green: Double(row) / 12, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: column * size.width / 20, y: row * size.height / 12,
                                    width: size.width / 20 + 1, height: size.height / 12 + 1))
            }
        }
        return context.makeImage()
    }

    /// The app with the real Claude Code, and the server that plays Claude.
    private func wholeChain() async -> (claude: ScriptedClaude, harness: TestHarness)? {
        guard options.contains("--real-cli") else {
            skip("the installed Claude Code with a scripted Claude", "not asked for (pass --real-cli)")
            return nil
        }
        guard let cli = installedCLI else {
            skip("the installed Claude Code with a scripted Claude", "Claude Code was not found on this Mac")
            return nil
        }
        guard let claude = ScriptedClaude(root: root), await waitUntil(15, { claude.port != nil }), let port = claude.port,
              let harness = TestHarness(root: root, defaultsSuite: defaultsSuite, program: ScriptedClaude.wrapper(cli: cli, port: port)) else {
            check("the scripted Claude can be set up", false)
            return nil
        }
        let state = harness.state
        state.router.capturer.pictureForTesting = practicePicture()
        state.start(registersHotKey: false)
        _ = await waitUntil(40) { state.setup.hasCheckedCLI }
        if state.setup.needsUpdate { state.setup.skipUpdate() }
        guard check("the real Claude Code is found ready", state.setup.isReady && state.setup.cliVersion != nil,
                    "version \(state.setup.cliVersion ?? "?"), signed in \(String(describing: state.setup.signedIn))") else {
            claude.stop()
            return nil
        }
        state.showPanel(focus: false)
        return (claude, harness)
    }

    /// Everything that goes well.
    func testWholeChain() async {
        guard let (claude, harness) = await wholeChain() else { return }
        defer { claude.stop() }
        let state = harness.state
        func steps(_ title: String) -> [TranscriptItem.ActionState] {
            harness.kinds.compactMap { if case .action(title, _, let state) = $0 { return state } else { return nil } }
        }

        // A plain answer, and what reached Claude along with the question.
        let sent = Date()
        await turn(harness, "Say hello", [["say": "Hello from the script."]], timeout: 40)
        check("an answer comes back through the real Claude Code", harness.lastAssistantText == "Hello from the script.",
              String(format: "%.1f s; ", Date().timeIntervalSince(sent)) + harness.summary())
        check("the models it offers are known", !state.listedModels.isEmpty,
              state.listedModels.map { "\($0.value) → \($0.resolvedModel ?? "?")" }.joined(separator: ", "))
        guard let first = claude.requests.first else {
            check("the request reached Claude", false)
            return
        }
        let system = (first["system"]?.arrayValue ?? []).compactMap(\.stringValue)
        let instructions = Prompts.system(webLookups: true).trimmed
        check("Claude gets the app's own instructions, whole", system.contains(instructions), otherwise: "\(system.map { $0.prefix(80) })")
        let extra = system.filter { $0 != instructions }.joined(separator: " | ")
        // With its web search, Claude Code adds how to treat what is found: as untrusted, and not to be copied.
        check("and hardly anything else", extra.count < 1500 && !extra.contains("software engineering"), extra)
        let tools = (first["tools"]?.arrayValue ?? []).compactMap(\.stringValue)
        check("Claude gets exactly the app's tools, and the web search",
              Set(tools) == Set(ToolCatalog.offered(withFolders: false).map { ToolCatalog.qualifiedPrefix + $0.name } + [WebLookup.toolName]),
              "\(tools.count) tools, and none for files, as no folder has been chosen")
        let words = first["request"]?.stringValue ?? ""
        check("the question arrives with its mode, how often to ask, and the time",
              words.hasPrefix("[mode: do] [ask: important] [background: if asked] [time: ") && words.contains("\nSay hello\n"), otherwise: words)
        check("the model is the one shown", first["model"]?.stringValue == state.resolvedModel, "\(first["model"]?.stringValue ?? "?") → \(state.modelTitle)")
        check("nothing about the user's own projects is sent", first["aside"]?.stringValue.map { !$0.contains("CLAUDE.md") && !$0.lowercased().contains("memory") } ?? true,
              otherwise: first["aside"]?.stringValue ?? "")

        // Screenshots.
        await turn(harness, "Look", [["tool": "screenshot", "echo": true]])
        let picture = state.router.capturer.pictureForTesting
        let caption = "Screenshot, \(picture?.width ?? 0)×\(picture?.height ?? 0) pixels."
        check("a screenshot's caption reaches Claude", (harness.lastAssistantText ?? "").hasPrefix("RESULT \(caption)"), harness.lastAssistantText ?? "")
        let arrived = claude.lastPicture
        check("the picture reaches Claude whole and at full size", arrived?.width == picture?.width && arrived?.height == picture?.height && arrived != nil,
              "\(arrived?.width ?? 0)×\(arrived?.height ?? 0), \(claude.lastPictureType ?? "?")")
        await turn(harness, "Look again", [["tool": "screenshot", "repeat": 6], ["say": "Looked six times."]])
        check("many tools in a row", harness.lastAssistantText == "Looked six times." && steps("Looking at your screen").count == 7
                && steps("Looking at your screen").allSatisfy { $0 == .done }, otherwise: harness.summary(last: 12))
        check("earlier questions stay part of the conversation", (claude.requests.last?["questions"]?.intValue ?? 0) == 3,
              otherwise: "\(claude.requests.last?["questions"]?.intValue ?? 0)")

        // Remarks between two steps.
        await turn(harness, "Narrate", [["note": "I see two windows. I will use the one in front, because it has the note."], ["tool": "screenshot"], ["say": "Narrated."]])
        let remark = harness.kinds.contains { if case .assistant(let text) = $0 { return text.hasPrefix("I see two windows.") } else { return false } }
        if ClaudeLaunch.isVersion(state.setup.cliVersion ?? "0", atLeast: "2.1.300") {
            check("Claude's remarks between steps are shown", remark, otherwise: harness.summary())
        } else {
            check("an older Claude Code's reasoning is not shown", !remark, otherwise: harness.summary())
        }
        await turn(harness, "Say and do", [["say": "Let me look."], ["tool": "screenshot"], ["say": "Seen."]])
        check("words and a tool in one reply are both shown", harness.summary(last: 3).contains("assistant(Let me look.) · action(Looking at your screen, done) · assistant(Seen.)"),
              otherwise: harness.summary())

        // A search on the web: Claude Code carries it out itself, without asking anybody, and the chat shows it.
        await turn(harness, "Look it up", [["search": "opening hours"], ["say": "It opens at 10."]], mode: .answer)
        check("Claude Code searches the web without asking, and the chat shows it",
              harness.summary(last: 2) == "action(Searching the web for “opening hours”, done) · assistant(It opens at 10.)", otherwise: harness.summary())

        // Questions for the user.
        for (answer, expected) in [(true, "RESULT APPROVED."), (false, "RESULT DENIED.")] {
            let steps: JSONValue = [["tool": "request_approval", "args": ["action": "Send it"], "echo": true]]
            _ = state.send(TestHarness.request("Ask me", steps), mode: .act)
            _ = await waitUntil(10) { state.approval != nil && state.approvalCanBeAllowed }
            let action = state.approval?.action
            state.answerApproval(answer)
            _ = await waitUntil(10) { state.phase == .idle }
            check("a question is asked and \(answer ? "Allow" : "Don’t Allow") reaches Claude",
                  action == "Send it" && (harness.lastAssistantText ?? "").hasPrefix(expected), otherwise: harness.summary())
        }

        await testActionsSentWithQuestions(harness)

        // Stop, at each moment it can be pressed.
        func stopDuring(_ name: String, _ steps: JSONValue, when ready: () -> Bool) async {
            _ = state.send(TestHarness.request("Stop me", steps), mode: .act)
            let underWay = await waitUntil(10, ready)
            await snooze(0.2)
            let pressed = Date()
            state.stop()
            let ended = await waitUntil(9) { state.phase == .idle }
            let took = Date().timeIntervalSince(pressed)
            check("Stop \(name)", underWay && ended && took < 3 && harness.summary(last: 1) == "note(Stopped.)" && state.approval == nil,
                  String(format: "%.1f s", took) + (underWay && ended ? "" : "; \(harness.summary())"))
        }
        await stopDuring("while Claude asks something", [["tool": "request_approval", "args": ["action": "Wait here"]], ["say": "NOT STOPPED"]]) { state.approval != nil }
        await stopDuring("while a tool is running", [["tool": "wait", "args": ["seconds": 9]], ["say": "NOT STOPPED"]]) { state.statusLine.hasPrefix("Waiting") }
        await stopDuring("while Claude is thinking", [["sleep": 6], ["say": "NOT STOPPED"]]) { claude.isAnswering }
        await stopDuring("while Claude is writing", [["say": "one two three four five six seven eight nine ten eleven twelve", "slow": 0.5]]) { claude.isAnswering }
        await turn(harness, "Carry on", [["tool": "screenshot"], ["say": "Still in the same conversation."]])
        check("the conversation carries on after Stop", harness.lastAssistantText == "Still in the same conversation."
                && (claude.requests.last?["questions"]?.intValue ?? 0) >= 6, "\(claude.requests.last?["questions"]?.intValue ?? 0) questions so far; \(harness.summary(last: 2))")
        check("nothing stopped came back later", !harness.kinds.contains { if case .assistant(let text) = $0 { return text.contains("NOT STOPPED") } else { return false } })

        // Show me how: a circle, a click on it, and the next step.
        state.mode = .guide
        let middle = (x: (picture?.width ?? 0) / 2, y: (picture?.height ?? 0) / 2)
        await turn(harness, "Show me", [
            ["tool": "screenshot"],
            ["tool": "highlight", "args": ["items": [["x": .int(middle.x), "y": .int(middle.y), "label": "Click here"]]]],
            ["say": "Click the circle."],
            ["then": [[["tool": "screenshot"], ["say": "That was the last step."]]]],
        ], mode: .guide)
        let screen = Displays.bounds(CGMainDisplayID())
        let circled = state.hasHighlights
        state.userClicked(atOverlayPoint: CGPoint(x: screen.width / 2, y: screen.height / 2))
        _ = await waitUntil(10) { state.phase == .idle && harness.lastAssistantText == "That was the last step." }
        check("a circle is shown, and clicking it brings the next step", circled && harness.lastAssistantText == "That was the last step." && !state.hasHighlights,
              otherwise: harness.summary())
        check("Claude is told about the click", (claude.requests.last?["request"]?.stringValue ?? "").contains("The user just clicked the spot you circled."),
              otherwise: claude.requests.last?["request"]?.stringValue ?? "")

        state.mode = .act
        await testAddingThroughClaudeCode(claude, harness)

        // A long conversation is summarised along the way.
        var statuses = Set<String>()
        let watching = state.$statusLine.sink { statuses.insert($0) }
        await turn(harness, "Go on for long", [["tool": "screenshot", "usage": 1000], ["tool": "screenshot", "usage": 119_000], ["say": "(lost in the summary)"]])
        check("a long conversation is summarised, and the request still gets an answer",
              statuses.contains("Tidying up a long conversation…") && harness.summary(last: 1).hasPrefix("assistant("), harness.summary(last: 3))
        watching.cancel()

        let helpers = claude.requests.count
        state.shutDown()
        harness.panel.hide()
        await snooze(1)
        check("nothing more is asked once the app has quit", claude.requests.count == helpers)
    }

    /// What the user adds while Claude works, as the real Claude Code passes it on: with the answer to the tool under way,
    /// in a turn of its own once Claude is done, or not at all after Stop.
    private func testAddingThroughClaudeCode(_ claude: ScriptedClaude, _ harness: TestHarness) async {
        let state = harness.state
        func says(_ words: String, since count: Int = 0) -> [Int] {
            claude.requests.enumerated().dropFirst(count).filter { ($0.element["request"]?.stringValue ?? "").contains(words) }.map(\.offset)
        }
        func add(_ words: String, _ script: JSONValue) {
            state.draft = TestHarness.request(words, script)
            state.submitDraft()
        }
        func isGone(_ text: String) -> Bool {
            !harness.kinds.contains { if case .assistant(let said) = $0 { return said.contains(text) } else { return false } }
        }

        // During a tool, by itself and with others in the same message: the next thing Claude hears.
        for (index, first) in ([["tool": "wait", "args": ["seconds": 8]],
                                ["together": [["tool": "wait", "args": ["seconds": 8]], ["tool": "screenshot"]]]] as [JSONValue]).enumerated() {
            let before = claude.requests.count
            _ = state.send(TestHarness.request("Pick one", [first, ["tool": "screenshot"], ["say": "NOT TAKEN IN"]]), mode: .act)
            let waiting = await waitUntil(10) { claude.requests.count == before + 1 && !claude.isAnswering }    // the tools are at work
            await snooze(0.5)
            let added = Date()
            add("the other one, \(index)", [["say": "Took the other one, \(index)."]])
            let ended = await waitUntil(12) { state.phase == .idle }
            let heard = says("the other one, \(index)", since: before)
            if index == 0, let request = heard.first.map({ claude.requests[$0] }) {
                info("how Claude Code passes on what is added", String((request["request"]?.stringValue ?? "").prefix(400)))
            }
            check("something added during \(index == 0 ? "a tool" : "tools sent together") is what Claude hears next, in the same turn",
                  waiting && ended && harness.lastAssistantText == "Took the other one, \(index)." && heard.first == before + 1
                      && isGone("NOT TAKEN IN") && state.router.talk.additions.isSettled && state.draft.isEmpty,
                  String(format: "%.1f s; ", Date().timeIntervalSince(added)) + "requests \(heard) after \(before); \(harness.summary())")
        }

        // While Claude writes its last words.
        var before = claude.requests.count
        _ = state.send(TestHarness.request("Write something", [["say": "one two three four five six seven eight", "slow": 0.4]]), mode: .act)
        _ = await waitUntil(10) { claude.isAnswering }
        await snooze(0.5)
        add("and one more", [["say": "One more done."]])
        let ended = await waitUntil(20) { state.phase == .idle }
        check("something added as Claude finishes is answered in a turn of its own, before the request is over",
              ended && harness.lastAssistantText == "One more done." && says("and one more", since: before).count == 1
                  && harness.kinds.contains(.assistant("one two three four five six seven eight")) && state.draft.isEmpty, harness.summary())

        // Handed to Claude Code, and not read yet when the user presses Stop.
        before = claude.requests.count
        _ = state.send(TestHarness.request("Think", [["sleep": 8], ["say": "NOT STOPPED"]]), mode: .act)
        _ = await waitUntil(10) { claude.isAnswering }
        await snooze(0.3)
        add("never read", [["say": "NOT WITHDRAWN"]])
        await state.handOverAdditions()
        let handedOver = state.router.talk.additions.areUnread
        let pressed = Date()
        state.stop()
        let stopped = await waitUntil(5) { state.phase == .idle }
        let took = Date().timeIntervalSince(pressed)
        await snooze(2)
        state.draft = ""
        await turn(harness, "Carry on", [["say": "Carried on."]])
        check("Stop withdraws what Claude has not read, and nothing comes of it later",
              handedOver && stopped && took < 3 && harness.lastAssistantText == "Carried on." && says("never read", since: before).isEmpty
                  && isGone("NOT STOPPED") && isGone("NOT WITHDRAWN"), String(format: "%.1f s; ", took) + harness.summary())
    }

    /// When Claude cannot be reached, or says no.
    func testWholeChainFailures() async {
        guard let (claude, harness) = await wholeChain() else { return }
        defer { claude.stop() }
        let state = harness.state
        func lastProblem() -> String {
            for kind in harness.kinds.reversed() { if case .problem(let text) = kind { return text } }
            return "nothing"
        }

        var statuses = Set<String>()
        let watching = state.$statusLine.sink { statuses.insert($0) }
        await turn(harness, "Busy once", [["fail": 529, "type": "overloaded_error", "message": "Overloaded", "times": 1], ["say": "Fine now."]], timeout: 30)
        check("a busy Claude is asked again, and the bar says so", harness.lastAssistantText == "Fine now." && statuses.contains("Claude is busy. Trying again…"),
              otherwise: "\(statuses.sorted()); \(harness.summary(last: 2))")
        watching.cancel()

        let failures: [(String, JSONValue, String)] = [
            ("overloaded", ["fail": 529, "type": "overloaded_error", "message": "Overloaded"], "Claude is very busy"),
            ("an error at Claude's end", ["fail": 500, "type": "api_error", "message": "Internal server error"], "Claude is very busy"),
            ("too many requests", ["fail": 429, "type": "rate_limit_error", "message": "This request would exceed your account's rate limit. Please try again later."], "You’ve reached your Claude usage limit"),
            ("the plan's limit", ["fail": 429, "type": "rate_limit_error", "message": "This request would exceed your account's rate limit. Please try again later.",
                                  "headers": ["anthropic-ratelimit-unified-status": "rejected", "anthropic-ratelimit-unified-representative-claim": "five_hour",
                                              "anthropic-ratelimit-unified-reset": .string(String(Int(Date().timeIntervalSince1970) + 5400))]], "You’ve reached your Claude usage limit"),
            ("no credit", ["fail": 400, "type": "invalid_request_error", "message": "Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing to upgrade or purchase credits."], "You’ve reached your Claude usage limit"),
            ("a refused sign-in", ["fail": 401, "type": "authentication_error", "message": "invalid x-api-key"], "You’re signed out of Claude"),
            ("an account without a plan", ["fail": 403, "type": "permission_error", "message": "Your account does not have access to Claude Code. Please upgrade your plan."], "Claude didn’t accept this account."),
            ("a conversation that is too long", ["fail": 400, "type": "invalid_request_error", "message": "prompt is too long: 1000500 tokens > 1000000 maximum"], "This conversation got too long"),
            ("a request that is too large", ["fail": 413, "type": "request_too_large", "message": "Request exceeds the maximum size"], "This conversation got too long"),
            ("a model that does not exist", ["fail": 404, "type": "not_found_error", "message": "model: claude-sonnet-9"], "Claude can’t use"),
            ("a request Claude's safety checks stop", ["refuse": "cyber"], "Claude’s safety checks stopped this request"),
            ("another one", ["refuse": "general_harms"], "Claude’s safety checks stopped this request"),
        ]
        for (name, step, expected) in failures {
            await turn(harness, "Fail", [step], timeout: 40)
            let shown = harness.summary(last: 1)
            check("\(name) is explained", lastProblem().hasPrefix(expected) && (shown.hasPrefix("problem(") || shown.hasPrefix("divider(")),
                  shown.hasPrefix("problem(") ? lastProblem() : harness.summary(last: 3))
            // Once turned away, the app sends nothing until the user has signed in again.
            if !state.setup.signInSatisfied { state.setup.trySignInAgain() }
        }
        await turn(harness, "Afterwards", [["say": "All good again."]], timeout: 40)
        check("requests work again after every one of these", harness.lastAssistantText == "All good again.", otherwise: harness.summary())

        claude.stop()
        await turn(harness, "Nobody there", [["say": "Not possible"]], timeout: 60)
        check("no connection is explained", lastProblem().hasPrefix("Couldn’t reach Claude."), lastProblem())
        check("the words are put back for another try", state.draft.contains("Nobody there"), otherwise: state.draft)
        state.shutDown()
        harness.panel.hide()
    }
}

/// A small server that answers the real Claude Code in Claude's place, the way each request's script says.
@MainActor
final class ScriptedClaude {
    private let directory: URL
    private let process = Process()

    init?(root: URL) {
        directory = root.appendingPathComponent("scripted", isDirectory: true)
        let script = directory.appendingPathComponent("server.py")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(Self.source.utf8).write(to: script)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [script.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice    // it reports every connection that is cut off
            try process.run()
        } catch {
            return nil
        }
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        process.waitUntilExit()
    }

    private func contents(_ name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    var port: Int? { contents("port").flatMap { Int($0) } }
    /// Whether a request has arrived and its answer is not finished.
    var isAnswering: Bool { contents("answering") == "1" }
    /// What each request to Claude held, in short.
    var requests: [JSONValue] {
        (contents("requests.jsonl") ?? "").split(separator: "\n").compactMap { try? JSONValue.parse(String($0)) }
    }
    var lastPictureType: String? { contents("picture-type") }
    var lastPicture: CGImage? {
        guard let source = CGImageSourceCreateWithURL(directory.appendingPathComponent("picture") as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Starts the real Claude Code with settings of its own, pointed at this server.
    static func wrapper(cli: String, port: Int) -> String {
        let quoted = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        #!/bin/sh
        here="$(cd "$(dirname "$0")" && pwd)"
        export ANTHROPIC_BASE_URL="http://127.0.0.1:\(port)" ANTHROPIC_API_KEY=not-a-real-key CLAUDE_CONFIG_DIR="$here/config"
        export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 CLAUDE_CODE_MAX_RETRIES=2
        exec \(quoted) "$@"
        """
    }

    private static let source = #"""
    # Answers Claude Code in Claude's place. Used only by Wingsuit's self-test.
    import base64, json, os, threading, time
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    here = os.path.dirname(os.path.abspath(__file__))
    lock = threading.Lock()
    scripts = {}
    followups = []
    failures = {}

    def put(name, data):
        path = os.path.join(here, name)
        with open(path + ".new", "wb") as target:
            target.write(data if isinstance(data, bytes) else str(data).encode())
        os.replace(path + ".new", path)

    def note(entry):
        with lock:
            with open(os.path.join(here, "requests.jsonl"), "a") as record:
                record.write(json.dumps(entry) + "\n")

    def blocks_of(message):
        content = message.get("content", [])
        return [{"type": "text", "text": content}] if isinstance(content, str) else content

    def words_of(message):
        """What the user asked in this message, or None if it is something else."""
        if message.get("role") != "user":
            return None
        texts = [block.get("text", "") for block in blocks_of(message) if block.get("type") == "text"]
        # What the user added during a turn may come in a message Claude Code words around it.
        texts = [text for text in texts if text.startswith("[mode:") or "[added while you work]" in text]
        return texts[-1] if texts else None

    def result_texts(messages):
        """What the tools of the last reply said."""
        def text(content):
            if isinstance(content, str):
                return content
            return " ".join(part.get("text", "") for part in content if part.get("type") == "text")
        texts = []
        for message in reversed(messages):
            if message.get("role") == "assistant":
                break
            texts = [text(block.get("content", "")) for block in blocks_of(message) if block.get("type") == "tool_result"] + texts
        return texts

    def tool_block(step):
        if "search" in step:
            # Claude Code's own tool. It has Claude search, in a request of its own that no script is for.
            return {"type": "tool_use", "name": "WebSearch", "input": {"query": step["search"]}, "pause": 0}
        return {"type": "tool_use", "name": "mcp__wingsuit__" + step["tool"], "input": step.get("args", {}), "pause": step.get("pause", 0)}

    def script_for(messages):
        for index in range(len(messages) - 1, -1, -1):
            words = words_of(messages[index])
            if words is None:
                continue
            key = (index, words[:400])
            with lock:
                if key not in scripts:
                    marker = words.find("FAKE:")
                    if marker >= 0:
                        steps = json.JSONDecoder().raw_decode(words[marker + 5:])[0]
                    else:
                        steps = followups.pop(0) if followups else [{"say": "(no script)"}]
                    for step in steps:
                        followups.extend(step.get("then", []))
                    scripts[key] = steps
            return scripts[key], sum(1 for message in messages[index + 1:] if message.get("role") == "assistant"), words
        return [{"say": "(after the summary)"}], 0, ""

    def reply_for(steps, number, messages):
        """The blocks of one reply. Every tool call ends a reply, and so does the end of the script."""
        blocks, settings, current = [], {}, 0
        for step in steps:
            here_now = current == number
            if "say" in step and here_now:
                blocks.append({"type": "text", "text": step["say"], "slow": step.get("slow", 0)})
            elif "note" in step and here_now:
                blocks.append({"type": "thinking", "text": step["note"]})
            elif ("sleep" in step or "fail" in step or "refuse" in step) and here_now:
                settings.update(step)
            elif "together" in step:
                if here_now:
                    return blocks + [tool_block(part) for part in step["together"]], settings
                current += 1
                if current == number:
                    blocks.append({"type": "text", "text": "TOGETHER " + " | ".join(result_texts(messages))})
            elif "tool" in step or "search" in step:
                for _ in range(int(step.get("repeat", 1))):
                    if current == number:
                        blocks.append(tool_block(step))
                        settings["usage"] = step.get("usage", 1000)
                        return blocks, settings
                    current += 1
                if step.get("echo") and current == number:
                    blocks.append({"type": "text", "text": "RESULT " + " ".join(result_texts(messages))})
        return blocks or [{"type": "text", "text": "(end of the script)"}], settings

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *arguments):
            pass

        def answer(self, status, payload, headers={}):
            data = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            for name, value in headers.items():
                self.send_header(name, value)
            self.end_headers()
            self.wfile.write(data)

        def do_HEAD(self):
            self.answer(200, {})

        def do_GET(self):
            note({"other": "GET " + self.path})
            self.answer(404, {"type": "error", "error": {"type": "not_found_error", "message": "not here"}})

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
            if not self.path.startswith("/v1/messages") or "count_tokens" in self.path:
                note({"other": "POST " + self.path})
                return self.answer(404, {"type": "error", "error": {"type": "not_found_error", "message": "not here"}})
            put("answering", "1")
            try:
                self.converse(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
            finally:
                put("answering", "0")

        def converse(self, body):
            messages = body.get("messages", [])
            asked = [text for message in messages[-2:] for block in blocks_of(message) for text in [block.get("text", "")] if message.get("role") == "user"]
            if any(text.startswith("CRITICAL: Respond with TEXT ONLY") for text in asked):
                note({"summary": len(messages)})
                return self.stream(body, [{"type": "text", "text": "<analysis>Short.</analysis>\n<summary>The user is testing Wingsuit.</summary>"}], {})
            steps, number, words = script_for(messages)
            blocks, settings = reply_for(steps, number, messages)
            for block in blocks:
                # Some versions want to know how thorough a search is to be.
                offered = next((tool for tool in body.get("tools", []) if tool.get("name") == block.get("name")), {})
                if block.get("name") == "WebSearch" and "mode" in offered.get("input_schema", {}).get("properties", {}):
                    block["input"]["mode"] = "standard"
            pictures = [part for message in messages for block in blocks_of(message) if block.get("type") == "tool_result"
                        and isinstance(block.get("content"), list) for part in block["content"] if part.get("type") == "image"]
            if pictures:
                source = pictures[-1]["source"]
                put("picture-type", source.get("media_type", ""))
                put("picture", base64.b64decode(source.get("data", "")))
            system = body.get("system", [])
            note({"model": body.get("model"), "request": words, "tools": [tool.get("name") for tool in body.get("tools", [])],
                  "system": [part.get("text", "").strip() for part in system] if isinstance(system, list) else [system],
                  "questions": sum(1 for message in messages if words_of(message) is not None), "pictures": len(pictures),
                  "aside": " ".join(block.get("text", "") for message in messages if message.get("role") == "system" for block in blocks_of(message))[:4000]})
            if "sleep" in settings:
                time.sleep(float(settings["sleep"]))
            if "fail" in settings:
                key = (words[:400], json.dumps(settings, sort_keys=True))
                with lock:
                    failures[key] = failures.get(key, 0) + 1
                    count = failures[key]
                if count <= settings.get("times", 1000):
                    return self.answer(settings["fail"], {"type": "error", "error": {"type": settings.get("type"), "message": settings.get("message")},
                                       "request_id": "req_test"}, settings.get("headers", {}))
            self.stream(body, blocks, settings)

        def stream(self, body, blocks, settings):
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Connection", "close")
            self.end_headers()
            self.close_connection = True

            def event(name, **fields):
                fields["type"] = name
                self.wfile.write(("event: %s\ndata: %s\n\n" % (name, json.dumps(fields))).encode())
                self.wfile.flush()

            event("message_start", message={"id": "msg_%d" % time.time_ns(), "type": "message", "role": "assistant", "model": body.get("model"),
                  "content": [], "stop_reason": None, "stop_sequence": None,
                  "usage": {"input_tokens": int(settings.get("usage", 1000)), "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "output_tokens": 1}})
            if "refuse" in settings:
                event("message_delta", delta={"stop_reason": "refusal", "stop_sequence": None,
                      "stop_details": {"type": "refusal", "category": settings["refuse"], "explanation": "This request was declined."}}, usage={"output_tokens": 1})
                return event("message_stop")
            for index, block in enumerate(blocks):
                kind = block["type"]
                if kind == "tool_use":
                    time.sleep(float(block["pause"]))
                    event("content_block_start", index=index, content_block={"type": kind, "id": "toolu_%d_%d" % (time.time_ns(), index), "name": block["name"], "input": {}})
                    event("content_block_delta", index=index, delta={"type": "input_json_delta", "partial_json": json.dumps(block["input"])})
                elif kind == "thinking":
                    event("content_block_start", index=index, content_block={"type": kind, "thinking": "", "signature": ""})
                    event("content_block_delta", index=index, delta={"type": "thinking_delta", "thinking": block["text"]})
                    event("content_block_delta", index=index, delta={"type": "signature_delta", "signature": "c2lnbmF0dXJl"})
                else:
                    event("content_block_start", index=index, content_block={"type": kind, "text": ""})
                    for number, word in enumerate(block["text"].split(" ")):
                        event("content_block_delta", index=index, delta={"type": "text_delta", "text": word if number == 0 else " " + word})
                        time.sleep(float(block.get("slow", 0)))
                event("content_block_stop", index=index)
            reason = "tool_use" if blocks[-1]["type"] == "tool_use" else "end_turn"
            event("message_delta", delta={"stop_reason": reason, "stop_sequence": None}, usage={"output_tokens": 20})
            event("message_stop")

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    server.daemon_threads = True
    put("port", server.server_address[1])
    server.serve_forever()
    """#
}
