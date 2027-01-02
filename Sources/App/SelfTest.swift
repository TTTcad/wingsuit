import AppKit
import AVFoundation
import Carbon.HIToolbox
import Speech
import SwiftUI

/// Checks the app's own machinery from the inside and writes what it found to a file.
///
///     Wingsuit --self-test results.json [--only group,group] [--real-cli] [--with-permissions] [--keep]
///
/// Unless `--with-permissions` is given, the test runs in safe mode: nothing
/// is captured from the screen and no clicks or keys are sent. `--real-cli`
/// also starts the Claude Code installed on this Mac; when that is signed in,
/// two short questions are sent to Claude. (The group "real-claude" asks it for a lot more, and only with
/// `--real-claude`: see SelfTestRealClaude.swift.)
///
/// The test keeps its files in a folder of its own, so it can run while the
/// real app is open without disturbing it.
@MainActor
final class SelfTest {
    enum Status: String {
        case pass, fail, skip, info
    }

    struct Check {
        var group: String
        var name: String
        var status: Status
        var detail: String
    }

    let resultsPath: String
    let options: Set<String>
    let onlyGroups: Set<String>?
    let root: URL
    var checks: [Check] = []
    var group = ""
    let startedAt = Date()
    /// Settings of its own, apart from the real app's. They live in the test's folder and go away with it.
    let defaultsSuite: String
    /// The whole app wired to a stand-in for Claude Code; shared by the panel and flows groups.
    var harness: TestHarness?

    init(resultsPath: String) {
        self.resultsPath = resultsPath
        let arguments = CommandLine.arguments
        options = Set(arguments.filter { $0.hasPrefix("--") })
        if let index = arguments.firstIndex(of: "--only"), index + 1 < arguments.count {
            onlyGroups = Set(arguments[index + 1].split(separator: ",").map(String.init))
        } else {
            onlyGroups = nil
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wingsuit-selftest-\(getpid())", isDirectory: true)
        defaultsSuite = root.appendingPathComponent("settings").path
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Before anything else touches them.
        AppPaths.testRoot = root
        SafeMode.isOn = !options.contains("--with-permissions")
        if let onlyGroups { SafeMode.leavesKeyboardAlone = SafeMode.isOn && onlyGroups.isDisjoint(with: ["panel", "voice", "listening", "wake", "voicefix", "chatfixes", "talk", "instant", "quickend", "closest", "hearing", "seams", "together14", "helper-looks", "helpers", "teach"]) }
    }

    var usesPermissions: Bool { !SafeMode.isOn }

    func run() {
        Task { @MainActor in
            await self.runAll()
            self.finish()
        }
    }

    private func runAll() async {
        progress("Wingsuit self-test (\(SafeMode.isOn ? "safe mode: the screen and the keyboard are left alone" : "using the screen and keyboard permissions"))")
        await runGroup("basics") { await self.testBasics() }
        await runGroup("keyboard") { self.testKeyboardLayout() }
        await runGroup("input") { await self.testInput() }
        await runGroup("clicks") { await self.testClicks() }
        await runGroup("acting") { await self.testActing() }
        await runGroup("lookup") { await self.testLookup() }
        await runGroup("cursor") { await self.testCursor() }
        await runGroup("fullscreen") { await self.testFullScreen() }
        await runGroup("background") { await self.testBackground() }
        await runGroup("page") { await self.testPage() }
        await runGroup("helper-router") { await self.testHelperRouter() }
        await runGroup("bridge") { await self.testBridge() }
        await runGroup("claude") { await self.testClaudeReadiness() }
        await runGroup("usage") { await self.testPlanUsage() }
        await runGroup("panel") { await self.testPanel() }
        await runGroup("flows") { await self.testFlows() }
        await runGroup("memory") { await self.testMemory() }
        await runGroup("circles") { await self.testCircles() }
        await runGroup("steps") { await self.testStepsThatAreNotClicks() }
        await runGroup("presence") { await self.testPresence() }
        await runGroup("voice") { await self.testVoice() }
        await runGroup("listening") { await self.testListening() }
        await runGroup("wake") { await self.testWakeWords() }
        await runGroup("voicefix") { await self.testVoiceFixes() }
        await runGroup("talk") { await self.testTalking() }
        await runGroup("instant") { await self.testInstantCommands() }
        await runGroup("quickend") { await self.testQuickEnd() }
        await runGroup("closest") { await self.testClosestVoice() }
        await runGroup("hearing") { await self.testHearing() }
        await runGroup("seams") { await self.testSeams() }
        await runGroup("together14") { await self.testTogether14() }
        await runGroup("helper-looks") { await self.testHelperLooks() }
        await runGroup("helpers") { await self.testHelpers() }
        await runGroup("chat") { await self.testChat() }
        await runGroup("attachments") { await self.testAttachments() }
        await runGroup("chatfixes") { await self.testChatFixes() }
        await runGroup("models") { await self.testModels() }
        await runGroup("teach") { await self.testTeaching() }
        await runGroup("menus") { await self.testMenus() }
        await runGroup("failures") { await self.testFailures() }
        await runGroup("account") { await self.testAccountChanges() }
        await runGroup("settings") { await self.testSettings() }
        await runGroup("tabs") { await self.testSettingsTabs() }
        await runGroup("updates") { await self.testUpdates() }
        await runGroup("ux") { await self.testUX() }
        await runGroup("history") { await self.testHistory() }
        await runGroup("requests") { await self.testRequests() }
        await runGroup("folders") { await self.testFolders() }
        await runGroup("waiting") { await self.testWaiting() }
        await runGroup("together") { await self.testTogether() }
        await runGroup("endurance") { await self.testEndurance() }
        await runGroup("quitting") { await self.testQuitting() }
        await runGroup("real-cli") { await self.testRealCLI() }
        await runGroup("whole") { await self.testWholeChain() }
        await runGroup("whole-failures") { await self.testWholeChainFailures() }
        #if DEBUG
        await runGroup("real-claude") { await self.testRealClaude() }
        #endif
        await runGroup("rehearsal") { await self.testScreenAndInput(rehearsal: true) }
        await runGroup("screen") { await self.testScreenAndInput(rehearsal: false) }
    }

    private func runGroup(_ name: String, _ body: () async -> Void) async {
        if let onlyGroups, !onlyGroups.contains(name) { return }
        group = name
        progress("— \(name)")
        await body()
    }

    // MARK: Recording results

    func progress(_ text: String) {
        fputs(text + "\n", stderr)
    }

    func record(_ name: String, _ status: Status, _ detail: String = "") {
        checks.append(Check(group: group, name: name, status: status, detail: detail))
        let mark: String
        switch status {
        case .pass: mark = "ok  "
        case .fail: mark = "FAIL"
        case .skip: mark = "skip"
        case .info: mark = "info"
        }
        progress("  \(mark) \(name)\(detail.isEmpty ? "" : " — \(detail.prefix(600))")")
    }

    @discardableResult
    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") -> Bool {
        record(name, condition ? .pass : .fail, detail())
        return condition
    }

    /// Like `check`, with an explanation that is only recorded when the check fails.
    @discardableResult
    func check(_ name: String, _ condition: Bool, otherwise detail: @autoclosure () -> String) -> Bool {
        record(name, condition ? .pass : .fail, condition ? "" : detail())
        return condition
    }

    func info(_ name: String, _ detail: String) {
        record(name, .info, detail)
    }

    func skip(_ name: String, _ why: String) {
        record(name, .skip, why)
    }

    /// Waits until `condition` holds, looking every few hundredths of a second.
    ///
    /// `seconds` is what it should need at most on a quiet Mac. It gets several
    /// times that, so a Mac busy with other work does not look like a bug.
    func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds * 4)
        while Date() < deadline {
            if condition() { return true }
            await snooze(0.02)
        }
        return condition()
    }

    private func finish() {
        let failed = checks.filter { $0.status == .fail }.count
        let passed = checks.filter { $0.status == .pass }.count
        let skipped = checks.filter { $0.status == .skip }.count

        let report: JSONValue = [
            "passed": .int(passed),
            "failed": .int(failed),
            "skipped": .int(skipped),
            "safeMode": .bool(SafeMode.isOn),
            "seconds": .double((Date().timeIntervalSince(startedAt) * 10).rounded() / 10),
            "version": .string(AppState.version),
            "checks": .array(checks.map { check in
                ["group": .string(check.group), "name": .string(check.name),
                 "status": .string(check.status.rawValue), "detail": .string(check.detail)]
            }),
        ]
        let url = URL(fileURLWithPath: resultsPath)
        do {
            try report.serialized(sortedKeys: true).write(to: url, options: .atomic)
        } catch {
            progress("The results could not be written to \(resultsPath): \(error.localizedDescription)")
        }

        progress("\(passed) passed, \(failed) failed, \(skipped) skipped")
        Log.flush()
        if options.contains("--keep") {
            progress("Files kept in \(root.path)")
        } else {
            UserDefaults().removePersistentDomain(forName: defaultsSuite)
            try? FileManager.default.removeItem(at: root)
        }
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: - Basics

    private func testBasics() async {
        check("the test keeps to its own folder",
              AppPaths.supportDirectory.path.hasPrefix(root.path) && AppPaths.logFile.path.hasPrefix(root.path),
              AppPaths.supportDirectory.path)

        // The bundle.
        let plist = Bundle.main.infoDictionary ?? [:]
        check("bundle identifier", Bundle.main.bundleIdentifier == AppDelegate.bundleIdentifier,
              Bundle.main.bundleIdentifier ?? "none")
        check("it is a menu-bar app with no Dock icon", (plist["LSUIElement"] as? Bool) == true)
        check("a copy that tests itself is not taken for the app: a new version would wait for it to go, and give up",
              !AppDelegate.isTheAppItself(getpid()) && AppDelegate.isTheAppItself(getppid())
                  && !AppDelegate.otherInstances().contains { ProcessArguments.of($0.processIdentifier)?.contains("--self-test") == true })
        for key in ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSAppleEventsUsageDescription",
                    "NSDownloadsFolderUsageDescription", "NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription"] {
            check("macOS is told why: \(key)", !((plist[key] as? String) ?? "").isEmpty)
        }
        check("the icon is in the bundle", Bundle.main.url(forResource: "AppIcon", withExtension: "icns") != nil)
        if let signature = await Subprocess.run("/usr/bin/codesign", ["--verify", "--strict", Bundle.main.bundlePath]) {
            check("the code signature is valid", signature.status == 0, signature.combined.trimmed)
        } else {
            skip("the code signature is valid", "codesign could not be run")
        }

        // What Claude Code is started with.
        let environment = ClaudeSession.childEnvironment()
        let stray = environment.keys.filter { ClaudeLaunch.removesFromEnvironment($0) && ClaudeLaunch.environment[$0] == nil }
        check("Claude Code is not handed stray account settings", stray.isEmpty, stray.sorted().joined(separator: ", "))
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        check("Claude Code's search path includes the usual places",
              path.contains("/opt/homebrew/bin") && path.contains("/usr/bin") && path.contains("\(NSHomeDirectory())/.local/bin"))
        check("the app's own settings for Claude Code are in place",
              ClaudeLaunch.environment.allSatisfy { environment[$0.key] == $0.value })

        // Screen geometry.
        let bounds = Displays.bounds(CGMainDisplayID())
        if let main = NSScreen.screens.first {
            check("AppKit and Quartz agree on the main display",
                  bounds.origin == .zero && abs(main.frame.width - bounds.width) < 0.5
                      && abs(main.frame.height - bounds.height) < 0.5,
                  "AppKit \(main.frame), Quartz \(bounds)")
            let height = main.frame.height
            let topLeft = Displays.globalPoint(fromAppKit: CGPoint(x: main.frame.minX, y: main.frame.maxY))
            let low = Displays.globalPoint(fromAppKit: CGPoint(x: main.frame.minX + 100, y: main.frame.minY))
            check("window coordinates convert to mouse coordinates", topLeft == .zero && low == CGPoint(x: 100, y: height),
                  "\(topLeft) \(low)")
            let rect = Displays.appKitRect(fromGlobal: CGRect(x: 10, y: 20, width: 30, height: 40))
            check("and areas convert back",
                  rect == CGRect(x: main.frame.minX + 10, y: main.frame.maxY - 60, width: 30, height: 40), "\(rect)")

            let scale = main.backingScaleFactor
            let pixels = (width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded()))
            let sized = ImageSizing.screenshotSize(width: pixels.width, height: pixels.height)
            check("screenshots are sized so Claude never rescales them",
                  ImageSizing.fits(width: sized.width, height: sized.height,
                                   maxEdge: ImageSizing.maxEdge, maxTokens: ImageSizing.maxVisualTokens)
                      && sized.width <= pixels.width,
                  "\(pixels.width)×\(pixels.height) screen → \(sized.width)×\(sized.height) picture")
        } else {
            check("a display is attached", false)
        }
        let displays = Displays.all()
        check("every display is known by its own number", !displays.isEmpty && displays.count == NSScreen.screens.count
              && Set(displays).count == displays.count && displays.first == CGMainDisplayID(), "\(displays.count) attached")
        check("a display that is gone is replaced by the main one", Displays.connected(0xFFFF_FFF0) == CGMainDisplayID())

        // The shortcut.
        let system = SystemShortcut.enabled()
        info("shortcuts macOS keeps for itself", "\(system.count) switched on")
        let preferred = HotKeyChoice.firstAvailable(systemShortcuts: system)
        check("the default shortcut is one macOS is not using", !preferred.isUsedBySystem(system), preferred.title)
        let center = HotKeyCenter()
        let unusual = HotKeyChoice(keyCode: UInt32(kVK_F12), modifiers: [.control, .option, .shift, .command])
        check("a shortcut can be registered", center.register(unusual) && center.registered == unusual)
        check("the default shortcut is accepted by macOS", center.register(preferred), preferred.title)
        center.unregister()
        check("a shortcut can be given back", center.registered == nil)

        // Voice, without asking for anything.
        let speech = SFSpeechRecognizer.authorizationStatus()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        info("voice permissions right now", "speech recognition \(Self.describe(speech)), microphone \(Self.describe(microphone))")
        let supported = SFSpeechRecognizer.supportedLocales()
        for language in VoiceLanguage.allCases {
            let locale = language.locale()
            let known = supported.contains { $0.identifier.replacingOccurrences(of: "_", with: "-")
                == locale.identifier.replacingOccurrences(of: "_", with: "-") }
            if language == .system {
                info("speech recognition language for “\(language.title)”", "\(locale.identifier)\(known ? "" : " (not offered by Apple; falls back)")")
            } else {
                check("speech recognition language for “\(language.title)”", known, locale.identifier)
            }
        }
    }

    private static func describe(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not asked yet"
        case .denied: return "refused"
        case .restricted: return "restricted"
        case .authorized: return "allowed"
        @unknown default: return "unknown"
        }
    }

    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not asked yet"
        case .denied: return "refused"
        case .restricted: return "restricted"
        case .authorized: return "allowed"
        @unknown default: return "unknown"
        }
    }

    // MARK: - Keyboard layout

    private func testKeyboardLayout() {
        let layout = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        var layoutName = "unknown"
        if let property = TISGetInputSourceProperty(layout, kTISPropertyLocalizedName) {
            layoutName = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
        }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        var currentName = layoutName
        if let property = TISGetInputSourceProperty(current, kTISPropertyLocalizedName) {
            currentName = Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
        }
        info("keyboard", currentName == layoutName ? layoutName : "\(currentName), typing on the \(layoutName) layout")

        // Each character's key is looked up, then macOS is asked what that key types.
        let source = CGEventSource(stateID: .privateState)
        var wrong: [String] = []
        var missing: [String] = []
        let essential = "abcdefghijklmnopqrstuvwxyz0123456789"
        let punctuation = ",./;'[]-=`\\"
        for character in essential + punctuation {
            guard let found = KeyboardLayout.key(for: character, commandHeld: false) else {
                missing.append(String(character))
                continue
            }
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: found.keyCode, keyDown: true),
                  let appKitEvent = NSEvent(cgEvent: event) else { continue }
            let typed = appKitEvent.characters(byApplyingModifiers: found.needsShift ? [.shift] : [])
            if typed != String(character) {
                wrong.append("\(character)→key \(found.keyCode) types \(typed ?? "nothing")")
            }
        }
        check("every key found for a character really types it", wrong.isEmpty, wrong.joined(separator: ", "))
        let missingEssential = missing.filter { essential.contains($0) }
        check("letters and digits all have a key on this layout", missingEssential.isEmpty, missingEssential.joined())
        if !missing.isEmpty {
            info("characters with no plain key on this layout", missing.joined(separator: " "))
        }

        // Shortcuts Claude is likely to use.
        let input = InputController()
        var unresolved: [String] = []
        let shortcuts = ["cmd+a", "cmd+c", "cmd+v", "cmd+x", "cmd+z", "cmd+shift+z", "cmd+w", "cmd+t", "cmd+n",
                         "cmd+s", "cmd+f", "cmd+q", "cmd+l", "cmd+r", "cmd+,", "cmd+tab", "cmd+space", "cmd+shift+4",
                         "escape", "return", "shift+tab", "ctrl+a", "alt+left", "f5", "page_down", "cmd+plus", "cmd++",
                         "cmd+-", "cmd+=", "cmd+?", "cmd+shift+]", "cmd+0", "cmd+`"]
        for text in shortcuts {
            do {
                let combo = try KeyCombo.parse(text)
                let resolved = try input.resolve(combo)
                if combo.modifiers.contains(.command), !resolved.flags.contains(.maskCommand) { unresolved.append(text) }
            } catch {
                unresolved.append("\(text) (\(error))")
            }
        }
        check("common shortcuts resolve to keys", unresolved.isEmpty, unresolved.joined(separator: ", "))
        if let zoomIn = try? input.resolve(KeyCombo(modifiers: [.command], key: .character("+"))),
           let equals = KeyboardLayout.key(for: "=", commandHeld: false) {
            check("⌘+ is sent as the key that carries +", zoomIn.keyCode == equals.keyCode || zoomIn.flags.contains(.maskShift),
                  "key \(zoomIn.keyCode)\(zoomIn.flags.contains(.maskShift) ? " with Shift" : "")")
        }

        // Arrow and function keys carry marks that macOS looks for in its own shortcuts.
        let marked: [(NamedKey, CGEventFlags)] = [
            (.left, [.maskSecondaryFn, .maskNumericPad]), (.up, [.maskSecondaryFn, .maskNumericPad]),
            (.f3, .maskSecondaryFn), (.pageDown, .maskSecondaryFn), (.returnKey, []), (.escape, []), (.space, []),
        ]
        let wrongMarks = marked.filter { InputController.marks(ofKey: $0.0.keyCode) != $0.1 }
        check("arrow and function keys carry the marks macOS gives them, other keys none", wrongMarks.isEmpty,
              otherwise: wrongMarks.map { "\($0.0): \(InputController.marks(ofKey: $0.0.keyCode).rawValue)" }.joined(separator: ", "))

        // Registering a shortcut, with one that nobody uses.
        let center = HotKeyCenter()
        let unusual = HotKeyChoice(keyCode: UInt32(NamedKey.f12.keyCode), modifiers: [.control, .option, .shift, .command])
        let registered = center.register(unusual)
        check("macOS lets the app register a shortcut", registered && center.registered == unusual)
        center.unregister()
        check("and give it back", center.registered == nil)

        if let commandC = try? input.resolve(KeyCombo(modifiers: [.command], key: .character("c"))),
           let plainC = KeyboardLayout.key(for: "c", commandHeld: false) {
            info("⌘C on this layout", "key \(commandC.keyCode) (the letter c alone is key \(plainC.keyCode))")
        }
    }

    // MARK: - The tool bridge

    private func bridgeEnvironment(port: UInt16, token: String) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["WINGSUIT_PORT"] = String(port)
        environment["WINGSUIT_TOKEN"] = token
        return environment
    }

    private func testBridge() async {
        let order = Locked([String]())
        let core = MCPServerCore(name: ToolCatalog.serverName, version: "self-test", tools: ToolCatalog.tools) { name, arguments, _ in
            switch name {
            case "wait":
                try? await Task.sleep(nanoseconds: 400_000_000)
                order.withValue { $0.append("wait") }
                return .text("waited")
            case "screenshot":
                order.withValue { $0.append("screenshot") }
                return MCPToolResult(content: [
                    .text("big"), .image(base64: String(repeating: "A", count: 3_000_000), mimeType: "image/jpeg"),
                ], isError: false)
            default:
                order.withValue { $0.append(name) }
                return .text("echo " + arguments.serializedString(sortedKeys: true))
            }
        }
        let server = BridgeServer(core: core)
        do {
            try server.start()
        } catch {
            check("the tool bridge starts", false, "\(error)")
            return
        }
        check("the tool bridge starts", server.port > 0, "127.0.0.1:\(server.port)")
        check("its secret is long and random", server.token.count == 64 && server.token != BridgeServer.makeToken())

        let relay = RelayClient(environment: bridgeEnvironment(port: server.port, token: server.token))
        do {
            try relay.start()
        } catch {
            check("the relay starts", false, error.localizedDescription)
            server.stop()
            return
        }

        // The conversation Claude Code opens with.
        relay.send(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                    "params": ["protocolVersion": "2025-06-18", "capabilities": [:],
                               "clientInfo": ["name": "self-test", "version": "1"]]])
        _ = await waitUntil(5) { relay.reply(id: 1) != nil }
        let hello = relay.reply(id: 1)?["result"]
        check("the relay reaches the app and is greeted",
              hello?["protocolVersion"]?.stringValue == "2025-06-18"
                  && hello?["serverInfo"]?["name"]?.stringValue == ToolCatalog.serverName,
              hello?.serializedString() ?? "no reply; \(relay.errorOutput)")

        relay.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        relay.send(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        _ = await waitUntil(5) { relay.reply(id: 2) != nil }
        let listed = (relay.reply(id: 2)?["result"]?["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        check("every tool is offered", listed == ToolName.allCases.map(\.rawValue), listed.joined(separator: ", "))
        check("a notification gets no answer", relay.allReplies.count == 2, "\(relay.allReplies.count) replies")

        // Arguments arrive exactly as sent.
        let tricky: JSONValue = ["text": "héllo\n世界 🎉 \"quoted\" \\ back/slash", "x": 512, "ratio": 1.5,
                                 "flag": true, "nothing": nil, "list": [1, "two", [3]]]
        relay.send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "click", "arguments": tricky]])
        _ = await waitUntil(5) { relay.reply(id: 3) != nil }
        let echoed = relay.reply(id: 3)?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue
        check("tool arguments arrive intact", echoed == "echo " + tricky.serializedString(sortedKeys: true), echoed ?? "no reply")

        // A screenshot-sized answer.
        relay.send(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "screenshot", "arguments": [:]]])
        _ = await waitUntil(10) { relay.reply(id: 4) != nil }
        let image = relay.reply(id: 4)?["result"]?["content"]?.arrayValue?.last
        check("a three-megabyte picture comes back whole",
              image?["type"]?.stringValue == "image" && image?["data"]?.stringValue?.count == 3_000_000,
              "\(image?["data"]?.stringValue?.count ?? 0) characters")

        // Tools run one at a time and in order, while other questions are answered at once.
        order.withValue { $0.removeAll() }
        let before = relay.allReplies.count
        relay.send(["jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": ["name": "wait", "arguments": [:]]])
        relay.send(["jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": ["name": "scroll", "arguments": [:]]])
        relay.send(["jsonrpc": "2.0", "id": 12, "method": "ping"])
        _ = await waitUntil(5) { relay.reply(id: 10) != nil && relay.reply(id: 11) != nil && relay.reply(id: 12) != nil }
        let arrival = relay.allReplies.dropFirst(before).compactMap { $0["id"]?.intValue }
        check("tool calls run in the order they were made", order.withValue { $0 } == ["wait", "scroll"],
              order.withValue { $0 }.joined(separator: ", "))
        check("a ping is answered while a tool is still running", arrival == [12, 10, 11], "\(arrival)")

        // Things that are wrong are refused politely.
        relay.send(["jsonrpc": "2.0", "id": 20, "method": "tools/call", "params": ["name": "format_disk", "arguments": [:]]])
        relay.send(["jsonrpc": "2.0", "id": 21, "method": "does/not/exist"])
        relay.send(raw: Data("this is not json".utf8))
        relay.send(["jsonrpc": "2.0", "id": 22, "method": "ping"])
        _ = await waitUntil(5) { relay.reply(id: 22) != nil && relay.reply(id: 20) != nil && relay.reply(id: 21) != nil }
        check("an unknown tool is refused", relay.reply(id: 20)?["error"]?["code"]?.intValue == -32602)
        check("an unknown method is refused", relay.reply(id: 21)?["error"]?["code"]?.intValue == -32601)
        check("a garbled line is reported and the connection survives",
              relay.allReplies.contains { $0["error"]?["code"]?.intValue == -32700 } && relay.reply(id: 22) != nil)

        // When Claude Code closes the relay's input, the relay goes away.
        relay.closeInput()
        let ended = await waitUntil(3) { !relay.isRunning }
        check("the relay exits when Claude Code is done with it", ended && relay.status == 0,
              ended ? "status \(relay.status)" : "still running")
        relay.terminate()

        // Nothing but the relay with the right secret gets in.
        let wrongToken = String(repeating: "0", count: 64)
        let intruder = RelayClient(environment: bridgeEnvironment(port: server.port, token: wrongToken))
        try? intruder.start()
        intruder.send(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        let turnedAway = await waitUntil(3) { !intruder.isRunning }
        check("a relay with the wrong secret is turned away", turnedAway && intruder.allReplies.isEmpty,
              turnedAway ? "\(intruder.allReplies.count) replies" : "still connected")
        intruder.terminate()

        let request = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8) + Data([0x0A])
        let noSecret = await Self.probe(port: server.port, sending: request, waitSeconds: 3)
        check("a program that skips the secret gets nothing", noSecret.connected && noSecret.closedByServer && noSecret.received.isEmpty,
              "closed \(noSecret.closedByServer), \(noSecret.received.count) bytes")
        let guess = await Self.probe(port: server.port, sending: Data((wrongToken + "\n").utf8) + request, waitSeconds: 3)
        check("a wrong guess at the secret gets nothing", guess.connected && guess.closedByServer && guess.received.isEmpty,
              "closed \(guess.closedByServer), \(guess.received.count) bytes")
        let endless = await Self.probe(port: server.port, sending: Data(repeating: 0x61, count: 500), waitSeconds: 3)
        check("an endless first line is cut off", endless.connected && endless.closedByServer && endless.received.isEmpty)
        let silent = await Self.probe(port: server.port, sending: Data(), waitSeconds: 9)
        check("a silent connection is dropped after five seconds",
              silent.closedByServer && silent.seconds > 4 && silent.seconds < 8, String(format: "%.1f s", silent.seconds))

        // After all that the bridge still serves the real relay.
        let again = RelayClient(environment: bridgeEnvironment(port: server.port, token: server.token))
        try? again.start()
        again.send(["jsonrpc": "2.0", "id": 1, "method": "ping"])
        let stillServing = await waitUntil(3) { again.reply(id: 1) != nil }
        check("the bridge keeps serving afterwards", stillServing)

        // Once stopped, nobody is served: neither a connection that is open nor a new one.
        server.stop()
        await snooze(0.2)
        let late = await Self.probe(port: server.port, sending: Data((server.token + "\n").utf8) + request, waitSeconds: 2)
        check("a stopped bridge accepts nobody new", !late.connected || late.received.isEmpty,
              late.connected ? "connected, \(late.received.count) bytes" : "refused")
        again.closeInput()
        _ = await waitUntil(2) { !again.isRunning }
        again.terminate()

        // Without its settings the relay says so and stops.
        var bare = ProcessInfo.processInfo.environment
        bare.removeValue(forKey: "WINGSUIT_PORT")
        bare.removeValue(forKey: "WINGSUIT_TOKEN")
        let lost = RelayClient(environment: bare)
        try? lost.start()
        let gaveUp = await waitUntil(3) { !lost.isRunning }
        check("a relay started by hand explains itself and stops", gaveUp && lost.status == 2,
              gaveUp ? "status \(lost.status): \(lost.errorOutput.trimmed)" : "still running")
        lost.terminate()
    }

    struct ProbeResult {
        var connected = false
        var received = Data()
        var closedByServer = false
        var seconds = 0.0
    }

    /// Connects straight to the bridge, as some other program on this Mac
    /// might, sends `bytes`, and reports what came back.
    nonisolated static func probe(port: UInt16, sending bytes: Data, waitSeconds: Int) async -> ProbeResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<ProbeResult, Never>) in
            DispatchQueue.global().async {
                var result = ProbeResult()
                let started = Date()
                let descriptor = socket(AF_INET, SOCK_STREAM, 0)
                guard descriptor >= 0 else {
                    continuation.resume(returning: result)
                    return
                }
                defer { close(descriptor) }
                var one: Int32 = 1
                setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr.s_addr = inet_addr("127.0.0.1")
                let connected = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard connected == 0 else {
                    continuation.resume(returning: result)
                    return
                }
                result.connected = true

                var timeout = timeval(tv_sec: waitSeconds, tv_usec: 0)
                setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                if !bytes.isEmpty { _ = SocketIO.writeAll(descriptor, bytes) }

                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let count = read(descriptor, &buffer, buffer.count)
                    if count > 0 {
                        result.received.append(contentsOf: buffer[0..<count])
                    } else if count == 0 {
                        result.closedByServer = true
                        break
                    } else if errno == EINTR {
                        continue
                    } else {
                        // Reset by the server counts as closed; a timeout does not.
                        result.closedByServer = errno == ECONNRESET
                        break
                    }
                }
                result.seconds = Date().timeIntervalSince(started)
                continuation.resume(returning: result)
            }
        }
    }

    // MARK: - The Claude Code that is installed on this Mac

    private func testRealCLI() async {
        guard options.contains("--real-cli") else {
            skip("the installed Claude Code", "not asked for (pass --real-cli)")
            return
        }
        guard let cli = installedCLI else {
            skip("the installed Claude Code", "Claude Code was not found on this Mac")
            return
        }
        let environment = ClaudeSession.childEnvironment()
        let versionOutput = await Subprocess.run(cli, ["--version"], environment: environment, timeout: 15)
        let version = versionOutput.flatMap { ClaudeLaunch.parseVersion($0.standardOutput) }
        check("its version can be read", version != nil, "\(cli): \(version ?? versionOutput?.combined.trimmed ?? "no output")")
        let authOutput = await Subprocess.run(cli, ["auth", "status"], environment: environment, timeout: 20)
        let signedIn = authOutput.flatMap { ClaudeLaunch.parseAuthStatus($0.combined) }
        check("its sign-in state can be read", signedIn != nil,
              signedIn.map { $0 ? "signed in" : "signed out" } ?? "could not tell from: \(authOutput?.combined.prefix(200) ?? "")")

        // The app's tools, answered by the test so nothing touches the screen.
        let called = Locked([String]())
        let core = MCPServerCore(name: ToolCatalog.serverName, version: "self-test", tools: ToolCatalog.tools) { name, arguments, _ in
            called.withValue { $0.append(name) }
            if name == ToolName.wait.rawValue {
                let seconds = min(max(arguments["seconds"]?.doubleValue ?? 0.2, 0), 20)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            return .text("The self-test answered \(name). Reply with the word DONE.")
        }
        let server = BridgeServer(core: core)
        do {
            try server.start()
        } catch {
            check("the tool bridge starts", false, "\(error)")
            return
        }
        defer { server.stop() }
        let configURL = root.appendingPathComponent("real-cli-mcp.json")
        let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
        do {
            try ClaudeLaunch.mcpConfig(executablePath: executable, port: server.port, token: server.token)
                .serialized().write(to: configURL, options: .atomic)
        } catch {
            check("the tool settings file can be written", false, error.localizedDescription)
            return
        }
        let workingDirectory = root.appendingPathComponent("real-cli-session", isDirectory: true)
        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        let session = ClaudeSession()
        var events: [ClaudeEvent] = []
        var exits: [ClaudeSession.Exit] = []
        session.onEvent = { events.append($0) }
        session.onExit = { exits.append($0) }
        func results() -> [TurnResult] {
            events.compactMap { if case .turnFinished(let result) = $0 { return result } else { return nil } }
        }
        func started() -> [(model: String, connected: Bool?, tools: [String])] {
            events.compactMap {
                if case .sessionStarted(_, let model, let connected, let tools) = $0 { return (model, connected, tools) }
                return nil
            }
        }

        let options = ClaudeLaunchOptions(model: AutoModels.fallback.full, effort: .standard, mcpConfigPath: configURL.path,
                                          systemPrompt: Prompts.system(webLookups: true), webLookups: true)
        do {
            try session.start(executable: cli, options: options, workingDirectory: workingDirectory)
        } catch {
            check("Claude Code starts", false, "\(error)")
            return
        }

        // Does it accept the way the app starts it, and stay up waiting for a request?
        await snooze(4)
        guard check("Claude Code accepts the app's settings and waits for a request", session.isAlive && exits.isEmpty,
                    exits.first.map { "it ended with status \($0.status): \($0.errorOutput.suffix(600))" } ?? "") else { return }
        info("what it says before the first request",
             started().isEmpty ? "nothing" : "it announces itself (model \(started()[0].model))")

        // How much of the plan is used, asked the way the app asks. Never how much, here either.
        let tellsPlanUsage = events.contains { if case .introduced(let capabilities) = $0 { return capabilities.contains(ClaudeStream.usageCapability) } else { return false } }
        if tellsPlanUsage {
            let asked = Date()
            let answer = await session.control([ClaudeStream.usageRequest()], timeout: 20).first ?? nil
            let took = String(format: "%.1f s", Date().timeIntervalSince(asked))
            switch answer?.usage {
            case .usage(let usage)?:
                check("it says how much of the plan is used", signedIn != true || !usage.meters.isEmpty, "\(usage.meters.count) limits, \(took)")
            case .notNow?: info("how much of the plan is used", "it couldn’t find out just now (\(took))")
            case .noPlan?: check("without a plan, it says so", signedIn != true, took)
            case nil: check("it says how much of the plan is used", false, answer?.error ?? "no answer in 20 s")
            }
        } else {
            info("how much of the plan is used", "this version doesn’t say that it can tell")
        }

        // First request.
        let question = "This is a connection test from the Wingsuit app. Reply with the single word READY and do not use any tools."
        func ask(_ text: String) -> Bool {
            do {
                try session.send(ClaudeStream.userMessageLine(Prompts.userMessage(text, mode: .act, time: Prompts.timeStamp(Date()))))
                return true
            } catch {
                return false
            }
        }
        guard check("a request can be written to it", ask(question)) else {
            await session.stop()
            return
        }
        let answered = await waitUntil(90) { !results().isEmpty || !exits.isEmpty }
        guard check("it answers the request", answered && !results().isEmpty,
                    otherwise: exits.first.map { "it ended instead, status \($0.status): \($0.errorOutput.suffix(600))" } ?? "no answer in 90 s") else {
            await session.stop()
            return
        }

        if let first = started().first {
            check("it reports which model it is using", !first.model.isEmpty,
                  "\(first.model) → shown as “\(ModelCatalog.displayName(forResolved: first.model))”")
            check("Wingsuit's tools are connected", first.connected == true,
                  first.connected == nil ? "not listed, or still connecting" : (first.connected == true ? "" : "failed"))
            let ours = first.tools.filter { $0.hasPrefix(ToolCatalog.qualifiedPrefix) }
            let others = first.tools.filter { !$0.hasPrefix(ToolCatalog.qualifiedPrefix) }
            check("all of Wingsuit's tools are offered to Claude",
                  Set(ours) == Set(ToolName.allCases.map { ToolCatalog.qualifiedPrefix + $0.rawValue }),
                  "\(ours.count) of \(ToolName.allCases.count)")
            check("Claude is offered no other tools but the web search (no shell, no files)", others == [WebLookup.toolName],
                  others.joined(separator: ", "))
        } else {
            check("it announces the session", false, "no start-of-session message was seen")
        }

        let first = results()[0]
        info("how the first request ended", "\(first.isError ? "error" : "ok") (\(first.subtype)): \(first.text.prefix(300))")
        if first.isError {
            let failure = ClaudeFailure.classify(first.text)
            if signedIn == false {
                check("a signed-out Claude Code is recognised as such", failure.kind == .signedOut, "\(failure.kind): \(first.text.prefix(200))")
            } else {
                check("the request succeeds when signed in", false, "\(failure.kind): \(first.text.prefix(300))")
            }
        } else {
            let said = events.compactMap { if case .assistantText(let text, _) = $0 { return text } else { return nil } }
            check("Claude replies", (said.joined(separator: " ") + " " + first.text).uppercased().contains("READY"),
                  (said.last ?? first.text).prefix(200).description)
        }
        check("Claude Code stays up for the next request", session.isAlive && exits.isEmpty)

        // A Stop that reaches Claude Code just after the request has ended must do no harm.
        let beforeInterrupt = results().count
        try? session.send(ClaudeStream.interruptLine(requestID: UUID().uuidString))
        await snooze(1.5)
        check("a Stop that arrives late leaves Claude Code running", session.isAlive && exits.isEmpty,
              otherwise: exits.first.map { "it ended with status \($0.status): \($0.errorOutput.suffix(300))" } ?? "")
        check("a Stop that arrives late produces no stray answer", results().count == beforeInterrupt,
              otherwise: "\(results().count - beforeInterrupt) extra")

        // Second request, in the same conversation.
        guard session.isAlive else { return }
        let second = signedIn == true
            ? "Now call the wait tool once with seconds 0.2, then reply with the single word DONE."
            : question
        guard check("a second request can be written", ask(second)) else {
            await session.stop()
            return
        }
        let again = await waitUntil(120) { results().count > beforeInterrupt || !exits.isEmpty }
        check("it answers a second request in the same session", again && results().count > beforeInterrupt,
              otherwise: exits.first.map { "it ended instead, status \($0.status): \($0.errorOutput.suffix(300))" } ?? "no answer")

        if signedIn == true, let last = results().last, session.isAlive {
            check("Claude can call Wingsuit's tools", called.withValue { $0 }.contains("wait") && !last.isError,
                  "tools called: \(called.withValue { $0 }.joined(separator: ", ")); ended: \(last.text.prefix(200))")
            let uses = events.compactMap { event -> String? in
                if case .toolUse(_, let name, _, _) = event { return name } else { return nil }
            }
            let finished = events.filter { if case .toolResult = $0 { return true } else { return false } }.count
            check("tool calls are reported with their results",
                  uses.contains(ToolCatalog.qualifiedPrefix + "wait") && finished >= 1,
                  "\(uses.joined(separator: ", ")); \(finished) results")

            // Stop in the middle of a request, the way the Stop button does it.
            let beforeStop = results().count
            let usesBefore = uses.count
            if ask("Call the wait tool once with seconds 15, then reply with the single word LATE.") {
                let waiting = await waitUntil(60) {
                    events.filter { if case .toolUse = $0 { return true } else { return false } }.count > usesBefore
                        || results().count > beforeStop || !exits.isEmpty
                }
                if waiting, results().count == beforeStop, exits.isEmpty {
                    let pressed = Date()
                    session.interrupt()
                    let stopped = await waitUntil(8) { results().count > beforeStop || !exits.isEmpty }
                    let took = Date().timeIntervalSince(pressed)
                    check("Stop ends a request that is under way", stopped, String(format: "%.1f s", took))
                    if let ending = results().dropFirst(beforeStop).first {
                        info("how a stopped request ends", "\(ending.isError ? "error" : "ok") (\(ending.subtype)): \(ending.text.prefix(120))")
                    }
                    check("Claude Code survives being stopped", session.isAlive && exits.isEmpty,
                          otherwise: "it had to be ended (status \(exits.first?.status ?? 0))")
                    if session.isAlive {
                        let beforeLast = results().count
                        if ask("Reply with the single word AGAIN and do not use any tools.") {
                            let replied = await waitUntil(90) { results().count > beforeLast || !exits.isEmpty }
                            check("the conversation continues after a Stop",
                                  replied && results().last?.isError == false,
                                  otherwise: results().last?.text.prefix(200).description ?? "no answer")
                        }
                    }
                } else {
                    check("a long request gets under way", false, "it ended before it could be stopped")
                }
            }
        }

        // And a clean end.
        let stopping = Date()
        await session.stop()
        let took = Date().timeIntervalSince(stopping)
        check("Claude Code ends when asked", !session.isAlive && exits.count == 1 && exits[0].wasRequested,
              String(format: "%.2f s, status %d", took, exits.first?.status ?? -99))

        if signedIn == true { await testRealStepChecks(cli: cli) }
    }

    /// The second Claude that checks steps in "Show me how", asked for real
    /// about pictures of a made-up form, never about the screen.
    private func testRealStepChecks(cli: String) async {
        guard let empty = formPicture(typed: nil), let filled = formPicture(typed: "Alex Morgan") else {
            check("pictures of a form can be drawn", false)
            return
        }
        let display = CGMainDisplayID()
        let bounds = Displays.bounds(display)
        func shot(_ image: CGImage) -> Screenshot {
            Screenshot(image: image, mapping: ScreenMapping(imageWidth: image.width, imageHeight: image.height,
                                                            displayX: Double(bounds.minX), displayY: Double(bounds.minY),
                                                            displayWidth: Double(bounds.width), displayHeight: Double(bounds.height)),
                       displayID: display)
        }
        // The Name box, in points on the display.
        let box = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.383)
        let step = WatchedStep(instructions: "Click in the Name box and type your name, Alex Morgan.", labels: ["Name"],
                               spots: [box], displayID: display)
        let checker = StepChecker()
        checker.cliPath = { cli }
        defer { checker.stop() }

        checker.prepare()
        await snooze(4)    // started ahead, the way the app does it
        var started = Date()
        let done = await checker.check(step, before: shot(empty), now: shot(filled))
        check("the step checker sees that a step has been done", done == .done,
              "\(done) after \(String(format: "%.1f", Date().timeIntervalSince(started))) s with \(checker.model)")
        info("how long a check takes when the checker was started ahead", String(format: "%.1f s", Date().timeIntervalSince(started)))

        started = Date()
        let notYet = await checker.check(step, before: shot(empty), now: shot(empty))
        check("and that one has not", notYet == .waiting,
              "\(notYet) after \(String(format: "%.1f", Date().timeIntervalSince(started))) s with \(checker.model)")
        info("how long a check takes when the checker starts on the spot", String(format: "%.1f s", Date().timeIntervalSince(started)))

        // Stopped half way: it answers at once, and nothing is left running.
        checker.prepare()
        let stopping = Task { await checker.check(step, before: shot(empty), now: shot(filled)) }
        await snooze(0.5)
        checker.stop()
        let stoppedAnswer = await stopping.value
        check("a check that is stopped half way ends at once", stoppedAnswer == .failed("Stopped."), "\(stoppedAnswer)")
    }

    /// A made-up sign-up form at the size of the display, with or without a name typed in.
    private func formPicture(typed: String?) -> CGImage? {
        let bounds = Displays.bounds(CGMainDisplayID())
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Measured from the top, like the screen.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }

        let w = CGFloat(width)
        let h = CGFloat(height)
        NSColor(white: 0.90, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: w * 0.25, y: h * 0.2, width: w * 0.5, height: h * 0.47), xRadius: 14, yRadius: 14).fill()
        ("Create your account" as NSString).draw(at: NSPoint(x: w * 0.28, y: h * 0.23),
                                                  withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.black])
        ("Name" as NSString).draw(at: NSPoint(x: w * 0.28, y: h * 0.31),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.darkGray])
        let field = NSBezierPath(roundedRect: NSRect(x: w * 0.28, y: h * 0.35, width: w * 0.44, height: 52), xRadius: 7, yRadius: 7)
        field.lineWidth = 2
        NSColor(white: 0.55, alpha: 1).setStroke()
        field.stroke()
        if let typed {
            (typed as NSString).draw(at: NSPoint(x: w * 0.29, y: h * 0.35 + 12),
                                     withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
        }
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: NSRect(x: w * 0.6, y: h * 0.57, width: w * 0.12, height: 46), xRadius: 9, yRadius: 9).fill()
        ("Continue" as NSString).draw(at: NSPoint(x: w * 0.615, y: h * 0.57 + 10),
                                       withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.white])
        return context.makeImage()
    }
}

// MARK: - A relay in the test's hands

/// The tool-server relay, started the way Claude Code starts it, with its
/// input and output held by the test.
final class RelayClient: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let replies = Locked([JSONValue]())
    private let errorData = Locked(Data())

    init(environment: [String: String]) {
        process.executableURL = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
        process.arguments = ["--mcp-bridge"]
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let buffer = Locked(LineBuffer())
        let replies = self.replies
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            for line in buffer.withValue({ $0.append(data) }) where !line.isEmpty {
                if let value = try? JSONValue.parse(line) { replies.withValue { $0.append(value) } }
            }
        }
        let errorData = self.errorData
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            errorData.withValue { $0.append(data) }
        }
    }

    func start() throws {
        try process.run()
    }

    func send(_ value: JSONValue) {
        send(raw: value.serialized())
    }

    func send(raw: Data) {
        var line = raw
        line.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: line)
    }

    func closeInput() {
        try? input.fileHandleForWriting.close()
    }

    func terminate() {
        if process.isRunning { process.terminate() }
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
    }

    var isRunning: Bool { process.isRunning }
    /// Meaningful only once the process has ended.
    var status: Int32 { process.isRunning ? -1 : process.terminationStatus }
    var allReplies: [JSONValue] { replies.withValue { $0 } }
    var errorOutput: String { String(decoding: errorData.withValue { $0 }, as: UTF8.self) }

    func reply(id: Int) -> JSONValue? {
        allReplies.first { $0["id"]?.intValue == id }
    }
}
